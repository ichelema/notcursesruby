# Generated from notcurses 3.0.17
# Source: notcurses/src/lib/render.c
# frozen_string_literal: true

# Applicazione di benchmark/gvl/facts.rb (studio ICH-602), in un processo
# figlio: la avvia facts.rb, non si esegue a mano.
#
#   ruby -Ilib benchmark/gvl/facts_app.rb SCENARIO MODO TTY
#
# SCENARIO: una chiave di SCENARIOS. MODO: today (Context.new con
# release_gvl: false, il comportamento di prima di ICH-609), blocking (come
# today, e prima dell'init ridichiara ncpile_rasterize con blocking: true,
# solo in questo processo, con lo stesso controllo di app.rb) o gate
# (release_gvl: true, la porta esclusiva di lib/notcurses/guard.rb: il
# rasterize rilascia il GVL solo quando nessun altro thread è dentro il
# wrapper; gate.rb aggiunge i contatori). Il setup del tty è quello di
# app.rb. fd 3: righe per facts.rb
# ("ready", "mark", "frame", "pause SECONDI", "type SECONDI", "result JSON");
# fd 4: le risposte di facts.rb ("go", "go BYTE" dopo "mark", "go" dopo
# "pause" quando il lettore è fermo). TIMEOUT_S: scadenza di
# ogni attesa. HOGS: thread che calcolano (fatto 11). STRESS_S: durata della
# prova di sforzo (fatto 14, default 5).

require "json"
require "monitor"
require "notcurses"
# IO#wait_readable è nel core da Ruby 3.2: su 4.0 require "io/wait" stampa un avviso (come context.rb)
require "io/wait" unless IO.method_defined?(:wait_readable)

scenario, mode, tty_path = ARGV
abort "modo sconosciuto: #{mode}" unless %w[today blocking gate].include?(mode)
require_relative "gate" if mode == "gate"

MODE = mode
TIOCSCTTY = 0x540E # Linux
WAIT_S = Float(ENV.fetch("TIMEOUT_S"))

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

def ms(seconds) = seconds && (seconds * 1000).round(2)

def p95(values) = values.sort[((values.size * 0.95).ceil - 1).clamp(0, values.size - 1)]

# Riempie tutto lo stdplane con il carattere di i (come app.rb).
def fill(nc, i)
  plane = nc.stdplane
  rows, cols = plane.dims
  line = ("a".ord + (i % 26)).chr * cols
  rows.times { |y| plane.putstr(line, y: y, x: 0) }
end

def failure(error) = "#{error.class}: #{error.message}"

# L'eccezione che i thread degli scenari mandano al thread principale.
class Stop < StandardError; end

# Un thread che fa sleep 0.001 in un ciclo e tiene la pausa più lunga fra
# due tick (e, con keep, tutte le pause).
class Ticker
  attr_reader :max, :gaps

  def initialize(keep: false)
    @last = now
    @max = 0.0
    @gaps = keep ? [] : nil
    @thread = Thread.new { loop { tick } } # rubocop:disable ThreadSafety/NewThread -- il thread misurato
  end

  def reset!
    @max = 0.0
  end

  # Aspetta un tick dopo l'istante t: la pausa che finisce dopo t è già in max.
  def wait_after(t)
    deadline = now + WAIT_S
    sleep 0.0002 until @last > t || now > deadline
    raise "il ticker non gira" unless @last > t
  end

  private

  def tick
    sleep 0.001
    t = now
    gap = t - @last
    @max = gap if gap > @max
    @gaps&.push(gap)
    @last = t # dopo max: chi vede il tick nuovo vede anche la sua pausa
  end
end

# Il canale con facts.rb.
class Parent
  def initialize
    @out = IO.new(3, "w")
    @out.sync = true
    @in = IO.new(4, "r")
  end

  def say(text) = @out.puts(text)

  # Aspetta "go" e restituisce quello che lo segue.
  def wait_go
    raise "facts.rb non risponde" unless @in.wait_readable(WAIT_S)

    line = @in.gets
    raise "facts.rb ha chiuso il canale" unless line&.start_with?("go")

    line.delete_prefix("go").strip
  end

  # facts.rb svuota il pty e risponde con i byte letti dalla mark precedente.
  def mark
    say "mark"
    Integer(wait_go)
  end

  # facts.rb batte un tasto ogni 5 ms per seconds secondi, senza risposta.
  def type(seconds) = say("type #{seconds}")
end

