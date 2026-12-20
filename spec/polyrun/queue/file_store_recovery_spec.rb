require "spec_helper"
require "json"

RSpec.describe Polyrun::Queue::FileStore do
  def interrupt_rename(name, after: false)
    allow(File).to receive(:rename).and_wrap_original do |operation, source, destination|
      if File.basename(destination) == name
        operation.call(source, destination) if after
        name = nil
        raise Errno::EIO
      end
      operation.call(source, destination)
    end
  end

  it "records a claim once when the worker loses the reply after lease publication" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      store.init!(%w[a b])
      interrupt_rename("leases.json", after: true)
      expect { store.claim!(worker_id: "one", batch_size: 1) }.to raise_error(Errno::EIO)
      2.times { expect(described_class.new(dir).status["leases"]).to eq(1) }
      records = File.readlines(File.join(dir, "ledger.jsonl")).map { |line| JSON.parse(line) }
      expect(records.map { |row| row.fetch("paths") }).to eq([["a"]])
      expect(store.reclaim!(worker_id: "one")).to eq(1)
      expect(store.claim!(worker_id: "two", batch_size: 2)["paths"]).to eq(%w[a b])
    end
  end

  it "stops before publishing an acknowledgement if the ledger conflicts on replay" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      store.init!(%w[a b])
      lease = store.claim!(worker_id: "one", batch_size: 1)
      interrupt_rename("intent.json", after: true)
      expect { store.ack!(lease_id: lease["lease_id"], worker_id: "one") }.to raise_error(Errno::EIO)
      ledger = File.join(dir, "ledger.jsonl")
      original = File.read(ledger)
      File.open(ledger, "a") { |file| file.puts("{}") }
      2.times { expect { described_class.new(dir).status }.to raise_error(Polyrun::Error, /log/) }
      expect(File).not_to exist(File.join(dir, "done.jsonl"))
      File.write(ledger, original)
      expect(store.status).to eq("pending" => 1, "leases" => 0, "done" => 1)
    end
  end

  it "does not overwrite conflicting completion evidence during recovery" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      store.init!(["a"])
      lease = store.claim!(worker_id: "one", batch_size: 1)
      interrupt_rename("queue.json")
      expect { store.ack!(lease_id: lease["lease_id"], worker_id: "one") }.to raise_error(Errno::EIO)
      done = File.join(dir, "done.jsonl")
      File.write(done, JSON.generate("b") + "\n")
      expect { store.status }.to raise_error(Polyrun::Error, /log/)
      expect(JSON.parse(File.read(done))).to eq("b")
    end
  end

  it "rejects a second initialization over remnants of a failed queue" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      interrupt_rename("queue.json")
      expect { store.init!(%w[a b]) }.to raise_error(Errno::EIO)
      expect { store.init!(["c"]) }.to raise_error(Polyrun::Error, /already exists/)
    end
  end

  it "quarantines only once if reclaim stops before removing the lease" do
    old = ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"]
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "1"
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      store.init!(["a"])
      store.claim!(worker_id: "one", batch_size: 1)
      interrupt_rename("leases.json")
      expect { store.reclaim!(worker_id: "one") }.to raise_error(Errno::EIO)
      expect(described_class.new(dir).status["leases"]).to eq(0)
      expect(File.readlines(File.join(dir, "failed.jsonl")).map { |line| JSON.parse(line)["path"] }).to eq(["a"])
      expect(store.claim!(worker_id: "two", batch_size: 1)["paths"]).to be_empty
    end
  ensure
    old.nil? ? ENV.delete("POLYRUN_QUEUE_MAX_ATTEMPTS") : ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = old
  end

  it "keeps the original order when a multi-chunk claim cannot record its intent" do
    stub_const("Polyrun::Queue::FileStore::CHUNK_SIZE", 2)
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      store.init!(%w[a b c d])
      interrupt_rename("intent.json")
      expect { store.claim!(worker_id: "one", batch_size: 3) }.to raise_error(Errno::EIO)
      expect(described_class.new(dir).claim!(worker_id: "two", batch_size: 4)["paths"]).to eq(%w[a b c d])
    end
  end

  it "restores unfinished claims even when the pending count has not changed yet" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      store.init!(%w[a b])
      interrupt_rename("queue.json")
      expect { store.claim!(worker_id: "one", batch_size: 1) }.to raise_error(Errno::EIO)
      expect(described_class.new(dir).status).to eq("pending" => 2, "leases" => 0, "done" => 0)
      expect(store.claim!(worker_id: "two", batch_size: 2)["paths"]).to eq(%w[a b])
    end
  end

  [false, true].each do |after|
    it "completes partial ack once when interrupted #{after ? "after" : "before"} lease publication" do
      Dir.mktmpdir do |dir|
        store = described_class.new(dir)
        store.init!(%w[a b c])
        lease = store.claim!(worker_id: "one", batch_size: 3)["lease_id"]
        store.ack_paths!(lease_id: lease, worker_id: "one", paths: ["a"])
        interrupt_rename("leases.json", after: after)
        expect { store.ack_paths!(lease_id: lease, worker_id: "one", paths: ["b"]) }.to raise_error(Errno::EIO)
        2.times { expect(described_class.new(dir).status["done"]).to eq(2) }
        store.ack!(lease_id: lease, worker_id: "one")
        expect(File.readlines(File.join(dir, "done.jsonl")).map { |line| JSON.parse(line) }).to eq(%w[a b c])
      end
    end
  end

  it "recovers a reclaimed lease after the lease file was replaced" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      store.init!(%w[a b])
      lease = store.claim!(worker_id: "one", batch_size: 1)["lease_id"]
      interrupt_rename("leases.json", after: true)
      expect { store.reclaim_lease!(lease) }.to raise_error(Errno::EIO)
      expect(described_class.new(dir).claim!(worker_id: "two", batch_size: 2)["paths"]).to eq(%w[a b])
    end
  end

  it "replays a worker reclaim once across leases without losing the next worker's lease" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      store.init!(%w[a b c d])
      2.times { store.claim!(worker_id: "one", batch_size: 1) }
      other = store.claim!(worker_id: "two", batch_size: 1)
      interrupt_rename("leases.json")
      expect { store.reclaim!(worker_id: "one") }.to raise_error(Errno::EIO)
      expect(described_class.new(dir).status).to eq("pending" => 3, "leases" => 1, "done" => 0)
      store.ack!(lease_id: other["lease_id"], worker_id: "two")
      expect(store.claim!(worker_id: "three", batch_size: 4)["paths"]).to eq(%w[b a d])
    end
  end

  it "preserves unreadable recovery evidence and refuses to continue" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      store.init!(["a"])
      File.write(File.join(dir, "intent.json"), "{")
      2.times { expect { store.status }.to raise_error(Polyrun::Error, /intent/) }
    end
  end

  it "recovers a claim intent by returning paths to pending" do
    Dir.mktmpdir do |dir|
      s = described_class.new(dir)
      s.init!(%w[a b])
      File.write(
        File.join(dir, "intent.json"),
        JSON.generate("op" => "claim", "lease_id" => "dead-lease", "worker_id" => "w1", "paths" => %w[a])
      )
      # Simulate pending already drained for path a (crash after take, before lease write).
      meta = JSON.parse(File.read(File.join(dir, "queue.json")))
      meta["pending_count"] = 1
      File.write(File.join(dir, "queue.json"), JSON.generate(meta))
      File.write(File.join(dir, "pending", "000001.json"), JSON.generate(%w[b]))
      interrupt_rename("queue.json")
      expect { s.status }.to raise_error(Errno::EIO)
      st = described_class.new(dir).status
      expect(st["pending"]).to eq(2)
      expect(File).not_to exist(File.join(dir, "intent.json"))
    end
  end

  it "quarantines paths after POLYRUN_QUEUE_MAX_ATTEMPTS reclaims" do
    old = ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"]
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "2"
    Dir.mktmpdir do |dir|
      s = described_class.new(dir)
      s.init!(%w[poison.rb])
      2.times do
        r = s.claim!(worker_id: "w1", batch_size: 1)
        s.reclaim_lease!(r["lease_id"])
      end
      expect(s.status["pending"]).to eq(0)
      expect(s.status["leases"]).to eq(0)
      failed = File.readlines(File.join(dir, "failed.jsonl")).map { |line| JSON.parse(line) }
      expect(failed.size).to eq(1)
      expect(failed.first["path"]).to eq("poison.rb")
    end
  ensure
    old.nil? ? ENV.delete("POLYRUN_QUEUE_MAX_ATTEMPTS") : ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = old
  end
end
