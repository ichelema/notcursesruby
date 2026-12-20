# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Legge un IO in un thread e passa i dati a un blocco, che li scrive su un
  # piano: l'equivalente di +ncfdplane+, scritto in Ruby puro.
  #
  # Perché non il C: in 3.0.18 +ncfdplane_destroy+ chiamato mentre un callback
  # Ruby è in corso (o dal callback) blocca l'intero interprete (il pthread
  # viene cancellato dentro il trampolino di ruby-ffi); con follow il thread C
  # gira al 100% di CPU a fine file; il ritorno del callback non ferma la
  # lettura. Qui il thread è un Thread Ruby con +IO#readpartial+: nessuno di
  # questi blocchi è possibile, e {#close} lo ferma anche mentre aspetta dati.
  #
  # Come il C: la creazione attiva lo scrolling del piano; il piano non passa
  # all'FdPlane (resta del chiamante e non viene distrutto); l'IO invece sì,
  # e {#close} lo chiude (+ncfdplane_destroy+ chiude il fd). Il blocco riceve
  # l'FdPlane e i byte letti (al massimo {CHUNK_SIZE}), e scrive sul piano con
  # le API normali: il wrapper non scrive nulla.
  #
  # Thread. Il blocco e on_done: girano nel thread di lettura, non in quello
  # che ha creato l'FdPlane. Le chiamate a notcurses tengono il GVL, quindi
  # due chiamate C non si sovrappongono, tranne {Visual#stream} e le chiamate
  # che leggono un file ({Visual.from_file}, {Visual#decode},
  # {Visual#decode_loop}), che lo rilasciano: durante queste chiamate il blocco
  # gira insieme al loro C (non scrivere sulla stessa pila senza un lock). La
  # scrittura del frame ({Context#render}, {Plane#render_pile}, ...) rilascia
  # il GVL solo quando nessun altro thread è dentro il wrapper, e intanto la
  # chiamata del blocco aspetta al suo ingresso: anche lei non si sovrappone
  # al C (vedi release_gvl: di {Context#initialize}). Una sequenza di chiamate del
  # thread principale (per esempio putstr seguito da render) può essere
  # interrotta tra una chiamata e l'altra dal blocco. Il wrapper non aggiunge
  # lock: se il blocco e il thread principale usano gli stessi oggetti,
  # sincronizzali tu (per esempio con un Mutex attorno a scrittura e render),
  # oppure passa i dati al thread principale con una Queue. Non chiudere il
  # piano mentre l'FdPlane è aperto: tra un blocco e l'altro il blocco
  # troverebbe un piano chiuso (ClosedError); durante il blocco l'accesso non
  # è protetto. Dentro il blocco le interruzioni asincrone (Thread#kill,
  # Thread#raise, Timeout) arrivano solo alle attese (sleep, IO, Queue, ...,
  # anche l'attesa all'ingresso di una chiamata mentre un altro thread scrive
  # il frame senza GVL) e alle chiamate che rilasciano il GVL
  # ({Visual#stream} e le letture di un file: {Visual.from_file},
  # {Visual#decode}, {Visual#decode_loop}), non fra due chiamate C qualsiasi
  # del wrapper. Durante una lettura l'interruzione sveglia la chiamata C e
  # arriva al suo ritorno: {Visual.from_file} distrugge prima il visual
  # eventualmente creato, che chiude il file, e il kill di {#close} arriva
  # dopo.
  #
  # Per Ruby sono attese anche due operazioni sulle stringhe, che i metodi di
  # testo del wrapper usano per controllare il testo: la ricerca con una
  # regex su un testo non corto (da Ruby 3.2: nelle misure bastano 60 lettere
  # accentate) e la divisione in grapheme cluster (su Ruby 3.1 sempre, dalla
  # 3.2 solo per un cluster di oltre cento codepoint). Lì un'interruzione può
  # fermare il metodo. {Plane#putstr} e {Plane#puttext} fanno questi
  # controlli prima della prima scrittura: il testo è scritto per intero
  # oppure non è scritto. Fanno eccezione due casi. Sullo stdplane che scorre
  # un'interruzione può arrivare a un a capo (vedi {Plane#putstr}). Su un
  # piano con l'autogrow notcurses chiama i callback di resize dei figli
  # dentro la scrittura, a ogni crescita: un callback Ruby che aspetta
  # (sleep, IO, Queue, ...) è un'attesa del blocco, e lì {#close} ferma la
  # scrittura. Il piano è già cresciuto e il testo è scritto fino a quel
  # punto. Se il piano scorre (la creazione dell'FdPlane attiva lo
  # scrolling), il cursore è all'inizio della riga scritta: una scrittura
  # successiva senza coordinate la copre. Se il blocco ha spento lo
  # scrolling, il piano cresce in larghezza e il cursore resta dopo il testo
  # scritto. Gli altri metodi che scrivono più volte non hanno questa
  # garanzia. Per scrivere il testo in ogni caso:
  # Thread.handle_interrupt(Object => :never) { f.plane.putstr(text) }.
  # Dentro quella maschera {#close} aspetta anche un callback di resize che
  # aspetta: il callback non deve aspettare il thread che chiama close.
  #
  # Errori del blocco. Un'eccezione nel blocco o in on_done: ferma la lettura
  # (on_done: non viene chiamato) e viene rilanciata da {#close}, dopo aver
  # liberato tutto; {Context#close} la rilancia dopo +notcurses_stop+.
  #
  # Il contesto chiude l'FdPlane prima di +notcurses_stop+ e di
  # {Context#drop_planes}.
  #
  # @example Le righe aggiunte a un log, per 5 secondi
  #   plane = nc.stdplane.create_child(rows: 10, cols: 60)
  #   # putstr rifiuta i caratteri di controllo (tranne "\n") e l'UTF-8 non valido
  #   clean = ->(bytes) { bytes.force_encoding('UTF-8').scrub('?').gsub(/[\x00-\x09\x0b-\x1f\x7f]/, ' ') }
  #   show = ->(f, bytes) { f.plane.putstr(clean.call(bytes)) }
  #   Notcurses::FdPlane.open(plane, File.open('app.log'), follow: true, on_data: show) do
  #     50.times { nc.render; sleep 0.1 }
  #   end
  class FdPlane
    include Widget
    extend Resource::ClassMethods

    # Byte letti al massimo per ogni chiamata del blocco (BUFSIZ di glibc,
    # come il C).
    CHUNK_SIZE = 8192

    # Secondi di attesa tra due tentativi di lettura dopo la fine del file,
    # con follow: true (il C rilegge subito, a ciclo continuo).
    FOLLOW_INTERVAL = 0.1

    # Avvia la lettura di io in un thread (Ruby puro: sostituisce
    # +ncfdplane_create+). Il thread parte subito: il blocco può essere
    # chiamato prima che new ritorni.
    #
    # @param plane [Plane] piano su cui il blocco scrive: resta del chiamante
    #   (non viene distrutto); il wrapper vi attiva lo scrolling
    # @param io [IO] sorgente dei dati (pipe, file, socket, ...): passa
    #   all'FdPlane, che la chiude in {#close}. Se la creazione fallisce resta
    #   del chiamante
    # @param follow [Boolean] true = a fine file continua ad aspettare dati,
    #   come +tail -f+ (ritenta ogni {FOLLOW_INTERVAL} secondi); false = la
    #   fine del file termina la lettura
    # @param on_data [#call, nil] alternativa al blocco, utile con +open+:
    #   +call(fdplane, bytes)+
    # @param on_done [#call, nil] chiamato una volta, nel thread di lettura,
    #   quando la lettura termina da sola: +call(fdplane, errore)+, con errore
    #   nil a fine file (senza follow) oppure l'eccezione di lettura
    #   (IOError o SystemCallError, come il fderrno di +ncfdplane_done_cb+).
    #   Non viene chiamato dopo {#close} né dopo un'eccezione nel blocco
    # @yieldparam fdplane [FdPlane] questo oggetto ({Widget#plane} è il piano)
    # @yieldparam bytes [String] byte letti (String BINARY, 1..{CHUNK_SIZE}):
    #   possono contenere NUL, caratteri di controllo e caratteri UTF-8 spezzati
    #   tra due chiamate; {Plane#putstr} li rifiuta, quindi ripuliscili prima
    #   (vedi l'esempio della classe)
    # @raise [ArgumentError] se manca il blocco dei dati, se ci sono sia il
    #   blocco sia on_data:, se io è chiuso
    # @raise [TypeError] se plane non è un Plane, io non è un IO, follow non è
    #   un Boolean, on_data:/on_done: non rispondono a call
    # @raise [ClosedError] se il piano è chiuso
    # @raise [ThreadError] se il thread non si può creare
    def initialize(plane, io, follow: false, on_data: nil, on_done: nil, &block)
      callbacks = callbacks!(on_data, on_done, block)
      raise TypeError, "io deve essere un IO, non #{Util.class_name(io)}" unless IO === io
      raise ArgumentError, "io è chiuso" if io.closed?

      start!(plane, io, Util.bool!(follow, "follow"), callbacks)
    end

    # Puntatore C del piano (+ncplane*+): l'FdPlane è Ruby puro e non ha un
    # oggetto C proprio. Serve al controllo di chiusura.
    #
    # @return [::FFI::Pointer]
    # @raise [ClosedError] se l'FdPlane è chiuso
    def to_ptr = super

    # @return [Boolean] true quando la lettura è terminata da sola: fine file
    #   senza follow, errore di lettura o eccezione nel blocco (in questo caso
    #   {#close} la rilancia)
    # @raise [ClosedError] se l'FdPlane è chiuso
    def done?
      to_ptr
      !@thread.alive?
    end

    # Ferma la lettura e chiude io (Ruby puro: sostituisce
    # +ncfdplane_destroy+). Il thread viene fermato anche se aspetta dati; se
    # è dentro il blocco, il blocco viene interrotto alla sua prima attesa
    # (sleep, IO, Queue, ...) o finisce, e close lo attende: un blocco che
    # calcola senza fine non si ferma, e un +IO#readpartial+/+sysread+ del
    # blocco iniziato dopo la richiesta di chiusura aspetta i suoi dati (limite
    # di Ruby 4.0: usa +wait_readable+). Durante l'attesa l'oggetto non è
    # ancora chiuso: il blocco in corso può usare +plane+ fino alla fine.
    # Chiamato dal blocco stesso non attende (il thread esce dopo il blocco).
    # Non distrugge il piano. Idempotente.
    #
    # @return [nil]
    # @raise [Exception] la prima eccezione sollevata dal blocco o da on_done:
    #   (una volta sola: le chiamate successive restituiscono nil)
    def close
      return @result if @closed || @stopping

      @stopping = true # ferma la lettura; @closed solo dopo il blocco in corso, che usa ancora l'oggetto
      begin
        @result = shutdown
      ensure
        @closed = true
      end
      @context.disown(self)
      Util.reraise!(@errors)
      @result
    end
    alias_method :destroy, :close
    # @api private: close non distrugge il piano, quindi non si rinvia mai (vedi Widget#close_now)
    alias_method :close_now, :close

    private

    # Il blocco dei dati (o on_data:) e on_done:, controllati.
    # @return [Array(#call, #call)]
    def callbacks!(on_data, on_done, block)
      raise ArgumentError, "passa il blocco dei dati oppure on_data:, non entrambi" if on_data && block

      data = on_data || block
      raise ArgumentError, "serve un blocco per i dati (oppure on_data:)" if NilClass === data
      raise TypeError, "on_data: deve rispondere a call, non #{Util.class_name(data)}" unless data.respond_to?(:call)
      unless NilClass === on_done || on_done.respond_to?(:call)
        raise TypeError, "on_done: deve rispondere a call, non #{Util.class_name(on_done)}"
      end

      [data, on_done]
    end

    # Registra l'oggetto nel contesto e avvia il thread di lettura.
    def start!(plane, io, follow, (on_data, on_done))
      raise TypeError, "plane deve essere Notcurses::Plane, non #{Util.class_name(plane)}" unless Plane === plane

      # lo scrolling sul puntatore di Util.ptr_of: plane.scrolling= chiamerebbe to_ptr del piano ricevuto (ICH-789)
      Guard.run do
        ptr = Util.ptr_of(plane, Plane, "plane")
        FFI.ncplane_set_scrolling(ptr, 1) # 1 = true, come ncfdplane_create (fd.c:108)
      end
      @io = io
      @follow = follow
      @on_data = on_data
      @on_done = on_done
      @errors = []
      @result = nil
      @stopping = false
      attach!(Util.ptr_of(plane, Plane, "plane"), plane, owns_plane: false)
      begin
        @thread = Thread.new { run }
      rescue Exception # rubocop:disable Lint/RescueException
        @closed = true
        @context.disown(self)
        raise
      end
      @thread.name = self.class.name
    end

    # Corpo del thread. Il kill di {#close} arriva subito durante le attese
    # del wrapper (:immediate), e dentro il blocco solo alle attese del blocco
    # (:on_blocking): non fra due chiamate C qualsiasi del wrapper, che
    # lascerebbe il suo stato incoerente con il C. Per Ruby sono attese anche
    # le chiamate che rilasciano il GVL e i controlli del testo (vedi il
    # commento della classe).
    def run
      Thread.handle_interrupt(Object => :on_blocking) do
        Util.guard(@errors, nil) do
          error = read_loop
          finish(error) unless @stopping
        end
      end
    end

    # @return [Exception, nil] errore di lettura, o nil a fine file o dopo close
    def read_loop
      until @stopping
        data = read_chunk
        case data
        when String
          return nil if @stopping

          @on_data.call(self, data)
        when :eof
          return nil unless @follow

          Thread.handle_interrupt(Object => :immediate) { sleep FOLLOW_INTERVAL }
        else
          return data
        end
      end
      nil
    end

    # @return [String, :eof, Exception]
    def read_chunk
      Thread.handle_interrupt(Object => :immediate) { @io.readpartial(CHUNK_SIZE) }
    rescue EOFError
      :eof
    rescue IOError, SystemCallError => e
      e
    end

    # Fine della lettura (nel thread di lettura).
    def finish(error) = @on_done&.call(self, error)

    # Ferma il thread e chiude io.
    # @return [nil] il valore di {#close}
    def shutdown
      stop_reader
      @io.close
      nil
    end

    def stop_reader
      return if Thread.current.equal?(@thread) # close dal blocco: il thread esce dopo il blocco

      @thread.kill
      @thread.join
    end
  end
end
