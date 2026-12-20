# frozen_string_literal: true

require_relative "drain"
require "polyrun/log"
require "polyrun/queue/worker_loop"

module BatchLoss
  extend self
  def now
    Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond)
  end

  def run(batch)
    Dir.mktmpdir do |root|
      store = Polyrun::Queue::FileStore.new(root)
      paths = Array.new(32) { |i| i.to_s }
      store.init!(paths)
      # Record actual completed commands independently of the queue ACK.
      command = [RbConfig.ruby, "--disable-gems", "-e", <<~'CODE', root]
        root = ARGV.shift
        start = Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond)
        ARGV.each { |item| sleep(item.to_i % 7 == 0 ? 0.012 : 0.001) }
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond) - start
        File.open(File.join(root, "runs"), "a") { |file| file.puts([elapsed, *ARGV].join(",")) }
      CODE
      started = now
      lost = fork do
        Polyrun::Queue::WorkerLoop.run(store: store, worker_id: "lost", batch: batch, cmd: command, on_failure: "stop") do |code|
          exit!(code.zero? ? 17 : 1)
        end
        exit! 1
      end
      raise "wrong cut" unless Process.wait2(lost).last.exitstatus == 17
      cut = now
      raise "missing loss" unless store.reclaim!(worker_id: "lost") == batch
      reclaimed = now
      children = 2.times.map do |i|
        fork do
          result = Polyrun::Queue::WorkerLoop.run(store: store, worker_id: "new#{i}", batch: batch, cmd: command, on_failure: "stop")
          exit! result.fetch(:exit_code)
        end
      end
      raise "worker failed" unless children.map { |pid| Process.wait2(pid).last }.all?(&:success?)

      finished = now
      rows = File.readlines(File.join(root, "runs"), chomp: true).map { |line| line.split(",") }
      lost_time, *lost_paths = rows.shift
      replay = rows.select { |_, *items| items == lost_paths }
      raise "bad replay" unless replay.one? && lost_paths == paths.take(batch) && rows.flat_map { |r| r.drop(1) }.tally == paths.tally
      done = File.readlines(File.join(root, "done.jsonl")).map { |line| JSON.parse(line) }
      raise "bad drain" unless done.tally == paths.tally
      DrainPressure.verify(store, done)
      {batch: batch, lost_us: lost_time.to_i, reclaim_us: reclaimed-cut, replay_us: replay.first.first.to_i,
       drain_us: finished-reclaimed, total_us: finished-started, repeated_paths: lost_paths.size}
    end
  end
end

ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "3"
batches = [1,4,8,16]
5.times { |i| batches.rotate(i).each { |batch| puts JSON.generate(BatchLoss.run(batch)) } }
