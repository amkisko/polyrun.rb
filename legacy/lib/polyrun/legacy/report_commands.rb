module Polyrun
  module Legacy
    module ReportCommands
      module_function

      def arguments(argv, name, defaults)
        settings = defaults.merge({:inputs => []}) # rubocop:disable Style/HashSyntax
        parser = OptionParser.new do |flags|
          flags.banner = "Usage: polyrun #{name} -i FILE [-o PATH] [options]"
          flags.on("-i", "--input FILE", "Input JSON or glob (repeatable)") { |value| settings[:inputs] << value }
          flags.on("-o", "--output PATH", "Destination") { |value| settings[:output] = value }
          if settings.key?(:format)
            flags.on("--format FORMAT", "Report format") { |value| settings[:format] = value }
          end
          yield flags, settings if block_given?
        end
        return unless Options.parse(parser, argv)

        settings[:inputs].concat(argv)
        settings
      end

      def inputs(settings)
        raise ArgumentError, "provide at least one input file with -i" if settings[:inputs].empty?

        Options.files(settings[:inputs])
      end

      def write(output, contents)
        Compat.write_report(output, contents)
        puts File.expand_path(output)
        0
      end

      def merge_timing(argv)
        settings = arguments(argv, "merge-timing", {:output => "polyrun_timing.json"}) # rubocop:disable Style/HashSyntax
        return 0 unless settings

        timings = Timings.merge(inputs(settings))
        write(settings[:output], JSON.generate(timings) + "\n")
      end

      def report_timing(argv)
        settings = arguments(argv, "report-timing", {:format => "text", :top => 30}) do |flags, options| # rubocop:disable Style/HashSyntax
          flags.on("--top N", "Maximum rows") { |value| options[:top] = value }
        end
        return 0 unless settings

        paths = inputs(settings)
        raise ArgumentError, "provide one merged timing file" unless paths.size == 1

        count = Options.integer(settings[:top], "top", 0)
        summary = Timings.report(Timings.read(paths.first), count, settings[:format])
        return write(settings[:output], summary) if settings[:output]

        print summary
        0
      end
    end
  end
end
