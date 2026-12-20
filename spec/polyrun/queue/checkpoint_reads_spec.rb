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

  def claim(queue, size)
    lease_id = expect_success { queue.claim!(worker_id: "one", batch_size: size) }.fetch("lease_id")
    expect(lease_id).not_to be_nil
    lease_id
  end

  def ack(queue)
    expect_success { queue.ack!(worker_id: "one", lease_id: claim(queue, 1)) }
  end

  def ack_lease(queue, lease)
    expect_success { queue.ack!(worker_id: "one", lease_id: lease) }
  end

  def prepare(queue)
    expect_success { queue.init!(%w[a b c d e f g h]) }
    expect(expect_success { queue.reclaim_lease!(claim(queue, 8)) }).to eq(8)
    2.times { ack(queue) }
    claim(queue, 1)
  end

  def status(queue)
    expect_success { queue.status }
  end

  def modify(file, operation)
    path = File.join(@root, file)
    original = File.read(path)
    changed = original.sub("a", "z")
    stamp = File.mtime(path)
    if operation == :replace
      File.write("#{path}.new", changed)
      File.rename("#{path}.new", path)
    else
      File.write(path, changed)
    end
    File.utime(stamp, stamp, path)
    yield
  ensure
    File.write(path, original)
  end

  %w[done.jsonl path_attempts.json].product(%i[replace overwrite]).each do |file, operation|
    it "refuses same-length #{operation} of #{file} with restored modification time" do
      queue = store
      lease = prepare(queue)
      modify(file, operation) do
        [queue, store].each do |reader|
          expect { reader.ack!(worker_id: "one", lease_id: lease) }.to raise_error(Polyrun::Error, /attempts/)
        end
      end
      expect(status(queue)).to eq("pending" => 5, "done" => 2, "leases" => 1)
      expect(ack_lease(queue, lease)).to be(true)
      expect(status(store).fetch("done")).to eq(3)
    end
  end

  %w[done.jsonl path_attempts.json].each do |file|
    it "rejects an overwrite when #{file} shares the publication timestamp" do
      # Model one coarse clock tick. The other checkpoint file predates the tick.
      tick = Time.at(10)
      allow(File).to receive(:ctime).and_call_original
      allow(File).to receive(:ctime).with(File.join(@root, "ledger.jsonl")).and_return(tick)
      allow_any_instance_of(File).to receive(:ctime).and_return(tick)
      allow(File).to receive(:stat).and_call_original
      %w[done.jsonl path_attempts.json].each do |name|
        stamp = (name == file) ? tick : tick - 1
        allow(File).to receive(:stat).with(File.join(@root, name)).and_wrap_original do |stat, path|
          result = stat.call(path)
          allow(result).to receive(:ctime).and_return(stamp)
          result
        end
      end
      queue = store
      lease = prepare(queue)
      modify(file, :overwrite) do
        expect { queue.ack!(worker_id: "one", lease_id: lease) }.to raise_error(Polyrun::Error, /attempts/)
      end
      expect(status(store)).to eq("pending" => 5, "done" => 2, "leases" => 1)
    end
  end

  %w[attempts_since attempts_crc32].each do |field|
    it "refuses an oversized #{field} before committing another acknowledgement" do
      queue = store
      lease = prepare(queue)
      path = File.join(@root, "queue.json")
      original = File.read(path)
      meta = JSON.parse(original)
      meta[field] += 2**64
      File.write(path, JSON.generate(meta))
      expect { store.ack!(worker_id: "one", lease_id: lease) }.to raise_error(Polyrun::Error)
      File.write(path, original)
      expect(status(queue)).to eq("pending" => 5, "done" => 2, "leases" => 1)
      expect(ack_lease(store, lease)).to be(true)
    end
  end

  it "reconstructs deferred resets after loss of the shared hint and all process state" do
    queue = store
    lease = prepare(queue)
    path = File.join(@root, "queue.json")
    meta = JSON.parse(File.read(path))
    File.write(path, JSON.generate(meta.except("attempts_check")))
    modify("done.jsonl", :overwrite) do
      expect { store.ack!(worker_id: "one", lease_id: lease) }.to raise_error(Polyrun::Error, /attempts/)
    end
    expect { store.ack!(worker_id: "one", lease_id: lease) }.not_to raise_error
    expect_success { store.reclaim_lease!(claim(store, 5)) }
    failures = File.readlines(File.join(@root, "failed.jsonl")).map { |line| JSON.parse(line).fetch("path") }
    expect(failures).to eq(%w[d e f g h])
    expect(status(store)).to eq("pending" => 0, "done" => 3, "leases" => 0)
  end

  it "keeps the third lease when a verified completion suffix disappears" do
    queue = store
    lease = prepare(queue)
    File.truncate(File.join(@root, "done.jsonl"), 0)
    expect { queue.ack!(worker_id: "one", lease_id: lease) }.to raise_error(Polyrun::Error, /attempts/)
    expect(status(store)).to eq("pending" => 5, "done" => 2, "leases" => 1)
  end

  %w[done.jsonl path_attempts.json].each do |file|
    it "refuses an older byte changed in #{file} after another writer appends a completion" do
      queue = store
      lease = prepare(queue)
      ack(store)
      modify(file, :overwrite) do
        expect { queue.ack!(worker_id: "one", lease_id: lease) }.to raise_error(Polyrun::Error, /attempts/)
        expect(status(store)).to eq("pending" => 4, "done" => 3, "leases" => 1)
      end
      expect(ack_lease(queue, lease)).to be(true)
      expect(status(store).fetch("done")).to eq(4)
    end
  end

  it "revalidates an older completion before replaying another writer's interrupted append" do
    queue = store
    lease = prepare(queue)
    allow(File).to receive(:rename).and_wrap_original do |rename, source, destination|
      result = rename.call(source, destination)
      raise Errno::EIO if File.basename(destination) == "intent.json"

      result
    end
    expect { store.ack!(worker_id: "one", lease_id: lease) }.to raise_error(Errno::EIO)
    allow(File).to receive(:rename).and_call_original
    modify("done.jsonl", :overwrite) do
      expect { queue.status }.to raise_error(Polyrun::Error, /intent/)
    end
    2.times { expect(status(queue)).to eq("pending" => 5, "done" => 3, "leases" => 0) }
  end

  it "rechecks the checkpoint when another store advances the same queue" do
    queue = store
    lease = prepare(queue)
    ack(store)
    ack_lease(queue, lease)
    expect(expect_success { store.reclaim_lease!(claim(queue, 4)) }).to eq(4)
    completed = File.readlines(File.join(@root, "done.jsonl")).map { |line| JSON.parse(line) }
    failures = File.readlines(File.join(@root, "failed.jsonl")).map { |line| JSON.parse(line) }
    expect(completed).to eq(%w[a b d c])
    expect(failures.map { |row| row.fetch("path") }).to eq(%w[e f g h])
    expect(failures.map { |row| row.fetch("attempts") }).to eq([2] * 4)
  end
end
