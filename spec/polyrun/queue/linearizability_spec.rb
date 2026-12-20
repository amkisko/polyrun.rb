require "spec_helper"
require_relative "../../support/queue_history"

RSpec.describe Polyrun::Queue::FileStore do
  def invoke(store, operation, lease)
    case operation
    when :claim
      store.claim!(worker_id: "shared", batch_size: 1).values_at("lease_id", "paths")
    when :ack
      store.ack!(worker_id: "shared", lease_id: lease)
    when :heartbeat
      store.heartbeat!(worker_id: "shared", lease_id: lease)
    when :reclaim
      store.reclaim_lease!(lease)
    when :status
      status = store.status(detailed: true)
      ids = status.fetch("lease_details").map { |entry| entry.fetch("lease_id") }
      [status.fetch("pending"), status.fetch("done"), ids.sort]
    end
  rescue Polyrun::Error => error
    raise unless error.message == "unknown lease: #{lease}"

    :stale
  end

  def overlap(root, operations)
    ready = Queue.new
    start = Queue.new
    threads = operations.map do |operation, lease|
      Thread.new do
        store = described_class.new(root)
        ready << true
        start.pop
        before = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)
        reply = invoke(store, operation, lease)
        after = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)
        QueueHistory::Call.new(operation, lease, before, after, reply)
      end
    end
    threads.size.times { ready.pop }
    threads.size.times { start << true }
    threads.map(&:value)
  end

  it "explains overlapping claims, stale replies and two leases held under the same worker label" do
    previous = ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"]
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "2"
    12.times do |index|
      Dir.mktmpdir do |root|
        store = described_class.new(root)
        store.init!(%w[a b])
        first, second = Array.new(2) { invoke(store, :claim, nil).first }
        model = QueueHistory.new(pending: [], active: {first => "a", second => "b"})
        race = [[:reclaim, first], [:ack, first], [:heartbeat, first], [:claim], [:status]]
        race.delete_at(1) if index.even?
        history = overlap(root, race.rotate(index))
        history.concat(overlap(root, [[:ack, first], [:ack, second], [:claim]]))
        history.concat(overlap(root, [[:status]]))
        expect(model.explains?(history)).to be(true), "no legal order for #{history.inspect}"
      end
    end
  ensure
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = previous
  end

  it "rejects histories that require reversing non-overlapping calls or using one path twice" do
    state = QueueHistory.new(pending: [], active: {"old" => "a"})
    release = QueueHistory::Call.new(:reclaim, "old", 1, 3, 1)
    empty = QueueHistory::Call.new(:claim, nil, 2, 5, [nil, []])
    expect(state.explains?([release, empty])).to be(true)
    expect(state.explains?([release, empty.with(start: 4)])).to be(false)
    expect(state.explains?([release, QueueHistory::Call.new(:ack, "old", 1, 2, true)])).to be(false)
    claim = empty.with(reply: ["new", ["a"]])
    expect(state.explains?([release, claim, claim.with(reply: ["extra", ["a"]])])).to be(false)
    expect(state.explains?([release, claim.with(reply: ["old", ["a"]])])).to be(false)
  end
end
