# Generated from notcurses 3.0.17
# Source: notcurses/src/lib/render.c
# frozen_string_literal: true

# Prototipo della «porta esclusiva» (P6) dello studio ICH-602, applicato al
# wrapper con dei prepend. Serve a benchmark/gvl/facts.rb (fatto 14): non è
# il codice della issue di implementazione, che metterà le stesse righe in
# lib/notcurses/guard.rb e in lib/notcurses/context.rb.
#
#   require "notcurses"
#   require_relative "gate" # prima di aprire il contesto
#
# Che cosa cambia nel processo che lo carica:
# - Notcurses::FFI ha due funzioni gemelle con blocking: true (rilasciano il
#   GVL): ncpile_rasterize_nogvl e notcurses_refresh_nogvl. Le funzioni di
#   lib/ restano com'erano, e tengono il GVL.
# - Notcurses::Guard.run aspetta all'ingresso finché un altro thread è in una
#   chiamata senza GVL.
# - Notcurses::Guard.exclusive decide se una chiamata può rilasciare il GVL.
# - Context#render e Context#refresh passano da Guard.exclusive.
#
# Il problema. Oggi due chiamate C del wrapper non si sovrappongono perché
# tengono il GVL. Una chiamata che lo rilascia per aspettare il terminale
# (ncpile_rasterize, notcurses_refresh) gira insieme al Ruby degli altri
# thread: se uno di loro chiama notcurses, il C legge e scrive la stessa pila
# da due thread (fatto 1). La porta rimette l'invariante «una chiamata senza
# GVL non gira insieme a un'altra chiamata C del wrapper» senza serializzare i
# metodi: le operazioni che tengono il GVL si alternano come oggi.
#
# Stato, accanto a @ops e @pending di Guard:
# - @gate: Mutex preso solo con try_lock, mai con lock. Dice chi può scrivere
#   @exclusive. Nessuno lo aspetta: una porta rimasta chiusa per errore fa
#   tenere il GVL ai render successivi, non ferma nessuno.
# - @exclusive: il Thread dentro una chiamata senza GVL, o nil. Lo legge ogni
#   Guard.run: è l'unico costo sul percorso veloce.
# - @waiting: un elemento per ogni thread fermo all'ingresso.
#
# Protocollo. Ogni passo è una sola chiamata C di Ruby (<<, pop, size, la
# lettura o la scrittura di una variabile), che un cambio di thread non
# divide.
# - Chi entra in Guard.run scrive la sua operazione in @ops, poi legge
#   @exclusive. Se è un altro thread toglie la sua operazione, aspetta che
#   @exclusive torni nil (sleep a intervalli: funziona anche in un gestore
#   trap, dove Mutex#lock solleva ThreadError) e ricomincia.
# - Chi vuole l'esclusiva è già dentro una Guard.run. Prende @gate, scrive
#   @exclusive, poi legge @ops: con la sola sua operazione (@ops.size == 1)
#   rilascia il GVL; altrimenti azzera @exclusive, lascia @gate e tiene il
#   GVL, come oggi.
#
# Invarianti.
# 1. Mentre un thread è nel C senza GVL nessun altro thread è nel corpo di
#    una Guard.run. Chi è entrato prima della lettura di @ops è stato contato,
#    e l'esclusiva non parte. Chi entra dopo scrive la sua operazione e poi
#    legge @exclusive, che è stato scritto prima di quella lettura: aspetta.
#    Almeno uno dei due vede l'altro.
# 2. Solo chi tiene @gate scrive @exclusive: due thread che decidono insieme
#    non si cancellano il flag a vicenda.
# 3. Il proprietario è il Thread, non il Fiber: un callback chiamato dal C
#    dentro la chiamata esclusiva rientra in Guard.run dallo stesso thread e
#    passa, anche su Ruby 3.1, dove Util.blocking lo esegue in un Fiber nuovo.
# 4. Chi aspetta non è un'operazione in corso: non impedisce l'esclusiva del
#    render successivo e non rinvia la chiusura del contesto. Alla fine di una
#    chiamata esclusiva il thread cede il GVL finché chi ha aspettato è
#    entrato (al più HAND_OFF_S): senza, in un ciclo di render stretto chi
#    aspetta non entra mai. Mentre cede non è contato nemmeno lui (il suo C è
#    tornato), e poi rientra con il protocollo dell'ingresso: così chi è
#    entrato può avere l'esclusiva a sua volta.
# 5. Mai peggio di oggi: annidata (callback, blocco dentro un'altra
#    operazione), con @gate occupato o con un altro thread dentro, la chiamata
#    tiene il GVL.
#
# La sezione esclusiva gira dentro Thread.handle_interrupt(Object => :never):
# un'eccezione asincrona arriva alla sua uscita, dopo il valore di ritorno e
# dopo raise_callback_errors! (senza, arriva dentro ruby-ffi al ritorno del C:
# fatto 3). E dentro Util.blocking: sotto un Fiber scheduler il Fiber non si
# sospende con la porta in mano.
#
# Fuori dal prototipo: Plane#render_pile, Plane#scrollup, Visual#stream (il
# suo frame è annidato e tiene il GVL), Direct. E il fork: un figlio creato da
# un altro thread durante una chiamata esclusiva eredita @exclusive (un thread
# che nel figlio non esiste) e @gate chiuso, quindi ogni Guard.run del figlio
# aspetta per sempre. Il codice finale azzera la porta nell'hook di _fork, o
# smette di aspettare se il thread proprietario non è vivo.

