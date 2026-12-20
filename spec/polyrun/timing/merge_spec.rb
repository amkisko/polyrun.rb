require "spec_helper"
require "json"
require "tmpdir"

RSpec.describe Polyrun::Timing::Merge do
  it "rejects a negative run count before replacing the previous timing report" do
    Dir.mktmpdir do |dir|
      input = File.join(dir, "bad.json")
      output = File.join(dir, "timing.json")
      File.write(input, JSON.generate("a" => {"runs" => -1, "mean" => 5}))
      File.write(output, JSON.generate("a" => 2))
      message, status = polyrun("merge-timing", input, "-o", output)
      expect(status.exitstatus).to eq(2)
      expect(message).to include("runs")
      expect(JSON.parse(File.read(output))).to eq("a" => 2)
    end
  end

  describe ".merge_files" do
    it "merges disjoint paths" do
      Dir.mktmpdir do |dir|
        a = File.join(dir, "a.json")
        b = File.join(dir, "b.json")
        File.write(a, JSON.dump({"/a.rb" => 1.0}))
        File.write(b, JSON.dump({"/b.rb" => 2.0}))
        m = described_class.merge_files([a, b])
        expect(m["/a.rb"]["last_seconds"]).to eq(1.0)
        expect(m["/b.rb"]["last_seconds"]).to eq(2.0)
      end
    end

    it "merges path:line example keys with max seconds" do
      Dir.mktmpdir do |dir|
        a = File.join(dir, "a.json")
        b = File.join(dir, "b.json")
        File.write(a, JSON.dump({"/app/x_spec.rb:10" => 1.0}))
        File.write(b, JSON.dump({"/app/x_spec.rb:10" => 2.0, "/app/y_spec.rb:1" => 0.5}))
        m = described_class.merge_files([a, b])
        expect(m["/app/x_spec.rb:10"]["last_seconds"]).to eq(2.0)
        expect(m["/app/y_spec.rb:1"]["last_seconds"]).to eq(0.5)
      end
    end

    it "takes max seconds when the same path appears in multiple fragments" do
      Dir.mktmpdir do |dir|
        a = File.join(dir, "a.json")
        b = File.join(dir, "b.json")
        File.write(a, JSON.dump({"/x.rb" => 1.0, "/y.rb" => 3.0}))
        File.write(b, JSON.dump({"/x.rb" => 2.5, "/z.rb" => 0.5}))
        m = described_class.merge_files([a, b])
        expect(m["/x.rb"]["last_seconds"]).to eq(2.5)
        expect(m["/y.rb"]["last_seconds"]).to eq(3.0)
        expect(m["/z.rb"]["last_seconds"]).to eq(0.5)
      end
    end

    it "ignores non-hash JSON roots" do
      Dir.mktmpdir do |dir|
        bad = File.join(dir, "bad.json")
        good = File.join(dir, "good.json")
        File.write(bad, JSON.dump([1, 2, 3]))
        File.write(good, JSON.dump({"/a.rb" => 1.0}))
        m = described_class.merge_files([bad, good])
        expect(m["/a.rb"]["last_seconds"]).to eq(1.0)
      end
    end
  end

  describe ".merge_and_write" do
    it "treats a path without observations as missing while retaining observed zero times" do
      Dir.mktmpdir do |dir|
        file = File.join(dir, "fragment.json")
        output = File.join(dir, "merged.json")
        File.write(file, JSON.generate("a" => {"runs" => 0, "mean" => 80}, "b" => 4, "c" => 0))
        described_class.merge_and_write([file], output)
        costs = Polyrun::Partition::Plan.load_timing_costs(output)
        expect(costs.size).to eq(2)
        plan = Polyrun::Partition::Plan.new(items: %w[a b c], total_shards: 2, costs: costs, strategy: "cost_binpack")
        expect(plan.file_weight("a")).to eq(2)
        expect(plan.file_weight("c")).to eq(0)
      end
    end

    it "writes pretty JSON" do
      Dir.mktmpdir do |dir|
        f = File.join(dir, "t.json")
        File.write(f, JSON.dump({"/a.rb" => 1.0}))
        out = File.join(dir, "out.json")
        described_class.merge_and_write([f], out)
        parsed = JSON.parse(File.read(out))
        expect(parsed["/a.rb"]["last_seconds"]).to eq(1.0)
        expect(File.read(out)).to include("\n") # pretty_generate
      end
    end
  end
end
