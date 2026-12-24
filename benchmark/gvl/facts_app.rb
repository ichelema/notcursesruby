# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/render.c
# frozen_string_literal: true

# Application of benchmark/gvl/facts.rb (study ICH-602), in a child process:
# facts.rb starts it, it is not meant to be run by hand.
#
#   ruby -Ilib benchmark/gvl/facts_app.rb SCENARIO MODE TTY
#
# SCENARIO: one of SCENARIOS. MODE: today (Context.new with release_gvl: false,
# the behavior from before ICH-609), blocking (like today, and before the init
# it redeclares ncpile_rasterize with blocking: true, only in this process, with
# the same check as app.rb) or gate (release_gvl: true, the exclusive gate of
# lib/notcurses/guard.rb: the rasterize releases the GVL only when no other
# thread is inside the wrapper; gate.rb adds the counters). The setup of the tty
# is the one of app.rb. fd 3: lines for facts.rb ("ready", "mark", "frame",
# "pause SECONDS", "type SECONDS", "result JSON"); fd 4: the answers of facts.rb
# ("go", "go BYTES" after "mark", "go" after "pause" when the reader has
# stopped). TIMEOUT_S: deadline of each wait. HOGS: threads that compute (fact
# 11). STRESS_S: duration of the stress test (fact 14, default 5).

require "json"
require "monitor"
require "notcurses"
# IO#wait_readable has been in the core since Ruby 3.2: on 4.0 require "io/wait" prints a warning (as in context.rb)
require "io/wait" unless IO.method_defined?(:wait_readable)

scenario, mode, tty_path = ARGV
abort "unknown mode: #{mode}" unless %w[today blocking gate].include?(mode)
require_relative "gate" if mode == "gate"

MODE = mode
TIOCSCTTY = 0x540E # Linux
WAIT_S = Float(ENV.fetch("TIMEOUT_S"))

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

def ms(seconds) = seconds && (seconds * 1000).round(2)

def p95(values) = values.sort[((values.size * 0.95).ceil - 1).clamp(0, values.size - 1)]

# Fills the whole stdplane with the character of i (like app.rb).
def fill(nc, i)
  plane = nc.stdplane
  rows, cols = plane.dims
  line = ("a".ord + (i % 26)).chr * cols
  rows.times { |y| plane.putstr(line, y: y, x: 0) }
end

def failure(error) = "#{error.class}: #{error.message}"

# The exception that the threads of the scenarios send to the main thread.
class Stop < StandardError; end

# A thread that does sleep 0.001 in a loop and keeps the longest pause between
# two ticks (and, with keep, all the pauses).
class Ticker
  attr_reader :max, :gaps

  def initialize(keep: false)
    @last = now
    @max = 0.0
    @gaps = keep ? [] : nil
    @thread = Thread.new { loop { tick } } # rubocop:disable ThreadSafety/NewThread -- the measured thread
  end

  def reset!
    @max = 0.0
  end

  # Waits for a tick after the instant t: the pause that ends after t is already
  # in max.
  def wait_after(t)
    deadline = now + WAIT_S
    sleep 0.0002 until @last > t || now > deadline
    raise "the ticker does not run" unless @last > t
  end

  private

  def tick
    sleep 0.001
    t = now
    gap = t - @last
    @max = gap if gap > @max
    @gaps&.push(gap)
    @last = t # after max: whoever sees the new tick also sees its pause
  end
end

# The channel with facts.rb.
class Parent
  def initialize
    @out = IO.new(3, "w")
    @out.sync = true
    @in = IO.new(4, "r")
  end

  def say(text) = @out.puts(text)

  # Waits for "go" and returns what follows it.
  def wait_go
    raise "facts.rb does not answer" unless @in.wait_readable(WAIT_S)

    line = @in.gets
    raise "facts.rb closed the channel" unless line&.start_with?("go")

    line.delete_prefix("go").strip
  end

  # facts.rb drains the pty and answers with the bytes read since the previous
  # mark.
  def mark
    say "mark"
    Integer(wait_go)
  end

  # facts.rb types a key every 5 ms for the given number of seconds, without an
  # answer.
  def type(seconds) = say("type #{seconds}")
end

