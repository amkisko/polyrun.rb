# frozen_string_literal: true

module EngineSmokeCoverage
  private

  def verify_coverage_reports
    write("one.json", JSON.generate({"coverage" => {"demo.rb" => [nil, 0, 1]}}))
    write("two.json", JSON.generate({"RSpec" => {"coverage" => {"demo.rb" => {"lines" => [nil, 2, 1, 0]}}}}))
    polyrun("merge-coverage", "-i", "one.json", "-i", "two.json", "-o", "merged.json", "--format", "json,lcov,cobertura")
    result = JSON.parse(File.read(File.join(@directory, "merged.json")))
    abort "Unexpected merged coverage" unless result.dig("coverage", "demo.rb", "lines") == [nil, 2, 2, 0]
    abort "Unexpected LCOV report" unless File.read(File.join(@directory, "merged.lcov")).include?("DA:4,0")
    abort "Unexpected Cobertura report" unless File.read(File.join(@directory, "merged.xml")).include?('lines-covered="2" lines-valid="3"')
  end

  def verify_collection
    write("lib/demo.rb", <<~RUBY)
      def smoke_demo(value)
        if value
          :covered
        else
          :uncovered
        end
      end
    RUBY
    write("collect.rb", <<~RUBY)
      require "polyrun"
      require "polyrun/coverage/example_diff"
      Polyrun::Coverage::Collector.start!(root: Dir.pwd, output_path: "collected.json")
      path = File.expand_path("lib/demo.rb")
      load path
      before = Polyrun::Coverage::ExampleDiff.peek_blob
      smoke_demo(true)
      delta = Polyrun::Coverage::ExampleDiff.diff(before, Coverage.peek_result)
      abort "Wrong per-example line deltas" unless delta.fetch(:lines) == [[path, 2, 1], [path, 3, 1]]
    RUBY
    run_ruby("collect.rb")
    file_coverage = JSON.parse(File.read(File.join(@directory, "collected.json"))).fetch("coverage").values.fetch(0)
    abort "Missing executed or unexecuted lines" unless file_coverage.fetch("lines").values_at(2, 4) == [1, 0]
    verify_unavailable_branches
  end

  def verify_unavailable_branches
    return if run_ruby("-rcoverage", "-e", "puts Coverage.supported?(:branches)").strip == "true"

    write("quick.rb", 'describe("smoke") { it("runs") { assert true } }')
    polyrun("quick", "quick.rb", env: {"POLYRUN_COVERAGE" => "1", "POLYRUN_COVERAGE_BRANCHES" => "1"},
      status: 2, diagnostic: "does not support branch coverage")
    abort "An unsupported coverage run wrote a fragment" unless Dir[File.join(@directory, "coverage", "*.json")].empty?
  end
end
