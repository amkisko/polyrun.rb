require "polyrun/reporting/rspec_junit"

# CI: RSpec JSON → JUnit XML (single-process runs). When Polyrun sets POLYRUN_SHARD_INDEX
# (parallel-rspec workers), emit JSON to the current job's directory so coverage can run
# report-junit with each expected shard named explicitly.
if ENV["CI"]
  if ENV["POLYRUN_SHARD_INDEX"]
    require "fileutils"
    require "rspec/core"
    require "rspec/core/formatters/json_formatter"

    idx = ENV.fetch("POLYRUN_SHARD_INDEX")
    root = ENV.fetch("POLYRUN_RSPEC_REPORT_DIR") { File.expand_path("../../tmp", __dir__) }
    json_out = File.join(root, "rspec-#{idx}.json")
    FileUtils.mkdir_p(File.dirname(json_out))
    RSpec.configure do |config|
      config.add_formatter(RSpec::Core::Formatters::JsonFormatter, json_out)
    end
  else
    Polyrun::Reporting::RspecJunit.install!
  end
end
