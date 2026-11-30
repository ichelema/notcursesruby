# Generated from notcurses 3.0.17
# Source: notcurses/src/lib/render.c
# frozen_string_literal: true

# Studio ICH-602: i fatti che servono al design del rilascio del GVL, uno per
# riga, con i numeri misurati («Fatto N — titolo: today …; blocking …»).
#
# Uso, dalla radice del repository:
#
#   ruby -Ilib benchmark/gvl/facts.rb [N...]
#
# N: i numeri dei fatti (default: tutti). TIMEOUT_S: scadenza di ogni attesa
# dei fatti brevi (default 60; i fatti 7, 10 e 14 ne hanno almeno 300).
# JSON: percorso dove scrivere anche i dati grezzi. STRESS_S: durata della
# prova di sforzo del fatto 14 (default 5). Ogni scenario gira in un
# processo figlio (facts_app.rb) su un pty servito da questo processo
# (Terminal di term.rb), che dopo "ready" legge a 100 KB/s, salvo dove il
# fatto dice «senza limite». I fatti 5, 12 e 13 girano in questo processo,
# senza terminale. Un figlio che non risponde entro la scadenza riceve
# SIGKILL e la riga dice «bloccato»; gli altri fatti continuano.
#
# I modi del figlio: today (release_gvl: false, il comportamento di prima di
# ICH-609), blocking (come today, con ncpile_rasterize ridichiarata con
# blocking: true, senza protezioni) e gate (release_gvl: true, la porta
# esclusiva di lib/notcurses/guard.rb con i contatori di gate.rb: fatti 3, 4,
# 11 e 14).

require_relative "term"
require "monitor"
require "notcurses"

APP = File.join(__dir__, "facts_app.rb")
RATE = 100_000
TIMEOUT_S = Float(ENV.fetch("TIMEOUT_S", "60"))
LONG_S = [TIMEOUT_S, 300.0].max
MODES = %w[today blocking].freeze
GATE_MODES = %w[today blocking gate].freeze

# Esegue uno scenario di facts_app.rb. Righe del figlio: "mark" (svuota il
# pty e rispondi con i byte letti dalla mark precedente), "frame" (pausa del
# terminale per 1 s), "pause S" (pausa del terminale per S secondi, con "go"
# appena il lettore è fermo), "type S" (un tasto ogni 5 ms per S secondi, senza
# risposta), "result JSON" (poi svuota il pty e conta i byte arrivati dopo
# la riga). env: altre variabili d'ambiente del figlio. Restituisce result,
# bytes_after_result, error e child (come è finito il figlio, se non con 0).
def scenario(name, mode, rate: RATE, timeout: TIMEOUT_S, env: {})
  warn "fatti: #{name}, #{mode}#{env.map { |k, v| ", #{k}=#{v}" }.join}#{", senza limite" if rate.zero?}"
  out = {}
  term = Terminal.new
  typist = nil
  child = Child.new(APP, [name, mode, term.path], {"TIMEOUT_S" => timeout.to_s}.merge(env), timeout)
  begin
    child.expect("ready")
    raise "il pty non si svuota dopo l'init" unless term.drain(timeout)

    term.rate = rate
    base = term.bytes
    child.go
    loop do
      line = child.line
      if line.start_with?("mark")
        raise "il pty non si svuota (mark)" unless term.drain(timeout)

        bytes = term.bytes
        child.tell("go #{bytes - base}")
        base = bytes
      elsif line.start_with?("frame")
        term.pause!
        sleep 1.0
        term.resume!
      elsif line.start_with?("pause ")
        term.pause!
        child.go
        sleep Float(line.delete_prefix("pause "))
        term.resume!
      elsif line.start_with?("type ")
        typist = typing(term, Float(line.delete_prefix("type ")))
      elsif line.start_with?("result ")
        out["result"] = JSON.parse(line.delete_prefix("result "))
        at = term.bytes
        raise "il pty non si svuota (result)" unless term.drain(timeout)

        out["bytes_after_result"] = term.bytes - at
        term.rate = 0
        child.go
        break
      else
        raise "riga inattesa: #{line.inspect}"
      end
    end
  rescue => e
    out["error"] = e.message
  ensure
    typist&.kill
    status = child.finish
    term.close
  end
  out["child"] = status if status
  out
end

