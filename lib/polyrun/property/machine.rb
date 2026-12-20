# frozen_string_literal: true

require_relative "../quality/evidence"

module Polyrun
  module Property
    class Machine
      Command = ::Data.define(:name, :args, :guard, :weight, :predict, :apply, :reject)

      def initialize(initial:, subject:, observe:, cleanup:, terminal: nil)
        @initial, @subject, @observe, @cleanup, @terminal = initial, subject, observe, cleanup, terminal
        @commands = {}
        @invariants = {}
      end

      def command(name, args:, predict:, apply:, guard: nil, weight: 1, reject: false)
        raise ArgumentError unless Property.valid_label?(name) && !@commands.key?(name.to_s)
        raise ArgumentError unless weight.is_a?(Integer) && weight.between?(1, Draw::SAFE) && [true, false].include?(reject)
        raise ArgumentError unless args.is_a?(Generator) || args.respond_to?(:call)

        @commands[name.to_s] = Command.new(name.to_s, args, guard, weight, predict, apply, reject)
      end

      def invariant(name, &test)
        raise ArgumentError unless Property.valid_label?(name) && test && !@invariants.key?(name.to_s)

        @invariants[name.to_s] = test
      end

      def execute(draw, steps)
        raise ArgumentError unless steps.is_a?(Integer) && steps.between?(1, 1000) && @commands.any? && @invariants.any?
        raise ArgumentError if @commands.values.sum(&:weight) > Draw::SAFE

        counts = {"requested_steps" => steps, "executed_steps" => 0, "accepted_transitions" => 0,
                  "expected_rejections" => 0, "terminal_cases" => 0, "commands" => Hash.new(0)}
        model = snapshot(@initial.call)
        subject = @subject.call
        begin
          outcome = catch(:stop_sequence) { sequence(model, subject, draw, steps, counts) }
        ensure
          cleaned = @cleanup.call(subject)
        end
        [cleaned.equal?(false) ? :cleanup_failed : outcome, counts]
      rescue Limit
        raise
      rescue
        [:machine_error, counts]
      end

      private

      def snapshot(value)
        JSON.parse(Quality::Evidence.encode(value), freeze: true)
      end

      def choose(state, draw)
        eligible = @commands.keys.sort.filter_map do |name|
          item = @commands.fetch(name)
          item if !item.guard || item.guard.call(state)
        end
        throw :stop_sequence, :dead_end if eligible.empty?

        choice = draw.pick(eligible.sum(&:weight))
        eligible.find { |item| (choice -= item.weight).negative? }
      end

      def sequence(state, subject, draw, steps, counts)
        validate(state, snapshot(@observe.call(subject)), "initial", "initial")
        steps.times do |index|
          if @terminal&.call(state)
            return :empty_trace if index.zero?

            counts["terminal_cases"] += 1
            break
          end
          command = choose(state, draw)
          state = transition(command, state, subject, draw)
          counts["executed_steps"] += 1
          counts["commands"][command.name] += 1
          counts[command.reject ? "expected_rejections" : "accepted_transitions"] += 1
        end
        :pass
      end

      def prediction(command, state, draw)
        generator = command.args.respond_to?(:call) ? command.args.call(state) : command.args
        raise ArgumentError unless generator.is_a?(Generator)

        args = generator.draw(draw)
        prediction = command.predict.call(state, snapshot(args))
        raise ArgumentError unless prediction.is_a?(Array) && prediction.size == 2

        target = snapshot(prediction.first)
        raise ArgumentError if command.reject && !target.eql?(state)

        [args, target, prediction.last]
      end

      def transition(command, state, subject, draw)
        args, target, expected = prediction(command, state, draw)
        before = snapshot(@observe.call(subject)) if command.reject
        actual = command.apply.call(subject, args)
        fail_step(command.name, "result", "result") unless actual.eql?(expected)
        observed = snapshot(@observe.call(subject))
        fail_step(command.name, "rejection", "unchanged") if command.reject && !observed.eql?(before)
        validate(target, observed, command.name, "invariant")
        target
      end

      def validate(model, seen, name, phase)
        @invariants.each { |label, test| fail_step(name, phase, label) unless test.call(model, seen).equal?(true) }
      end

      def fail_step(name, phase, label)
        throw :stop_sequence, {"command" => name, "phase" => phase, "label" => label, "kind" => "assertion"}
      end
    end
  end
end
