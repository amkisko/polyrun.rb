require "spec_helper"

RSpec.describe Polyrun::Reporting::Junit do
  around do |example|
    Dir.mktmpdir { |dir| with_chdir(dir) { example.run } }
  end

  let(:input) { JSON.generate(examples: [{status: "passed", description: "success"}]) }

  it "isolates CI producers from a previous complete generation with the same indexes" do
    FileUtils.mkdir_p("spec/support")
    FileUtils.cp(File.expand_path("../../support/junit_formatter.rb", __dir__), "spec/support")
    File.write("spec/run_spec.rb", <<~RUBY)
      require_relative "support/junit_formatter"
      RSpec.describe("fresh") { it("passes") { expect(1).to eq(1) } }
    RUBY
    FileUtils.mkdir_p("tmp")
    File.write("tmp/rspec-0.json", input)
    File.write("tmp/rspec-1.json", input)
    directory = Dir.mktmpdir("generation", Dir.pwd)
    env = {"CI" => "1", "POLYRUN_SHARD_INDEX" => "0", "POLYRUN_RSPEC_REPORT_DIR" => directory}
    lib = File.expand_path("../../../lib", __dir__)
    output, status = Open3.capture2e(env, RbConfig.ruby, "-I", lib, "-S", "rspec", "spec/run_spec.rb")
    expect(status).to be_success, output
    expect(File.read("tmp/rspec-0.json")).to eq(input)
    files = [0, 1].map { |index| File.join(directory, "rspec-#{index}.json") }
    expect(JSON.parse(File.read(files.first)).dig("summary", "example_count")).to eq(1)
    expect(polyrun("report-junit", "-i", files.first, "-i", files.last).last.exitstatus).to eq(2)
  end

  it "leaves the previous report intact when syncing the replacement fails" do
    File.write("report.xml", "previous")
    allow_any_instance_of(File).to receive(:fsync).and_raise(Errno::EIO)
    expect { described_class.write_from_hash(JSON.parse(input), output_path: "report.xml") }
      .to raise_error(Polyrun::Error)
    expect(File.read("report.xml")).to eq("previous")
    expect(Dir.children(".")).to eq(["report.xml"])
  end

  it "signals uncertain durability when directory sync fails after replacement" do
    File.write("report.xml", "previous")
    allow_any_instance_of(File).to receive(:fsync).and_wrap_original do |sync|
      raise Errno::EIO if sync.receiver.stat.directory?

      sync.call
    end
    expect { described_class.write_from_hash(JSON.parse(input), output_path: "report.xml") }
      .to raise_error(Polyrun::Error, /replaced/)
    expect(File.read("report.xml")).to include("success")
  end

  it "distinguishes an empty producer list from an empty suite" do
    File.write("report.xml", "previous")
    expect { described_class.merge_rspec_json_files([], output_path: "report.xml") }.to raise_error(Polyrun::Error)
    expect(File.read("report.xml")).to eq("previous")
    File.write("empty.json", JSON.generate(examples: []))
    described_class.merge_rspec_json_files(["empty.json"], output_path: "report.xml")
    expect(File.read("report.xml")).to include('tests="0"')
  end

  it "reports a producer file lost during the merge without replacing the previous report" do
    File.write("first.json", input)
    File.write("report.xml", "previous")
    expect { described_class.merge_rspec_json_files(%w[first.json lost.json], output_path: "report.xml") }
      .to raise_error(Polyrun::Error, /lost.json/)
    expect(File.read("report.xml")).to eq("previous")
  end

  it "keeps the previous report visible if publication stops immediately before replacement" do
    File.write("report.xml", "previous")
    pid = fork do
      allow(File).to receive(:rename).and_wrap_original do |rename, source, destination|
        exit! 18 if File.basename(destination) == "report.xml"
        rename.call(source, destination)
      end
      described_class.write_from_hash(JSON.parse(input), output_path: "report.xml")
      exit! 0
    end
    expect(Process.wait2(pid).last.exitstatus).to eq(18)
    expect(File.read("report.xml")).to eq("previous")
  end

  it "keeps the previous report intact after a real file size error and permits a later retry" do
    File.write("report.xml", "previous")
    File.chmod(0o640, "report.xml")
    File.write("input.json", input)
    pid = fork do
      Signal.trap("XFSZ", "IGNORE")
      Process.setrlimit(:FSIZE, 64)
      described_class.write_from_json_file("input.json", output_path: "report.xml")
      exit! 0
    rescue Polyrun::Error
      exit! 2
    rescue Errno::EFBIG
      exit! 1
    end
    status = Process.wait2(pid).last
    expect(File.read("report.xml")).to eq("previous")
    expect(status.exitstatus).to eq(2)
    expect(Dir.children(".").sort).to eq(%w[input.json report.xml])
    described_class.write_from_json_file("input.json", output_path: "report.xml")
    expect(File.stat("report.xml").mode & 0o777).to eq(0o640)
    expect(File.read("report.xml")).to include("success")
  end

  it "never overwrites a source even through another name or a merged input" do
    File.write("first.json", input)
    File.write("second.json", input)
    File.symlink("second.json", "alias")
    expect { described_class.write_from_json_file("first.json", output_path: "./first.json") }
      .to raise_error(Polyrun::Error)
    expect { described_class.merge_rspec_json_files(%w[first.json second.json], output_path: "alias") }
      .to raise_error(Polyrun::Error)
    expect(File.read("first.json")).to eq(input)
    expect(File.read("second.json")).to eq(input)
  end

  it "reports an unavailable destination through the CLI" do
    File.write("test.json", input)
    _, status = polyrun("report-junit", "-i", "test.json", "-o", "missing/out.xml")
    expect(status.exitstatus).to eq(2)
  end

  it "requires each named producer and ignores extra JSON from other runs" do
    inputs = Array.new(5) { |i| "rspec-#{i}.json" }
    (inputs - ["rspec-2.json"] + ["rspec-9.json"]).each { |path| File.write(path, input) }
    args = inputs.flat_map { |path| ["-i", path] }
    File.write("junit.xml", "previous")
    expect(polyrun("report-junit", *args).last.exitstatus).to eq(2)
    expect(File.read("junit.xml")).to eq("previous")
    File.write("rspec-2.json", input)
    expect(polyrun("report-junit", *args).last.exitstatus).to eq(0)
    expect(File.read("junit.xml")).to include('tests="5"')
  end

  it "publishes the installed standalone RSpec formatter's report in its original directory" do
    File.write("run_spec.rb", <<~RUBY)
      require "polyrun/reporting/rspec_junit"
      Polyrun::Reporting::RspecJunit.install!(only_if: -> { true })
      RSpec.describe("isolated") { it("passes") { Dir.chdir("other") } }
    RUBY
    Dir.mkdir("other")
    lib = File.expand_path("../../../lib", __dir__)
    output, status = Open3.capture2e(RbConfig.ruby, "-I", lib, "-S", "rspec", "run_spec.rb")
    expect(status).to be_success, output
    expect(File.read("coverage/junit-coverage.xml")).to include("isolated passes")
  end
end