# Fatto 1: il blocco di un FdPlane scrive sul suo piano mentre il thread
# principale fa render dello stdplane.
def fdplane(nc, _parent)
  plane = nc.stdplane.create_child(rows: 10, cols: 200, y: 50, x: 0)
  r, w = IO.pipe
  spans = []
  fd = Notcurses::FdPlane.new(plane, r) do |f, bytes|
    t = now
    f.plane.putstr(bytes.force_encoding(Encoding::UTF_8))
    spans << [t, now]
  end
  feeding = true
  # rubocop:disable ThreadSafety/NewThread -- feeder: una riga corta ogni ms
  feeder = Thread.new do
    n = 0
    while feeding
      w.write("riga #{n += 1}\n")
      sleep 0.001
    end
  end
  # rubocop:enable ThreadSafety/NewThread
  renders = []
  errors = []
  begin
    20.times do |i|
      fill(nc, i)
      t0 = now
      nc.render
      renders << [t0, now]
    end
  rescue => e
    errors << "render: #{failure(e)}"
  end
  feeding = false
  feeder.join(WAIT_S)
  w.close
  begin
    fd.close
  rescue => e
    errors << "FdPlane#close: #{failure(e)}"
  end
  plane.close
  # 2 ms da ogni lato escludono il Ruby di render prima e dopo la chiamata C
  inside = spans.count { |s, _| renders.any? { |r0, r1| s > r0 + 0.002 && s < r1 - 0.002 } }
  {putstr: spans.size, putstr_in_render: inside, renders: renders.size,
   render_ms: renders.map { |r0, r1| ms(r1 - r0) }, errors: errors}
end

# Fatto 2: task di EventLoop#async e Thread fuori dal ciclo durante i render.
def eventloop(nc, _parent)
  count = 0
  Notcurses::Context.prepend(Module.new do
    define_method(:render) do
      count += 1
      super()
    end
  end)
  ev = Notcurses::UI::EventLoop.new(nc)
  i = 0
  ev.every(0.001) { fill(nc, i += 1) }
  task_gaps = []
  ev.async do
    last = now
    loop do
      sleep 0.001
      t = now
      task_gaps << (t - last)
      last = t
    end
  end
  ev.after(3) { ev.stop }
  ticker = Ticker.new(keep: true)
  reason = ev.run
  thread_gaps = ticker.gaps.dup
  {reason: reason, renders: count, fills: i,
   task: {max: ms(task_gaps.max), p95: ms(p95(task_gaps)), ticks: task_gaps.size},
   thread: {max: ms(thread_gaps.max), p95: ms(p95(thread_gaps)), ticks: thread_gaps.size}}
end

# Un thread che, quando il principale sta per fare render, aspetta delay
# secondi e poi gli manda Stop. Restituisce [thread, coda, istante del raise].
def raiser(delay)
  q = Queue.new
  at = []
  # rubocop:disable ThreadSafety/NewThread -- il thread che interrompe il render
  thread = Thread.new do
    q.pop
    sleep delay
    at << now
    Thread.main.raise(Stop)
  end
  # rubocop:enable ThreadSafety/NewThread
  [thread, q, at]
end

# render con un Stop in arrivo: resta nel begin finché lo Stop non arriva.
# Restituisce [inizio, fine del render o nil, rescue].
def render_until_stop(nc, queue)
  t_end = nil
  queue.push(true)
  t0 = now
  begin
    nc.render
    t_end = now
    sleep WAIT_S
    raise "Stop non arrivato entro #{WAIT_S} s"
  rescue Stop
    [t0, t_end, now]
  end
end

# Un frame fuori dalla misura: il primo frame di 12 KB dopo l'init entra nel
# buffer del pty in meno di 1 ms, i successivi aspettano il lettore.
def warm_up(nc)
  fill(nc, 25)
  nc.render
end

# Fatto 3: Thread#raise 20 ms dopo l'inizio di un render.
def raise_render(nc, parent)
  warm_up(nc)
  Array.new(10) do |i|
    fill(nc, 2 * i)
    parent.mark
    thread, q, at = raiser(0.02)
    t0, t_end, t_rescue = render_until_stop(nc, q)
    thread.join(WAIT_S)
    rep = {raise_ms: ms(at.first - t0), rescue_ms: ms(t_rescue - t0), render_end_ms: ms(t_end && (t_end - t0)),
           bytes: parent.mark}
    fill(nc, (2 * i) + 1)
    begin
      nc.render
      rep[:normal_ok] = true
    rescue => e
      rep[:normal_ok] = failure(e)
    end
    rep.merge(normal_bytes: parent.mark)
  end
end

