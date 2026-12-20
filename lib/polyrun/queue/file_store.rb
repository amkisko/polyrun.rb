# rubocop:disable Polyrun/FileLength, Metrics/ClassLength -- file-backed queue chunks + leases
# frozen_string_literal: true

require "fileutils"
require "json"
require "securerandom"
require "time"
module Polyrun
  module Queue
    # File-backed queue (spec_queue.md): +queue.json+, +pending/*.json+ chunks, +done.jsonl+, +leases.json+ (OS flock).
    #
    # Path lifecycle (lease transitions):
    #   init!           → paths in pending chunks only
    #   claim!          → pending −batch → active lease in leases.json
    #   ack!            → lease removed; paths appended to done.jsonl
    #   reclaim!        → stale or matching lease → paths returned to pending
    #   reclaim_lease!  → one lease by id → paths returned to pending
    class FileStore
      CHUNK_SIZE = 500

      attr_reader :root

      def initialize(root)
        @root = File.expand_path(root).freeze
      end

      def init!(items)
        items = items.map(&:to_s)
        with_lock do
          artifacts = [queue_path, ledger_path, leases_path, done_path, failed_path, path_attempts_path]
          if artifacts.any? { |path| File.exist?(path) } || chunk_names.any?
            raise Polyrun::Error, "queue already exists: #{@root}"
          end

          meta = base_meta(items.size)
          write_pending_chunks!(items, meta)
          atomic_write(ledger_path, "")
          write_meta!(meta)
        end
        true
      end

      def claim!(worker_id:, batch_size:)
        batch_size = Integer(batch_size)
        raise Polyrun::Error, "batch_size must be >= 1" if batch_size < 1

        with_lock do
          meta = load_meta!
          batch, chunks = pending_batch(meta, batch_size)
          return {"lease_id" => nil, "paths" => []} if batch.empty?

          lease_id = SecureRandom.uuid
          now = Time.now.utc.iso8601(9)
          leases = read_leases
          leases[lease_id] = {
            "worker_id" => worker_id.to_s, "paths" => batch,
            "claimed_at" => now, "heartbeat_at" => now, "attempts" => 0
          }
          ledger = log_update(ledger_path, [{
            "CLAIM" => lease_id, "worker_id" => worker_id.to_s, "at" => now,
            "paths" => batch, "pending_remaining" => meta["pending_count"] - batch.size
          }])
          write_intent!("op" => "claim", "lease_id" => lease_id, "meta" => meta, "chunks" => chunks, "ledger" => ledger)
          remove_pending!(chunks, batch.size)
          meta["pending_count"] -= batch.size
          write_meta!(meta)
          write_leases!(leases)
          write_log!(ledger_path, ledger)
          clear_intent!
          {"lease_id" => lease_id, "paths" => batch.map!(&:dup)}
        end
      end

      def ack!(lease_id:, worker_id:)
        acknowledge!(lease_id, worker_id, nil)
      end

      def ack_paths!(lease_id:, worker_id:, paths:)
        paths = Array(paths).map(&:to_s)
        raise Polyrun::Error, "ack_paths! requires at least one path" if paths.empty?

        acknowledge!(lease_id, worker_id, paths)
      end

      def heartbeat!(lease_id:, worker_id:)
        with_lock do
          leases = read_leases
          owned_lease(leases, lease_id, worker_id)["heartbeat_at"] = Time.now.utc.iso8601(9)
          write_leases!(leases)
        end
        true
      end

      def status(detailed: false)
        with_lock do
          meta = load_meta!
          leases = read_leases(freeze: true)
          base = {
            "pending" => Integer(meta["pending_count"]),
            "done" => Integer(meta["done_count"]),
            "leases" => leases.size
          }
          return base unless detailed

          base.merge("lease_details" => lease_details(leases))
        end
      end

      # Reclaim leases older than +older_than+ seconds and/or matching +worker_id+ when set.
      # @return [Integer] number of paths returned to pending or quarantined
      def reclaim!(older_than: nil, worker_id: nil)
        observed_at = nil
        reclaim_matching! do |_id, lease|
          observed_at ||= Time.now if older_than
          reclaim_lease?(lease, older_than: older_than, worker_id: worker_id, observed_at: observed_at)
        end
      end

      def reclaim_lease!(lease_id)
        reclaim_matching! { |id, _lease| id == lease_id }
      end

      private

      def owned_lease(leases, lease_id, worker_id)
        lease = leases[lease_id]
        raise Polyrun::Error, "unknown lease: #{lease_id}" unless lease
        raise Polyrun::Error, "lease worker mismatch" unless lease["worker_id"] == worker_id.to_s

        lease
      end

      def acknowledge!(lease_id, worker_id, paths)
        with_lock do
          leases = read_leases(freeze: true).dup
          lease = owned_lease(leases, lease_id, worker_id)
          held = lease.fetch("paths")
          remaining = remaining_paths(held, paths) if paths
          paths ||= held
          if remaining && !remaining.empty?
            leases[lease_id] = lease.merge("paths" => remaining)
          else
            leases.delete(lease_id)
          end
          meta = load_meta!
          meta["done_count"] += paths.size
          finished = leases.empty? && meta["pending_count"].zero?
          attempts = read_path_attempts(meta, done: paths, finished: finished)
          entry = {"ACK" => lease_id, "worker_id" => worker_id.to_s, "paths" => paths}
          commit!(meta, leases, attempts, [entry], done: paths)
        end
        true
      end

      def remaining_paths(held, paths)
        requested = (paths.size == 1) ? {paths.first => 1} : paths.tally
        remaining = held.reject do |path|
          next false unless requested.key?(path)

          requested.delete(path) if (requested[path] -= 1).zero?
          true
        end
        unless requested.empty?
          raise Polyrun::Error, "ack_paths! paths not on lease: #{requested.keys.join(", ")}"
        end
        remaining
      end

      def reclaim_matching!(&matches)
        with_lock do
          meta = load_meta!
          leases = read_leases(freeze: true).dup
          names = nil
          selected = leases.select do |id, lease|
            next false unless matches.call(id, lease)

            names ||= Dir.children(@root).each_with_object({}) { |name, found| found[name] = true }
            !executing?(id, names)
          end
          return 0 if selected.empty?

          attempts = read_path_attempts(meta)
          entries = []
          failed = []
          returned = []
          selected.reverse_each do |id, lease|
            leases.delete(id)
            returned.concat(reclaim_paths(id, lease, attempts, entries, failed))
          end
          commit!(meta, leases, attempts, entries, failed: failed, chunks: prepended_chunks(meta, returned))
          returned.size + failed.size
        end
      end

      def lease_timestamp(lease)
        stamp = lease["heartbeat_at"].to_s
        stamp = lease["claimed_at"].to_s if stamp.empty?
        Time.iso8601(stamp)
      end

      def reclaim_lease?(lease, older_than:, worker_id:, observed_at:)
        if worker_id && lease["worker_id"].to_s != worker_id.to_s
          return false
        end
        if older_than
          return (observed_at - lease_timestamp(lease)) >= older_than
        end
        !!worker_id
      rescue ArgumentError
        raise Polyrun::Error, "queue cannot determine lease age: invalid timestamp"
      end

      def lease_details(leases)
        now = Time.now
        leases.map do |lease_id, lease|
          touched = lease_timestamp(lease)
          {
            "lease_id" => lease_id,
            "worker_id" => lease["worker_id"],
            "paths_count" => (lease["paths"] || []).size,
            "claimed_at" => lease["claimed_at"],
            "heartbeat_at" => lease["heartbeat_at"],
            "age_seconds" => (now - touched).round(1)
          }
        rescue ArgumentError
          {
            "lease_id" => lease_id,
            "worker_id" => lease["worker_id"],
            "paths_count" => (lease["paths"] || []).size,
            "claimed_at" => lease["claimed_at"],
            "heartbeat_at" => lease["heartbeat_at"],
            "age_seconds" => nil
          }
        end
      end

      def queue_path
        @queue_path ||= File.join(@root, "queue.json").freeze
      end

      def leases_path
        @leases_path ||= File.join(@root, "leases.json").freeze
      end

      def ledger_path
        @ledger_path ||= File.join(@root, "ledger.jsonl").freeze
      end

      def lock_path
        @lock_path ||= File.join(@root, "lock").freeze
      end

      def pending_dir
        @pending_dir ||= File.join(@root, "pending").freeze
      end

      def done_path
        @done_path ||= File.join(@root, "done.jsonl").freeze
      end

      def with_lock
        FileUtils.mkdir_p(@root) unless Dir.exist?(@root)
        File.open(lock_path, File::CREAT | File::RDWR) do |f|
          f.flock(File::LOCK_EX)
          begin
            recover_intent!
            yield
          ensure
            directory = @sync_directory
            @sync_directory = nil
            directory&.close
          end
        end
      end

      def base_meta(pending_count)
        {
          "created_at" => Time.now.utc.iso8601,
          "pending_count" => pending_count,
          "done_count" => 0,
          "chunk_size" => CHUNK_SIZE
        }
      end

      def meta_chunk_size(meta)
        (meta["chunk_size"] || CHUNK_SIZE).to_i
      end

      def load_meta!
        p = queue_path
        raise Polyrun::Error, "queue not initialized; run queue init" unless File.file?(p)

        data = JSON.parse(File.read(p))
        raise Polyrun::Error, "invalid queue.json: #{p}" unless meta_ok?(data)

        data
      end

      def meta_ok?(data)
        data.is_a?(Hash) &&
          data.key?("pending_count") &&
          data.key?("done_count") &&
          valid_checkpoint_bounds?(data) &&
          data["chunk_size"].is_a?(Integer) && data["chunk_size"].positive?
      end

      def write_pending_chunks!(items, meta)
        chunk_size = meta_chunk_size(meta)
        FileUtils.mkdir_p(pending_dir)
        items.each_slice(chunk_size).with_index(1) do |slice, idx|
          atomic_write(File.join(pending_dir, format("%06d.json", idx)), JSON.generate(slice), pending_dir)
        end
      end

      def write_meta!(meta, checkpoint: false)
        atomic_write(queue_path, nil) do |file|
          remember_checkpoint(meta, file.ctime) if checkpoint
          JSON.generate(meta)
        end
      end

      def read_leases(freeze: false)
        return {} unless File.file?(leases_path)

        JSON.parse(File.read(leases_path), freeze: freeze)
      end

      def write_leases!(h)
        atomic_write(leases_path, h.empty? ? "{}" : JSON.generate(h))
      end

      def sync_directory(directory)
        return File.open(directory, &:fsync) unless directory == @root

        # Share the descriptor only within one exclusive lock. Every publication still syncs.
        (@sync_directory ||= File.open(@root)).fsync
      end

      def atomic_write(path, body, directory = @root)
        if @writer_pid != $$
          @temporary_suffix = ".tmp.#{$$}".freeze
          @writer_pid = $$
        end
        tmp = (path + @temporary_suffix).freeze
        File.open(tmp, File::WRONLY | File::CREAT | File::TRUNC | File::NOFOLLOW) do |io|
          io.write(block_given? ? yield(io) : body)
          io.fsync
        end
        File.rename(tmp, path)
        sync_directory(directory)
      rescue SystemCallError
        File.unlink(tmp) if File.file?(tmp)
        raise
      end
    end
  end
end

require_relative "file_store_pending"
require_relative "file_store_execution"
require_relative "file_store_intent"
# rubocop:enable Polyrun/FileLength, Metrics/ClassLength