require "notcurses"

module Notcurses
  module FFI
    attach_function :ncpile_rasterize_nogvl, :ncpile_rasterize, [:pointer], :int, blocking: true
    attach_function :notcurses_refresh_nogvl, :notcurses_refresh, [:pointer, :pointer, :pointer], :int, blocking: true
  end
end

module GvlGate
  WAIT_STEP_S = 0.0002 # ogni quanto chi aspetta alla porta rilegge @exclusive
  HAND_OFF_S = 0.002 # quanto al più il thread esclusivo cede il GVL a chi ha aspettato
  HAND_OFF_STEP_S = 0.0001
  FILE = __FILE__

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
      index = trace.rindex { |l| l.path == FILE && l.base_label == "run" }
      from = index && trace[index + 1]
      next unless from

      waiting = trace.any? { |l| l.path == FILE && l.base_label == "wait_gate" }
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

  # Al posto dei metodi di Notcurses::Guard (prepend sulla sua classe
  # singleton): run è quello di lib/notcurses/guard.rb più l'attesa
  # all'ingresso.
  module Run
    # @return [Thread, nil] il thread dentro una chiamata senza GVL
    def gate_owner = @exclusive

    def run
      @ops << true
      counted = true
      begin
        while (owner = @exclusive) && !owner.equal?(Thread.current)
          # non è un'operazione in corso mentre aspetta (invariante 4). Come all'uscita: prima toglie la sua,
          # poi legge la coda delle chiusure
          counted = false # rubocop:disable Lint/UselessAssignment -- letto dall'ensure se un'eccezione arriva qui
          @ops.pop
          settle(nil) if @ops.empty? && !@pending.empty?
          wait_gate
          @ops << true
          counted = true
        end
        yield
      rescue Exception => e # rubocop:disable Lint/RescueException
        failed = e
        raise
      ensure
        if counted # una sola volta per chiamata, anche se l'ensure gira di nuovo
          counted = false # rubocop:disable Lint/UselessAssignment -- letto da un ensure rieseguito
          @ops.pop
          settle(failed) if @ops.empty? && !@pending.empty?
        end
      end
    end

    # Esegue il blocco, da dentro una sola Guard.run del thread, e gli dice
    # se la chiamata C può rilasciare il GVL.
    #
    # @yieldparam free [Boolean] true = nessun altro thread è dentro il
    #   wrapper, e nessuno entra finché il blocco non torna
    # @return [Object] il valore del blocco
    def exclusive
      Thread.handle_interrupt(Object => :never) do
        Notcurses::Util.blocking do
          nested = @gate.owned? # chiamata annidata nello stesso Fiber: la porta è già di questo thread
          free = false
          why = :busy
          begin
            if !nested && @gate.try_lock
              @exclusive = Thread.current # prima il flag…
              free = @ops.size == 1 # …poi le operazioni in corso: solo la mia
              why = free ? :free : :ops
              INSIDE << GvlGate.others_inside unless free
              leave_gate unless free
            end
            CALLS << why
            yield free
          ensure
            # sullo stato, non su free: un'eccezione arrivata dopo try_lock non lascia la porta chiusa
            if !nested && @gate.owned?
              leave_gate
              hand_off unless @waiting.empty?
            end
          end
        end
      end
    end

    # Come in lib/notcurses/guard.rb, con il file di questo run.
    def running_here?
      !@ops.empty? && caller_locations.any? { |l| l.path == FILE && l.base_label == "run" }
    end

    private

    def leave_gate
      @exclusive = nil # per primo: chi aspetta legge solo questo
      @gate.unlock
    end

    # Aspetta la fine della chiamata senza GVL di un altro thread. sleep e
    # non Mutex#lock: vale anche in un gestore trap, e non resta fermo su una
    # porta rimasta chiusa.
    def wait_gate
      me = Thread.current
      t0 = GvlGate.clock
      @waiting << true
      begin
        sleep WAIT_STEP_S while (owner = @exclusive) && !owner.equal?(me)
      ensure
        @waiting.pop
        WAITS << [GvlGate.thread_name(me), GvlGate.clock - t0]
      end
    end

    # Cede il GVL finché chi ha aspettato alla porta è entrato. Mentre cede,
    # l'operazione di questo thread non è in corso (il C è già tornato): chi
    # entra può avere a sua volta l'esclusiva, per esempio il blocco di un
    # FdPlane che fa un render. Poi rientra come ogni operazione, e aspetta se
    # nel frattempo un altro thread è in una chiamata senza GVL.
    def hand_off
      @ops.pop
      begin
        limit = GvlGate.clock + HAND_OFF_S
        sleep HAND_OFF_STEP_S until @waiting.empty? || GvlGate.clock > limit
      ensure
        @ops << true
        while (owner = @exclusive) && !owner.equal?(Thread.current)
          @ops.pop
          wait_gate
          @ops << true
        end
      end
    end
  end

  # Al posto di Context#render e Context#refresh (prepend su Context).
  module Render
    # notcurses_render in due metà: ncpile_render con il GVL (tocca i piani e
    # chiama i callback di resize), ncpile_rasterize senza GVL se la porta è
    # libera. Tutte e due dentro la sezione esclusiva: fra le due nessun
    # altro thread scrive sui piani.
    def render
      Notcurses::Guard.run do
        stdn = Notcurses::FFI.notcurses_stdplane(to_ptr)
        rc = Notcurses::Guard.exclusive do |free|
          r = Notcurses::FFI.ncpile_render(stdn)
          if r.zero?
            r = free ? Notcurses::FFI.ncpile_rasterize_nogvl(stdn) : Notcurses::FFI.ncpile_rasterize(stdn)
          end
          raise_callback_errors!
          r.zero? ? 0 : -1
        end
        Notcurses::Util.check!(rc, Notcurses::RenderError, "notcurses_render")
        self
      end
    end

    def refresh
      Notcurses::Guard.run do
        ptr = to_ptr
        rows = ::FFI::MemoryPointer.new(:uint)
        cols = ::FFI::MemoryPointer.new(:uint)
        rc = Notcurses::Guard.exclusive do |free|
          r = if free
            Notcurses::FFI.notcurses_refresh_nogvl(ptr, rows, cols)
          else
            Notcurses::FFI.notcurses_refresh(ptr, rows, cols)
          end
          raise_callback_errors!
          r
        end
        Notcurses::Util.check!(rc, Notcurses::RenderError, "notcurses_refresh")
        [rows.read_uint, cols.read_uint]
      end
    end
  end
end

Notcurses::Guard.instance_variable_set(:@gate, Mutex.new)
Notcurses::Guard.instance_variable_set(:@exclusive, nil)
Notcurses::Guard.instance_variable_set(:@waiting, [])
Notcurses::Guard.singleton_class.prepend(GvlGate::Run)
Notcurses::Context.prepend(GvlGate::Render)