# Un thread che batte "x" sul terminale ogni 5 ms per seconds secondi.
def typing(term, seconds)
  # rubocop:disable ThreadSafety/NewThread -- i tasti arrivano mentre questo processo serve il pty
  Thread.new do
    deadline = now + seconds
    while now < deadline
      term.type("x")
      sleep 0.005
    end
  rescue IOError, SystemCallError
    nil # il pty è stato chiuso
  end
  # rubocop:enable ThreadSafety/NewThread
end

# Testo per un risultato fallito: bloccato, morto o con un errore.
def failed(run)
  return nil unless run["error"] || run["child"]

  blocked = run["child"]&.start_with?("bloccato") || run["error"]&.include?("non risponde")
  text = [run["error"], run["child"] && "figlio #{run["child"]}"].compact.join("; ")
  blocked ? "bloccato (#{text})" : "errore (#{text})"
end

def med(values)
  values = values.compact
  values.empty? ? "—" : fmt(median(values))
end

def by_mode(runs)
  runs.map { |mode, run| "#{mode} #{failed(run) || yield(run["result"], run)}" }.join("; ")
end

def fact1(raw)
  runs = MODES.to_h { |m| [m, scenario("fdplane", m)] }
  raw[1] = runs
  by_mode(runs) do |r|
    "#{r["putstr_in_render"]} putstr del blocco iniziate dentro un render, su #{r["putstr"]}; #{r["renders"]} render " \
      "(mediana #{med(r["render_ms"])} ms); eccezioni: #{r["errors"].empty? ? "nessuna" : r["errors"].join(" | ")}"
  end
end

def fact2(raw)
  runs = MODES.to_h { |m| [m, scenario("eventloop", m)] }
  raw[2] = runs
  by_mode(runs) do |r|
    "task max #{fmt(r["task"]["max"])} ms, p95 #{fmt(r["task"]["p95"])} ms (#{r["task"]["ticks"]} giri); " \
      "thread max #{fmt(r["thread"]["max"])} ms, p95 #{fmt(r["thread"]["p95"])} ms (#{r["thread"]["ticks"]} giri); " \
      "#{r["renders"]} render, uscita #{r["reason"]}"
  end
end

