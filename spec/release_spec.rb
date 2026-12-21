require "spec_helper"
require "open3"
require "rubygems/package"
require_relative "../usr/lib/release_version_check"

RSpec.describe ReleaseVersionCheck do
  let(:bootstrap) do
    <<~RUBY
      require_relative "usr/lib/release_version_check"
      require_relative "usr/lib/release_artifacts"
      require_relative "usr/lib/release_metrics"
      module ReleaseMetrics
        def self.run(*, **)
          puts "Reviewed release metrics"
          yield
        end
      end
      module ReleaseVersionCheck
        def self.warn_if_already_released(**); end

        def self.rubygems_platform_digests(*)
          @registry_reads = @registry_reads.to_i + 1
          if ENV["TEST_NEVER_CONFIRM_JAVA"]
            return @registry_reads == 1 ? {} : {"ruby" => "ruby-digest"}
          end
          if ENV["TEST_DELAY_CONFIRMATION"]
            return case @registry_reads
            when 1 then {}
            when 2 then {"ruby" => "ruby-digest"}
            else {"ruby" => "ruby-digest", "java" => "java-digest"}
            end
          end
          if @registry_reads == 1
            ENV["TEST_PUBLISHED_SOURCE_DIGEST"] ? {"ruby" => ENV["TEST_PUBLISHED_SOURCE_DIGEST"]} : {}
          else
            {"ruby" => "ruby-digest", "java" => "java-digest"}
          end
        end
      end
      module ReleaseArtifacts
        def self.build(_directory, version)
          [
            {platform: "ruby", path: "polyrun-" + version + ".gem", sha: "ruby-digest"},
            {platform: "java", path: "polyrun-" + version + "-java.gem", sha: "java-digest"}
          ]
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
      load "usr/bin/release.rb"
    RUBY
  end

  it "refuses to publish when standard input ends without an answer" do
    output, error, status = Open3.capture3(Gem.ruby, "-e", bootstrap, stdin_data: "")

    aggregate_failures do
      expect(status.exitstatus).to eq(1), error
      expect(output).not_to include("EXEC:gem push")
    end
  end

  it "accepts the displayed default after an explicit Enter" do
    output, error, status = Open3.capture3(Gem.ruby, "-e", bootstrap, stdin_data: "\n")

    aggregate_failures do
      expect(status).to be_success, error
      expect(output).to include("Reviewed release metrics")
      expect(output).to include("EXEC:gem push")
      expect(output.lines.grep(/EXEC:gem push/).size).to eq(2)
      expect(output).to include("EXEC:gh release create")
      expect(output).to include("--notes-file tmp/github-release-notes.md")
      expect(output).to include("--title")
      expect(output).not_to include("--generate-notes")
    end
  end

  it "uploads only the missing variant on a partial release retry" do
    environment = {"TEST_PUBLISHED_SOURCE_DIGEST" => "ruby-digest"}
    output, error, status = Open3.capture3(environment, Gem.ruby, "-e", bootstrap, stdin_data: "\n")

    expect(status).to be_success, error
    expect(output.lines.grep(/EXEC:gem push/)).to contain_exactly("EXEC:gem push polyrun-#{Polyrun::VERSION}-java.gem\n")
  end

  it "stops before uploading when a published digest differs" do
    environment = {"TEST_PUBLISHED_SOURCE_DIGEST" => "different-digest"}
    output, error, status = Open3.capture3(environment, Gem.ruby, "-e", bootstrap, stdin_data: "\n")

    expect(status.exitstatus).to eq(1)
    expect(error).to include("RubyGems already has different bytes for platform ruby")
    expect(output).not_to include("EXEC:gem push")
  end

  it "waits for RubyGems to list both packages after upload" do
    environment = {"TEST_DELAY_CONFIRMATION" => "1", "POLYRUN_RELEASE_CONFIRM_INTERVAL" => "0"}
    output, error, status = Open3.capture3(environment, Gem.ruby, "-e", bootstrap, stdin_data: "\n")

    aggregate_failures do
      expect(status).to be_success, error
      expect(output.lines.grep(/EXEC:gem push/).size).to eq(2)
      expect(output).to include("SLEEP:0")
      expect(output).to include("EXEC:gh release create")
      expect(output).not_to include("has not confirmed both packages")
    end
  end

  it "aborts when RubyGems never confirms both packages" do
    environment = {
      "TEST_NEVER_CONFIRM_JAVA" => "1",
      "POLYRUN_RELEASE_CONFIRM_ATTEMPTS" => "2",
      "POLYRUN_RELEASE_CONFIRM_INTERVAL" => "0"
    }
    output, error, status = Open3.capture3(environment, Gem.ruby, "-e", bootstrap, stdin_data: "\n")

    aggregate_failures do
      expect(status.exitstatus).to eq(1)
      expect(error).to include("RubyGems has not confirmed both packages")
      expect(output).to include("SLEEP:0")
      expect(output).not_to include("EXEC:git tag")
    end
  end

  it "builds installable source and Java variants without running the release" do
    require "tmpdir"

    Dir.mktmpdir do |directory|
      output, error, status = Open3.capture3(Gem.ruby, "usr/bin/release.rb", "--build-only", "--output", directory)
      expect(status).to be_success, "#{output}\n#{error}"
      expect(output).to include("bytes", "files", "lines", "words", "frequencies")

      archives = Dir[File.join(directory, "*.gem")].map { |file| Gem::Package.new(file) }
      variants = archives.to_h { |archive| [archive.spec.platform.to_s, archive] }
      expect(variants.keys).to contain_exactly("ruby", "java")
      source = variants.fetch("ruby")
      java = variants.fetch("java")
      expect(java.spec.name).to eq(source.spec.name)
      expect(java.spec.version).to eq(source.spec.version)
      expect(java.spec.required_ruby_version).to eq(source.spec.required_ruby_version)
      expect(java.spec.runtime_dependencies).to eq(source.spec.runtime_dependencies)
      expect(java.spec.extensions).to be_empty
      expect(source.spec.extensions).to eq(["ext/polyrun_coverage_merge/extconf.rb"])
      expect(java.contents.grep(%r{\A(?:lib|bin)/}).sort).to eq(source.contents.grep(%r{\A(?:lib|bin)/}).sort)
    end
  end
end