# Fact 1: the block of an FdPlane writes on its plane while the main thread
# renders the stdplane.
def fdplane(nc, _parent)
  plane = nc.stdplane.create_child(rows: 10, cols: 200, y: 50, x: 0)
  r, w = IO.pipe
  spans = []
  fd = Notcurses::FdPlane.new(plane, r) do |f, bytes|
    t = now
    f.plane.putstr(bytes.force_encoding(Encoding::UTF_8))
    spans << [t, now]
  end
  feeding = true
  # rubocop:disable ThreadSafety/NewThread -- feeder: a short line every ms
  feeder = Thread.new do
    n = 0
    while feeding
      w.write("line #{n += 1}\n")
      sleep 0.001
    end
  end
  # rubocop:enable ThreadSafety/NewThread
  renders = []
  errors = []
  begin
    20.times do |i|
      fill(nc, i)
      t0 = now
      nc.render
      renders << [t0, now]
    end
  rescue => e
    errors << "render: #{failure(e)}"
  end
  feeding = false
  feeder.join(WAIT_S)
  w.close
  begin
    fd.close
  rescue => e
    errors << "FdPlane#close: #{failure(e)}"
  end
  plane.close
  # 2 ms on each side exclude the Ruby code of render before and after the C
  # call
  inside = spans.count { |s, _| renders.any? { |r0, r1| s > r0 + 0.002 && s < r1 - 0.002 } }
  {putstr: spans.size, putstr_in_render: inside, renders: renders.size,
   render_ms: renders.map { |r0, r1| ms(r1 - r0) }, errors: errors}
end

# Fact 2: a task of EventLoop#async and a Thread outside the loop during the
# renders.
def eventloop(nc, _parent)
  count = 0
  Notcurses::Context.prepend(Module.new do
    define_method(:render) do
      count += 1
      super()
    end
  end)
  ev = Notcurses::UI::EventLoop.new(nc)
  i = 0
  ev.every(0.001) { fill(nc, i += 1) }
  task_gaps = []
  ev.async do
    last = now
    loop do
      sleep 0.001
      t = now
      task_gaps << (t - last)
      last = t
    end
  end
  ev.after(3) { ev.stop }
  ticker = Ticker.new(keep: true)
  reason = ev.run
  thread_gaps = ticker.gaps.dup
  {reason: reason, renders: count, fills: i,
   task: {max: ms(task_gaps.max), p95: ms(p95(task_gaps)), ticks: task_gaps.size},
   thread: {max: ms(thread_gaps.max), p95: ms(p95(thread_gaps)), ticks: thread_gaps.size}}
end

# A thread that, when the main thread is about to render, waits delay seconds
# and then sends Stop to it. Returns [thread, queue, instant of the raise].
def raiser(delay)
  q = Queue.new
  at = []
  # rubocop:disable ThreadSafety/NewThread -- the thread that interrupts the render
  thread = Thread.new do
    q.pop
    sleep delay
    at << now
    Thread.main.raise(Stop)
  end
  # rubocop:enable ThreadSafety/NewThread
  [thread, q, at]
end

# render with a Stop on its way: stays in the begin until the Stop arrives.
# Returns [start, end of the render or nil, rescue].
def render_until_stop(nc, queue)
  t_end = nil
  queue.push(true)
  t0 = now
  begin
    nc.render
    t_end = now
    sleep WAIT_S
    raise "Stop did not arrive within #{WAIT_S} s"
  rescue Stop
    [t0, t_end, now]
  end
end

# A frame outside the measurement: the first frame of 12 KB after the init
# enters the buffer of the pty in less than 1 ms, the next ones wait for the
# reader.
def warm_up(nc)
  fill(nc, 25)
  nc.render
end

# Fact 3: Thread#raise 20 ms after the start of a render.
def raise_render(nc, parent)
  warm_up(nc)
  Array.new(10) do |i|
    fill(nc, 2 * i)
    parent.mark
    thread, q, at = raiser(0.02)
    t0, t_end, t_rescue = render_until_stop(nc, q)
    thread.join(WAIT_S)
    rep = {raise_ms: ms(at.first - t0), rescue_ms: ms(t_rescue - t0), render_end_ms: ms(t_end && (t_end - t0)),
           bytes: parent.mark}
    fill(nc, (2 * i) + 1)
    begin
      nc.render
      rep[:normal_ok] = true
    rescue => e
      rep[:normal_ok] = failure(e)
    end
    rep.merge(normal_bytes: parent.mark)
  end
end

