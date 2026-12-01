module Polyrun
  module Legacy
    module ConfigCommands
      module_function

      def show(argv, config)
        raise ArgumentError, "provide one dotted configuration path" unless argv.length == 1

        value = config.value(argv.first)
        if value.nil?
          warn "polyrun config: no value for #{argv.first}"
          return 1
        end
        if value.is_a?(Hash) || value.is_a?(Array)
          Compat.load_json
          value = JSON.generate(value)
        end
        puts value
        0
      end

      def validate(argv, config)
        raise ArgumentError, "validate takes no arguments" unless argv.empty?

        keys = config.unsupported_keys
        unless keys.empty?
          warn "polyrun validate: unsupported keys: #{keys.join(", ")}"
          return 1
        end

        Options.integer(config.workers, "workers", 1)
        puts "polyrun validate: ok (#{config.path || "no file"})"
        0
      end

      def doctor(argv, config)
        raise ArgumentError, "doctor takes no arguments" unless argv.empty?

        shard, total = ShardEnv.defaults(config.partition)
        puts "polyrun doctor"
        puts "  config: #{config.path || "(none)"}"
        puts "  suite: #{config.suite || "(none)"}"
        puts "  workers: #{config.workers}"
        puts "  shard: #{shard}/#{total}"
        puts "  strategy: #{config.partition["strategy"] || "round_robin"}"
        keys = config.unsupported_keys
        puts "  unsupported configuration keys: #{keys.join(", ")}" unless keys.empty?
        0
      end
    end
  end
end
