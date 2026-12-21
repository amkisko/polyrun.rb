require "spec_helper"
require "digest"
require "open3"
require "rubygems/package"
require_relative "../usr/lib/release_version_check"
require_relative "../legacy/lib/polyrun/legacy/version"

RSpec.describe "polyrun-legacy release" do
  let(:bootstrap) do
    <<~RUBY
      require_relative "usr/lib/release_version_check"
      require_relative "usr/lib/release_artifacts"
      require_relative "usr/lib/release_legacy_artifacts"
      require_relative "usr/lib/release_metrics"
      module ReleaseMetrics
        def self.run(*, **)
          yield
        end
      end
      require_relative "legacy/lib/polyrun/legacy/version"
      module ReleaseVersionCheck
        def self.warn_if_already_released(**); end

        def self.rubygems_platform_digests(*)
          @registry_reads = @registry_reads.to_i + 1
          if ENV["TEST_DELAY_CONFIRMATION"]
            return case @registry_reads
            when 1 then {}
            when 2 then {}
            else {"ruby" => "legacy-digest"}
            end
          end
          if @registry_reads == 1
            ENV["TEST_PUBLISHED_DIGEST"] ? {"ruby" => ENV["TEST_PUBLISHED_DIGEST"]} : {}
          else
            {"ruby" => "legacy-digest"}
          end
        end
      end
      module ReleaseLegacyArtifacts
        def self.build(_directory, version)
          {platform: "ruby", path: "polyrun-legacy-" + version + ".gem", sha: "legacy-digest"}
        end

        def self.read(_directory, version)
          {platform: "ruby", path: "polyrun-legacy-" + version + ".gem", sha: "legacy-digest"}
        end
      end
      Kernel.prepend(Module.new do
        def system(*command)
          puts "EXEC:\#{command.last}"
          true
        end

        def `(command)
          ""
        end

        def sleep(seconds)
          puts "SLEEP:\#{seconds}"
        end
      end)
      load "usr/bin/release_legacy.rb"
    RUBY
  end

  it "refuses to publish when standard input ends without an answer" do
    output, error, status = Open3.capture3(Gem.ruby, "-e", bootstrap, stdin_data: "")

    aggregate_failures do
      expect(status.exitstatus).to eq(1), error
      expect(output).not_to include("EXEC:gem push")
    end
  end

  it "publishes the legacy gem, waits for confirmation, and creates a namespaced tag" do
    environment = {"TEST_DELAY_CONFIRMATION" => "1", "POLYRUN_RELEASE_CONFIRM_INTERVAL" => "0"}
    output, error, status = Open3.capture3(environment, Gem.ruby, "-e", bootstrap, stdin_data: "\n")
    tag = "polyrun-legacy-#{Polyrun::Legacy::VERSION}"

    aggregate_failures do
      expect(status).to be_success, error
      expect(output).to include("EXEC:bundle exec rspec --options /dev/null legacy/spec")
      expect(output).to include("EXEC:ruby usr/scripts/smoke_polyrun_legacy.rb")
      expect(output.lines.grep(/EXEC:gem push/)).to contain_exactly(
        "EXEC:gem push polyrun-legacy-#{Polyrun::Legacy::VERSION}.gem\n"
      )
      expect(output).to include("SLEEP:0")
      expect(output).to include("EXEC:git tag #{tag}")
      expect(output).to include("EXEC:gh release create #{tag}")
    end
  end

  it "skips upload when the published digest already matches" do
    environment = {"TEST_PUBLISHED_DIGEST" => "legacy-digest"}
    output, error, status = Open3.capture3(environment, Gem.ruby, "-e", bootstrap, stdin_data: "\n")

    expect(status).to be_success, error
    expect(output).not_to include("EXEC:gem push")
    expect(output).to include("EXEC:gh release create")
  end

  it "builds an installable legacy gem without publishing" do
    require "tmpdir"

    Dir.mktmpdir do |directory|
      output, error, status = Open3.capture3(Gem.ruby, "usr/bin/release_legacy.rb", "--build-only", "--output", directory)
      expect(status).to be_success, "#{output}\n#{error}"
      expect(output).to include("bytes", "files", "lines", "words", "frequencies")

      path = File.join(directory, "polyrun-legacy-#{Polyrun::Legacy::VERSION}.gem")
      archive = Gem::Package.new(path)
      expect(archive.spec.name).to eq("polyrun-legacy")
      expect(archive.spec.version.to_s).to eq(Polyrun::Legacy::VERSION)
      expect(archive.spec.extensions).to be_empty
      expect(archive.contents).to include("bin/polyrun", "lib/polyrun/legacy.rb")
      expect(output).to include(Digest::SHA256.file(path).hexdigest)
    end
  end
end
