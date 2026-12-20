# frozen_string_literal: true

require_relative "file_store_logs"
require_relative "file_store_attempts"

module Polyrun
  module Queue
    class FileStore
      INTENT_BASENAME = "intent.json"

      private

      def intent_path
        @intent_path ||= File.join(@root, INTENT_BASENAME).freeze
      end

      def write_intent!(payload)
        atomic_write(intent_path, JSON.generate(payload))
      end

      def clear_intent!
        File.unlink(intent_path)
        sync_directory(@root)
      end

      def recover_intent!
        return unless File.file?(intent_path)

        intent = JSON.parse(File.read(intent_path))
        raise Polyrun::Error, "invalid queue intent: #{intent_path}" unless valid_intent?(intent)

        # A previous directory sync may have failed after publishing the intent or lease.
        sync_directory(@root)
        case intent.fetch("op")
        when "claim"
          if read_leases.key?(intent.fetch("lease_id"))
            write_log!(ledger_path, intent["ledger"]) if intent["ledger"]
          else
            restore_claim!(intent)
          end
        when "commit"
          # A conflicting ledger must stop replay before any completion becomes visible.
          verify_ledger!(*intent.fetch("ledger"))
          apply_commit!(intent)
        else
          raise Polyrun::Error, "cannot safely recover queue intent: #{intent_path}"
        end
        clear_intent!
      rescue JSON::ParserError, TypeError, KeyError
        raise Polyrun::Error, "invalid queue intent: #{intent_path}"
      end

      def valid_intent?(intent)
        return false unless intent.is_a?(Hash)
        return intent["paths"].is_a?(Array) if intent["op"] == "claim" && intent.key?("paths")
        return false unless meta_ok?(intent["meta"]) && intent["chunks"].is_a?(Hash)
        return false unless intent.slice("ledger", "done", "failed").values.all? { |update| valid_log_update?(update) }
        return false unless intent["chunks"].all? { |name, paths| name.match?(/\A\d{6}\.json\z/) && paths.is_a?(Array) }

        intent["op"] != "commit" || valid_commit?(intent)
      end

      def valid_commit?(intent)
        return false unless intent["leases"].is_a?(Hash) && intent.key?("ledger")
        return false unless valid_attempt_update?(intent)

        entries = intent.fetch("ledger").last
        return false if entries.empty? || entries.any? { |entry| !entry.is_a?(Hash) || !entry["paths"].is_a?(Array) }

        if entries.first.key?("ACK")
          return false unless entries.one? && intent["chunks"].empty? && !intent.key?("failed")

          return valid_acknowledgement?(intent, entries.first)
        end
        valid_reclaim?(entries, intent)
      end

      def valid_acknowledgement?(intent, entry)
        paths = entry.fetch("paths")
        return false if paths.empty? || intent.dig("done", 1) != paths

        current = read_leases
        expected = intent.fetch("leases")
        id = entry.fetch("ACK")
        if current == expected
          # Lease publication follows both the completion append and the metadata replacement.
          return load_meta!.except("attempts_check") == intent.fetch("meta") &&
              File.size?(done_path) == intent.fetch("done").first + completion_bytes(paths).bytesize
        end

        lease = current.fetch(id)
        return false unless lease["worker_id"] == entry.fetch("worker_id")

        remaining = remaining_paths(lease.fetch("paths"), paths)
        remaining.empty? ? current.delete(id) : lease["paths"] = remaining
        current == expected
      rescue Polyrun::Error
        false
      end

      def valid_reclaim?(entries, intent)
        return false if intent.key?("done") || !intent.key?("attempts")

        poisoned = entries.select { |entry| entry.key?("POISON") }
        failures = intent.dig("failed", 1) || []
        return false unless matching_failures?(failures, poisoned, intent.fetch("attempts"))

        retries = ordered_retries(entries, failures)
        retries && conserved_reclaim?(intent, retries)
      end

      def conserved_reclaim?(intent, retries)
        chunks = intent.fetch("chunks")
        count = retries.size
        return false if chunks.empty? != count.zero?
        return false if chunks.size > 1 && !contiguous_chunks?(chunks, meta_chunk_size(intent.fetch("meta")))

        pending = chunks.keys.sort.flat_map { |name| chunks.fetch(name) }
        return false unless pending.take(count) == retries

        chunks.empty? || replayable_chunks?(chunks, pending.drop(count))
      end

      # A lease is the claim's commit point. Earlier interruptions restore only the touched chunks.
      def restore_claim!(intent)
        if intent.key?("paths")
          # Older queues recorded paths after draining the pending chunks.
          meta = load_meta!
          chunks = prepended_chunks(meta, intent.delete("paths"))
          intent["meta"] = meta
          intent["chunks"] = chunks
          write_intent!(intent)
        end
        write_chunks!(intent.fetch("chunks"))
        write_meta!(intent.fetch("meta"))
      end

      # Replay fixed outcomes, including byte offsets for any interrupted JSONL writes.
      def commit!(meta, leases, attempts, entries, done: [], failed: [], chunks: {})
        timestamp = Time.now.utc.iso8601
        entries.each { |entry| entry["at"] = timestamp }
        intent = {
          "op" => "commit", "meta" => meta, "leases" => leases, "chunks" => chunks,
          "ledger" => log_update(ledger_path, entries)
        }
        intent["done"] = log_update(done_path, done) unless done.empty?
        intent["failed"] = log_update(failed_path, failed) unless failed.empty?
        if attempts
          intent["attempts"] = attempts
          snapshot = JSON.generate(attempts)
          meta["attempts_crc32"] = Zlib.crc32(snapshot)
        end
        if meta.key?("attempts_since")
          payload = completion_bytes(done)
          meta["attempts_crc32"] = Zlib.crc32(payload, meta.fetch("attempts_crc32"))
        end
        write_intent!(intent)
        apply_commit!(intent, snapshot, payload)
        clear_intent!
      end

      def apply_commit!(intent, snapshot = nil, payload = nil)
        write_log!(done_path, intent["done"], payload) if intent["done"]
        write_log!(failed_path, intent["failed"]) if intent["failed"]
        write_chunks!(intent.fetch("chunks"))
        if intent["attempts"]
          snapshot ||= JSON.generate(intent["attempts"])
          atomic_write(path_attempts_path, snapshot)
          @attempt_cache = [snapshot, intent["attempts"].freeze]
        end
        write_meta!(intent.fetch("meta"), checkpoint: !payload.nil?)
        write_leases!(intent.fetch("leases"))
        write_log!(ledger_path, intent.fetch("ledger"))
      end

      def failed_path
        @failed_path ||= File.join(@root, "failed.jsonl").freeze
      end
    end
  end
end
