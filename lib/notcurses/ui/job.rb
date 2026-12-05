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
      # Ruby scrive "terminated with exception" sullo schermo) e la manda al
      # Ractor principale. La copia di un'eccezione arriva con il backtrace
      # vuoto, e su Ruby 3.x NoMethodError e NameError non si copiano
      # (allocator undefined for RubyVM::InstructionSequence): il backtrace
      # viaggia a parte, e la classe (StandardError o no) si decide qui,
      # sull'eccezione originale. Un risultato che non si può copiare
      # arriva come errore, dal rescue. Il risultato si copia, non si sposta:
      # con move: true Ruby 3.4.12 va in segmentation fault nel GC già con due
      # job che restituiscono String, e su Ruby 4.0 un oggetto presente due
      # volte nel risultato arriva come Ractor::MovedObject (review della PR
      # #49). La copia la paga il Ractor del job.
      RUNNER = proc do |out, id, flag, job, *args|
        Ractor.current[FLAG_KEY] = flag
        begin
          result = begin
            job.call(*args)
          ensure
            # dopo il messaggio finale il Ractor principale può liberare il byte
            Ractor.current[FLAG_KEY] = nil
          end
          out.send([id, :ok, result])
        rescue Exception => e # rubocop:disable Lint/RescueException -- anche le Exception del job tornano al ciclo
          trace = e.backtrace
          standard = e.is_a?(StandardError)
          begin
            out.send([id, :error, e, trace, standard])
          rescue Exception # rubocop:disable Lint/RescueException -- un'eccezione che non si può copiare
            out.send([id, :error, RuntimeError.new("#{e.class}: #{e.message}"), trace, standard])
          end
        end
        nil
      end
      private_constant :FLAG_KEY, :RUNNER

      @lock = Mutex.new
      # id => Job: i job il cui messaggio finale non è ancora arrivato, sotto @lock. Tiene vivo il byte della
      # cancellazione finché il Ractor del job lo può leggere.
      @jobs = {} # rubocop:disable ThreadSafety/MutableClassInstanceVariable -- tabella che cambia, protetta da @lock
      @next_id = 0
      @channel = nil
      @dispatcher = nil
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
        # @return [Job]
        # @raise [Exception] l'errore di Ractor.new, per esempio un argomento
        #   che non si può copiare
        # @api private
        def start(loop, job, args, on_result, on_error)
          handle = new(loop, on_result, on_error)
          id, channel = register(handle)
          begin
            spawn(channel, id, handle.flag, job, args)
          rescue Exception # rubocop:disable Lint/RescueException -- anche Interrupt: il job non resta registrato
            @lock.synchronize { @jobs.delete(id) }
            raise
          end
          handle
        end

        private

        # Registra il job e avvia il thread di consegna al primo job: uno solo
        # per processo, perché su Ruby 3.1 e 3.4 due thread dello stesso
        # Ractor che attendono insieme un'operazione di Ractor si bloccano.
        # Su Ruby 4.0 il canale è un Ractor::Port, e la coda di Ractor.main
        # resta all'applicazione; Ruby 3.x non ha Port.
        def register(handle)
          @lock.synchronize do
            unless @dispatcher
              @channel = defined?(Ractor::Port) ? Ractor::Port.new : Ractor.main
              @dispatcher = Thread.new(@channel) { |channel| dispatch(channel) } # rubocop:disable ThreadSafety/NewThread -- consegna dei risultati
            end
            id = (@next_id += 1)
            @jobs[id] = handle
            [id, @channel]
          end
        end

        # Ruby scrive "Ractor is experimental" (3.x) o "Ractor API is
        # experimental" (4.0) su stderr al primo Ractor.new riuscito del
        # processo: in un'applicazione a schermo intero il testo va sullo
        # schermo. Con la categoria spenta in quel momento Ruby non lo scrive
        # più; un Ractor.new che fallisce non consuma il warning, quindi la
        # categoria si spegne a ogni Ractor.new. Il lock serializza i
        # Ractor.new di più thread: senza, il secondo leggerebbe la categoria
        # già spenta dal primo e la lascerebbe spenta (review della PR #49).
        def spawn(channel, id, flag, job, args)
          @warning_lock.synchronize do
            previous = Warning[:experimental]
            Warning[:experimental] = false
            begin
              Ractor.new(channel, id, flag, job, *args, &RUNNER)
            ensure
              Warning[:experimental] = previous
            end
          end
        end

        def dispatch(channel)
          main = channel.is_a?(Ractor)
          loop do
            id, status, value, trace, standard = main ? Ractor.receive : channel.receive
            handle = @lock.synchronize { @jobs.delete(id) }
            next unless handle

            value.set_backtrace(trace) if status == :error && trace
            handle.deliver(status, value, standard)
          end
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
      # @param value [Object] il risultato, o l'eccezione
      # @param standard [Boolean] true se l'eccezione originale è uno
      #   StandardError
      # @return [void]
      # @api private
      def deliver(status, value, standard)
        @loop.post_result do
          @loop.forget_job(self)
          on_result, on_error = finish
          next unless on_result

          if status == :ok
            on_result.call(value)
          elsif standard && on_error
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
