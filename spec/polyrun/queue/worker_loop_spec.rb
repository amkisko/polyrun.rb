require "spec_helper"
require "polyrun/queue/worker_loop"
require "polyrun/queue/file_store"

RSpec.describe Polyrun::Queue::WorkerLoop do
  describe ".run" do
    it "keeps the original exit code and counts a failed claim once across successful retries" do
      Dir.mktmpdir do |dir|
        store = Polyrun::Queue::FileStore.new(dir)
        store.init!(%w[a b c d])
        script = "exit(ARGV == %w[c d] ? 7 : 0)"
        result = described_class.run(store: store, worker_id: "one", batch: 2,
          cmd: [RbConfig.ruby, "-e", script], on_failure: "exit")
        expect(result).to eq(ok: 1, fail: 1, exit_code: 7)
        expect(store.status).to eq("pending" => 0, "leases" => 0, "done" => 4)
      end
    end

    it "keeps the original result when a diagnostic fails with a different code" do
      Dir.mktmpdir do |dir|
        store = Polyrun::Queue::FileStore.new(dir)
        store.init!(%w[a b])
        script = 'exit 7 if ARGV.size == 2; exit(ARGV == ["b"] ? 3 : 0)'
        result = described_class.run(store: store, worker_id: "one", batch: 2,
          cmd: [RbConfig.ruby, "-e", script], on_failure: "requeue")
        expect(result).to eq(ok: 0, fail: 1, exit_code: 7)
        expect(store.claim!(worker_id: "two", batch_size: 2).fetch("paths")).to eq(["b"])
      end
    end

    it "acks successful batches until the queue is empty" do
      Dir.mktmpdir do |dir|
        store = Polyrun::Queue::FileStore.new(dir)
        store.init!(%w[a.rb b.rb c.rb])
        result = described_class.run(
          store: store,
          worker_id: "w1",
          batch: 2,
          cmd: [RbConfig.ruby, "-e", "exit 0"],
          on_failure: "exit"
        )
        expect(result).to eq(ok: 2, fail: 0, exit_code: 0)
        expect(store.status["pending"]).to eq(0)
        expect(store.status["done"]).to eq(3)
      end
    end

    it "returns non-zero exit code when a batch fails with on_failure exit" do
      Dir.mktmpdir do |dir|
        store = Polyrun::Queue::FileStore.new(dir)
        store.init!(%w[ok.rb fail.rb])
        script = 'exit(ARGV.any? { |p| File.basename(p).include?("fail") } ? 1 : 0)'
        result = described_class.run(
          store: store,
          worker_id: "w1",
          batch: 1,
          cmd: [RbConfig.ruby, "-e", script],
          on_failure: "exit"
        )
        expect(result[:exit_code]).to eq(1)
        expect(result[:fail]).to eq(1)
        expect(store.status["done"]).to eq(1)
        expect(store.status["leases"]).to eq(1)
      end
    end

    it "acks passing paths when a multi-path batch fails then isolates" do
      Dir.mktmpdir do |dir|
        store = Polyrun::Queue::FileStore.new(dir)
        store.init!(%w[ok.rb fail.rb])
        # Fail only when both paths are passed together; succeed on single-path re-runs for ok.rb.
        script = <<~RUBY
          names = ARGV.map { |p| File.basename(p) }
          exit 1 if names.size > 1
          exit(names.any? { |n| n.include?("fail") } ? 1 : 0)
        RUBY
        result = described_class.run(
          store: store,
          worker_id: "w1",
          batch: 2,
          cmd: [RbConfig.ruby, "-e", script],
          on_failure: "exit"
        )
        expect(result[:exit_code]).to eq(1)
        expect(store.status["done"]).to eq(1)
        expect(store.status["leases"]).to eq(1)
        details = store.status(detailed: true)["lease_details"]
        expect(details.first["paths_count"]).to eq(1)
      end
    end

    it "reclaims the lease and stops when on_failure is requeue" do
      Dir.mktmpdir do |dir|
        store = Polyrun::Queue::FileStore.new(dir)
        store.init!(%w[fail.rb])
        result = described_class.run(
          store: store,
          worker_id: "w1",
          batch: 1,
          cmd: [RbConfig.ruby, "-e", "exit 1"],
          on_failure: "requeue"
        )
        expect(result).to eq(ok: 0, fail: 1, exit_code: 1)
        expect(store.status["pending"]).to eq(1)
        expect(store.status["leases"]).to eq(0)
      end
    end

    it "returns exit code 2 on Polyrun::Error" do
      store = instance_double(Polyrun::Queue::FileStore)
      allow(store).to receive(:claim!).and_raise(Polyrun::Error, "broken queue")
      result = described_class.run(
        store: store,
        worker_id: "w1",
        batch: 1,
        cmd: ["true"],
        on_failure: "exit"
      )
      expect(result[:exit_code]).to eq(2)
    end
  end

  describe ".run_batch" do
    it "returns the child exit status" do
      expect(described_class.run_batch([RbConfig.ruby, "-e", "exit 7"], [])).to eq(7)
      expect(described_class.run_batch([RbConfig.ruby, "-e", "exit 0"], [])).to eq(0)
    end
  end
end
