module Polyrun
  module Legacy
    module ShardEnv
      CI_KEYS = [
        %w[CI_NODE_INDEX CI_NODE_TOTAL],
        %w[BUILDKITE_PARALLEL_JOB BUILDKITE_PARALLEL_JOB_COUNT],
        %w[CIRCLE_NODE_INDEX CIRCLE_NODE_TOTAL]
      ].freeze

      module_function

      def defaults(partition = {})
        index = partition["shard_index"] || partition["shard"] || "0"
        total = partition["shard_total"] || partition["total"] || "1"
        if %w[1 true yes].include?(ENV["CI"].to_s.downcase)
          keys = CI_KEYS.find { |pair| pair.any? { |key| !ENV[key].to_s.empty? } }
          index, total = Options.env_value(keys.first, index), Options.env_value(keys.last, total) if keys
        end
        [Options.env_value("POLYRUN_SHARD_INDEX", index), Options.env_value("POLYRUN_SHARD_TOTAL", total)]
      end

      def for_shard(index, total, database = nil)
        raise ArgumentError, "shard_index out of range" if index < 0 || index >= total

        settings = {"POLYRUN_SHARD_INDEX" => index.to_s, "POLYRUN_SHARD_TOTAL" => total.to_s}
        settings["TEST_ENV_NUMBER"] = (index + 1).to_s if total > 1
        if database
          settings["POLYRUN_TEST_DATABASE"] = database.gsub(/%\{shard\}|%<shard>d/, index.to_s)
        end
        settings
      end
    end
  end
end
