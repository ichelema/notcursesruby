# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "tmpdir"
require "timeout"

# bin/pspec on a test project: the groups, the totals, the single seed, the
# merged reports and coverage, the timeout and the signals.
RSpec.describe "bin/pspec" do
  root = File.expand_path("..", __dir__)
  script = File.join(root, "bin/pspec")

  def write(path, text)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  # A spec that writes the pid of its process and the seed of rspec into
  # tmp/<name>.
  def probe_spec(name, body = "expect(1).to eq(1)")
    write(File.join(@dir, "spec/#{name}_spec.rb"), <<~RUBY)
      RSpec.describe "#{name}" do
        it "writes pid and seed" do
          File.write(File.join(#{File.join(@dir, "tmp").inspect}, "#{name}"), "\#{Process.pid} \#{RSpec.configuration.seed}")
          #{body}
        end
      end
    RUBY
  end

  def env
    # the CI of Ruby 3.1 uses a Gemfile without a lock, with BUNDLE_GEMFILE
    {"BUNDLE_GEMFILE" => @gemfile, "TERM" => "xterm-256color", "LANG" => "C.UTF-8", "LC_ALL" => "C.UTF-8"}
  end

  def run_pspec(*args, extra_env: {})
    Open3.capture3(env.merge(extra_env), RbConfig.ruby, @script, *args, chdir: @dir, stdin_data: "")
  end

  def seen(name) = File.read(File.join(@dir, "tmp", name)).split.map(&:to_i)

  around do |example|
    Dir.mktmpdir("pspec-spec") do |dir|
      @dir = File.realpath(dir)
      @script = script
      @gemfile = ENV.fetch("BUNDLE_GEMFILE", File.join(root, "Gemfile"))
      FileUtils.mkdir_p(File.join(@dir, "tmp"))
      example.run
    end
  end

  it "splits the files with the times (a file without a time counts 1 s) and prints the total of the examples" do
    %w[a b c d].each { |name| probe_spec(name) }
    write(File.join(@dir, "spec/support/spec_times.tsv"), "3.0\tspec/a_spec.rb\n2.0\tspec/b_spec.rb\n1.0\tspec/c_spec.rb\n")
    out, err, status = run_pspec("-j", "2")
    expect([status.exitstatus, err]).to eq([0, ""])
    # LPT: a (3) into the first, b (2) into the second, c (1) into the second (2 < 3), d (1, without a time) into the
    # first (3 = 3)
    expect(seen("a").first).to eq(seen("d").first)
    expect(seen("b").first).to eq(seen("c").first)
    expect(seen("a").first).not_to eq(seen("b").first)
    expect(out).to include("files without a time in spec/support/spec_times.tsv (they count 1.0 s): spec/d_spec.rb")
    expect(out).to include("== process 1/2: 2 files, estimate 4 s", "== process 2/2: 2 files, estimate 3 s")
    expect(out.lines.grep(/\A\d+ examples?, /).last).to eq("4 examples, 0 failures\n")
  end

  it "with a red spec exits with 1, shows the rspec line and the command to repeat the process" do
    probe_spec("a")
    probe_spec("b", "expect(1).to eq(2)")
    out, _, status = run_pspec("-j", "2")
    expect(status.exitstatus).to eq(1)
    expect(out).to match(%r{^rspec \./spec/b_spec\.rb:\d+})
    expect(out).to include("pspec: repeat process").and include("bundle exec rspec spec/b_spec.rb")
    expect(out.lines.grep(/\A\d+ examples?, /).last).to eq("2 examples, 1 failure\n")
  end

  it "with --order rand uses a single seed for all the processes and prints it; --order rand:N repeats it" do
    %w[a b c].each { |name| probe_spec(name) }
    out, _, status = run_pspec("-j", "3", "--order", "rand")
    expect(status.exitstatus).to eq(0)
    seed = out[/^Randomized with seed (\d+)$/, 1].to_i
    expect(%w[a b c].map { |name| seen(name).last }).to eq([seed] * 3)
    expect(%w[a b c].map { |name| seen(name).first }.uniq.size).to eq(3)
    _, _, status = run_pspec("-j", "3", "--order", "rand:1234")
    expect(status.exitstatus).to eq(0)
    expect(%w[a b c].map { |name| seen(name).last }).to eq([1234] * 3)
  end

  it "with --json merges the reports of the processes, even with a red spec" do
    probe_spec("a")
    probe_spec("b", "expect(1).to eq(2)")
    report = File.join(@dir, "tmp/report.json")
    out, _, status = run_pspec("-j", "2", "--json", report, "--seed", "42")
    expect(status.exitstatus).to eq(1)
    data = JSON.parse(File.read(report))
    expect(data["seed"]).to eq(42)
    expect(data["summary"]).to include("example_count" => 2, "failure_count" => 1)
    expect(data["examples"].map { |ex| [ex["file_path"], ex["status"]] }.sort)
      .to eq([["./spec/a_spec.rb", "passed"], ["./spec/b_spec.rb", "failed"]])
    expect(out).to match(%r{^rspec \./spec/b_spec\.rb:\d+}) # without --format the log keeps the progress format
  end

  it "with --write-times rewrites the times only if the suite is green" do
    %w[a b].each { |name| probe_spec(name) }
    times = File.join(@dir, "spec/support/spec_times.tsv")
    _, _, status = run_pspec("-j", "2", "--write-times")
    expect(status.exitstatus).to eq(0)
    expect(File.read(times).lines.map { |line| line.chomp.split("\t").last }.sort).to eq(%w[spec/a_spec.rb spec/b_spec.rb])
    File.write(times, "vecchio\n")
    probe_spec("c", "expect(1).to eq(2)")
    _, _, status = run_pspec("-j", "2", "--write-times")
    expect(status.exitstatus).to eq(1)
    expect(File.read(times)).to eq("vecchio\n")
  end

  it "a process that exceeds --timeout exits with 137 and the output says so" do
    probe_spec("a")
    probe_spec("b", "sleep 60")
    out, _, status = Timeout.timeout(40) { run_pspec("-j", "2", "--timeout", "3") }
    expect(status.exitstatus).to eq(137)
    expect(out).to include("(timeout after 3 s)")
  end

  it "with TERM stops all the processes and exits with 143" do
    probe_spec("a", "sleep 60")
    pid = Process.spawn(env, RbConfig.ruby, @script, "-j", "1", chdir: @dir, in: File::NULL,
      out: File.join(@dir, "tmp/out.log"), err: File.join(@dir, "tmp/err.log"))
    Timeout.timeout(30) { sleep 0.1 until File.exist?(File.join(@dir, "tmp/a")) }
    worker = seen("a").first
    Process.kill("TERM", pid)
    _, status = Timeout.timeout(30) { Process.wait2(pid) }
    expect(status.exitstatus).to eq(143)
    expect { Process.kill(0, worker) }.to raise_error(Errno::ESRCH)
    expect(File.read(File.join(@dir, "tmp/err.log"))).to include("pspec: stopped by SIGTERM")
  end

  it "with --coverage merges the coverage of the processes and checks the threshold on the merged result" do
    write(File.join(@dir, "lib/fixture.rb"), <<~RUBY)
      module Fixture
        def self.one
          1
        end

        def self.two
          2
        end
      end
    RUBY
    write(File.join(@dir, "spec/support/coverage_profile.rb"), <<~RUBY)
      require "simplecov"
      SimpleCov.profiles.define "notcurses" do
        root File.expand_path("../..", __dir__)
        add_filter %r{\\A/spec/}
        minimum_coverage 100
      end
    RUBY
    FileUtils.cp(File.join(root, "spec/support/coverage.rb"), File.join(@dir, "spec/support/coverage.rb"))
    # each spec covers half of the file: only the merged result reaches 100 %
    probe_spec("a", "load File.join(#{@dir.inspect}, 'lib/fixture.rb'); expect(Fixture.one).to eq(1)")
    probe_spec("b", "load File.join(#{@dir.inspect}, 'lib/fixture.rb'); expect(Fixture.two).to eq(2)")
    _, _, status = run_pspec("-j", "2", "--coverage")
    expect(seen("a").first).not_to eq(seen("b").first)
    expect(status.exitstatus).to eq(0)
    expect(File.read(File.join(@dir, "coverage/.last_run.json"))).to include('"line": 100.0')
    FileUtils.rm(File.join(@dir, "spec/b_spec.rb"))
    out, _, status = run_pspec("-j", "2", "--coverage")
    expect(status.exitstatus).to eq(2)
    expect(out).to match(/Line coverage \([\d.]+%\) is below the expected minimum coverage \(100\.00%\)/)
  end

  it "with LC_ALL=C and non-UTF-8 bytes in the output of the specs gives the same total" do
    probe_spec("a", "$stdout.write(\"\\xFF\\xFE à\\n\".b)")
    out, _, status = run_pspec("-j", "1", extra_env: {"LANG" => "C", "LC_ALL" => "C"})
    expect(status.exitstatus).to eq(0)
    expect(out.lines.grep(/\A\d+ examples?, /).last).to eq("1 example, 0 failures\n")
  end

  it "exits with 2 and a message for a wrong use" do
    probe_spec("a")
    ["-j 0", "--timeout x", "--json", "--order"].each do |args|
      _, err, status = run_pspec(*args.split)
      expect(status.exitstatus).to eq(2), args
      expect(err).to include("Usage: bin/pspec"), args
    end
  end
end
