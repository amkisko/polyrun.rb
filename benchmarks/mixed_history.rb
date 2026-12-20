# frozen_string_literal: true

require "open3"
require "polyrun/benchmark/pressure/history"

episode = JSON.parse(File.read(File.join(__dir__, "mixed-episode.json")))
context = {"fixture_revision"=>"pair_1", "workload_revision"=>"mixed_1", "load"=>128, "unit"=>"paths",
           "operations_per_iteration"=>320, "concurrency"=>1, "runtime"=>"ruby_#{RUBY_VERSION.tr(".", "_")}",
           "runner_class"=>"arm64_darwin", "instrumentation_revision"=>"microseconds_1","clock"=>"monotonic",
           "isolation"=>"process", "cache_state"=>"warm", "collection_mode"=>"independent"}
abort "runner class mismatch" unless RUBY_PLATFORM.start_with?("arm64-darwin")
history = Polyrun::Benchmark::Pressure::History.new(series: "mixed_128", context: context, metric: "wall_ns", iterations: 1)
records = %w[first second].map do |id|
  rows = Array.new(5) do |i|
    output, status = Open3.capture2(RbConfig.ruby, "-Ilib", "benchmarks/mixed.rb", "measure", "128")
    abort "measurement failed" unless status.success?
    row = JSON.parse(output)
    {"index"=>i, "correct"=>row["digest"] == episode.dig("gate","digest"), "metrics"=>{"wall_ns"=>[row.fetch("wall_us")*1000]}}
  end
  history.record(id: id, revision: "integrated", protocol_digest: history.protocol_digest, warmups_completed: 1, samples: rows)
end
puts JSON.pretty_generate(records)
