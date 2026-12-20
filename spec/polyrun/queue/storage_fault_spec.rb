require "spec_helper"

RSpec.describe Polyrun::Queue::FileStore do
  def fail_sync_once(&target)
    failed = false
    allow_any_instance_of(File).to receive(:fsync).and_wrap_original do |sync|
      if !failed && target.call(sync.receiver)
        failed = true
        raise Errno::EIO
      end
      sync.call
    end
  end

  def rows(root, file)
    File.readlines(File.join(root, file)).map { |line| JSON.parse(line) }
  end

  it "bounds directory opens while retaining every publication sync and closing on failure" do
    Dir.mktmpdir do |root|
      store = described_class.new(root)
      store.init!(%w[a b])
      lease = store.claim!(worker_id: "one", batch_size: 2).fetch("lease_id")
      handles = []
      failed = false
      allow_any_instance_of(File).to receive(:fsync).and_wrap_original do |sync|
        if sync.receiver.path == root
          handles << sync.receiver
          if !failed && handles.size == 3
            failed = true
            raise Errno::EIO
          end
        end
        sync.call
      end
      expect { store.ack_paths!(lease_id: lease, worker_id: "one", paths: ["a"]) }.to raise_error(Errno::EIO)
      expect(handles.uniq.size).to eq(1)
      expect(handles).to all(be_closed)
      handles.clear
      expect(store.status).to eq("pending" => 0, "leases" => 1, "done" => 1)
      expect(handles.size).to eq(4)
      expect(handles.uniq.size).to eq(1)
      expect(handles).to all(be_closed)
      expect(rows(root, "done.jsonl")).to eq(["a"])
    end
  end

  ["root", "pending"].each do |directory|
    it "recovers the original 501 paths after a #{directory} directory sync error during claim" do
      Dir.mktmpdir do |root|
        store = described_class.new(root)
        paths = Array.new(501) { |index| "item-#{index}" }
        store.init!(paths)
        target = (directory == "root") ? root : File.join(root, directory)
        fail_sync_once { |file| file.stat.directory? && File.identical?(file, target) }
        expect { store.claim!(worker_id: "one", batch_size: 501) }.to raise_error(Errno::EIO)
        reopened = described_class.new(root)
        expect(reopened.status).to eq("pending" => 501, "done" => 0, "leases" => 0)
        expect(rows(root, "ledger.jsonl")).to be_empty
        expect(reopened.claim!(worker_id: "next", batch_size: 501).fetch("paths")).to eq(paths)
      end
    end
  end

  %w[done.jsonl ledger.jsonl].each do |log|
    it "commits exactly one partial acknowledgement after #{log} sync fails" do
      Dir.mktmpdir do |root|
        store = described_class.new(root)
        store.init!(%w[ä b])
        lease = store.claim!(worker_id: "one", batch_size: 2).fetch("lease_id")
        fail_sync_once { |file| File.basename(file.path) == log }
        expect { store.ack_paths!(lease_id: lease, worker_id: "one", paths: ["ä"]) }.to raise_error(Errno::EIO)
        2.times { expect(described_class.new(root).status.values_at("done", "leases")).to eq([1, 1]) }
        store.ack!(lease_id: lease, worker_id: "one")
        expect(rows(root, "done.jsonl")).to eq(%w[ä b])
        expect(rows(root, "ledger.jsonl").map { |entry| entry.fetch("paths") }).to eq([%w[ä b], ["ä"], ["b"]])
      end
    end
  end

  it "never reports a refreshed heartbeat after the replacement file sync fails" do
    Dir.mktmpdir do |root|
      store = described_class.new(root)
      store.init!(["a"])
      lease = store.claim!(worker_id: "one", batch_size: 1).fetch("lease_id")
      before = store.status(detailed: true).fetch("lease_details").first.fetch("heartbeat_at")
      fail_sync_once { |file| file.stat.file? }
      expect { store.heartbeat!(lease_id: lease, worker_id: "one") }.to raise_error(Errno::EIO)
      after = described_class.new(root).status(detailed: true).fetch("lease_details").first
      expect(after.fetch("heartbeat_at")).to eq(before)
      expect(store.reclaim!(worker_id: "one")).to eq(1)
    end
  end

  it "preserves quarantine evidence across a failed log sync and repeated reopen" do
    previous = ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"]
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "1"
    Dir.mktmpdir do |root|
      store = described_class.new(root)
      store.init!(%w[a b])
      store.claim!(worker_id: "one", batch_size: 1)
      fail_sync_once { |file| File.basename(file.path) == "failed.jsonl" }
      expect { store.reclaim!(worker_id: "one") }.to raise_error(Errno::EIO)
      2.times { expect(described_class.new(root).status.values_at("pending", "leases")).to eq([1, 0]) }
      expect(rows(root, "failed.jsonl").map { |row| row.fetch("path") }).to eq(["a"])
      expect(store.claim!(worker_id: "two", batch_size: 2).fetch("paths")).to eq(["b"])
    end
  ensure
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = previous
  end
end
