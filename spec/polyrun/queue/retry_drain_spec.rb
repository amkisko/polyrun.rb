require "spec_helper"

RSpec.describe Polyrun::Queue::FileStore do
  around do |example|
    previous = ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"]
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "2"
    Dir.mktmpdir do |root|
      @root = root
      example.run
    end
  ensure
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = previous
  end

  def store
    described_class.new(@root)
  end

  def lease(worker, size = 1)
    store.claim!(worker_id: worker, batch_size: size).fetch("lease_id").tap { |id| expect(id).not_to be_nil }
  end

  def rows(name)
    file = File.join(@root, name)
    File.exist?(file) ? File.readlines(file).map { |line| JSON.parse(line) } : []
  end

  def cut(target = "intent.json")
    allow(File).to receive(:rename).and_wrap_original do |rename, source, destination|
      result = rename.call(source, destination)
      raise Errno::EIO if File.basename(destination) == target

      result
    end
    expect { yield }.to raise_error(Errno::EIO)
    allow(File).to receive(:rename).and_call_original
  end

  def prime_retries
    store.init!(%w[prior ä b c d ä])
    store.ack!(worker_id: "prior", lease_id: lease("prior"))
    store.reclaim_lease!(lease("lost", 4))
  end

  it "acknowledges part of a retry batch without replacing every counter" do
    prime_retries
    current = lease("first", 2)
    allow(File).to receive(:rename).and_wrap_original do |rename, source, destination|
      raise Errno::ENOSPC if File.basename(destination) == "path_attempts.json"

      rename.call(source, destination)
    end
    expect(expect_success { store.ack_paths!(lease_id: current, worker_id: "first", paths: ["ä"]) }).to be(true)
    allow(File).to receive(:rename).and_call_original
    expect(store.reclaim_lease!(current)).to eq(1)
    expect(rows("failed.jsonl").first.values_at("path", "attempts")).to eq(["b", 2])
    expect(store.reclaim_lease!(lease("second", 3))).to eq(3)
    expect(store.claim!(worker_id: "last", batch_size: 4).fetch("paths")).to eq(["ä"])
    expect(rows("failed.jsonl").map { |row| row.fetch("path") }).to eq(%w[b c d])
  end

  it "rejects a changed completion suffix before recovering a second retry" do
    prime_retries
    expect { store.ack!(worker_id: "first", lease_id: lease("first")) }.not_to raise_error
    current = lease("second")
    path = File.join(@root, "done.jsonl")
    original = File.read(path)
    File.write(path, original.sub("ä", "ö"))
    expect { store.reclaim_lease!(current) }.to raise_error(Polyrun::Error, /attempts/)
    File.write(path, original)
    expect(store.reclaim_lease!(current)).to eq(1)
    expect(rows("failed.jsonl").first.fetch("path")).to eq("b")
  end

  it "refuses an incomplete checkpoint even if both the snapshot and its checksum disappear" do
    prime_retries
    expect { store.ack!(worker_id: "first", lease_id: lease("first")) }.not_to raise_error
    current = lease("second")
    file = File.join(@root, "queue.json")
    metadata = JSON.parse(File.read(file))
    File.write(file, JSON.generate(metadata.except("attempts_crc32")))
    File.unlink(File.join(@root, "path_attempts.json"))
    expect { store.reclaim_lease!(current) }.to raise_error(Polyrun::Error)
    expect(rows("failed.jsonl")).to be_empty
  end

  %w[intent.json queue.json leases.json].each do |target|
    it "recovers the exact cleared counters when interrupted at #{target}" do
      prime_retries
      current = lease("first")
      cut(target) { store.ack!(worker_id: "first", lease_id: current) }
      2.times { expect(store.status.fetch("done")).to eq(2) }
      expect(rows("done.jsonl")).to eq(%w[prior ä])
      expect(store.reclaim_lease!(lease("second", 4))).to eq(4)
      expect(rows("failed.jsonl").map { |row| row.fetch("path") }).to eq(%w[b c d])
      expect(store.claim!(worker_id: "last", batch_size: 4).fetch("paths")).to eq(["ä"])
    end
  end

  it "reconstructs the checksum when only a UTF-8 prefix reached the completion log" do
    prime_retries
    current = lease("first", 2)
    expect { store.ack_paths!(lease_id: current, worker_id: "first", paths: ["b"]) }.not_to raise_error
    cut { store.ack!(worker_id: "first", lease_id: current) }
    partial = JSON.generate("ä").byteslice(0, 2)
    File.open(File.join(@root, "done.jsonl"), "ab") { |file| file.write(partial) }
    2.times { expect(store.status.fetch("done")).to eq(3) }
    expect(rows("done.jsonl")).to eq(%w[prior b ä])
    expect(store.reclaim_lease!(lease("second", 3))).to eq(3)
    expect(rows("failed.jsonl").map { |row| row.fetch("path") }).to eq(%w[c d])
    expect(store.claim!(worker_id: "last", batch_size: 4).fetch("paths")).to eq(["ä"])
  end

  %i[ack reclaim].permutation.each do |order|
    it "respects the shared counter across interrupted #{order.join(" then ")} on different leases" do
      store.init!(%w[x y x])
      store.reclaim_lease!(lease("prime"))
      first = lease("first", 2)
      second = lease("second")
      operations = {
        ack: -> { store.ack_paths!(lease_id: first, worker_id: "first", paths: ["x"]) },
        reclaim: -> { store.reclaim_lease!(second) }
      }
      order.each do |action|
        cut(&operations.fetch(action))
        ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "8"
        2.times { expect_success { store.status } }
        ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "2"
      end
      store.ack!(worker_id: "first", lease_id: first)
      failed = (order.first == :reclaim)
      expect(rows("failed.jsonl").map { |row| row.values_at("path", "worker_id", "attempts") })
        .to eq(failed ? [["x", "second", 2]] : [])
      expect(rows("done.jsonl")).to eq(%w[x y])
      expect(store.claim!(worker_id: "next", batch_size: 2).fetch("paths")).to eq(failed ? [] : ["x"])
    end
  end

  %w[worker path].each do |field|
    it "refuses a matched failure and ledger entry assigned to the wrong #{field}" do
      store.init!(%w[x x y y])
      lease("one", 2)
      lease("two", 2)
      cut { store.reclaim!(older_than: 0) }
      journal = File.join(@root, "intent.json")
      original = File.read(journal)
      intent = JSON.parse(original)
      expect(intent).to have_key("failed")
      outcomes = intent.fetch("failed").last
      entries = intent.fetch("ledger").last.select { |entry| entry.key?("POISON") }
      if field == "worker"
        outcomes.first["worker_id"] = entries.first["POISON"] = "one"
      else
        outcomes.first["path"], outcomes.last["path"] = outcomes.last["path"], outcomes.first["path"]
        entries.first["paths"], entries.last["paths"] = entries.last["paths"], entries.first["paths"]
      end
      File.write(journal, JSON.generate(intent))
      expect { store.status }.to raise_error(Polyrun::Error, /intent/)
      expect(rows("failed.jsonl")).to be_empty
      File.write(journal, original)
      expect(expect_success { store.status }).to eq("pending" => 2, "leases" => 0, "done" => 0)
      expect(rows("failed.jsonl").map { |row| row.values_at("path", "worker_id") }).to eq([%w[y two], %w[x one]])
    end
  end
end
