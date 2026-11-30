# Generated from notcurses 3.0.17
# Source: notcurses/src/lib/render.c
# frozen_string_literal: true

# Contatori della «porta esclusiva» di Notcurses::Guard, per
# benchmark/gvl/facts.rb (fatto 14). Il prototipo dello studio ICH-602, che
# stava qui, è diventato lib/notcurses/guard.rb (ICH-609): questo file non
# cambia il protocollo, misura soltanto. Un prepend sulla classe singleton di
# Guard avvolge Guard.exclusive, leave_gate e wait_gate di lib/ e chiama
# sempre super.
#
#   require "notcurses"
#   require_relative "gate" # prima di aprire il contesto
#
# Le misure valgono per le chiamate con enabled true (Context.new con
# release_gvl: true): con false Guard.exclusive non passa dalla porta.

require "notcurses"

module GvlGate
  # Il file di Guard.run: others_inside cerca nella pila i suoi frame.
  GUARD_FILE = Notcurses::Guard.method(:run).source_location.first
  # Variabile del thread (non del Fiber: su Ruby 3.1 Util.blocking può
  # eseguire il blocco in un Fiber nuovo): true se leave_gate è stata chiamata
  # dopo l'ultimo ingresso in exclusive.
  LEFT = :gvl_gate_left

  # Misure per facts.rb, una riga per decisione e per attesa (un solo <<):
  # CALLS ha :free (senza GVL), :busy (porta occupata o chiamata annidata) e
  # :ops (un altro thread dentro una Guard.run); WAITS ha [thread, secondi];
  # INSIDE ha, per ogni :ops, le operazioni degli altri thread in quel
  # momento ("file#metodo (stato del thread)").
  CALLS = []
  WAITS = []
  INSIDE = []

  def self.clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def self.thread_name(thread)
    return "main" if thread.equal?(Thread.main)

    thread.name || "thread"
  end

  def self.reset!
    CALLS.clear
    WAITS.clear
    INSIDE.clear
  end

  # Le operazioni del wrapper degli altri thread: il metodo che ha chiamato
  # Guard.run più in alto nella pila, e lo stato del thread (run = pronto,
  # aspetta il GVL; sleep = fermo dentro l'operazione; alla porta = fermo
  # all'ingresso di una Guard.run, anche annidata in un'operazione in corso).
  def self.others_inside
    Thread.list.filter_map do |thread|
      next if thread.equal?(Thread.current)

      trace = thread.backtrace_locations || []
      index = trace.rindex { |l| l.path == GUARD_FILE && l.base_label == "run" }
      from = index && trace[index + 1]
      next unless from

      waiting = trace.any? { |l| l.path == GUARD_FILE && l.base_label == "wait_gate" }
      "#{File.basename(from.path, ".rb")}##{from.base_label} (#{waiting ? "alla porta" : thread.status})"
    end
  end

  # @return [Hash] chiamate senza GVL e con il GVL, e attese all'ingresso per thread
  def self.report
    calls = CALLS.dup
    waits = WAITS.dup.group_by(&:first).transform_values do |list|
      {count: list.size, max_ms: (list.map(&:last).max * 1000).round(2)}
    end
    {free: calls.count(:free), held_busy: calls.count(:busy), held_ops: calls.count(:ops), waits: waits,
     inside: INSIDE.dup.flatten.tally}
  end

  # Sopra i metodi di Notcurses::Guard (prepend sulla sua classe singleton).
  module Measure
    # @return [Thread, nil] il thread dentro una chiamata senza GVL
    def gate_owner = @exclusive

    # La decisione di lib/ si legge all'ingresso del blocco: free true è
    # :free; altrimenti leave_gate chiamata prima del blocco vuol dire che la
    # porta era presa ma un altro thread era dentro (:ops), e il resto è porta
    # occupata o chiamata annidata (:busy). Con il veto (un callback di resize
    # dell'utente) la chiamata non passa dalla porta e non si conta, come con
    # enabled false.
    def exclusive(enabled, veto: nil)
      return super unless enabled && !veto&.call

      Thread.current.thread_variable_set(LEFT, false)
      super do |free|
        why = if free
          :free
        else
          Thread.current.thread_variable_get(LEFT) ? :ops : :busy
        end
        INSIDE << GvlGate.others_inside if why == :ops
        CALLS << why
        yield free
      end
    end

    private

    def leave_gate
      Thread.current.thread_variable_set(LEFT, true)
      super
    end

    def wait_gate
      t0 = GvlGate.clock
      begin
        super
      ensure
        WAITS << [GvlGate.thread_name(Thread.current), GvlGate.clock - t0]
      end
    end
  end
end

Notcurses::Guard.singleton_class.prepend(GvlGate::Measure)
