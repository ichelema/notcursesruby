# Generated from notcurses 3.0.17
# Source: notcurses/src/lib/notcurses.c
# frozen_string_literal: true

# Applicazione di benchmark/gvl/scroll.rb (studio ICH-611), in un processo
# figlio: la avvia scroll.rb, non si esegue a mano.
#
#   ruby -Ilib benchmark/gvl/scroll_app.rb FORMA MODO TTY
#
# Su uno stdplane che scorre ogni a capo fa notcurses_render dentro
# ncplane_put (notcurses.c:1978-1981), anche fuori dall'ultima riga. Lo
# studio misura dove rilasciare il GVL per quel render.
#
# FORMA: frame (riempie lo stdplane senza render, poi una riga con "\n":
# il render riscrive tutto lo schermo, circa 12 KB), short (un testo di
# LINES righe corte in una chiamata) o short_calls (LINES chiamate di una
# riga corta). MODO:
# - today: Plane#putstr con release_gvl: false, come prima di ICH-611;
# - gate: Plane#putstr con release_gvl: true, il codice finale
#   (lib/notcurses/plane.rb): rilascia il GVL solo per l'EGC che va a capo, e
#   solo se nessun altro thread è in stato "run" (Plane.computing_elsewhere?);
# - egc: il prototipo, che rilascia il GVL per l'EGC che va a capo anche con
#   thread che calcolano (l'opzione scartata dall'utente: per confronto);
# - every: il prototipo, che rilascia il GVL per ogni EGC (il modo che la
#   issue esclude: per confronto).
#
# Il prototipo è il ciclo per EGC del codice finale (Plane#put_breaking_lines)
# senza la regola dei thread che calcolano: passa al C il resto della
# stringa e avanza dei byte che il C ha consumato, quindi non spezza mai la
# stringa. Un EGC va a capo se è "\n", se la colonna è cols, o se è cols - 1
# e l'EGC è largo 2 (ncplane_put, notcurses.c:1873-1905). Chiama la gemella
# ncplane_putegc_yx_nogvl solo da Guard.exclusive, con il veto dei callback
# di resize.
#
# BUSY: thread Ruby che calcolano senza fermarsi (default 0). LINES: righe
# delle forme short (default 50). fd 3: righe per scroll.rb ("ready",
# "rep JSON"); fd 4: righe "go" da scroll.rb, una prima di ogni ripetizione e
# una per chiudere. REPS e WARMUP: ripetizioni; TIMEOUT_S: scadenza di ogni
# attesa. Un thread «ticker» fa sleep 0.001 in un ciclo e tiene la pausa più
# lunga fra due tick.

require "json"
require "notcurses"
# IO#wait_readable è nel core da Ruby 3.2: su 4.0 require "io/wait" stampa un avviso (come context.rb)
require "io/wait" unless IO.method_defined?(:wait_readable)

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

F = Notcurses::FFI

# Chiamate alla gemella senza GVL nella ripetizione in corso, anche quelle del
# codice finale: la gemella si avvolge una volta, prima dell'init.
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

# Riempie tutto lo stdplane con il carattere della ripetizione i, senza
# render (200 colonne da x = 0 non vanno a capo).
def fill(plane, i)
  rows, cols = plane.dims
  line = ("a".ord + (i % 26)).chr * cols
  rows.times { |y| plane.putstr(line, y: y, x: 0) }
end

# Il prototipo: scrive text dal cursore con il ciclo per EGC.
def proto_write(nc, plane, text)
  Notcurses::Guard.run do
    ptr = plane.to_ptr
    _, cols = plane.dims
    _, x = plane.cursor
    # come sync_scrolling_stdplane!: il render prima di una scrittura che può andare a capo
    F.ncpile_render(ptr)
    sbytes = FFI::MemoryPointer.new(:size_t)
    bytes = text.b
    off = 0
    while off < bytes.bytesize
      rest = bytes.byteslice(off..)
      wraps = rest.start_with?("\n") || x >= cols ||
        (x == cols - 1 && F.ncstrwidth(rest.dup.force_encoding(Encoding::UTF_8)[0], nil, nil) == 2)
      rc = if wraps || MODE == "every"
        Notcurses::Guard.exclusive(true, veto: nc.resize_veto) do |free|
          free ? F.ncplane_putegc_yx_nogvl(ptr, -1, -1, rest, sbytes) : F.ncplane_putegc_yx(ptr, -1, -1, rest, sbytes)
        end
      else
        F.ncplane_putegc_yx(ptr, -1, -1, rest, sbytes)
      end
      raise "ncplane_putegc_yx: #{rc}" if rc.negative?

      used = sbytes.read(:size_t)
      break if used.zero?

      off += used
      if wraps
        _, cols = plane.dims
        _, x = plane.cursor
      else
        x += rc
      end
    end
  end
end

MODE = mode

def write(nc, text)
  plane = nc.stdplane
  %w[today gate].include?(MODE) ? plane.putstr(text) : proto_write(nc, plane, text)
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
# rubocop:disable ThreadSafety/NewThread -- il thread misurato e i thread che calcolano, accanto alle scritture
Thread.new do
  loop do
    sleep 0.001
    t = now
    gap = t - last_tick
    max_gap = gap if gap > max_gap
    last_tick = t # dopo max_gap: chi vede il tick nuovo vede anche la sua pausa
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
