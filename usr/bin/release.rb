#!/usr/bin/env ruby

require "fileutils"
require "optparse"
require "shellwords"
require_relative "../../lib/polyrun/version"
require_relative "../lib/release_artifacts"
require_relative "../lib/release_metrics"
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
output_directory = "tmp/release"
build_only = false
record_metrics = false
artifact_directory = nil
OptionParser.new do |options|
  options.on("--build-only", "Build the release gems locally") { build_only = true }
  options.on("--record-metrics", "Save version metrics with --build-only") { record_metrics = true }
  options.on("--output DIR", "Directory for built gems") { |value| output_directory = File.expand_path(value) }
  options.on("--artifacts DIR", "Publish previously built gems") { |value| artifact_directory = File.expand_path(value) }
end.parse!
abort "Unexpected release arguments: #{ARGV.join(" ")}" unless ARGV.empty?
abort "Choose --build-only or --artifacts" if build_only && artifact_directory
abort "--record-metrics requires --build-only" if record_metrics && !build_only

version = Polyrun::VERSION
gem_name = "polyrun"

# rubocop:disable ThreadSafety/DirChdir -- release script must run from repo root regardless of caller cwd
Dir.chdir(root_dir) do
  if build_only
    artifacts = ReleaseMetrics.run(gem_name, version, record: record_metrics) do
      ReleaseArtifacts.build(output_directory, version)
    end
    artifacts.each do |artifact|
      puts "#{artifact[:sha]}  #{artifact[:path]}"
    end
    exit 0
  end

  FileUtils.mkdir_p("tmp")

  execute_command("bundle")
  execute_command("make native-extension")
  execute_command("bundle exec appraisal generate")
  execute_command("bundle exec appraisal install")
  execute_command("bundle exec rubocop -a 2>&1 | tee tmp/rubocop.log")
  execute_command("bundle exec rbs -I sig validate")
  execute_command(
    "POLYRUN_COVERAGE=1 POLYRUN_WORKER_OUTPUT_ROUTING=1 POLYRUN_WORKER_OUTPUT_PREFIX=0 " \
    "bundle exec appraisal ruby40 -- bundle exec polyrun parallel-rspec --workers 5 --merge-failures " \
    "2>&1 | tee tmp/polyrun-rspec.log"
  )

  puts "Tests passed. Checking git status..."

  git_status = `git status --porcelain --untracked-files=all 2>/dev/null`.strip
  unless git_status.empty?
    puts "\033[1;31mgit working directory not clean, please commit your changes first \033[0m"
    puts "\033[1;33mNote: rubocop -a may have modified files. Review and commit changes before releasing.\033[0m"
    exit 1
  end

  ReleaseVersionCheck.require_changelog_version!(version: version)
  changelog_notes = ReleaseVersionCheck.require_changelog_notes!(version: version)
  ReleaseVersionCheck.warn_if_already_released(version: version, package_name: gem_name, registry: :rubygems)

  artifacts = ReleaseMetrics.run(gem_name, version, publish: true, reused: !artifact_directory.nil?) do
    artifact_directory ? ReleaseArtifacts.read(artifact_directory, version) : ReleaseArtifacts.build(output_directory, version)
  end

  puts "Ready to release #{gem_name} #{version}"
  artifacts.each { |artifact| puts "#{artifact[:sha]}  #{artifact[:path]}" }
  print "Continue? [Y/n] "
  answer = $stdin.gets&.chomp
  if answer.nil? || (answer != "" && !answer.casecmp?("y"))
    puts "Exiting"
    exit 1
  end

  FileUtils.mkdir_p("tmp")
  notes_path = "tmp/github-release-notes.md"
  File.write(notes_path, changelog_notes)

  published = ReleaseVersionCheck.rubygems_platform_digests(version, gem_name)
  ReleaseArtifacts.pending_uploads(artifacts, published).each do |artifact|
    execute_command(Shellwords.join(["gem", "push", artifact.fetch(:path)]))
  end
  # MFA and registry indexing can lag the versions API right after a successful push.
  confirmed = ReleaseArtifacts.wait_for_confirmation!(artifacts, lambda {
    ReleaseVersionCheck.rubygems_platform_digests(version, gem_name)
  })
  unless confirmed
    abort "RubyGems has not confirmed both packages. Retry with --artifacts #{artifact_directory || output_directory}"
  end
  execute_command("git tag #{version}")
  execute_command("git push origin HEAD \"refs/tags/#{version}\"")
  execute_command("gh release create #{version} --title #{version} --notes-file #{notes_path}")
end
# rubocop:enable ThreadSafety/DirChdir
