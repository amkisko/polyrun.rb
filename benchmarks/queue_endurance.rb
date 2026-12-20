# frozen_string_literal: true

require "tmpdir"
require "polyrun/error"
require "polyrun/queue/file_store"

module QueueEndurance
  module_function

  def clock
    Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond)
  end

  def bytes(root)
    Dir.glob("**/*", base: root).sum do |entry|
      file = File.join(root, entry)
      File.file?(file) ? File.size(file) : 0
    end
  end

  def drain(store, worker)
    records = []
    loop do
      start = clock
      reply = store.claim!(worker_id: worker, batch_size: 1)
      break unless reply["lease_id"]

      store.ack!(worker_id: worker, lease_id: reply["lease_id"])
      records << [start, clock - start, reply.fetch("paths").first]
    end
    records
  end

  def parallel(store, workers, root)
    children = Array.new(workers) do |index|
      output = File.join(root, "worker-#{index}")
      pid = fork do
        File.write(output, JSON.generate(drain(store, "worker-#{index}")))
        exit! 0
      rescue => error
        warn error.message
        exit! 1
      end
      [pid, output]
    end
    statuses = children.map { |pid, _| Process.wait2(pid).last }
    raise "worker failure" unless statuses.all?(&:success?)

    children.map { |_, file| JSON.parse(File.read(file)) }
  end

  def p95(rows)
    rows.map { |row| row.fetch(1) }.sort.fetch((rows.length * 0.95).ceil - 1)
  end

  def run(size, workers, recovered)
    Dir.mktmpdir do |root|
      store = Polyrun::Queue::FileStore.new(File.join(root, "queue"))
      paths = Array.new(size) { |index| format("spec/case_%06d.rb", index) }
      store.init!(paths)
      if recovered
        store.claim!(worker_id: "lost", batch_size: size)
        raise "missing work" unless store.reclaim!(worker_id: "lost") == size
      end
      measure(store, root, workers, paths).merge(recovered: recovered)
    end
  end

  def measure(store, root, workers, paths)
    initial = bytes(store.root)
    peak_chunk = Dir.glob(File.join(store.root, "pending/*.json")).map { |file| File.size(file) }.max
    start = clock
    results = parallel(store, workers, root)
    elapsed = clock - start
    rows = results.flatten(1).sort_by(&:first)
    verify(store, paths, rows)
    quarter = paths.size / 4
    {paths: paths.size, workers: workers, commands: results.map(&:length), wall_us: elapsed,
     first_p95_us: p95(rows.first(quarter)), last_p95_us: p95(rows.last(quarter)),
     largest_initial_chunk_bytes: peak_chunk, initial_bytes: initial, final_bytes: bytes(store.root)}
  end

  def verify(store, paths, rows)
    raise "incorrect commands" unless rows.map(&:last).tally == paths.tally
    raise "unfinished work" unless store.status == {"pending" => 0, "leases" => 0, "done" => paths.size}

    done = File.readlines(File.join(store.root, "done.jsonl")).map { |line| JSON.parse(line) }
    raise "completion mismatch" unless done.tally == paths.tally
  end
end

if $PROGRAM_NAME == __FILE__
  size = Integer(ARGV.fetch(0, "2048"))
  workers = Integer(ARGV.fetch(1, "4"))
  abort "expected at least four paths and positive workers" unless size >= 4 && workers.positive?
  [false, true].each { |recovered| puts JSON.generate(QueueEndurance.run(size, workers, recovered)) }
end