# Fact 4: a render stopped for 1 s (facts.rb pauses the terminal), with
# Thread#raise 100 ms after the start.
def stuck_render(nc, parent)
  warm_up(nc)
  ticker = Ticker.new
  Array.new(3) do |i|
    fill(nc, i)
    parent.mark
    thread, q, at = raiser(0.1)
    t = now
    ticker.wait_after(t)
    ticker.reset!
    parent.say "frame"
    t0, t_end, t_rescue = render_until_stop(nc, q)
    ticker.wait_after(t_rescue)
    thread.join(WAIT_S)
    {render_ms: ms(t_end && (t_end - t0)), raise_ms: ms(at.first - t0), rescue_ms: ms(t_rescue - t0),
     rescue_delay_ms: ms(t_rescue - at.first), ticker_max_ms: ms(ticker.max)}
  end
end

def try
  yield
  "ok"
rescue => e
  failure(e)
end

# Fact 6: a resize callback called by the C code inside Plane#resize.
def callbacks(nc, _parent)
  seen = {}
  cb = lambda do |plane|
    seen[:busy_in_callback] = Notcurses::Guard.busy
    seen[:dims] = plane.dims
    seen[:busy_nested_run] = Notcurses::Guard.run { Notcurses::Guard.busy }
  end
  outer = nc.stdplane.create_child(rows: 20, cols: 100)
  inner = outer.create_child(rows: 5, cols: 10, resize: cb)
  seen[:resize] = try { outer.resize(30, 120) }
  seen[:busy_after] = Notcurses::Guard.busy
  inner.close
  outer.close
  m = Mutex.new
  seen[:mutex_nested] = try { m.synchronize { m.synchronize {} } }
  mon = Monitor.new
  seen[:monitor_nested] = try { mon.synchronize { mon.synchronize {} } }
  seen
end

# The lock around Guard.run of fact 7 (nil before the prepend).
GUARD_LOCK = Struct.new(:lock).new

# Guard.run inside GUARD_LOCK.lock.
module LockedGuardRun
  def run(&block) = GUARD_LOCK.lock.synchronize { super(&block) }
end

# Fact 7: cost of Guard.run without a lock, with a Monitor and with a Mutex.
def guard_cost(nc, _parent)
  calls = 200_000
  plane = nc.stdplane.create_child(rows: 60, cols: 200)
  ops = {
    "move_cursor(0, 0)" => -> { plane.move_cursor(0, 0) },
    "cursor_y" => -> { plane.cursor_y },
    "Guard.run {}" => -> { Notcurses::Guard.run {} }
  }
  bench = lambda do |op|
    runs = Array.new(5) do
      t = now
      calls.times { op.call }
      (now - t) / calls * 1e6
    end
    runs.sort[2].round(3)
  rescue => e
    failure(e)
  end
  out = {calls: calls}
  out[:none] = ops.transform_values { |op| bench.call(op) }
  Notcurses::Guard.singleton_class.prepend(LockedGuardRun)
  GUARD_LOCK.lock = Monitor.new
  out[:monitor] = ops.transform_values { |op| bench.call(op) }
  GUARD_LOCK.lock = Mutex.new
  out[:mutex] = ops.transform_values { |op| bench.call(op) }
  GUARD_LOCK.lock = Monitor.new # plane.close goes through nested Guard.run calls
  plane.close
  out
end

# Fact 8: Direct after 65536 bytes, then 10 bytes. The setup (stdout on the same
# open file as stdin, default output or a new file) is at the end of this file.
def direct_write_twice(d, parent)
  text = ((("a" * 199) + "\n") * 328).byteslice(0, 65_536)
  parent.mark
  t0 = now
  out = {putstr: try { d.putstr(text) }}
  out[:putstr_ms] = ms(now - t0)
  t1 = now
  out[:flush] = try { d.flush }
  out[:flush_ms] = ms(now - t1)
  out[:bytes] = parent.mark
  out[:small_putstr] = try { d.putstr("0123456789") }
  out[:small_flush] = try { d.flush }
  out.merge(small_bytes: parent.mark)
end

def direct_shared(d, parent) = direct_write_twice(d, parent)

def direct_file(d, parent) = direct_write_twice(d, parent)

# Fact 9: Context#close right after a large frame. facts.rb counts the bytes
# that arrive afterwards, starting from the "result" line.
def close_after_frame(nc, parent)
  fill(nc, 1)
  parent.mark
  t0 = now
  nc.render
  t1 = now
  nc.close
  {render_ms: ms(t1 - t0), close_ms: ms(now - t1)}
