# Generated from notcurses 3.0.17
# Source: notcurses/src/lib/render.c
# frozen_string_literal: true

require "json"
require_relative "../support/nc_helpers"
require_relative "../support/slow_terminal"

# ICH-609: la scrittura del frame (Context#render, Context#refresh,
# Plane#scrollup sullo stdplane) rilascia il GVL dalla porta esclusiva di
# Notcurses::Guard. Ogni esempio gira in un processo figlio con un timeout
# (NcHelpers.run_child), su un pty che il processo di rspec legge a 100 KB/s
# (SlowTerminal): un frame di 12 KB aspetta il lettore circa 120 ms. Il
# figlio scrive le sue misure in righe "result NOME JSON". Le soglie sono
# larghe: le durate alternano circa 80 e 120 ms (studio ICH-602,
# memory/studio-gvl.md), e la CI gira in un container.
RSpec.describe "Rilascio del GVL nella scrittura del frame (integrazione, pty lento)" do
  # Inizio comune dei figli: il pty come stdin e come output del contesto, un
  # frame di riscaldamento (il primo frame dopo l'init entra nel buffer del
  # kernel senza aspettare), un thread "ticker" che fa sleep 0.001 in un
  # ciclo e tiene la pausa più lunga fra due tick.
  def prelude = <<~'RUBY'
    require "io/console" # IO#winsize= per le prove del resize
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

    # Tutte le celle dello stdplane 60x200 con ch: circa 12 KB di frame se ch cambia.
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
            @last = t # dopo max: chi vede il tick nuovo vede anche la sua pausa
          end
        end
      end

      # Comincia una misura: aspetta un tick e azzera la pausa più lunga.
      def start
        wait_after(now)
        @max = 0.0
      end

      # Aspetta un tick dopo l'istante t: la pausa che contiene t è già in max.
      def wait_after(t)
        deadline = now + WAIT_S
        sleep 0.0002 until @last > t || now > deadline
        raise "il ticker non gira" unless @last > t
      end
    end

    # Le chiamate alle gemelle senza GVL: [thread, inizio, fine, valore]. Con
    # un'eccezione asincrona arrivata dentro ruby-ffi al ritorno del C la
    # chiamata non compare.
    NOGVL = []
    # Un metodo per gemella, scritto come testo: la regola 8 vieta define_method.
    def watch_nogvl!
      code = Notcurses::FFI.attached_functions.keys.grep(/_nogvl\z/).map do |name|
        "def #{name}(*args) = (t0 = now; rc = super; NOGVL << [Thread.current, t0, now, rc]; rc)\n"
      end
      Notcurses::FFI.singleton_class.prepend(Module.new { module_eval(code.join) })
    end

    def nogvl_span(thread, from) = NOGVL.find { |th, t0, _, _| th.equal?(thread) && t0 >= from }
  RUBY

  # @param head [String] codice del figlio prima di {prelude}, cioè prima di
  #   require "notcurses"
  # @return [Array(Hash, String)] le righe "result" del figlio per nome e i
  #   byte che il terminale ha letto
  def run_gvl(body, env: {}, head: "", timeout: 20)
    terminal = SlowTerminal.new(100_000)
    out, status, timed_out = NcHelpers.run_child(head + prelude + body, timeout:,
      env: env.merge("NC_TTY" => terminal.path))
    log = terminal.drain
    expect(timed_out).to be(false), "il figlio non è terminato in #{timeout} s (un thread bloccato?):\n#{out}"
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

  # Celle del carattere ch scritte sul terminale: le serie di almeno 10 ch
  # (nessuna escape ne contiene), così un frame diviso da spostamenti del
  # cursore conta lo stesso. Un frame intero di ch sono 60 x 200 celle.
  def cells(log, ch) = log.scan(/#{ch}{10,}/).sum(&:size)

  # Criteri 1 e 4: con release_gvl: true (default) un altro thread Ruby
  # avanza durante la scrittura; con false (NC_HOLD) resta fermo per tutta la
  # scrittura, come prima di ICH-609. Senza NC_HOLD lo script non passa la
  # keyword, così gira anche con la lib di master.
  def frame_script = <<~RUBY
    op = ENV.fetch("NC_OP")
    opts = {scrolling: op == "scrollup"}
    opts[:release_gvl] = false if ENV["NC_HOLD"]
    nc = open_context(**opts)
    ticker = Ticker.new
    reps = Array.new(6) do |i|
      fill(nc, ("a".ord + i).chr) unless op == "refresh" # refresh riscrive tutto il frame
      ticker.start
      t0 = now
      case op
      when "render" then nc.render
      when "refresh" then nc.refresh
      when "scrollup" then nc.stdplane.scrollup # render dentro il C, con le righe nuove
      end
      t1 = now
      ticker.wait_after(t1)
      {ms: ms(t1 - t0), pause: ms(ticker.max)}
    end
    nc.close
    report "reps", reps
  RUBY

  # @return [Array(Float, Float, Array<Hash>)] mediane della durata e della
  #   pausa del ticker in ms, e le ripetizioni
  def frame_medians(op, env = {})
    reps = run_gvl(frame_script, env: env.merge("NC_OP" => op)).first.fetch("reps")
    [median(reps.map { |r| r["ms"] }), median(reps.map { |r| r["pause"] }), reps]
  end

  {"render" => "Context#render", "refresh" => "Context#refresh",
   "scrollup" => "Plane#scrollup sullo stdplane che scorre"}.each do |op, what|
    it "#{what} lascia girare un altro thread Ruby mentre il terminale lento legge il frame, " \
       "e con release_gvl: false lo tiene fermo" do
      duration, pause, reps = frame_medians(op)
      # la scrittura aspetta davvero il terminale: 12 KB a 100 KB/s
      expect(duration).to be >= 50, reps.to_s
      expect(pause).to be < duration * 0.25, reps.to_s
      duration, pause, reps = frame_medians(op, "NC_HOLD" => "1")
      expect(duration).to be >= 50, reps.to_s
      expect(pause).to be >= duration * 0.75, reps.to_s
    end
  end

  # ICH-611, criteri 2 e 3: su uno stdplane che scorre l'a capo di una
  # scrittura fa il render dentro ncplane_put (notcurses.c:1978-1981). fill
  # lascia il cursore a x == cols nell'ultima riga, così il primo EGC va a
  # capo e il render riscrive tutto lo schermo (circa 12 KB). Solo quella
  # chiamata C usa una gemella: NOGVL ne conta una per ripetizione. Nel figlio
  # c'è solo il ticker, che dorme: nessun thread calcola.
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

  %w[putstr putegc putc hline puttext].each do |op|
    it "Plane##{op} che fa scorrere lo stdplane lascia girare un altro thread mentre il terminale lento legge " \
       "il frame, con una sola chiamata senza GVL; con release_gvl: false lo tiene fermo" do
      duration, pause, reps = line_medians(op)
      expect(duration).to be >= 50, reps.to_s
      expect(pause).to be < duration * 0.25, reps.to_s
      expect(reps.map { |r| r["nogvl"] }.uniq).to eq([1]), reps.to_s
      duration, pause, reps = line_medians(op, "NC_HOLD" => "1")
      expect(duration).to be >= 50, reps.to_s
      expect(pause).to be >= duration * 0.75, reps.to_s
      expect(reps.map { |r| r["nogvl"] }.uniq).to eq([0]), reps.to_s
    end
  end

  # Criterio 2: il blocco di un FdPlane, che un thread alimenta ogni ms,
  # aspetta all'ingresso del wrapper mentre il render scrive senza GVL. La
  # sonda (prepend sulla classe singleton di Notcurses::FFI, solo nel figlio)
  # segna l'inizio di ogni chiamata C del wrapper che usa il contesto, un piano
  # o una cella, e l'intervallo di ogni chiamata senza GVL. Una
  # sovrapposizione è una chiamata di un altro thread che inizia dentro uno di
  # quegli intervalli. Senza la porta, con il solo blocking: true, sono
  # migliaia (studio ICH-602, fatto 1).
  def fdplane_script = <<~'RUBY'
    pure = /\Anotcurses_(?:version|core_init|init|lex_|str_|ucs32_to_utf8|accountname|hostname|osversion)/
    CALLS = [] # [thread, nome, inizio]
    SPANS = [] # [thread, inizio, fine]
    watched = Notcurses::FFI.attached_functions.keys.select do |n|
      n.match?(/\A(?:ncplane|ncpile|nccell|notcurses)_/) && !n.match?(pure)
    end
    # Un metodo per funzione, scritto come testo: la regola 8 vieta define_method.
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

  it "il blocco di un FdPlane non fa chiamate C mentre il render scrive senza GVL" do
    results, = run_gvl(fdplane_script)
    probe = results.fetch("probe")
    expect(probe["overlaps"]).to eq({}), probe.to_s
    # su Ruby 3.1 alcuni render tengono il GVL quando il blocco è dentro il wrapper (studio ICH-602, fatto 14)
    expect(probe["nogvl"]).to be >= 1, probe.to_s
    expect(probe["block_calls_during_renders"]).to be >= 1, probe.to_s
  end

  # Criterio 3: un Thread#raise durante il render arriva all'uscita della
  # chiamata, dopo il valore di ritorno del C (che la sonda vede), e il frame
  # arriva intero al terminale; un gestore trap che chiama il wrapper gira
  # durante il render del thread principale, e mentre il thread principale
  # aspetta alla porta il render di un altro thread. I frame da controllare
  # hanno ognuno il suo carattere (k, m, p, v, w), che nessun altro frame usa.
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
        sleep WAIT_S # lo Stop arriva qui
      rescue Stop
        t_rescue = now
      end
      t_raise = raiser.value
      span = nogvl_span(Thread.main, t0)
      fill(nc, after)
      nc.render # il render dopo riesce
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

    # il segnale arriva al thread principale durante il suo render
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

    # un altro thread fa il render; il thread principale aspetta alla porta, e il gestore anche
    fill(nc, "d")
    nc.render # buffer del pty pieno: il render dopo aspetta il lettore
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

  it "un Thread#raise e un gestore trap che chiama il wrapper durante il render non bloccano nessun thread " \
     "e non tagliano il frame" do
    results, log = run_gvl(interrupt_script)
    raises = results.fetch("raise")
    info = results.to_s
    interrupted = raises.reject { |r| r["returned"] }
    expect(interrupted).not_to be_empty, info
    interrupted.each do |r|
      # la chiamata C senza GVL è tornata con 0 mentre lo Stop era già in volo, e lo Stop è arrivato dopo
      expect([r["rc"], r["raise"] < r["c_end"], r["rescue"] >= r["c_end"]]).to eq([0, true, true]), info
    end
    own = results.fetch("own_render")
    expect([own["nogvl"], own["trap_y"].is_a?(Integer)]).to eq([true, true]), info
    other = results.fetch("other_render")
    expect([other["nogvl"], other["main_y"].is_a?(Integer), other["trap_y"].is_a?(Integer)]).to eq([true, true, true]), info
    %w[k m p v w].each { |ch| expect(cells(log, ch)).to eq(60 * 200), "frame #{ch}: #{cells(log, ch)} celle\n#{info}" }
  end

  # ICH-611: un'eccezione asincrona durante il render senza GVL di un a capo
  # arriva appena la chiamata C torna, subito dopo l'EGC che va a capo: il
  # testo resta scritto fino a lì e la scrittura dopo riesce (scelta
  # dell'utente del 2026-11-30, nello YARD di Plane#putstr). Dentro
  # Thread.handle_interrupt(Object => :never) il testo si scrive tutto e
  # l'eccezione arriva dopo. Il thread che lancia aspetta con sleep, non con
  # una Queue: un thread svegliato da Queue#push è in stato "run", e la riga
  # terrebbe il GVL (Plane.computing_elsewhere?).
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
        sleep 0.01 # il thread ha già avuto il suo primo turno: dorme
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
          sleep WAIT_S # lo Stop arriva qui
        rescue Stop
          rescued = true
        end
        raiser.join
        y, x = std.cursor
        rep = {masked: masked, returned: returned, rescued: rescued, cursor: [y - rows, x], nogvl: NOGVL.map(&:last),
               above: std.contents(y: rows - 2, x: 0, rows: 1, cols: 16),
               last: std.contents(y: rows - 1, x: 0, rows: 1, cols: 16)}
        std.putstr("dopo\\n") # la scrittura dopo riesce
        rep
      end
    end
    nc.close
    report "reps", reps
  RUBY

  it "un Thread#raise durante il render di un a capo arriva subito dopo l'EGC che va a capo; " \
     "dentro Thread.handle_interrupt(Object => :never) il testo si scrive tutto" do
    reps = run_gvl(line_interrupt_script).first.fetch("reps")
    info = reps.to_s
    free, masked = reps.partition { |r| !r["masked"] }
    cut = free.reject { |r| r["returned"] }
    expect(cut).not_to be_empty, info
    cut.each { |r| expect([r["rescued"], r["nogvl"], r["cursor"], r["last"]]).to eq([true, [1], [-1, 1], "r"]), info }
    # con la maschera lo Stop arriva al primo controllo di Ruby dopo il blocco (qui lo sleep)
    masked.each { |r| expect([r["rescued"], r["cursor"], r["above"]]).to eq([true, [-1, 0], "riga interrotta"]), info }
  end

  # Review della PR #51, finding 1: alla fine di una chiamata senza GVL
  # hand_off toglie l'operazione del thread per far entrare chi aspetta
  # all'ingresso, e chi usciva per ultimo eseguiva la chiusura rinviata mentre
  # la scrittura usava ancora il puntatore del piano (segfault). Il thread
  # principale scrive una riga che scorre; W entra nel wrapper durante il
  # render senza GVL e aspetta all'ingresso; C chiude il contesto, e la
  # chiusura si rinvia. Atteso: il figlio esce con 0, e la scrittura finisce
  # o solleva ClosedError.
  def close_during_line_script = <<~RUBY
    nc = open_context(scrolling: true)
    std = nc.stdplane
    rows, cols = std.dims
    fill(nc, "k")
    std.putstr("a", y: rows - 1, x: cols - 1) # il cursore resta a x == cols: il primo EGC va a capo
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
    it "Plane##{op}: una chiusura da un altro thread durante una riga che scorre, con un thread fermo " \
       "all'ingresso, avviene dopo la scrittura" do
      close = run_gvl(close_during_line_script, env: {"NC_OP" => op}).first.fetch("close")
      expect(close["a"]).to eq("written").or(eq("closed")), close.to_s
      expect(close["c"]).to eq("closed"), close.to_s
    end
  end

  # Review della PR #50, finding 1: un callback di resize dell'utente che
  # aspetta un altro thread che usa il wrapper. Con la porta chiusa durante il
  # callback l'altro thread aspetterebbe all'ingresso per sempre; su master,
  # e con release_gvl: false, entra. ncpile_render gira fuori dalla porta, e
  # refresh e scrollup, che chiamano i callback dentro la chiamata C, tengono
  # il GVL se il contesto ha un callback di resize dell'utente (veto). Il join
  # ha una scadenza: prima del fix l'esempio fallisce in WAIT_S secondi.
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
    # ICH-611: il cursore è a x == cols nell'ultima riga, il primo EGC va a capo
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
    it "#{op}: un callback di resize che aspetta un altro thread che usa il wrapper non blocca " \
       "(#{nogvl ? "il frame si scrive ancora senza GVL" : "la chiamata tiene il GVL"})" do
      resize = run_gvl(resize_wait_script, env: {"NC_OP" => op}).first.fetch("resize")
      expect([resize["joined"], resize["nogvl"]]).to eq([[true], nogvl]), resize.to_s
    end
  end

  it "refresh senza callback di resize dell'utente (:placewithin) scrive ancora senza GVL" do
    resize = run_gvl(resize_wait_script, env: {"NC_OP" => "refresh", "NC_SYMBOL" => "1"}).first.fetch("resize")
    expect(resize["nogvl"]).to be(true), resize.to_s
  end

  # Variante della review: l'altro thread tiene un Mutex e poi usa il wrapper,
  # il callback prende lo stesso Mutex. Il guardiano esce con 9 se refresh non torna.
  def resize_mutex_script = <<~RUBY
    nc = open_context
    m = Mutex.new
    inside = Queue.new
    go = Queue.new
    other = Thread.new { m.synchronize { inside << true; go.pop; nc.stdplane.dims } }
    inside.pop
    Thread.new { sleep WAIT_S; puts "guardiano: refresh fermo"; exit!(9) }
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

  it "refresh: un callback di resize che prende un Mutex tenuto da un thread fermo all'ingresso non blocca" do
    expect(run_gvl(resize_mutex_script).first.fetch("mutex")).to eq({"ok" => true})
  end

  # Con il gestore di SIGWINCH di notcurses (no_winch_sighandler: false)
  # ncpile_rasterize chiama notcurses_refresh dopo un SIGWINCH (render.c:1538-1541,
  # in.c:31-39), quindi anche i callback di resize. Il callback cambia di nuovo
  # le dimensioni alla prima chiamata (in ncpile_render), così la seconda
  # arriva dentro il rasterize: lì aspetta l'altro thread.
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

  it "con il gestore di SIGWINCH di notcurses il rasterize che chiama un callback di resize tiene il GVL" do
    raster = run_gvl(raster_resize_script).first.fetch("raster")
    expect([raster["calls"], raster["joined"], raster["nogvl"]]).to eq([2, [true], false]), raster.to_s
  end

  # Commento della issue: un fork mentre un altro thread è nella chiamata senza
  # GVL. Il figlio del fork non ha quel thread: senza l'azzeramento della porta
  # (Guard.reset_gate_after_fork) ogni operazione del wrapper lo aspetta per
  # sempre. GateAtFork, prepend prima di notcurses e quindi sotto il suo hook
  # di Process._fork, legge nel figlio la porta prima dell'azzeramento: prova
  # che il fork è avvenuto con la porta del thread del render.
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

  it "un fork mentre un altro thread scrive il frame senza GVL lascia usare il wrapper nel figlio" do
    fork = run_gvl(fork_body, head: gate_at_fork).first.fetch("fork")
    # exit nil: il figlio del fork è rimasto fermo 3 s; 3: il fork è avvenuto senza la porta del render
    expect(fork["exit"]).to eq(0), fork.to_s
  end
end
