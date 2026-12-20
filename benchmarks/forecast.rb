# frozen_string_literal: true

require_relative "scheduling"

# Pass successful RSpec JSON reports in chronological order. Each fold uses
# only the files with observations in every run through the current holdout.
module Forecast
  WORKERS = [2, 3, 5].freeze
  module_function

  def sample
    rows = JSON.parse(File.read(File.join(__dir__, "forecast-sample.json")))
    rows.transpose.map do |times|
      times.each_with_index.to_h { |duration, index| [format("file_%04d", index), duration] }.compact
    end
  end

  def estimates(values)
    sorted = values.sort
    middle = values.size / 2
    {
      last: values.last,
      maximum: sorted.last,
      mean: values.sum.fdiv(values.size).round,
      median: ((sorted[middle] + sorted[(values.size - 1) / 2]) / 2.0).round,
      ewma: values.reduce { |prior, value| (prior + value) / 2.0 }.round
    }
  end

  def peaks(actual, prediction)
    WORKERS.to_h { |workers| [workers, Scheduling.assess(actual, workers, prediction).fetch(:peak)] }
  end

  def score(actual, prediction)
    observed = actual.values.sum
    expected = prediction.values.sum
    error = actual.sum { |path, value| (value - prediction.fetch(path)).abs }
    distance = actual.sum { |path, value| (value * expected - prediction.fetch(path) * observed).abs }
    {
      mae_us: error.fdiv(actual.size),
      variation: expected.zero? ? nil : distance.fdiv(2 * observed * expected),
      peaks_us: peaks(actual, prediction)
    }
  end

  def compare(history, holdout)
    raise ArgumentError, "missing training run" if history.empty?

    paths = history.reduce(holdout.keys) { |common, run| common & run.keys }.sort
    actual = holdout.slice(*paths)
    raise ArgumentError, "no shared positive work" unless actual.values.sum.positive?

    forecasts = paths.to_h { |path| [path, estimates(history.map { |run| run.fetch(path) })] }
    lower = WORKERS.to_h do |workers|
      average = (actual.values.sum + workers - 1) / workers
      [workers, [average, actual.values.max].max]
    end
    report = {files: paths.size, total_us: actual.values.sum, lower_us: lower, upper_us: peaks(actual, actual)}
    forecasts.values.first.each_key do |method|
      report[method] = score(actual, forecasts.transform_values { |entry| entry.fetch(method) })
    end
    report
  end
end

if $PROGRAM_NAME == __FILE__
  runs = if ARGV == ["--sample"]
    Forecast.sample
  elsif ARGV.length >= 2
    ARGV.map { |path| Scheduling.file_times(path) }
  else
    abort "usage: forecast.rb --sample | FIRST.json ... LAST.json"
  end
  history = []
  folds = runs.filter_map do |current|
    result = Forecast.compare(history, current) unless history.empty?
    history << current
    result
  end
  puts JSON.pretty_generate(folds)
end
