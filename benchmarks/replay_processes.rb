# frozen_string_literal: true

require "open3"
require "json"
require "tmpdir"
require "rbconfig"

module ReplayProcesses
  extend self
  def replay(index, root, id = "trace")
    args = [RbConfig.ruby, "-Ilib", "bin/polyrun", "property", "replay", "--root", root,
            "--seed", "42", "--index", index.to_s, "--id", id]
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond)
    path = File.join(root, "draw-#{index}")
    output, _, status = Open3.capture3({"DRAW_FILE" => path}, *args)
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond) - started
    data = JSON.parse(output)
    if id == "trace"
      data["inputs"] = File.readlines(path, chomp: true)
      File.unlink(path)
      raise "wrong status" unless status.exitstatus == (data["status"] == "FAIL" ? 1 : 0)
    else
      raise "missing timeout" unless status.exitstatus == 3 && data["reason"] == "timeout"
    end
    [data, elapsed]
  end

  def sample
    Dir.mktmpdir do |root|
      File.write(File.join(root, "polyrun.yml"), "quality:\n  property:\n    enabled: true\n    files: [checks.rb]\n    timeout: 1\n")
      File.write(File.join(root, "checks.rb"), <<~CHECK)
        g = Polyrun::Property
        g.check(:trace, input: g.integer(min: 0, max: 10)) do |v, check|
          File.open(ENV.fetch("DRAW_FILE"), "a") { |file| file.puts(v) }
          sleep(0.01 * v)
          check.assert("draw_\#{v}", v.even?)
        end
        g.check(:slow, input: g.boolean) do |_, check|
          sleep 3
          File.write("late", "unexpected")
          check.assert(:finished, true)
        end
      CHECK
      serial = (0...12).map { |i| replay(i, root) }
      parallel = (0...12).to_a.reverse.each_slice(4).flat_map do |batch|
        batch.map { |i| Thread.new { replay(i, root) } }.map(&:value)
      end.reverse
      raise "replay mismatch" unless serial.map(&:first) == parallel.map(&:first)
      outcomes = serial.map { |data,_| data["status"] }.tally
      raise "no contrast" unless outcomes.keys.sort == %w[FAIL PASS]
      timeout = replay(0, root, "slow").last
      sleep 2.2
      raise "late callback" if File.exist?(File.join(root, "late"))
      {ruby: RUBY_VERSION, outcomes: outcomes, inputs: serial.map { |data, _| data["inputs"] }, serial_us: serial.map(&:last), parallel_us: parallel.map(&:last),
       timeout_us: timeout, timeout_seconds: 1}
    end
  end
end

puts JSON.generate(ReplayProcesses.sample)
