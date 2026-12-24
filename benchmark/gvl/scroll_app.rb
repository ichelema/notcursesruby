# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/notcurses.c
# frozen_string_literal: true

# Application of benchmark/gvl/scroll.rb (study ICH-611), in a child process:
# scroll.rb starts it, it is not meant to be run by hand.
#
#   ruby -Ilib benchmark/gvl/scroll_app.rb SHAPE MODE TTY
#
# On a scrolling stdplane each newline does notcurses_render inside ncplane_put
# (notcurses.c:1981-1984), even outside the last row. The study measures where
# to release the GVL for that render.
#
# SHAPE: frame (fills the stdplane without a render, then one line with "\n":
# the render rewrites the whole screen, about 12 KB), short (a text of LINES
# short lines in one call) or short_calls (LINES calls of one short line). MODE:
# - today: Plane#putstr with release_gvl: false, as before ICH-611;
# - gate: Plane#putstr with release_gvl: true, the final code
#   (lib/notcurses/plane.rb): releases the GVL only for the EGC that wraps to
#   the next row, and only if no other thread is in the "run" state
#   (Plane.computing_elsewhere?);
# - egc: like gate, but Plane.computing_elsewhere? always returns false:
#   releases the GVL for the EGC that wraps to the next row even with threads
#   that compute (the discarded option: for comparison);
# - every: a prototype that releases the GVL for each EGC (the mode that the
#   issue excludes: for comparison). It has the loop of the final code
#   (Plane#put_breaking_lines): it passes the rest of the string to the C
#   function and advances by the bytes that the C function has consumed, and it
#   calls the twin ncplane_putegc_yx_nogvl only from Guard.exclusive, with the
#   veto of the resize callbacks.
#
# BUSY: Ruby threads that compute without stopping (default 0). LINES: lines of
# the short shapes (default 50). fd 3: lines for scroll.rb ("ready",
# "rep JSON"); fd 4: "go" lines from scroll.rb, one before each repetition and
# one to close. REPS and WARMUP: repetitions; TIMEOUT_S: deadline of each wait.
# A "ticker" thread does sleep 0.001 in a loop and keeps the longest pause
# between two ticks.

require "json"
require "notcurses"
# IO#wait_readable has been in the core since Ruby 3.2: on 4.0 require "io/wait" prints a warning (as in context.rb)
require "io/wait" unless IO.method_defined?(:wait_readable)

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

F = Notcurses::FFI

# Calls to the twin without the GVL in the repetition in progress, including
# those of the final code: the twin is wrapped once, before the init.
COUNT = {nogvl: 0}
F.singleton_class.prepend(Module.new do
  def ncplane_putegc_yx_nogvl(*args)
    COUNT[:nogvl] += 1
    super
  end
end)

shape, mode, tty_path = ARGV
abort "forma sconosciuta: #{shape}" unless %w[frame short short_calls].include?(shape)
abort "modo sconosciuto: #{mode}" unless %w[today gate egc every].include?(mode)

TIOCSCTTY = 0x540E # Linux
REPS = Integer(ENV.fetch("REPS")) + Integer(ENV.fetch("WARMUP"))
WAIT_S = Float(ENV.fetch("TIMEOUT_S"))
BUSY = Integer(ENV.fetch("BUSY", "0"))
LINES = Integer(ENV.fetch("LINES", "50"))

# Fills the whole stdplane with the character of repetition i, without a render
# (200 columns from x = 0 do not wrap).
def fill(plane, i)
  rows, cols = plane.dims
  line = ("a".ord + (i % 26)).chr * cols
  rows.times { |y| plane.putstr(line, y: y, x: 0) }
end

if mode == "egc"
  Notcurses::Plane.singleton_class.prepend(Module.new do
    def computing_elsewhere? = false
  end)
end

# The prototype of the every mode: writes text from the cursor, each EGC without
# the GVL.
def every_write(nc, plane, text)
  Notcurses::Guard.run do
    ptr = plane.to_ptr
    # like sync_scrolling_stdplane!: the render before a write that can wrap
    F.ncpile_render(ptr)
    used = FFI::MemoryPointer.new(:size_t)
    bytes = text.b
    off = 0
    while off < bytes.bytesize
      rest = bytes.byteslice(off..)
      rc = Notcurses::Guard.exclusive(true, veto: nc.resize_veto) do |free|
        free ? F.ncplane_putegc_yx_nogvl(ptr, -1, -1, rest, used) : F.ncplane_putegc_yx(ptr, -1, -1, rest, used)
      end
      raise "ncplane_putegc_yx: #{rc}" if rc.negative?
      break if used.read(:size_t).zero?

      off += used.read(:size_t)
    end
  end
end

MODE = mode

def write(nc, text)
  plane = nc.stdplane
  (MODE == "every") ? every_write(nc, plane, text) : plane.putstr(text)
end

def short_line(i, n) = format("riga %04d di log, ripetizione %02d\n", n, i)

Process.setsid
tty = File.open(tty_path, File::RDWR)
tty.ioctl(TIOCSCTTY, 0)
$stdin.reopen(tty)
results = IO.new(3, "w")
results.sync = true
control = IO.new(4, "r")

nc = Notcurses::Context.new(output: tty_path, termtype: "xterm-256color", suppress_banners: true,
  release_gvl: mode != "today")
std = nc.stdplane
std.scrolling = true
fill(std, 0)
nc.render
std.move_cursor(std.dims[0] - 1, 0)

last_tick = now
max_gap = 0.0
# rubocop:disable ThreadSafety/NewThread -- the measured thread and the threads that compute, next to the writes
Thread.new do
  loop do
    sleep 0.001
    t = now
    gap = t - last_tick
    max_gap = gap if gap > max_gap
    last_tick = t # after max_gap: whoever sees the new tick also sees its pause
  end
end
BUSY.times do
  Thread.new do
    n = 0
    loop { n += 1 }
  end
end
# rubocop:enable ThreadSafety/NewThread

wait_tick = lambda do |t|
  deadline = now + WAIT_S
  sleep 0.0002 until last_tick > t || now > deadline
  raise "il ticker non gira" unless last_tick > t
end

wait_go = lambda do
  raise "scroll.rb non risponde" unless control.wait_readable(WAIT_S)
  raise "scroll.rb ha chiuso il canale" unless control.gets == "go\n"
end

begin
  results.puts "ready"
  REPS.times do |i|
    wait_go.call
    if shape == "frame"
      fill(std, i + 1)
      std.move_cursor(std.dims[0] - 1, 0)
    end
    wait_tick.call(now)
    max_gap = 0.0
    COUNT[:nogvl] = 0
    t0 = now
    case shape
    when "frame" then write(nc, "#{"z" * 10}\n")
    when "short" then write(nc, Array.new(LINES) { |n| short_line(i, n) }.join)
    when "short_calls" then LINES.times { |n| write(nc, short_line(i, n)) }
    end
    t1 = now
    wait_tick.call(t1)
    results.puts "rep #{JSON.generate({dur: t1 - t0, pause: max_gap, nogvl: COUNT[:nogvl]})}"
  end
  wait_go.call
ensure
  nc.close
end
