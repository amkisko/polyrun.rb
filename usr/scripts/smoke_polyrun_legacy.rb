require "json"
require "open3"
require "tmpdir"

interpreter = ENV["POLYRUN_LEGACY_RUBY"]
if interpreter.to_s.empty?
  puts "Skipping legacy smoke. Set POLYRUN_LEGACY_RUBY to a Ruby executable."
  exit 0
end

def run(*arguments)
  stdout, stderr, status = if defined?(Bundler)
    Bundler.with_unbundled_env { Open3.capture3(*arguments) }
  else
    Open3.capture3(*arguments)
  end
  abort "#{arguments[1..].join(" ")} failed (#{status.exitstatus})\n#{stderr}#{stdout}" unless status.success?

  stdout
rescue Errno::ENOENT => error
  abort error.message
end

legacy = File.expand_path("../../legacy", __dir__)
bin = File.join(legacy, "bin", "polyrun")
fixtures = File.join(legacy, "examples")
worker = File.join(fixtures, "worker.rb")
paths = Dir.glob(File.join(fixtures, "paths", "*.txt")).sort

version = run(interpreter, "-v").strip
output = run(interpreter, bin, "run-shards", "--workers", "2", "--", interpreter, worker, "--", *paths.reverse)
rows = output.lines.map { |line| line.chomp.split("\t") }.sort
expected_rows = [["0", "2", "1", "1", paths.fetch(0), paths.fetch(2)], ["1", "2", "2", "1", paths.fetch(1)]]
abort "Unexpected shard output: #{rows.inspect}" unless rows == expected_rows

Dir.mktmpdir("polyrun-legacy-smoke") do |directory|
  path_list = File.join(directory, "paths.txt")
  run(interpreter, bin, "build-paths", "--paths-file", path_list, "--glob", File.join(fixtures, "paths", "*.txt"))
  config = File.join(directory, "polyrun.yml")
  File.write(config, "partition:\n  paths_file: #{JSON.generate(path_list)}\n")
  plan = JSON.parse(run(interpreter, bin, "-c", config, "plan", "--shard", "1", "--total", "2"))
  abort "Unexpected shard manifest: #{plan.inspect}" unless plan.fetch("paths") == [paths.fetch(1)]
  matrix = run(interpreter, bin, "-c", config, "ci-shard-run", "--shard", "1", "--total", "2", "--", interpreter, worker)
  abort "Unexpected matrix worker output: #{matrix.inspect}" unless matrix.chomp.split("\t") == ["1", "2", "2", "1", paths.fetch(1)]

  report = File.join(directory, "merged.json")
  summary = run(interpreter, bin, "merge-coverage", "-i", File.join(fixtures, "fragment-*.json"), "-o", report)
  expected = {"coverage" => {"demo.rb" => {"lines" => [nil, 2, 2, 0]}}}
  abort "Unexpected coverage report" unless JSON.parse(File.read(report)) == expected
  abort "Unexpected coverage summary: #{summary}" unless summary.include?("2/3 lines (66.67%)")

  exports = JSON.parse(run(interpreter, bin, "report-coverage", "-i", report, "-o", directory, "--format", "lcov,cobertura"))
  abort "Missing LCOV records" unless File.read(exports.fetch("lcov")).include?("DA:2,2")
  abort "Missing Cobertura XML" unless File.read(exports.fetch("cobertura")).include?('lines-covered="2"')

  timing = File.join(directory, "timing.json")
  File.write(timing, '{"demo.rb":1.5}')
  slow_files = run(interpreter, bin, "report-timing", "-i", timing)
  abort "Unexpected timing summary" unless slow_files.include?("demo.rb  1.5000")
end

puts "Legacy smoke passed on #{version}."
