require "spec_helper"
require "polyrun/mutation/runner"

RSpec.describe "local mutation inventory" do
  around do |example|
    Dir.mktmpdir do |root|
      @root = root
      Dir.mkdir(File.join(root, "lib"))
      File.write(File.join(root, "lib/unit.rb"), "module Unit; def self.one = 1 + 1; def self.two = 4 / 2; end")
      @spec = File.join(root, "unit_spec.rb")
      @runner = Polyrun::Mutation::Runner.new(root: root, arguments: [Gem.ruby, "-S", "rspec", "unit_spec.rb"],
        settings: {"operators" => ["operator"]})
      example.run
    end
  end

  def collect(method)
    File.write(@spec, "require_relative 'lib/unit'\nRSpec.describe('unit') { it('checks') { expect(Unit.#{method}).to eq(2) } }")
    plan = @runner.inventory(%w[Unit.one Unit.two], total: 3)
    fragments = (1..3).map { |shard| plan.run(shard) }
    [plan, fragments]
  end

  it "detects missing empty shards, conflicting retries and incomplete evidence" do
    plan, rows = collect(:one)
    expect(plan.merge(rows.take(2))["status"]).to eq("INCOMPLETE")
    expect(plan.merge(rows.reverse + [rows.first])["status"]).to eq("PASS")
    expect(plan.merge(rows + [rows.first.merge("results" => [])])["status"]).to eq("INVALID")
    expect(plan.merge([rows.first.merge("run_id" => "wrong"), *rows.drop(1)])["status"]).to eq("INVALID")
    expect(plan.merge([rows.first.merge("results" => []), *rows.drop(1)])["status"]).to eq("INCOMPLETE")
  end

  it "reports exchanged outcomes by matching ID even when totals agree" do
    plan, rows = collect(:one)
    before = plan.merge(rows)
    next_plan, next_rows = collect(:two)
    after = next_plan.merge(next_rows)
    expect(after["killed"]).to eq(before["killed"]).and eq(1)
    changes = next_plan.compare(before, after)
    expect(changes["killed_to_survived"].size).to eq(1)
    expect(changes["survived_to_killed"].size).to eq(1)
    expect(changes["status"]).to eq("FAIL")
  end

  it "refuses to merge incompatible baseline selections or unrecognized evidence" do
    plan, rows = collect(:one)
    changed = JSON.parse(JSON.generate(rows))
    changed[1]["baseline"]["selection"] = "0" * 64
    changed[1]["results"].first["selection"] = "0" * 64
    expect(plan.merge(changed)["status"]).to eq("INVALID")
    expect(plan.merge(rows + [rows.first.merge("other" => true)])["status"]).to eq("INVALID")
    expect(plan.merge(rows.map { |r| r.merge("extra" => true) })["status"]).to eq("INVALID")
  end

  it "requires a direct test command before preparing an inventory" do
    runner = Polyrun::Mutation::Runner.new(root: @root)
    expect { runner.inventory(["Unit.one"], total: 1) }.to raise_error(ArgumentError)
  end
end
