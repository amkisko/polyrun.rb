require "spec_helper"

RSpec.describe Polyrun::Queue::WorkerLoop do
  def command(root)
    script = <<~RUBY
      root = ARGV.shift
      exit 7 if ARGV.length > 1
      store = Polyrun::Queue::FileStore.new(root)
      reclaimed = store.reclaim!(older_than: 0)
      File.open(File.join(root, "effects"), "a") { |file| file.puts([ARGV.first, reclaimed].join(",")) }
    RUBY
    [RbConfig.ruby, "-I", File.expand_path("../../../lib", __dir__), "-rpolyrun", "-e", script, root]
  end

  [1, 2].each do |batch|
    it "keeps the active lease through a competing reclaim during a batch of #{batch}" do
      Dir.mktmpdir do |root|
        store = Polyrun::Queue::FileStore.new(root)
        paths = %w[a b].take(batch)
        store.init!(paths)
        outcome = described_class.run(store: store, worker_id: "one", batch: batch,
          cmd: command(root), on_failure: "exit")
        expect(File.readlines(File.join(root, "effects"), chomp: true)).to eq(paths.map { |path| "#{path},0" })
        expect(outcome[:exit_code]).to eq((batch == 1) ? 0 : 7)
        expect(store.status).to eq("pending" => 0, "leases" => 0, "done" => batch)
      end
    end
  end

  it "rejects a second executor without releasing the original guard" do
    Dir.mktmpdir do |root|
      store = Polyrun::Queue::FileStore.new(root)
      store.init!(["a"])
      lease = store.claim!(worker_id: "one", batch_size: 1).fetch("lease_id")
      other = Polyrun::Queue::FileStore.new(root)
      store.with_active_lease(lease_id: lease, worker_id: "one") do
        expect { other.with_active_lease(lease_id: lease, worker_id: "one") { raise "duplicate command" } }
          .to raise_error(Polyrun::Error, /already executing/)
        expect(other.reclaim_lease!(lease)).to eq(0)
        expect(other.reclaim!(worker_id: "one")).to eq(0)
      end
      expect(other.reclaim!(worker_id: "one")).to eq(1)
      expect { store.with_active_lease(lease_id: lease, worker_id: "one") { raise "stale command" } }
        .to raise_error(Polyrun::Error, /unknown lease/)
    end
  end

  it "reclaims the idle lease of the same worker and releases the active one on process exit" do
    Dir.mktmpdir do |root|
      store = Polyrun::Queue::FileStore.new(root)
      store.init!(%w[idle busy])
      store.claim!(worker_id: "shared", batch_size: 1)
      lease = store.claim!(worker_id: "shared", batch_size: 1).fetch("lease_id")
      pid = fork do
        store.with_active_lease(lease_id: lease, worker_id: "shared") do
          exit! (store.reclaim!(worker_id: "shared", older_than: 0) == 1) ? 0 : 1
        end
      rescue
        exit! 2
      end
      expect(Process.wait2(pid).last.exitstatus).to eq(0)
      expect(store.status).to eq("pending" => 1, "leases" => 1, "done" => 0)
      expect(store.reclaim!(older_than: 0)).to eq(1)
      expect(store.claim!(worker_id: "next", batch_size: 2).fetch("paths")).to eq(%w[busy idle])
    end
  end
end
