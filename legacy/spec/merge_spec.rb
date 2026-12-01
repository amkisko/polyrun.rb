require "tmpdir"
require "json"
require_relative "../lib/polyrun/legacy"

RSpec.describe Polyrun::Legacy::Merge do
  def merge(*documents)
    Dir.mktmpdir do |directory|
      paths = documents.map.with_index do |document, index|
        path = File.join(directory, "#{index}.json")
        File.write(path, JSON.generate(document))
        path
      end
      described_class.merge_files(paths)
    end
  end

  it "combines suites, keeps distinct files, and preserves ignored lines" do
    result = merge(
      {"coverage" => {"a.rb" => [nil, 2, "ignored", nil]}, "RSpec" => {"coverage" => {"b.rb" => [1]}}},
      {"Minitest" => {"coverage" => {"a.rb" => {"lines" => [0, nil, 1, nil, 3]}}}}
    )

    expect(result).to eq(
      "a.rb" => {"lines" => [0, 2, "ignored", nil, 3]},
      "b.rb" => {"lines" => [1]}
    )
  end

  it "sums countable branches in SimpleCov maps and normalized branch arrays" do
    branch = {"type" => "then", "start_line" => 1, "end_line" => 2}
    result = merge(
      {"coverage" => {"a.rb" => {"branches" => {"if" => {"then" => 2, "else" => 0}}},
                      "b.rb" => {"branches" => [branch.merge("coverage" => 1)]}}},
      {"coverage" => {"a.rb" => {"branches" => {"if" => {"then" => 4}, "unless" => {"else" => 1}}},
                      "b.rb" => {"branches" => [branch.merge("coverage" => 3)]}}}
    )

    expect(result).to eq(
      "a.rb" => {"lines" => [], "branches" => {"if" => {"then" => 6, "else" => 0}, "unless" => {"else" => 1}}},
      "b.rb" => {"lines" => [], "branches" => [branch.merge("coverage" => 4)]}
    )
  end
end
