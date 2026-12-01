#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "open3"
require "tmpdir"

compiler = ENV["POLYRUN_SPINEL"]
if compiler.to_s.empty?
  puts "Skipping Spinel smoke. Set POLYRUN_SPINEL to the Spinel executable."
  exit 0
end
check_cli = ARGV == ["--cli"]
abort "Usage: ruby usr/scripts/smoke_polyrun_spinel.rb [--cli]" unless ARGV.empty? || check_cli

def run(*arguments, **options)
  stdout, stderr, status = Open3.capture3(*arguments, **options)
  abort "#{arguments.first} exited #{status.exitstatus || status.termsig}\n#{stderr}#{stdout}" unless status.success?

  stdout
end

root = File.expand_path("../..", __dir__)
version = run(compiler, "--version").strip
Dir.mktmpdir("polyrun-spinel-") do |directory|
  binary = File.join(directory, "polyrun")
  if check_cli
    run(compiler, "--strict-require", "-I", File.join(root, "lib"), File.join(root, "bin/polyrun"), "-o", binary)
    puts run(binary, "version")
    next
  end

  source = File.join(directory, "worker.rb")
  File.write(source, <<~RUBY)
    require "polyrun/legacy/partition"
    paths = Polyrun::Legacy::Partition.round_robin(ARGV, 1)[0]
    puts "SPINEL_SMOKE=" + ENV.fetch("POLYRUN_SHARD_INDEX") + ":" + paths.join(",")
  RUBY
  run(compiler, "--strict-require", "-I", File.join(root, "legacy/lib"), source, "-o", binary)

  paths = %w[spec/a_spec.rb spec/b_spec.rb spec/c_spec.rb spec/d_spec.rb]
  FileUtils.mkdir_p(File.join(directory, "spec"))
  paths.each { |path| File.write(File.join(directory, path), "") }
  File.write(File.join(directory, "paths.txt"), paths.reverse.join("\n") + "\n")
  output = run(Gem.ruby, File.join(root, "bin/polyrun"), "run-shards", "--paths-file", "paths.txt", "--workers", "2",
    "--", binary, chdir: directory)
  actual = output.lines.grep(/\ASPINEL_SMOKE=/).map(&:strip).sort
  expected = ["SPINEL_SMOKE=0:#{paths.values_at(0, 2).join(",")}", "SPINEL_SMOKE=1:#{paths.values_at(1, 3).join(",")}"]
  abort "Unexpected Spinel worker output: #{output}" unless actual == expected

  puts "Spinel worker smoke passed on #{version}."
end
