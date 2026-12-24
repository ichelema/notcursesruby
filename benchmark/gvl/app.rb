# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/render.c
# frozen_string_literal: true

# Application of benchmark/gvl/run.rb (study ICH-602), in a child process:
# run.rb starts it, it is not meant to be run by hand.
#
#   ruby -Ilib benchmark/gvl/app.rb OPERATION MODE TTY
#   ruby -Ilib benchmark/gvl/app.rb list
#
# OPERATION: a key of OPS (list prints them one per line and exits). MODE: today
# (Context.new with release_gvl: false, the behavior from before ICH-609: the C
# function holds the GVL), blocking (like today, and before the init it
# redeclares the C functions of the operation with blocking: true, only in this
# process and without protections: for comparison) or gate (release_gvl: true,
# the default: the exclusive gate of lib/notcurses/guard.rb). The gate covers
# render, refresh, scrollup and scrollup_child, and the writes of Direct beyond
# Direct::LONG_WRITE bytes (ICH-612: Direct.new with release_gvl: like Context;
# in the gate mode the text goes to the fd from Ruby, not from ncdirect_putstr);
# for the other operations the gate mode stays in the table and measures the
# same path as today: the row shows that the gate does not cover it. The process
# becomes a session leader and takes TTY as its controlling terminal. fd 3:
# lines for run.rb ("ready", "rep JSON"); fd 4: "go" lines from run.rb, one
# before each repetition and one to close. REPS and WARMUP: repetitions;
# TIMEOUT_S: deadline of each wait.
#
# A "ticker" thread does sleep 0.001 in a loop and keeps the longest pause
# between two ticks: with the C function that holds the GVL the ticker stays
# stopped for the whole write on the terminal.
#
# How to check that the redeclaration is active: the path of the wrapper calls
# the functions as methods of the module Notcurses::FFI (for example
# Context#render → FFI.ncpile_rasterize, with release_gvl: false), and
# attach_function redefines those methods. The check is the measurement: with a
# terminal at 100 KB/s, in the today mode the pause of the ticker is about the
# duration of the operation, in the blocking and gate modes it drops to a few ms
# while the duration stays the same. In addition, in the blocking mode the child
# checks that attached_functions contains a new function (not the one of lib/).

require "json"
require "notcurses"
# IO#wait_readable has been in the core since Ruby 3.2: on 4.0 require "io/wait" prints a warning (as in context.rb)
require "io/wait" unless IO.method_defined?(:wait_readable)

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

# Fills the whole stdplane with the character of repetition i: each cell changes
# from the previous repetition (200x60 cells, about 12 KB per frame).
def fill(nc, i)
  plane = nc.stdplane
  rows, cols = plane.dims
  line = ("a".ord + (i % 26)).chr * cols
  rows.times { |y| plane.putstr(line, y: y, x: 0) }
end

# bytes bytes of lines of 199 characters plus "\n", with the character of
# repetition i (the last line can be incomplete).
def direct_text(i, bytes) = (((("a".ord + (i % 26)).chr * 199) + "\n") * ((bytes / 200) + 1)).byteslice(0, bytes)

# putstr and flush of Direct, with the duration of each.
def direct_write(d, text)
  t0 = now
  d.putstr(text)
  t1 = now
  d.flush
  {putstr: t1 - t0, flush: now - t1}
end

# RELEASE_GVL is defined after ARGV has been read.
def open_context(tty)
  Notcurses::Context.new(output: tty, termtype: "xterm-256color", suppress_banners: true, release_gvl: RELEASE_GVL)
end

# A scrolling stdplane, filled and already drawn.
def open_scrolling(tty)
  nc = open_context(tty)
  nc.stdplane.scrolling = true
  fill(nc, 0)
  nc.render
  nc
end

# The context and the child of the stdplane that scrollup_child moves up.
Scroller = Struct.new(:nc, :child) do
  def close
    child.close
    nc.close
  end
end

# The child of scrollup_child sticks out by CHILD_OUT rows below the stdplane.
CHILD_ROWS = 4
CHILD_OUT = 2

def child_y(nc) = nc.stdplane.dims[0] - CHILD_ROWS + CHILD_OUT

