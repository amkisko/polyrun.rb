require "spec_helper"

RSpec.describe "Polyrun::CLI ci-shard-sus" do
  it "passes Sus its flags and planned paths with the local worker database" do
    Dir.mktmpdir do |dir|
      with_chdir(dir) do
        File.write("polyrun.yml", <<~YAML)
          hooks:
            before_shard: 'exit 7'
          databases:
            shard_db_pattern: "app_test_%{shard}"
          partition:
            paths_file: paths.txt
        YAML
        File.write("paths.txt", "a.rb\nb.rb\n")
        File.write("bundle", <<~RUBY)
          #!/usr/bin/env ruby
          puts ENV["TEST_DB_NAME"]
          puts ARGV.join(" ")
        RUBY
        File.chmod(0o755, "bundle")

        out, status = polyrun(
          "ci-shard-sus", "--shard", "1", "--total", "2", "--", "--verbose",
          env: {
            "PATH" => [dir, ENV.fetch("PATH")].join(File::PATH_SEPARATOR),
            "POLYRUN_HOOKS_DISABLE" => "1",
            "TEST_DB_NAME" => nil
          },
          in_process: false
        )

        expect(status.success?).to be true
        expect(out.lines.map(&:chomp)).to include("app_test_0", "exec sus --verbose b.rb")
      end
    end
  end
end
