# frozen_string_literal: true

module Polyrun
  module Queue
    class FileStore
      CHUNK_PATTERN = ("[0-9]" * 6 + ".json").freeze

      private

      def chunk_names
        Dir.glob(CHUNK_PATTERN, base: pending_dir)
      end

      def chunk_path(name)
        raise Polyrun::Error, "invalid queue chunk name" unless /\A\d{6}\.json\z/.match?(name)

        File.join(pending_dir, name)
      end

      def read_chunk(name)
        chunk = JSON.parse(File.read(chunk_path(name)), freeze: true)
        raise Polyrun::Error, "corrupt queue chunk: #{name}" unless chunk.is_a?(Array) && !chunk.empty?

        chunk
      end

      def pending_batch(meta, size)
        count = Integer(meta["pending_count"])
        target = [count, size].min
        batch = nil
        originals = {}
        names = chunk_names
        names.each do |name|
          chunk = read_chunk(name)
          originals[name] = chunk
          if batch
            batch.concat(chunk.first(target - batch.size))
          else
            batch = chunk.first(target)
          end
          break if batch.size == target
        end
        batch ||= []
        exhausted = originals.size == names.size && originals.values.sum(&:size) == batch.size
        if batch.size != target || exhausted != (batch.size == count)
          raise Polyrun::Error, "queue corrupt: pending_count=#{count} disagrees with pending chunks"
        end

        [batch, originals]
      end

      def remove_pending!(originals, count)
        removed = false
        originals.each do |name, chunk|
          if chunk.size <= count
            File.unlink(chunk_path(name))
            removed = true
          else
            atomic_write(chunk_path(name), JSON.generate(chunk.drop(count)), pending_dir)
          end
          count -= chunk.size
        end
        sync_directory(pending_dir) if removed
      end

      def prepended_chunks(meta, paths)
        return {} if paths.empty?

        meta["pending_count"] += paths.size
        head = chunk_names.first
        paths += read_chunk(head) if head
        size = meta_chunk_size(meta)
        return {head || "999999.json" => paths} if paths.size <= size
        last = head ? head.to_i : 999_999
        first = last - (paths.size - 1).div(size)
        # A legacy oversized head may have no free preceding names.
        return {head => paths} if first.negative? && head
        raise Polyrun::Error, "queue exceeds pending file capacity" if first.negative?

        # Pack from the right so only the first chunk can be partially full.
        chunks = {}
        (first..last).each do |index|
          finish = paths.size - (last - index) * size
          start = [finish - size, 0].max
          chunks[format("%06d.json", index)] = paths[start...finish]
        end
        chunks
      end

      # Each target is either unwritten, the old queue head, or already replaced by this commit.
      def replayable_chunks?(chunks, original_head)
        last = chunks.keys.max
        existing = chunk_names.take_while { |name| name <= last }
        return false if !original_head.empty? && existing.last != last

        existing.all? do |name|
          current = read_chunk(name)
          current == chunks[name] || (name == last && current == original_head)
        end
      end

      def contiguous_chunks?(chunks, size)
        first, *rest = chunks.keys.sort
        chunks.fetch(first).size.between?(1, size) && rest.each_with_index.all? do |name, index|
          name.to_i == first.to_i + index + 1 && chunks.fetch(name).size == size
        end
      end

      def write_chunks!(chunks)
        chunks.each { |name, paths| atomic_write(chunk_path(name), JSON.generate(paths), pending_dir) }
      end
    end
  end
end
