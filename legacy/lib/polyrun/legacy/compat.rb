require "fileutils"
require "tempfile"

module Polyrun
  module Legacy
    module Compat
      module_function

      def load_json
        require "json"
      rescue LoadError
        begin
          require "rubygems" unless defined?(Gem)
          require "json/pure"
        rescue LoadError
          raise ArgumentError, "JSON support is missing. On Ruby 1.8.7, install json_pure 1.8.6."
        end
      end

      def parse_json(source)
        if JSON::VERSION.split(".").first == "1"
          JSON.parse(source, :create_additions => false) # rubocop:disable Style/HashSyntax
        else
          JSON.parse(source)
        end
      end

      def write_report(path, contents)
        directory = File.dirname(File.expand_path(path))
        FileUtils.mkdir_p(directory)
        temporary = Tempfile.new(".polyrun-report", directory)
        begin
          temporary.binmode
          temporary.write(contents)
          temporary.close
          File.rename(temporary.path, path)
        ensure
          temporary.close!
        end
      end

      def read_json(path)
        load_json
        contents = File.open(path, "rb") { |input| input.read } # rubocop:disable Style/FileRead
        begin
          parse_json(contents)
        rescue JSON::ParserError
          raise ArgumentError, "#{path}: invalid JSON"
        end
      end
    end
  end
end
