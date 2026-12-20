# frozen_string_literal: true

require "zlib"

module Polyrun
  module Queue
    class FileStore
      MAX_LOG_OFFSET = (2**63) - 1

      private

      def valid_checkpoint_bounds?(meta)
        checksum = meta["attempts_crc32"]
        return false if meta.key?("attempts_crc32") && !(checksum.is_a?(Integer) && checksum.between?(0, 0xffff_ffff))
        return true unless meta.key?("attempts_since")

        offset = meta["attempts_since"]
        !checksum.nil? && offset.is_a?(Integer) && offset.between?(0, MAX_LOG_OFFSET)
      end

      # The metadata temporary file is created after the append, under the same lock.
      # Do not publish a hint if a subsequent overwrite could share the append's tick.
      def remember_checkpoint(meta, published)
        counts = File.stat(path_attempts_path)
        log = File.stat(done_path)
        first = counts.ctime
        last = log.ctime
        return unless published > first && published > last

        meta["attempts_check"] = [@counter_count, checkpoint_stamp(meta, @counter_count, counts, log, first, last)]
      end

      def checkpoint_stamp(meta, count, counts, log, first = counts.ctime, last = log.ctime)
        fields = [meta.fetch("attempts_since"), meta.fetch("attempts_crc32"), count,
          counts.dev, counts.ino, counts.size, first.to_i, first.nsec,
          log.dev, log.ino, log.size, last.to_i, last.nsec]
        Zlib.crc32(fields.pack("Q<*"))
      end

      def reusable_checkpoint?(meta, hint, done)
        return false unless hint.is_a?(Array) && hint.size == 2 && meta.key?("attempts_since")

        count, stamp = hint
        return false unless count.is_a?(Integer) && count > 2 * done.size

        counts = File.stat(path_attempts_path)
        log = File.stat(done_path)
        return false unless count <= counts.size && (log.size - meta.fetch("attempts_since")).between?(0, counts.size - 1)
        return false unless stamp.eql?(checkpoint_stamp(meta, count, counts, log))

        @counter_count = count
        true
      rescue Errno::ENOENT
        false
      end

      def completion_bytes(paths)
        bytes = +""
        paths.each { |path| bytes << JSON.generate(path) << "\n" }
        bytes
      end

      # A replay can see none, part or all of the current append. Reconstruct the intended suffix.
      def completion_tail(meta, update = nil)
        return unless meta.key?("attempts_since")

        start = meta.fetch("attempts_since")
        length = File.size?(done_path) || 0
        finish = update ? update.first : length
        unless finish.between?(start, length)
          raise Polyrun::Error, "invalid queue attempts offset"
        end
        tail = (start == finish) ? "".b : File.binread(done_path, finish - start, start)
        raise Polyrun::Error, "truncated queue attempts" unless tail && tail.bytesize == finish - start

        tail << completion_bytes(update.last).b if update
        tail
      end

      def matches_attempts?(meta, raw, tail = nil)
        return true unless meta.key?("attempts_crc32")

        checksum = Zlib.crc32(raw)
        checksum = Zlib.crc32(tail, checksum) if tail
        meta["attempts_crc32"].eql?(checksum)
      end

      def valid_attempt_update?(intent)
        meta = intent.fetch("meta")
        if intent.key?("attempts")
          counts = intent.fetch("attempts")
          !meta.key?("attempts_since") && valid_attempts?(counts) && matches_attempts?(meta, JSON.generate(counts))
        else
          tail = completion_tail(meta, intent["done"])
          !meta.key?("attempts_crc32") || matches_attempts?(meta, File.read(path_attempts_path), tail)
        end
      rescue Errno::ENOENT
        false
      end
    end
  end
end