# Fatto 4: un render fermo per 1 s (facts.rb mette in pausa il terminale),
# con Thread#raise 100 ms dopo l'inizio.
def stuck_render(nc, parent)
  warm_up(nc)
  ticker = Ticker.new
  Array.new(3) do |i|
    fill(nc, i)
    parent.mark
    thread, q, at = raiser(0.1)
    t = now
    ticker.wait_after(t)
    ticker.reset!
    parent.say "frame"
    t0, t_end, t_rescue = render_until_stop(nc, q)
    ticker.wait_after(t_rescue)
    thread.join(WAIT_S)
    {render_ms: ms(t_end && (t_end - t0)), raise_ms: ms(at.first - t0), rescue_ms: ms(t_rescue - t0),
     rescue_delay_ms: ms(t_rescue - at.first), ticker_max_ms: ms(ticker.max)}
  end
end

def try
  yield
  "ok"
rescue => e
  failure(e)
end

# Fatto 6: un callback di resize chiamato dal C dentro Plane#resize.
def callbacks(nc, _parent)
  seen = {}
  cb = lambda do |plane|
    seen[:busy_in_callback] = Notcurses::Guard.busy
    seen[:dims] = plane.dims
    seen[:busy_nested_run] = Notcurses::Guard.run { Notcurses::Guard.busy }
  end
  outer = nc.stdplane.create_child(rows: 20, cols: 100)
  inner = outer.create_child(rows: 5, cols: 10, resize: cb)
  seen[:resize] = try { outer.resize(30, 120) }
  seen[:busy_after] = Notcurses::Guard.busy
  inner.close
  outer.close
  m = Mutex.new
  seen[:mutex_nested] = try { m.synchronize { m.synchronize {} } }
  mon = Monitor.new
  seen[:monitor_nested] = try { mon.synchronize { mon.synchronize {} } }
  seen
end

# Il lock attorno a Guard.run del fatto 7 (nil prima del prepend).
GUARD_LOCK = Struct.new(:lock).new

# Guard.run dentro GUARD_LOCK.lock.
module LockedGuardRun
  def run(&block) = GUARD_LOCK.lock.synchronize { super(&block) }
end

# Fatto 7: costo di Guard.run senza lock, con un Monitor e con un Mutex.
def guard_cost(nc, _parent)
  calls = 200_000
  plane = nc.stdplane.create_child(rows: 60, cols: 200)
  ops = {
    "move_cursor(0, 0)" => -> { plane.move_cursor(0, 0) },
    "cursor_y" => -> { plane.cursor_y },
    "Guard.run {}" => -> { Notcurses::Guard.run {} }
  }
  bench = lambda do |op|
    runs = Array.new(5) do
      t = now
      calls.times { op.call }
      (now - t) / calls * 1e6
    end
    runs.sort[2].round(3)
  rescue => e
    failure(e)
  end
  out = {calls: calls}
  out[:none] = ops.transform_values { |op| bench.call(op) }
  Notcurses::Guard.singleton_class.prepend(LockedGuardRun)
  GUARD_LOCK.lock = Monitor.new
  out[:monitor] = ops.transform_values { |op| bench.call(op) }
  GUARD_LOCK.lock = Mutex.new
  out[:mutex] = ops.transform_values { |op| bench.call(op) }
  GUARD_LOCK.lock = Monitor.new # plane.close passa da Guard.run annidati
  plane.close
  out
end

# Fatto 8: Direct dopo 65536 byte, poi 10 byte. Il setup (stdout sullo
# stesso file aperto di stdin, output di default o un file nuovo) è in fondo.
def direct_write_twice(d, parent)
  text = ((("a" * 199) + "\n") * 328).byteslice(0, 65_536)
  parent.mark
  t0 = now
  out = {putstr: try { d.putstr(text) }}
  out[:putstr_ms] = ms(now - t0)
  t1 = now
  out[:flush] = try { d.flush }
  out[:flush_ms] = ms(now - t1)
  out[:bytes] = parent.mark
  out[:small_putstr] = try { d.putstr("0123456789") }
  out[:small_flush] = try { d.flush }
  out.merge(small_bytes: parent.mark)
end

def direct_shared(d, parent) = direct_write_twice(d, parent)

def direct_file(d, parent) = direct_write_twice(d, parent)

# Fatto 9: Context#close subito dopo un frame grande. I byte arrivati dopo li
# conta facts.rb dalla riga "result".
def close_after_frame(nc, parent)
  fill(nc, 1)
  parent.mark
  t0 = now
  nc.render
  t1 = now
  nc.close
  {render_ms: ms(t1 - t0), close_ms: ms(now - t1)}
