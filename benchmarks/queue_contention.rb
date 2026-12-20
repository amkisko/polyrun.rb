# frozen_string_literal: true

require_relative "drain"
require "timeout"

module QueueContention
  extend self

  STAGES = %i[open wait hold sync claim ack].freeze

  def now
    Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)
  end

  def record(stage, elapsed)
    @samples.fetch(stage) << elapsed
  end

  module Timers
    def flock(mode)
      start = QueueContention.now
      result = super
      QueueContention.acquired(start)
      result
    end

    def fsync
      start = QueueContention.now
      result = super
      QueueContention.record(:sync, QueueContention.now - start)
      result
    end
  end

  def acquired(start)
    @locked = now
    record(:open, start - @opening)
    record(:wait, @locked - start)
  end

  def opening
    @opening = now
  end

  def releasing
    record(:hold, now - @locked)
  end

  def instrument(root)
    @samples = STAGES.to_h { |name| [name, []] }
    File.prepend(Timers)
    lock = File.join(root, "lock")
    File.singleton_class.prepend(Module.new do
      define_method(:open) do |path, *args, **options, &block|
        next super(path, *args, **options, &block) unless path == lock

        QueueContention.opening
        super(path, *args, **options) do |file|
          result = block.call(file)
          QueueContention.releasing
          result
        end
      end
    end)
  end

  def worker(root, index, turns, batch)
    store = Polyrun::Queue::FileStore.new(root)
    owner = "worker-#{index}"
    instrument(root)
    $stdout.sync = true
    puts "ready"
    exit! 2 unless $stdin.gets
    turns.times do
      start = now
      lease = store.claim!(worker_id: owner, batch_size: batch)
      record(:claim, now - start)
      raise "short batch" unless lease.fetch("paths").size == batch

      start = now
      store.ack!(worker_id: owner, lease_id: lease.fetch("lease_id"))
      record(:ack, now - start)
    end
    puts JSON.generate(@samples)
    exit! 0
  rescue => error
    warn error.message
    exit! 1
  end

  def compete(root, workers, turns, batch)
    pipes = []
    workers.times do |index|
      pipe = IO.popen("-", "r+")
      worker(root, index, turns, batch) unless pipe
      pipes << pipe
    end
    raise "startup" unless pipes.all? { |pipe| pipe.readline.chomp == "ready" }

    started = now
    pipes.each { |pipe| pipe.puts "start" }
    results = pipes.map { |pipe| JSON.parse(pipe.readline, symbolize_names: true) }
    elapsed = now - started
    statuses = pipes.map do |pipe|
      pipe.close
      $?.success?
    end
    raise "worker failed" unless statuses.all?

    [results, elapsed]
  ensure
    pipes&.each do |pipe|
      next if pipe.closed?

      begin
        Process.kill("KILL", pipe.pid)
      rescue Errno::ESRCH
        # A failed worker may already have exited.
      ensure
        pipe.close
      end
    end
  end

  def summarize(samples)
    ordered = samples.sort
    {count: ordered.size, p50: ordered.fetch((ordered.size - 1) / 2),
     p95: ordered.fetch((ordered.size * 95 - 1) / 100), max: ordered.last}
  end

  def verify(store, paths)
    events = File.readlines(File.join(store.root, "ledger.jsonl")).map { |line| JSON.parse(line) }
    completed = events.select { |row| row.key?("ACK") }.flat_map { |row| row.fetch("paths") }
    raise "lost work" unless completed.sort == paths

    DrainPressure.verify(store, completed)
  end

  def measurements(results, elapsed, operations)
    samples = STAGES.to_h { |stage| [stage, results.flat_map { |row| row.fetch(stage) }] }
    %i[open wait hold].each { |key| raise "missing measurements" unless samples[key].size == operations * 2 }
    %i[claim ack].each { |key| raise "missing operations" unless samples[key].size == operations }
    raise "invalid holds" unless samples[:hold].sum.between?(samples[:sync].sum, elapsed)

    samples.transform_values { |v| summarize(v) }
  end

  def run(workers, turns, batch)
    size = workers * turns * batch
    Dir.mktmpdir do |root|
      paths = DrainPressure.input(size)
      store = DrainPressure.fixture(root, paths)
      results, elapsed = Timeout.timeout(60) { compete(root, workers, turns, batch) }
      verify(store, paths)
      {workers: workers, paths: size, batch: batch, wall_ns: elapsed, stages_ns: measurements(results, elapsed, workers * turns),
       worker_wait_ns: results.map { |row| row.fetch(:wait).sum }.sort}
    end
  end
end

if $PROGRAM_NAME == __FILE__
  ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "2"
  if ARGV.first == "calibrate"
    values = QueueContention::STAGES.each_index.map do |i|
      QueueContention.summarize((1..20).map { |j| j + 100 * i }).fetch(:p95)
    end
    abort "mixed stages" unless values == [19, 119, 219, 319, 419, 519]
    puts JSON.generate(calibration: values, direct: QueueContention.run(2, 4, 4))
  else
    workers, turns, batch = ARGV.map { |arg| Integer(arg) }
    abort "expected workers, turns, batch" unless (1..16).cover?(workers) && (1..256).cover?(turns) && (1..64).cover?(batch)
    puts JSON.generate(QueueContention.run(workers, turns, batch))
  end
end
