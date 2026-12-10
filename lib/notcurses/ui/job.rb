# Generated from notcurses 3.0.17
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module UI
    # Job di {EventLoop#background} (ICH-608): un calcolo che gira in un
    # Ractor, mentre il ciclo continua a consegnare eventi. Il risultato
    # arriva al blocco di background nel thread del ciclo, tramite la coda
    # di {EventLoop#post} ({EventLoop#post_result}: anche con la coda piena).
    #
    # Il job finisce in tre modi: consegna il risultato, solleva
    # un'eccezione (vedi {EventLoop#background}), oppure riceve {#cancel}.
    # Dopo {#cancel} non arrivano né il blocco né on_error:, anche se il
    # risultato è già in coda. Un Ractor non si può fermare da fuori: il
    # calcolo si ferma solo se il job controlla {Job.cancelled?}; altrimenti
    # gira fino alla fine, o fino all'uscita del processo.
    #
    # La cancellazione è un byte di memoria nativa: {#cancel} lo scrive nel
    # Ractor principale, e {Job.cancelled?} lo legge nel Ractor del job, con
    # un puntatore in sola lettura. Il Ractor del job non ha altri thread:
    # finisce appena il job restituisce il risultato, e non ritarda l'uscita
    # del processo.
    #
    # Il risultato è il valore finale del Ractor del job, e passa al Ractor
    # principale senza copia (ICH-619). Un thread per processo lo consegna:
    # il job scrive il suo id in un pipe, e il thread prende il valore finale
    # con take (Ruby 3.x) o value (Ruby 4.0).
    #
    # Thread: {#cancel} e {#cancelled?} da qualsiasi thread, non da un
    # gestore +trap+ (usano un Mutex).
    #
    # @example Un job che si ferma dopo cancel
    #   module Primes
    #     def self.call(limit)
    #       (2..limit).select do |n|
    #         return nil if Notcurses::UI::Job.cancelled?
    #
    #         (2..Integer.sqrt(n)).none? { |d| (n % d).zero? }
    #       end
    #     end
    #   end
    #
    #   job = app.background(Primes, 2_000_000) { |primes| label.text = "#{primes.size} primi" }
    #   app.on_key("c") { job.cancel }
    class Job
      # Chiave della memoria locale del Ractor del job: il puntatore al byte
      # della cancellazione.
      FLAG_KEY = :notcurses_ui_job_flag

      # Corpo di ogni Ractor. Ractor.new isola il blocco: niente variabili
      # esterne. Il rescue tiene l'eccezione del job fuori da stderr (senza,
      # Ruby scrive "terminated with exception" sullo schermo). Il messaggio,
      # [:ok, risultato] o [:error, eccezione], è il valore finale del blocco:
      # take e value lo passano al Ractor principale senza copia, e
      # un'eccezione arriva intera, con il backtrace. Con Ractor#send il
      # risultato si copiava (con move: true Ruby 3.4.12 andava in
      # segmentation fault nel GC, review della PR #49), e su Ruby 3.x
      # NoMethodError non si copiava; e su Ruby 3.3 e 3.4 il Ractor.receive
      # del thread di consegna bloccava il processo con molti job concorrenti
      # che restituiscono molte String (ICH-619). Prima di tornare il corpo
      # scrive l'id nel pipe di notifica: 8 byte in una sola write(2),
      # atomica anche con più job che scrivono insieme (PIPE_BUF).
      RUNNER = proc do |signal, id, flag, job, *args|
        Ractor.current[FLAG_KEY] = flag
        message = begin
          result = begin
            job.call(*args)
          ensure
            # dopo l'id nel pipe il Ractor principale può liberare il byte
            Ractor.current[FLAG_KEY] = nil
          end
          [:ok, result]
        rescue Exception => e # rubocop:disable Lint/RescueException -- anche le Exception del job tornano al ciclo
          [:error, e]
        end
        out = IO.for_fd(signal, autoclose: false) # il pipe è del processo: non lo chiude il job
        out.binmode
        out.sync = true
        out.write([id].pack("Q"))
        message
      end
      private_constant :FLAG_KEY, :RUNNER

      @lock = Mutex.new
      # id => [Job, Ractor]: i job non ancora consegnati, sotto @lock; il Ractor è nil finché Ractor.new non torna.
      # Tiene vivo il byte della cancellazione finché il Ractor del job lo può leggere.
      @jobs = {} # rubocop:disable ThreadSafety/MutableClassInstanceVariable -- tabella che cambia, protetta da @lock
      @next_id = 0
      @pid = nil # il processo del pipe e del thread di consegna
      @signal = nil # [lettura, scrittura] del pipe di notifica
      @warning_lock = Mutex.new # Warning[:experimental] intorno a Ractor.new

      class << self
        # Nel Ractor di un job: true dopo {#cancel} del job. Fuori da un job
        # restituisce false.
        #
        # @return [Boolean]
        def cancelled?
          flag = Ractor.current[FLAG_KEY]
          !flag.nil? && flag.get_uint8(0) != 0
        end

        # Avvia job.call(*args) in un Ractor nuovo. Lo chiama
        # {EventLoop#background}, che ha già controllato gli argomenti.
        #
        # @param loop [EventLoop] riceve il risultato con
        #   {EventLoop#post_result}
        # @param job [#call] oggetto condivisibile
        # @param args [Array] argomenti di job.call
        # @param on_result [Proc] il blocco di background
        # @param on_error [#call, nil]
        # @yieldparam handle [Job] il job, prima che parta: il ciclo lo
        #   registra
        # @return [Job]
        # @raise [Exception] l'errore di Ractor.new, per esempio un argomento
        #   che non si può copiare
        # @api private
        def start(loop, job, args, on_result, on_error)
          handle = new(loop, on_result, on_error)
          # Il job entra nel registro e nel ciclo prima di Ractor.new.
          # Ractor.new copia gli argomenti fuori dal lock: il thread di
          # consegna non aspetta la copia. Il Ractor entra nel registro dopo, e
          # fino ad allora il job è "non pronto" (deliver_ready). Un'eccezione
          # durante l'avvio non dice se il Ractor è partito: un argomento che
          # non si copia no, un'eccezione di un gestore trap alla fine di
          # Ractor.new sì (review della PR #72). Per questo l'ensure annulla il
          # job, lo toglie dai registri e tiene il byte della cancellazione
          # (abandon); l'ensure vale anche per Thread#kill, così una voce senza
          # Ractor non resta nel registro.
          id = nil
          started = false
          begin
            signal = @lock.synchronize do
              writer = channel
              @jobs[id = (@next_id += 1)] = [handle, nil]
              writer.fileno
            end
            yield handle
            ractor = spawn(signal, id, handle.flag, job, args)
            @lock.synchronize { @jobs[id] &&= [handle, ractor] }
            started = true
          ensure
            unless started
              # un secondo Ctrl+C arriva dopo la pulizia, non a metà (su Ruby 3.4 e dopo anche quello di un segnale)
              Thread.handle_interrupt(Object => :never) do
                handle.abandon
                @lock.synchronize { @jobs.delete(id) }
                loop.forget_job(handle)
              end
            end
          end
          handle
        end

        private

        # Il lato di scrittura del pipe di notifica, sotto @lock. Pipe e thread
        # di consegna nascono al primo job del processo: un solo thread, che
        # attende I/O e non messaggi di Ractor. Il figlio di fork eredita il
        # pipe ma non il thread: al suo primo job chiude le copie ereditate,
        # dimentica i job del padre e riparte, e non scrive i suoi id nel pipe
        # del padre. Un thread nuovo eredita la maschera di handle_interrupt
        # del thread che lo crea: se background gira dentro una maschera
        # :never, senza :immediate il kill dell'uscita del processo resterebbe
        # rinviato per sempre, e il processo non uscirebbe.
        # rubocop:disable ThreadSafety/ClassInstanceVariable -- solo da start, dentro @lock.synchronize
        def channel
          unless @pid == Process.pid
            @signal&.each(&:close)
            @jobs.clear
            @signal = IO.pipe
            # rubocop:disable ThreadSafety/NewThread -- consegna dei risultati
            Thread.new(@signal.first) { |r| Thread.handle_interrupt(Object => :immediate) { dispatch(r) } }
            # rubocop:enable ThreadSafety/NewThread
            @pid = Process.pid # solo con il thread vivo: se Thread.new fallisce, il job successivo riprova
          end
          @signal.last
        end
        # rubocop:enable ThreadSafety/ClassInstanceVariable

        # Ruby scrive "Ractor is experimental" (3.x) o "Ractor API is
        # experimental" (4.0) su stderr al primo Ractor.new riuscito del
        # processo: in un'applicazione a schermo intero il testo va sullo
        # schermo. Con la categoria spenta in quel momento Ruby non lo scrive
        # più; un Ractor.new che fallisce non consuma il warning, quindi la
        # categoria si spegne a ogni Ractor.new. Il lock serializza i
        # Ractor.new di più thread: senza, il secondo leggerebbe la categoria
        # già spenta dal primo e la lascerebbe spenta (review della PR #49).
        def spawn(signal, id, flag, job, args)
          @warning_lock.synchronize do
            previous = Warning[:experimental]
            Warning[:experimental] = false
            begin
              Ractor.new(signal, id, flag, job, *args, &RUNNER)
            ensure
              Warning[:experimental] = previous
            end
          end
        end

        # Legge gli id dal pipe e consegna i job pronti. Un job non ancora
        # pronto aspetta in waiting senza fermare gli altri, anche quelli degli
        # altri cicli: finché ce n'è uno, il thread guarda il pipe ogni 0,2 ms.
        # Un'interruzione che esce da Thread.new a thread già nato lascia
        # questo thread orfano: channel ne chiude il pipe al job successivo, e
        # il thread finisce senza scrivere il backtrace su stderr, cioè sullo
        # schermo (review della PR #72).
        def dispatch(reader)
          waiting = {} # id => scadenza: l'id è arrivato, il job non è ancora pronto
          loop do
            if waiting.empty? || IO.select([reader], nil, nil, 0.0002)
              waiting[reader.read(8).unpack1("Q")] = Util.monotonic + 1
            end
            waiting.delete_if { |id, deadline| deliver_ready(id, deadline) }
          end
        rescue IOError
          raise unless reader.closed?
        end

        # true se il job id è consegnato o scartato, false se non è ancora
        # pronto. Un job senza Ractor aspetta start, anche oltre la scadenza:
        # start aggiunge il Ractor dopo Ractor.new, oppure toglie il job se
        # l'avvio fallisce (un gestore trap lungo può tenerlo fermo più di 1
        # s). Un job con il Ractor si consegna quando il Ractor risulta finito
        # ({ready?}), o alla scadenza. Un id senza job è di un job tolto da
        # start, e si scarta.
        def deliver_ready(id, deadline)
          handle, ractor = @lock.synchronize { @jobs[id] }
          return false if handle && (ractor.nil? || (!ready?(ractor) && Util.monotonic <= deadline))

          @lock.synchronize { @jobs.delete(id) }
          handle&.deliver(*final_value(ractor))
          true
        end

        # Su Ruby 4.0 value non attende più della fine del blocco del job, che
        # arriva subito dopo l'id nel pipe. Su Ruby 3.x take si chiama solo a
        # Ractor finito: con il Ractor ancora vivo take attende, e due thread
        # dello stesso Ractor che attendono insieme un Ractor si bloccano
        # (fatto 4 dello studio ICH-601), quindi un take o un value
        # dell'applicazione nello stesso momento non tornerebbe più. Ruby 3.x
        # non ha un metodo per lo stato di un Ractor: inspect lo scrive in
        # fondo ("#<Ractor:#2 file:riga terminated>"). Un thread lasciato vivo
        # dal job ritarda la fine del Ractor: alla scadenza take arriva
        # comunque, e il valore c'è già.
        def ready?(ractor) = ractor.respond_to?(:value) || ractor.inspect.end_with?("terminated>")

        # Il messaggio del job: il valore finale del suo Ractor. Un errore di
        # take o value arriva al job come errore: il thread di consegna è uno
        # per processo, e consegna i job di tutti i cicli.
        def final_value(ractor)
          ractor.respond_to?(:value) ? ractor.value : ractor.take
        rescue Ractor::RemoteError => e
          [:error, e.cause || e]
        rescue Ractor::Error, Ractor::ClosedError => e # ClosedError è uno StopIteration, non un Ractor::Error
          [:error, e]
        end
      end

      # Lo crea {EventLoop#background}: non chiamarlo direttamente.
      #
      # @param loop [EventLoop]
      # @param on_result [Proc]
      # @param on_error [#call, nil]
      # @api private
      def initialize(loop, on_result, on_error)
        @loop = loop
        @on_result = on_result
        @on_error = on_error
        @lock = Mutex.new
        @state = :running # :running, :cancelled, :done
        @flag_memory = ::FFI::MemoryPointer.new(:uint8, 1) # azzerato
      end

      # Chiede al job di fermarsi e scarta il risultato o l'errore: dopo
      # cancel non arrivano né il blocco di {EventLoop#background} né
      # on_error:. Il calcolo si ferma solo se il job controlla
      # {Job.cancelled?}. Idempotente; un job già consegnato resta com'è.
      #
      # @return [self]
      def cancel
        @lock.synchronize do
          return self unless @state == :running

          @state = :cancelled
          @on_result = @on_error = nil # le closure e il loro scope non restano legati al Job cancellato
        end
        @flag_memory.put_uint8(0, 1)
        self
      end

      # @return [Boolean] true dopo {#cancel}, se il risultato non era già
      #   stato consegnato
      def cancelled? = @lock.synchronize { @state == :cancelled }

      # Da {Job.start}, se l'avvio esce con un'eccezione: annulla il job, e il
      # byte della cancellazione non si libera più, perché il job può essere
      # già partito e leggerlo. Costa un'allocazione di 1 byte per ogni
      # background fallito o interrotto.
      #
      # @return [self]
      # @api private
      def abandon
        cancel
        @flag_memory.autorelease = false
        self
      end

      # @return [String]
      def inspect = "#<#{self.class.name} #{@lock.synchronize { @state }}>"

      # Il byte della cancellazione per il Ractor del job: un puntatore
      # condivisibile e in sola lettura (una scrittura solleva).
      #
      # @return [FFI::Pointer]
      # @api private
      def flag = Ractor.make_shareable(::FFI::Pointer.new(@flag_memory.address))

      # Dal thread di consegna: passa il risultato al thread del ciclo. Il
      # controllo della cancellazione sta nel blocco di post: un cancel fra
      # l'arrivo del messaggio e il giro del ciclo deve valere, e la coda di
      # post sopravvive a run. Con queue_limit il blocco entra anche nella coda
      # piena ({EventLoop#post_result}): il thread di consegna è uno per
      # processo, e un'attesa fermerebbe i job di tutti i cicli.
      #
      # @param status [Symbol] :ok o :error
      # @param value [Object] il risultato, o l'eccezione originale del job
      # @return [void]
      # @api private
      def deliver(status, value)
        @loop.post_result do
          @loop.forget_job(self)
          on_result, on_error = finish
          next unless on_result

          if status == :ok
            on_result.call(value)
          elsif value.is_a?(StandardError) && on_error
            on_error.call(value)
          else
            raise value
          end
        end
      end

      private

      # @return [Array(Proc, Object), nil] i callback, se il risultato va
      #   consegnato; il job non li tiene più
      def finish
        @lock.synchronize do
          next nil unless @state == :running

          @state = :done
          callbacks = [@on_result, @on_error]
          @on_result = @on_error = nil
          callbacks
        end
      end
    end
  end
end
