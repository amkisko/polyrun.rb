# frozen_string_literal: true

module Polyrun
  module Property
    class Faults
      class Schedule
        attr_reader :trace, :error

        def initialize(events, sites)
          @events, @sites = events, sites
          @counts = Hash.new(0)
          @trace = []
          @thread = Thread.current
        end

        def at(site)
          name = site.to_s
          unless @thread.equal?(Thread.current) && @sites.key?(name) && !@error
            @error = :schedule_mismatch
            raise ArgumentError
          end
          count = @counts[name] += 1
          event = @events.find { |item| item["site"] == name && item["occurrence"] == count }
          return yield unless event

          if event != @events[@trace.size]
            @error = :schedule_mismatch
            raise ArgumentError
          end
          @trace << event.slice("site", "occurrence", "action").merge("disposition" => "raised")
          raise @sites.fetch(name).fetch(event["error"])
        end
      end

      def initialize(input:, disposable:, sites:, subject:, cleanup:, released:, observe:, verify:, &work)
        raise ArgumentError unless disposable.equal?(true) && work && input.is_a?(Generator)

        @sites = sites.transform_keys(&:to_s).transform_values { |errors| errors.transform_keys(&:to_s) }
        @input, @subject, @cleanup, @released, @observe, @verify, @work = input, subject, cleanup, released, observe, verify, work
      end

      def execute(draw, options)
        events = options.fetch("events")
        events.each do |event|
          type = @sites.dig(event["site"], event["error"])
          raise ArgumentError unless type.is_a?(Class) && type <= StandardError
        end
        value = @input.draw(draw)
        counts = {"plan" => options.fetch("fault_plan"), "plan_digest" => Quality::Evidence.digest(events),
                  "requested" => events.size, "fired" => 0, "control_status" => "INCOMPLETE"}
        result = catch(:stop_faults) do
          control = run(value, Schedule.new([], @sites), true)
          counts["control_status"] = "PASS"
          schedule = Schedule.new(events, @sites)
          tested = run(value, schedule, false)
          counts["trace"] = schedule.trace
          counts["fired"] = schedule.trace.size
          next :not_triggered if schedule.trace.size != events.size
          next :pass if tested.eql?(control)

          events.last.slice("site", "occurrence", "action").merge("kind" => "assertion", "label" => "recovery")
        end
        [result, counts]
      end

      private

      def run(value, schedule, control)
        store = @subject.call
        begin
          @work.call(store, JSON.parse(JSON.generate(value)), schedule)
          throw :stop_faults, schedule.error if schedule.error
          valid = @verify.call(store)
          throw :stop_faults, :control_failed if control && !valid.equal?(true)

          [valid.equal?(true), Quality::Evidence.encode(@observe.call(store))]
        rescue
          throw :stop_faults, schedule.error || (control ? :control_failed : :adapter_error)
        ensure
          release(store)
        end
      end

      def release(store)
        @cleanup.call(store)
        throw :stop_faults, :cleanup_failed unless @released.call(store).equal?(true)
      rescue
        throw :stop_faults, :cleanup_failed
      end
    end
  end
end
