# frozen_string_literal: true

require "open3"
require "rbconfig"

module LegacyRubyExecutable
  module_function

  def resolve(env = ENV, runner: method(:rbenv_which))
    explicit = env["POLYRUN_LEGACY_RUBY"]
    return explicit unless explicit.to_s.empty?

    stdout, status = runner.call(env.fetch("POLYRUN_LEGACY_RBENV", "rbenv"))
    path = stdout.to_s.strip
    return path if status.success? && !path.empty?

    RbConfig.ruby
  end

  def rbenv_which(command)
    Open3.capture2(command, "which", "ruby")
  end
end
