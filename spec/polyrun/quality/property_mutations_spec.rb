require "spec_helper"
require "fileutils"
require "json"

RSpec.describe "property mutation evidence" do
  def property_rows(run)
    report = JSON.parse(run.fetch("stdout"))
    expect(report).to include("schema" => "polyrun.quality/1", "operation" => "property.run")
    results = report.fetch("data").fetch("properties")
    expect(results.map { |row| row.fetch("id") }).to contain_exactly("cooker_rank", "coverage_lines", "matrix_placement", "queue_recovery")
    expect(results.map { |row| row.fetch("seed") }.uniq).to eq(["42"])
    results
  end

  it "accounts for each operator edit with a confirmed assertion in the matching property" do
    Dir.mktmpdir do |root|
      FileUtils.cp_r(%w[bin lib polyrun.yml], root)
      Dir.mkdir(File.join(root, "benchmarks"))
      FileUtils.cp("benchmarks/property_checks.rb", File.join(root, "benchmarks"))
      output, status = polyrun("--suite", "properties", "mutate", "--root", root,
        "--output", File.join(root, "result.json"), env: {"POLYRUN_QUEUE_MAX_ATTEMPTS" => "3"})
      expect(status.exitstatus).to eq(0), output
      report = JSON.parse(output)
      baseline = property_rows(report.fetch("baseline"))
      expect(baseline.map { |row| row.fetch("status") }).to all(eq("PASS"))
      expect(baseline.to_h { |row| [row.fetch("id"), row.dig("counts", "passed")] })
        .to eq("cooker_rank" => 102, "coverage_lines" => 101, "matrix_placement" => 101, "queue_recovery" => 101)
      results = report.fetch("results")
      expect(results.map { |row| row.fetch("id") }.uniq.size).to eq(6)
      labels = results.map do |mutation|
        expect(mutation).to include("code" => "KILLED", "exitstatus" => 1)
        rows = property_rows(mutation)
        expect(rows.map { |row| row.fetch("status") }.tally).to eq("PASS" => 3, "FAIL" => 1)
        failed = rows.find { |row| row["status"] == "FAIL" }
        expect(failed.fetch("counts")).to include("failed" => 1, "confirmations" => 1)
        failure = failed.dig("replay", "failure")
        expect(failure).to include("id" => failed["id"], "kind" => "assertion")
        [mutation.fetch("subject"), failed["id"], failure.fetch("label")]
      end
      cooker = "Polyrun::Benchmark::Pressure::Cooker#percentile"
      queue = "Polyrun::Queue::FileStore#reclaim_paths"
      expect(labels.tally).to eq([cooker, "cooker_rank", "p50"] => 3,
        [queue, "queue_recovery", "retry_order"] => 2, [queue, "queue_recovery", "reclaim_attempts"] => 1)
    end
  end
end
