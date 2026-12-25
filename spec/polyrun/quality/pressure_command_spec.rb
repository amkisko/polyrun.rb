# frozen_string_literal: true

require "spec_helper"
require "polyrun/quality/evidence"

RSpec.describe "pressure evidence" do
  let(:context) do
    {"fixture_revision" => "a", "workload_revision" => "b", "load" => 32, "unit" => "paths", "operations_per_iteration" => 32,
     "concurrency" => 1, "runtime" => "ruby", "runner_class" => "local", "instrumentation_revision" => "meter",
     "clock" => "monotonic", "isolation" => "process", "cache_state" => "warm", "collection_mode" => "independent"}
  end
  let(:limits) do
    {"wall_ns" => {"direction" => "lower", "scope" => "stage", "statistic" => "p95", "relative_bp" => 1000, "absolute" => 110},
     "operations_per_second" => {"direction" => "higher", "scope" => "process", "statistic" => "total", "relative_bp" => 1000}}
  end
  let(:settings) { {"iterations" => 7, "samples" => 5, "warmups" => 1, "metrics" => limits} }
  let(:history) { {"enabled" => true, "directory" => "tmp/history", "series" => {"merge" => settings}} }
  let(:compare) { %w[compare --baseline base --candidate next] }

  around { |example| Dir.mktmpdir { |dir| with_chdir(dir) { example.run } } }

  def invoke(*args, code: 0)
    File.write("polyrun.yml", YAML.dump({"quality" => {"history" => history}}))
    text, status = polyrun("pressure", *args, "--series", "merge")
    expect(status.exitstatus).to eq(code), text
    JSON.parse(text)
  end

  def input(id, wall, rate)
    protocol = settings.merge("series" => "merge", "context" => context,
      "metrics" => limits.transform_values { |v| v.except("relative_bp", "absolute") })
    rows = Array.new(5) do |i|
      {"correct" => true, "index" => i, "metrics" => {"wall_ns" => [1, 2, 3, 4, 5, 6, wall], "operations_per_second" => [rate]}}
    end
    {"schema" => "polyrun.pressure/1", "protocol_digest" => Polyrun::Quality::Evidence.digest(protocol),
     "series" => "merge", "revision" => id, "context" => context, "warmups_completed" => 1, "samples" => rows}
  end

  def record(id, wall = 100, rate = 100, code: 0)
    data = input(id, wall, rate)
    yield data if block_given?
    File.write("sample.json", JSON.generate(data))
    invoke("record", "--id", id, "--input", "sample.json", code: code)
  end

  it "rechecks both limits without promoting subsequent records or altering the protocol" do
    first = record("base")
    expect(record("base")).to eq(first)
    expect(record("base", 101, code: 2)["reason"]).to eq("record_conflict")
    record("next", 110, 90)
    result = invoke(*compare, "--output", "report.json")
    expect(JSON.parse(File.read("report.json"))).to eq(result)
    expect(result["status"]).to eq("PASS")
    expect(result.dig("data", "policy")).to eq(limits)
    expect(result.dig("data", "metrics", "wall_ns", "ratio")).to eq({"numerator" => 110, "denominator" => 100})
    record("later", 111, 89)
    expect(invoke(*compare)).to eq(result)
    expect(invoke(*compare[0...-1], "later", code: 1).dig("data", "failures")).to match_array(limits.keys)
    limits["wall_ns"]["absolute"] = 105
    failure = invoke(*compare, code: 1)
    expect(failure.dig("data", "failures")).to eq(["wall_ns"])
    expect(failure.dig("data", "policy_digest")).not_to eq(result.dig("data", "policy_digest"))
  end

  it "refuses invalid, missing, incorrect or incompatible inputs" do
    expect(record("bad", code: 1) { |d| d["samples"][1]["correct"] = false }["reason"]).to eq("incorrect_workload")
    expect(record("bad", code: 3) { |d| d["samples"].pop }["reason"]).to eq("missing_observations")
    record("bad", code: 2) { |d| d["samples"][1]["index"] = 0 }
    record("bad", code: 2) { |d| d["context"]["load"] += 1 }
    record("bad", code: 2) { |d| d["extra"] = "untrusted" }
    record("base")
    expect(invoke(*compare, code: 3)["reason"]).to eq("missing_record")
    context["load"] += 1
    record("next")
    expect(invoke(*compare, code: 2).dig("data", "changed")).to include("context.load")
  end

  it "checks zero references and large integer products without floating point" do
    record("base", 100, 0)
    record("next", 100, 2**53 - 1)
    expect(invoke(*compare, code: 3)["reason"]).to eq("zero_reference")
    limits["operations_per_second"]["absolute"] = 1
    expect(invoke(*compare)["status"]).to eq("PASS")
    record("large", 100, 2**53 - 2)
    result = invoke(*compare[0...-1], "large", "--run-id", "trial")
    expect(result["run_id"]).to eq("trial")
    result = invoke("compare", "--baseline", "large", "--candidate", "next")
    expect(result.dig("data", "metrics", "operations_per_second", "relative", "left")).to eq(((2**53 - 1) * 10_000).to_s)
  end

  it "guards stored evidence, exclusions and feature permissions" do
    history["enabled"] = false
    expect(record("base", code: 2)["reason"]).to eq("disabled")
    history["enabled"] = true
    record("base")
    record("next")
    path = "tmp/history/merge/base.json"
    payload = JSON.parse(File.read(path))
    payload["samples"][0]["metrics"]["wall_ns"][0] += 1
    File.write(path, JSON.generate(payload))
    expect(invoke(*compare, code: 2)["status"]).to eq("INVALID")
    invoke(*compare, "--output", "../escape", code: 2)
    invoke(*compare, "--series", "merge", code: 2)
    limits["wall_ns"]["relative_bp"] = -1
    record("invalid", code: 2)
  end

  it "keeps the series namespace private and detects missing metric observations" do
    invoke(*compare, "--output", "tmp", code: 2)
    Dir.mkdir("tmp")
    invoke(*compare, "--output", "tmp/history", code: 2)
    record("base")
    record("next")
    invoke(*compare, "--output", "tmp/history/merge/third.json", code: 2)
    expect(File.exist?("tmp/history/merge/third.json")).to be(false)
    expect(record("bad", code: 3) { |d| d["samples"][1]["metrics"].delete("wall_ns") }["reason"]).to eq("missing_observations")
    invoke(*compare, "--no-enable", "--enable", code: 2)
    invoke(*compare, "--output", "/invalid", code: 2)
    invoke(*compare, "--baseline", "base", code: 2)
    invoke("compare", "--baseline", "base", "--candidate", "base", code: 2)
  end

  it "rejects directory links and a full history without losing a retried record" do
    Dir.mkdir("other")
    File.symlink("other", "linked")
    history["directory"] = "linked"
    record("base", code: 2)
    expect(Dir.empty?("other")).to be(true)
    history["directory"] = "tmp/history"
    first = record("base")
    99.times { |i| File.write("tmp/history/merge/r#{i}.json", "{}") }
    expect(record("next", code: 3)["reason"]).to eq("history_full")
    expect(record("base")).to eq(first)
  end

  it "serializes competing writers with only one winner for different inputs" do
    File.write("polyrun.yml", YAML.dump({"quality" => {"history" => history}}))
    results = [100, 120].map do |n|
      File.write("#{n}.json", JSON.generate(input("base", n, 100)))
      Thread.new { polyrun("pressure", "record", "--series", "merge", "--input", "#{n}.json", "--id", "base", in_process: false) }
    end.map(&:value)
    expect(results.map { |_, status| status.exitstatus }.sort).to eq([0, 2])
    record("next", 100)
    expect(invoke(*compare).dig("data", "metrics", "wall_ns", "baseline", "median")).to eq(100).or eq(120)
  end

  it "rejects duplicate JSON keys, malformed options and changed protocol settings" do
    record("base")
    File.write("sample.json", JSON.generate(input("base", 100, 100)).sub("{", '{"series":"merge",'))
    invoke("record", "--id", "bad", "--input", "sample.json", code: 2)
    settings["iterations"] = 5
    expect(invoke(*compare, code: 2).dig("data", "changed")).to include("iterations")
    settings["samples"] = 6
    invoke(*compare, code: 2)
  end

  it "applies a suite budget override to the inherited workload" do
    record("base")
    record("next", 101)
    override = {"series" => {"merge" => {"metrics" => {"wall_ns" => {"absolute" => 100}}}}}
    File.write("polyrun.yml", YAML.dump({"quality" => {"history" => history}, "suites" => {"strict" => {"quality" => {"history" => override}}}}))
    text, status = polyrun("--suite", "strict", "pressure", *compare, "--series", "merge")
    expect(status.exitstatus).to eq(1), text
    expect(JSON.parse(text).dig("data", "failures")).to eq(["wall_ns"])
  end
end
