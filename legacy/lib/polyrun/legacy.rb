%w[
  version compat options shard_env yaml_data configuration config_commands paths partition shard_heap
  partition_plan worker_wait process_launch run_shards lifecycle shard_commands planning_commands table merge
  coverage_formats coverage_reports timings report_commands failure_reports junit_input junit_reports cli
].each do |component|
  require File.expand_path("legacy/#{component}", File.dirname(__FILE__))
end
