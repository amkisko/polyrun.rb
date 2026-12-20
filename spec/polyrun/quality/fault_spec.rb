require "spec_helper"
require "json"

RSpec.describe "disposable property fault adapter" do
  def run_plan(enabled: true, occurrence: 1, cleanup: true, duplicate: false, extra: [])
    Dir.mktmpdir do |root|
      File.write(File.join(root, "polyrun.yml"), <<~YAML)
        quality:
          property: {enabled: true, cases: 1, files: [checks.rb]}
          faults:
            enabled: #{enabled}
            sites: [after_write]
            plans:
              lost_ack:
                - {site: after_write, occurrence: #{occurrence}, action: raise_error, error: transient}
      YAML
      File.write(File.join(root, "checks.rb"), <<~CHECK)
        g = Polyrun::Property
        g.fault_check(:store, input: g.constant("private_value"), disposable: true,
          sites: {after_write: {transient: IOError}},
          subject: -> { File.open("calls","a") { |f| f.write("s") }; [] },
          cleanup: ->(s) { File.open("calls","a") { |f| f.write("c") }; s.clear },
          released: ->(s) { s.empty? && #{cleanup} },
          observe: ->(s) { s }, verify: ->(s) { !s.empty? }) do |store, input, faults|
          store << input
          begin
            faults.at(:after_write) { :ok }
          rescue IOError
            store << input if #{duplicate}
          end
        end
      CHECK
      out, status = polyrun("property", "run", "--id", "store", "--faults", "lost_ack", "--seed", "42", "--root", root, *extra)
      expect(out).not_to include("private_value")
      calls = File.join(root, "calls")
      [status.exitstatus, JSON.parse(out), File.exist?(calls) ? File.read(calls) : ""]
    end
  end

  it "requires separate permission before creating either subject" do
    [run_plan(enabled: false), run_plan(extra: ["--no-faults"])].each do |code, _, calls|
      expect([code, calls]).to eq([2, ""])
    end
  end

  it "compares the control and an independent recovery with exactly one delivered fault" do
    code, report, calls = run_plan
    expect([code, calls]).to eq([0, "scsc"])
    expect(report.dig("data", "faults")).to include("requested" => 1, "fired" => 1, "control_status" => "PASS")
  end

  it "does not accept an untriggered fault or continue after a cleanup failure" do
    code, report, calls = run_plan(occurrence: 2)
    expect([code, report["reason"], calls]).to eq([3, "not_triggered", "scsc"])
    code, report, calls = run_plan(cleanup: false)
    expect([code, report["reason"], calls]).to eq([3, "cleanup_failed", "sc"])
  end

  it "confirms duplicate effects using two complete pairs" do
    code, report, calls = run_plan(duplicate: true)
    expect([code, calls]).to eq([1, "scscscsc"])
    expect(report.dig("data", "replay", "failure")).to include("site" => "after_write", "occurrence" => 1)
  end

  it "counts each case and keeps the last trace separate from the totals" do
    code, report, calls = run_plan(extra: ["--cases", "3"])
    expect([code, calls]).to eq([0, "scsc" * 3])
    expect(report.dig("data", "faults")).to include("requested" => 3, "fired" => 3)
    expect(report.dig("data", "faults", "trace").size).to eq(1)
  end
end
