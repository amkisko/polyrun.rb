# frozen_string_literal: true

require "stringio"

module ReleaseMetricsSpec
  def silence_release_commands
    return yield if spec_verbose?

    stdout = $stdout
    stderr = $stderr
    $stdout = StringIO.new
    $stderr = StringIO.new
    begin
      yield
    ensure
      $stdout = stdout
      $stderr = stderr
    end
  end

  def spec_verbose?
    %w[1 true yes].include?(ENV["SPEC_VERBOSE"]&.to_s&.downcase)
  end
end
