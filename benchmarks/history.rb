# frozen_string_literal: true

require "polyrun/benchmark/pressure/history"
require_relative "contracts"

module HistoryPressure
  include ContractPressure
  extend self

  def check(resources)
    gate(resources: resources, script: __FILE__)
  end

  def fixture(size)
    context = {"fixture_revision"=>"rows", "workload_revision"=>"history", "load"=>size, "unit"=>"values",
               "operations_per_iteration"=>1, "concurrency"=>1, "runtime"=>"ruby", "runner_class"=>"local",
               "instrumentation_revision"=>"one", "clock"=>"monotonic", "isolation"=>"process",
               "cache_state"=>"warm", "collection_mode"=>"independent"}
    metrics = %w[wall_ns cpu_ns].to_h do |name|
      [name, {"direction"=>"lower", "scope"=>"process", "statistic"=>"p95", "absolute"=>size * 8}]
    end
    history = Polyrun::Benchmark::Pressure::History.new(series: "records", context: context, iterations: size, samples: 101, metrics: metrics)
    samples = Array.new(101) do |index|
      values = Array.new(size) { |i| (size - i) + index }
      {"index"=>index, "correct"=>true, "metrics"=>{"wall_ns"=>values, "cpu_ns"=>values.reverse}}
    end.reverse
    [history, samples]
  end

  def run(history, samples)
    start = clock
    record = history.record(id: "trial", revision: "fixed", protocol_digest: history.protocol_digest, warmups_completed: 1, samples: samples)
    checked = clock
    payload = JSON.generate(record)
    done = clock
    size = history.protocol["iterations"]
    expected = ((size - 1) * 95 + 50) / 100 + 51
    raise "incorrect" unless record["summary"].values.all? { |s| s["median"] == expected && s["mad"] == 25 }
    [{"record_us"=>checked - start, "encode_us"=>done - checked}, Digest::SHA256.hexdigest(payload), payload.bytesize]
  end

  def sample(size)
    history, samples = fixture(size)
    _, digest, bytes = run(history, samples)
    GC.start
    before = GC.stat(:total_allocated_objects)
    cpu = clock(Process::CLOCK_PROCESS_CPUTIME_ID)
    wall = clock
    rows = Array.new(3) do
      stages, actual, = run(history, samples)
      raise "unstable evidence" unless actual == digest
      stages
    end
    elapsed = clock - wall
    used = clock(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu
    percentiles(rows).merge("wall_us"=>elapsed, "cpu_us"=>used, "allocated_objects"=>GC.stat(:total_allocated_objects)-before,
      "storage_bytes"=>bytes, "digest"=>digest)
  end

  def calibrate(size)
    stages = percentiles((1..20).map { |i| {"record_us"=>i, "encode_us"=>i+100} })
    raise "wrong rank" unless stages.values_at("record_us", "encode_us") == [19,119]
    direct = sample(size)
    raise "aggregate" unless direct["cpu_us"].positive? && stages.keys.all? { |key| direct[key].between?(1, direct["wall_us"]-1) }
    {"calibration"=>stages, "direct"=>direct}
  end
end

if $PROGRAM_NAME == __FILE__
  mode, size = ARGV
  case mode
  when "calibrate" then puts JSON.generate(HistoryPressure.calibrate(Integer(size)))
  when "measure" then puts JSON.generate(HistoryPressure.sample(Integer(size)))
  when "gate", "resources" then HistoryPressure.check(mode == "resources")
  else abort "expected calibrate, measure, gate or resources"
  end
end
