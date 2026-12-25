require "spec_helper"
require "polyrun/benchmark/pressure/history"

RSpec.describe Polyrun::Benchmark::Pressure::History do
  let(:context) do
    {"fixture_revision" => "a", "workload_revision" => "b", "load" => 32, "unit" => "paths", "operations_per_iteration" => 32,
     "concurrency" => 1, "runtime" => "ruby", "runner_class" => "local", "instrumentation_revision" => "meter",
     "clock" => "monotonic", "isolation" => "process", "cache_state" => "warm", "collection_mode" => "independent"}
  end
  let(:series) { described_class.new(series: "drain", context: context, metric: "wall_ns", iterations: 3) }
  let(:samples) { [20, 10, 12, 15, 99].each_with_index.map { |n, i| {"index" => i, "correct" => true, "metrics" => {"wall_ns" => [0, 1, n]}} } }

  def record(rows = samples, digest = series.protocol_digest)
    series.record(id: "first", revision: "original", protocol_digest: digest, warmups_completed: 1, samples: rows)
  end

  it "binds the exact workload, ranks within samples and exposes variation without a threshold" do
    original = record
    expect(original["summary"]).to include("median" => 15, "mad" => 5, "min" => 10, "max" => 99)
    expect(record(samples.reverse)).to eq(original)
    context["load"] += 1
    other = described_class.new(series: "drain", context: context, metric: "wall_ns", iterations: 3)
    expect { record(samples, other.protocol_digest) }.to raise_error(ArgumentError)
    samples.first["metrics"]["wall_ns"].clear
    expect(original["samples"].first["metrics"]["wall_ns"]).to eq([0, 1, 20])
    expect { original["samples"].clear }.to raise_error(FrozenError)
  end

  it "refuses duplicate, incomplete, negative and failed observations" do
    [samples.take(4), samples.drop(1) + [samples.last], samples.map { |s| s.merge("correct" => false) },
      samples.map { |s| s.merge("metrics" => {"wall_ns" => [1, -1, 2]}) }].each do |rows|
      expect { record(rows) }.to raise_error(ArgumentError)
    end
  end

  it "uses exact upper median and nearest-index ranks per sample and keeps large counters" do
    metrics = %w[allocations wall_ns cpu_ns].zip(%w[p95 median max]).to_h do |name, statistic|
      [name, {"direction" => "lower", "scope" => "process", "statistic" => statistic, "absolute" => 1}]
    end
    history = described_class.new(series: "drain", context: context, metrics: metrics, iterations: 12)
    samples.each { |s| s["metrics"] = metrics.transform_values { (1..11).to_a.reverse << (2**53 - 1) } }
    row = history.record(id: "first", revision: "sample", protocol_digest: history.protocol_digest, warmups_completed: 1, samples: samples)
    expect(row["summary"].transform_values { |v| v["median"] }).to eq("allocations" => 11, "wall_ns" => 7, "cpu_ns" => 2**53 - 1)
    expect(row["content_digest"]).to eq(Polyrun::Quality::Evidence.digest(row.except("record_id", "summary", "content_digest")))
  end
end