end

# Fact 10: cost of blocking: true for Plane#putegc (ncplane_putegc_yx), without
# and with 4 threads that do sleep 0.001 in a loop.
def putegc_cost(nc, _parent)
  calls = 200_000
  plane = nc.stdplane.create_child(rows: 60, cols: 200)
  bench = lambda do
    runs = Array.new(5) do
      t = now
      calls.times { plane.putegc("x", y: 0, x: 0) }
      (now - t) / calls * 1e6
    end
    runs.sort[2].round(3)
  end
  with_sleepers = lambda do
    stop = false
    # rubocop:disable ThreadSafety/NewThread -- threads that want the GVL every ms
    sleepers = Array.new(4) { Thread.new { sleep 0.001 until stop } }
    # rubocop:enable ThreadSafety/NewThread
    value = bench.call
    stop = true
    sleepers.each { |s| s.join(WAIT_S) }
    value
  end
  out = {calls: calls, today: bench.call, today_threads: with_sleepers.call}
  old = Notcurses::FFI.attached_functions.fetch(:ncplane_putegc_yx)
  Notcurses::FFI.attach_function(:ncplane_putegc_yx, old.param_types, old.return_type, blocking: true)
  raise "ncplane_putegc_yx: redeclaration not active" if Notcurses::FFI.attached_functions.fetch(:ncplane_putegc_yx).equal?(old)

  out[:blocking] = bench.call
  out[:blocking_threads] = with_sleepers.call
  plane.close
  out
end

# Maximum, 95th percentile and number of the pauses of a Ticker (keep: true).
def gap_stats(gaps)
  return {max: nil, p95: nil, ticks: 0} if gaps.empty?

  {max: ms(gaps.max), p95: ms(p95(gaps)), ticks: gaps.size}
end

# Runs the block with count threads that compute without a break: each one holds
# the GVL for its whole turn (100 ms).
def with_hogs(count)
  stop = false
  # rubocop:disable ThreadSafety/NewThread -- the computing threads of the measurement
  hogs = Array.new(count) do
    Thread.new do
      x = 0
      x += 1 until stop
    end
  end
  # rubocop:enable ThreadSafety/NewThread
  sleep 0.2 if count.positive? # the threads have started
  yield
ensure
  stop = true
  hogs&.each { |h| h.join(WAIT_S) }
end

# Fact 11: fill and Context#render, 20 times, with HOGS threads that compute and
# a ticker that sleeps 1 ms (an I/O thread).
def hog_render(nc, _parent)
  warm_up(nc)
  ticker = Ticker.new(keep: true)
  reps = gaps = nil
  with_hogs(Integer(ENV.fetch("HOGS", "0"))) do
    ticker.gaps.clear
    reps = Array.new(20) do |i|
      t0 = now
      fill(nc, i)
      t1 = now
      nc.render
      {fill_ms: ms(t1 - t0), render_ms: ms(now - t1)}
    end
    gaps = ticker.gaps.dup
  end
  {reps: reps, ticker: gap_stats(gaps)}
end

# Fact 11: the scenario of fact 2 with HOGS threads that compute.
def hog_eventloop(nc, parent)
  with_hogs(Integer(ENV.fetch("HOGS", "0"))) do
    t0 = now
    eventloop(nc, parent).merge(seconds: (now - t0).round(3))
  end
end

# The counters of the gate (gate.rb), nil in the other modes.
def gate_report = defined?(GvlGate) ? GvlGate.report : nil

