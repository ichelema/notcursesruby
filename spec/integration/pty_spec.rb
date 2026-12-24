# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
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
RSpec.describe "Attese del terminale senza GVL (integrazione, pty)" do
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

  it "init, cursor_yx, move_cursor e readline lasciano girare i thread Ruby mentre aspettano il terminale" do
    out, status, timed_out = run_child(child_script, timeout: 15)
    expect(timed_out).to be(false), "processo figlio bloccato (GVL tenuto durante un'attesa?):\n#{out}"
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
        puts "#{klass}: nessuna Interrupt"
      rescue Interrupt
        puts "#{klass}: Interrupt, active_context=#{Notcurses.active_context.inspect}"
      end
      klass.open(**opts, **extra) { |c| puts "#{klass}: riaperto #{c.class}" }
    end
    puts 'fine'
  RUBY

  it "un Ctrl-C durante l'attesa dell'init ferma il contesto, libera il registro ed esce pulito" do
    out, status, timed_out = run_child(interrupt_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("Notcurses::Context: Interrupt, active_context=nil", "Notcurses::Context: riaperto",
      "Notcurses::Direct: Interrupt, active_context=nil", "Notcurses::Direct: riaperto", "fine")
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
        puts "#{klass}: nessuna Interrupt"
      rescue Interrupt
        again = begin
          klass.new(**opts, **extra)
        rescue Notcurses::InitError
          'InitError'
        end
        puts "#{klass}: secondo Interrupt, init in corso: nuovo init #{again}"
      end
      answer << true # the terminal answers: the init thread stops the context and frees the registry
      puts "#{klass}: registro dopo la risposta #{registry.call}"
      answer << true
      klass.open(**opts, **extra) { puts "#{klass}: riaperto dopo il secondo Ctrl-C" }

      # Thread#kill skips the rescue clauses: the rollback starts from the ensure, and join returns once the context is
      # stopped
      t = Thread.new { klass.new(**opts, **extra) }
      sleep 0.2
      t.kill
      answer << true
      t.join
      puts "#{klass}: dopo kill e join active_context=#{Notcurses.active_context.inspect}"
      answer << true
      klass.open(**opts, **extra) { puts "#{klass}: riaperto dopo kill" }
    end
    puts 'fine'
  RUBY

  it "un secondo Ctrl-C o un Thread#kill durante l'init non lasciano il registro occupato né scrivono su stderr" do
    out, status, timed_out = run_child(init_abandon_script, timeout: 30)
    expect(timed_out).to be(false), out
    lines = %w[Context Direct].flat_map do |k|
      ["Notcurses::#{k}: secondo Interrupt, init in corso: nuovo init InitError",
        "Notcurses::#{k}: registro dopo la risposta nil", "Notcurses::#{k}: riaperto dopo il secondo Ctrl-C",
        "Notcurses::#{k}: dopo kill e join active_context=nil", "Notcurses::#{k}: riaperto dopo kill"]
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
    puts 'init finito'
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
    it "#{klass}.new con un terminale che non risponde mai: #{signals.join(" + ")} ferma il processo entro 5 s e " \
       "ripristina il terminale" do
      status, elapsed, before, after, log, out = run_mute_init(klass, signals)
      expect([status.termsig, elapsed < 5]).to eq([Signal.list.fetch(signals.last.to_s), true]), out
      expect(out).not_to include("init finito")
      expect(after).to eq(before) # echo and canonical mode, O_NONBLOCK removed from fd 0
      expect(log).to include("\e[<u") # pop of the kitty keyboard, turned on by the init
      expect(log.include?("\e[?1049l")).to be(klass == "Context") # only Context opens the alternate screen
    end

    next unless signals == %i[TERM]

    # review of PR #33: with a trap('TERM') { exit } the signal becomes a SystemExit, and new waited without a limit
    it "#{klass}.new con un terminale che non risponde mai: exit da un trap('TERM') chiude il processo entro 5 s " \
       "con il suo stato e ripristina il terminale" do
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
        puts "#{klass}: nessun errore pid=#{Process.pid}"
        exit!(0)
      rescue error => e
        puts "#{klass}: #{e.class} echo=#{slave.echo?} closed=#{c.closed?} dims=#{c.dims.size}"
      end
      c.close
      puts "#{klass}: chiuso echo=#{slave.echo?}"
    end
    sleep 0.2
    puts "token #{lock.synchronize { log.scan('TOKEN-441').size }}"
    $stdout.flush
    parent = Process.pid
    Process.daemon(true, true) # without an open context: as before
    puts "daemon #{Process.pid != parent}"
  RUBY

  it "Process.daemon con un Context o un Direct aperto solleva un errore e lascia il contesto usabile" do
    out, status, timed_out = run_child(daemon_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("Notcurses::Context: Notcurses::ContextError echo=false closed=false dims=2",
      "Notcurses::Context: chiuso echo=true",
      "Notcurses::Direct: Notcurses::DirectError echo=false closed=false dims=2",
      "Notcurses::Direct: chiuso echo=true", "token 1", "daemon true")
    expect(out).not_to include("nessun errore")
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
        puts "#{klass}: nessun errore pid=#{Process.pid}"
        exit!(0)
      rescue error => e
        puts "#{klass}: #{e.class} durante l'init"
      end
      answer << true
      init.value.close
      puts "#{klass}: chiuso echo=#{slave.echo?}"
    end
  RUBY

  it "Process.daemon solleva un errore anche mentre un altro thread è dentro l'init di Context o Direct" do
    out, status, timed_out = run_child(daemon_during_init_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out.lines(chomp: true)).to eq(["Notcurses::Context: Notcurses::ContextError durante l'init",
      "Notcurses::Context: chiuso echo=true",
      "Notcurses::Direct: Notcurses::DirectError durante l'init",
      "Notcurses::Direct: chiuso echo=true"])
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
      puts "getvec_vuoto #{nc.getvec(3, timeout: 0.2).inspect}"
      Thread.new { sleep 0.3; master.write("\ex") } # Alt+x as a real terminal sends it
      alt = nc.get(timeout: 5)
      puts "alt #{alt.id.chr} #{alt.alt?} #{alt.modifier_list.inspect}"
      Thread.new { sleep 0.3; Process.kill(:INT, Process.pid) }
      begin
        nc.get
      rescue Interrupt
        puts 'interrupt ok'
      end
      puts "dopo_interrupt #{nc.get(timeout: 0.1).inspect}"
    end
    puts 'fine'
  RUBY

  it "get attende senza GVL, getvec legge più eventi, il timeout scade con nil e un Interrupt esce da get" do
    out, status, timed_out = run_child(get_script, timeout: 20)
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out).to match(/^timeout nil 0\.3$/)
    expect(out[/^get a ticks (\d+)$/, 1].to_i).to be > 20 # a wait of 0.5 s: the other threads run
    expect(out).to include("get2 b\n", "getvec x,y,z,UP\n", "getvec_vuoto []\n", "alt x true [:alt]\n",
      "interrupt ok\n", "dopo_interrupt nil\n")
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

  it "render_image, Frame#raster e stream con il blitter :pixel lasciano girare i thread Ruby" do
    png = NcHelpers.image_path("onedot.png")
    out, status, timed_out = run_child("PNG = #{png.dump}\n#{pixel_script}", timeout: 20)
    expect(timed_out).to be(false), "processo figlio bloccato (GVL tenuto durante un'attesa?):\n#{out}"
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
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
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
    expect(content_rows.uniq.size).to eq(1), "dalla riga #{row}: #{frames.inspect}"
  end

  # From row 23 the frame does not fit below the cursor, and the C code would move it up until it ends on the last row
  # (direct.c:442-448); from row 1 it would end on the last row without being moved. After a frame that ends on the last
  # row the C code sends a CUP to the row below the screen (direct.c:607-613). Before the fix the frames after the first
  # one started one row higher.
  it "stream con :pixel in fondo allo schermo disegna ogni frame sulle righe del primo: terminale che ferma la CUP" do
    aggregate_failures do
      expect_frames_in_place(row: 23, scroll: false)
      expect_frames_in_place(row: 1, scroll: false)
    end
  end

  # It passes also before the fix: the scroll after the first frame made up for the missing row. It fails if stream puts
  # each frame back on the screen row of the first one, as the issue suggested: the screen scrolls at each frame.
  it "stream con :pixel in fondo allo schermo: terminale che scorre dopo un sixel sull'ultima riga" do
    aggregate_failures do
      expect_frames_in_place(row: 23, scroll: true)
      expect_frames_in_place(row: 1, scroll: true)
    end
  end

  it "stream con :pixel e spazio sotto il cursore non sposta i frame e non fa scorrere lo schermo" do
    tall = [[0, 0, 23]] * 4
    small = [[2, 0, 1]] * 4
    expect(sixel_frames(row: 0, scroll: false)).to eq(tall)
    expect(sixel_frames(row: 0, scroll: true)).to eq(tall)
    expect(sixel_frames(row: 2, scroll: false, scale: :none)).to eq(small)
    expect(sixel_frames(row: 2, scroll: true, scale: :none)).to eq(small)
  end

  # The C code takes the frame to row 0 and scrolls the screen by y - 1 = 4 rows (direct.c:442-455). If a sixel on the
  # last row scrolls the screen, the screen scrolls at each frame: there is no free row to leave.
  it "stream con :pixel di un frame alto quanto lo schermo parte dalla riga 0 a ogni frame, come prima" do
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
  it "stream con :pixel: dopo un frame alto quanto lo schermo i frame più bassi partono dalla riga 0 dello schermo" do
    mixed = {video: "heights.mjpeg", row: 5, scale: :none, max_geometry: false}
    expect(sixel_frames(**mixed, scroll: false)).to eq([[5, 0, 1], [0, 4, 24], [0, 4, 1], [0, 4, 1]])
    expect(sixel_frames(**mixed, scroll: true)).to eq([[5, 0, 1], [0, 4, 24], [0, 5, 1], [0, 5, 1]])
  end

  # 3.0.18 bug, not worked around: from row 2 the C code requests the scroll of y - 1 = 1 row with ind, a "\n"
  # (internal.h:1853-1862), after it has already taken the cursor to row 0 (direct.c:452-455). The "\n" moves the cursor
  # and the screen does not scroll: the tall frame starts from row 1. The next frames start from row 0 anyway.
  it "stream con :pixel: dalla riga 2 il frame alto quanto lo schermo parte dalla riga 1, i frame dopo dalla riga 0" do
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
      puts "aperto #{nc.stdplane.dims.join('x')}"
    end
    puts 'fine'
  RUBY

  it "Context#close lascia girare i thread Ruby mentre il termios aspetta il terminale" do
    out, status, timed_out = run_child(stop_script, timeout: 20)
    expect(timed_out).to be(false), "processo figlio bloccato in Context#close (GVL tenuto in notcurses_stop?):\n#{out}"
    expect(out).to include("aperto 24x80", "fine")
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
        Thread.new { sleep 0.35; Thread.main.raise(Interrupt, 'asincrona') }
        ctl_w.write('P')
        sleep 0.1
      end
      sleep 0.6
    rescue Interrupt => e
      raised = e.message
    end
    puts "eccezione #{raised}"
    puts "termios ripristinato #{termios.call == before}"
    Process.kill(:KILL, reader)
    Process.wait(reader)
    puts 'fine'
  RUBY

  it "un'eccezione asincrona durante Context#close non lascia il termios di notcurses" do
    out, status, timed_out = run_child(stop_raise_script, timeout: 20)
    expect(timed_out).to be(false), out
    expect(out).to include("eccezione asincrona", "termios ripristinato true", "fine")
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

  it "Visual.from_file, render_frame e load_image aprono il file lasciando girare i thread Ruby" do
    png = File.expand_path("../fixtures/visual/rgbw.png", __dir__)
    out, status, timed_out = run_child("PNG = #{png.dump}\n#{fifo_script}", timeout: 20)
    expect(timed_out).to be(false), "processo figlio bloccato (GVL tenuto durante l'apertura del file?):\n#{out}"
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
    raise_in = ->(thread) { Thread.new { sleep 0.2; thread.raise(RuntimeError, 'interrotto') } }
    fds = nil
    Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                            drain_input: true) do |nc|
      fds = Dir.children(fd_dir).size
      # ICH-593: the exception arrives before anyone opens the FIFO, and the writer stays blocked in open
      interrupted.call('prima') do
        current = Thread.current
        Thread.new { current.raise(RuntimeError, 'interrotto') }.join
        'nessuna eccezione'
      end
      interrupted.call('from_file') do |fifo|
        raise_in.call(Thread.current)
        Notcurses::Visual.from_file(fifo) { }
        'nessuna eccezione'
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
      puts "Context: descrittori in più #{Dir.children(fd_dir).size - fds}"
    end
    Notcurses::Direct.open(output: '/dev/null', termtype: 'xterm-256color') do |d|
      fds = Dir.children(fd_dir).size
      interrupted.call('load_image') do |fifo|
        raise_in.call(Thread.current)
        d.load_image(fifo) { }
        'nessuna eccezione'
      end
      puts "Direct: descrittori in più #{Dir.children(fd_dir).size - fds}"
    end
  RUBY

  it "un'eccezione asincrona durante Visual.from_file o Direct#load_image non lascia il file aperto" do
    png = File.expand_path("../fixtures/visual/rgbw.png", __dir__)
    out, status, timed_out = run_child("PNG = #{png.dump}\n#{fifo_raise_script}", timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("prima: interrotto", "from_file: interrotto", "fdplane: close", "Context: descrittori in più 0",
      "load_image: interrotto", "Direct: descrittori in più 0")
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
      raise 'errore nel nipote' if pid.nil?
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
      puts "nipote #{done ? "uscito con #{done.last.exitstatus}" : 'bloccato'}"
      puts "byte del nipote #{lock.synchronize { log.byteslice(before..) }.inspect}"
      puts "echo #{echo} -> #{slave.echo?}"
      nc.render
      puts "render #{nc.stdplane.dims.join('x')}"
    end
    puts 'fine'
  RUBY

  it "in un figlio di fork Context#close non scrive sul terminale e non cambia il termios del padre" do
    out, status, timed_out = run_child(fork_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("nipote uscito con 1", 'byte del nipote ""', "echo false -> false", "render 24x80", "fine")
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
      puts "prima del fork #{count.call}"
      pid = fork
      raise 'errore nel nipote' if pid.nil? # the grandchild leaves open through its ensure, that is, close
      status = Process.wait2(pid).last
      puts "dopo il nipote #{count.call} (stato #{status.exitstatus})"
    end
    puts "dopo il padre #{count.call}"
    puts 'fine'
  RUBY

  it "il testo di Direct non svuotato prima di un fork arriva al terminale una volta sola" do
    out, status, timed_out = run_child(direct_fork_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("prima del fork 0", "dopo il nipote 1 (stato 1)", "dopo il padre 1", "fine")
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
      puts "riga 2 #{std.contents(y: 2, rows: 1).inspect}"
    end
    puts 'fine'
  RUBY

  it "dopo Context#refresh su un terminale più stretto la scrittura sul glifo tagliato lascia intatta la riga sotto" do
    out, status, timed_out = run_child(shrink_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("refresh 3x11", 'riga 2 "WXYZ"', "fine")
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
      puts "stdplane #{std.dims.join('x')} riga 3 #{std.contents(y: 3, rows: 1).inspect}"
    end
    puts 'fine'
  RUBY

  it 'su uno stdplane che scorre il render dopo "\n" non lascia la metà orfana alla scrittura che segue' do
    out, status, timed_out = run_child(scroll_shrink_script("a\n0123456789X", row: 1, col: 0), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include('stdplane 4x11 riga 3 "WXYZ"', "fine")
    expect(status.exitstatus).to eq(0), out
  end

  it "su uno stdplane che scorre il render dopo un a capo automatico non lascia la metà orfana" do
    # 11 columns from (1, 1): row 1 holds 10 "b", row 2 "b0123456789", "X" wraps to (3, 0). Before the fix row 1 held 11
    # "b" and "X" fell on the orphaned half at (2, 10): row 3 "XYZ".
    out, status, timed_out = run_child(scroll_shrink_script("#{"b" * 11}0123456789X", row: 1, col: 1), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include('stdplane 4x11 riga 3 "XXYZ"', "fine")
    expect(status.exitstatus).to eq(0), out
  end

  it "su uno stdplane che scorre il render dopo un a capo di hline non lascia la metà orfana" do
    # 11 columns from (1, 1): 10 "-" in row 1, 11 in row 2, the last one wraps to (3, 0). Before the fix row 1 held 11
    # "-" and the last one fell on the orphaned half at (2, 10): row 3 "XYZ".
    script = scroll_shrink_script("", row: 1, col: 1).sub("std.putstr(TEXT)\n", "std.hline('-', 22, y: 1, x: 1)\n")
    out, status, timed_out = run_child(script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include('stdplane 4x11 riga 3 "-XYZ"', "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # The first scroll renders inside the C code, which resizes the stdplane with the rows already written in the circular
  # buffer (logrow, notcurses.c:1780): without a render before the first line puttext lost lines and left empty ones.
  # "used to fit" does not scroll on the 6 old rows but does on the 4 new ones; "already scrolled" fits, and the render
  # that follows permuted it. When the first line is beyond the new rows, the scroll comes before the first write.
  it "su uno stdplane che scorre puttext di più righe non perde righe se la finestra è cambiata dopo l'ultimo render" do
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
      { 'più stretta' => [[6, 16], 8], 'più alta' => [[8, 20], 8], 'più bassa, entrava' => [[4, 20], 5],
        'più larga, già scorso' => [[6, 24], 4], 'a capo di nuovo' => [[6, 10], "aaaa bbbb cccc dddd\neeee"],
        'più bassa, da y: 5' => [[4, 20], 2, 5], 'più bassa, dal cursore' => [[4, 20], 2, nil] }.each do |name, (size, text, *y)|
        slave.winsize = [6, 20]
        Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
          std = nc.stdplane
          std.scrolling = true
          2.times { std.scrollup } if name.include?('già scorso')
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
    expect(out.lines(chomp: true)).to eq(["più stretta: 6x16 r3|r4|r5|r6|r7|r8", "più alta: 8x20 r1|r2|r3|r4|r5|r6|r7|r8",
      "più bassa, entrava: 4x20 r2|r3|r4|r5", "più larga, già scorso: 6x24 r1|r2|r3|r4||",
      "a capo di nuovo: 6x10 aaaa bbbb|cccc dddd|eeee|||", "più bassa, da y: 5: 4x20 ||r1|r2",
      "più bassa, dal cursore: 4x20 ||r1|r2"])
    expect(status.exitstatus).to eq(0), out
  end

  # The render before the first line comes after the checks of the text: a rejection does not call the resize callbacks,
  # does not resize the stdplane and does not become a TerminalTooSmallError. The combining mark opens a line, of width
  # 0, at 20 columns in the first two cases, only at 10 in the third one: there the rejection comes after the render,
  # with no line written.
  it "su uno stdplane che scorre puttext rifiuta un testo non valido prima del render" do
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
      { 'più stretta' => [{}, [6, 20], [6, 16], bad], 'sotto i margini' => [{ margins: [1, 2, 3, 4] }, [10, 26], [3, 5], bad],
        'rifiutato solo a 10' => [{}, [6, 20], [6, 10], "aaaa bbbb \u0301cccc\nfine"] }.each do |name, (opts, before, after, text)|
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
            error = 'nessun errore'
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
    expect(out.lines(chomp: true)).to eq(["più stretta: ArgumentError, render 0, callback 0, 6x20 \"\"",
      "sotto i margini: ArgumentError, render 0, callback 0, 6x20 \"\"",
      "rifiutato solo a 10: ArgumentError, render 1, callback 1, 6x10 \"\""])
    expect(status.exitstatus).to eq(0), out
  end

  it "su uno stdplane che scorre il render dopo \"\\n\" non corrompe l'heap sull'ultima riga (prima: abort di glibc)" do
    skip "serve libc_malloc_debug di glibc" unless File.exist?("/usr/lib/libc_malloc_debug.so.0")
    env = {"LD_PRELOAD" => "/usr/lib/libc_malloc_debug.so.0", "MALLOC_CHECK_" => "3"}
    out, status, timed_out = run_child(scroll_shrink_script("a\n0123456789X", row: 2, col: 0), timeout: 30, env: env)
    expect(timed_out).to be(false), out
    expect(out).to include("stdplane 4x11", "fine")
    expect(status.exitstatus).to eq(0), out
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
      puts "riga 2 #{std.contents(y: 2, rows: 1).inspect}"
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
      puts "riempite #{filled} letture #{CountReads::READS[0]} righe #{rows} colonne #{cols}"
    end
    puts 'fine'
  RUBY

  it "su un piano con un bitmap polyfill controlla i glifi larghi cella per cella (review di ICH-556)" do
    out, status, timed_out = run_child(bitmap_polyfill_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(status.exitstatus).to eq(0), out
    filled, reads, rows, cols = out[/riempite \d+ letture \d+ righe \d+ colonne \d+/].to_s.scan(/\d+/).map(&:to_i)
    expect(filled).to eq(rows * cols), out
    expect(reads).to be >= rows * (cols - 1), out
  end

  # ICH-493 (option A, chosen by the maintainer): at raises PlaneError on every plane with a bitmap, sixel included,
  # like contents; before, it returned the sequence of the sprixel (sixel) or caused a SIGSEGV (kitty after the render).
  it "su un piano con un bitmap at solleva PlaneError, erase_region, gradient e polyfill funzionano come prima" do
    out, status, timed_out = run_child(bitmap_plane_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("at Notcurses::PlaneError", "contents Notcurses::PlaneError", "erase_region ok", "gradient ok", "polyfill ok", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-487 (review): the fallback of half_at called ncplane_at_yx also on planes with a bitmap.
  it "su un piano con un bitmap kitty già disegnato le scritture sollevano PlaneError (prima: SIGSEGV)" do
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
      puts "colonne #{bm.dims[1]} scritture #{free.inspect}"
    end
    puts 'fine'
  RUBY

  [false, true].each do |kitty|
    it "su un piano con un bitmap #{kitty ? "Kitty" : "sixel"} il resize rilascia gli EGC delle celle perse (prima: pool pieno)" do
      out, status, timed_out = run_child(bitmap_resize_script(kitty: kitty), timeout: 60)
      expect(timed_out).to be(false), out
      expect(out).to include(kitty ? "pixel kitty_animated" : "pixel sixel", "colonne 7 scritture [1, 1]", "fine")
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
          abort "marcatore #{mark} non arrivato" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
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
          puts "#{name}: righe #{(covered - drawn).empty? ? 'riscritte' : 'non riscritte'}"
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
        try.call('move del genitore, resize') { |m, parent| parent.move(3, 0) && m.resize(8, 24) }
        try.call('move, erase') { |m| m.move(1, 4).erase }
        try.call('move, distruzione') { |m| m.move(1, 4).family_destroy }
        try.call('move, blit') { |m| blit.call(m.move(1, 4)) }
        blit.call(nc.stdplane.create_child(rows: 4, cols: 8, y: 18, x: 40))
        frame.call('<bitmap>') { nc.render }
        bitmaps = ->(out) { out.scan(KITTY ? /\e_G(?!a=d)/n : /\eP[0-9;]*q/n).empty? ? 'senza bitmap' : 'con il bitmap' }
        out = frame.call('<refresh>') { nc.refresh }
        puts "refresh: #{out.count('x')} celle, #{bitmaps.call(out)}"
        puts "poi render: #{bitmaps.call(frame.call('<render>') { nc.render })}"
      end
      puts 'fine'
    RUBY
  end

  [false, true].each do |kitty|
    it "le righe di un bitmap #{kitty ? "Kitty" : "sixel"} si riscrivono solo se lo spostamento è l'ultimo passo (ICH-760)" do
      out, status, timed_out = run_child(bitmap_margins_script(kitty: kitty), timeout: 60)
      expect(timed_out).to be(false), out
      expect(out.lines(chomp: true)).to eq([kitty ? "pixel kitty_animated" : "pixel sixel",
        "boom, 8x24 in 1,4", "resize_marginalized: righe riscritte", "move, resize: righe non riscritte",
        "move del genitore, resize: righe non riscritte", "move, erase: righe non riscritte",
        "move, distruzione: righe non riscritte", "move, blit: righe non riscritte",
        "refresh: 1920 celle, senza bitmap", "poi render: con il bitmap", "fine"])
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
      sprite = ->(pl) { pl.send(:internals, pl.to_ptr)[:sprite].null? ? 'staccato' : 'attaccato' }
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
      puts "braille prima #{before} dopo #{read.call(pl, 0)} bitmap #{sprite.call(pl)}"

      # row 1 with the glyphs, then one scroll: logical row 0 is physical row 1
      pl = bitmap.call(2, 32, scroll: true) do |p|
        p.putstr('abcdefghij', y: 0, x: 0)
        p.putstr('漢字漢字ab', y: 1, x: 0)
      end
      pl.scrollup
      logrow = pl.send(:internals, pl.to_ptr)[:logrow]
      before = read.call(pl, 0)
      braille.call(pl)
      puts "scroll logrow #{logrow} prima #{before} dopo #{read.call(pl, 0)} bitmap #{sprite.call(pl)}"

      # the fills over a right half: polyfill from (0, 1) fills all the right halves, cells with EGC ""
      {erase_region: ->(p) { p.erase_region(0, 1, 1, 1) },
       gradient: ->(p) { p.gradient('g', 0, 0, 0, 0, x: 1, rows: 1, cols: 1) },
       polyfill: ->(p) { p.polyfill('x', y: 0, x: 1) }}.each do |name, fill|
        pl = bitmap.call(4, 32) { |p| p.putstr('漢字漢字ab', y: 0, x: 0) }
        fill.call(pl)
        puts "#{name} dopo #{read.call(pl, 0)} bitmap #{sprite.call(pl)}"
      end
    end
    puts 'fine'
  RUBY

  [false, true].each do |kitty|
    it "su un piano con un bitmap #{kitty ? "kitty" : "sixel"} un blit :braille su metà glifo svuota l'altra metà (prima: orfana)" do
      out, status, timed_out = run_child(bitmap_braille_script(kitty: kitty), timeout: 30)
      expect(timed_out).to be(false), out
      expect(out).to include(kitty ? "pixel kitty_animated" : "pixel sixel",
        "braille prima LRLRLRLRnn dopo .nn.LRLRnn bitmap attaccato",
        "scroll logrow 1 prima LRLRLRLRnn dopo .nn.LRLRnn bitmap attaccato",
        "erase_region dopo ..LRLRLRnn bitmap attaccato", "gradient dopo .nLRLRLRnn bitmap attaccato",
        "polyfill dopo .n.n.n.nnn bitmap attaccato", "fine")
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
        'staccato'
      rescue Notcurses::PlaneError
        'attaccato'
      end
      puts "autogrow #{host.autogrow?} bitmap #{bitmap} resize #{seen.size}"
    end
    puts 'fine'
  RUBY

  it "accendere l'autogrow su un piano con un bitmap che ha fatto scroll non stacca il bitmap" do
    out, status, timed_out = run_child(scrolled_bitmap_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("pixel sixel", "logrow 1", "autogrow true bitmap attaccato resize 0", "fine")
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
        next :illeggibile if ffi.ncplane_at_yx_cell(pl.to_ptr, 0, x, cell).negative?

        half = if ffi.nccell_wide_left_p(cell) then :left
               elsif ffi.nccell_wide_right_p(cell) then :right
               else :none
               end
        ffi.nccell_release(pl.to_ptr, cell)
        half
      end
      puts "riga 0 #{halves.join(' ')}"
      # over an orphaned right half in column 3 the C code would also erase cell 4 (notcurses.c:1959-1965)
      pl.putstr('中', y: 0, x: 2)
      puts "scrittura larga #{pl.contents(y: 0, rows: 1) == '漢中ab'} #{pl.contents(y: 1, rows: 1) == 'VWXYZ'}"
    end
    puts 'fine'
  RUBY

  it "un blit :pixel sopra glifi larghi li lascia interi (prima: metà destre orfane, tolto il bitmap)" do
    out, status, timed_out = run_child(pixel_over_glyphs_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("pixel sixel", "riga 0 left right left right none none", "scrittura larga true true", "fine")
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
          "#{halves} scrittura #{pl.contents(y: 0, rows: 1).inspect} #{pl.contents(y: 1, rows: 1).inspect}"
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
        'secondo' => lambda do |pl|
          blit.call(pl, 32, 40)
          nc.render
          blit.call(pl, 32, 24)
          unveil.call(pl, 3, 5)
        end,
        'uno' => lambda do |pl|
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
            'nessun errore'
          rescue RuntimeError => e
            e.message
          end
          "#{error} #{pl.dims.inspect} #{read.call(pl, *pl.dims)}"
        end,
        # Review of PR #56: the callback of a child widens again the plane that the blit has just shrunk, and the cut
        # half is no longer in the last column when the blit returns.
        'riallarga' => lambda do |pl|
          widen.call(pl, false)
          blit.call(pl, 32, 24)
          unveil.call(pl, 3, 6)
        end,
        'riallarga e solleva' => lambda do |pl|
          widen.call(pl, true)
          error = begin
            blit.call(pl, 32, 24)
            'nessun errore'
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
    expect(out).to include("base: LR... .LR.. ..... scrittura \"漢中\" \"A漢\"\n", "top: LR... .LR.. .....\n",
      "scroll: #{scroll}\n", "secondo: LR... .LR.. .....\n",
      "uno: bitmap true ...\n", "blit_rgba: bitmap true LR... .LR.. .....\n",
      "callback: boom #{callback}\n", "riallarga: LR.... .LR... ......\n",
      "riallarga e solleva: boom #{widened}\n", "fine\n")
    expect(out).not_to include("invoked on a sprixel plane")
  end

  it "un blit :pixel che restringe il piano non lascia la metà sinistra di un glifo largo tagliato (sixel)" do
    out, status, timed_out = run_child(pixel_cut_glyphs_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("pixel sixel")
    expect_no_cut_glyphs(out, scroll: ".LR.. ..... LR...", callback: "[3, 3] LR. .LR ...",
      widened: "[3, 5] LR... .LR.. .....")
    expect(status.exitstatus).to eq(0), out
  end

  it "un blit :pixel che restringe il piano non lascia la metà sinistra di un glifo largo tagliato (kitty)" do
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
          yx == [6 + want[0], 3 + want[1]] ? 'come child' : "yx #{yx.inspect} figlio #{want.inspect}"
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
        puts "figlio: #{place.call(pl, {y: :bottom, x: :right})} relativo #{kid.yx.inspect} " \
             "assoluto #{kid.abs_yx == pl.abs_yx.zip([1, 2]).map(&:sum)}"
        pl.family_destroy
        # the resize callback of a child raises: the C code has already shrunk the plane and returns NULL
        pl = fresh.call
        pl.create_child(rows: 1, cols: 1, resize: ->(_p) { raise 'boom' })
        error = begin
          image.call { |v| v.blit(plane: pl, blitter: :pixel, scale: :none, y: :bottom, x: :right) }
          'nessun errore'
        rescue RuntimeError => e
          e.message
        end
        puts "solleva: #{error} yx #{pl.yx.inspect}"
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
        puts "riallarga: dentro #{y >= 6 && x >= 3 && y + rows <= 10 && x + cols <= 13} dims #{[rows, cols].inspect}"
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
        puts "sposta nel callback: #{place.call(pl, {y: :bottom, x: :right})}"
        pl.family_destroy
        pl = fresh.call
        mover.call(pl, 7, 7)
        image.call { |v| v.blit(plane: pl, blitter: :pixel, scale: :none, y: :bottom, x: 0) }
        puts "sposta nel callback, x numerico: yx #{pl.yx.inspect}"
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
        puts "confine: piano #{edge.call(false).inspect} figlio #{edge.call(true).inspect}"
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
          'nessun errore'
        rescue Notcurses::VisualError
          'VisualError'
        end
        puts "ancora: #{again.inspect} numerico #{numeric}"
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
      expect(out).to include("#{name}: come child #{rows}\n")
    end
    expect(out).to include("figlio: come child relativo [1, 2] assoluto true\n", "solleva: boom yx [6, 3]\n", "riallarga: dentro true",
      "ancora: #{again} numerico VisualError\n", "sposta nel callback: come child\n", "confine: #{edge}\n",
      "sposta nel callback, x numerico: yx #{numeric_x}\n", "stream callback: [[14, 3], [14, 3], [14, 3], [14, 3]]\n",
      "half: yx [6, 3] dims [4, 10]\n", "stream top: [[3, 3], [3, 4], [3, 5], [3, 6]]\n",
      "stream center: #{kept}\n", "fine\n")
  end

  it "un blit :pixel con y: e x: simbolici allinea l'immagine dentro l'area del piano (sixel)" do
    out, status, timed_out = run_child(pixel_align_script, timeout: 40)
    expect(timed_out).to be(false), out
    expect(out).to include("pixel sixel")
    expect_pixel_align(out, rows: "0ab|1AB|2jk|", kept: "[[8, 3], [8, 4], [8, 5], [8, 6]]",
      again: "[[7, 3], [8, 3]]", edge: "piano [[6, 10], [2, 3]] figlio [[-1, 7], [3, 3]]",
      numeric_x: "[7, 7]")
    expect(status.exitstatus).to eq(0), out
  end

  it "un blit :pixel con y: e x: simbolici allinea l'immagine dentro l'area del piano (kitty)" do
    out, status, timed_out = run_child(pixel_align_script(kitty: true), timeout: 40)
    expect(timed_out).to be(false), out
    expect(out).to include("pixel kitty_animated")
    expect_pixel_align(out, rows: "0ab|1AB||", kept: "[[8, 3], [8, 4], [8, 5], [8, 6]]",
      again: "[[8, 3], [10, 3]]", edge: "piano [[6, 10], [2, 3]] figlio [[0, 7], [2, 3]]",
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

  it ":quad, :sextant e :octant sopra metà di un glifo largo lasciano vuota l'altra metà (terminale foot)" do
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

  it "il controllo dei bordi vale per il piano C: un glifo scritto da un secondo wrapper e tagliato non rompe la riga sotto" do
    out, status, timed_out = run_child(two_wrappers_script(1), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include('riga 2 "WXYZ"', "fine")
    expect(status.exitstatus).to eq(0), out
  end

  it "il glifo tagliato sull'ultima riga, scritto da un secondo wrapper, non corrompe l'heap (prima: abort di glibc)" do
    skip "serve libc_malloc_debug di glibc" unless File.exist?("/usr/lib/libc_malloc_debug.so.0")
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
    abort 'stdout non ripristinato: il terminale non ha ricevuto "fine" dopo lo stop' unless seen.include?('fine')
    STDERR.puts "stop #{seen[/mark\r?\n(.*)fine/m, 1].inspect}"
  RUBY

  it "Direct#close con output: su un file e lo stdout sul terminale non scrive il reset sul terminale (prima: SIGSEGV)" do
    Dir.mktmpdir do |dir|
      out, status, timed_out = run_child(direct_stop_tty_script(File.join(dir, "out")), timeout: 20)
      expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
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
    abort 'precondizione: i fd 0 e 1 non condividono il file aperto' unless shared

    before = fds
    d = Notcurses::Direct.new(termtype: 'xterm-256color')
    STDERR.puts "fd 1 non bloccante #{nonblock?(1)}"
    case mode
    when 'fork'
      d.putstr('PENDING_TOKEN')
      pid = fork
      exit if pid.nil? # at exit libc flushes the stdio buffers copied from the parent
      Process.wait(pid)
    when 'redirect'
      File.open(ENV.fetch('NC_FILE'), 'w') { |file| STDOUT.reopen(file) }
      d.putstr("DOPO_REDIRECT\n").flush
    else
      d.putstr('x' * 65_536).flush
      STDERR.puts 'putstr ok'
    end
    d.close
    STDERR.puts "fd prima #{before} dopo #{fds}, fd 1 non bloccante dopo close #{nonblock?(1)}"
    STDOUT.write("RUBY_AFTER_CLOSE\n")
  RUBY

  # @return [Array(String, String)] the output of the child and the bytes read by the terminal
  def run_direct_shared_tty(mode, env: {})
    skip "/proc e TIOCSCTTY: solo Linux" unless RUBY_PLATFORM.include?("linux")

    terminal = SlowTerminal.new(100_000)
    env = env.merge("NC_TTY" => terminal.path, "NC_MODE" => mode)
    out, status, timed_out = run_child(direct_shared_tty_script, timeout: 30, env:)
    log = terminal.drain
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out[/fd prima (\d+)/, 1]).to eq(out[/dopo (\d+)/, 1]), "fd rimasti aperti dopo close:\n#{out}"
    # the stop of notcurses puts back the flag from before the init (in.c:2663):
    # off
    expect(out).to include("fd 1 non bloccante dopo close false")
    [out, log]
  ensure
    terminal&.close
  end

  # The whole text, then the reset of the C stop (OP and SGR0, notcurses.c:60-70): with output: nil fd 1 stays on the
  # terminal during the stop. Then the stdout of Ruby, still on the terminal.
  def expect_text_then_reset(log)
    expect(log.scan(/x{10,}/).sum(&:size)).to eq(65_536)
    reset = log.index("\e[39;49m\e(B\e[m", log.rindex("x"))
    expect(reset).not_to be_nil, "il reset dello stop non è arrivato al terminale dopo il testo:\n#{log[-300..].inspect}"
    expect(log.index("RUBY_AFTER_CLOSE", reset)).not_to be_nil
  end

  it "Direct con output: nil e lo stdout che condivide il file aperto di stdin scrive 64 KB su un terminale lento" do
    out, log = run_direct_shared_tty("reopen")
    # the shared fd 1 stays nonblocking: Direct writes to an open of the terminal of its own
    expect(out).to include("fd 1 non bloccante true", "putstr ok")
    expect_text_then_reset(log)
  end

  it "Direct con output: nil spegne O_NONBLOCK del fd 1 condiviso quando non può riaprire il terminale" do
    out, log = run_direct_shared_tty("devtty")
    expect(out).to include("fd 1 non bloccante false", "putstr ok")
    expect_text_then_reset(log)
  end

  it "Direct con output: nil resta sul terminale dopo un reopen dello stdout, e lo stop non scrive il reset nel file" do
    Dir.mktmpdir do |dir|
      file = File.join(dir, "out")
      _, log = run_direct_shared_tty("redirect", env: {"NC_FILE" => file})
      expect(log).to include("DOPO_REDIRECT")
      expect(File.binread(file)).to eq("RUBY_AFTER_CLOSE\n")
    end
  end

  it "il testo di Direct con output: nil sul terminale non svuotato prima di un fork arriva una volta sola" do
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

  it "dopo new con output: nil sul terminale il programma scrive su $stdout senza IOError (Direct e Context)" do
    terminal = SlowTerminal.new(100_000)
    out, status, timed_out = run_child(init_fd1_tty_script, timeout: 60, env: {"NC_TTY" => terminal.path})
    terminal.drain
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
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

  it "durante Direct.new con output: nil e lo stdout su una pipe una scrittura in attesa sul fd 1 non solleva IOError" do
    out, status, timed_out = run_child(init_fd1_pipe_script, timeout: 60)
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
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
      STDERR.puts "Direct #{round} #{scribe.value} fd1=#{pipe ? 'pipe' : 'altro'}"
    end
  RUBY

  it "durante Direct#close con output: su un file una scrittura in attesa sul fd 1 non solleva IOError (prima: IOError su Ruby 3.1-3.4)" do
    Dir.mktmpdir do |dir|
      out, status, timed_out = run_child(close_fd1_pipe_script, timeout: 60, env: {"NC_DIR" => dir})
      expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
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

  it "con cursor: false il reader lascia nascosto il cursore del terminale; con cursor: true lo mostra (prima: sempre acceso)" do
    out, status, timed_out = run_child(reader_cursor_script([false, true]), timeout: 30)
    expect(timed_out).to be(false), out
    expect(status.exitstatus).to eq(0), out
    expect(out.lines.grep(/^cursor: false/)).to eq(%w[write backspace move_left].map { |op| "cursor: false #{op} \"\\e[?25l\"\n" })
    expect(out).to include('cursor: true write "\e[?25h"', "fine")
    expect(out.lines.grep(/^cursor: true/)).not_to include(a_string_including("25l"))
  end

  it "con cursor: false il reader lascia nascosto il cursore anche dopo un reader con cursor: true (ICH-580, prima: acceso)" do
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
            puts "callback: nessun errore, dims #{pl.dims.inspect}"
          rescue Notcurses::Error => e
            puts "callback: #{e.class.name[/\w+\z/]} #{e.message}"
            puts "callback: causa #{e.cause.class.name[/\w+\z/]} #{e.cause.message}" if e.cause
            puts "callback: dims #{pl.dims.inspect}"
          end
        end
        pl.public_send(CALL)
        puts "callback chiamato: #{calls.positive?}"
        puts "dopo la rotazione: dims #{pl.dims.inspect}"
        child.set_resize_callback(callback: nil)
        draw.call # once the rotation has finished the guard is off: the advice of the message is true
        puts "di nuovo: ok, dims #{pl.dims.inspect}"
        GC.start
        pl.close
      end
      puts 'fine'
    RUBY
  end

  def expect_pixel_refused(what, call:, **opts)
    out, status, timed_out = run_child(rotating_pixel_script(call: call, **opts), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("callback: PlaneError #{what} durante Plane##{call} dello stesso piano",
      "riprova dopo la rotazione", "callback: dims [20, 20]", "callback chiamato: true",
      "dopo la rotazione: dims [20, 20]", "di nuovo: ok", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  %w[rotate_cw rotate_ccw].product([false, true]).each do |call, kitty|
    it "Visual#blit con :pixel sul piano in #{call} solleva PlaneError (#{kitty ? "kitty" : "sixel"}; prima: SIGSEGV)" do
      expect_pixel_refused("il blit :pixel", call: call, how: :blit, kitty: kitty)
    end
  end

  %i[blit_rgba blit_bgrx blit_rgb_loose blit_rgb_packed].each do |how|
    it "Visual.#{how} con :pixel sul piano in rotazione solleva PlaneError (prima: SIGSEGV)" do
      expect_pixel_refused("il blit :pixel", call: "rotate_cw", how: how)
    end
  end

  it "Visual#stream con :pixel sul piano in rotazione solleva PlaneError (prima: double free)" do
    expect_pixel_refused("lo stream :pixel", call: "rotate_cw", how: :stream)
  end

  # The cell blitters do not resize the plane, and child: true draws in a new plane: they stay allowed.
  {half: "un blit di celle", child: "un blit :pixel con child: true",
   packed_half: "Visual.blit_rgb_packed con un blitter di celle (ICH-736: prima VisualError)"}.each do |how, name|
    it "#{name} sul piano in rotazione resta permesso (ICH-681)" do
      out, status, timed_out = run_child(rotating_pixel_script(how: how), timeout: 30)
      expect(timed_out).to be(false), out
      expect(out).to include("callback: nessun errore, dims [20, 20]", "dopo la rotazione: dims [20, 20]",
        "di nuovo: ok", "fine")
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
              puts "rotazione sospesa: #{suspended}"
            end
            STOP ? :stop : nil
          end
          puts "stream: #{finished ? "finito" : "fermato dal blocco"} dopo #{frames} frame"
        rescue Notcurses::PlaneError => e
          puts "stream: PlaneError dopo #{frames} frame: #{e.message}"
        end
        fiber.resume
        GC.start
        pl.close
      end
      puts 'fine'
    RUBY
  end

  it "Visual#stream con :pixel si ferma con PlaneError se la rotazione del piano comincia a stream avviato (ICH-681)" do
    out, status, timed_out = run_child(rotating_stream_fiber_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("rotazione sospesa: true",
      "stream: PlaneError dopo 1 frame: lo stream :pixel durante Plane#rotate_cw dello stesso piano",
      "fiber: rotate_cw ok, dims [20, 20]", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # Review of ICH-681: after :stop the C code returns without other blits (ffmpeg.c:544-549), so the check after the
  # frame is not needed and stream returns false as its YARD says (before: PlaneError).
  it "Visual#stream con :pixel fermato dal blocco restituisce false anche con il piano in rotazione (ICH-681)" do
    out, status, timed_out = run_child(rotating_stream_fiber_script(stop: true), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("rotazione sospesa: true", "stream: fermato dal blocco dopo 1 frame",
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
          puts "fiber sospeso: #{held.alive?}"
        else
          held = Notcurses::Visual.from_file(MKV).enum_for(:stream, plane: pl)
          held.next
          puts 'enumerator sospeso nel blocco'
        end
      end
      puts 'fine'
      exit 7
    RUBY

  {rotate: "nel callback di resize di Plane#rotate_cw", stream: "nel blocco di Visual#stream (Enumerator)"}
    .each do |kind, where|
    it "un Fiber sospeso #{where} e mai ripreso non manda in crash l'uscita del processo (ICH-737)" do
      3.times do
        out, status, timed_out = run_child(suspended_callback_exit_script(kind), timeout: 30)
        expect(timed_out).to be(false), out
        expect(out).to include((kind == :rotate) ? "fiber sospeso: true" : "enumerator sospeso nel blocco", "fine")
        expect(status.exitstatus).to eq(7), "stato #{status.inspect}\n#{out}"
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
            puts "#{mode}: #{e.message}, stream nuovo dopo 0,1 s #{first - start >= 0.09}"
            host.close
            v.close
            next
          end
          line = "#{mode}: stream #{stopped} intervallo #{(deadlines[1] - deadlines[0]).round(2)}"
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

  it "stream :pixel: un blit dello stesso visual dal callback di resize non cambia la durata del frame (ICH-748)" do
    out, status, timed_out = run_child(stream_resize_script(%w[nessuno blit create_plane]), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("nessuno: stream false intervallo 0.1", "blit: stream false intervallo 0.1",
      "create_plane: stream false intervallo 0.1", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # Third review of PR #86: a resize callback that raises stops the stream after a successful decode.
  it "stream :pixel: dopo un'eccezione del callback di resize lo stream nuovo ha i tempi del frame (ICH-748)" do
    out, status, timed_out = run_child(stream_resize_script(%w[raise]), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("raise: callback, stream nuovo dopo 0,1 s true", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  it "stream :pixel: un decode fino alla fine dal callback di resize, poi :stop e blit (ICH-748; prima: SIGABRT)" do
    out, status, timed_out = run_child(stream_resize_script(%w[decode]), timeout: 30)
    expect(timed_out).to be(false), out
    expect(status.exitstatus).to eq(0), out
    expect(out).to include("decode: stream false", "blit ffffff", "fine")
  end

  # ICH-750, ICH-751: :pixel blit on an existing plane (rejection of the wide or degenerate geometry before the C call)
  # and child: true (size of the child). Fake pixel terminal, 8x16 cells.
  describe "blit :pixel su un piano esistente e child: true (ICH-750, ICH-751)" do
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
            puts "prima dims #{pl.dims.inspect} yx #{pl.yx.inspect} sprite_null #{st ? st[:sprite].null? : :no_internals}"
            err = begin
              v.blit(plane: pl, blitter: :pixel, scale: :stretch, pxoffx: 5)
              nil
            rescue Notcurses::Error => e
              e
            end
            st = pl.send(:internals, pl.to_ptr)
            puts "rifiuto #{err.class.name[/\w+\z/]}: #{err.message}" if err
            puts "dopo dims #{pl.dims.inspect} yx #{pl.yx.inspect} sprite_null #{st ? st[:sprite].null? : :no_internals}"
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
            uguali = !blit_err.nil? && blit_err.class == geom_err.class && blit_err.message == geom_err.message
            puts "uguali #{uguali}"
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
          puts "dopo dims #{pl.dims.inspect} yx #{pl.yx.inspect} sprite_null #{sprite_null} " \
               "testo #{pl.contents(y: 0, rows: 1).inspect}"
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
            puts "dopo dims #{pl.dims.inspect} yx #{pl.yx.inspect} sprite_null #{sprite_null} " \
                 "testo #{pl.contents(y: 0, rows: 1).inspect}"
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
            'degenere' => lambda do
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
            esito = begin
              attempt.call
              'nessun errore'
            rescue Notcurses::Error => e
              "#{e.class.name[/\w+\z/]} (#{e.message})"
            end
            puts "#{name}: snapshot uguale #{NcHelpers.plane_snapshot(pl) == before} yx uguale #{pl.yx == yx} " \
                 "esito #{esito}"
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
          testo = begin
            pl.contents(y: 0, rows: 1)
          rescue Notcurses::Error => e
            "errore #{e.class.name[/\w+\z/]}"
          end
          puts "esito #{err ? "#{err.class.name[/\w+\z/]}: #{err.message}" : 'nessun errore'} " \
               "frames #{frames} dims #{pl.dims.inspect} yx #{pl.yx.inspect} sprite_null #{sprite_null} " \
               "testo #{testo.inspect}"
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
          esito = begin
            film.stream(blitter: :pixel, scale: :stretch, pxoffx: 1) do |plane, _|
              frames << plane.dims[1]
              nil
            end
          rescue Notcurses::Error => e
            "#{e.class.name[/\w+\z/]}: #{e.message}"
          end
          puts "esito #{esito} colonne #{frames.inspect}"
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
            stato = if err
              "#{err.class.name[/\w+\z/]} degenere " \
                "#{err.is_a?(Notcurses::VisualError) && err.message.include?('bitmap :pixel degenere')}"
            else
              'ok'
            end
            puts "#{name}: #{stato} dims #{pl.dims.inspect} yx #{pl.yx.inspect}"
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
              uguali = [geom.rcelly, geom.rcellx] == child.dims
              puts "#{name}: geom #{geom.rcelly}x#{geom.rcellx} child #{child.dims.inspect} yx #{child.yx.inspect} uguali #{uguali}"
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

      it "con :pixel :stretch pxoffx: 5 rifiuta senza toccare il piano, poi pxoffx: 0 riesce (#{terminal}) (ICH-750)" do
        out, status, timed_out = run_child(pixel_fit_blit_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}",
          "prima dims [4, 10] yx [2, 3] sprite_null false",
          "dopo dims [4, 10] yx [2, 3] sprite_null false",
          "pxoffx zero ok true", "fine")
        expect(out[/^rifiuto VisualError: .*$/].to_s).to include("il bitmap :pixel occupa 11 colonne, il piano ne ha 10",
          "pxoffx: 0")
      end

      it "con :scale [0, 5] riesce e [5, 5] rifiuta le 11 colonne (#{terminal}) (ICH-750)" do
        out, status, timed_out = run_child(pixel_fit_scale_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}", "scale 0,5 ok true", "fine")
        expect(out[/^scale 5,5 .*$/].to_s).to include("VisualError", "il bitmap :pixel occupa 11 colonne, il piano ne ha 10",
          "pxoffx: 0")
        # the advice promises only the width: with pxoffx: 0 the 1x84 bitmap stays degenerate (rule 22)
        expect(out[/^1x84 pxoffx 5 .*$/].to_s).to include("VisualError", "occupa 11 colonne",
          "con pxoffx: 0 il bitmap non supera la larghezza del piano")
        expect(out[/^1x84 pxoffx 5 .*$/].to_s).not_to include("entra")
        expect(out[/^1x84 pxoffx 0 .*$/].to_s).to include("VisualError", "bitmap :pixel degenere", "in 0x10 celle")
      end

      it "geometry solleva lo stesso VisualError di blit con le stesse opzioni (#{terminal}) (ICH-750)" do
        out, status, timed_out = run_child(pixel_fit_geometry_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}", "uguali true", "fine")
        expect(out[/^blit VisualError: .*$/].to_s).to include("il bitmap :pixel occupa 11 colonne, il piano ne ha 10",
          "pxoffx: 0")
        expect(out[/^geometry VisualError: .*$/].to_s).to include("il bitmap :pixel occupa 11 colonne, il piano ne ha 10",
          "pxoffx: 0")
      end

      it "Visual.blit_rgba con :pixel e pxoffx: 5 solleva lo stesso errore e lascia il piano (#{terminal}) (ICH-750)" do
        out, status, timed_out = run_child(pixel_fit_rgba_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}",
          "dopo dims [4, 10] yx [2, 3] sprite_null true testo \"abc\"", "fine")
        expect(out[/^blit_rgba VisualError: .*$/].to_s).to include("il bitmap :pixel occupa 11 colonne, il piano ne ha 10",
          "pxoffx: 0")
      end

      it "un blit :pixel rifiutato con y: :bottom non sposta il piano (#{terminal}) (ICH-750)" do
        out, status, timed_out = run_child(pixel_fit_bottom_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}",
          "dopo dims [4, 10] yx [2, 3] sprite_null true testo \"abc\"", "fine")
        expect(out[/^blit VisualError: .*$/].to_s).to include("il bitmap :pixel occupa 11 colonne, il piano ne ha 10",
          "pxoffx: 0")
      end

      it "ogni rifiuto :pixel prima del C lascia intatto un piano occupato con l'egcpool pieno (#{terminal}) (ICH-750)" do
        out, status, timed_out = run_child(pixel_fit_snapshot_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}", "fine",
          "blit: snapshot uguale true yx uguale true esito VisualError (il bitmap :pixel occupa 11 colonne",
          "bottom: snapshot uguale true yx uguale true esito VisualError (il bitmap :pixel occupa 11 colonne",
          "degenere: snapshot uguale true yx uguale true esito VisualError (bitmap :pixel degenere",
          "blit_rgba: snapshot uguale true yx uguale true esito VisualError (il bitmap :pixel occupa 11 colonne",
          "stream: snapshot uguale true yx uguale true esito VisualError (il bitmap :pixel occupa 11 colonne",
          "stream geom: snapshot uguale true yx uguale true esito VisualError (ncvisual_geom fallita")
      end

      it "stream(plane:) con :pixel e pxoffx: 5 solleva VisualError prima del C e lascia il testo (#{terminal}) (ICH-750)" do
        out, status, timed_out = run_child(stream_pixel_fit_script(kitty: kitty, pxoffx: 5), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}",
          "frames 0 dims [4, 10] yx [2, 3] sprite_null true testo \"testo\"", "fine")
        expect(out[/^esito VisualError: .*$/].to_s).to include("il bitmap :pixel occupa 11 colonne, il piano ne ha 10",
          "pxoffx: 0")
      end

      it "stream(plane:) con :pixel e pxoffx: 8 solleva VisualError e lascia il testo (#{terminal}) (ICH-750)" do
        out, status, timed_out = run_child(stream_pixel_fit_script(kitty: kitty, pxoffx: 8), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}", "esito VisualError: ",
          "frames 0 dims [4, 10] yx [2, 3] sprite_null true testo \"testo\"", "fine")
      end
    end

    it "su un piano di 80 colonne :pixel :stretch pxoffx: 5 riesce su sixel e rifiuta su Kitty, :scale 1x1000 è degenere (ICH-750)" do
      out_sixel, status_sixel, timed_out_sixel = run_child(pixel_fit_wide_script(kitty: false), timeout: 30)
      expect(timed_out_sixel).to be(false), out_sixel
      expect(status_sixel.exitstatus).to eq(0), out_sixel
      expect(out_sixel).to include("pixel sixel", "blit ok dims [2, 80]", "fine")
      # on sixel the width fits in 80 columns, but the scaling truncates the height to 0
      expect(out_sixel[/^scale 1x1000 .*$/].to_s).to include("VisualError", "bitmap :pixel degenere", "in 0x80 celle")
      expect(out_sixel[/^stretch 1x80 .*$/].to_s).to include("VisualError", "bitmap :pixel degenere", "in 1x80 celle")
      out_kitty, status_kitty, timed_out_kitty = run_child(pixel_fit_wide_script(kitty: true), timeout: 30)
      expect(timed_out_kitty).to be(false), out_kitty
      expect(status_kitty.exitstatus).to eq(0), out_kitty
      expect(out_kitty).to include("pixel kitty_animated", "fine")
      expect(out_kitty[/^blit VisualError: .*$/].to_s).to include("il bitmap :pixel occupa 81 colonne, il piano ne ha 80",
        "pxoffx: 0")
      expect(out_kitty[/^scale 1x1000 .*$/].to_s).to include("VisualError", "bitmap :pixel degenere")
      # without the sixel ceiling the height stays 16 px: Kitty rejects for the width, as in the blit above
      expect(out_kitty[/^stretch 1x80 .*$/].to_s).to include("VisualError", "il bitmap :pixel occupa 81 colonne, il piano ne ha 80")
    end

    it "stream senza plane: con :stretch e pxoffx: 1 fallisce dal secondo frame su Kitty e non su sixel (ICH-750)" do
      out_kitty, status_kitty, timed_out_kitty = run_child(stream_no_plane_script(kitty: true), timeout: 30)
      expect(timed_out_kitty).to be(false), out_kitty
      expect(status_kitty.exitstatus).to eq(0), out_kitty
      expect(out_kitty).to include("pixel kitty_animated", "esito VisualError: ncvisual_stream fallita (-1) colonne [81]",
        "fine")
      out_sixel, status_sixel, timed_out_sixel = run_child(stream_no_plane_script(kitty: false), timeout: 30)
      expect(timed_out_sixel).to be(false), out_sixel
      expect(status_sixel.exitstatus).to eq(0), out_sixel
      expect(out_sixel).to include("pixel sixel", "esito true colonne [81, 80, 80, 80]", "fine")
    end

    it "un blit :pixel :scale con geometria degenere solleva VisualError degenere e il close non abortisce (sixel) (ICH-750)" do
      out, status, timed_out = run_child(degenerate_pixel_script(kitty: false), timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("pixel sixel",
        "1x1000 scale: VisualError degenere true dims [4, 10] yx [2, 3]", "1x1000 scale: close ok",
        "1000x1 scale: VisualError degenere true dims [4, 10] yx [2, 3]", "1000x1 scale: close ok",
        "pxoffy13 scale: VisualError degenere true dims [1, 10] yx [2, 3]", "pxoffy13 scale: close ok",
        "1x1000 stretch: ok dims [4, 10] yx [2, 3]", "1x1000 stretch: close ok",
        "1000x1 stretch: ok dims [4, 10] yx [2, 3]", "1000x1 stretch: close ok", "fine")
    end

    it "un blit :pixel :scale con geometria degenere solleva VisualError degenere e il close non abortisce (kitty) (ICH-750)" do
      out, status, timed_out = run_child(degenerate_pixel_script(kitty: true), timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("pixel kitty_animated",
        "1x1000 scale: VisualError degenere true dims [4, 10] yx [2, 3]", "1x1000 scale: close ok",
        "1000x1 scale: VisualError degenere true dims [4, 10] yx [2, 3]", "1000x1 scale: close ok",
        "1x1000 stretch: ok dims [4, 10] yx [2, 3]", "1x1000 stretch: close ok",
        "1000x1 stretch: ok dims [4, 10] yx [2, 3]", "1000x1 stretch: close ok", "fine")
    end

    it "child: true :stretch fissa le misure del figlio su sixel (ICH-751)" do
      out, status, timed_out = run_child(child_pixel_fit_script(kitty: false), timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("pixel sixel",
        "stretch R=2: geom 3x10 child [3, 10] yx [0, 0] uguali true",
        "stretch R=3: geom 3x10 child [3, 10] yx [0, 0] uguali true",
        "stretch R=1 pxoffy15: geom 3x10 child [3, 10] yx [0, 0] uguali true",
        "stretch R=2 pxoffx5: geom 3x11 child [3, 11] yx [0, 0] uguali true",
        "stretch R=2 bottom right off5: geom 3x11 child [3, 11] yx [-1, -1] uguali true",
        "stretch R=4 y-2 x-2 off15,5: geom 8x13 child [8, 13] yx [-2, -2] uguali true",
        "stretch R=1 y-2 x-2 off15,5: geom 23x13 child [23, 13] yx [-2, -2] uguali true",
        "scale R=1 y-2 x-2 off15,5: geom 6x13 child [6, 13] yx [-2, -2] uguali true",
        "fine")
    end

    it "child: true :stretch su Kitty: nessuno sforamento e una colonna con pxoffx: 5 (ICH-751)" do
      out, status, timed_out = run_child(child_pixel_fit_script(kitty: true), timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("pixel kitty_animated",
        "stretch R=2: geom 2x10 child [2, 10] yx [0, 0] uguali true",
        "stretch R=3: geom 3x10 child [3, 10] yx [0, 0] uguali true",
        "stretch R=1 pxoffy15: geom 2x10 child [2, 10] yx [0, 0] uguali true",
        "stretch R=2 pxoffx5: geom 2x11 child [2, 11] yx [0, 0] uguali true",
        "stretch R=2 bottom right off5: geom 3x11 child [3, 11] yx [-1, -1] uguali true",
        "stretch R=4 y-2 x-2 off15,5: geom 7x13 child [7, 13] yx [-2, -2] uguali true",
        "stretch R=1 y-2 x-2 off15,5: geom 29x13 child [29, 13] yx [-2, -2] uguali true",
        "scale R=1 y-2 x-2 off15,5: geom 5x13 child [5, 13] yx [-2, -2] uguali true",
        "fine")
    end
  end

  # ICH-764: Visual#create_plane with :pixel went through ncvisualplane_create (it creates the plane and does the blit
  # at once), outside the check of ICH-750. A degenerate geometry aborted inside the call (destroy_tam with the size of
  # the plane, internal.h:777-783); a bitmap wider than the plane gave the generic message. Fake pixel terminal, 8x16
  # cells.
  describe "Visual#create_plane con :pixel (ICH-764)" do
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
            ['regione leny1 scale', 100, 1000, {scale: :scale, leny: 1}],
            ['regione intera scale', 100, 1000, {scale: :scale}],
            # without scaling 81 px take 11 columns: ncvisual_geom already rejects it (visual.c:335-340)
            ['none 16x81', 16, 81, {scale: :none}]
          ]
          {'figlio' => {parent: nc.stdplane, y: 2, x: 3}, 'pila' => {}}.each do |kind, where|
            cases.each do |name, rows, cols, opts|
              before = nc.stats.planes
              esito = Notcurses::Visual.from_rgba("\xff".b * (rows * cols * 4), rows: rows, cols: cols) do |v|
                pl = v.create_plane(rows: 4, cols: 10, blitter: :pixel, **where, **opts)
                dims = pl.dims
                pl.close
                "ok dims #{dims.inspect}"
              rescue Notcurses::Error => e
                "#{e.class.name[/\w+\z/]}: #{e.message}"
              end
              puts "#{kind} #{name}: piani #{nc.stats.planes - before} #{esito}"
            end
          end
        end
        puts 'fine'
      RUBY
    end

    [false, true].each do |kitty|
      terminal = kitty ? "kitty" : "sixel"
      pixel = kitty ? "kitty_animated" : "sixel"

      it "rifiuta prima del C il bitmap più largo e quello degenere, senza abort e senza piani rimasti (#{terminal})" do
        out, status, timed_out = run_child(create_plane_pixel_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}", "fine")
        kinds = %w[figlio pila]
        degenerate = ["1x1000 scale", "1000x1 scale", "regione leny1 scale"]
        kinds.each do |kind|
          line = ->(name) { out[/^#{kind} #{name}: .*$/].to_s }
          # same error as Visual#blit on the same plane, with the advice pxoffx: 0 tested on the next line
          expect(line.call("stretch pxoffx1")).to include("piani 0 VisualError: il bitmap :pixel occupa 11 colonne, " \
                                                          "il piano ne ha 10", "pxoffx: 0")
          expect(line.call("stretch pxoffx0")).to eq("#{kind} stretch pxoffx0: piani 0 ok dims [4, 10]")
          degenerate.each do |name|
            expect(line.call(name)).to include("piani 0 VisualError: bitmap :pixel degenere")
          end
          expect(line.call("regione intera scale")).to eq("#{kind} regione intera scale: piani 0 ok dims [1, 10]")
          expect(line.call("none 16x81")).to eq("#{kind} none 16x81: piani 0 VisualError: ncvisual_geom ha restituito " \
                                                "un errore: il visual non si può disegnare nel piano con queste opzioni")
        end
      end
    end
  end

  # ICH-769: when the geometry fails the C drawing does not start, and blit and blit_rgba raise the geometry error (the
  # same as Visual#create_plane); geometry keeps its own. blit(child: true) goes through ncvisual_blit and gives the new
  # NULL message, with the advice about child: true. Fake pixel terminal, 8x16 cells.
  describe "blit :pixel con la geometria fallita (ICH-769)" do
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
                     "piano_uguale #{same}"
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
            puts "child: #{err ? "#{err.class.name[/\w+\z/]}: #{err.message}" : 'ok'} piano_uguale #{same}"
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

      it "senza scaling blit e blit_rgba danno l'errore della geometria e il piano resta com'era (#{terminal})" do
        out, status, timed_out = run_child(pixel_geometry_fail_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}", "fine")
        error = "VisualError: ncvisual_geom ha restituito un errore: " \
                "il visual non si può disegnare nel piano con queste opzioni piano_uguale true"
        cases.each do |name|
          plane_methods.each do |method|
            expect(out).to include("#{name} #{method}: #{error}")
          end
          expect(out).to include("#{name} geometry: VisualError: ncvisual_geom fallita (-1) piano_uguale true")
        end
      end

      it "con :scale_hires e pxoffy/pxoffx: 5 blit, geometry e create_plane rifiutano 11 colonne su 10 (#{terminal})" do
        out, status, timed_out = run_child(pixel_geometry_scale_hires_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}", "fine")
        all_methods.each do |method|
          expect(out[/^#{method}: .*$/].to_s).to include("VisualError",
            "il bitmap :pixel occupa 11 colonne, il piano ne ha 10")
        end
      end

      it "blit(child: true) con un bitmap :pixel più grande del genitore dà il messaggio NULL nuovo (#{terminal})" do
        out, status, timed_out = run_child(pixel_geometry_child_script(kitty: kitty), timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("pixel #{pixel}", "fine")
        line = out[/^child: .*$/].to_s
        expect(line).to start_with("child: VisualError: ncvisual_blit ha restituito NULL (")
        expect(line).to include("pxoffy/pxoffx con un blitter di celle?",
          "con child: true, un bitmap :pixel senza scaling più grande del genitore?", "piano_uguale true")
        expect(line).not_to include("stdplane")
      end
    end
  end

  # Context#dims is the size of the stdplane, and changes only with the render of the standard pile; the C code calls
  # the callback of the roots of a pile only once, at the first render of that pile after the resize of the terminal
  # (render.c:98-115). The right area is the one of the last frame, which every render of every pile updates before the
  # callbacks (render.c:92-96).
  describe "radici con margins: e resize del terminale (ICH-759)" do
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
        puts "#{label}: #{[plane.dims, plane.yx] == [want, [1, 4]] ? 'ok' : "#{plane.dims} in #{plane.yx}, attese #{want}"}"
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

    {"senza margini del contesto" => nil, "con i margini del contesto" => [1, 2, 3, 4]}.each do |name, ctx|
      it "la radice con resize: :marginalized segue il terminale se la sua pila viene disegnata per prima, #{name}" do
        expect_lines(ctx, <<~RUBY, "creata: ok", "render_pile: ok", "poi render: ok", "poi render_pile: ok")
          root = nc.create_pile(margins: M, resize: :marginalized)
          show.call('creata', root)
          root.render_pile
          nc.render
          slave.winsize = [30, 100]
          root.render_pile
          show.call('render_pile', root)
          nc.render
          show.call('poi render', root)
          root.render_pile
          show.call('poi render_pile', root)
        RUBY
      end

      it "resize_marginalized di una radice usa l'area dell'ultimo render di qualunque pila, #{name}" do
        expect_lines(ctx, <<~RUBY, "prima del primo render: ok", "dopo render: ok", "dopo render_pile: ok")
          root = nc.create_pile(margins: M)
          root.resize_marginalized
          show.call('prima del primo render', root)
          slave.winsize = [30, 100]
          nc.render
          root.resize_marginalized
          show.call('dopo render', root)
          slave.winsize = [26, 70]
          root.render_pile
          root.resize_marginalized
          show.call('dopo render_pile', root)
        RUBY
      end

      # The C code gives a new root the area of the stdplane (notcurses.c:595-605) and gives its pile the new size
      # (notcurses.c:525-526): without context margins the callback no longer runs, and the old size would stay.
      it "create_pile e create_plane con margins: dopo il render di un'altra pila usano l'area nuova, #{name}" do
        expect_lines(ctx, <<~RUBY, "create_pile: ok", "create_plane: ok", "poi render_pile: ok", "poi render: ok")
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
          show.call('poi render_pile', root)
          nc.render
          show.call('poi render', root)
        RUBY
      end
    end

    it "l'eccezione del callback di un figlio esce da render_pile e la radice ha misure e posizione nuove (ICH-760)" do
      expect_lines(nil, <<~'RUBY', "render_pile: boom", "radice: ok", "poi render_pile: ok")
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
        show.call('radice', root)
        root.render_pile
        show.call('poi render_pile', root)
      RUBY
    end

    # The private layout of Context::Internals: notcurses_at_yx compares the coordinates with the same fields
    # (render.c:1628-1639) and returns NULL outside the area.
    it "area_dims coincide con l'area che legge notcurses_at_yx" do
      expect_lines(nil, <<~'RUBY', "area 24x80", "area 30x100", "dentro: true", "fuori: false false")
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
        puts "dentro: #{inside.call(rows - 1, cols - 1)}"
        puts "fuori: #{inside.call(rows, 0)} #{inside.call(0, cols)}"
      RUBY
    end

    it "senza i campi privati area_dims è Context#dims" do
      expect_lines(nil, <<~'RUBY', "area 24x80", "dopo render: 30x100")
        class << Notcurses::Util
          def private_layouts? = false
        end
        pile = nc.create_pile(rows: 1, cols: 1)
        slave.winsize = [30, 100]
        pile.render_pile
        puts "area #{nc.area_dims.join('x')}"
        nc.render
        puts "dopo render: #{nc.area_dims.join('x')}"
      RUBY
    end
  end

  # notcurses_resize_internal subtracts the margins from unsigned sizes (render.c:84-91): with a terminal smaller than
  # the margins the sizes wrap around. Only one of them below the margins gave a failed render, or a refresh that
  # succeeded with 4294967295 rows; both gave a heap overflow and the abort of the process. The margins [1, 2, 3, 4]
  # need 4 rows and 6 columns.
  describe "terminale più piccolo dei margini del contesto (ICH-816)" do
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
      it "a #{size.join("x")} ogni chiamata che disegna solleva TerminalTooSmallError senza cambiare lo stdplane" do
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
            calls.each { |name, call| say.call("#{name}: #{try.call(&call)}, #{state.call == before ? 'invariato' : 'cambiato'}") }
            slave.winsize = [24, 80]
            say.call("al ritorno: #{calls.map { |_, call| try.call(&call) }.uniq.join(' ')}, #{std.dims.join('x')}")
          end
        RUBY
          *calls.map { |name| "#{name}: TerminalTooSmallError, invariato" }, "al ritorno: ok, 20x74")
      end
    end

    it "la soglia è la somma dei margini, e il messaggio dice le misure e il minimo" do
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
        "il terminale è 4x5, ma i margini del contesto chiedono almeno 4x6 (righe x colonne)",
        "il terminale è 3x6, ma i margini del contesto chiedono almeno 4x6 (righe x colonne)",
        "0x80: stdplane 1x1", # the C code discards a size of 0 and keeps the previous one (termdesc.c:1609)
        "il terminale è 3x1, ma i margini del contesto chiedono almeno 4x1 (righe x colonne)")
    end

    # The C code reads the terminal size again by itself: between the check and that read, one of the two sizes can
    # still drop below the margins. LATE shrinks the terminal at the entry of the C function, after the check.
    it "se una misura scende sotto i margini dopo il controllo la chiamata solleva lo stesso errore, e poi riesce" do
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

    it "senza margini un terminale 1x1 si disegna" do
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
      "dello stdout, anche se riaperto dopo l'init" => "STDOUT.reopen(slave)\nout = nil\n",
      "di un FILE*" => "out = Notcurses::FFI.fopen(slave.path, 'w')\n",
      "di controllo, con l'output su un file" => "Process.setsid\nslave.ioctl(0x540E, 0)\nout = '/dev/null'\n"
    }.each do |name, setup|
      it "legge le misure dal terminale #{name}" do
        skip "TIOCSCTTY: solo Linux" if name.start_with?("di controllo") && !RUBY_PLATFORM.include?("linux")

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

    it "con il terminale chiuso dall'altro lato lascia decidere al C, che tiene le misure di prima" do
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

    it "il terminale che si restringe a metà di un putstr lascia il testo già scritto" do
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
    it "scrollup_child controlla il terminale solo se il C disegna: negli altri casi vale il risultato del C" do
      expect_small(<<~'RUBY', "dentro: ok", "fisso: PlaneError", "non discendente: PlaneError", "senza scrolling: PlaneError",
        Notcurses::Context.open(**OPTS) do |nc|
          std = nc.stdplane
          std.scrolling = true
          inside = std.create_child(rows: 1, cols: 1)
          fixed = std.create_child(rows: 3, cols: 5, y: 19, fixed: true)
          low = std.create_child(rows: 3, cols: 5, y: 19)
          other = nc.create_pile(rows: 3, cols: 5, y: 19)
          nc.render
          slave.winsize = [3, 5]
          { 'dentro' => inside, 'fisso' => fixed, 'non discendente' => other }.each do |name, child|
            say.call("#{name}: #{try.call { std.scrollup_child(child) }}")
          end
          std.scrolling = false
          say.call("senza scrolling: #{try.call { std.scrollup_child(low) }}")
          std.scrolling = true
          class << Notcurses::Util
            def private_layouts? = false # another library: fixedbound cannot be read, and the fixed child is checked
          end
          say.call("fisso, senza i campi privati: #{try.call { std.scrollup_child(fixed) }}")
        end
      RUBY
        "fisso, senza i campi privati: TerminalTooSmallError")
    end

    # Several lines render before the first one, even if they fit; a single line does not, and the C code does not draw
    it "puttext di più righe controlla il terminale prima della prima riga, una riga sola si scrive" do
      expect_small(<<~'RUBY', *["una riga: ok", "due righe: TerminalTooSmallError, invariato"] * 2)
        Notcurses::Context.open(**OPTS) do |nc|
          std = nc.stdplane
          std.scrolling = true
          nc.render
          slave.winsize = [3, 5]
          [0, 73].each do |x|
            std.move_cursor(10, x)
            say.call("una riga: #{try.call { std.puttext('a' * 60, y: 18, align: :center) }}")
            std.move_cursor(10, x)
            before = [std.dims, std.cursor, std.contents]
            error = try.call { std.puttext("#{'b' * 60} #{'c' * 60}", y: 0, align: :center) }
            say.call("due righe: #{error}, #{[std.dims, std.cursor, std.contents] == before ? 'invariato' : 'cambiato'}")
          end
        end
      RUBY
    end

    # An aligned text that fits does not wrap: it is written with the size of the last render, like putstr with x: and
    # like on a plane that does not scroll. One that does not fit still renders first, and in a terminal that has been
    # widened it is written.
    it "un testo allineato si scrive con le misure dell'ultimo render; se non entra, prima si aggiornano" do
      expect_small(<<~'RUBY', "ristretto: ok 20x74, poi 20x54 54", "allargato: ok 20x94", "troppo largo: PlaneError 20x94")
        Notcurses::Context.open(**OPTS) do |nc|
          std = nc.stdplane
          std.scrolling = true
          nc.render
          std.move_cursor(0, 73)
          slave.winsize = [24, 60]
          result = try.call { std.puttext('a' * 60, y: 1) }
          before = std.dims.join('x')
          nc.render
          say.call("ristretto: #{result} #{before}, poi #{std.dims.join('x')} #{std.contents(y: 1, rows: 1).count('a')}")
          slave.winsize = [24, 100]
          say.call("allargato: #{try.call { std.putstr('b' * 90, y: 2, align: :right) }} #{std.dims.join('x')}")
          say.call("troppo largo: #{try.call { std.putstr('c' * 95, y: 3, align: :left) }} #{std.dims.join('x')}")
        end
      RUBY
    end

    it "il contesto chiude la sua copia del terminale: con close, con un init fallito e in un figlio di fork" do
      skip "/proc: solo Linux" unless RUBY_PLATFORM.include?("linux")

      expect_small(<<~'RUBY', "close: 0", "init fallito: InitError 0", "fork: 1")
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
        failed = try.call { Notcurses::Context.new(**OPTS, termtype: 'inesistente', loglevel: :silent) }
        say.call("init fallito: #{failed} #{extra.call}")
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
end
