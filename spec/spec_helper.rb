$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "tmpdir"

polyrun_cov_measure =
  ENV["POLYRUN_COVERAGE_DISABLE"] != "1" &&
  %w[1 true yes].include?(ENV["POLYRUN_COVERAGE"]&.to_s&.downcase)

# Stdlib Coverage must record lib/ after start; see Polyrun::Coverage::Collector.start!
# (skips Coverage.start when already running).
if polyrun_cov_measure
  require "coverage"
  branch = %w[1 true yes].include?(ENV["POLYRUN_COVERAGE_BRANCHES"]&.downcase)
  ::Coverage.start(lines: true, branches: branch)
end

if polyrun_cov_measure
  require "polyrun/coverage/rails"
  Polyrun::Coverage::Rails.start!(root: File.expand_path("..", __dir__))
end

# spec/spec_paths.txt is maintained in git; avoid rewriting it from plan/run-shards during examples.
ENV["POLYRUN_SKIP_PATHS_BUILD"] = "1"

require "polyrun"
require_relative "support/polyrun_cli_helpers"
require_relative "support/benchmark_profile"
require_relative "support/benchmark_profiler"
require_relative "support/junit_formatter"

module SuccessExpectations
  def expect_success
    result = nil
    expect { result = yield }.not_to raise_error
    result
  end
end

RSpec.configure do |config|
  config.include SuccessExpectations
  # run-shards may set POLYRUN_SHARD_*; most examples assume a clean env. Collector keeps
  # shard_total_at_start from start! so clearing here does not break worker coverage gates.
  config.before do
    ENV.delete("POLYRUN_SHARD_INDEX")
    ENV.delete("POLYRUN_SHARD_TOTAL")
    ENV.delete("POLYRUN_SHARD_PROCESSES")
    ENV.delete("POLYRUN_SUITE")
    ENV.delete("POLYRUN_SKIP_PREPARE")
    ENV.delete("POLYRUN_SKIP_DATABASES")
    ENV.delete("POLYRUN_START_SKIP_PREPARE")
    ENV.delete("POLYRUN_START_SKIP_DATABASES")

    # So partition shard_index/total resolve from YAML in tests, not the host CI runner.
    ENV.delete("CI_NODE_INDEX")
    ENV.delete("CI_NODE_TOTAL")
    ENV.delete("BUILDKITE_PARALLEL_JOB")
    ENV.delete("BUILDKITE_PARALLEL_JOB_COUNT")
    ENV.delete("CIRCLE_NODE_INDEX")
    ENV.delete("CIRCLE_NODE_TOTAL")
    ENV.delete("POLYRUN_HOOKS_DISABLE")
    ENV.delete("POLYRUN_HOOKS_SUITE_PER_MATRIX_JOB")
    ENV.delete("POLYRUN_HOOKS_RUBY_FILE")
  end

  config.include PolyrunCliHelpers, file_path: %r{/spec/polyrun/}
  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end
  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end
  config.filter_run_when_matching :focus
  config.disable_monkey_patching!
  config.warnings = true
  config.order = :random

  config.before(:all, :benchmark) { BenchmarkProfile.reset! }
  config.after(:all, :benchmark) { BenchmarkProfile.write! }
end

require "polyrun/rspec_support"
Polyrun::RSpecSupport.install_sharded_formatter_compat!
Polyrun::RSpecSupport.install_failure_fragments!
Polyrun::RSpecSupport.install_worker_ping!
Polyrun::RSpecSupport.install_example_debug!
Polyrun::RSpecSupport.install_example_rails_logging!
Polyrun::RSpecSupport.install_example_prosopite!
Polyrun::RSpecSupport.install_example_timeout!
if %w[1 true yes].include?(ENV["POLYRUN_SPEC_QUALITY"]&.to_s&.downcase)
  Polyrun::RSpecSupport.install_spec_quality!
end
