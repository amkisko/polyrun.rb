# ruby -Ilib benchmarks/partition.rb 1536 [calibrate]
require "digest"
require "json"
require "stringio"
require "polyrun/error"
require "polyrun/partition/plan"

module PartitionPressure
  module_function

  def clock
    Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond)
  end

  def p95(rows)
    rows.first.keys.to_h do |key|
      [key, rows.map { |row| row.fetch(key) }.sort[(rows.length * 0.95).ceil - 1]]
    end
  end

  def run(items, weights, constraints)
    sink = StringIO.new
    Polyrun::Log.stderr = sink
    start = clock
    plan = Polyrun::Partition::Plan.new(
      items: items, costs: weights, strategy: "cost_binpack", total_shards: 8, constraints: constraints
    )
    ready = clock
    manifests = 8.times.map { |index| plan.manifest(index) }
    assigned = clock
    Polyrun::Partition::Reports.emit_all!(plan)
    stop = clock
    raise "lost or repeated paths" unless manifests.flat_map { |m| m["paths"] }.sort == items.sort
    raise "incorrect total" unless manifests.all? { |m| m["shard_seconds"].sum == weights.values.sum }

    timings = {build: ready - start, assign: assigned - ready, report: stop - assigned}
    [timings, Digest::SHA256.hexdigest(JSON.generate(manifests) + sink.string)]
  end

  def sample(size)
    items = Array.new(size) { |index| "spec/polyrun/unit_#{index}.rb" }
    weights = items.each_with_index.to_h { |path, index| [path, index % 23 + 1.0] }
    constraints = {
      pin: {"spec/polyrun/unit_0.rb" => 0, "**/slow/*" => 2, "**/db/*" => 1},
      serial_glob: ["**/system/**", "**/integration/**"]
    }
    _, expected = run(items, weights, constraints)
    GC.start
    count = GC.stat(:total_allocated_objects)
    cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID, :microsecond)
    start = clock
    rows = Array.new(3) do
      row, digest = run(items, weights, constraints)
      raise "unstable assignments or report" if digest != expected

      row
    end
    wall = clock - start
    cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID, :microsecond) - cpu
    p95(rows).merge(wall: wall, cpu: cpu, alloc: GC.stat(:total_allocated_objects) - count, storage: 0, digest: expected)
  ensure
    Polyrun::Log.reset_io!
  end

  def calibrate(sample)
    synthetic = (1..20).map { |i| {build: i, assign: 100 + i, report: 200 + i} }
    raise "mixed stages" unless p95(synthetic) == {build: 19, assign: 119, report: 219}
    raise "invalid CPU" unless sample[:cpu].positive?
    raise "invalid stage" unless sample.values_at(:build, :assign, :report).all? { |v| v.positive? && v < sample[:wall] }

    sample.merge(p95: p95(synthetic))
  end
end

if $PROGRAM_NAME == __FILE__
  sample = PartitionPressure.sample(Integer(ARGV.fetch(0)))
  puts JSON.generate((ARGV[1] == "calibrate") ? PartitionPressure.calibrate(sample) : sample)
end
