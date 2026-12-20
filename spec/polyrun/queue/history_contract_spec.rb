require "spec_helper"

RSpec.describe Polyrun::Queue::FileStore do
  around do |example|
    previous = ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"]
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "2"
    example.run
  ensure
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = previous
  end

  it "restores a multi-chunk claim interrupted just before lease publication" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      paths = Array.new(501) { |i| "path-#{i}" }
      store.init!(paths)
      allow(File).to receive(:rename).and_wrap_original do |operation, source, destination|
        raise Errno::EIO if File.basename(destination) == "leases.json"

        operation.call(source, destination)
      end
      expect { store.claim!(worker_id: "one", batch_size: 501) }.to raise_error(Errno::EIO)
      2.times { expect(described_class.new(dir).status).to eq("pending" => 501, "leases" => 0, "done" => 0) }
      allow(File).to receive(:rename).and_call_original
      expect(store.claim!(worker_id: "two", batch_size: 501).fetch("paths")).to eq(paths)
    end
  end

  %w[done failed chunks attempts invalid_failure].each do |missing|
    it "refuses replay when #{missing} disagrees with the recorded operation" do
      Dir.mktmpdir do |dir|
        store = described_class.new(dir)
        store.init!(%w[a a b])
        lease = store.claim!(worker_id: "one", batch_size: 2).fetch("lease_id")
        allow(File).to receive(:rename).and_wrap_original do |operation, source, destination|
          operation.call(source, destination)
          raise Errno::EIO if File.basename(destination) == "intent.json"
        end
        expect do
          if missing == "done"
            store.ack!(lease_id: lease, worker_id: "one")
          else
            store.reclaim_lease!(lease)
          end
        end.to raise_error(Errno::EIO)
        allow(File).to receive(:rename).and_call_original
        file = File.join(dir, "intent.json")
        original = File.read(file)
        damaged = JSON.parse(original)
        case missing
        when "chunks"
          damaged.fetch("chunks").values.first[0] = "wrong"
        when "attempts"
          damaged.fetch("attempts")["a"] = -1
        when "invalid_failure"
          expect_success { damaged.fetch("failed") }.last[0] = false
        else
          damaged.delete(missing)
        end
        File.write(file, JSON.generate(damaged))
        expect { store.status }.to raise_error(Polyrun::Error, /intent/)
        File.write(file, original)
        expected = (missing == "done") ? [1, 2] : [2, 0]
        expect(expect_success { store.status }.values_at("pending", "done")).to eq(expected)
        expect(store.claim!(worker_id: "two", batch_size: 3).fetch("paths")).to eq((missing == "done") ? %w[b] : %w[a b])
      end
    end
  end

  it "keeps the active lease if the recorded retry count is invalid" do
    Dir.mktmpdir do |dir|
      store = described_class.new(dir)
      store.init!(["a"])
      lease = store.claim!(worker_id: "one", batch_size: 1)
      File.write(File.join(dir, "path_attempts.json"), JSON.generate("a" => -1))
      expect { store.reclaim_lease!(lease.fetch("lease_id")) }.to raise_error(Polyrun::Error, /attempts/)
      expect(store.status).to eq("pending" => 0, "leases" => 1, "done" => 0)
    end
  end

  def records(name)
    path = File.join(@root, name)
    File.exist?(path) ? File.readlines(path).map { |line| JSON.parse(line) } : []
  end

  def check_state
    state = described_class.new(@root).status(detailed: true)
    expect(state.values_at("pending", "done", "leases")).to eq([@pending.size, @done.size, @held.size])
    owners = state.fetch("lease_details").to_h do |lease|
      [lease.fetch("worker_id"), lease.values_at("lease_id", "paths_count")]
    end
    expect(owners).to eq(@held.transform_values { |id, paths| [id, paths.size] })
    check_records
  end

  def check_records
    reclaimed = records("ledger.jsonl").select { |event| event.key?("RECLAIM") }
    expect(reclaimed.map { |row| row.values_at("RECLAIM", "worker_id", "paths", "attempts") }).to eq(@reclaimed)
    expect(records("done.jsonl")).to eq(@done)
    failures = records("failed.jsonl").map { |row| row.fetch("path") }
    expect(failures).to eq(@failed)
    expect((@pending + @held.values.flat_map(&:last) + @done + failures).tally).to eq(@input.tally)
  end

  def claim(worker)
    count = (worker == "one") ? 2 : 1
    reply = @store.claim!(worker_id: worker, batch_size: count)
    paths = @pending.shift(count)
    expect(reply.fetch("paths")).to eq(paths)
    if paths.empty?
      expect(reply.fetch("lease_id")).to be_nil
    else
      @held[worker] = [reply.fetch("lease_id"), paths]
    end
  end

  def release(worker, action)
    id, paths = @held.fetch(worker)
    expect { @store.ack!(lease_id: id, worker_id: "other") }.to raise_error(Polyrun::Error)
    check_state
    if action == :reclaim
      expect(expect_success { @store.reclaim_lease!(id) }).to eq(paths.size)
      @reclaimed << [id, worker, paths, 1]
      retryable, quarantined = paths.partition { |path| (@attempts[path] += 1) < 2 }
      @failed.concat(quarantined)
      @pending = retryable + @pending
    else
      path = paths.shift
      expect { @store.ack_paths!(lease_id: id, worker_id: worker, paths: [path]) }.not_to raise_error
      @done << path
      @attempts.delete(path)
      return unless paths.empty?
    end
    @held.delete(worker)
    expect { @store.ack!(lease_id: id, worker_id: worker) }.to raise_error(Polyrun::Error)
  end

  def run_history(root, steps)
    @root = root
    @input = %w[a a b]
    @pending = @input.dup
    @held = {}
    @attempts = Hash.new(0)
    @reclaimed = []
    @done = []
    @failed = []
    @store = described_class.new(root)
    @store.init!(@input)
    %w[one two].each { |worker| claim(worker) }
    check_state
    steps.each do |worker, action|
      @store = described_class.new(root)
      release(worker, action) if @held.key?(worker)
      check_state
      claim(worker) unless @held.key?(worker)
      check_state
    end
    @held.keys.each { |worker| release(worker, :ack) while @held.key?(worker) }
    until @pending.empty?
      claim("two")
      release("two", :ack)
    end
    check_state
  end

  %w[one two].product([:ack, :reclaim]).repeated_permutation(2) do |steps|
    it "conserves repeated work through #{steps.inspect}, reopen and drain" do
      Dir.mktmpdir do |root|
        run_history(root, steps)
        expect(@store.claim!(worker_id: "one", batch_size: 3).fetch("paths")).to be_empty
      end
    end
  end
end
