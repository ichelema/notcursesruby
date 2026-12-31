# frozen_string_literal: true

require "fcntl"
require "io/console"
require "pty"
require "rbconfig"
require "tmpdir"
require_relative "../support/nc_helpers"
require_relative "../support/slow_terminal"

# The functions that wait for the terminal (init, cursor position, readline)
# release the GVL: in Phase 1 they are attached with blocking: true. Here the
# terminal is a pty with a Ruby thread that answers the queries: with the GVL
# held during the wait the thread could not answer, and the process would hang
# as early as the init. It runs in a child process, because the stdin of the
# process becomes the pty. The functions that open or decode a file with ffmpeg
# also release the GVL: one example reads from a FIFO filled by a thread of the
# same child process.
RSpec.describe "Waits for the terminal without the GVL (integration, pty)" do
  def lib_dir = File.expand_path("../../lib", __dir__)

  def run_child(script, timeout:, env: {}) = NcHelpers.run_child(script, timeout:, env:)

  # Fake terminal: it answers DA1 (\e[c) and the request for the cursor position
  # (\e[6n) in the order of the queries; another thread counts the steps.
  def child_script = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [24, 80]
    STDIN.reopen(slave)
    log = String.new(encoding: Encoding::BINARY)
    lock = Mutex.new
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        lock.synchronize { log << data }
        data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c") }
      end
    rescue IOError, Errno::EIO
    end
    ticks = 0
    Thread.new { loop { ticks += 1; sleep 0.005 } }
    opts = { output: slave.path, termtype: 'xterm-256color' }
    Notcurses::Context.open(**opts, suppress_banners: true) { |nc| puts "context #{nc.stdplane.dims.join('x')}" }
    Notcurses::Direct.open(**opts) do |d|
      puts "can_get_cursor #{d.can_get_cursor?}"
      puts "cursor_yx #{d.cursor_yx.join(',')}"
      d.move_cursor(y: 2) # with x: nil the C code asks the terminal for the column
      puts 'move_cursor ok'
      Thread.new do
        sleep 0.01 until lock.synchronize { log.include?('RL> ') }
        sleep 0.3
        master.write("ab\r")
      end
      before = ticks
      line = d.readline(prompt: 'RL> ')
      puts "readline #{line.inspect} ticks #{ticks - before}"
    end
    puts 'fine'
  RUBY

  it "init, cursor_yx, move_cursor and readline let the Ruby threads run while they wait for the terminal" do
    out, status, timed_out = run_child(child_script, timeout: 15)
    expect(timed_out).to be(false), "child process hung (GVL held during a wait?):\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out).to include("context 24x80", "can_get_cursor true", "cursor_yx 4,6", "move_cursor ok", "fine")
    expect(out[/readline "ab" ticks (\d+)/, 1].to_i).to be >= 10 # readline waits about 0.3 s
  end

  # Ctrl-C while the init waits for the terminal: Ruby delivers the Interrupt on
  # return from the blocking call, where the pointer of the context would be
  # lost (orphaned C context, busy registry, SIGSEGV at exit).
  def interrupt_script = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [24, 80]
    STDIN.reopen(slave)
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        data.scan(/\e\[6n|\e\[c/) do |q|
          sleep 0.6 if q == "\e[c" # late answer to DA1: the init waits in the C code
          master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c")
        end
      end
    rescue IOError, Errno::EIO
    end
    opts = { output: slave.path, termtype: 'xterm-256color' }
    [[Notcurses::Context, { suppress_banners: true }], [Notcurses::Direct, {}]].each do |klass, extra|
      Thread.new { sleep 0.2; Process.kill(:INT, Process.pid) }
      begin
        klass.new(**opts, **extra)
        puts "#{klass}: no Interrupt"
      rescue Interrupt
        puts "#{klass}: Interrupt, active_context=#{Notcurses.active_context.inspect}"
      end
      klass.open(**opts, **extra) { |c| puts "#{klass}: reopened #{c.class}" }
    end
    puts 'fine'
  RUBY

  it "a Ctrl-C during the wait of the init stops the context, frees the registry and exits cleanly" do
    out, status, timed_out = run_child(interrupt_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("Notcurses::Context: Interrupt, active_context=nil", "Notcurses::Context: reopened",
      "Notcurses::Direct: Interrupt, active_context=nil", "Notcurses::Direct: reopened", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-226: a second Ctrl-C while the rollback of the init waited for the terminal made the rollback exit halfway
  # (registry busy forever, orphaned C context), and a Thread#kill of the caller skipped the rescue. The fake terminal
  # answers DA1 only when the script says so: no assumption about the timing of the init.
  def init_abandon_script = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [24, 80]
    STDIN.reopen(slave)
    answer = Queue.new
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        data.scan(/\e\[6n|\e\[c/) do |q|
          answer.pop if q == "\e[c" # until then the init waits in the C code
          master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c")
        end
      end
    rescue IOError, Errno::EIO
    end
    opts = { output: slave.path, termtype: 'xterm-256color' }
    registry = lambda do
      500.times { Notcurses.active_context.nil? ? break : sleep(0.01) }
      Notcurses.active_context.inspect
    end
    [[Notcurses::Context, { suppress_banners: true }], [Notcurses::Direct, {}]].each do |klass, extra|
      # the first Ctrl-C takes new into the wait of the rollback, the second one makes it leave that wait
      Thread.new { 2.times { sleep 0.2; Process.kill(:INT, Process.pid) } }
      begin
        klass.new(**opts, **extra)
        puts "#{klass}: no Interrupt"
      rescue Interrupt
        again = begin
          klass.new(**opts, **extra)
        rescue Notcurses::InitError
          'InitError'
        end
        puts "#{klass}: second Interrupt, init in progress: new init #{again}"
      end
      answer << true # the terminal answers: the init thread stops the context and frees the registry
      puts "#{klass}: registry after the answer #{registry.call}"
      answer << true
      klass.open(**opts, **extra) { puts "#{klass}: reopened after the second Ctrl-C" }

      # Thread#kill skips the rescue clauses: the rollback starts from the ensure, and join returns once the context is
      # stopped
      t = Thread.new { klass.new(**opts, **extra) }
      sleep 0.2
      t.kill
      answer << true
      t.join
      puts "#{klass}: after kill and join active_context=#{Notcurses.active_context.inspect}"
      answer << true
      klass.open(**opts, **extra) { puts "#{klass}: reopened after kill" }
    end
    puts 'fine'
  RUBY

  it "a second Ctrl-C or a Thread#kill during the init does not leave the registry busy and does not write to stderr" do
    out, status, timed_out = run_child(init_abandon_script, timeout: 30)
    expect(timed_out).to be(false), out
    lines = %w[Context Direct].flat_map do |k|
      ["Notcurses::#{k}: second Interrupt, init in progress: new init InitError",
        "Notcurses::#{k}: registry after the answer nil", "Notcurses::#{k}: reopened after the second Ctrl-C",
        "Notcurses::#{k}: after kill and join active_context=nil", "Notcurses::#{k}: reopened after kill"]
    end
    expect(out.lines(chomp: true)).to eq(lines + ["fine"]) # stdout and stderr together: nothing else
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-576: with a terminal that never answers DA1 the init stays in the C code forever (pthread_cond_wait,
  # in.c:2924-2925), and neither SIGTERM nor Ctrl-C stopped the process: the caller waited for the init thread, and at
  # exit Ruby waited for the same thread. The pty belongs to the parent: after the death of the child the parent reads
  # its state (echo, flags of fd 0, which the child shares as stdin) and the sequences received.
  def mute_init_script = <<~RUBY
    require 'notcurses'
    $stdout.sync = true
    trap('TERM') { exit 3 } if ENV['NC_TRAP'] # a handler of the application: SystemExit instead of SignalException
    klass = Notcurses.const_get(ENV.fetch('NC_CLASS'))
    extra = klass == Notcurses::Context ? { suppress_banners: true } : {}
    klass.new(output: ENV.fetch('NC_TTY'), termtype: 'xterm-256color', **extra)
    puts 'init finished'
  RUBY

  def tty_state(slave) = [slave.echo?, slave.fcntl(Fcntl::F_GETFL)]

  # @return [Array] exit status, seconds since the first signal, state of the pty before and after, bytes written to the
  #   pty
  def run_mute_init(klass, signals, env: {})
    now = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
    master, slave = PTY.open
    slave.winsize = [24, 80]
    before = tty_state(slave)
    log = String.new(encoding: Encoding::BINARY)
    lock = Mutex.new
    reader = Thread.new do # the silent terminal: it reads everything and never answers
      loop do
        data = master.readpartial(65_536)
        lock.synchronize { log << data }
      end
    rescue IOError, Errno::EIO
      nil
    end
    out_r, out_w = IO.pipe
    pid = spawn({"NC_CLASS" => klass, "NC_TTY" => slave.path}.merge(env), RbConfig.ruby, "-I", lib_dir, "-e",
      mute_init_script, in: slave, out: out_w, err: out_w)
    out_w.close
    output = Thread.new { out_r.read }
    limit = now.call + 10
    sleep 0.01 until lock.synchronize { log.include?("\e[c") } || now.call > limit # the DA1 query: the init waits
    sleep 0.5
    start = now.call
    signals.each_with_index do |sig, i|
      sleep 0.3 if i.positive?
      Process.kill(sig, pid)
    end
    sleep 0.05 until (status = Process.wait2(pid, Process::WNOHANG)&.last) || now.call > start + 5
    elapsed = now.call - start
    unless status
      Process.kill(:KILL, pid)
      status = Process.wait2(pid).last
    end
    [status, elapsed, before, tty_state(slave), lock.synchronize { log.dup }, output.value]
  ensure
    reader&.kill
    [master, slave, out_r].each { |io| io&.close }
  end

  %w[Context Direct].product([%i[TERM], %i[INT], %i[INT INT]]).each do |klass, signals|
    it "#{klass}.new with a terminal that never answers: #{signals.join(" + ")} stops the process within 5 s and " \
       "restores the terminal" do
      status, elapsed, before, after, log, out = run_mute_init(klass, signals)
      expect([status.termsig, elapsed < 5]).to eq([Signal.list.fetch(signals.last.to_s), true]), out
      expect(out).not_to include("init finished")
      expect(after).to eq(before) # echo and canonical mode, O_NONBLOCK removed from fd 0
      expect(log).to include("\e[<u") # pop of the kitty keyboard, turned on by the init
      expect(log.include?("\e[?1049l")).to be(klass == "Context") # only Context opens the alternate screen
    end

    next unless signals == %i[TERM]

    # review of PR #33: with a trap('TERM') { exit } the signal becomes a SystemExit, and new waited without a limit
    it "#{klass}.new with a terminal that never answers: exit from a trap('TERM') closes the process within 5 s " \
       "with its status and restores the terminal" do
      status, elapsed, before, after, _log, out = run_mute_init(klass, signals, env: {"NC_TRAP" => "1"})
      expect([status.exitstatus, elapsed < 5]).to eq([3, true]), out
      expect(after).to eq(before)
    end
  end

  # ICH-441: Process.daemon forks without Process._fork, and the process that created the context exits with _exit
  # without the stop: the terminal was left without echo and in non-canonical mode. With an open context Process.daemon
  # raises an error before the fork, and the context stays open and usable.
  def daemon_script = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [24, 80]
    STDIN.reopen(slave)
    log = String.new(encoding: Encoding::BINARY)
    lock = Mutex.new
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        lock.synchronize { log << data }
        data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c") }
      end
    rescue IOError, Errno::EIO
    end
    opts = { output: slave.path, termtype: 'xterm-256color' }
    [[Notcurses::Context, { suppress_banners: true }, Notcurses::ContextError],
     [Notcurses::Direct, {}, Notcurses::DirectError]].each do |klass, extra, error|
      c = klass.new(**opts, **extra)
      c.putstr('TOKEN-441') if c.is_a?(Notcurses::Direct) # without a flush: it stays in the stdio buffer
      begin
        Process.daemon(true, true)
        puts "#{klass}: no error pid=#{Process.pid}"
        exit!(0)
      rescue error => e
        puts "#{klass}: #{e.class} echo=#{slave.echo?} closed=#{c.closed?} dims=#{c.dims.size}"
      end
      c.close
      puts "#{klass}: closed echo=#{slave.echo?}"
    end
    sleep 0.2
    puts "token #{lock.synchronize { log.scan('TOKEN-441').size }}"
    $stdout.flush
    parent = Process.pid
    Process.daemon(true, true) # without an open context: as before
    puts "daemon #{Process.pid != parent}"
  RUBY

  it "Process.daemon with an open Context or Direct raises an error and leaves the context usable" do
    out, status, timed_out = run_child(daemon_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("Notcurses::Context: Notcurses::ContextError echo=false closed=false dims=2",
      "Notcurses::Context: closed echo=true",
      "Notcurses::Direct: Notcurses::DirectError echo=false closed=false dims=2",
      "Notcurses::Direct: closed echo=true", "token 1", "daemon true")
    expect(out).not_to include("no error")
    expect(status.exitstatus).to eq(0), out
  end

  # Review of PR #30: during the init the context is already registered and the terminal is already in the mode of the
  # init, but pid was nil until the adoption: Process.daemon from another thread went ahead and left the terminal
  # without echo.
  def daemon_during_init_script = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [24, 80]
    STDIN.reopen(slave)
    answer = Queue.new
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        data.scan(/\e\[6n|\e\[c/) do |q|
          answer.pop if q == "\e[c" # the init waits in the C code until the script unblocks it
          master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c")
        end
      end
    rescue IOError, Errno::EIO
    end
    opts = { output: slave.path, termtype: 'xterm-256color' }
    [[Notcurses::Context, { suppress_banners: true }, Notcurses::ContextError],
     [Notcurses::Direct, {}, Notcurses::DirectError]].each do |klass, extra, error|
      init = Thread.new { klass.new(**opts, **extra) }
      sleep 0.01 until Notcurses.active_context # registered, the init waits for the terminal
      begin
        Process.daemon(true, true)
        puts "#{klass}: no error pid=#{Process.pid}"
        exit!(0)
      rescue error => e
        puts "#{klass}: #{e.class} during the init"
      end
      answer << true
      init.value.close
      puts "#{klass}: closed echo=#{slave.echo?}"
    end
  RUBY

  it "Process.daemon raises an error also while another thread is inside the init of Context or Direct" do
    out, status, timed_out = run_child(daemon_during_init_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out.lines(chomp: true)).to eq(["Notcurses::Context: Notcurses::ContextError during the init",
      "Notcurses::Context: closed echo=true",
      "Notcurses::Direct: Notcurses::DirectError during the init",
      "Notcurses::Direct: closed echo=true"])
    expect(status.exitstatus).to eq(0), out
  end

  # Context#get and #getvec with real events written to the pty.
  def get_script = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [24, 80]
    STDIN.reopen(slave)
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c") }
      end
    rescue IOError, Errno::EIO
    end
    ticks = 0
    Thread.new { loop { ticks += 1; sleep 0.005 } }
    clock = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      t0 = clock.call
      puts "timeout #{nc.get(timeout: 0.3).inspect} #{(clock.call - t0).round(1)}"
      Thread.new { sleep 0.5; master.write('ab') }
      before = ticks
      ev = nc.get(timeout: 5)
      puts "get #{ev.utf8} ticks #{ticks - before}"
      puts "get2 #{nc.get(timeout: 1).utf8}"
      # the 4 keys come before getvec, already in the queue: on a loaded machine a getvec called earlier woke up after
      # the first key and read only "x" (get, above, tests the wait without the GVL)
      master.write("xyz\e[A")
      sleep 0.5
      events = nc.getvec(10, timeout: 5)
      puts "getvec #{events.map { |e| e.id == Notcurses::Key::UP ? 'UP' : e.utf8 }.join(',')}"
      puts "getvec_empty #{nc.getvec(3, timeout: 0.2).inspect}"
      Thread.new { sleep 0.3; master.write("\ex") } # Alt+x as a real terminal sends it
      alt = nc.get(timeout: 5)
      puts "alt #{alt.id.chr} #{alt.alt?} #{alt.modifier_list.inspect}"
      Thread.new { sleep 0.3; Process.kill(:INT, Process.pid) }
      begin
        nc.get
      rescue Interrupt
        puts 'interrupt ok'
      end
      puts "after_interrupt #{nc.get(timeout: 0.1).inspect}"
    end
    puts 'fine'
  RUBY

  it "get waits without the GVL, getvec reads several events, the timeout expires with nil and an Interrupt leaves get" do
    out, status, timed_out = run_child(get_script, timeout: 20)
    expect(timed_out).to be(false), "child process hung:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out).to match(/^timeout nil 0\.3$/)
    expect(out[/^get a ticks (\d+)$/, 1].to_i).to be > 20 # a wait of 0.5 s: the other threads run
    expect(out).to include("get2 b\n", "getvec x,y,z,UP\n", "getvec_empty []\n", "alt x true [:alt]\n",
      "interrupt ok\n", "after_interrupt nil\n")
    expect(out).to end_with("fine\n")
  end

  # With the :pixel blitter ncdirect_render_image and ncdirect_raster_frame ask
  # the terminal for the cursor position (direct.c:439). The fake terminal
  # declares sixel in DA1 and answers the graphics queries.
  def pixel_script = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [24, 80, 640, 384]
    STDIN.reopen(slave)
    replies = {
      "\e[6n" => "\e[5;1R", "\e[c" => "\e[?62;4;22c", "\e[14t" => "\e[4;384;640t", "\e[18t" => "\e[8;24;80t",
      "\e[?2;1;0S" => "\e[?2;0;640;384S", "\e[?1;1;0S" => "\e[?1;0;256S"
    }
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        data.scan(Regexp.union(replies.keys)) { |q| master.write(replies[q]) }
      end
    rescue IOError, Errno::EIO
    end
    Notcurses::Direct.open(output: slave.path, termtype: 'xterm-256color') do |d|
      puts "can_pixel #{d.can_pixel?}"
      d.render_image(PNG, blitter: :pixel)
      puts 'render_image ok'
      d.render_frame(PNG, blitter: :pixel).raster(align: :center)
      puts 'raster ok'
      d.stream(PNG, blitter: :pixel)
      puts 'stream ok'
    end
    puts 'fine'
  RUBY

  it "render_image, Frame#raster and stream with the :pixel blitter let the Ruby threads run" do
    png = NcHelpers.image_path("onedot.png")
    out, status, timed_out = run_child("PNG = #{png.dump}\n#{pixel_script}", timeout: 20)
    expect(timed_out).to be(false), "child process hung (GVL held during a wait?):\n#{out}"
    expect(out).to include("can_pixel true", "render_image ok", "raster ok", "stream ok", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-458. Fake sixel terminal that follows the cursor (the one of pixel_script always answers \e[5;1R): CUP, CUU,
  # CUD, HPA and VPA stop at the edges, LF and VT on the last row and SU scroll the screen, \e[6n receives the real
  # position. For each sixel it records the row of the screen, the rows already scrolled and the height: row + scrolled
  # rows is the row of the content, which stays the same when the screen scrolls. Two frames are on top of each other if
  # they have the same row of the content.
  # SCROLL = false: a sixel does not scroll the screen and leaves the cursor on its last row.
  # SCROLL = true: a sixel leaves the cursor on the row below; if it ends on the last row, the screen scrolls by one row
  # (termdesc.h:165-166).
  # MAX_GEOMETRY = false: the terminal does not answer XTSMGRAPHICS, notcurses does not limit the height of a sixel to
  # rows - 1 (notcurses.c:430-441) and :stretch gives a frame as tall as the screen.
  # video: 'frames.mkv' (4 equal frames, 8x8 pixels) or 'heights.mjpeg' (ICH-567: 4 frames 16 pixels wide and 12, 384,
  # 12 and 12 high, that is, 1, 24, 1 and 1 rows with :none). An MJPEG is a sequence of JPEGs, also of different sizes:
  #   ffmpeg -f lavfi -i color=c=red:s=16x12 -frames:v 1 low.jpg
  #   ffmpeg -f lavfi -i color=c=blue:s=16x384 -frames:v 1 tall.jpg
  #   cat low.jpg tall.jpg low.jpg low.jpg > heights.mjpeg
  def sixel_stream_script(row:, scroll:, scale: :scale, max_geometry: true, video: "frames.mkv")
    video = File.expand_path("../fixtures/visual/#{video}", __dir__)
    "VIDEO = #{video.dump}\nROW = #{row}\nSCROLL = #{scroll}\nSCALE = #{scale.inspect}\n" \
      "MAX_GEOMETRY = #{max_geometry}\n" + <<~'RUBY'
        require 'notcurses'
        require 'io/console'
        require 'pty'
        $stdout.sync = true

        class SixelTerminal
          ROWS = 24
          COLS = 80
          CELL_HEIGHT = 16
          TOKEN = /\A(?:\e[P_].*?\e\\|\e\].*?(?:\a|\e\\)|\e\[[0-?]*[ -\/]*[@-~]|\e[^\[\]P_]|[^\e])/mn
          REPLIES = {
            "\e[c" => "\e[?62;4;22c", "\e[14t" => "\e[4;384;640t", "\e[18t" => "\e[8;24;80t",
            "\e[?2;1;0S" => (MAX_GEOMETRY ? "\e[?2;0;640;384S" : nil), "\e[?1;1;0S" => "\e[?1;0;256S"
          }.compact.freeze

          attr_reader :frames, :done

          def initialize(master)
            @master = master
            @buffer = String.new(encoding: Encoding::BINARY)
            @row = ROW
            @col = @scrolled = 0
            @frames = []
            @done = Queue.new
          end

          # A sequence split between two reads stays in the buffer until the next read.
          def feed(data)
            @buffer << data
            while (token = @buffer.slice!(TOKEN))
              handle(token)
            end
          end

          def handle(token)
            if token == "\e[6n" then @master.write("\e[#{@row + 1};#{@col + 1}R")
            elsif token == "\e[5n" then @done.push(true) # the script sends it after Direct is closed
            elsif REPLIES.key?(token) then @master.write(REPLIES[token])
            elsif token.start_with?("\eP") then sixel(token)
            elsif (m = token.match(/\A\e\[(\d*);?(\d*)([ABGHSd])\z/n)) then csi(m[3], m[1].to_i, m[2].to_i)
            elsif ["\n", "\v", "\f"].include?(token) then line_feed
            elsif token == "\r" then @col = 0
            end
          end

          # A missing parameter, or 0, counts as 1.
          def csi(final, first, second)
            first = 1 if first.zero?
            second = 1 if second.zero?
            case final
            when 'A' then @row = [@row - first, 0].max
            when 'B' then @row = [@row + first, ROWS - 1].min
            when 'G' then @col = [first, COLS].min - 1
            when 'd' then @row = [first, ROWS].min - 1
            when 'S' then @scrolled += first
            when 'H'
              @row = [first, ROWS].min - 1
              @col = [second, COLS].min - 1
            end
          end

          def line_feed
            if @row == ROWS - 1 then @scrolled += 1
            else @row += 1
            end
          end

          # The DCS queries (XTGETTCAP) do not have the raster attributes: only the sixels are frames.
          def sixel(token)
            height = token[/\A\eP[\d;]*q"\d+;\d+;\d+;(\d+)/n, 1] or return
            rows = (height.to_i + CELL_HEIGHT - 1) / CELL_HEIGHT
            @frames << [@row, @scrolled, rows]
            @row += SCROLL ? rows : rows - 1
            return if @row < ROWS

            @scrolled += @row - (ROWS - 1) if SCROLL
            @row = ROWS - 1
          end
        end

        master, slave = PTY.open
        slave.winsize = [24, 80, 640, 384]
        STDIN.reopen(slave)
        terminal = SixelTerminal.new(master)
        Thread.new do
          loop { terminal.feed(master.readpartial(65_536)) }
        rescue IOError, Errno::EIO
        end
        Notcurses::Direct.open(output: slave.path, termtype: 'xterm-256color') do |d|
          puts "can_pixel #{d.can_pixel?}"
          d.stream(VIDEO, blitter: :pixel, scale: SCALE)
        end
        slave.write("\e[5n") # the terminal has read all the output of Direct when it gets here
        terminal.done.pop
        puts "frames #{terminal.frames.map { |frame| frame.join('/') }.join(' ')}"
        puts 'fine'
      RUBY
  end

  # @return [Array<Array(Integer, Integer, Integer)>] for each sixel: row of the screen, rows already scrolled, height
  def sixel_frames(**opts)
    out, status, timed_out = run_child(sixel_stream_script(**opts), timeout: 30)
    expect(timed_out).to be(false), "child process hung:\n#{out}"
    expect(out).to include("can_pixel true", "fine")
    expect(status.exitstatus).to eq(0), out
    out[/^frames (.*)$/, 1].split.map { |frame| frame.split("/").map(&:to_i) }
  end

  # The video has 4 frames. With :scale a frame is 23 rows high (rows - 1, the maximum of a sixel) and 46 columns wide.
  # Checks that the stream started from the given row draws each frame on the rows of the first one.
  def expect_frames_in_place(row:, scroll:)
    frames = sixel_frames(row: row, scroll: scroll)
    expect(frames.map(&:last)).to eq([23, 23, 23, 23])
    content_rows = frames.map { |screen_row, scrolled, _| screen_row + scrolled }
    expect(content_rows.uniq.size).to eq(1), "from row #{row}: #{frames.inspect}"
  end

  # From row 23 the frame does not fit below the cursor, and the C code would move it up until it ends on the last row
  # (direct.c:442-448); from row 1 it would end on the last row without being moved. After a frame that ends on the last
  # row the C code sends a CUP to the row below the screen (direct.c:607-613). Before the fix the frames after the first
  # one started one row higher.
  it "stream with :pixel at the bottom of the screen draws each frame on the rows of the first one: terminal that stops the CUP" do
    aggregate_failures do
      expect_frames_in_place(row: 23, scroll: false)
      expect_frames_in_place(row: 1, scroll: false)
    end
  end

  # It passes also before the fix: the scroll after the first frame made up for the missing row. It fails if stream puts
  # each frame back on the screen row of the first one, as the issue suggested: the screen scrolls at each frame.
  it "stream with :pixel at the bottom of the screen: terminal that scrolls after a sixel on the last row" do
    aggregate_failures do
      expect_frames_in_place(row: 23, scroll: true)
      expect_frames_in_place(row: 1, scroll: true)
    end
  end

  it "stream with :pixel and room below the cursor does not move the frames and does not scroll the screen" do
    tall = [[0, 0, 23]] * 4
    small = [[2, 0, 1]] * 4
    expect(sixel_frames(row: 0, scroll: false)).to eq(tall)
    expect(sixel_frames(row: 0, scroll: true)).to eq(tall)
    expect(sixel_frames(row: 2, scroll: false, scale: :none)).to eq(small)
    expect(sixel_frames(row: 2, scroll: true, scale: :none)).to eq(small)
  end

  # The C code takes the frame to row 0 and scrolls the screen by y - 1 = 4 rows (direct.c:442-455). If a sixel on the
  # last row scrolls the screen, the screen scrolls at each frame: there is no free row to leave.
  it "stream with :pixel of a frame as tall as the screen starts from row 0 at each frame, as before" do
    full = {row: 5, scale: :stretch, max_geometry: false}
    expect(sixel_frames(**full, scroll: false)).to eq([[0, 4, 24]] * 4)
    expect(sixel_frames(**full, scroll: true)).to eq([[0, 4, 24], [0, 5, 24], [0, 6, 24], [0, 7, 24]])
  end

  # ICH-567. Frames of different heights: 1, 24, 1 and 1 rows. The frame as tall as the screen leaves the cursor on the
  # last row (direct.c:607-613), stream goes back up by 24 rows and the CUU stops at row 0: the next frames start from
  # row 0 of the screen on both terminals, not from the row of the first frame. The only difference is how far the
  # screen has scrolled, which the wrapper cannot know: the cursor is at the same point. Outcome chosen by the
  # maintainer and written in the YARD of Direct#stream; the code of stream does not change, so the example passes also
  # before.
  it "stream with :pixel: after a frame as tall as the screen the shorter frames start from row 0 of the screen" do
    mixed = {video: "heights.mjpeg", row: 5, scale: :none, max_geometry: false}
    expect(sixel_frames(**mixed, scroll: false)).to eq([[5, 0, 1], [0, 4, 24], [0, 4, 1], [0, 4, 1]])
    expect(sixel_frames(**mixed, scroll: true)).to eq([[5, 0, 1], [0, 4, 24], [0, 5, 1], [0, 5, 1]])
  end

  # 3.0.18 bug, not worked around: from row 2 the C code requests the scroll of y - 1 = 1 row with ind, a "\n"
  # (internal.h:1853-1862), after it has already taken the cursor to row 0 (direct.c:452-455). The "\n" moves the cursor
  # and the screen does not scroll: the tall frame starts from row 1. The next frames start from row 0 anyway.
  it "stream with :pixel: from row 2 the frame as tall as the screen starts from row 1, the next frames from row 0" do
    mixed = {video: "heights.mjpeg", row: 2, scale: :none, max_geometry: false}
    expect(sixel_frames(**mixed, scroll: false)).to eq([[2, 0, 1], [1, 0, 24], [0, 0, 1], [0, 0, 1]])
    expect(sixel_frames(**mixed, scroll: true)).to eq([[2, 0, 1], [1, 0, 24], [0, 2, 1], [0, 2, 1]])
  end

  # Context#close: notcurses_stop calls tcsetattr(TCSAFLUSH) (notcurses.c:147),
  # which on macOS waits for the master of the pty to read the queued output.
  # The thread of the fake terminal stays out of read(2) for 0.3 s after the
  # start of the close: to read, it needs the GVL. On Linux tcsetattr does not
  # wait for the master, and the example passes also with the GVL held.
  def stop_script = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [24, 80]
    STDIN.reopen(slave)
    clock = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
    read_after = 0.0
    Thread.new do
      loop do
        sleep 0.01 while clock.call < read_after
        data = master.readpartial(65_536)
        data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[1;1R" : "\e[?62;22c") }
      end
    rescue IOError, Errno::EIO
    end
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      read_after = clock.call + 0.3
      slave.write(' ') # the thread leaves read(2) and stays in the sleep loop
      sleep 0.1
      puts "open #{nc.stdplane.dims.join('x')}"
    end
    puts 'fine'
  RUBY

  it "Context#close lets the Ruby threads run while the termios waits for the terminal" do
    out, status, timed_out = run_child(stop_script, timeout: 20)
    expect(timed_out).to be(false), "child process hung in Context#close (GVL held in notcurses_stop?):\n#{out}"
    expect(out).to include("open 24x80", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # On macOS notcurses_stop releases the GVL: an asynchronous exception for the
  # thread that closes would unblock tcsetattr with EINTR, and notcurses does
  # not retry. The fake terminal is another process, stopped for 0.5 s after the
  # control byte: Thread#raise arrives while the close waits. On Linux tcsetattr
  # does not wait, and the exception arrives after the close.
  def stop_raise_script = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [24, 80]
    STDIN.reopen(slave)
    ctl_r, ctl_w = IO.pipe
    reader = fork do
      slave.close
      ctl_w.close
      STDIN.reopen(File::NULL)
      loop do
        ready, = IO.select([master, ctl_r])
        if ready.include?(ctl_r)
          break if ctl_r.read_nonblock(16, exception: false).nil?
          sleep 0.5
        end
        next unless ready.include?(master)
        data = master.readpartial(65_536)
        data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[1;1R" : "\e[?62;22c") }
      end
    rescue IOError, Errno::EIO
    end
    ctl_r.close
    termios = -> { IO.popen(%w[stty -g], in: slave, &:read) }
    before = termios.call
    raised = nil
    begin
      Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do
        Thread.new { sleep 0.35; Thread.main.raise(Interrupt, 'asynchronous') }
        ctl_w.write('P')
        sleep 0.1
      end
      sleep 0.6
    rescue Interrupt => e
      raised = e.message
    end
    puts "#{raised} exception"
    puts "termios restored #{termios.call == before}"
    Process.kill(:KILL, reader)
    Process.wait(reader)
    puts 'fine'
  RUBY

  it "an asynchronous exception during Context#close does not leave the termios of notcurses on the terminal" do
    out, status, timed_out = run_child(stop_raise_script, timeout: 20)
    expect(timed_out).to be(false), out
    expect(out).to include("asynchronous exception", "termios restored true", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # Each case reads the image from a FIFO that a thread of this process fills
  # after 0.3 s: with the GVL held during the open the thread does not run.
  def fifo_script = <<~'RUBY'
    require 'notcurses'
    require 'tmpdir'
    $stdout.sync = true
    def from_fifo(name)
      Dir.mktmpdir do |dir|
        fifo = File.join(dir, 'img.png')
        File.mkfifo(fifo)
        writer = Thread.new { sleep 0.3; File.binwrite(fifo, File.binread(PNG)) }
        yield fifo
        writer.join
        puts "#{name} ok"
      end
    end
    Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                            drain_input: true) do
      from_fifo('from_file') { |fifo| Notcurses::Visual.from_file(fifo) { } }
    end
    Notcurses::Direct.open(output: '/dev/null', termtype: 'xterm-256color') do |d|
      from_fifo('render_frame') { |fifo| d.render_frame(fifo, blitter: :half).close }
      from_fifo('load_image') { |fifo| d.load_image(fifo) { } }
    end
  RUBY

  it "Visual.from_file, render_frame and load_image open the file and let the Ruby threads run" do
    png = File.expand_path("../fixtures/visual/rgbw.png", __dir__)
    out, status, timed_out = run_child("PNG = #{png.dump}\n#{fifo_script}", timeout: 20)
    expect(timed_out).to be(false), "child process hung (GVL held while opening the file?):\n#{out}"
    expect(out).to include("from_file ok", "render_frame ok", "load_image ok")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-474: an asynchronous exception delivered on return from ncvisual_from_file or ncdirectf_from_file, before the
  # wrapper had encapsulated the pointer, left the visual allocated with the file open. The writer is an external
  # process: it opens the FIFO at once and writes the image after 0.6 s; the exception is sent at 0.2 s.
  def fifo_raise_script = <<~'RUBY'
    require 'notcurses'
    require 'rbconfig'
    require 'tmpdir'
    $stdout.sync = true
    dir = Dir.mktmpdir
    fd_dir = File.directory?('/proc/self/fd') ? '/proc/self/fd' : '/dev/fd'
    # the block receives the FIFO and returns the outcome, or raises the asynchronous exception
    interrupted = lambda do |name, &block|
      fifo = File.join(dir, "#{name}.png")
      File.mkfifo(fifo)
      writer = spawn(RbConfig.ruby, '-e', 'File.open(ARGV[0], "w") { |f| sleep 0.6; f.write(File.binread(ARGV[1])) }',
                     fifo, PNG)
      result = begin
        block.call(fifo)
      rescue RuntimeError => e
        e.message
      end
      # the writer stays blocked in open if the block has not opened the FIFO (ICH-593)
      Process.kill(:KILL, writer)
      Process.wait(writer)
      puts "#{name}: #{result}"
    end
    raise_in = ->(thread) { Thread.new { sleep 0.2; thread.raise(RuntimeError, 'interrupted') } }
    fds = nil
    Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                            drain_input: true) do |nc|
      fds = Dir.children(fd_dir).size
      # ICH-593: the exception arrives before anyone opens the FIFO, and the writer stays blocked in open
      interrupted.call('before') do
        current = Thread.current
        Thread.new { current.raise(RuntimeError, 'interrupted') }.join
        'no exception'
      end
      interrupted.call('from_file') do |fifo|
        raise_in.call(Thread.current)
        Notcurses::Visual.from_file(fifo) { }
        'no exception'
      end
      interrupted.call('fdplane') do |fifo|
        started = Queue.new
        r, w = IO.pipe
        nc.stdplane.create_child(rows: 2, cols: 10) do |plane|
          f = Notcurses::FdPlane.new(plane, r, on_data: ->(_, _) { started << true; Notcurses::Visual.from_file(fifo) { } })
          w.write('x')
          started.pop
          sleep 0.2
          f.close # the kill of the reader thread arrives on return from the C call
          w.close
          'close'
        end
      end
      puts "Context: extra descriptors #{Dir.children(fd_dir).size - fds}"
    end
    Notcurses::Direct.open(output: '/dev/null', termtype: 'xterm-256color') do |d|
      fds = Dir.children(fd_dir).size
      interrupted.call('load_image') do |fifo|
        raise_in.call(Thread.current)
        d.load_image(fifo) { }
        'no exception'
      end
      puts "Direct: extra descriptors #{Dir.children(fd_dir).size - fds}"
    end
  RUBY

  it "an asynchronous exception during Visual.from_file or Direct#load_image does not leave the file open" do
    png = File.expand_path("../fixtures/visual/rgbw.png", __dir__)
    out, status, timed_out = run_child("PNG = #{png.dump}\n#{fifo_raise_script}", timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("before: interrupted", "from_file: interrupted", "fdplane: close", "Context: extra descriptors 0",
      "load_image: interrupted", "Direct: extra descriptors 0")
    expect(status.exitstatus).to eq(0), out
  end

  # A fork child leaves Context.open: its close must not touch the terminal of
  # the parent (reset, \e[?1049l, termios of the init).
  def fork_script = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [24, 80]
    STDIN.reopen(slave)
    log = String.new(encoding: Encoding::BINARY)
    lock = Mutex.new
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        lock.synchronize { log << data }
        data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c") }
      end
    rescue IOError, Errno::EIO
    end
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      nc.render
      sleep 0.3
      before = lock.synchronize { log.bytesize }
      echo = slave.echo?
      pid = fork
      raise 'error in the grandchild' if pid.nil?
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 3
      until (done = Process.wait2(pid, Process::WNOHANG))
        break if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
        sleep 0.05
      end
      unless done
        Process.kill(:KILL, pid)
        Process.wait(pid)
      end
      sleep 0.3
      puts "grandchild #{done ? "exited with #{done.last.exitstatus}" : 'hung'}"
      puts "bytes of the grandchild #{lock.synchronize { log.byteslice(before..) }.inspect}"
      puts "echo #{echo} -> #{slave.echo?}"
      nc.render
      puts "render #{nc.stdplane.dims.join('x')}"
    end
    puts 'fine'
  RUBY

  it "in a fork child Context#close does not write to the terminal and does not change the termios of the parent" do
    out, status, timed_out = run_child(fork_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("grandchild exited with 1", 'bytes of the grandchild ""', "echo false -> false", "render 24x80", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # Text of Direct not yet flushed at the time of the fork: the child inherits a
  # copy of the stdio buffer, which libc would write when the child exits.
  def direct_fork_script = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [24, 80]
    STDIN.reopen(slave)
    log = String.new(encoding: Encoding::BINARY)
    lock = Mutex.new
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        lock.synchronize { log << data }
        data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c") }
      end
    rescue IOError, Errno::EIO
    end
    count = -> { sleep 0.3; lock.synchronize { log.scan('PENDING_TOKEN').size } }
    Notcurses::Direct.open(output: slave.path, termtype: 'xterm-256color') do |d|
      d.flush
      d.putstr('PENDING_TOKEN')
      puts "before the fork #{count.call}"
      pid = fork
      raise 'error in the grandchild' if pid.nil? # the grandchild leaves open through its ensure, that is, close
      status = Process.wait2(pid).last
      puts "after the grandchild #{count.call} (status #{status.exitstatus})"
    end
    puts "after the parent #{count.call}"
    puts 'fine'
  RUBY

  it "the text of Direct not flushed before a fork reaches the terminal only once" do
    out, status, timed_out = run_child(direct_fork_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("before the fork 0", "after the grandchild 1 (status 1)", "after the parent 1", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # The terminal loses one column: Context#refresh makes the stdplane narrower
  # and cuts the wide glyph of columns 10-11. Before the fix the write in the
  # new last column erased the first cell of the row below.
  def shrink_script = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [3, 12]
    STDIN.reopen(slave)
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[1;1R" : "\e[?62;22c") }
      end
    rescue IOError, Errno::EIO
    end
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      std = nc.stdplane
      std.putstr('ab漢', y: 1, x: 8)
      std.putstr('WXYZ', y: 2, x: 0)
      slave.winsize = [3, 11]
      puts "refresh #{nc.refresh.join('x')}"
      std.putstr('x', y: 1, x: 10)
      puts "row 2 #{std.contents(y: 2, rows: 1).inspect}"
    end
    puts 'fine'
  RUBY

  it "after Context#refresh on a narrower terminal the write on the cut glyph leaves the row below intact" do
    out, status, timed_out = run_child(shrink_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("refresh 3x11", 'row 2 "WXYZ"', "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # On a scrolling stdplane each newline ("\n" or automatic wrap) renders inside
  # ncplane_put (notcurses.c:1981-1984), and the render makes the stdplane
  # narrower if the terminal has become narrower: before the fix the rest of the
  # same C call wrote on the orphaned half. The glyph of row 2 is in columns
  # 10-11; the row ROW is the one in which the text wraps.
  def scroll_shrink_script(text, row:, col:) = "TEXT = #{text.inspect}\nROW = #{row}\nCOL = #{col}\n" + <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [4, 12]
    STDIN.reopen(slave)
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[1;1R" : "\e[?62;22c") }
      end
    rescue IOError, Errno::EIO
    end
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      std = nc.stdplane
      std.scrolling = true
      std.putstr('ab漢', y: ROW + 1, x: 8)
      std.putstr('WXYZ', y: 3, x: 0) if ROW + 1 < 3
      std.move_cursor(ROW, COL)
      slave.winsize = [4, 11]
      std.putstr(TEXT)
      puts "stdplane #{std.dims.join('x')} row 3 #{std.contents(y: 3, rows: 1).inspect}"
    end
    puts 'fine'
  RUBY

  it 'on a scrolling stdplane the render after "\n" does not leave the orphaned half to the write that follows' do
    out, status, timed_out = run_child(scroll_shrink_script("a\n0123456789X", row: 1, col: 0), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include('stdplane 4x11 row 3 "WXYZ"', "fine")
    expect(status.exitstatus).to eq(0), out
  end

  it "on a scrolling stdplane the render after an automatic wrap does not leave the orphaned half" do
    # 11 columns from (1, 1): row 1 holds 10 "b", row 2 "b0123456789", "X" wraps to (3, 0). Before the fix row 1 held 11
    # "b" and "X" fell on the orphaned half at (2, 10): row 3 "XYZ".
    out, status, timed_out = run_child(scroll_shrink_script("#{"b" * 11}0123456789X", row: 1, col: 1), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include('stdplane 4x11 row 3 "XXYZ"', "fine")
    expect(status.exitstatus).to eq(0), out
  end

  it "on a scrolling stdplane the render after a wrap of hline does not leave the orphaned half" do
    # 11 columns from (1, 1): 10 "-" in row 1, 11 in row 2, the last one wraps to (3, 0). Before the fix row 1 held 11
    # "-" and the last one fell on the orphaned half at (2, 10): row 3 "XYZ".
    script = scroll_shrink_script("", row: 1, col: 1).sub("std.putstr(TEXT)\n", "std.hline('-', 22, y: 1, x: 1)\n")
    out, status, timed_out = run_child(script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include('stdplane 4x11 row 3 "-XYZ"', "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # The first scroll renders inside the C code, which resizes the stdplane with the rows already written in the circular
  # buffer (logrow, notcurses.c:1780): without a render before the first line puttext lost lines and left empty ones.
  # "used to fit" does not scroll on the 6 old rows but does on the 4 new ones; "already scrolled" fits, and the render
  # that follows permuted it. When the first line is beyond the new rows, the scroll comes before the first write.
  it "on a scrolling stdplane puttext of several lines does not lose lines if the window has changed after the last render" do
    script = <<~'RUBY'
      require 'notcurses'
      require 'io/console'
      require 'pty'
      $stdout.sync = true
      master, slave = PTY.open
      STDIN.reopen(slave)
      Thread.new do
        loop do
          data = master.readpartial(65_536)
          data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[1;1R" : "\e[?62;22c") }
        end
      rescue IOError, Errno::EIO
      end
      { 'narrower' => [[6, 16], 8], 'taller' => [[8, 20], 8], 'shorter, used to fit' => [[4, 20], 5],
        'wider, already scrolled' => [[6, 24], 4], 'wraps again' => [[6, 10], "aaaa bbbb cccc dddd\neeee"],
        'shorter, from y: 5' => [[4, 20], 2, 5], 'shorter, from the cursor' => [[4, 20], 2, nil] }.each do |name, (size, text, *y)|
        slave.winsize = [6, 20]
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          std = nc.stdplane
          std.scrolling = true
          2.times { std.scrollup } if name.include?('already scrolled')
          nc.render
          slave.winsize = size
          std.move_cursor(5, 0)
          std.puttext(text.is_a?(String) ? text : (1..text).map { |i| "r#{i}" }.join("\n"), y: y.empty? ? 0 : y.first)
          nc.render
          puts "#{name}: #{std.dims.join('x')} #{(0...std.dim_y).map { |y| std.contents(y: y, rows: 1).strip }.join('|')}"
        end
      end
    RUBY
    out, status, timed_out = run_child(script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out.lines(chomp: true)).to eq(["narrower: 6x16 r3|r4|r5|r6|r7|r8", "taller: 8x20 r1|r2|r3|r4|r5|r6|r7|r8",
      "shorter, used to fit: 4x20 r2|r3|r4|r5", "wider, already scrolled: 6x24 r1|r2|r3|r4||",
      "wraps again: 6x10 aaaa bbbb|cccc dddd|eeee|||", "shorter, from y: 5: 4x20 ||r1|r2",
      "shorter, from the cursor: 4x20 ||r1|r2"])
    expect(status.exitstatus).to eq(0), out
  end

  # The render before the first line comes after the checks of the text: a rejection does not call the resize callbacks,
  # does not resize the stdplane and does not become a TerminalTooSmallError. The combining mark opens a line, of width
  # 0, at 20 columns in the first two cases, only at 10 in the third one: there the rejection comes after the render,
  # with no line written.
  it "on a scrolling stdplane puttext rejects an invalid text before the render" do
    script = <<~'RUBY'
      require 'notcurses'
      require 'io/console'
      require 'pty'
      $stdout.sync = true
      $renders = 0
      Notcurses::FFI.singleton_class.prepend(Module.new { def ncpile_render(*) = ($renders += 1) && super })
      master, slave = PTY.open
      STDIN.reopen(slave)
      Thread.new do
        loop do
          data = master.readpartial(65_536)
          data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[1;1R" : "\e[?62;22c") }
        end
      rescue IOError, Errno::EIO
      end
      bad = "#{'a' * 16} \u0301bbbb"
      { 'narrower' => [{}, [6, 20], [6, 16], bad], 'below the margins' => [{ margins: [1, 2, 3, 4] }, [10, 26], [3, 5], bad],
        'rejected only at 10' => [{}, [6, 20], [6, 10], "aaaa bbbb \u0301cccc\nfine"] }.each do |name, (opts, before, after, text)|
        slave.winsize = before
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true, **opts) do |nc|
          std = nc.stdplane
          std.scrolling = true
          seen = 0
          std.create_child(rows: 1, cols: 1, resize: ->(_) { seen += 1 })
          nc.render
          seen = $renders = 0
          slave.winsize = after
          begin
            error = 'no error'
            std.puttext(text, y: 0)
          rescue ArgumentError, Notcurses::Error => e
            error = e.class.name.split('::').last
          end
          puts "#{name}: #{error}, render #{$renders}, callback #{seen}, #{std.dims.join('x')} #{std.contents.strip.inspect}"
        end
      end
    RUBY
    out, status, timed_out = run_child(script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out.lines(chomp: true)).to eq(["narrower: ArgumentError, render 0, callback 0, 6x20 \"\"",
      "below the margins: ArgumentError, render 0, callback 0, 6x20 \"\"",
      "rejected only at 10: ArgumentError, render 1, callback 1, 6x10 \"\""])
    expect(status.exitstatus).to eq(0), out
  end

  it "on a scrolling stdplane the render after \"\\n\" does not corrupt the heap on the last row (before: glibc abort)" do
    skip "needs libc_malloc_debug from glibc" unless File.exist?("/usr/lib/libc_malloc_debug.so.0")
    env = {"LD_PRELOAD" => "/usr/lib/libc_malloc_debug.so.0", "MALLOC_CHECK_" => "3"}
    out, status, timed_out = run_child(scroll_shrink_script("a\n0123456789X", row: 2, col: 0), timeout: 30, env: env)
    expect(timed_out).to be(false), out
    expect(out).to include("stdplane 4x11", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-875. The terminal changes size right before or in the middle of a write
  # on the scrolling stdplane. LATE has the resizes in the middle: [C function,
  # start of its text or nil, new size], each one at the entry of the first
  # call that matches, so the render inside that call resizes the stdplane.
  def late_resize_script(size, body) = "SIZE = #{size}\n" + <<~'RUBY' + body + "puts 'fine'\n"
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    SLAVE = slave
    SLAVE.winsize = SIZE
    STDIN.reopen(slave)
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[1;1R" : "\e[?62;22c") }
      end
    rescue IOError, Errno::EIO
    end
    LATE = []
    module LateResize
      names = %w[ncplane_putegc_yx ncplane_hline_interp ncplane_scrollup ncpile_rasterize].flat_map { |name| [name, "#{name}_nogvl"] }
      names.each { |name| module_eval("def #{name}(*args) = (late!('#{name}', args); super)") }

      def late!(name, args)
        function, start, size = LATE.first
        return unless function && name.start_with?(function) && (start.nil? || args[3].b.start_with?(start))

        LATE.shift
        SLAVE.winsize = size
        Process.kill(:WINCH, Process.pid) if function == 'ncpile_rasterize' # with no_winch_sighandler: false
      end
    end
    Notcurses::FFI.singleton_class.prepend(LateResize)

    def open_std(**opts)
      Notcurses::Context.open(output: SLAVE.path, termtype: 'xterm-256color', suppress_banners: true, **opts) do |nc|
        nc.stdplane.scrolling = true
        yield nc, nc.stdplane
      end
    end

    def try
      yield
      'ok'
    rescue Notcurses::Error => e
      "#{e.class.name.split('::').last}: #{e.message}"
    end

    # The rows of the stdplane, and the rows with half a wide glyph in the last column.
    def show(name, std)
      halves = (0...std.dim_y).select { |y| std.send(:half_at, std.to_ptr, y, std.dim_x - 1) == :left }
      puts "#{name}: #{std.dims.join('x')} #{(0...std.dim_y).map { |y| std.contents(y: y, rows: 1) }.join('|')} halves #{halves}"
    end
  RUBY

  def expect_late(size, body, *lines, heap: false)
    skip "needs libc_malloc_debug from glibc" if heap && !File.exist?(NcHelpers::MALLOC_DEBUG)
    env = heap ? {"LD_PRELOAD" => NcHelpers::MALLOC_DEBUG, "MALLOC_CHECK_" => "3"} : {}
    out, status, timed_out = run_child(late_resize_script(size, body), timeout: 30, env: env)
    expect(timed_out).to be(false), out
    expect(out.force_encoding(Encoding::UTF_8).lines(chomp: true)).to eq([*lines, "fine"])
    expect(status.exitstatus).to eq(0), out
  end

  it "a terminal that shrinks in the middle of a putstr leaves no orphaned half, and the row below stays" do
    # "0" wraps to row 2, and its render cuts the glyphs at 11 columns. Before the fix the "X" on the half at (2, 10)
    # emptied the first cell of row 3, and the half of row 0 stayed
    expect_late([4, 12], <<~'RUBY', "putstr: 4x11 |bbbbbbbbbbb|0123456789X|WXYZ halves []", "last: 4x11 |bbbbbbbbbbb|0| halves []")
      { 'putstr' => "0123456789X", 'last' => '0' }.each do |name, text|
        SLAVE.winsize = SIZE
        open_std do |_, std|
          [0, 2].each { |y| std.putstr('漢', y: y, x: 10) }
          std.putstr('WXYZ', y: 3, x: 0) if name == 'putstr'
          LATE << ['ncplane_putegc_yx', '0', [4, 11]]
          std.move_cursor(1, 0)
          std.putstr("#{'b' * 12}#{text}")
          show(name, std)
        end
      end
    RUBY
  end

  it "a terminal that shrinks in the middle of a putstr on the last row does not corrupt the heap (before: glibc abort)" do
    expect_late([4, 12], <<~'RUBY', "putstr: 4x11 ||bbbbbbbbbbb|0123456789X halves []", heap: true)
      open_std do |_, std|
        std.putstr('漢', y: 3, x: 10)
        LATE << ['ncplane_putegc_yx', '0', [4, 11]]
        std.move_cursor(2, 0)
        std.putstr("#{'b' * 12}0123456789X")
        show('putstr', std)
      end
    RUBY
  end

  # On a plane 1 column wide ncplane_put writes the right half of a wide glyph past the end of the row
  # (notcurses.c:1957-1976). The check of the text came before the render that brings the stdplane to 1 column.
  it "on a terminal that shrinks to 1 column a wide glyph raises PlaneError, without corrupting the heap (before: glibc abort)" do
    narrow = "PlaneError: a character of width 2 does not fit in a plane of width 1"
    expect_late([4, 12], <<~'RUBY', "before: #{narrow}", "middle: #{narrow}", "putegc: #{narrow}", "putc: #{narrow}", heap: true)
      { 'before' => ->(std) { std.putstr('ab漢c漢d漢e漢') }, 'middle' => ->(std) { std.putstr("#{'b' * 12}0漢漢漢漢漢漢") },
        'putegc' => ->(std) { std.putegc('漢') }, 'putc' => ->(std) { std.putc(Notcurses::Cell.new(egc: '漢')) } }.each do |name, write|
        SLAVE.winsize = SIZE
        # on the primary screen the terminal scrolls first, with a render between the checks and the write
        open_std(no_alternate_screen: true) do |_, std|
          4.times { |y| std.putstr('漢' * 6, y: y, x: 0) }
          if name == 'middle' then LATE << ['ncplane_putegc_yx', '0', [4, 1]]
          else SLAVE.winsize = [4, 1]
          end
          puts "#{name}: #{try { write.call(std) }}"
        end
      end
    RUBY
  end

  # The resize puts back in the last column a cursor that no longer fits in the row (notcurses.c:942-944), and the text
  # that follows covered the last character. The sizes: the same columns, fewer columns with a row that is full, cut or
  # exactly as wide as the new plane, more columns (the text goes on in the row).
  it "a text after a resize of the scrolling stdplane does not cover the last character, whatever render has done the resize" do
    mkv = File.expand_path("../fixtures/visual/frames.mkv", __dir__)
    renders = ["putstr", "render", "refresh", "render_pile", "pile of another plane", "stream"]
    wrapped = "7x20 |||||abcdefghijklmnopqrst|zzzzz halves []"
    results = {"24 characters, 9x24" => "9x24 ||||||abcdefghijklmnopqrstuvwx|zzzzz| halves []", "24 characters, 7x20" => wrapped,
               "22 characters, 7x20" => wrapped, "20 characters, 7x20" => wrapped,
               "24 characters, 7x30" => "7x30 ||||||abcdefghijklmnopqrstuvwxzzzzz halves []"}
    lines = renders.product(results.to_a).map { |render, (name, result)| "#{render}, #{name}: #{result}" }
    expect_late([7, 24], "MKV = #{mkv.inspect}\n#{<<~'RUBY'}", *lines)
      renders = {
        'putstr' => ->(*) {}, 'render' => ->(nc, _) { nc.render }, 'refresh' => ->(nc, _) { nc.refresh },
        'render_pile' => ->(_, std) { std.render_pile },
        # the refresh inside the rasterize resizes the stdplane (render.c:1538-1541)
        'pile of another plane' => ->(nc, _) { nc.create_pile(rows: 1, cols: 1).tap { Process.kill(:WINCH, Process.pid) }.render_pile },
        'stream' => lambda { |nc, _|
          film = nc.create_pile(rows: 2, cols: 4)
          Notcurses::Visual.from_file(MKV) { |v| v.stream(plane: film, blitter: :ascii, timescale: 0.01) }
        }
      }
      renders.each do |render, draw|
        [[24, [9, 24]], [24, [7, 20]], [22, [7, 20]], [20, [7, 20]], [24, [7, 30]]].each do |count, size|
          SLAVE.winsize = SIZE
          open_std(no_winch_sighandler: false) do |nc, std|
            std.putstr(('a'..'x').first(count).join, y: 6, x: 0)
            SLAVE.winsize = size
            draw.call(nc, std)
            std.putstr('zzzzz')
            show("#{render}, #{count} characters, #{size.join('x')}", std)
          end
        end
      end
    RUBY
  end

  it "a render that resizes the stdplane keeps the cursor past the end of the row only if it was there and the plane scrolls" do
    expect_late([7, 24], <<~'RUBY',
      { 'scrolls' => ->(*) {}, 'does not scroll' => ->(std, _) { std.scrolling = false },
        'inside the row' => ->(std, _) { std.move_cursor(6, 19) }, 'last row lost' => ->(*) { SLAVE.winsize = [5, 20] },
        'a callback moves it' => ->(std, child) { child.set_resize_callback { std.move_cursor(0, 19) } },
        'a callback moves it to the last cell' => ->(std, child) { child.set_resize_callback { std.move_cursor(6, 19) } },
        'a callback writes' => ->(std, child) { child.set_resize_callback { std.putstr('z') } },
        'a callback raises' => ->(_, child) { child.set_resize_callback { raise Notcurses::Error, 'from the callback' } } }.each do |name, change|
        SLAVE.winsize = SIZE
        open_std do |nc, std|
          std.putstr(('a'..'x').to_a.join, y: 6, x: 0)
          SLAVE.winsize = [7, 20]
          change.call(std, std.create_child(rows: 1, cols: 1))
          puts "#{name}: #{try { nc.render }}, #{std.cursor}"
          puts try { std.hline('-', 3) } if name == 'scrolls'
        end
      end
    RUBY
      "scrolls: ok, [6, 20]", "PlaneError: the cursor (6, 20) is past the edge of the plane", "does not scroll: ok, [6, 19]",
      "inside the row: ok, [6, 19]", "last row lost: ok, [4, 20]", "a callback moves it: ok, [0, 19]",
      "a callback moves it to the last cell: ok, [6, 19]", "a callback writes: ok, [6, 1]",
      "a callback raises: Error: from the callback, [6, 20]")
  end

  it "a second resize in the rasterize of the same frame starts from the cursor of the first one" do
    expect_late([7, 24], <<~'RUBY', "7x21 cursor [6, 20]", "7x18 cursor [6, 18]")
      [[7, 21], [7, 18]].each do |size|
        SLAVE.winsize = SIZE
        open_std(no_winch_sighandler: false) do |nc, std|
          std.putstr(('a'..'x').to_a.join, y: 6, x: 0)
          std.create_child(rows: 1, cols: 1).set_resize_callback {}
          SLAVE.winsize = [7, 20]
          LATE << ['ncpile_rasterize', nil, size]
          nc.render
          puts "#{std.dims.join('x')} cursor #{std.cursor}"
        end
      end
    RUBY
  end

  it "without the private fields a text after a resize is written as notcurses leaves the cursor" do
    expect_late([7, 24], <<~RUBY, "other library: 7x20 |||||abcdefghijklmnopqrsz|zzzz halves []")
      open_std do |_, std|
        class << Notcurses::Util
          def private_layouts? = false
        end
        std.putstr(('a'..'x').to_a.join, y: 6, x: 0)
        SLAVE.winsize = [7, 20]
        std.putstr('zzzzz')
        show('other library', std)
      end
    RUBY
  end

  it "a terminal that shrinks in the middle of a line that wraps leaves no orphaned half, and the row below stays" do
    # 12 "-" in row 1, one that wraps and cuts the glyphs, 10 more in row 2: the last one falls on the half at (2, 10)
    expect_late([4, 12], <<~RUBY, *%w[line gradient].map { |name| "#{name}: 4x11 |-----------|-----------|WXYZ halves []" })
      colors = { from: Notcurses::Channels.rgb(0, 0, 0, 0, 0, 0), to: Notcurses::Channels.rgb(255, 0, 0, 0, 0, 255) }
      { 'line' => {}, 'gradient' => colors }.each do |name, opts|
        SLAVE.winsize = SIZE
        open_std do |_, std|
          [0, 2].each { |y| std.putstr('漢', y: y, x: 10) }
          std.putstr('WXYZ', y: 3, x: 0)
          LATE << ['ncplane_hline_interp', nil, [4, 11]]
          std.hline('-', 23, y: 1, x: 0, **opts)
          show(name, std)
        end
      end
    RUBY
  end

  it "a terminal that shrinks during a line on the last rows, or during its scroll, does not corrupt the heap (before: glibc abort)" do
    expect_late([4, 12], <<~'RUBY', "line: 4x11 ||-----------|----------- halves []", "scroll: 3x11 halves false", heap: true)
      open_std do |_, std|
        std.putstr('漢', y: 3, x: 10)
        LATE << ['ncplane_hline_interp', nil, [4, 11]]
        std.hline('-', 23, y: 2, x: 0)
        show('line', std)
      end
      SLAVE.winsize = SIZE
      open_std do |_, std|
        4.times { |y| std.putstr('漢' * 6, y: y, x: 0) }
        LATE << ['ncplane_scrollup', nil, [3, 11]]
        std.hline('-', 36, y: 2, x: 0)
        puts "scroll: #{std.dims.join('x')} halves #{(0...3).any? { |y| std.send(:half_at, std.to_ptr, y, 10) == :left }}"
      end
    RUBY
  end

  # A line that wraps is more than one C call: what comes between them.
  it "an error in the middle of a line that wraps: the callback raises after the whole line, a terminal below the margins stops it" do
    script = <<~'RUBY'
      small = ->(*) { SLAVE.winsize = [3, 5] }
      { 'callback' => ->(*) { raise Notcurses::Error, 'from the callback' }, 'margins' => small,
        'both' => ->(*) { small.call && raise(Notcurses::Error, 'from the callback') } }.each do |name, change|
        SLAVE.winsize = [10, 18]
        open_std(margins: [1, 3, 1, 3]) do |nc, std|
          std.create_child(rows: 1, cols: 1).set_resize_callback(&change)
          LATE << ['ncplane_hline_interp', nil, [10, 17]]
          line = try { std.hline('-', 30, y: 0, x: 0) }
          SLAVE.winsize = [10, 17]
          puts "#{name}: #{line[/\A\w+(?:: from the callback)?/]}, then #{try { nc.render }}, #{std.contents.count('-')} cells"
        end
      end
    RUBY
    # the first wrap, after 12 cells, resizes the stdplane from 12 to 11 columns and calls the callback; the second one,
    # after 11 cells in row 1, finds the terminal below the margins. The cut column had one cell
    expect_late([10, 18], script, "callback: Error: from the callback, then ok, 29 cells",
      "margins: TerminalTooSmallError, then ok, 22 cells", "both: Error: from the callback, then ok, 22 cells")
  end

  # The scroll of the primary screen rasterizes before the text. After a SIGWINCH that rasterize refreshes, and resizes
  # the stdplane without a render (render.c:1538-1541).
  it "a terminal that shrinks in the rasterize before a scroll: the text goes to the next row, away from the cut glyph (before: glibc abort)" do
    expect_late([4, 12], <<~RUBY, *%w[putstr putegc putc].map { |name| "#{name}: 4x11 WXYZ|WXYZ|漢漢漢漢漢|a halves []" }, heap: true)
      { 'putstr' => ->(std) { std.putstr('a') }, 'putegc' => ->(std) { std.putegc('a') },
        'putc' => ->(std) { std.putc(Notcurses::Cell.new(egc: 'a')) } }.each do |name, write|
        SLAVE.winsize = SIZE
        open_std(no_alternate_screen: true, no_winch_sighandler: false) do |nc, std|
          3.times { |y| std.putstr('WXYZ', y: y, x: 0) }
          std.putstr('漢' * 6, y: 3, x: 0)
          nc.render
          LATE << ['ncpile_rasterize', nil, [4, 11]]
          write.call(std)
          show(name, std)
        end
      end
    RUBY
  end

  it "a terminal that grows in the rasterize before a scroll does not crash the next rasterize (before: SIGSEGV)" do
    expect_late([4, 12], <<~'RUBY', "scrollup: ok 9x23", "newline: ok 4x23", "wrap: ok 9x23", "line: ok 4x23")
      { 'scrollup' => [->(std) { std.scrollup }, [9, 23]], 'newline' => [->(std) { std.putstr("\n") }, [4, 23]],
        'wrap' => [->(std) { std.putstr('漢') }, [9, 23]],
        'line' => [->(std) { std.hline('-', 30, y: 3, x: 0) }, [4, 23]] }.each do |name, (write, size)|
        SLAVE.winsize = SIZE
        open_std(no_alternate_screen: true, no_winch_sighandler: false) do |nc, std|
          result = Array.new(20) do
            SLAVE.winsize = SIZE
            nc.render
            4.times { |y| std.putstr('漢' * 6, y: y, x: 0) }
            nc.render
            LATE << ['ncpile_rasterize', nil, size]
            try { write.call(std) }
          end
          puts "#{name}: #{result.uniq.join(' ')} #{std.dims.join('x')}"
        end
      end
    RUBY
  end

  # With the cursor past the end of the row the C code runs "\n" as two newlines (notcurses.c:1891 and 1906), and the
  # renders before the scroll can leave it there. "signal" also resizes in the rasterize, "quiet" in the next render.
  it "a terminal that shrinks to the column of the cursor in the scroll of a newline: the text goes down one row (before: two)" do
    rows = {"half" => "4x4 WXYZ|WXYZ|abcd|q", "full" => "4x11 WXYZ|WXYZ|abcdefghijk|q"}
    lines = %w[quiet signal].flat_map { |mode| rows.map { |row, seen| "#{mode} #{row}: #{seen} halves []" } }
    expect_late([4, 12], <<~'RUBY', *lines)
      { 'quiet' => {}, 'signal' => { no_winch_sighandler: false } }.each do |mode, opts|
        { 'half' => ['abcde', [4, 4]], 'full' => ['abcdefghijkl', [4, 11]] }.each do |row, (text, size)|
          SLAVE.winsize = SIZE
          open_std(no_alternate_screen: true, **opts) do |nc, std|
            3.times { |y| std.putstr('WXYZ', y: y, x: 0) }
            std.putstr(text, y: 3, x: 0)
            nc.render
            LATE << ['ncpile_rasterize', nil, size]
            std.putstr("\nq")
            show("#{mode} #{row}", std)
          end
        end
      end
    RUBY
  end

  # Two wrappers of the same stdplane (ICH-448): A (the tracked stdplane) checks
  # the edges at 3x12, B (borrowed) writes the wide glyph at 3x13, then the
  # terminal goes back to 12 columns and cuts the glyph. Before the fix the
  # state of the check belonged only to A, which at 12 columns did not read the
  # edges again: the write of A on the orphaned half erased the first cell of
  # the row below (on the last row it wrote outside the framebuffer).
  def two_wrappers_script(row) = "ROW = #{row}\n" + <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [3, 12]
    STDIN.reopen(slave)
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[1;1R" : "\e[?62;22c") }
      end
    rescue IOError, Errno::EIO
    end
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      std = nc.stdplane
      b = Notcurses::Plane.new(std.to_ptr, owned: false, context: nc, tracked: false)
      std.putstr('WXYZ', y: 2, x: 0)
      slave.winsize = [3, 13]
      nc.refresh
      b.putstr('漢', y: ROW, x: 11)
      slave.winsize = [3, 12]
      nc.refresh
      std.putstr('x', y: ROW, x: 11)
      puts "row 2 #{std.contents(y: 2, rows: 1).inspect}"
    end
    puts 'fine'
  RUBY

  # Start of the scripts with a fake pixel terminal: a 24x80 pty with cells of 8x16 pixels in place of stdin and a
  # thread that answers the graphics queries. The terminal declares sixel in DA1, or with kitty: true declares itself
  # Kitty. The script that follows opens the context on slave.path and can read KITTY.
  def pixel_terminal_script(kitty:) = "KITTY = #{kitty}\n" + <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [24, 80, 640, 384]
    STDIN.reopen(slave)
    replies = {
      "\e[6n" => "\e[5;1R", "\e[c" => KITTY ? "\eP>|kitty(0.36.0)\e\\\e_Gi=1;OK\e\\\e[?62;c" : "\e[?62;4;22c",
      "\e[14t" => "\e[4;384;640t", "\e[18t" => "\e[8;24;80t",
      "\e[?2;1;0S" => "\e[?2;0;640;384S", "\e[?1;1;0S" => "\e[?1;0;256S"
    }
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        data.scan(Regexp.union(replies.keys)) { |q| master.write(replies[q]) }
      end
    rescue IOError, Errno::EIO
    end
  RUBY

  # On a plane with a bitmap ncplane_at_yx_cell always fails (notcurses.c:274-277): the checks of the wide glyphs read
  # the cell as "not a glyph" and the methods work as before (review fix of ICH-450). With kitty: true the fake terminal
  # declares itself Kitty, which frees the buffer of the sprixel sequence after drawing it (kitty.c:1186-1188); after
  # nc.render ncplane_at_yx calls strdup(NULL) (notcurses.c:243): at crashed, and now it raises PlaneError on every
  # plane with a bitmap (ICH-493).
  def bitmap_plane_script(kitty: false) = pixel_terminal_script(kitty: kitty) + <<~'RUBY'
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      puts "pixel #{nc.pixel_support}"
      host = nc.stdplane.create_child(rows: 5, cols: 8)
      rgba = "\xff".b * (64 * 64 * 4)
      bm = Notcurses::Visual.from_rgba(rgba, rows: 64, cols: 64) { |v| v.blit(plane: host, blitter: :pixel, child: true) }
      nc.render if KITTY
      ops = {at: -> { bm.at(y: 0, x: 0) }, contents: -> { bm.contents }, erase_region: -> { bm.erase_region(0, 1, 1, 1) },
             gradient: -> { bm.gradient('g', 0, 0, 0, 0, x: 1, rows: 1, cols: 1) }, polyfill: -> { bm.polyfill('x', y: 0, x: 0) }}
      ops = ops.merge(putstr: -> { bm.putstr('x', y: 0, x: 0) }) if KITTY
      ops.each do |name, op|
        op.call
        puts "#{name} ok"
      rescue Notcurses::Error => e
        puts "#{name} #{e.class}: #{e.message}"
      end
    end
    puts 'fine'
  RUBY

  # Review of ICH-556 (decision of the plan confirmed by the maintainer): on a plane with a bitmap the check of the wide
  # glyphs of polyfill stays the cell-by-cell one, without the copy of the framebuffer. The script counts the reads:
  # glyph_at? reads each cell that has a cell on its right, that is, rows x (columns - 1) cells. Since ICH-669, on a
  # plane with a bitmap the reads are those of fb_half, not of ncplane_at_yx_cell, which fails there.
  def bitmap_polyfill_script = pixel_terminal_script(kitty: false) + <<~'RUBY'
    module CountReads
      READS = [0]
      private

      def fb_half(*args)
        READS[0] += 1
        super
      end
    end
    Notcurses::Plane.prepend(CountReads)
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      host = nc.stdplane.create_child(rows: 5, cols: 8)
      rgba = "\xff".b * (64 * 64 * 4)
      bm = Notcurses::Visual.from_rgba(rgba, rows: 64, cols: 64) { |v| v.blit(plane: host, blitter: :pixel, child: true) }
      CountReads::READS[0] = 0
      filled = bm.polyfill('x', y: 0, x: 0)
      rows, cols = bm.dims
      puts "filled #{filled} reads #{CountReads::READS[0]} rows #{rows} columns #{cols}"
    end
    puts 'fine'
  RUBY

  it "on a plane with a bitmap polyfill checks the wide glyphs cell by cell (review of ICH-556)" do
    out, status, timed_out = run_child(bitmap_polyfill_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(status.exitstatus).to eq(0), out
    filled, reads, rows, cols = out[/filled \d+ reads \d+ rows \d+ columns \d+/].to_s.scan(/\d+/).map(&:to_i)
    expect(filled).to eq(rows * cols), out
    expect(reads).to be >= rows * (cols - 1), out
  end

  # ICH-493 (option A, chosen by the maintainer): at raises PlaneError on every plane with a bitmap, sixel included,
  # like contents; before, it returned the sequence of the sprixel (sixel) or caused a SIGSEGV (kitty after the render).
  it "on a plane with a bitmap at raises PlaneError, and erase_region, gradient and polyfill work as before" do
    out, status, timed_out = run_child(bitmap_plane_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("at Notcurses::PlaneError", "contents Notcurses::PlaneError", "erase_region ok", "gradient ok", "polyfill ok", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-487 (review): the fallback of half_at called ncplane_at_yx also on planes with a bitmap.
  it "on a plane with a kitty bitmap already drawn the writes raise PlaneError (before: SIGSEGV)" do
    out, status, timed_out = run_child(bitmap_plane_script(kitty: true), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("pixel kitty_animated", "at Notcurses::PlaneError", "contents Notcurses::PlaneError",
      "erase_region ok", "gradient ok", "polyfill ok", "putstr Notcurses::PlaneError", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-639 (rule 23): the release of the EGCs of the lost cells reads the framebuffer also on a plane with a bitmap,
  # where the cells are under the sprixel. gradient writes them there too (fill.c:36-41); the resize detaches the bitmap
  # (notcurses.c:875-877), and after that ncplane_putstr_yx writes. Two EGCs of 6 MB in the column that is cut: after
  # the resize two others must fit in the 16 MiB of the pool.
  def bitmap_resize_script(kitty:) = pixel_terminal_script(kitty: kitty) + <<~'RUBY'
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true,
                            loglevel: :error) do |nc|
      puts "pixel #{nc.pixel_support}"
      host = nc.stdplane.create_child(rows: 5, cols: 8)
      rgba = "\xff".b * (64 * 64 * 4)
      bm = Notcurses::Visual.from_rgba(rgba, rows: 64, cols: 64) { |v| v.blit(plane: host, blitter: :pixel, child: true) }
      nc.render if KITTY
      big = ->(c) { "#{c}#{"\u0301" * 3_000_000}" }
      rows, cols = bm.dims
      %w[a b].each_with_index { |c, y| bm.gradient(big.(c), 0, 0, 0, 0, y: y + 1, x: cols - 1, rows: 1, cols: 1) }
      bm.resize(rows, cols - 1)
      free = %w[A B].each_with_index.map { |c, x| Notcurses::FFI.ncplane_putstr_yx(bm.to_ptr, 0, x, big.(c)) }
      puts "columns #{bm.dims[1]} writes #{free.inspect}"
    end
    puts 'fine'
  RUBY

  [false, true].each do |kitty|
    it "on a plane with a #{kitty ? "Kitty" : "sixel"} bitmap the resize releases the EGCs of the lost cells (before: full pool)" do
      out, status, timed_out = run_child(bitmap_resize_script(kitty: kitty), timeout: 60)
      expect(timed_out).to be(false), out
      expect(out).to include(kitty ? "pixel kitty_animated" : "pixel sixel", "columns 7 writes [1, 1]", "fine")
      expect(status.exitstatus).to eq(0), out
    end
  end

  # ICH-760. When an operation detaches the bitmap from a plane, sprixel_hide saves the position of the plane at that
  # moment as the area to redraw (sprite.c:83-93); with sixel a second blit erases the state of the move (sprixel_load,
  # sprite.c:161). So after a move the render does not rewrite the rows that the bitmap covered (limit in the YARD of
  # Plane); resize_marginalized moves last, and rewrites them. The stdplane is full of "x"; the marker says when the
  # reader of the pty has received the whole frame.
  def bitmap_margins_script(kitty:)
    capture = pixel_terminal_script(kitty: kitty).sub("data = master.readpartial(65_536)\n", "\\0      seen << data\n")
    "seen = String.new(encoding: Encoding::BINARY)\n" + capture + <<~'RUBY'
      frame = lambda do |mark, &draw|
        from = seen.bytesize
        draw.call
        slave.write(mark)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
        until seen.byteslice(from..).include?(mark)
          abort "marker #{mark} not received" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
          sleep 0.01
        end
        seen.byteslice(from..)
      end
      rows = ->(out) { out.scan(/\e\[(\d+);\d+H/n).map { |row, *| row.to_i }.uniq }
      Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
        puts "pixel #{nc.pixel_support}"
        24.times { |y| nc.stdplane.putstr('x' * 80, y: y, x: 0) }
        blit = lambda do |plane|
          Notcurses::Visual.from_rgba("\xff".b * (32 * 32 * 4), rows: 32, cols: 32) { |v| v.blit(plane: plane, blitter: :pixel) }
        end
        try = lambda do |name, &steps|
          parent = nc.stdplane.create_child(rows: 12, cols: 30)
          m = parent.create_child(margins: [1, 2, 3, 4])
          blit.call(m)
          m.move(10, 5)
          frame.call("<#{name} 1>") { nc.render }
          covered = Array.new(m.dims.first) { |i| 11 + i }
          steps.call(m, parent)
          drawn = rows.call(frame.call("<#{name} 2>") { nc.render })
          puts "#{name}: rows #{(covered - drawn).empty? ? 'rewritten' : 'not rewritten'}"
          parent.family_destroy
        end
        try.call('resize_marginalized') do |m|
          m.create_child(rows: 1, cols: 1).set_resize_callback { raise 'boom' }
          begin
            m.resize_marginalized
          rescue RuntimeError => e
            puts "#{e.message}, #{m.dims.join('x')} in #{m.yx.join(',')}"
          end
        end
        try.call('move, resize') { |m| m.move(1, 4).resize(8, 24) }
        try.call('move of the parent, resize') { |m, parent| parent.move(3, 0) && m.resize(8, 24) }
        try.call('move, erase') { |m| m.move(1, 4).erase }
        try.call('move, destroy') { |m| m.move(1, 4).family_destroy }
        try.call('move, blit') { |m| blit.call(m.move(1, 4)) }
        blit.call(nc.stdplane.create_child(rows: 4, cols: 8, y: 18, x: 40))
        frame.call('<bitmap>') { nc.render }
        bitmaps = ->(out) { out.scan(KITTY ? /\e_G(?!a=d)/n : /\eP[0-9;]*q/n).empty? ? 'without a bitmap' : 'with the bitmap' }
        out = frame.call('<refresh>') { nc.refresh }
        puts "refresh: #{out.count('x')} cells, #{bitmaps.call(out)}"
        puts "then render: #{bitmaps.call(frame.call('<render>') { nc.render })}"
      end
      puts 'fine'
    RUBY
  end

  [false, true].each do |kitty|
    it "the rows of a #{kitty ? "Kitty" : "sixel"} bitmap are rewritten only if the move is the last step (ICH-760)" do
      out, status, timed_out = run_child(bitmap_margins_script(kitty: kitty), timeout: 60)
      expect(timed_out).to be(false), out
      expect(out.lines(chomp: true)).to eq([kitty ? "pixel kitty_animated" : "pixel sixel",
        "boom, 8x24 in 1,4", "resize_marginalized: rows rewritten", "move, resize: rows not rewritten",
        "move of the parent, resize: rows not rewritten", "move, erase: rows not rewritten",
        "move, destroy: rows not rewritten", "move, blit: rows not rewritten",
        "refresh: 1920 cells, without a bitmap", "then render: with the bitmap", "fine"])
      expect(status.exitstatus).to eq(0), out
    end
  end

  # ICH-669. A :pixel blit on an existing plane does not write cells (ICH-550): the wide glyphs stay in the framebuffer,
  # under the bitmap. braille_blit overwrites them cell by cell (blit.c:1107-1215), but on a plane with a bitmap
  # ncplane_at_yx_cell always fails (notcurses.c:273-277) and the check of the wide glyphs did not see them: a blit 2
  # cells wide in column 1 left orphaned the left half in column 0 and the right half in column 3. The script reads the
  # halves from the private framebuffer, logical row y in physical row (y + logrow) % leny (internal.h:486-495): L left,
  # R right, n narrow cell, . empty cell. The scrolling plane has logrow 1 after scrollup, and erase_region, gradient
  # and polyfill use the same check as the blits.
  def bitmap_braille_script(kitty:) = pixel_terminal_script(kitty: kitty) + <<~'RUBY'
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true,
                            loglevel: :error) do |nc|
      puts "pixel #{nc.pixel_support}"
      ffi = Notcurses::FFI
      read = lambda do |pl, y|
        st = pl.send(:internals, pl.to_ptr)
        cols = st[:lenx]
        row = (y + st[:logrow]) % st[:leny]
        (0...cols).map do |x|
          c = ffi::NcCell.new(st[:fb] + (((row * cols) + x) * ffi::NcCell.size))
          next(c[:gcluster].zero? ? 'R' : 'L') if c[:width] >= 2

          c[:gcluster].zero? ? '.' : 'n'
        end.join
      end
      sprite = ->(pl) { pl.send(:internals, pl.to_ptr)[:sprite].null? ? 'detached' : 'attached' }
      bitmap = lambda do |rows, rows_px, scroll: false, &setup|
        pl = nc.stdplane.create_child(rows: rows, cols: 10, vscroll: scroll)
        setup.call(pl)
        rgba = "\xff".b * (rows_px * 80 * 4)
        Notcurses::Visual.from_rgba(rgba, rows: rows_px, cols: 80) { |v| v.blit(plane: pl, blitter: :pixel, scale: :none) }
        nc.render if KITTY
        pl
      end
      braille = lambda do |pl|
        rgba = "\x80\x80\x80\xff".b * (4 * 4)
        Notcurses::Visual.from_rgba(rgba, rows: 4, cols: 4) { |v| v.blit(plane: pl, blitter: :braille, y: 0, x: 1, scale: :none) }
      end

      pl = bitmap.call(4, 32) { |p| p.putstr('漢字漢字ab', y: 0, x: 0) }
      before = read.call(pl, 0)
      braille.call(pl)
      puts "braille before #{before} after #{read.call(pl, 0)} bitmap #{sprite.call(pl)}"

      # row 1 with the glyphs, then one scroll: logical row 0 is physical row 1
      pl = bitmap.call(2, 32, scroll: true) do |p|
        p.putstr('abcdefghij', y: 0, x: 0)
        p.putstr('漢字漢字ab', y: 1, x: 0)
      end
      pl.scrollup
      logrow = pl.send(:internals, pl.to_ptr)[:logrow]
      before = read.call(pl, 0)
      braille.call(pl)
      puts "scroll logrow #{logrow} before #{before} after #{read.call(pl, 0)} bitmap #{sprite.call(pl)}"

      # the fills over a right half: polyfill from (0, 1) fills all the right halves, cells with EGC ""
      {erase_region: ->(p) { p.erase_region(0, 1, 1, 1) },
       gradient: ->(p) { p.gradient('g', 0, 0, 0, 0, x: 1, rows: 1, cols: 1) },
       polyfill: ->(p) { p.polyfill('x', y: 0, x: 1) }}.each do |name, fill|
        pl = bitmap.call(4, 32) { |p| p.putstr('漢字漢字ab', y: 0, x: 0) }
        fill.call(pl)
        puts "#{name} after #{read.call(pl, 0)} bitmap #{sprite.call(pl)}"
      end
    end
    puts 'fine'
  RUBY

  [false, true].each do |kitty|
    it "on a plane with a #{kitty ? "kitty" : "sixel"} bitmap a :braille blit over half a glyph clears the other half (before: orphaned)" do
      out, status, timed_out = run_child(bitmap_braille_script(kitty: kitty), timeout: 30)
      expect(timed_out).to be(false), out
      expect(out).to include(kitty ? "pixel kitty_animated" : "pixel sixel",
        "braille before LRLRLRLRnn after .nn.LRLRnn bitmap attached",
        "scroll logrow 1 before LRLRLRLRnn after .nn.LRLRnn bitmap attached",
        "erase_region after ..LRLRLRnn bitmap attached", "gradient after .nLRLRLRnn bitmap attached",
        "polyfill after .n.n.n.nnn bitmap attached", "fine")
      # the check no longer asks ncplane_at_yx_cell for the cells, because it rejects them (notcurses.c:273-277)
      expect(out).not_to include("invoked on a sprixel plane")
      expect(status.exitstatus).to eq(0), out
    end
  end

  # ICH-214. On a plane that has scrolled the wrapper straightens the rows with two C resizes before a resize and when
  # autogrow is turned on. A plane with a bitmap stays as it is: the first resize would detach the bitmap
  # (notcurses.c:875-877), and the child would see two resizes.
  def scrolled_bitmap_script = pixel_terminal_script(kitty: false) + <<~'RUBY'
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      puts "pixel #{nc.pixel_support}"
      host = nc.stdplane.create_child(rows: 4, cols: 10, vscroll: true)
      host.putstr("a\nb\nc\nd\ne", y: 0, x: 0) # the plane scrolls: logrow is not 0
      rgba = "\xff".b * (32 * 80 * 4)
      Notcurses::Visual.from_rgba(rgba, rows: 32, cols: 80) { |v| v.blit(plane: host, blitter: :pixel, scale: :none) }
      seen = []
      host.create_child(rows: 1, cols: 1, resize: ->(_) { seen << host.dims })
      puts "logrow #{host.send(:internals, host.to_ptr)[:logrow]}"
      host.autogrow = true
      bitmap = begin
        host.at(y: 0, x: 0)
        'detached'
      rescue Notcurses::PlaneError
        'attached'
      end
      puts "autogrow #{host.autogrow?} bitmap #{bitmap} resize #{seen.size}"
    end
    puts 'fine'
  RUBY

  it "turning on autogrow on a plane with a bitmap that has scrolled does not detach the bitmap" do
    out, status, timed_out = run_child(scrolled_bitmap_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("pixel sixel", "logrow 1", "autogrow true bitmap attached resize 0", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-603. The stdplane scrolls with a bitmap on a child that moves with the text: on the alternate screen a single
  # render draws it in its new place, on the primary one the rows go one at a time, and each render sends it again (cost
  # in the YARD docs of Plane#scrolling=).
  def stdplane_bitmap_script
    capture = pixel_terminal_script(kitty: false).sub("data = master.readpartial(65_536)\n", "\\0      seen << data\n")
    "seen = String.new(encoding: Encoding::BINARY)\n" + capture + <<~'RUBY'
      wait = lambda do |mark|
        slave.write(mark)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
        until seen.include?(mark)
          abort "marker #{mark} not received" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
          sleep 0.01
        end
        seen.index(mark)
      end
      {alternate: {scrolling: true}, primary: {cli_mode: true}}.each do |name, opts|
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true, **opts) do |nc|
          host = nc.stdplane.create_child(rows: 4, cols: 8, y: 10, x: 20)
          bitmap = Notcurses::Visual.from_rgba("\xff".b * (32 * 32 * 4), rows: 32, cols: 32) do |v|
            v.blit(plane: host, blitter: :pixel, child: true)
          end
          nc.render
          from = wait.call("<#{name} 1>")
          nc.stdplane.scrollup(lines: 3)
          to = wait.call("<#{name} 2>")
          puts "#{name}: row #{bitmap.abs_y}, sent #{seen.byteslice(from...to).scan(/\eP[\d;]*q/n).size}"
        end
      end
      puts 'fine'
    RUBY
  end

  it "a scroll of the stdplane by 3 rows sends a sixel bitmap once on the alternate screen, once per row on the primary one" do
    out, status, timed_out = run_child(stdplane_bitmap_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("alternate: row 7, sent 1", "primary: row 7, sent 3", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-550. A :pixel blit on an existing plane does not write cells, and after the blit ncplane_at_yx_cell fails on
  # every cell (notcurses.c:274-277): the check of the wide glyphs of ICH-486 took them as half covered and cleared only
  # the left half. The resize and the two renders remove the bitmap: the cells can be read again.
  def pixel_over_glyphs_script = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [24, 80, 640, 384]
    STDIN.reopen(slave)
    replies = {
      "\e[6n" => "\e[5;1R", "\e[c" => "\e[?62;4;22c", "\e[14t" => "\e[4;384;640t", "\e[18t" => "\e[8;24;80t",
      "\e[?2;1;0S" => "\e[?2;0;640;384S", "\e[?1;1;0S" => "\e[?1;0;256S"
    }
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        data.scan(Regexp.union(replies.keys)) { |q| master.write(replies[q]) }
      end
    rescue IOError, Errno::EIO
    end
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      puts "pixel #{nc.pixel_support}"
      ffi = Notcurses::FFI
      pl = nc.stdplane.create_child(rows: 4, cols: 10)
      pl.putstr('漢字ab', y: 0, x: 0)
      pl.putstr('VWXYZ', y: 1, x: 0)
      rgba = "\xff".b * (32 * 80 * 4)
      Notcurses::Visual.from_rgba(rgba, rows: 32, cols: 80) { |v| v.blit(plane: pl, blitter: :pixel, scale: :none) }
      nc.render
      pl.resize(2, 7)
      2.times { nc.render }
      halves = (0...6).map do |x|
        cell = ffi::NcCell.new
        next :unreadable if ffi.ncplane_at_yx_cell(pl.to_ptr, 0, x, cell).negative?

        half = if ffi.nccell_wide_left_p(cell) then :left
               elsif ffi.nccell_wide_right_p(cell) then :right
               else :none
               end
        ffi.nccell_release(pl.to_ptr, cell)
        half
      end
      puts "row 0 #{halves.join(' ')}"
      # over an orphaned right half in column 3 the C code would also erase cell 4 (notcurses.c:1959-1965)
      pl.putstr('中', y: 0, x: 2)
      puts "wide write #{pl.contents(y: 0, rows: 1) == '漢中ab'} #{pl.contents(y: 1, rows: 1) == 'VWXYZ'}"
    end
    puts 'fine'
  RUBY

  it "a :pixel blit over wide glyphs leaves them whole (before: orphaned right halves, once the bitmap was removed)" do
    out, status, timed_out = run_child(pixel_over_glyphs_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("pixel sixel", "row 0 left right left right none none", "wide write true true", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-561. After a :pixel blit the C code shrinks the plane to the sprixel and keeps the origin (ncplane_resize in
  # ncvisual_render_pixels, visual.c:1127): a wide glyph across the new edge loses its right half, and the left half
  # stays orphaned in the last column. Each case draws three rows of wide glyphs on a 4x10 plane, does the blit, removes
  # the bitmap (a resize and two renders) and prints the halves of each row: L left, R right, . other. On a plane that
  # has scrolled the resize moves the rows (notcurses.c:976-994); with y: :top the C code did so too, because it used
  # the enum as an offset: since the fix of ICH-636 the top case is equal to base; the second blit finds the cells
  # unreadable (notcurses.c:279-283); on a 1x1 plane ncplane_erase_region would remove the bitmap (notcurses.c,
  # ncplane_erase); a child callback that raises leaves the plane shrunk and without a bitmap.
  def pixel_cut_glyphs_script(kitty: false) = pixel_terminal_script(kitty: kitty) + <<~'RUBY'
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true,
                            loglevel: :error) do |nc|
      puts "pixel #{nc.pixel_support}"
      ffi = Notcurses::FFI
      read = lambda do |pl, rows, cols|
        (0...rows).map do |y|
          (0...cols).map do |x|
            cell = ffi::NcCell.new
            next '?' if ffi.ncplane_at_yx_cell(pl.to_ptr, y, x, cell).negative?

            half = if ffi.nccell_wide_left_p(cell) then 'L'
                   elsif ffi.nccell_wide_right_p(cell) then 'R'
                   else '.'
                   end
            ffi.nccell_release(pl.to_ptr, cell)
            half
          end.join
        end.join(' ')
      end
      unveil = lambda do |pl, rows, cols| # removes the bitmap: the cells can be read again
        nc.render
        pl.resize(rows, cols)
        2.times { nc.render }
        read.call(pl, rows, cols)
      end
      fill = lambda do |pl|
        pl.putstr('漢字ab', y: 0, x: 0)
        pl.putstr('A漢字B', y: 1, x: 0)
        pl.putstr('CD漢字', y: 2, x: 0)
      end
      blit = lambda do |pl, rows, cols, **opts|
        Notcurses::Visual.from_rgba("\xff".b * (rows * cols * 4), rows: rows, cols: cols) do |v|
          v.blit(plane: pl, blitter: :pixel, scale: :none, **opts)
        end
      end
      widen = lambda do |pl, failing| # child whose callback, only once, takes the parent to 5 columns
        once = true
        callback = lambda do |_child|
          next unless once

          once = false
          pl.resize(pl.dim_y, 5)
          raise 'boom' if failing
        end
        pl.create_child(rows: 1, cols: 1, resize: callback)
      end
      bitmap = lambda do |pl| # at raises PlaneError only on a plane with a bitmap (ICH-493)
        pl.at(y: 0, x: 0)
        false
      rescue Notcurses::PlaneError
        true
      end
      cases = {
        'base' => lambda do |pl|
          blit.call(pl, 32, 24)
          halves = unveil.call(pl, 3, 5)
          pl.putstr('中', y: 0, x: 2) # next to column 2, where the orphaned half was left
          "#{halves} write #{pl.contents(y: 0, rows: 1).inspect} #{pl.contents(y: 1, rows: 1).inspect}"
        end,
        'top' => lambda do |pl|
          blit.call(pl, 32, 24, y: :top)
          unveil.call(pl, 3, 5)
        end,
        'scroll' => lambda do |pl|
          pl.erase
          pl.scrolling = true
          pl.putstr("x\ny\nz\nw\nq\nr", y: 0, x: 0) # the plane scrolls: logrow is not 0
          pl.scrolling = false
          pl.erase_region(0, 0, 4, 9)
          fill.call(pl)
          blit.call(pl, 32, 24)
          unveil.call(pl, 3, 5)
        end,
        'second' => lambda do |pl|
          blit.call(pl, 32, 40)
          nc.render
          blit.call(pl, 32, 24)
          unveil.call(pl, 3, 5)
        end,
        'one' => lambda do |pl|
          blit.call(pl, 12, 8)
          "bitmap #{bitmap.call(pl)} #{unveil.call(pl, 1, 3)}"
        end,
        'blit_rgba' => lambda do |pl|
          Notcurses::Visual.blit_rgba("\xff".b * (32 * 24 * 4), plane: pl, rows: 32, cols: 24, blitter: :pixel)
          "bitmap #{bitmap.call(pl)} #{unveil.call(pl, 3, 5)}"
        end,
        'callback' => lambda do |pl|
          pl.create_child(rows: 1, cols: 1, resize: ->(_p) { raise 'boom' })
          error = begin
            blit.call(pl, 32, 24)
            'no error'
          rescue RuntimeError => e
            e.message
          end
          "#{error} #{pl.dims.inspect} #{read.call(pl, *pl.dims)}"
        end,
        # Review of PR #56: the callback of a child widens again the plane that the blit has just shrunk, and the cut
        # half is no longer in the last column when the blit returns.
        'widens' => lambda do |pl|
          widen.call(pl, false)
          blit.call(pl, 32, 24)
          unveil.call(pl, 3, 6)
        end,
        'widens and raises' => lambda do |pl|
          widen.call(pl, true)
          error = begin
            blit.call(pl, 32, 24)
            'no error'
          rescue RuntimeError => e
            e.message
          end
          "#{error} #{pl.dims.inspect} #{read.call(pl, *pl.dims)}"
        end
      }
      cases.each do |name, body|
        pl = nc.stdplane.create_child(rows: 4, cols: 10, y: 6, x: 0)
        fill.call(pl)
        puts "#{name}: #{body.call(pl)}"
      ensure
        pl&.family_destroy
        nc.render
      end
    end
    puts 'fine'
  RUBY

  # Before the fix: "base: LRL.. .LR.. ..L..", "top: .LR.. ..L.. .....", "scroll: .LR.. ..L.. LRL..",
  # "second: LRL.. .LR.. ..L..", "one: bitmap true L..", "callback: boom [3, 3] LRL .LR ..L"; blit_rgba like base. The
  # wide write next to column 2 already left the next row unchanged: it stays as a check. Before the review fix:
  # "widens: LRL... .LR... ..L...", "widens and raises: boom [3, 5] LRL.. .LR.. ..L..". The bitmap of 32 pixels is 3
  # rows high with sixel (36 pixels: multiples of 6) and 2 with Kitty: the rows that remain in the scroll, callback and
  # "widens and raises" cases change.
  def expect_no_cut_glyphs(out, scroll:, callback:, widened:)
    expect(out).to include("base: LR... .LR.. ..... write \"漢中\" \"A漢\"\n", "top: LR... .LR.. .....\n",
      "scroll: #{scroll}\n", "second: LR... .LR.. .....\n",
      "one: bitmap true ...\n", "blit_rgba: bitmap true LR... .LR.. .....\n",
      "callback: boom #{callback}\n", "widens: LR.... .LR... ......\n",
      "widens and raises: boom #{widened}\n", "fine\n")
    expect(out).not_to include("invoked on a sprixel plane")
  end

  it "a :pixel blit that narrows the plane does not leave the left half of a cut wide glyph (sixel)" do
    out, status, timed_out = run_child(pixel_cut_glyphs_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("pixel sixel")
    expect_no_cut_glyphs(out, scroll: ".LR.. ..... LR...", callback: "[3, 3] LR. .LR ...",
      widened: "[3, 5] LR... .LR.. .....")
    expect(status.exitstatus).to eq(0), out
  end

  it "a :pixel blit that narrows the plane does not leave the left half of a cut wide glyph (kitty)" do
    out, status, timed_out = run_child(pixel_cut_glyphs_script(kitty: true), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("pixel kitty_animated")
    expect_no_cut_glyphs(out, scroll: "..... LR... .LR..", callback: "[2, 3] LR. .LR", widened: "[2, 5] LR... .LR..")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-636. With :pixel on an existing plane the C code uses the enum of :top and :left (1) as an offset, and computes
  # :center, :bottom and :right on the parent but applies them from the position of the plane (visual.c:1098-1127,
  # notcurses.c:953); on the y axis the resize discards the first rows. The wrapper aligns the image inside the area
  # that the plane had before the blit: with scale: :none and the same bitmap in cells the plane ends up where child:
  # true puts the child (the "boundary" case shows where this does not hold with sixel). Each case prints "like child"
  # if the position matches, and the rows of the plane once the bitmap is removed. Before the fix (sixel):
  # "top: yx [7, 3] child [0, 0] 1AB|2jk||", "center: yx [15, 3] child [0, 0] |||",
  # "bottom: yx [24, 3] child [1, 0] |||", "right: yx [6, 60] child [0, 7] 0ab|1AB|2jk|"; a child whose callback raises
  # left the plane at [24, 3].
  def pixel_align_script(kitty: false)
    video = File.expand_path("../fixtures/visual/frames.mkv", __dir__)
    "VIDEO = #{video.dump}\n" + pixel_terminal_script(kitty: kitty) + <<~'RUBY'
      Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true,
                              loglevel: :error) do |nc|
        puts "pixel #{nc.pixel_support}"
        parent = nc.stdplane.create_child(rows: 20, cols: 60, y: 2, x: 4)
        image = ->(&blk) { Notcurses::Visual.from_rgba("\xff".b * (32 * 24 * 4), rows: 32, cols: 24, &blk) }
        fresh = lambda do
          pl = parent.create_child(rows: 4, cols: 10, y: 6, x: 3)
          %w[0abcdefghi 1ABCDEFGHI 2jklmnopqr 3JKLMNOPQR].each_with_index { |s, i| pl.putstr(s, y: i, x: 0) }
          pl
        end
        unveil = lambda do |pl| # removes the bitmap and reads the rows
          nc.render
          pl.resize(4, 10)
          2.times { nc.render }
          (0...4).map { |y| pl.contents(y: y, rows: 1) }.join('|')
        end
        child_yx = lambda do |opts| # where child: true puts the child inside a plane like the one of the case
          host = fresh.call
          image.call { |v| v.blit(plane: host, blitter: :pixel, scale: :none, child: true, **opts).yx }
        ensure
          host&.family_destroy
        end
        place = lambda do |pl, opts| # "like child", or the two positions
          want = child_yx.call(opts)
          yx = pl.yx
          yx == [6 + want[0], 3 + want[1]] ? 'like child' : "yx #{yx.inspect} child #{want.inspect}"
        end
        { 'base' => {}, 'top' => {y: :top}, 'left' => {x: :left}, 'top left' => {y: :top, x: :left},
          'center' => {y: :center}, 'bottom' => {y: :bottom}, 'xcenter' => {x: :center}, 'right' => {x: :right},
          'bottom right' => {y: :bottom, x: :right} }.each do |name, opts|
          pl = fresh.call
          image.call { |v| v.blit(plane: pl, blitter: :pixel, scale: :none, **opts) }
          puts "#{name}: #{place.call(pl, opts)} #{unveil.call(pl)}"
        ensure
          pl&.family_destroy
        end
        pl = fresh.call
        Notcurses::Visual.blit_rgba("\xff".b * (32 * 24 * 4), plane: pl, rows: 32, cols: 24, blitter: :pixel,
                                    y: :bottom, x: :center)
        puts "blit_rgba: #{place.call(pl, {y: :bottom, x: :center})} #{unveil.call(pl)}"
        pl.family_destroy
        pl = fresh.call
        kid = pl.create_child(rows: 1, cols: 1, y: 1, x: 2)
        image.call { |v| v.blit(plane: pl, blitter: :pixel, scale: :none, y: :bottom, x: :right) }
        puts "child: #{place.call(pl, {y: :bottom, x: :right})} relative #{kid.yx.inspect} " \
             "absolute #{kid.abs_yx == pl.abs_yx.zip([1, 2]).map(&:sum)}"
        pl.family_destroy
        # the resize callback of a child raises: the C code has already shrunk the plane and returns NULL
        pl = fresh.call
        pl.create_child(rows: 1, cols: 1, resize: ->(_p) { raise 'boom' })
        error = begin
          image.call { |v| v.blit(plane: pl, blitter: :pixel, scale: :none, y: :bottom, x: :right) }
          'no error'
        rescue RuntimeError => e
          e.message
        end
        puts "raises: #{error} yx #{pl.yx.inspect}"
        pl.family_destroy
        # the callback of a child widens the plane again during the blit: the plane stays inside its area
        pl = fresh.call
        once = true
        pl.create_child(rows: 1, cols: 1, resize: lambda do |_p|
          next unless once

          once = false
          pl.resize(pl.dim_y, 5)
        end)
        image.call { |v| v.blit(plane: pl, blitter: :pixel, scale: :none, y: :bottom, x: :right) }
        (y, x), (rows, cols) = pl.yx, pl.dims
        puts "widens: inside #{y >= 6 && x >= 3 && y + rows <= 10 && x + cols <= 13} dims #{[rows, cols].inspect}"
        pl.family_destroy
        # the callback of a child moves the plane during the blit: on the symbolic axes the previous area counts, on the
        # numeric ones the move stays (review of PR #80: the offset was added to the new position, and the bitmap went
        # outside the area)
        mover = lambda do |pl, y, x| # child whose callback, only once, moves pl to (y, x)
          once = true
          pl.create_child(rows: 1, cols: 1, resize: lambda do |_p|
            next unless once

            once = false
            pl.move(y, x)
          end)
        end
        pl = fresh.call
        mover.call(pl, 7, 7)
        image.call { |v| v.blit(plane: pl, blitter: :pixel, scale: :none, y: :bottom, x: :right) }
        puts "moves in the callback: #{place.call(pl, {y: :bottom, x: :right})}"
        pl.family_destroy
        pl = fresh.call
        mover.call(pl, 7, 7)
        image.call { |v| v.blit(plane: pl, blitter: :pixel, scale: :none, y: :bottom, x: 0) }
        puts "moves in the callback, numeric x: yx #{pl.yx.inspect}"
        pl.family_destroy
        # boundary (review of PR #80): with sixel the bitmap of child: true is rounded to the band of 6 pixels
        # (visual.c:187) and can be taller than the plane, the one on the existing plane cannot (visual.c:377)
        edge = lambda do |child|
          pl = parent.create_child(rows: 2, cols: 10, y: 6, x: 3)
          Notcurses::Visual.from_rgba("\xff".b * (31 * 24 * 4), rows: 31, cols: 24) do |v|
            drawn = v.blit(plane: pl, blitter: :pixel, scale: :none, child: child, y: :bottom, x: :right)
            [drawn.yx, drawn.dims]
          end
        ensure
          pl&.family_destroy
        end
        puts "boundary: plane #{edge.call(false).inspect} child #{edge.call(true).inspect}"
        # the YARD: the area is the one at the time of the blit, and the C code rejects a numeric y: other than 0
        pl = fresh.call
        again = 2.times.map do
          image.call { |v| v.blit(plane: pl, blitter: :pixel, scale: :none, y: :bottom) }
          yx = pl.yx
          nc.render
          pl.resize(4, 10)
          yx
        end
        numeric = begin
          image.call { |v| v.blit(plane: pl, blitter: :pixel, scale: :none, y: 1) }
          'no error'
        rescue Notcurses::VisualError
          'VisualError'
        end
        puts "again: #{again.inspect} numeric #{numeric}"
        pl.family_destroy
        pl = fresh.call
        Notcurses::Visual.from_rgba("\xff".b * (4 * 4 * 4), rows: 4, cols: 4) do |v|
          v.blit(plane: pl, blitter: :half, scale: :none, y: :bottom, x: :right)
        end
        puts "half: yx #{pl.yx.inspect} dims #{pl.dims.inspect}"
        pl.family_destroy
        # stream: every frame is aligned, and the move that the block does between two frames stays
        { 'stream top' => {y: :top}, 'stream center' => {y: :center} }.each do |name, opts|
          pl = parent.create_child(rows: 12, cols: 10, y: 3, x: 3)
          seen = []
          film = Notcurses::Visual.from_file(VIDEO)
          film.stream(plane: pl, blitter: :pixel, scale: :none, timescale: 0.01, **opts) do |p, _|
            seen << p.yx
            p.move_rel(0, 1)
            nil
          end
          film.close
          puts "#{name}: #{seen.inspect}"
        ensure
          pl&.family_destroy
        end
        # second review of PR #80: also in the stream, a move by the callback inside the frame does not count on the
        # symbolic axes (the plane ended up at [16, 3], outside the area 3..14)
        pl = parent.create_child(rows: 12, cols: 10, y: 3, x: 3)
        mover.call(pl, 5, 3)
        seen = []
        film = Notcurses::Visual.from_file(VIDEO)
        film.stream(plane: pl, blitter: :pixel, scale: :none, timescale: 0.01, y: :bottom) do |p, _|
          seen << p.yx
          nil
        end
        film.close
        puts "stream callback: #{seen.inspect}"
        pl.family_destroy
      end
      puts 'fine'
    RUBY
  end

  def expect_pixel_align(out, rows:, kept:, again:, edge:, numeric_x:)
    ["base", "top", "left", "top left", "center", "bottom", "xcenter", "right", "bottom right", "blit_rgba"].each do |name|
      expect(out).to include("#{name}: like child #{rows}\n")
    end
    expect(out).to include("child: like child relative [1, 2] absolute true\n", "raises: boom yx [6, 3]\n", "widens: inside true",
      "again: #{again} numeric VisualError\n", "moves in the callback: like child\n", "boundary: #{edge}\n",
      "moves in the callback, numeric x: yx #{numeric_x}\n", "stream callback: [[14, 3], [14, 3], [14, 3], [14, 3]]\n",
      "half: yx [6, 3] dims [4, 10]\n", "stream top: [[3, 3], [3, 4], [3, 5], [3, 6]]\n",
      "stream center: #{kept}\n", "fine\n")
  end

  it "a :pixel blit with symbolic y: and x: aligns the image inside the area of the plane (sixel)" do
    out, status, timed_out = run_child(pixel_align_script, timeout: 40)
    expect(timed_out).to be(false), out
    expect(out).to include("pixel sixel")
    expect_pixel_align(out, rows: "0ab|1AB|2jk|", kept: "[[8, 3], [8, 4], [8, 5], [8, 6]]",
      again: "[[7, 3], [8, 3]]", edge: "plane [[6, 10], [2, 3]] child [[-1, 7], [3, 3]]",
      numeric_x: "[7, 7]")
    expect(status.exitstatus).to eq(0), out
  end

  it "a :pixel blit with symbolic y: and x: aligns the image inside the area of the plane (kitty)" do
    out, status, timed_out = run_child(pixel_align_script(kitty: true), timeout: 40)
    expect(timed_out).to be(false), out
    expect(out).to include("pixel kitty_animated")
    expect_pixel_align(out, rows: "0ab|1AB||", kept: "[[8, 3], [8, 4], [8, 5], [8, 6]]",
      again: "[[8, 3], [10, 3]]", edge: "plane [[6, 10], [2, 3]] child [[0, 7], [2, 3]]",
      numeric_x: "[8, 7]")
    expect(status.exitstatus).to eq(0), out
  end

  # Review of PR #29 (ICH-486, ICH-549): with xterm-256color :quad, :sextant and :octant degrade to :half, and the
  # matrix of visual_spec.rb does not exercise them. The fake terminal presents itself as foot (XTVERSION): notcurses
  # turns on the three blitters, and no_degrade: true makes the blit fail if the blitter is not there.
  def foot_blitters_script(mutate: false) = "MUTATE = #{mutate}\n" + <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    if MUTATE # without the check of the wide glyphs: the spec must fail
      Notcurses::Plane.prepend(Module.new { def keeping_glyphs_whole(*, **) = yield })
    end
    master, slave = PTY.open
    slave.winsize = [24, 80, 640, 384]
    STDIN.reopen(slave)
    replies = { "\e[6n" => "\e[5;1R", "\e[c" => "\eP>|foot(1.20.0)\e\\\e[?62;22c" }
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        data.scan(Regexp.union(replies.keys)) { |q| master.write(replies[q]) }
      end
    rescue IOError, Errno::EIO
    end
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      red = [255, 0, 0, 255].pack('C*')
      blits = {
        blit_rgba: ->(p, b, x) { Notcurses::Visual.blit_rgba(red, plane: p, rows: 1, cols: 1, blitter: b, no_degrade: true, y: 0, x: x) },
        blit: ->(p, b, x) { Notcurses::Visual.from_rgba(red, rows: 1, cols: 1) { |v| v.blit(plane: p, blitter: b, no_degrade: true, y: 0, x: x) } }
      }
      blits.each do |name, blit|
        %i[quad sextant octant].product([2, 3]).each do |b, x|
          nc.stdplane.create_child(rows: 2, cols: 4) do |p|
            p.putstr('ab漢', y: 0, x: 0)
            p.putstr('WXYZ', y: 1, x: 0)
            blit.call(p, b, x)
            other = p.at(y: 0, x: x == 2 ? 3 : 2).egc
            p.putstr('中', y: 0, x: 2)
            puts "#{name} #{b} x=#{x}: #{other.inspect} #{p.contents(y: 1, rows: 1)}"
          end
        end
      end
    end
    puts 'fine'
  RUBY

  it ":quad, :sextant and :octant over half of a wide glyph leave the other half empty (foot terminal)" do
    out, status, timed_out = run_child(foot_blitters_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(status.exitstatus).to eq(0), out
    lines = out.lines.grep(/x=/)
    expect(lines.size).to eq(12), out
    expect(lines).to all(end_with(": \"\" WXYZ\n"))
    # the spec fails without the check: otherwise it would not protect anything
    mutated, = run_child(foot_blitters_script(mutate: true), timeout: 30)
    expect(mutated.lines.grep(/x=/).grep_v(/: "" WXYZ$/)).not_to be_empty
  end

  it "the check of the edges applies to the C plane: a glyph written by a second wrapper and then cut does not break the row below" do
    out, status, timed_out = run_child(two_wrappers_script(1), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include('row 2 "WXYZ"', "fine")
    expect(status.exitstatus).to eq(0), out
  end

  it "the glyph cut on the last row, written by a second wrapper, does not corrupt the heap (before: glibc abort)" do
    skip "needs libc_malloc_debug from glibc" unless File.exist?("/usr/lib/libc_malloc_debug.so.0")
    env = {"LD_PRELOAD" => "/usr/lib/libc_malloc_debug.so.0", "MALLOC_CHECK_" => "3"}
    out, status, timed_out = run_child(two_wrappers_script(2), timeout: 30, env: env)
    expect(timed_out).to be(false), out
    expect(out).to include("fine")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-222: with output: on a file Direct#close points fd 1 to /dev/null during ncdirect_stop. Here fd 1 is the
  # terminal (open for reading and writing), as in an interactive shell. The text that the terminal receives between
  # "mark" and "fine" is the output of the stop: no reset from the C code, and after the stop stdout is the terminal
  # again.
  def direct_stop_tty_script(out) = "OUT = #{out.dump}\n" + <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    master, slave = PTY.open
    slave.winsize = [24, 80]
    STDIN.reopen(slave)
    STDOUT.reopen(slave)
    STDOUT.sync = true
    seen = String.new(encoding: Encoding::BINARY)
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        seen << data
        data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[1;1R" : "\e[?62;22c") }
      end
    rescue IOError, Errno::EIO
    end
    d = Notcurses::Direct.new(output: OUT, termtype: 'xterm-256color')
    STDOUT.write("mark\n")
    d.close
    STDOUT.write("fine\n")
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
    # the pty writes "\r\n" instead of "\n" (ONLCR)
    sleep 0.01 until seen.include?('fine') || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    abort 'stdout not restored: the terminal did not receive "fine" after the stop' unless seen.include?('fine')
    STDERR.puts "stop #{seen[/mark\r?\n(.*)fine/m, 1].inspect}"
  RUBY

  it "Direct#close with output: on a file and stdout on the terminal does not write the reset to the terminal (before: SIGSEGV)" do
    Dir.mktmpdir do |dir|
      out, status, timed_out = run_child(direct_stop_tty_script(File.join(dir, "out")), timeout: 20)
      expect(timed_out).to be(false), "child process hung:\n#{out}"
      expect(status.exitstatus).to eq(0), out
      expect(out).to match(/^stop "/)
      expect(out).not_to include('\e[39;49m')
    end
  end

  # ICH-610: notcurses sets fd 0 to O_NONBLOCK (in.c:1973). In a terminal fds 0 and 1 come from the same open and share
  # the flag: with output: nil the stdio writes of Direct received EAGAIN on a slow terminal, and a putstr of 64 KB
  # raised DirectError when 11-30 KB had arrived. The terminal is a pty read at 100 KB/s by the rspec process
  # (SlowTerminal). The child reports on stderr, because its stdout is the pty. NC_MODE:
  # - reopen: the wrapper reopens the tty of stdout with an open of its own;
  # - devtty: stdin and stdout opened from /dev/tty (the pty is the controlling terminal), which the wrapper does not
  #   reopen: it turns O_NONBLOCK off after the init. It tests the fallback even when run as root, which would reopen a
  #   tty with its permissions removed;
  # - redirect: after the init stdout goes to a file (NC_FILE): Direct stays on the terminal, and the reset of the C
  #   stop does not end up in the file;
  # - fork: text not flushed before a fork, like direct_fork_script but with output: nil on the tty.
  def direct_shared_tty_script = <<~'RUBY'
    require 'fcntl'
    require 'notcurses'
    mode = ENV.fetch('NC_MODE')
    tty = File.open(ENV.fetch('NC_TTY'), File::RDWR)
    if mode == 'devtty'
      Process.setsid
      tty.ioctl(0x540E, 0) # TIOCSCTTY (Linux): the pty becomes the controlling terminal
      tty.close
      tty = File.open('/dev/tty', File::RDWR)
    end
    STDIN.reopen(tty)
    STDOUT.reopen(tty) # fds 0 and 1 from the same open, as in a terminal
    tty.close
    STDOUT.sync = true
    def nonblock?(fd) = IO.for_fd(fd, autoclose: false).fcntl(Fcntl::F_GETFL).anybits?(Fcntl::O_NONBLOCK)
    def fds = Dir.children('/proc/self/fd').size
    stdin = IO.for_fd(0, autoclose: false)
    flags = stdin.fcntl(Fcntl::F_GETFL)
    stdin.fcntl(Fcntl::F_SETFL, flags | Fcntl::O_NONBLOCK)
    shared = nonblock?(1)
    stdin.fcntl(Fcntl::F_SETFL, flags)
    abort 'precondition: fds 0 and 1 do not share the open file' unless shared

    before = fds
    d = Notcurses::Direct.new(termtype: 'xterm-256color')
    STDERR.puts "fd 1 nonblocking #{nonblock?(1)}"
    case mode
    when 'fork'
      d.putstr('PENDING_TOKEN')
      pid = fork
      exit if pid.nil? # at exit libc flushes the stdio buffers copied from the parent
      Process.wait(pid)
    when 'redirect'
      File.open(ENV.fetch('NC_FILE'), 'w') { |file| STDOUT.reopen(file) }
      d.putstr("AFTER_REDIRECT\n").flush
    else
      d.putstr('x' * 65_536).flush
      STDERR.puts 'putstr ok'
    end
    d.close
    STDERR.puts "fds before #{before} after #{fds}, fd 1 nonblocking after close #{nonblock?(1)}"
    STDOUT.write("RUBY_AFTER_CLOSE\n")
  RUBY

  # @return [Array(String, String)] the output of the child and the bytes read by the terminal
  def run_direct_shared_tty(mode, env: {})
    skip "/proc and TIOCSCTTY: Linux only" unless RUBY_PLATFORM.include?("linux")

    terminal = SlowTerminal.new(100_000)
    env = env.merge("NC_TTY" => terminal.path, "NC_MODE" => mode)
    out, status, timed_out = run_child(direct_shared_tty_script, timeout: 30, env:)
    log = terminal.drain
    expect(timed_out).to be(false), "child process hung:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out[/fds before (\d+)/, 1]).to eq(out[/after (\d+)/, 1]), "fds left open after close:\n#{out}"
    # the stop of notcurses puts back the flag from before the init (in.c:2663):
    # off
    expect(out).to include("fd 1 nonblocking after close false")
    [out, log]
  ensure
    terminal&.close
  end

  # The whole text, then the reset of the C stop (OP and SGR0, notcurses.c:60-70): with output: nil fd 1 stays on the
  # terminal during the stop. Then the stdout of Ruby, still on the terminal.
  def expect_text_then_reset(log)
    expect(log.scan(/x{10,}/).sum(&:size)).to eq(65_536)
    reset = log.index("\e[39;49m\e(B\e[m", log.rindex("x"))
    expect(reset).not_to be_nil, "the reset of the stop did not reach the terminal after the text:\n#{log[-300..].inspect}"
    expect(log.index("RUBY_AFTER_CLOSE", reset)).not_to be_nil
  end

  it "Direct with output: nil and a stdout that shares the open file of stdin writes 64 KB to a slow terminal" do
    out, log = run_direct_shared_tty("reopen")
    # the shared fd 1 stays nonblocking: Direct writes to an open of the terminal of its own
    expect(out).to include("fd 1 nonblocking true", "putstr ok")
    expect_text_then_reset(log)
  end

  it "Direct with output: nil turns O_NONBLOCK of the shared fd 1 off when it cannot reopen the terminal" do
    out, log = run_direct_shared_tty("devtty")
    expect(out).to include("fd 1 nonblocking false", "putstr ok")
    expect_text_then_reset(log)
  end

  it "Direct with output: nil stays on the terminal after a reopen of stdout, and the stop does not write the reset to the file" do
    Dir.mktmpdir do |dir|
      file = File.join(dir, "out")
      _, log = run_direct_shared_tty("redirect", env: {"NC_FILE" => file})
      expect(log).to include("AFTER_REDIRECT")
      expect(File.binread(file)).to eq("RUBY_AFTER_CLOSE\n")
    end
  end

  it "the text of Direct with output: nil on the terminal, not flushed before a fork, arrives only once" do
    _, log = run_direct_shared_tty("fork")
    expect(log.scan("PENDING_TOKEN").size).to eq(1)
  end

  # ICH-628: with output: nil Util.save_init_tty borrows IO.for_fd(1). On Ruby 3.1-3.4 an IO#close of that IO, even if
  # fd 1 stays open, interrupts the operations of the other threads on fd 1 with IOError (stream closed in another
  # thread). The init thread closed it after the return of new, while the program writes to $stdout; save_init_tty
  # closed it during new when fd 1 is not a terminal. With $stdout not sync, on Ruby 3.1 the error is rare: the scripts
  # use STDOUT.sync = true. Ruby 4.0 notifies only the code that uses the same IO object.
  def init_fd1_tty_script = <<~'RUBY'
    require 'notcurses'
    tty = File.open(ENV.fetch('NC_TTY'), File::RDWR)
    STDIN.reopen(tty)
    STDOUT.reopen(tty)
    tty.close
    STDOUT.sync = true
    [[Notcurses::Direct, {}], [Notcurses::Context, { suppress_banners: true }]].each do |klass, opts|
      name = klass.name.split('::').last
      3.times do |round|
        obj = klass.new(termtype: 'xterm-256color', **opts)
        begin
          STDOUT.write('y' * 65_536) # right after new: the init thread is still finishing
          STDERR.puts "#{name} #{round} ok"
        rescue IOError => e
          STDERR.puts "#{name} #{round} IOError: #{e.message}"
        ensure
          obj.close
        end
      end
    end
  RUBY

  it "after new with output: nil on the terminal the program writes to $stdout without IOError (Direct and Context)" do
    terminal = SlowTerminal.new(100_000)
    out, status, timed_out = run_child(init_fd1_tty_script, timeout: 60, env: {"NC_TTY" => terminal.path})
    terminal.drain
    expect(timed_out).to be(false), "child process hung:\n#{out}"
    expect(out).not_to include("IOError")
    expect(status.exitstatus).to eq(0), out
    expect(out.scan(/^(?:Direct|Context) \d ok$/).size).to eq(6), out
  ensure
    terminal&.close
  end

  # Stdout is a pipe of the child. A writer sends more bytes than the buffer of the pipe holds and keeps waiting on fd
  # 1; Direct.new starts only when the writer is stopped, and the pipe is drained only after new, before close. Without
  # a controlling terminal (setsid) notcurses does not open /dev/tty (fd.c:469-470) and does not query the terminal of
  # whoever runs the suite. Only Direct, as in the criterion of the issue: with the pipe full, an init that writes to
  # stdout would wait for the reader.
  def init_fd1_pipe_script = <<~'RUBY'
    require 'notcurses'
    Process.setsid
    reader, writer = IO.pipe
    STDOUT.reopen(writer)
    writer.close
    STDOUT.sync = true
    drain = -> { nil until reader.read_nonblock(65_536, exception: false) == :wait_readable }
    3.times do |round|
      scribe = Thread.new do
        STDOUT.write('y' * 200_000) # more than the buffer of the pipe (64 KB): it waits for the reader
        'ok'
      rescue IOError => e
        "IOError: #{e.message}"
      end
      sleep 0.001 until scribe.status == 'sleep'
      d = Notcurses::Direct.new(termtype: 'xterm-256color')
      drain.call until scribe.join(0.01)
      drain.call
      d.close
      STDERR.puts "Direct #{round} #{scribe.value}"
    end
  RUBY

  it "during Direct.new with output: nil and stdout on a pipe a write waiting on fd 1 does not raise IOError" do
    out, status, timed_out = run_child(init_fd1_pipe_script, timeout: 60)
    expect(timed_out).to be(false), "child process hung:\n#{out}"
    expect(out).not_to include("IOError")
    expect(status.exitstatus).to eq(0), out
    expect(out.scan(/^Direct \d ok$/).size).to eq(3), out
  end

  # ICH-630: with output: on a file Direct#close points fd 1 to /dev/null during the stop and then puts it back
  # (ICH-222). With IO#reopen, on Ruby 3.1-3.4, the switch interrupted the operations of the other threads on fd 1 with
  # IOError (stream closed in another thread). Stdout is a pipe of the child: a writer sends more bytes than the buffer
  # of the pipe holds and keeps waiting on fd 1 for the whole close; the pipe is drained only after close. After close
  # fd 1 is the pipe again (same inode as the reader). Ruby 4.0 notifies only the code that uses the same IO object:
  # there the spec passes also without the fix.
  def close_fd1_pipe_script = <<~'RUBY'
    require 'notcurses'
    Process.setsid
    reader, writer = IO.pipe
    STDOUT.reopen(writer)
    writer.close
    STDOUT.sync = true
    drain = -> { nil until reader.read_nonblock(65_536, exception: false) == :wait_readable }
    out = File.join(ENV.fetch('NC_DIR'), 'out')
    3.times do |round|
      d = Notcurses::Direct.new(termtype: 'xterm-256color', output: out)
      scribe = Thread.new do
        STDOUT.write('y' * 200_000) # more than the buffer of the pipe (64 KB): it waits for the reader
        'ok'
      rescue IOError => e
        "IOError: #{e.message}"
      end
      sleep 0.001 until scribe.status == 'sleep'
      d.close
      pipe = IO.for_fd(1, autoclose: false).stat.ino == reader.stat.ino
      drain.call until scribe.join(0.01)
      drain.call
      STDERR.puts "Direct #{round} #{scribe.value} fd1=#{pipe ? 'pipe' : 'other'}"
    end
  RUBY

  it "during Direct#close with output: on a file a write waiting on fd 1 does not raise IOError (before: IOError on Ruby 3.1-3.4)" do
    Dir.mktmpdir do |dir|
      out, status, timed_out = run_child(close_fd1_pipe_script, timeout: 60, env: {"NC_DIR" => dir})
      expect(timed_out).to be(false), "child process hung:\n#{out}"
      expect(out).not_to include("IOError")
      expect(status.exitstatus).to eq(0), out
      expect(out.scan(/^Direct \d ok fd1=pipe$/).size).to eq(3), out
    end
  end

  # ICH-218: the redraw of ncreader turns the terminal cursor on (reader.c:105). The fake terminal records the
  # sequences; for each operation of the reader the child prints the last one of \e[?25h (shows) and \e[?25l (hides).
  # order: the cursor: values of the readers, in the order in which they run (ICH-580).
  def reader_cursor_script(order) = (<<~'RUBY').sub("ORDER", order.inspect)
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    master, slave = PTY.open
    slave.winsize = [24, 80]
    STDIN.reopen(slave)
    log = String.new(encoding: Encoding::BINARY)
    lock = Mutex.new
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        lock.synchronize { log << data }
        data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[1;1R" : "\e[?62;22c") }
      end
    rescue IOError, Errno::EIO
    end
    last = lambda do |&op|
      mark = lock.synchronize { log.bytesize }
      op.call
      sleep 0.2
      lock.synchronize { log.byteslice(mark..) }.scan(/\e\[\?25[hl]/).last.inspect
    end
    backspace = Notcurses::Input.synthesize(Notcurses::Key::BACKSPACE)
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      ORDER.each do |managed|
        Notcurses::Reader.open(nc.stdplane.create_child(rows: 1, cols: 10, y: 2, x: 2), cursor: managed) do |reader|
          puts "cursor: #{managed} write #{last.call { reader.write('ab') }}"
          puts "cursor: #{managed} backspace #{last.call { reader.offer_input(backspace) }}"
          puts "cursor: #{managed} move_left #{last.call { reader.move_left }}"
        end
      end
    end
    puts 'fine'
  RUBY

  it "with cursor: false the reader leaves the terminal cursor hidden; with cursor: true it shows it (before: always on)" do
    out, status, timed_out = run_child(reader_cursor_script([false, true]), timeout: 30)
    expect(timed_out).to be(false), out
    expect(status.exitstatus).to eq(0), out
    expect(out.lines.grep(/^cursor: false/)).to eq(%w[write backspace move_left].map { |op| "cursor: false #{op} \"\\e[?25l\"\n" })
    expect(out).to include('cursor: true write "\e[?25h"', "fine")
    expect(out.lines.grep(/^cursor: true/)).not_to include(a_string_including("25l"))
  end

  it "with cursor: false the reader leaves the cursor hidden also after a reader with cursor: true (ICH-580, before: on)" do
    out, status, timed_out = run_child(reader_cursor_script([true, false]), timeout: 30)
    expect(timed_out).to be(false), out
    expect(status.exitstatus).to eq(0), out
    expect(out.lines.grep(/^cursor: false/)).to eq(%w[write backspace move_left].map { |op| "cursor: false #{op} \"\\e[?25l\"\n" })
    expect(out).to include('cursor: true write "\e[?25h"', "fine")
  end

  # ICH-681. A :pixel blit shrinks the plane to the sprixel inside the C code (visual.c:1127), outside the guards of
  # ICH-637. On the rotating plane rotate_merge then copied the cells with the old size (fill.c:448-451): SIGSEGV, or
  # "double free or corruption" with stream. The resize callback of the child runs HOW only once, during CALL; after the
  # rotation the script repeats HOW, which must succeed. The plane is 10x40: a 10x20 plane rotates into the same size
  # and the C code does not call the callbacks (notcurses.c:870-873).
  def rotating_pixel_script(how:, call: "rotate_cw", kitty: false)
    video = File.expand_path("../fixtures/visual/frames.mkv", __dir__)
    "HOW = #{how.inspect}\nCALL = #{call.inspect}\nVIDEO = #{video.dump}\n" + pixel_terminal_script(kitty: kitty) + <<~'RUBY'
      Process.setrlimit(:CORE, 0)
      Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
        puts "pixel #{nc.pixel_support}"
        pl = nc.stdplane.create_child(rows: 10, cols: 40)
        10.times { |y| pl.putstr('█' * 40, y: y, x: 0) }
        child = pl.create_child(rows: 1, cols: 1)
        rgba = "\xff".b * (16 * 8 * 4) # 16x8 pixels: one cell
        vis = Notcurses::Visual.from_rgba(rgba, rows: 16, cols: 8)
        film = Notcurses::Visual.from_file(VIDEO) if HOW == :stream
        draw = {
          blit: -> { vis.blit(plane: pl, blitter: :pixel) },
          blit_rgba: -> { Notcurses::Visual.blit_rgba(rgba, plane: pl, rows: 16, cols: 8, blitter: :pixel) },
          blit_bgrx: -> { Notcurses::Visual.blit_bgrx(rgba, plane: pl, rows: 16, cols: 8, blitter: :pixel) },
          blit_rgb_loose: -> { Notcurses::Visual.blit_rgb_loose(rgba, plane: pl, rows: 16, cols: 8, blitter: :pixel) },
          blit_rgb_packed: -> { Notcurses::Visual.blit_rgb_packed(rgba[0, 16 * 8 * 3], plane: pl, rows: 16, cols: 8, blitter: :pixel) },
          stream: -> { film.stream(plane: pl, blitter: :pixel, scale: :none) { :stop } },
          half: -> { vis.blit(plane: pl, blitter: :half) },
          packed_half: -> { Notcurses::Visual.blit_rgb_packed(rgba[0, 16 * 8 * 3], plane: pl, rows: 16, cols: 8, blitter: :half) },
          child: -> { vis.blit(plane: pl, blitter: :pixel, child: true) }
        }.fetch(HOW)
        calls = 0
        child.set_resize_callback do
          calls += 1
          next unless calls == 1

          begin
            draw.call
            puts "callback: no error, dims #{pl.dims.inspect}"
          rescue Notcurses::Error => e
            puts "callback: #{e.class.name[/\w+\z/]} #{e.message}"
            puts "callback: cause #{e.cause.class.name[/\w+\z/]} #{e.cause.message}" if e.cause
            puts "callback: dims #{pl.dims.inspect}"
          end
        end
        pl.public_send(CALL)
        puts "callback called: #{calls.positive?}"
        puts "after the rotation: dims #{pl.dims.inspect}"
        child.set_resize_callback(callback: nil)
        draw.call # once the rotation has finished the guard is off: the advice of the message is true
        puts "again: ok, dims #{pl.dims.inspect}"
        GC.start
        pl.close
      end
      puts 'fine'
    RUBY
  end

  def expect_pixel_refused(what, call:, **opts)
    out, status, timed_out = run_child(rotating_pixel_script(call: call, **opts), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("callback: PlaneError #{what} during Plane##{call} of the same plane",
      "try again after the rotation", "callback: dims [20, 20]", "callback called: true",
      "after the rotation: dims [20, 20]", "again: ok", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  %w[rotate_cw rotate_ccw].product([false, true]).each do |call, kitty|
    it "Visual#blit with :pixel on the plane in #{call} raises PlaneError (#{kitty ? "kitty" : "sixel"}; before: SIGSEGV)" do
      expect_pixel_refused("the :pixel blit", call: call, how: :blit, kitty: kitty)
    end
  end

  %i[blit_rgba blit_bgrx blit_rgb_loose blit_rgb_packed].each do |how|
    it "Visual.#{how} with :pixel on the rotating plane raises PlaneError (before: SIGSEGV)" do
      expect_pixel_refused("the :pixel blit", call: "rotate_cw", how: how)
    end
  end

  it "Visual#stream with :pixel on the rotating plane raises PlaneError (before: double free)" do
    expect_pixel_refused("the :pixel stream", call: "rotate_cw", how: :stream)
  end

  # The cell blitters do not resize the plane, and child: true draws in a new plane: they stay allowed.
  {half: "a cell blit", child: "a :pixel blit with child: true",
   packed_half: "Visual.blit_rgb_packed with a cell blitter (ICH-736: VisualError before)"}.each do |how, name|
    it "#{name} on the rotating plane stays allowed (ICH-681)" do
      out, status, timed_out = run_child(rotating_pixel_script(how: how), timeout: 30)
      expect(timed_out).to be(false), out
      expect(out).to include("callback: no error, dims [20, 20]", "after the rotation: dims [20, 20]",
        "again: ok", "fine")
      expect(status.exitstatus).to eq(0), out
    end
  end

  # ICH-681, feedback on the plan: the stream has already started when a Fiber begins the rotation and stays suspended
  # in the resize callback. The check at the entry of stream has already passed: without the one after each frame, frame
  # 2 shrank the plane, and when the Fiber resumed rotate_merge wrote 400 cells ("free(): corrupted unsorted chunks").
  def rotating_stream_fiber_script(stop: false)
    video = File.expand_path("../fixtures/visual/frames.mkv", __dir__)
    "VIDEO = #{video.dump}\nSTOP = #{stop}\n" + pixel_terminal_script(kitty: false) + <<~'RUBY'
      Process.setrlimit(:CORE, 0)
      Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
        pl = nc.stdplane.create_child(rows: 10, cols: 40)
        child = pl.create_child(rows: 1, cols: 1)
        film = Notcurses::Visual.from_file(VIDEO)
        fiber = nil
        suspended = false
        child.set_resize_callback do
          if Fiber.current.equal?(fiber) && !suspended
            suspended = true
            Fiber.yield
          end
        end
        fiber = Fiber.new do
          pl.rotate_cw
          puts "fiber: rotate_cw ok, dims #{pl.dims.inspect}"
        end
        frames = 0
        begin
          finished = film.stream(plane: pl, blitter: :pixel, scale: :none) do
            frames += 1
            if frames == 1
              pl.erase
              pl.resize(10, 40)
              10.times { |y| pl.putstr('█' * 40, y: y, x: 0) }
              fiber.resume
              puts "rotation suspended: #{suspended}"
            end
            STOP ? :stop : nil
          end
          puts "stream: #{finished ? "finished" : "stopped by the block"} after frame #{frames}"
        rescue Notcurses::PlaneError => e
          puts "stream: PlaneError after frame #{frames}: #{e.message}"
        end
        fiber.resume
        GC.start
        pl.close
      end
      puts 'fine'
    RUBY
  end

  it "Visual#stream with :pixel stops with PlaneError if the rotation of the plane begins after the stream has started (ICH-681)" do
    out, status, timed_out = run_child(rotating_stream_fiber_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("rotation suspended: true",
      "stream: PlaneError after frame 1: the :pixel stream during Plane#rotate_cw of the same plane",
      "fiber: rotate_cw ok, dims [20, 20]", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # Review of ICH-681: after :stop the C code returns without other blits (ffmpeg.c:544-549), so the check after the
  # frame is not needed and stream returns false as its YARD says (before: PlaneError).
  it "Visual#stream with :pixel stopped by the block returns false even if the plane is rotating (ICH-681)" do
    out, status, timed_out = run_child(rotating_stream_fiber_script(stop: true), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("rotation suspended: true", "stream: stopped by the block after frame 1",
      "fiber: rotate_cw ok, dims [20, 20]", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-737: a Fiber suspended in a callback called by the C code, and never resumed, keeps the stop waiting even at
  # exit (ICH-541), with the input thread of notcurses still in ppoll (in.c:2562). The final cleanup of Ruby frees the
  # ffi handles (dlclose) and then closes the master of the pty: the thread woke up for the hangup in unmapped code
  # (SIGSEGV, exit 139). The script does not close the master, does not use the block form of PTY.open and does not
  # fork: each of these things wakes the thread before the dlclose, or never, and hides the crash. The crash requires
  # the thread to run between the dlclose and the end of the process, so under load it may not happen: the spec repeats
  # the child.
  def suspended_callback_exit_script(kind) = pixel_terminal_script(kitty: false) +
    "KIND = #{kind.inspect}\nMKV = #{File.expand_path("../fixtures/visual/frames.mkv", __dir__).inspect}\n" +
    <<~'RUBY'
      Process.setrlimit(:CORE, 0)
      held = nil
      Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
        pl = nc.stdplane.create_child(rows: 10, cols: 40)
        if KIND == :rotate
          child = pl.create_child(rows: 1, cols: 1)
          child.set_resize_callback { Fiber.yield if Fiber.current.equal?(held) }
          held = Fiber.new { pl.rotate_cw }
          held.resume
          puts "fiber suspended: #{held.alive?}"
        else
          held = Notcurses::Visual.from_file(MKV).enum_for(:stream, plane: pl)
          held.next
          puts 'enumerator suspended in the block'
        end
      end
      puts 'fine'
      exit 7
    RUBY

  {rotate: "in the resize callback of Plane#rotate_cw", stream: "in the block of Visual#stream (Enumerator)"}
    .each do |kind, where|
    it "a Fiber suspended #{where} and never resumed does not crash the exit of the process (ICH-737)" do
      3.times do
        out, status, timed_out = run_child(suspended_callback_exit_script(kind), timeout: 30)
        expect(timed_out).to be(false), out
        expect(out).to include((kind == :rotate) ? "fiber suspended: true" : "enumerator suspended in the block", "fine")
        expect(status.exitstatus).to eq(7), "status #{status.inspect}\n#{out}"
      end
    end
  end

  # ICH-748, second review of PR #86. A :pixel stream on an existing plane shrinks the plane to the bitmap at each frame
  # (visual.c:1127), and the C code calls the resize callback of the child inside the blit, before the block of the
  # stream (ffmpeg.c:519-540). The frame that the C code is drawing is valid: a blit of the same visual from the
  # callback does not copy it, and the duration of the frame (read after the blit, ffmpeg.c:531) stays. Instead, a
  # decode to the end from the callback empties the frame: the mark stays even if the block that follows stops the
  # stream. The block of the first frame widens the plane again and arms the callback, which runs at the blit of the
  # second frame; the block of the second one stops the stream.
  def stream_resize_script(modes) = pixel_terminal_script(kitty: false) +
    "MKV = #{File.expand_path("../fixtures/visual/frames.mkv", __dir__).inspect}\nMODES = #{modes.inspect}\n" +
    <<~'RUBY'
      Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
        other = nc.stdplane.create_child(rows: 8, cols: 8, y: 12, x: 0)
        MODES.each do |mode|
          v = Notcurses::Visual.from_file(MKV)
          host = nc.stdplane.create_child(rows: 10, cols: 40)
          armed = false
          host.create_child(rows: 1, cols: 1, resize: lambda { |_|
            next unless armed

            armed = false
            case mode
            when 'decode' then nil while v.decode
            when 'blit' then v.blit(plane: other, blitter: :ascii)
            when 'create_plane' then v.create_plane(rows: 8, cols: 8, parent: other, blitter: :ascii)
            when 'raise' then raise IOError, 'callback'
            end
          })
          deadlines = []
          begin
            stopped = v.stream(plane: host, blitter: :pixel, scale: :none) do |_, at|
              deadlines << at
              next :stop if deadlines.size == 2

              host.erase
              host.resize(10, 40)
              armed = true
              nil
            end
          rescue IOError => e
            # the C code has decoded the second frame and the blit fails because of the callback: the frame is valid,
            # and the new stream starts from the second frame with its 0.1 s
            start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
            first = nil
            v.stream(plane: other, blitter: :ascii) do |_, at|
              first = at
              :stop
            end
            puts "#{mode}: #{e.message}, new stream after 0.1 s #{first - start >= 0.09}"
            host.close
            v.close
            next
          end
          line = "#{mode}: stream #{stopped} interval #{(deadlines[1] - deadlines[0]).round(2)}"
          if mode == 'decode'
            plane = v.blit(plane: nc.stdplane, child: true, y: 0, x: 50, blitter: :ascii)
            line += " blit #{format('%06x', plane.at(y: 0, x: 0).channels.bg_rgb24)}"
          end
          puts line
          host.close
          v.close
        end
      end
      puts 'fine'
    RUBY

  it ":pixel stream: a blit of the same visual from the resize callback does not change the duration of the frame (ICH-748)" do
    out, status, timed_out = run_child(stream_resize_script(%w[none blit create_plane]), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("none: stream false interval 0.1", "blit: stream false interval 0.1",
      "create_plane: stream false interval 0.1", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # Third review of PR #86: a resize callback that raises stops the stream after a successful decode.
  it ":pixel stream: after an exception of the resize callback the new stream has the timing of the frame (ICH-748)" do
    out, status, timed_out = run_child(stream_resize_script(%w[raise]), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("raise: callback, new stream after 0.1 s true", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  it ":pixel stream: a decode to the end from the resize callback, then :stop and blit (ICH-748; before: SIGABRT)" do
    out, status, timed_out = run_child(stream_resize_script(%w[decode]), timeout: 30)
    expect(timed_out).to be(false), out
    expect(status.exitstatus).to eq(0), out
    expect(out).to include("decode: stream false", "blit ffffff", "fine")
  end

  # ICH-750, ICH-751: :pixel blit on an existing plane (rejection of the wide or degenerate geometry before the C call)
  # and child: true (size of the child). Fake pixel terminal, 8x16 cells.
  describe ":pixel blit on an existing plane and child: true (ICH-750, ICH-751)" do
    # ICH-750. After a first blit with the bitmap inside the plane, pxoffx: 5 takes 11 columns out of 10: the rejection
    # leaves size, position and sprite as they were; then pxoffx: 0 succeeds (advice of the message).
    def pixel_fit_blit_script(kitty:)
      pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          puts "pixel #{nc.pixel_support}"
          pl = nc.stdplane.create_child(rows: 4, cols: 10, y: 2, x: 3)
          Notcurses::Visual.from_rgba("\xff".b * (40 * 50 * 4), rows: 40, cols: 50) do |v|
            v.blit(plane: pl, blitter: :pixel, scale: :stretch)
            st = pl.send(:internals, pl.to_ptr)
            puts "before dims #{pl.dims.inspect} yx #{pl.yx.inspect} sprite_null #{st ? st[:sprite].null? : :no_internals}"
            err = begin
              v.blit(plane: pl, blitter: :pixel, scale: :stretch, pxoffx: 5)
              nil
            rescue Notcurses::Error => e
              e
            end
            st = pl.send(:internals, pl.to_ptr)
            puts "rejection #{err.class.name[/\w+\z/]}: #{err.message}" if err
            puts "after dims #{pl.dims.inspect} yx #{pl.yx.inspect} sprite_null #{st ? st[:sprite].null? : :no_internals}"
            ok = begin
              v.blit(plane: pl, blitter: :pixel, scale: :stretch, pxoffx: 0)
              true
            rescue Notcurses::Error
              false
            end
            puts "pxoffx zero ok #{ok}"
          end
          pl.close
        end
        puts 'fine'
      RUBY
    end

    # ICH-750. :scale [0, 5] just fits inside the plane; [5, 5] takes 11 columns out of 10.
    def pixel_fit_scale_script(kitty:)
      pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          puts "pixel #{nc.pixel_support}"
          Notcurses::Visual.from_rgba("\xff".b * (40 * 50 * 4), rows: 40, cols: 50) do |v|
            pl = nc.stdplane.create_child(rows: 4, cols: 10, y: 2, x: 3)
            ok = begin
              v.blit(plane: pl, blitter: :pixel, scale: :scale, pxoffy: 0, pxoffx: 5)
              true
            rescue Notcurses::Error
              false
            end
            puts "scale 0,5 ok #{ok}"
            pl.close
            pl = nc.stdplane.create_child(rows: 4, cols: 10, y: 2, x: 3)
            err = begin
              v.blit(plane: pl, blitter: :pixel, scale: :scale, pxoffy: 5, pxoffx: 5)
              nil
            rescue Notcurses::Error => e
              e
            end
            puts "scale 5,5 #{err.class.name[/\w+\z/]}: #{err.message}" if err
            pl.close
          end
          # 1x84: with pxoffx: 5 it takes 11 columns; with pxoffx: 0 it does not overflow, but the scaling reduces the
          # height to 0
          Notcurses::Visual.from_rgba("\xff".b * (84 * 4), rows: 1, cols: 84) do |v|
            [5, 0].each do |off|
              pl = nc.stdplane.create_child(rows: 4, cols: 10, y: 2, x: 3)
              begin
                v.blit(plane: pl, blitter: :pixel, scale: :scale, pxoffx: off)
                puts "1x84 pxoffx #{off} ok"
              rescue Notcurses::Error => e
                puts "1x84 pxoffx #{off} #{e.class.name[/\w+\z/]}: #{e.message}"
              end
              pl.close
            end
          end
        end
        puts 'fine'
      RUBY
    end

    # ICH-750. Visual#geometry with the same options raises the same VisualError as Visual#blit.
    def pixel_fit_geometry_script(kitty:)
      pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          puts "pixel #{nc.pixel_support}"
          Notcurses::Visual.from_rgba("\xff".b * (40 * 50 * 4), rows: 40, cols: 50) do |v|
            pl = nc.stdplane.create_child(rows: 4, cols: 10, y: 2, x: 3)
            blit_err = begin
              v.blit(plane: pl, blitter: :pixel, scale: :stretch, pxoffx: 5)
              nil
            rescue Notcurses::Error => e
              e
            end
            pl.close
            pl = nc.stdplane.create_child(rows: 4, cols: 10, y: 2, x: 3)
            geom_err = begin
              v.geometry(plane: pl, blitter: :pixel, scale: :stretch, pxoffx: 5)
              nil
            rescue Notcurses::Error => e
              e
            end
            pl.close
            puts "blit #{blit_err.class.name[/\w+\z/]}: #{blit_err.message}" if blit_err
            puts "geometry #{geom_err.class.name[/\w+\z/]}: #{geom_err.message}" if geom_err
            equal = !blit_err.nil? && blit_err.class == geom_err.class && blit_err.message == geom_err.message
            puts "equal #{equal}"
          end
        end
        puts 'fine'
      RUBY
    end

    # ICH-750. Visual.blit_rgba goes through blit_buffer: same check, and the plane stays intact.
    def pixel_fit_rgba_script(kitty:)
      pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          puts "pixel #{nc.pixel_support}"
          pl = nc.stdplane.create_child(rows: 4, cols: 10, y: 2, x: 3)
          pl.putstr('abc', y: 0, x: 0)
          err = begin
            Notcurses::Visual.blit_rgba("\xff".b * (40 * 50 * 4), plane: pl, rows: 40, cols: 50,
              blitter: :pixel, scale: :stretch, pxoffx: 5)
            nil
          rescue Notcurses::Error => e
            e
          end
          st = pl.send(:internals, pl.to_ptr)
          sprite_null = st ? st[:sprite].null? : :no_internals
          puts "blit_rgba #{err.class.name[/\w+\z/]}: #{err.message}" if err
          puts "after dims #{pl.dims.inspect} yx #{pl.yx.inspect} sprite_null #{sprite_null} " \
               "text #{pl.contents(y: 0, rows: 1).inspect}"
          pl.close
        end
        puts 'fine'
      RUBY
    end

    # ICH-750. The rejection with y: :bottom leaves the plane where it was.
    def pixel_fit_bottom_script(kitty:)
      pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          puts "pixel #{nc.pixel_support}"
          pl = nc.stdplane.create_child(rows: 4, cols: 10, y: 2, x: 3)
          pl.putstr('abc', y: 0, x: 0)
          Notcurses::Visual.from_rgba("\xff".b * (40 * 50 * 4), rows: 40, cols: 50) do |v|
            err = begin
              v.blit(plane: pl, blitter: :pixel, scale: :stretch, pxoffx: 5, y: :bottom)
              nil
            rescue Notcurses::Error => e
              e
            end
            st = pl.send(:internals, pl.to_ptr)
            sprite_null = st ? st[:sprite].null? : :no_internals
            puts "blit #{err.class.name[/\w+\z/]}: #{err.message}" if err
            puts "after dims #{pl.dims.inspect} yx #{pl.yx.inspect} sprite_null #{sprite_null} " \
                 "text #{pl.contents(y: 0, rows: 1).inspect}"
          end
          pl.close
        end
        puts 'fine'
      RUBY
    end

    # ICH-750, rule 20. Every rejection before the C call (width, y: :bottom, degenerate, blit_rgba, first frame of the
    # stream) leaves an occupied text plane intact: full egcpool, wide glyph, colors, styles and cursor.
    def pixel_fit_snapshot_script(kitty:)
      helpers = File.expand_path("../support/nc_helpers", __dir__)
      video = File.expand_path("../fixtures/visual/frames.mkv", __dir__)
      "HELPERS = #{helpers.dump}\nVIDEO = #{video.dump}\n" + pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        require 'rspec/core'
        require HELPERS
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          puts "pixel #{nc.pixel_support}"
          pl = nc.stdplane.create_child(rows: 4, cols: 10, y: 2, x: 3)
          NcHelpers.fill_egcpool(pl, ys: [0, 1])
          NcHelpers.occupy_row(pl, 2)
          before = NcHelpers.plane_snapshot(pl)
          yx = pl.yx
          rgba = "\xff".b * (40 * 50 * 4)
          stretch = {plane: pl, blitter: :pixel, scale: :stretch, pxoffx: 5}
          attempts = {
            'blit' => -> { Notcurses::Visual.from_rgba(rgba, rows: 40, cols: 50) { |v| v.blit(**stretch) } },
            'bottom' => -> { Notcurses::Visual.from_rgba(rgba, rows: 40, cols: 50) { |v| v.blit(**stretch, y: :bottom) } },
            'degenerate' => lambda do
              Notcurses::Visual.from_rgba("\xff".b * 4000, rows: 1, cols: 1000) do |v|
                v.blit(plane: pl, blitter: :pixel, scale: :scale)
              end
            end,
            'blit_rgba' => -> { Notcurses::Visual.blit_rgba(rgba, rows: 40, cols: 50, **stretch) },
            'stream' => lambda do
              film = Notcurses::Visual.from_file(VIDEO)
              begin
                film.stream(**stretch) { :stop }
              ensure
                film.close
              end
            end,
            # pxoffx equal to the cell: ncvisual_geom fails, and stream rejects in the branch before check_pixel_fit!
            'stream geom' => lambda do
              film = Notcurses::Visual.from_file(VIDEO)
              begin
                film.stream(**stretch, pxoffx: 8) { :stop }
              ensure
                film.close
              end
            end
          }
          attempts.each do |name, attempt|
            outcome = begin
              attempt.call
              'no error'
            rescue Notcurses::Error => e
              "#{e.class.name[/\w+\z/]} (#{e.message})"
            end
            puts "#{name}: snapshot equal #{NcHelpers.plane_snapshot(pl) == before} yx equal #{pl.yx == yx} " \
                 "outcome #{outcome}"
          end
          pl.close
        end
        puts 'fine'
      RUBY
    end

    # ICH-750. On sixel the limit of 640 px makes the bitmap fit in a plane of 80 columns: no false rejections.
    def pixel_fit_wide_script(kitty:)
      pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          puts "pixel #{nc.pixel_support}"
          pl = nc.stdplane.create_child(rows: 2, cols: 80)
          Notcurses::Visual.from_rgba("\xff".b * (40 * 50 * 4), rows: 40, cols: 50) do |v|
            err = begin
              v.blit(plane: pl, blitter: :pixel, scale: :stretch, pxoffx: 5)
              nil
            rescue Notcurses::Error => e
              e
            end
            if err
              puts "blit #{err.class.name[/\w+\z/]}: #{err.message}"
            else
              puts "blit ok dims #{pl.dims.inspect}"
            end
          end
          pl.close
          # the maximum width removes only the rejection for the width: with :scale the 1x1000 bitmap stays degenerate
          pl = nc.stdplane.create_child(rows: 2, cols: 80)
          Notcurses::Visual.from_rgba("\xff".b * 4000, rows: 1, cols: 1000) do |v|
            v.blit(plane: pl, blitter: :pixel, scale: :scale, pxoffx: 5)
            puts "scale 1x1000 ok"
          rescue Notcurses::Error => e
            puts "scale 1x1000 #{e.class.name[/\w+\z/]}: #{e.message}"
          end
          pl.close
          # also with :stretch: on 1 row (16 px) the C code cuts the height to the sixel ceiling, then pxoffy: 13 takes
          # it below zero
          pl = nc.stdplane.create_child(rows: 1, cols: 80)
          Notcurses::Visual.from_rgba("\xff".b * (40 * 50 * 4), rows: 40, cols: 50) do |v|
            v.blit(plane: pl, blitter: :pixel, scale: :stretch, pxoffy: 13, pxoffx: 5)
            puts "stretch 1x80 ok"
          rescue Notcurses::Error => e
            puts "stretch 1x80 #{e.class.name[/\w+\z/]}: #{e.message}"
          end
          pl.close
        end
        puts 'fine'
      RUBY
    end

    # ICH-750. Stream on an existing plane with :pixel: the check comes before the C call, which would otherwise erase
    # the plane.
    def stream_pixel_fit_script(kitty:, pxoffx:)
      video = File.expand_path("../fixtures/visual/frames.mkv", __dir__)
      "VIDEO = #{video.dump}\nPXOFFX = #{pxoffx}\n" + pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          puts "pixel #{nc.pixel_support}"
          pl = nc.stdplane.create_child(rows: 4, cols: 10, y: 2, x: 3)
          pl.putstr('testo', y: 0, x: 0)
          film = Notcurses::Visual.from_file(VIDEO)
          frames = 0
          err = begin
            film.stream(plane: pl, blitter: :pixel, scale: :stretch, pxoffx: PXOFFX) do |_, _|
              frames += 1
              :stop
            end
            nil
          rescue Notcurses::Error => e
            e
          end
          st = pl.send(:internals, pl.to_ptr)
          sprite_null = st ? st[:sprite].null? : :no_internals
          text = begin
            pl.contents(y: 0, rows: 1)
          rescue Notcurses::Error => e
            "error #{e.class.name[/\w+\z/]}"
          end
          puts "outcome #{err ? "#{err.class.name[/\w+\z/]}: #{err.message}" : 'no error'} " \
               "frames #{frames} dims #{pl.dims.inspect} yx #{pl.yx.inspect} sprite_null #{sprite_null} " \
               "text #{text.inspect}"
          film.close
          pl.close
        end
        puts 'fine'
      RUBY
    end

    # ICH-750, limit in the YARD of stream: without plane: the first frame creates a plane one column wider than the
    # terminal (81), and from the second frame on the C code uses it as an existing plane and requests 82 columns. With
    # sixel the bitmap stops at the maximum width of the terminal (640 px) and the stream reaches the end.
    def stream_no_plane_script(kitty:)
      video = File.expand_path("../fixtures/visual/frames.mkv", __dir__)
      "VIDEO = #{video.dump}\n" + pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          puts "pixel #{nc.pixel_support}"
          film = Notcurses::Visual.from_file(VIDEO)
          frames = []
          outcome = begin
            film.stream(blitter: :pixel, scale: :stretch, pxoffx: 1) do |plane, _|
              frames << plane.dims[1]
              nil
            end
          rescue Notcurses::Error => e
            "#{e.class.name[/\w+\z/]}: #{e.message}"
          end
          puts "outcome #{outcome} columns #{frames.inspect}"
          film.close
        end
        puts 'fine'
      RUBY
    end

    # ICH-750. Degenerate geometry (0 rows or columns, or rpix below zero) on :scale: before, the close aborted the
    # process.
    def degenerate_pixel_script(kitty:)
      pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        Process.setrlimit(:CORE, 0)
        STDERR.reopen(File::NULL, 'w')
        # Ruby intercepts SIGABRT and sometimes the crash handler hangs: leaves the signal to the system
        Signal.trap('ABRT', 'SYSTEM_DEFAULT')
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          puts "pixel #{nc.pixel_support}"
          run = lambda do |name, rows, cols, plane_rows, plane_cols, opts|
            pl = nc.stdplane.create_child(rows: plane_rows, cols: plane_cols, y: 2, x: 3)
            err = nil
            Notcurses::Visual.from_rgba("\xff".b * (rows * cols * 4), rows: rows, cols: cols) do |v|
              err = begin
                v.blit(plane: pl, blitter: :pixel, **opts)
                nil
              rescue Notcurses::Error => e
                e
              end
            end
            state = if err
              "#{err.class.name[/\w+\z/]} degenerate " \
                "#{err.is_a?(Notcurses::VisualError) && err.message.include?('degenerate :pixel bitmap')}"
            else
              'ok'
            end
            puts "#{name}: #{state} dims #{pl.dims.inspect} yx #{pl.yx.inspect}"
            pl.close
            puts "#{name}: close ok"
          end
          run.call('1x1000 scale', 1, 1000, 4, 10, {scale: :scale})
          run.call('1000x1 scale', 1000, 1, 4, 10, {scale: :scale})
          run.call('pxoffy13 scale', 40, 50, 1, 10, {scale: :scale, pxoffy: 13}) unless KITTY
          run.call('1x1000 stretch', 1, 1000, 4, 10, {scale: :stretch})
          run.call('1000x1 stretch', 1000, 1, 4, 10, {scale: :stretch})
        end
        puts 'fine'
      RUBY
    end

    # ICH-751. child: true on a parent R x 10 at (2, 3): size and position of the child as the C code gives them, and
    # geometry(plane: parent, child: true, ...) gives the same size as child.dims.
    def child_pixel_fit_script(kitty:)
      pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          puts "pixel #{nc.pixel_support}"
          std = nc.stdplane
          cases = [
            ['stretch R=2', 2, {scale: :stretch}],
            ['stretch R=3', 3, {scale: :stretch}],
            ['stretch R=1 pxoffy15', 1, {scale: :stretch, pxoffy: 15}],
            ['stretch R=2 pxoffx5', 2, {scale: :stretch, pxoffx: 5}],
            ['stretch R=2 bottom right off5', 2, {scale: :stretch, pxoffy: 5, pxoffx: 5, y: :bottom, x: :right}],
            # numeric y: and x: that are negative: the C code subtracts them from the size of the parent
            # (visual.c:169-174), the child grows
            ['stretch R=4 y-2 x-2 off15,5', 4, {scale: :stretch, y: -2, x: -2, pxoffy: 15, pxoffx: 5}],
            # parent shorter than -y: the unsigned comparison of visual.c:166 starts from the height of the pile
            ['stretch R=1 y-2 x-2 off15,5', 1, {scale: :stretch, y: -2, x: -2, pxoffy: 15, pxoffx: 5}],
            # the same options with :scale: the size depends on scale: (visual.c:179-183)
            ['scale R=1 y-2 x-2 off15,5', 1, {scale: :scale, y: -2, x: -2, pxoffy: 15, pxoffx: 5}]
          ]
          Notcurses::Visual.from_rgba("\xff".b * (40 * 50 * 4), rows: 40, cols: 50) do |v|
            cases.each do |name, rows, opts|
              parent = std.create_child(rows: rows, cols: 10, y: 2, x: 3)
              geom = v.geometry(plane: parent, child: true, blitter: :pixel, **opts)
              child = v.blit(plane: parent, child: true, blitter: :pixel, **opts)
              equal = [geom.rcelly, geom.rcellx] == child.dims
              puts "#{name}: geom #{geom.rcelly}x#{geom.rcellx} child #{child.dims.inspect} yx #{child.yx.inspect} equal #{equal}"
              parent.family_destroy
            end
          end
        end
        puts 'fine'
      RUBY
    end

    [false, true].each do |kitty|
      terminal = kitty ? "kitty" : "sixel"
      pixel = kitty ? "kitty_animated" : "sixel"

      it "with :pixel :stretch pxoffx: 5 it rejects without touching the plane, then pxoffx: 0 succeeds (#{terminal}) (ICH-750)" do
        out, status, timed_out = run_child(pixel_fit_blit_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}",
          "before dims [4, 10] yx [2, 3] sprite_null false",
          "after dims [4, 10] yx [2, 3] sprite_null false",
          "pxoffx zero ok true", "fine")
        expect(out[/^rejection VisualError: .*$/].to_s).to include("the :pixel bitmap takes 11 columns, the plane has 10",
          "pxoffx: 0")
      end

      it "with :scale [0, 5] it succeeds and [5, 5] rejects the 11 columns (#{terminal}) (ICH-750)" do
        out, status, timed_out = run_child(pixel_fit_scale_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}", "scale 0,5 ok true", "fine")
        expect(out[/^scale 5,5 .*$/].to_s).to include("VisualError", "the :pixel bitmap takes 11 columns, the plane has 10",
          "pxoffx: 0")
        # the advice promises only the width: with pxoffx: 0 the 1x84 bitmap stays degenerate (rule 22)
        expect(out[/^1x84 pxoffx 5 .*$/].to_s).to include("VisualError", "takes 11 columns",
          "with pxoffx: 0 the bitmap does not exceed the width of the plane")
        expect(out[/^1x84 pxoffx 5 .*$/].to_s).not_to include("fits")
        expect(out[/^1x84 pxoffx 0 .*$/].to_s).to include("VisualError", "degenerate :pixel bitmap", "in 0x10 cells")
      end

      it "geometry raises the same VisualError as blit with the same options (#{terminal}) (ICH-750)" do
        out, status, timed_out = run_child(pixel_fit_geometry_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}", "equal true", "fine")
        expect(out[/^blit VisualError: .*$/].to_s).to include("the :pixel bitmap takes 11 columns, the plane has 10",
          "pxoffx: 0")
        expect(out[/^geometry VisualError: .*$/].to_s).to include("the :pixel bitmap takes 11 columns, the plane has 10",
          "pxoffx: 0")
      end

      it "Visual.blit_rgba with :pixel and pxoffx: 5 raises the same error and leaves the plane unchanged (#{terminal}) (ICH-750)" do
        out, status, timed_out = run_child(pixel_fit_rgba_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}",
          "after dims [4, 10] yx [2, 3] sprite_null true text \"abc\"", "fine")
        expect(out[/^blit_rgba VisualError: .*$/].to_s).to include("the :pixel bitmap takes 11 columns, the plane has 10",
          "pxoffx: 0")
      end

      it "a :pixel blit rejected with y: :bottom does not move the plane (#{terminal}) (ICH-750)" do
        out, status, timed_out = run_child(pixel_fit_bottom_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}",
          "after dims [4, 10] yx [2, 3] sprite_null true text \"abc\"", "fine")
        expect(out[/^blit VisualError: .*$/].to_s).to include("the :pixel bitmap takes 11 columns, the plane has 10",
          "pxoffx: 0")
      end

      it "every :pixel rejection before the C call leaves intact an occupied plane with a full egcpool (#{terminal}) (ICH-750)" do
        out, status, timed_out = run_child(pixel_fit_snapshot_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}", "fine",
          "blit: snapshot equal true yx equal true outcome VisualError (the :pixel bitmap takes 11 columns",
          "bottom: snapshot equal true yx equal true outcome VisualError (the :pixel bitmap takes 11 columns",
          "degenerate: snapshot equal true yx equal true outcome VisualError (degenerate :pixel bitmap",
          "blit_rgba: snapshot equal true yx equal true outcome VisualError (the :pixel bitmap takes 11 columns",
          "stream: snapshot equal true yx equal true outcome VisualError (the :pixel bitmap takes 11 columns",
          "stream geom: snapshot equal true yx equal true outcome VisualError (ncvisual_geom failed")
      end

      it "stream(plane:) with :pixel and pxoffx: 5 raises VisualError before the C call and leaves the text (#{terminal}) (ICH-750)" do
        out, status, timed_out = run_child(stream_pixel_fit_script(kitty: kitty, pxoffx: 5), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}",
          "frames 0 dims [4, 10] yx [2, 3] sprite_null true text \"testo\"", "fine")
        expect(out[/^outcome VisualError: .*$/].to_s).to include("the :pixel bitmap takes 11 columns, the plane has 10",
          "pxoffx: 0")
      end

      it "stream(plane:) with :pixel and pxoffx: 8 raises VisualError and leaves the text (#{terminal}) (ICH-750)" do
        out, status, timed_out = run_child(stream_pixel_fit_script(kitty: kitty, pxoffx: 8), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}", "outcome VisualError: ",
          "frames 0 dims [4, 10] yx [2, 3] sprite_null true text \"testo\"", "fine")
      end
    end

    it "on a plane of 80 columns :pixel :stretch pxoffx: 5 succeeds on sixel and rejects on Kitty, :scale 1x1000 is degenerate (ICH-750)" do
      out_sixel, status_sixel, timed_out_sixel = run_child(pixel_fit_wide_script(kitty: false), timeout: 30)
      expect(timed_out_sixel).to be(false), out_sixel
      expect(status_sixel.exitstatus).to eq(0), out_sixel
      expect(out_sixel).to include("pixel sixel", "blit ok dims [2, 80]", "fine")
      # on sixel the width fits in 80 columns, but the scaling truncates the height to 0
      expect(out_sixel[/^scale 1x1000 .*$/].to_s).to include("VisualError", "degenerate :pixel bitmap", "in 0x80 cells")
      expect(out_sixel[/^stretch 1x80 .*$/].to_s).to include("VisualError", "degenerate :pixel bitmap", "in 1x80 cells")
      out_kitty, status_kitty, timed_out_kitty = run_child(pixel_fit_wide_script(kitty: true), timeout: 30)
      expect(timed_out_kitty).to be(false), out_kitty
      expect(status_kitty.exitstatus).to eq(0), out_kitty
      expect(out_kitty).to include("pixel kitty_animated", "fine")
      expect(out_kitty[/^blit VisualError: .*$/].to_s).to include("the :pixel bitmap takes 81 columns, the plane has 80",
        "pxoffx: 0")
      expect(out_kitty[/^scale 1x1000 .*$/].to_s).to include("VisualError", "degenerate :pixel bitmap")
      # without the sixel ceiling the height stays 16 px: Kitty rejects for the width, as in the blit above
      expect(out_kitty[/^stretch 1x80 .*$/].to_s).to include("VisualError", "the :pixel bitmap takes 81 columns, the plane has 80")
    end

    it "stream without plane: with :stretch and pxoffx: 1 fails from the second frame with Kitty and not with sixel (ICH-750)" do
      out_kitty, status_kitty, timed_out_kitty = run_child(stream_no_plane_script(kitty: true), timeout: 30)
      expect(timed_out_kitty).to be(false), out_kitty
      expect(status_kitty.exitstatus).to eq(0), out_kitty
      expect(out_kitty).to include("pixel kitty_animated", "outcome VisualError: ncvisual_stream failed (-1) columns [81]",
        "fine")
      out_sixel, status_sixel, timed_out_sixel = run_child(stream_no_plane_script(kitty: false), timeout: 30)
      expect(timed_out_sixel).to be(false), out_sixel
      expect(status_sixel.exitstatus).to eq(0), out_sixel
      expect(out_sixel).to include("pixel sixel", "outcome true columns [81, 80, 80, 80]", "fine")
    end

    it "a :pixel :scale blit with a degenerate geometry raises the degenerate VisualError and the close does not abort (sixel) (ICH-750)" do
      out, status, timed_out = run_child(degenerate_pixel_script(kitty: false), timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("pixel sixel",
        "1x1000 scale: VisualError degenerate true dims [4, 10] yx [2, 3]", "1x1000 scale: close ok",
        "1000x1 scale: VisualError degenerate true dims [4, 10] yx [2, 3]", "1000x1 scale: close ok",
        "pxoffy13 scale: VisualError degenerate true dims [1, 10] yx [2, 3]", "pxoffy13 scale: close ok",
        "1x1000 stretch: ok dims [4, 10] yx [2, 3]", "1x1000 stretch: close ok",
        "1000x1 stretch: ok dims [4, 10] yx [2, 3]", "1000x1 stretch: close ok", "fine")
    end

    it "a :pixel :scale blit with a degenerate geometry raises the degenerate VisualError and the close does not abort (kitty) (ICH-750)" do
      out, status, timed_out = run_child(degenerate_pixel_script(kitty: true), timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("pixel kitty_animated",
        "1x1000 scale: VisualError degenerate true dims [4, 10] yx [2, 3]", "1x1000 scale: close ok",
        "1000x1 scale: VisualError degenerate true dims [4, 10] yx [2, 3]", "1000x1 scale: close ok",
        "1x1000 stretch: ok dims [4, 10] yx [2, 3]", "1x1000 stretch: close ok",
        "1000x1 stretch: ok dims [4, 10] yx [2, 3]", "1000x1 stretch: close ok", "fine")
    end

    it "child: true :stretch sets the size of the child on sixel (ICH-751)" do
      out, status, timed_out = run_child(child_pixel_fit_script(kitty: false), timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("pixel sixel",
        "stretch R=2: geom 3x10 child [3, 10] yx [0, 0] equal true",
        "stretch R=3: geom 3x10 child [3, 10] yx [0, 0] equal true",
        "stretch R=1 pxoffy15: geom 3x10 child [3, 10] yx [0, 0] equal true",
        "stretch R=2 pxoffx5: geom 3x11 child [3, 11] yx [0, 0] equal true",
        "stretch R=2 bottom right off5: geom 3x11 child [3, 11] yx [-1, -1] equal true",
        "stretch R=4 y-2 x-2 off15,5: geom 8x13 child [8, 13] yx [-2, -2] equal true",
        "stretch R=1 y-2 x-2 off15,5: geom 23x13 child [23, 13] yx [-2, -2] equal true",
        "scale R=1 y-2 x-2 off15,5: geom 6x13 child [6, 13] yx [-2, -2] equal true",
        "fine")
    end

    it "child: true :stretch on Kitty: no overflow, and one column with pxoffx: 5 (ICH-751)" do
      out, status, timed_out = run_child(child_pixel_fit_script(kitty: true), timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("pixel kitty_animated",
        "stretch R=2: geom 2x10 child [2, 10] yx [0, 0] equal true",
        "stretch R=3: geom 3x10 child [3, 10] yx [0, 0] equal true",
        "stretch R=1 pxoffy15: geom 2x10 child [2, 10] yx [0, 0] equal true",
        "stretch R=2 pxoffx5: geom 2x11 child [2, 11] yx [0, 0] equal true",
        "stretch R=2 bottom right off5: geom 3x11 child [3, 11] yx [-1, -1] equal true",
        "stretch R=4 y-2 x-2 off15,5: geom 7x13 child [7, 13] yx [-2, -2] equal true",
        "stretch R=1 y-2 x-2 off15,5: geom 29x13 child [29, 13] yx [-2, -2] equal true",
        "scale R=1 y-2 x-2 off15,5: geom 5x13 child [5, 13] yx [-2, -2] equal true",
        "fine")
    end
  end

  # ICH-764: Visual#create_plane with :pixel went through ncvisualplane_create (it creates the plane and does the blit
  # at once), outside the check of ICH-750. A degenerate geometry aborted inside the call (destroy_tam with the size of
  # the plane, internal.h:777-783); a bitmap wider than the plane gave the generic message. Fake pixel terminal, 8x16
  # cells.
  describe "Visual#create_plane with :pixel (ICH-764)" do
    # 4x10 plane, child of the 24x80 stdplane (at (2, 3)) or root of a new pile. "planes" is the difference of
    # nc.stats.planes after the close of the plane: 0 also after a rejection. 100x1000 with leny: 1 is degenerate only
    # in the cropped region (the whole image gives 1x10 cells).
    def create_plane_pixel_script(kitty:)
      pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        Process.setrlimit(:CORE, 0)
        STDERR.reopen(File::NULL, 'w')
        # Ruby intercepts SIGABRT and sometimes the crash handler hangs: leaves the signal to the system
        Signal.trap('ABRT', 'SYSTEM_DEFAULT')
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          puts "pixel #{nc.pixel_support}"
          cases = [
            ['stretch pxoffx1', 40, 50, {scale: :stretch, pxoffx: 1}],
            ['stretch pxoffx0', 40, 50, {scale: :stretch}],
            ['1x1000 scale', 1, 1000, {scale: :scale}],
            ['1000x1 scale', 1000, 1, {scale: :scale}],
            ['region leny1 scale', 100, 1000, {scale: :scale, leny: 1}],
            ['whole region scale', 100, 1000, {scale: :scale}],
            # without scaling 81 px take 11 columns: ncvisual_geom already rejects it (visual.c:335-340)
            ['none 16x81', 16, 81, {scale: :none}]
          ]
          {'child' => {parent: nc.stdplane, y: 2, x: 3}, 'pile' => {}}.each do |kind, where|
            cases.each do |name, rows, cols, opts|
              before = nc.stats.planes
              outcome = Notcurses::Visual.from_rgba("\xff".b * (rows * cols * 4), rows: rows, cols: cols) do |v|
                pl = v.create_plane(rows: 4, cols: 10, blitter: :pixel, **where, **opts)
                dims = pl.dims
                pl.close
                "ok dims #{dims.inspect}"
              rescue Notcurses::Error => e
                "#{e.class.name[/\w+\z/]}: #{e.message}"
              end
              puts "#{kind} #{name}: planes #{nc.stats.planes - before} #{outcome}"
            end
          end
        end
        puts 'fine'
      RUBY
    end

    [false, true].each do |kitty|
      terminal = kitty ? "kitty" : "sixel"
      pixel = kitty ? "kitty_animated" : "sixel"

      it "rejects the wider bitmap and the degenerate one before the C call, without an abort and without leftover planes (#{terminal})" do
        out, status, timed_out = run_child(create_plane_pixel_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}", "fine")
        kinds = %w[child pile]
        degenerate = ["1x1000 scale", "1000x1 scale", "region leny1 scale"]
        kinds.each do |kind|
          line = ->(name) { out[/^#{kind} #{name}: .*$/].to_s }
          # same error as Visual#blit on the same plane, with the advice pxoffx: 0 tested on the next line
          expect(line.call("stretch pxoffx1")).to include("planes 0 VisualError: the :pixel bitmap takes 11 columns, " \
                                                          "the plane has 10", "pxoffx: 0")
          expect(line.call("stretch pxoffx0")).to eq("#{kind} stretch pxoffx0: planes 0 ok dims [4, 10]")
          degenerate.each do |name|
            expect(line.call(name)).to include("planes 0 VisualError: degenerate :pixel bitmap")
          end
          expect(line.call("whole region scale")).to eq("#{kind} whole region scale: planes 0 ok dims [1, 10]")
          expect(line.call("none 16x81")).to eq("#{kind} none 16x81: planes 0 VisualError: ncvisual_geom returned " \
                                                "an error: the visual cannot be drawn in the plane with these options")
        end
      end
    end
  end

  # ICH-769: when the geometry fails the C drawing does not start, and blit and blit_rgba raise the geometry error (the
  # same as Visual#create_plane); geometry keeps its own. blit(child: true) goes through ncvisual_blit and gives the new
  # NULL message, with the advice about child: true. Fake pixel terminal, 8x16 cells.
  describe ":pixel blit with a failed geometry (ICH-769)" do
    # ICH-769. Without scaling the C code rejects a bitmap that is wider, taller, or one cell larger because of
    # pxoffx/pxoffy: blit and blit_rgba give the geometry message, create_plane already gave it, geometry gives its
    # usual one, and dims, yx and text of the plane stay as they were.
    def pixel_geometry_fail_script(kitty:)
      pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          puts "pixel #{nc.pixel_support}"
          cases = [
            ['16x81 none', 16, 81, 4, 10, {scale: :none, blitter: :pixel}],
            ['16x81 none_hires', 16, 81, 4, 10, {scale: :none_hires, blitter: :pixel}],
            ['65x8 none', 65, 8, 4, 10, {scale: :none, blitter: :pixel}],
            ['65x8 none_hires', 65, 8, 4, 10, {scale: :none_hires, blitter: :pixel}],
            ['1x1 pxoffx1', 1, 1, 1, 1, {scale: :none, blitter: :pixel, pxoffx: 1}],
            ['8x8 pxoffy4', 8, 8, 1, 10, {scale: :none, blitter: :pixel, pxoffy: 4}]
          ]
          cases.each do |name, rows, cols, prow, pcols, opts|
            pl = nc.stdplane.create_child(rows: prow, cols: pcols, y: 2, x: 3)
            pl.putstr(pcols >= 5 ? 'testo' : 'x', y: 0, x: 0)
            before = [pl.dims, pl.yx, pl.contents(y: 0, rows: 1)]
            rgba = "\xff".b * (rows * cols * 4)
            Notcurses::Visual.from_rgba(rgba, rows: rows, cols: cols) do |v|
              attempts = {
                'blit' => -> { v.blit(plane: pl, **opts) },
                'blit_rgba' => -> { Notcurses::Visual.blit_rgba(rgba, plane: pl, rows: rows, cols: cols, **opts) },
                'create_plane' => -> { v.create_plane(rows: prow, cols: pcols, parent: nc.stdplane, y: 2, x: 3, **opts) },
                'geometry' => -> { v.geometry(plane: pl, **opts) }
              }
              attempts.each do |method, call|
                err = begin
                  call.call
                  nil
                rescue Notcurses::Error => e
                  e
                end
                same = [pl.dims, pl.yx, pl.contents(y: 0, rows: 1)] == before
                puts "#{name} #{method}: #{err ? "#{err.class.name[/\w+\z/]}: #{err.message}" : 'ok'} " \
                     "same_plane #{same}"
              end
            end
            pl.close
          end
        end
        puts 'fine'
      RUBY
    end

    # ICH-769. :scale_hires behaves like :scale: with pxoffy: 5 and pxoffx: 5 the 40x50 bitmap takes 11 columns on a
    # 4x10 plane, as with :scale. blit, geometry and create_plane give the same VisualError.
    def pixel_geometry_scale_hires_script(kitty:)
      pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          puts "pixel #{nc.pixel_support}"
          Notcurses::Visual.from_rgba("\xff".b * (40 * 50 * 4), rows: 40, cols: 50) do |v|
            pl = nc.stdplane.create_child(rows: 4, cols: 10, y: 2, x: 3)
            opts = {blitter: :pixel, scale: :scale_hires, pxoffy: 5, pxoffx: 5}
            attempts = {
              'blit' => -> { v.blit(plane: pl, **opts) },
              'geometry' => -> { v.geometry(plane: pl, **opts) },
              'create_plane' => -> { v.create_plane(rows: 4, cols: 10, parent: nc.stdplane, y: 2, x: 3, **opts) }
            }
            attempts.each do |method, call|
              err = begin
                call.call
                nil
              rescue Notcurses::Error => e
                e
              end
              puts "#{method}: #{err ? "#{err.class.name[/\w+\z/]}: #{err.message}" : 'ok'}"
            end
            pl.close
          end
        end
        puts 'fine'
      RUBY
    end

    # ICH-769. blit(child: true) does not go through keeping_glyphs_whole: ncvisual_blit computes the geometry and
    # returns NULL; the message no longer mentions the stdplane and names the :pixel bitmap larger than the parent.
    def pixel_geometry_child_script(kitty:)
      pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          puts "pixel #{nc.pixel_support}"
          pl = nc.stdplane.create_child(rows: 4, cols: 10, y: 2, x: 3)
          pl.putstr('testo', y: 0, x: 0)
          before = [pl.dims, pl.yx, pl.contents(y: 0, rows: 1)]
          Notcurses::Visual.from_rgba("\xff".b * (16 * 81 * 4), rows: 16, cols: 81) do |v|
            err = begin
              v.blit(plane: pl, child: true, blitter: :pixel, scale: :none)
              nil
            rescue Notcurses::Error => e
              e
            end
            same = [pl.dims, pl.yx, pl.contents(y: 0, rows: 1)] == before
            puts "child: #{err ? "#{err.class.name[/\w+\z/]}: #{err.message}" : 'ok'} same_plane #{same}"
          end
          pl.close
        end
        puts 'fine'
      RUBY
    end

    cases = ["16x81 none", "16x81 none_hires", "65x8 none", "65x8 none_hires", "1x1 pxoffx1", "8x8 pxoffy4"]
    plane_methods = %w[blit blit_rgba create_plane]
    all_methods = %w[blit geometry create_plane]
    [false, true].each do |kitty|
      terminal = kitty ? "kitty" : "sixel"
      pixel = kitty ? "kitty_animated" : "sixel"

      it "without scaling blit and blit_rgba give the geometry error and the plane stays as it was (#{terminal})" do
        out, status, timed_out = run_child(pixel_geometry_fail_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}", "fine")
        error = "VisualError: ncvisual_geom returned an error: " \
                "the visual cannot be drawn in the plane with these options same_plane true"
        cases.each do |name|
          plane_methods.each do |method|
            expect(out).to include("#{name} #{method}: #{error}")
          end
          expect(out).to include("#{name} geometry: VisualError: ncvisual_geom failed (-1) same_plane true")
        end
      end

      it "with :scale_hires and pxoffy/pxoffx: 5 blit, geometry and create_plane reject 11 columns out of 10 (#{terminal})" do
        out, status, timed_out = run_child(pixel_geometry_scale_hires_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}", "fine")
        all_methods.each do |method|
          expect(out[/^#{method}: .*$/].to_s).to include("VisualError",
            "the :pixel bitmap takes 11 columns, the plane has 10")
        end
      end

      it "blit(child: true) with a :pixel bitmap larger than the parent gives the new NULL message (#{terminal})" do
        out, status, timed_out = run_child(pixel_geometry_child_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}", "fine")
        line = out[/^child: .*$/].to_s
        expect(line).to start_with("child: VisualError: ncvisual_blit returned NULL (")
        expect(line).to include("pxoffy/pxoffx with a cell blitter?",
          "with child: true, a :pixel bitmap without scaling that is larger than the parent?", "same_plane true")
        expect(line).not_to include("stdplane")
      end
    end
  end

  # Context#dims is the size of the stdplane, and changes only with the render of the standard pile; the C code calls
  # the callback of the roots of a pile only once, at the first render of that pile after the resize of the terminal
  # (render.c:98-115). The right area is the one of the last frame, which every render of every pile updates before the
  # callbacks (render.c:92-96).
  describe "roots with margins: and resize of the terminal (ICH-759)" do
    # Start of the scripts: a 24x80 context with the margins CTX (nil = none) in a child process. show compares a plane
    # with margins: M with the size expected for the current terminal.
    def root_margins_script(ctx) = "CTX = #{ctx.inspect}\n" + <<~'RUBY'
      require 'notcurses'
      require 'io/console'
      require 'pty'
      $stdout.sync = true
      master, slave = PTY.open
      slave.winsize = [24, 80]
      STDIN.reopen(slave)
      Thread.new do
        loop do
          data = master.readpartial(65_536)
          data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c") }
        end
      rescue IOError, Errno::EIO
      end
      M = [1, 2, 3, 4].freeze
      show = lambda do |label, plane|
        top, right, bottom, left = CTX || [0, 0, 0, 0]
        rows, cols = slave.winsize
        want = [rows - top - bottom - 4, cols - left - right - 6]
        puts "#{label}: #{[plane.dims, plane.yx] == [want, [1, 4]] ? 'ok' : "#{plane.dims} at #{plane.yx}, expected #{want}"}"
      end
      Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true, margins: CTX) do |nc|
    RUBY

    # Runs body inside the context and compares the lines that it prints.
    def expect_lines(ctx, body, *lines)
      out, status, timed_out = run_child("#{root_margins_script(ctx)}#{body}end\nputs 'fine'\n", timeout: 30)
      expect(timed_out).to be(false), out
      expect(out.lines(chomp: true)).to eq([*lines, "fine"])
      expect(status.exitstatus).to eq(0), out
    end

    {"without context margins" => nil, "with context margins" => [1, 2, 3, 4]}.each do |name, ctx|
      it "the root with resize: :marginalized follows the terminal if its pile is drawn first, #{name}" do
        expect_lines(ctx, <<~RUBY, "created: ok", "render_pile: ok", "then render: ok", "then render_pile: ok")
          root = nc.create_pile(margins: M, resize: :marginalized)
          show.call('created', root)
          root.render_pile
          nc.render
          slave.winsize = [30, 100]
          root.render_pile
          show.call('render_pile', root)
          nc.render
          show.call('then render', root)
          root.render_pile
          show.call('then render_pile', root)
        RUBY
      end

      it "resize_marginalized of a root uses the area of the last render of any pile, #{name}" do
        expect_lines(ctx, <<~RUBY, "before the first render: ok", "after render: ok", "after render_pile: ok")
          root = nc.create_pile(margins: M)
          root.resize_marginalized
          show.call('before the first render', root)
          slave.winsize = [30, 100]
          nc.render
          root.resize_marginalized
          show.call('after render', root)
          slave.winsize = [26, 70]
          root.render_pile
          root.resize_marginalized
          show.call('after render_pile', root)
        RUBY
      end

      # The C code gives a new root the area of the stdplane (notcurses.c:595-605) and gives its pile the new size
      # (notcurses.c:525-526): without context margins the callback no longer runs, and the old size would stay.
      it "create_pile and create_plane with margins: after the render of another pile use the new area, #{name}" do
        expect_lines(ctx, <<~RUBY, "create_pile: ok", "create_plane: ok", "then render_pile: ok", "then render: ok")
          other = nc.create_pile(rows: 1, cols: 1)
          other.render_pile
          nc.render
          slave.winsize = [30, 100]
          other.render_pile
          root = nc.create_pile(margins: M, resize: :marginalized)
          show.call('create_pile', root)
          Notcurses::Visual.from_rgba("\\xff".b * 16, rows: 2, cols: 2) do |visual|
            visual.create_plane(margins: M, blitter: :ascii) { |plane| show.call('create_plane', plane) }
          end
          root.render_pile
          show.call('then render_pile', root)
          nc.render
          show.call('then render', root)
        RUBY
      end
    end

    it "the exception of a child callback leaves render_pile and the root has the new size and position (ICH-760)" do
      expect_lines(nil, <<~'RUBY', "render_pile: boom", "root: ok", "then render_pile: ok")
        root = nc.create_pile(margins: M, resize: :marginalized)
        root.create_child(rows: 1, cols: 1).set_resize_callback { raise 'boom' }
        root.render_pile
        root.move(5, 5)
        slave.winsize = [30, 100]
        begin
          root.render_pile
        rescue RuntimeError => e
          puts "render_pile: #{e.message}"
        end
        show.call('root', root)
        root.render_pile
        show.call('then render_pile', root)
      RUBY
    end

    # The private layout of Context::Internals: notcurses_at_yx compares the coordinates with the same fields
    # (render.c:1628-1639) and returns NULL outside the area.
    it "area_dims matches the area that notcurses_at_yx reads" do
      expect_lines(nil, <<~'RUBY', "area 24x80", "area 30x100", "inside: true", "outside: false false")
        pile = nc.create_pile(rows: 1, cols: 1)
        puts "area #{nc.area_dims.join('x')}"
        slave.winsize = [30, 100]
        pile.render_pile
        rows, cols = nc.area_dims
        puts "area #{rows}x#{cols}"
        inside = lambda do |y, x|
          egc = Notcurses::FFI.notcurses_at_yx(nc.to_ptr, y, x, nil, nil)
          Notcurses::Util.free(egc) unless egc.null?
          !egc.null?
        end
        puts "inside: #{inside.call(rows - 1, cols - 1)}"
        puts "outside: #{inside.call(rows, 0)} #{inside.call(0, cols)}"
      RUBY
    end

    it "without the private fields area_dims is Context#dims" do
      expect_lines(nil, <<~'RUBY', "area 24x80", "after render: 30x100")
        class << Notcurses::Util
          def private_layouts? = false
        end
        pile = nc.create_pile(rows: 1, cols: 1)
        slave.winsize = [30, 100]
        pile.render_pile
        puts "area #{nc.area_dims.join('x')}"
        nc.render
        puts "after render: #{nc.area_dims.join('x')}"
      RUBY
    end
  end

  # notcurses_resize_internal subtracts the margins from unsigned sizes (render.c:84-91): with a terminal smaller than
  # the margins the sizes wrap around. Only one of them below the margins gave a failed render, or a refresh that
  # succeeded with 4294967295 rows; both gave a heap overflow and the abort of the process. The margins [1, 2, 3, 4]
  # need 4 rows and 6 columns.
  describe "terminal smaller than the margins of the context (ICH-816)" do
    # Start of the scripts: a 24x80 pty in place of stdin, OPTS for a context with the margins, and say, which writes to
    # stderr because a script can redirect stdout.
    def small_terminal_script(body) = <<~'RUBY' + body + "say.call('fine')\n"
      require 'notcurses'
      require 'io/console'
      require 'pty'
      master, slave = PTY.open
      slave.winsize = [24, 80]
      STDIN.reopen(slave)
      Thread.new do
        loop do
          data = master.readpartial(65_536)
          data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c") }
        end
      rescue IOError, Errno::EIO
      end
      OPTS = { output: slave.path, termtype: 'xterm-256color', suppress_banners: true, margins: [1, 2, 3, 4] }.freeze
      say = ->(line) { STDERR.syswrite("#{line}\n") }
      try = lambda do |&call|
        call.call
        'ok'
      rescue Notcurses::Error => e
        e.class.name.split('::').last
      end
    RUBY

    # Runs the script in a child process and compares the lines that it writes.
    def expect_small(body, *lines)
      out, status, timed_out = run_child(small_terminal_script(body), timeout: 30, env: {"COLORTERM" => "truecolor"}) # can_fade?
      expect(timed_out).to be(false), out
      expect(out.lines(chomp: true)).to eq([*lines, "fine"])
      expect(status.exitstatus).to eq(0), out
    end

    calls = %w[render refresh render_pile scrollup scrollup_child putstr printf puttext hline putegc putc stream fadeout fadein pulse]

    [[3, 5], [3, 80], [24, 5]].each do |size|
      it "at #{size.join("x")} every call that draws raises TerminalTooSmallError without changing the stdplane" do
        mkv = File.expand_path("../fixtures/visual/frames.mkv", __dir__)
        expect_small("SIZE = #{size}\nMKV = #{mkv.inspect}\n#{<<~'RUBY'}",
          Notcurses::Context.open(**OPTS) do |nc|
            std = nc.stdplane
            std.scrolling = true
            pile = nc.create_pile(rows: 2, cols: 4)
            low = std.create_child(rows: 3, cols: 5, y: 19, x: 0)
            film = std.create_child(rows: 4, cols: 8, y: 0, x: 40)
            glow = std.create_child(rows: 1, cols: 8, y: 6, x: 40)
            text = (['riga'] * 40).join("\n")
            calls = {
              render: -> { nc.render }, refresh: -> { nc.refresh }, render_pile: -> { pile.render_pile },
              scrollup: -> { std.scrollup }, scrollup_child: -> { std.scrollup_child(low) },
              putstr: -> { std.putstr("a\nb", y: 0, x: 0) }, printf: -> { std.printf("a\n%s", 'b', y: 0, x: 0) },
              puttext: -> { std.puttext(text, y: 0) },
              hline: -> { std.hline('-', 100, y: 0, x: 0) },
              putegc: -> { std.putegc('a') }, putc: -> { std.putc(Notcurses::Cell.new(egc: 'a')) },
              stream: -> { Notcurses::Visual.from_file(MKV) { |v| v.stream(plane: film, blitter: :ascii, timescale: 0.01) } },
              fadeout: -> { glow.fadeout(0.01) }, fadein: -> { glow.fadein(0.01) }, pulse: -> { glow.pulse(0.01) { :stop } }
            }
            glow.set_fg_rgb(200, 200, 200)
            glow.putstr('ciao')
            std.putstr('x' * 74, y: 5, x: 0) # the cursor past the last column: putegc and putc wrap
            nc.render
            state = -> { [std.dims, std.cursor, std.contents] }
            before = state.call
            slave.winsize = SIZE
            calls.each { |name, call| say.call("#{name}: #{try.call(&call)}, #{state.call == before ? 'unchanged' : 'changed'}") }
            slave.winsize = [24, 80]
            say.call("after the return: #{calls.map { |_, call| try.call(&call) }.uniq.join(' ')}, #{std.dims.join('x')}")
          end
        RUBY
          *calls.map { |name| "#{name}: TerminalTooSmallError, unchanged" }, "after the return: ok, 20x74")
      end
    end

    it "the threshold is the sum of the margins, and the message gives the size and the minimum" do
      expect_small(<<~'RUBY',
        Notcurses::Context.open(**OPTS) do |nc|
          nc.render
          [[4, 6], [4, 5], [3, 6], [0, 80]].each do |size|
            slave.winsize = size
            nc.render
            say.call("#{size.join('x')}: stdplane #{nc.dims.join('x')}")
          rescue Notcurses::RenderError => e
            say.call(e.message)
          end
        end
        slave.winsize = [24, 80]
        Notcurses::Context.open(**OPTS, margins: nil, margin_b: 4) do |nc|
          slave.winsize = [3, 1]
          say.call(begin nc.render; rescue Notcurses::RenderError => e; e.message; end)
        end
      RUBY
        "4x6: stdplane 1x1",
        "the terminal is 4x5, but the margins of the context need at least 4x6 (rows x columns)",
        "the terminal is 3x6, but the margins of the context need at least 4x6 (rows x columns)",
        "0x80: stdplane 1x1", # the C code discards a size of 0 and keeps the previous one (termdesc.c:1609)
        "the terminal is 3x1, but the margins of the context need at least 4x1 (rows x columns)")
    end

    # The C code reads the terminal size again by itself: between the check and that read, one of the two sizes can
    # still drop below the margins. LATE shrinks the terminal at the entry of the C function, after the check.
    it "if one size drops below the margins after the check the call raises the same error, and then succeeds" do
      expect_small(<<~'RUBY', "render: ok", "render_pile: ok", "refresh: ok", "20x74")
        LATE = []
        module ShrinkLate
          def ncpile_render(*) = shrink && super
          def notcurses_refresh(*) = shrink && super
          def notcurses_refresh_nogvl(*) = shrink && super
          def shrink = LATE.shift&.call || true
        end
        Notcurses::FFI.singleton_class.prepend(ShrinkLate)
        Notcurses::Context.open(**OPTS) do |nc|
          pile = nc.create_pile(rows: 2, cols: 4)
          nc.render
          { render: -> { nc.render }, render_pile: -> { pile.render_pile }, refresh: -> { nc.refresh } }.each do |name, call|
            results = [[3, 80], [24, 5]].flat_map do |size|
              LATE << -> { slave.winsize = size }
              late = try.call(&call)
              slave.winsize = [24, 80]
              [late, try.call(&call)]
            end
            say.call("#{name}: #{results == %w[TerminalTooSmallError ok] * 2 ? 'ok' : results}")
          end
          nc.render
          say.call(nc.dims.join('x'))
        end
      RUBY
    end

    it "without margins a 1x1 terminal is drawn" do
      expect_small(<<~RUBY, "1x1")
        Notcurses::Context.open(**OPTS, margins: nil) do |nc|
          slave.winsize = [1, 1]
          say.call(nc.render.dims.join('x'))
        end
      RUBY
    end

    # The C code reads the size from a dup of the output if it is a tty, otherwise from /dev/tty (get_tty_fd,
    # fd.c:455-485)
    {
      "stdout, even if it is reopened after the init" => "STDOUT.reopen(slave)\nout = nil\n",
      "a FILE*" => "out = Notcurses::FFI.fopen(slave.path, 'w')\n",
      "the controlling terminal, with the output on a file" => "Process.setsid\nslave.ioctl(0x540E, 0)\nout = '/dev/null'\n"
    }.each do |name, setup|
      it "reads the terminal size from #{name}" do
        skip "TIOCSCTTY: Linux only" if name.start_with?("the controlling terminal") && !RUBY_PLATFORM.include?("linux")

        expect_small("#{setup}#{<<~RUBY}", "TerminalTooSmallError", "ok")
          Notcurses::Context.open(**OPTS, output: out) do |nc|
            STDOUT.reopen(File::NULL)
            nc.render
            slave.winsize = [3, 5]
            say.call(try.call { nc.render })
            slave.winsize = [24, 80]
            say.call(try.call { nc.render })
          end
        RUBY
      end
    end

    it "with the terminal closed on the other side it leaves the decision to the C code, which keeps the previous size" do
      expect_small(<<~'RUBY', "winsize: EIO", "render: ok")
        nc = Notcurses::Context.new(**OPTS)
        nc.render
        slave.winsize = [3, 5]
        master.close
        say.call("winsize: #{begin slave.winsize; rescue SystemCallError => e; e.class.name.split('::').last; end}")
        say.call("render: #{try.call { nc.render }}")
        try.call { nc.close }
      RUBY
    end

    it "a terminal that shrinks halfway through a putstr leaves the text already written" do
      expect_small(<<~'RUBY', "TerminalTooSmallError", '"a"', '""')
        Notcurses::Context.open(**OPTS) do |nc|
          std = nc.stdplane
          std.scrolling = true
          nc.render
          std.create_child(rows: 1, cols: 1, y: 10).set_resize_callback { slave.winsize = [3, 5] }
          slave.winsize = [20, 80] # the render before the write calls the callback
          say.call(try.call { std.putstr("a\nb", y: 0, x: 0) })
          2.times { |y| say.call(std.contents(y: y, rows: 1).strip.inspect) }
        end
      RUBY
    end

    # The exits of ncplane_scrollup_child before the render
    # (notcurses.c:1819-1837)
    it "scrollup_child checks the terminal only if the C code draws: in the other cases the result of the C function counts" do
      expect_small(<<~'RUBY', "inside: ok", "fixed: PlaneError", "not a descendant: PlaneError", "without scrolling: PlaneError",
        Notcurses::Context.open(**OPTS) do |nc|
          std = nc.stdplane
          std.scrolling = true
          inside = std.create_child(rows: 1, cols: 1)
          fixed = std.create_child(rows: 3, cols: 5, y: 19, fixed: true)
          low = std.create_child(rows: 3, cols: 5, y: 19)
          other = nc.create_pile(rows: 3, cols: 5, y: 19)
          nc.render
          slave.winsize = [3, 5]
          { 'inside' => inside, 'fixed' => fixed, 'not a descendant' => other }.each do |name, child|
            say.call("#{name}: #{try.call { std.scrollup_child(child) }}")
          end
          std.scrolling = false
          say.call("without scrolling: #{try.call { std.scrollup_child(low) }}")
          std.scrolling = true
          class << Notcurses::Util
            def private_layouts? = false # another library: fixedbound cannot be read, and the fixed child is checked
          end
          say.call("fixed, without the private fields: #{try.call { std.scrollup_child(fixed) }}")
        end
      RUBY
        "fixed, without the private fields: TerminalTooSmallError")
    end

    # Several lines render before the first one, even if they fit; a single line does not, and the C code does not draw
    it "puttext of several lines checks the terminal before the first line, a single line is written" do
      expect_small(<<~'RUBY', *["one line: ok", "two lines: TerminalTooSmallError, unchanged"] * 2)
        Notcurses::Context.open(**OPTS) do |nc|
          std = nc.stdplane
          std.scrolling = true
          nc.render
          slave.winsize = [3, 5]
          [0, 73].each do |x|
            std.move_cursor(10, x)
            say.call("one line: #{try.call { std.puttext('a' * 60, y: 18, align: :center) }}")
            std.move_cursor(10, x)
            before = [std.dims, std.cursor, std.contents]
            error = try.call { std.puttext("#{'b' * 60} #{'c' * 60}", y: 0, align: :center) }
            say.call("two lines: #{error}, #{[std.dims, std.cursor, std.contents] == before ? 'unchanged' : 'changed'}")
          end
        end
      RUBY
    end

    # An aligned text that fits does not wrap: it is written with the size of the last render, like putstr with x: and
    # like on a plane that does not scroll. One that does not fit still renders first, and in a terminal that has been
    # widened it is written.
    it "an aligned text is written with the size of the last render; if it does not fit, the size is updated first" do
      expect_small(<<~'RUBY', "narrowed: ok 20x74, then 20x54 54", "widened: ok 20x94", "too wide: PlaneError 20x94")
        Notcurses::Context.open(**OPTS) do |nc|
          std = nc.stdplane
          std.scrolling = true
          nc.render
          std.move_cursor(0, 73)
          slave.winsize = [24, 60]
          result = try.call { std.puttext('a' * 60, y: 1) }
          before = std.dims.join('x')
          nc.render
          say.call("narrowed: #{result} #{before}, then #{std.dims.join('x')} #{std.contents(y: 1, rows: 1).count('a')}")
          slave.winsize = [24, 100]
          say.call("widened: #{try.call { std.putstr('b' * 90, y: 2, align: :right) }} #{std.dims.join('x')}")
          say.call("too wide: #{try.call { std.putstr('c' * 95, y: 3, align: :left) }} #{std.dims.join('x')}")
        end
      RUBY
    end

    it "the context closes its copy of the terminal: with close, with a failed init and in a fork child" do
      skip "/proc: Linux only" unless RUBY_PLATFORM.include?("linux")

      expect_small(<<~'RUBY', "close: 0", "failed init: InitError 0", "fork: 1")
        GC.disable # a forgotten IO stays open
        count = -> { Dir.children('/proc/self/fd').count { |fd| (File.readlink("/proc/self/fd/#{fd}") rescue nil) == slave.path } }
        before = count.call
        # the extra fds of the pty; the init thread closes its own shortly after the return of new
        extra = lambda do
          100.times { count.call == before ? break : sleep(0.01) }
          count.call - before
        end
        Notcurses::Context.open(**OPTS) { |nc| nc.render }
        say.call("close: #{extra.call}")
        failed = try.call { Notcurses::Context.new(**OPTS, termtype: 'no-such-terminal', loglevel: :silent) }
        say.call("failed init: #{failed} #{extra.call}")
        # without InitRelay, which closes its copy by itself before or after the fork (init_relay_spec.rb)
        Notcurses::Context.open(**OPTS, reassemble_replies: false) do |nc|
          extra.call
          Process.wait(fork do
            open = count.call
            nc.close
            say.call("fork: #{open - count.call}")
            exit!(0)
          end)
        end
      RUBY
    end
  end

  # notcurses_core_init creates the stdplane when its input thread already runs, and its error path does not stop that
  # thread (notcurses.c:1396-1411): the thread and its fds stayed, and without InitRelay the next init never returned.
  describe "init with a terminal that is too small (ICH-821)" do
    # Start of the script: a pty in place of stdin, state (what a failed init must leave as it was) and refused, which
    # tries an init with a size of the terminal.
    def init_script(body) = <<~'RUBY' + body + "puts 'fine'\n"
      require 'notcurses'
      require 'fcntl'
      require 'io/console'
      require 'pty'
      $stdout.sync = true
      GC.disable # a forgotten IO stays open
      master, slave = PTY.open
      slave.winsize = [24, 80]
      STDIN.reopen(slave)
      screen = String.new(encoding: Encoding::BINARY)
      late = [] # what the terminal does before it answers, when the init of the C code already waits
      Thread.new do
        loop do
          data = master.readpartial(65_536)
          screen << data
          late.shift&.call if data.include?("\e[c")
          data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c") }
        end
      rescue IOError, Errno::EIO
      end
      OPTS = { output: slave.path, termtype: 'xterm-256color', suppress_banners: true, loglevel: :silent,
               reassemble_replies: RELAY }.freeze
      count = ->(dir) { Dir.children("/proc/self/#{dir}").size }
      start = { fd: count.call(:fd), task: count.call(:task) }
      extra = lambda do |dir| # the thread of an init closes its fds shortly after the return of new
        250.times { count.call(dir) == start[dir] ? break : sleep(0.02) }
        count.call(dir) - start[dir]
      end
      state = lambda do
        { fds: extra.call(:fd), nonblock: STDIN.fcntl(Fcntl::F_GETFL) & File::NONBLOCK, term: ENV.fetch('TERM'),
          active: Notcurses.active_context }
      end
      written = lambda do # bytes that reached the terminal since the last call
        slave.syswrite('<end>')
        sleep 0.001 until screen.end_with?('<end>')
        size = screen.bytesize - 5
        screen.clear
        size
      end
      refused = lambda do |size, **opts|
        slave.winsize = size
        ENV['TERM'] = 'before' # a successful init changes it
        written.call
        before = { **state.call, bytes: 0 }
        message = begin
          Notcurses::Context.new(**OPTS, **opts).close
          'opened'
        rescue Notcurses::InitError => e
          e.message
        end
        left = { **state.call, bytes: written.call }.reject { |name, value| value == before[name] }
        puts "#{message}#{", left: #{left}" unless left.empty?}"
        slave.winsize = [24, 80]
        Notcurses::Context.open(**OPTS) { |nc| puts "then #{nc.render.dims.join('x')}" }
      end
    RUBY

    def expect_init(body, *lines, relay: true)
      skip "/proc: Linux only" unless RUBY_PLATFORM.include?("linux")

      out, status, timed_out = run_child("RELAY = #{relay}\n#{init_script(body)}", timeout: 40)
      expect(timed_out).to be(false), out
      expect(out.lines(chomp: true)).to eq([*lines, "fine"])
      expect(status.exitstatus).to eq(0), out
    end

    [true, false].each do |relay|
      it "raises InitError, leaves nothing behind, and the next context opens, with reassemble_replies: #{relay}" do
        small = [[3, 5], [4, 6], [4, 80], [24, 6], [0, 0]]
        no_size = [[0, 0], [0, 80], [24, 0]]
        lines = lambda do |size, needs|
          ["the terminal is #{size.join("x")}, but the context needs at least #{needs} (rows x columns, margins included)",
            "then 24x80"]
        end
        expect_init(<<~RUBY,
          #{small}.each { |size| refused.call(size, margins: [1, 2, 3, 4]) }
          #{no_size}.each { |size| refused.call(size) }
          # only once: Ruby 3.1 keeps the native thread of a finished Thread for about 3 seconds
          puts "threads: \#{extra.call(:task)}"
        RUBY
          *small.flat_map { |size| lines.call(size, "5x7") }, *no_size.flat_map { |size| lines.call(size, "1x1") },
          "threads: 0", relay:)
      end
    end

    it "opens on a terminal with one row and one column more than the margins, and on a 1x1 terminal without margins" do
      expect_init(<<~RUBY, "1x1", "1x1")
        slave.winsize = [5, 7]
        Notcurses::Context.open(**OPTS, margins: [1, 2, 3, 4]) { |nc| puts nc.render.dims.join('x') }
        slave.winsize = [1, 1]
        Notcurses::Context.open(**OPTS) { |nc| puts nc.render.dims.join('x') }
      RUBY
    end

    # The limit in the YARD of Context#initialize. The thread stays, but it has read the end of the input (ICH-874):
    # before, it could read the answers to the next init, which waited for them forever.
    it "a terminal that becomes too small after the check leaves the input thread off fd 0, and the next context opens" do
      line = "notcurses_init returned NULL, fds left: true, stdin O_NONBLOCK: false, fd 0 polled: false"
      expect_init(<<~'RUBY', *[line, "then 24x80"] * 2)
        ppoll = { 'x86_64' => '271', 'aarch64' => '73' }[RbConfig::CONFIG['host_cpu']]
        # the fds in the ppoll of each thread: the array of struct pollfd is in the memory of this process
        polled = lambda do
          Dir.children('/proc/self/task').flat_map do |tid|
            number, list, size = File.read("/proc/self/task/#{tid}/syscall").split
            next [] unless number == ppoll

            File.open('/proc/self/mem', 'rb') do |mem|
              Array.new(Integer(size)) { |i| mem.pread(4, Integer(list) + (8 * i)).unpack1('l') }
            end
          rescue SystemCallError # the thread has finished
            []
          end
        end
        [[[4, 6], { margins: [1, 2, 3, 4] }], [[0, 0], {}]].each do |size, opts|
          before = count.call(:fd)
          late << -> { slave.winsize = size }
          begin
            Notcurses::Context.new(**OPTS, **opts)
          rescue Notcurses::InitError => e
            puts "#{e.message[/\A\w+ returned NULL/]}, fds left: #{count.call(:fd) > before}, " \
                 "stdin O_NONBLOCK: #{STDIN.fcntl(Fcntl::F_GETFL).anybits?(File::NONBLOCK)}, " \
                 "fd 0 polled: #{polled.call.include?(0)}"
          end
          slave.winsize = [24, 80]
          Notcurses::Context.open(**OPTS) { |nc| puts "then #{nc.render.dims.join('x')}" }
        end
      RUBY
    end

    # On one core a thread left behind can wake up late, when fd 0 is already the pty of the next init. Without the end
    # of the input this example hangs often, not always: the one above always fails.
    it "after 60 late errors of the init on a single core the next context opens" do
      expect_init(<<~'RUBY', "60 errors", "then 24x80")
        core = File.read('/proc/self/status')[/^Cpus_allowed_list:\s*(\d+)/, 1]
        system('taskset', '-a', '-p', '-c', core, Process.pid.to_s, out: File::NULL)
        errors = Array.new(60) do
          late << -> { slave.winsize = [0, 0] }
          Notcurses::Context.new(**OPTS)
        rescue Notcurses::InitError => e
          slave.winsize = [24, 80]
          e.message[/returned NULL/]
        end
        puts "#{errors.count('returned NULL')} errors"
        Notcurses::Context.open(**OPTS) { |nc| puts "then #{nc.render.dims.join('x')}" }
      RUBY
    end

    # The error path discards the input (TCSAFLUSH, notcurses.c:147): between the select of the relay and its read, the
    # read waited until Enter (ICH-886). Here the order is fixed: the relay sees the key, then passes the answer to DA1,
    # which leads to the error, and reads only when the key is gone.
    it "a key that the error discards while the relay is about to read it does not stop new" do
      expect_init(<<~'RUBY', "notcurses_init returned NULL, stdin O_NONBLOCK: false", "then 24x80")
        KEYBOARD = master
        STEPS = []
        Notcurses.const_get(:InitRelay).prepend(Module.new do
          def write(data)
            return super unless STEPS.empty? && data.end_with?("\e[?62;22c")

            answer = data.dup
            data.clear
            STEPS << -> { super(answer) }
            KEYBOARD.write('x')
          end
        end)
        IO.singleton_class.prepend(Module.new do
          def select(reads, *)
            ready = super
            if STEPS.size == 1 && Thread.current.name == 'notcurses-relay'
              STEPS << :key_seen
              STEPS.first.call
              sleep 0.001 while super([reads.first], nil, nil, 0)
            end
            ready
          end
        end)
        late << -> { slave.winsize = [0, 0] }
        begin
          Notcurses::Context.new(**OPTS)
        rescue Notcurses::InitError => e
          puts "#{e.message[/\A\w+ returned NULL/]}, " \
               "stdin O_NONBLOCK: #{STDIN.fcntl(Fcntl::F_GETFL).anybits?(File::NONBLOCK)}"
        end
        slave.winsize = [24, 80]
        Notcurses::Context.open(**OPTS) { |nc| puts "then #{nc.render.dims.join('x')}" }
      RUBY
    end

    # A container can give the terminal its size after the start of the program
    it "waits for the size of a terminal that starts as 0x0" do
      expect_init(<<~RUBY, "24x80")
        slave.winsize = [0, 0]
        Thread.new do # as soon as new waits: with a fixed delay a slow machine could exceed the limit
          sleep 0.001 until Notcurses.active_context && Thread.main.status == 'sleep'
          slave.winsize = [24, 80]
        end
        Notcurses::Context.open(**OPTS) { |nc| puts nc.render.dims.join('x') }
      RUBY
    end
  end
end
