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
        it "scrive pid e seme" do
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

  it "divide i file con i tempi (un file senza tempo conta 1 s) e stampa il totale degli esempi" do
    %w[a b c d].each { |name| probe_spec(name) }
    write(File.join(@dir, "spec/support/spec_times.tsv"), "3.0\tspec/a_spec.rb\n2.0\tspec/b_spec.rb\n1.0\tspec/c_spec.rb\n")
    out, err, status = run_pspec("-j", "2")
    expect([status.exitstatus, err]).to eq([0, ""])
    # LPT: a (3) into the first, b (2) into the second, c (1) into the second (2 < 3), d (1, without a time) into the
    # first (3 = 3)
    expect(seen("a").first).to eq(seen("d").first)
    expect(seen("b").first).to eq(seen("c").first)
    expect(seen("a").first).not_to eq(seen("b").first)
    expect(out).to include("file senza tempo in spec/support/spec_times.tsv (contano 1.0 s): spec/d_spec.rb")
    expect(out).to include("== processo 1/2: 2 file, stima 4 s", "== processo 2/2: 2 file, stima 3 s")
    expect(out.lines.grep(/\A\d+ examples?, /).last).to eq("4 examples, 0 failures\n")
  end

  it "con una spec rossa esce con 1, mostra la riga rspec e il comando per ripetere il processo" do
    probe_spec("a")
    probe_spec("b", "expect(1).to eq(2)")
    out, _, status = run_pspec("-j", "2")
    expect(status.exitstatus).to eq(1)
    expect(out).to match(%r{^rspec \./spec/b_spec\.rb:\d+})
    expect(out).to include("pspec: ripeti il processo").and include("bundle exec rspec spec/b_spec.rb")
    expect(out.lines.grep(/\A\d+ examples?, /).last).to eq("2 examples, 1 failure\n")
  end

  it "con --order rand usa un solo seme per tutti i processi e lo stampa; --order rand:N lo ripete" do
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

  it "con --json unisce i report dei processi, anche con una spec rossa" do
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

  it "con --write-times riscrive i tempi solo se la suite è verde" do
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

  it "un processo oltre --timeout esce con 137 e lo dice" do
    probe_spec("a")
    probe_spec("b", "sleep 60")
    out, _, status = Timeout.timeout(40) { run_pspec("-j", "2", "--timeout", "3") }
    expect(status.exitstatus).to eq(137)
    expect(out).to include("(timeout dopo 3 s)")
  end

  it "con TERM ferma tutti i processi ed esce con 143" do
    probe_spec("a", "sleep 60")
    pid = Process.spawn(env, RbConfig.ruby, @script, "-j", "1", chdir: @dir, in: File::NULL,
      out: File.join(@dir, "tmp/out.log"), err: File.join(@dir, "tmp/err.log"))
    Timeout.timeout(30) { sleep 0.1 until File.exist?(File.join(@dir, "tmp/a")) }
    worker = seen("a").first
    Process.kill("TERM", pid)
    _, status = Timeout.timeout(30) { Process.wait2(pid) }
    expect(status.exitstatus).to eq(143)
    expect { Process.kill(0, worker) }.to raise_error(Errno::ESRCH)
    expect(File.read(File.join(@dir, "tmp/err.log"))).to include("pspec: fermato da SIGTERM")
  end

  it "con --coverage unisce la coverage dei processi e controlla la soglia sul risultato unito" do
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

  it "con LC_ALL=C e byte non UTF-8 nell'output delle spec dà lo stesso totale" do
    probe_spec("a", "$stdout.write(\"\\xFF\\xFE à\\n\".b)")
    out, _, status = run_pspec("-j", "1", extra_env: {"LANG" => "C", "LC_ALL" => "C"})
    expect(status.exitstatus).to eq(0)
    expect(out.lines.grep(/\A\d+ examples?, /).last).to eq("1 example, 0 failures\n")
  end

  it "esce con 2 e un messaggio per un uso sbagliato" do
    probe_spec("a")
    ["-j 0", "--timeout x", "--json", "--order"].each do |args|
      _, err, status = run_pspec(*args.split)
      expect(status.exitstatus).to eq(2), args
      expect(err).to include("Uso: bin/pspec"), args
    end
  end
end
