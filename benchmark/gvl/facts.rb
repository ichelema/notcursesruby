# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/render.c
# frozen_string_literal: true

# Study ICH-602: the facts that the design of the release of the GVL needs, one
# per line, with the measured numbers ("Fact N — title: today ...; blocking
# ...").
#
# Usage, from the root of the repository:
#
#   ruby -Ilib benchmark/gvl/facts.rb [N...]
#
# N: the numbers of the facts (default: all). TIMEOUT_S: deadline of each wait
# of the short facts (default 60; facts 7, 10 and 14 have at least 300). JSON:
# path of a file for the raw data too. STRESS_S: duration of the stress test of
# fact 14 (default 5). Each scenario runs in a child process (facts_app.rb) on a
# pty served by this process (Terminal of term.rb), which after "ready" reads at
# 100 KB/s, except where the fact says "no limit". Facts 5, 12 and 13 run in
# this process, without a terminal. A child that does not answer within the
# deadline receives SIGKILL and the line says "hung"; the other facts continue.
#
# The modes of the child: today (release_gvl: false, the behavior from before
# ICH-609), blocking (like today, with ncpile_rasterize redeclared with
# blocking: true, without protections) and gate (release_gvl: true, the
# exclusive gate of lib/notcurses/guard.rb with the counters of gate.rb: facts
# 3, 4, 11 and 14).

require_relative "term"
require "monitor"
require "notcurses"

APP = File.join(__dir__, "facts_app.rb")
RATE = 100_000
TIMEOUT_S = Float(ENV.fetch("TIMEOUT_S", "60"))
LONG_S = [TIMEOUT_S, 300.0].max
MODES = %w[today blocking].freeze
GATE_MODES = %w[today blocking gate].freeze

# Runs a scenario of facts_app.rb. Lines of the child: "mark" (drain the pty and
# answer with the bytes read since the previous mark), "frame" (pause of the
# terminal for 1 s), "pause S" (pause of the terminal for S seconds, with "go"
# as soon as the reader has stopped), "type S" (a key every 5 ms for S seconds,
# without an answer), "result JSON" (then drain the pty and count the bytes that
# arrived after the line). env: other environment variables of the child.
# Returns result, bytes_after_result, error and child (how the child ended, if
# not with 0).
def scenario(name, mode, rate: RATE, timeout: TIMEOUT_S, env: {})
  warn "facts: #{name}, #{mode}#{env.map { |k, v| ", #{k}=#{v}" }.join}#{", no limit" if rate.zero?}"
  out = {}
  term = Terminal.new
  typist = nil
  child = Child.new(APP, [name, mode, term.path], {"TIMEOUT_S" => timeout.to_s}.merge(env), timeout)
  begin
    child.expect("ready")
    raise "the pty does not drain after the init" unless term.drain(timeout)

    term.rate = rate
    base = term.bytes
    child.go
    loop do
      line = child.line
      if line.start_with?("mark")
        raise "the pty does not drain (mark)" unless term.drain(timeout)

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
        raise "the pty does not drain (result)" unless term.drain(timeout)

        out["bytes_after_result"] = term.bytes - at
        term.rate = 0
        child.go
        break
      else
        raise "unexpected line: #{line.inspect}"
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

# A thread that types "x" on the terminal every 5 ms for the given number of
# seconds.
def typing(term, seconds)
  # rubocop:disable ThreadSafety/NewThread -- the keys arrive while this process serves the pty
  Thread.new do
    deadline = now + seconds
    while now < deadline
      term.type("x")
      sleep 0.005
    end
  rescue IOError, SystemCallError
    nil # the pty has been closed
  end
  # rubocop:enable ThreadSafety/NewThread
end

# Text for a failed result: hung, killed or with an error.
def failed(run)
  return nil unless run["error"] || run["child"]

  blocked = run["child"]&.start_with?("hung") || run["error"]&.include?("does not answer")
  text = [run["error"], run["child"] && "child #{run["child"]}"].compact.join("; ")
  blocked ? "hung (#{text})" : "error (#{text})"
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
    "#{r["putstr_in_render"]} putstr of the block started inside a render, out of #{r["putstr"]}; #{r["renders"]} renders " \
      "(median #{med(r["render_ms"])} ms); exceptions: #{r["errors"].empty? ? "none" : r["errors"].join(" | ")}"
  end
