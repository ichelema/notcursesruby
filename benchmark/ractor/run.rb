# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/in.c
# frozen_string_literal: true

# Study ICH-601: an application of Notcurses::UI starts JOBS computing jobs and
# updates the screen with the results. Compares the computation in the handler
# (inline), in Threads with post (thread) and in Ractors with
# EventLoop#background (ractor, lib/notcurses/ui/job.rb), and prints a markdown
# table.
#
# Usage, from the root of the repository:
#
#   ruby -Ilib benchmark/ractor/run.rb
#
# Variables: MODELS=inline,thread,ractor, LOADS=Segment,PlotData,Pixels
# (default: all), JOBS (default 4), REPS (default 3), INTERVAL_MS (default 10).
# Each measurement starts the application (app.rb) in a child process, on a pty
# served by this process, like benchmark/fiber/run.rb: the fake terminal does
# not share the GVL with the application. The terminal sends g (starts the
# jobs), then a key every INTERVAL_MS ms until the end of the last job, then q.
# Measurements: time from g to the last result on the screen, latency of the
# keys sent during the computation (from the byte on the pty to the handler),
# renders during the computation, bytes that the application writes to stderr
# (in a real application they go to the screen).

require "etc"
require "json"
require "pty"
require "io/console"
# IO#wait_readable has been in the core since Ruby 3.2: on 4.0 require "io/wait" prints a warning (as in context.rb)
require "io/wait" unless IO.method_defined?(:wait_readable)
require "rbconfig"
require "tempfile"

ROOT = File.expand_path("../..", __dir__)
APP = File.join(__dir__, "app.rb")

MODELS = ENV.fetch("MODELS", "inline,thread,ractor").split(",")
LOADS = ENV.fetch("LOADS", "Segment,PlotData,Pixels").split(",")
JOBS = Integer(ENV.fetch("JOBS", "4"))
REPS = Integer(ENV.fetch("REPS", "3"))
INTERVAL_MS = Float(ENV.fetch("INTERVAL_MS", "10"))
TIMEOUT_S = 60

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)

def percentile(values, pct)
  sorted = values.sort
  sorted[((sorted.size * pct).ceil - 1).clamp(0, sorted.size - 1)]
end

def median(values) = percentile(values, 0.5)

def fmt(value, digits = 1) = format("%.#{digits}f", value)

# Fake terminal: answers DA1 and the query of the cursor position.
class Terminal
  QUERIES = /\e\[6n|\e\[c/
  ANSWERS = {"\e[6n" => "\e[5;7R", "\e[c" => "\e[?62;22c"}.freeze

  attr_reader :path

  def initialize
    @master, @slave = PTY.open
    @slave.winsize = [60, 200]
    @path = @slave.path
    @lock = Mutex.new
    @thread = Thread.new { pump } # rubocop:disable ThreadSafety/NewThread -- reader of the pty
  end

  def type(bytes) = @lock.synchronize { @master.write(bytes) }

  def close
    @slave.close unless @slave.closed?
    @master.close unless @master.closed?
    @thread.join(1)
  end

  private

  def pump
    loop do
      @master.readpartial(65_536).scan(QUERIES) { |q| type(ANSWERS[q]) }
    end
  rescue IOError, Errno::EIO
    nil
  end
end

# Child process of the application, with the channel of the results (fd 3) and
# stderr on a file.
class Child
  def initialize(model, load, term, err)
    @res_r, res_w = IO.pipe
    env = {"JOBS" => JOBS.to_s}
    @pid = Process.spawn(env, RbConfig.ruby, "-I", File.join(ROOT, "lib"), APP, model, load, term.path,
      3 => res_w, :out => err, :err => err)
    res_w.close
  end

  # The next line of the child, which must start with word.
  def expect(word, timeout = TIMEOUT_S)
    raise "#{word}: the child does not answer" unless @res_r.wait_readable(timeout)

    line = @res_r.gets
    raise "#{word}: the child closed the channel" unless line
    raise "expected #{word}, got #{line.inspect}" unless line.start_with?(word)

    line.delete_prefix(word).strip
  end

  # true if the child has written a line on the channel.
  def ready? = @res_r.wait_readable(0)

  def finish
    Process.kill(:KILL, @pid) unless wait(TIMEOUT_S)
    Process.wait(@pid)
  rescue Errno::ECHILD
    nil
  ensure
    @res_r.close
  end

  private

  def wait(seconds)
    deadline = now + (seconds * 1e9)
    while now < deadline
      return true if Process.wait(@pid, Process::WNOHANG)

      sleep 0.01
    end
    false
  end
end

def once(model, load)
  term = Terminal.new
  err = Tempfile.new("ractor-err")
  child = Child.new(model, load, term, err)
  child.expect("ready")
  term.type("g")
  t_go = child.expect("go").to_i
  sent = []
  # with inline the handler has not finished yet: "done" arrives only at the end of the jobs
  until child.ready?
    sent << now
    term.type("a")
    sleep INTERVAL_MS / 1000.0
  end
  child.expect("done")
  term.type("q")
  res = JSON.parse(child.expect("result"))
  lat = res["keys"].first(sent.size).zip(sent).map { |t1, t0| (t1 - t0) / 1e6 }
  {total: (res["t_done"] - t_go) / 1e6, keys: sent.size, lat: lat, renders: res["renders"],
   stderr: File.size(err.path)}
ensure
  child&.finish
  term&.close
  err&.close!
end

puts "Ruby #{RUBY_VERSION}, #{Etc.nprocessors} cores, #{JOBS} jobs, median of #{REPS} repetitions, " \
     "a key every #{fmt(INTERVAL_MS)} ms", ""
puts "| Workload | Model | Until the last result ms | Keys during the computation | Median latency ms | " \
     "Latency p99 ms | Latency max ms | Renders during the computation | Bytes on stderr |"
puts "| --- | --- | --- | --- | --- | --- | --- | --- | --- |"
LOADS.each do |load|
  MODELS.each do |model|
    runs = Array.new(REPS) { once(model, load) }
    lat = runs.flat_map { |r| r[:lat] }
    puts "| #{load} | #{model} | #{fmt(median(runs.map { |r| r[:total] }))} | #{median(runs.map { |r| r[:keys] })} | " \
         "#{fmt(median(lat), 2)} | #{fmt(percentile(lat, 0.99), 2)} | #{fmt(lat.max, 2)} | " \
         "#{median(runs.map { |r| r[:renders] })} | #{runs.map { |r| r[:stderr] }.max} |"
  end
end
puts
