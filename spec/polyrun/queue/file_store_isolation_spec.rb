require "spec_helper"
require "tmpdir"

RSpec.describe Polyrun::Queue::FileStore do
  it "refuses an empty claim when a pending chunk contradicts a zero count" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      store.init!(%w[a b])
      path = File.join(dir, "queue.json")
      original = File.read(path)
      File.write(path, JSON.generate(JSON.parse(original).merge("pending_count" => 0)))
      expect { store.claim!(worker_id: "one", batch_size: 1) }.to raise_error(Polyrun::Error, /pending_count/)
      File.write(path, original)
      expect(store.claim!(worker_id: "one", batch_size: 2).fetch("paths")).to eq(%w[a b])
    end
  end

  it "refuses incomplete recovery records before changing unrelated work" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      store.init!(%w[a b])
      store.claim!(worker_id: "one", batch_size: 1)
      intent = File.join(dir, "intent.json")
      File.write(intent, JSON.generate("op" => "commit", "meta" => {}, "leases" => {}, "chunks" => {}))
      expect { store.status }.to raise_error(Polyrun::Error, /intent/)
      File.unlink(intent)
      expect(store.status).to eq("pending" => 1, "leases" => 1, "done" => 0)
    end
  end

  it "keeps a lease when retry counts are unreadable" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      store.init!(["a"])
      lease = store.claim!(worker_id: "one", batch_size: 1)
      File.write(File.join(dir, "path_attempts.json"), "{")
      expect { store.reclaim_lease!(lease["lease_id"]) }.to raise_error(Polyrun::Error, /attempts/)
      expect(store.status).to eq("pending" => 0, "leases" => 1, "done" => 0)
    end
  end

  it "does not replace a queue initialized while another producer is enumerating paths" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      items = Enumerator.new do |stream|
        described_class.new(dir).init!(["first"])
        stream << "second"
      end
      expect { store.init!(items) }.to raise_error(Polyrun::Error, /already exists/)
      expect(store.claim!(worker_id: "one", batch_size: 1)["paths"]).to eq(["first"])
    end
  end

  it "treats a queue directory as a literal name" do
    Dir.mktmpdir do |dir|
      first = described_class.new(File.join(dir, "run[1]"))
      second = described_class.new(File.join(dir, "run1"))
      first.init!(["a"])
      second.init!(["b"])
      expect(first.claim!(worker_id: "one", batch_size: 1)["paths"]).to eq(["a"])
      expect(second.claim!(worker_id: "two", batch_size: 1)["paths"]).to eq(["b"])
    end
  end

  it "acknowledges each occurrence at most once" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      store.init!(%w[a a b])
      lease = store.claim!(worker_id: "one", batch_size: 3)["lease_id"]
      expect { store.ack_paths!(lease_id: lease, worker_id: "one", paths: %w[b b]) }.to raise_error(Polyrun::Error)
      store.ack_paths!(lease_id: lease, worker_id: "one", paths: ["a"])
      expect(store.reclaim_lease!(lease)).to eq(2)
      expect(store.claim!(worker_id: "two", batch_size: 2)["paths"]).to eq(%w[a b])
      expect(store.status["done"]).to eq(1)
    end
  end
end
