# Generated from notcurses 3.0.17
# Source: notcurses/src/lib/render.c
# frozen_string_literal: true

# Applicazione di benchmark/gvl/run.rb (studio ICH-602), in un processo
# figlio: la avvia run.rb, non si esegue a mano.
#
#   ruby -Ilib benchmark/gvl/app.rb OPERAZIONE MODO TTY
#   ruby -Ilib benchmark/gvl/app.rb list
#
# OPERAZIONE: una chiave di OPS (list le stampa una per riga ed esce). MODO:
# today (Context.new con release_gvl: false, il comportamento di prima di
# ICH-609: la funzione C tiene il GVL), blocking (come today, e prima
# dell'init ridichiara le funzioni C dell'operazione con blocking: true, solo
# in questo processo e senza protezioni: per confronto) o gate (release_gvl:
# true, il default: la porta esclusiva di lib/notcurses/guard.rb). La porta
# copre render, refresh, scrollup e scrollup_child, e le scritture di Direct
# oltre Direct::LONG_WRITE byte (ICH-612: Direct.new con release_gvl: come
# Context; nel modo gate il testo va sul fd da Ruby, non da ncdirect_putstr);
# per le altre operazioni il modo gate resta nella tabella e misura lo stesso
# percorso di today: la riga mostra che la porta non lo
# copre. Il processo diventa leader di sessione e prende TTY come terminale
# di controllo. fd 3: righe per run.rb
# ("ready", "rep JSON"); fd 4: righe "go" da run.rb, una prima di ogni
# ripetizione e una per chiudere. REPS e WARMUP: ripetizioni; TIMEOUT_S:
# scadenza di ogni attesa.
#
# Un thread «ticker» fa sleep 0.001 in un ciclo e tiene la pausa più lunga
# fra due tick: con la funzione C che tiene il GVL il ticker resta fermo per
# tutta la scrittura sul terminale.
#
# Come si controlla che la ridichiarazione sia attiva: il percorso del
# wrapper chiama le funzioni come metodi del modulo Notcurses::FFI (per
# esempio Context#render → FFI.ncpile_rasterize, con release_gvl: false), e
# attach_function ridefinisce quei metodi. Il controllo è la misura: con un
# terminale a 100 KB/s, nel modo today la pausa del ticker è circa la durata
# dell'operazione, nei modi blocking e gate scende a pochi ms mentre la
# durata resta la stessa. In più nel modo blocking il figlio controlla che
# attached_functions contenga una funzione nuova (non quella di lib/).

require "json"
require "notcurses"
# IO#wait_readable è nel core da Ruby 3.2: su 4.0 require "io/wait" stampa un avviso (come context.rb)
require "io/wait" unless IO.method_defined?(:wait_readable)

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

# Riempie tutto lo stdplane con il carattere della ripetizione i: ogni cella
# cambia rispetto alla ripetizione prima (200x60 celle, circa 12 KB a frame).
def fill(nc, i)
  plane = nc.stdplane
  rows, cols = plane.dims
  line = ("a".ord + (i % 26)).chr * cols
  rows.times { |y| plane.putstr(line, y: y, x: 0) }
end

# bytes byte di righe da 199 caratteri più "\n", con il carattere della
# ripetizione i (l'ultima riga può restare a metà).
def direct_text(i, bytes) = (((("a".ord + (i % 26)).chr * 199) + "\n") * ((bytes / 200) + 1)).byteslice(0, bytes)

# putstr e flush di Direct, con la durata di ognuno.
def direct_write(d, text)
  t0 = now
  d.putstr(text)
  t1 = now
  d.flush
  {putstr: t1 - t0, flush: now - t1}
end

# RELEASE_GVL è definita dopo la lettura di ARGV.
def open_context(tty)
  Notcurses::Context.new(output: tty, termtype: "xterm-256color", suppress_banners: true, release_gvl: RELEASE_GVL)
end

# Uno stdplane che scorre, riempito e già disegnato.
def open_scrolling(tty)
  nc = open_context(tty)
  nc.stdplane.scrolling = true
  fill(nc, 0)
  nc.render
  nc
end

# Il contesto e il figlio dello stdplane che scrollup_child fa risalire.
Scroller = Struct.new(:nc, :child) do
  def close
    child.close
    nc.close
  end
end

# Il figlio di scrollup_child sporge di CHILD_OUT righe sotto lo stdplane.
CHILD_ROWS = 4
CHILD_OUT = 2

def child_y(nc) = nc.stdplane.dims[0] - CHILD_ROWS + CHILD_OUT

