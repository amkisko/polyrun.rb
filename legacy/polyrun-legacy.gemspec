directory = File.expand_path(File.dirname(__FILE__)) # rubocop:disable Style/Dir
require File.join(directory, "lib/polyrun/legacy/version")

Gem::Specification.new do |spec|
  spec.name = "polyrun-legacy"
  spec.version = Polyrun::Legacy::VERSION
  spec.authors = ["Andrei Makarov"]
  spec.summary = "Experimental test sharding and reporting for older MRI Ruby"
  spec.homepage = "https://github.com/amkisko/polyrun.rb"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 1.8.7"
  spec.files = %w[bin/polyrun README.md CHANGELOG.md LICENSE] +
    Dir["#{directory}/lib/**/*.rb"].map { |file| file.slice(directory.length + 1, file.length) }
  spec.bindir = "bin"
  spec.executables = ["polyrun"]
  spec.require_paths = ["lib"]
  if spec.respond_to?(:metadata=)
    spec.metadata = {
      "allowed_push_host" => "https://rubygems.org",
      "documentation_uri" => "#{spec.homepage}/tree/main/legacy",
      "bug_tracker_uri" => "#{spec.homepage}/issues",
      "rubygems_mfa_required" => "true"
    }
  end
end
