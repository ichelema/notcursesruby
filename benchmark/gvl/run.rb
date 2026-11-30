# Generated from notcurses 3.0.17
# Source: notcurses/src/lib/fbuf.h
# frozen_string_literal: true

# Studio ICH-602: misura quanto un'operazione di notcurses che scrive sul
# terminale ferma gli altri thread Ruby quando il terminale legge piano, nei
# modi di app.rb: today (release_gvl: false, la funzione C tiene il GVL),
# blocking (la funzione ridichiarata con blocking: true, senza protezioni) e
# gate (release_gvl: true, la porta di lib/notcurses/guard.rb, ICH-609), e
# stampa tabelle markdown.
#
# Uso, dalla radice del repository:
#
#   ruby -Ilib benchmark/gvl/run.rb
#
# Variabili d'ambiente: RATES (byte/s letti dal terminale, 0 = senza limite;
# default 100000,1000000,0), MODES (default today,blocking,gate), OPS (default:
# tutte quelle di app.rb), REPS (ripetizioni misurate, default 30, più 3 di
# riscaldamento scartate), TIMEOUT_S (scadenza di ogni attesa, default 30),
# JSON (percorso dove scrivere anche i risultati grezzi).
#
# Ogni combinazione (operazione, velocità, modo) avvia l'applicazione
# (app.rb) in un processo figlio, su un pty servito da questo processo
# (Terminal di term.rb). Dopo "ready" il lettore legge il master al più RATE
# byte al secondo: il buffer del pty si riempie e le write di notcurses
# (blocking_write in fbuf.h) aspettano. Prima di "ready" legge senza limite,
# perché l'init sia veloce. Dopo ogni ripetizione il lettore svuota il pty
# prima della successiva: i byte letti fra due ripetizioni sono i byte
# scritti da quella ripetizione.

require_relative "term"
require "notcurses"

APP = File.join(__dir__, "app.rb")

RATES = ENV.fetch("RATES", "100000,1000000,0").split(",").map { |r| Integer(r) }
MODES = ENV.fetch("MODES", "today,blocking,gate").split(",")
REPS = Integer(ENV.fetch("REPS", "30"))
WARMUP = 3
TIMEOUT_S = Float(ENV.fetch("TIMEOUT_S", "30"))

def fmt_rate(rate)
  return "senza limite" if rate.zero?
  return "#{rate / 1_000_000} MB/s" if (rate % 1_000_000).zero?
  return "#{rate / 1000} KB/s" if (rate % 1000).zero?

  "#{rate} B/s"
end

def measure(op, mode, rate)
  warn "misuro #{op}, #{fmt_rate(rate)}, #{mode}"
  reps = []
  error = nil
  term = Terminal.new
  env = {"REPS" => REPS.to_s, "WARMUP" => WARMUP.to_s, "TIMEOUT_S" => TIMEOUT_S.to_s}
  child = Child.new(APP, [op, mode, term.path], env, TIMEOUT_S)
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
    term.rate = 0 # la chiusura del contesto non aspetta il lettore lento
    child.go
  rescue => e
    error = "#{e.message} (dopo #{reps.size} ripetizioni, riscaldamento compreso)"
  ensure
    status = child.finish
    term.close
  end
  {"op" => op, "mode" => mode, "rate" => rate, "error" => error, "child" => status, "reps" => reps.drop(WARMUP)}
end

def ms(values) = "#{fmt(median(values) * 1000)} / #{fmt(values.max * 1000)}"

def print_table(op, rows)
  parts = rows.flat_map { |r| r["reps"].flat_map { |rep| rep["parts"]&.keys || [] } }.uniq
  puts "### #{op} (#{REPS} ripetizioni, più #{WARMUP} di riscaldamento scartate)", ""
  puts "| Velocità | Modo | Durata ms (mediana / max) | Pausa dell'altro thread ms (mediana / max) | " \
       "Byte per ripetizione (mediana) |#{parts.map { |p| " #{p} ms (mediana / max) |" }.join}"
  puts "|#{" --- |" * (5 + parts.size)}"
  rows.each do |r|
    head = "| #{fmt_rate(r["rate"])} | #{r["mode"]} |"
    if r["error"] || r["child"] || r["reps"].empty?
      why = [r["error"], r["child"] && "figlio #{r["child"]}"].compact.join("; ")
      puts "#{head} errore: #{why} |#{" — |" * (3 + parts.size)}"
      next
    end
    reps = r["reps"]
    cells = [ms(reps.map { |x| x["dur"] }), ms(reps.map { |x| x["pause"] }), median(reps.map { |x| x["bytes"] }).to_s]
    cells += parts.map { |p| ms(reps.map { |x| x["parts"][p] }) }
    puts "#{head} #{cells.join(" | ")} |"
  end
  puts
end

ops = ENV["OPS"]&.split(",") || IO.popen([RbConfig.ruby, "-I", File.join(GVL_ROOT, "lib"), APP, "list"], &:read).split
puts "Ruby #{RUBY_VERSION}, ffi #{FFI::VERSION}, notcurses #{Notcurses.lib_version}, schermo 200x60", ""
all = ops.map do |op|
  rows = RATES.flat_map { |rate| MODES.map { |mode| measure(op, mode, rate) } }
  print_table(op, rows)
  rows
end
File.write(ENV["JSON"], JSON.pretty_generate(all.flatten)) if ENV["JSON"]
