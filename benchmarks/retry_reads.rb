# frozen_string_literal: true

require_relative "drain"

# Each instrumented run owns a separate process. Keep these timers out of the resource gates.
module RetryReads
  extend self

  def now
    Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)
  end

  def time(stage)
    start = now
    result = yield
    @times[stage] << now - start
    result
  end

  def instrument
    JSON.singleton_class.prepend(Module.new do
      def parse(...)
        RetryReads.time(:decode) { super }
      end

      def generate(...)
        RetryReads.time(:encode) { super }
      end
    end)
    File.prepend(Module.new do
      def fsync
        RetryReads.time(:sync) { super }
      end
    end)
    File.singleton_class.prepend(Module.new do
      %i[read binread].each do |method|
        define_method(method) do |path, *args, **options|
          data = RetryReads.time(:read) { super(path, *args, **options) }
          RetryReads.record(path, data) if data
          data
        end
      end
    end)
  end

  def record(path, data)
    @bytes[File.basename(path)] += data.bytesize if @sources.include?(path)
  end

  def summarize(times)
    times.transform_values do |samples|
      {calls: samples.size, total_ns: samples.sum, p95_ns: samples.sort.fetch((samples.size * 0.95).ceil - 1)}
    end
  end

  def calibrate
    fixture = %i[read decode encode sync].each_with_index.to_h do |name, i|
      [name, (1..20).map { |v| v + 100 * i }]
    end
    values = summarize(fixture).values.map { |row| row.fetch(:p95_ns) }
    raise "mixed timers" unless values == [19, 119, 219, 319]

    values
  end

  def run(store, paths, batch, reopen)
    paths.each_slice(batch) do |expected|
      owner = reopen ? store.class.new(store.root) : store
      claim = owner.claim!(worker_id: "one", batch_size: batch)
      raise "wrong claim" unless claim.fetch("paths") == expected

      owner = store.class.new(store.root) if reopen
      owner.ack!(worker_id: "one", lease_id: claim.fetch("lease_id"))
    end
  end

  def check(limit, batch, command, range)
    size = limit.fetch("size")
    script, metric = (command == "measure") ? [File.join(__dir__, "drain.rb"), "allocated_objects"] : [__FILE__, "read_bytes"]
    samples = Array.new(3) do
      output, status = Open3.capture2(RbConfig.ruby, "-Ilib", script, command, size.to_s, batch.to_s)
      abort "drain failed" unless status.success?

      row = JSON.parse(output)
      abort "wrong outcomes" unless row.fetch("digest") == limit.fetch("digest")

      row.fetch(metric)
    end
    puts JSON.generate(size: size, batch: batch, command: command, metric: metric, samples: samples, limit: range.end)
    abort "retry drain outside budget" unless range.cover?(samples.sort[1])
  end

  def read_bounds(size, batch)
    paths = DrainPressure.input(size)
    checkpoint = JSON.generate(paths.to_h { |path| [path, 1] }).bytesize
    step = (JSON.generate(paths.first).bytesize + 1) * batch
    batches = size / batch
    cold = 2 * checkpoint + step * (batches - 1)
    [cold, (2 * checkpoint + step * (batches - 1))..(4 * checkpoint)]
  end

  def gate
    require "open3"
    trial = JSON.parse(File.read(File.join(__dir__, "retry-reads-episode.json"))).fetch("gate")
    batch = DrainPressure::BATCH
    cold, warm = read_bounds(trial.fetch("size"), batch)
    check(trial, batch, "reopen", cold..cold)
    check(trial, batch, "measure", 1..trial.fetch("allocated_objects"))
    check(trial, batch, "profile", warm.begin..trial.fetch("read_bytes"))
    JSON.parse(File.read(File.join(__dir__, "drain-episode.json"))).fetch("growth").each do |limit|
      check(limit, limit.fetch("batch"), "profile", read_bounds(limit.fetch("size"), limit.fetch("batch")).last)
    end
  end

  def profile(size, batch, reopen)
    Dir.mktmpdir do |root|
      paths = DrainPressure.input(size)
      store = DrainPressure.fixture(root, paths)
      @sources = %w[done.jsonl path_attempts.json].map { |name| File.join(store.root, name) }
      @times = Hash.new { |hash, key| hash[key] = [] }
      @bytes = Hash.new(0)
      instrument
      start = now
      run(store, paths, batch, reopen)
      elapsed = now - start
      stages = summarize(@times)
      raise "invalid clocks" unless stages.values.sum { |row| row.fetch(:total_ns) }.between?(1, elapsed)

      {size: size, batch: batch, reopen: reopen, stages: stages, wall_ns: elapsed,
       files: @bytes.dup, read_bytes: @bytes.values.sum, digest: DrainPressure.verify(store, paths)}
    end
  end
end

if $PROGRAM_NAME == __FILE__
  ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "2"
  mode = ARGV.fetch(0)
  size = Integer(ARGV.fetch(1, "256"))
  batch = Integer(ARGV.fetch(2, "4"))
  abort "expected positive size and batch" unless size.positive? && batch.positive?
  case mode
  when "gate" then RetryReads.gate
  when "calibrate" then puts JSON.generate(calibration: RetryReads.calibrate, direct: RetryReads.profile(size, batch, false))
  when "profile", "reopen" then puts JSON.generate(RetryReads.profile(size, batch, mode == "reopen"))
  else abort "expected calibrate, profile, reopen or gate"
  end
end