# Measured operations. blocking: the C functions to redeclare with blocking:
# true (the signature stays the one of lib/notcurses/ffi/functions.rb); setup:
# opens the resource (it has close); prep: prepares repetition i outside the
# measurement and returns the argument of run; run: the measured operation,
# returns nil or the durations in seconds of its parts.
OPS = {
  "render" => {
    blocking: %i[ncpile_rasterize],
    setup: ->(tty) { open_context(tty) },
    prep: ->(nc, i) { fill(nc, i) },
    run: lambda do |nc, _arg|
      nc.render
      nil
    end
  },
  "refresh" => {
    blocking: %i[notcurses_refresh],
    setup: lambda do |tty|
      nc = open_context(tty)
      fill(nc, 0)
      nc.render
      nc
    end,
    prep: ->(_nc, _i) {},
    run: lambda do |nc, _arg|
      nc.refresh
      nil
    end
  },
  # Path A2: on the stdplane ncplane_scrollup does notcurses_render inside the C
  # code (notcurses.c:1810-1811). prep fills without a render, so the render of
  # the scroll rewrites all the rows.
  "scrollup" => {
    blocking: %i[ncplane_scrollup],
    setup: ->(tty) { open_scrolling(tty) },
    prep: ->(nc, i) { fill(nc, i + 1) },
    run: lambda do |nc, _arg|
      nc.stdplane.scrollup
      nil
    end
  },
  # Path A2: ncplane_scrollup_child calls ncplane_scrollup in the C code
  # (notcurses.c:1835), and therefore also the render. The child sticks out
  # below the stdplane and moves up with the scroll: prep brings it back down,
  # fills the stdplane and rewrites the child with a new character. With a child
  # that does not change the frame drops to about 12 KB and sometimes fits
  # entirely in the buffer of the pty without waiting for the reader.
  "scrollup_child" => {
    blocking: %i[ncplane_scrollup_child],
    setup: lambda do |tty|
      nc = open_scrolling(tty)
      Scroller.new(nc, nc.stdplane.create_child(rows: CHILD_ROWS, cols: nc.stdplane.dims[1], y: child_y(nc), x: 0))
    end,
    prep: lambda do |s, i|
      fill(s.nc, i + 1)
      line = ("A".ord + (i % 26)).chr * s.child.dims[1]
      CHILD_ROWS.times { |y| s.child.putstr(line, y: y, x: 0) }
      s.child.move(child_y(s.nc), 0)
    end,
    run: lambda do |s, _arg|
      s.nc.stdplane.scrollup_child(s.child)
      nil
    end
  },
  "direct_putstr" => {
    blocking: %i[ncdirect_putstr ncdirect_flush],
    setup: ->(tty) { Notcurses::Direct.new(output: tty, termtype: "xterm-256color", release_gvl: RELEASE_GVL) },
    # 60 lines of 199 characters and "\n": 12000 bytes
    prep: ->(_d, i) { direct_text(i, 12_000) },
    run: ->(d, text) { direct_write(d, text) }
  },
  # Direct leaves the terminal cooked (OPOST): a write of 12 KB fits in the
  # buffer of the pty without waiting for the reader, one of 64 KB does not.
  # With REPS=30 it adds about one minute to the run (0.7 s per repetition at
  # 100 KB/s).
  "direct_putstr_64k" => {
    blocking: %i[ncdirect_putstr ncdirect_flush],
    setup: ->(tty) { Notcurses::Direct.new(output: tty, termtype: "xterm-256color", release_gvl: RELEASE_GVL) },
    prep: ->(_d, i) { direct_text(i, 65_536) },
    run: ->(d, text) { direct_write(d, text) }
  },
  # Path A3: on a scrolling stdplane, the newline does notcurses_render inside
  # ncplane_put (notcurses.c:1981-1984). Plane#putstr writes with
  # FFI.ncplane_putstr_yx, reimplemented in Ruby (inline_reimpl.rb), which calls
  # the C function ncplane_putegc_yx for each EGC: the ncplane_putegc_yx of the
  # "\n" writes the frame, and it is the one to redeclare. Before that,
  # sync_scrolling_stdplane! does ncpile_render, which does not write on the
  # terminal. prep fills without a render (200 columns from x = 0 do not wrap),
  # so the render of the scroll rewrites all the rows.
  "scroll_putstr" => {
    blocking: %i[ncplane_putegc_yx],
    setup: ->(tty) { open_scrolling(tty) },
    prep: ->(nc, i) { fill(nc, i + 1) },
    run: lambda do |nc, _arg|
      nc.stdplane.putstr("#{"z" * 10}\n", y: nc.stdplane.dims[0] - 1, x: 0)
      nil
    end
  },
  # Path B: a small escape right after a large frame. prep ends when the kernel
  # has taken all the bytes of the frame, but the buffer of the pty still has
  # room for a few escapes: the measurement gives 0.1 ms, that is, it says that
  # an escape after a frame does not wait, not that an escape never waits. With
  # the buffer full the short escapes also wait for the reader (blocking_write,
  # fbuf.h:302-329): fact 15 of facts.rb proves it.
  "cursor_after_render" => {
    blocking: %i[notcurses_cursor_enable],
    setup: ->(tty) { open_context(tty) },
    prep: lambda do |nc, i|
      nc.cursor_disable # cursor_enable at the same position writes nothing (render.c:1747)
      fill(nc, i)
      nc.render
    end,
    run: lambda do |nc, _arg|
      nc.cursor_enable(y: 0, x: 0)
      nil
    end
  },
  # Path C: like cursor_after_render, with the escape of the mouse.
  "mice_after_render" => {
    blocking: %i[notcurses_mice_enable],
    setup: ->(tty) { open_context(tty) },
    prep: lambda do |nc, i|
      nc.mice_disable
      fill(nc, i)
      nc.render
    end,
    run: lambda do |nc, _arg|
      nc.mice_enable
      nil
    end
  }
}.freeze

