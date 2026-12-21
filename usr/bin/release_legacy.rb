#!/usr/bin/env ruby

require "fileutils"
require "optparse"
require "shellwords"
require_relative "../../legacy/lib/polyrun/legacy/version"
require_relative "../lib/release_artifacts"
require_relative "../lib/release_metrics"
require_relative "../lib/release_legacy_artifacts"
require_relative "../lib/release_version_check"

def execute_command(command)
  green = "\033[0;32m"
  red = "\033[1;31m"
  nc = "\033[0m"

  puts "#{green}#{command}#{nc}"
  shell_command = command.include?("|") ? "set -o pipefail; #{command}" : command
  unless system("bash", "-c", shell_command)
    puts "#{red}Command failed: #{command}#{nc}"
    exit 1
  end
end

root_dir = File.expand_path("../..", __dir__)
output_directory = "tmp/release-legacy"
build_only = false
record_metrics = false
artifact_directory = nil
OptionParser.new do |options|
  options.on("--build-only", "Build the legacy gem locally") { build_only = true }
  options.on("--record-metrics", "Save version metrics with --build-only") { record_metrics = true }
  options.on("--output DIR", "Directory for the built gem") { |value| output_directory = File.expand_path(value) }
  options.on("--artifacts DIR", "Publish a previously built gem") { |value| artifact_directory = File.expand_path(value) }
end.parse!
abort "Unexpected release arguments: #{ARGV.join(" ")}" unless ARGV.empty?
abort "Choose --build-only or --artifacts" if build_only && artifact_directory
abort "--record-metrics requires --build-only" if record_metrics && !build_only

version = Polyrun::Legacy::VERSION
gem_name = "polyrun-legacy"
release_tag = "polyrun-legacy-#{version}"

# rubocop:disable ThreadSafety/DirChdir -- release script must run from repo root regardless of caller cwd
Dir.chdir(root_dir) do
  if build_only
    artifact = ReleaseMetrics.run(gem_name, version, record: record_metrics) do
      [ReleaseLegacyArtifacts.build(output_directory, version)]
    end.first
    puts "#{artifact[:sha]}  #{artifact[:path]}"
    exit 0
  end

  FileUtils.mkdir_p("tmp")
  execute_command("bundle exec rspec --options /dev/null legacy/spec")
  execute_command("ruby usr/scripts/smoke_polyrun_legacy.rb")

  puts "Checks passed. Checking git status..."
  git_status = `git status --porcelain --untracked-files=all 2>/dev/null`.strip
  unless git_status.empty?
    puts "\033[1;31mgit working directory not clean, please commit your changes first \033[0m"
    exit 1
  end

  ReleaseVersionCheck.require_changelog_version!(version: version, path: "legacy/CHANGELOG.md")
  changelog_notes = ReleaseVersionCheck.require_changelog_notes!(version: version, path: "legacy/CHANGELOG.md")
  ReleaseVersionCheck.warn_if_already_released(version: version, package_name: gem_name, registry: :rubygems)

  artifacts = ReleaseMetrics.run(gem_name, version, publish: true, reused: !artifact_directory.nil?) do
    [artifact_directory ? ReleaseLegacyArtifacts.read(artifact_directory, version) : ReleaseLegacyArtifacts.build(output_directory, version)]
  end
  artifact = artifacts.first

  puts "Ready to release #{gem_name} #{version}"
  puts "#{artifact[:sha]}  #{artifact[:path]}"
  print "Continue? [Y/n] "
  answer = $stdin.gets&.chomp
  if answer.nil? || (answer != "" && !answer.casecmp?("y"))
    puts "Exiting"
    exit 1
  end

  notes_path = "tmp/github-release-notes-legacy.md"
  File.write(notes_path, changelog_notes)

  published = ReleaseVersionCheck.rubygems_platform_digests(version, gem_name)
  ReleaseArtifacts.pending_uploads(artifacts, published).each do |pending|
    execute_command(Shellwords.join(["gem", "push", pending.fetch(:path)]))
  end
  confirmed = ReleaseArtifacts.wait_for_confirmation!(artifacts, lambda {
    ReleaseVersionCheck.rubygems_platform_digests(version, gem_name)
  })
  unless confirmed
    abort "RubyGems has not confirmed #{gem_name}. Retry with --artifacts #{artifact_directory || output_directory}"
  end
  execute_command("git tag #{release_tag}")
  execute_command("git push origin HEAD \"refs/tags/#{release_tag}\"")
  execute_command("gh release create #{release_tag} --title #{release_tag} --notes-file #{notes_path}")
end
# rubocop:enable ThreadSafety/DirChdir
