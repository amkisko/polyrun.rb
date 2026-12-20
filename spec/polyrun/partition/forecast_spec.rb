require "spec_helper"
require_relative "../../../benchmarks/forecast"

RSpec.describe Polyrun::Partition::Plan do
  it "bounds the five-worker optimum on the recorded slowdown" do
    training, holdout = Forecast.sample[2, 2]
    result = Forecast.compare([training], holdout)
    expect(result.fetch(:files)).to eq(179)
    expect(result.dig(:lower_us, 5)).to eq(61_696_802)
    expect(result.dig(:upper_us, 5)).to be_between(61_696_802, 61_696_878)
    expect(result.dig(:last, :peaks_us, 5)).to be <= 76_481_809
  end

  it "refuses partial runs and invalid times before aggregating by file" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "run.json")
      example = {file_path: "a", status: "passed", run_time: 2}
      summary = {failure_count: 0, errors_outside_of_examples_count: 1}
      File.write(path, JSON.generate(summary: summary, examples: [example]))
      expect { Scheduling.file_times(path) }.to raise_error(RuntimeError, /incomplete/)
      summary[:errors_outside_of_examples_count] = 0
      File.write(path, JSON.generate(summary: summary, examples: [example, example.merge(run_time: -1)]))
      expect { Scheduling.file_times(path) }.to raise_error(RuntimeError, /duration/)
    end
  end

  it "distinguishes changing time units from moving work between workers" do
    costs = {"a" => 5, "b" => 2, "c" => 2}
    scaled = Forecast.compare([costs], costs.transform_values { |v| v * 3 })
    expect(scaled.fetch(:last)).to include(mae_us: 6, variation: 0)
    expect(scaled.dig(:last, :peaks_us, 2)).to eq(15)

    shifted = Forecast.compare([costs], {"a" => 1, "b" => 4, "c" => 4})
    expect(shifted.dig(:last, :variation)).to be_within(1e-12).of(4.0 / 9)
    expect(shifted.dig(:last, :peaks_us, 2)).to eq(8)
    expect(shifted.dig(:lower_us, 2)).to eq(5)
    expect(shifted.dig(:upper_us, 2)).to eq(5)
  end

  it "uses only past observations for each forecast on a common file cohort" do
    history = [1, 3, 11].map { |v| {"a" => v, "gone" => 20} }
    result = Forecast.compare(history, {"a" => 20, "new" => 30})
    expect(result.fetch(:files)).to eq(1)
    expect(result.dig(:median, :mae_us)).to eq(17)
    expect(result.dig(:mean, :mae_us)).to eq(15)
    expect(result.dig(:ewma, :mae_us)).to eq(13)
    expect(result.dig(:maximum, :mae_us)).to eq(9)
  end
end
