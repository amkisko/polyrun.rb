require "spec_helper"
require "timeout"

RSpec.describe Polyrun::Queue::FileStore do
  around do |example|
    previous = ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"]
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "2"
    example.run
  ensure
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = previous
  end

  before do
    skip "requires process fork" unless Process.respond_to?(:fork)
  end

  def child(&operation)
    fork do
      exit!(operation.call)
    rescue => error
      warn error.full_message
      exit!(99)
    end
  end

  def wait_for_children(pids)
    Timeout.timeout(10) do
      pids.map { |pid| Process.wait2(pid).last.exitstatus }
    end
  ensure
    pids.each do |pid|
      next if Process.waitpid(pid, Process::WNOHANG)

      Process.kill("KILL", pid)
      Process.wait(pid)
    rescue Errno::ECHILD
      next
    end
  end

  def interrupt_at(target, side, &operation)
    pid = child do
      allow(File).to receive(:rename).and_wrap_original do |rename, from, to|
        match = File.basename(to) == target
        exit!(42) if match && side == :before
        result = rename.call(from, to)
        exit!(42) if match && side == :after
        result
      end
      operation.call
      98
    end
    expect(wait_for_children([pid])).to eq([42])
  end

  def records(root, file)
    File.readlines(File.join(root, file)).map { |line| JSON.parse(line) }
  end

  [:before, :after].each do |side|
    it "recovers a claim after process exit #{side} publishing the lease" do
      Dir.mktmpdir do |root|
        store = described_class.new(root)
        paths = Array.new(501) { |i| "polku-ä-#{i}" }
        store.init!(paths)
        interrupt_at("leases.json", side) { store.claim!(worker_id: "one", batch_size: 501) }
        expected = (side == :before) ? [501, 0] : [0, 1]
        2.times { expect(described_class.new(root).status.values_at("pending", "leases")).to eq(expected) }
        expect(records(root, "ledger.jsonl").size).to eq(expected.last)
        store.reclaim!(worker_id: "one")
        expect(store.claim!(worker_id: "two", batch_size: 501).fetch("paths")).to eq(paths)
      end
    end
  end

  %w[intent.json leases.json].each do |target|
    it "replays partial acknowledgement and quarantine once after process exit at #{target}" do
      Dir.mktmpdir do |root|
        store = described_class.new(root)
        store.init!(%w[ä ä b b])
        lease = store.claim!(worker_id: "one", batch_size: 4).fetch("lease_id")
        store.ack_paths!(lease_id: lease, worker_id: "one", paths: ["ä"])
        interrupt_at(target, :after) { store.ack_paths!(lease_id: lease, worker_id: "one", paths: ["ä"]) }
        2.times { expect(described_class.new(root).status.values_at("done", "leases")).to eq([2, 1]) }
        interrupt_at(target, :after) { store.reclaim_lease!(lease) }
        2.times { expect(described_class.new(root).status.values_at("pending", "done", "leases")).to eq([1, 2, 0]) }
        expect(records(root, "done.jsonl")).to eq(%w[ä ä])
        expect(records(root, "failed.jsonl").map { |row| row.fetch("path") }).to eq(["b"])
        expect(records(root, "ledger.jsonl").map { |row| row.fetch("paths") })
          .to eq([%w[ä ä b b], ["ä"], ["ä"], ["b"], %w[b b]])
        expect(store.claim!(worker_id: "two", batch_size: 2).fetch("paths")).to eq(["b"])
      end
    end
  end

  def race(store, lease)
    reader, writer = IO.pipe
    pids = [:ack, :reclaim].map do |action|
      child do
        writer.close
        reader.read(1)
        if action == :reclaim
          store.reclaim_lease!(lease)
        else
          begin
            store.ack!(worker_id: "one", lease_id: lease)
            1
          rescue Polyrun::Error => error
            raise unless error.message.include?("unknown lease")
            0
          end
        end
      end
    end
    writer.write("xx")
    wait_for_children(pids)
  ensure
    reader.close
    writer.close
  end

  it "serializes competing acknowledgement and reclaim from separate processes" do
    Dir.mktmpdir do |root|
      store = described_class.new(root)
      store.init!(["a"])
      lease = store.claim!(worker_id: "one", batch_size: 1).fetch("lease_id")
      result = race(store, lease)
      expect(result).to eq([1, 0]).or eq([0, 1])
      expect(store.status.values_at("done", "pending")).to eq(result)
      if result.last == 1
        replacement = store.claim!(worker_id: "two", batch_size: 1).fetch("lease_id")
        expect { store.ack!(worker_id: "one", lease_id: lease) }.to raise_error(Polyrun::Error)
        store.ack!(worker_id: "two", lease_id: replacement)
      end
      expect(records(root, "done.jsonl")).to eq(["a"])
      expect(store.status).to eq("pending" => 0, "leases" => 0, "done" => 1)
    end
  end
end
