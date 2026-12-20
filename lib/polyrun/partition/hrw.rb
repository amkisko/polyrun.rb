# frozen_string_literal: true

require "digest"

module Polyrun
  module Partition
    # Rendezvous / highest-hash shard assignment (spec_queue.md): stateless, stable when m changes.
    module Hrw
      module_function

      # @return [Integer] shard index in 0...m
      def shard_for(path:, total_shards:, seed: "")
        fast = fast_score?
        digest = Digest::SHA256.new
        pick_shard(path: path, total_shards: total_shards, seed: seed) { |p, j, salt| score(p, j, salt, fast, digest) }
      end

      # Positive weights are penalties. Keep the ordering when division overflows Float.
      def weighted_shard_for(path:, total_shards:, seed: "", shard_weights: nil)
        fast = fast_score?
        digest = Digest::SHA256.new
        weights = normalize_shard_weights(shard_weights, total_shards)
        pick_shard(path: path, total_shards: total_shards, seed: seed) do |p, j, salt|
          base = score(p, j, salt, fast, digest)
          w = weights[j]
          next base unless w.positive?

          quotient = base / w
          quotient.finite? ? quotient : base / w.to_r
        end
      end

      def normalize_shard_weights(shard_weights, total_shards)
        m = Integer(total_shards)
        return Array.new(m, 1.0) if shard_weights.nil? || shard_weights.empty?

        weights = shard_weights.map { |w| w.to_f }
        if weights.size < m
          weights += Array.new(m - weights.size, 1.0)
        elsif weights.size > m
          weights = weights[0, m]
        end
        weights
      end

      def pick_shard(path:, total_shards:, seed:)
        m = Integer(total_shards)
        raise Polyrun::Error, "total_shards must be >= 1" if m < 1

        best_j = 0
        best = -1
        salt = seed.to_s
        p = path.to_s
        m.times do |j|
          h = yield(p, j, salt)
          if h > best
            best = h
            best_j = j
          end
        end
        best_j
      end

      def score(path, shard_index, salt, fast = fast_score?, digest = Digest::SHA256.new)
        input = "#{salt}\n#{path}\n#{shard_index}"
        fast ? digest.digest(input).unpack1("Q>") : digest.hexdigest(input).hex
      end

      def fast_score?
        %w[1 true yes].include?(ENV["POLYRUN_HRW_FAST_SCORE"]&.to_s&.downcase)
      end
      private_class_method :fast_score?
    end
  end
end
