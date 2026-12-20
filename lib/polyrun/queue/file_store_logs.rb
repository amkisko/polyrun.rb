# frozen_string_literal: true

module Polyrun
  module Queue
    class FileStore
      private

      def log_update(path, rows)
        [File.size?(path) || 0, rows]
      end

      def valid_log_update?(update)
        update.is_a?(Array) && update.size == 2 && update.first.is_a?(Integer) &&
          update.first >= 0 && update.last.is_a?(Array)
      end

      def write_log!(path, update, payload = nil)
        offset, rows = update
        File.open(path, File::RDWR | File::CREAT) do |file|
          written = file.size - offset
          raise Polyrun::Error, "queue log truncated: #{path}" if written.negative?

          file.seek(offset)
          if written.zero? && payload
            file.write(payload)
          elsif written.zero?
            rows.each { |row| file.puts(JSON.generate(row)) }
          else
            file.write(missing_suffix(file, written, rows))
          end
          file.fsync
        end
      end

      def verify_ledger!(offset, rows)
        written = (File.size?(ledger_path) || 0) - offset
        raise Polyrun::Error, "queue log truncated: #{ledger_path}" if written.negative?
        return if written.zero?

        File.open(ledger_path, "rb") do |file|
          file.seek(offset)
          missing_suffix(file, written, rows)
        end
      end

      def missing_suffix(file, written, rows)
        payload = rows.map { |row| JSON.generate(row) << "\n" }.join.b
        if written > payload.bytesize || file.read(written).b != payload.byteslice(0, written)
          raise Polyrun::Error, "queue log conflict: #{file.path}"
        end
        payload.byteslice(written..)
      end
    end
  end
end
