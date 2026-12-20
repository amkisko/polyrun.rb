require "json"
require "tmpdir"
require_relative "legacy_cli"

RSpec.describe "Legacy report integrity" do
  include LegacyCli

  let(:directory) { Dir.mktmpdir }

  after { FileUtils.remove_entry(directory) }

  def path(name)
    File.join(directory, name)
  end

  def write(name, data)
    File.write(path(name), JSON.generate(data))
    name
  end

  def invoke(*args, code: 0)
    out, err, status = capture_polyrun(*args, chdir: directory)
    expect(status.exitstatus).to eq(code), [out, err].join
    code.zero? ? out : err
  end

  def expect_rejection(*args)
    File.write(path("previous"), "saved")
    error = invoke(*args, "-o", "previous", code: 2)
    expect(File.read(path("previous"))).to eq("saved")
    expect(error).not_to be_empty
  end

  it "keeps event counts without giving unmeasured entries any duration in either order" do
    measured = write("a.json", "a" => {"last_seconds" => 2, "min" => 1, "failures" => 1})
    events = write("b.json", "a" => {"runs" => 0, "last_seconds" => 80, "timeouts" => 3, "failures" => 2},
      "ghost" => {"runs" => 0, "mean" => 80})
    [measured, events].permutation.each do |order|
      invoke("merge-timing", *order, "-o", "timing")
      stats = JSON.parse(File.read(path("timing")))
      expect(stats["a"]).to eq("last_seconds" => 2, "mean" => 2, "min" => 1, "max" => 2, "p95" => 2,
        "runs" => 1, "failures" => 3, "timeouts" => 3)
      expect(stats["ghost"].values_at("last_seconds", "min", "max", "mean", "p95", "runs")).to eq([0] * 6)
    end
  end

  it "keeps measured zero weights and estimates unmeasured paths from measured values only" do
    weights = write("timing", "a" => 2, "instant" => 0, "ghost" => {"runs" => 0, "mean" => 80})
    report = JSON.parse(invoke("plan", "--timing", weights, "--total", "1", "instant", "ghost", "missing"))
    expect(report["shard_seconds"]).to eq([2.0])
  end

  it "matches timing keys through symlinked directories while preserving the requested paths" do
    Dir.mkdir(path("real"))
    File.symlink("real", path("alias"))
    real = File.realpath(path("real"))
    weights = write("timing", "#{real}/heavy" => 10, "alias/light" => 2, "unused/other" => 100)
    report = JSON.parse(invoke("plan", "--timing", weights, "--total", "2", "--shard", "0", "alias/heavy", "real/light"))
    expect(report.values_at("paths", "shard_seconds")).to eq([["alias/heavy"], [10.0, 2.0]])
  end

  it "preserves a previous timing report on a negative run count" do
    expect_rejection("merge-timing", write("bad", "a" => {"runs" => -1}))
  end

  it "keeps one aggregate suite error per affected input across formats" do
    good = write("good", "examples" => [{"status" => "passed"}])
    bad = write("bad", "examples" => [], "summary" => {"example_count" => 0, "errors_outside_of_examples_count" => 2})
    %w[xml csv md].each do |format|
      invoke("report-junit", good, bad, "--format", format, "-o", "report")
      report = File.read(path("report"))
      expect(report).to include("RSpec suite (input 2)", "2 errors outside examples")
      expect(report).to include('tests="2"', 'errors="1"', "<error ") if format == "xml"
    end
  end

  it "checks supplied RSpec counts against the actual outcomes before publication" do
    examples = %w[passed failed pending].map { |status| {"status" => status} }
    counts = {"example_count" => 3, "failure_count" => 1, "pending_count" => 1, "errors_outside_of_examples_count" => 1}
    invoke("report-junit", write("valid", "examples" => examples, "summary" => counts))
    expect(File.read(path("junit.xml"))).to include('tests="4"', 'errors="1"', 'failures="1"', 'skipped="1"', "1 error outside examples")
    counts.each_key do |key|
      expect_rejection("report-junit", write("bad", "examples" => examples, "summary" => counts.merge(key => -1)))
    end
  end

  it "rejects misleading summaries and invalid cases even after a valid input" do
    good = write("good", "testcases" => [{"status" => "passed"}])
    [{"examples" => [], "summary" => {"example_count" => 1}}, {"examples" => [], "summary" => false},
      {"examples" => [], "summary" => {"errors_outside_of_examples_count" => 1.5}},
      {"examples" => [nil]}, {"examples" => [{"status" => "unknown"}]}, {"examples" => [], "testcases" => []},
      {"testcases" => [{"status" => "passed", "time" => -2}]}].each do |invalid|
      expect_rejection("report-junit", good, write("bad", invalid))
    end
  end

  it "prevents replacing any input via its path, a symlink, a hard link or the default output" do
    first = write("first", "examples" => [])
    last = write("junit.xml", "examples" => [])
    original = File.read(path(last))
    File.symlink(last, path("link"))
    File.link(path(last), path("hard"))
    [[], ["-o", last], ["-o", "link"], ["-o", "hard"]].each do |args|
      expect(invoke("report-junit", first, last, *args, code: 2)).to include("output overlaps input")
      expect(File.read(path(last))).to eq(original)
    end
  end

  it "keeps previous JUnit output for empty, unmatched or malformed inputs" do
    File.write(path("bad"), "{")
    [[], ["missing*"], ["bad"]].each { |args| expect_rejection("report-junit", *args) }
  end

  it "rejects mixed branch representations in either order without losing the previous report" do
    decision = {"if" => {"then" => 1, "else" => 0}}
    record = [{"type" => "then", "start_line" => 1, "end_line" => 1, "coverage" => 1}]
    files = [decision, record].each_with_index.map do |branches, index|
      write(index.to_s, "coverage" => {"a" => {"branches" => branches}})
    end
    files.permutation.each { |order| expect_rejection("merge-coverage", *order) }
  end

  it "rejects a branch key changing between a counter and a decision" do
    files = [1, {"then" => 1}].each_with_index.map do |count, index|
      write(index.to_s, "coverage" => {"a" => {"branches" => {"if" => count}}})
    end
    files.permutation.each { |order| expect_rejection("merge-coverage", *order) }
  end

  it "prevents invalid and overflowing durations from publishing a partial report" do
    expect_rejection("report-junit", write("bad", "examples" => [{"status" => "passed", "run_time" => false}]))
    document = {"testcases" => [{"status" => "passed", "time" => Float::MAX}]}
    expect_rejection("report-junit", write("large", document), write("more", document), "--format", "csv")
  end

  it "requires a measured duration for implicit timing plans and optional HRW estimates" do
    weights = write("timing", "a" => {"runs" => 0, "last_seconds" => 80})
    args = ["plan", "--timing", weights, "--total", "1", "a"]
    invoke(*args, code: 2)
    invoke(*args, "--strategy", "hrw", code: 2)
    expect(JSON.parse(invoke(*args, "--strategy", "round_robin"))["paths"]).to eq(["a"])
  end

  it "refuses invalid branch counts and incomplete records without publishing fewer hits" do
    [{"if" => {"then" => -1}}, [{"coverage" => 1}], false].each do |branches|
      expect_rejection("merge-coverage", write("broken", "coverage" => {"a" => {"branches" => branches}}))
    end
  end
end
