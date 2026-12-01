#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "tmpdir"
require_relative "../lib/engine_smoke_coverage"
require_relative "../lib/engine_smoke_timeouts"

class PolyrunEngineSmoke
  include EngineSmokeCoverage
  include EngineSmokeTimeouts

  PATHS = %w[spec/a_spec.rb spec/b_spec.rb spec/c_spec.rb spec/d_spec.rb].freeze
  ROW_MARKER = "POLYRUN_SMOKE_ROW="
  WORKER = <<~RUBY
    require "json"
    keys = %w[POLYRUN_SHARD_INDEX POLYRUN_SHARD_TOTAL POLYRUN_SHARD_MATRIX_INDEX POLYRUN_SHARD_MATRIX_TOTAL]
    puts "#{ROW_MARKER}" + JSON.generate([RUBY_ENGINE, *keys.map { |key| ENV[key] }, *ARGV])
  RUBY

  def initialize(directory, artifacts)
    @directory = directory
    @artifacts = artifacts
    @ruby = File.expand_path(ENV.fetch("POLYRUN_ENGINE_RUBY", Gem.ruby))
    gem_home = File.join(directory, "gems")
    @environment = ENV.keys.grep(/\A(?:BUNDLE|BUNDLER|POLYRUN)_/).to_h { |key| [key, nil] }.merge(
      "GEM_HOME" => gem_home, "GEM_PATH" => gem_home, "RUBYOPT" => nil, "RUBYLIB" => nil,
      "PATH" => [File.dirname(@ruby), File.join(gem_home, "bin"), ENV.fetch("PATH")].join(File::PATH_SEPARATOR),
      "POLYRUN_ORCHESTRATION_STDERR" => "1"
    )
    @bin = File.join(gem_home, "bin", "polyrun")
  end

  def run
    @engine = run_ruby("-e", "puts RUBY_ENGINE").strip
    install = ["-S", "gem", "install", "--local", "--no-document"]
    if @engine == "jruby"
      run_ruby(*install, "-v", version, "polyrun", directory: @artifacts)
    else
      run_ruby(*install, File.join(@artifacts, "polyrun-#{version}.gem"))
    end
    verify_install
    verify_shards
    verify_prepare_directory
    verify_timeouts
    verify_coverage_reports
    verify_collection
    verify_reports
    verify_bundle
    puts "Installed Polyrun smoke passed on #{run_ruby("-v").strip}."
  end

  private

  def version
    archives = Dir[File.join(@artifacts, "polyrun-*.gem")].map { |file| File.basename(file) }
    versions = archives.filter_map { |name| name[/\Apolyrun-(\d+(?:\.\w+)+)(?:-java)?\.gem\z/, 1] }.uniq
    abort "Expected one Polyrun version in #{@artifacts}" unless versions.size == 1

    versions.first
  end

  def run_ruby(*arguments, directory: @directory, env: {}, status: 0, diagnostic: nil)
    stdout, stderr, result = Open3.capture3(@environment.merge(env), @ruby, *arguments, chdir: directory)
    abort "#{arguments.join(" ")} exited #{result.exitstatus || result.termsig}\n#{stderr}#{stdout}" unless result.exitstatus == status
    abort "Missing diagnostic #{diagnostic.inspect}\n#{stderr}#{stdout}" if diagnostic && !stderr.include?(diagnostic) && !stdout.include?(diagnostic)

    stdout
  end

  def polyrun(*arguments, **options)
    run_ruby(@bin, *arguments, **options)
  end

  def write(path, content)
    destination = File.join(@directory, path)
    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, content)
  end

  def verify_install
    script = <<~RUBY
      require "json"
      merge = Polyrun::Coverage::Merge
      branch = {"type" => "then", "start_line" => 1, "end_line" => 1, "coverage" => 1}
      left = {"a.rb" => {"lines" => [nil, 2, "ignored", 10**80], "branches" => [branch]}}
      right = {"a.rb" => {"lines" => [0, nil, 1, 10**80], "branches" => [branch.merge("coverage" => 2)]}}
      merged = merge.merge_two(left, right)
      abort "Coverage backends differ" unless merged == merge.merge_two_ruby(left, right)
      abort "Wrong merged branch count" unless merged.dig("a.rb", "branches", 0, "coverage") == 3
      puts JSON.generate([RUBY_ENGINE, Gem.loaded_specs.fetch("polyrun").platform.to_s, merge.native_acceleration?])
    RUBY
    engine, platform, native = JSON.parse(run_ruby("-rpolyrun", "-e", script))
    expected = (@engine == "jruby") ? ["java", false] : ["ruby", true]
    abort "Wrong engine or merge backend: #{[engine, platform, native].inspect}" unless [engine, platform, native] == [@engine, *expected]
    abort "Unexpected CLI version" unless polyrun("version").include?(version)

    puts "Selected platform #{platform}, native merge #{native}."
  end

  def verify_shards
    PATHS.each { |path| write(path, "") }
    write("paths.txt", PATHS.join("\n") + "\n")
    write("worker.rb", WORKER)
    settings = ["--paths-file", "paths.txt"]
    plan = JSON.parse(polyrun("plan", *settings, "--shard", "1", "--total", "2"))
    abort "Unexpected assignment: #{plan.inspect}" unless plan.fetch("paths") == PATHS.values_at(1, 3)

    command = ["--", @ruby, "worker.rb", "literal arg; $value"]
    verify_local_workers(settings, command)
    verify_matrix_workers(settings, command)
    polyrun("run-shards", *settings, "--workers", "2", "--", "/bin/sh", "-c", "exit 7", "worker", status: 1, diagnostic: "exit 7")
  end

  def verify_local_workers(settings, command)
    log_env = {"POLYRUN_WORKER_OUTPUT_ROUTING" => "1", "POLYRUN_WORKER_OUTPUT_PREFIX" => "0"}
    polyrun("run-shards", *settings, "--workers", "2", *command, env: log_env)
    rows = (0..1).flat_map do |index|
      worker_rows(File.read(File.join(@directory, "tmp/polyrun/workers/shard-#{index}.log")))
    end
    expected = [
      [@engine, "0", "2", nil, nil, command.last, *PATHS.values_at(0, 2)],
      [@engine, "1", "2", nil, nil, command.last, *PATHS.values_at(1, 3)]
    ]
    abort "Unexpected local worker output: #{rows.inspect}" unless rows == expected
  end

  def verify_prepare_directory
    write("prepare.yml", <<~YAML)
      prepare:
        recipe: shell
        rails_root: ./missing-directory
        command: touch wrongly-prepared
    YAML
    polyrun("-c", "prepare.yml", "prepare", status: 1)
    abort "Preparation ran outside the configured directory" if File.exist?(File.join(@directory, "wrongly-prepared"))
  end

  def verify_matrix_workers(settings, command)
    matrix_env = {"POLYRUN_SHARD_INDEX" => "1", "POLYRUN_SHARD_TOTAL" => "2"}
    output = polyrun("ci-shard-run", *settings, "--shard-processes", "2", *command, env: matrix_env)
    rows = worker_rows(output).sort_by { |row| row[1] }
    expected = [
      [@engine, "0", "2", "1", "2", command.last, PATHS[1]],
      [@engine, "1", "2", "1", "2", command.last, PATHS[3]]
    ]
    abort "Unexpected CI worker output: #{rows.inspect}" unless rows == expected
  end

  def worker_rows(output)
    output.lines.filter_map do |line|
      JSON.parse(line.split(ROW_MARKER, 2).last) if line.include?(ROW_MARKER)
    end
  end

  def verify_reports
    write("rspec.json", '{"examples":[{"status":"failed","file_path":"spec/a_spec.rb","full_description":"fails"}]}')
    polyrun("report-junit", "-i", "rspec.json", "-o", "junit.xml")
    abort "Unexpected JUnit result" unless File.read(File.join(@directory, "junit.xml")).include?('failures="1"')

    polyrun("merge-failures", "-i", "rspec.json", "-o", "failures.jsonl")
    failure = JSON.parse(File.read(File.join(@directory, "failures.jsonl")))
    abort "Unexpected failure report" unless failure["full_description"] == "fails"

    write("timing.json", '{"spec/a_spec.rb":1.5}')
    polyrun("merge-timing", "-i", "timing.json", "-o", "merged-timing.json")
    timing = JSON.parse(File.read(File.join(@directory, "merged-timing.json")))
    seconds = timing.dig("spec/a_spec.rb", "last_seconds")
    abort "Unexpected timing report" unless seconds.is_a?(Numeric) && (seconds - 1.5).abs < 0.0001
  end

  def verify_bundle
    write("Gemfile", "source 'https://rubygems.org'\ngem 'polyrun', #{version.inspect}\n")
    FileUtils.mkdir_p(File.join(@directory, "vendor/cache"))
    FileUtils.cp(Dir[File.join(@artifacts, "polyrun-*.gem")], File.join(@directory, "vendor/cache"))
    gem_home = File.join(@directory, "bundled-gems")
    bundle_env = {"GEM_HOME" => gem_home, "GEM_PATH" => gem_home}
    run_ruby("-S", "bundle", "install", "--local", env: bundle_env)
    expected = (@engine == "jruby") ? "java" : "ruby"
    script = 'abort "Bundler selected the wrong package" unless Gem.loaded_specs.fetch("polyrun").platform.to_s == ARGV.first'
    run_ruby("-S", "bundle", "exec", @ruby, "-rpolyrun", "-e", script, expected, env: bundle_env)
  end
end

artifacts = ARGV.shift or abort "Usage: ruby usr/scripts/smoke_polyrun_engine.rb ARTIFACT_DIRECTORY"
abort "Unexpected smoke arguments" unless ARGV.empty?
Dir.mktmpdir("polyrun-engine-") do |directory|
  PolyrunEngineSmoke.new(directory, File.expand_path(artifacts)).run
end
