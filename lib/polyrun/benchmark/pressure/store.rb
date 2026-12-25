# frozen_string_literal: true

require_relative "comparison"

module Polyrun
  module Benchmark
    module Pressure
      class Store
        Evidence = Quality::Evidence
        MAX_RECORDS = 100
        MAX_BYTES = 64 * 1024 * 1024
        INPUT = %w[context protocol_digest revision samples schema series warmups_completed].freeze

        def initialize(root, directory, series, options)
          raise ArgumentError unless Config::History.label?(series)

          @root, @series, @options = root, series, options
          @directory = File.join(directory, series)
        end

        def record(id, input)
          raise ArgumentError unless input.is_a?(Hash) && input.keys.sort == INPUT && input["schema"] == "polyrun.pressure/1"
          raise ArgumentError unless input["series"] == @series

          row = build(id, input, input["context"])
          write(row)
          row.slice("record_id", "content_digest", "protocol_digest")
        end

        def fetch(id)
          raise ArgumentError unless Config::History.label?(id)

          row = read(id)
          raise ArgumentError unless row.is_a?(Hash) && row["protocol"].is_a?(Hash)

          expected = history(row["protocol"]["context"])
          Comparison.new(@options["metrics"]).compatible!(expected.protocol, row["protocol"])
          raise ArgumentError unless row == build(id, row, row["protocol"]["context"])

          row
        rescue Errno::ENOENT
          raise History::Rejected.new("missing_record", "INCOMPLETE")
        end

        private

        def history(context)
          History.new(series: @series, context: context, **@options.transform_keys(&:to_sym))
        end

        def build(id, data, context)
          history(context).record(id: id, revision: data["revision"], protocol_digest: data["protocol_digest"],
            warmups_completed: data["warmups_completed"], samples: data["samples"])
        end

        def read(id)
          Evidence.parse(Evidence.read(File.join(@directory, "#{id}.json"), root: @root))
        end

        def series_directory
          @directory.split("/").reduce(@root) do |parent, part|
            raise ArgumentError if ["", ".", ".."].include?(part)

            path = File.join(parent, part)
            begin
              Dir.mkdir(path, 0o700)
            rescue Errno::EEXIST
              raise ArgumentError unless File.directory?(path) && File.realpath(path) == path
            end
            path
          end
        end

        def write(row)
          directory = series_directory
          id = row.fetch("record_id")
          path = File.join(directory, "#{id}.json")
          payload = JSON.generate(row)
          File.open(File.join(directory, ".lock"), File::RDWR | File::CREAT | File::NOFOLLOW | File::NONBLOCK, 0o600) do |lock|
            raise IOError unless lock.stat.file? && lock.flock(File::LOCK_EX)
            if File.exist?(path)
              raise History::Rejected, "record_conflict" unless read(id) == row

              next
            end
            check_capacity(directory, payload.bytesize)
            Evidence.publish(path, payload)
          end
        end

        def check_capacity(directory, bytes)
          count = 0
          Dir.each_child(directory) do |name|
            next unless name.end_with?(".json")

            count += 1
            bytes += File.lstat(File.join(directory, name)).size
            if count >= MAX_RECORDS || bytes > MAX_BYTES
              raise History::Rejected.new("history_full", "INCOMPLETE", {"max_records" => MAX_RECORDS, "max_bytes" => MAX_BYTES})
            end
          end
        end
      end
    end
  end
end
