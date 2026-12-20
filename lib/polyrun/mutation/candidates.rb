require "prism"
require "set"
require "digest"
require_relative "../graph/syntax"
require_relative "../graph/workspace"
require_relative "operators"

module Polyrun
  module Mutation
    class Candidates
      def initialize(root, operators: nil, limit: nil, settings: {})
        settings = Config::Tools.runtime("mutation", settings)
        @settings = settings
        @root = root
        graph = settings.slice(*Config::ToolDefaults.for("graph").keys)
        @workspace = Graph::Workspace.new(root, settings: graph)
        @operators = operators || Operators.select(settings["operators"])
        @limit = limit || settings["max_mutations"]
        @count = 0
        @seen = {}
      end

      def observed_subjects
        require_relative "subjects"
        require_relative "module_functions"
        resolve_observed(observation_names)
      end

      private def observation_names
        names = @settings.fetch("observed").flat_map do |path|
          Subjects.from_observation(File.expand_path(path, @root), max_bytes: @settings.fetch("max_artifact_bytes"))
        end
        raise ArgumentError, "too many mutation subjects" if names.size > @settings.fetch("max_subjects")

        names.uniq
      end

      private def resolve_observed(names)
        @directives = Hash.new { |hash, owner| hash[owner] = [] }
        @inventory = source_inventory
        methods = @inventory.flat_map { |_, _, entries| entries }.group_by { |entry| entry["subject"] }
        sources = @inventory.to_h { |path, source, _| [path, source] }
        exports = Hash.new { |hash, path| hash[path] = ModuleFunctions.new(sources.fetch(path)) }
        @observed = names.map { |name| observed_method(name, methods, exports) }.to_set
        @observed.to_a
      end

      def call(subjects)
        inventory = @inventory || source_inventory
        subjects.flat_map do |subject|
          matches = select_methods(inventory, subject)
          matches.flat_map { |path, source, method| generate(path, source, method) }
        end.uniq { |mutation| [mutation["path"], mutation["source_hash"]] }
      end

      private

      def observed_method(name, methods, exports)
        exact = methods.fetch(name, [])
        raise ArgumentError, "ambiguous mutation subject: #{name}" if exact.size > 1

        copy = name.sub(".", "#")
        bodies = (name == copy) ? [] : methods.fetch(copy, [])
        if exact.one? && name != copy
          reject_uncertain_export!(exact.first, bodies, exports)
        end
        return exported_subject(name, exact.first, bodies.first, exports) if bodies.one?
        return name if exact.one?
        raise ArgumentError, "ambiguous mutation subject: #{name}" if bodies.size > 1

        raise ArgumentError, "unknown mutation subject: #{name}"
      end

      def reject_uncertain_export!(singleton, bodies, exports)
        reject_multiple_exports!(singleton, bodies, exports)
        @directives[singleton["owner"]].each do |call|
          same_file = call["path"] == singleton["path"]
          next if same_file && call["byte_start"] < singleton["byte_start"]

          source = exports[call["path"]]
          names = source.directives[call["byte_start"]]
          next if names && !names.include?(singleton["name"])
          next if names && bodies.one? && bodies.first["path"] == call["path"] && source.offsets[bodies.first["byte_start"]]

          raise ArgumentError, "ambiguous mutation subject: #{singleton["subject"]}"
        end
      end

      def reject_multiple_exports!(singleton, bodies, exports)
        return unless bodies.size > 1

        bodies.each do |body|
          offset = exports[body["path"]].offsets[body["byte_start"]]
          next unless offset
          next if body["path"] == singleton["path"] && offset < singleton["byte_start"]

          raise ArgumentError, "ambiguous mutation subject: #{singleton["subject"]}"
        end
      end

      def exported_subject(name, singleton, body, exports)
        offset = exports[body["path"]].offsets[body["byte_start"]]
        if singleton
          return name unless offset
          raise ArgumentError, "ambiguous mutation subject: #{name}" unless body["path"] == singleton["path"]
          return name if singleton["byte_start"] > offset
        end
        raise ArgumentError, "unknown mutation subject: #{name}" unless offset

        body.fetch("subject")
      end

      def source_inventory
        nodes = 0
        @workspace.hashes.keys.map do |relative|
          source = File.binread(@workspace.path(relative))
          syntax = Graph::Syntax.new(relative, source, max_nodes: @workspace.settings["max_nodes"]).parse
          if @directives
            syntax.calls.each do |call|
              @directives[call["owner"]] << call if call["name"] == "module_function" && !call["method_id"]
            end
          end
          nodes += syntax.methods.size + syntax.calls.size
          raise ArgumentError, "mutation source exceeds configured node limit" if nodes > @workspace.settings["max_nodes"]

          [relative, source, syntax.methods]
        end
      end

      def select_methods(inventory, subject)
        matches = inventory.flat_map { |path, source, methods| methods.filter_map { |method| [path, source, method] if match?(subject, method["subject"]) } }
        raise ArgumentError, "unknown mutation subject: #{subject}" if matches.empty?
        names = matches.map { |_, _, method| method["subject"] }
        raise ArgumentError, "ambiguous mutation subject: #{subject}" unless names.uniq.length == names.length

        matches
      end

      def match?(selector, subject)
        subject && (selector == subject || (selector.include?("*") && !@observed&.include?(selector) && File.fnmatch?(selector, subject)))
      end

      def generate(path, source, method)
        parsed = Prism.parse(source)
        nodes = [parsed.value]
        edits = []
        until nodes.empty?
          node = nodes.pop
          location = node.location
          if location.start_offset >= method["byte_start"] && location.end_offset <= method["byte_end"]
            @operators.each { |operator| edits.concat(operator.call(node)) }
          end
          nodes.concat(node.compact_child_nodes)
        end
        edits.filter_map do |location, replacement, operator|
          next if source.byteslice(location.start_offset, location.length) == replacement

          changed = source.byteslice(0, location.start_offset) + replacement.b + source.byteslice(location.end_offset..)
          next if Prism.parse(changed).failure?

          build_candidate(path, source, changed, method, location, replacement, operator)
        end
      end

      def build_candidate(path, source, changed, method, location, replacement, operator)
        digest = Digest::SHA256.hexdigest(changed)
        return if @seen[[path, digest]]

        @seen[[path, digest]] = true
        @count += 1
        raise ArgumentError, "mutation limit exceeded; narrow subjects or raise --max-mutations" if @count > @limit

        {"id" => "mutation-#{Digest::SHA256.hexdigest(path + digest)[0, 24]}", "subject" => method["subject"],
         "path" => path, "line" => location.start_line, "operator" => operator, "start" => location.start_offset,
         "end" => location.end_offset, "replacement" => replacement, "original_hash" => Digest::SHA256.hexdigest(source), "source_hash" => digest}
      end
    end
  end
end
