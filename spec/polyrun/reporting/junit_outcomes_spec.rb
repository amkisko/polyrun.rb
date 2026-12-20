require "spec_helper"

RSpec.describe Polyrun::Reporting::Junit do
  it "keeps failure details only on unsuccessful RSpec examples" do
    examples = [{"status" => "passed"}, {"status" => "error", "exception" => {"message" => "setup"}},
      {status: :failed, description: "case", exception: {message: "failed assertion", backtrace: ["line"]}}]
    passed, error, failed = expect_success { described_class.parse_input("examples" => examples) }.fetch("testcases")
    expect(passed).not_to have_key("failure")
    expect(error.dig("failure", "message")).to eq("setup")
    expect(failed).to include("status" => "failed", "name" => "case",
      "failure" => {"message" => "failed assertion", "body" => "line"})
  end

  it "rejects ambiguous documents without losing cases" do
    data = {"examples" => [], "testcases" => [{"status" => "failed"}]}
    expect { described_class.parse_input(data) }.to raise_error(Polyrun::Error)
    mixed = {"status" => "failed", :status => :passed}
    expect { described_class.parse_input("examples" => [mixed]) }.to raise_error(Polyrun::Error)
  end

  it "rejects an overflowing suite duration before writing a report" do
    data = {"testcases" => Array.new(2) { {"time" => Float::MAX, "status" => "passed"} }}
    expect { described_class.parse_input(data) }.to raise_error(Polyrun::Error)
  end

  it "raises the same input error when loaded directly" do
    script = "begin; Polyrun::Reporting::Junit.parse_input({}); rescue Polyrun::Error; exit 0; end; exit 1"
    output, status = Open3.capture2e(RbConfig.ruby, "-Ilib", "-rpolyrun/reporting/junit", "-e", script)
    expect(status).to be_success, output
  end

  it "keeps mixed-key canonical case identities, totals and failure details across formats" do
    data = {"testcases" => [
      {name: "wait", status: :pending, time: 0.1},
      {:name => "broken", "classname" => "x&y", :file => "s.rb", :line => 42, :status => :failed,
       :failure => {:message => "wrong", "body" => "line\nnext"}},
      {"name" => "skip", :status => "skipped"}
    ]}
    report = described_class.parse_input(data)
    xml = described_class.emit_xml(report)
    expect(xml).to include('skipped="2"', 'classname="x&amp;y"', 'file="s.rb" line="42"', 'message="wrong"')
    expect(described_class.emit_csv(report)).to include("x&y,broken,failed,0.000000,wrong")
    expect(described_class.emit_markdown(report)).to include("| skipped | 2 |", "| broken | failed | wrong | line next |")
  end

  def fragment(root, name, data)
    path = File.join(root, name)
    File.write(path, JSON.generate(data))
    path
  end

  it "rejects invalid durations in both formats and accepts decimal seconds" do
    [[], false, "bogus", -1, "1e999"].each do |duration|
      [{"examples" => [{"status" => "passed", "run_time" => duration}]},
        {"testcases" => [{"status" => "passed", "time" => duration}]}].each do |input|
        expect { described_class.parse_input(input) }.to raise_error(Polyrun::Error), input.inspect
      end
    end
    data = {"examples" => [{"status" => "passed", "run_time" => "0.125"}]}
    expect(described_class.emit_xml(expect_success { described_class.parse_input(data) })).to include('time="0.125000"')
  end

  it "does not copy arbitrary producer metadata into missing failure details" do
    data = {"examples" => [{"status" => "failed", "internal" => "unrelated metadata"}]}
    xml = described_class.emit_xml(expect_success { described_class.parse_input(data) })
    expect(xml).to include("<failure ")
    expect(xml).not_to include("unrelated metadata")
  end

  it "keeps a real RSpec load error visible in a single or merged report" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "bad_spec.rb"), 'raise "fixture setup failed"')
      _, status = Open3.capture2e(RbConfig.ruby, "-S", "rspec", "bad_spec.rb", "--format", "json",
        "--out", "bad.json", chdir: dir)
      expect(status).not_to be_success
      bad = File.join(dir, "bad.json")
      expect(JSON.parse(File.read(bad)).dig("summary", "errors_outside_of_examples_count")).to eq(1)
      good = fragment(dir, "good.json", examples: [{status: "passed", description: "success"}])
      output = File.join(dir, "report.xml")
      expect { described_class.write_from_json_file(bad, output_path: output) }.not_to raise_error
      expect(File.read(output)).to include('errors="1"', "<error ")
      [[good, bad], [bad, good]].each do |order|
        expect { described_class.merge_rspec_json_files(order, output_path: output) }.not_to raise_error
        expect(File.read(output)).to include('tests="2"', 'errors="1"', "<error ", "success")
      end
    end
  end

  it "preserves suite errors in CSV and Markdown without expanding a counter into invented examples" do
    doc = expect_success { described_class.parse_input("examples" => [], "summary" => {"errors_outside_of_examples_count" => 2}) }
    expect(doc.fetch("testcases").size).to eq(1)
    expect(described_class.render(doc, format: "csv")).to include(",error,", "2 errors outside examples")
    expect(described_class.render(doc, format: "markdown")).to include("| errors | 1 |", "2 errors outside examples")
  end

  it "refuses inconsistent summaries, malformed cases and unknown results before replacing a report" do
    Dir.mktmpdir do |dir|
      old = File.join(dir, "report.xml")
      File.write(old, "previous")
      good = fragment(dir, "good.json", examples: [{status: "passed"}])
      bad_inputs = [{}, {examples: [nil]}, {examples: [{}]}, {examples: [{status: "aborted"}]},
        {testcases: [{status: "aborted"}]}, {examples: [], summary: {example_count: 1}},
        {examples: [{status: "passed"}], summary: {failure_count: 1}},
        {examples: [{status: "passed"}], summary: {pending_count: 1}},
        {examples: [], summary: {errors_outside_of_examples_count: -1}}]
      bad_inputs.each do |data|
        bad = fragment(dir, "partial.json", data)
        expect { described_class.merge_rspec_json_files([good, bad], output_path: old) }
          .to raise_error(Polyrun::Error), data.inspect
        expect(File.read(old)).to eq("previous")
      end
    end
  end

  it "retains canonical errors alongside RSpec failures" do
    Dir.mktmpdir do |dir|
      first = fragment(dir, "first", testcases: [{status: "error", name: "suite"}])
      second = fragment(dir, "second", examples: [{status: "failed", description: "broken"}])
      output = File.join(dir, "report.xml")
      expect { described_class.merge_rspec_json_files([first, second], output_path: output) }.not_to raise_error
      expect(File.read(output)).to include('tests="2"', 'errors="1"', 'failures="1"', "<error ", "<failure ")
    end
  end

  it "rejects an unmatched input pattern even when another shard exists" do
    Dir.mktmpdir do |dir|
      good = fragment(dir, "good.json", examples: [{status: "passed"}])
      _, status = polyrun("report-junit", "-i", good, "-i", File.join(dir, "missing-*.json"))
      expect(status.exitstatus).to eq(2)
      expect(File.exist?(File.join(dir, "junit.xml"))).to be(false)
    end
  end

  it "reports truncated JSON as an input error" do
    Dir.mktmpdir do |dir|
      bad = File.join(dir, "bad.json")
      File.write(bad, "{")
      _, status = polyrun("report-junit", "-i", bad)
      expect(status.exitstatus).to eq(2)
    end
  end

  it "replaces invalid XML characters while preserving tabs, Unicode and literal markup" do
    example = {"status" => "failed", "full_description" => "ä\u0000<&>",
               "exception" => {"message" => "fail\e[31m", "backtrace" => ["a\tb\uFFFF"]}}
    doc = expect_success { described_class.parse_input("examples" => [example]) }
    xml = described_class.emit_xml(doc)
    expect(xml).to include("ä�&lt;&amp;&gt;", "fail�[31m", "a\tb�")
  end
end
