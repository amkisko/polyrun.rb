require "spec_helper"
require "rbconfig"
require_relative "../usr/lib/legacy_ruby_executable"

RSpec.describe LegacyRubyExecutable do
  it "prefers POLYRUN_LEGACY_RUBY when set" do
    env = {"POLYRUN_LEGACY_RUBY" => "/custom/ruby"}
    expect(described_class.resolve(env, runner: ->(_) { raise "rbenv should not run" })).to eq("/custom/ruby")
  end

  it "uses rbenv which ruby when POLYRUN_LEGACY_RUBY is unset" do
    status = instance_double(Process::Status, success?: true)
    runner = ->(command) do
      expect(command).to eq("rbenv")
      [" /opt/rbenv/versions/3.4.13/bin/ruby \n", status]
    end

    expect(described_class.resolve({}, runner: runner)).to eq("/opt/rbenv/versions/3.4.13/bin/ruby")
  end

  it "falls back to RbConfig.ruby when rbenv cannot resolve ruby" do
    status = instance_double(Process::Status, success?: false)
    runner = ->(_) { ["", status] }

    expect(described_class.resolve({}, runner: runner)).to eq(RbConfig.ruby)
  end
end
