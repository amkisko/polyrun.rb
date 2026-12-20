require "spec_helper"
require "polyrun/mutation/runner"

RSpec.describe "RSpec mutation evidence" do
  def run_suite(source)
    Dir.mktmpdir do |root|
      Dir.mkdir(File.join(root, "lib"))
      File.write(File.join(root, "lib/unit.rb"), "module Unit; def self.value = 6 / 2; end")
      File.write(File.join(root, "unit_spec.rb"), "require_relative 'lib/unit'\n#{source}")
      Polyrun::Mutation::Runner.new(root: root, arguments: [Gem.ruby, "-S", "rspec", "unit_spec.rb"],
        settings: {"operators" => ["operator"]}).call(["Unit.value"])
    end
  end

  it "requires an executed baseline" do
    ["", 'RSpec.describe("empty") { it("later") }'].each do |body|
      expect(run_suite(body)).to include("ok" => false, "code" => "BASELINE_FAILED", "killed" => nil)
    end
  end

  it "does not credit failures in suite setup, example setup or teardown" do
    ["before(:suite)", "before(:each)", "after(:each)"].each do |hook|
      report = run_suite(<<~SPEC)
        RSpec.configure { |config| config.#{hook} { expect(Unit.value).to eq(3) } }
        RSpec.describe("control") { it("passes") { expect(true).to be(true) } }
      SPEC
      expect(report).to include("ok" => false, "killed" => nil), report.inspect
      expect(report["results"].first["code"]).to eq("INCOMPLETE")
    end
  end

  it "matches the baseline selection and counts actual assertion failures" do
    report = run_suite('RSpec.describe("value") { it("checks") { expect(Unit.value).to eq(3) } }')
    expect(report).to include("ok" => true, "killed" => 1)
    expect(report["results"].first["stdout"]).to include("1 example, 1 failure")
    expect(report["results"].first).to include("executed_tests" => 1, "assertion_failures" => 1)
    changed = run_suite('RSpec.describe("value") { it("passes") {}; it("extra") {} if Unit.value == 3 }')
    expect(changed["survived"]).to be_nil
  end
end
