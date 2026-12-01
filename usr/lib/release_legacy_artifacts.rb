# frozen_string_literal: true

require "digest"
require "fileutils"
require "rubygems/package"

module ReleaseLegacyArtifacts
  module_function

  def build(directory, version, gemspec_path: "legacy/polyrun-legacy.gemspec")
    FileUtils.mkdir_p(directory)
    absolute_directory = File.expand_path(directory)
    path = File.join(absolute_directory, "polyrun-legacy-#{version}.gem")
    absolute_gemspec = File.expand_path(gemspec_path)
    # Gemspec file lists are relative to the Legacy package root.
    Dir.chdir(File.dirname(absolute_gemspec)) do # rubocop:disable ThreadSafety/DirChdir -- package paths resolve from legacy/
      specification = Gem::Specification.load(absolute_gemspec)
      abort "Could not load #{gemspec_path}" unless specification

      Gem::Package.build(specification, false, false, path)
    end
    {platform: "ruby", path: path, sha: Digest::SHA256.file(path).hexdigest}
  end

  def read(directory, version)
    path = File.join(File.expand_path(directory), "polyrun-legacy-#{version}.gem")
    specification = Gem::Package.new(path).spec
    unless specification.name == "polyrun-legacy" && specification.version.to_s == version
      abort "Unexpected gem identity in #{path}"
    end

    {platform: "ruby", path: path, sha: Digest::SHA256.file(path).hexdigest}
  rescue Gem::Package::FormatError, Errno::ENOENT => error
    abort error.message
  end
end
