module Polyrun
  module Mutation
    module Operators
      class Literal
        def call(node)
          replacements = case node
          when Prism::TrueNode then ["false"]
          when Prism::FalseNode then ["true"]
          when Prism::NilNode then ["true"]
          when Prism::IntegerNode then ["0", "1", (node.value + 1).to_s]
          when Prism::FloatNode then ["0.0", "1.0"]
          when Prism::StringNode, Prism::InterpolatedStringNode then ['""']
          when Prism::ArrayNode then ["[]"]
          when Prism::HashNode then ["{}"]
          else []
          end
          replacements.map { |value| [node.location, value, "literal"] }
        end
      end

      class Operator
        REPLACEMENTS = {"==" => "!=", "!=" => "==", ">" => "<=", ">=" => "<", "<" => ">=", "<=" => ">",
                        "+" => "-", "-" => "+", "*" => "/", "/" => "*", "&" => "|", "|" => "&"}.freeze

        def call(node)
          return [] unless node.is_a?(Prism::CallNode) && node.message_loc

          replacement = REPLACEMENTS[node.name.to_s]
          replacement ? [[node.message_loc, replacement, "operator"]] : []
        end
      end

      class Body
        Replacement = Struct.new(:start_offset, :end_offset, :start_line) do
          def length
            end_offset - start_offset
          end
        end

        def call(node)
          return [] unless node.is_a?(Prism::DefNode)

          return %w[false true 0].map { |value| [node.end_keyword_loc.copy(length: 0), ";#{value};", "body"] } unless node.body

          location = body_location(node)
          %w[nil false true 0].map { |value| [location, value, "body"] }
        end

        def body_location(node)
          body = node.body
          return body.location unless body.is_a?(Prism::BeginNode) && body.begin_keyword_loc.nil?

          start = body.statements || body.rescue_clause || body.else_clause || body.ensure_clause
          finish = implicit_body_end(body)
          return body.location unless start && finish

          Replacement.new(start.location.start_offset, finish, start.location.start_line)
        end

        def implicit_body_end(body)
          clauses = [body.statements, body.else_clause, body.ensure_clause]
          rescue_clause = body.rescue_clause
          while rescue_clause
            clauses << rescue_clause
            rescue_clause = rescue_clause.subsequent
          end
          clauses.compact.map { |clause| clause_end(clause) }.max
        end

        def clause_end(clause)
          return clause.location.end_offset if clause.is_a?(Prism::StatementsNode)
          return clause.statements.location.end_offset if clause.statements
          return clause.ensure_keyword_loc.end_offset if clause.is_a?(Prism::EnsureNode)

          clause.location.end_offset
        end
        private :implicit_body_end, :clause_end, :body_location
      end

      REGISTRY = {"literal" => Literal.new, "operator" => Operator.new, "body" => Body.new}.freeze
      STANDARD = REGISTRY.values.freeze

      def self.select(names)
        names.map { |name| REGISTRY.fetch(name) }
      end
    end
  end
end
