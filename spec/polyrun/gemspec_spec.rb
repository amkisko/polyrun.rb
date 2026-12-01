require "spec_helper"
require "rubygems/package"

RSpec.describe "polyrun.gemspec" do
  let(:root) { File.expand_path("../..", __dir__) }
  let(:specification) { Gem::Specification.load(File.join(root, "polyrun.gemspec")) }

  it "declares no runtime dependencies" do
    runtime = specification.dependencies.select { |dependency| dependency.type == :runtime }
    expect(runtime).to be_empty, "expected zero runtime deps; got: #{runtime.map(&:name)}"
  end

  it "declares the RubyGems publishing contract and packages the required files" do
    description = specification.description.to_s
    aggregate_failures do
      expect(specification.email).to eq(["contact@kiskolabs.com"])
      expect(description).not_to be_empty
      expect(description.length).to be > specification.summary.length
      expect(specification.license).to eq("MIT")
      expect(specification.metadata).to include(
        "homepage_uri" => specification.homepage,
        "source_code_uri" => "#{specification.homepage}/tree/main",
        "changelog_uri" => "#{specification.homepage}/blob/main/CHANGELOG.md",
        "bug_tracker_uri" => "#{specification.homepage}/issues",
        "documentation_uri" => "#{specification.homepage}#readme",
        "allowed_push_host" => "https://rubygems.org",
        "rubygems_mfa_required" => "true"
      )
      %w[
        bin/polyrun
        lib/polyrun.rb
        polyrun.gemspec
        README.md
        CHANGELOG.md
        LICENSE
        CONTRIBUTING.md
        CODE_OF_CONDUCT.md
        SECURITY.md
      ].each do |path|
        expect(specification.files).to include(path), "missing packaged file #{path}"
      end
    end
  end
end