end

# Fatto 10: costo di blocking: true per Plane#putegc (ncplane_putegc_yx),
# senza e con 4 thread che fanno sleep 0.001 in un ciclo.
def putegc_cost(nc, _parent)
  calls = 200_000
  plane = nc.stdplane.create_child(rows: 60, cols: 200)
  bench = lambda do
    runs = Array.new(5) do
      t = now
      calls.times { plane.putegc("x", y: 0, x: 0) }
      (now - t) / calls * 1e6
    end
    runs.sort[2].round(3)
  end
  with_sleepers = lambda do
    stop = false
    # rubocop:disable ThreadSafety/NewThread -- thread che vogliono il GVL ogni ms
    sleepers = Array.new(4) { Thread.new { sleep 0.001 until stop } }
    # rubocop:enable ThreadSafety/NewThread
    value = bench.call
    stop = true
    sleepers.each { |s| s.join(WAIT_S) }
    value
  end
  out = {calls: calls, today: bench.call, today_threads: with_sleepers.call}
  old = Notcurses::FFI.attached_functions.fetch(:ncplane_putegc_yx)
  Notcurses::FFI.attach_function(:ncplane_putegc_yx, old.param_types, old.return_type, blocking: true)
  raise "ncplane_putegc_yx: ridichiarazione non attiva" if Notcurses::FFI.attached_functions.fetch(:ncplane_putegc_yx).equal?(old)

  out[:blocking] = bench.call
  out[:blocking_threads] = with_sleepers.call
  plane.close
  out
end

# Massimo, 95° percentile e numero delle pause di un Ticker (keep: true).
def gap_stats(gaps)
  return {max: nil, p95: nil, ticks: 0} if gaps.empty?

  {max: ms(gaps.max), p95: ms(p95(gaps)), ticks: gaps.size}
end

# Esegue il blocco con count thread che calcolano senza sosta: ognuno tiene
# il GVL per tutto il suo turno (100 ms).
def with_hogs(count)
  stop = false
  # rubocop:disable ThreadSafety/NewThread -- i thread di calcolo della misura
  hogs = Array.new(count) do
    Thread.new do
      x = 0
      x += 1 until stop
    end
  end
  # rubocop:enable ThreadSafety/NewThread
  sleep 0.2 if count.positive? # i thread sono partiti
  yield
ensure
  stop = true
  hogs&.each { |h| h.join(WAIT_S) }
end

# Fatto 11: fill e Context#render, 20 volte, con HOGS thread che calcolano e
# un ticker che dorme 1 ms (un thread di I/O).
def hog_render(nc, _parent)
  warm_up(nc)
  ticker = Ticker.new(keep: true)
  reps = gaps = nil
  with_hogs(Integer(ENV.fetch("HOGS", "0"))) do
    ticker.gaps.clear
    reps = Array.new(20) do |i|
      t0 = now
      fill(nc, i)
      t1 = now
      nc.render
      {fill_ms: ms(t1 - t0), render_ms: ms(now - t1)}
    end
    gaps = ticker.gaps.dup
  end
  {reps: reps, ticker: gap_stats(gaps)}
end

# Fatto 11: lo scenario del fatto 2 con HOGS thread che calcolano.
def hog_eventloop(nc, parent)
  with_hogs(Integer(ENV.fetch("HOGS", "0"))) do
    t0 = now
    eventloop(nc, parent).merge(seconds: (now - t0).round(3))
  end
end

# I contatori della porta (gate.rb), nil negli altri modi.
def gate_report = defined?(GvlGate) ? GvlGate.report : nil

