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

        order = children.map { |child| child.first }
        results = {}
        until children.empty?
          children.delete_if do |pid, _index, _started|
            result = Process.waitpid2(pid, Process::WNOHANG)
            results[pid] = exit_code(result.last) if result
            result
          end
          time = now
          overdue = children.find { |_pid, _index, started| time - started >= timeout }
          if overdue
            warn "polyrun run-shards: shard #{overdue[1]} timed out after #{timeout}s"
            return 124
          end
          sleep([0.02, timeout].min) unless children.empty?
        end

        failed = order.find { |pid| results[pid] != 0 }
        failed ? results[failed] : 0
      end

      def wait_in_order(children)
        result = 0
        until children.empty?
          _, status = Process.waitpid2(children.first.first)
          children.shift
          result = exit_code(status) if result == 0
        end
        result
      end

      def exit_code(status)
        status.exitstatus || (128 + status.termsig)
      end

      def stop(children)
        children.each { |pid, _index, _started| kill_group(pid) }
        children.each { |pid, _index, _started| reap(pid) }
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