# Instants of the C calls of notcurses made by the wrapper (fact 14), taken with
# a prepend on the singleton class of Notcurses::FFI: the start of each call
# that uses the context, a plane or a cell, and the interval of each rasterize
# or refresh that runs without the GVL (the _nogvl twins of
# lib/notcurses/ffi/functions.rb; in the blocking mode ncpile_rasterize). An
# overlap is a call of another thread that starts inside one of those intervals,
# at least 2 ms after its start and 2 ms before its end (the margin of fact 1:
# it excludes the Ruby code before and after the C code). The reads of the
# input, which notcurses allows together with the render, are counted
# separately.
class Probe
  MARGIN_S = 0.002
  WATCHED = /\A(?:ncplane|ncpile|nccell|notcurses)_/
  PURE = /\Anotcurses_(?:version|core_init|init|lex_|str_|ucs32_to_utf8|accountname|hostname|osversion)/
  INPUT = /\Anotcurses_(?:get|inputready_fd)/
  RASTER = %i[ncpile_rasterize notcurses_refresh].freeze
  NOGVL = {"today" => [], "blocking" => %i[ncpile_rasterize],
           "gate" => %i[ncpile_rasterize_nogvl notcurses_refresh_nogvl]}.freeze

  def initialize
    starts = @starts = []
    spans = @spans = []
    nogvl = NOGVL.fetch(MODE)
    names = Notcurses::FFI.attached_functions.keys.select { |n| n.match?(WATCHED) && !n.match?(PURE) }
    Notcurses::FFI.singleton_class.prepend(Module.new do
      names.each do |name|
        if nogvl.include?(name)
          define_method(name) do |*args|
            t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
            starts << [Thread.current, name, t0]
            begin
              super(*args)
            ensure
              spans << [Thread.current, t0, Process.clock_gettime(Process::CLOCK_MONOTONIC)]
            end
          end
        else
          define_method(name) do |*args|
            starts << [Thread.current, name, Process.clock_gettime(Process::CLOCK_MONOTONIC)]
            super(*args)
          end
        end
      end
    end)
  end

  # @return [Hash] C calls seen, rasterize and refresh without the GVL and with
  #   the GVL, overlaps (with the three most frequent functions), reads of the
  #   input inside an interval without the GVL
  def summary
    starts = @starts.dup.sort_by { |_, _, at| at }
    spans = @spans.dup
    hits = Hash.new(0)
    spans.each do |thread, t0, t1|
      to = t1 - MARGIN_S
      index = starts.bsearch_index { |_, _, at| at > t0 + MARGIN_S } || starts.size
      while (call = starts[index]) && call[2] < to
        hits[call[1]] += 1 unless call[0].equal?(thread)
        index += 1
      end
    end
    input, other = hits.partition { |name, _| name.match?(INPUT) }
    held = starts.count { |_, name, _| RASTER.include?(name) } - ((MODE == "blocking") ? spans.size : 0)
    {c_calls: starts.size, nogvl: spans.size, held: held, overlaps: other.sum(&:last),
     overlap_names: other.sort_by { |_, n| -n }.first(3).to_h, input_overlaps: input.sum(&:last),
     getvec: starts.count { |_, name, _| name == :notcurses_getvec }}
  end
end

# Fact 14a: the scenario of fact 1 with the C calls measured by Probe and a
# ticker that does not use the wrapper.
def fdplane_probe(nc, parent)
  probe = Probe.new
  ticker = Ticker.new(keep: true)
  fdplane(nc, parent).merge(ticker: gap_stats(ticker.gaps.dup), probe: probe.summary, gate: gate_report)
end

# Fact 14: the scenario of fact 2 with a key every 5 ms, typed by facts.rb, to
# see what the input thread does during the renders.
def eventloop_keys(nc, parent)
  probe = Probe.new
  parent.type(3)
  eventloop(nc, parent).merge(probe: probe.summary, gate: gate_report)
end

