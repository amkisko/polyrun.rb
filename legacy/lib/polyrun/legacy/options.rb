require "optparse"

module Polyrun
  module Legacy
    module Options
      module_function

      def split_command(argv)
        separator = argv.index("--")
        separator ? [argv.take(separator), argv.drop(separator + 1)] : [argv, nil]
      end

      def parse(parser, argv)
        if argv == ["--help"] || argv == ["-h"]
          puts parser
          return false
        end

        parser.parse!(argv)
        true
      end

      def integer(value, label, minimum)
        return value.to_i if value.to_s =~ /\A[0-9]+\z/ && value.to_i >= minimum

        requirement = (minimum == 1) ? "a positive integer" : "a nonnegative integer"
        raise ArgumentError, "#{label} must be #{requirement}"
      end

      def env_value(name, fallback)
        value = ENV[name]
        value.to_s.empty? ? fallback : value
      end

      def files(patterns)
        paths = []
        patterns.each do |pattern|
          path = File.expand_path(pattern)
          matches = File.file?(path) ? [path] : Dir.glob(path).sort.select { |match| File.file?(match) }
          raise ArgumentError, "no files match #{pattern.inspect}" if matches.empty?

          paths.concat(matches)
        end
        paths.uniq
      end
    end
  end
end
