require "spec_helper"
require "polyrun/property"
require_relative "../../support/queue_state"

RSpec.describe "sequential property machines" do
  let(:property) { Polyrun::Property }

  def machine(body)
    Dir.mktmpdir do |root|
      File.write(File.join(root, "polyrun.yml"), "quality:\n  property:\n    enabled: true\n    files: [checks.rb]\n")
      File.write(File.join(root, "checks.rb"), "g = Polyrun::Property\n#{body}")
      output, status = polyrun("property", "run", "--id", "stack", "--steps", "3", "--cases", "1",
        "--seed", "42", "--root", root)
      [status.exitstatus, JSON.parse(output), File.read(File.join(root, "cleaned"))]
    end
  end

  def stack(effect)
    machine(<<~CODE)
      g.machine(:stack, initial: -> { [] }, subject: -> { [] }, observe: ->(s) { s },
        cleanup: ->(s) { File.open("cleaned", "a") { |f| f.write("x") } }) do |m|
        m.command(:empty, args: g.constant(nil), reject: true, predict: ->(a, _) { [a, :denied] },
          apply: ->(s, _) { #{effect}; :denied })
        m.invariant(:empty) { |_, _| true }
      end
    CODE
  end

  it "confirms a changed projection even when observe returns a mutable reference" do
    code, report, cleanup = stack("s << 1")
    expect(code).to eq(1)
    expect(report.dig("data", "replay", "failure")).to include("command" => "empty", "phase" => "rejection")
    expect(cleanup).to eq("xx")
  end

  it "counts explicit rejections and cleans each accepted fixture once" do
    code, report, cleanup = stack("nil")
    expect(code).to eq(0)
    expect(report.dig("data", "state")).to include("expected_rejections" => 3, "executed_steps" => 3)
    expect(cleanup).to eq("x")
  end

  it "compares every explorer transition with a reopened queue and rejects a foreign ACK without effects" do
    previous = ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"]
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = "2"
    counts = QueueState.explore(%w[a b]) do |trace, target|
      Dir.mktmpdir do |dir|
        machine = property::Machine.new(initial: -> { 0 }, subject: -> { queue(dir) },
          observe: ->(s) { projection(s.first) }, cleanup: ->(_) { true })
        trace.each_with_index do |action, i|
          machine.command("step_#{i}", args: property.constant(nil), guard: ->(n) { n == i },
            predict: ->(n, _) { [n + 1, :ok] }, apply: ->(s, _) { apply(s, action) })
        end
        machine.command(:foreign, args: property.constant(nil), guard: ->(n) { n == trace.size },
          reject: true, predict: ->(n, _) { [n, :denied] }, apply: ->(s, _) { reject_ack(s) })
        machine.invariant(:matches) { |n, seen| n < trace.size || seen.first.values_at("pending", "leases", "done") == [target.pending.size, target.leases.size, target.done.size] }
        result, = machine.execute(property::Draw.new("42", "queue", 0), trace.size + 1)
        expect(result).to eq(:pass), trace.inspect
      end
    end
    expect(counts).to eq([60, 160, 6])
  ensure
    ENV["POLYRUN_QUEUE_MAX_ATTEMPTS"] = previous
  end

  def queue(dir)
    store = Polyrun::Queue::FileStore.new(dir)
    store.init!(%w[a b])
    [store, {}]
  end

  def projection(store)
    [store.status, %w[ledger.jsonl done.jsonl failed.jsonl leases.json path_attempts.json].map do |file|
      path = File.join(store.root, file)
      File.read(path) if File.file?(path)
    end]
  end

  def apply(subject, action)
    store, ids = subject
    operation, owner, argument = action
    subject[0] = store = store.class.new(store.root)
    case operation
    when :claim
      reply = store.claim!(worker_id: owner, batch_size: argument.size)
      return :wrong unless reply["paths"] == argument
      ids[owner] = reply.fetch("lease_id")
    when :ack then store.ack_paths!(worker_id: owner, lease_id: ids.fetch(owner), paths: [argument])
    when :finish then store.ack!(worker_id: owner, lease_id: ids.fetch(owner))
    when :reclaim then store.reclaim_lease!(ids.fetch(owner))
    end
    :ok
  end

  def reject_ack(subject)
    store, ids = subject
    store.ack!(worker_id: "other", lease_id: ids.values.last)
  rescue Polyrun::Error
    :denied
  end

  it "fails closed on a guard dead end, initial termination and a false cleanup result" do
    [[:dead_end, false, true], [:empty_trace, true, true], [:cleanup_failed, false, false]].each do |reason, terminal, cleanup|
      model = property::Machine.new(initial: -> { [] }, subject: -> { [] }, observe: ->(s) { s },
        terminal: ->(_) { terminal }, cleanup: ->(_) { cleanup })
      model.command(:blocked, args: property.boolean, guard: ->(_) { false }, predict: ->(*) { raise }, apply: ->(*) { raise })
      model.invariant(:same) { |a, s| a == s }
      expect(model.execute(property::Draw.new("42", "dead", 0), 1).first).to eq(reason)
    end
  end

  it "refuses a projection with keys that JSON would silently convert" do
    code, report, cleanup = stack("s << {x: 1}")
    expect([code, report["reason"], cleanup]).to eq([3, "machine_error", "x"])
  end
end
