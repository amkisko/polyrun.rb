require "spec_helper"
require "io/wait"

RSpec.describe Polyrun::Queue::WorkerPool do
  it "does not repeat an external effect after a worker exits between command success and acknowledgement" do
    reader, writer = IO.pipe
    Dir.mktmpdir do |dir|
      store = Polyrun::Queue::FileStore.new(dir)
      store.init!(%w[a b])
      # Start the sibling's first claim only once the parent has collected the interrupted worker.
      allow(IO).to receive(:select).and_wrap_original do |select, readers, *args|
        if readers.one? && !writer.closed?
          writer.write("x")
          writer.close
        end
        select.call(readers, *args)
      end
      allow(store).to receive(:claim!).and_wrap_original do |claim, **options|
        if options.fetch(:worker_id) == "worker-1" && !reader.closed?
          exit! 23 unless reader.wait_readable(5) && reader.read(1) == "x"
          reader.close
        end
        claim.call(**options)
      end
      allow(store).to receive(:ack!).and_wrap_original do |ack, **options|
        exit! 19 if options.fetch(:worker_id) == "worker-0"
        ack.call(**options)
      end
      effects = File.join(dir, "effects")
      command = [RbConfig.ruby, "-e", 'File.open(ARGV.shift, "a") { |file| file.puts ARGV }', effects]
      result = described_class.new(store).run(workers: 2, batch: 1, cmd: command, on_failure: "exit")
      expect(File.readlines(effects, chomp: true)).to eq(%w[a b])
      expect(result).to eq(ok: 2, fail: 0, success: false)
      expect(store.claim!(worker_id: "replacement", batch_size: 2).fetch("paths")).to eq(["a"])
    end
  ensure
    reader.close
    writer.close
  end

  it "recovers the first worker's lease when the next worker cannot start" do
    Dir.mktmpdir do |dir|
      store = Polyrun::Queue::FileStore.new(dir)
      store.init!(%w[a b])
      started = nil
      allow(Process).to receive(:fork).and_wrap_original do |operation, &worker|
        raise Errno::EAGAIN if started

        started = operation.call(&worker)
      end

      expect do
        described_class.new(store).run(workers: 2, batch: 1, cmd: [RbConfig.ruby, "-e", "exit 1"], on_failure: "exit")
      end.to raise_error(Polyrun::Error, /startup failed/)
      expect { Process.waitpid(started, Process::WNOHANG) }.to raise_error(Errno::ECHILD)
      expect(store.claim!(worker_id: "replacement", batch_size: 2).fetch("paths")).to eq(%w[a b])
    end
  end

  it "counts the ceiling of paths per batch independently of worker count" do
    paths = Array.new(33) { |index| "item-#{index}" }
    [1, 3, 8].product([1, 4, 32, 34]).each do |workers, batch|
      Dir.mktmpdir do |dir|
        store = Polyrun::Queue::FileStore.new(dir)
        store.init!(paths)
        result = described_class.new(store).run(workers: workers, batch: batch, cmd: ["true"], on_failure: "exit")
        expected = paths.size.fdiv(batch).ceil
        expect(result).to eq(ok: expected, fail: 0, success: true), "workers=#{workers}, batch=#{batch}"
        expect(store.status).to eq("pending" => 0, "leases" => 0, "done" => paths.size)
      end
    end
  end

  it "collects the other worker's lease even if one recovery fails" do
    Dir.mktmpdir do |dir|
      store = Polyrun::Queue::FileStore.new(dir)
      store.init!(%w[a b])
      interrupted = false
      allow(store).to receive(:reclaim!).and_wrap_original do |reclaim, **options|
        unless interrupted
          interrupted = true
          raise Polyrun::Error, "recovery interrupted"
        end
        reclaim.call(**options)
      end

      expect do
        described_class.new(store).run(workers: 2, batch: 1, cmd: [RbConfig.ruby, "-e", "exit 1"], on_failure: "exit")
      end.to raise_error(Polyrun::Error, "recovery interrupted")
      expect(store.status).to eq("pending" => 1, "leases" => 1, "done" => 0)
    end
  end
end
