require "spec_helper"
require "open3"

RSpec.describe "CI manifest check" do
  def check(*arguments)
    script = File.expand_path("../../../examples/partition_strategies/check_manifests.rb", __dir__)
    Open3.capture2e(RbConfig.ruby, script, "paths.txt", "2", "42", *arguments)
  end

  it "checks separate plans against the input list, including repeats and shard ownership" do
    Dir.mktmpdir do |directory|
      with_chdir(directory) do
        items = (1..24).map { |line| "a_spec.rb:#{line}" } + ["a_spec.rb:2"]
        File.write("paths.txt", items.join("\n"))
        roots = %w[first second].map { |name| File.expand_path(name) }
        plans = roots.each_with_index.map do |root, index|
          Dir.mkdir(root)
          with_chdir(root) do
            output, status = polyrun("plan", "--total", "2", "--shard", index.to_s, "--strategy", "hrw",
              "--seed", "42", "--timing-granularity", "example", "--paths-file", "../paths.txt")
            expect(status).to be_success
            parse_polyrun_json(output)
          end
        end
        arguments = [roots.first, "first.json", roots.last, "second.json"]
        File.write("first.json", JSON.generate(plans.first))
        File.write("second.json", JSON.generate(plans.last))
        output, status = check(*arguments)
        expect(status.success?).to be(true), output
        expect(check(*arguments.first(2)).last).not_to be_success
        expect(check(*arguments.first(2), *arguments.first(2)).last).not_to be_success

        first, second = plans.map { |plan| plan.fetch("paths") }
        original = first.first
        first[0] = first.find { |path| path != original }
        File.write("first.json", JSON.generate(plans.first))
        expect(check(*arguments).last).not_to be_success

        first[0] = File.join(roots.first, File.basename(second.first))
        second[0] = File.join(roots.last, File.basename(original))
        File.write("first.json", JSON.generate(plans.first))
        File.write("second.json", JSON.generate(plans.last))
        expect(check(*arguments).last).not_to be_success
      end
    end
  end
end
