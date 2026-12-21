# frozen_string_literal: true

require "fileutils"
require "json"
require "tempfile"

class ReleaseReport
  FIELDS = %w[bytes payload_bytes files binary_files lines words unique_words].freeze

  def initialize(history, report)
    @report = report
    @name = report.fetch("name")
    @version = report.fetch("version")
    @directory = File.join(history, @name)
    @limits = JSON.parse(File.read(File.join(history, "limits.json"))).fetch(@name)
    @ceiling = limit("max_bytes")
    @growth = limit("max_growth_percent")
  end

  def review(record:, publish:)
    baseline = previous_version
    previous = baseline ? load_version(baseline) : {}
    puts "Release metrics: #{@name} #{@version} vs #{baseline || "no earlier version"}"
    puts "Archive limits: #{@ceiling} bytes, +#{@growth}% per platform"
    puts @report["build"] ? "Build: #{@report["build"]["wall_seconds"]} wall seconds" : "Reused archives"
    problems = @report.fetch("platforms").flat_map do |platform, counts|
      prior = previous.fetch(platform) if baseline
      show(platform, counts, prior)
      violations(platform, counts.fetch("bytes"), prior)
    end
    abort problems.join("\n") unless problems.empty?
    save if record
    verify_record if publish
  end

  def save
    FileUtils.mkdir_p(@directory)
    path = File.join(@directory, "#{@version}.json")
    Tempfile.create("report", @directory) do |file|
      file.write(JSON.pretty_generate(@report) + "\n")
      file.close
      File.link(file.path, path)
    end
    puts "Recorded #{path}"
  rescue Errno::EEXIST
    verify_record
    puts "Already recorded #{path}"
  end

  private

  def limit(key)
    value = @limits.fetch(key)
    abort "Invalid release limit #{key}" unless value.is_a?(Integer) && value >= 0

    value
  end

  def previous_version
    versions = Dir.glob("*.json", base: @directory).map { |file| Gem::Version.new(File.basename(file, ".json")) }
    versions.select { |version| version < Gem::Version.new(@version) }.max&.to_s
  end

  def load_version(version)
    entry = JSON.parse(File.read(File.join(@directory, "#{version}.json")))
    unless entry.values_at("schema", "name", "version") == [1, @name, version]
      abort "Incompatible release metrics for #{@name} #{version}"
    end
    platforms = entry.fetch("platforms")
    @report.fetch("platforms").each_key do |platform|
      counts = platforms[platform]
      unless counts.is_a?(Hash) && FIELDS.all? { |key| counts[key].is_a?(Integer) && counts[key] >= 0 } &&
          counts["bytes"].positive? && counts["frequencies"].is_a?(Hash)
        abort "Invalid release metrics for #{@name} #{version} (#{platform})"
      end
    end
    platforms
  end

  def verify_record
    return if load_version(@version) == @report.fetch("platforms")

    abort "Metrics differ from #{@name} #{@version}. Check the saved archives and version record."
  rescue Errno::ENOENT
    abort "Missing metrics for #{@name} #{@version}. Prepare with --build-only --record-metrics first."
  end

  def show(platform, counts, prior)
    puts "  #{platform}"
    FIELDS.each do |key|
      value = counts.fetch(key)
      change = prior ? difference(value, prior.fetch(key)) : ""
      puts "    #{key}: #{value}#{change}"
    end
    puts "    Word frequencies"
    terms = counts.fetch("frequencies").map do |word, count|
      before = prior&.fetch("frequencies")&.[](word)
      change = format("(%+d)", count - before) if before
      "#{word}=#{count}#{change}"
    end
    terms.each_slice(3) { |row| puts "      #{row.join("  ")}" }
  end

  def difference(value, before)
    delta = value - before
    percent = before.zero? ? "n/a" : format("%+.2f%%", 100.0 * delta / before)
    format(" (%+d, %s)", delta, percent)
  end

  def violations(platform, bytes, prior)
    errors = []
    errors << "#{platform}: #{bytes} bytes exceeds #{@ceiling} bytes" if bytes > @ceiling
    if prior && bytes * 100 > prior.fetch("bytes") * (100 + @growth)
      errors << "#{platform}: archive growth exceeds #{@growth}%"
    end
    errors
  end
end