# Istanti delle chiamate C di notcurses fatte dal wrapper (fatto 14), presi
# con un prepend sulla classe singleton di Notcurses::FFI: l'inizio di ogni
# chiamata che usa il contesto, un piano o una cella, e l'intervallo di ogni
# rasterize o refresh che gira senza GVL (le gemelle _nogvl di
# lib/notcurses/ffi/functions.rb; nel modo blocking ncpile_rasterize). Una
# sovrapposizione è una chiamata di un altro thread che inizia dentro uno di
# quegli intervalli, almeno 2 ms dopo il suo
# inizio e 2 ms prima della sua fine (il margine del fatto 1: esclude il
# Ruby prima e dopo il C). Le letture dell'input, che notcurses permette
# insieme al render, sono contate a parte.
class Probe
  MARGIN_S = 0.002
  WATCHED = /\A(?:ncplane|ncpile|nccell|notcurses)_/
  PURE = /\Anotcurses_(?:version|core_init|init|lex_|str_|ucs32_to_utf8|accountname|hostname|osversion)/
  INPUT = /\Anotcurses_(?:get|inputready_fd)/
  RASTER = %i[ncpile_rasterize notcurses_refresh].freeze
  NOGVL = {"today" => [], "blocking" => %i[ncpile_rasterize],
           "gate" => %i[ncpile_rasterize_nogvl notcurses_refresh_nogvl]}.freeze

  def initialize
    starts = @starts = []
    spans = @spans = []
    nogvl = NOGVL.fetch(MODE)
    names = Notcurses::FFI.attached_functions.keys.select { |n| n.match?(WATCHED) && !n.match?(PURE) }
    Notcurses::FFI.singleton_class.prepend(Module.new do
      names.each do |name|
        if nogvl.include?(name)
          define_method(name) do |*args|
            t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
            starts << [Thread.current, name, t0]
            begin
              super(*args)
            ensure
              spans << [Thread.current, t0, Process.clock_gettime(Process::CLOCK_MONOTONIC)]
            end
          end
        else
          define_method(name) do |*args|
            starts << [Thread.current, name, Process.clock_gettime(Process::CLOCK_MONOTONIC)]
            super(*args)
          end
        end
      end
    end)
  end

  # @return [Hash] chiamate C viste, rasterize e refresh senza GVL e con il
  #   GVL, sovrapposizioni (con le tre funzioni più frequenti), letture
  #   dell'input dentro un intervallo senza GVL
  def summary
    starts = @starts.dup.sort_by { |_, _, at| at }
    spans = @spans.dup
    hits = Hash.new(0)
    spans.each do |thread, t0, t1|
      to = t1 - MARGIN_S
      index = starts.bsearch_index { |_, _, at| at > t0 + MARGIN_S } || starts.size
      while (call = starts[index]) && call[2] < to
        hits[call[1]] += 1 unless call[0].equal?(thread)
        index += 1
      end
    end
    input, other = hits.partition { |name, _| name.match?(INPUT) }
    held = starts.count { |_, name, _| RASTER.include?(name) } - ((MODE == "blocking") ? spans.size : 0)
    {c_calls: starts.size, nogvl: spans.size, held: held, overlaps: other.sum(&:last),
     overlap_names: other.sort_by { |_, n| -n }.first(3).to_h, input_overlaps: input.sum(&:last),
     getvec: starts.count { |_, name, _| name == :notcurses_getvec }}
  end
end

# Fatto 14a: lo scenario del fatto 1 con le chiamate C misurate da Probe e
# un ticker che non usa il wrapper.
def fdplane_probe(nc, parent)
  probe = Probe.new
  ticker = Ticker.new(keep: true)
  fdplane(nc, parent).merge(ticker: gap_stats(ticker.gaps.dup), probe: probe.summary, gate: gate_report)
end

# Fatto 14: lo scenario del fatto 2 con un tasto ogni 5 ms, battuto da
# facts.rb, per vedere che cosa fa il thread di input durante i render.
def eventloop_keys(nc, parent)
  probe = Probe.new
  parent.type(3)
  eventloop(nc, parent).merge(probe: probe.summary, gate: gate_report)
end

