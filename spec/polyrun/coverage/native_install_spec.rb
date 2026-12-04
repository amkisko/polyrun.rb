# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "spec_helper"

RSpec.describe "Installed coverage merger" do
  let(:project) { File.expand_path("../../..", __dir__) }
  let(:archive) { File.join(@install_directory, "polyrun.gem") }
  let(:environment) do
    home = File.join(@install_directory, "gems")
    {"GEM_HOME" => home, "GEM_PATH" => home, "BUNDLE_IGNORE_CONFIG" => "1", "MAKEFLAGS" => nil}
  end

  around do |example|
    Dir.mktmpdir("polyrun-native-install-") do |directory|
      @install_directory = directory
      example.run
    end
  end

  before(:example, :requires_native_toolchain) do
    skip "Set POLYRUN_TEST_NATIVE_INSTALL=1 with a working native toolchain" unless ENV["POLYRUN_TEST_NATIVE_INSTALL"] == "1"
  end

  before do
    output, status = ruby_command("gem", "build", "polyrun.gemspec", "--output", archive, directory: project)
    raise output unless status.success?
  end

  it "installs and merges without native acceleration when compilation fails" do
    output, status = install(makeflags: "CC=false")
    expect(status).to be_success, output
    expect(output).to include("Polyrun will use Ruby to merge coverage.")
    expect(merge_with(["-rpolyrun/coverage/merge"])).to eq([false, [0, 3, "ignored"]])
  end

  it "installs and merges through Bundler when linking fails" do
    cache = File.join(@install_directory, "vendor/cache")
    FileUtils.mkdir_p(cache)
    FileUtils.cp(archive, File.join(cache, "polyrun-#{Polyrun::VERSION}.gem"))
    File.write(File.join(@install_directory, "Gemfile"), "source 'https://rubygems.org'\ngem 'polyrun', '#{Polyrun::VERSION}'\n")

    output, status = ruby_command("bundle", "install", "--local", makeflags: "LDSHARED=false")
    expect(status).to be_success, output
    expect(merge_with(["-S", "bundle", "exec", Gem.ruby, "-rpolyrun/coverage/merge"])).to eq([false, [0, 3, "ignored"]])
  end

  it "installs and uses native acceleration with a working toolchain", :requires_native_toolchain do
    output, status = install
    expect(status).to be_success, output
    expect(merge_with(["-rpolyrun/coverage/merge"])).to eq([true, [0, 3, "ignored"]])
  end

  it "reports an error when the compiled extension cannot be installed", :requires_native_toolchain do
    output, status = install(makeflags: "INSTALL_PROG=false")
    expect(status).not_to be_success
    expect(output).not_to include("Polyrun will use Ruby to merge coverage.")
  end

  def install(makeflags: nil)
    ruby_command("gem", "install", "--local", "--no-document", "--verbose", archive, makeflags: makeflags)
  end

  def ruby_command(*arguments, makeflags: nil, directory: @install_directory)
    Bundler.with_unbundled_env do
      Open3.capture2e(environment.merge("MAKEFLAGS" => makeflags), Gem.ruby, "-S", *arguments, chdir: directory)
    end
  end

  def merge_with(arguments)
    script = <<~RUBY
      require "json"
      merge = Polyrun::Coverage::Merge
      left = {"test.rb" => {"lines" => [nil, 2, "ignored"]}}
      right = {"test.rb" => {"lines" => [0, 1, 1]}}
      puts JSON.generate([merge.native_acceleration?, merge.merge_two(left, right).dig("test.rb", "lines")])
    RUBY
    output, status = Bundler.with_unbundled_env do
      Open3.capture2e(environment, Gem.ruby, *arguments, "-e", script, chdir: @install_directory)
    end
    expect(status).to be_success, output
    JSON.parse(output)
  end
end
