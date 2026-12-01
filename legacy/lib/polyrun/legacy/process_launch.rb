module Polyrun
  module Legacy
    module ProcessLaunch
      module_function

      def start(environment, command, options = {})
        environment = child_environment(environment)
        if Process.respond_to?(:spawn)
          spawn_command(environment, command, options)
        else
          [fork { exec_command(environment, command, options) }, nil]
        end
      end

      def spawn_command(environment, command, options)
        spawn_options = {:pgroup => true} # rubocop:disable Style/HashSyntax
        directory = options[:chdir]
        if directory
          if defined?(RUBY_ENGINE) && RUBY_ENGINE == "jruby"
            # JRuby's shell launch can continue after its chdir fails.
            command = ["/bin/sh", "-c", 'cd -- "$1" || exit 2; shift; exec "$@"', "polyrun", directory] + command
          else
            spawn_options[:chdir] = directory
          end
        end
        spawn_options[:out] = $stderr if options[:report]
        if options[:log]
          stream = File.open(options[:log], "w")
          spawn_options[:out] = stream
          spawn_options[:err] = stream
        end
        executable = command.first
        arguments = command.drop(1) << spawn_options
        [Process.spawn(environment, [executable, executable], *arguments), nil]
      rescue SystemCallError, ArgumentError => error
        (stream || $stderr).puts("polyrun: #{error.message}")
        [nil, failure_status(error, options)]
      ensure
        stream.close if stream # rubocop:disable Style/SafeNavigation -- Ruby 1.8
      end

      def exec_command(environment, command, options)
        Process.setpgid(0, 0)
        environment.each do |name, value|
          ENV[name] = value
        end
        Dir.chdir(options[:chdir]) if options[:chdir] # rubocop:disable ThreadSafety/DirChdir
        if options[:log]
          File.open(options[:log], "w") do |file|
            $stdout.reopen(file)
            $stderr.reopen(file)
          end
        elsif options[:report]
          $stdout.reopen($stderr)
        end
        executable = command.first
        exec([executable, executable], *command.drop(1))
      rescue SystemCallError, ArgumentError => error
        warn "polyrun: #{error.message}"
        exit!(failure_status(error, options))
      end

      def failure_status(error, options)
        return 2 if error.is_a?(ArgumentError)

        options[:launch_failure_status] || (error.is_a?(Errno::ENOENT) ? 127 : 126)
      end

      def child_environment(environment)
        child = {}
        environment.each do |name, value|
          child[name.to_s] = value.nil? ? nil : value.to_s # rubocop:disable Style/SafeNavigation -- Ruby 1.8
        end
        child
      end
    end
  end
end
