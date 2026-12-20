require "spec_helper"
require "json"

RSpec.describe "property CLI" do
  around do |example|
    Dir.mktmpdir do |root|
      @root = root
      @config = File.join(root, "polyrun.yml")
      @source = File.join(root, "checks.rb")
      @trace = File.join(root, "trace")
      configure
      example.run
    end
  end

  def configure(extra = {})
    settings = {"enabled" => true, "files" => ["checks.rb"], "cases" => 1}.merge(extra)
    File.write(@config, {"suites" => {"checks" => {"quality" => {"property" => settings}}}}.to_yaml)
  end

  def define_check(body)
    File.write(@source, "require 'polyrun/property'\ng = Polyrun::Property\n#{body}")
  end

  def invoke(code, *args)
    output, status = polyrun("--suite", "checks", "property", *args, "--root", @root, in_process: true)
    expect(status.exitstatus).to eq(code), output
    expect(JSON.parse(output)).to include("schema" => "polyrun.quality/1",
      "status" => %w[PASS FAIL INVALID INCOMPLETE].fetch(code))
    JSON.parse(output)
  end

  it "runs examples before the independent seed stream and replays one case" do
    define_check <<~RUBY
      g.check(:stack_size, input: g.integer(min: 0, max: 10), examples: [0, 10]) do |n, check|
        File.open("trace", "a") { |f| f.puts(n) }
        check.assert(:range, n.between?(0, 10))
      end
    RUBY
    report = invoke(0, "run", "--id", "stack_size", "--seed", "42")
    expect(report.fetch("counts")).to include("planned" => 3, "passed" => 3, "executed" => 3, "unrun" => 0)
    invoke(0, "replay", "--id", "stack_size", "--seed", "42", "--index", "0")
    invoke(0, "replay", "--id", "stack_size", "--seed", "42", "--example-index", "1")
    expect(File.readlines(@trace, chomp: true)).to eq(%w[0 10 6 6 10])
  end

  it "confirms the original input even after destructive mutation and redacts streams and values" do
    define_check <<~RUBY
      g.check(:copy, input: g.constant(["private_fixture"])) do |list, check|
        puts list.first
        warn list.first
        check.assert(:empty, list.pop.nil?)
      end
    RUBY
    result = invoke(1, "run", "--seed", "0")
    expect(result.to_s).not_to include("private_fixture")
    expect(result["counts"]).to include("failed" => 1, "confirmations" => 1)
    expect(result.dig("data", "replay")).to include("id" => "copy", "index" => 0, "seed" => "0", "words" => 0)
    expect(result.dig("data", "replay", "failure", "label")).to eq("empty")
  end

  it "distinguishes rejection, an empty callback, a changing failure and infrastructure errors" do
    define_check <<~RUBY
      g.check(:reject, input: g.boolean) { |_, c| c.assume(false) }
      g.check(:empty, input: g.boolean) { }
      count = 0
      g.check(:unstable, input: g.boolean) { |_, c| count += 1; c.assert(:one, count.even?) }
      g.check(:error, input: g.boolean) { raise "private_fixture" }
    RUBY
    report = invoke(3, "run", "--max-discards", "2")
    expect(report["counts"]).to include("discarded" => 3, "executed" => 0, "unrun" => 4)
    expect(report.dig("data", "properties").map { |r| r["reason"] })
      .to eq(%w[no_assertions callback_error discard_limit unstable])
    expect(report.to_s).not_to include("private_fixture")
  end

  it "shrinks the failing example without changing assertion identity or its replay index" do
    define_check <<~RUBY
      g.check(:bound, input: g.integer(min: 0, max: 100), examples: [91]) do |n, c|
        c.assert(:nonzero, n != 0)
        c.assert(:within_limit, n < 10)
      end
    RUBY
    report = invoke(1, "run", "--shrink", "--seed", "42")
    expect(report.dig("data", "replay")).to include("kind" => "example", "index" => 0)
    expect(report.dig("data", "shrink")).to include("status" => "local_minimum", "accepted" => 4, "best_rank" => [1, 10])
    limited = invoke(1, "run", "--shrink", "--max-attempts", "1")
    expect(limited.dig("data", "shrink")).to include("status" => "budget", "best_rank" => [1, 91])
  end

  it "rejects disabled, unsupported and malformed requests before loading definitions" do
    define_check('File.write("trace", "loaded")')
    expect(invoke(2, "run", "--no-enable", "--enable")["reason"]).to eq("disabled")
    invoke(2, "run", "--cases", "0")
    invoke(2, "run", "--seed", "042")
    invoke(2, "replay", "--seed", "42", "--id", "one")
    invoke(2, "replay", "--case", "unknown")
    configure("files" => ["../checks.rb"])
    invoke(2, "run")
    expect(File).not_to exist(@trace)
  end

  it "does not inherit general quality enablement and never loads definitions during inspection" do
    define_check('File.write("trace", "loaded")')
    File.write(@config, "quality:\n  enabled: true\n  property:\n    files: [checks.rb]\n")
    output, status = polyrun("--config", @config, "config", "quality.property", in_process: true)
    expect(status.exitstatus).to eq(0)
    expect(JSON.parse(output)).to include("enabled" => false, "cases" => 100)
    output, status = polyrun("property", "run", "--root", @root, in_process: true)
    expect(status.exitstatus).to eq(2)
    expect(JSON.parse(output)["reason"]).to eq("disabled")
    expect(File).not_to exist(@trace)
  end

  it "stops an output flood or a stalled child without publishing their streams" do
    configure("max_output_bytes" => 2048)
    define_check('g.check(:loud, input: g.boolean) { puts "private_fixture" * 1000 }')
    expect(invoke(3, "run")["reason"]).to eq("output_limit")
    configure("timeout" => 1)
    define_check("g.check(:slow, input: g.boolean) { sleep 5 }")
    expect(invoke(3, "run")["reason"]).to eq("timeout")
  end
end
