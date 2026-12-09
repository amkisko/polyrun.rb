require "spec_helper"
require "fileutils"
require "rbconfig"

RSpec.describe "Polyrun ci-shard hooks" do
  it "fanout exits 1 when a local worker fails" do
    Dir.mktmpdir do |dir|
      with_chdir(dir) do
        list = File.join(dir, "spec_paths.txt")
        File.write(list, "a.rb\nb.rb\n")
        %w[a.rb b.rb].each { |f| File.write(File.join(dir, f), "") }
        cfg = File.join(dir, "polyrun.yml")
        File.write(cfg, <<~YAML)
          partition:
            paths_file: #{list}
        YAML
        stub = File.join(dir, "_child.rb")
        File.write(stub, "exit(ARGV.include?('b.rb') ? 1 : 0)\n")
        out, status = polyrun(
          "-c", cfg,
          "ci-shard-run", "--shard-processes", "2", "--",
          RbConfig.ruby, stub
        )
        expect(status.exitstatus).to eq(1)
        expect(out).to include("some failed")
      end
    end
  end

  it "fanout returns before_suite hook failure code" do
    Dir.mktmpdir do |dir|
      with_chdir(dir) do
        list = File.join(dir, "spec_paths.txt")
        File.write(list, "a.rb\n")
        File.write("a.rb", "")
        cfg = File.join(dir, "polyrun.yml")
        File.write(cfg, <<~YAML)
          hooks:
            before_suite: 'exit 3'
          partition:
            paths_file: #{list}
        YAML
        stub = File.join(dir, "_child.rb")
        File.write(stub, "exit 0\n")
        _out, status = polyrun(
          "-c", cfg,
          "ci-shard-run", "--shard-processes", "2", "--",
          RbConfig.ruby, stub
        )
        expect(status.exitstatus).to eq(3)
      end
    end
  end

  it "single-shard run runs hooks when configured" do
    Dir.mktmpdir do |dir|
      with_chdir(dir) do
        list = File.join(dir, "spec_paths.txt")
        File.write(list, "a.rb\n")
        File.write("a.rb", "")
        cfg = File.join(dir, "polyrun.yml")
        File.write(cfg, <<~YAML)
          hooks:
            before_shard: 'printf shard > hook.txt'
          partition:
            paths_file: #{list}
            shard_total: 1
            shard_index: 0
        YAML
        stub = File.join(dir, "_child.rb")
        File.write(stub, "exit 0\n")
        _out, status = polyrun(
          "-c", cfg,
          "ci-shard-run", "--",
          RbConfig.ruby, stub
        )
        expect(status.success?).to be true
        expect(File.read("hook.txt")).to eq("shard")
      end
    end
  end

  it "exports the local database without losing the matrix identity when hooks are absent" do
    Dir.mktmpdir do |dir|
      with_chdir(dir) do
        list = File.join(dir, "spec_paths.txt")
        File.write(list, "a.rb\nb.rb\nc.rb\n")
        %w[a.rb b.rb c.rb].each { |f| File.write(f, "") }
        cfg = File.join(dir, "polyrun.yml")
        File.write(cfg, <<~YAML)
          partition:
            paths_file: #{list}
            shard_total: 3
            shard_index: 1
          databases:
            template_db: app_template
            shard_db_pattern: "app_test_%{shard}"
            postgresql:
              host: localhost
              username: postgres
        YAML
        stub = File.join(dir, "_child_env.rb")
        File.write(stub, <<~RUBY)
          require "uri"
          puts URI.parse(ENV.fetch("DATABASE_URL", "")).path
          puts ENV.values_at("POLYRUN_SHARD_INDEX", "POLYRUN_SHARD_TOTAL").join("/")
          puts ARGV
        RUBY
        out, status = polyrun(
          "-c", cfg,
          "ci-shard-run", "--",
          RbConfig.ruby, stub,
          env: {"DATABASE_URL" => nil, "POLYRUN_SHARD_INDEX" => "1", "POLYRUN_SHARD_TOTAL" => "3"}
        )
        expect(status.success?).to be true
        expect(out.lines.map(&:chomp)).to include("/app_test_0", "1/3", "b.rb")
      end
    end
  end

  it "exits 2 when the shard plan has no paths" do
    Dir.mktmpdir do |dir|
      with_chdir(dir) do
        list = File.join(dir, "spec_paths.txt")
        File.write(list, "a.rb\nb.rb\n")
        cfg = File.join(dir, "polyrun.yml")
        File.write(cfg, <<~YAML)
          partition:
            paths_file: #{list}
            shard_total: 2
            shard_index: 0
        YAML
        out, status = polyrun("-c", cfg, "ci-shard-run", "--shard", "9", "--total", "10", "--", "true")
        expect(status.exitstatus).to eq(2)
        expect(out).to include("no paths for this shard")
      end
    end
  end

  it "reports a worker terminated by a signal as a failed job to CI and teardown hooks" do
    Dir.mktmpdir do |dir|
      with_chdir(dir) do
        File.write("polyrun.yml", <<~YAML)
          hooks:
            after_shard: 'printf "%s" "$POLYRUN_WORKER_EXIT_STATUS" > worker-status.txt'
            after_suite: 'printf "%s" "$POLYRUN_SUITE_EXIT_STATUS" > suite-status.txt'
          partition:
            paths_file: paths.txt
        YAML
        File.write("paths.txt", "a.rb\n")
        File.write("a.rb", "")
        _, status = polyrun("ci-shard-run", "--", RbConfig.ruby, "-e", 'Process.kill("TERM", Process.pid)')

        expect(status.exitstatus).to eq(143)
        expect(File.read("worker-status.txt")).to eq("143")
        expect(File.read("suite-status.txt")).to eq("143")
      end
    end
  end
end