# Operazioni misurate. blocking: le funzioni C da ridichiarare con
# blocking: true (la firma resta quella di lib/notcurses/ffi/functions.rb);
# setup: apre la risorsa (ha close); prep: prepara la ripetizione i fuori
# dalla misura e restituisce l'argomento di run; run: l'operazione misurata,
# restituisce nil o le durate in secondi delle sue parti.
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
  # Percorso A2: sullo stdplane ncplane_scrollup fa notcurses_render dentro
  # il C (notcurses.c:1807-1808). prep riempie senza render, così il render
  # dello scroll riscrive tutte le righe.
  "scrollup" => {
    blocking: %i[ncplane_scrollup],
    setup: ->(tty) { open_scrolling(tty) },
    prep: ->(nc, i) { fill(nc, i + 1) },
    run: lambda do |nc, _arg|
      nc.stdplane.scrollup
      nil
    end
  },
  # Percorso A2: ncplane_scrollup_child chiama ncplane_scrollup nel C
  # (notcurses.c:1832), quindi anche il render. Il figlio sporge sotto lo
  # stdplane e sale con lo scroll: prep lo riporta giù, riempie lo stdplane e
  # riscrive il figlio con un carattere nuovo. Con il figlio che non cambia il
  # frame scende a circa 12 KB e a volte entra tutto nel buffer del pty
  # senza aspettare il lettore.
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
    # 60 righe di 199 caratteri e "\n": 12000 byte
    prep: ->(_d, i) { direct_text(i, 12_000) },
    run: ->(d, text) { direct_write(d, text) }
  },
  # Direct lascia il terminale cooked (OPOST): una write di 12 KB entra nel
  # buffer del pty senza aspettare il lettore, 64 KB no. Con REPS=30 aggiunge
  # circa un minuto alla run (0,7 s a ripetizione a 100 KB/s).
  "direct_putstr_64k" => {
    blocking: %i[ncdirect_putstr ncdirect_flush],
    setup: ->(tty) { Notcurses::Direct.new(output: tty, termtype: "xterm-256color", release_gvl: RELEASE_GVL) },
    prep: ->(_d, i) { direct_text(i, 65_536) },
    run: ->(d, text) { direct_write(d, text) }
  },
  # Percorso A3: su uno stdplane che scorre, l'a capo fa notcurses_render
  # dentro ncplane_put (notcurses.c:1978-1981). Plane#putstr scrive con
  # FFI.ncplane_putstr_yx, reimplementata in Ruby (inline_reimpl.rb), che
  # chiama la funzione C ncplane_putegc_yx per ogni EGC: il frame lo scrive
  # la ncplane_putegc_yx dell'"\n", ed è lei da ridichiarare. Prima
  # sync_scrolling_stdplane! fa ncpile_render, che non scrive sul terminale.
  # prep riempie senza render (200 colonne da x = 0 non vanno a capo), così
  # il render dello scroll riscrive tutte le righe.
  "scroll_putstr" => {
    blocking: %i[ncplane_putegc_yx],
    setup: ->(tty) { open_scrolling(tty) },
    prep: ->(nc, i) { fill(nc, i + 1) },
    run: lambda do |nc, _arg|
      nc.stdplane.putstr("#{"z" * 10}\n", y: nc.stdplane.dims[0] - 1, x: 0)
      nil
    end
  },
  # Percorso B: una escape piccola subito dopo un frame grande. prep finisce
  # quando il kernel ha preso tutti i byte del frame, ma il buffer del pty ha
  # ancora spazio per qualche escape: la misura dà 0,1 ms, cioè dice che una
  # escape dopo un frame non aspetta, non che una escape non aspetta mai. Con
  # il buffer pieno anche le escape brevi aspettano il lettore (blocking_write,
  # fbuf.h:302-329): lo prova il fatto 15 di facts.rb.
  "cursor_after_render" => {
    blocking: %i[notcurses_cursor_enable],
    setup: ->(tty) { open_context(tty) },
    prep: lambda do |nc, i|
      nc.cursor_disable # cursor_enable alla stessa posizione non scrive niente (render.c:1747)
      fill(nc, i)
      nc.render
    end,
    run: lambda do |nc, _arg|
      nc.cursor_enable(y: 0, x: 0)
      nil
    end
  },
  # Percorso C: come cursor_after_render, con l'escape del mouse.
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
abort "modo sconosciuto: #{mode}" unless %w[today blocking gate].include?(mode)

RELEASE_GVL = mode == "gate"
TIOCSCTTY = 0x540E # Linux
REPS = Integer(ENV.fetch("REPS")) + Integer(ENV.fetch("WARMUP"))
WAIT_S = Float(ENV.fetch("TIMEOUT_S"))

if mode == "blocking"
  op[:blocking].each do |name|
    old = Notcurses::FFI.attached_functions.fetch(name)
    Notcurses::FFI.attach_function(name, old.param_types, old.return_type, blocking: true)
    raise "#{name}: ridichiarazione non attiva" if Notcurses::FFI.attached_functions.fetch(name).equal?(old)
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
# rubocop:disable ThreadSafety/NewThread -- il thread misurato, accanto alle operazioni
Thread.new do
  loop do
    sleep 0.001
    t = now
    gap = t - last_tick
    max_gap = gap if gap > max_gap
    last_tick = t # dopo max_gap: chi vede il tick nuovo vede anche la sua pausa
  end
end
# rubocop:enable ThreadSafety/NewThread

# Aspetta un tick del ticker dopo l'istante t: così la pausa che finisce dopo
# t è già in max_gap.
wait_tick = lambda do |t|
  deadline = now + WAIT_S
  sleep 0.0002 until last_tick > t || now > deadline
  raise "il ticker non gira" unless last_tick > t
end

wait_go = lambda do
  raise "run.rb non risponde" unless control.wait_readable(WAIT_S)
  raise "run.rb ha chiuso il canale" unless control.gets == "go\n"
end

res = op[:setup].call(tty_path)
begin
  results.puts "ready"
  REPS.times do |i|
    wait_go.call
    arg = op[:prep].call(res, i)
    # la pausa del ticker durante prep (Ruby con il GVL) non va nella misura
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
