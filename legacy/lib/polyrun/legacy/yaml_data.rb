module Polyrun
  module Legacy
    module YamlData
      BARE_SCALARS = {
        "true" => true, "yes" => true, "on" => true,
        "false" => false, "no" => false, "off" => false,
        "null" => nil, "~" => nil, "" => nil
      }.freeze
      TAG_PREFIX = "tag:yaml.org,2002:"

      module_function

      def read(path)
        require "yaml"
        document = parse_file(path)
        return {} unless document

        if defined?(YAML::Syck::Node) && document.is_a?(YAML::Syck::Node)
          syck(document, {}, 0)
        else
          psych(document.root, 0)
        end
      end

      def parse_file(path)
        YAML.parse_file(path)
      rescue => error
        raise ArgumentError, "#{path}: #{error.message}"
      end

      def syck(node, visited, depth)
        check_depth(depth)
        raise ArgumentError, "YAML aliases are unsupported" if visited[node.object_id]

        visited[node.object_id] = true
        case node.kind
        when :map
          check_tag(node.type_id, "map")
          mapping(node.value) { |child| syck(child, visited, depth + 1) }
        when :seq
          check_tag(node.type_id, "seq")
          node.value.map { |child| syck(child, visited, depth + 1) }
        when :scalar
          scalar(node.value, node.type_id, true)
        else
          raise ArgumentError, "unsupported YAML node"
        end
      end

      def psych(node, depth)
        return nil unless node

        check_depth(depth)
        case node
        when Psych::Nodes::Mapping
          check_tag(node.tag, "map")
          pairs = []
          node.children.each_slice(2) { |pair| pairs << pair }
          mapping(pairs) { |child| psych(child, depth + 1) }
        when Psych::Nodes::Sequence
          check_tag(node.tag, "seq")
          node.children.map { |child| psych(child, depth + 1) }
        when Psych::Nodes::Scalar
          scalar(node.value, node.tag, node.plain)
        else
          raise ArgumentError, "YAML aliases are unsupported"
        end
      end

      def mapping(pairs)
        result = {}
        pairs.each do |key, value|
          name = yield key
          raise ArgumentError, "YAML mapping keys must be strings" unless name.is_a?(String)
          raise ArgumentError, "duplicate YAML key #{name.inspect}" if result.key?(name)

          result[name] = yield value
        end
        result
      end

      def scalar(text, tag, plain)
        return plain ? bare_scalar(text) : text unless tag

        case tag.sub(TAG_PREFIX, "")
        when "str" then text
        when "null" then nil
        when "bool", "bool#yes", "bool#no" then BARE_SCALARS.fetch(text.downcase)
        when "int" then Integer(text)
        when "float" then Float(text)
        else
          raise ArgumentError, "unsupported YAML tag #{tag.inspect}"
        end
      rescue IndexError
        raise ArgumentError, "invalid YAML scalar #{text.inspect}"
      end

      def bare_scalar(text)
        folded = text.downcase
        return BARE_SCALARS[folded] if BARE_SCALARS.key?(folded)
        return text.to_i if text.index(/\A[-+]?\d+\z/)
        return Float(text) if text.index(/\A[-+]?\d+\.\d+(?:e[-+]?\d+)?\z/i)

        text
      end

      def check_depth(depth)
        raise ArgumentError, "YAML configuration is too deeply nested" if depth > 64
      end

      def check_tag(tag, kind)
        raise ArgumentError, "unsupported YAML tag #{tag.inspect}" if tag && tag != TAG_PREFIX + kind
      end
    end
  end
end
