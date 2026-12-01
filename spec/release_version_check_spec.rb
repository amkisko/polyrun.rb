require "spec_helper"
require_relative "../usr/lib/release_version_check"

RSpec.describe ReleaseVersionCheck do
  describe ".rubygems_platform_digests" do
    it "treats a missing gem name as no published platforms" do
      allow(described_class).to receive(:http_get_response)
        .with("https://rubygems.org/api/v1/versions/polyrun-legacy.json")
        .and_return([404, "This rubygem could not be found.\n"])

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

    it "aborts when RubyGems cannot be reached" do
      allow(described_class).to receive(:http_get_response)
        .and_return([nil, nil])

      expect { described_class.rubygems_platform_digests("0.1.0", "polyrun-legacy") }
        .to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
    end
  end
end