# Con blocking: true il raise esce dal render prima della fine della scrittura
# e il frame arriva lo stesso intero. Il meccanismo si vede con
#   strace -f -tt -s 0 -e trace=write,poll,tgkill ruby -Ilib benchmark/gvl/facts.rb 3
# Il SIGVTALRM con cui Ruby sveglia il thread interrompe la write del frame
# quando il kernel ne ha già presi 12288 byte su 12411. blocking_write
# (fbuf.h:271-297) fa poll, scrive i 123 byte che mancano nello spazio libero
# e torna. Il resto del frame è nel buffer del pty e arriva al terminale dopo.
def fact3(raw)
  runs = GATE_MODES.to_h { |m| [m, scenario("raise_render", m)] }
  raw[3] = runs
  by_mode(runs) do |reps|
    col = ->(k) { reps.map { |x| x[k] } }
    ended = reps.count { |x| x["render_end_ms"] }
    ok = reps.count { |x| x["normal_ok"] == true }
    errors = reps.map { |x| x["normal_ok"] }.reject { |v| v == true }.uniq
    "raise a #{med(col.call("raise_ms"))} ms, rescue a #{med(col.call("rescue_ms"))} ms, fine del render a " \
      "#{med(col.call("render_end_ms"))} ms (render tornato #{ended} su #{reps.size}); byte del frame interrotto " \
      "#{med(col.call("bytes"))} contro #{med(col.call("normal_bytes"))} del frame normale; render normale riuscito " \
      "#{ok} su #{reps.size}#{" (#{errors.join(" | ")})" unless errors.empty?} (mediane in ms dall'inizio del render)"
  end
end

def fact4(raw)
  runs = GATE_MODES.to_h { |m| [m, scenario("stuck_render", m)] }
  raw[4] = runs
  by_mode(runs) do |reps|
    col = ->(k) { reps.map { |x| x[k] } }
    "render #{med(col.call("render_ms"))} ms, raise a #{med(col.call("raise_ms"))} ms, rescue a " \
      "#{med(col.call("rescue_ms"))} ms (#{med(col.call("rescue_delay_ms"))} ms dopo il raise), pausa massima del " \
      "ticker #{med(col.call("ticker_max_ms"))} ms (mediane di #{reps.size})"
  end
end

def fact5(raw)
  seen = {}
  old = Signal.trap("USR1") do
    seen["Mutex"] = begin
      Mutex.new.synchronize {}
      "ok"
    rescue => e
      "#{e.class}: #{e.message}"
    end
    seen["Monitor"] = begin
      Monitor.new.synchronize {}
      "ok"
    rescue => e
      "#{e.class}: #{e.message}"
    end
  end
  Process.kill(:USR1, Process.pid)
  deadline = now + TIMEOUT_S
  sleep 0.01 until seen.size == 2 || now > deadline
  raw[5] = seen
  return "bloccato (il gestore non è finito entro #{fmt(TIMEOUT_S, 0)} s)" unless seen.size == 2

  "Mutex: #{seen["Mutex"]}; Monitor: #{seen["Monitor"]}"
ensure
  Signal.trap("USR1", old)
end

def fact6(raw)
  run = scenario("callbacks", "today", rate: 0)
  raw[6] = run
  failed(run) || begin
    r = run["result"]
    "today: Guard.busy nel callback #{r["busy_in_callback"]}, in un Guard.run dentro il callback " \
      "#{r["busy_nested_run"]}, dopo il resize #{r["busy_after"]}; dims nel callback #{r["dims"].inspect}; " \
      "resize #{r["resize"]}; Mutex#synchronize annidato: #{r["mutex_nested"]}; Monitor#synchronize annidato: " \
      "#{r["monitor_nested"]}"
  end
end

def fact7(raw)
  run = scenario("guard_cost", "today", rate: 0, timeout: LONG_S)
  raw[7] = run
  failed(run) || begin
    r = run["result"]
    cell = ->(v, base) { v.is_a?(Numeric) ? "#{fmt(v, 3)} µs (#{fmt(v - base, 3)})" : v }
    lines = r["none"].keys.map do |op|
      base = r["none"][op]
      "#{op}: senza lock #{cell.call(base, base)}, Monitor #{cell.call(r["monitor"][op], base)}, " \
        "Mutex #{cell.call(r["mutex"][op], base)}"
    end
    "today, #{r["calls"]} chiamate, mediana di 5 corse, µs per chiamata (differenza): #{lines.join("; ")}"
  end
end

def fact8(raw)
  runs = {"stdout condiviso con stdin" => scenario("direct_shared", "today"),
          "output: percorso del tty" => scenario("direct_file", "today")}
  raw[8] = runs
  by_mode(runs) do |r|
    "putstr di 65536 byte #{r["putstr"]} in #{fmt(r["putstr_ms"])} ms, flush #{r["flush"]} in " \
      "#{fmt(r["flush_ms"])} ms, #{r["bytes"]} byte al terminale; poi putstr di 10 byte #{r["small_putstr"]}, " \
      "flush #{r["small_flush"]}, #{r["small_bytes"]} byte"
  end
end

def fact9(raw)
  runs = Array.new(5) { scenario("close_after_frame", "today") }
  raw[9] = runs
  bad = runs.filter_map { |run| failed(run) }
  good = runs.reject { |run| failed(run) }
  text = if good.empty?
    "nessuna ripetizione riuscita"
  else
    each = good.map { |run| "#{fmt(run["result"]["render_ms"])}/#{fmt(run["result"]["close_ms"])} #{run["bytes_after_result"]}" }
    "render #{med(good.map { |run| run["result"]["render_ms"] })} ms, close " \
      "#{med(good.map { |run| run["result"]["close_ms"] })} ms (max " \
      "#{fmt(good.map { |run| run["result"]["close_ms"] }.max)}), byte arrivati dopo close " \
      "#{med(good.map { |run| run["bytes_after_result"] })} (mediane di #{good.size}; per ripetizione render/close " \
      "ms e byte dopo: #{each.join(", ")})"
  end
  "today: #{text}#{"; #{bad.join(" | ")}" unless bad.empty?}"
end

def fact10(raw)
  run = scenario("putegc_cost", "today", rate: 0, timeout: LONG_S)
  raw[10] = run
  failed(run) || begin
    r = run["result"]
    "#{r["calls"]} Plane#putegc(\"x\", y: 0, x: 0), mediana di 5 corse, µs per chiamata: today " \
      "#{fmt(r["today"], 3)}, blocking #{fmt(r["blocking"], 3)} (#{fmt(r["blocking"] - r["today"], 3)}); con 4 " \
      "thread in sleep 0.001: today #{fmt(r["today_threads"], 3)}, blocking #{fmt(r["blocking_threads"], 3)} " \
      "(#{fmt(r["blocking_threads"] - r["today_threads"], 3)})"
  end
end

def num(value, digits = 1) = value ? fmt(value, digits) : "—"

def med_max(values) = "#{fmt(median(values))}/#{fmt(values.max)}"

# Le righe di un fatto con più misure: una per riga, rientrate.
def rows(lines) = lines.map { |line| "\n  #{line}" }.join

HOG_COUNTS = [0, 1, 4].freeze

def fact11(raw)
  raw[11] = {"render" => {}, "eventloop" => {}}
  speeds = {"senza limite" => 0, "100 KB/s" => RATE}
  lines = speeds.flat_map do |label, rate|
    HOG_COUNTS.map do |hogs|
      runs = GATE_MODES.to_h { |m| [m, scenario("hog_render", m, rate: rate, env: {"HOGS" => hogs.to_s})] }
      raw[11]["render"]["#{label}, #{hogs}"] = runs
      text = by_mode(runs) do |r|
        reps = r["reps"]
        "render #{med_max(reps.map { |x| x["render_ms"] })} ms, fill più render " \
          "#{med_max(reps.map { |x| x["fill_ms"] + x["render_ms"] })} ms, ticker p95 #{num(r["ticker"]["p95"])} max " \
          "#{num(r["ticker"]["max"])} ms (#{r["ticker"]["ticks"]} giri)"
      end
      "Context#render, #{label}, #{hogs} thread che calcolano: #{text}"
    end
  end
  lines += speeds.flat_map do |label, rate|
    HOG_COUNTS.first(2).map do |hogs|
      runs = GATE_MODES.to_h { |m| [m, scenario("hog_eventloop", m, rate: rate, env: {"HOGS" => hogs.to_s})] }
      raw[11]["eventloop"]["#{label}, #{hogs}"] = runs
      text = by_mode(runs) do |r|
        "#{r["renders"]} render in #{fmt(r["seconds"])} s (#{fmt(r["renders"] / r["seconds"])} al secondo), thread p95 " \
          "#{fmt(r["thread"]["p95"])} max #{fmt(r["thread"]["max"])} ms, task p95 #{fmt(r["task"]["p95"])} max " \
          "#{fmt(r["task"]["max"])} ms"
      end
      "EventLoop con every(0.001), #{label}, #{hogs} thread che calcolano: #{text}"
    end
  end
  "mediana/massimo di 20 ripetizioni; il ticker è un thread che dorme 1 ms in un ciclo#{rows(lines)}"
end

# Il valore del blocco eseguito in un thread nuovo (un lock che non arriva
# non ferma facts.rb): true, false, «ok», classe e messaggio dell'eccezione,
# o «bloccato» dopo 2 s.
def attempt
  # rubocop:disable ThreadSafety/NewThread -- un thread per prova: la prova può non tornare
  thread = Thread.new do
    Thread.current.report_on_exception = false
    value = yield
    [true, false].include?(value) ? value.to_s : "ok"
  rescue => e
    "#{e.class}: #{e.message}"
  end
  # rubocop:enable ThreadSafety/NewThread
  return thread.value if thread.join(2)

  thread.kill
  "bloccato (2 s)"
end

LOCK_ATTEMPTS = {"Mutex#lock" => :lock, "Mutex#try_lock" => :try_lock, "Monitor#enter" => :enter,
                 "Monitor#try_enter" => :try_enter}.freeze

# Un Fiber tiene il lock e un altro Fiber dello stesso thread prova a
# prenderlo. suspended: lo tiene un Fiber sospeso e prova il Fiber radice
# (un Enumerator esterno lasciato a metà, un task in attesa); altrimenti lo
# tiene il Fiber radice e prova un Fiber nuovo con blocking: true (come
# Util.blocking su Ruby 3.1 sotto uno scheduler).
def fiber_lock_attempts(suspended)
  LOCK_ATTEMPTS.map do |name, op|
    result = attempt do
      lock = name.start_with?("Monitor") ? Monitor.new : Mutex.new
      take = lock.is_a?(Monitor) ? :enter : :lock
      if suspended
        holder = Fiber.new do
          lock.public_send(take)
          Fiber.yield
        end
        holder.resume
        lock.public_send(op)
      else
        lock.public_send(take)
        Fiber.new(blocking: true) { lock.public_send(op) }.resume
      end
    end
    "#{name} #{result}"
  end
end

def fact12(raw)
  suspended = fiber_lock_attempts(true)
  nested = fiber_lock_attempts(false)
  raw[12] = {"suspended" => suspended, "nested" => nested}
  "il lock è di un Fiber sospeso e prova il Fiber radice dello stesso thread: #{suspended.join("; ")}. Il lock è " \
    "del Fiber radice e prova un Fiber nuovo (blocking: true): #{nested.join("; ")}"
end

def fact13(raw)
  seen = {}
  done = false
  try = lambda do |name, &block|
    value = block.call
    seen[name] = [true, false].include?(value) ? value.to_s : "ok"
  rescue => e
    seen[name] = "#{e.class}: #{e.message}"
  end
  owned = Monitor.new
  owned.enter # il thread principale lo possiede già quando arriva il segnale
  old = Signal.trap("USR1") do
    mutex = Mutex.new
    free = Monitor.new
    try.call("Mutex#try_lock") { mutex.try_lock }
    try.call("Mutex#owned?") { mutex.owned? }
    try.call("Mutex#locked?") { mutex.locked? }
    try.call("Mutex#unlock") { mutex.unlock }
    try.call("Monitor#enter già posseduto") do
      owned.enter
      owned.exit
    end
    try.call("Monitor#try_enter") { free.try_enter }
    try.call("sleep") { sleep 0.001 }
    try.call("Thread.pass") { Thread.pass }
    try.call("Queue#push") { Queue.new.push(1) }
    try.call("Mutex#lock") { mutex.lock }
    done = true
  end
  Process.kill(:USR1, Process.pid)
  deadline = now + TIMEOUT_S
  sleep 0.01 until done || now > deadline
  raw[13] = seen
  return "bloccato (il gestore non è finito entro #{fmt(TIMEOUT_S, 0)} s): #{seen.inspect}" unless done

  seen.map { |name, result| "#{name} #{result}" }.join("; ")
ensure
  owned&.exit
  Signal.trap("USR1", old) if old
end

# I contatori della porta: chiamate senza GVL e con il GVL, attese all'ingresso di Guard.run per thread.
def gate_text(gate)
  return nil unless gate

  waits = gate["waits"].map { |name, w| "#{name} #{w["count"]} (la più lunga #{fmt(w["max_ms"])} ms)" }
  inside = gate["inside"].sort_by { |_, n| -n }.map { |op, n| "#{op} #{n}" }
  "porta: #{gate["free"]} chiamate senza GVL, #{gate["held_ops"]} con il GVL per un altro thread dentro il wrapper" \
    "#{" (dov'era: #{inside.join(", ")})" unless inside.empty?}, #{gate["held_busy"]} con il GVL per porta occupata o " \
    "chiamata annidata; attese all'ingresso di Guard.run: #{waits.empty? ? "nessuna" : waits.join(", ")}"
end

def probe_text(probe)
  names = probe["overlap_names"].map { |name, n| "#{name} #{n}" }.join(", ")
  "rasterize senza GVL #{probe["nogvl"]}, con il GVL #{probe["held"]}; chiamate C di un altro thread iniziate dentro " \
    "un rasterize senza GVL: #{probe["overlaps"]}#{" (#{names})" unless names.empty?}"
end

def list_text(items) = items.empty? ? "nessuna" : items.join(" | ")

def fact14a(raw)
  runs = GATE_MODES.to_h { |m| [m, scenario("fdplane_probe", m)] }
  raw[14]["a"] = runs
  by_mode(runs) do |r|
    [
      "#{r["putstr"]} putstr del blocco, #{r["putstr_in_render"]} chiamate in Ruby dentro un render",
      probe_text(r["probe"]),
      "#{r["renders"]} render (mediana #{med(r["render_ms"])} ms), ticker p95 #{num(r["ticker"]["p95"])} max " \
        "#{num(r["ticker"]["max"])} ms",
      gate_text(r["gate"]),
      "eccezioni: #{list_text(r["errors"])}"
    ].compact.join("; ")
  end
end

def fact14b(raw)
  run = scenario("eventloop", "gate")
  raw[14]["b"] = run
  failed(run) || begin
    r = run["result"]
    "gate task max #{fmt(r["task"]["max"])} ms, p95 #{fmt(r["task"]["p95"])} ms (#{r["task"]["ticks"]} giri); " \
      "thread max #{fmt(r["thread"]["max"])} ms, p95 #{fmt(r["thread"]["p95"])} ms (#{r["thread"]["ticks"]} giri); " \
      "#{r["renders"]} render, uscita #{r["reason"]}"
  end
end

def fact14c(raw)
  env = ENV["STRESS_S"] ? {"STRESS_S" => ENV["STRESS_S"]} : {}
  runs = GATE_MODES.to_h { |m| [m, scenario("gate_stress", m, env: env)] }
  raw[14]["c"] = runs
  by_mode(runs) do |r|
    [
      "#{fmt(r["seconds"], 0)} s, #{r["renders"]} render tornati senza Stop, #{r["stops"]} Stop ricevuti, " \
        "#{r["traps"]} trap, #{r["calls"]} cursor_y del secondo thread (la più lenta #{fmt(r["slowest_call_ms"])} ms), " \
        "#{r["block_renders"]} render dal blocco di FdPlane",
      probe_text(r["probe"]),
      "thread bloccati: #{list_text(r["stuck"])}",
      "eccezioni inattese: #{list_text(r["errors"])}",
      gate_text(r["gate"]),
      "ticker p95 #{num(r["ticker"]["p95"])} max #{num(r["ticker"]["max"])} ms"
    ].compact.join("; ")
  end
end

def fact14d(raw)
  run = scenario("gate_cost", "today", rate: 0, timeout: LONG_S)
  raw[14]["d"] = run
  failed(run) || begin
    r = run["result"]
    lines = r["none"].map do |op, base|
      "#{op}: senza porta #{fmt(base, 3)} µs, con la porta #{fmt(r["gate"][op], 3)} µs (#{fmt(r["gate"][op] - base, 3)})"
    end
    "#{r["calls"]} chiamate, mediana di 5 corse, µs per chiamata (differenza): #{lines.join("; ")}"
  end
end

def callback_text(seen)
  return "il callback non è partito" if seen.empty?

  "callback nel thread principale #{seen["main_thread"]}, Fiber bloccante #{seen["blocking_fiber"]}, Guard.busy " \
    "#{seen["busy"]}, la porta è di questo thread #{seen["owner_is_me"]}, Plane#dims dal callback " \
    "#{seen["dims"].inspect}, Guard.exclusive annidata libera #{seen["nested_free"]}"
end

def refresh_text(r)
  "refresh #{r["dims"].inspect} in #{fmt(r["ms"])} ms, pausa massima del ticker #{fmt(r["ticker_max_ms"])} ms, " \
    "#{r["calls"]["free"]} senza GVL e #{r["calls"]["held_ops"] + r["calls"]["held_busy"]} con il GVL; " \
    "#{callback_text(r["callback"])}"
end

def fact14e(raw)
  run = scenario("gate_edges", "gate")
  raw[14]["e"] = run
  failed(run) || begin
    r = run["result"]
    task = r["task"]
    other = r["other"]
    close = r["close"]
    task_text = task["error"] || refresh_text(task)
    waits = other["calls"]["waits"].map { |name, w| "#{name} #{w["count"]}" }
    "callback di resize dell'utente dentro un refresh (veto della porta: il refresh tiene il GVL e il callback " \
      "gira a porta aperta): #{refresh_text(r["refresh"])}. Lo stesso da un task di EventLoop " \
      "(scheduler presente #{task["scheduler"]}, uscita #{task["reason"]}): #{task_text}. Render in un altro thread " \
      "(#{other["render"]} in #{num(other["render_ms"])} ms, #{other["calls"]["free"]} senza GVL): Plane#cursor_y dal " \
      "thread principale 20 ms dopo #{other["main"]} in #{fmt(other["main_ms"])} ms, da un gestore trap 30 ms dopo " \
      "#{other["trap"]["result"] || "non partito"} in #{num(other["trap"]["ms"])} ms, attese alla porta: " \
      "#{list_text(waits)}. Context#close da un altro " \
      "thread #{fmt(close["close_at_ms"])} ms dopo l'inizio di un render: close #{close["close"]} in " \
      "#{fmt(close["close_ms"])} ms, render #{close["render"]} in #{fmt(close["render_ms"])} ms " \
      "(#{close["calls"]["free"]} senza GVL), contesto chiuso dopo il render #{close["closed_after_render"]}, " \
      "Guard.busy #{close["busy_after"]}, render successivo: #{close["next_render"]}"
  end
end

def fact14f(raw)
  runs = GATE_MODES.to_h { |m| [m, scenario("eventloop_keys", m)] }
  raw[14]["f"] = runs
  by_mode(runs) do |r|
    input = r["gate"] && r["gate"]["waits"]["notcurses-input"]
    wait = if input
      "; attese alla porta del thread di input #{input["count"]} (la più lunga #{fmt(input["max_ms"])} ms)"
    elsif r["gate"]
      "; nessuna attesa alla porta del thread di input"
    end
    "#{r["probe"]["getvec"]} notcurses_getvec, #{r["probe"]["input_overlaps"]} letture dell'input iniziate dentro un " \
      "rasterize senza GVL (su #{r["probe"]["nogvl"]} rasterize senza GVL e #{r["probe"]["held"]} con il GVL)#{wait}; " \
      "thread max #{fmt(r["thread"]["max"])} ms, #{r["renders"]} render"
  end
end

FACT14_PARTS = {
  "a" => "scenario del fatto 1 (20 render, il blocco di FdPlane scrive una riga ogni ms)",
  "b" => "scenario del fatto 2 (EventLoop, 3 s)",
  "c" => "prova di sforzo (render continui, FdPlane, un secondo thread, trap ogni 5 ms, Thread#raise ogni 10 ms)",
  "d" => "costo (senza limite)",
  "e" => "callback, render in un altro thread e close",
  "f" => "thread di input (scenario del fatto 2 con un tasto ogni 5 ms)"
}.freeze

def fact14(raw)
  raw[14] = {}
  chosen = ENV["PARTS"]&.chars || FACT14_PARTS.keys
  lines = chosen.map { |part| "#{part}. #{FACT14_PARTS.fetch(part)}: #{send("fact14#{part}", raw)}" }
  "porta di lib/notcurses/guard.rb, modi today, blocking (senza protezioni) e gate#{rows(lines)}"
end

def fact15(raw)
  run = scenario("short_escapes", "today")
  raw[15] = run
  failed(run) || begin
    lines = run["result"].map do |name, r|
      slow = if r["slow_index"]
        "la prima chiamata oltre 100 ms è la #{r["slow_index"]}ª, ferma #{fmt(r["slow_ms"])} ms"
      else
        "nessuna chiamata oltre 100 ms su #{r["calls"]}"
      end
      "#{name}: #{slow}; #{r["calls"]} chiamate in #{fmt(r["loop_ms"])} ms, #{r["bytes"]} byte scritti in tutto " \
        "(la chiamata lenta compresa), pausa massima del ticker #{fmt(r["ticker_max_ms"])} ms"
    end
    "today, lettore in pausa per 1,5 s, chiamate alternate fino a 5000 o alla prima oltre 100 ms#{rows(lines)}"
  end
end

FACTS = {
  1 => "il blocco di FdPlane gira durante il render",
  2 => "i task di async non girano durante il render, i thread sì",
  3 => "un'eccezione durante il render non taglia il frame",
  4 => "un render fermo non si interrompe",
  5 => "Mutex e Monitor in un gestore trap",
  6 => "i callback C rientrano in Guard.run",
  7 => "il costo di un lock in Guard.run",
  8 => "Direct con stdout che condivide il file aperto di stdin (100 KB/s)",
  9 => "Context#close subito dopo un frame grande (12 KB, 100 KB/s)",
  10 => "il costo di blocking: true per una scrittura breve (senza limite)",
  11 => "il ritorno di una chiamata senza GVL con thread che calcolano",
  12 => "il proprietario di Mutex e Monitor è il Fiber",
  13 => "che cosa funziona in un gestore trap",
  14 => "la porta esclusiva (P6) sul wrapper",
  15 => "le escape brevi aspettano con il buffer del pty pieno"
}.freeze

chosen = ARGV.empty? ? FACTS.keys : ARGV.map { |a| Integer(a) }
puts "Ruby #{RUBY_VERSION}, ffi #{FFI::VERSION}, notcurses #{Notcurses.lib_version}, schermo 200x60", ""
raw = {}
chosen.each do |n|
  title = FACTS.fetch(n) { abort "fatto sconosciuto: #{n}" }
  text = begin
    send("fact#{n}", raw)
  rescue => e
    "errore di facts.rb: #{e.class}: #{e.message}"
  end
  puts "Fatto #{n} — #{title}: #{text}"
end
File.write(ENV["JSON"], JSON.pretty_generate(raw)) if ENV["JSON"]
