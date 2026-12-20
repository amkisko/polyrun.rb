# frozen_string_literal: true

require "open3"
require "timeout"
require "tmpdir"
require_relative "queue_restart"

module QueueRestartHost
  module_function

  def boot(kernel, guest, disk, mode, point)
    marker = (mode == "cut") ? "CUT_HERE" : "CHECK_OK"
    command = [
      "qemu-system-aarch64", "-machine", "virt,accel=tcg", "-cpu", "max", "-m", "512",
      "-nographic", "-monitor", "none", "-nic", "none", "-no-reboot", "-kernel", kernel, "-initrd", guest,
      "-append", "console=ttyAMA0 rdinit=/start panic=1 quiet mode=#{mode} point=#{point}",
      "-drive", "file=#{disk},format=raw,if=none,id=drive0,cache=writeback", "-device", "virtio-blk-device,drive=drive0"
    ]
    Open3.popen2e(*command) do |input, output, process|
      input.close
      Timeout.timeout(60) do
        found = output.each_line.any? do |line|
          raise line if line.include?("TEST_FAILED") || line.include?("Kernel panic")

          line.strip == marker
        end
        raise "guest stopped before #{point} #{marker}" unless found
      end
    ensure
      Process.kill("KILL", process.pid) if process.alive?
    end
    puts "#{point} #{marker}"
  end

  def run(kernel, guest)
    QueueRestart::POINTS.each do |point|
      Dir.mktmpdir do |root|
        disk = File.join(root, "queue.raw")
        File.open(disk, "wx") { |file| file.truncate(128 * 1024 * 1024) }
        boot(kernel, guest, disk, "cut", point)
        boot(kernel, guest, disk, "check", point)
      end
    end
  end
end

if $PROGRAM_NAME == __FILE__
  abort "expected KERNEL INITRAMFS" unless ARGV.size == 2 && ARGV.all? { |file| File.file?(file) }
  QueueRestartHost.run(*ARGV)
end
