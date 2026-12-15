# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Operazioni del wrapper in corso nel processo e chiusure fisiche in attesa.
  #
  # Un close di {Context} o {Direct} chiamato mentre un'operazione del
  # wrapper usa i puntatori C (da un gestore +trap+ che poi torna al codice
  # interrotto, o da un altro thread durante una chiamata C senza GVL) segna
  # subito la radice chiusa per le chiamate nuove, ma rinvia lo stop: lo
  # esegue l'ultima operazione che esce, nel suo thread. Lo stesso vale per
  # +ncvisual_destroy+ di un {Visual#close} chiamato dentro un'operazione del
  # thread corrente (un gestore +trap+, vedi {running_here?}), e per quello
  # che l'uscita di un metodo di {Visual} su un visual chiuso durante il
  # metodo esegue dentro la sua operazione o dentro un'altra operazione del
  # thread (ICH-668, ICH-682). Il contatore è unico per il processo perché
  # notcurses ammette un solo contesto.
  #
  # Un oggetto è in coda al massimo una volta ({defer}); un close ripetuto, o
  # l'hook at_exit, rimette in coda una chiusura che un'eccezione asincrona ha
  # tolto dalla coda, e +release_native!+ esegue la chiusura una volta sola.
  #
  # Gli oggetti che il contesto possiede ({Plane#close}, {Plane#family_destroy},
  # {Widget#close}) usano una seconda coda, +@later+ (ICH-540): chiamati da un
  # gestore +trap+ che ha interrotto un'operazione ({deferral} :fiber), mettono
  # in coda la loro forma immediata ({later}, +close_now+ e
  # +family_destroy_now+), che il thread principale esegue all'uscita
  # dell'operazione più esterna del Fiber interrotto (un Enumerator può
  # sospendere un Fiber dentro un'operazione mentre gli altri Fiber del thread
  # ne aprono e chiudono altre). La forma immediata non si rimette in coda,
  # anche se gira dentro un altro gestore. Fino ad allora l'oggetto resta
  # aperto: non c'è uno stato a metà da annullare se l'operazione interrotta
  # distrugge lo stesso oggetto, perché la chiamata rieseguita ricontrolla se
  # l'oggetto è chiuso.
  #
  # Chi non ha l'operazione in corso sulla sua pila non può usare +@later+: un
  # Fiber o un thread creato dal gestore, un gestore a riposo mentre un altro
  # thread è in un'operazione, un thread non principale ({deferral} :idle,
  # ICH-725). La forma immediata va allora nella prima coda come {IdleJob}
  # ({defer_idle}), e gira quando nessuna operazione è in corso nel processo,
  # nel thread la cui uscita svuota le operazioni; fino ad allora l'oggetto
  # resta aperto. Un IdleJob aspetta le chiamate di +@later+ ancora in attesa,
  # resta in coda finché non ha finito, e il suo errore è un avviso.
  #
  # Nessun lock. Ogni aggiornamento è una sola chiamata C (+<<+ e +pop+ di un
  # Array per le operazioni in corso, +[]=+ e +shift+ di un Hash per identità
  # per la coda), che né un gestore trap né un cambio di thread interrompono a
  # metà: con un intero e <tt>+= 1</tt>, su Ruby 3.1 un aggiornamento si
  # perdeva fra il thread principale e il lettore di un {Subprocess} fermato
  # con Thread#kill. Chi chiude scrive lo stato di chiusura e la coda prima di
  # leggere le operazioni in corso; chi esce toglie la sua prima di leggere la
  # coda: almeno uno dei due vede l'altro, e +shift+ dà ogni voce della coda a
  # uno solo.
  #
  # == Porta esclusiva (ICH-609)
  #
  # Due chiamate C del wrapper non si sovrappongono perché tengono il GVL.
  # Una chiamata che lo rilascia per aspettare il terminale (la scrittura del
  # frame) passa da {exclusive}: rilascia il GVL solo se nessun altro thread è
  # dentro un'operazione del wrapper, e intanto chi entra in {run} da un altro
  # thread aspetta all'ingresso. Le operazioni che tengono il GVL si alternano
  # come prima: il wrapper non serializza i metodi.
  #
  # Stato, accanto alle operazioni e alla coda:
  # - +@gate+: un Mutex preso solo con +try_lock+. Dice chi può scrivere
  #   +@exclusive+; nessuno lo aspetta, quindi una porta occupata fa tenere il
  #   GVL alla chiamata, non ferma nessuno.
  # - +@exclusive+: il Thread dentro una chiamata senza GVL, o nil. Lo legge
  #   ogni {run}: è l'unico costo sul percorso veloce.
  # - +@waiting+: un elemento per ogni thread fermo all'ingresso.
  # - +@handing+: un elemento per ogni thread che, alla fine della sua
  #   chiamata senza GVL, cede il GVL a chi aspetta (+hand_off+). La sua
  #   operazione resta in +@ops+, perché continua dopo (una scrittura per EGC
  #   usa ancora il puntatore del piano), ma chi prende la porta non la
  #   conta (review della PR #51).
  #
  # Protocollo, con gli stessi passi indivisibili del contatore. Chi entra in
  # {run} scrive la sua operazione, poi legge +@exclusive+: se è di un altro
  # thread toglie la sua operazione, aspetta e ricomincia. Chi vuole
  # l'esclusiva è già dentro una {run}: prende +@gate+, scrive +@exclusive+,
  # poi conta le operazioni; con la sola sua rilascia il GVL, altrimenti
  # libera la porta e tiene il GVL. Almeno uno dei due vede l'altro: mentre
  # un thread è nel C senza GVL nessun altro thread è nel corpo di una {run}.
  #
  # Il proprietario è il Thread, non il Fiber: un callback interno del
  # wrapper (:marginalized, :placewithin) chiamato dal C dentro la chiamata
  # esclusiva rientra in {run} dallo stesso thread e passa, anche su Ruby
  # 3.1, dove {Util.blocking} lo esegue in un Fiber nuovo. Un callback
  # dell'utente non gira mai a porta chiusa (veto di {exclusive}): potrebbe
  # aspettare un altro thread che usa il wrapper. Chi
  # aspetta usa +sleep+, che funziona anche in un gestore +trap+ (Mutex#lock
  # lì solleva ThreadError), e non è un'operazione in corso: non impedisce
  # l'esclusiva del render successivo e non rinvia la chiusura del contesto,
  # salvo il thread che aspetta dentro +hand_off+: la sua operazione resta in
  # corso e rinvia la chiusura (+@handing+).
  # Un figlio creato con +fork+ (Process._fork) riparte con la porta vuota: il
  # thread che la teneva nel figlio non esiste.
  #
  # Le misure sono in benchmark/gvl/ (studio ICH-602): run.rb per le pause
  # degli altri thread, facts.rb con i contatori di gate.rb per la porta.
  #
  # @api private
  module Guard
    # Ogni quanti secondi chi aspetta all'ingresso rilegge la porta.
    WAIT_STEP_S = 0.0002
    # Per quanti secondi al più il thread esclusivo, alla fine della
    # chiamata, cede il GVL a chi ha aspettato: senza, in un ciclo di render
    # stretto chi aspetta non entra mai.
    HAND_OFF_S = 0.002
    HAND_OFF_STEP_S = 0.0001
    # Chiave locale al Fiber (Thread#[]): nel Fiber bloccante nuovo di
    # {blocking} (Ruby 3.1 con uno scheduler) il Fiber dell'operazione, la
    # cui run non è sulla pila del Fiber nuovo.
    OP_FIBER = :notcurses_guard_op_fiber
    private_constant :WAIT_STEP_S, :HAND_OFF_S, :HAND_OFF_STEP_S, :OP_FIBER

    # rubocop:disable ThreadSafety/ClassInstanceVariable, ThreadSafety/MutableClassInstanceVariable -- stato del
    # processo, aggiornato senza punti di interruzione
    @ops = [] # un elemento per operazione in corso
    @pending = {}.compare_by_identity # chiusure in coda, in ordine di arrivo: oggetto => true
    @gate = Mutex.new
    @exclusive = nil
    @waiting = [] # un elemento per thread fermo all'ingresso
    @handing = [] # un elemento per thread dentro hand_off: la sua operazione continua dopo
    @later = [] # [Fiber, chiamata] rinviate da un gestore trap del thread principale (ICH-540)

    # Chiusura di un oggetto del contesto rinviata a quando nessuna operazione
    # è in corso nel processo ({defer_idle}, ICH-725). Il lavoro è la forma
    # immediata della chiusura (+close_now+, +family_destroy_now+), che
    # ricontrolla da sé se l'oggetto è già chiuso. Chi lo esegue non è chi ha
    # chiesto la chiusura: un errore del wrapper diventa un avviso e non esce
    # dall'operazione, estranea, che svuota la coda.
    class IdleJob
      # L'ultima chiamata di {Guard.later} in coda al momento della richiesta
      # (o nil): il lavoro aspetta solo le chiamate chieste prima di lui.
      # @return [Array, nil]
      attr_accessor :after

      def initialize(&job)
        @job = job
        @claims = [] # richieste di esecuzione: esegue solo la prima
      end

      # Esegue il lavoro e lo toglie dalla coda. Con un'eccezione asincrona
      # il lavoro resta in coda, per l'uscita dell'operazione successiva: il
      # lavoro ricontrolla se l'oggetto è già chiuso. Ogni richiesta toglie
      # la sua voce da +@claims+ con una sola chiamata C, la prima
      # dell'ensure: un'eccezione asincrona, che arriva al ritorno di una
      # chiamata C, non lascia il lavoro intestato a un'esecuzione finita.
      #
      # @return [Boolean] false se un altro thread lo sta eseguendo
      # @raise [Exception] un'eccezione asincrona arrivata durante il lavoro
      def release_native!
        claim = Object.new
        done = false
        begin
          @claims << claim
          return false unless @claims.first.equal?(claim)

          begin
            @job.call
          rescue ClosedError
            nil
          rescue Error => e
            warn "notcurses: chiusura rinviata fallita: #{e.message} (#{e.class})"
          end
          done = true
        ensure
          @claims.delete(claim)
          Guard.forget(self) if done
        end
        true
      end
    end

    class << self
      # @return [Integer] operazioni del wrapper in corso
      def busy = @ops.size

      # Esegue il blocco come operazione in corso: una chiusura richiesta
      # durante il blocco avviene alla sua uscita (o a quella dell'ultima
      # operazione ancora in corso). Se un altro thread è in una chiamata
      # senza GVL ({exclusive}), prima aspetta che finisca. All'uscita
      # dell'operazione più esterna del thread principale esegue le chiamate
      # rinviate con {later}.
      #
      # @return [Object] il valore del blocco
      # @raise [Exception] l'eccezione del blocco, oppure l'errore della
      #   chiusura o della chiamata rinviata eseguita all'uscita
      def run
        @ops << true
        counted = true
        begin
          while (owner = @exclusive) && !owner.equal?(Thread.current)
            # chi aspetta non è un'operazione in corso: come all'uscita, prima toglie la sua, poi legge la coda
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
          resume(failed) unless @later.empty?
        end
      end

      # Esegue il blocco, da dentro una {run} del thread, e gli dice se la
      # chiamata C può rilasciare il GVL. Con enabled il blocco gira dentro
      # {Util.blocking} e <tt>Thread.handle_interrupt(Object => :never)</tt>:
      # un'eccezione asincrona (Thread#raise, Timeout) arriva alla sua uscita,
      # dopo il valore di ritorno del C; senza, arriverebbe dentro ruby-ffi al
      # ritorno del C e il valore si perderebbe. Annidata in un'altra
      # operazione dello stesso thread, con la porta occupata o con un altro
      # thread dentro il wrapper, free è false: la chiamata tiene il GVL. Su
      # Ruby 3.1 con uno scheduler il blocco gira in un Fiber nuovo, che
      # segna il Fiber dell'operazione per {running_here?} e {later}.
      #
      # La porta si chiude solo attorno a una chiamata C che non può chiamare
      # un callback Ruby dell'utente: un callback che aspetta un altro thread
      # che usa il wrapper resterebbe fermo per sempre (review della PR #50).
      # veto dice se la chiamata può farlo; si legge prima della porta e di
      # nuovo a porta chiusa, dopo il conteggio: chi registra un callback lo fa
      # dentro una {run}, quindi o è ancora dentro (free false) o il veto è già
      # vero.
      #
      # @param enabled [Boolean] false = free è false e il blocco gira come
      #   prima (Context.new con release_gvl: false)
      # @param veto [#call, nil] true = la chiamata C può chiamare un callback
      #   Ruby dell'utente: free è false
      # @yieldparam free [Boolean] true = nessun altro thread è dentro il
      #   wrapper, e nessuno entra finché il blocco non torna
      # @return [Object] il valore del blocco
      # @raise [Exception] l'eccezione del blocco
      def exclusive(enabled, veto: nil)
        return yield false unless enabled && !veto&.call

        blocking do
          Thread.handle_interrupt(Object => :never) do
            nested = @gate.owned? # annidata nello stesso Fiber: la porta è già di questo thread
            free = false
            begin
              if !nested && @gate.try_lock
                @exclusive = Thread.current # prima il flag…
                # …poi le operazioni in corso (solo la mia, oltre a chi cede la porta) e il veto
                free = @ops.size - @handing.size == 1 && !veto&.call
                leave_gate unless free
              end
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

      # {Util.blocking} per il codice che gira dentro un'operazione del
      # thread: la chiamata C di {exclusive} e i callback chiamati dal C
      # ({Util.guard}). Su Ruby 3.1 con uno scheduler la run dell'operazione
      # non è sulla pila del Fiber bloccante nuovo: il blocco scrive per primo
      # il Fiber dell'operazione in OP_FIBER, letto da {running_here?} e
      # {later}. Il ciclo di EventLoop, fuori dalle operazioni, usa
      # {Util.blocking}.
      #
      # @return [Object] il valore del blocco
      # @raise [Exception] l'eccezione del blocco
      def blocking
        op_fiber = Fiber.current
        Util.blocking do
          Thread.current[OP_FIBER] = op_fiber unless Fiber.current.equal?(op_fiber) # per primo: vedi OP_FIBER
          yield
        end
      end

      # Mette in coda la chiusura fisica di obj (+release_native!+). Il
      # chiamante ha già segnato obj chiuso per le chiamate nuove. Un oggetto
      # già in coda non entra una seconda volta: l'uscita di ogni metodo su un
      # visual chiuso e non ancora distrutto chiede di nuovo la chiusura
      # (ICH-682). Controllo e inserimento sono una sola chiamata C: un
      # gestore +trap+ non gira fra i due.
      #
      # @param obj [Context, Direct, Visual]
      # @return [nil]
      def defer(obj)
        @pending[obj] = true
        nil
      end

      # true se il thread corrente è dentro un'operazione del wrapper: per
      # esempio un gestore +trap+ che ha interrotto {run}. Legge la pila del
      # Fiber, quindi costa solo a chi lo chiama ({Visual#close} e l'uscita di
      # un metodo di {Visual} su un visual chiuso); nel Fiber nuovo di
      # {blocking} su Ruby 3.1 legge il segno di blocking. Un
      # gestore +trap+ che gira nell'+ensure+ di una {run}, dopo che ha tolto
      # la sua operazione, vede ancora il suo frame: la risposta può essere
      # vera, e la chiusura va in coda fino all'uscita dell'ultima operazione
      # del processo (finestra ammessa, come le altre dei gestori +trap+).
      #
      # @param own [Integer] {run} del chiamante che non contano: per esempio
      #   1 per l'uscita di {Visual#stream}, che apre la sua {run} subito
      #   prima di occupare il visual (ICH-668)
      # @return [Boolean]
      def running_here?(own: 0)
        return false if @ops.size <= own
        return true if Thread.current[OP_FIBER]

        caller_locations.count { |l| l.path == __FILE__ && l.base_label == "run" } > own
      end

      # Come deve chiudere un oggetto del contesto chi chiama adesso
      # ({Plane#close}, {Plane#family_destroy}, {Widget#close}):
      # - nil: subito. Nessuna operazione in corso, oppure il thread
      #   principale fuori dai gestori +trap+ (anche dentro un'operazione), o
      #   un thread non principale con le sole sue operazioni in corso.
      # - :fiber: il chiamante è un gestore +trap+ con l'operazione interrotta
      #   sulla sua pila ({running_here?}): la chiusura va in {later} (ICH-540).
      #   Vale anche in un gestore a riposo dentro un'operazione aperta dal
      #   gestore stesso: per questo il wrapper che chiude un oggetto dentro
      #   una sua operazione usa la chiusura immediata (+close_now+; per
      #   esempio +drop_planes+ chiude i widget prima di distruggerne i piani).
      # - :idle: c'è un'operazione in corso che non è sulla pila del
      #   chiamante, e il chiamante è in un gestore +trap+ (un Fiber nuovo
      #   creato dal gestore, o un gestore a riposo mentre un altro thread è
      #   in un'operazione) o in un thread non principale (anche quello creato
      #   da un gestore): la chiusura va in {defer_idle} (ICH-725).
      #
      # Ruby non dice se si è in un trap: lì Mutex#synchronize solleva
      # ThreadError, anche su un Mutex nuovo (comportamento provato da Ruby
      # 3.1 a 4.0, non documentato). La risposta segue il Fiber: un Fiber
      # creato fuori dal gestore e ripreso dentro il gestore non risulta in un
      # trap, e chiude subito (limite ammesso, nello YARD di {Plane#close}).
      #
      # @return [Symbol, nil]
      def deferral
        return nil if @ops.empty?

        if Thread.current.equal?(Thread.main)
          begin
            return Mutex.new.synchronize { nil }
          rescue ThreadError
            return running_here? ? :fiber : :idle
          end
        end
        return nil if Thread.current[OP_FIBER] # Fiber bloccante di Ruby 3.1: dentro un'operazione di questo thread

        own = caller_locations.count { |l| l.path == __FILE__ && l.base_label == "run" }
        (@ops.size > own) ? :idle : nil
      end

      # Mette in coda la chiusura di un oggetto del contesto, eseguita quando
      # nessuna operazione è in corso nel processo, dal thread la cui uscita
      # svuota le operazioni (ICH-725). Non entra in {run}: un thread creato
      # da un gestore +trap+ durante una chiamata senza GVL del thread
      # principale aspetterebbe lì la porta, con il principale fermo nel join.
      # Lo stesso lavoro non entra due volte (vedi {defer}).
      #
      # @param job [IdleJob] sempre lo stesso per la stessa chiusura
      # @return [nil]
      # @raise [Exception] un'eccezione asincrona arrivata durante la
      #   chiusura, se nessuna operazione è in corso
      def defer_idle(job)
        # una richiesta ripetuta tiene il posto della prima, ancora in coda
        job.after = @later.last unless @pending.key?(job)
        @pending[job] = true
        settle_if_idle
      end

      # Toglie dalla coda un lavoro eseguito.
      #
      # @param job [IdleJob]
      # @return [nil]
      def forget(job)
        @pending.delete(job)
        nil
      end

      # Mette in coda una chiamata che il thread principale esegue
      # all'uscita dell'operazione più esterna del Fiber corrente, cioè di
      # quello interrotto dal gestore (vedi {deferral}). La chiamata
      # ricontrolla da sé se l'oggetto è già chiuso.
      #
      # @return [nil]
      def later(&job)
        @later << [Thread.current[OP_FIBER] || Fiber.current, job]
        nil
      end

      # Esegue le chiusure in coda se nessuna operazione è in corso.
      #
      # @return [nil]
      # @raise [Exception] l'errore di una chiusura
      def settle_if_idle
        settle(nil) if @ops.empty? && !@pending.empty?
        nil
      end

      # Nel figlio di un fork: la porta torna vuota. Il thread che la teneva
      # nel padre nel figlio non esiste, e ogni {run} lo aspetterebbe per
      # sempre.
      #
      # @return [nil]
      def reset_gate_after_fork
        @gate = Mutex.new
        @exclusive = nil
        @waiting = []
        @handing = []
        nil
      end

      private

      def leave_gate
        @exclusive = nil # per primo: chi aspetta legge solo questo
        @gate.unlock
      end

      # Aspetta la fine della chiamata senza GVL di un altro thread. sleep e
      # non Mutex#lock: vale anche in un gestore trap.
      def wait_gate
        @waiting << true
        begin
          sleep WAIT_STEP_S while (owner = @exclusive) && !owner.equal?(Thread.current)
        ensure
          @waiting.pop
        end
      end

      # Cede il GVL finché chi ha aspettato all'ingresso è entrato, al più
      # HAND_OFF_S. Intanto l'operazione di questo thread è in +@handing+ (il
      # C è già tornato), che {exclusive} non conta: chi entra può avere a sua
      # volta l'esclusiva, per esempio il blocco di un FdPlane che fa un
      # render. Poi esce da +@handing+ e aspetta, di nuovo in +@handing+, se
      # nel frattempo un altro thread è in una chiamata senza GVL.
      # L'operazione resta in +@ops+, quindi nessuna chiusura rinviata avviene:
      # l'operazione continua dopo la chiamata, e una scrittura per EGC usa
      # ancora il puntatore (review della PR #51).
      #
      # Un'eccezione che la maschera di {exclusive} non rinvia (un gestore
      # trap che solleva, l'Interrupt di un segnale su Ruby 3.1-3.3) arriva
      # dopo una chiamata C qualsiasi: il flag handing cambia subito prima di
      # ogni scrittura di +@handing+, quindi l'ensure toglie l'elemento solo se
      # c'è (review della PR #51).
      def hand_off
        handing = false
        begin
          handing = true # il flag subito prima della chiamata C: un'eccezione arriva solo dopo
          @handing << true
          limit = Util.monotonic + HAND_OFF_S
          sleep HAND_OFF_STEP_S until @waiting.empty? || Util.monotonic > limit
          loop do
            handing = false
            @handing.pop # prima di leggere la porta: chi la prende dopo conta questa operazione
            break unless (owner = @exclusive) && !owner.equal?(Thread.current)

            handing = true
            @handing << true
            wait_gate
          end
        ensure
          @handing.pop if handing
        end
      end

      # Con failed (un'eccezione già in volo dal blocco) l'errore di una
      # chiusura diventa un avviso: non sostituisce quella eccezione.
      #
      # Un {IdleJob} resta in coda finché non ha finito, e si toglie da sé:
      # un'eccezione asincrona arrivata prima o durante la chiusura non perde
      # la richiesta. Se un altro thread lo sta eseguendo il giro si ferma.
      def settle(failed)
        while @ops.empty? && (obj = ready)
          begin
            if obj.is_a?(IdleJob)
              break unless obj.release_native!
            elsif @pending.delete(obj) # delete: una sola esecuzione per oggetto
              obj.release_native!
            end
          rescue Exception => e # rubocop:disable Lint/RescueException
            raise unless failed

            warn "notcurses: chiusura rinviata fallita: #{e.message} (#{e.class})"
            break
          end
        end
      end

      # La prossima chiusura di +@pending+ da eseguire. Un {IdleJob} aspetta
      # le chiamate di {later} chieste prima di lui e ancora in coda
      # ({IdleJob#after}): le due code rispettano l'ordine delle richieste
      # dello stesso gestore, per esempio il close di un widget e il
      # family_destroy del suo antenato, in tutti e due i versi. Vale se
      # nessun altro thread è dentro un'operazione: altrimenti gli {IdleJob}
      # aspettano quel thread e le chiamate di {later} no, anche quelle
      # chieste dopo (limite nello YARD di {Plane#family_destroy}). +keys+ è una
      # copia: un gestore +trap+ può scrivere la coda durante la ricerca.
      def ready
        return @pending.first&.first if @later.empty?

        @pending.keys.find { |obj| !obj.is_a?(IdleJob) || !@later.include?(obj.after) }
      end

      # Le chiamate di {later}, solo nel thread principale all'uscita
      # dell'operazione più esterna del loro Fiber: dentro un'operazione
      # annidata (anche la chiamata rieseguita, che apre la sua) o in un
      # gestore che ha interrotto un'operazione, sulla pila c'è un'altra run.
      # Davanti alla chiamata di un altro Fiber ancora vivo si ferma: la sua
      # operazione può essere sospesa (un Enumerator), e le chiamate dopo
      # aspettano con lei, nell'ordine della coda. La chiamata
      # esce dalla coda dopo l'esecuzione: un'eccezione asincrona fra le due
      # la fa rieseguire, e la chiamata ricontrolla se l'oggetto è chiuso;
      # un'eccezione asincrona durante la chiamata la toglie dalla coda come
      # un suo errore. Un ClosedError vuol dire che l'oggetto è già chiuso.
      # Un errore non ferma le chiamate dopo: esce alla fine, e gli errori
      # successivi diventano avvisi, come tutti con failed (un'eccezione già
      # in volo) e come in settle. Dopo ogni chiamata girano gli {IdleJob}
      # che la aspettavano ({ready}), prima della chiamata successiva.
      def resume(failed)
        # prima della pila, che costa: la chiamata in testa di un Fiber sospeso può restarci a lungo
        return unless Thread.current.equal?(Thread.main) && runnable?(@later.first)

        # su Ruby 3.1-3.3, con un'eccezione in volo, l'ensure di run ha un frame suo ("ensure in run")
        runs = caller_locations.count do |l|
          l.path == __FILE__ && l.base_label == "run" && !l.label.start_with?("ensure in ", "rescue in ")
        end
        return if runs > 1

        error = nil
        while runnable?(entry = @later.first)
          job = entry.last
          begin
            job.call
          rescue ClosedError
            nil
          rescue Exception => e # rubocop:disable Lint/RescueException
            if failed || error
              warn "notcurses: chiusura rinviata fallita: #{e.message} (#{e.class})"
            else
              error = e
            end
          end
          @later.shift
          # gli IdleJob che aspettavano questa chiamata, prima della successiva e anche se la chiamata ha
          # sollevato: l'errore è quello registrato qui, non $!, che dentro un rescue di chi chiama è
          # un'eccezione già gestita
          settle(failed || error) if @ops.empty? && !@pending.empty?
        end
        raise error if error
      end

      # true se la chiamata in coda (una voce [Fiber, chiamata] di {later})
      # può girare nel Fiber corrente: è sua, o il suo Fiber è finito.
      def runnable?(entry)
        return false unless entry

        fiber = entry.first
        fiber.equal?(Fiber.current) || !fiber.alive?
      end
    end
    # rubocop:enable ThreadSafety/ClassInstanceVariable, ThreadSafety/MutableClassInstanceVariable
  end

  # Nel figlio di ogni fork (Process._fork, Ruby >= 3.1) azzera la porta di
  # {Guard}. Process.daemon non passa da Process._fork, ma con un contesto
  # aperto solleva un errore prima del fork (DaemonGuard in context.rb).
  # @api private
  module GuardForkReset
    # @return [Integer] il valore di Process._fork (0 nel figlio, il pid del
    #   figlio nel padre)
    def _fork
      pid = super
      Guard.reset_gate_after_fork if pid.zero?
      pid
    end
  end
  private_constant :GuardForkReset
  Process.singleton_class.prepend(GuardForkReset)
end
