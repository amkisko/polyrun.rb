# frozen_string_literal: true

require_relative "contracts"
require "tmpdir"
require "polyrun/queue/file_store"

module LeasePressure
  include ContractPressure
  extend self

  STAGES = %w[status_us reclaim_us claim_us].freeze

  def check(resources)
    gate(resources: resources, script: __FILE__)
  end

  def fixture(root, size)
    store = Polyrun::Queue::FileStore.new(root)
    store.init!([])
    times = Array.new(size) { |i| Time.utc(2000) + Rational(i, 1_000_000_000) }
    paths = Array.new(size) { |i| "spec/item-#{i}.rb" }
    leases = paths.each_index.to_h do |i|
      stamp = times[i].iso8601(i.zero? ? 0 : 9)
      [format("%036d", i), {"worker_id" => "worker-#{i % 8}", "paths" => [paths[i]],
                            "claimed_at" => stamp, "heartbeat_at" => stamp, "attempts" => 0}]
    end
    File.write(File.join(root, "leases.json"), JSON.generate(leases))
    [store, times, paths.reverse]
  end

  def run(store, times, expected)
    before = Time.now
    start = clock
    details = store.status(detailed: true).fetch("lease_details")
    listed = clock
    after = Time.now
    count = store.reclaim!(older_than: 60)
    reclaimed = clock
    result = store.claim!(worker_id: "replacement", batch_size: expected.size)
    finished = clock
    verify(details, times, before, after)
    raise "wrong recovery" unless count == expected.size && result.fetch("paths") == expected
    raise "wrong remainder" unless store.status == {"pending" => 0, "leases" => 1, "done" => 0}

    durations = [listed - start, reclaimed - listed, finished - reclaimed]
    digest = Digest::SHA256.hexdigest(JSON.generate([details.map { |row| row.except("age_seconds") }, result["paths"]]))
    [STAGES.zip(durations).to_h, digest]
  end

  def verify(details, times, before, after)
    raise "wrong count" unless details.length == times.length

    details.each_with_index do |row, i|
      age = row.fetch("age_seconds")
      raise "wrong age" unless age.between?((before - times[i]).round(1), (after - times[i]).round(1))
      raise "wrong paths" unless row.fetch("paths_count") == 1
    end
  end

  def sample(size)
    Dir.mktmpdir do |root|
      inputs = Array.new(4) { |i| fixture(File.join(root, i.to_s), size) }
      _, expected = run(*inputs.shift)
      GC.start
      before = GC.stat(:total_allocated_objects)
      cpu = clock(Process::CLOCK_PROCESS_CPUTIME_ID)
      wall = clock
      rows = inputs.map do |args|
        stages, digest = run(*args)
        raise "unstable results" unless digest == expected
        stages
      end
      elapsed = clock - wall
      used = clock(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu
      allocated = GC.stat(:total_allocated_objects) - before
      percentiles(rows).merge("wall_us" => elapsed, "cpu_us" => used, "allocated_objects" => allocated,
        "storage_bytes" => storage(root), "digest" => expected)
    end
  end

  def storage(root)
    Dir.glob("**/*", base: root).sum do |entry|
      path = File.join(root, entry)
      File.file?(path) ? File.size(path) : 0
    end
  end

  def calibrate(size)
    control = (1..20).map { |i| STAGES.each_with_index.to_h { |name, j| [name, i + 100 * j] } }
    check = percentiles(control)
    raise "mixed stages" unless check.values_at(*STAGES) == [19, 119, 219]
    direct = sample(size)
    raise "invalid CPU" unless direct.fetch("cpu_us").positive?
    raise "invalid timing" unless STAGES.all? { |key| direct.fetch(key).between?(1, direct.fetch("wall_us") - 1) }

    {"calibration" => check, "direct" => direct}
  end
end

if $PROGRAM_NAME == __FILE__
  mode = ARGV.fetch(0)
  size = Integer(ARGV.fetch(1, "2048"))
  abort "positive load required" unless size.positive?
  case mode
  when "calibrate" then puts JSON.generate(LeasePressure.calibrate(size))
  when "measure" then puts JSON.generate(LeasePressure.sample(size))
  when "gate", "resources" then LeasePressure.check(mode == "resources")
  else abort "expected calibrate, measure, gate or resources"
  end
end
