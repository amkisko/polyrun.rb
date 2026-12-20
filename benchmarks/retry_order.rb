# frozen_string_literal: true

require "tmpdir"
require "polyrun/error"
require "polyrun/queue/file_store"

module RetryOrder
  extend self

  module InterruptedPublication
    def rename(source, destination)
      result = super
      raise Errno::EIO if destination == RetryOrder.target

      result
    end
  end

  attr_reader :target

  def interrupt(store)
    @target = File.join(store.root, "intent.json")
    store.reclaim!(older_than: 0)
    raise "missed interruption"
  rescue Errno::EIO
    raise unless File.file?(@target)
  ensure
    @target = nil
  end

  # Forward model. The last lease claimed returns to the front of the queue first.
  def expected(paths, split, limit)
    counts = Hash.new(0)
    retries = []
    failures = []
    [paths.drop(split), paths.take(split)].zip(%w[second first]).each do |batch, worker|
      batch.each do |path|
        count = counts[path] += 1
        if count >= limit
          failures << [path, worker, count]
        else
          retries << path
        end
      end
    end
    [retries, failures, counts]
  end

  def observe(root)
    store = Polyrun::Queue::FileStore.new(root)
    state = store.status
    raise "unstable replay" unless state == Polyrun::Queue::FileStore.new(root).status

    path = File.join(root, "failed.jsonl")
    failures = File.exist?(path) ? File.readlines(path).map { |line| JSON.parse(line).values_at("path", "worker_id", "attempts") } : []
    counts = JSON.parse(File.read(File.join(root, "path_attempts.json")))
    retries = store.claim!(worker_id: "reader", batch_size: 4).fetch("paths")
    raise "wrong state" unless state == {"pending" => retries.size, "leases" => 0, "done" => 0}

    [retries, failures, counts]
  end

  def check(paths, split, limit)
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = limit.to_s
    Dir.mktmpdir do |root|
      store = Polyrun::Queue::FileStore.new(root)
      store.init!(paths)
      store.claim!(worker_id: "first", batch_size: split)
      store.claim!(worker_id: "second", batch_size: paths.size - split)
      interrupt(store)
      ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = (limit + 1).to_s
      raise "wrong replay #{[paths, split, limit].inspect}" unless observe(root) == expected(paths, split, limit)
    end
  end
end

if $PROGRAM_NAME == __FILE__
  File.singleton_class.prepend(RetryOrder::InterruptedPublication)
  cases = %w[x y].repeated_permutation(4).to_a.product([1, 2, 3], [1, 2, 3, 4, 5])
  cases.each { |args| RetryOrder.check(*args) }
  puts JSON.generate(verified: cases.size)
end