# Fatto 14c: prova di sforzo sul wrapper. Il thread principale riempie lo
# schermo e fa render senza sosta, con 1 ms di sleep dopo ogni render (fuori
# dal wrapper, come un ciclo che aspetta l'input: senza, il principale è
# sempre dentro un'operazione e il render del blocco non parte mai senza
# GVL). Il blocco di un FdPlane scrive sul suo piano le righe che un
# thread gli manda ogni ms e, fuori dal modo blocking, ogni mezzo secondo fa
# un render (nel modo blocking due rasterize insieme senza GVL userebbero lo
# stesso buffer del C). Un secondo thread chiama Plane#cursor_y ogni 0,5 ms.
# Un gestore di SIGUSR1 chiama Plane#cursor_y, con un segnale ogni 5 ms. Un
# thread manda Stop al thread principale ogni 10 ms: il principale lo riceve
# attorno al render e riprende.
def gate_stress(nc, _parent)
  seconds = Float(ENV.fetch("STRESS_S", "5"))
  probe = Probe.new
  errors = []
  plane = nc.stdplane.create_child(rows: 10, cols: 200, y: 50, x: 0)
  side = nc.stdplane.create_child(rows: 5, cols: 50, y: 0, x: 0)
  r, w = IO.pipe
  block_renders = 0
  last_block_render = now
  fd = Notcurses::FdPlane.new(plane, r) do |f, bytes|
    f.plane.putstr(bytes.force_encoding(Encoding::UTF_8))
    next if MODE == "blocking" || now - last_block_render < 0.5

    nc.render
    block_renders += 1
    last_block_render = now
  end
  stop = false
  slowest = 0.0
  calls = traps = stops = done = 0
  Signal.trap("USR1") do
    next if stop

    # lo Stop per il thread principale non deve uscire dal gestore come un suo errore
    Thread.handle_interrupt(Stop => :never) do
      side.cursor_y
      traps += 1
    rescue => e
      errors << "trap: #{failure(e)}"
    end
  end
  # rubocop:disable ThreadSafety/NewThread -- i thread della prova
  helpers = {
    "feeder" => Thread.new do
      n = 0
      until stop
        w.write("riga #{n += 1}\n")
        sleep 0.001
      end
    end,
    "secondo thread" => Thread.new do
      until stop
        t = now
        side.cursor_y
        took = now - t
        slowest = took if took > slowest
        calls += 1
        sleep 0.0005
      end
    rescue => e
      errors << "secondo thread: #{failure(e)}"
    end,
    "segnali" => Thread.new do
      until stop
        Process.kill(:USR1, Process.pid)
        sleep 0.005
      end
    end,
    "raise" => Thread.new do
      until stop
        sleep 0.01
        Thread.main.raise(Stop)
      end
    end
  }
  # rubocop:enable ThreadSafety/NewThread
  ticker = Ticker.new(keep: true)
  stuck = nil
  i = 0
  filled = false
  deadline = now + seconds
  Thread.handle_interrupt(Stop => :never) do
    until now > deadline
      begin
        fill(nc, i += 1) unless filled
        filled = true
        t = now
        Thread.handle_interrupt(Stop => :immediate) { nc.render }
        done += 1
        filled = false
      rescue Stop
        stops += 1
        # uno Stop già in coda arriva prima del render: lo schermo riempito è ancora da scrivere
        filled = now - t < 0.005
      rescue => e
        errors << "render: #{failure(e)}"
        filled = false
      end
      sleep 0.001 unless filled # fuori dal wrapper, come un ciclo che aspetta l'input: gli altri thread entrano
    end
    stop = true
    stuck = helpers.reject { |_, thread| thread.join(5) }.keys
    # gli Stop mandati e non ancora arrivati
    while Thread.pending_interrupt?
      begin
        Thread.handle_interrupt(Stop => :immediate) { Thread.pass }
      rescue Stop
        stops += 1
      end
    end
  end
  w.close
  begin
    fd.close
  rescue => e
    errors << "FdPlane#close: #{failure(e)}"
  end
  plane.close
  side.close
  {seconds: seconds, renders: done, stops: stops, traps: traps, calls: calls, slowest_call_ms: ms(slowest),
   block_renders: block_renders, stuck: stuck, errors: errors.tally.first(5).map { |text, n| "#{n} × #{text}" },
   ticker: gap_stats(ticker.gaps.dup), probe: probe.summary, gate: gate_report}
end

# Guard.run di prima di ICH-609, senza l'attesa all'ingresso: la base del
# fatto 14d.
module UngatedGuardRun
  def run
    @ops << true
    counted = true
    begin
      yield
    rescue Exception => e # rubocop:disable Lint/RescueException
      failed = e
      raise
    ensure
      if counted
        counted = false # rubocop:disable Lint/UselessAssignment -- letto da un ensure rieseguito
        @ops.pop
        settle(failed) if @ops.empty? && !@pending.empty?
      end
    end
  end
end

# Fatto 14d: il costo dell'ingresso di Guard.run con la porta (lib/) e senza
# (UngatedGuardRun, con un prepend dopo la prima misura), con le operazioni
# del fatto 7.
def gate_cost(nc, _parent)
  calls = 200_000
  plane = nc.stdplane.create_child(rows: 60, cols: 200)
  ops = {
    "move_cursor(0, 0)" => -> { plane.move_cursor(0, 0) },
    "cursor_y" => -> { plane.cursor_y },
    "Guard.run {}" => -> { Notcurses::Guard.run {} }
  }
  bench = lambda do
    ops.transform_values do |op|
      runs = Array.new(5) do
        t = now
        calls.times { op.call }
        (now - t) / calls * 1e6
      end
      runs.sort[2].round(3)
    end
  end
  bench.call # riscaldamento, scartato
  out = {calls: calls, gate: bench.call}
  Notcurses::Guard.singleton_class.prepend(UngatedGuardRun)
  out[:none] = bench.call
  plane.close
  out
