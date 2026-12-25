# frozen_string_literal: true

require_relative "timing"

module TimingProbe
  extend self

  def sample(mode)
    gate = JSON.parse(File.read(File.join(__dir__, "timing-episode.json"))).fetch("gate")
    size = gate.fetch("size")
    result = TimingPressure.sample(size)
    jit = if defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled?
      "yjit"
    elsif defined?(RubyVM::ZJIT) && RubyVM::ZJIT.enabled?
      "zjit"
    else
      "default"
    end
    context = {"fixture_revision"=>"timing_one", "workload_revision"=>"merge_rank_reload", "load"=>size,
               "unit"=>"paths", "operations_per_iteration"=>size, "concurrency"=>1,
               "runtime"=>"#{RUBY_ENGINE}_#{RUBY_VERSION.tr(".", "_")}_#{jit}", "runner_class"=>"host_#{RUBY_PLATFORM.gsub(/[^a-z0-9]/, "_")}",
               "instrumentation_revision"=>"gc_one", "clock"=>"monotonic", "isolation"=>"process",
               "cache_state"=>"warm", "collection_mode"=>mode}
    {"context"=>context, "warmups_completed"=>1, "correct"=>result["digest"] == gate["digest"],
     "digest"=>result["digest"], "metrics"=>{"allocations"=>[result.fetch("allocated_objects")]}}
  end

  def independent(revision)
    require "open3"
    require "polyrun/benchmark/pressure/history"
    rule = {"direction"=>"lower", "scope"=>"process", "statistic"=>"total", "relative_bp"=>0}
    rows = Array.new(5) do |index|
      output, status = Open3.capture2(RbConfig.ruby, "-Ilib", __FILE__, "single")
      abort "incomplete sample" unless status.success?
      JSON.parse(output).merge("index"=>index)
    end
    context = rows.first.fetch("context")
    abort "incompatible sample" unless rows.all? { |r| r["context"] == context && r["warmups_completed"] == 1 }
    series = Polyrun::Benchmark::Pressure::History.new(series: "timing_merge", context: context, iterations: 3, metrics: {"allocations"=>rule})
    {"schema"=>"polyrun.pressure/1", "series"=>"timing_merge", "revision"=>revision,
     "context"=>context, "protocol_digest"=>series.protocol_digest, "warmups_completed"=>1,
     "samples"=>rows.map { |r| r.slice("index", "correct", "metrics") }}
  end
end

case ARGV
in ["single"]
  puts JSON.generate(TimingProbe.sample("independent"))
in ["input", revision]
  puts JSON.generate(TimingProbe.independent(revision))
in ["3", "1", String]
  puts JSON.generate(TimingProbe.sample("paired"))
else
  abort "expected input REVISION or a paired run with three iterations and one warmup"
end
