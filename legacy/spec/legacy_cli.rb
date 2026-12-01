require "open3"
require "rbconfig"

module LegacyCli
  def ruby
    ENV.fetch("POLYRUN_LEGACY_RUBY", RbConfig.ruby)
  end

  def capture_polyrun(*arguments, env: {}, **options)
    environment = (ruby == RbConfig.ruby) ? env : {"RUBYOPT" => nil}.merge(env)
    Open3.capture3(environment, ruby, File.expand_path("../bin/polyrun", __dir__), *arguments, **options)
  end
end
