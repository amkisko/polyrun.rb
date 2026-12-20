require "spec_helper"

RSpec.describe Polyrun::Queue::FileStore do
  it "lets callers adapt a claimed path without changing work returned on retry" do
    Dir.mktmpdir do |root|
      store = described_class.new(root)
      store.init!(["a"])
      claim = store.claim!(worker_id: "one", batch_size: 1)
      claim.fetch("paths").first.prepend("./")
      store.reclaim_lease!(claim.fetch("lease_id"))
      expect(store.claim!(worker_id: "next", batch_size: 1).fetch("paths")).to eq(["a"])
    end
  end

  it "refuses invalid chunk capacity before changing a lease" do
    Dir.mktmpdir do |root|
      store = described_class.new(root)
      store.init!(%w[a b])
      lease = store.claim!(worker_id: "lost", batch_size: 1).fetch("lease_id")
      path = File.join(root, "queue.json")
      metadata = JSON.parse(File.read(path))
      [0, -1, "bad"].each do |size|
        File.write(path, JSON.generate(metadata.merge("chunk_size" => size)))
        expect { store.reclaim_lease!(lease) }.to raise_error(Polyrun::Error)
      end
      File.write(path, JSON.generate(metadata))
      expect(store.reclaim_lease!(lease)).to eq(1)
      expect(store.claim!(worker_id: "next", batch_size: 2).fetch("paths")).to eq(%w[a b])
    end
  end

  def largest_pending_file(root)
    Dir.glob(File.join(root, "pending/*.json")).map { |file| File.size(file) }.max
  end

  [1500, 1703].each do |claimed|
    it "bounds the pending files after returning #{claimed} same-width paths to a partial queue" do
      Dir.mktmpdir do |root|
        store = described_class.new(root)
        paths = Array.new(1703) { |i| format("item-%04d", i) }
        store.init!(paths)
        limit = largest_pending_file(root)
        first = store.claim!(worker_id: "one", batch_size: 701).fetch("lease_id")
        second = store.claim!(worker_id: "two", batch_size: claimed - 701).fetch("lease_id")
        expect(store.reclaim_lease!(first)).to eq(701)
        expect(store.reclaim_lease!(second)).to eq(claimed - 701)
        expect(largest_pending_file(root)).to be <= limit
        expected = paths[701...claimed] + paths.take(701) + paths.drop(claimed)
        expected.each_slice(253) do |batch|
          reply = described_class.new(root).claim!(worker_id: "next", batch_size: 253)
          expect(reply.fetch("paths")).to eq(batch)
          store.ack!(lease_id: reply.fetch("lease_id"), worker_id: "next")
        end
        expect(store.status).to eq("pending" => 0, "leases" => 0, "done" => expected.size)
      end
    end
  end

  it "preserves pending work when a reclaim record conflicts with the original queue head" do
    stub_const("Polyrun::Queue::FileStore::CHUNK_SIZE", 2)
    Dir.mktmpdir do |root|
      store = described_class.new(root)
      paths = %w[a b c d e f g]
      store.init!(paths)
      lease = store.claim!(worker_id: "lost", batch_size: 3).fetch("lease_id")
      journal = File.join(root, "intent.json")
      allow(File).to receive(:rename).and_wrap_original do |rename, source, destination|
        result = rename.call(source, destination)
        raise Errno::EIO if destination == journal

        result
      end
      expect { store.reclaim_lease!(lease) }.to raise_error(Errno::EIO)
      original = File.read(journal)
      intent = JSON.parse(original)
      chunks = intent.fetch("chunks")
      chunks.fetch(chunks.keys.max)[-1] = "wrong"
      File.write(journal, JSON.generate(intent))
      2.times { expect { described_class.new(root).status }.to raise_error(Polyrun::Error, /intent/) }
      File.write(journal, original)
      expect(store.status.fetch("pending")).to eq(paths.length)
      allow(File).to receive(:rename).and_call_original
      expect(store.claim!(worker_id: "next", batch_size: paths.size).fetch("paths")).to eq(paths)
    end
  end

  it "replays interrupted multi-file recovery without dropping or duplicating the untouched suffix" do
    Dir.mktmpdir do |root|
      store = described_class.new(root)
      paths = Array.new(1520) { |i| format("item-%04d", i) }
      store.init!(paths)
      limit = largest_pending_file(root)
      lease = store.claim!(worker_id: "lost", batch_size: 1240).fetch("lease_id")
      interrupted = false
      allow(File).to receive(:rename).and_wrap_original do |rename, source, destination|
        result = rename.call(source, destination)
        if !interrupted && File.dirname(destination) == File.join(root, "pending")
          interrupted = true
          raise Errno::EIO
        end
        result
      end
      expect { store.reclaim_lease!(lease) }.to raise_error(Errno::EIO)
      2.times { expect(described_class.new(root).status.fetch("pending")).to eq(paths.length) }
      expect(largest_pending_file(root)).to be <= limit
      expect(store.claim!(worker_id: "next", batch_size: paths.size).fetch("paths")).to eq(paths)
    end
  end
end
