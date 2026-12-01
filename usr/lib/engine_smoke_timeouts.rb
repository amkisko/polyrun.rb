# frozen_string_literal: true

require "timeout"

module EngineSmokeTimeouts
  private

  def verify_timeouts
    verify_wall_timeout
    verify_idle_timeout
    verify_interrupt("TERM", 143)
    verify_interrupt("INT", 130)
  end

  def verify_wall_timeout
    write("wait.sh", <<~SH)
      /bin/sh descendant.sh "$POLYRUN_SHARD_INDEX" &
      wait
    SH
    write("descendant.sh", <<~SH)
      touch "ready-$1"
      sleep 5
      touch "survived-$1"
    SH
    polyrun("run-shards", "--paths-file", "paths.txt", "--workers", "2", "--worker-timeout", "2",
      "--", "/bin/sh", "wait.sh", status: 1, diagnostic: "exit 124")
    (0..1).each do |index|
      ready = File.join(@directory, "ready-#{index}")
      survived = File.join(@directory, "survived-#{index}")
      abort "Worker descendant #{index} did not start" unless File.file?(ready)
      abort "Worker descendant #{index} survived the timeout" if File.file?(survived)
    end
  end

  def verify_idle_timeout
    write("idle.rb", <<~RUBY)
      stamp = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      File.write(ENV.fetch("POLYRUN_WORKER_PING_FILE"), stamp.to_s)
      sleep 10
    RUBY
    polyrun("run-shards", "--paths-file", "paths.txt", "--workers", "2", "--worker-idle-timeout", "2",
      "--", @ruby, "idle.rb", status: 1, diagnostic: "exit 125")
  end

  def verify_interrupt(signal, expected_status)
    write("interrupt.sh", <<~SH)
      trap 'touch "stopped-$1-$POLYRUN_SHARD_INDEX"; exit' TERM
      sleep 0.2
      touch "waiting-$1-$POLYRUN_SHARD_INDEX"
      sleep 15
    SH
    arguments = ["run-shards", "--paths-file", "paths.txt", "--workers", "2", "--worker-timeout", "30",
      "--", "/bin/sh", "interrupt.sh", signal]
    output = File.join(@directory, "interrupt.log")
    pid = Process.spawn(@environment, @ruby, @bin, *arguments, chdir: @directory, out: output, err: [:child, :out])
    waiter = Process.detach(pid)
    Timeout.timeout(20) do
      sleep(0.05) until worker_markers?("waiting-#{signal}")
      Process.kill(signal, pid)
      status = waiter.value
      unless status.exitstatus == expected_status && worker_markers?("stopped-#{signal}")
        abort "#{signal} did not stop both workers (status #{status.exitstatus || status.termsig})\n#{File.read(output)}"
      end
    end
  ensure
    if waiter&.alive?
      Process.kill("KILL", pid)
      waiter.join
    end
  end

  def worker_markers?(prefix)
    (0..1).all? { |index| File.file?(File.join(@directory, "#{prefix}-#{index}")) }
  end
end
