require "json"
require "tmpdir"
require_relative "legacy_cli"

# rubocop:disable RSpec/MultipleExpectations
RSpec.describe "legacy configuration and preparation" do
  include LegacyCli

  def polyrun(directory, *arguments)
    environment = {"POLYRUN_CONFIG" => nil, "POLYRUN_WORKERS" => nil, "POLYRUN_SUITE" => nil}
    capture_polyrun(*arguments, env: environment, chdir: directory)
  end

  it "reads YAML and applies a named suite to commands and effective settings" do
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "custom.yml"), <<~YAML)
        workers: 4
        partition:
          strategy: round_robin
        suites:
          smoke:
            workers: 2
            partition:
              strategy: preserve_order_round_robin
              paths_file: paths.txt
      YAML
      File.write(File.join(directory, "paths.txt"), "z\na\nm\n")

      stdout, stderr, status = polyrun(directory, "-c", "custom.yml", "--suite", "smoke", "plan", "--total", "2")
      expect(status.exitstatus).to eq(0), stderr
      expect(JSON.parse(stdout).fetch("paths")).to eq(%w[z m])
      stdout, stderr, status = polyrun(directory, "-c", "custom.yml", "--suite", "smoke", "config", "workers")
      expect(status.exitstatus).to eq(0), stderr
      expect(stdout.strip).to eq("2")
    end
  end

  it "rejects a custom YAML tag and reports the config path" do
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "polyrun.yml"), "workers: !custom 4\n")

      _, stderr, status = polyrun(directory, "validate")
      expect(status.exitstatus).to eq(1)
      expect(stderr).to include("polyrun.yml")
    end
  end

  it "runs configured shell preparation and explicit hook phases" do
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "polyrun.yml"), <<~YAML)
        prepare:
          recipe: shell
          env:
            NAME: legacy
          commands:
            - 'printf "%s" "$NAME" > ready'
        hooks:
          before_shard: 'printf "%s" "$POLYRUN_SHARD_INDEX" > shard'
      YAML

      stdout, stderr, status = polyrun(directory, "prepare", "--dry-run")
      expect(status.exitstatus).to eq(0), stderr
      expect(JSON.parse(stdout).fetch("executed")).to be(false)
      expect(File.exist?(File.join(directory, "ready"))).to be(false)

      stdout, stderr, status = polyrun(directory, "prepare")
      expect(status.exitstatus).to eq(0), stderr
      expect(JSON.parse(stdout).fetch("executed")).to be(true)
      expect(File.read(File.join(directory, "ready"))).to eq("legacy")

      _, stderr, status = polyrun(directory, "hook", "run", "before_shard", "--shard", "1", "--total", "2")
      expect(status.exitstatus).to eq(0), stderr
      expect(File.read(File.join(directory, "shard"))).to eq("1")
    end
  end

  it "prepares once before the start command runs the selected suite" do
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "polyrun.yml"), <<~YAML)
        partition:
          suite: minitest
        prepare:
          recipe: shell
          command: 'printf ready > setup'
      YAML
      Dir.mkdir(File.join(directory, "test"))
      File.write(File.join(directory, "test", "setup_test.rb"), 'puts File.read("setup")')

      stdout, stderr, status = polyrun(directory, "start")
      expect(status.exitstatus).to eq(0), stderr
      expect(stdout.strip).to eq("ready")
    end
  end
end
# rubocop:enable RSpec/MultipleExpectations
