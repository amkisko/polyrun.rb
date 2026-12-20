module Polyrun
  module Queue
    # Claim / run / ack loop for +polyrun run-queue+ workers (forked or direct).
    #
    # Successful batches stay one command invocation. On failure, paths are re-run one at a time so
    # already-passing paths can be acked without reclaiming them with a poison neighbor.
    module WorkerLoop
      module_function

      def run(store:, worker_id:, batch:, cmd:, on_failure:)
        batches_ok = 0
        batches_fail = 0
        loop do
          claim = store.claim!(worker_id: worker_id, batch_size: batch)
          paths = claim["paths"] || []
          break if paths.empty?

          lease_id = claim.fetch("lease_id")
          code = store.with_active_lease(lease_id: lease_id, worker_id: worker_id) do |guard|
            result = run_batch(cmd, paths, guard)
            yield result if block_given?
            if result.zero?
              batches_ok += 1
              store.ack!(lease_id: lease_id, worker_id: worker_id)
            else
              batches_fail += 1
              isolate_failed_batch!(store, worker_id, claim, cmd, guard)
            end
            result
          end
          next if code.zero?

          store.reclaim_lease!(lease_id) if on_failure.to_s == "requeue"
          return {ok: batches_ok, fail: batches_fail, exit_code: code}
        end
        {ok: batches_ok, fail: batches_fail, exit_code: 0}
      rescue Polyrun::Error => e
        Polyrun::Log.warn "polyrun run-queue worker #{worker_id}: #{e.message}"
        {ok: batches_ok, fail: batches_fail, exit_code: 2}
      end

      def run_batch(cmd, paths, guard = nil)
        # Inherit only the read-only lease descriptor so worker death cannot release a live command.
        options = guard ? {guard => guard} : {}
        system(*cmd, *paths, options) ? 0 : ($?.exitstatus || 1)
      end

      # Isolation can release successful paths, but cannot disprove the original failure.
      def isolate_failed_batch!(store, worker_id, claim, cmd, guard)
        lease_id = claim.fetch("lease_id")
        paths = claim.fetch("paths")
        if paths.size > 1
          paths.each do |path|
            store.heartbeat!(lease_id: lease_id, worker_id: worker_id)
            break unless run_batch(cmd, [path], guard).zero?

            store.ack_paths!(lease_id: lease_id, worker_id: worker_id, paths: [path])
          end
        end
      end
      private_class_method :isolate_failed_batch!
    end
  end
end
