require "open3"
require "rbconfig"

module LegacyCli
  def ruby
    ENV.fetch("POLYRUN_LEGACY_RUBY", RbConfig.ruby)
  end

  def capture_polyrun(*arguments, env: {}, **options)
    environment = {}
    unless ruby == RbConfig.ruby
      ENV.each_key do |name|
        environment[name] = nil if name =~ /\A(?:BUNDLE|BUNDLER)_/ || %w[RUBYOPT RUBYLIB].include?(name)
      end
    end
    environment.merge!(env)
    Open3.capture3(environment, ruby, File.expand_path("../bin/polyrun", __dir__), *arguments, **options)
  end
end
