require "json"
require "tmpdir"
require_relative "legacy_cli"

# rubocop:disable RSpec/MultipleExpectations
RSpec.describe "polyrun-legacy CLI" do
  include LegacyCli

  let(:worker) { File.expand_path("../examples/worker.rb", __dir__) }

  def polyrun(*arguments, **options)
    capture_polyrun(*arguments, env: {"TEST_ENV_NUMBER" => nil, "POLYRUN_HOOKS_DISABLE" => "0"}, **options)
  end

  it "passes sorted paths, literal arguments, and shard environment to each worker" do
    stdout, stderr, status = polyrun("run-shards", "--workers", "2", "--", ruby, worker, "--",
      "c;literal", "b with spaces", "a")

    expect(status.exitstatus).to eq(0), stderr
    expect(stdout.lines.map { |line| line.chomp.split("\t") }).to contain_exactly(
      ["0", "2", "1", "1", "a", "c;literal"], ["1", "2", "2", "1", "b with spaces"]
    )
  end

  it "runs a single executable with trailing paths and no test environment number for one worker" do
    Dir.mktmpdir do |directory|
      script = File.join(directory, "worker")
      File.write(script, <<~'SH')
        #!/bin/sh
        printf '%s\t%s\t%s\t%s\t%s\n' "$POLYRUN_SHARD_INDEX" "$POLYRUN_SHARD_TOTAL" "$TEST_ENV_NUMBER" "$POLYRUN_HOOKS_DISABLE" "$1"
      SH
      File.chmod(0o755, script)
      stdout, stderr, status = polyrun("run-shards", "--workers", "1", "--", script, "a", chdir: directory)

      expect(status.exitstatus).to eq(0), stderr
      expect(stdout.chomp.split("\t")).to eq(["0", "1", "", "1", "a"])
    end
  end

  it "starts workers concurrently and waits for them even when one fails" do
    Dir.mktmpdir do |directory|
      script = <<~RUBY
        index = ENV.fetch("POLYRUN_SHARD_INDEX")
        File.open(index, "w") { |file| file.write("") }
        deadline = Time.now + 5
        until File.exist?(index == "0" ? "1" : "0")
          exit 99 if Time.now >= deadline
          sleep 0.01
        end
        exit(index == "0" ? 7 : 0)
      RUBY
      _, stderr, status = polyrun("run-shards", "--workers", "2", "--", ruby, "-e", script, "--", chdir: directory)

      expect(status.exitstatus).to eq(7), stderr
    end
  end

  it "routes output and errors to the assigned worker logs" do
    Dir.mktmpdir do |directory|
      script = 'puts "output"; warn "error"'
      stdout, stderr, status = polyrun("run-shards", "--workers", "2", "--worker-log-dir", directory, "--", ruby, "-e", script, "--")

      expect(status.exitstatus).to eq(0), stderr
      expect(stdout).to eq("")
      expect(File.read(File.join(directory, "shard-0.log"))).to include("output", "error")
      expect(File.read(File.join(directory, "shard-1.log"))).to include("output", "error")
    end
  end

  it "keeps the application's Bundler and Ruby load paths in workers" do
    Dir.mktmpdir do |directory|
      gemfile = File.join(directory, "Gemfile")
      stdout, stderr, status = capture_polyrun(
        "run-shards", "--workers", "1", "--", "/bin/sh", "-c", 'printf "%s\n" "$BUNDLE_GEMFILE" "$RUBYLIB"', "--",
        env: {"BUNDLE_GEMFILE" => gemfile, "BUNDLER_SETUP" => nil, "RUBYLIB" => directory, "RUBYOPT" => nil}
      )

      expect(status.exitstatus).to eq(0), stderr
      expect(stdout.lines.map(&:chomp)).to eq([gemfile, directory])
    end
  end

  it "reports a missing worker executable in its shard log" do
    Dir.mktmpdir do |directory|
      _, _, status = polyrun("run-shards", "--worker-log-dir", directory, "--", "missing-polyrun-worker")

      expect(status.exitstatus).to eq(127)
      expect(File.read(File.join(directory, "shard-0.log"))).to include("missing-polyrun-worker")
    end
  end

  it "stops an overdue worker and returns the timeout exit code" do
    _, stderr, status = polyrun("run-shards", "--workers", "1", "--worker-timeout", "0.05", "--", ruby, "-e", "sleep 10", "--")

    expect(status.exitstatus).to eq(124)
    expect(stderr).to include("shard 0", "timed out")
  end

  it "returns the first failing shard's status with timeout monitoring enabled" do
    script = 'first = ENV["POLYRUN_SHARD_INDEX"] == "0"; sleep 0.2 if first; exit(first ? 7 : 9)'
    _, stderr, status = polyrun("run-shards", "--workers", "2", "--worker-timeout", "10", "--", ruby, "-e", script, "--")

    expect(status.exitstatus).to eq(7), stderr
  end

  it "rejects a malformed worker count and reports a missing executable" do
    _, stderr, status = polyrun("run-shards", "--workers", "0", "--", worker)
    expect(status.exitstatus).to eq(2)
    expect(stderr).to include("workers must be a positive integer")

    _, stderr, status = polyrun("run-shards", "--workers", "1", "--", "missing-polyrun-worker")
    expect(status.exitstatus).to eq(127)
    expect(stderr).to include("missing-polyrun-worker")
  end

  it "merges default fragments and prints the covered line count" do
    Dir.mktmpdir do |directory|
      coverage = File.join(directory, "coverage")
      Dir.mkdir(coverage)
      File.write(File.join(coverage, "polyrun-fragment-0.json"), '{"coverage":{"demo.rb":[null,0,1]}}')
      File.write(File.join(coverage, "polyrun-fragment-1.json"), '{"RSpec":{"coverage":{"demo.rb":{"lines":[null,2,1,0]}}}}')

      stdout, stderr, status = polyrun("merge-coverage", chdir: directory)

      expect(status.exitstatus).to eq(0), stderr
      expect(stdout).to include("2/3 lines (66.67%)")
      report = File.join(coverage, "polyrun-merged.json")
      expect(JSON.parse(File.read(report))).to eq("coverage" => {"demo.rb" => {"lines" => [nil, 2, 2, 0]}})
    end
  end

  it "preserves a previous output when a fragment is invalid" do
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "bad.json"), '{"coverage":{"demo.rb":[-1]}}')
      File.write(File.join(directory, "report.json"), "previous report")

      _, stderr, status = polyrun("merge-coverage", "-i", "bad.json", "-o", "report.json", chdir: directory)

      expect(status.exitstatus).to eq(2)
      expect(stderr).to include("bad.json", "demo.rb")
      expect(File.read(File.join(directory, "report.json"))).to eq("previous report")
    end
  end
end
# rubocop:enable RSpec/MultipleExpectations
