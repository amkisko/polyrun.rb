# frozen_string_literal: true

require_relative "backlog"

module DrainPressure
  include BacklogPressure
  extend self

  BATCH = 4

  def check(resources)
    gate(resources: resources, script: __FILE__)
  end

  def growth
    require "open3"
    limits = JSON.parse(File.read(File.join(__dir__, "drain-episode.json"))).fetch("growth")
    limits.each do |limit|
      samples = Array.new(3) do
        args = limit.values_at("size", "batch").map(&:to_s)
        output, status = Open3.capture2(RbConfig.ruby, "-Ilib", __FILE__, "writes", *args)
        abort "drain failed" unless status.success?

        row = JSON.parse(output)
        abort "wrong outcomes" unless row.fetch("digest") == limit.fetch("digest")

        row.fetch("bytes")
      end
      puts JSON.generate(limit.merge("samples" => samples))
      abort "drain write budget exceeded" if samples.sort[1] > limit.fetch("bytes")
    end
  end

  def input(size)
    Array.new(size) { |i| format("spec/case_%06d.rb", i) }
  end

  def drain(store, paths, batch)
    paths.each_slice(batch).map do |slice|
      start = clock
      reply = store.claim!(worker_id: "one", batch_size: batch)
      claimed = clock
      store.ack!(worker_id: "one", lease_id: reply.fetch("lease_id"))
      finished = clock
      raise "wrong claim" unless reply.fetch("paths") == slice

      {"claim_us" => claimed - start, "ack_us" => finished - claimed}
    end
  end

  def verify(store, paths)
    state = Polyrun::Queue::FileStore.new(store.root).status
    raise "wrong state" unless state == {"leases" => 0, "pending" => 0, "done" => paths.size}

    counts = JSON.parse(File.read(File.join(store.root, "path_attempts.json")))
    raise "stale counters" unless counts == {}
    raise "unexpected quarantine" if File.size?(File.join(store.root, "failed.jsonl"))

    done = File.readlines(File.join(store.root, "done.jsonl")).map { |line| JSON.parse(line) }
    raise "wrong completion sequence" unless done == paths

    Digest::SHA256.hexdigest(JSON.generate([state, counts, done]))
  end

  def sample(size, batch = BATCH)
    Dir.mktmpdir do |root|
      paths = input(size)
      warm = fixture(File.join(root, "warm"), paths)
      drain(warm, paths, batch)
      expected = verify(warm, paths)
      store = fixture(File.join(root, "sample"), paths)
      GC.start
      before = GC.stat(:total_allocated_objects)
      cpu = clock(Process::CLOCK_PROCESS_CPUTIME_ID)
      wall = clock
      rows = drain(store, paths, batch)
      elapsed = clock - wall
      used = clock(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu
      allocated = GC.stat(:total_allocated_objects) - before
      raise "unstable results" unless verify(store, paths) == expected

      percentiles(rows).merge("wall_us" => elapsed, "cpu_us" => used, "allocated_objects" => allocated,
        "storage_bytes" => storage(store.root), "digest" => expected)
    end
  end

  def count_bytes(root, totals, reads)
    counters = File.join(root, "path_attempts.json")
    completions = File.join(root, "done.jsonl")
    File.singleton_class.prepend(Module.new do
      %i[read binread].each do |method|
        define_method(method) do |path, *args, **options|
          result = super(path, *args, **options)
          reads[File.basename(path)] += result.bytesize if result && (path == counters || path == completions)
          result
        end
      end
      define_method(:rename) do |source, destination|
        name = File.basename(destination)
        totals[name] += File.size(source) if %w[intent.json queue.json path_attempts.json].include?(name)
        super(source, destination)
      end
    end)
  end

  def writes(size, batch)
    Dir.mktmpdir do |root|
      paths = input(size)
      store = fixture(root, paths)
      totals = Hash.new(0)
      reads = Hash.new(0)
      count_bytes(store.root, totals, reads)
      drain(store, paths, batch)
      {size: size, batch: batch, replacements: totals, bytes: totals.values.sum, reads: reads.dup, digest: verify(store, paths)}
    end
  end
end

if $PROGRAM_NAME == __FILE__
  ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "2"
  mode = ARGV.fetch(0)
  size = Integer(ARGV.fetch(1, "256"))
  batch = Integer(ARGV.fetch(2, DrainPressure::BATCH.to_s))
  abort "expected positive size and batch" unless size.positive? && batch.positive?
  case mode
  when "calibrate" then puts JSON.generate(DrainPressure.calibrate(size))
  when "measure" then puts JSON.generate(DrainPressure.sample(size, batch))
  when "writes" then puts JSON.generate(DrainPressure.writes(size, batch))
  when "growth" then DrainPressure.growth
  when "gate", "resources" then DrainPressure.check(mode == "resources")
  else abort "expected calibrate, measure, writes, growth, gate or resources"
  end
end
