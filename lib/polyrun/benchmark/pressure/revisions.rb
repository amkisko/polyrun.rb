# frozen_string_literal: true

require "tmpdir"
require_relative "paired"
require_relative "../../quality/command"

module Polyrun
  module Benchmark
    module Pressure
      class Revisions
        def initialize(root, flags, options)
          @root, @flags, @options = root, flags, options
          @deadline = clock + 600
        end

        def run(counts)
          probe = Quality::Evidence.path(@flags["probe"], root: @root)
          raise ArgumentError unless File.file?(probe) && File.extname(probe) == ".rb"

          commits = {"baseline" => resolve(@flags["base"]), "candidate" => resolve(@flags["candidate"])}
          Dir.mktmpdir("polyrun-pressure") do |dir|
            trees = commits.each_with_index.to_h { |(side, commit), i| [side, checkout(dir, commit, i)] }
            compare(commits, trees, probe, counts)
          end
        end

        private

        def compare(commits, trees, probe, counts)
          paired = Paired.new(@flags["series"], @options)
          paired.run(commits, counts) { |side, index| measure(trees.fetch(side), probe, index) }
        rescue History::Rejected => e
          if e.message == "regression" && @flags["profile"]
            e.data["profile"] = profile(trees, probe, e.data.fetch("failures"))
          end
          raise
        end

        def profile(trees, probe, failures)
          mode = (failures.any? { |key| key.start_with?("allocations.") }) ? "object" : "cpu"
          script = File.expand_path("diagnostic.rb", __dir__)
          reports = trees.transform_values { |tree| measure(tree, probe, 0, [script, mode]) }
          Quality::Evidence.publish(@flags["profile"], JSON.generate(reports))
          "written"
        rescue ArgumentError, IOError, SystemCallError
          "unavailable"
        end

        def clock
          Process.clock_gettime(Process::CLOCK_MONOTONIC)
        end

        def execute(command, root: @root, env: {})
          timeout = [@deadline - clock, 60].min
          raise History::Rejected.new("timeout", "INCOMPLETE") unless timeout.positive?

          result = Quality::Command.call(command, root: root, env: env, timeout: timeout)
          case result["exitstatus"]
          when 124 then raise History::Rejected.new("timeout", "INCOMPLETE")
          when 122 then raise History::Rejected.new("output_limit", "INCOMPLETE")
          end
          result
        end

        def resolve(ref)
          result = execute(["git", "rev-parse", "--verify", "--end-of-options", "#{ref}^{commit}"])
          commit = result["stdout"].strip
          raise ArgumentError unless result["exitstatus"].zero? && /\A(?:[a-f0-9]{40}|[a-f0-9]{64})\z/.match?(commit)

          commit
        end

        def checkout(dir, commit, index)
          tree = File.join(dir, index.to_s)
          Dir.mkdir(tree)
          env = {"GIT_INDEX_FILE" => "#{tree}.index", "GIT_WORK_TREE" => tree}
          [["git", "read-tree", commit], ["git", "checkout-index", "--all", "--prefix=#{tree}/"]].each do |command|
            result = execute(command, env: env)
            raise History::Rejected.new("checkout_failed", "INCOMPLETE") unless result["exitstatus"].zero?
          end
          tree
        end

        def measure(tree, probe, index, prefix = [])
          command = [RbConfig.ruby, "-Ilib", *prefix, probe, @options["iterations"].to_s, @options["warmups"].to_s, index.to_s]
          result = execute(command, root: tree, env: {"RUBYLIB" => nil, "RUBYOPT" => nil, "BUNDLE_GEMFILE" => nil})
          raise History::Rejected.new("worker_failed", "INCOMPLETE") unless result["exitstatus"].zero?

          parse_sample(result["stdout"])
        end

        def parse_sample(raw)
          Quality::Evidence.parse(raw)
        rescue ArgumentError
          raise History::Rejected.new("invalid_sample", "INCOMPLETE")
        end
      end
    end
  end
end
