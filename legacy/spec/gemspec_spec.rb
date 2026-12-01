require "open3"
require "rubygems/package"
require "tmpdir"

RSpec.describe "polyrun-legacy.gemspec" do
  let(:root) { File.expand_path("..", __dir__) }
  let(:specification) { Gem::Specification.load(File.join(root, "polyrun-legacy.gemspec")) }

  it "declares the RubyGems publishing contract and packages the required files" do
    description = specification.description.to_s
    aggregate_failures do
      expect(specification.email).to eq(["contact@kiskolabs.com"])
      expect(description).not_to be_empty
      expect(description.length).to be > specification.summary.length
      expect(specification.license).to eq("MIT")
      expect(specification.required_ruby_version.to_s).to include("1.8.7")
      expect(specification.runtime_dependencies).to be_empty
      expect(specification.executables).to eq(["polyrun"])
      expect(specification.metadata).to include(
        "homepage_uri" => specification.homepage,
        "source_code_uri" => "#{specification.homepage}/tree/main/legacy",
        "changelog_uri" => "#{specification.homepage}/blob/main/legacy/CHANGELOG.md",
        "bug_tracker_uri" => "#{specification.homepage}/issues",
        "documentation_uri" => "#{specification.homepage}/tree/main/legacy#readme",
        "allowed_push_host" => "https://rubygems.org",
        "rubygems_mfa_required" => "true"
      )
      %w[
        bin/polyrun
        lib/polyrun/legacy.rb
        polyrun-legacy.gemspec
        README.md
        CHANGELOG.md
        LICENSE
        CONTRIBUTING.md
        CODE_OF_CONDUCT.md
        SECURITY.md
      ].each do |path|
        expect(specification.files).to include(path), "missing packaged file #{path}"
      end
      expect(specification.files.grep(%r{\Aspec/})).to be_empty
      expect(specification.files.grep(%r{\Aexamples/})).to be_empty
    end
  end

  it "builds a gem whose archive matches the declared file list" do
    Dir.mktmpdir do |directory|
      package_path = File.join(directory, "polyrun-legacy.gem")
      builder = <<~RUBY
        require "rubygems/package"
        specification = Gem::Specification.load("polyrun-legacy.gemspec")
        Gem::Package.build(specification, true, false, #{package_path.inspect})
      RUBY
      _stdout, stderr, status = Open3.capture3(Gem.ruby, "-e", builder, chdir: root)
      expect(status).to be_success, stderr

      archive = Gem::Package.new(package_path)
      aggregate_failures do
        expect(archive.spec.email).to eq(["contact@kiskolabs.com"])
        expect(archive.spec.runtime_dependencies).to be_empty
        expect(archive.contents.sort).to eq(specification.files.sort)
        expect(File.size(package_path)).to be > 0
      end
    end
  end
end
