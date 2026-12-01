require "tmpdir"
require_relative "../lib/polyrun/legacy"

RSpec.describe Polyrun::Legacy::ProcessLaunch do
  it "starts a child through the preferred backend and returns its exit status" do
    Dir.mktmpdir do |directory|
      log = File.join(directory, "child.log")
      pid, failure = described_class.start(
        {"POLYRUN_LAUNCH_PROBE" => "1"},
        [RbConfig.ruby, "-e", "warn ENV.fetch('POLYRUN_LAUNCH_PROBE'); puts 'ok'"],
        :log => log # rubocop:disable Style/HashSyntax
      )
      status = Polyrun::Legacy::WorkerWait.wait([[pid, 0, nil, failure]], nil)

      expect(status).to eq(0)
      expect(File.read(log)).to include("1", "ok")
    end
  end

  it "maps a missing executable to exit status 127" do
    pid, failure = described_class.start({}, ["missing-polyrun-legacy-worker", "arg"])
    status = Polyrun::Legacy::WorkerWait.wait([[pid, 0, nil, failure]], nil)

    expect(status).to eq(127)
  end

  it "supports explicit environment overrides and deletions" do
    Dir.mktmpdir do |directory|
      marker = File.join(directory, "env.txt")
      pid, failure = described_class.start(
        {"HOME" => nil, "PROBE_FILE" => marker},
        [RbConfig.ruby, "-e", "File.write(ENV.fetch('PROBE_FILE'), ENV.key?('HOME').to_s)"]
      )
      status = Polyrun::Legacy::WorkerWait.wait([[pid, 0, nil, failure]], nil)

      expect(status).to eq(0)
      expect(File.read(marker)).to eq("false")
    end
  end
end