# Fact 14c: stress test on the wrapper. The main thread fills the screen and
# renders without a break, with 1 ms of sleep after each render (outside the
# wrapper, like a loop that waits for the input: without it, the main thread is
# always inside an operation and the render of the block never starts without
# the GVL). The block of an FdPlane writes on its plane the lines that a thread
# sends to it every ms and, outside the blocking mode, does a render every half
# second (in the blocking mode two rasterize calls at the same time without the
# GVL would use the same buffer of the C code). A second thread calls
# Plane#cursor_y every 0.5 ms. A SIGUSR1 handler calls Plane#cursor_y, with a
# signal every 5 ms. A thread sends Stop to the main thread every 10 ms: the
# main thread receives it around the render and continues.
def gate_stress(nc, _parent)
  seconds = Float(ENV.fetch("STRESS_S", "5"))
  probe = Probe.new
  errors = []
  plane = nc.stdplane.create_child(rows: 10, cols: 200, y: 50, x: 0)
  side = nc.stdplane.create_child(rows: 5, cols: 50, y: 0, x: 0)
  r, w = IO.pipe
  block_renders = 0
  last_block_render = now
  fd = Notcurses::FdPlane.new(plane, r) do |f, bytes|
    f.plane.putstr(bytes.force_encoding(Encoding::UTF_8))
    next if MODE == "blocking" || now - last_block_render < 0.5

    nc.render
    block_renders += 1
    last_block_render = now
  end
  stop = false
  slowest = 0.0
  calls = traps = stops = done = 0
  Signal.trap("USR1") do
    next if stop

    # the Stop for the main thread must not come out of the handler as an error of the handler
    Thread.handle_interrupt(Stop => :never) do
      side.cursor_y
      traps += 1
    rescue => e
      errors << "trap: #{failure(e)}"
    end
  end
  # rubocop:disable ThreadSafety/NewThread -- the threads of the test
  helpers = {
    "feeder" => Thread.new do
      n = 0
      until stop
        w.write("line #{n += 1}\n")
        sleep 0.001
      end
    end,
    "second thread" => Thread.new do
      until stop
        t = now
        side.cursor_y
        took = now - t
        slowest = took if took > slowest
        calls += 1
        sleep 0.0005
      end
    rescue => e
      errors << "second thread: #{failure(e)}"
    end,
    "signals" => Thread.new do
      until stop
        Process.kill(:USR1, Process.pid)
        sleep 0.005
      end
    end,
    "raise" => Thread.new do
      until stop
        sleep 0.01
        Thread.main.raise(Stop)
      end
    end
  }
  # rubocop:enable ThreadSafety/NewThread
  ticker = Ticker.new(keep: true)
  stuck = nil
  i = 0
  filled = false
  deadline = now + seconds
  Thread.handle_interrupt(Stop => :never) do
    until now > deadline
      begin
        fill(nc, i += 1) unless filled
        filled = true
        t = now
        Thread.handle_interrupt(Stop => :immediate) { nc.render }
        done += 1
        filled = false
      rescue Stop
        stops += 1
        # a Stop already in the queue arrives before the render: the filled screen is still to be written
        filled = now - t < 0.005
      rescue => e
        errors << "render: #{failure(e)}"
        filled = false
      end
      sleep 0.001 unless filled # outside the wrapper, like a loop that waits for the input: the other threads enter
    end
    stop = true
    stuck = helpers.reject { |_, thread| thread.join(5) }.keys
    # the Stops sent and not arrived yet
    while Thread.pending_interrupt?
      begin
        Thread.handle_interrupt(Stop => :immediate) { Thread.pass }
      rescue Stop
        stops += 1
      end
    end
  end
  w.close
  begin
    fd.close
  rescue => e
    errors << "FdPlane#close: #{failure(e)}"
  end
  plane.close
  side.close
  {seconds: seconds, renders: done, stops: stops, traps: traps, calls: calls, slowest_call_ms: ms(slowest),
   block_renders: block_renders, stuck: stuck, errors: errors.tally.first(5).map { |text, n| "#{n} × #{text}" },
   ticker: gap_stats(ticker.gaps.dup), probe: probe.summary, gate: gate_report}
end

# Guard.run from before ICH-609, without the wait at the entry: the baseline of
# fact 14d.
module UngatedGuardRun
  def run
    @ops << true
    counted = true
    begin
      yield
    rescue Exception => e # rubocop:disable Lint/RescueException
      failed = e
      raise
    ensure
      if counted
        counted = false # rubocop:disable Lint/UselessAssignment -- read by an ensure that runs again
        @ops.pop
        settle(failed) if @ops.empty? && !@pending.empty?
      end
    end
  end
end

# Fact 14d: the cost of the entry of Guard.run with the gate (lib/) and without
# it (UngatedGuardRun, with a prepend after the first measurement), with the
# operations of fact 7.
def gate_cost(nc, _parent)
  calls = 200_000
  plane = nc.stdplane.create_child(rows: 60, cols: 200)
  ops = {
    "move_cursor(0, 0)" => -> { plane.move_cursor(0, 0) },
    "cursor_y" => -> { plane.cursor_y },
    "Guard.run {}" => -> { Notcurses::Guard.run {} }
  }
  bench = lambda do
    ops.transform_values do |op|
      runs = Array.new(5) do
        t = now
        calls.times { op.call }
        (now - t) / calls * 1e6
      end
      runs.sort[2].round(3)
    end
  end
  bench.call # warm-up, discarded
  out = {calls: calls, gate: bench.call}
  Notcurses::Guard.singleton_class.prepend(UngatedGuardRun)
  out[:none] = bench.call
  plane.close
  out
