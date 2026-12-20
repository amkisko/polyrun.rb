module Polyrun
  module Legacy
    module Partition
      class Plan
        COST_STRATEGIES = %w[cost cost_binpack binpack timing].freeze
        HASH_STRATEGIES = %w[hrw rendezvous].freeze

        attr_reader :buckets

        def initialize(paths, workers, settings)
          @workers = workers
          @costs = timing_costs(settings[:timing])
          @strategy = settings[:strategy] || (settings[:timing] ? "cost_binpack" : "round_robin")
          if settings[:timing] && @costs.empty? && HASH_STRATEGIES.include?(@strategy)
            raise ArgumentError, "timing file has no measured durations"
          end
          @seed = settings[:seed]
          @default_cost = mean_cost
          @buckets = assign(paths)
        end

        def manifest(index)
          out = {
            "shard_index" => index, "shard_total" => @workers, "strategy" => @strategy,
            "seed" => @seed, "paths" => @buckets[index] || []
          }
          costs = shard_seconds
          out["shard_seconds"] = costs if costs
          out
        end

        private

        def assign(paths)
          case @strategy
          when "round_robin"
            Partition.round_robin(paths, @workers)
          when "lazy_robin"
            raise ArgumentError, "lazy_robin requires timing data" if @costs.empty?

            Partition.round_robin(paths, @workers)
          when "preserve_order_round_robin"
            Partition.distribute(paths, @workers)
          when *COST_STRATEGIES
            raise ArgumentError, "#{@strategy} requires timing data" if @costs.empty?

            balance(paths)
          when *HASH_STRATEGIES
            rendezvous(paths)
          else
            raise ArgumentError, "unknown partition strategy #{@strategy.inspect}"
          end
        end

        def timing_costs(path)
          return {} unless path

          require "pathname"
          costs = {}
          @root = Dir.pwd
          @directories = {}
          Timings.read(path).each do |item, stats|
            costs[timing_key(File.expand_path(item, @root))] = Timings.weight(stats) unless stats["runs"].zero?
          end
          costs
        end

        def timing_key(absolute)
          directory = File.dirname(absolute)
          parent = @directories[directory] ||= resolve_directory(directory)
          (directory == parent) ? absolute : File.join(parent, File.basename(absolute))
        end

        def resolve_directory(directory)
          Pathname.new(directory).realpath.to_s
        rescue SystemCallError
          directory
        end

        def mean_cost
          return 1.0 if @costs.empty?

          @costs.values.inject(0.0) { |total, cost| total + cost } / @costs.size
        end

        def cost(path, fallback = @default_cost)
          absolute = File.expand_path(path, @root)
          @costs.fetch(absolute) { @costs.fetch(timing_key(absolute), fallback) }
        end

        def balance(paths)
          shards = Array.new(@workers) { [] }
          available = ShardHeap.new(@workers)
          weights = paths.map { |path| [path, cost(path)] }
          weights.sort_by { |path, weight| [-weight, path] }.each do |path, weight|
            index = available.assign(weight)
            shards[index] << path
          end
          shards
        end

        def rendezvous(paths)
          require "digest/sha2"
          seed = @seed.to_s.empty? ? "polyrun-hrw" : @seed
          shards = Array.new(@workers) { [] }
          paths.each do |path|
            winner = (0...@workers).max_by { |index| Digest::SHA256.hexdigest("#{seed}\n#{path}\n#{index}") }
            shards[winner] << path
          end
          shards
        end

        def shard_seconds
          weighted = COST_STRATEGIES.include?(@strategy) || @strategy == "lazy_robin"
          include_costs = weighted || (HASH_STRATEGIES.include?(@strategy) && !@costs.empty?)
          return unless include_costs

          fallback = weighted ? @default_cost : 0.0
          (0...@workers).map do |index|
            (@buckets[index] || []).inject(0.0) { |total, path| total + cost(path, fallback) }
          end
        end
      end
    end
  end
end
