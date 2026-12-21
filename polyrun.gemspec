require_relative "lib/polyrun/version"

Gem::Specification.new do |spec|
  spec.name = "polyrun"
  spec.version = Polyrun::VERSION
  spec.authors = ["Andrei Makarov"]
  spec.email = ["contact@kiskolabs.com"]
  spec.summary = "Parallel tests, coverage (SimpleCov-compatible) formatters, fixtures/snapshots, assets & DB provisioning—zero runtime deps"
  spec.description = "Polyrun runs parallel test shards, merges SimpleCov-compatible coverage, emits CI reports, and prepares fixtures, snapshots, assets, and databases. It ships with no runtime gem dependencies beyond the standard library and vendored or native code."
  spec.homepage = "https://github.com/amkisko/polyrun.rb"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.4"

  spec.files = (
    Dir["lib/**/*", "sig/**/*.rbs", "bin/polyrun", "README.md", "CHANGELOG.md", "docs/SETUP_PROFILE.md", "docs/QUALITY.md", "docs/QUALITY_CONFIGURATION.md", "LICENSE", "CONTRIBUTING.md", "CODE_OF_CONDUCT.md", "SECURITY.md", "polyrun.gemspec"] +
    %w[docs/CHECKING_PARALLEL_RUNS.md examples/partition_strategies/check_manifests.rb] +
    Dir["ext/**/extconf.rb", "ext/**/*.c", "ext/**/*.h"]
  ).uniq.reject { |f| File.directory?(f) }
  spec.bindir = "bin"
  spec.executables = ["polyrun"]
  spec.require_paths = ["lib"]
  spec.extensions = ["ext/polyrun_coverage_merge/extconf.rb"]
  spec.extra_rdoc_files = %w[README.md CHANGELOG.md LICENSE CONTRIBUTING.md CODE_OF_CONDUCT.md SECURITY.md]

  spec.metadata = {
    "homepage_uri" => spec.homepage,
    "source_code_uri" => "#{spec.homepage}/tree/main",
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "bug_tracker_uri" => "#{spec.homepage}/issues",
    "documentation_uri" => "#{spec.homepage}#readme",
    "allowed_push_host" => "https://rubygems.org",
    "rubygems_mfa_required" => "true"
  }

  # Normative: zero runtime dependencies (stdlib + vendored/native code only).
  # Ruby 3.5+: `benchmark` is no longer a default gem; keep scripts and `rake bench_merge` warning-free.
  spec.add_development_dependency "benchmark", ">= 0.3"
  spec.add_development_dependency "benchmark-ips", "~> 2"
  spec.add_development_dependency "memory_profiler", "~> 1"
  spec.add_development_dependency "stackprof", "~> 0.2"
  spec.add_development_dependency "rake", "~> 13.0"
  spec.add_development_dependency "rspec", "~> 3.12"
  spec.add_development_dependency "appraisal", "~> 2.5"
  spec.add_development_dependency "standard", "~> 1.52"
  spec.add_development_dependency "standard-custom", "~> 1.0"
  spec.add_development_dependency "standard-performance", "~> 1.8"
  spec.add_development_dependency "rubocop-rspec", "~> 3.8"
  spec.add_development_dependency "rubocop-thread_safety", "~> 0.7"
  spec.add_development_dependency "rbs", ">= 3.5"
end
