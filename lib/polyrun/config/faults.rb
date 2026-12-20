# frozen_string_literal: true

module Polyrun
  class Config
    module Faults
      module_function

      def label?(value)
        value.is_a?(String) && /\A[a-z][a-z0-9_]{0,63}\z/.match?(value)
      end

      def valid?(settings)
        return false unless settings.is_a?(Hash) && (settings.keys - %w[enabled plans sites]).empty?
        return false unless [true, false].include?(settings.fetch("enabled", false))

        sites = settings.fetch("sites", [])
        plans = settings.fetch("plans", {})
        sites.is_a?(Array) && sites.all? { |s| label?(s) } && sites.uniq == sites &&
          plans.is_a?(Hash) && plans.all? { |id, plan| label?(id) && valid_plan?(plan, sites) }
      end

      def valid_plan?(plan, sites)
        return false unless plan.is_a?(Array) && plan.size.between?(1, 32)

        last = Hash.new(0)
        plan.all? do |item|
          next false unless item.is_a?(Hash) && item.keys.sort == %w[action error occurrence site]
          site, count = item.values_at("site", "occurrence")
          next false unless sites.include?(site) && count.is_a?(Integer) && count.between?(last[site] + 1, 2**53 - 1)

          last[site] = count
          item["action"] == "raise_error" && label?(item["error"])
        end
      end

      def select!(settings, config, flags)
        plan = flags["faults"]
        return unless plan || flags["enable_faults"]

        raise ArgumentError unless plan && flags["id"] && !flags["no_faults"]
        raise ArgumentError unless flags["enable_faults"] || config["enabled"]
        raise ArgumentError if settings["revisions"] || settings.dig("shrink", "enabled") || flags["kind"] == "example"

        events = config.dig("plans", plan)
        raise ArgumentError unless events

        settings.merge!("fault_plan" => plan, "events" => events)
      end
    end
  end
end
