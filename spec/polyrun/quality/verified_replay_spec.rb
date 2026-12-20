require "spec_helper"
require "json"

RSpec.describe "verified property replay" do
  around do |example|
    Dir.mktmpdir do |root|
      @root = root
      Dir.mkdir(path("private"), 0o700)
      File.write(path("fixture"), "v1")
      configure
      define_property("false")
      example.run
    end
  end

  def path(file)
    File.join(@root, file)
  end

  def configure(workload = "original", retention: true)
    File.write(path("polyrun.yml"), <<~YAML)
      quality:
        property:
          enabled: true
          files: [checks.rb]
          revisions: {workload: #{workload}, fixture: first, assertion: stable}
          public_fixtures: [fixture]
          retain_cases: #{retention}
          case_dir: private
    YAML
  end

  def define_property(predicate, value = "sample")
    File.write(path("checks.rb"), <<~CHECK)
      g = Polyrun::Property
      g.check(:copy, input: g.constant(#{value.inspect})) do |input, check|
        File.open("calls", "a") { |f| f.puts(input) }
        check.assert(:matches, #{predicate})
      end
    CHECK
  end

  def invoke(code, *args)
    output, status = polyrun("property", *args, "--root", @root)
    expect(status.exitstatus).to eq(code), output
    expect(output).not_to include('"sample"')
    JSON.parse(output)
  end

  def record
    report = invoke(1, "run", "--id", "copy", "--seed", "42", "--output", "report.json")
    File.unlink(path("calls"))
    report
  end

  it "reproduces a failure but refuses a changed fixture or definition before any assertion" do
    record
    args = %w[replay --report report.json --id copy]
    expect(invoke(1, *args)["reason"]).to eq("reproduced")
    expect(File.readlines(path("calls")).size).to eq(2)
    File.unlink(path("calls"))
    File.write(path("fixture"), "v2")
    invoke(2, *args)
    File.write(path("fixture"), "v1")
    define_property("false", "other")
    invoke(2, *args)
    expect(File).not_to exist(path("calls"))
  end

  it "rejects malformed or contradictory evidence without running the workload" do
    report = record
    [report.merge("status" => "PASS"), report.merge("schema" => "unknown"),
      report.merge("data" => report["data"].merge("replay" => report.dig("data", "replay").merge("words" => 1)))].each do |bad|
      File.write(path("bad.json"), JSON.generate(bad))
      invoke(2, "replay", "--report", "bad.json", "--id", "copy")
    end
    expect(File).not_to exist(path("calls"))
  end

  it "requires private owner-only cases and permits only workload changes in regression mode" do
    record
    file = Dir.children(path("private")).fetch(0)
    relative = "private/#{file}"
    args = ["replay", "--case", relative]
    expect(File.stat(path(relative)).mode & 0o077).to eq(0)
    raw = File.read(path(relative))
    File.write(path(relative), raw.sub("sample", "tampered"))
    invoke(2, *args)
    File.write(path(relative), raw)
    File.chmod(0o644, path(relative))
    invoke(2, *args)
    File.chmod(0o600, path(relative))
    configure("corrected")
    define_property("true")
    invoke(2, *args)
    expect(File).not_to exist(path("calls"))
    expect(invoke(0, *args, "--mode", "regression")["reason"]).to eq("fixed")
  end

  it "keeps seed replay independent of retention" do
    configure(retention: false)
    record
    expect(Dir.children(path("private"))).to be_empty
    invoke(1, "replay", "--seed", "42", "--id", "copy", "--index", "0")
    invoke(2, "replay", "--case", "private/missing.json")
  end

  it "canonicalizes keys by UTF-16 units and rejects unsafe numeric and lexical forms" do
    require "polyrun/quality/evidence"
    codec = Polyrun::Quality::Evidence
    expect(codec.encode({"\uE000" => 1, "😀" => "a\n"})).to eq(%q({"😀":"a\n","":1}))
    ['{"a":1,"\\u0061":2}', '"\\ud800"', "1.2", (2**53).to_s, '"\\q"', "/*comment*/true"].each do |text|
      expect { codec.parse(text) }.to raise_error(ArgumentError)
    end
  end

  it "refuses inconsistent execution counts before evaluating any property" do
    report = record
    report["counts"]["executed"] = 0
    File.write(path("bad.json"), JSON.generate(report))
    invoke(2, "replay", "--report", "bad.json", "--id", "copy")
    expect(File).not_to exist(path("calls"))
  end

  it "preserves the original and the minimized input without overwriting existing evidence" do
    File.write(path("checks.rb"), <<~CHECK)
      g = Polyrun::Property
      g.check(:copy, input: g.integer(min: 0, max: 100), examples: [91]) do |n, c|
        File.open("calls", "a") { |f| f.puts(n) }
        c.assert(:small, n < 10)
      end
    CHECK
    invoke(1, "run", "--id", "copy", "--seed", "42", "--shrink")
    retained = Dir.children(path("private")).to_h do |name|
      file = "private/#{name}"
      [JSON.parse(File.read(path(file)))["variant"], file]
    end
    expect(retained.keys).to contain_exactly("original", "reduced")
    File.unlink(path("calls"))
    invoke(1, "replay", "--case", retained["reduced"])
    expect(File.readlines(path("calls"), chomp: true)).to eq(%w[10 10])
    invoke(3, "run", "--id", "copy", "--seed", "42", "--shrink")
  end

  it "refuses home expansion for declared evidence paths" do
    require "polyrun/quality/evidence"
    expect { Polyrun::Quality::Evidence.path("~") }.to raise_error(ArgumentError)
  end

  it "rejects a generated index that contradicts the recorded attempts" do
    report = record
    report["data"]["replay"]["index"] += 1
    File.write(path("bad.json"), JSON.generate(report))
    invoke(2, "replay", "--report", "bad.json", "--id", "copy")
    expect(File).not_to exist(path("calls"))
  end

  it "replays overlapping generator branches and checks the retained choices" do
    require "polyrun/quality/evidence"
    File.write(path("checks.rb"), File.read(path("checks.rb")).sub('g.constant("sample")', "g.one_of(g.boolean, g.boolean)"))
    record
    invoke(1, "replay", "--report", "report.json", "--id", "copy")
    file = "private/#{Dir.children(path("private")).first}"
    invoke(1, "replay", "--case", file)
    data = JSON.parse(File.read(path(file)))
    expect(data["choices"].size).to eq(1)
    data["choices"][0] ^= 1
    data["digest"] = Polyrun::Quality::Evidence.digest(data.except("digest"))
    File.write(path(file), Polyrun::Quality::Evidence.encode(data))
    File.unlink(path("calls"))
    invoke(2, "replay", "--case", file)
    expect(File).not_to exist(path("calls"))
  end

  it "bounds expansion of a shared generator before the first callback" do
    File.write(path("checks.rb"), <<~CHECK)
      g = Polyrun::Property
      input = g.boolean
      12.times { input = g.one_of(input, input) }
      g.check(:copy, input: input) do |_, c|
        File.write("calls", "ran")
        c.assert(:ok, true)
      end
    CHECK
    invoke(2, "run", "--id", "copy", "--cases", "1")
    expect(File).not_to exist(path("calls"))
  end

  it "keeps retained inputs out of staged project copies" do
    require "polyrun/quality/sandbox"
    record
    file = Dir.children(path("private")).fetch(0)
    Dir.mktmpdir do |copy|
      Polyrun::Quality::Sandbox.new(@root).copy_to(copy)
      expect(File).to exist(File.join(copy, "checks.rb"))
      expect(File).not_to exist(File.join(copy, "private", file))
    end
  end
end
