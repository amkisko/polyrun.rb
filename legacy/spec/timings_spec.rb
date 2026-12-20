require "json"
require "tmpdir"
require_relative "../lib/polyrun/legacy"

RSpec.describe Polyrun::Legacy::Timings do
  it "keeps totals and run-weighted statistics across every order of three fragments" do
    Dir.mktmpdir do |directory|
      fragments = Array.new(3) { {} }
      expected = {}
      [0, 1, 3].repeated_permutation(3) do |runs|
        name = runs.join
        samples = []
        runs.each_with_index do |count, index|
          seconds = count.zero? ? 80 : [0, 2, 5][index]
          fragments[index][name] = {"runs" => count, "last_seconds" => seconds, "timeouts" => index, "failures" => 1}
          samples.concat([seconds] * count)
        end
        expected[name] = samples
      end
      files = fragments.each_with_index.map do |fragment, index|
        file = File.join(directory, index.to_s)
        File.write(file, JSON.generate(fragment))
        file
      end
      files.permutation.each do |order|
        merged = described_class.merge(order)
        expected.each do |name, samples|
          row = merged.fetch(name)
          expect(row.values_at("runs", "failures", "timeouts")).to eq([samples.size, 3, 3])
          max = samples.max || 0
          expect(row.values_at("min", "max", "p95", "last_seconds")).to eq([samples.min || 0, max, max, max])
          mean = samples.empty? ? 0 : samples.sum.fdiv(samples.size)
          expect(row["mean"]).to be_within(1e-12).of(mean)
        end
      end
    end
  end
end
