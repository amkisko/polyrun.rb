# frozen_string_literal: true

require "spec_helper"

RSpec.describe "paired pressure comparisons" do
  around { |example| Dir.mktmpdir { |dir| with_chdir(dir) { example.run } } }

  def git(*args)
    output, status = Open3.capture2e("git", *args)
    raise output unless status.success?
  end

  def commit(cost)
    File.write("lib/work.rb", "COST = #{cost}\n")
    git("add", "lib/work.rb")
    git("-c", "user.name=Tests", "-c", "user.email=test@rails.fi", "commit", "--no-gpg-sign", "-qm", "fixture")
  end

  before do
    git("init", "-q")
    Dir.mkdir("lib")
    commit(100)
    commit(111)
    File.write("polyrun.yml", <<~YAML)
      quality:
        history:
          enabled: true
          series:
            work:
              iterations: 1
              metrics:
                allocations: {statistic: total, scope: process, direction: lower, relative_bp: 1000}
    YAML
    File.write("probe.rb", <<~PROBE)
      require "json"
      require "work"
      context = {"fixture_revision"=>"one","workload_revision"=>"work","load"=>1,"unit"=>"calls","operations_per_iteration"=>1,
        "concurrency"=>1,"runtime"=>"ruby","runner_class"=>"test","instrumentation_revision"=>"one","clock"=>"monotonic",
        "isolation"=>"process","cache_state"=>"warm","collection_mode"=>"paired"}
      puts JSON.generate(context: context, warmups_completed: 1, correct: true, digest: "a"*64, metrics: {allocations: [COST]})
    PROBE
  end

  def diff(base, code)
    out, status = polyrun("pressure", "diff", "--series", "work", "--base", base, "--candidate", "HEAD", "--probe", "probe.rb")
    expect(status.exitstatus).to eq(code), out
    JSON.parse(out)
  end

  it "confirms increases on fresh pairs with reversed starting order and compares identical revisions" do
    result = diff("HEAD~1", 1)
    expect(result["reason"]).to eq("regression")
    batches = result.dig("data", "batches")
    expect(batches.map { |b| b["order"].first }).to eq(%w[baseline candidate])
    expect(batches.first.dig("metrics", "allocations", "differences")).to eq([11] * 5)
    expect(result.dig("data", "policy", "allocations", "relative_bp")).to eq(1000)
    expect(batches.first.dig("metrics", "allocations", "margin_interval")).to eq(%w[10000 10000])
    expect(diff("HEAD", 0).dig("data", "batches").size).to eq(1)
    expect(File.read("lib/work.rb")).to include("111")
  end

  it "distinguishes inconclusive margins, different results and worker failure" do
    original = File.read("probe.rb")
    File.write("probe.rb", original.sub("[COST]", '[COST == 111 && ARGV[2] == "0" ? 100 : COST]'))
    expect(diff("HEAD~1", 3)["reason"]).to eq("inconclusive")
    File.write("probe.rb", original.sub('"a"*64', '(COST == 111 ? "b" : "a")*64'))
    expect(diff("HEAD~1", 1)["reason"]).to eq("incorrect_workload")
    File.write("probe.rb", 'abort "private text"')
    expect(diff("HEAD", 3)["reason"]).to eq("worker_failed")
    expect(diff("invalid_ref", 2)["status"]).to eq("INVALID")
  end

  it "rejects a failed confirmation and preserves the initial evidence" do
    file = File.absolute_path("attempts")
    File.write("probe.rb", <<~RUBY + File.read("probe.rb"))
      File.open(#{file.inspect}, "a") { |f| f.write("x") }
      abort if File.size(#{file.inspect}) > 10
    RUBY
    report = diff("HEAD~1", 3)
    expect(report["reason"]).to eq("worker_failed")
    expect(report.dig("data", "batches", 0, "failures")).to eq(["allocations.relative"])
  end

  it "isolates fixture writes on two sides of the same revision" do
    original = File.read("probe.rb")
    File.write("probe.rb", <<~PROBE + original.sub("[COST]", "[count * COST]"))
      count = File.exist?("runs") ? Integer(File.read("runs")) + 1 : 1
      File.write("runs", count.to_s)
    PROBE
    expect(diff("HEAD", 0).dig("data", "batches", 0, "metrics", "allocations", "differences")).to eq([0] * 5)
    expect(File.exist?("runs")).to be(false)
  end

  it "profiles both sides only after a confirmed regression and keeps diagnostics private" do
    skip "StackProf requires MRI" unless RUBY_ENGINE == "ruby"
    args = %w[pressure diff --series work --candidate HEAD --probe probe.rb --profile diagnostic.json --base]
    output, status = polyrun(*args, "HEAD~1")
    expect(status.exitstatus).to eq(1), output
    expect(JSON.parse(output).dig("data", "profile")).to eq("written")
    expect(JSON.parse(File.read("diagnostic.json")).keys).to contain_exactly("baseline", "candidate")
    expect(File.stat("diagnostic.json").mode & 0o077).to eq(0)
  end

  it "never clears a drop in throughput because one reference is zero" do
    File.write("polyrun.yml", File.read("polyrun.yml").sub("allocations", "operations_per_second").sub("lower", "higher, absolute: 1"))
    File.write("probe.rb", File.read("probe.rb").sub("allocations: [COST]", 'operations_per_second: [COST == 111 ? 2 : (ARGV[2] == "0" ? 0 : 100)]'))
    expect(diff("HEAD~1", 3)["reason"]).to eq("inconclusive")
  end
end
