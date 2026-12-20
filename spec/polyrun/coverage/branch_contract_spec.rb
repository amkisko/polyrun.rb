require "spec_helper"

RSpec.describe Polyrun::Coverage::Merge do
  def collect(root, file, calls)
    path = File.join(root, "#{calls}.json")
    worker = <<~RUBY
      Polyrun::Coverage::Collector.start!(root: ARGV[0], output_path: ARGV[1])
      require ARGV[2]
      ARGV[3].each_char { |x| choose(x) }
    RUBY
    env = {"POLYRUN_COVERAGE_BRANCHES" => "1", "POLYRUN_COVERAGE_DISABLE" => nil, "SIMPLECOV_DISABLE" => nil}
    system(env, RbConfig.ruby, "-Ilib", "-rpolyrun", "-e", worker, root, path, file, calls, exception: true)
    path
  end

  it "preserves both decisions on one line across worker order and grouping" do
    skip "branch collection unavailable" unless Coverage.supported?(:branches)

    Dir.mktmpdir do |dir|
      root = File.realpath(dir)
      Dir.mkdir(File.join(root, "lib"))
      file = File.join(root, "lib/sample.rb")
      File.write(file, "def choose(x)\n  [(x == 'a' ? 1 : 0), (x == 'b' ? 1 : 0)]\nend\n")
      paths = %w[a bb ccc].map { |calls| collect(root, file, calls) }
      control = described_class.parse_file(collect(root, file, "abbccc")).fetch(file).fetch("branches")
      expect(control.values.flat_map(&:values).sort).to eq([1, 2, 4, 5])
      expect(described_class.merge_files(paths.take(1))).to eq(described_class.parse_file(paths.first))
      paths.permutation do |order|
        expect(expect_success { described_class.merge_files(order) }.fetch(file).fetch("branches")).to eq(control)
        first, second, third = order.map { |path| described_class.parse_file(path) }
        [:merge_two_ruby, :merge_two].each do |method|
          merge = described_class.method(method)
          result = merge.call(first, merge.call(second, third))
          expect(result.fetch(file).fetch("branches")).to eq(control)
        end
      end
    end
  end

  it "serializes tuple keys and keeps the original line and arm collections independent" do
    arms = {[:then, 1] => 3}
    input = {"a.rb" => {lines: [1, nil], branches: {[:if, 0] => arms}}}
    output = described_class.to_simplecov_json(input).fetch("coverage").fetch("a.rb")
    expect(output).to eq("lines" => [1, nil], "branches" => {"[:if, 0]" => {"[:then, 1]" => 3}})
    output.fetch("lines").clear
    output.fetch("branches").fetch("[:if, 0]").clear
    expect(input["a.rb"][:lines]).to eq([1, nil])
    expect(arms.values).to eq([3])
  end

  def blob(branches)
    {"file" => {"lines" => [1], "branches" => branches}}
  end

  [:merge_two_ruby, :merge_two].each do |method|
    it "#{method} rejects malformed decisions and non-integer counts instead of concatenating them" do
      [{"x" => []}, {"x" => {"yes" => "2"}}, {"x" => {"yes" => -1}}].each do |invalid|
        expect { described_class.public_send(method, blob(invalid), blob(invalid)) }.to raise_error(TypeError)
      end
    end

    it "#{method} adds exact arm counts and preserves disjoint decisions without modifying inputs" do
      left = blob({"first" => {"yes" => 10**80, "no" => 0}, "second" => {"yes" => 5}})
      right = blob({"first" => {"yes" => 2, "other" => 3}, "third" => {"no" => 4}})
      original = JSON.generate([left, right])
      expected = {"first" => {"yes" => 10**80 + 2, "no" => 0, "other" => 3},
                  "second" => {"yes" => 5}, "third" => {"no" => 4}}
      [left, right].permutation do |a, b|
        expect(expect_success { described_class.public_send(method, a, b) }.dig("file", "branches")).to eq(expected)
      end
      expect(JSON.generate([left, right])).to eq(original)
    end

    it "#{method} refuses an ambiguous mixture of branch records and decision maps" do
      records = [{"type" => "then", "start_line" => 1, "end_line" => 1, "coverage" => 1}]
      expect { described_class.public_send(method, blob(records), blob({"x" => {"yes" => 1}})) }
        .to raise_error(TypeError)
    end
  end
end
