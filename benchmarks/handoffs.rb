# frozen_string_literal: true

require_relative "drain"

module HandoffPressure
  include DrainPressure
  extend self

  def workers
    @workers ||= Integer(ENV.fetch("HANDOFF_WORKERS", "2"))
  end

  def check(resources)
    abort "resource fixture requires two stores" unless workers == 2

    gate(resources: resources, script: __FILE__)
  end

  def turn(store, worker, batch, expected)
    start = clock
    claim = store.claim!(worker_id: worker, batch_size: batch)
    claimed = clock
    store.ack!(worker_id: worker, lease_id: claim.fetch("lease_id"))
    finished = clock
    raise "wrong claim" unless claim.fetch("paths") == expected

    {"claim_us" => claimed - start, "ack_us" => finished - claimed}
  end

  def drain(store, paths, batch)
    owners = Array.new(workers) { |i| [store.class.new(store.root), "worker-#{i}"] }
    paths.each_slice(batch).with_index.map do |expected, i|
      owner, worker = owners[i % workers]
      turn(owner, worker, batch, expected)
    end
  end

  def child(root, index, paths, batch)
    store = Polyrun::Queue::FileStore.new(root)
    reads = Hash.new(0)
    count_bytes(store.root, Hash.new(0), reads)
    $stdout.sync = true
    while (line = $stdin.gets)
      offset = Integer(line)
      reads.clear
      turn(store, "worker-#{index}", batch, paths.slice(offset, batch))
      puts JSON.generate(reads)
    end
    exit! 0
  rescue => error
    warn error.message
    exit! 1
  end

  def reap(children)
    children.each(&:close_write)
    statuses = children.map do |pipe|
      pipe.close
      $?.success?
    end
    raise "handoff worker failed" unless statuses.all?
  end

  def processes(size, batch)
    Dir.mktmpdir do |root|
      paths = input(size)
      store = fixture(root, paths)
      children = []
      reads = Hash.new(0)
      begin
        workers.times do |index|
          pipe = IO.popen("-", "r+")
          child(root, index, paths, batch) unless pipe
          children << pipe
        end
        (size / batch).times do |index|
          pipe = children[index % workers]
          pipe.puts(index * batch)
          JSON.parse(pipe.readline).each { |name, bytes| reads[name] += bytes }
        end
      ensure
        reap(children)
      end
      {reads: reads, digest: verify(store, paths)}
    end
  end

  def counter_samples(mode, size, batch, expected, suffix)
    require "open3"
    Array.new(3) do
      data, status = Open3.capture2(RbConfig.ruby, "-Ilib", __FILE__, mode, size.to_s, batch.to_s)
      abort "worker failed" unless status.success?

      row = JSON.parse(data)
      abort "wrong outcome" unless row.fetch("digest") == expected
      abort "wrong suffix reads" unless row.dig("reads", "done.jsonl") == suffix

      row.dig("reads", "path_attempts.json")
    end
  end

  def check_reads(size, batch)
    paths = input(size)
    checkpoint = JSON.generate(paths.to_h { |path| [path, 1] }).bytesize
    batches = size / batch
    step = (JSON.generate(paths.first).bytesize + 1) * batch
    suffix = step * (batches - 1)
    expected = Digest::SHA256.hexdigest(JSON.generate([{"pending" => 0, "done" => size, "leases" => 0}, {}, paths]))
    %w[writes processes].each do |mode|
      samples = counter_samples(mode, size, batch, expected, suffix)
      limit = 2 * checkpoint
      puts JSON.generate(mode: mode, size: size, batch: batch, workers: workers,
        counter_bytes: samples, limit: limit, suffix_bytes: suffix)
      abort "counter read budget exceeded" unless samples.sort[1] == limit
    end
  end
end

if $PROGRAM_NAME == __FILE__
  ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "2"
  mode = ARGV.fetch(0)
  size = Integer(ARGV.fetch(1, "256"))
  batch = Integer(ARGV.fetch(2, "4"))
  abort "expected equal batches with repeated turns" unless batch.positive? && (size % batch).zero? &&
    HandoffPressure.workers.between?(2, 16) && size / batch > HandoffPressure.workers
  case mode
  when "calibrate" then puts JSON.generate(HandoffPressure.calibrate(size))
  when "measure" then puts JSON.generate(HandoffPressure.sample(size, batch))
  when "writes" then puts JSON.generate(HandoffPressure.writes(size, batch))
  when "processes" then puts JSON.generate(HandoffPressure.processes(size, batch))
  when "gate" then HandoffPressure.check_reads(size, batch)
  when "allocations", "resources" then HandoffPressure.check(mode == "resources")
  else abort "expected calibrate, measure, writes, processes, gate, allocations or resources"
  end
end
