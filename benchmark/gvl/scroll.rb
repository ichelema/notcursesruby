# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/notcurses.c
# frozen_string_literal: true

# Study ICH-611: measures how much a write that scrolls the stdplane stops the
# other Ruby threads, and how much it costs to release the GVL for the EGC that
# wraps to the next row, with and without threads that compute. The shapes and
# the modes are in scroll_app.rb; prints markdown tables.
#
# Usage, from the root of the repository:
#
#   ruby -Ilib benchmark/gvl/scroll.rb
#
# Environment variables: RATES (bytes/s read by the terminal, 0 = no limit;
# default 100000,0), SHAPES (default frame,short,short_calls), MODES (default
# today,gate,egc,every), BUSY (threads that compute, default 0,1,4), LINES
# (lines of the short shapes, default 50), REPS (measured repetitions, default
# 5, plus 1 discarded for warm-up), TIMEOUT_S (deadline of each wait, default
# 120), JSON (path of a file for the raw results too).
#
# The every mode with short lines and threads that compute is not measured: each
# EGC would wait for a turn of the GVL (100 ms per thread), that is, minutes per
# repetition. The table says so.
#
# Each combination starts scroll_app.rb in a child process, on a pty served by
# this process (Terminal of term.rb), like run.rb.

require_relative "term"
require "notcurses"

APP = File.join(__dir__, "scroll_app.rb")

RATES = ENV.fetch("RATES", "100000,0").split(",").map { |r| Integer(r) }
SHAPES = ENV.fetch("SHAPES", "frame,short,short_calls").split(",")
MODES = ENV.fetch("MODES", "today,gate,egc,every").split(",")
BUSY = ENV.fetch("BUSY", "0,1,4").split(",").map { |b| Integer(b) }
LINES = Integer(ENV.fetch("LINES", "50"))
REPS = Integer(ENV.fetch("REPS", "5"))
WARMUP = 1
TIMEOUT_S = Float(ENV.fetch("TIMEOUT_S", "120"))

def fmt_rate(rate)
  return "senza limite" if rate.zero?
  return "#{rate / 1000} KB/s" if (rate % 1000).zero?

  "#{rate} B/s"
end

def skipped?(shape, mode, busy) = mode == "every" && shape != "frame" && busy.positive?

def measure(shape, mode, rate, busy)
  warn "misuro #{shape}, #{mode}, #{fmt_rate(rate)}, #{busy} thread che calcolano"
  reps = []
  error = nil
  term = Terminal.new
  env = {"REPS" => REPS.to_s, "WARMUP" => WARMUP.to_s, "TIMEOUT_S" => TIMEOUT_S.to_s, "BUSY" => busy.to_s,
         "LINES" => LINES.to_s}
  child = Child.new(APP, [shape, mode, term.path], env, TIMEOUT_S)
  begin
    child.expect("ready")
    raise "il pty non si svuota dopo l'init" unless term.drain(TIMEOUT_S)

    term.rate = rate
    base = term.bytes
    (WARMUP + REPS).times do |i|
      child.go
      rep = JSON.parse(child.expect("rep"))
      raise "il pty non si svuota dopo la ripetizione #{i}" unless term.drain(TIMEOUT_S)

      bytes = term.bytes
      reps << rep.merge("bytes" => bytes - base)
      base = bytes
    end
    term.rate = 0 # the close of the context does not wait for the slow reader
    child.go
  rescue => e
    error = "#{e.message} (dopo #{reps.size} ripetizioni, riscaldamento compreso)"
  ensure
    status = child.finish
    term.close
  end
  {"shape" => shape, "mode" => mode, "rate" => rate, "busy" => busy, "error" => error, "child" => status,
   "reps" => reps.drop(WARMUP)}
end

def ms(values) = "#{fmt(median(values) * 1000)} / #{fmt(values.max * 1000)}"

def print_table(shape, rows)
  what = (shape == "frame") ? "una riga dopo il riempimento dello schermo" : "#{LINES} righe corte"
  what += " in #{LINES} chiamate" if shape == "short_calls"
  puts "### #{shape}: #{what} (#{REPS} ripetizioni, più #{WARMUP} di riscaldamento scartata)", ""
  puts "| Velocità | Thread che calcolano | Modo | Durata ms (mediana / max) | " \
       "Pausa dell'altro thread ms (mediana / max) | Byte (mediana) | Chiamate senza GVL (mediana) |"
  puts "|#{" --- |" * 7}"
  rows.each do |r|
    head = "| #{fmt_rate(r["rate"])} | #{r["busy"]} | #{r["mode"]} |"
    if r[:skipped]
      puts "#{head} non misurato: un turno del GVL per EGC | — | — | — |"
      next
    end
    if r["error"] || r["child"] || r["reps"].empty?
      why = [r["error"], r["child"] && "figlio #{r["child"]}"].compact.join("; ")
      puts "#{head} errore: #{why} | — | — | — |"
      next
    end
    reps = r["reps"]
    cells = [ms(reps.map { |x| x["dur"] }), ms(reps.map { |x| x["pause"] }), median(reps.map { |x| x["bytes"] }).to_s,
      median(reps.map { |x| x["nogvl"] }).to_s]
    puts "#{head} #{cells.join(" | ")} |"
  end
  puts
end

puts "Ruby #{RUBY_VERSION}, ffi #{FFI::VERSION}, notcurses #{Notcurses.lib_version}, schermo 200x60", ""
all = SHAPES.map do |shape|
  rows = RATES.flat_map do |rate|
    BUSY.flat_map do |busy|
      MODES.map do |mode|
        next {:skipped => true, "rate" => rate, "busy" => busy, "mode" => mode} if skipped?(shape, mode, busy)

        measure(shape, mode, rate, busy)
      end
    end
  end
  print_table(shape, rows)
  rows
end
File.write(ENV["JSON"], JSON.pretty_generate(all.flatten)) if ENV["JSON"]
