# frozen_string_literal: true

require "json"
require "digest"
require "polyrun/error"
require "polyrun/coverage/merge"
require "polyrun/partition/plan"

module ContractPressure
  module_function

  def clock(id = Process::CLOCK_MONOTONIC)
    Process.clock_gettime(id, :microsecond)
  end

  def percentiles(rows)
    rows.first.keys.to_h do |name|
      [name, rows.map { |row| row.fetch(name) }.sort.fetch((rows.size * 0.95).ceil - 1)]
    end
  end

  def fixture(size)
    paths = Array.new(size) { |i| "spec/contracts/unit_#{i}.rb" }
    blobs = Array.new(3) do |worker|
      paths.to_h do |path|
        branches = {"if" => {"then" => worker, "else" => 2 - worker}}
        [path, {"lines" => [nil, 1, worker], "branches" => branches}]
      end
    end
    [paths, blobs]
  end

  def run(paths, blobs)
    start = clock
    assignments = %w[hrw weighted_hrw].map do |strategy|
      plan = Polyrun::Partition::Plan.new(items: paths, total_shards: 8, strategy: strategy,
        shard_weights: [1, 2, 4, 1, 2, 4, 1, 2], seed: 42)
      Array.new(8) { |i| plan.shard(i) }
    end
    assigned = clock
    merged = blobs.reduce { |left, right| Polyrun::Coverage::Merge.merge_two(left, right) }
    combined = clock
    json = JSON.generate(Polyrun::Coverage::Merge.to_simplecov_json(merged))
    serialized = clock
    assignments.each { |buckets| raise "lost work" unless buckets.flatten.tally == paths.tally }
    expected = {"lines" => [nil, 3, 3], "branches" => {"if" => {"then" => 3, "else" => 3}}}
    raise "lost counts" unless merged.keys == paths && merged.each_value.all? { |entry| entry == expected }

    stages = {"assign_us" => assigned - start, "merge_us" => combined - assigned, "serialize_us" => serialized - combined}
    [stages, Digest::SHA256.hexdigest(JSON.generate(assignments) + json)]
  end

  def sample(size)
    paths, blobs = fixture(size)
    _, expected = run(paths, blobs)
    GC.start
    before = GC.stat(:total_allocated_objects)
    cpu = clock(Process::CLOCK_PROCESS_CPUTIME_ID)
    wall = clock
    rows = Array.new(3) do
      stages, digest = run(paths, blobs)
      raise "unstable results" unless digest == expected
      stages
    end
    elapsed = clock - wall
    used = clock(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu
    allocated = GC.stat(:total_allocated_objects) - before
    percentiles(rows).merge("wall_us" => elapsed, "cpu_us" => used, "allocated_objects" => allocated,
      "storage_bytes" => 0, "digest" => expected)
  end

  def calibrate(size)
    synthetic = (1..20).map { |i| {"assign_us" => i, "merge_us" => 100 + i, "serialize_us" => 200 + i} }
    check = percentiles(synthetic)
    raise "mixed stages" unless check.values_at("assign_us", "merge_us", "serialize_us") == [19, 119, 219]
    direct = sample(size)
    raise "invalid CPU" unless direct.fetch("cpu_us").positive?
    raise "invalid timing" unless check.keys.all? { |key| direct.fetch(key).between?(1, direct.fetch("wall_us") - 1) }

    {"calibration" => check, "direct" => direct}
  end

  def gate(resources:, script: __FILE__)
    require "open3"
    require_relative "quality" if resources
    episode = JSON.parse(File.read(script.delete_suffix(".rb") + "-episode.json"))
    budget = episode.fetch("gate")
    size = budget.fetch("size")
    ceilings = resources ? episode.fetch("ceilings") : budget.slice("allocated_objects")
    calibration = calibrate(size)
    command = [RbConfig.ruby, "-Ilib", script, "measure", size.to_s]
    command.unshift("/usr/bin/time", *QualityPressure.time_arguments) if resources
    rows = Array.new(3) do
      output, log, status = Open3.capture3(*command)
      abort "sample failed: #{log}" unless status.success?

      row = JSON.parse(output)
      row["rss_bytes"] = QualityPressure.peak_rss(log) if resources
      row
    end
    medians = ceilings.keys.to_h { |key| [key, rows.map { |row| row.fetch(key) }.sort[1]] }
    failures = ceilings.keys.select { |key| medians.fetch(key) > ceilings.fetch(key) }
    failures << "digest" unless rows.all? { |row| row.fetch("digest") == budget.fetch("digest") }
    puts JSON.generate(calibration: calibration, samples: rows, medians: medians, failures: failures)
    exit 1 unless failures.empty?
  end
end

if $PROGRAM_NAME == __FILE__
  abort "run make native-extension first" unless Polyrun::Coverage::Merge.native_acceleration?
  ENV.delete("POLYRUN_HRW_FAST_SCORE")
  mode = ARGV.fetch(0)
  size = Integer(ARGV.fetch(1, "1024"))
  abort "positive load required" unless size.positive?
  case mode
  when "calibrate" then puts JSON.generate(ContractPressure.calibrate(size))
  when "measure" then puts JSON.generate(ContractPressure.sample(size))
  when "gate", "resources" then ContractPressure.gate(resources: mode == "resources")
  else abort "expected calibrate, measure, gate or resources"
  end
end
