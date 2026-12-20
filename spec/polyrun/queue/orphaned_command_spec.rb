require "spec_helper"
require "timeout"

RSpec.describe Polyrun::Queue::WorkerLoop do
  def command(root)
    script = <<~RUBY
      root = ARGV.shift
      exit 7 if ARGV.length > 1
      File.write(File.join(root, "ready"), "running")
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
      until File.exist?(File.join(root, "release"))
        exit 22 if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
        sleep 0.01
      end
      File.write(File.join(root, "effect"), ARGV.first)
    RUBY
    [RbConfig.ruby, "-e", script, root]
  end

  def wait_until
    Timeout.timeout(8) { sleep 0.01 until yield }
  end

  def interrupt_worker(store, root, batch)
    worker = fork do
      described_class.run(store: store, worker_id: "one", batch: batch, cmd: command(root), on_failure: "exit")
      exit! 1
    end
    wait_until { File.exist?(File.join(root, "ready")) }
    Process.kill("KILL", worker)
    status = Process.wait2(worker).last
    worker = nil
    expect(status.termsig).to eq(Signal.list.fetch("KILL"))
  ensure
    if worker
      File.write(File.join(root, "release"), "stop")
      Process.wait(worker)
    end
  end

  [1, 2].each do |batch|
    it "keeps the surviving command protected after its worker dies for batch size #{batch}" do
      Dir.mktmpdir do |root|
        store = Polyrun::Queue::FileStore.new(root)
        paths = %w[a b].take(batch)
        store.init!(paths)
        interrupt_worker(store, root, batch)
        begin
          lease = store.status(detailed: true).fetch("lease_details").first.fetch("lease_id")
          expect(store.reclaim!(worker_id: "one")).to eq(0)
          expect(store.reclaim!(older_than: 0)).to eq(0)
          expect(store.reclaim_lease!(lease)).to eq(0)
          expect(store.claim!(worker_id: "two", batch_size: 2).fetch("paths")).to be_empty
        ensure
          File.write(File.join(root, "release"), "go")
          wait_until { File.exist?(File.join(root, "effect")) }
        end
        wait_until { store.reclaim!(worker_id: "one") == batch }
        expect(File.read(File.join(root, "effect"))).to eq("a")
        expect(store.claim!(worker_id: "two", batch_size: 2).fetch("paths")).to eq(paths)
      end
    end
  end
end
