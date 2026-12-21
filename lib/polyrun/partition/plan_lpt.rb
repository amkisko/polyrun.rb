require_relative "min_heap"

module Polyrun
  module Partition
    # LPT greedy binpack for cost strategies (extracted from {Plan} for size limits).
    class PlanLptBuckets
      def initialize(plan)
        @plan = plan
      end

      def build
        if @plan.stable_strategy? && @plan.stable_assignment_map&.any?
          stable = build_from_stable_map
          return stable if imbalance_ratio(stable) <= @plan.stable_imbalance_threshold
        end

        buckets = Array.new(@plan.total_shards) { [] }
        totals = Array.new(@plan.total_shards, 0.0)
        forced_pairs, free = partition_forced_and_free
        lpt_apply_forced!(buckets, totals, forced_pairs)
        lpt_balance_free!(buckets, totals, free)
        buckets
      end

      def build_from_stable_map
        buckets = Array.new(@plan.total_shards) { [] }
        map = @plan.stable_assignment_map
        @plan.items.each do |item|
          j = forced_shard(item) || map[@plan.send(:cost_lookup_key, item)]
          j = fallback_shard_for(item) unless j&.between?(0, @plan.total_shards - 1)
          buckets[j] << item
        end
        buckets
      end

      def fallback_shard_for(item)
        Hrw.shard_for(path: @plan.send(:hrw_path, item), total_shards: @plan.total_shards, seed: @plan.send(:hrw_salt))
      end

      def imbalance_ratio(buckets)
        totals = buckets.map { |paths| paths.sum { |p| @plan.send(:weight_for, p) } }
        return 1.0 if totals.empty?

        avg = totals.sum / totals.size.to_f
        return 1.0 unless avg.positive?

        totals.max / avg
      end

      private

      def forced_shard(item)
        shard = @plan.constraints&.forced_shard_for(item)
        return shard if !shard || shard.between?(0, @plan.total_shards - 1)

        raise Polyrun::Error, "constraint shard #{shard} out of range"
      end

      def partition_forced_and_free
        forced_pairs = []
        free = []
        @plan.items.each do |item|
          if (j = forced_shard(item))
            forced_pairs << [item, j]
          else
            free << item
          end
        end
        [forced_pairs, free]
      end

      def lpt_apply_forced!(buckets, totals, forced_pairs)
        forced_pairs.each do |item, j|
          buckets[j] << item
          totals[j] += @plan.send(:weight_for, item)
        end
      end

      def lpt_balance_free!(buckets, totals, free)
        pairs = free.map { |path| [-@plan.send(:weight_for, path), path] }.sort!

        heap = MinHeap.new
        @plan.total_shards.times { |j| heap.push(totals[j], j) }

        pairs.each do |negative_weight, path|
          buckets[heap.add_to_min(-negative_weight)] << path
        end
      end
    end
  end
end