end

def try_value
  yield
rescue => e
  failure(e)
end

# Changes the size of the pty and right afterwards does Context#refresh:
# notcurses_refresh resizes the stdplane and calls the resize callbacks of its
# children (notcurses.c:1009) from inside the C call.
def resized_refresh(nc, ticker, seen, rows, cols)
  seen.clear
  GvlGate.reset!
  ticker.wait_after(now)
  ticker.reset!
  $stdin.winsize = [rows, cols]
  t0 = now
  dims = try_value { nc.refresh }
  t1 = now
  ticker.wait_after(t1)
  {dims: dims, ms: ms(t1 - t0), ticker_max_ms: ms(ticker.max), callback: seen.dup, calls: GvlGate.report}
end

# Another thread does the render without the GVL. After 20 ms the main thread
# calls Plane#cursor_y and waits at the gate; 10 ms later a SIGUSR1 handler,
# which runs in the main thread inside that wait, also calls Plane#cursor_y (in
# a trap the wait cannot use Mutex#lock).
def render_elsewhere(nc)
  side = nc.stdplane.create_child(rows: 2, cols: 2)
  fill(nc, 5)
  nc.render # fills the buffer of the pty: the next render waits for the reader
  fill(nc, 6)
  GvlGate.reset!
  in_trap = {}
  old = Signal.trap("USR1") do
    t = now
    in_trap[:result] = try { side.cursor_y }
    in_trap[:ms] = ms(now - t)
  end
  # rubocop:disable ThreadSafety/NewThread -- the thread of the render and the one of the signal
  renderer = Thread.new do
    t = now
    [try { nc.render }, ms(now - t)]
  end
  signal = Thread.new do
    sleep 0.03
    Process.kill(:USR1, Process.pid)
  end
  # rubocop:enable ThreadSafety/NewThread
  sleep 0.02
  t = now
  result = try { side.cursor_y }
  took = ms(now - t)
  render, render_ms = renderer.join(WAIT_S)&.value || ["not finished", nil]
  signal.join(WAIT_S)
  sleep 0.01 # a signal that arrives late still finds the handler
  Signal.trap("USR1", old)
  side.close
  {render: render, render_ms: render_ms, main: result, main_ms: took, trap: in_trap, calls: GvlGate.report}
end

# Fact 14e: the edge cases of the gate on the wrapper. A user Ruby callback
# called by the C code inside a refresh (veto of Guard.exclusive: the refresh
# holds the GVL, review of PR #50); the same from a task of EventLoop (under the
# scheduler: on Ruby 3.1 Util.blocking uses a new Fiber); a render in another
# thread while the main thread and one of its trap handlers call the wrapper;
# Context#close from another thread 20 ms after the start of a render.
def gate_edges(nc, _parent)
  raise "gate_edges runs only in the gate mode" unless MODE == "gate"

  require "io/console"
  seen = {}
  cb = lambda do |plane|
    seen[:main_thread] = Thread.current.equal?(Thread.main)
    seen[:blocking_fiber] = Fiber.current.blocking?
    seen[:busy] = Notcurses::Guard.busy
    seen[:owner_is_me] = Notcurses::Guard.gate_owner.equal?(Thread.current)
    seen[:dims] = plane.dims # a wrapper operation from the callback: it passes the gate
    # as in the wrapper, inside a Guard.run: the nested operation counts
    seen[:nested_free] = Notcurses::Guard.run { Notcurses::Guard.exclusive(true) { |free| free } }
  end
  nc.stdplane.create_child(rows: 5, cols: 10, resize: cb)
  warm_up(nc)
  ticker = Ticker.new
  out = {refresh: resized_refresh(nc, ticker, seen, 70, 220)}

  ev = Notcurses::UI::EventLoop.new(nc)
  task = {}
  ev.async do
    task[:scheduler] = !Fiber.current_scheduler.nil?
    task.merge!(resized_refresh(nc, ticker, seen, 80, 240))
  rescue => e
    task[:error] = failure(e)
  ensure
    ev.stop
  end
  ev.after(WAIT_S / 2) { ev.stop }
  task[:reason] = ev.run
  out[:task] = task
  out[:other] = render_elsewhere(nc)

  fill(nc, 3)
  nc.render # fills the buffer of the pty: the next render waits for the reader
  fill(nc, 4)
  GvlGate.reset!
  q = Queue.new
  # rubocop:disable ThreadSafety/NewThread -- the thread that closes the context during the render
  closer = Thread.new do
    q.pop
    sleep 0.02
    t = now
    [try { nc.close }, t, now]
  end
  # rubocop:enable ThreadSafety/NewThread
  q.push(true)
  t0 = now
  render = try { nc.render }
  t1 = now
  closed = nc.closed?
  close, c0, c1 = closer.join(WAIT_S)&.value || ["not finished", t1, t1]
  out[:close] = {render: render, render_ms: ms(t1 - t0), close: close, close_at_ms: ms(c0 - t0),
                 close_ms: ms(c1 - c0), closed_after_render: closed, busy_after: Notcurses::Guard.busy,
                 next_render: try { nc.render }, calls: GvlGate.report}
  out
