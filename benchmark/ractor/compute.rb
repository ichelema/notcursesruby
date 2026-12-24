# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/visual.c
# frozen_string_literal: true

# Study ICH-601: computation in pure Ruby in series, in Threads and in Ractors,
# without a UI and without notcurses, and cost of the transport of the data
# between Ractors. Prints markdown tables.
#
# Usage, from the root of the repository (the ffi gem is not needed):
#
#   ruby benchmark/ractor/compute.rb
#
# Computation: JOBS equal jobs per workload (default 4, like the cores of the
# machine of the study), REPS repetitions (default 5); the table gives median,
# minimum and maximum, and the GCs of the median repetition. The workloads are
# in jobs.rb. Each measurement waits for the Ractors from a single thread: on
# Ruby 3.1-3.4 two threads that wait at the same time hang (facts.rb: for this
# reason lib/notcurses/ui/job.rb has a single delivery thread per process).
#
# Transport: latency of one transfer, from a time taken by the sender right
# before the transfer to a time taken by the receiver (CLOCK_MONOTONIC is the
# same for all the Ractors). The direction "to the Ractor" includes the creation
# of the Ractor (less than 0.3 ms).

require "etc"
require_relative "jobs"

JOBS = Integer(ENV.fetch("JOBS", "4"))
REPS = Integer(ENV.fetch("REPS", "5"))

Warning[:experimental] = false # the warning of the first Ractor.new
WAIT = Ractor.method_defined?(:value) ? ->(r) { r.value } : ->(r) { r.take }

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

def fmt(value, digits = 1) = format("%.#{digits}f", value).tr(".", ",")

# [median, minimum, maximum] in ms of REPS executions, and the GCs of the
# median.
def measure
  runs = Array.new(REPS) do
    gc = GC.count
    t0 = now
    yield
    [(now - t0) * 1000, GC.count - gc]
  end.sort_by(&:first)
  [runs[REPS / 2][0], runs.first[0], runs.last[0], runs[REPS / 2][1]]
end

# The data of the transport, also built inside a Ractor.
module Payload
  KINDS = ["String di 16 MB", "Array di 200 000 String corte", "Array di 1 000 000 Float"].freeze

  def self.build(kind)
    case kind
    when 0 then "x" * (16 << 20)
    when 1 then Array.new(200_000) { |i| "valore #{i}" }
    else Array.new(1_000_000) { |i| i * 0.5 }
    end
  end
end

def clock_block = proc { |_| Process.clock_gettime(Process::CLOCK_MONOTONIC) }

# Longest pause in ms of a thread of the main Ractor that sleeps 1 ms at a time,
# while the block runs: how much the block stops a loop of the UI.
def max_pause
  gaps = []
  stop = false
  ticker = Thread.new do # rubocop:disable ThreadSafety/NewThread -- the thread that measures
    last = now
    until stop
      sleep 0.001
      gaps << (now - last)
      last = now
    end
  end
  sleep 0.005 # the thread that measures has started
  t0 = now
  yield
  gaps << (now - t0) if gaps.empty? # the block never let the thread run
  stop = true
  ticker.join
  gaps.max * 1000
end

# Median in ms of the latency of REPS transfers.
def latency
  Array.new(REPS) { yield * 1000 }.sort[REPS / 2]
end

puts "Ruby #{RUBY_VERSION}, #{Etc.nprocessors} core, #{JOBS} job per carico, #{REPS} ripetizioni", ""
puts "### Calcolo: #{JOBS} job uguali (mediana, tra parentesi minimo e massimo)", ""
puts "| Carico | 1 job ms | 1 job in un Ractor ms | #{JOBS} in serie ms | #{JOBS} Thread ms | #{JOBS} Ractor ms | " \
     "Ractor contro serie | GC in serie / in Ractor | Pausa max del thread principale con #{JOBS} Ractor ms |"
puts "| --- | --- | --- | --- | --- | --- | --- | --- | --- |"
Jobs.inputs.each do |job, args|
  one = measure { job.call(*args) }
  one_r = measure { WAIT.call(Ractor.new(job, *args) { |j, *a| j.call(*a) }) }
  serial = measure { JOBS.times { job.call(*args) } }
  threads = measure { Array.new(JOBS) { Thread.new { job.call(*args) } }.each(&:join) } # rubocop:disable ThreadSafety/NewThread -- the measured model
  ractors = measure do
    Array.new(JOBS) { Ractor.new(job, *args) { |j, *a| j.call(*a) } }.each { |r| WAIT.call(r) }
  end
  pauses = Array.new(REPS) do
    max_pause { Array.new(JOBS) { Ractor.new(job, *args) { |j, *a| j.call(*a) } }.each { |r| WAIT.call(r) } }
  end.sort
  cell = ->(m) { "#{fmt(m[0])} (#{fmt(m[1])}–#{fmt(m[2])})" }
  puts "| #{job.name.delete_prefix("Jobs::")} | #{fmt(one[0])} | #{fmt(one_r[0])} | #{cell.call(serial)} | " \
       "#{cell.call(threads)} | #{cell.call(ractors)} | #{fmt(serial[0] / ractors[0], 2)}x | #{serial[3]} / #{ractors[3]} | " \
       "#{fmt(pauses[REPS / 2])} (#{fmt(pauses.first)}–#{fmt(pauses.last)}) |"
