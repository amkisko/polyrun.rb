# frozen_string_literal: true

require "digest"
require "rubygems/package"
require "time"
require_relative "release_report"

module ReleaseMetrics
  module_function

  def run(name, version, history: "benchmarks/releases", record: false, publish: false, reused: false)
    started = Time.now.utc
    clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    artifacts = yield
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - clock
    build = unless reused
      {"kind" => "build_time", "started_at" => started.iso8601(6), "finished_at" => Time.now.utc.iso8601(6),
       "wall_seconds" => elapsed.round(6)}
    end
    report = snapshot(name, version, artifacts, build)
    ReleaseReport.new(history, report).review(record: record, publish: publish)
    artifacts
  end

  def snapshot(name, version, artifacts, build = nil)
    started = Time.now.utc
    platforms = artifacts.to_h do |artifact|
      counts = measure(artifact.fetch(:path))
      abort "Gem changed during measurement" unless artifact.fetch(:sha) == counts.fetch("sha256")

      [artifact.fetch(:platform), counts]
    end
    {"schema" => 1, "kind" => "gem_size", "name" => name, "version" => version, "context" => context(started),
     "build" => build, "platforms" => platforms}
  end

  def context(started)
    {
      "repository" => "amkisko/polyrun.rb", "workflow" => ENV.fetch("GITHUB_WORKFLOW", "local"),
      "job" => ENV.fetch("GITHUB_JOB", "release"), "step" => "measure gems",
      "run" => ENV.fetch("GITHUB_RUN_ID", started.iso8601(6)),
      "runner" => ENV.fetch("RUNNER_OS", RUBY_PLATFORM), "ruby" => RUBY_VERSION, "rubygems" => Gem::VERSION,
      "started_at" => started.iso8601(6), "finished_at" => Time.now.utc.iso8601(6)
    }
  end

  def measure(path)
    package = Gem::Package.new(path)
    package.verify
    counts = {"bytes" => File.size(path), "sha256" => Digest::SHA256.file(path).hexdigest,
              "payload_bytes" => 0, "files" => 0, "binary_files" => 0, "lines" => 0}
    words = Hash.new(0)
    File.open(path, "rb") do |file|
      Gem::Package::TarReader.new(file) do |archive|
        archive.seek("data.tar.gz") do |entry|
          package.open_tar_gz(entry) do |payload|
            payload.each { |item| count_file(item, counts, words) if item.file? }
          end
        end
      end
    end
    counts.merge("words" => words.values.sum, "unique_words" => words.size,
      "frequencies" => words.min_by(15) { |word, count| [-count, word] }.to_h)
  end

  def count_file(item, counts, words)
    counts["files"] += 1
    counts["payload_bytes"] += item.size
    return if item.size.zero?

    text = item.read.force_encoding(Encoding::UTF_8)
    if !text.valid_encoding? || text.include?("\0")
      counts["binary_files"] += 1
      return
    end

    counts["lines"] += text.count("\n")
    counts["lines"] += 1 unless text.empty? || text.end_with?("\n")
    text.downcase.scan(/[[:alpha:]]+/) { |word| words[word] += 1 }
  end
end
