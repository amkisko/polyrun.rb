# frozen_string_literal: true

require "tmpdir"
require_relative "contracts"
require "polyrun/timing/merge"
require "polyrun/timing/summary"

module TimingPressure
  include ContractPressure
  extend self

  def check(resources)
    gate(resources: resources, script: __FILE__)
  end

  def fixture(root, size)
    Array.new(3) do |index|
      file = File.join(root, "#{index}.json")
      rows = size.times.to_h do |i|
        seconds = i % 17 + 1
        value = case index
        when 0 then seconds
        when 1 then {"mean" => seconds, "runs" => 2}
        when 2 then {"last_seconds" => seconds * 2, "runs" => i.even? ? 0 : 1}
        end
        ["spec/unit_#{i}.rb", value]
      end
      File.write(file, JSON.generate(rows))
      file
    end
  end

  def run(files, output, size)
    start = clock
    merged = Polyrun::Timing::Merge.merge_files(files)
    combined = clock
    ranked = Polyrun::Timing::Summary.ranked_entries(merged)
    sorted = clock
    File.write(output, JSON.generate(merged))
    costs = Polyrun::Partition::Plan.load_timing_costs(output)
    loaded = clock
    raise "lost observations" unless merged.size == size && costs.size == size
    weights = costs.values
    size.times do |i|
      seconds = i % 17 + 1
      row = merged.fetch("spec/unit_#{i}.rb")
      expected = i.even? ? [3, seconds, seconds] : [4, seconds * 1.25, seconds * 2]
      raise "wrong result at #{i}" unless row.values_at("runs", "mean", "p95") == expected && weights[i] == expected.last
    end
    stages = {"merge_us" => combined - start, "rank_us" => sorted - combined, "reload_us" => loaded - sorted}
    [stages, Digest::SHA256.hexdigest(JSON.generate([merged, ranked, weights]))]
  end

  def sample(size)
    Dir.mktmpdir do |root|
      files = fixture(root, size)
      output = File.join(root, "merged.json")
      _, expected = run(files, output, size)
      GC.start
      before = GC.stat(:total_allocated_objects)
      cpu = clock(Process::CLOCK_PROCESS_CPUTIME_ID)
      wall = clock
      rows = Array.new(3) do
        stages, digest = run(files, output, size)
        raise "unstable results" unless digest == expected
        stages
      end
      elapsed = clock - wall
      used = clock(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu
      allocated = GC.stat(:total_allocated_objects) - before
      percentiles(rows).merge("wall_us" => elapsed, "cpu_us" => used, "allocated_objects" => allocated,
        "storage_bytes" => (files + [output]).sum { |file| File.size(file) }, "digest" => expected)
    end
  end

  def calibrate(size)
    synthetic = (1..20).map { |i| {"merge_us" => i, "rank_us" => i + 100, "reload_us" => i + 200} }
    check = percentiles(synthetic)
    raise "mixed stages" unless check.values_at("merge_us", "rank_us", "reload_us") == [19, 119, 219]
    direct = sample(size)
    raise "invalid CPU" unless direct.fetch("cpu_us").positive?
    raise "invalid timing" unless check.keys.all? { |key| direct.fetch(key).between?(1, direct.fetch("wall_us") - 1) }

    {"calibration" => check, "direct" => direct}
  end
end

if $PROGRAM_NAME == __FILE__
  mode = ARGV.fetch(0)
  size = Integer(ARGV.fetch(1, "2048"))
  abort "positive load required" unless size.positive?
  case mode
  when "calibrate" then puts JSON.generate(TimingPressure.calibrate(size))
  when "measure" then puts JSON.generate(TimingPressure.sample(size))
  when "gate", "resources" then TimingPressure.check(mode == "resources")
  else abort "expected calibrate, measure, gate or resources"
  end
end
