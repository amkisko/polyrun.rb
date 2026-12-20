# frozen_string_literal: true

require_relative "file_store_checkpoint"

module Polyrun
  module Queue
    class FileStore
      private

      def reclaim_paths(id, lease, attempts, entries, failed)
        worker = lease.fetch("worker_id")
        limit = queue_max_attempts
        paths = lease.fetch("paths")
        returned = paths.reject do |path|
          count = attempts[path] = attempts.fetch(path, 0) + 1
          next false if count < limit

          failed << {"path" => path, "worker_id" => worker, "attempts" => count, "at" => Time.now.utc.iso8601}
          entries << {"POISON" => worker, "attempts" => count, "paths" => [path]}
          true
        end
        entries << {"RECLAIM" => id, "worker_id" => worker, "paths" => paths, "attempts" => lease.fetch("attempts", 0) + 1}
        returned
      end

      def queue_max_attempts
        n = Integer(ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"], exception: false)
        (n && n >= 1) ? n : 3
      end

      def path_attempts_path
        @path_attempts_path ||= File.join(@root, "path_attempts.json").freeze
      end

      def read_path_attempts(meta, done: nil, finished: false)
        unless meta.key?("attempts_crc32") || File.file?(path_attempts_path)
          return done ? nil : {}
        end

        intermediate = done && !finished
        hint = meta.delete("attempts_check")
        return if intermediate && reusable_checkpoint?(meta, hint, done)

        raw = File.read(path_attempts_path)
        tail = completion_tail(meta)
        unless matches_attempts?(meta, raw, tail)
          raise Polyrun::Error, "conflicting queue attempts: #{path_attempts_path}"
        end
        counts = parse_attempts(raw)
        return if done && !tail && done.none? { |path| counts.key?(path) }

        if intermediate && meta.key?("attempts_crc32") && small_reset?(counts, done, raw.bytesize, tail&.bytesize || 0)
          @counter_count = counts.size
          return defer_resets(meta)
        end
        fold_resets(meta, counts, done, tail)
      rescue JSON::ParserError, Errno::ENOENT
        raise Polyrun::Error, "invalid queue attempts: #{path_attempts_path}"
      end

      # Use the log for small updates until the suffix reaches the size of the checkpoint.
      def small_reset?(counts, done, checkpoint_bytes, tail_bytes)
        counts.size > 2 * done.size && tail_bytes < checkpoint_bytes
      end

      def defer_resets(meta)
        meta["attempts_since"] ||= File.size?(done_path) || 0
        nil
      end

      def fold_resets(meta, counts, done, tail)
        meta.delete("attempts_since")
        active = done ? counts.except(*done) : counts.dup
        if tail && !tail.empty?
          # JSON string values escape embedded line breaks. Only record delimiters are literal LF.
          tail.delete_suffix!("\n")
          tail.tr!("\n", ",")
          paths = JSON.parse(tail.prepend("[") << "]", freeze: true)
          paths.each { |path| active.delete(path) }
        end
        active
      end

      def parse_attempts(raw)
        return @attempt_cache.last if @attempt_cache && raw == @attempt_cache.first

        data = JSON.parse(raw)
        if valid_attempts?(data)
          @attempt_cache = [raw, data.freeze]
          return data
        end

        raise Polyrun::Error, "invalid queue attempts: #{path_attempts_path}"
      end

      # For each path only its last occurrences in this reclaim can reach the limit.
      def ordered_retries(entries, failures)
        remaining = failures.map { |row| row.fetch("path") }.tally
        retries = []
        entries.slice_after { |entry| entry.key?("RECLAIM") }.reverse_each do |group|
          lease = group.pop
          return nil unless lease.key?("RECLAIM") && !lease.key?("POISON")

          lease.fetch("paths").reverse_each do |path|
            if remaining.fetch(path, 0).positive?
              record = group.pop
              return nil unless record && record["POISON"] == lease.fetch("worker_id") && record["paths"] == [path]

              remaining[path] -= 1
            else
              retries << path
            end
          end
          return nil unless group.empty?
        end
        retries.reverse! if remaining.values.all?(&:zero?)
      end

      def matching_failures?(failures, poisoned, attempts)
        return false unless failures.size == poisoned.size

        # Repeated occurrences of the same path share a counter. Walk back from its final value.
        counts = {}
        failures.each_index.reverse_each.all? do |index|
          row = failures[index]
          next false unless row.is_a?(Hash) && row["path"].is_a?(String) && row["worker_id"].is_a?(String)

          path = row.fetch("path")
          entry = poisoned[index]
          count = counts.fetch(path) { attempts.fetch(path, 0) }
          counts[path] = count - 1
          count.positive? && count.eql?(row["attempts"]) && count.eql?(entry["attempts"]) &&
            entry["POISON"] == row["worker_id"] && entry["paths"] == [path]
        end
      end

      def valid_attempts?(data)
        data.is_a?(Hash) && data.each_value.all? { |count| count.is_a?(Integer) && count >= 0 }
      end
    end
  end
end
