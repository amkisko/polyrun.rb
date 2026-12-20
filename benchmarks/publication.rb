# frozen_string_literal: true

require_relative "contracts"
require "tmpdir"
require "polyrun/reporting/junit"

module PublicationPressure
  include ContractPressure
  extend self

  FORMATS = %w[xml csv markdown].freeze
  STAGES = FORMATS.map { |format| "#{format}_us" }.freeze

  def check(resources)
    gate(resources: resources, script: __FILE__)
  end

  def fixture(root, size)
    Array.new(4) do |part|
      rows = Array.new(size / 4) do |index|
        status = %w[passed failed pending error][index % 4]
        row = {classname: "spec/part_#{part}.rb", name: "test #{index} | ä", time: 0.125, status: status}
        if status == "failed" || status == "error"
          row[:failure] = {message: 'expected "one", got two', body: "tag <&>\nline"}
        end
        row
      end
      path = File.join(root, "part-#{part}.json")
      File.write(path, JSON.generate(testcases: rows))
      path
    end
  end

  def publish(paths, root, size)
    stages = {}
    digest = Digest::SHA256.new
    FORMATS.each do |format|
      output = File.join(root, "report.#{format}")
      start = clock
      Polyrun::Reporting::Junit.merge_rspec_json_files(paths, output_path: output, format: format)
      stages["#{format}_us"] = clock - start
      data = File.read(output)
      verify(format, data, size)
      data.sub!(/hostname="[^"]*"/, 'hostname="runner"') if format == "xml"
      data.sub!(/^\| hostname \| .*$/, "| hostname | runner |") if format == "markdown"
      digest.update(data)
    end
    [stages, digest.hexdigest]
  end

  def verify(format, data, size)
    count = size / 4
    case format
    when "xml"
      raise "wrong totals" unless data.include?(%(tests="#{size}" failures="#{count}" errors="#{count}" skipped="#{count}"))
    when "csv"
      raise "missing CSV rows" unless data.count("\n") == size + 1
    when "markdown"
      raise "missing errors" unless data.include?("| errors | #{count} |")
    end
  end

  def sample(size)
    Dir.mktmpdir do |root|
      paths = fixture(root, size)
      _, expected = publish(paths, root, size)
      GC.start
      before = GC.stat(:total_allocated_objects)
      cpu = clock(Process::CLOCK_PROCESS_CPUTIME_ID)
      wall = clock
      rows = Array.new(3) do
        stages, digest = publish(paths, root, size)
        raise "unstable results" unless digest == expected
        stages
      end
      elapsed = clock - wall
      used = clock(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu
      allocated = GC.stat(:total_allocated_objects) - before
      percentiles(rows).merge("wall_us" => elapsed, "cpu_us" => used, "allocated_objects" => allocated,
        "storage_bytes" => storage(root, paths), "digest" => expected)
    end
  end

  def storage(root, paths)
    files = Dir.children(root)
    raise "unexpected files" unless files.size == paths.size + FORMATS.size

    files.sum { |name| File.size(File.join(root, name)) }
  end

  def calibrate(size)
    synthetic = (1..20).map { |i| STAGES.each_with_index.to_h { |name, j| [name, i + 100 * j] } }
    check = percentiles(synthetic)
    raise "mixed stages" unless check.values_at(*STAGES) == [19, 119, 219]
    direct = sample(size)
    raise "invalid CPU" unless direct.fetch("cpu_us").positive?
    raise "invalid timing" unless STAGES.all? { |key| direct.fetch(key).between?(1, direct.fetch("wall_us") - 1) }

    {"calibration" => check, "direct" => direct}
  end
end

if $PROGRAM_NAME == __FILE__
  mode = ARGV.fetch(0)
  size = Integer(ARGV.fetch(1, "2048"))
  abort "positive multiple of sixteen required" unless size.positive? && (size % 16).zero?
  case mode
  when "calibrate" then puts JSON.generate(PublicationPressure.calibrate(size))
  when "measure" then puts JSON.generate(PublicationPressure.sample(size))
  when "gate", "resources" then PublicationPressure.check(mode == "resources")
  else abort "expected calibrate, measure, gate or resources"
  end
end
