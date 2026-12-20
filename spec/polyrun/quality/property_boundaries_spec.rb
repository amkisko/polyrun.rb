require "spec_helper"
require "json"

RSpec.describe "property evidence boundaries" do
  around do |example|
    Dir.mktmpdir do |root|
      @root = root
      @source = File.join(root, "property.rb")
      @config = File.join(root, "polyrun.yml")
      @report = File.join(root, "result.json")
      @trace = File.join(root, "trace")
      File.write(@source, 'File.write("trace", "loaded"); Polyrun::Property.check(:ok, input: Polyrun::Property.boolean) { |_, c| c.assert(:seen, true) }')
      File.write(@config, "quality:\n  property:\n    enabled: true\n    files: [property.rb]\n")
      example.run
    end
  end

  def run_check(code, *args)
    output, status = polyrun("property", "run", "--root", @root, "--seed", "42", *args, in_process: true)
    expect(status.exitstatus).to eq(code), output
    JSON.parse(output)
  end

  it "publishes one private report and refuses to replace prior evidence" do
    report = run_check(0, "--run-id", "trial", "--output", "result.json")
    expect(report.fetch("run_id")).to eq("trial")
    expect(JSON.parse(File.read(@report))).to eq(report)
    expect(File.stat(@report).mode & 0o077).to eq(0)
    File.unlink(@trace)
    run_check(2, "--output", "result.json")
    expect(File).not_to exist(@trace)
    expect(JSON.parse(File.read(@report))).to eq(report)
  end

  it "fails closed on duplicate enablement, links, traversal and an unknown field" do
    File.open(@config, "a") { |f| f.puts "    enabled: true" }
    run_check(2)
    File.write(@config, "quality:\n  property:\n    enabled: true\n    files: [property.rb]\n    typo: 5\n")
    run_check(2)
    File.write(@config, "quality:\n  property:\n    enabled: true\n    files: [property.rb]\n")
    File.symlink(@source, @report)
    run_check(2, "--output", "result.json")
    run_check(2, "--output", "../outside.json")
    File.rename(@source, File.join(@root, "other.rb"))
    File.symlink("other.rb", @source)
    run_check(2)
    expect(File).not_to exist(@trace)
  end

  it "reports the failing generated index after discards, and incomplete replay for a discarded index" do
    File.write(@source, <<~RUBY)
      g = Polyrun::Property
      g.check(:stack_size, input: g.integer(min: 0, max: 10)) do |n, c|
        c.assume(n != 6)
        c.assert(:six, n == 6)
      end
    RUBY
    report = run_check(1)
    expect(report.dig("counts", "discarded")).to be_positive
    expect(report.dig("data", "replay", "index")).to eq(report.dig("counts", "discarded"))
    output, status = polyrun("property", "replay", "--root", @root, "--seed", "42", "--index", "0", "--id", "stack_size")
    expect(status.exitstatus).to eq(3)
    expect(JSON.parse(output)["reason"]).to eq("discarded")
  end

  it "keeps a confirmed violation when the optional search runs out of time" do
    File.open(@config, "a") { |f| f.puts "    shrink: {enabled: true, timeout_ms: 10}" }
    File.write(@source, <<~RUBY)
      g = Polyrun::Property
      g.check(:slow, input: g.integer(min: 0, max: 5), examples: [5]) do |n, c|
        if n.zero?
          sleep 0.2
          File.write("trace", "late")
        end
        c.assert(:small, n < 2)
      end
    RUBY
    result = run_check(1)
    expect(result.dig("data", "shrink", "status")).to eq("budget")
    expect(File).not_to exist(@trace)
  end

  it "keeps a concurrent publisher's result and marks the losing run incomplete" do
    File.open(@source, "a") { |file| file.puts "\n", 'File.write("result.json", "other")' }
    expect(run_check(3, "--output", "result.json").fetch("reason")).to eq("output_failed")
    expect(File.read(@report)).to eq("other")
  end

  it "prevents abbreviations from enabling a disabled operation" do
    run_check(2, "--ena")
    expect(File).not_to exist(@trace)
  end

  it "rejects conflicting selectors and inactive search flags before discovery" do
    run_check(2, "--seed", "99")
    run_check(2, "--id", "missing", "--id", "ok")
    run_check(2, "--max-attempts", "3")
    expect(File).not_to exist(@trace)
  end

  it "charges the effective value limit on reductions and keeps the original evidence" do
    File.open(@config, "a") { |file| file.puts "    max_value_bytes: 3" }
    File.write(@source, <<~RUBY)
      g = Polyrun::Property
      g.check(:small, input: g.elements(["oversized", "x"]), examples: ["x"]) do |s, c|
        c.assert(:empty, s.empty?)
      end
    RUBY
    report = run_check(1, "--shrink")
    expect(report.dig("data", "replay", "failure", "label")).to eq("empty")
    expect(report.dig("data", "shrink")).to include("status" => "budget", "reason" => "max_value_bytes",
      "limit" => 3, "executions" => 0)
  end

  it "records a large rank exactly without publishing unsafe JSON integers" do
    File.write(@source, <<~RUBY)
      g = Polyrun::Property
      number = g.integer(min: 0, max: 2**53 - 1)
      g.check(:pair, input: g.tuple(number, number), examples: [[2**52, 2**52]]) do |_, c|
        c.assert(:pair, false)
      end
    RUBY
    report = run_check(1, "--shrink", "--max-attempts", "1")
    expect(report.dig("data", "shrink", "original_rank")).to eq([3, "9007199254740992"])
    expect(report.dig("data", "shrink")).to include("status" => "budget", "reason" => "max_attempts", "limit" => 1)
  end
end
