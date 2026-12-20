# frozen_string_literal: true

require_relative "backlog"

module RetryPressure
  include BacklogPressure
  extend self

  WORK = Array.new(24) { |i| "work-#{i}" }.freeze
  HALF = WORK.size / 2

  def check(resources)
    gate(resources: resources, script: __FILE__)
  end

  def return_work(store, paths)
    return if paths.empty?

    claim = store.claim!(worker_id: "lost", batch_size: paths.size)
    raise "unexpected batch" unless claim.fetch("paths") == paths
    raise "missing reclaim" unless store.reclaim_lease!(claim.fetch("lease_id")) == paths.size
  end

  def fixture(root, failures)
    store = Polyrun::Queue::FileStore.new(root)
    store.init!(failures + WORK)
    2.times { return_work(store, failures) }
    raise "wrong initial work" unless store.status == {"pending" => WORK.size, "leases" => 0, "done" => 0}

    store
  end

  def run(store)
    first = WORK.take(HALF).map { |path| cycle(store, path) }
    rest = WORK.drop(HALF)
    return_work(store, rest)
    second = rest.map { |path| cycle(store, path) }
    first.zip(second).map do |fresh, retried|
      {"fresh_ack_us" => fresh.fetch("ack_us"), "retry_ack_us" => retried.fetch("ack_us")}
    end
  end

  def verify(store, failures)
    state = store.status
    raise "lost work" unless state == {"pending" => 0, "done" => WORK.size, "leases" => 0}

    done = File.readlines(File.join(store.root, "done.jsonl")).map { |line| JSON.parse(line) }
    raise "wrong completions" unless done == WORK

    verify_failures(store, failures)
    counts = JSON.parse(File.read(File.join(store.root, "path_attempts.json")))
    raise "wrong counters" unless counts == failures.to_h { |path| [path, 2] }

    Digest::SHA256.hexdigest(JSON.generate([state, done, counts]))
  end

  def verify_failures(store, failures)
    failed = File.join(store.root, "failed.jsonl")
    rows = File.exist?(failed) ? File.readlines(failed).map { |line| JSON.parse(line) } : []
    raise "wrong failures" unless rows.map { |row| row.fetch("path") } == failures
    raise "wrong evidence" unless rows.all? { |row| row.values_at("worker_id", "attempts") == ["lost", 2] }
  end

  def failure_paths(size)
    Array.new(size) { |i| format("spec/fail_%06d.rb", i) }
  end

  def sample(size)
    Dir.mktmpdir do |root|
      failures = failure_paths(size)
      warm = fixture(File.join(root, "warm"), failures)
      run(warm)
      expected = verify(warm, failures)
      store = fixture(File.join(root, "measured"), failures)
      GC.start
      before = GC.stat(:total_allocated_objects)
      cpu = clock(Process::CLOCK_PROCESS_CPUTIME_ID)
      wall = clock
      rows = run(store)
      elapsed = clock - wall
      used = clock(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu
      allocated = GC.stat(:total_allocated_objects) - before
      raise "unstable results" unless verify(store, failures) == expected

      percentiles(rows).merge("wall_us" => elapsed, "cpu_us" => used, "allocated_objects" => allocated,
        "storage_bytes" => storage(store.root), "digest" => expected)
    end
  end

  # Count logical replacement bytes in a separate process, outside the timing probe.
  def writes(size)
    Dir.mktmpdir do |root|
      failures = failure_paths(size)
      store = fixture(root, failures)
      paths = %w[intent.json path_attempts.json].map { |name| File.join(store.root, name) }
      totals = Hash.new(0)
      File.singleton_class.prepend(Module.new do
        define_method(:rename) do |source, destination|
          totals[File.basename(destination)] += File.size(source) if paths.include?(destination)
          super(source, destination)
        end
      end)
      first = WORK.take(HALF)
      first.each { |path| cycle(store, path) }
      fresh = totals.dup
      rest = WORK.drop(HALF)
      return_work(store, rest)
      totals.clear
      rest.each { |path| cycle(store, path) }
      {size: size, fresh: fresh, retried: totals, digest: verify(store, failures)}
    end
  end

  def calibrate(size)
    control = (1..20).map { |i| {"fresh_ack_us" => i, "retry_ack_us" => i + 100} }
    check = percentiles(control)
    raise "mixed stages" unless check.values_at("fresh_ack_us", "retry_ack_us") == [19, 119]

    direct = sample(size)
    raise "invalid CPU" unless direct.fetch("cpu_us").positive?
    raise "invalid timing" unless check.keys.all? { |key| direct.fetch(key).between?(1, direct.fetch("wall_us") - 1) }

    {"calibration" => check, "direct" => direct}
  end
end

if $PROGRAM_NAME == __FILE__
  ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "2"
  mode = ARGV.fetch(0)
  size = Integer(ARGV.fetch(1, "2048"))
  abort "expected a nonnegative failure count" if size.negative?
  case mode
  when "calibrate" then puts JSON.generate(RetryPressure.calibrate(size))
  when "measure" then puts JSON.generate(RetryPressure.sample(size))
  when "writes" then puts JSON.generate(RetryPressure.writes(size))
  when "gate", "resources" then RetryPressure.check(mode == "resources")
  else abort "expected calibrate, measure, writes, gate or resources"
  end
end