end
puts

puts "### Trasporto: latenza di un passaggio (mediana)", ""
puts "| Dati | Al Ractor: copia ms | Al Ractor: condivisi ms | Al Ractor: send(move: true) ms | " \
     "Dal Ractor: valore finale ms | Dal Ractor: main.send(move: true) ms | Dal Ractor: main.send con copia ms | " \
     "Dal Ractor: Port#send(move: true) ms (solo 4.0) |"
puts "| --- | --- | --- | --- | --- | --- | --- | --- |"
Payload::KINDS.each_with_index do |label, kind|
  data = Payload.build(kind)
  shared = Ractor.make_shareable(Payload.build(kind))
  cells = [
    latency do
      t0 = now
      WAIT.call(Ractor.new(data, &clock_block)) - t0
    end,
    latency do
      t0 = now
      WAIT.call(Ractor.new(shared, &clock_block)) - t0
    end,
    latency do
      fresh = Payload.build(kind)
      r = Ractor.new { Ractor.receive && Process.clock_gettime(Process::CLOCK_MONOTONIC) }
      t0 = now
      r.send(fresh, move: true)
      WAIT.call(r) - t0
    end,
    latency do
      # the Ractor takes the time after it has built the data, right before it returns the data
      t1, = WAIT.call(Ractor.new(kind) { |k|
        d = Payload.build(k)
        [Process.clock_gettime(Process::CLOCK_MONOTONIC), d]
      })
      now - t1
    end,
    latency do
      Ractor.new(kind) { |k|
        d = Payload.build(k)
        Ractor.main.send([Process.clock_gettime(Process::CLOCK_MONOTONIC), d], move: true)
      }
      t1, = Ractor.receive
      now - t1
    end,
    latency do
      Ractor.new(kind) { |k|
        d = Payload.build(k)
        Ractor.main.send([Process.clock_gettime(Process::CLOCK_MONOTONIC), d])
      }
      t1, = Ractor.receive
      now - t1
    end
  ]
  if defined?(Ractor::Port)
    port = Ractor::Port.new
    cells << latency do
      Ractor.new(port, kind) { |p, k|
        d = Payload.build(k)
        p.send([Process.clock_gettime(Process::CLOCK_MONOTONIC), d], move: true)
      }
      t1, = port.receive
      now - t1
    end
  end
  puts "| #{label} | #{cells.map { |c| fmt(c, 2) }.join(" | ")}#{" | —" unless defined?(Ractor::Port)} |"
end
puts

# Median of REPS measurements of max_pause.
def pause_median(&) = Array.new(REPS) { max_pause(&) }.sort[REPS / 2]

puts "### Trasporto: pausa più lunga del thread principale (mediana)", ""
puts "| Dati | Argomento copiato da Ractor.new ms | main.send(move: true) ricevuto da un thread ms | " \
     "Port#send(move: true) ricevuto da un thread ms (solo 4.0) |"
puts "| --- | --- | --- | --- |"
Payload::KINDS.each_with_index do |label, kind|
  data = Payload.build(kind)
  cells = [
    pause_median { WAIT.call(Ractor.new(data) { |d| d.size }) },
    pause_median do
      rx = Thread.new { Ractor.receive } # rubocop:disable ThreadSafety/NewThread -- the delivery thread
      Ractor.new(kind) { |k| Ractor.main.send(Payload.build(k), move: true) }
      rx.join
    end
  ]
  if defined?(Ractor::Port)
    port = Ractor::Port.new
    cells << pause_median do
      rx = Thread.new { port.receive } # rubocop:disable ThreadSafety/NewThread -- the delivery thread
      Ractor.new(port, kind) { |p, k| p.send(Payload.build(k), move: true) }
      rx.join
    end
  end
  puts "| #{label} | #{cells.map { |c| fmt(c, 2) }.join(" | ")}#{" | —" unless defined?(Ractor::Port)} |"
end
puts
