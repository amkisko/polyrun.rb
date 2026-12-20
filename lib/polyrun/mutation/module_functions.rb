# frozen_string_literal: true

require "prism"

module Polyrun
  module Mutation
    # Match definition offsets in the same lexical module. A call in a method or branch
    # cannot establish that the module exported a particular body.
    class ModuleFunctions < Prism::Visitor
      attr_reader :offsets, :directives

      def initialize(source)
        @offsets = {}
        @directives = {}
        Prism.parse(source).value.accept(self)
      end

      def visit_module_node(node)
        scan(node.body.body) if node.body.is_a?(Prism::StatementsNode)
        super
      end

      private

      def scan(statements)
        definitions = {}
        exporting = false
        statements.each do |node|
          if node.is_a?(Prism::DefNode) && !node.receiver
            start = node.location.start_offset
            definitions[node.name.to_s] = start
            @offsets[start] = start if exporting
          elsif node.is_a?(Prism::CallNode) && node.receiver.nil?
            if node.name == :module_function
              if node.arguments
                export_named(node, definitions)
              else
                @directives[node.message_loc.start_offset] = []
                exporting = true
              end
            elsif !node.arguments && %i[public protected private].include?(node.name)
              exporting = false
            end
          end
        end
      end

      def export_named(node, definitions)
        arguments = node.arguments.arguments
        return unless arguments.all? { |arg| arg.is_a?(Prism::SymbolNode) }

        @directives[node.message_loc.start_offset] = arguments.map(&:unescaped)
        arguments.each do |arg|
          start = definitions[arg.unescaped]
          @offsets[start] = node.location.start_offset if start
        end
      end
    end
  end
end
