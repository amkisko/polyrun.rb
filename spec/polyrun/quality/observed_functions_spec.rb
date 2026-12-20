require "spec_helper"
require "json"

RSpec.describe "observed mutation subjects" do
  around do |example|
    Dir.mktmpdir do |root|
      @root = root
      Dir.mkdir(File.join(root, "lib"))
      @file = File.join(root, "lib/units.rb")
      @trace = File.join(root, "observed.json")
      example.run
    end
  end

  def observe(body, expression = "Units.double(3)")
    File.write(@file, "module Units\n#{body}\nend\n")
    @command = [Gem.ruby, "-Ilib", "-runits", "-e", "abort unless #{expression} == 6"]
    output, status = polyrun("observe", "--enable", "--root", @root, "--output", @trace, "--", *@command)
    expect(status.exitstatus).to eq(0), output
    JSON.parse(File.read(@trace)).fetch("calls").map { |call| call.fetch("subject") }
  end

  def mutate(flag, value, code = 0)
    output, status = polyrun("mutate", "--enable", "--root", @root, flag, value, "--", *@command)
    expect(status.exitstatus).to eq(code), output
    code.zero? ? JSON.parse(output) : output
  end

  ["module_function\ndef double(x) = x * 2", "def double(x) = x * 2\nmodule_function :double"].each do |body|
    it "resolves #{body.lines.first.strip} to the same unique edit as its explicit body" do
      expect(observe(body)).to eq(["Units.double"])
      found = mutate("--observed", @trace)
      explicit = mutate("--subject", "Units#double")
      expect(found["subjects"]).to eq(["Units#double"])
      expect(found["killed"]).to be_positive
      expect(found["results"].map { |row| row.fetch("id") }).to eq(explicit["results"].map { |row| row.fetch("id") })
      expect(mutate("--subject", "Units.double", 2)).to include("unknown")
    end
  end

  it "keeps the singleton redefinition and extend-self call on their indexed bodies" do
    observe("module_function\ndef double(x) = x + 1\ndef self.double(x) = x * 2")
    expect(mutate("--observed", @trace)["subjects"]).to eq(["Units.double"])
    expect(observe("extend self\ndef double(x) = x * 2")).to eq(["Units#double"])
    expect(mutate("--observed", @trace)["subjects"]).to eq(["Units#double"])
  end

  it "treats an observed multiplication operator as one method, never as a glob" do
    expect(observe("def self.*(x) = x * 2\ndef self.other = 9", "Units * 3")).to eq(["Units.*"])
    expect(mutate("--observed", @trace)["results"].map { |row| row.fetch("subject") }.uniq).to eq(["Units.*"])
  end

  it "selects a later export over a replaced singleton method" do
    observe("def self.double(x) = x + 1\ndef double(x) = x * 2\nmodule_function :double")
    expect(mutate("--observed", @trace)["subjects"]).to eq(["Units#double"])
  end

  it "rejects ambiguous bodies, dynamic aliases and copies without static evidence" do
    observe("module_function\ndef double(x) = x * 2")
    ["def double(x) = x * 2", "module_function\npublic\ndef double(x) = x * 2",
      "def double(x) = x * 2\nname = :double\nmodule_function name",
      "module_function\ndef double(x) = x * 2\ndef double(x) = x * 2"].each do |body|
      File.write(@file, "module Units\n#{body}\nend")
      expect(mutate("--observed", @trace, 2)).to match(/ambiguous|unknown/)
    end
  end

  it "refuses an older singleton when a later export cannot be uniquely resolved" do
    ["module_function\ndef double(x) = x + 3\ndef double(x) = x * 2", "def double(x) = x + 3\ndef double(x) = x * 2\nmodule_function :double",
      "def double(x) = x * 2\nname = :double\nmodule_function name",
      "def double(x) = x * 2\nmodule_function :double if true"].each do |body|
      expect(observe("def self.double(x) = x + 1\n#{body}")).to eq(["Units.double"])
      expect(mutate("--observed", @trace, 2)).to match(/ambiguous|unknown/)
    end
  end

  it "keeps a unique singleton defined after multiple exports" do
    observe("module_function\ndef double(x) = x + 3\ndef double(x) = x + 1\ndef self.double(x) = x * 2")
    expect(mutate("--observed", @trace)["subjects"]).to eq(["Units.double"])
  end
end