end

def try_value
  yield
rescue => e
  failure(e)
end

# Cambia le dimensioni del pty e subito dopo fa Context#refresh:
# notcurses_refresh ridimensiona lo stdplane e chiama i callback di resize
# dei suoi figli (notcurses.c:1006) da dentro la chiamata C.
def resized_refresh(nc, ticker, seen, rows, cols)
  seen.clear
  GvlGate.reset!
  ticker.wait_after(now)
  ticker.reset!
  $stdin.winsize = [rows, cols]
  t0 = now
  dims = try_value { nc.refresh }
  t1 = now
  ticker.wait_after(t1)
  {dims: dims, ms: ms(t1 - t0), ticker_max_ms: ms(ticker.max), callback: seen.dup, calls: GvlGate.report}
end

# Un altro thread fa il render senza GVL. Dopo 20 ms il thread principale
# chiama Plane#cursor_y e aspetta alla porta; 10 ms dopo un gestore di
# SIGUSR1, che gira nel thread principale dentro quell'attesa, chiama anche
# lui Plane#cursor_y (in un trap l'attesa non può usare Mutex#lock).
def render_elsewhere(nc)
  side = nc.stdplane.create_child(rows: 2, cols: 2)
  fill(nc, 5)
  nc.render # riempie il buffer del pty: il render successivo aspetta il lettore
  fill(nc, 6)
  GvlGate.reset!
  in_trap = {}
  old = Signal.trap("USR1") do
    t = now
    in_trap[:result] = try { side.cursor_y }
    in_trap[:ms] = ms(now - t)
  end
  # rubocop:disable ThreadSafety/NewThread -- il thread del render e quello del segnale
  renderer = Thread.new do
    t = now
    [try { nc.render }, ms(now - t)]
  end
  signal = Thread.new do
    sleep 0.03
    Process.kill(:USR1, Process.pid)
  end
  # rubocop:enable ThreadSafety/NewThread
  sleep 0.02
  t = now
  result = try { side.cursor_y }
  took = ms(now - t)
  render, render_ms = renderer.join(WAIT_S)&.value || ["non finito", nil]
  signal.join(WAIT_S)
  sleep 0.01 # un segnale arrivato tardi trova ancora il gestore
  Signal.trap("USR1", old)
  side.close
  {render: render, render_ms: render_ms, main: result, main_ms: took, trap: in_trap, calls: GvlGate.report}
end

# Fatto 14e: i casi limite della porta sul wrapper. Un callback Ruby
# dell'utente chiamato dal C dentro un refresh (veto di Guard.exclusive: il
# refresh tiene il GVL, review della PR #50); lo stesso da un task di EventLoop (sotto
# lo scheduler: su Ruby 3.1 Util.blocking usa un Fiber nuovo); un render in
# un altro thread mentre il principale e un suo gestore trap chiamano il
# wrapper; Context#close da un altro thread 20 ms dopo l'inizio di un render.
def gate_edges(nc, _parent)
  raise "gate_edges gira solo nel modo gate" unless MODE == "gate"

  require "io/console"
  seen = {}
  cb = lambda do |plane|
    seen[:main_thread] = Thread.current.equal?(Thread.main)
    seen[:blocking_fiber] = Fiber.current.blocking?
    seen[:busy] = Notcurses::Guard.busy
    seen[:owner_is_me] = Notcurses::Guard.gate_owner.equal?(Thread.current)
    seen[:dims] = plane.dims # un'operazione del wrapper dal callback: passa la porta
    # come nel wrapper, dentro una Guard.run: l'operazione annidata conta
    seen[:nested_free] = Notcurses::Guard.run { Notcurses::Guard.exclusive(true) { |free| free } }
  end
  nc.stdplane.create_child(rows: 5, cols: 10, resize: cb)
  warm_up(nc)
  ticker = Ticker.new
  out = {refresh: resized_refresh(nc, ticker, seen, 70, 220)}

  ev = Notcurses::UI::EventLoop.new(nc)
  task = {}
  ev.async do
    task[:scheduler] = !Fiber.current_scheduler.nil?
    task.merge!(resized_refresh(nc, ticker, seen, 80, 240))
  rescue => e
    task[:error] = failure(e)
  ensure
    ev.stop
  end
  ev.after(WAIT_S / 2) { ev.stop }
  task[:reason] = ev.run
  out[:task] = task
  out[:other] = render_elsewhere(nc)

  fill(nc, 3)
  nc.render # riempie il buffer del pty: il render successivo aspetta il lettore
  fill(nc, 4)
  GvlGate.reset!
  q = Queue.new
  # rubocop:disable ThreadSafety/NewThread -- il thread che chiude il contesto durante il render
  closer = Thread.new do
    q.pop
    sleep 0.02
    t = now
    [try { nc.close }, t, now]
  end
  # rubocop:enable ThreadSafety/NewThread
  q.push(true)
  t0 = now
  render = try { nc.render }
  t1 = now
  closed = nc.closed?
  close, c0, c1 = closer.join(WAIT_S)&.value || ["non finito", t1, t1]
  out[:close] = {render: render, render_ms: ms(t1 - t0), close: close, close_at_ms: ms(c0 - t0),
                 close_ms: ms(c1 - c0), closed_after_render: closed, busy_after: Notcurses::Guard.busy,
                 next_render: try { nc.render }, calls: GvlGate.report}
  out
