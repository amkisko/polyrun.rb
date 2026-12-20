require "spec_helper"

RSpec.describe Polyrun::Queue::FileStore do
  around do |example|
    previous = ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"]
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "2"
    example.run
  ensure
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = previous
  end

  def lease(store, size = 1)
    store.claim!(worker_id: "one", batch_size: size).fetch("lease_id").tap { |id| expect(id).not_to be_nil }
  end

  def records(root, name)
    expect_success { File.readlines(File.join(root, name)) }.map { |line| JSON.parse(line) }
  end

  %i[missing stale].each do |fault|
    it "keeps the active lease if a committed counter snapshot is #{fault}" do
      Dir.mktmpdir do |root|
        store = described_class.new(root)
        store.init!(%w[ä b])
        store.reclaim_lease!(lease(store))
        current = lease(store)
        file = File.join(root, "path_attempts.json")
        original = File.read(file)
        (fault == :missing) ? File.unlink(file) : File.write(file, JSON.generate("b" => 1))
        expect { store.ack!(worker_id: "one", lease_id: current) }.to raise_error(Polyrun::Error, /attempts/)
        expect { described_class.new(root).reclaim_lease!(current) }.to raise_error(Polyrun::Error, /attempts/)
        File.write(file, original)
        expect(store.reclaim_lease!(current)).to eq(1)
        expect(records(root, "failed.jsonl").map { |row| row.values_at("path", "attempts") }).to eq([["ä", 2]])
        expect(store.claim!(worker_id: "next", batch_size: 2).fetch("paths")).to eq(["b"])
      end
    end
  end

  def interrupt_at(target)
    allow(File).to receive(:rename).and_wrap_original do |rename, source, destination|
      result = rename.call(source, destination)
      raise Errno::EIO if File.basename(destination) == target

      result
    end
    expect { yield }.to raise_error(Errno::EIO)
    allow(File).to receive(:rename).and_call_original
  end

  it "can finish unrelated work when a new retry snapshot cannot be written" do
    Dir.mktmpdir do |root|
      store = described_class.new(root)
      store.init!(%w[a b])
      2.times { store.reclaim_lease!(lease(store)) }
      current = lease(store)
      allow(File).to receive(:rename).and_wrap_original do |rename, source, destination|
        raise Errno::ENOSPC if File.basename(destination) == "path_attempts.json"

        rename.call(source, destination)
      end
      expect(expect_success { store.ack!(worker_id: "one", lease_id: current) }).to be(true)
      expect(described_class.new(root).status).to eq("pending" => 0, "leases" => 0, "done" => 1)
      expect(records(root, "done.jsonl")).to eq(["b"])
      expect(records(root, "failed.jsonl").first.values_at("path", "attempts")).to eq(["a", 2])
    end
  end

  def alter(intent, fault)
    expect(intent).to have_key("failed")
    case fault
    when :counter then intent.fetch("attempts")["ä"] = 1
    when :worker then intent.fetch("failed").last.first["worker_id"] = "other"
    when :failure then intent.fetch("failed").last.first["attempts"] = 4
    when :ledger then intent.fetch("ledger").last.first["attempts"] = 4
    when :numeric then intent.fetch("failed").last.first["attempts"] = 2.0
    end
  end

  %i[counter worker failure ledger numeric].each do |fault|
    it "rejects a conflicting #{fault} before replaying a mixed reclaim" do
      Dir.mktmpdir do |root|
        store = described_class.new(root)
        store.init!(%w[ä ä ä b])
        current = lease(store, 4)
        interrupt_at("intent.json") { store.reclaim_lease!(current) }
        journal = File.join(root, "intent.json")
        original = File.read(journal)
        intent = JSON.parse(original)
        alter(intent, fault)
        File.write(journal, JSON.generate(intent))
        2.times { expect { described_class.new(root).status }.to raise_error(Polyrun::Error, /intent/) }
        expect(File).not_to exist(File.join(root, "failed.jsonl"))
        File.write(journal, original)
        check_replay(root)
      end
    end
  end

  def check_replay(root)
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "7"
    2.times do
      expect(expect_success { described_class.new(root).status }).to eq("leases" => 0, "pending" => 2, "done" => 0)
      outcomes = records(root, "failed.jsonl").map { |row| row.values_at("path", "worker_id", "attempts") }
      expect(outcomes).to eq([["ä", "one", 2], ["ä", "one", 3]])
    end
    finish_replay(root)
  end

  def finish_replay(root)
    store = described_class.new(root)
    claim = store.claim!(worker_id: "next", batch_size: 4)
    expect(claim.fetch("paths")).to eq(%w[ä b])
    store.ack!(worker_id: "next", lease_id: claim.fetch("lease_id"))
    expect(records(root, "done.jsonl")).to eq(%w[ä b])
    expect(JSON.parse(File.read(File.join(root, "path_attempts.json")))).to eq({})
  end

  it "replays an already published retry snapshot once after the limit changes" do
    Dir.mktmpdir do |root|
      store = described_class.new(root)
      store.init!(%w[ä ä ä b])
      current = lease(store, 4)
      interrupt_at("path_attempts.json") { store.reclaim_lease!(current) }
      expect(JSON.parse(File.read(File.join(root, "path_attempts.json")))).to eq("ä" => 3, "b" => 1)
      check_replay(root)
    end
  end

  it "requires the original counters before replaying an unrelated acknowledgement" do
    Dir.mktmpdir do |root|
      store = described_class.new(root)
      store.init!(%w[a b])
      2.times { store.reclaim_lease!(lease(store)) }
      current = lease(store)
      interrupt_at("intent.json") { store.ack!(worker_id: "one", lease_id: current) }
      file = File.join(root, "path_attempts.json")
      original = File.read(file)
      File.unlink(file)
      expect { described_class.new(root).status }.to raise_error(Polyrun::Error, /intent/)
      expect(File).not_to exist(File.join(root, "done.jsonl"))
      File.write(file, original)
      2.times { expect(described_class.new(root).status.fetch("done")).to eq(1) }
      expect(records(root, "done.jsonl")).to eq(["b"])
    end
  end

  it "uses the latest count when another process replaces an equally sized snapshot" do
    skip "requires process fork" unless Process.respond_to?(:fork)

    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "3"
    Dir.mktmpdir do |root|
      store = described_class.new(root)
      store.init!(%w[a b])
      store.reclaim_lease!(lease(store))
      active = lease(store)
      store.ack!(worker_id: "one", lease_id: lease(store))
      child = fork do
        exit!((described_class.new(root).reclaim_lease!(active) == 1) ? 0 : 1)
      rescue => error
        warn error.full_message
        exit! 99
      end
      expect(Process.wait2(child).last).to be_success
      store.reclaim_lease!(lease(store))
      expect(store.status).to eq("pending" => 0, "leases" => 0, "done" => 1)
      expect(records(root, "failed.jsonl").first.values_at("path", "attempts")).to eq(["a", 3])
    end
  end
end
