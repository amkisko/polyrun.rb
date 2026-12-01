# frozen_string_literal: true

require "digest"
require "fileutils"
require "rubygems/package"

module ReleaseArtifacts
  PLATFORMS = {"ruby" => "", "java" => "-java"}.freeze

  module_function

  def build(directory, version)
    FileUtils.mkdir_p(directory)
    source = Gem::Specification.load("polyrun.gemspec")
    abort "Could not load polyrun.gemspec" unless source

    java = source.dup
    java.platform = "java"
    java.extensions = []
    java.files = source.files.reject { |file| file.start_with?("ext/") }
    destinations = paths(directory, version)
    Gem::Package.build(source, false, false, destinations.fetch("ruby"))
    Gem::Package.build(java, false, false, destinations.fetch("java"))
    read(directory, version)
  end

  def paths(directory, version)
    PLATFORMS.transform_values { |suffix| File.join(directory, "polyrun-#{version}#{suffix}.gem") }
  end

  def read(directory, version)
    paths(directory, version).map do |platform, path|
      spec = Gem::Package.new(path).spec
      unless spec.name == "polyrun" && spec.version.to_s == version && spec.platform.to_s == platform
        abort "Unexpected gem identity in #{path}"
      end
      abort "Java gem declares extensions: #{path}" if platform == "java" && !spec.extensions.empty?

      {platform: platform, path: path, sha: Digest::SHA256.file(path).hexdigest}
    end
  rescue Gem::Package::FormatError, Errno::ENOENT => error
    abort error.message
  end

  def pending_uploads(artifacts, published_digests)
    artifacts.reject do |artifact|
      platform = artifact.fetch(:platform)
      next false unless published_digests.key?(platform)

      if published_digests.fetch(platform) != artifact.fetch(:sha)
        abort "RubyGems already has different bytes for platform #{platform}"
      end
      true
    end
  end

  def wait_for_confirmation!(artifacts, digests_proc, attempts: nil, interval: nil)
    attempts = Integer(ENV.fetch("POLYRUN_RELEASE_CONFIRM_ATTEMPTS", "12")) if attempts.nil?
    interval = Float(ENV.fetch("POLYRUN_RELEASE_CONFIRM_INTERVAL", "2")) if interval.nil?
    attempts.times do |index|
      return true if pending_uploads(artifacts, digests_proc.call).empty?

      sleep(interval) if index < attempts - 1
    end
    false
  end
end