end

# Le coppie di escape brevi del fatto 15: la prima chiamata scrive l'escape
# che la seconda toglie, così ogni chiamata scrive (cursor_enable alla
# stessa posizione e mice_disable con il mouse spento non scriverebbero).
ESCAPE_PAIRS = {
  "cursor_enable/cursor_disable" => [->(nc) { nc.cursor_enable(y: 0, x: 0) }, ->(nc) { nc.cursor_disable }],
  "mice_enable/mice_disable" => [->(nc) { nc.mice_enable }, ->(nc) { nc.mice_disable }]
}.freeze
ESCAPE_CALLS = 5000
SLOW_S = 0.1

# Fatto 15: escape brevi con il lettore del terminale in pausa per 1,5 s.
# Le chiamate si alternano fino a ESCAPE_CALLS o alla prima che dura più di
# SLOW_S; bytes sono i byte di tutte le chiamate, la lenta compresa.
def short_escapes(nc, parent)
  ticker = Ticker.new
  ESCAPE_PAIRS.to_h do |name, ops|
    parent.mark
    ticker.wait_after(now)
    ticker.reset!
    parent.say "pause 1.5"
    parent.wait_go # il lettore è in pausa
    t_start = now
    calls = 0
    slow = nil
    while calls < ESCAPE_CALLS
      t = now
      ops[calls % 2].call(nc)
      calls += 1
      took = now - t
      next unless took > SLOW_S

      slow = [calls, took]
      break
    end
    loop_s = now - t_start
    ticker.wait_after(now)
    [name, {calls: calls, slow_index: slow&.first, slow_ms: ms(slow&.last), loop_ms: ms(loop_s),
            ticker_max_ms: ms(ticker.max), bytes: parent.mark}]
  end
end

SCENARIOS = %w[fdplane eventloop raise_render stuck_render callbacks guard_cost direct_shared direct_file
  close_after_frame putegc_cost hog_render hog_eventloop fdplane_probe eventloop_keys gate_stress gate_cost
  gate_edges short_escapes].freeze
abort "scenario sconosciuto: #{scenario}" unless SCENARIOS.include?(scenario)

if mode == "blocking"
  old = Notcurses::FFI.attached_functions.fetch(:ncpile_rasterize)
  Notcurses::FFI.attach_function(:ncpile_rasterize, old.param_types, old.return_type, blocking: true)
  raise "ncpile_rasterize: ridichiarazione non attiva" if Notcurses::FFI.attached_functions.fetch(:ncpile_rasterize).equal?(old)
end

Process.setsid
tty = File.open(tty_path, File::RDWR)
tty.ioctl(TIOCSCTTY, 0)
$stdin.reopen(tty)
parent = Parent.new

res = case scenario
when "direct_shared", "direct_file"
  # fd 0 e 1 dup dello stesso open del tty, come in un terminale vero
  $stdout.reopen(tty)
  # output: nil = dal lotto 23 (ICH-610) un open nuovo del tty dello stdout, come un percorso: il difetto del
  # fatto 8 (stdout della libc che condivide l'O_NONBLOCK di stdin) si misura solo con la lib di prima
  Notcurses::Direct.new(termtype: "xterm-256color", output: (scenario == "direct_file") ? tty_path : nil)
else
  Notcurses::Context.new(output: tty_path, termtype: "xterm-256color", suppress_banners: true,
    release_gvl: mode == "gate")
end
begin
  parent.say "ready"
  parent.wait_go
  result = send(scenario, res, parent)
  parent.say "result #{JSON.generate(result)}"
  parent.wait_go
ensure
  res.close
end
