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

# Le funzioni che aspettano il terminale (init, posizione del cursore, readline)
# rilasciano il GVL: nella Fase 1 sono collegate con blocking: true. Qui il
# terminale è un pty con un thread Ruby che risponde alle query: con il GVL
# tenuto durante l'attesa il thread non potrebbe rispondere e il processo
# resterebbe bloccato già all'init. Gira in un processo figlio, perché lo
# stdin del processo diventa il pty. Anche le funzioni che aprono o decodificano
# un file con ffmpeg rilasciano il GVL: un esempio legge da una FIFO riempita da
# un thread dello stesso processo figlio.
RSpec.describe "Attese del terminale senza GVL (integrazione, pty)" do
  def lib_dir = File.expand_path("../../lib", __dir__)

  def run_child(script, timeout:, env: {}) = NcHelpers.run_child(script, timeout:, env:)

  # Terminale finto: risponde a DA1 (\e[c) e alla richiesta della posizione del
  # cursore (\e[6n) nell'ordine delle query; un altro thread conta i passi.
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
      d.move_cursor(y: 2) # con x: nil il C chiede la colonna al terminale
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
    expect(out[/readline "ab" ticks (\d+)/, 1].to_i).to be >= 10 # readline attende circa 0,3 s
  end

  # Ctrl-C mentre l'init attende il terminale: Ruby consegna l'Interrupt al
  # ritorno della chiamata bloccante, dove il puntatore del contesto andrebbe
  # perso (contesto C orfano, registro occupato, SIGSEGV all'uscita).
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
          sleep 0.6 if q == "\e[c" # risposta a DA1 in ritardo: l'init attende nel C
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

  # ICH-226: un secondo Ctrl-C mentre il rollback dell'init aspetta il terminale faceva uscire il rollback a metà
  # (registro occupato per sempre, contesto C orfano), e un Thread#kill del chiamante saltava il rescue. Il
  # terminale finto risponde a DA1 solo quando lo script lo dice: nessuna ipotesi sui tempi dell'init.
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
          answer.pop if q == "\e[c" # fino ad allora l'init attende nel C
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
      # il primo Ctrl-C porta new nell'attesa del rollback, il secondo ne esce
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
      answer << true # il terminale risponde: il thread di init ferma il contesto e libera il registro
      puts "#{klass}: registro dopo la risposta #{registry.call}"
      answer << true
      klass.open(**opts, **extra) { puts "#{klass}: riaperto dopo il secondo Ctrl-C" }

      # Thread#kill salta i rescue: il rollback parte dall'ensure, e il join torna a contesto fermato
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
    expect(out.lines(chomp: true)).to eq(lines + ["fine"]) # stdout e stderr insieme: niente altro
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-576: con un terminale che non risponde mai a DA1 l'init resta per sempre nel C (pthread_cond_wait,
  # in.c:2924-2925), e né SIGTERM né Ctrl-C fermavano il processo: il chiamante aspettava il thread di init, e
  # all'uscita Ruby aspettava lo stesso thread. Il pty è del padre: dopo la morte del figlio il padre ne legge lo stato
  # (echo, flag del fd 0, che il figlio condivide come stdin) e le sequenze ricevute.
  def mute_init_script = <<~RUBY
    require 'notcurses'
    $stdout.sync = true
    trap('TERM') { exit 3 } if ENV['NC_TRAP'] # un gestore dell'applicazione: SystemExit invece di SignalException
    klass = Notcurses.const_get(ENV.fetch('NC_CLASS'))
    extra = klass == Notcurses::Context ? { suppress_banners: true } : {}
    klass.new(output: ENV.fetch('NC_TTY'), termtype: 'xterm-256color', **extra)
    puts 'init finito'
  RUBY

  def tty_state(slave) = [slave.echo?, slave.fcntl(Fcntl::F_GETFL)]

  # @return [Array] stato di uscita, secondi dal primo segnale, stato del pty prima e dopo, byte scritti sul pty
  def run_mute_init(klass, signals, env: {})
    now = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
    master, slave = PTY.open
    slave.winsize = [24, 80]
    before = tty_state(slave)
    log = String.new(encoding: Encoding::BINARY)
    lock = Mutex.new
    reader = Thread.new do # il terminale muto: legge tutto e non risponde mai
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
    sleep 0.01 until lock.synchronize { log.include?("\e[c") } || now.call > limit # la query DA1: l'init aspetta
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
      expect(after).to eq(before) # echo e modo canonico, O_NONBLOCK del fd 0 tolto
      expect(log).to include("\e[<u") # pop della tastiera kitty, attivata dall'init
      expect(log.include?("\e[?1049l")).to be(klass == "Context") # lo schermo alternativo lo apre solo Context
    end

    next unless signals == %i[TERM]

    # review della PR #33: con un trap('TERM') { exit } il segnale diventa una SystemExit, e new aspettava senza limite
    it "#{klass}.new con un terminale che non risponde mai: exit da un trap('TERM') chiude il processo entro 5 s " \
       "con il suo stato e ripristina il terminale" do
      status, elapsed, before, after, _log, out = run_mute_init(klass, signals, env: {"NC_TRAP" => "1"})
      expect([status.exitstatus, elapsed < 5]).to eq([3, true]), out
      expect(after).to eq(before)
    end
  end

  # ICH-441: Process.daemon fa il fork senza Process._fork, e il processo che ha creato il contesto esce con _exit
  # senza lo stop: il terminale restava senza echo e in modo non canonico. Con un contesto aperto Process.daemon
  # solleva un errore prima del fork, e il contesto resta aperto e usabile.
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
      c.putstr('TOKEN-441') if c.is_a?(Notcurses::Direct) # senza flush: resta nel buffer stdio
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
    Process.daemon(true, true) # senza un contesto aperto: come prima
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

  # Review della PR #30: durante l'init il contesto è già registrato e il terminale è già nel modo dell'init, ma
  # pid era nil fino all'adozione: Process.daemon da un altro thread partiva e lasciava il terminale senza echo.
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
          answer.pop if q == "\e[c" # l'init attende nel C finché lo script non lo sblocca
          master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c")
        end
      end
    rescue IOError, Errno::EIO
    end
    opts = { output: slave.path, termtype: 'xterm-256color' }
    [[Notcurses::Context, { suppress_banners: true }, Notcurses::ContextError],
     [Notcurses::Direct, {}, Notcurses::DirectError]].each do |klass, extra, error|
      init = Thread.new { klass.new(**opts, **extra) }
      sleep 0.01 until Notcurses.active_context # registrato, init in attesa del terminale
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

  # Context#get e #getvec con eventi veri scritti sul pty.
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
      # i 4 tasti prima di getvec, già in coda: con la macchina carica getvec chiamato prima si svegliava dopo il primo
      # tasto e leggeva solo "x" (l'attesa senza GVL la prova get, sopra)
      master.write("xyz\e[A")
      sleep 0.5
      events = nc.getvec(10, timeout: 5)
      puts "getvec #{events.map { |e| e.id == Notcurses::Key::UP ? 'UP' : e.utf8 }.join(',')}"
      puts "getvec_vuoto #{nc.getvec(3, timeout: 0.2).inspect}"
      Thread.new { sleep 0.3; master.write("\ex") } # Alt+x come lo manda un terminale vero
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
    expect(out[/^get a ticks (\d+)$/, 1].to_i).to be > 20 # 0,5 s di attesa: gli altri thread girano
    expect(out).to include("get2 b\n", "getvec x,y,z,UP\n", "getvec_vuoto []\n", "alt x true [:alt]\n",
      "interrupt ok\n", "dopo_interrupt nil\n")
    expect(out).to end_with("fine\n")
  end

  # Con il blitter :pixel ncdirect_render_image e ncdirect_raster_frame chiedono
  # la posizione del cursore al terminale (direct.c:439). Il terminale finto
  # dichiara sixel in DA1 e risponde alle query della grafica.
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

  it "render_image, Frame#raster e stream con il blitter :pixel lasciano girare i thread Ruby", :notcurses_data do
    png = File.join(NcHelpers::DATA_DIR, "onedot.png")
    out, status, timed_out = run_child("PNG = #{png.dump}\n#{pixel_script}", timeout: 20)
    expect(timed_out).to be(false), "processo figlio bloccato (GVL tenuto durante un'attesa?):\n#{out}"
    expect(out).to include("can_pixel true", "render_image ok", "raster ok", "stream ok", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-458. Terminale sixel finto che segue il cursore (quello di pixel_script risponde sempre \e[5;1R): CUP, CUU,
  # CUD, HPA e VPA si fermano ai bordi, LF e VT sull'ultima riga e SU fanno scorrere lo schermo, \e[6n riceve la
  # posizione vera. Di ogni sixel registra la riga dello schermo, le righe già scorse e l'altezza: riga + righe
  # scorse è la riga del contenuto, che resta la stessa quando lo schermo scorre. Due frame sono uno sopra l'altro se
  # hanno la stessa riga del contenuto.
  # SCROLL = false: un sixel non fa scorrere lo schermo e lascia il cursore sulla sua ultima riga.
  # SCROLL = true: un sixel lascia il cursore sulla riga sotto; se finisce sull'ultima riga lo schermo scorre di una
  # riga (termdesc.h:165-166).
  # MAX_GEOMETRY = false: il terminale non risponde a XTSMGRAPHICS, notcurses non limita l'altezza di un sixel a
  # rows - 1 (notcurses.c:430-441) e :stretch dà un frame alto quanto lo schermo.
  # video: 'frames.mkv' (4 frame uguali, 8x8 pixel) o 'heights.mjpeg' (ICH-567: 4 frame larghi 16 pixel e alti 12,
  # 384, 12 e 12, cioè 1, 24, 1 e 1 righe con :none). Un MJPEG è una sequenza di JPEG, anche di dimensioni diverse:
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

          # Una sequenza spezzata fra due letture resta nel buffer fino alla lettura successiva.
          def feed(data)
            @buffer << data
            while (token = @buffer.slice!(TOKEN))
              handle(token)
            end
          end

          def handle(token)
            if token == "\e[6n" then @master.write("\e[#{@row + 1};#{@col + 1}R")
            elsif token == "\e[5n" then @done.push(true) # lo manda lo script dopo la chiusura di Direct
            elsif REPLIES.key?(token) then @master.write(REPLIES[token])
            elsif token.start_with?("\eP") then sixel(token)
            elsif (m = token.match(/\A\e\[(\d*);?(\d*)([ABGHSd])\z/n)) then csi(m[3], m[1].to_i, m[2].to_i)
            elsif ["\n", "\v", "\f"].include?(token) then line_feed
            elsif token == "\r" then @col = 0
            end
          end

          # Un parametro assente o 0 vale 1.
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

          # Le query DCS (XTGETTCAP) non hanno gli attributi raster: i frame sono solo i sixel.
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
        slave.write("\e[5n") # il terminale ha letto tutto l'output di Direct quando arriva qui
        terminal.done.pop
        puts "frames #{terminal.frames.map { |frame| frame.join('/') }.join(' ')}"
        puts 'fine'
      RUBY
  end

  # @return [Array<Array(Integer, Integer, Integer)>] di ogni sixel: riga dello schermo, righe già scorse, altezza
  def sixel_frames(**opts)
    out, status, timed_out = run_child(sixel_stream_script(**opts), timeout: 30)
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
    expect(out).to include("can_pixel true", "fine")
    expect(status.exitstatus).to eq(0), out
    out[/^frames (.*)$/, 1].split.map { |frame| frame.split("/").map(&:to_i) }
  end

  # Il video ha 4 frame. Con :scale un frame è alto 23 righe (rows - 1, il massimo di un sixel) e largo 46 colonne.
  # Controlla che lo stream partito dalla riga row disegni ogni frame sulle righe del primo.
  def expect_frames_in_place(row:, scroll:)
    frames = sixel_frames(row: row, scroll: scroll)
    expect(frames.map(&:last)).to eq([23, 23, 23, 23])
    content_rows = frames.map { |screen_row, scrolled, _| screen_row + scrolled }
    expect(content_rows.uniq.size).to eq(1), "dalla riga #{row}: #{frames.inspect}"
  end

  # Dalla riga 23 il frame non entra sotto il cursore, e il C lo sposterebbe in alto fino a farlo finire sull'ultima
  # riga (direct.c:442-448); dalla riga 1 finirebbe sull'ultima riga senza spostamenti. Dopo un frame che finisce
  # sull'ultima riga il C manda una CUP alla riga sotto lo schermo (direct.c:607-613). Prima del fix i frame dopo il
  # primo partivano una riga più in alto.
  it "stream con :pixel in fondo allo schermo disegna ogni frame sulle righe del primo: terminale che ferma la CUP" do
    aggregate_failures do
      expect_frames_in_place(row: 23, scroll: false)
      expect_frames_in_place(row: 1, scroll: false)
    end
  end

  # Passa anche prima del fix: lo scorrimento dopo il primo frame compensava la riga in meno. Fallisce se stream
  # rimette ogni frame sulla riga di schermo del primo, come suggeriva la issue: lo schermo scorre a ogni frame.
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

  # Il C porta il frame alla riga 0 e fa scorrere lo schermo di y - 1 = 4 righe (direct.c:442-455). Se un sixel
  # sull'ultima riga fa scorrere lo schermo, lo schermo scorre a ogni frame: non c'è una riga libera da lasciare.
  it "stream con :pixel di un frame alto quanto lo schermo parte dalla riga 0 a ogni frame, come prima" do
    full = {row: 5, scale: :stretch, max_geometry: false}
    expect(sixel_frames(**full, scroll: false)).to eq([[0, 4, 24]] * 4)
    expect(sixel_frames(**full, scroll: true)).to eq([[0, 4, 24], [0, 5, 24], [0, 6, 24], [0, 7, 24]])
  end

  # ICH-567. Frame di altezze diverse: 1, 24, 1 e 1 righe. Il frame alto quanto lo schermo lascia il cursore
  # sull'ultima riga (direct.c:607-613), stream risale di 24 righe e la CUU si ferma alla riga 0: i frame dopo
  # partono dalla riga 0 dello schermo sui due terminali, non dalla riga del primo frame. Cambia solo quanto è
  # scorso lo schermo, che il wrapper non può sapere: il cursore è nello stesso punto. Esito scelto dall'utente e
  # scritto nello YARD di Direct#stream; il codice di stream non cambia, quindi l'esempio è verde anche prima.
  it "stream con :pixel: dopo un frame alto quanto lo schermo i frame più bassi partono dalla riga 0 dello schermo" do
    mixed = {video: "heights.mjpeg", row: 5, scale: :none, max_geometry: false}
    expect(sixel_frames(**mixed, scroll: false)).to eq([[5, 0, 1], [0, 4, 24], [0, 4, 1], [0, 4, 1]])
    expect(sixel_frames(**mixed, scroll: true)).to eq([[5, 0, 1], [0, 4, 24], [0, 5, 1], [0, 5, 1]])
  end

  # Bug di 3.0.18, non aggirato: dalla riga 2 il C chiede lo scorrimento di y - 1 = 1 riga con ind, un "\n"
  # (internal.h:1853-1862), dopo aver già portato il cursore alla riga 0 (direct.c:452-455). Il "\n" sposta il
  # cursore e lo schermo non scorre: il frame alto parte dalla riga 1. I frame dopo partono comunque dalla riga 0.
  it "stream con :pixel: dalla riga 2 il frame alto quanto lo schermo parte dalla riga 1, i frame dopo dalla riga 0" do
    mixed = {video: "heights.mjpeg", row: 2, scale: :none, max_geometry: false}
    expect(sixel_frames(**mixed, scroll: false)).to eq([[2, 0, 1], [1, 0, 24], [0, 0, 1], [0, 0, 1]])
    expect(sixel_frames(**mixed, scroll: true)).to eq([[2, 0, 1], [1, 0, 24], [0, 2, 1], [0, 2, 1]])
  end

  # Context#close: notcurses_stop chiama tcsetattr(TCSAFLUSH) (notcurses.c:147),
  # che su macOS aspetta che il master del pty legga l'output in coda. Il thread
  # del terminale finto resta fuori da read(2) per 0,3 s dopo l'inizio della
  # chiusura: per leggere gli serve il GVL. Su Linux tcsetattr non aspetta il
  # master, e l'esempio passa anche con il GVL tenuto.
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
      slave.write(' ') # il thread esce da read(2) e resta nel ciclo di sleep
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

  # Su macOS notcurses_stop rilascia il GVL: un'eccezione asincrona per il
  # thread che chiude sbloccherebbe tcsetattr con EINTR, e notcurses non
  # riprova. Il terminale finto è un altro processo, fermo per 0,5 s dopo il
  # byte di controllo: Thread#raise arriva mentre la chiusura aspetta. Su Linux
  # tcsetattr non aspetta, e l'eccezione arriva dopo la chiusura.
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

  # Ogni caso legge l'immagine da una FIFO che un thread di questo processo
  # riempie dopo 0,3 s: con il GVL tenuto durante l'apertura il thread non gira.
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

  # ICH-474: un'eccezione asincrona consegnata al ritorno di ncvisual_from_file o ncdirectf_from_file, prima che il
  # wrapper incapsulasse il puntatore, lasciava allocato il visual con il file aperto. Il writer è un processo
  # esterno: apre subito la FIFO e scrive l'immagine dopo 0,6 s; l'eccezione parte a 0,2 s.
  def fifo_raise_script = <<~'RUBY'
    require 'notcurses'
    require 'rbconfig'
    require 'tmpdir'
    $stdout.sync = true
    dir = Dir.mktmpdir
    fd_dir = File.directory?('/proc/self/fd') ? '/proc/self/fd' : '/dev/fd'
    # il blocco riceve la FIFO e restituisce l'esito, o solleva l'eccezione asincrona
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
      # il writer resta fermo in open se il blocco non ha aperto la FIFO (ICH-593)
      Process.kill(:KILL, writer)
      Process.wait(writer)
      puts "#{name}: #{result}"
    end
    raise_in = ->(thread) { Thread.new { sleep 0.2; thread.raise(RuntimeError, 'interrotto') } }
    fds = nil
    Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                            drain_input: true) do |nc|
      fds = Dir.children(fd_dir).size
      # ICH-593: l'eccezione arriva prima che qualcuno apra la FIFO, e il writer resta fermo in open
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
          f.close # il kill del thread di lettura arriva al ritorno della chiamata C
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

  # Un figlio di fork esce da Context.open: il suo close non deve toccare il
  # terminale del padre (reset, \e[?1049l, termios di init).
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

  # Testo di Direct non ancora svuotato al momento del fork: il figlio eredita
  # una copia del buffer stdio, che la libc scriverebbe alla sua uscita.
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
      raise 'errore nel nipote' if pid.nil? # il nipote esce da open con il suo ensure, cioè close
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

  # Il terminale perde una colonna: Context#refresh restringe lo stdplane e
  # taglia il glifo largo delle colonne 10-11. Prima del fix la scrittura nella
  # nuova ultima colonna cancellava la prima cella della riga sotto.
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

  # Su uno stdplane che scorre ogni a capo ("\n" o a capo automatico) fa un
  # render dentro ncplane_put (notcurses.c:1981-1984), e il render restringe lo
  # stdplane se il terminale si è ristretto: prima del fix il resto della stessa
  # chiamata C scriveva sulla metà orfana. Il glifo di riga 2 sta nelle colonne
  # 10-11; la riga ROW è quella in cui il testo va a capo.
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
    # 11 colonne da (1, 1): la riga 1 tiene 10 "b", la riga 2 "b0123456789", "X" va a capo in (3, 0).
    # Prima del fix la riga 1 teneva 11 "b" e "X" cadeva sulla metà orfana in (2, 10): riga 3 "XYZ".
    out, status, timed_out = run_child(scroll_shrink_script("#{"b" * 11}0123456789X", row: 1, col: 1), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include('stdplane 4x11 riga 3 "XXYZ"', "fine")
    expect(status.exitstatus).to eq(0), out
  end

  it "su uno stdplane che scorre il render dopo un a capo di hline non lascia la metà orfana" do
    # 11 colonne da (1, 1): 10 "-" in riga 1, 11 in riga 2, l'ultimo va a capo in (3, 0).
    # Prima del fix la riga 1 teneva 11 "-" e l'ultimo cadeva sulla metà orfana in (2, 10): riga 3 "XYZ".
    script = scroll_shrink_script("", row: 1, col: 1).sub("std.putstr(TEXT)\n", "std.hline('-', 22, y: 1, x: 1)\n")
    out, status, timed_out = run_child(script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include('stdplane 4x11 riga 3 "-XYZ"', "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # Il primo scroll fa il render dentro il C, che ridimensiona lo stdplane con le righe già scritte nel buffer circolare
  # (logrow, notcurses.c:1780): senza un render prima della prima riga puttext perdeva righe e ne lasciava di vuote.
  # "entrava" non scorre sulle 6 righe vecchie ma sulle 4 nuove; "già scorso" entra, e lo permutava il render dopo. Con la
  # prima riga oltre le righe nuove lo scroll viene prima della prima scrittura.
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

  # Il render prima della prima riga viene dopo i controlli del testo: un rifiuto non chiama i callback di resize, non
  # ridimensiona lo stdplane e non diventa TerminalTooSmallError. Il segno combinante apre una riga, larga 0, a 20
  # colonne nei primi due casi, solo a 10 nel terzo: lì il rifiuto viene dopo il render, senza righe scritte.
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

  # Due wrapper dello stesso stdplane (ICH-448): A (lo stdplane tracciato)
  # controlla i bordi a 3x12, B (preso in prestito) scrive il glifo largo a
  # 3x13, poi il terminale torna a 12 colonne e taglia il glifo. Prima del fix
  # lo stato del controllo era solo di A, che a 12 colonne non rileggeva i bordi:
  # la scrittura di A sulla metà orfana cancellava la prima cella della riga sotto
  # (sull'ultima riga scriveva fuori dal framebuffer).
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

  # Inizio degli script con un terminale finto a pixel: un pty 24x80 con celle di 8x16 pixel al posto di stdin e un
  # thread che risponde alle query della grafica. Il terminale dichiara sixel in DA1, o con kitty: true si dichiara
  # Kitty. Lo script che segue apre il contesto su slave.path e può leggere KITTY.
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

  # Su un piano con un bitmap ncplane_at_yx_cell fallisce sempre (notcurses.c:274-277): i controlli dei glifi larghi
  # leggono la cella come "non è un glifo" e i metodi funzionano come prima (fix di review di ICH-450).
  # Con kitty: true il terminale finto si dichiara Kitty, che libera il buffer della sequenza dello sprixel dopo il
  # disegno (kitty.c:1186-1188); dopo nc.render ncplane_at_yx fa strdup(NULL) (notcurses.c:243): at andava in
  # crash, e ora solleva PlaneError su ogni piano con un bitmap (ICH-493).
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

  # Review di ICH-556 (decisione del piano confermata dall'utente): su un piano con un bitmap il controllo dei glifi
  # larghi di polyfill resta quello cella per cella, senza la copia del framebuffer. Lo script conta le letture:
  # glyph_at? legge ogni cella che ha una cella a destra, cioè righe x (colonne - 1) celle. Da ICH-669 su un piano con
  # un bitmap le letture sono quelle di fb_half, non di ncplane_at_yx_cell, che lì fallisce.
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

  # ICH-493 (opzione A dell'utente): at solleva PlaneError su ogni piano con un bitmap, sixel compreso, come
  # contents; prima restituiva la sequenza dello sprixel (sixel) o andava in SIGSEGV (kitty dopo il render).
  it "su un piano con un bitmap at solleva PlaneError, erase_region, gradient e polyfill funzionano come prima" do
    out, status, timed_out = run_child(bitmap_plane_script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("at Notcurses::PlaneError", "contents Notcurses::PlaneError", "erase_region ok", "gradient ok", "polyfill ok", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-487 (review): il fallback di half_at chiamava ncplane_at_yx anche sui piani con un bitmap.
  it "su un piano con un bitmap kitty già disegnato le scritture sollevano PlaneError (prima: SIGSEGV)" do
    out, status, timed_out = run_child(bitmap_plane_script(kitty: true), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("pixel kitty_animated", "at Notcurses::PlaneError", "contents Notcurses::PlaneError",
      "erase_region ok", "gradient ok", "polyfill ok", "putstr Notcurses::PlaneError", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-639 (regola 23): il rilascio degli EGC delle celle perse legge il framebuffer anche su un piano con un
  # bitmap, dove le celle stanno sotto lo sprixel. gradient le scrive anche lì (fill.c:36-41); il resize stacca il
  # bitmap (notcurses.c:875-877), e dopo ncplane_putstr_yx scrive. Due EGC da 6 MB nella colonna tagliata: dopo
  # il resize due altri devono entrare nei 16 MiB del pool.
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

  # ICH-760. Quando un'operazione stacca il bitmap da un piano, sprixel_hide salva la posizione del piano in quel
  # momento come zona da ridisegnare (sprite.c:83-93); con sixel un secondo blit cancella lo stato dello spostamento
  # (sprixel_load, sprite.c:161). Dopo uno spostamento il render non riscrive quindi le righe che il bitmap copriva
  # (limite nello YARD di Plane); resize_marginalized sposta per ultimo, e le riscrive. Lo stdplane è pieno di "x"; il
  # marcatore dice quando il lettore del pty ha ricevuto tutto il frame.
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

  # ICH-669. Un blit :pixel su un piano esistente non scrive celle (ICH-550): i glifi larghi restano nel framebuffer,
  # sotto il bitmap. braille_blit li sovrascrive cella per cella (blit.c:1107-1215), ma su un piano con un bitmap
  # ncplane_at_yx_cell fallisce sempre (notcurses.c:273-277) e il controllo dei glifi larghi non li vedeva: un blit
  # largo 2 celle in colonna 1 lasciava orfane la metà sinistra in colonna 0 e la metà destra in colonna 3. Lo script
  # legge le metà dal framebuffer privato, riga logica y nella riga fisica (y + logrow) % leny (internal.h:486-495):
  # L sinistra, R destra, n cella stretta, . cella vuota. Il piano che scorre ha logrow 1 dopo scrollup, e
  # erase_region, gradient e polyfill usano lo stesso controllo dei blit.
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

      # riga 1 con i glifi, poi uno scroll: la riga logica 0 è la riga fisica 1
      pl = bitmap.call(2, 32, scroll: true) do |p|
        p.putstr('abcdefghij', y: 0, x: 0)
        p.putstr('漢字漢字ab', y: 1, x: 0)
      end
      pl.scrollup
      logrow = pl.send(:internals, pl.to_ptr)[:logrow]
      before = read.call(pl, 0)
      braille.call(pl)
      puts "scroll logrow #{logrow} prima #{before} dopo #{read.call(pl, 0)} bitmap #{sprite.call(pl)}"

      # i riempimenti su una metà destra: polyfill da (0, 1) riempie tutte le metà destre, celle con EGC ""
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
      # il controllo non chiede più le celle a ncplane_at_yx_cell, che le rifiuta (notcurses.c:273-277)
      expect(out).not_to include("invoked on a sprixel plane")
      expect(status.exitstatus).to eq(0), out
    end
  end

  # ICH-214. Su un piano che ha fatto scroll il wrapper raddrizza le righe con due resize del C prima di un resize
  # e quando si accende l'autogrow. Un piano con un bitmap resta com'è: il primo resize staccherebbe il bitmap
  # (notcurses.c:875-877), e il figlio vedrebbe due resize.
  def scrolled_bitmap_script = pixel_terminal_script(kitty: false) + <<~'RUBY'
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      puts "pixel #{nc.pixel_support}"
      host = nc.stdplane.create_child(rows: 4, cols: 10, vscroll: true)
      host.putstr("a\nb\nc\nd\ne", y: 0, x: 0) # il piano scorre: logrow diverso da 0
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

  # ICH-550. Un blit :pixel su un piano esistente non scrive celle, e dopo il blit ncplane_at_yx_cell fallisce su
  # ogni cella (notcurses.c:274-277): il controllo dei glifi larghi di ICH-486 li prendeva per coperti a metà e
  # svuotava la sola metà sinistra. Il resize e i due render tolgono il bitmap: le celle tornano leggibili.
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
      # sopra una metà destra orfana in colonna 3 il C cancellerebbe anche la cella 4 (notcurses.c:1959-1965)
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

  # ICH-561. Dopo un blit :pixel il C riduce il piano allo sprixel tenendo l'origine (ncplane_resize in
  # ncvisual_render_pixels, visual.c:1127): un glifo largo a cavallo del bordo nuovo perde la metà destra, e la metà
  # sinistra resta orfana nell'ultima colonna. Ogni caso disegna tre righe di glifi larghi su un piano 4x10, fa il
  # blit, toglie il bitmap (resize e due render) e stampa le metà di ogni riga: L sinistra, R destra, . altro.
  # Su un piano che ha fatto scroll il resize sposta le righe (notcurses.c:976-994); con y: :top lo faceva anche
  # il C, che usava l'enum come spostamento: dal fix di ICH-636 il caso top è uguale a base; il secondo blit
  # trova le celle illeggibili (notcurses.c:279-283); su un piano 1x1 ncplane_erase_region toglierebbe il bitmap
  # (notcurses.c, ncplane_erase); il callback di un figlio che solleva lascia il piano ridotto e senza bitmap.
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
      unveil = lambda do |pl, rows, cols| # toglie il bitmap: le celle tornano leggibili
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
      widen = lambda do |pl, failing| # figlio il cui callback, una volta sola, porta il genitore a 5 colonne
        once = true
        callback = lambda do |_child|
          next unless once

          once = false
          pl.resize(pl.dim_y, 5)
          raise 'boom' if failing
        end
        pl.create_child(rows: 1, cols: 1, resize: callback)
      end
      bitmap = lambda do |pl| # at solleva PlaneError solo su un piano con un bitmap (ICH-493)
        pl.at(y: 0, x: 0)
        false
      rescue Notcurses::PlaneError
        true
      end
      cases = {
        'base' => lambda do |pl|
          blit.call(pl, 32, 24)
          halves = unveil.call(pl, 3, 5)
          pl.putstr('中', y: 0, x: 2) # accanto alla colonna 2, dove restava la metà orfana
          "#{halves} scrittura #{pl.contents(y: 0, rows: 1).inspect} #{pl.contents(y: 1, rows: 1).inspect}"
        end,
        'top' => lambda do |pl|
          blit.call(pl, 32, 24, y: :top)
          unveil.call(pl, 3, 5)
        end,
        'scroll' => lambda do |pl|
          pl.erase
          pl.scrolling = true
          pl.putstr("x\ny\nz\nw\nq\nr", y: 0, x: 0) # il piano scorre: logrow diverso da 0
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
        # Review della PR #56: il callback di un figlio riallarga il piano che il blit ha appena ridotto, e la metà
        # tagliata non è più nell'ultima colonna quando il blit ritorna.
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

  # Prima del fix: "base: LRL.. .LR.. ..L..", "top: .LR.. ..L.. .....", "scroll: .LR.. ..L.. LRL..",
  # "secondo: LRL.. .LR.. ..L..", "uno: bitmap true L..", "callback: boom [3, 3] LRL .LR ..L"; blit_rgba come base.
  # La scrittura larga accanto alla colonna 2 lasciava già invariata la riga dopo: resta come controllo.
  # Prima del fix della review: "riallarga: LRL... .LR... ..L...", "riallarga e solleva: boom [3, 5] LRL.. .LR.. ..L..".
  # Il bitmap di 32 pixel è alto 3 righe con sixel (36 pixel: multipli di 6) e 2 con Kitty: cambiano le righe che
  # restano nei casi scroll, callback e «riallarga e solleva».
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

  # ICH-636. Con :pixel su un piano esistente il C usa l'enum di :top e :left (1) come spostamento, e calcola
  # :center, :bottom e :right sul genitore ma li applica dalla posizione del piano (visual.c:1098-1127,
  # notcurses.c:953); sull'asse y il resize scarta le prime righe. Il wrapper allinea l'immagine dentro l'area del
  # piano di prima del blit: con scale: :none e lo stesso bitmap in celle il piano finisce dove child: true mette
  # il figlio (il caso confine mostra dove con sixel non vale). Ogni caso stampa
  # «come child» se la posizione coincide, e le righe del piano tolto il bitmap. Prima del fix (sixel): "top: yx
  # [7, 3] figlio [0, 0] 1AB|2jk||", "center: yx [15, 3] figlio [0, 0] |||", "bottom: yx [24, 3] figlio [1, 0] |||",
  # "right: yx [6, 60] figlio [0, 7] 0ab|1AB|2jk|"; il figlio di un callback che solleva lasciava il piano in [24, 3].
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
        unveil = lambda do |pl| # toglie il bitmap e legge le righe
          nc.render
          pl.resize(4, 10)
          2.times { nc.render }
          (0...4).map { |y| pl.contents(y: y, rows: 1) }.join('|')
        end
        child_yx = lambda do |opts| # dove child: true mette il figlio dentro un piano come quello del caso
          host = fresh.call
          image.call { |v| v.blit(plane: host, blitter: :pixel, scale: :none, child: true, **opts).yx }
        ensure
          host&.family_destroy
        end
        place = lambda do |pl, opts| # «come child», oppure le due posizioni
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
        # il callback di resize di un figlio solleva: il C ha già ridotto il piano e restituisce NULL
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
        # il callback di un figlio riallarga il piano durante il blit: il piano resta dentro la sua area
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
        # il callback di un figlio sposta il piano durante il blit: sugli assi simbolici vale l'area di prima, su
        # quelli numerici resta il move (review della PR #80: l'offset si sommava alla posizione nuova, e il
        # bitmap usciva dall'area)
        mover = lambda do |pl, y, x| # figlio il cui callback, una volta sola, sposta pl in (y, x)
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
        # confine (review della PR #80): con sixel il bitmap di child: true si arrotonda alla banda di 6 pixel
        # (visual.c:187) e può essere più alto del piano, quello sul piano esistente no (visual.c:377)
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
        # lo YARD: l'area è quella del momento del blit, e y: numerico diverso da 0 è rifiutato dal C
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
        # stream: ogni frame allineato, e lo spostamento che il blocco fa fra due frame resta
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
        # seconda review della PR #80: anche nello stream un move del callback dentro il frame non conta sugli
        # assi simbolici (il piano finiva in [16, 3], fuori dall'area 3..14)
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

  # Review della PR #29 (ICH-486, ICH-549): con xterm-256color :quad, :sextant e :octant degradano a :half, e la
  # matrice di visual_spec.rb non li esercita. Il terminale finto si presenta come foot (XTVERSION): notcurses
  # attiva i tre blitter, e no_degrade: true fa fallire il blit se il blitter non c'è.
  def foot_blitters_script(mutate: false) = "MUTATE = #{mutate}\n" + <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    if MUTATE # senza il controllo dei glifi larghi: la spec deve fallire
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
    # la spec fallisce senza il controllo: altrimenti non proteggerebbe niente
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

  # ICH-222: con output: su un file Direct#close porta il fd 1 su /dev/null durante ncdirect_stop. Qui il fd 1 è il
  # terminale (aperto in lettura e scrittura), come in una shell interattiva. Il testo che il terminale riceve fra
  # "mark" e "fine" è l'output dello stop: niente reset del C, e dopo lo stop lo stdout è di nuovo il terminale.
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
    # il pty scrive "\r\n" al posto di "\n" (ONLCR)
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

  # ICH-610: notcurses mette il fd 0 in O_NONBLOCK (in.c:1973). In un terminale i fd 0 e 1 vengono dallo stesso open e
  # condividono il flag: con output: nil le scritture stdio di Direct ricevevano EAGAIN su un terminale lento, e una
  # putstr di 64 KB sollevava DirectError con 11-30 KB arrivati. Il terminale è un pty letto a 100 KB/s dal processo
  # di rspec (SlowTerminal). Il figlio riporta su stderr, perché il suo stdout è il pty. NC_MODE:
  # - reopen: il wrapper riapre il tty dello stdout con un open suo;
  # - devtty: stdin e stdout aperti da /dev/tty (il pty è il terminale di controllo), che il wrapper non riapre: spegne
  #   O_NONBLOCK dopo l'init. Prova il ripiego anche da root, che riaprirebbe un tty con i permessi tolti;
  # - redirect: dopo l'init lo stdout va su un file (NC_FILE): Direct resta sul terminale, e il reset dello stop del C
  #   non finisce nel file;
  # - fork: testo non svuotato prima di un fork, come direct_fork_script ma con output: nil sul tty.
  def direct_shared_tty_script = <<~'RUBY'
    require 'fcntl'
    require 'notcurses'
    mode = ENV.fetch('NC_MODE')
    tty = File.open(ENV.fetch('NC_TTY'), File::RDWR)
    if mode == 'devtty'
      Process.setsid
      tty.ioctl(0x540E, 0) # TIOCSCTTY (Linux): il pty diventa il terminale di controllo
      tty.close
      tty = File.open('/dev/tty', File::RDWR)
    end
    STDIN.reopen(tty)
    STDOUT.reopen(tty) # fd 0 e 1 dallo stesso open, come in un terminale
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
      exit if pid.nil? # all'uscita la libc svuota i buffer stdio copiati dal padre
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

  # @return [Array(String, String)] l'output del figlio e i byte letti dal terminale
  def run_direct_shared_tty(mode, env: {})
    skip "/proc e TIOCSCTTY: solo Linux" unless RUBY_PLATFORM.include?("linux")

    terminal = SlowTerminal.new(100_000)
    env = env.merge("NC_TTY" => terminal.path, "NC_MODE" => mode)
    out, status, timed_out = run_child(direct_shared_tty_script, timeout: 30, env:)
    log = terminal.drain
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out[/fd prima (\d+)/, 1]).to eq(out[/dopo (\d+)/, 1]), "fd rimasti aperti dopo close:\n#{out}"
    # lo stop di notcurses rimette il flag di prima dell'init (in.c:2663): spento
    expect(out).to include("fd 1 non bloccante dopo close false")
    [out, log]
  ensure
    terminal&.close
  end

  # Il testo intero, poi il reset dello stop del C (OP e SGR0, notcurses.c:60-70): con output: nil il fd 1 resta sul
  # terminale durante lo stop. Poi lo stdout di Ruby, ancora sul terminale.
  def expect_text_then_reset(log)
    expect(log.scan(/x{10,}/).sum(&:size)).to eq(65_536)
    reset = log.index("\e[39;49m\e(B\e[m", log.rindex("x"))
    expect(reset).not_to be_nil, "il reset dello stop non è arrivato al terminale dopo il testo:\n#{log[-300..].inspect}"
    expect(log.index("RUBY_AFTER_CLOSE", reset)).not_to be_nil
  end

  it "Direct con output: nil e lo stdout che condivide il file aperto di stdin scrive 64 KB su un terminale lento" do
    out, log = run_direct_shared_tty("reopen")
    # il fd 1 condiviso resta non bloccante: Direct scrive su un open suo del terminale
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

  # ICH-628: con output: nil Util.save_init_tty prende in prestito IO.for_fd(1). Su Ruby 3.1-3.4 un IO#close di quel
  # IO, anche se il fd 1 resta aperto, interrompe con IOError (stream closed in another thread) le operazioni sul fd 1
  # degli altri thread. Il thread di init lo chiudeva dopo il ritorno di new, mentre il programma scrive su $stdout;
  # save_init_tty lo chiudeva durante new con il fd 1 che non è un terminale. Con $stdout non sync, su Ruby 3.1
  # l'errore è raro: gli script usano STDOUT.sync = true. Ruby 4.0 avvisa solo chi usa lo stesso oggetto IO.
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
          STDOUT.write('y' * 65_536) # subito dopo new: il thread di init sta ancora finendo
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

  # Lo stdout è una pipe del figlio. Uno scrittore manda più byte del buffer della pipe e resta in attesa sul fd 1;
  # Direct.new parte solo con lo scrittore fermo, e la pipe si svuota solo dopo new, prima di close. Senza
  # terminale di controllo (setsid) notcurses non apre /dev/tty (fd.c:469-470) e non interroga il terminale di chi
  # lancia la suite. Solo Direct, come nel criterio della issue: con la pipe piena un init che scrive sullo stdout
  # aspetterebbe il lettore.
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
        STDOUT.write('y' * 200_000) # più del buffer della pipe (64 KB): aspetta il lettore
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

  # ICH-630: con output: su un file Direct#close sposta il fd 1 su /dev/null durante lo stop e poi lo rimette
  # (ICH-222). Con IO#reopen, su Ruby 3.1-3.4, lo spostamento interrompeva con IOError (stream closed in another
  # thread) le operazioni sul fd 1 degli altri thread. Lo stdout è una pipe del figlio: uno scrittore manda più byte
  # del buffer della pipe e resta in attesa sul fd 1 per tutto close; la pipe si svuota solo dopo close. Dopo close il
  # fd 1 è di nuovo la pipe (stesso inode del lettore). Ruby 4.0 avvisa solo chi usa lo stesso oggetto IO: lì la spec
  # passa anche senza il fix.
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
        STDOUT.write('y' * 200_000) # più del buffer della pipe (64 KB): aspetta il lettore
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

  # ICH-218: il ridisegno di ncreader accende il cursore del terminale (reader.c:105). Il terminale finto registra
  # le sequenze; per ogni operazione del reader il figlio stampa l'ultima fra \e[?25h (mostra) e \e[?25l (nasconde).
  # order: i valori di cursor: dei reader, nell'ordine in cui girano (ICH-580).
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

  # ICH-681. Un blit :pixel riduce il piano allo sprixel dentro il C (visual.c:1127), fuori dalle guardie di
  # ICH-637. Sul piano in rotazione rotate_merge copiava poi le celle con le dimensioni vecchie (fill.c:448-451):
  # SIGSEGV, o «double free or corruption» con stream. Il callback di resize del figlio esegue HOW una volta sola,
  # durante CALL; dopo la rotazione lo script ripete HOW, che deve riuscire. Il piano è 10x40: un piano 10x20 ruota
  # nelle stesse dimensioni e il C non chiama i callback (notcurses.c:870-873).
  def rotating_pixel_script(how:, call: "rotate_cw", kitty: false)
    video = File.expand_path("../fixtures/visual/frames.mkv", __dir__)
    "HOW = #{how.inspect}\nCALL = #{call.inspect}\nVIDEO = #{video.dump}\n" + pixel_terminal_script(kitty: kitty) + <<~'RUBY'
      Process.setrlimit(:CORE, 0)
      Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
        puts "pixel #{nc.pixel_support}"
        pl = nc.stdplane.create_child(rows: 10, cols: 40)
        10.times { |y| pl.putstr('█' * 40, y: y, x: 0) }
        child = pl.create_child(rows: 1, cols: 1)
        rgba = "\xff".b * (16 * 8 * 4) # 16x8 pixel: una cella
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
        draw.call # a rotazione finita la guardia è spenta: il consiglio del messaggio è vero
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

  # I blitter di celle non ridimensionano il piano, e child: true disegna in un piano nuovo: restano permessi.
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

  # ICH-681, parere sul piano: lo stream è già partito quando un Fiber comincia la rotazione e resta sospeso nel
  # callback di resize. Il controllo all'ingresso di stream è già passato: senza quello dopo ogni frame, il frame 2
  # riduceva il piano e alla ripresa del Fiber rotate_merge scriveva 400 celle («free(): corrupted unsorted chunks»).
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

  # Review di ICH-681: dopo :stop il C esce senza altri blit (ffmpeg.c:544-549), quindi il controllo dopo il frame
  # non serve e stream restituisce false come dice il suo YARD (prima: PlaneError).
  it "Visual#stream con :pixel fermato dal blocco restituisce false anche con il piano in rotazione (ICH-681)" do
    out, status, timed_out = run_child(rotating_stream_fiber_script(stop: true), timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("rotazione sospesa: true", "stream: fermato dal blocco dopo 1 frame",
      "fiber: rotate_cw ok, dims [20, 20]", "fine")
    expect(status.exitstatus).to eq(0), out
  end

  # ICH-737: un Fiber sospeso in un callback chiamato dal C, e mai ripreso, tiene lo stop in attesa anche all'uscita
  # (ICH-541), con il thread di input di notcurses ancora in ppoll (in.c:2562). La pulizia finale di Ruby libera gli
  # handle di ffi (dlclose) e poi chiude il master del pty: il thread si svegliava per l'hangup in codice smappato
  # (SIGSEGV, exit 139). Lo script non chiude il master, non usa la forma a blocco di PTY.open e non fa fork:
  # ognuna di queste cose sveglia il thread prima del dlclose, o mai, e nasconde il crash. Il crash richiede che il
  # thread giri fra il dlclose e la fine del processo, quindi sotto carico può mancare: la spec ripete il figlio.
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

  # ICH-748, seconda review della PR #86. Uno stream :pixel su un piano esistente riduce il piano al bitmap a ogni
  # frame (visual.c:1127), e il C chiama il callback di resize del figlio dentro il blit, prima del blocco dello
  # stream (ffmpeg.c:519-540). Il frame che il C sta disegnando è valido: un blit dello stesso visual dal callback non
  # lo copia, e la durata del frame (letta dopo il blit, ffmpeg.c:531) resta. Un decode fino alla fine dal callback
  # svuota invece il frame: il segno resta anche se il blocco dopo ferma lo stream. Il blocco del primo frame
  # riallarga il piano e arma il callback, che parte al blit del secondo frame; il blocco del secondo ferma lo stream.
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
            # il C ha decodificato il secondo frame e il blit fallisce per il callback: il frame è valido, e lo stream
            # nuovo parte dal secondo frame con i suoi 0,1 s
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

  # Terza review della PR #86: un callback di resize che solleva ferma lo stream dopo una decodifica riuscita.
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

  # ICH-750, ICH-751: blit :pixel su un piano esistente (rifiuto della geometria larga o degenere prima del C) e
  # child: true (misure del figlio). Terminale finto a pixel, celle 8x16.
  describe "blit :pixel su un piano esistente e child: true (ICH-750, ICH-751)" do
    # ICH-750. Dopo un primo blit con il bitmap nel piano, pxoffx: 5 occupa 11 colonne su 10: il rifiuto lascia
    # misure, posizione e sprite com'erano; poi pxoffx: 0 riesce (consiglio del messaggio).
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

    # ICH-750. :scale [0, 5] sta appena dentro il piano; [5, 5] occupa 11 colonne su 10.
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
          # 1x84: con pxoffx: 5 occupa 11 colonne; con pxoffx: 0 non sfora, ma lo scaling riduce l'altezza a 0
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

    # ICH-750. Visual#geometry con le stesse opzioni solleva lo stesso VisualError di Visual#blit.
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

    # ICH-750. Visual.blit_rgba passa da blit_buffer: stesso controllo e piano intatto.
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

    # ICH-750. Il rifiuto con y: :bottom lascia il piano dove era.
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

    # ICH-750, regola 20. Ogni rifiuto prima del C (larghezza, y: :bottom, degenere, blit_rgba, primo frame dello
    # stream) lascia intatto un piano testuale occupato: egcpool pieno, glifo largo, colori, stili e cursore.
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
            # pxoffx uguale alla cella: ncvisual_geom fallisce, e stream rifiuta nel ramo prima di check_pixel_fit!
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

    # ICH-750. Su sixel il limite di 640 px fa entrare il bitmap in un piano di 80 colonne: niente falsi rifiuti.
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
          # la larghezza massima toglie solo il rifiuto per larghezza: con :scale il bitmap 1x1000 resta degenere
          pl = nc.stdplane.create_child(rows: 2, cols: 80)
          Notcurses::Visual.from_rgba("\xff".b * 4000, rows: 1, cols: 1000) do |v|
            v.blit(plane: pl, blitter: :pixel, scale: :scale, pxoffx: 5)
            puts "scale 1x1000 ok"
          rescue Notcurses::Error => e
            puts "scale 1x1000 #{e.class.name[/\w+\z/]}: #{e.message}"
          end
          pl.close
          # anche con :stretch: su 1 riga (16 px) il C toglie l'altezza al tetto sixel, poi pxoffy: 13 la porta sotto zero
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

    # ICH-750. Stream su piano esistente con :pixel: il controllo avviene prima del C, che altrimenti cancella il piano.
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

    # ICH-750, limite nello YARD di stream: senza plane: il primo frame crea un piano largo una colonna più del
    # terminale (81), e dal secondo il C lo usa come piano esistente e chiede 82 colonne. Con sixel il bitmap si
    # ferma alla larghezza massima del terminale (640 px) e lo stream arriva alla fine.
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

    # ICH-750. Geometria degenere (0 righe o colonne, o rpix sotto zero) su :scale: prima il close abortiva il processo.
    def degenerate_pixel_script(kitty:)
      pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        Process.setrlimit(:CORE, 0)
        STDERR.reopen(File::NULL, 'w')
        # Ruby intercetta SIGABRT e a volte il crash handler si blocca: lascia il segnale al sistema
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

    # ICH-751. child: true su un genitore R x 10 in (2, 3): misure e posizione del figlio come le dà il C, e
    # geometry(plane: parent, child: true, ...) dà le stesse misure di child.dims.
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
            # y: e x: numerici negativi: il C li toglie dalle misure del genitore (visual.c:169-174), il figlio cresce
            ['stretch R=4 y-2 x-2 off15,5', 4, {scale: :stretch, y: -2, x: -2, pxoffy: 15, pxoffx: 5}],
            # genitore più basso di -y: il confronto senza segno di visual.c:166 parte dall'altezza della pila
            ['stretch R=1 y-2 x-2 off15,5', 1, {scale: :stretch, y: -2, x: -2, pxoffy: 15, pxoffx: 5}],
            # le stesse opzioni con :scale: le misure dipendono da scale: (visual.c:179-183)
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
        # il consiglio promette solo la larghezza: con pxoffx: 0 il bitmap 1x84 resta degenere (regola 22)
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
      # su sixel la larghezza rientra in 80 colonne, ma lo scaling tronca l'altezza a 0
      expect(out_sixel[/^scale 1x1000 .*$/].to_s).to include("VisualError", "bitmap :pixel degenere", "in 0x80 celle")
      expect(out_sixel[/^stretch 1x80 .*$/].to_s).to include("VisualError", "bitmap :pixel degenere", "in 1x80 celle")
      out_kitty, status_kitty, timed_out_kitty = run_child(pixel_fit_wide_script(kitty: true), timeout: 30)
      expect(timed_out_kitty).to be(false), out_kitty
      expect(status_kitty.exitstatus).to eq(0), out_kitty
      expect(out_kitty).to include("pixel kitty_animated", "fine")
      expect(out_kitty[/^blit VisualError: .*$/].to_s).to include("il bitmap :pixel occupa 81 colonne, il piano ne ha 80",
        "pxoffx: 0")
      expect(out_kitty[/^scale 1x1000 .*$/].to_s).to include("VisualError", "bitmap :pixel degenere")
      # senza il tetto sixel l'altezza resta 16 px: Kitty rifiuta per larghezza, come nel blit qui sopra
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

  # ICH-764: Visual#create_plane con :pixel passava da ncvisualplane_create (crea il piano e fa subito il blit), fuori
  # dal controllo di ICH-750. Una geometria degenere abortiva dentro la chiamata (destroy_tam con le misure del piano,
  # internal.h:777-783); un bitmap più largo del piano dava il messaggio generico. Terminale finto a pixel, celle 8x16.
  describe "Visual#create_plane con :pixel (ICH-764)" do
    # Piano 4x10, figlio dello stdplane 24x80 (in (2, 3)) o radice di una pila nuova. "piani" è la differenza di
    # nc.stats.planes dopo il close del piano: 0 anche dopo un rifiuto. 100x1000 con leny: 1 è degenere solo nella
    # regione ritagliata (l'immagine intera dà 1x10 celle).
    def create_plane_pixel_script(kitty:)
      pixel_terminal_script(kitty: kitty) + <<~'RUBY'
        Process.setrlimit(:CORE, 0)
        STDERR.reopen(File::NULL, 'w')
        # Ruby intercetta SIGABRT e a volte il crash handler si blocca: lascia il segnale al sistema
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
            # senza scaling 81 px occupano 11 colonne: lo rifiuta già ncvisual_geom (visual.c:335-340)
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
          # stesso errore di Visual#blit sullo stesso piano, con il consiglio pxoffx: 0 provato nella riga dopo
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

  # ICH-769: con la geometria fallita il disegno C non parte e blit e blit_rgba sollevano l'errore della geometria
  # (lo stesso di Visual#create_plane); geometry tiene il suo. blit(child: true) passa da ncvisual_blit e dà il
  # messaggio NULL nuovo, con il consiglio su child: true. Terminale finto a pixel, celle 8x16.
  describe "blit :pixel con la geometria fallita (ICH-769)" do
    # ICH-769. Senza scaling il C rifiuta il bitmap più largo, più alto o con una cella in più di pxoffx/pxoffy:
    # blit e blit_rgba danno il messaggio della geometria, create_plane lo dava già, geometry quello di sempre, e
    # dims, yx e testo del piano restano com'erano.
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

    # ICH-769. :scale_hires si comporta come :scale: con pxoffy: 5 e pxoffx: 5 il bitmap 40x50 occupa 11 colonne su un
    # piano 4x10, come per :scale. blit, geometry e create_plane danno lo stesso VisualError.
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

    # ICH-769. blit(child: true) non passa da keeping_glyphs_whole: ncvisual_blit calcola la geometria e restituisce
    # NULL; il messaggio perde lo stdplane e nomina il bitmap :pixel più grande del genitore.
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

  # Context#dims è la misura dello stdplane, e cambia solo con il render della pila standard; il C chiama il callback
  # delle radici di una pila una volta sola, al primo render di quella pila dopo il resize del terminale
  # (render.c:98-115). L'area giusta è quella dell'ultimo frame, che ogni render di ogni pila aggiorna prima dei
  # callback (render.c:92-96).
  describe "radici con margins: e resize del terminale (ICH-759)" do
    # Inizio degli script: contesto a 24x80 con i margini CTX (nil = nessuno) in un processo figlio. show confronta un
    # piano con margins: M con le misure attese per il terminale di adesso.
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

    # Esegue body dentro il contesto e confronta le righe che stampa.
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

      # Il C dà a una radice nuova l'area dello stdplane (notcurses.c:595-605) e alla sua pila le misure nuove
      # (notcurses.c:525-526): senza margini del contesto il callback non parte più, e la misura vecchia resterebbe.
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

    # Il layout privato di Context::Internals: notcurses_at_yx confronta le coordinate con gli stessi campi
    # (render.c:1628-1639) e restituisce NULL fuori dall'area.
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

  # notcurses_resize_internal sottrae i margini da misure unsigned (render.c:84-91): con il terminale più piccolo dei
  # margini le misure si riavvolgono. Una sola sotto i margini dava un render fallito, o un refresh riuscito con
  # 4294967295 righe; tutte e due un overflow dell'heap e l'abort del processo. I margini [1, 2, 3, 4] chiedono 4 righe
  # e 6 colonne.
  describe "terminale più piccolo dei margini del contesto (ICH-816)" do
    # Inizio degli script: un pty 24x80 al posto di stdin, OPTS per un contesto con i margini e say, che scrive su
    # stderr perché uno script può spostare stdout.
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

    # Esegue lo script in un processo figlio e confronta le righe che scrive.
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
            std.putstr('x' * 74, y: 5, x: 0) # il cursore oltre l'ultima colonna: putegc e putc vanno a capo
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
        "0x80: stdplane 1x1", # il C scarta una misura a 0 e tiene quella di prima (termdesc.c:1609)
        "il terminale è 3x1, ma i margini del contesto chiedono almeno 4x1 (righe x colonne)")
    end

    # Il C rilegge il terminale da solo: fra il controllo e la sua lettura una misura può ancora scendere sotto i
    # margini. LATE restringe il terminale all'ingresso della funzione C, dopo il controllo.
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

    # Il C legge le misure da un dup dell'output se è un tty, altrimenti da /dev/tty (get_tty_fd, fd.c:455-485)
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
          slave.winsize = [20, 80] # il render prima della scrittura chiama il callback
          say.call(try.call { std.putstr("a\nb", y: 0, x: 0) })
          2.times { |y| say.call(std.contents(y: y, rows: 1).strip.inspect) }
        end
      RUBY
    end

    # Le uscite di ncplane_scrollup_child prima del render (notcurses.c:1819-1837)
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
            def private_layouts? = false # un'altra libreria: fixedbound non si legge, e il figlio fisso si controlla
          end
          say.call("fisso, senza i campi privati: #{try.call { std.scrollup_child(fixed) }}")
        end
      RUBY
        "fisso, senza i campi privati: TerminalTooSmallError")
    end

    # Più righe fanno un render prima della prima, anche se entrano; una riga sola no, e il C non disegna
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

    # Un testo allineato che entra non va a capo: si scrive con le misure dell'ultimo render, come putstr con x: e come
    # su un piano che non scorre. Uno che non entra fa ancora il render prima, e in un terminale allargato si scrive.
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
        GC.disable # un IO dimenticato resta aperto
        count = -> { Dir.children('/proc/self/fd').count { |fd| (File.readlink("/proc/self/fd/#{fd}") rescue nil) == slave.path } }
        before = count.call
        # i fd del pty in più; il thread di init chiude il suo poco dopo il ritorno di new
        extra = lambda do
          100.times { count.call == before ? break : sleep(0.01) }
          count.call - before
        end
        Notcurses::Context.open(**OPTS) { |nc| nc.render }
        say.call("close: #{extra.call}")
        failed = try.call { Notcurses::Context.new(**OPTS, termtype: 'inesistente', loglevel: :silent) }
        say.call("init fallito: #{failed} #{extra.call}")
        # senza InitRelay, che chiude la sua copia da solo prima o dopo il fork (init_relay_spec.rb)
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
