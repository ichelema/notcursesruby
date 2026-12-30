# frozen_string_literal: true

require "json"
require_relative "../support/nc_helpers"
require "tmpdir"
require_relative "../support/slow_terminal"

# ICH-609: the write of the frame (Context#render, Context#refresh,
# Plane#scrollup on the stdplane) releases the GVL from the exclusive gate of
# Notcurses::Guard. Each example runs in a child process with a timeout
# (NcHelpers.run_child), on a pty that the rspec process reads at 100 KB/s
# (SlowTerminal): a frame of 12 KB waits for the reader about 120 ms. The child
# writes its measurements in "result NAME JSON" lines. The thresholds are wide:
# the durations alternate between about 80 and 120 ms (study ICH-602,
# memory/design/studio-gvl.md), and the CI runs in a container.
RSpec.describe "Release of the GVL in the write of the frame (integration, slow pty)" do
  # Common start of the children: the pty as stdin and as output of the context,
  # a warm-up frame (the first frame after the init fits in the kernel buffer
  # without waiting), a "ticker" thread that does sleep 0.001 in a loop and
  # keeps the longest pause between two ticks.
  def prelude = <<~'RUBY'
    require "io/console" # IO#winsize= for the resize tests
    require "json"
    require "notcurses"
    $stdout.sync = true
    $stdin.reopen(File.open(ENV.fetch("NC_TTY"), "r+"))
    WAIT_S = 5

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    def ms(seconds) = seconds && (seconds * 1000).round(2)
    def report(name, value) = puts("result #{name} #{JSON.generate(value)}")

    def open_context(**opts)
      nc = Notcurses::Context.new(output: ENV.fetch("NC_TTY"), termtype: "xterm-256color", suppress_banners: true, **opts)
      fill(nc, "z")
      nc.render
      nc
    end

    # All the cells of the 60x200 stdplane with ch: about 12 KB of frame if ch changes.
    def fill(nc, ch)
      plane = nc.stdplane
      rows, cols = plane.dims
      rows.times { |y| plane.putstr(ch * cols, y: y, x: 0) }
    end

    class Ticker
      attr_reader :max

      def initialize
        @last = now
        @max = 0.0
        Thread.new do
          loop do
            sleep 0.001
            t = now
            gap = t - @last
            @max = gap if gap > @max
            @last = t # after max: code that sees the new tick also sees its pause
          end
        end
      end

      # Starts a measurement: waits for a tick and resets the longest pause.
      def start
        wait_after(now)
        @max = 0.0
      end

      # Waits for a tick after the instant t: the pause that contains t is
      # already in max.
      def wait_after(t)
        deadline = now + WAIT_S
        sleep 0.0002 until @last > t || now > deadline
        raise "the ticker does not run" unless @last > t
      end
    end

    # The calls to the twin functions without the GVL: [thread, start, end,
    # value]. With an asynchronous exception that arrived inside ruby-ffi on
    # return from the C function the call does not appear.
    NOGVL = []
    # One method per twin function, written as text: rule 8 forbids
    # define_method.
    def watch_nogvl!
      code = Notcurses::FFI.attached_functions.keys.grep(/_nogvl\z/).map do |name|
        "def #{name}(*args) = (t0 = now; rc = super; NOGVL << [Thread.current, t0, now, rc]; rc)\n"
      end
      Notcurses::FFI.singleton_class.prepend(Module.new { module_eval(code.join) })
    end

    def nogvl_span(thread, from) = NOGVL.find { |th, t0, _, _| th.equal?(thread) && t0 >= from }
  RUBY

  # @param head [String] code of the child before {prelude}, that is, before
  #   require "notcurses"
  # @return [Array(Hash, String)] the "result" lines of the child by name and
  #   the bytes that the terminal has read
  def run_gvl(body, env: {}, head: "", timeout: 20)
    terminal = SlowTerminal.new(100_000)
    out, status, timed_out = NcHelpers.run_child(head + prelude + body, timeout:,
      env: env.merge("NC_TTY" => terminal.path))
    log = terminal.drain
    expect(timed_out).to be(false), "the child did not finish within #{timeout} s (a blocked thread?):\n#{out}"
    expect(status.exitstatus).to eq(0), out
    results = out.lines.grep(/\Aresult /).to_h do |line|
      name, json = line.delete_prefix("result ").split(" ", 2)
      [name, JSON.parse(json)]
    end
    [results, log]
  ensure
    terminal&.close
  end

  def median(values) = values.sort[values.size / 2]

  # Cells of the character ch written to the terminal: the runs of at least 10
  # ch (no escape sequence contains one), so a frame split by cursor moves still
  # counts. A whole frame of ch is 60 x 200 cells.
  def cells(log, ch) = log.scan(/#{ch}{10,}/).sum(&:size)

  # Criteria 1 and 4: with release_gvl: true (default) another Ruby thread makes
  # progress during the write; with false (NC_HOLD) it stays stopped for the
  # whole write, as before ICH-609. Without NC_HOLD the script does not pass the
  # keyword, so it runs also with the lib of master.
  def frame_script = <<~RUBY
    op = ENV.fetch("NC_OP")
    opts = {scrolling: op == "scrollup"}
    opts[:release_gvl] = false if ENV["NC_HOLD"]
    nc = open_context(**opts)
    ticker = Ticker.new
    reps = Array.new(6) do |i|
      fill(nc, ("a".ord + i).chr) unless op == "refresh" # refresh rewrites the whole frame
      ticker.start
      t0 = now
      case op
      when "render" then nc.render
      when "refresh" then nc.refresh
      when "scrollup" then nc.stdplane.scrollup # render inside the C code, with the new rows
      end
      t1 = now
      ticker.wait_after(t1)
      {ms: ms(t1 - t0), pause: ms(ticker.max)}
    end
    nc.close
    report "reps", reps
  RUBY

  # @return [Array(Float, Float, Array<Hash>)] medians of the duration and of
  #   the pause of the ticker in ms, and the repetitions
  def frame_medians(op, env = {})
    reps = run_gvl(frame_script, env: env.merge("NC_OP" => op)).first.fetch("reps")
    [median(reps.map { |r| r["ms"] }), median(reps.map { |r| r["pause"] }), reps]
  end

  {"render" => "Context#render", "refresh" => "Context#refresh",
   "scrollup" => "Plane#scrollup on the scrolling stdplane"}.each do |op, what|
    it "#{what} lets another Ruby thread run while the slow terminal reads the frame, " \
       "and with release_gvl: false keeps it stopped" do
      duration, pause, reps = frame_medians(op)
      # the write really waits for the terminal: 12 KB at 100 KB/s
      expect(duration).to be >= 50, reps.to_s
      expect(pause).to be < duration * 0.25, reps.to_s
      duration, pause, reps = frame_medians(op, "NC_HOLD" => "1")
      expect(duration).to be >= 50, reps.to_s
      expect(pause).to be >= duration * 0.75, reps.to_s
    end
  end

  # ICH-611, criteria 2 and 3: on a scrolling stdplane the newline of a write
  # renders inside ncplane_put (notcurses.c:1981-1984). fill leaves the cursor
  # at x == cols in the last row, so the first EGC wraps and the render rewrites
  # the whole screen (about 12 KB). Only the calls that scroll or wrap use a twin
  # function: NOGVL counts them. In the child there is only the ticker, which
  # sleeps: no thread is computing.
  def line_script = <<~RUBY
    op = ENV.fetch("NC_OP")
    opts = {scrolling: true}
    opts[:release_gvl] = false if ENV["NC_HOLD"]
    nc = open_context(**opts)
    watch_nogvl!
    std = nc.stdplane
    rows, cols = std.dims
    ticker = Ticker.new
    reps = Array.new(6) do |i|
      fill(nc, ("a".ord + i).chr)
      ticker.start
      NOGVL.clear
      t0 = now
      case op
      when "putstr" then std.putstr("zz")
      when "putegc" then std.putegc("z")
      when "putc" then std.putc(Notcurses::Cell.new(egc: "z"))
      when "hline" then std.hline("z", 4, y: rows - 1, x: cols - 2)
      when "hline of 3 rows" then std.hline("z", 2 + (2 * cols), y: rows - 1, x: cols - 2)
      when "puttext" then std.puttext("zz\\nzz", y: rows - 1)
      end
      t1 = now
      ticker.wait_after(t1)
      {ms: ms(t1 - t0), pause: ms(ticker.max), nogvl: NOGVL.size}
    end
    nc.close
    report "reps", reps
  RUBY

  def line_medians(op, env = {})
    reps = run_gvl(line_script, env: env.merge("NC_OP" => op)).first.fetch("reps")
    [median(reps.map { |r| r["ms"] }), median(reps.map { |r| r["pause"] }), reps]
  end

  # hline scrolls the stdplane first (ICH-603), then draws the line with a call for each wrap (ICH-875).
  {"putstr" => 1, "putegc" => 1, "putc" => 1, "hline" => 2, "hline of 3 rows" => 3, "puttext" => 1}.each do |op, count|
    it "Plane##{op} that scrolls the stdplane lets another thread run while the slow terminal reads " \
       "the frame, with #{(count == 1) ? "only one call" : "#{count} calls"} without the GVL; with release_gvl: false it keeps the thread stopped" do
      duration, pause, reps = line_medians(op)
      expect(duration).to be >= 50, reps.to_s
      expect(pause).to be < duration * 0.25, reps.to_s
      expect(reps.map { |r| r["nogvl"] }.uniq).to eq([count]), reps.to_s
      duration, pause, reps = line_medians(op, "NC_HOLD" => "1")
      expect(duration).to be >= 50, reps.to_s
      expect(pause).to be >= duration * 0.75, reps.to_s
      expect(reps.map { |r| r["nogvl"] }.uniq).to eq([0]), reps.to_s
    end
  end

  # A line of hline is a call for each wrap (ICH-875): each one asks again whether another thread is computing, as the
  # wraps of putstr do. The thread starts during the first call, the scroll, which waits for the slow terminal.
  it "a thread that starts to compute during a line of hline: the wraps after that hold the GVL" do
    calls = run_gvl(<<~RUBY).first.fetch("calls")
      nc = open_context(scrolling: true)
      watch_nogvl!
      std = nc.stdplane
      rows, cols = std.dims
      counts = [false, true].map do |computing|
        fill(nc, computing ? "k" : "m")
        go = done = false
        thread = Thread.new do
          sleep 0.0002 until go
          sleep 0.005
          nil until done || !computing
        end
        sleep 0.01 # the thread has already had its first turn: it sleeps
        NOGVL.clear
        go = true
        std.hline("z", 2 + (4 * cols), y: rows - 1, x: cols - 2)
        done = true
        thread.join
        NOGVL.size
      end
      nc.close
      report "calls", counts
    RUBY
    expect(calls).to eq([5, 1])
  end

  # On the primary screen the terminal scrolls one row at a time before the line (ICH-823), and each row is three calls:
  # each row asks again too. The thread starts at the end of the first row, and the line waits until it computes.
  it "a thread that starts to compute during the scroll before a line of hline: the rows after that hold the GVL" do
    calls = run_gvl(<<~RUBY).first.fetch("calls")
      nc = open_context(scrolling: true, no_alternate_screen: true)
      raise "the terminal does not scroll" unless nc.scroll_mode == :terminal
      watch_nogvl!
      AFTER_ROW = []
      Notcurses::FFI.singleton_class.prepend(Module.new do
        def ncplane_scrollup_nogvl(*args) = super.tap { AFTER_ROW.shift&.call }
      end)
      std = nc.stdplane
      rows, cols = std.dims
      counts = [false, true].map do |computing|
        count = 0
        done = false
        thread = nil
        AFTER_ROW << lambda do
          next unless computing

          thread = Thread.new { count += 1 until done }
          sleep 0.0002 until count.positive?
        end
        NOGVL.clear
        std.hline("z", 4 * cols, y: rows - 1, x: 0)
        done = true
        thread&.join
        NOGVL.size
      end
      nc.close
      report "calls", counts
    RUBY
    expect(calls).to eq([12, 3])
  end

  # Criterion 2: the block of an FdPlane, which a thread feeds every ms, waits
  # at the entry of the wrapper while the render writes without the GVL. The
  # probe (prepend on the singleton class of Notcurses::FFI, only in the child)
  # records the start of each C call of the wrapper that uses the context, a
  # plane or a cell, and the interval of each call without the GVL. An overlap
  # is a call of another thread that starts inside one of those intervals.
  # Without the gate, with blocking: true alone, there are thousands of them
  # (study ICH-602, fact 1).
  def fdplane_script = <<~'RUBY'
    pure = /\Anotcurses_(?:version|core_init|init|lex_|str_|ucs32_to_utf8|accountname|hostname|osversion)/
    CALLS = [] # [thread, name, start]
    SPANS = [] # [thread, start, end]
    watched = Notcurses::FFI.attached_functions.keys.select do |n|
      n.match?(/\A(?:ncplane|ncpile|nccell|notcurses)_/) && !n.match?(pure)
    end
    # One method per function, written as text: rule 8 forbids define_method.
    code = watched.map do |name|
      span = name.end_with?("_nogvl") ? "ensure SPANS << [Thread.current, t0, now]" : ""
      "def #{name}(*args)\n t0 = now\n CALLS << [Thread.current, :#{name}, t0]\n super\n#{span}\nend\n"
    end
    Notcurses::FFI.singleton_class.prepend(Module.new { module_eval(code.join) })
    calls = CALLS
    spans = SPANS
    nc = open_context
    plane = nc.stdplane.create_child(rows: 10, cols: 200, y: 50, x: 0)
    r, w = IO.pipe
    fd = Notcurses::FdPlane.new(plane, r) { |f, bytes| f.plane.putstr(bytes.force_encoding(Encoding::UTF_8)) }
    feeding = true
    feeder = Thread.new do
      n = 0
      while feeding
        w.write("riga #{n += 1}\n")
        sleep 0.001
      end
    end
    renders = Array.new(20) do |i|
      fill(nc, ("a".ord + i).chr)
      t0 = now
      nc.render
      [t0, now]
    end
    feeding = false
    feeder.join
    w.close
    fd.close
    plane.close
    nc.close
    overlaps = Hash.new(0)
    spans.each do |thread, t0, t1|
      calls.each { |th, name, t| overlaps[name] += 1 if !th.equal?(thread) && t > t0 && t < t1 }
    end
    block = calls.reject { |th, _, _| th.equal?(Thread.main) }
    first, last = renders.first[0], renders.last[1]
    report "probe", {renders: renders.size, nogvl: spans.count { |th, _, _| th.equal?(Thread.main) },
                     overlaps: overlaps, block_calls: block.size,
                     block_calls_during_renders: block.count { |_, _, t| t > first && t < last },
                     render_ms: renders.map { |t0, t1| ms(t1 - t0) }}
  RUBY

  it "the block of an FdPlane makes no C calls while the render writes without the GVL" do
    results, = run_gvl(fdplane_script)
    probe = results.fetch("probe")
    expect(probe["overlaps"]).to eq({}), probe.to_s
    # on Ruby 3.1 some renders hold the GVL when the block is inside the wrapper (study ICH-602, fact 14)
    expect(probe["nogvl"]).to be >= 1, probe.to_s
    expect(probe["block_calls_during_renders"]).to be >= 1, probe.to_s
  end

  # Criterion 3: a Thread#raise during the render arrives at the exit of the
  # call, after the return value of the C function (which the probe sees), and
  # the frame reaches the terminal whole; a trap handler that calls the wrapper
  # runs during the render of the main thread, and while the main thread waits
  # at the gate for the render of another thread. Each frame to check has its
  # own character (k, m, p, v, w), which no other frame uses.
  def interrupt_script = <<~RUBY
    class Stop < StandardError; end
    watch_nogvl!
    nc = open_context

    raises = %w[k m p].zip(%w[a b c]).map do |ch, after|
      fill(nc, ch)
      q = Queue.new
      raiser = Thread.new do
        q.pop
        sleep 0.02
        t = now
        Thread.main.raise(Stop)
        t
      end
      q << true
      t0 = now
      returned = false
      t_rescue = nil
      begin
        nc.render
        returned = true
        sleep WAIT_S # the Stop arrives here
      rescue Stop
        t_rescue = now
      end
      t_raise = raiser.value
      span = nogvl_span(Thread.main, t0)
      fill(nc, after)
      nc.render # the next render succeeds
      {ch: ch, raise: ms(t_raise - t0), rescue: ms(t_rescue && (t_rescue - t0)), returned: returned,
       c_end: span && ms(span[2] - t0), rc: span&.last}
    end
    report "raise", raises

    trapped = []
    Signal.trap("USR1") do
      t = now
      trapped << [nc.stdplane.cursor_y, t]
    end
    wait_trap = ->(from) { sleep 0.01 until !trapped.empty? || now > from + WAIT_S }

    # the signal reaches the main thread during its render
    fill(nc, "v")
    q = Queue.new
    signaler = Thread.new do
      q.pop
      sleep 0.02
      Process.kill(:USR1, Process.pid)
    end
    q << true
    t0 = now
    nc.render
    t1 = now
    signaler.join
    wait_trap.call(now)
    span = nogvl_span(Thread.main, t0)
    report "own_render", {render: ms(t1 - t0), nogvl: !span.nil?, trap_y: trapped.first&.first,
                          trap_at: trapped.first && ms(trapped.first.last - t0)}

    # another thread renders; the main thread waits at the gate, and so does the handler
    fill(nc, "d")
    nc.render # pty buffer full: the next render waits for the reader
    fill(nc, "w")
    trapped.clear
    renderer = Thread.new do
      t = now
      nc.render
      now - t
    end
    signaler = Thread.new do
      sleep 0.03
      Process.kill(:USR1, Process.pid)
    end
    sleep 0.02
    t = now
    y = nc.stdplane.cursor_y
    main_wait = now - t
    render_s = renderer.value
    signaler.join
    wait_trap.call(now)
    report "other_render", {render: ms(render_s), nogvl: !nogvl_span(renderer, 0).nil?, main_y: y,
                            main_wait: ms(main_wait), trap_y: trapped.first&.first}
    nc.close
  RUBY

  it "a Thread#raise and a trap handler that calls the wrapper during the render do not block any thread " \
     "and do not cut the frame" do
    results, log = run_gvl(interrupt_script)
    raises = results.fetch("raise")
    info = results.to_s
    interrupted = raises.reject { |r| r["returned"] }
    expect(interrupted).not_to be_empty, info
    interrupted.each do |r|
      # the C call without the GVL returned 0 while the Stop was already in flight, and the Stop arrived afterwards
      expect([r["rc"], r["raise"] < r["c_end"], r["rescue"] >= r["c_end"]]).to eq([0, true, true]), info
    end
    own = results.fetch("own_render")
    expect([own["nogvl"], own["trap_y"].is_a?(Integer)]).to eq([true, true]), info
    other = results.fetch("other_render")
    expect([other["nogvl"], other["main_y"].is_a?(Integer), other["trap_y"].is_a?(Integer)]).to eq([true, true, true]), info
    %w[k m p v w].each { |ch| expect(cells(log, ch)).to eq(60 * 200), "frame #{ch}: #{cells(log, ch)} cells\n#{info}" }
  end

  # ICH-611: an asynchronous exception during the render without the GVL of a
  # newline arrives as soon as the C call returns, right after the EGC that
  # wraps: the text stays written up to there and the next write succeeds
  # (choice of the maintainer, 2026-11-30, in the YARD of Plane#putstr). Inside
  # Thread.handle_interrupt(Object => :never) the text is written completely and
  # the exception arrives afterwards. The thread that raises waits with sleep,
  # not with a Queue: a thread woken by Queue#push is in the "run" state, and
  # the line would hold the GVL (Plane.computing_elsewhere?).
  def line_interrupt_script = <<~RUBY
    class Stop < StandardError; end
    watch_nogvl!
    nc = open_context(scrolling: true)
    std = nc.stdplane
    rows, = std.dims
    go = nil
    reps = %w[k m p].flat_map do |ch|
      [false, true].map do |masked|
        fill(nc, ch)
        go = nil
        raiser = Thread.new do
          sleep 0.0002 until go
          sleep 0.0002 until now > go + 0.02
          Thread.main.raise(Stop)
        end
        sleep 0.01 # the thread has already had its first turn: it sleeps
        NOGVL.clear
        returned = false
        rescued = false
        begin
          go = now
          if masked
            Thread.handle_interrupt(Object => :never) { std.putstr("riga interrotta\\n") }
          else
            std.putstr("riga interrotta\\n")
          end
          returned = true
          sleep WAIT_S # the Stop arrives here
        rescue Stop
          rescued = true
        end
        raiser.join
        y, x = std.cursor
        rep = {masked: masked, returned: returned, rescued: rescued, cursor: [y - rows, x], nogvl: NOGVL.map(&:last),
               above: std.contents(y: rows - 2, x: 0, rows: 1, cols: 16),
               last: std.contents(y: rows - 1, x: 0, rows: 1, cols: 16)}
        std.putstr("dopo\\n") # the next write succeeds
        rep
      end
    end
    nc.close
    report "reps", reps
  RUBY

  it "a Thread#raise during the render of a newline arrives right after the EGC that wraps; " \
     "inside Thread.handle_interrupt(Object => :never) the text is written completely" do
    reps = run_gvl(line_interrupt_script).first.fetch("reps")
    info = reps.to_s
    free, masked = reps.partition { |r| !r["masked"] }
    cut = free.reject { |r| r["returned"] }
    expect(cut).not_to be_empty, info
    cut.each { |r| expect([r["rescued"], r["nogvl"], r["cursor"], r["last"]]).to eq([true, [1], [-1, 1], "r"]), info }
    # with the mask the Stop arrives at the first check of Ruby after the block (here the sleep)
    masked.each { |r| expect([r["rescued"], r["cursor"], r["above"]]).to eq([true, [-1, 0], "riga interrotta"]), info }
  end

  # Review of PR #51, finding 1: at the end of a call without the GVL hand_off
  # removes the operation of the thread to let in the threads that wait at the
  # entry, and the last one to exit ran the deferred close while the write was
  # still using the pointer of the plane (segfault). The main thread writes a
  # line that scrolls; W enters the wrapper during the render without the GVL
  # and waits at the entry; C closes the context, and the close is deferred.
  # Expected: the child exits with 0, and the write finishes or raises
  # ClosedError.
  def close_during_line_script = <<~RUBY
    nc = open_context(scrolling: true)
    std = nc.stdplane
    rows, cols = std.dims
    fill(nc, "k")
    std.putstr("a", y: rows - 1, x: cols - 1) # the cursor stays at x == cols: the first EGC wraps
    w = Thread.new do
      sleep 0.03
      begin
        std.dims
        "ok"
      rescue Notcurses::ClosedError
        "closed"
      end
    end
    c = Thread.new do
      sleep 0.06
      nc.close
      "closed"
    end
    sleep 0.01
    a = begin
      case ENV.fetch("NC_OP")
      when "putstr" then std.putstr("\\nabcdefgh\\nijkl")
      when "putc" then std.putc(Notcurses::Cell.new(egc: "z"))
      when "hline" then std.hline("-", 4, y: rows - 1, x: cols - 2)
      when "puttext" then std.puttext("uno due\\ntre quattro\\ncinque", y: rows - 1)
      end
      "written"
    rescue Notcurses::ClosedError
      "closed"
    end
    report "close", {a: a, w: w.value, c: c.value}
  RUBY

  %w[putstr putc hline puttext].each do |op|
    it "Plane##{op}: a close from another thread during a line that scrolls, with a thread stopped " \
       "at the entry, happens after the write" do
      close = run_gvl(close_during_line_script, env: {"NC_OP" => op}).first.fetch("close")
      expect(close["a"]).to eq("written").or(eq("closed")), close.to_s
      expect(close["c"]).to eq("closed"), close.to_s
    end
  end

  # Review of PR #50, finding 1: a user resize callback that waits for another
  # thread that uses the wrapper. With the gate closed during the callback the
  # other thread would wait at the entry forever; on master, and with
  # release_gvl: false, it enters. ncpile_render runs outside the gate, and
  # refresh and scrollup, which call the callbacks inside the C call, hold the
  # GVL if the context has a user resize callback (veto). The join has a
  # deadline: before the fix the example fails within WAIT_S seconds.
  def resize_wait_script = <<~RUBY
    watch_nogvl!
    op = ENV.fetch("NC_OP")
    nc = open_context(scrolling: !%w[render render_pile refresh].include?(op))
    rows, cols = nc.stdplane.dims
    joined = []
    if ENV["NC_SYMBOL"]
      nc.stdplane.create_child(rows: 5, cols: 10, resize: :placewithin)
    else
      cb = lambda do |plane|
        joined << !Thread.new { plane.dims }.join(WAIT_S).nil?
        0
      end
      nc.stdplane.create_child(rows: 5, cols: 10, resize: cb)
    end
    $stdin.winsize = [70, 220]
    t0 = now
    case op
    when "render" then nc.render
    when "render_pile" then nc.stdplane.render_pile
    when "refresh" then nc.refresh
    when "scrollup" then nc.stdplane.scrollup
    # ICH-611: the cursor is at x == cols in the last row, the first EGC wraps
    when "putstr" then nc.stdplane.putstr("zz")
    when "putegc" then nc.stdplane.putegc("z")
    when "putc" then nc.stdplane.putc(Notcurses::Cell.new(egc: "z"))
    when "hline" then nc.stdplane.hline("z", 4, y: rows - 1, x: cols - 2)
    end
    report "resize", {joined: joined, ms: ms(now - t0), nogvl: !nogvl_span(Thread.main, t0).nil?}
    nc.close
  RUBY

  {"render" => true, "render_pile" => true, "refresh" => false, "scrollup" => false,
   "putstr" => false, "putegc" => false, "putc" => false, "hline" => false}.each do |op, nogvl|
    it "#{op}: a resize callback that waits for another thread that uses the wrapper does not hang " \
       "(#{nogvl ? "the frame is still written without the GVL" : "the call holds the GVL"})" do
      resize = run_gvl(resize_wait_script, env: {"NC_OP" => op}).first.fetch("resize")
      expect([resize["joined"], resize["nogvl"]]).to eq([[true], nogvl]), resize.to_s
    end
  end

  it "refresh without a user resize callback (:placewithin) still writes without the GVL" do
    resize = run_gvl(resize_wait_script, env: {"NC_OP" => "refresh", "NC_SYMBOL" => "1"}).first.fetch("resize")
    expect(resize["nogvl"]).to be(true), resize.to_s
  end

  # Variant of the review: the other thread holds a Mutex and then uses the wrapper, the callback takes the same Mutex.
  # The watchdog exits with 9 if refresh does not return.
  def resize_mutex_script = <<~RUBY
    nc = open_context
    m = Mutex.new
    inside = Queue.new
    go = Queue.new
    other = Thread.new { m.synchronize { inside << true; go.pop; nc.stdplane.dims } }
    inside.pop
    Thread.new { sleep WAIT_S; puts "watchdog: refresh is stuck"; exit!(9) }
    cb = lambda do |_plane|
      go << true
      m.synchronize { :layout }
      0
    end
    nc.stdplane.create_child(rows: 5, cols: 10, resize: cb)
    $stdin.winsize = [70, 220]
    nc.refresh
    other.join
    nc.close
    report "mutex", {ok: true}
  RUBY

  it "refresh: a resize callback that takes a Mutex held by a thread stopped at the entry does not hang" do
    expect(run_gvl(resize_mutex_script).first.fetch("mutex")).to eq({"ok" => true})
  end

  # With the SIGWINCH handler of notcurses (no_winch_sighandler: false)
  # ncpile_rasterize calls notcurses_refresh after a SIGWINCH
  # (render.c:1538-1541, in.c:31-39), and so also the resize callbacks. The
  # callback changes the size again at the first call (in ncpile_render), so the
  # second one arrives inside the rasterize: there it waits for the other
  # thread.
  def raster_resize_script = <<~RUBY
    watch_nogvl!
    nc = open_context(no_winch_sighandler: false)
    joined = []
    calls = 0
    cb = lambda do |plane|
      calls += 1
      if calls == 1
        $stdin.winsize = [65, 210]
      else
        joined << !Thread.new { plane.dims }.join(WAIT_S).nil?
      end
      0
    end
    nc.stdplane.create_child(rows: 5, cols: 10, resize: cb)
    $stdin.winsize = [70, 220]
    Process.kill(:WINCH, Process.pid)
    sleep 0.05
    t0 = now
    nc.render
    report "raster", {calls: calls, joined: joined, nogvl: !nogvl_span(Thread.main, t0).nil?}
    nc.close
  RUBY

  it "with the SIGWINCH handler of notcurses the rasterize that calls a resize callback holds the GVL" do
    raster = run_gvl(raster_resize_script).first.fetch("raster")
    expect([raster["calls"], raster["joined"], raster["nogvl"]]).to eq([2, [true], false]), raster.to_s
  end

  # Comment of the issue: a fork while another thread is in the call without the
  # GVL. The fork child does not have that thread: without the reset of the gate
  # (Guard.reset_gate_after_fork) each wrapper operation waits for it forever.
  # GateAtFork, prepended before notcurses and therefore below its Process._fork
  # hook, reads the gate in the child before the reset: it proves that the fork
  # happened with the gate held by the render thread.
  def gate_at_fork = <<~RUBY
    module GateAtFork
      def _fork
        pid = super
        $gate_at_fork = Notcurses::Guard.instance_variable_get(:@exclusive) if pid.zero?
        pid
      end
    end
    Process.singleton_class.prepend(GateAtFork)
  RUBY

  def fork_body = <<~RUBY
    nc = open_context
    stop = false
    renderer = Thread.new do
      i = 0
      until stop
        fill(nc, ("a".ord + (i % 26)).chr)
        i += 1
        nc.render
      end
    end
    deadline = now + WAIT_S
    sleep 0.0002 until Notcurses::Guard.instance_variable_get(:@exclusive).equal?(renderer) || now > deadline
    pid = fork do
      y = nc.stdplane.cursor_y
      exit!(($gate_at_fork.equal?(renderer) && y.is_a?(Integer)) ? 0 : 3)
    end
    t0 = now
    status = nil
    sleep 0.01 until (status = Process.wait2(pid, Process::WNOHANG)&.last) || now - t0 > 3
    unless status
      Process.kill(:KILL, pid)
      Process.wait(pid)
    end
    stop = true
    renderer.join
    nc.close
    report "fork", {exit: status&.exitstatus, seconds: (now - t0).round(2)}
  RUBY

  it "a fork while another thread writes the frame without the GVL leaves the wrapper usable in the child" do
    fork = run_gvl(fork_body, head: gate_at_fork).first.fetch("fork")
    # exit nil: the fork child was stuck for 3 s; 3: the fork happened without the gate of the render
    expect(fork["exit"]).to eq(0), fork.to_s
  end

  # ICH-612: Direct#putstr and #print_aligned above 1024 bytes write the text
  # from Ruby (ncdirect_flush, then IO#write on the fd of the FILE*) inside the
  # exclusive gate, without the GVL. A _nogvl twin of ncdirect_putstr would lose
  # text: Ruby wakes the thread with a signal, and fputs does not repeat the
  # write after EINTR (termdesc.h:258-266). PUTSTR keeps the bytes of text
  # passed to ncdirect_putstr: the write without the GVL passes only "" (the
  # colors) to the C function, the one with the GVL passes the whole text. A
  # repetition can hold the GVL even with release_gvl: true, if at that instant
  # another thread is in the "run" state (Plane.computing_elsewhere?, ICH-624):
  # the examples look at the medians, or at the repetitions with PUTSTR == [0].
  def direct_prelude = <<~'RUBY'
    PUTSTR = []
    Notcurses::FFI.singleton_class.prepend(Module.new do
      module_eval("def ncdirect_putstr(ptr, channels, text) = (PUTSTR << text.bytesize; super)\n")
    end)

    def open_direct(**opts) = Notcurses::Direct.new(output: ENV.fetch("NC_TTY"), termtype: "xterm-256color", **opts)

    # 65536 bytes: lines of 199 ch and a newline.
    def direct_text(ch) = (((ch * 199) + "\n") * 328).byteslice(0, 65_536)
  RUBY

  # The letters of direct_text.
  def direct_letters = ((("a" * 199) + "\n") * 328).byteslice(0, 65_536).count("a")

  # Without NC_HOLD the script does not pass the keyword, so it runs also with
  # the lib of master.
  def direct_script = <<~RUBY
    opts = {}
    opts[:release_gvl] = false if ENV["NC_HOLD"]
    d = open_direct(**opts)
    ticker = Ticker.new
    reps = Array.new(6) do |i|
      text = direct_text(("a".ord + i).chr)
      PUTSTR.clear
      ticker.start
      t0 = now
      (ENV.fetch("NC_OP") == "putstr") ? d.putstr(text) : d.print_aligned(text, y: 0)
      t1 = now
      ticker.wait_after(t1)
      {ms: ms(t1 - t0), pause: ms(ticker.max), putstr: PUTSTR.dup}
    end
    d.flush.close
    report "reps", reps
  RUBY

  # @return [Array(Float, Float, Array<Hash>)] medians of the duration and of
  #   the pause of the ticker in ms, and the repetitions
  def direct_medians(op, env = {})
    reps = run_gvl(direct_prelude + direct_script, env: env.merge("NC_OP" => op)).first.fetch("reps")
    [median(reps.map { |r| r["ms"] }), median(reps.map { |r| r["pause"] }), reps]
  end

  # Criteria 1 and 3 of ICH-612: 64 KB at 100 KB/s wait for the terminal about
  # half a second.
  %w[putstr print_aligned].each do |op|
    it "Direct##{op} of 64 KB lets another Ruby thread run while the slow terminal reads the text, " \
       "and with release_gvl: false keeps it stopped" do
      duration, pause, reps = direct_medians(op)
      expect(duration).to be >= 200, reps.to_s
      expect(pause).to be < 10, reps.to_s
      expect(median(reps.map { |r| r["putstr"].sum })).to eq(0), reps.to_s
      duration, pause, reps = direct_medians(op, "NC_HOLD" => "1")
      expect(duration).to be >= 200, reps.to_s
      expect(pause).to be >= duration * 0.75, reps.to_s
      expect(reps.map { |r| r["putstr"] }).to all(eq([65_536])), reps.to_s
    end
  end

  # Criterion 2 of ICH-612. NC_MODE raise: a Thread#raise 20 ms after the start
  # of the write; trap: a USR1 handler and a signal every 20 ms. The thread that
  # disturbs waits with sleep, not with a Queue (like line_interrupt_script).
  def direct_interrupt_script = <<~RUBY
    class Stop < StandardError; end
    mode = ENV.fetch("NC_MODE")
    d = open_direct
    seen = 0
    trap("USR1") { seen += 1 } if mode == "trap"
    reps = %w[k m p q].map do |ch|
      text = direct_text(ch)
      go = nil
      stop = false
      helper = Thread.new do
        sleep 0.0002 until go
        if mode == "raise"
          sleep 0.0002 until now > go + 0.02
          Thread.main.raise(Stop)
        else
          until stop
            sleep 0.02
            Process.kill("USR1", Process.pid)
          end
        end
      end
      sleep 0.01 # the thread has already had its first turn: it sleeps
      PUTSTR.clear
      error = nil
      rescued = false
      returned = false
      during = nil
      before = seen
      begin
        go = now
        d.putstr(text)
        returned = true
        during = seen - before # the signals handled before the return of the write
        sleep WAIT_S if mode == "raise" # the Stop of a write with the GVL arrives here
      rescue Stop
        rescued = true
      rescue Notcurses::DirectError => e
        error = e.message
      end
      stop = true
      helper.join
      {ch: ch, putstr: PUTSTR.first, rescued: rescued, returned: returned, error: error, signals: during}
    end
    d.flush.close
    report "reps", reps
  RUBY

  # The assertions about the disturbance hold for each repetition without the
  # GVL, not for the whole set: the Stop leaves the putstr (returned false),
  # that is, it was sent while the write was in progress and arrived at the end
  # of the text, and not in the sleep that follows; the signals counted are the
  # ones handled inside that write (targeted review of PR #54, finding 6).
  {"raise" => "a Thread#raise", "trap" => "a trap handler with a signal every 20 ms"}.each do |mode, what|
    it "#{what} during a Direct#putstr of 64 KB without the GVL does not lose text" do
      results, log = run_gvl(direct_prelude + direct_interrupt_script, env: {"NC_MODE" => mode})
      reps = results.fetch("reps")
      info = reps.to_s
      free = reps.select { |r| r["putstr"] == 0 }
      expect(free).not_to be_empty, info
      expect(reps.map { |r| r["error"] }).to all(be_nil), info
      reps.each { |r| expect(cells(log, r["ch"])).to eq(direct_letters), info }
      if mode == "raise"
        expect(reps.map { |r| r["rescued"] }).to all(be(true)), info
        expect(free.map { |r| r["returned"] }).to all(be(false)), info
      else
        expect(free.map { |r| r["signals"] }).to all(be >= 5), info
      end
    end
  end

  # Choice of the maintainer, 2026-12-01: a Ctrl-C interrupts the long write on
  # every version of Ruby (SignalException => :immediate around the IO#write
  # alone); with only the :never of the gate, since Ruby 3.4 the Interrupt would
  # arrive when the write has finished, and never with a stopped terminal. The
  # text stays cut and the FILE* clean: the next write succeeds. NC_MODE signal:
  # a real SIGINT. raise: a Thread#raise(Interrupt), which since Ruby 3.4 is the
  # same queued exception as a SIGINT and interrupts in the same way (review of
  # PR #54, finding 1: limit approved by the maintainer). worker: the write is
  # in another thread; Ruby delivers the Interrupt to the main thread, and the
  # write reaches the end (finding 3).
  def direct_sigint_script = <<~RUBY
    mode = ENV.fetch("NC_MODE")
    d = open_direct
    reps = %w[k m p q].map do |ch|
      text = direct_text(ch)
      go = nil
      killer = Thread.new do
        sleep 0.0002 until go
        sleep 0.0002 until now > go + 0.1
        (mode == "raise") ? Thread.main.raise(Interrupt) : Process.kill("INT", Process.pid)
      end
      sleep 0.01
      PUTSTR.clear
      interrupted = nil
      written = nil
      worker = nil
      begin
        go = now
        if mode == "worker"
          worker = Thread.new do
            d.putstr(text)
            written = now
          end
          worker.join
        else
          d.putstr(text)
        end
        sleep WAIT_S # the Interrupt of a write with the GVL arrives here
      rescue Interrupt
        interrupted = now
      end
      killer.join
      worker&.join
      released = PUTSTR.first
      after = begin
        d.putstr("DOPO" + ch.upcase).flush
        "ok"
      rescue => e
        e.class.name
      end
      sleep 0.7 # the terminal reads the text that has arrived, before the next repetition
      {ch: ch, putstr: released, interrupt: ms(interrupted && (interrupted - go)), written: ms(written && (written - go)),
       after: after}
    end
    d.close
    report "reps", reps
  RUBY

  # @return [Array(Array<Hash>, Array<Hash>, String)] the repetitions, the ones
  #   without the GVL and the bytes read by the terminal
  def direct_sigint_reps(mode)
    results, log = run_gvl(direct_prelude + direct_sigint_script, env: {"NC_MODE" => mode})
    reps = results.fetch("reps")
    free = reps.select { |r| r["putstr"] == 0 }
    expect(free).not_to be_empty, reps.to_s
    reps.each do |r|
      expect(r["after"]).to eq("ok"), reps.to_s
      expect(log).to include("DOPO#{r["ch"].upcase}"), reps.to_s
    end
    [reps, free, log]
  end

  {"signal" => "a Ctrl-C", "raise" => "a Thread#raise(Interrupt), like a Ctrl-C,"}.each do |mode, what|
    it "#{what} during a Direct#putstr of 64 KB without the GVL interrupts it at once, and the next write succeeds" do
      reps, free, log = direct_sigint_reps(mode)
      free.each do |r|
        expect(r["interrupt"]).to be < 300, reps.to_s # at 100 ms; the whole write takes about 500 ms
        expect(cells(log, r["ch"])).to be < direct_letters, reps.to_s
      end
    end
  end

  it "a Ctrl-C does not interrupt a Direct#putstr of 64 KB without the GVL of a thread that is not the main one: " \
     "the Interrupt reaches the main thread and the write finishes" do
    reps, free, log = direct_sigint_reps("worker")
    free.each do |r|
      expect(r["interrupt"]).to be < 300, reps.to_s
      expect(r["written"]).to be > r["interrupt"], reps.to_s
      expect(cells(log, r["ch"])).to eq(direct_letters), reps.to_s
    end
  end

  # The order of the bytes: the short text stays in the stdio buffer, and the
  # long write flushes it before it writes to the fd; the colors of the long
  # write arrive before its text. NC_FILE: the output is a regular file, where a
  # separate open would write at an offset of its own. Right after new the
  # internal init thread is still in the "run" state, and a long write would
  # hold the GVL (ICH-624): the script waits for it to finish.
  def direct_order_script = <<~RUBY
    d = Notcurses::Direct.new(output: ENV["NC_FILE"] || ENV.fetch("NC_TTY"), termtype: "xterm-256color")
    sleep 0.001 while Notcurses::Plane.computing_elsewhere?
    d.putstr("PRIMA")
    d.putstr("L" * 4000, channels: Notcurses::Channels.new.with_fg_rgb(255, 128, 0))
    d.putstr("DOPO")
    d.putstr("è" * 1000)
    d.putstr("FINE")
    report "putstr", PUTSTR
    d.flush.close
  RUBY

  def expect_direct_order(results, bytes)
    expect(results.fetch("putstr")).to eq([5, 0, 4, 0, 4])
    text = bytes.dup.force_encoding(Encoding::UTF_8)
    expect(text).to match(/PRIMA[^L]*\e\[38[;:]2[;:][^L]*L{4000}[^L]*DOPO[^è]*è{1000}[^è]*FINE/m), text[0, 300].inspect
  end

  it "a long Direct#putstr without the GVL keeps the order with the short text and with the colors, on a terminal" do
    results, log = run_gvl(direct_prelude + direct_order_script)
    expect_direct_order(results, log)
  end

  it "a long Direct#putstr without the GVL keeps the order also with output: on a regular file" do
    Dir.mktmpdir do |dir|
      file = File.join(dir, "out")
      results, = run_gvl(direct_prelude + direct_order_script, env: {"NC_FILE" => file})
      expect_direct_order(results, File.binread(file))
    end
  end

  it "a long Direct#putstr without the GVL writes the UTF-8 bytes also with Encoding.default_internal set" do
    head = "Encoding.default_external = Encoding::US_ASCII\nEncoding.default_internal = Encoding::UTF_8\n"
    results, log = run_gvl(direct_prelude + direct_order_script, head:)
    expect_direct_order(results, log)
  end

  # A close during the write without the GVL is deferred to the end of the write
  # (Guard): from another thread it waits at the entry of the gate, from a trap
  # handler it runs inside the write. The code that closes sleeps with a single
  # sleep, so at the start of the write it is not in the "run" state and the
  # write releases the GVL (putstr 0); during says that the close arrived with
  # the gate of the main thread closed, that is, inside the write (review of PR
  # #54, finding 4).
  def direct_close_script = <<~RUBY
    mode = ENV.fetch("NC_MODE")
    d = open_direct
    text = direct_text("k")
    during = nil
    close = lambda do
      during = Notcurses::Guard.instance_variable_get(:@exclusive).equal?(Thread.main)
      d.close
    end
    trap("USR1") { close.call } if mode == "trap"
    closer = Thread.new do
      sleep 0.1
      (mode == "trap") ? Process.kill("USR1", Process.pid) : close.call
    end
    sleep 0.01 # the thread has already had its first turn: it sleeps
    d.putstr(text)
    closer.join
    after = begin
      d.putstr("x")
      "open"
    rescue Notcurses::ClosedError
      "closed"
    end
    # closed? and ClosedError look at the close request; the native stop frees the registry, and only then a new context
    # opens
    reopened = begin
      open_direct.close
      true
    rescue Notcurses::InitError
      false
    end
    report "close", {putstr: PUTSTR.first, during: during, closed: d.closed?, after: after, reopened: reopened}
  RUBY

  {"thread" => "from another thread", "trap" => "from a trap handler"}.each do |mode, what|
    it "Direct#close #{what} during a putstr of 64 KB without the GVL waits for the end of the write" do
      results, log = run_gvl(direct_prelude + direct_close_script, env: {"NC_MODE" => mode})
      close = results.fetch("close")
      expect(close).to eq("putstr" => 0, "during" => true, "closed" => true, "after" => "closed", "reopened" => true)
      expect(cells(log, "k")).to eq(direct_letters), close.to_s
    end
  end

  # The other outputs. NC_MODE devtty: the fallback of ICH-610, with stdin and
  # stdout opened from /dev/tty, which the wrapper does not reopen: the output
  # is the libc stdout (FILE* NULL) and the long write goes to fd 1. pointer: a
  # FILE* of the caller. The child reports on stderr: with devtty its stdout is
  # the pty.
  def direct_output_script = <<~RUBY
    if ENV.fetch("NC_MODE") == "devtty"
      Process.setsid
      File.open(ENV.fetch("NC_TTY"), File::RDWR) { |tty| tty.ioctl(0x540E, 0) } # TIOCSCTTY (Linux)
      tty = File.open("/dev/tty", File::RDWR)
      STDIN.reopen(tty)
      STDOUT.reopen(tty)
      tty.close
      d = Notcurses::Direct.new(termtype: "xterm-256color")
    else
      fp = Notcurses::FFI.fopen(ENV.fetch("NC_TTY"), "w")
      d = Notcurses::Direct.new(output: fp, termtype: "xterm-256color")
    end
    sleep 0.001 while Notcurses::Plane.computing_elsewhere? # the internal init thread
    PUTSTR.clear
    d.putstr(direct_text("k"))
    STDERR.puts "result putstr " + JSON.generate(PUTSTR)
    d.flush.close
    Notcurses::FFI.fclose(fp) if fp
  RUBY

  {"devtty" => "to the libc stdout (fd 1), without the reopened terminal",
   "pointer" => "to a FILE* of the caller"}.each do |mode, what|
    it "a Direct#putstr of 64 KB without the GVL writes all the text #{what}" do
      skip "/dev/tty and TIOCSCTTY: Linux only" unless RUBY_PLATFORM.include?("linux")

      results, log = run_gvl(direct_prelude + direct_output_script, env: {"NC_MODE" => mode})
      expect(results.fetch("putstr")).to eq([0])
      expect(cells(log, "k")).to eq(direct_letters)
    end
  end

  # Review of PR #54, finding 2: the flush that precedes the long write runs in
  # the C code with the GVL and does not retry after EINTR (termdesc.h:285-296).
  # With the tty output suspended (TCOOFF) and some short text in the stdio
  # buffer, a signal with a trap handler made it fail: DirectError, and neither
  # the short text nor the long one arrived. Now the write waits in Ruby for the
  # terminal to accept data, before the flush. The signals come from another
  # process, which then turns the output on again (TCOON): it starts when the
  # child writes a byte to it, with the output already stopped, and the write
  # cannot return before the TCOON. signals counts the signals handled before
  # its return: all three arrived with the output stopped (targeted review,
  # finding 6).
  def direct_flush_script = <<~'RUBY'
    path = ENV.fetch("NC_TTY")
    d = open_direct
    seen = 0
    trap("USR1") { seen += 1 }
    stopped, stop = IO.pipe
    code = "STDIN.read(1); sleep 0.1; 3.times { Process.kill('USR1', #{Process.pid}); sleep 0.05 }; " \
           "File.open(ARGV[0], 'r+') { |tty| tty.ioctl(0x540A, 1) }" # TCXONC, TCOON (Linux)
    helper = spawn(RbConfig.ruby, "-e", code, path, in: stopped)
    stopped.close
    sleep 0.1 # the internal init thread has finished
    PUTSTR.clear
    d.putstr("BEFORE")
    File.open(path, "r+") { |tty| tty.ioctl(0x540A, 0) } # TCXONC, TCOOFF
    stop.write("x")
    result = begin
      d.putstr(direct_text("k"))
      "ok"
    rescue Notcurses::DirectError => e
      e.message
    end
    signals = seen
    Process.wait(helper)
    report "flush", {result: result, putstr: PUTSTR, signals: signals}
    d.flush.close
  RUBY

  it "a trap handler with the terminal stopped does not make the flush that precedes a long Direct#putstr fail" do
    skip "TCXONC: Linux only" unless RUBY_PLATFORM.include?("linux")

    results, log = run_gvl(direct_prelude + direct_flush_script)
    flush = results.fetch("flush")
    expect(flush).to eq("result" => "ok", "putstr" => [6, 0], "signals" => 3)
    expect(log).to match(/BEFORE[^k]*k{10,}/m)
    expect(cells(log, "k")).to eq(direct_letters)
  end

  # Targeted review of PR #54, finding 1: the wait before the flush applies only
  # to a terminal. On a pipe with the last slot half full Linux does not report
  # POLLOUT (ready false), but the write fits: waiting there stopped forever a
  # write that succeeded before. The stdout of the child is a pipe of its own of
  # 8192 bytes with 6144 bytes inside, and the output of Direct is the libc
  # stdout (fd 1). A thread sends a SIGINT after 2 s, to leave the wait if there
  # is one. The child reports on stderr.
  def direct_pipe_script = <<~RUBY
    reader, writer = IO.pipe
    writer.fcntl(1031, 8192) # F_SETPIPE_SZ (Linux)
    STDOUT.reopen(writer)
    d = Notcurses::Direct.new(termtype: "xterm-256color")
    Thread.new do
      sleep 2
      Process.kill("INT", Process.pid)
    end
    sleep 0.05 # the internal init thread has finished, the SIGINT one sleeps
    d.flush
    reader.read_nonblock(65_536, exception: false) # what the init has written
    writer.syswrite("p" * 6144)
    ready = !writer.wait_writable(0).nil?
    PUTSTR.clear
    result = begin
      d.putstr("L" * 1025)
      "ok"
    rescue Interrupt
      "interrupted"
    end
    text = reader.read_nonblock(65_536, exception: false).to_s.count("L")
    STDERR.puts "result pipe " + JSON.generate({result: result, ready: ready, putstr: PUTSTR, text: text})
    d.close
  RUBY

  it "a long Direct#putstr on a pipe that does not report POLLOUT but accepts the text does not hang" do
    skip "F_SETPIPE_SZ: Linux only" unless RUBY_PLATFORM.include?("linux")

    pipe = run_gvl(direct_prelude + direct_pipe_script).first.fetch("pipe")
    expect(pipe).to eq("result" => "ok", "ready" => false, "putstr" => [0], "text" => 1025)
  end
end
