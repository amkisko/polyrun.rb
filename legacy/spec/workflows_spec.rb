require "json"
require "tmpdir"
require_relative "legacy_cli"

# rubocop:disable RSpec/MultipleExpectations
RSpec.describe "legacy workflows" do
  include LegacyCli

  let(:worker) { File.expand_path("../examples/worker.rb", __dir__) }

  def polyrun(directory, *arguments, env: {})
    environment = {"POLYRUN_SHARD_INDEX" => nil, "POLYRUN_SHARD_TOTAL" => nil, "POLYRUN_WORKERS" => nil}
    stdout, stderr, status = capture_polyrun(*arguments, env: environment.merge(env), chdir: directory)
    expect(status.exitstatus).to eq(0), stderr
    stdout
  end

  it "builds a path list and plans a shard from that list" do
    Dir.mktmpdir do |directory|
      %w[spec/a_spec.rb spec/z_spec.rb spec/helper.rb].each do |path|
        Dir.mkdir(File.join(directory, "spec")) unless File.directory?(File.join(directory, "spec"))
        File.write(File.join(directory, path), "")
      end
      polyrun(directory, "build-paths", "--paths-file", "paths.txt", "--glob", "spec/*_spec.rb")
      manifest = JSON.parse(polyrun(directory, "plan", "--paths-file", "paths.txt", "--shard", "1", "--total", "2"))
      expect(manifest).to eq("shard_index" => 1, "shard_total" => 2, "strategy" => "round_robin",
        "seed" => nil, "paths" => ["spec/z_spec.rb"])
    end
  end

  it "reports a missing preparation directory once and exits with status 2" do
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "polyrun.yml"), <<~YAML)
        prepare:
          recipe: shell
          rails_root: ./missing-directory
          command: echo unexpected
      YAML

      stdout, stderr, status = capture_polyrun("prepare", chdir: directory)

      expect(status.exitstatus).to eq(2)
      expect(stdout).to be_empty
      expect(stderr.lines.grep(/missing-directory/).length).to eq(1)
    end
  end

  it "balances timing weights and reports the predicted totals" do
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "weights.json"), '{"a":10,"b":{"last_seconds":4},"c":3}')
      manifest = JSON.parse(polyrun(directory, "plan", "--total", "2", "--timing", "weights.json", "c", "b", "a"))
      expect(manifest.values_at("strategy", "paths", "shard_seconds")).to eq(["cost_binpack", ["a"], [10.0, 7.0]])
    end
  end

  it "keeps input order for preserve_order_round_robin" do
    Dir.mktmpdir do |directory|
      manifest = JSON.parse(polyrun(directory, "plan", "--total", "2", "--strategy", "preserve_order_round_robin", "z", "a", "m"))
      expect(manifest["paths"]).to eq(%w[z m])
    end
  end

  it "uses the main gem's rendezvous score for each path" do
    require "digest"

    Dir.mktmpdir do |directory|
      paths = %w[alpha beta gamma delta epsilon]
      manifest = JSON.parse(polyrun(directory, "plan", "--total", "3", "--shard", "1", "--strategy", "hrw",
        "--seed", "legacy", *paths))
      expected = paths.select do |path|
        (0...3).max_by { |index| Digest::SHA256.hexdigest("legacy\n#{path}\n#{index}") } == 1
      end
      expect(manifest["paths"]).to match_array(expected)
    end
  end

  it "splits a matrix shard across local workers with distinct matrix and worker identities" do
    Dir.mktmpdir do |directory|
      script = 'keys = %w[POLYRUN_SHARD_INDEX POLYRUN_SHARD_TOTAL POLYRUN_SHARD_MATRIX_INDEX POLYRUN_SHARD_MATRIX_TOTAL]; puts((keys.map { |key| ENV[key] } + ARGV).join(":"))'
      result = polyrun(directory, "ci-shard-run", "--shard-processes", "2", "d", "c", "b", "a", "--", ruby, "-e", script,
        env: {"POLYRUN_SHARD_INDEX" => "1", "POLYRUN_SHARD_TOTAL" => "2"})
      expect(result.lines.map(&:chomp)).to contain_exactly("0:2:1:2:b", "1:2:1:2:d")
    end
  end

  it "skips a matrix job assigned no paths" do
    Dir.mktmpdir do |directory|
      expect(polyrun(directory, "ci-shard-run", "--shard", "2", "--total", "3", "a", "--", worker)).to eq("")
    end
  end

  it "discovers and loads every Minitest file assigned to a worker" do
    Dir.mktmpdir do |directory|
      Dir.mkdir(File.join(directory, "test"))
      %w[a b].each do |name|
        File.write(File.join(directory, "test", "#{name}_test.rb"), "puts '#{name}'\n")
      end
      expect(polyrun(directory, "parallel-minitest", "--workers", "1").lines.map(&:chomp)).to eq(%w[a b])
    end
  end

  it "forwards test paths to the application's Rails executable" do
    Dir.mktmpdir do |directory|
      Dir.mkdir(File.join(directory, "bin"))
      File.write(File.join(directory, "bin", "rails"), "puts ARGV")
      Dir.mkdir(File.join(directory, "test"))
      File.write(File.join(directory, "test", "widget_test.rb"), 'abort "expected the launcher to receive this path"')

      stdout = polyrun(directory, "parallel-minitest", "--workers", "1")
      expect(stdout.lines.map(&:chomp)).to eq(%w[test test/widget_test.rb])
    end
  end

  it "merges coverage after a successful shard run" do
    Dir.mktmpdir do |directory|
      script = 'require "fileutils"; FileUtils.mkdir_p("coverage"); File.open("coverage/polyrun-fragment-0.json", "w") { |file| file.puts %q({"coverage":{"a.rb":[1]}}) }'
      polyrun(directory, "run-shards", "--merge-coverage", "--", ruby, "-e", script, "--")
      report = File.join(directory, "coverage", "polyrun-merged.json")
      expect(JSON.parse(File.read(report)).dig("coverage", "a.rb", "lines")).to eq([1])
    end
  end

  it "merges scalar and aggregate timings and ranks the slowest files" do
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "one.json"), '{"a":2,"b":1}')
      File.write(File.join(directory, "two.json"), '{"a":{"last_seconds":5,"mean":4,"runs":3,"failures":1}}')
      polyrun(directory, "merge-timing", "-i", "one.json", "-i", "two.json")
      stats = JSON.parse(File.read(File.join(directory, "polyrun_timing.json")))
      expect(stats["a"].values_at("mean", "runs", "failures")).to eq([3.5, 4, 1])
      expect(polyrun(directory, "report-timing", "-i", "polyrun_timing.json", "--top", "1")).to include("a  5.0000")
    end
  end

  it "merges RSpec failures and JSONL rows and emits escaped JUnit attributes" do
    Dir.mktmpdir do |directory|
      examples = [{"status" => "failed", "full_description" => 'a & "b"', "file_path" => "./spec/a.rb",
                   "exception" => {"message" => "x < y"}}, {"status" => "pending", "description" => "later"}]
      File.write(File.join(directory, "rspec.json"), JSON.generate("examples" => examples))
      File.write(File.join(directory, "worker.jsonl"), "{\"message\":\"worker failure\"}\n")
      polyrun(directory, "merge-failures", "-i", "rspec.json", "-i", "worker.jsonl", "--format", "json", "-o", "merged.json")
      failures = JSON.parse(File.read(File.join(directory, "merged.json"))).fetch("failures")
      expect(failures.map { |row| row.fetch("message") }).to eq(["x < y", "worker failure"])

      polyrun(directory, "report-junit", "-i", "rspec.json")
      junit = File.read(File.join(directory, "junit.xml"))
      expect(junit).to include('tests="2"', 'failures="1"', 'skipped="1"', 'name="a &amp; &quot;b&quot;"')
    end
  end

  it "writes LCOV and Cobertura from a SimpleCov result" do
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "fragment.json"), '{"coverage":{"a&b.rb":[null,2,0,"ignored"]}}')
      polyrun(directory, "report-coverage", "-i", "fragment.json", "-o", "reports", "--format", "lcov,cobertura")
      lcov = File.read(File.join(directory, "reports", "polyrun-coverage.lcov"))
      expect(lcov.lines.map(&:chomp)).to include("DA:2,2", "DA:3,0")
      xml = File.read(File.join(directory, "reports", "polyrun-coverage.xml"))
      expect(xml).to include('lines-covered="1"', 'lines-valid="2"', 'filename="a&amp;b.rb"')
    end
  end
end
# rubocop:enable RSpec/MultipleExpectations