end

def fact2(raw)
  runs = MODES.to_h { |m| [m, scenario("eventloop", m)] }
  raw[2] = runs
  by_mode(runs) do |r|
    "task max #{fmt(r["task"]["max"])} ms, p95 #{fmt(r["task"]["p95"])} ms (#{r["task"]["ticks"]} iterations); " \
      "thread max #{fmt(r["thread"]["max"])} ms, p95 #{fmt(r["thread"]["p95"])} ms (#{r["thread"]["ticks"]} iterations); " \
      "#{r["renders"]} renders, exit #{r["reason"]}"
  end
end

# With blocking: true the raise comes out of the render before the end of the
# write, and the frame arrives whole anyway. The mechanism can be seen with
#   strace -f -tt -s 0 -e trace=write,poll,tgkill \
#     ruby -Ilib benchmark/gvl/facts.rb 3
# The SIGVTALRM with which Ruby wakes up the thread interrupts the write of the
# frame when the kernel has already taken 12288 of its 12411 bytes.
# blocking_write (fbuf.h:271-297) does a poll, writes the 123 missing bytes in
# the free space and returns. The rest of the frame is in the buffer of the pty
# and reaches the terminal afterwards.
def fact3(raw)
  runs = GATE_MODES.to_h { |m| [m, scenario("raise_render", m)] }
  raw[3] = runs
  by_mode(runs) do |reps|
    col = ->(k) { reps.map { |x| x[k] } }
    ended = reps.count { |x| x["render_end_ms"] }
    ok = reps.count { |x| x["normal_ok"] == true }
    errors = reps.map { |x| x["normal_ok"] }.reject { |v| v == true }.uniq
    "raise at #{med(col.call("raise_ms"))} ms, rescue at #{med(col.call("rescue_ms"))} ms, end of the render at " \
      "#{med(col.call("render_end_ms"))} ms (render returned in #{ended} of #{reps.size}); bytes of the interrupted frame " \
      "#{med(col.call("bytes"))} against #{med(col.call("normal_bytes"))} of the normal frame; normal render succeeded in " \
      "#{ok} of #{reps.size}#{" (#{errors.join(" | ")})" unless errors.empty?} (medians in ms from the start of the render)"
  end
end

def fact4(raw)
  runs = GATE_MODES.to_h { |m| [m, scenario("stuck_render", m)] }
  raw[4] = runs
  by_mode(runs) do |reps|
    col = ->(k) { reps.map { |x| x[k] } }
    "render #{med(col.call("render_ms"))} ms, raise at #{med(col.call("raise_ms"))} ms, rescue at " \
      "#{med(col.call("rescue_ms"))} ms (#{med(col.call("rescue_delay_ms"))} ms after the raise), maximum pause of the " \
      "ticker #{med(col.call("ticker_max_ms"))} ms (medians of #{reps.size})"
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
  return "hung (the handler did not finish within #{fmt(TIMEOUT_S, 0)} s)" unless seen.size == 2

  "Mutex: #{seen["Mutex"]}; Monitor: #{seen["Monitor"]}"
ensure
  Signal.trap("USR1", old)
end

def fact6(raw)
  run = scenario("callbacks", "today", rate: 0)
  raw[6] = run
  failed(run) || begin
    r = run["result"]
    "today: Guard.busy in the callback #{r["busy_in_callback"]}, in a Guard.run inside the callback " \
      "#{r["busy_nested_run"]}, after the resize #{r["busy_after"]}; dims in the callback #{r["dims"].inspect}; " \
      "resize #{r["resize"]}; nested Mutex#synchronize: #{r["mutex_nested"]}; nested Monitor#synchronize: " \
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
      "#{op}: without a lock #{cell.call(base, base)}, Monitor #{cell.call(r["monitor"][op], base)}, " \
        "Mutex #{cell.call(r["mutex"][op], base)}"
    end
    "today, #{r["calls"]} calls, median of 5 runs, µs per call (difference): #{lines.join("; ")}"
  end
end

def fact8(raw)
  runs = {"stdout shared with stdin" => scenario("direct_shared", "today"),
          "output: path of the tty" => scenario("direct_file", "today")}
  raw[8] = runs
  by_mode(runs) do |r|
    "putstr of 65536 bytes #{r["putstr"]} in #{fmt(r["putstr_ms"])} ms, flush #{r["flush"]} in " \
      "#{fmt(r["flush_ms"])} ms, #{r["bytes"]} bytes to the terminal; then putstr of 10 bytes #{r["small_putstr"]}, " \
      "flush #{r["small_flush"]}, #{r["small_bytes"]} bytes"
  end
end

def fact9(raw)
  runs = Array.new(5) { scenario("close_after_frame", "today") }
  raw[9] = runs
  bad = runs.filter_map { |run| failed(run) }
  good = runs.reject { |run| failed(run) }
  text = if good.empty?
    "no successful repetition"
  else
    each = good.map { |run| "#{fmt(run["result"]["render_ms"])}/#{fmt(run["result"]["close_ms"])} #{run["bytes_after_result"]}" }
    "render #{med(good.map { |run| run["result"]["render_ms"] })} ms, close " \
      "#{med(good.map { |run| run["result"]["close_ms"] })} ms (max " \
      "#{fmt(good.map { |run| run["result"]["close_ms"] }.max)}), bytes that arrived after close " \
      "#{med(good.map { |run| run["bytes_after_result"] })} (medians of #{good.size}; per repetition render/close " \
      "ms and bytes after: #{each.join(", ")})"
  end
  "today: #{text}#{"; #{bad.join(" | ")}" unless bad.empty?}"
end

def fact10(raw)
  run = scenario("putegc_cost", "today", rate: 0, timeout: LONG_S)
  raw[10] = run
  failed(run) || begin
    r = run["result"]
    "#{r["calls"]} Plane#putegc(\"x\", y: 0, x: 0), median of 5 runs, µs per call: today " \
      "#{fmt(r["today"], 3)}, blocking #{fmt(r["blocking"], 3)} (#{fmt(r["blocking"] - r["today"], 3)}); with 4 " \
      "threads in sleep 0.001: today #{fmt(r["today_threads"], 3)}, blocking #{fmt(r["blocking_threads"], 3)} " \
      "(#{fmt(r["blocking_threads"] - r["today_threads"], 3)})"
  end
end

def num(value, digits = 1) = value ? fmt(value, digits) : "—"

def med_max(values) = "#{fmt(median(values))}/#{fmt(values.max)}"

# The lines of a fact with several measurements: one per line, indented.
def rows(lines) = lines.map { |line| "\n  #{line}" }.join

HOG_COUNTS = [0, 1, 4].freeze

def fact11(raw)
  raw[11] = {"render" => {}, "eventloop" => {}}
  speeds = {"no limit" => 0, "100 KB/s" => RATE}
  lines = speeds.flat_map do |label, rate|
    HOG_COUNTS.map do |hogs|
      runs = GATE_MODES.to_h { |m| [m, scenario("hog_render", m, rate: rate, env: {"HOGS" => hogs.to_s})] }
      raw[11]["render"]["#{label}, #{hogs}"] = runs
      text = by_mode(runs) do |r|
        reps = r["reps"]
        "render #{med_max(reps.map { |x| x["render_ms"] })} ms, fill plus render " \
          "#{med_max(reps.map { |x| x["fill_ms"] + x["render_ms"] })} ms, ticker p95 #{num(r["ticker"]["p95"])} max " \
          "#{num(r["ticker"]["max"])} ms (#{r["ticker"]["ticks"]} iterations)"
      end
      "Context#render, #{label}, computing threads #{hogs}: #{text}"
    end
  end
  lines += speeds.flat_map do |label, rate|
    HOG_COUNTS.first(2).map do |hogs|
      runs = GATE_MODES.to_h { |m| [m, scenario("hog_eventloop", m, rate: rate, env: {"HOGS" => hogs.to_s})] }
      raw[11]["eventloop"]["#{label}, #{hogs}"] = runs
      text = by_mode(runs) do |r|
        "#{r["renders"]} renders in #{fmt(r["seconds"])} s (#{fmt(r["renders"] / r["seconds"])} per second), thread p95 " \
          "#{fmt(r["thread"]["p95"])} max #{fmt(r["thread"]["max"])} ms, task p95 #{fmt(r["task"]["p95"])} max " \
          "#{fmt(r["task"]["max"])} ms"
      end
      "EventLoop with every(0.001), #{label}, computing threads #{hogs}: #{text}"
    end
  end
  "median/maximum of 20 repetitions; the ticker is a thread that sleeps 1 ms in a loop#{rows(lines)}"
end

# The value of the block run in a new thread (a lock that never arrives does not
# stop facts.rb): true, false, "ok", class and message of the exception, or
# "hung" after 2 s.
def attempt
  # rubocop:disable ThreadSafety/NewThread -- one thread per attempt: the attempt may never return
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
  "hung (2 s)"
end

LOCK_ATTEMPTS = {"Mutex#lock" => :lock, "Mutex#try_lock" => :try_lock, "Monitor#enter" => :enter,
                 "Monitor#try_enter" => :try_enter}.freeze

# A Fiber holds the lock and another Fiber of the same thread tries to take it.
# suspended: a suspended Fiber holds it and the root Fiber tries (an external
# Enumerator left halfway, a waiting task); otherwise the root Fiber holds it
# and a new Fiber with blocking: true tries (like Util.blocking on Ruby 3.1
# under a scheduler).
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
  "the lock belongs to a suspended Fiber and the root Fiber of the same thread tries: #{suspended.join("; ")}. The lock " \
    "belongs to the root Fiber and a new Fiber tries (blocking: true): #{nested.join("; ")}"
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
  owned.enter # the main thread already owns it when the signal arrives
  old = Signal.trap("USR1") do
    mutex = Mutex.new
    free = Monitor.new
    try.call("Mutex#try_lock") { mutex.try_lock }
    try.call("Mutex#owned?") { mutex.owned? }
    try.call("Mutex#locked?") { mutex.locked? }
    try.call("Mutex#unlock") { mutex.unlock }
    try.call("Monitor#enter already owned") do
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
  return "hung (the handler did not finish within #{fmt(TIMEOUT_S, 0)} s): #{seen.inspect}" unless done

  seen.map { |name, result| "#{name} #{result}" }.join("; ")
ensure
  owned&.exit
  Signal.trap("USR1", old) if old
end

# The counters of the gate: calls without the GVL and with the GVL, waits at the entry of Guard.run per thread.
def gate_text(gate)
  return nil unless gate

  waits = gate["waits"].map { |name, w| "#{name} #{w["count"]} (the longest #{fmt(w["max_ms"])} ms)" }
  inside = gate["inside"].sort_by { |_, n| -n }.map { |op, n| "#{op} #{n}" }
  "gate: #{gate["free"]} calls without the GVL, #{gate["held_ops"]} with the GVL because another thread was inside the wrapper" \
    "#{" (where it was: #{inside.join(", ")})" unless inside.empty?}, #{gate["held_busy"]} with the GVL because of a " \
    "busy gate or a nested call; waits at the entry of Guard.run: #{waits.empty? ? "none" : waits.join(", ")}"
end

def probe_text(probe)
  names = probe["overlap_names"].map { |name, n| "#{name} #{n}" }.join(", ")
  "rasterize without the GVL #{probe["nogvl"]}, with the GVL #{probe["held"]}; C calls of another thread started inside " \
    "a rasterize without the GVL: #{probe["overlaps"]}#{" (#{names})" unless names.empty?}"
end

def list_text(items) = items.empty? ? "none" : items.join(" | ")

def fact14a(raw)
  runs = GATE_MODES.to_h { |m| [m, scenario("fdplane_probe", m)] }
  raw[14]["a"] = runs
  by_mode(runs) do |r|
    [
      "#{r["putstr"]} putstr of the block, #{r["putstr_in_render"]} calls in Ruby inside a render",
      probe_text(r["probe"]),
      "#{r["renders"]} renders (median #{med(r["render_ms"])} ms), ticker p95 #{num(r["ticker"]["p95"])} max " \
        "#{num(r["ticker"]["max"])} ms",
      gate_text(r["gate"]),
      "exceptions: #{list_text(r["errors"])}"
    ].compact.join("; ")
  end
end

def fact14b(raw)
  run = scenario("eventloop", "gate")
  raw[14]["b"] = run
  failed(run) || begin
    r = run["result"]
    "gate task max #{fmt(r["task"]["max"])} ms, p95 #{fmt(r["task"]["p95"])} ms (#{r["task"]["ticks"]} iterations); " \
      "thread max #{fmt(r["thread"]["max"])} ms, p95 #{fmt(r["thread"]["p95"])} ms (#{r["thread"]["ticks"]} iterations); " \
      "#{r["renders"]} renders, exit #{r["reason"]}"
  end
end

def fact14c(raw)
  env = ENV["STRESS_S"] ? {"STRESS_S" => ENV["STRESS_S"]} : {}
  runs = GATE_MODES.to_h { |m| [m, scenario("gate_stress", m, env: env)] }
  raw[14]["c"] = runs
  by_mode(runs) do |r|
    [
      "#{fmt(r["seconds"], 0)} s, #{r["renders"]} renders returned without a Stop, #{r["stops"]} Stops received, " \
        "#{r["traps"]} traps, #{r["calls"]} cursor_y of the second thread (the slowest #{fmt(r["slowest_call_ms"])} ms), " \
        "#{r["block_renders"]} renders from the block of FdPlane",
      probe_text(r["probe"]),
      "hung threads: #{list_text(r["stuck"])}",
      "unexpected exceptions: #{list_text(r["errors"])}",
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
      "#{op}: without the gate #{fmt(base, 3)} µs, with the gate #{fmt(r["gate"][op], 3)} µs (#{fmt(r["gate"][op] - base, 3)})"
    end
    "#{r["calls"]} calls, median of 5 runs, µs per call (difference): #{lines.join("; ")}"
  end
end

def callback_text(seen)
  return "the callback did not start" if seen.empty?

  "callback in the main thread #{seen["main_thread"]}, blocking Fiber #{seen["blocking_fiber"]}, Guard.busy " \
    "#{seen["busy"]}, the gate belongs to this thread #{seen["owner_is_me"]}, Plane#dims from the callback " \
    "#{seen["dims"].inspect}, nested Guard.exclusive free #{seen["nested_free"]}"
end

def refresh_text(r)
  "refresh #{r["dims"].inspect} in #{fmt(r["ms"])} ms, maximum pause of the ticker #{fmt(r["ticker_max_ms"])} ms, " \
    "#{r["calls"]["free"]} without the GVL and #{r["calls"]["held_ops"] + r["calls"]["held_busy"]} with the GVL; " \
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
    "user resize callback inside a refresh (veto of the gate: the refresh holds the GVL and the callback " \
      "runs with the gate open): #{refresh_text(r["refresh"])}. The same from a task of EventLoop " \
      "(scheduler present #{task["scheduler"]}, exit #{task["reason"]}): #{task_text}. Render in another thread " \
      "(#{other["render"]} in #{num(other["render_ms"])} ms, #{other["calls"]["free"]} without the GVL): " \
      "Plane#cursor_y from the main thread 20 ms later #{other["main"]} in #{fmt(other["main_ms"])} ms, from a trap " \
      "handler 30 ms later #{other["trap"]["result"] || "not started"} in #{num(other["trap"]["ms"])} ms, waits " \
      "at the gate: #{list_text(waits)}. Context#close from another " \
      "thread #{fmt(close["close_at_ms"])} ms after the start of a render: close #{close["close"]} in " \
      "#{fmt(close["close_ms"])} ms, render #{close["render"]} in #{fmt(close["render_ms"])} ms " \
      "(#{close["calls"]["free"]} without the GVL), context closed after the render #{close["closed_after_render"]}, " \
      "Guard.busy #{close["busy_after"]}, next render: #{close["next_render"]}"
  end
end

def fact14f(raw)
  runs = GATE_MODES.to_h { |m| [m, scenario("eventloop_keys", m)] }
  raw[14]["f"] = runs
  by_mode(runs) do |r|
    input = r["gate"] && r["gate"]["waits"]["notcurses-input"]
    wait = if input
      "; waits of the input thread at the gate #{input["count"]} (the longest #{fmt(input["max_ms"])} ms)"
    elsif r["gate"]
      "; no waits of the input thread at the gate"
    end
    "#{r["probe"]["getvec"]} notcurses_getvec, #{r["probe"]["input_overlaps"]} input reads started inside a rasterize " \
      "without the GVL (out of #{r["probe"]["nogvl"]} without the GVL and #{r["probe"]["held"]} with it)#{wait}; " \
      "thread max #{fmt(r["thread"]["max"])} ms, #{r["renders"]} renders"
  end
end

FACT14_PARTS = {
  "a" => "scenario of fact 1 (20 renders, the block of FdPlane writes a line every ms)",
  "b" => "scenario of fact 2 (EventLoop, 3 s)",
  "c" => "stress test (continuous renders, FdPlane, a second thread, a trap every 5 ms, Thread#raise every 10 ms)",
  "d" => "cost (no limit)",
  "e" => "callback, render in another thread and close",
  "f" => "input thread (scenario of fact 2 with a key every 5 ms)"
}.freeze

def fact14(raw)
  raw[14] = {}
  chosen = ENV["PARTS"]&.chars || FACT14_PARTS.keys
  lines = chosen.map { |part| "#{part}. #{FACT14_PARTS.fetch(part)}: #{send("fact14#{part}", raw)}" }
  "gate of lib/notcurses/guard.rb, modes today, blocking (without protections) and gate#{rows(lines)}"
end

def fact15(raw)
  run = scenario("short_escapes", "today")
  raw[15] = run
  failed(run) || begin
    lines = run["result"].map do |name, r|
      slow = if r["slow_index"]
        "the first call over 100 ms is number #{r["slow_index"]}, stopped for #{fmt(r["slow_ms"])} ms"
      else
        "no call over 100 ms out of #{r["calls"]}"
      end
      "#{name}: #{slow}; #{r["calls"]} calls in #{fmt(r["loop_ms"])} ms, #{r["bytes"]} bytes written in total " \
        "(including the slow call), maximum pause of the ticker #{fmt(r["ticker_max_ms"])} ms"
    end
    "today, reader paused for 1.5 s, alternating calls up to 5000 or until the first one over 100 ms#{rows(lines)}"
  end
end

FACTS = {
  1 => "the block of FdPlane runs during the render",
  2 => "the tasks of async do not run during the render, the threads do",
  3 => "an exception during the render does not cut the frame",
  4 => "a stopped render cannot be interrupted",
  5 => "Mutex and Monitor in a trap handler",
  6 => "the C callbacks re-enter Guard.run",
  7 => "the cost of a lock in Guard.run",
  8 => "Direct with a stdout that shares the open file of stdin (100 KB/s)",
  9 => "Context#close right after a large frame (12 KB, 100 KB/s)",
  10 => "the cost of blocking: true for a short write (no limit)",
  11 => "the return from a call without the GVL with threads that compute",
  12 => "the owner of Mutex and Monitor is the Fiber",
  13 => "what works in a trap handler",
  14 => "the exclusive gate (P6) on the wrapper",
  15 => "the short escapes wait with the buffer of the pty full"
}.freeze

chosen = ARGV.empty? ? FACTS.keys : ARGV.map { |a| Integer(a) }
puts "Ruby #{RUBY_VERSION}, ffi #{FFI::VERSION}, notcurses #{Notcurses.lib_version}, screen 200x60", ""
raw = {}
chosen.each do |n|
  title = FACTS.fetch(n) { abort "unknown fact: #{n}" }
  text = begin
    send("fact#{n}", raw)
  rescue => e
    "error in facts.rb: #{e.class}: #{e.message}"
  end
  puts "Fact #{n} — #{title}: #{text}"
end
File.write(ENV["JSON"], JSON.pretty_generate(raw)) if ENV["JSON"]
