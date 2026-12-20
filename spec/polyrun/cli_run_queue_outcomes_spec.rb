require "spec_helper"

RSpec.describe Polyrun::CLI do
  around do |example|
    Dir.mktmpdir { |root| with_chdir(root) { example.run } }
  end

  def run_queue(paths, workers: 1, batch: 2, mode: "exit", script: "exit 0", **options)
    File.write("paths.txt", paths.join("\n") + "\n")
    polyrun("run-queue", "--workers", workers.to_s, "--batch", batch.to_s, "--on-failure", mode,
      "--paths-file", "paths.txt", "--dir", "work", "--", RbConfig.ruby, "-e", script, **options)
  end

  %w[exit requeue].each do |mode|
    it "keeps the failed ordered pair visible after both isolated commands pass with #{mode}" do
      command = <<~RUBY
        File.open("calls", "a") { |file| file.puts ARGV.map { |path| File.basename(path) }.join(",") }
        exit(ARGV.size == 2 ? 7 : 0)
      RUBY
      output, status = run_queue(%w[a b], mode: mode, script: command)
      expect(File.readlines("calls", chomp: true)).to eq(["a,b", "a", "b"])
      expect(status.exitstatus).to eq(1)
      expect(output).to include("batches_ok=0 batches_fail=1", "pending=0 done=2 leases=0")
    end
  end

  it "counts primary batches across workers including a short last batch" do
    output, status = run_queue(%w[a b c d e f g h i], workers: 2)
    expect(status.exitstatus).to eq(0)
    expect(output).to include("batches_ok=5 batches_fail=0", "pending=0 done=9 leases=0")
  end

  it "counts only one command when extra workers start with no work" do
    output, status = run_queue(%w[a], workers: 3)
    expect(status.exitstatus).to eq(0)
    expect(output).to include("batches_ok=1 batches_fail=0")
  end

  it "does not retry a failed singleton as its own diagnostic" do
    output, status = run_queue(%w[a], script: 'exit 0 if File.exist?("ran"); File.write("ran", "1"); exit 1')
    expect(status.exitstatus).to eq(1)
    expect(output).to include("batches_ok=0 batches_fail=1", "pending=1 done=0 leases=0")
  end

  it "rejects a misspelled failure mode before queue initialization" do
    output, status = run_queue(%w[a], mode: "rexueue")
    expect(status.exitstatus).to eq(2)
    expect(output).to include("--on-failure")
    expect(File.exist?("work/queue.json")).to be(false)
  end

  it "does not report success when pending work disappears from the counters" do
    script = <<~RUBY
      require "json"
      path = "work/queue.json"
      meta = JSON.parse(File.read(path))
      File.write(path, JSON.generate(meta.merge("pending_count" => 0)))
    RUBY
    _, status = run_queue(%w[a b], batch: 1, script: script)
    expect(status.exitstatus).to eq(1)
  end

  it "leaves an unrelated child's exit status for its owner" do
    reader, writer = IO.pipe
    pid = fork do
      reader.close
      writer.close
      exit! 23
    end
    writer.close
    reader.read
    _, status = run_queue(%w[a], in_process: true)
    expect(status.exitstatus).to eq(0)
    expect(Process.wait2(pid).last.exitstatus).to eq(23)
  ensure
    reader.close
    writer.close
  end

  it "reports worker death separately and preserves the interrupted work for recovery" do
    command = 'Process.kill("KILL", Process.ppid) if File.basename(ARGV.first) == "b"'
    output, status = run_queue(%w[a b], batch: 1, script: command, in_process: false)
    expect(status.exitstatus).to eq(1)
    expect(output).to include("batches_ok=1 batches_fail=0")
    # The command can still hold its lease when the parent reports worker death.
    store = Polyrun::Queue::FileStore.new("work")
    expect(store.status.values_at("pending", "done", "leases")).to eq([1, 1, 0]).or eq([0, 1, 1])
    store.reclaim!(worker_id: "worker-0")
    expect(store.claim!(worker_id: "replacement", batch_size: 2).fetch("paths").map { |path| File.basename(path) })
      .to eq(["b"])
  end
end
