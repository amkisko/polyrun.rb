# frozen_string_literal: true

require_relative "worker_loop"

module Polyrun
  module Queue
    # Each worker sends one byte per primary command. Draining while workers
    # run preserves completed counts on a crash and bounds pipe memory.
    class WorkerPool
      def initialize(store)
        @store = store
        @children = {}
      end

      def run(workers:, **options)
        results = {ok: 0, fail: 0, success: true}
        begin
          workers.times { |index| spawn_worker("worker-#{index}", options) }
        rescue SystemCallError => error
          raise Polyrun::Error, "queue worker startup failed: #{error.message}"
        ensure
          collect(results)
        end
        results
      end

      private

      def spawn_worker(worker_id, options)
        reader, writer = IO.pipe
        pid = Process.fork do
          reader.close
          result = WorkerLoop.run(store: @store, worker_id: worker_id, **options) do |code|
            writer.write(code.zero? ? "+" : "-")
          end
          exit! result.fetch(:exit_code)
        end
        @children[reader] = [pid, worker_id]
      ensure
        writer&.close
        reader&.close unless pid
      end

      def collect(results)
        recovery_error = nil
        interrupted = []
        until @children.empty?
          ready, = IO.select(@children.keys)
          ready.each do |reader|
            events = reader.read_nonblock(4096, exception: false)
            next if events == :wait_readable

            if events
              results[:ok] += events.count("+")
              results[:fail] += events.count("-")
            else
              begin
                reap(reader, interrupted)
              rescue => error
                # All other workers must still be drained and reaped.
                recovery_error ||= error
              end
            end
          end
        end
        # A command may already have taken effect. Never offer its interrupted lease to a sibling.
        interrupted.each do |worker_id|
          reclaimed = @store.reclaim!(worker_id: worker_id)
          Polyrun::Log.warn "polyrun run-queue: reclaimed #{reclaimed} path(s) from #{worker_id}" if reclaimed.positive?
        rescue => error
          recovery_error ||= error
        end
        raise recovery_error if recovery_error

        results[:success] = false if interrupted.any? || results[:fail].positive?
      end

      def reap(reader, interrupted)
        pid, worker_id = @children.delete(reader)
        reader.close
        _, status = Process.wait2(pid)
        interrupted << worker_id unless status.success?
      end
    end
  end
end