end

# The pairs of short escapes of fact 15: the first call writes the escape that
# the second one undoes, so each call writes (cursor_enable at the same position
# and mice_disable with the mouse off would not write).
ESCAPE_PAIRS = {
  "cursor_enable/cursor_disable" => [->(nc) { nc.cursor_enable(y: 0, x: 0) }, ->(nc) { nc.cursor_disable }],
  "mice_enable/mice_disable" => [->(nc) { nc.mice_enable }, ->(nc) { nc.mice_disable }]
}.freeze
ESCAPE_CALLS = 5000
SLOW_S = 0.1

# Fact 15: short escapes with the reader of the terminal paused for 1.5 s. The
# calls alternate up to ESCAPE_CALLS or until the first one that lasts longer
# than SLOW_S; bytes are the bytes of all the calls, including the slow one.
def short_escapes(nc, parent)
  ticker = Ticker.new
  ESCAPE_PAIRS.to_h do |name, ops|
    parent.mark
    ticker.wait_after(now)
    ticker.reset!
    parent.say "pause 1.5"
    parent.wait_go # the reader is paused
    t_start = now
    calls = 0
    slow = nil
    while calls < ESCAPE_CALLS
      t = now
      ops[calls % 2].call(nc)
      calls += 1
      took = now - t
      next unless took > SLOW_S

      slow = [calls, took]
      break
    end
    loop_s = now - t_start
    ticker.wait_after(now)
    [name, {calls: calls, slow_index: slow&.first, slow_ms: ms(slow&.last), loop_ms: ms(loop_s),
            ticker_max_ms: ms(ticker.max), bytes: parent.mark}]
  end
end

SCENARIOS = %w[fdplane eventloop raise_render stuck_render callbacks guard_cost direct_shared direct_file
  close_after_frame putegc_cost hog_render hog_eventloop fdplane_probe eventloop_keys gate_stress gate_cost
  gate_edges short_escapes].freeze
abort "unknown scenario: #{scenario}" unless SCENARIOS.include?(scenario)

if mode == "blocking"
  old = Notcurses::FFI.attached_functions.fetch(:ncpile_rasterize)
  Notcurses::FFI.attach_function(:ncpile_rasterize, old.param_types, old.return_type, blocking: true)
  raise "ncpile_rasterize: redeclaration not active" if Notcurses::FFI.attached_functions.fetch(:ncpile_rasterize).equal?(old)
end

Process.setsid
tty = File.open(tty_path, File::RDWR)
tty.ioctl(TIOCSCTTY, 0)
$stdin.reopen(tty)
parent = Parent.new

res = case scenario
when "direct_shared", "direct_file"
  # fd 0 and 1 are dups of the same open of the tty, as in a real terminal
  $stdout.reopen(tty)
  # output: nil = since batch 23 (ICH-610) a new open of the tty of stdout, like a path: the defect of fact 8 (stdout of
  # the libc that shares the O_NONBLOCK of stdin) can be measured only with the lib from before
  Notcurses::Direct.new(termtype: "xterm-256color", output: (scenario == "direct_file") ? tty_path : nil)
else
  Notcurses::Context.new(output: tty_path, termtype: "xterm-256color", suppress_banners: true,
    release_gvl: mode == "gate")
end
begin
  parent.say "ready"
  parent.wait_go
  result = send(scenario, res, parent)
  parent.say "result #{JSON.generate(result)}"
  parent.wait_go
ensure
  res.close
end
