require "spec_helper"
require_relative "../../support/queue_state"

RSpec.describe Polyrun::Queue::FileStore do
  around do |example|
    previous = ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"]
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "2"
    example.run
  ensure
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = previous
  end

  def apply(store, ids, action)
    operation, owner, argument = action
    case operation
    when :claim
      reply = store.claim!(worker_id: owner, batch_size: argument.length)
      expect(reply.fetch("paths")).to eq(argument)
      ids[owner] = reply.fetch("lease_id")
    when :ack
      expect(store.ack_paths!(worker_id: owner, lease_id: ids.fetch(owner), paths: [argument])).to be(true)
    when :finish
      expect(store.ack!(worker_id: owner, lease_id: ids.fetch(owner))).to be(true)
    when :reclaim
      expect(store.reclaim_lease!(ids.fetch(owner))).to be_positive
    end
  end

  def rows(root, file)
    path = File.join(root, file)
    File.exist?(path) ? File.readlines(path).map { |line| JSON.parse(line) } : []
  end

  def check_snapshot(root, ids, target)
    snapshot = described_class.new(root).status(detailed: true)
    expect(snapshot.values_at("pending", "leases", "done")).to eq([target.pending.size, target.leases.size, target.done.size])
    active = snapshot.fetch("lease_details").to_h do |lease|
      [lease.fetch("worker_id"), lease.values_at("lease_id", "paths_count")]
    end
    expect(active).to eq(target.leases.to_h { |owner, batch| [owner, [ids.fetch(owner), batch.size]] })
    check_records(root, target)
  end

  def check_records(root, target)
    expect(rows(root, "done.jsonl")).to eq(target.done)
    expect(rows(root, "failed.jsonl").map { |row| row.fetch("path") }).to eq(target.failed)
    file = File.join(root, "path_attempts.json")
    expect(File.exist?(file) ? JSON.parse(File.read(file)) : {}).to eq(target.attempts)
  end

  def drain(root, ids, target, input)
    store = described_class.new(root)
    target.leases.each_key { |owner| store.ack!(worker_id: owner, lease_id: ids.fetch(owner)) }
    reply = store.claim!(worker_id: "one", batch_size: 2)
    expect(reply.fetch("paths")).to eq(target.pending)
    store.ack!(worker_id: "one", lease_id: reply.fetch("lease_id")) unless target.pending.empty?
    check_completion(root, target, input)
  end

  def check_completion(root, target, input)
    store = described_class.new(root)
    expect(store.status).to eq("pending" => 0, "leases" => 0, "done" => input.size - target.failed.size)
    completed = rows(root, "done.jsonl")
    expect(completed).to eq(target.done + target.leases.values.flatten + target.pending)
    expect((completed + target.failed).tally).to eq(input.tally)
  end

  def replay(input, trace, target)
    Dir.mktmpdir do |root|
      described_class.new(root).init!(input)
      ids = {}
      trace.each { |action| apply(described_class.new(root), ids, action) }
      2.times { check_snapshot(root, ids, target) }
      drain(root, ids, target, input)
    end
  rescue StandardError, RSpec::Expectations::ExpectationNotMetError => error
    raise error, "input=#{input.inspect} trace=#{trace.inspect}\n#{error.message}"
  end

  {%w[a b] => [60, 160, 6], %w[a a] => [25, 58, 5]}.each do |input, expected|
    it "checks every reachable transition for #{input.inspect} and drains the surviving work" do
      counts = QueueState.explore(input) { |trace, target| replay(input, trace, target) }
      expect(counts).to eq(expected)
    end
  end
end
