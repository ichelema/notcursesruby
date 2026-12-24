# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/in.c
# frozen_string_literal: true

require "io/console"
require "pty"
require "rbconfig"

# ICH-820: an answer of the terminal split between two reads, during the init.
# notcurses took it for keys (in.c:2413), or failed the assert of in.c:2229;
# with the answer to DA1 split the init never returned. The fake terminal is in
# the rspec process and writes the answers in pieces; the child opens the
# context and writes to its stdout the keys received, up to the "z" that the
# terminal sends last.
RSpec.describe "Risposte del terminale spezzate durante l'init (integrazione, pty)", if: RUBY_PLATFORM.include?("linux") do
  def prelude = <<~'RUBY'
    require "notcurses"
    $stdout.sync = true
    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    def open_nc(**opts)
      klass = Notcurses.const_get(ENV.fetch("NC_CLASS"))
      opts[:suppress_banners] = true if klass == Notcurses::Context
      klass.new(**{output: ENV.fetch("NC_TTY"), termtype: "xterm-256color"}.merge(opts))
    end
    # the keys that have arrived, up to and including "z"; without a "z", those
    # of 5 seconds
    def keys(nc)
      text = +""
      limit = now + 5
      while !text.end_with?("z") && (event = nc.get(timeout: [limit - now, 0].max))
        text << (event.id == Notcurses::Key::ESC ? "<Esc>" : [event.id].pack("U"))
      end
      text
    end
    def relay_threads = Thread.list.count { |t| t.name == "notcurses-relay" }
    # fd number => open file, once the init thread has closed its copy of the terminal (shortly after new)
    def fds
      (Thread.list - [Thread.main]).each { |t| t.join(0.3) }
      Dir.children("/proc/self/fd").to_h { |n| [n, (File.readlink("/proc/self/fd/#{n}") rescue nil)] }.compact
    end
  RUBY

  def color(index) = "\e]4;#{index};rgb:d7d7/afaf/d7d7\e\\"

  def colors(range) = range.map { |i| color(i) }.join

  # The answers of a terminal to the queries of the init: cursor position, the 256 colors and DA1. parts replaces the
  # answer for color 182 with the given writes; a Numeric is a pause in seconds.
  def replies(*parts) = ["\e[5;7R#{colors(0...182)}", *parts, "#{colors(183...256)}\e[?62;22c"]

  # The same answers, all whole
  def whole = replies(color(182))

  # The writes of the answer for color 182 split at byte at, with a pause before each one
  def split(at, pause = gap) = [pause, color(182)[0...at], pause, color(182)[at..]]

  def write_all(io, items)
    items.each { |item| item.is_a?(Numeric) ? sleep(item) : io.write(item) }
  end

  # The terminal: it reads everything and replies with answers at each round of queries of the init. The last query is
  # DA1 (DIRECTIVES, termdesc.c:446-458).
  def terminal(master, answers, screen)
    last_queries = "\e[14t\e[18t\e[c"
    from = 0
    loop do
      screen << master.readpartial(65_536)
      while (at = screen.index(last_queries, from))
        from = at + last_queries.bytesize
        write_all(master, answers)
      end
    end
  rescue IOError, Errno::EIO
    nil
  end

  # Runs script in a child process with a pty as stdin and as output of notcurses.
  # @param answers [Array] writes (or pauses) of the terminal at each round of queries of the init
  # @param on [Hash{String => Array}] writes of the terminal when the child prints that line
  # @param before [String] code before the require of notcurses
  # @return [Array] lines of the child (stdout and stderr), exit status (nil: stopped at the timeout), bytes that
  #   reached the terminal, seconds
  def run_child(script, answers, on: {}, before: "", klass: "Context", timeout: 20)
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    master, slave = PTY.open
    slave.raw!
    slave.winsize = [24, 80]
    screen = "".b
    out_r, out_w = IO.pipe
    pid = spawn({"NC_CLASS" => klass, "NC_TTY" => slave.path}, RbConfig.ruby, "-I", File.expand_path("../../lib", __dir__),
      "-e", before + prelude + script, in: slave, out: out_w, err: out_w, pgroup: true)
    out_w.close
    # rubocop:disable ThreadSafety/NewThread -- the terminal, and a time limit for the child
    pump = Thread.new { terminal(master, answers, screen) }
    killer = Thread.new do
      sleep timeout
      Process.kill(:KILL, -pid) # also the grandchildren, which hold the pipe open
      :timeout
    end
    # rubocop:enable ThreadSafety/NewThread
    lines = out_r.each_line(chomp: true).map do |line|
      write_all(master, on[line]) if on[line]
      line
    end
    status = Process.wait2(pid).last
    stopped = killer.join(0)
    [lines, stopped ? nil : status, screen, Process.clock_gettime(Process::CLOCK_MONOTONIC) - start]
  ensure
    [pump, killer].each { |t| t&.kill&.join }
    [master, slave, out_r].each { |io| io&.close }
  end

  # A child that opens the context, writes the keys received and closes: expects the exit with 0 and only the given
  # keys.
  def expect_keys(expected, answers, typed: ["z"], klass: "Context")
    lines, status, = run_child(<<~RUBY, answers, on: {"aperto" => typed}, klass:)
      nc = open_nc
      puts "aperto"
      puts keys(nc)
      nc.close
    RUBY
    expect(lines).to eq(["aperto", expected])
    expect(status&.exitstatus).to eq(0)
  end

  let(:gap) { 0.005 } # seconds between two writes of the terminal

  %w[Context Direct].each do |klass|
    describe klass do
      it "una risposta spezzata a metà non arriva come tasti (prima: Esc e ]4;182;rgb:d7d7/afaf/d7d7)" do
        expect_keys("z", replies(*split(15)), klass:)
      end

      it "una risposta con il solo terminatore nella seconda lettura non ferma il processo (prima: assert di in.c:2229)" do
        expect_keys("z", replies(*split(-2), gap), klass:)
      end

      it "con la risposta a DA1 spezzata l'init torna (prima: restava fermo per sempre)" do
        expect_keys("z", [whole.join.delete_suffix("2;22c"), gap, "2;22c"], klass:)
      end

      it "con reassemble_replies: false resta il difetto di prima: tasti mai premuti, l'assert di in.c:2229 o l'init fermo" do
        lines, status, = run_child(<<~RUBY, replies(*split(15, 0.2)), on: {"aperto" => ["z"]}, klass:, timeout: 10)
          nc = open_nc(reassemble_replies: false)
          puts "aperto"
          puts keys(nc)
        RUBY
        result = status ? lines.join("\n") : "fermo #{lines}"
        expect(result).to match(%r{\Aaperto\n<Esc>\]4;182;rgb:d7d7/afaf/d7d7z\z|in\.c:2229|\Afermo \[\]\z})
      end

      it "il primo tasto arriva anche se il processo ha fatto fork, con o senza close nel figlio" do
        lines, status, = run_child(<<~RUBY, whole, on: {"pronto" => ["abz"]}, klass:)
          nc = open_nc
          closed = fork { nc.close }
          Process.wait(closed)
          alive = fork { sleep } # keeps the copies of the fds open
          puts "pronto"
          puts keys(nc)
          Process.kill(:KILL, alive)
          nc.close
        RUBY
        expect([lines, status&.exitstatus]).to eq([["pronto", "abz"], 0])
      end

      # The notcurses thread, woken by the first key, may find the terminal already empty: something must remain to wake
      # it for the next key. The thread that computes delays the wake-up, so usually the child reads first.
      it "i tasti arrivano anche se il primo lo ha letto un processo figlio" do
        lines, status, = run_child(<<~RUBY, whole, on: {"figlio" => [0.2, "a"], "aperto" => ["z"]}, klass:)
          nc = open_nc
          busy = Thread.new { loop { 1 + 1 } }
          puts "figlio"
          system(RbConfig.ruby, "-e", 'IO.select([$stdin], nil, nil, 1); puts $stdin.read_nonblock(1, exception: false)')
          busy.kill
          puts "aperto"
          puts keys(nc)
          nc.close
        RUBY
        expect(lines).to eq(%w[figlio a aperto z]).or eq(%w[figlio wait_readable aperto az])
        expect(status&.exitstatus).to eq(0)
      end

      it "dopo close non restano né fd né thread, e il fd 0 ha i flag di prima" do
        lines, status, = run_child(<<~RUBY, whole, klass:)
          def state(fd) = [fd.close_on_exec?, fd.nonblock?, File.readlink("/proc/self/fd/0")]
          fd0 = IO.for_fd(0, autoclose: false)
          open_nc.close # the first init also opens the fds that stay in the process
          [[false, false], [true, true]].each do |cloexec, nonblock|
            fd0.close_on_exec = cloexec
            fd0.nonblock = nonblock
            before = [fds, state(fd0)]
            nc = open_nc
            opened = state(fd0)
            nc.close
            p before == [fds, state(fd0)], relay_threads, opened == [cloexec, true, before.last.last]
          end
        RUBY
        expect([lines.join(" "), status&.exitstatus]).to eq(["true 0 true true 0 true", 0])
      end

      # An at_exit hook registered before the require runs after the one of the wrapper, which no longer sees the
      # context: this is the case of minitest/autorun, which runs the tests in its hook.
      it "un contesto aperto dopo l'hook at_exit del wrapper, e lasciato aperto, non ferma l'uscita" do
        lines, status, = run_child("puts 'fine'", whole, before: "at_exit { $nc = open_nc; puts 'aperto' }\n", klass:, timeout: 10)
        expect([lines, status&.exitstatus]).to eq([%w[fine aperto], 0])
      end

      it "un init che finisce in un altro thread dopo l'hook at_exit del wrapper non ferma l'uscita" do
        lines, status, = run_child(<<~RUBY, [0.5, *whole], before: "at_exit { sleep 0.01 until $nc; puts 'aperto' }\n", klass:, timeout: 10)
          Thread.new { $nc = open_nc }
          sleep 0.2
          exit 7
        RUBY
        expect([lines, status&.exitstatus]).to eq([["aperto"], 7])
      end
    end
  end

  it "la coda di una risposta arriva da sola 200 volte: nessun tasto e nessun blocco" do
    lines, status, = run_child(<<~RUBY, replies(*split(-2), gap), timeout: 60)
      wrong = 200.times.count do
        nc = open_nc
        !nc.get(timeout: 0).nil?
      ensure
        nc&.close
      end
      p wrong
    RUBY
    expect([lines, status&.exitstatus]).to eq([["0"], 0])
  end

  it "le risposte tagliate ogni 7 byte non arrivano come tasti" do
    pieces = whole.join.scan(/.{1,7}/m).flat_map { |piece| [piece, 0.0002] }
    expect_keys("z", pieces)
  end

  it "l'Esc e i tasti premuti durante l'init arrivano, e così quelli premuti dopo" do
    expect_keys("<Esc>q<Esc>xz", replies(gap, "\e", 0.2, "q", gap, color(182)), typed: ["\e", 0.2, "xz"])
  end

  it "i tasti battuti appena finiscono le risposte arrivano tutti, in ordine" do
    expect_keys("abcdefz", [*whole, "ab", 0.001, "cd", 0.001, "efz"], typed: [])
  end

  it "con drain_input: true una risposta spezzata non ferma né l'init né il processo" do
    answers = [*replies(*split(-2), gap)[0..-2], "#{colors(183...256)}\e[?6", gap, "2;22c"]
    lines, status, = run_child("open_nc(drain_input: true).close\nputs 'fine'", answers)
    expect([lines, status&.exitstatus]).to eq([["fine"], 0])
  end

  it "Thread#kill degli altri thread, durante o dopo l'init, non ferma l'input" do
    %w[0.1 0.6].each do |delay|
      lines, status, = run_child(<<~RUBY, [0.3, *whole], on: {"aperto" => [0.6, "abz"]})
        main = Thread.main
        Thread.new { sleep #{delay}; (Thread.list - [main, Thread.current]).each(&:kill) }
        nc = open_nc
        puts "aperto"
        puts keys(nc)
        nc.close
      RUBY
      expect([lines, status&.exitstatus]).to eq([["aperto", "abz"], 0])
    end
  end

  it "exit con l'init in corso in un altro thread aspetta le risposte e ripristina il terminale" do
    lines, status, screen, seconds = run_child(<<~RUBY, [0.5, *whole])
      Thread.new { open_nc }
      sleep 0.2
      exit 7
    RUBY
    expect([lines, status&.exitstatus]).to eq([[], 7])
    expect(screen).to include("\e[?1049l") # the stop of notcurses, not the forced exit of ICH-576
    expect(seconds).to be < 2.4
  end

  it "con lo stop rinviato all'uscita (un Fiber sospeso dentro un'operazione, ICH-541) il processo esce" do
    lines, status, = run_child(<<~RUBY, whole)
      nc = open_nc
      inside = Fiber.new { Notcurses::Guard.run { Fiber.yield } }
      inside.resume
      nc.close
      puts "chiuso"
    RUBY
    expect([lines, status&.exitstatus]).to eq([["chiuso"], 0])
  end

  it "close da un gestore trap, prima del primo tasto e due volte, chiude tutto" do
    lines, status, = run_child(<<~RUBY, whole)
      nc = open_nc
      trap("USR1") { nc.close; nc.close }
      Process.kill(:USR1, Process.pid)
      sleep 0.01 until nc.closed?
      p relay_threads, Notcurses.active_context
      open_nc.close
    RUBY
    expect([lines, status&.exitstatus]).to eq([["0", "nil"], 0])
  end

  it "un init fallito non lascia fd né thread, e il contesto dopo si apre e legge i tasti" do
    lines, status, = run_child(<<~RUBY, whole, on: {"aperto" => ["z"]})
      open_nc.close
      before = [fds, IO.for_fd(0, autoclose: false).nonblock?]
      begin
        open_nc(termtype: "terminale-inesistente", loglevel: :silent)
      rescue Notcurses::InitError
        p before == [fds, IO.for_fd(0, autoclose: false).nonblock?], relay_threads
      end
      nc = open_nc
      puts "aperto"
      puts keys(nc)
      nc.close
    RUBY
    expect([lines, status&.exitstatus]).to eq([%w[true 0 aperto z], 0])
  end

  it "un thread Ruby che calcola rallenta l'init ma non lo ferma" do
    lines, status, _screen, seconds = run_child(<<~RUBY, whole, on: {"aperto" => ["z"]})
      Thread.new { loop { 1 + 1 } }
      nc = open_nc
      puts "aperto"
      puts keys(nc)
      nc.close
      exit!(0)
    RUBY
    expect([lines, status&.exitstatus]).to eq([%w[aperto z], 0])
    expect(seconds).to be < 10
  end
end
