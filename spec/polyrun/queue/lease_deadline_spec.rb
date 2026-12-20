require "spec_helper"

RSpec.describe Polyrun::Queue::FileStore do
  it "uses a single cutoff for leases with identical deadlines in the same scan" do
    Dir.mktmpdir do |root|
      store = described_class.new(root)
      store.init!(%w[a b])
      start = Time.utc(2026, 1, 1)
      allow(Time).to receive(:now).and_return(start)
      2.times { store.claim!(worker_id: "one", batch_size: 1) }
      allow(Time).to receive(:now).and_return(start + 0.25, start + 0.75)
      expect(expect_success { store.reclaim!(older_than: 0.5) }).to eq(0)
      expect(store.reclaim!(older_than: 0.5)).to eq(2)
    end
  end

  it "refuses automatic recovery when elapsed time cannot be established" do
    Dir.mktmpdir do |root|
      store = described_class.new(root)
      store.init!(%w[a b])
      2.times { store.claim!(worker_id: "one", batch_size: 1) }
      path = File.join(root, "leases.json")
      leases = JSON.parse(File.read(path))
      leases.values.last["heartbeat_at"] = "broken"
      File.write(path, JSON.generate(leases))
      expect(store.status(detailed: true)["lease_details"].last["age_seconds"]).to be_nil
      expect { store.reclaim!(older_than: 0) }.to raise_error(Polyrun::Error, /timestamp/)
      expect(store.status).to eq("pending" => 0, "leases" => 2, "done" => 0)
      expect(store.reclaim!(worker_id: "one")).to eq(2)
    end
  end

  [:claim, :heartbeat].each do |source|
    it "keeps the lease for a full timeout after a fractional-second #{source}" do
      Dir.mktmpdir do |root|
        store = described_class.new(root)
        store.init!(["a"])
        start = Time.utc(2026, 1, 1, 0, 0, 0, 875_000)
        now = (source == :claim) ? start : start - 60
        allow(Time).to receive(:now) { now.dup }
        original = store.claim!(worker_id: "one", batch_size: 1).fetch("lease_id")
        now = start
        store.heartbeat!(worker_id: "one", lease_id: original) if source == :heartbeat

        now = start + Rational(3, 8)
        expect(expect_success { described_class.new(root).reclaim!(older_than: 0.5) }).to eq(0)
        expect(store.status(detailed: true).fetch("lease_details").first.fetch("age_seconds")).to eq(0.4)
        now = start + Rational(1, 2)
        expect(store.reclaim!(worker_id: "two", older_than: 0.5)).to eq(0)
        expect(store.reclaim!(worker_id: "one", older_than: 0.5)).to eq(1)
        replacement = store.claim!(worker_id: "one", batch_size: 1).fetch("lease_id").tap { |id| expect(id).not_to be_nil }
        expect { store.ack!(worker_id: "one", lease_id: original) }.to raise_error(Polyrun::Error)
        expect { store.heartbeat!(worker_id: "one", lease_id: original) }.to raise_error(Polyrun::Error)
        store.ack!(worker_id: "one", lease_id: replacement)
        expect(store.status).to eq("pending" => 0, "leases" => 0, "done" => 1)
      end
    end
  end
end
