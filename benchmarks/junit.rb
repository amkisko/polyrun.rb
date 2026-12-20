# frozen_string_literal: true

require_relative "contracts"
require "polyrun/reporting/junit"

module JunitPressure
  include ContractPressure
  extend self

  Junit = Polyrun::Reporting::Junit
  STAGES = %w[parse_us xml_us csv_us markdown_us].freeze

  def check(resources)
    gate(resources: resources, script: __FILE__)
  end

  def fixture(size)
    examples = Array.new(size) do |index|
      status = %w[passed failed pending passed][index % 4]
      row = {file_path: "./spec/item_#{index % 64}.rb", full_description: "case #{index} <&> | ä",
             run_time: 0.125, status: status}
      if status == "failed"
        row[:exception] = {message: "expected 2, got 1", backtrace: ["line 1", "line 2"]}
      end
      row
    end
    JSON.generate(examples: examples, summary: {example_count: size, failure_count: size / 4,
      pending_count: size / 4, errors_outside_of_examples_count: 1})
  end

  def run(input, size)
    start = clock
    doc = Junit.parse_input(JSON.parse(input))
    doc["hostname"] = "runner"
    parsed = clock
    xml = Junit.emit_xml(doc)
    emitted = clock
    csv = Junit.emit_csv(doc)
    exported = clock
    markdown = Junit.emit_markdown(doc)
    finished = clock
    raise "incorrect counts" unless xml.include?(%(tests="#{size + 1}" failures="#{size / 4}" errors="1" skipped="#{size / 4}"))
    raise "missing CSV rows" unless csv.count("\n") == size + 2 && csv.include?(",error,")
    raise "missing Markdown errors" unless markdown.include?("| errors | 1 |") && markdown.include?("1 error outside examples")
    times = [parsed - start, emitted - parsed, exported - emitted, finished - exported]
    digest = Digest::SHA256.new.update(xml).update(csv).update(markdown).hexdigest
    [STAGES.zip(times).to_h, digest, xml.bytesize + csv.bytesize + markdown.bytesize]
  end

  def sample(size)
    input = fixture(size)
    _, expected, bytes = run(input, size)
    GC.start
    before = GC.stat(:total_allocated_objects)
    cpu = clock(Process::CLOCK_PROCESS_CPUTIME_ID)
    wall = clock
    rows = Array.new(3) do
      stages, digest, length = run(input, size)
      raise "unstable results" unless digest == expected && length == bytes
      stages
    end
    elapsed = clock - wall
    used = clock(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu
    allocated = GC.stat(:total_allocated_objects) - before
    percentiles(rows).merge("wall_us" => elapsed, "cpu_us" => used, "allocated_objects" => allocated,
      "storage_bytes" => 0, "output_bytes" => bytes, "digest" => expected)
  end

  def calibrate(size)
    synthetic = (1..20).map { |i| STAGES.each_with_index.to_h { |name, j| [name, i + 100 * j] } }
    check = percentiles(synthetic)
    raise "mixed stages" unless check.values_at(*STAGES) == [19, 119, 219, 319]
    direct = sample(size)
    raise "invalid CPU" unless direct.fetch("cpu_us").positive?
    raise "invalid timing" unless STAGES.all? { |key| direct.fetch(key).between?(1, direct.fetch("wall_us") - 1) }

    {"calibration" => check, "direct" => direct}
  end
end

if $PROGRAM_NAME == __FILE__
  mode = ARGV.fetch(0)
  size = Integer(ARGV.fetch(1, "2048"))
  abort "positive multiple of four required" unless size.positive? && (size % 4).zero?
  case mode
  when "calibrate" then puts JSON.generate(JunitPressure.calibrate(size))
  when "measure" then puts JSON.generate(JunitPressure.sample(size))
  when "gate", "resources" then JunitPressure.check(mode == "resources")
  else abort "expected calibrate, measure, gate or resources"
  end
end
