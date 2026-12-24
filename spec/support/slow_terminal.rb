# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/fbuf.h
# frozen_string_literal: true

require "pty"
require "io/console"
# IO#wait_readable has been in the core since Ruby 3.2: on 4.0 require "io/wait" prints a warning (as in context.rb)
require "io/wait" unless IO.method_defined?(:wait_readable)

# Slow fake terminal for spec/integration/gvl_spec.rb, on a 60x200 pty, from the
# prototype benchmark/gvl/term.rb (study ICH-602). It reads at most rate bytes
# per second (a token bucket, one quota every millisecond): the buffer of the
# pty fills up and the write of the frame (blocking_write, fbuf.h) waits for the
# reader. It answers DA1 and the cursor position, even if the query arrives
# split between two reads, and keeps all the bytes read.
#
# It lives in the rspec process, never in the process of the application: a
# terminal in the same process would stop with the GVL and would measure
# nothing.
class SlowTerminal
  QUERIES = /\e\[6n|\e\[c/
  ANSWERS = {"\e[6n" => "\e[5;7R", "\e[c" => "\e[?62;22c"}.freeze
  TAIL = 3        # bytes to keep for a split query: the longest one has 4 bytes
  TICK_S = 0.001  # one read quota every millisecond
  BURST_S = 0.002 # the bucket holds at most 2 ms of quotas
  QUIET_S = 0.05  # empty pty: no data for 50 ms after an empty read

  # @return [String] path of the slave, to open in the child process
  attr_reader :path

  # @param rate [Integer] bytes per second
  def initialize(rate)
    @master, @slave = PTY.open
    @slave.winsize = [60, 200]
    @path = @slave.path
    @lock = Mutex.new
    @rate = rate
    @log = "".b
    @last_data = @last_empty = now
    @tail = "".b
    @thread = Thread.new { pump } # rubocop:disable ThreadSafety/NewThread -- reader of the pty
  end

  # Reads without a limit until the pty stays empty for {QUIET_S}, for at most
  # timeout seconds: after the exit of the child the reader takes the rest.
  #
  # @return [String] the bytes read since the start
  def drain(timeout: 5)
    @lock.synchronize { @rate = nil }
    start = now
    loop do
      t = now
      done = @lock.synchronize { @last_empty > @last_data && t - [@last_data, start].max >= QUIET_S }
      break if done || t - start > timeout

      sleep TICK_S
    end
    @lock.synchronize { @log.dup }
  end

  def close
    @slave.close unless @slave.closed?
    @master.close unless @master.closed?
    @thread.kill unless @thread.join(1)
  end

  private

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def pump
    tokens = 0.0
    t_prev = now
    loop do
      rate = @lock.synchronize { @rate }
      t = now
      if rate.nil?
        @master.wait_readable(TICK_S)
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
    raise IOError, "EOF on the master" if data.nil?

    t = now
    if data == :wait_readable
      @lock.synchronize { @last_empty = t }
      return 0
    end
    answer(data)
    @lock.synchronize do
      @log << data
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
