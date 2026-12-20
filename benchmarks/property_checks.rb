# frozen_string_literal: true

require "tmpdir"
require "polyrun/property"
require "polyrun/error"
require "polyrun/benchmark/pressure/cooker"
require "polyrun/queue/file_store"

generators = Polyrun::Property
samples = generators.array(of: generators.integer(min: 0, max: 10_000), min: 1, max: 40)
generators.check(:cooker_rank, input: samples, examples: [[0], (0..10).to_a]) do |values, check|
  [50, 95].each do |percent|
    rank = ((values.size - 1) * percent + 50) / 100
    actual = Polyrun::Benchmark::Pressure::Cooker.percentile(values, percent / 100.0)
    check.assert("p#{percent}", actual == values.sort.fetch(rank))
  end
end

paths = generators.array(of: generators.elements(%w[a b c]), min: 2, max: 12)
generators.check(:queue_recovery, input: paths, examples: [%w[a a b a]]) do |items, check|
  Dir.mktmpdir do |root|
    store = Polyrun::Queue::FileStore.new(root)
    store.init!(items)
    split = items.size / 2
    first = store.claim!(worker_id: "first", batch_size: split)
    second = store.claim!(worker_id: "second", batch_size: items.size)
    check.assert(:issued, first.fetch("paths") + second.fetch("paths") == items)
    check.assert(:held, store.status == {"pending" => 0, "leases" => 2, "done" => 0})

    # Model shared retry counters in the order that reclaimed paths re-enter the queue.
    limit = Integer(ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"], exception: false)
    limit = 3 unless limit&.positive?
    seen = Hash.new(0)
    expected = items.rotate(split).select { |path| (seen[path] += 1) < limit }
    check.assert(:reclaimed, store.reclaim!(older_than: 0) == items.size)
    reclaims = File.foreach(File.join(root, "ledger.jsonl")).filter_map do |line|
      event = JSON.parse(line)
      event.values_at("RECLAIM", "attempts") if event.key?("RECLAIM")
    end
    check.assert(:reclaim_attempts, reclaims == [[second.fetch("lease_id"), 1], [first.fetch("lease_id"), 1]])
    reopened = Polyrun::Queue::FileStore.new(root)
    lease = reopened.claim!(worker_id: "retry", batch_size: items.size)
    check.assert(:retry_order, lease.fetch("paths") == expected)
    reopened.ack!(worker_id: "retry", lease_id: lease.fetch("lease_id")) unless expected.empty?
    check.assert(:drained, reopened.status == {"pending" => 0, "leases" => 0, "done" => expected.size})
  end
end
