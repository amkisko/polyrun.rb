require "spec_helper"
require_relative "../usr/lib/release_artifacts"
require_relative "../usr/lib/release_metrics"
require_relative "support/release_metrics"

RSpec.describe ReleaseMetrics do
  include PolyrunCliHelpers
  include ReleaseMetricsSpec

  around do |example|
    Dir.mktmpdir do |root|
      @history = File.join(root, "history")
      @build = File.join(root, "build")
      FileUtils.mkdir_p(File.join(@history, "polyrun"))
      File.write(File.join(@history, "limits.json"), JSON.generate("polyrun" => {
        "max_bytes" => 500_000, "max_growth_percent" => 10
      }))
      silence_release_commands { example.run }
    end
  end

  def report(version, **options, &block)
    described_class.run("polyrun", version, history: @history, **options, &block)
  end

  def sample(version)
    JSON.parse(File.read(File.join(@history, "polyrun", "#{version}.json")))
  end

  def build
    ReleaseArtifacts.build(@build, Polyrun::VERSION)
  end

  it "accepts the exact growth limit and rejects even one more byte before publication" do
    counts = {"bytes" => 1000, "payload_bytes" => 2000, "files" => 2, "lines" => 10,
              "binary_files" => 0, "words" => 10, "unique_words" => 1, "frequencies" => {"test" => 10}}
    data = {"schema" => 1, "name" => "polyrun", "version" => "1.0", "platforms" => {"ruby" => counts}}
    ReleaseReport.new(@history, data).save
    data["version"] = "1.1"
    counts.merge!("bytes" => 1100, "frequencies" => {"test" => 12}, "words" => 12)
    review = ReleaseReport.new(@history, data)
    expect { review.review(record: true, publish: false) }.to output(/test=12\(\+2\)/).to_stdout
    counts["bytes"] += 1
    expect do
      expect { review.review(record: false, publish: true) }.to raise_error(SystemExit)
    end.to output(/growth exceeds 10%/).to_stderr
  end

  it "refuses a missing or different version record and never replaces an existing sample" do
    version = Polyrun::VERSION
    artifacts = build
    expect { report(version, publish: true) { artifacts } }.to raise_error(SystemExit)
    report(version, record: true) { artifacts }
    original = sample(version)
    original.fetch("platforms").fetch("java")["sha256"] = "0" * 64
    File.write(File.join(@history, "polyrun", "#{version}.json"), JSON.generate(original))
    expect { report(version, publish: true, reused: true) { artifacts } }.to raise_error(SystemExit)
    expect { report(version, record: true) { artifacts } }.to raise_error(SystemExit)
    expect(sample(version)).to eq(original)
  end

  it "counts archived files, final lines and Unicode words while excluding binary content" do
    Dir.mktmpdir do |root|
      with_chdir(root) do
        File.binwrite("a.txt", "Zebra! Ääni\n\nääni_a")
        File.binwrite("b.txt", "zebra\n")
        File.binwrite("c.bin", "skip\0me\n")
        File.binwrite("d.bin", "\xFF")
        File.write("empty", "")
        spec = Gem::Specification.new do |gem|
          gem.name = "sample"
          gem.version = "1.0"
          gem.authors = ["Test"]
          gem.summary = "Sample"
          gem.files = %w[a.txt b.txt c.bin d.bin empty]
        end
        path = Gem::Package.build(spec, true)
        File.write("a.txt", "changed")
        counts = described_class.measure(path)
        expect(counts).to include("bytes" => File.size(path), "files" => 5, "binary_files" => 2,
          "lines" => 4, "words" => 5, "unique_words" => 3, "sha256" => Digest::SHA256.file(path).hexdigest)
        expect(counts.fetch("frequencies").to_a).to eq([["zebra", 2], ["ääni", 2], ["a", 1]])
        File.write("invalid.gem", "bad")
        expect { described_class.measure("invalid.gem") }.to raise_error(Gem::Package::FormatError)
      end
    end
  end

  it "records a measured pair only on request, and keeps a retry read-only" do
    version = Polyrun::VERSION
    artifacts = nil
    expect { artifacts = report(version, record: true) { build } }.to output(/no earlier version/i).to_stdout
    saved = sample(version)
    expect(saved.fetch("build").fetch("wall_seconds")).to be_positive
    expect(saved.fetch("platforms").keys).to contain_exactly("ruby", "java")
    artifacts.each do |artifact|
      expect(saved.fetch("platforms").fetch(artifact[:platform])).to include(
        "bytes" => File.size(artifact[:path]), "sha256" => artifact[:sha],
        "files" => Gem::Package.new(artifact[:path]).contents.size
      )
    end
    expect do
      report(version, reused: true, publish: true) { ReleaseArtifacts.read(@build, version) }
    end.to output(/reused/i).to_stdout
    expect(sample(version)).to eq(saved)
  end

  it "compares versions numerically per platform and refuses unexpected archive growth" do
    artifacts = build
    version = Polyrun::VERSION
    metrics = artifacts.to_h { |artifact| [artifact[:platform], described_class.measure(artifact[:path])] }
    %w[1.9.0 1.10.0].each do |old|
      metrics["ruby"]["bytes"] = (old == "1.9.0") ? 239_000 : 100_000
      File.write(File.join(@history, "polyrun", "#{old}.json"), JSON.generate(
        "name" => "polyrun", "version" => old, "schema" => 1, "platforms" => metrics
      ))
    end
    expect do
      expect { report(version, record: true) { artifacts } }.to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
    end.to output(/1\.10\.0.*ruby.*bytes.*\+.*java.*bytes.*0\.00%/mi).to_stdout
    expect(File).not_to exist(File.join(@history, "polyrun", "#{version}.json"))
  end

  it "enforces absolute bytes even without a baseline and protects an existing record" do
    version = Polyrun::VERSION
    artifacts = report(version, record: true) { build }
    original = sample(version)
    File.write(File.join(@history, "limits.json"), JSON.generate("polyrun" => {
      "max_bytes" => 1, "max_growth_percent" => 10
    }))
    expect { report(version, record: true) { artifacts } }.to raise_error(SystemExit)
    expect(sample(version)).to eq(original)
  end

  it "does not silently skip growth checks when an earlier platform measurement is missing" do
    version = Polyrun::VERSION
    entry = {"schema" => 1, "name" => "polyrun", "version" => "1.0", "platforms" => {"ruby" => nil, "java" => nil}}
    File.write(File.join(@history, "polyrun", "1.0.json"), JSON.generate(entry))
    expect { report(version) { build } }.to raise_error(SystemExit)
  end
end
