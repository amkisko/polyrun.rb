require "spec_helper"
require_relative "../usr/lib/release_version_check"

RSpec.describe ReleaseVersionCheck do
  describe ".rubygems_platform_digests" do
    it "treats a missing gem name as no published platforms" do
      allow(described_class).to receive(:http_get_response)
        .with("https://rubygems.org/api/v1/versions/polyrun-legacy.json")
        .and_return([404, "This rubygem could not be found.\n"])
      allow(described_class).to receive(:http_get_response)
        .with("https://rubygems.org/info/polyrun-legacy")
        .and_return([404, "Not Found"])

      expect(described_class.rubygems_platform_digests("0.1.0", "polyrun-legacy")).to eq({})
    end

    it "returns digests for the requested version" do
      body = JSON.generate([
        {"number" => "0.1.0", "platform" => "ruby", "sha" => "abc"},
        {"number" => "0.0.1", "platform" => "ruby", "sha" => "old"}
      ])
      allow(described_class).to receive(:http_get_response)
        .with("https://rubygems.org/api/v1/versions/polyrun-legacy.json")
        .and_return([200, body])

      expect(described_class.rubygems_platform_digests("0.1.0", "polyrun-legacy")).to eq("ruby" => "abc")
    end

    it "falls back to the compact index when versions.json still returns 404 after publish" do
      allow(described_class).to receive(:http_get_response)
        .with("https://rubygems.org/api/v1/versions/polyrun-legacy.json")
        .and_return([404, "This rubygem could not be found.\n"])
      allow(described_class).to receive(:http_get_response)
        .with("https://rubygems.org/info/polyrun-legacy")
        .and_return([200, <<~INFO])
          ---
          0.1.0 |checksum:3a37b4b1b29e8993dd1f402bbd595bd088727b06d39881eac15d7899804ac759,ruby:>= 1.8.7,created_at:2026-12-01T18:10:33Z
        INFO

      expect(described_class.rubygems_platform_digests("0.1.0", "polyrun-legacy"))
        .to eq("ruby" => "3a37b4b1b29e8993dd1f402bbd595bd088727b06d39881eac15d7899804ac759")
    end

    it "reads ruby and java digests from the compact index" do
      allow(described_class).to receive(:http_get_response)
        .with("https://rubygems.org/api/v1/versions/polyrun.json")
        .and_return([404, "This rubygem could not be found.\n"])
      allow(described_class).to receive(:http_get_response)
        .with("https://rubygems.org/info/polyrun")
        .and_return([200, <<~INFO])
          ---
          3.2.0 |checksum:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa,ruby:>= 3.4,created_at:2026-12-01T18:03:22Z
          3.2.0-java |checksum:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb,ruby:>= 3.4,created_at:2026-12-01T18:04:04Z
        INFO

      expect(described_class.rubygems_platform_digests("3.2.0", "polyrun")).to eq(
        "ruby" => "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        "java" => "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
      )
    end

    it "aborts when RubyGems cannot be reached" do
      allow(described_class).to receive(:http_get_response)
        .and_return([nil, nil])

      expect { described_class.rubygems_platform_digests("0.1.0", "polyrun-legacy") }
        .to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
    end
  end
end
