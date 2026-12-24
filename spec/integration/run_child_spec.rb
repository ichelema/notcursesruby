# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "tmpdir"
require_relative "../support/nc_helpers"

# ICH-593: a grandchild process that inherits the output pipe of
# NcHelpers.run_child and stays blocked must not stop the suite. The grandchild
# stays blocked in File.open(fifo, "w") as long as nobody opens the FIFO for
# reading. Each example calls run_child in a thread with a limit: if run_child
# does not return, the example fails without stopping the suite.
RSpec.describe "NcHelpers.run_child (integration)" do
  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Script of the child: it starts the blocked grandchild, writes its pid and
  # then runs rest.
  def script(rest)
    <<~RUBY
      $stdout.sync = true
      grandchild = spawn(RbConfig.ruby, "-e", "File.open(ARGV[0], 'w') { }", #{@fifo.dump})
      File.write(#{@pid_file.dump}, grandchild.to_s)
      puts "grandchild started"
      #{rest}
    RUBY
  end

  # @return [Array(Array, Float)] the result of run_child (nil if it does not return within 15 s) and the seconds
  #   elapsed
  def bounded_run(rest, **opts)
    start = now
    # rubocop:disable ThreadSafety/NewThread -- a blocked run_child must not stop the example
    result = Thread.new { NcHelpers.run_child(script(rest), **opts) }.join(15)&.value
    # rubocop:enable ThreadSafety/NewThread
    [result, now - start]
  end

  # true if the process no longer exists or is a zombie that waits for the wait of its parent
  def gone?(pid)
    state = IO.popen(["ps", "-o", "stat=", "-p", pid.to_s], err: File::NULL, &:read).strip
    state.empty? || state.start_with?("Z")
  end

  around do |example|
    Dir.mktmpdir do |dir|
      @fifo = File.join(dir, "fifo")
      @pid_file = File.join(dir, "pid")
      File.mkfifo(@fifo)
      example.run
    ensure
      # a grandchild that is still alive holds the pipe open and keeps the thread of run_child blocked
      pid = File.exist?(@pid_file) ? File.read(@pid_file).to_i : 0
      begin
        Process.kill(:KILL, pid) if pid.positive?
      rescue Errno::ESRCH
        nil
      end
    end
  end

  it "at the timeout it also stops the grandchild that holds the output open and returns the output of the child" do
    result, elapsed = bounded_run("sleep", timeout: 2)
    expect(result).not_to be_nil, "run_child did not return within 15 s: the grandchild holds the pipe open"
    out, status, timed_out = result
    expect(timed_out).to be(true)
    expect(status.termsig).to eq(Signal.list.fetch("KILL")), status.inspect
    expect(out).to include("grandchild started")
    expect(elapsed).to be < 6
    expect(gone?(File.read(@pid_file).to_i)).to be(true)
  end

  it "if the child exits and a grandchild holds the output open, it returns after grace seconds with timed_out true" do
    result, elapsed = bounded_run("", timeout: 10, grace: 1)
    expect(result).not_to be_nil, "run_child did not return within 15 s: the grandchild holds the pipe open"
    out, status, timed_out = result
    expect(status.exitstatus).to eq(0), out
    expect(timed_out).to be(true)
    expect(out).to include("grandchild started", "a descendant process holds the output open")
    expect(elapsed).to be < 5
  end

  it "if the child exits and a grandchild holds the output open, after grace seconds it also stops the orphaned grandchild" do
    skip "the processes that hold the pipe are found in /proc: Linux only" unless File.directory?("/proc/self/fd")

    result, = bounded_run("", timeout: 10, grace: 1)
    expect(result).not_to be_nil, "run_child did not return within 15 s: the grandchild holds the pipe open"
    expect(gone?(File.read(@pid_file).to_i)).to be(true)
  end
end
