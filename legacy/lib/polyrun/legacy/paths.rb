require "rbconfig"

module Polyrun
  module Legacy
    module Paths
      SUITE_GLOBS = {"rspec" => "spec/**/*_spec.rb", "minitest" => "test/**/*_test.rb", "sus" => "test/**/*.rb"}.freeze

      module_function

      def read(path)
        File.readlines(path).map { |line| line.strip }.reject { |line| line.empty? }
      end

      def glob(patterns)
        patterns.map { |pattern| Dir.glob(pattern).sort }.flatten.select { |path| File.file?(path) }.uniq
      end

      def resolve(settings, explicit, suite = nil)
        return explicit unless explicit.empty?
        return read(settings[:paths_file]) if settings[:paths_file]
        return glob(settings[:globs]) unless settings[:globs].empty?
        return [] unless suite
        return read("spec/spec_paths.txt") if suite == "rspec" && File.file?("spec/spec_paths.txt")

        glob([SUITE_GLOBS.fetch(suite)])
      end

      def runner(suite)
        if suite == "minitest"
          ruby = ruby_executable
          return [ruby, "bin/rails", "test"] if File.file?("bin/rails")

          return [ruby, "-I", "test", "-e", "paths = ARGV.dup; ARGV.clear; paths.each { |path| require File.expand_path(path) }"]
        end

        command = [suite]
        File.file?("Gemfile") ? %w[bundle exec] + command : command
      end

      def ruby_executable
        config = defined?(RbConfig) ? RbConfig::CONFIG : Config::CONFIG
        File.join(config.fetch("bindir"), config.fetch("ruby_install_name") + config["EXEEXT"].to_s)
      end

      def default_suite(partition)
        name = partition["suite"]
        if name && name != "auto"
          raise ArgumentError, "unknown suite runner #{name.inspect}" unless SUITE_GLOBS.key?(name)

          return name
        end
        return "rspec" if File.file?("spec/spec_paths.txt") || !glob([SUITE_GLOBS["rspec"]]).empty?
        return "sus" if File.file?("config/sus.rb") && !glob([SUITE_GLOBS["sus"]]).empty?

        glob([SUITE_GLOBS["minitest"]]).empty? ? "rspec" : "minitest"
      end
    end
  end
end
