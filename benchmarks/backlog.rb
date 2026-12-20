# frozen_string_literal: true

require_relative "contracts"
require "polyrun/queue/file_store"
require "tmpdir"

module BacklogPressure
  include ContractPressure
  extend self

  STEPS = 24

  def check(resources)
    gate(resources: resources, script: __FILE__)
  end

  def fixture(root, paths)
    store = Polyrun::Queue::FileStore.new(root)
    store.init!(paths)
    store.claim!(worker_id: "lost", batch_size: paths.size)
    raise "incomplete recovery" unless store.reclaim!(worker_id: "lost") == paths.size

    store
  end

  def cycle(store, expected)
    start = clock
    result = store.claim!(worker_id: "one", batch_size: 1)
    claimed = clock
    store.ack!(worker_id: "one", lease_id: result.fetch("lease_id"))
    finished = clock
    raise "wrong claim" unless result.fetch("paths") == [expected]

    {"claim_us" => claimed - start, "ack_us" => finished - claimed}
  end

  def verify(store, paths)
    state = store.status
    raise "lost work" unless state == {"leases" => 0, "done" => STEPS, "pending" => paths.size - STEPS}

    done = File.readlines(File.join(store.root, "done.jsonl")).map { |line| JSON.parse(line) }
    raise "duplicate completion" unless done == paths.take(STEPS)

    Digest::SHA256.hexdigest(JSON.generate([state, done]))
  end

  def warmup(root, paths)
    warm = fixture(File.join(root, "warm"), paths)
    paths.take(STEPS).each { |path| cycle(warm, path) }
    verify(warm, paths)
  end

  def sample(size)
    Dir.mktmpdir do |root|
      paths = Array.new(size) { |i| format("spec/case_%06d.rb", i) }
      expected = warmup(root, paths)
      store = fixture(File.join(root, "sample"), paths)
      GC.start
      before = GC.stat(:total_allocated_objects)
      cpu = clock(Process::CLOCK_PROCESS_CPUTIME_ID)
      wall = clock
      rows = paths.take(STEPS).map { |path| cycle(store, path) }
      elapsed = clock - wall
      used = clock(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu
      allocated = GC.stat(:total_allocated_objects) - before
      raise "unstable results" unless verify(store, paths) == expected

      percentiles(rows).merge("wall_us" => elapsed, "cpu_us" => used, "allocated_objects" => allocated,
        "storage_bytes" => storage(store.root), "digest" => expected)
    end
  end

  def storage(root)
    Dir.glob("**/*", base: root).sum do |entry|
      file = File.join(root, entry)
      File.file?(file) ? File.size(file) : 0
    end
  end

  def calibrate(size)
    control = (1..20).map { |i| {"claim_us" => i, "ack_us" => i + 100} }
    check = percentiles(control)
    raise "mixed stages" unless check.values_at("claim_us", "ack_us") == [19, 119]

    direct = sample(size)
    raise "invalid CPU" unless direct.fetch("cpu_us").positive?
    raise "invalid timing" unless check.keys.all? { |key| direct.fetch(key).between?(1, direct.fetch("wall_us") - 1) }

    {"calibration" => check, "direct" => direct}
  end
end

if $PROGRAM_NAME == __FILE__
  mode = ARGV.fetch(0)
  size = Integer(ARGV.fetch(1, "2048"))
  abort "load must exceed #{BacklogPressure::STEPS}" unless size > BacklogPressure::STEPS
  case mode
  when "calibrate" then puts JSON.generate(BacklogPressure.calibrate(size))
  when "measure" then puts JSON.generate(BacklogPressure.sample(size))
  when "gate", "resources" then BacklogPressure.check(mode == "resources")
  else abort "expected calibrate, measure, gate or resources"
  end
end
