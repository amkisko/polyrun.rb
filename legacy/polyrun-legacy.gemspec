directory = File.expand_path(File.dirname(__FILE__)) # rubocop:disable Style/Dir
require File.join(directory, "lib/polyrun/legacy/version")

Gem::Specification.new do |spec|
  spec.name = "polyrun-legacy"
  spec.version = Polyrun::Legacy::VERSION
  spec.authors = ["Andrei Makarov"]
  spec.email = ["contact@kiskolabs.com"]
  spec.summary = "Experimental test sharding and reporting for older MRI Ruby"
  spec.description = "Polyrun Legacy provides local and CI test sharding, suite configuration, preparation, and coverage, timing, and failure reports on MRI Ruby 1.8.7 and newer on POSIX. Support is experimental."
  spec.homepage = "https://github.com/amkisko/polyrun.rb"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 1.8.7"

  packaged = %w[
    bin/polyrun
    README.md
    CHANGELOG.md
    LICENSE
    CONTRIBUTING.md
    CODE_OF_CONDUCT.md
    SECURITY.md
    polyrun-legacy.gemspec
  ]
  library = Dir["#{directory}/lib/**/*.rb"].map { |file| file.slice(directory.length + 1, file.length) }
  spec.files = (packaged + library).uniq
  spec.bindir = "bin"
  spec.executables = ["polyrun"]
  spec.require_paths = ["lib"]
  if spec.respond_to?(:extra_rdoc_files=)
    spec.extra_rdoc_files = %w[README.md CHANGELOG.md LICENSE CONTRIBUTING.md CODE_OF_CONDUCT.md SECURITY.md]
  end
  if spec.respond_to?(:metadata=)
    spec.metadata = {
      "homepage_uri" => spec.homepage,
      "source_code_uri" => "#{spec.homepage}/tree/main/legacy",
      "changelog_uri" => "#{spec.homepage}/blob/main/legacy/CHANGELOG.md",
      "bug_tracker_uri" => "#{spec.homepage}/issues",
      "documentation_uri" => "#{spec.homepage}/tree/main/legacy#readme",
      "allowed_push_host" => "https://rubygems.org",
      "rubygems_mfa_required" => "true"
    }
  end
end
