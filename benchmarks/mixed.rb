# frozen_string_literal: true

require_relative "drain"

module Mixed
  include DrainPressure
  extend self

  STAGES = %w[claim_us ack_us reclaim_us].freeze

  def check(resources)
    gate(resources: resources, script: __FILE__)
  end

  def calibrate(size)
    data = (1..20).map { |i| STAGES.each_with_index.to_h { |key, j| [key, i + 100 * j] } }
    values = percentiles(data)
    raise "stage mixing" unless values.values_at(*STAGES) == [19,119,219]
    direct = sample(size)
    raise "clock" unless direct["cpu_us"].positive? && STAGES.all? { |stage| direct.fetch(stage).between?(1, direct["wall_us"] - 1) }

    {calibration: values, direct: direct}
  end

  def cycle(store, pair)
    start = clock
    batch = store.claim!(worker_id: "lost", batch_size: 2)
    claimed = clock
    raise "wrong batch" unless batch["paths"] == pair
    store.ack_paths!(worker_id: "lost", lease_id: batch["lease_id"], paths: [pair.first])
    acknowledged = clock
    raise "wrong reclaim" unless store.reclaim_lease!(batch["lease_id"]) == 1
    reclaimed = clock
    retry_batch = store.claim!(worker_id: "next", batch_size: 1)
    raise "wrong retry" unless retry_batch["paths"] == [pair.last]
    store.ack!(worker_id: "next", lease_id: retry_batch["lease_id"])
    {"claim_us" => claimed - start, "ack_us" => acknowledged - claimed, "reclaim_us" => reclaimed - acknowledged}
  end

  def sample(size, instrument = false)
    Dir.mktmpdir do |root|
      paths = input(size)
      warm = fixture(File.join(root, "warm"), paths.take(8))
      paths.take(8).each_slice(2) { |pair| cycle(warm, pair) }
      verify(warm, paths.take(8))
      store = fixture(File.join(root, "measured"), paths)
      reads, writes = Hash.new(0), Hash.new(0)
      count_bytes(store.root, writes, reads) if instrument
      GC.start
      allocated = GC.stat(:total_allocated_objects)
      cpu = clock(Process::CLOCK_PROCESS_CPUTIME_ID)
      start = clock
      rows = paths.each_slice(2).map { |pair| cycle(store, pair) }
      wall = clock - start
      used = clock(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu
      count = GC.stat(:total_allocated_objects) - allocated
      totals = instrument ? {"reads" => reads.dup, "writes" => writes.dup} : {}
      percentiles(rows).merge(totals, "cpu_us" => used, "wall_us" => wall, "allocated_objects" => count,
        "storage_bytes" => storage(store.root), "digest" => verify(store, paths))
    end
  end
end

if $PROGRAM_NAME == __FILE__
  ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "3"
  size = Integer(ARGV.fetch(1, "128"))
  abort "even load required" unless size.even? && size.between?(8, 4096)
  case ARGV.first
  when "calibrate" then puts JSON.generate(Mixed.calibrate(size))
  when "measure", "bytes" then puts JSON.generate(Mixed.sample(size, ARGV.first == "bytes"))
  when "gate", "resources" then Mixed.check(ARGV.first == "resources")
  else abort "expected calibrate, measure, bytes, gate or resources"
  end
end
