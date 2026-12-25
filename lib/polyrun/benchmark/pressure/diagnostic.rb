# frozen_string_literal: true

require "json"
require "stackprof"
require "stringio"

mode = ARGV.shift.to_sym
probe = ARGV.shift
$PROGRAM_NAME = probe
output = $stdout
$stdout = StringIO.new
result = StackProf.run(mode: mode) { load probe }
frames = result.fetch(:frames).values.max_by(30) { |row| row.fetch(:samples) }
output.puts JSON.generate(mode: mode, samples: result.fetch(:samples),
  frames: frames.map { |row| row.slice(:name, :samples, :total_samples) })
