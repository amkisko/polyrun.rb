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

  def claim(worker, size = 1)
    store.claim!(worker_id: worker, batch_size: size).fetch("lease_id").tap { |id| expect(id).not_to be_nil }
  end

  def rows(name)
    file = File.join(@root, name)
    File.exist?(file) ? File.readlines(file).map { |line| JSON.parse(line) } : []
  end

  def interrupt(target)
    allow(File).to receive(:rename).and_wrap_original do |rename, source, destination|
      result = rename.call(source, destination)
      raise Errno::EIO if File.basename(destination) == target

      result
    end
    expect { yield }.to raise_error(Errno::EIO)
    allow(File).to receive(:rename).and_call_original
  end

  %w[intent.json queue.json leases.json].product(%i[repeat other]).each do |target, fault|
    it "refuses a partial ACK that changes #{fault} work after replacing #{target}" do
      queue = store
      queue.init!(%w[a b c d e f g h a])
      queue.reclaim_lease!(claim("lost", 8))
      first = claim("first", 3)
      second = claim("second", 2)
      queue.ack_paths!(lease_id: first, worker_id: "first", paths: ["a"])
      interrupt(target) { store.ack_paths!(lease_id: second, worker_id: "second", paths: ["d"]) }
      file = File.join(@root, "intent.json")
      original = File.read(file)
      damaged = JSON.parse(original)
      if fault == :repeat
        damaged.fetch("leases").fetch(second)["paths"] << "d"
      else
        damaged.fetch("leases").delete(first)
      end
      File.write(file, JSON.generate(damaged))
      expect { store.status }.to raise_error(Polyrun::Error, /intent/)
      File.write(file, original)
      2.times { expect(store.status).to eq("pending" => 4, "done" => 2, "leases" => 2) }
      interrupt("path_attempts.json") { queue.reclaim!(older_than: 0) }
      2.times { expect(expect_success { store.status }).to eq("pending" => 4, "done" => 2, "leases" => 0) }
      expect(rows("done.jsonl")).to eq(%w[a d])
      expect(rows("failed.jsonl").map { |r| r.values_at("path", "worker_id", "attempts") })
        .to eq([["e", "second", 2], ["b", "first", 2], ["c", "first", 2]])
      queue.reclaim_lease!(claim("third", 4))
      expect(store.claim!(worker_id: "last", batch_size: 4).fetch("paths")).to eq(["a"])
    end
  end

  def change_order(intent, fault)
    events = intent.fetch("ledger").last
    expect(intent).to have_key("failed")
    failures = intent.fetch("failed").last
    case fault
    when :retry
      intent.fetch("chunks").values.first.reverse!
    when :failure
      failures.reverse!
      events[1, 2] = events[1, 2].reverse
    when :owner
      failures.first["worker_id"] = events[1]["POISON"] = "second"
      events.unshift(events.delete_at(1))
    end
  end

  it "preserves order and resets only successful paths across losses and a long completion suffix" do
    queue = store
    special = "ä\n\",\\"
    initial = [special, "b", "c", "d", "e", "f", "g", "h"]
    repeated = [special] * 24
    queue.init!(initial + repeated + %w[b c])
    queue.reclaim_lease!(claim("lost", initial.size))
    completed = []
    initial.each do |path|
      lease = claim("worker")
      if %w[b d f g].include?(path)
        interrupt("leases.json") { queue.reclaim_lease!(lease) }
        2.times { expect_success { store.status } }
      else
        queue.ack!(worker_id: "worker", lease_id: lease)
        completed << path
      end
    end
    repeated.each { queue.ack!(worker_id: "worker", lease_id: claim("worker")) }
    lease = claim("lost", 2)
    interrupt("intent.json") { queue.reclaim_lease!(lease) }
    expect(store.status).to eq("pending" => 1, "leases" => 0, "done" => 28)
    last = store.claim!(worker_id: "last", batch_size: 2)
    expect(last.fetch("paths")).to eq(["c"])
    queue.ack!(worker_id: "last", lease_id: last.fetch("lease_id"))
    expect(rows("done.jsonl")).to eq(completed + repeated + ["c"])
    expect(rows("failed.jsonl").map { |row| row.values_at("path", "attempts") })
      .to eq([["b", 2], ["d", 2], ["f", 2], ["g", 2], ["b", 3]])
    expect(store.status).to eq("pending" => 0, "leases" => 0, "done" => 29)
  end

  %i[retry failure owner].each do |fault|
    it "refuses a replay that changes the #{fault} order but preserves totals" do
      store.init!(%w[x y x y])
      claim("first", 2)
      claim("second", 2)
      interrupt("intent.json") { store.reclaim!(older_than: 0) }
      file = File.join(@root, "intent.json")
      original = File.read(file)
      intent = JSON.parse(original)
      change_order(intent, fault)
      File.write(file, JSON.generate(intent))
      expect { store.status }.to raise_error(Polyrun::Error, /intent/)
      expect(rows("failed.jsonl")).to be_empty
      File.write(file, original)
      2.times { expect(expect_success { store.status }).to eq("pending" => 2, "leases" => 0, "done" => 0) }
      failures = rows("failed.jsonl").map { |row| row.values_at("path", "worker_id") }
      expect(failures).to eq([%w[x first], %w[y first]])
      expect(store.claim!(worker_id: "next", batch_size: 4).fetch("paths")).to eq(%w[x y])
    end
  end
end
