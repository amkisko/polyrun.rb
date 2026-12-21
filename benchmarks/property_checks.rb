# frozen_string_literal: true

require "tmpdir"
require "polyrun/property"
require "polyrun/error"
require "polyrun/benchmark/pressure/cooker"
require "polyrun/coverage/merge"
require "polyrun/queue/file_store"
require "polyrun/partition/plan"

generators = Polyrun::Property
samples = generators.array(of: generators.integer(min: 0, max: 10_000), min: 1, max: 40)
generators.check(:cooker_rank, input: samples, examples: [[0], (0..10).to_a]) do |values, check|
  [50, 95].each do |percent|
    rank = ((values.size - 1) * percent + 50) / 100
    actual = Polyrun::Benchmark::Pressure::Cooker.percentile(values, percent / 100.0)
    check.assert("p#{percent}", actual == values.sort.fetch(rank))
  end
end

hits = generators.array(of: generators.elements([nil, 0, 1, 7, 1000]), min: 0, max: 16)
fragments = generators.array(of: hits, min: 2, max: 8)
generators.check(:coverage_lines, input: fragments, examples: [[[nil, 0, 7], [], [nil, 1]]]) do |rows, check|
  expected = Array.new(rows.map(&:size).max) do |index|
    counts = rows.filter_map { |row| row[index] }
    counts.sum unless counts.empty?
  end
  merge = Polyrun::Coverage::Merge
  folded = rows.reduce { |left, right| merge.merge_line_arrays_ruby(left, right) }
  check.assert(:ruby_sum, folded == expected)
  blobs = rows.reverse.map { |lines| {"sample.rb" => {"lines" => lines}} }
  check.assert(:tree_sum, merge.merge_blob_tree(blobs).dig("sample.rb", "lines") == expected)
end

locations = generators.array(of: generators.integer(min: 1, max: 32), min: 1, max: 32)
generators.check(:matrix_placement, input: locations, examples: [[1, 2, 2, 3, 4, 5]]) do |lines, check|
  items = lines.map { |line| "sample_spec.rb:#{line}" }
  %w[hrw weighted_hrw].each do |strategy|
    assigned = 3.times.flat_map do |index|
      root = File.expand_path("matrix-#{index}", __dir__)
      plan = Polyrun::Partition::Plan.new(items: items, root: root, total_shards: 3,
        strategy: strategy, seed: 42, timing_granularity: :example, shard_weights: [1, 2, 1])
      plan.manifest(index).fetch("paths").map { |path| path.delete_prefix("#{root}/") }
    end
    check.assert(strategy, assigned.tally == items.tally)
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
