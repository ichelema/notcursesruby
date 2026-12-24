# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/fbuf.h
# frozen_string_literal: true

# Parts shared by benchmark/gvl/run.rb and benchmark/gvl/facts.rb (study
# ICH-602): the fake terminal with a fixed speed, the child process with its
# channels and the measurement functions. It is loaded with require_relative.
#
# The fake terminal is in the process of run.rb or facts.rb, never in the
# process of the application: a terminal in the same process would stop with the
# GVL and would not measure anything.

require "json"
require "pty"
require "io/console"
# IO#wait_readable has been in the core since Ruby 3.2: on 4.0 require "io/wait" prints a warning (as in context.rb)
require "io/wait" unless IO.method_defined?(:wait_readable)
require "rbconfig"

GVL_ROOT = File.expand_path("../..", __dir__)

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

def percentile(values, pct)
  sorted = values.sort
  sorted[((sorted.size * pct).ceil - 1).clamp(0, sorted.size - 1)]
end

def median(values) = percentile(values, 0.5)

def fmt(value, digits = 1) = format("%.#{digits}f", value).tr(".", ",")

# Fake terminal with a fixed speed, on a 60x200 pty: answers DA1 and the query
# of the cursor position, even if the query arrives split between two reads.
# With rate 0 it reads without a limit; otherwise it reads at most rate bytes
# per second (a token bucket, one quota every millisecond), so the buffer of the
# pty fills up and the writes of the application wait. While paused it reads
# nothing (and does not answer the queries).
class Terminal
  QUERIES = /\e\[6n|\e\[c/
  ANSWERS = {"\e[6n" => "\e[5;7R", "\e[c" => "\e[?62;22c"}.freeze
  TAIL = 3        # bytes to keep for a split query: the longest one has 4 bytes
  TICK_S = 0.001  # one read quota every millisecond
  BURST_S = 0.002 # the bucket holds at most 2 ms of quotas
  QUIET_S = 0.01  # empty pty: no data for 10 ms after an empty read

  attr_reader :path

  def initialize
    @master, @slave = PTY.open
    @slave.winsize = [60, 200]
    @path = @slave.path
    @lock = Mutex.new
    @rate = 0
    @paused = false
    @bytes = 0
    @last_data = @last_empty = now
    @tail = "".b
    @thread = Thread.new { pump } # rubocop:disable ThreadSafety/NewThread -- reader of the pty
  end

  def rate=(value)
    @lock.synchronize { @rate = value }
  end

  # Stops reading: the buffer of the pty fills up and the write waits.
  def pause!
    @lock.synchronize { @paused = true }
  end

  # Starts reading again, at the earlier speed.
  def resume!
    @lock.synchronize { @paused = false }
  end

  # Writes text on the master, like keys typed on the terminal.
  def type(text)
    @master.write(text)
  end

  # Bytes read so far from the master.
  def bytes = @lock.synchronize { @bytes }

  # Waits until the pty is empty: an empty read after the last data and QUIET_S
  # without data, at least QUIET_S after the call. false at the deadline.
  def drain(timeout)
    start = now
    loop do
      t = now
      done = @lock.synchronize { @last_empty > @last_data && t - [@last_data, start].max >= QUIET_S }
      return true if done
      return false if t - start > timeout

      sleep TICK_S
    end
  end

  def close
    @slave.close unless @slave.closed?
    @master.close unless @master.closed?
    @thread.kill unless @thread.join(1)
  end

  private

  def pump
    tokens = 0.0
    t_prev = now
    loop do
      rate, paused = @lock.synchronize { [@rate, @paused] }
      t = now
      if paused
        sleep TICK_S
      elsif rate.zero?
        @master.wait_readable(0.05)
        take(65_536)
      else
        tokens = (tokens + (rate * (t - t_prev))).clamp(0.0, [rate * BURST_S, 1.0].max)
        tokens -= take(tokens.floor) if tokens >= 1
        sleep TICK_S
      end
      t_prev = t
    end
  rescue IOError, Errno::EIO
    nil
  end

  # Reads at most n bytes without waiting and returns how many it has read.
  def take(n)
    data = @master.read_nonblock(n, exception: false)
    raise IOError, "EOF sul master" if data.nil?

    t = now
    if data == :wait_readable
      @lock.synchronize { @last_empty = t }
      return 0
    end
    answer(data)
    @lock.synchronize do
      @bytes += data.bytesize
      @last_data = t
    end
    data.bytesize
  end

  def answer(data)
    buf = @tail + data
    last = 0
    buf.scan(QUERIES) do |q|
      @master.write(ANSWERS.fetch(q))
      last = Regexp.last_match.end(0)
    end
    rest = buf.byteslice(last..)
    # a whole query in the tail would already have received an answer
    @tail = rest.byteslice([rest.bytesize - TAIL, 0].max..)
  end
end

# Child process of the application (app is the path of the script), with its
# stdout on the stderr of this process: lines from the child on fd 3, commands
# to the child on fd 4.
class Child
  def initialize(app, args, env, timeout)
    @timeout = timeout
    @res_r, res_w = IO.pipe
    ctl_r, @ctl_w = IO.pipe
    @pid = Process.spawn(env, RbConfig.ruby, "-I", File.join(GVL_ROOT, "lib"), app, *args,
      3 => res_w, 4 => ctl_r, :out => :err)
    res_w.close
    ctl_r.close
  end

  # The next line of the child, whole.
  def line
    raise "il figlio non risponde entro #{fmt(@timeout, 0)} s" unless @res_r.wait_readable(@timeout)

    @res_r.gets || raise("il figlio ha chiuso il canale")
  end

  # The next line of the child, which must start with word, without word.
  def expect(word)
    got = line
    raise "atteso #{word}, arrivato #{got.inspect}" unless got.start_with?(word)

    got.delete_prefix(word).strip
  end

  def tell(text) = @ctl_w.puts(text)

  def go = tell("go")

  # Closes the channels, waits for the child at most for the timeout and then
  # sends SIGKILL to it. nil if the child exited with 0, otherwise how it ended.
  def finish
    @ctl_w.close
    @res_r.close
    status = wait(@timeout)
    unless status
      Process.kill(:KILL, @pid)
      Process.wait(@pid)
      return "bloccato: SIGKILL dopo #{fmt(@timeout, 0)} s"
    end
    return nil if status.success?

    status.signaled? ? "morto per SIG#{Signal.signame(status.termsig)}" : "uscito con #{status.exitstatus}"
  end

  private

  def wait(seconds)
    deadline = now + seconds
    while now < deadline
      _, status = Process.wait2(@pid, Process::WNOHANG)
      return status if status

      sleep 0.01
    end
    nil
  end
end
