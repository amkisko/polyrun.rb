module Polyrun
  module Legacy
    module WorkerWait
      module_function

      def now
        if Process.respond_to?(:clock_gettime)
          Process.clock_gettime(Process::CLOCK_MONOTONIC)
        else
          Time.now.to_f
        end
      end

      def wait(children, timeout)
        return wait_in_order(children) unless timeout

        failed_index = nil
        failed_status = 0
        until children.empty?
          children.delete_if do |pid, index, _started, failure|
            unless failure
              result = Process.waitpid2(pid, Process::WNOHANG)
              failure = exit_code(result.last) if result
            end
            next false unless failure

            if failure != 0 && (failed_index.nil? || index < failed_index)
              failed_index = index
              failed_status = failure
            end
            true
          end
          time = now
          overdue = children.find { |_pid, _index, started| time - started >= timeout }
          if overdue
            warn "polyrun run-shards: shard #{overdue[1]} timed out after #{timeout}s"
            return 124
          end
          sleep([0.02, timeout].min) unless children.empty?
        end

        failed_status
      end

      def wait_in_order(children)
        result = 0
        until children.empty?
          pid, _index, _started, failure = children.first
          failure ||= exit_code(Process.waitpid2(pid).last)
          children.shift
          result = failure if result == 0
        end
        result
      end

      def exit_code(status)
        status.exitstatus || (128 + status.termsig)
      end

      def stop(children)
        children.each { |pid, _index, _started, _failure| kill_group(pid) if pid }
        children.each { |pid, _index, _started, _failure| reap(pid) if pid }
      end

      def kill_group(pid)
        Process.kill("KILL", -pid)
      rescue Errno::ESRCH
        begin
          Process.kill("KILL", pid)
        rescue Errno::ESRCH
        end
      end

      def reap(pid)
        Process.waitpid(pid)
      rescue Errno::ECHILD
      end
    end
  end
end