if ARGV == ["list"]
  puts OPS.keys
  exit
end

op_name, mode, tty_path = ARGV
op = OPS.fetch(op_name)
abort "unknown mode: #{mode}" unless %w[today blocking gate].include?(mode)

RELEASE_GVL = mode == "gate"
TIOCSCTTY = 0x540E # Linux
REPS = Integer(ENV.fetch("REPS")) + Integer(ENV.fetch("WARMUP"))
WAIT_S = Float(ENV.fetch("TIMEOUT_S"))

if mode == "blocking"
  op[:blocking].each do |name|
    old = Notcurses::FFI.attached_functions.fetch(name)
    Notcurses::FFI.attach_function(name, old.param_types, old.return_type, blocking: true)
    raise "#{name}: redeclaration not active" if Notcurses::FFI.attached_functions.fetch(name).equal?(old)
  end
end

Process.setsid
tty = File.open(tty_path, File::RDWR)
tty.ioctl(TIOCSCTTY, 0)
$stdin.reopen(tty)
results = IO.new(3, "w")
results.sync = true
control = IO.new(4, "r")

last_tick = now
max_gap = 0.0
# rubocop:disable ThreadSafety/NewThread -- the measured thread, next to the operations
Thread.new do
  loop do
    sleep 0.001
    t = now
    gap = t - last_tick
    max_gap = gap if gap > max_gap
    last_tick = t # after max_gap: whoever sees the new tick also sees its pause
  end
end
# rubocop:enable ThreadSafety/NewThread

# Waits for a tick of the ticker after the instant t: in this way the pause that
# ends after t is already in max_gap.
wait_tick = lambda do |t|
  deadline = now + WAIT_S
  sleep 0.0002 until last_tick > t || now > deadline
  raise "the ticker does not run" unless last_tick > t
end

wait_go = lambda do
  raise "run.rb does not answer" unless control.wait_readable(WAIT_S)
  raise "run.rb closed the channel" unless control.gets == "go\n"
end

res = op[:setup].call(tty_path)
begin
  results.puts "ready"
  REPS.times do |i|
    wait_go.call
    arg = op[:prep].call(res, i)
    # the pause of the ticker during prep (Ruby with the GVL) must not go into
    # the measurement
    wait_tick.call(now)
    max_gap = 0.0
    t0 = now
    parts = op[:run].call(res, arg)
    t1 = now
    wait_tick.call(t1)
    results.puts "rep #{JSON.generate({dur: t1 - t0, pause: max_gap, parts: parts})}"
  end
  wait_go.call
ensure
  res.close
end
