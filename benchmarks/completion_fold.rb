# frozen_string_literal: true

require_relative "drain"
require "open3"

module CompletionFold
  extend self

  def finish(root, id)
    store = Polyrun::Queue::FileStore.new(root)
    GC.start
    before = GC.stat(:total_allocated_objects)
    cpu = ContractPressure.clock(Process::CLOCK_PROCESS_CPUTIME_ID)
    start = ContractPressure.clock
    store.ack!(worker_id: "last", lease_id: id)
    elapsed = ContractPressure.clock - start
    used = ContractPressure.clock(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu
    {wall_us: elapsed, cpu_us: used, allocated_objects: GC.stat(:total_allocated_objects) - before}
  end

  def isolated(root, id)
    require_relative "quality"
    command = "puts JSON.generate(CompletionFold.finish(*ARGV))"
    output, log, status = Open3.capture3("/usr/bin/time", *QualityPressure.time_arguments,
      RbConfig.ruby, "-Ilib", "-r#{File.expand_path(__FILE__)}", "-e", command, root, id)
    raise "fold failed: #{log}" unless status.success?

    peak = QualityPressure.peak_rss(log)
    raise "missing peak" unless peak.positive?

    JSON.parse(output).merge("peak_rss_bytes" => peak)
  end

  def sample(size, width)
    Dir.mktmpdir do |root|
      paths = DrainPressure.input(size).map { |path| path.ljust(width, "x") }
      store = DrainPressure.fixture(root, paths)
      batch = size / 4
      3.times do
        claim = store.claim!(worker_id: "first", batch_size: batch)
        store.ack!(worker_id: "first", lease_id: claim.fetch("lease_id"))
      end
      last = store.claim!(worker_id: "last", batch_size: batch)
      length = File.size(File.join(root, "done.jsonl"))
      raise "wrong suffix" unless length == 3 * batch * (width + 3)

      row = isolated(root, last.fetch("lease_id"))
      row.merge(size: size, width: width, suffix_bytes: length, digest: DrainPressure.verify(store, paths))
    end
  end

  def gate
    episode = JSON.parse(File.read(File.join(__dir__, "handoffs-episode.json")))
    budget = episode.fetch("fold").fetch("gate")
    peaks = Array.new(3) do
      row = sample(budget.fetch("size"), budget.fetch("width"))
      abort "wrong outcome" unless row.fetch(:digest) == budget.fetch("digest")

      row.fetch("peak_rss_bytes")
    end
    puts JSON.generate(samples: peaks, limit: budget.fetch("peak_rss_bytes"))
    abort "completion fold RSS exceeded" if peaks.sort[1] > budget.fetch("peak_rss_bytes")
  end
end

if $PROGRAM_NAME == __FILE__
  ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "2"
  if ARGV == ["gate"]
    CompletionFold.gate
    exit
  end
  size, width = ARGV.map { |value| Integer(value) }
  abort "expected a multiple of four and a path width" unless size&.positive? && (size % 4).zero? && width && width >= 19
  puts JSON.generate(CompletionFold.sample(size, width))
end
