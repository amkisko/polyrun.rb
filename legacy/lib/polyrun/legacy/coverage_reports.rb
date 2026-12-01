module Polyrun
  module Legacy
    module CoverageReports
      DEFAULT_GLOB = "coverage/polyrun-fragment-*.json"
      DEFAULT_OUTPUT = "coverage/polyrun-merged.json"

      module_function

      def merge(argv)
        defaults = {:output => DEFAULT_OUTPUT, :format => "json,console"} # rubocop:disable Style/HashSyntax
        settings = ReportCommands.arguments(argv, "merge-coverage", defaults)
        return 0 unless settings

        settings[:inputs] << DEFAULT_GLOB if settings[:inputs].empty?
        merge_and_write(Options.files(settings[:inputs]), settings[:output], settings[:format])
      end

      def after_shards(output, format_name)
        paths = Dir.glob(DEFAULT_GLOB).sort.select { |path| File.file?(path) }
        return 0 if paths.empty?

        format_name ||= Options.env_value("POLYRUN_MERGE_FORMATS", "json,console")
        merge_and_write(paths, output || DEFAULT_OUTPUT, format_name)
      end

      def merge_and_write(paths, output, format_name)
        coverage = Merge.merge_files(paths)
        CoverageFormats.names(format_name).each do |name|
          content = CoverageFormats.render(coverage, name)
          if name == "console"
            print content
          else
            destination = (name == "json") ? output : output.sub(/\.json\z/, "") + CoverageFormats::EXTENSIONS.fetch(name)
            destination += CoverageFormats::EXTENSIONS.fetch(name) if name != "json" && destination == output
            Compat.write_report(destination, content)
          end
        end
        0
      end

      def report(argv)
        defaults = {
          :output => "coverage/polyrun", :basename => "polyrun-coverage", :format => CoverageFormats::NAMES.join(",") # rubocop:disable Style/HashSyntax
        }
        settings = ReportCommands.arguments(argv, "report-coverage", defaults) do |flags, options|
          flags.on("--basename NAME", "Report file basename") { |value| options[:basename] = value }
        end
        return 0 unless settings

        path = ReportCommands.inputs(settings)
        raise ArgumentError, "provide one coverage file" unless path.size == 1

        coverage = Merge.merge_files(path)
        puts JSON.generate(write_all(coverage, settings))
        0
      end

      def write_all(coverage, settings)
        basename = settings[:basename]
        if basename.empty? || basename != File.basename(basename) || %w[. ..].include?(basename)
          raise ArgumentError, "basename must be a file name"
        end

        results = {}
        CoverageFormats.names(settings[:format]).each do |name|
          destination = File.join(settings[:output], basename + CoverageFormats::EXTENSIONS.fetch(name))
          Compat.write_report(destination, CoverageFormats.render(coverage, name))
          results[name] = destination
        end
        results
      end
    end
  end
end
