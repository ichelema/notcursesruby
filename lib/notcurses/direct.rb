# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/direct.h
# frozen_string_literal: true

require "fcntl"
# IO#wait_readable è nel core da Ruby 3.2: su 4.0 require 'io/wait' stampa un avviso.
require "io/wait" unless IO.method_defined?(:wait_readable)

module Notcurses
  # Modalità "direct" di notcurses (+struct ncdirect*+): colori, stili,
  # movimenti del cursore, linee, box e immagini scritti subito sul terminale,
  # senza piani né render. Serve a colorare un normale output a righe.
  #
  # Un solo contesto ({Context} o Direct) può essere attivo nel processo: un
  # secondo solleva InitError prima di chiamare il C. {.open} con un blocco
  # chiude il contesto anche in caso di eccezione; un contesto rimasto aperto
  # viene chiuso all'uscita del processo da un hook +at_exit+. +Process.daemon+
  # con il contesto aperto solleva DirectError prima del fork, e il contesto
  # resta aperto: chiudilo prima di +Process.daemon+ (il processo che lo ha
  # creato esce dentro daemon senza lo stop).
  #
  # Output: il testo ({#putstr}, {#putegc}, linee, box, movimenti del cursore)
  # passa dal buffer stdio del FILE* e diventa visibile con {#flush} o con la
  # chiamata successiva che cambia colori o stili (queste scrivono subito). Fa
  # eccezione un testo lungo di {#putstr} o {#print_aligned} scritto senza GVL
  # (release_gvl: di {#initialize}): svuota il buffer e va subito sul
  # descrittore dell'output. Con output: nil il FILE* è un open nuovo del
  # terminale dello stdout, o lo stdout della libc (vedi output: in
  # {#initialize}); in tutti e due i casi è distinto da +$stdout+ di Ruby:
  # chiama {#flush} prima di scrivere da Ruby e +$stdout.flush+ prima di
  # tornare a Direct.
  #
  # Colori: {#putstr}, {#putegc}, {#print_aligned}, {#hline}, {#vline} e {#box}
  # impostano primo piano e sfondo dal parametro channels (0 = colori di
  # default del terminale) e sostituiscono quelli scelti con set_fg_*/set_bg_*;
  # questi valgono per il testo scritto da Ruby e per il prompt di {#readline}.
  #
  # Input: arriva sempre da stdin (fd 0), letto da un thread di notcurses: non
  # leggere STDIN da Ruby mentre il contesto è aperto. {#get} attende fuori dal
  # C (gli altri thread e i segnali restano serviti). L'init, {#readline},
  # {#cursor_yx}, {#move_cursor} con x: nil e, con il blitter :pixel o con
  # align :center/:right su un terminale senza hpa, {#render_image},
  # {Frame#raster} e {#stream} attendono il terminale dentro il C, senza
  # timeout ma con il GVL rilasciato: gli altri thread Ruby girano, i segnali
  # vengono serviti al ritorno della chiamata. Anche {#render_frame},
  # {#load_image}, {Direct::Image#initialize} e {#stream} aprono e leggono il
  # file con ffmpeg senza il GVL (una FIFO, un URL o un file system lento non
  # hanno limite di tempo): gli altri thread girano, ma non devono usare lo
  # stesso contesto.
  #
  # Effetti sul processo mentre il contesto è attivo: fd 0 in O_NONBLOCK (salvo
  # il ripiego di output: nil in {#initialize}) e terminale in cbreak
  # (ripristinati da {#close}); termtype: cambia ENV['TERM']
  # in modo permanente (il wrapper lo ripristina solo se l'init fallisce).
  #
  # Thread: notcurses non è thread-safe; usa il contesto da un solo thread alla
  # volta (il wrapper non aggiunge lock).
  #
  # @example
  #   Notcurses::Direct.open do |d|
  #     red = Notcurses::Channels.new.with_fg_rgb(255, 0, 0)
  #     d.putstr("errore\n", channels: red).flush
  #   end
  class Direct
    include Resource
    extend Resource::ClassMethods

    # Lati del box per l'opzione hide: di {#box} (+NCBOXMASK_*+).
    BOX_EDGES = {
      top: FFI::NCBOXMASK_TOP,
      right: FFI::NCBOXMASK_RIGHT,
      bottom: FFI::NCBOXMASK_BOTTOM,
      left: FFI::NCBOXMASK_LEFT
    }.freeze

    # Stili di box predefiniti di {#box}.
    BOX_STYLES = %i[light heavy rounded double ascii].freeze

    # Lunghezza massima di {#hline} e {#vline}: oltre INT_MAX il C esegue fino
    # a 2^32 iterazioni con colori sbagliati, e vline_interp con UINT_MAX va in
    # SIGFPE (direct.c:1351).
    MAX_LINE = Util::INT32.max - 1

    # Oltre questi byte {#putstr} e {#print_aligned} possono scrivere il testo
    # senza GVL (release_gvl: di {#initialize}). È il buffer di stdio di un
    # terminale con glibc: un testo più lungo non ci resta comunque.
    LONG_WRITE = 1024

    # Validazione degli argomenti comuni a Direct, Image e Frame.
    # @api private
    module Args
      module_function

      # ncdirect_align accetta solo questi: con gli altri valori restituisce
      # INT_MAX e il C scrive una sequenza spazzatura (direct.c:411-426).
      ALIGNS = Util::ALIGNS.slice(:left, :center, :right).freeze

      # Allineamento ammesso da ncdirect_align.
      # @param value [Symbol, Integer] :left, :center, :right o la costante C
      # @return [Integer] costante NCALIGN_*
      # @raise [ArgumentError] se value non è ammesso
      def align(value) = Util.enum_value(ALIGNS, value, "align")

      # Blitter ammesso dal render direct.
      # @param value [Symbol, Integer] simbolo o costante NCBLIT_*
      # @return [Integer] costante NCBLIT_*
      # @raise [ArgumentError] se value non è ammesso
      def blitter(value) = Util.image_blitter_value(value)

      # Percorso di un file immagine.
      # @param value [String] percorso del file
      # @return [String] percorso UTF-8
      # @raise [TypeError] se value non è String
      # @raise [ArgumentError] se value contiene NUL o non è UTF-8 valido
      def path(value) = Util.string!(value, "path")

      # Opzioni lette dal render direct: solo blitter e scaling (direct.c:635-737).
      # @param blitter_arg [Symbol, Integer] blitter
      # @param scale_arg [Symbol, Integer] scaling
      # @return [FFI::NcVisualOptions] opzioni con blitter e scaling
      # @raise [ArgumentError] se blitter o scaling non sono validi
      def visual_options(blitter_arg, scale_arg)
        vopts = FFI::NcVisualOptions.new
        vopts[:blitter] = blitter(blitter_arg)
        vopts[:scaling] = Util.scale_value(scale_arg)
        vopts
      end

      # Valore uint64_t di un parametro channels.
      # @param value [Channels, Integer] canali
      # @param name [String] nome usato nel messaggio d'errore
      # @return [Integer] valore uint64_t
      # @raise [TypeError] se value non è Channels né Integer
      # @raise [ArgumentError] se value Integer è fuori da uint64_t
      def channels(value, name)
        case value
        when Channels then Util.uint64!(Util.own_value(Channels, value), name)
        when Integer then Util.uint64!(value, name)
        else raise TypeError, "#{name} deve essere Notcurses::Channels o Integer, non #{Util.class_name(value)}"
        end
      end

      # Le linee interpolano i bit RGB anche dei canali a palette (l'indice
      # finirebbe nel blu: direct.c:1285-1292).
      # @param value [Channels, Integer] canali
      # @param name [String] nome usato nel messaggio d'errore
      # @return [Integer] valore uint64_t
      # @raise [TypeError] se value non è Channels né Integer
      # @raise [ArgumentError] se value è fuori da uint64_t o usa indici di palette
      def line_channels(value, name)
        v = channels(value, name)
        if FFI.ncchannels_fg_palindex_p(v) || FFI.ncchannels_bg_palindex_p(v)
          raise ArgumentError, "#{name}: linee e box usano solo colori RGB o di default, non indici di palette"
        end

        v
      end

      # Un solo EGC largo una colonna: vline torna indietro di una colonna
      # dopo ogni carattere (direct.c:1389).
      # @param value [String] testo da controllare
      # @return [String] l'EGC
      # @raise [TypeError] se value non è String
      # @raise [ArgumentError] se value non è un solo EGC largo una colonna
      def line_egc(value)
        egc = Util.string!(value, "egc")
        unless egc.grapheme_clusters.size == 1 && !egc.match?(/\p{Cc}/) && FFI.ncstrwidth(egc, nil, nil) == 1
          raise ArgumentError, "egc = #{egc.inspect}: serve un solo carattere (EGC) largo una colonna"
        end

        egc
      end
    end
    private_constant :Args

    # @return [Integer] pid del processo che ha creato il contesto
    # @api private
    attr_reader :pid

    # Avvia la modalità direct (+ncdirect_init+, o +ncdirect_core_init+ con
    # core: true).
    #
    # Con un terminale vero l'init interroga il terminale e ne attende (senza
    # timeout) la risposta; query e report del cursore vanno al terminale di
    # controllo anche quando output è un file. Durante l'init il GVL è
    # rilasciato: gli altri thread Ruby girano, ma non devono usare ENV (con
    # termtype: notcurses chiama setenv). L'init gira in un thread interno,
    # che ferma anche il contesto quando new non va a buon fine:
    # un'eccezione asincrona durante l'attesa (Ctrl-C, Thread#raise, Timeout,
    # anche Thread#kill) arriva a init completato e a contesto fermato, con
    # il registro libero. Un errore del rollback (per esempio di
    # +ncdirect_stop+) viene scartato, senza scrivere su stderr: il chiamante
    # riceve l'eccezione per cui new ha rinunciato, anche l'InitError di un
    # init NULL. Dopo un segnale (SIGTERM, Ctrl-C) o un +exit+ (anche da un
    # gestore +trap+ del segnale) new aspetta la risposta del terminale al
    # più per 2 secondi, poi esce con l'eccezione del segnale o la
    # SystemExit; un secondo Ctrl-C esce subito. Il thread interno ferma il
    # contesto quando l'init torna (con il fd 1 su /dev/null durante lo stop,
    # come in {#close}), e fino ad allora il contesto resta registrato (un
    # nuovo init solleva InitError). Con le altre eccezioni new aspetta senza
    # limite. Con un terminale che non risponde mai l'init non torna
    # (ICH-576): se il processo esce con l'init ancora fermo, anche dopo un
    # +rescue+ del segnale, l'hook +at_exit+ lo chiude alla fine dei 2
    # secondi (fino a un secondo in più per gli altri hook +at_exit+), senza
    # aspettare gli altri thread. Il processo muore per il segnale, o esce con
    # lo stato di +exit+; finalizzatori e +atexit+ del C non girano. Prima di
    # uscire il wrapper rimette il terminale come l'ha trovato l'init: echo e
    # modo canonico, i flag del fd 0 (O_NONBLOCK) e la tastiera kitty. Con un
    # FILE* passato come output il terminale ripristinato è /dev/tty. Resta
    # una finestra: un'eccezione arrivata proprio al ritorno
    # di new, a contesto già adottato, lo lascia aperto e registrato senza
    # che il chiamante lo riceva; lo chiudono
    # <tt>Notcurses.active_context.close</tt> o l'hook +at_exit+. Durante
    # l'init (anche nel rollback dopo un secondo Ctrl-C) il contesto è già
    # registrato: +Process.daemon+ da un altro thread solleva DirectError,
    # come con un contesto aperto.
    #
    # @param termtype [String, nil] voce terminfo del terminale; nil = variabile
    #   TERM. notcurses la scrive in ENV['TERM']
    # @param output [String, ::FFI::Pointer, nil] dove scrivere: nil = il
    #   terminale dello stdout (fd 1); String = percorso aperto con fopen("w") e
    #   chiuso da {#close}; ::FFI::Pointer = un FILE* aperto dal chiamante, che
    #   resta suo e va chiuso dopo {#close}. Il FILE* deve avere un fd vero
    #   (niente fmemopen). Con nil, se il fd 1 è un terminale, il wrapper lo
    #   riapre con un open suo (/proc/self/fd/1, solo Linux) e lo chiude in
    #   {#close}: notcurses mette il fd 0 in O_NONBLOCK, e in un terminale il
    #   fd 1 viene dallo stesso open e condivide il flag, così una scrittura
    #   lunga su un terminale lento falliva (ICH-610). Il testo resta sul
    #   terminale anche se dopo l'init il fd 1 va altrove (per esempio
    #   +$stdout.reopen+ su un file). Se il terminale non si riapre (fd 1 che
    #   non è un terminale, tty di un altro utente dopo su, socket, macOS) il
    #   FILE* è lo stdout della libc; se l'init ha acceso O_NONBLOCK sul fd 1,
    #   il wrapper lo spegne fino a {#close}, anche sul fd 0 che lo condivide.
    #   Su macOS questo ripiego non è provato. Limite: un segnale con un
    #   gestore Ruby (+trap+) che arriva mentre una scrittura con il GVL
    #   aspetta il terminale la interrompe (EINTR): la chiamata solleva
    #   DirectError e parte del testo si perde, come con output: uguale a un
    #   percorso. Il testo di una scrittura lunga senza GVL non ha questo
    #   limite; lo tengono le chiamate C che lo precedono (vedi release_gvl:)
    # @param core [Boolean] true = +ncdirect_core_init+: niente immagini, salvo
    #   che il processo abbia già avviato un contesto multimediale
    # @param inhibit_setlocale [Boolean] NCDIRECT_OPTION_INHIBIT_SETLOCALE
    # @param inhibit_cbreak [Boolean] NCDIRECT_OPTION_INHIBIT_CBREAK
    # @param drain_input [Boolean] NCDIRECT_OPTION_DRAIN_INPUT: l'input viene
    #   scartato ({#get} e {#readline} sollevano InputError)
    # @param no_quit_sighandlers [Boolean] NCDIRECT_OPTION_NO_QUIT_SIGHANDLERS.
    #   Default true (diverso dal C): con false i gestori di notcurses per
    #   SIGINT, SIGTERM, SIGSEGV, ... terminano il processo subito (niente
    #   Interrupt, ensure o at_exit)
    # @param verbose [Boolean] NCDIRECT_OPTION_VERBOSE (log su stderr)
    # @param very_verbose [Boolean] NCDIRECT_OPTION_VERY_VERBOSE (log completo
    #   su stderr)
    # @param release_gvl [Boolean] true (default) = {#putstr} e
    #   {#print_aligned} con un testo oltre {LONG_WRITE} byte rilasciano il GVL
    #   mentre aspettano il terminale, se nessun altro thread è dentro
    #   un'operazione del wrapper e nessun altro thread Ruby sta calcolando
    #   (nessun altro thread di Thread.list in stato "run", come per le righe
    #   di {Context#initialize}): gli altri thread Ruby girano, e le loro
    #   chiamate al wrapper aspettano all'ingresso la fine della scrittura. Il
    #   wrapper svuota il buffer dell'output e scrive il testo sul suo
    #   descrittore: il testo arriva al terminale senza {#flush}. Un
    #   Thread#raise o un Timeout arrivano dopo il testo intero. Una
    #   SignalException interrompe subito la scrittura, e il testo resta a
    #   metà: un Ctrl-C, e anche un Thread#raise con Interrupt, che Ruby non
    #   distingue da un Ctrl-C. Ruby consegna il Ctrl-C al thread principale:
    #   una scrittura lunga in un altro thread arriva alla fine. Un gestore
    #   +trap+ gira dentro la scrittura: se scrive con lo stesso Direct, il
    #   suo testo finisce in mezzo al testo lungo; se aspetta un altro thread
    #   che usa il wrapper (join, Queue#pop) resta fermo per sempre, con ogni
    #   versione di Ruby. Un segnale con un gestore +trap+ non interrompe la
    #   scrittura del testo; prima del testo il C scrive i colori e svuota il
    #   buffer, e lì il limite di output: resta. Su un terminale il wrapper
    #   aspetta prima, senza GVL, che il terminale accetti dati: resta la
    #   finestra di un terminale che si ferma subito dopo, e una
    #   SignalException arrivata nell'attesa lascia il testo non scritto. Su
    #   un output che non è un terminale (pipe, file), con un FILE* del
    #   chiamante con un buffer più grande di quello che l'output accetta, e
    #   nel movimento del cursore di {#print_aligned}, un segnale può far
    #   fallire la chiamata con DirectError prima del testo. false = ogni
    #   scrittura tiene il GVL: gli altri thread Ruby restano fermi fino alla
    #   sua fine
    # @param reassemble_replies [Boolean] true (default) = durante l'init il
    #   wrapper ricompone le risposte del terminale spezzate fra due letture:
    #   costi, limiti e il significato di false sono quelli di
    #   {Context#initialize}. Dopo l'init il difetto resta: vedi {#cursor_yx}
    # @raise [InitError] se un altro contesto è attivo, se l'output non si apre
    #   o se l'init restituisce NULL (per esempio terminfo non trovata per TERM
    #   o termtype, stdin chiuso)
    # @raise [TypeError, ArgumentError] se un'opzione non è valida
    def initialize(termtype: nil, output: nil, core: false, inhibit_setlocale: false, inhibit_cbreak: false,
      drain_input: false, no_quit_sighandlers: true, verbose: false, very_verbose: false,
      release_gvl: true, reassemble_replies: true)
      Util.bool!(core, "core")
      Util.bool!(release_gvl, "release_gvl")
      Util.bool!(reassemble_replies, "reassemble_replies")
      term = Util.string_or_nil!(termtype, "termtype")
      flags = Util.flag(inhibit_setlocale, FFI::NCDIRECT_OPTION_INHIBIT_SETLOCALE, "inhibit_setlocale") |
        Util.flag(inhibit_cbreak, FFI::NCDIRECT_OPTION_INHIBIT_CBREAK, "inhibit_cbreak") |
        Util.flag(drain_input, FFI::NCDIRECT_OPTION_DRAIN_INPUT, "drain_input") |
        Util.flag(no_quit_sighandlers, FFI::NCDIRECT_OPTION_NO_QUIT_SIGHANDLERS, "no_quit_sighandlers") |
        Util.flag(verbose, FFI::NCDIRECT_OPTION_VERBOSE, "verbose") |
        Util.flag(very_verbose, FFI::NCDIRECT_OPTION_VERY_VERBOSE, "very_verbose")
      check_output!(output)

      @closed = true # fino alla fine dell'init: close e at_exit ignorano l'oggetto
      @pid = Process.pid # già durante l'init: la guardia di Process.daemon riconosce il contesto di questo processo
      old_term = fp = error = nil
      own_fp = false
      go = Queue.new    # al thread di init: true per partire, poi true se il chiamante ha adottato il contesto
      ready = Queue.new # dal thread di init: il puntatore, o l'eccezione della chiamata C
      adopted = false
      start = lambda do
        old_term = ENV.fetch("TERM", nil)
        @init_relay = InitRelay.start if reassemble_replies
        InitRelay.around(@init_relay) { core ? FFI.ncdirect_core_init(term, fp, flags) : FFI.ncdirect_init(term, fp, flags) }
      end
      undo = lambda do |ptr| # nel thread di init; ptr è nil se l'init non è partito
        if ptr && !ptr.null?
          mute_stdout! if fp && mute_stop?(fp, NilClass === output)
          FFI.ncdirect_stop(ptr)
        end
      ensure
        @init_relay&.stop
        unmute_stdout!
        # il C ha già scritto termtype in TERM: un init successivo senza termtype fallirebbe
        ENV["TERM"] = old_term unless ptr.nil? || term.nil?
        Notcurses.release_context(self)
        FFI.fclose(fp) if own_fp
        @init_relay&.close
      end
      begin
        @pending_init = Util.init_thread(go, ready, start, undo)
        Notcurses.acquire_context(self)
        # con le eccezioni asincrone rimandate: arrivano a FILE* assegnato, e undo lo chiude
        Thread.handle_interrupt(Object => :never) { fp, own_fp = open_output(output) }
        # copia del core: save_init_tty e il rollback non chiamano nil? o is_a? dell'output dell'utente (ICH-789)
        output = Util.string!(output, "output") if String === output
        # ICH-610: senza un open suo del terminale, il flag del fd 1 prima dell'init, per il ripiego dopo
        stdout_nonblock = Util.nonblock?(1) if fp.null?
        # ICH-576: il terminale di prima dell'init, se il processo esce con l'init fermo nel C. La sequenza annulla
        # la tastiera kitty dell'init (non con drain_input, termdesc.c:538-543); Direct non apre lo schermo
        # alternativo (direct.c:922)
        seq = drain_input ? "" : "\e[<u"
        Thread.handle_interrupt(Object => :never) { @pending_init.tty = Util.save_init_tty(output, seq) }
        $stdout.flush if NilClass === output
        go << true
        ptr = ready.pop
        raise ptr if ptr.is_a?(Exception)
        if ptr.null?
          raise InitError, "ncdirect_init ha restituito NULL (terminfo non trovata per TERM o termtype? stdin chiuso?)"
        end

        Util.undo_nonblock(1, stdout_nonblock) # ICH-610: il ripiego senza il terminale riaperto
        @ptr = ptr
        @fp = fp
        @own_fp = own_fp
        @release_gvl = release_gvl
        @out = output_io(fp)
        @default_output = NilClass === output
        @owner = nil
        @drain_input = drain_input
        @eof_input = nil
        @input_io = nil
        @claims = [] # richieste di chiusura fisica: la esegue solo la prima (release_native!)
        @closing = false
        @closed = false
        adopted = true
      rescue Exception => e # rubocop:disable Lint/RescueException -- solo per sapere quale: Thread#kill non passa
        error = e
        raise
      ensure
        go << adopted # per prima, una sola chiamata C: né un secondo Ctrl-C né Thread#kill la saltano
        # il rollback è del thread di init: un secondo Ctrl-C esce dall'attesa, e il rollback continua; dopo un
        # segnale l'attesa ha un limite (ICH-576)
        Util.await_init(@pending_init, error) unless adopted
        @pending_init = nil if adopted
      end
    end

    # L'init in corso, finché il chiamante non adotta il contesto; nil dopo un
    # init andato a buon fine. Lo legge l'hook +at_exit+ (ICH-576).
    # @return [Util::PendingInit, nil]
    # @api private
    attr_reader :pending_init

    # Il passaggio delle risposte dell'init (ICH-820), nil senza. Lo legge
    # l'hook +at_exit+.
    # @return [InitRelay, nil]
    # @api private
    attr_reader :init_relay

    # Ripristina il terminale e libera il contesto (+ncdirect_stop+).
    # Idempotente. Prima dello stop scrive sull'output il ritorno ai colori di
    # default e agli stili normali; i {Frame} non ancora disegnati diventano
    # inutilizzabili (la loro memoria C resta allocata). Le {Image} restano
    # valide.
    #
    # Bug di 3.0.18 aggirato (direct.c:841, ICH-222): +ncdirect_stop+ scrive
    # il proprio reset (+\e[39;49m\e(B\e[m+) sullo stdout del processo anche
    # quando output è un file. Con output diverso da nil, e con output: nil
    # quando al close il fd 1 non è più il terminale riaperto (per esempio
    # dopo +$stdout.reopen+ su un file), il wrapper, durante lo stop, fa
    # puntare il fd 1 a /dev/null e poi lo rimette com'era (prima svuota
    # +$stdout+), con +dup2+. Il fd 1 è del processo: un altro thread che
    # scrive sullo stdout durante lo stop perde quell'output, ma non riceve
    # errori, anche su Ruby 3.1-3.4 (ICH-630). Con un FILE* passato
    # come output che scrive sul fd 1 il reset del C si perde, ma il wrapper
    # ha già scritto il proprio sull'output. Prima di spostare il fd 1 il
    # wrapper svuota anche gli stream di output della libc (+fflush(NULL)+,
    # ICH-560): il testo che codice C ha scritto sullo stdout della libc senza
    # svuotarlo (per esempio printf di un'estensione nativa) arriva allo
    # stdout, prima dello stop; senza questo passo lo stop lo svuoterebbe con
    # il fd 1 già su /dev/null (fbuf.h:321). Limiti: se lo stdout rifiuta la
    # scrittura (un fd non bloccante pieno, o un segnale durante la scrittura)
    # quel testo si perde; se lo stdout, o un altro stream della libc, è fermo
    # (per esempio una pipe piena che nessuno legge), close aspetta, senza
    # rilasciare il GVL. +fflush(NULL)+ svuota ogni stream di output della
    # libc, anche quelli che Direct non usa (per esempio un FILE* aperto da
    # un'estensione nativa): se uno di loro rifiuta la scrittura, la libc può
    # scartare il testo che aveva nel buffer, e un flush successivo non lo
    # scrive più (misurato con glibc). Un processo figlio creato da un
    # altro thread (spawn, fork) durante lo stop eredita il fd 1 su /dev/null
    # per tutta la sua vita. Se il fd 1 non si può spostare (per esempio senza
    # descrittori liberi) lo stop avviene lo stesso, e il reset arriva sullo
    # stdout come senza il wrapper. Un fd 1 aperto in sola lettura non si
    # sposta: se il terminale ha un reset (per esempio xterm-256color) il C
    # non riesce a scriverlo e close solleva DirectError, come senza il
    # wrapper; senza reset (per esempio vt52) close riesce.
    #
    # Un'eccezione sollevata durante +ncdirect_stop+ (per esempio un Ctrl-C)
    # esce da close, ma lascia il contesto chiuso e il registro libero: un
    # close successivo e l'hook +at_exit+ non richiamano lo stop.
    #
    # In un processo figlio creato con +fork+ lo stato C appartiene al padre:
    # close non chiama notcurses e non scrive sul terminale; segna solo il
    # contesto chiuso e libera il registro Ruby. Il testo non ancora svuotato
    # non si duplica: +fork+ (anche +Process.fork+ e <tt>IO.popen('-')</tt>)
    # svuota prima il buffer dell'output del Direct aperto, se il fork parte
    # dal thread che usa il Direct. +Process.daemon+ con il Direct aperto
    # solleva DirectError prima del fork, e il Direct va chiuso prima. Nel
    # figlio notcurses resta inutilizzabile anche dopo close (i segnali
    # restano registrati per il contesto del padre, e un nuovo init solleva
    # InitError): il figlio può solo uscire o fare +exec+.
    #
    # close si può chiamare da un gestore +trap+ (per esempio
    # <tt>trap('TERM') { d.close; exit }</tt>), anche se il gestore poi
    # torna al codice interrotto. Se il segnale ha interrotto un'operazione
    # del wrapper, reset, flush e stop avvengono alla fine dell'operazione e
    # la chiamata successiva solleva ClosedError; durante l'attesa di {#get}
    # lo stop è immediato e l'attesa solleva ClosedError. +exit!+ non esegue
    # gli +ensure+: lo stop rinviato non avviene. Il registro si libera allo
    # stop, e un nuovo contesto si può aprire dopo.
    #
    # Durante un'operazione in corso in un altro thread (per esempio
    # {#render_frame} o {#stream}) close segna subito il contesto chiuso: le
    # chiamate nuove sollevano ClosedError, e {#stream} si ferma al frame
    # successivo. Reset, flush e stop avvengono alla fine dell'operazione, nel
    # suo thread, che riceve anche l'errore dello stop. Se il processo esce
    # prima, il terminale può restare non ripristinato. Il blocco di {#stream}
    # gira fuori dalle operazioni: un Enumerator esterno lasciato a metà su
    # {#stream} non tiene lo stop in attesa (ICH-541).
    #
    # Un'eccezione asincrona (per esempio un secondo Ctrl-C) prima dello stop
    # esce da close e lascia lo stop in attesa: un close successivo o l'hook
    # +at_exit+ lo eseguono.
    #
    # @return [nil]
    # @raise [DirectError] se +ncdirect_stop+ restituisce un errore (il
    #   contesto risulta comunque chiuso); con lo stop rinviato l'errore esce
    #   dall'operazione che lo esegue
    def close
      return nil if @closed
      # niente fclose: chiuderebbe il FILE* copiato dal padre (il suo buffer è vuoto: DirectForkFlush lo
      # svuota nel padre prima del fork)
      return mark_closed!(fclose: false) unless @pid == Process.pid

      # prima di leggere il contatore delle operazioni in corso. Anche più volte: un close ripetuto (o l'hook
      # at_exit) rimette in coda uno stop che un'eccezione asincrona ha tolto dalla coda, e release_native! lo
      # esegue una volta sola
      @closing = true
      Guard.defer(self)
      Guard.settle_if_idle
    end
    alias_method :stop, :close

    # Chiusura fisica, senza operazioni del wrapper in corso: reset di colori
    # e stili, flush, +ncdirect_stop+. La esegue {#close}, o l'ultima
    # operazione in corso alla sua uscita (vedi {Guard}).
    #
    # @api private
    # @return [nil]
    # @raise [DirectError] se +ncdirect_stop+ restituisce un errore
    def release_native!
      return mark_closed!(fclose: false) unless @pid == Process.pid

      return nil if @closed

      claim = Object.new
      stopping = false
      owner = false
      begin
        # una sola esecuzione, anche se il contesto è in coda più volte: come in Context#release_native!
        @claims << claim
        return nil unless @claims.first.equal?(claim)

        owner = true # solo chi fa lo stop rimette lo stdout: un close concorrente non tocca il fd 1

        # ncdirect_stop non resetta il FILE* (solo stdout): lo fa il wrapper, prima, perché lo stop ne fa ancora
        # il flush
        FFI.ncdirect_set_fg_default(@ptr)
        FFI.ncdirect_set_bg_default(@ptr)
        FFI.ncdirect_set_styles(@ptr, 0)
        FFI.ncdirect_flush(@ptr)
        mute_stdout! if mute_stop?(@fp, @default_output)
        # prima della chiamata: Ruby consegna un Ctrl-C al suo ritorno, quando il C ha già liberato il contesto
        @closed = true
        stopping = true
        begin
          rc = FFI.ncdirect_stop(@ptr)
        ensure
          # prima di fclose: con il fd 1 chiuso all'avvio, fopen ha dato all'output il fd 1. Senza eccezioni
          # asincrone fra i due: dopo lo stop del C il registro va liberato comunque, anche se il ripristino del
          # fd 1 solleva (dup2 fallito; l'ensure esterno lo riprova)
          Thread.handle_interrupt(Object => :never) do
            unmute_stdout!
          ensure
            mark_closed!(fclose: @own_fp)
          end
        end
      ensure
        unmute_stdout! if owner
        if !stopping && @claims.first.equal?(claim) # interrotta prima dello stop (eccezione asincrona)
          # resta in attesa: lo stato prima della lista, la lista prima della coda
          @closed = false
          @claims.clear
          Guard.defer(self)
        end
      end
      # ncdirect_stop restituisce l'OR di più ritorni: qualsiasi valore diverso da 0 è un errore
      raise DirectError, "ncdirect_stop fallita (#{rc})" unless rc.zero?

      nil
    end

    # true dopo {#close}, anche con lo stop ancora in attesa della fine di
    # un'operazione in corso.
    #
    # @return [Boolean]
    def closed? = @closed || @closing

    # --- colori ---

    # Colore di primo piano RGB (+ncdirect_set_fg_rgb8+). Senza colori RGB il
    # terminale riceve il colore più vicino della palette; senza colori,
    # niente.
    #
    # @param r [Integer] 0..255
    # @param g [Integer] 0..255
    # @param b [Integer] 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] se un componente non è un Integer in 0..255
    # @raise [DirectError] se la scrittura fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def set_fg_rgb(r, g, b)
      Guard.run do
        rgb8!(r, g, b)
        Util.check!(FFI.ncdirect_set_fg_rgb8(to_ptr, r, g, b), DirectError, "ncdirect_set_fg_rgb8")
        self
      end
    end

    # Colore di sfondo RGB (+ncdirect_set_bg_rgb8+).
    #
    # @param r [Integer] 0..255
    # @param g [Integer] 0..255
    # @param b [Integer] 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] se un componente non è un Integer in 0..255
    # @raise [DirectError] se la scrittura fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def set_bg_rgb(r, g, b)
      Guard.run do
        rgb8!(r, g, b)
        Util.check!(FFI.ncdirect_set_bg_rgb8(to_ptr, r, g, b), DirectError, "ncdirect_set_bg_rgb8")
        self
      end
    end

    # Colore di primo piano da un valore 0xRRGGBB (+ncdirect_set_fg_rgb+).
    #
    # @param rgb [Integer] 0..0xffffff
    # @return [self]
    # @raise [TypeError, ArgumentError] se rgb non è un Integer in 0..0xffffff
    # @raise [DirectError] se la scrittura fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def set_fg_rgb24(rgb)
      Guard.run do
        Util.integer!(rgb, "rgb", 0..0xffffff)
        Util.check!(FFI.ncdirect_set_fg_rgb(to_ptr, rgb), DirectError, "ncdirect_set_fg_rgb")
        self
      end
    end

    # Colore di sfondo da un valore 0xRRGGBB (+ncdirect_set_bg_rgb+).
    #
    # @param rgb [Integer] 0..0xffffff
    # @return [self]
    # @raise [TypeError, ArgumentError] se rgb non è un Integer in 0..0xffffff
    # @raise [DirectError] se la scrittura fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def set_bg_rgb24(rgb)
      Guard.run do
        Util.integer!(rgb, "rgb", 0..0xffffff)
        Util.check!(FFI.ncdirect_set_bg_rgb(to_ptr, rgb), DirectError, "ncdirect_set_bg_rgb")
        self
      end
    end

    # Colore di primo piano dalla palette (+ncdirect_set_fg_palindex+). Il C
    # non confronta index con {#palette_size}.
    #
    # @param index [Integer] 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] se index non è un Integer in 0..255
    # @raise [DirectError] se il terminale non ha colori a palette o la
    #   scrittura fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def set_fg_palindex(index)
      Guard.run do
        Util.integer!(index, "index", 0...FFI::NCPALETTESIZE)
        Util.check!(FFI.ncdirect_set_fg_palindex(to_ptr, index), DirectError, "ncdirect_set_fg_palindex")
        self
      end
    end

    # Colore di sfondo dalla palette (+ncdirect_set_bg_palindex+).
    #
    # @param index [Integer] 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] se index non è un Integer in 0..255
    # @raise [DirectError] se il terminale non ha colori a palette o la
    #   scrittura fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def set_bg_palindex(index)
      Guard.run do
        Util.integer!(index, "index", 0...FFI::NCPALETTESIZE)
        Util.check!(FFI.ncdirect_set_bg_palindex(to_ptr, index), DirectError, "ncdirect_set_bg_palindex")
        self
      end
    end

    # Primo piano con il colore di default del terminale
    # (+ncdirect_set_fg_default+).
    #
    # @return [self]
    # @raise [DirectError] se la scrittura fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def set_fg_default
      Guard.run do
        Util.check!(FFI.ncdirect_set_fg_default(to_ptr), DirectError, "ncdirect_set_fg_default")
        self
      end
    end

    # Sfondo con il colore di default del terminale (+ncdirect_set_bg_default+).
    #
    # @return [self]
    # @raise [DirectError] se la scrittura fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def set_bg_default
      Guard.run do
        Util.check!(FFI.ncdirect_set_bg_default(to_ptr), DirectError, "ncdirect_set_bg_default")
        self
      end
    end

    # @return [Integer] colori della palette dichiarati dal terminale, 1 senza
    #   colori (+ncdirect_palette_size+)
    # @raise [ClosedError] se il contesto è chiuso
    def palette_size = Guard.run { FFI.ncdirect_palette_size(to_ptr) }

    # --- stili ---

    # @return [Array<Symbol>] stili che il terminale sa mostrare insieme ai
    #   colori (+ncdirect_supported_styles+)
    # @raise [ClosedError] se il contesto è chiuso
    def supported_styles = Guard.run { Util.styles_symbols(FFI.ncdirect_supported_styles(to_ptr)) }

    # @return [Array<Symbol>] stili attivi impostati con {#styles=},
    #   {#on_styles} e {#off_styles} (+ncdirect_styles+)
    # @raise [ClosedError] se il contesto è chiuso
    def styles = Guard.run { Util.styles_symbols(FFI.ncdirect_styles(to_ptr)) }

    # Imposta esattamente questi stili (+ncdirect_set_styles+). I colori non
    # cambiano.
    #
    # @param styles [Symbol, Array<Symbol>, Integer] :bold, :italic,
    #   :underline, :undercurl, :struck, oppure una maschera NCSTYLE_*; [] o 0
    #   = nessuno
    # @raise [ArgumentError] se uno stile non è valido o il terminale non lo
    #   supporta ({#supported_styles})
    # @raise [TypeError] se styles non è Symbol, Array o Integer
    # @raise [DirectError] se la scrittura fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def styles=(styles)
      Guard.run do
        ptr = to_ptr
        mask = supported_styles!(ptr, styles)
        Util.check!(FFI.ncdirect_set_styles(ptr, mask), DirectError, "ncdirect_set_styles")
      end
    end

    # Aggiunge stili a quelli attivi (+ncdirect_on_styles+).
    #
    # @param styles [Array<Symbol, Array<Symbol>, Integer>] come in {#styles=}
    # @return [self]
    # @raise [ArgumentError] se uno stile non è valido o il terminale non lo
    #   supporta
    # @raise [TypeError] se uno stile non è Symbol, Array o Integer
    # @raise [DirectError] se la scrittura fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def on_styles(*styles)
      Guard.run do
        ptr = to_ptr
        mask = supported_styles!(ptr, Util.styles_mask(styles))
        Util.check!(FFI.ncdirect_on_styles(ptr, mask), DirectError, "ncdirect_on_styles")
        self
      end
    end

    # Toglie stili da quelli attivi (+ncdirect_off_styles+). Accetta anche
    # stili non supportati dal terminale.
    #
    # @param styles [Array<Symbol, Array<Symbol>, Integer>] come in {#styles=}
    # @return [self]
    # @raise [ArgumentError] se uno stile non è valido
    # @raise [TypeError] se uno stile non è Symbol, Array o Integer
    # @raise [DirectError] se la scrittura fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def off_styles(*styles)
      Guard.run do
        mask = Util.styles_mask(styles)
        Util.check!(FFI.ncdirect_off_styles(to_ptr, mask), DirectError, "ncdirect_off_styles")
        self
      end
    end

    # --- output ---

    # Scrive text con i colori di channels (+ncdirect_putstr+). Il testo resta
    # nel buffer finché non chiami {#flush}; un testo oltre {LONG_WRITE} byte
    # può arrivare subito al terminale, con il buffer svuotato prima, senza
    # GVL (release_gvl: di {#initialize}).
    #
    # @param text [String] testo UTF-8 (anche più righe)
    # @param channels [Channels, Integer] primo piano e sfondo; 0 = colori di
    #   default. L'alpha è ignorata
    # @return [self]
    # @raise [TypeError, ArgumentError] se text o channels non sono validi
    # @raise [DirectError] se la scrittura fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def putstr(text, channels: 0)
      Guard.run do
        ptr = to_ptr
        s = Util.string!(text, "text")
        write_text(ptr, Args.channels(channels, "channels"), s)
        self
      end
    end

    # Scrive il primo EGC (carattere percepito, anche di più codepoint) di text
    # con i colori di channels (+ncdirect_putegc+); il resto di text è
    # ignorato.
    #
    # Bug di 3.0.18 aggirato: dopo uno ZWJ (U+200D) il C unisce tutto il resto
    # del testo allo stesso EGC e lo scrive; il wrapper passa al C il testo
    # solo fino al primo grapheme cluster con uno ZWJ.
    #
    # @param text [String] testo UTF-8; "" non scrive nulla
    # @param channels [Channels, Integer] come in {#putstr}
    # @return [Array(Integer, Integer)] [colonne, byte] dell'EGC scritto
    #   (newline e tab contano una colonna)
    # @raise [TypeError, ArgumentError] se text o channels non sono validi, o
    #   se text inizia con un carattere di controllo
    # @raise [DirectError] se la scrittura fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def putegc(text, channels: 0)
      Guard.run do
        ptr = to_ptr
        s = Util.zwj_segments(Util.string!(text, "text")).first
        chans = Args.channels(channels, "channels")
        sbytes = ::FFI::MemoryPointer.new(:int)
        sbytes.write_int(-1)
        cols = FFI.ncdirect_putegc(ptr, chans, s, sbytes)
        if cols.negative?
          # il C scrive sbytes solo dopo aver riconosciuto l'EGC
          if sbytes.read_int.negative?
            raise ArgumentError, "text = #{s.inspect} inizia con un carattere di controllo (o non valido nella locale)"
          end

          raise DirectError, "ncdirect_putegc fallita (#{cols})"
        end
        [cols, sbytes.read_int]
      end
    end

    # Scrive text sulla riga y, allineato rispetto alla larghezza del
    # terminale. Sostituisce +ncdirect_printf_aligned+, che in 3.0.18 scrive
    # il testo su stdout invece che sull'output e aggiunge un "\n"
    # (direct.c:818): il wrapper calcola la colonna come +ncdirect_align+,
    # sposta il cursore e chiama +ncdirect_putstr+. Non va a capo. Un testo
    # oltre {LONG_WRITE} byte può scriversi senza GVL, come in {#putstr}; il
    # movimento del cursore che lo precede resta una chiamata C, con il limite
    # dei segnali descritto in output: di {#initialize}.
    #
    # Misura text con {Notcurses.strwidth}, che aggira il bug dello ZWJ
    # (U+200D) di 3.0.18: +ncstrwidth+ conterebbe 0 colonne per tutto il testo
    # dopo uno ZWJ.
    #
    # @param text [String] testo UTF-8 senza caratteri di controllo (salvo
    #   newline e tab, contati come una colonna)
    # @param y [Integer, nil] riga, 0..INT_MAX; nil = la riga del cursore
    # @param align [Symbol] :left, :center o :right
    # @param channels [Channels, Integer] come in {#putstr}
    # @return [Integer] colonne occupate da text ({Notcurses.strwidth})
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [DirectError] se lo spostamento del cursore o la scrittura
    #   falliscono
    # @raise [ClosedError] se il contesto è chiuso
    def print_aligned(text, y: nil, align: :left, channels: 0)
      Guard.run do
        ptr = to_ptr
        s = Util.string!(text, "text")
        # NilClass === e non nil?: con nil? che mente y arriverebbe al C senza controllo (ICH-780)
        row = (NilClass === y) ? -1 : Util.nonneg_int!(y, "y")
        a = Args.align(align)
        chans = Args.channels(channels, "channels")
        width = begin
          Notcurses.strwidth(s)
        rescue ArgumentError
          raise ArgumentError, "text = #{s.inspect} contiene caratteri di controllo"
        end

        x = (a == FFI::NCALIGN_LEFT) ? 0 : aligned_x(a, width, dims[1])
        Util.check!(FFI.ncdirect_cursor_move_yx(ptr, row, x), DirectError, "ncdirect_cursor_move_yx")
        write_text(ptr, chans, s)
        width
      end
    end

    # Svuota il buffer dell'output (+ncdirect_flush+).
    #
    # @return [self]
    # @raise [DirectError] se fflush fallisce (dopo un errore glibc il FILE*
    #   non scrive più nulla)
    # @raise [ClosedError] se il contesto è chiuso
    def flush
      Guard.run do
        Util.check!(FFI.ncdirect_flush(to_ptr), DirectError, "ncdirect_flush")
        self
      end
    end

    # --- schermo ---

    # Dimensioni del terminale (+ncdirect_dim_y+, +ncdirect_dim_x+), rilette a
    # ogni chiamata. Senza un terminale di controllo valgono sempre 24x80.
    #
    # @return [Array(Integer, Integer)] [righe, colonne]
    # @raise [DirectError] se il C non riesce a leggere le dimensioni
    # @raise [ClosedError] se il contesto è chiuso
    def dims
      Guard.run do
        ptr = to_ptr
        rows = FFI.ncdirect_dim_y(ptr)
        cols = FFI.ncdirect_dim_x(ptr)
        raise DirectError, "ncdirect_dim_y/ncdirect_dim_x fallita (0)" if rows.zero? || cols.zero?

        [rows, cols]
      end
    end

    # Pulisce lo schermo e porta il cursore in alto a sinistra
    # (+ncdirect_clear+).
    #
    # @return [self]
    # @raise [DirectError] se il terminale non sa pulire lo schermo o la
    #   scrittura fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def clear
      Guard.run do
        Util.check!(FFI.ncdirect_clear(to_ptr), DirectError, "ncdirect_clear")
        self
      end
    end

    # --- cursore ---

    # Sposta il cursore (+ncdirect_cursor_move_yx+). Un asse nil resta dov'è;
    # con entrambi nil non succede nulla.
    #
    # Bug di 3.0.18 (direct.c:233, condizione invertita): per conservare la
    # colonna (x: nil) il C legge la posizione dal terminale, quindi serve
    # {#can_get_cursor?} (senza, il wrapper solleva invece di andare alla
    # colonna 0 come il C) e la chiamata attende la risposta del terminale
    # (senza timeout, con il GVL rilasciato).
    # Con y: nil su un terminale senza +hpa+ e senza tty il C va alla riga 0.
    #
    # @param y [Integer, nil] riga, 0..INT_MAX
    # @param x [Integer, nil] colonna, 0..INT_MAX
    # @return [self]
    # @raise [TypeError, ArgumentError] se y o x non sono interi >= 0
    # @raise [DirectError] se x è nil e il terminale non riporta il cursore,
    #   o se lo spostamento fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def move_cursor(y: nil, x: nil)
      Guard.run do
        ptr = to_ptr
        # NilClass === e non nil?: con nil? che mente y o x arriverebbero al C senza controllo (ICH-780)
        row = (NilClass === y) ? -1 : Util.nonneg_int!(y, "y")
        col = (NilClass === x) ? -1 : Util.nonneg_int!(x, "x")
        return self if row == -1 && col == -1
        if col == -1 && !FFI.ncdirect_canget_cursor(ptr)
          raise DirectError, "move_cursor(x: nil): senza un terminale che riporti il cursore la colonna non si conserva"
        end

        Util.check!(FFI.ncdirect_cursor_move_yx(ptr, row, col), DirectError, "ncdirect_cursor_move_yx")
        self
      end
    end

    # Rende visibile il cursore (+ncdirect_cursor_enable+). {#close} lo rende
    # comunque visibile.
    #
    # @return [self]
    # @raise [DirectError] se il terminale non lo permette
    # @raise [ClosedError] se il contesto è chiuso
    def cursor_enable
      Guard.run do
        Util.check!(FFI.ncdirect_cursor_enable(to_ptr), DirectError, "ncdirect_cursor_enable")
        self
      end
    end

    # Nasconde il cursore (+ncdirect_cursor_disable+).
    #
    # @return [self]
    # @raise [DirectError] se il terminale non lo permette
    # @raise [ClosedError] se il contesto è chiuso
    def cursor_disable
      Guard.run do
        Util.check!(FFI.ncdirect_cursor_disable(to_ptr), DirectError, "ncdirect_cursor_disable")
        self
      end
    end

    # Sposta il cursore in su, fermandosi al bordo (+ncdirect_cursor_up+).
    #
    # @param count [Integer] righe, 0..INT_MAX
    # @return [self]
    # @raise [TypeError, ArgumentError] se count non è un intero >= 0
    # @raise [DirectError] se il terminale non lo permette
    # @raise [ClosedError] se il contesto è chiuso
    def cursor_up(count: 1)
      Guard.run do
        Util.nonneg_int!(count, "count")
        Util.check!(FFI.ncdirect_cursor_up(to_ptr, count), DirectError, "ncdirect_cursor_up")
        self
      end
    end

    # Sposta il cursore in giù (+ncdirect_cursor_down+): emette count tab
    # verticali, quindi sull'ultima riga lo schermo scorre e la colonna resta.
    #
    # @param count [Integer] righe, 0..INT_MAX
    # @return [self]
    # @raise [TypeError, ArgumentError] se count non è un intero >= 0
    # @raise [DirectError] se la scrittura fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def cursor_down(count: 1)
      Guard.run do
        Util.nonneg_int!(count, "count")
        Util.check!(FFI.ncdirect_cursor_down(to_ptr, count), DirectError, "ncdirect_cursor_down")
        self
      end
    end

    # Sposta il cursore a sinistra (+ncdirect_cursor_left+).
    #
    # @param count [Integer] colonne, 0..INT_MAX
    # @return [self]
    # @raise [TypeError, ArgumentError] se count non è un intero >= 0
    # @raise [DirectError] se il terminale non lo permette
    # @raise [ClosedError] se il contesto è chiuso
    def cursor_left(count: 1)
      Guard.run do
        Util.nonneg_int!(count, "count")
        Util.check!(FFI.ncdirect_cursor_left(to_ptr, count), DirectError, "ncdirect_cursor_left")
        self
      end
    end

    # Sposta il cursore a destra (+ncdirect_cursor_right+).
    #
    # @param count [Integer] colonne, 0..INT_MAX
    # @return [self]
    # @raise [TypeError, ArgumentError] se count non è un intero >= 0
    # @raise [DirectError] se il terminale non lo permette
    # @raise [ClosedError] se il contesto è chiuso
    def cursor_right(count: 1)
      Guard.run do
        Util.nonneg_int!(count, "count")
        Util.check!(FFI.ncdirect_cursor_right(to_ptr, count), DirectError, "ncdirect_cursor_right")
        self
      end
    end

    # Posizione del cursore, letta dal terminale (+ncdirect_cursor_yx+).
    #
    # Attende la risposta del terminale alla query senza timeout, con il GVL
    # rilasciato (gli altri thread Ruby girano, ma non devono usare il
    # contesto); un input che somiglia alla risposta può falsare il risultato.
    # Limite di notcurses 3.0.18: se la risposta arriva spezzata fra due
    # letture (per esempio da una rete lenta) la chiamata non torna mai.
    #
    # @return [Array(Integer, Integer)] [y, x] a partire da 0
    # @raise [DirectError] se il terminale non riporta il cursore
    #   ({#can_get_cursor?} falso: il wrapper non chiama il C) o la lettura
    #   fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def cursor_yx
      Guard.run do
        ptr = to_ptr
        unless FFI.ncdirect_canget_cursor(ptr)
          raise DirectError, "cursor_yx: il terminale non riporta la posizione del cursore"
        end

        y = ::FFI::MemoryPointer.new(:uint)
        x = ::FFI::MemoryPointer.new(:uint)
        Util.check!(FFI.ncdirect_cursor_yx(ptr, y, x), DirectError, "ncdirect_cursor_yx")
        [y.read_uint, x.read_uint]
      end
    end

    # Salva la posizione del cursore nel terminale (+ncdirect_cursor_push+).
    # La profondità della pila dipende dal terminale (xterm: un solo posto).
    #
    # @return [self]
    # @raise [DirectError] se il terminale non lo permette
    # @raise [ClosedError] se il contesto è chiuso
    def cursor_push
      Guard.run do
        Util.check!(FFI.ncdirect_cursor_push(to_ptr), DirectError, "ncdirect_cursor_push")
        self
      end
    end

    # Ripristina la posizione salvata con {#cursor_push} (+ncdirect_cursor_pop+).
    #
    # @return [self]
    # @raise [DirectError] se il terminale non lo permette
    # @raise [ClosedError] se il contesto è chiuso
    def cursor_pop
      Guard.run do
        Util.check!(FFI.ncdirect_cursor_pop(to_ptr), DirectError, "ncdirect_cursor_pop")
        self
      end
    end

    # --- linee e box ---

    # Linea orizzontale dal cursore, con i colori interpolati da channels a to
    # (+ncdirect_hline_interp+). Il C non controlla il bordo dello schermo: a
    # fine riga il terminale va a capo. L'ultimo carattere non arriva del tutto
    # a to; un lato default e l'altro no interpola dal nero.
    #
    # @param egc [String] un solo carattere largo una colonna
    # @param len [Integer] caratteri, 1..{MAX_LINE}
    # @param channels [Channels, Integer] colori del primo carattere (RGB o
    #   default, non palette)
    # @param to [Channels, Integer] colori verso cui interpolare
    # @return [self]
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [DirectError] se la scrittura fallisce
    # @raise [ClosedError] se il contesto è chiuso
    def hline(egc, len, channels: 0, to: channels)
      Guard.run do
        ptr = to_ptr
        s = Args.line_egc(egc)
        Util.integer!(len, "len", 1..MAX_LINE)
        c1 = Args.line_channels(channels, "channels")
        c2 = Args.line_channels(to, "to")
        Util.check!(FFI.ncdirect_hline_interp(ptr, s, len, c1, c2), DirectError, "ncdirect_hline_interp")
        self
      end
    end

    # Linea verticale dal cursore verso il basso, con i colori interpolati da
    # channels a to (+ncdirect_vline_interp+). Lo schermo scorre se serve.
    # L'interpolazione è a passi interi: con differenze piccole o linee lunghe
    # il colore non cambia.
    #
    # @param egc [String] un solo carattere largo una colonna
    # @param len [Integer] caratteri, 1..{MAX_LINE}
    # @param channels [Channels, Integer] come in {#hline}
    # @param to [Channels, Integer] come in {#hline}
    # @return [self]
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [DirectError] se la scrittura o un movimento del cursore falliscono
    # @raise [ClosedError] se il contesto è chiuso
    def vline(egc, len, channels: 0, to: channels)
      Guard.run do
        ptr = to_ptr
        s = Args.line_egc(egc)
        Util.integer!(len, "len", 1..MAX_LINE)
        c1 = Args.line_channels(channels, "channels")
        c2 = Args.line_channels(to, "to")
        Util.check!(FFI.ncdirect_vline_interp(ptr, s, len, c1, c2), DirectError, "ncdirect_vline_interp")
        self
      end
    end

    # Box di rows x cols celle con l'angolo in alto a sinistra sul cursore
    # (+ncdirect_light_box+, +ncdirect_heavy_box+, +ncdirect_rounded_box+,
    # +ncdirect_double_box+, +ncdirect_ascii_box+, +ncdirect_box+). Alla fine il
    # cursore è dopo l'angolo in basso a destra. I lati interpolano sempre fra i
    # colori degli angoli (il C ignora NCBOXGRAD_*); il C non controlla il bordo
    # dello schermo.
    #
    # @param rows [Integer] righe, 2..{MAX_LINE}
    # @param cols [Integer] colonne, 2..{MAX_LINE}
    # @param set [Symbol, String] :light, :heavy, :rounded, :double, :ascii,
    #   oppure 6 caratteri larghi una colonna: angoli in alto a sinistra, in
    #   alto a destra, in basso a sinistra, in basso a destra, lato orizzontale,
    #   lato verticale
    # @param ul [Channels, Integer] colori dell'angolo in alto a sinistra (RGB
    #   o default, non palette)
    # @param ur [Channels, Integer] angolo in alto a destra
    # @param ll [Channels, Integer] angolo in basso a sinistra
    # @param lr [Channels, Integer] angolo in basso a destra
    # @param hide [Symbol, Array<Symbol>] lati da non disegnare: :top, :right,
    #   :bottom, :left
    # @param corners [Integer] lati adiacenti disegnati che servono per
    #   disegnare un angolo: 0 = sempre, 1, 2, 3 = mai
    # @return [self]
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [DirectError] se la scrittura fallisce (per esempio caratteri non
    #   rappresentabili nella locale); l'output resta parziale
    # @raise [ClosedError] se il contesto è chiuso
    def box(rows, cols, set: :light, ul: 0, ur: ul, ll: ul, lr: ul, hide: [], corners: 0)
      Guard.run do
        ptr = to_ptr
        Util.integer!(rows, "rows", 2..MAX_LINE)
        Util.integer!(cols, "cols", 2..MAX_LINE)
        corner = [ul, ur, ll, lr].zip(%w[ul ur ll lr]).map { |v, name| Args.line_channels(v, name) }
        # copia del core prima di reduce: Array(hide) chiamerebbe to_ary/to_a di un oggetto dell'utente (ICH-789)
        ctlword = Util.list(hide).reduce(0) { |m, edge| m | Util.enum_value(BOX_EDGES, edge, "hide") } |
          (Util.integer!(corners, "corners", 0..3) << FFI::NCBOXCORNER_SHIFT)
        rc = case set
        when :light then FFI.ncdirect_light_box(ptr, *corner, rows, cols, ctlword)
        when :heavy then FFI.ncdirect_heavy_box(ptr, *corner, rows, cols, ctlword)
        when :rounded then FFI.ncdirect_rounded_box(ptr, *corner, rows, cols, ctlword)
        when :double then FFI.ncdirect_double_box(ptr, *corner, rows, cols, ctlword)
        when :ascii then FFI.ncdirect_ascii_box(ptr, *corner, rows, cols, ctlword)
        when String then FFI.ncdirect_box(ptr, *corner, box_chars(set), rows, cols, ctlword)
        else
          raise ArgumentError, "set = #{Util.shown(set)} non valido: usa uno di " \
                               "#{BOX_STYLES.map(&:inspect).join(", ")} o 6 caratteri"
        end
        Util.check!(rc, DirectError, "ncdirect_box")
        self
      end
    end

    # --- input ---

    # Legge un evento di input (+ncdirect_get_nblock+).
    #
    # L'attesa non avviene dentro il C: il wrapper attende con +IO#wait_readable+
    # sul descrittore di +ncdirect_inputready_fd+, che rilascia il GVL.
    #
    # @param timeout [Numeric, nil] secondi di attesa massima, 0..2147483647
    #   (2^31 - 1, circa 68 anni); nil = senza limite; 0 = non attende
    # @return [Input, nil] l'evento, o nil se il timeout scade. A fine input
    #   (stdin chiuso, o Ctrl+D letto da {#readline}) restituisce un evento con
    #   id {Key::EOF}, poi lo stesso evento a ogni chiamata
    # @raise [InputError] se il contesto scarta l'input (drain_input: true)
    # @raise [TypeError, ArgumentError] se timeout non è un numero in
    #   0..2147483647
    # @raise [ClosedError] se il contesto è chiuso, anche durante l'attesa
    def get(timeout: nil)
      to_ptr
      timeout = Util.float!(timeout, "timeout", Util::TIMEOUT) unless NilClass === timeout
      raise InputError, "ncdirect_get: l'input è scartato (drain_input: true)" if @drain_input
      return @eof_input if @eof_input

      # la guardia copre la lettura C, non l'attesa: un close durante l'attesa ferma subito il contesto
      wait_input(timeout) do
        Guard.run do
          ni = FFI::NcInput.new
          id = FFI.ncdirect_get_nblock(to_ptr, ni)
          # (uint32_t)-1 senza drain: EOF già consumato dal C (da readline, o una seconda volta)
          if id == 0xffff_ffff
            ni = FFI::NcInput.new
            ni[:id] = FFI::NCKEY_EOF
            id = FFI::NCKEY_EOF
          end
          next nil if id.zero?

          input = Input.new(ni)
          @eof_input = input if id == FFI::NCKEY_EOF
          input
        end
      end
    end

    # Descrittore che diventa leggibile quando c'è input
    # (+ncdirect_inputready_fd+). Non chiuderlo: è di notcurses, e {#close} lo
    # chiude.
    #
    # @return [Integer]
    # @raise [InputError] se il descrittore non è disponibile
    # @raise [ClosedError] se il contesto è chiuso
    def inputready_fd
      Guard.run do
        Util.check!(FFI.ncdirect_inputready_fd(to_ptr), InputError, "ncdirect_inputready_fd")
      end
    end

    # Legge una riga dopo aver scritto prompt, con un editing minimo
    # (+ncdirect_readline+): Backspace cancella l'ultimo carattere, frecce,
    # Ctrl+A, Ctrl+E.
    #
    # Serve un terminale che riporti il cursore ({#can_get_cursor?}). Attende
    # senza timeout fino a Invio o Ctrl+D, con il GVL rilasciato: gli altri
    # thread Ruby girano (ma non devono usare il contesto), i segnali vengono
    # serviti al ritorno.
    #
    # @param prompt [String] testo da scrivere prima della riga
    # @return [String, nil] la riga senza il newline; nil a fine input (Ctrl+D
    #   o stdin chiuso senza testo) o se la lettura fallisce
    # @raise [InputError] se il contesto scarta l'input (drain_input: true)
    # @raise [DirectError] se il terminale non riporta il cursore (il wrapper
    #   non chiama il C)
    # @raise [TypeError, ArgumentError] se prompt non è una String valida
    # @raise [ClosedError] se il contesto è chiuso
    def readline(prompt: "")
      Guard.run do
        ptr = to_ptr
        text = Util.string!(prompt, "prompt")
        raise InputError, "ncdirect_readline: l'input è scartato (drain_input: true)" if @drain_input
        return nil if @eof_input
        unless FFI.ncdirect_canget_cursor(ptr)
          raise DirectError, "readline: il terminale non riporta la posizione del cursore"
        end

        Util.take_string(FFI.ncdirect_readline(ptr, text))
      end
    end

    # --- immagini ---

    # Carica, scala e disegna un'immagine dalla posizione del cursore
    # (+ncdirect_render_image+). L'output scorre se serve; ogni riga finisce
    # con un newline e i colori tornano quelli di prima. Con il blitter :pixel,
    # o con align :center/:right su un terminale senza hpa, il C chiede la
    # posizione del cursore al terminale e la attende senza il GVL.
    #
    # @param path [String] file immagine (qualsiasi formato di ffmpeg)
    # @param align [Symbol] :left, :center o :right rispetto al terminale
    # @param blitter [Symbol, Integer] :default, :ascii, :half, :quad,
    #   :sextant, :octant, :braille, :pixel (degrada se non disponibile)
    # @param scale [Symbol, Integer] :scale, :stretch, :none, :scale_hires,
    #   :none_hires
    # @return [self]
    # @raise [DirectError] se il file non si apre o non si decodifica, se il
    #   contesto è senza multimedia (core: true), se l'immagine è più piccola di
    #   una cella o se la scrittura fallisce
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se il contesto è chiuso
    def render_image(path, align: :left, blitter: :default, scale: :scale)
      Guard.run do
        ptr = to_ptr
        file = Args.path(path)
        rc = FFI.ncdirect_render_image(ptr, file, Args.align(align), Args.blitter(blitter), Util.scale_value(scale))
        Util.check!(rc, DirectError, "ncdirect_render_image(#{file.inspect})")
        self
      end
    end

    # Carica e scala un'immagine senza disegnarla (+ncdirect_render_frame+):
    # la disegna {Frame#raster}. La chiamata C apre e legge il file senza il
    # GVL: gli altri thread Ruby girano, ma non devono usare lo stesso contesto
    # finché la chiamata non torna. Un {#close} durante la chiamata (da un
    # altro thread o dall'hook at_exit) rinvia lo stop al suo ritorno: il frame
    # restituito risulta già chiuso. Un'eccezione asincrona (Ctrl-C,
    # Thread#raise, Timeout) sveglia la chiamata C e arriva al suo ritorno:
    # render_frame abbandona il frame eventualmente creato, come {Frame#close}
    # (la memoria C resta allocata: in 3.0.18 non esiste un free sicuro).
    #
    # @param path [String] file immagine
    # @param blitter [Symbol, Integer] come in {#render_image}
    # @param scale [Symbol, Integer] come in {#render_image}
    # @param max_rows [Integer] righe massime, 0..INT_MAX; 0 = il terminale. Il
    #   C lo ignora se supera l'altezza dell'immagine in pixel del blitter
    # @param max_cols [Integer] colonne massime (come max_rows)
    # @return [Frame]
    # @raise [DirectError] se il file non si apre o non si decodifica, se il
    #   contesto è senza multimedia o se l'immagine è più piccola di una cella
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se il contesto è chiuso
    def render_frame(path, blitter: :default, scale: :scale, max_rows: 0, max_cols: 0)
      Guard.run do
        ptr = to_ptr
        file = Args.path(path)
        b = Args.blitter(blitter)
        s = Util.scale_value(scale)
        Util.nonneg_int!(max_rows, "max_rows")
        Util.nonneg_int!(max_cols, "max_cols")
        Util.create_resource do
          v = FFI.ncdirect_render_frame(ptr, file, b, s, max_rows, max_cols)
          raise DirectError, "ncdirect_render_frame(#{file.inspect}) ha restituito NULL" if v.null?

          Frame.new(v, self)
        end
      end
    end

    # Carica un'immagine o un video da renderizzare più volte
    # (+ncdirectf_from_file+). La chiamata C apre e legge il file senza il GVL:
    # gli altri thread Ruby girano, ma non devono usare lo stesso contesto
    # finché la chiamata non torna. Un'eccezione asincrona (Ctrl-C,
    # Thread#raise, Timeout) sveglia la chiamata C (per esempio l'apertura di
    # una FIFO senza writer) e arriva al suo ritorno: load_image libera
    # l'immagine eventualmente creata, che chiude il file, prima di
    # sollevarla. Limite: su Ruby 3.1, 3.2 e 3.3 l'Interrupt di un segnale
    # (Ctrl-C) non si rimanda, e l'immagine creata dal C può restare
    # allocata, con il file aperto, fino alla fine del processo. Su ogni
    # versione un'eccezione arrivata proprio al ritorno di load_image, dopo
    # la consegna dell'immagine, la lascia allocata allo stesso modo.
    #
    # @param path [String] file immagine o video
    # @return [Image] senza blocco; con un blocco, il valore del blocco
    #   (l'immagine viene chiusa alla fine)
    # @raise [DirectError] se il file non si apre o non si decodifica, o se il
    #   processo non ha il multimedia
    # @raise [TypeError, ArgumentError] se path non è valido
    # @raise [ClosedError] se il contesto è chiuso
    def load_image(path, &block) = Util.create_resource(block) { Image.new(self, path) }

    # Disegna tutti i frame di un video (o di una GIF animata) uno sopra
    # l'altro, alla velocità della decodifica: per rallentare, attendi nel
    # blocco. Reimplementa +ncdirect_stream+, che in 3.0.18 ignora il ritorno
    # del callback (direct.c:1588) e non si può fermare: qui basta +break+ nel
    # blocco. Prima di ogni frame il cursore sale di tutta l'altezza del frame
    # precedente: con i frame più stretti del terminale +ncdirect_stream+ sale
    # di una riga in meno e ogni frame scende di una riga. Con il blitter
    # :pixel i frame precedenti non vengono tolti dal terminale (il C usa una
    # funzione interna) e ogni frame attende la posizione del cursore come
    # {Frame#raster}.
    #
    # Con il blitter :pixel, su un terminale con la grafica a pixel
    # ({#can_pixel?}), prima di ogni frame stream fa posto sotto il cursore: il
    # cursore scende di tante righe quante ne ha il frame (lo schermo scorre se
    # serve) e risale. Così il frame parte dalla riga del cursore e non finisce
    # sull'ultima riga dello schermo: sotto resta una riga libera, dove il C
    # lascia il cursore, e ogni frame occupa le righe del primo. Senza questo
    # passo un frame che non entra sotto il cursore finirebbe sull'ultima riga
    # (direct.c:442-448), il C manderebbe una CUP alla riga sotto lo schermo
    # (direct.c:607-613) e la riga del frame successivo dipenderebbe dal
    # terminale: alcuni fanno scorrere lo schermo dopo un bitmap sull'ultima
    # riga (termdesc.h:165-166), altri no, e la posizione del cursore è la
    # stessa nei due casi. {#render_image} e {Frame#raster} non fanno posto: lì
    # un frame che non entra sotto il cursore finisce sull'ultima riga. Il
    # costo è di pochi byte per frame (un carattere VT per riga e una CUU),
    # senza altre query al terminale. Un frame alto quanto lo schermo non
    # lascia una riga libera: il C lo porta alla riga 0 (direct.c:444), e
    # sui terminali che scorrono dopo un bitmap sull'ultima riga lo schermo
    # scorre di una riga a ogni frame. Bug di 3.0.18, non aggirato: se il
    # cursore è sulla riga 2 (la terza) il frame alto quanto lo schermo parte
    # dalla riga 1, perché il C chiede lo scorrimento di una riga con un a capo
    # dopo aver già portato il cursore alla riga 0 (direct.c:452-455,
    # internal.h:1853-1862). Avvia lo stream con il cursore a inizio
    # riga: con align :left il primo frame parte dalla colonna del cursore, i
    # successivi dalla colonna 0.
    #
    # Frame di altezze diverse (ICH-567): dopo un frame alto quanto lo schermo
    # ogni frame successivo parte dalla riga 0 dello schermo, anche se è più
    # basso e se il primo frame era partito da un'altra riga. Il frame alto
    # lascia il cursore sull'ultima riga, stream risale della sua altezza e il
    # cursore si ferma in cima: da lì in poi la riga di partenza è la 0. Non
    # è garantito che i frame bassi tornino sulle righe del primo: il frame
    # alto può aver fatto scorrere lo schermo, di una quantità che dipende dal
    # terminale e dalla riga di partenza (anche zero), e stream non può
    # saperla, perché dopo un bitmap sull'ultima riga la posizione del cursore
    # è la stessa sui terminali che scorrono e su quelli che non scorrono.
    #
    # Thread: l'apertura del file e la decodifica di ogni frame avvengono senza
    # il GVL, come in {#load_image}: gli altri thread Ruby girano, ma non devono
    # usare lo stesso contesto finché il metodo non torna. Il blocco gira
    # fuori dalle operazioni del wrapper (ICH-541): un {#close} durante il
    # blocco (dal blocco, da un gestore +trap+ o da un altro thread) ferma
    # notcurses subito, e lo stream solleva ClosedError prima del frame
    # successivo. Un close durante il disegno o la decodifica di un frame
    # (da un gestore +trap+, da un altro thread o dall'hook at_exit) ferma lo
    # stream con ClosedError; lo stop avviene alla fine di quel passo. Un
    # Enumerator esterno lasciato a metà (+to_enum(:stream, path)+) non
    # tiene lo stop in attesa, ma l'immagine aperta da stream resta allocata
    # finché l'Enumerator non riprende.
    #
    # @param path [String] file video o immagine
    # @param align [Symbol] :left, :center o :right
    # @param blitter [Symbol, Integer] come in {#render_image}
    # @param scale [Symbol, Integer] come in {#render_image}
    # @yieldparam index [Integer] indice del frame appena disegnato, da 0
    # @return [self] (con +break+, il valore di break)
    # @raise [DirectError] se il file non si apre, se un frame non si
    #   renderizza o non si decodifica, se la scrittura fallisce, o se con
    #   :pixel il cursore non si sposta per fare posto al frame o non risale
    #   sul frame precedente (il frame già creato non si libera: vedi {Frame})
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se il contesto è chiuso
    def stream(path, align: :left, blitter: :default, scale: :scale)
      # il blocco gira fuori dalle operazioni (ICH-541): un Fiber sospeso nel blocco (un Enumerator esterno) non
      # tiene un'operazione in corso, e attraverso lo yield non resta nessun puntatore del contesto
      bitmap = stream_bitmap?(align, blitter, scale)
      load_image(path) do |image|
        rows = index = 0
        more = true
        while more # non loop: inghiottirebbe una StopIteration del blocco
          rows = stream_frame(image, rows, bitmap, align, blitter, scale)
          yield index if block_given?
          index += 1
          more = stream_decode(image)
        end
      end
      flush
    end

    # --- capacità ---

    # Capacità del terminale (+ncdirect_capabilities+), copiate.
    # @return [Capabilities]
    # @raise [ClosedError] se il contesto è chiuso
    def capabilities = Guard.run { Capabilities.new(FFI.ncdirect_capabilities(to_ptr)) }

    # Nome (e versione, se nota) del terminale rilevato
    # (+ncdirect_detected_terminal+).
    # @return [String, nil] i byte che non sono UTF-8 valido (per esempio
    #   nella versione inviata dal terminale) diventano U+FFFD
    # @raise [ClosedError] se il contesto è chiuso
    def detected_terminal = Guard.run { Util.take_string(FFI.ncdirect_detected_terminal(to_ptr)) }

    # @return [Boolean] UTF-8 disponibile (+ncdirect_canutf8+)
    # @raise [ClosedError] se il contesto è chiuso
    def can_utf8? = Guard.run { FFI.ncdirect_canutf8(to_ptr) }

    # @return [Boolean] colori RGB a 24 bit (+ncdirect_cantruecolor+)
    # @raise [ClosedError] se il contesto è chiuso
    def can_truecolor? = Guard.run { FFI.ncdirect_cantruecolor(to_ptr) }

    # @return [Boolean] palette modificabile (+ncdirect_canchangecolor+); in
    #   modalità direct non c'è un'API per cambiarla
    # @raise [ClosedError] se il contesto è chiuso
    def can_change_color? = Guard.run { FFI.ncdirect_canchangecolor(to_ptr) }

    # @return [Boolean] dissolvenze possibili (+ncdirect_canfade+)
    # @raise [ClosedError] se il contesto è chiuso
    def can_fade? = Guard.run { FFI.ncdirect_canfade(to_ptr) }

    # @return [Boolean] caricamento di immagini disponibile
    #   (+ncdirect_canopen_images+): dipende dal processo, non dal contesto
    # @raise [ClosedError] se il contesto è chiuso
    def can_open_images? = Guard.run { FFI.ncdirect_canopen_images(to_ptr) }

    # @return [Boolean] caricamento di video disponibile (+ncdirect_canopen_videos+)
    # @raise [ClosedError] se il contesto è chiuso
    def can_open_videos? = Guard.run { FFI.ncdirect_canopen_videos(to_ptr) }

    # @return [Boolean] semiblocchi disponibili (+ncdirect_canhalfblock+:
    #   in 3.0.18 equivale a {#can_utf8?})
    # @raise [ClosedError] se il contesto è chiuso
    def can_halfblock? = Guard.run { FFI.ncdirect_canhalfblock(to_ptr) }

    # @return [Boolean] quadranti disponibili (+ncdirect_canquadrant+)
    # @raise [ClosedError] se il contesto è chiuso
    def can_quadrant? = Guard.run { FFI.ncdirect_canquadrant(to_ptr) }

    # @return [Boolean] sestanti disponibili (+ncdirect_cansextant+)
    # @raise [ClosedError] se il contesto è chiuso
    def can_sextant? = Guard.run { FFI.ncdirect_cansextant(to_ptr) }

    # @return [Boolean] ottanti disponibili (+ncdirect_canoctant+)
    # @raise [ClosedError] se il contesto è chiuso
    def can_octant? = Guard.run { FFI.ncdirect_canoctant(to_ptr) }

    # @return [Boolean] Braille disponibile (+ncdirect_canbraille+)
    # @raise [ClosedError] se il contesto è chiuso
    def can_braille? = Guard.run { FFI.ncdirect_canbraille(to_ptr) }

    # @return [Boolean] grafica a pixel disponibile (+ncdirect_check_pixel_support+);
    #   falso senza un tty
    # @raise [ClosedError] se il contesto è chiuso
    def can_pixel? = Guard.run { FFI.ncdirect_check_pixel_support(to_ptr).positive? }

    # @return [Boolean] il terminale può riportare la posizione del cursore:
    #   serve un tty con la capability u7 (+ncdirect_canget_cursor+). Non
    #   garantisce che il terminale risponda davvero
    # @raise [ClosedError] se il contesto è chiuso
    def can_get_cursor? = Guard.run { FFI.ncdirect_canget_cursor(to_ptr) }

    # Immagine o video caricato in memoria (+ncdirectf*+, cioè un +ncvisual+),
    # da renderizzare più volte con {#render}. Non dipende dal contesto con cui
    # è stata caricata: resta valida anche dopo {Direct#close}. Chiudila con
    # {#close} (o usa il blocco di {Direct#load_image}): il GC non la libera.
    class Image
      include Resource
      extend Resource::ClassMethods

      # Carica il file (+ncdirectf_from_file+). Usa di solito {Direct#load_image}.
      # La chiamata C apre e legge il file senza il GVL: gli altri thread Ruby
      # girano, ma non devono usare lo stesso contesto finché la chiamata non
      # torna. Un'eccezione asincrona (Ctrl-C, Thread#raise, Timeout) sveglia
      # la chiamata C e arriva al suo ritorno: new libera l'immagine
      # eventualmente creata, che chiude il file, prima di sollevarla. Limite:
      # su Ruby 3.1, 3.2 e 3.3 l'Interrupt di un segnale (Ctrl-C) non si
      # rimanda, e l'immagine creata dal C può restare allocata, con il file
      # aperto, fino alla fine del processo. Su ogni versione un'eccezione
      # arrivata proprio al ritorno di new la lascia allocata allo stesso modo.
      #
      # @param direct [Direct] contesto aperto
      # @param path [String] file immagine o video
      # @raise [DirectError] se il file non si apre o non si decodifica, o se il
      #   processo non ha il multimedia
      # @raise [TypeError, ArgumentError] se un argomento non è valido
      # @raise [ClosedError] se direct è chiuso
      def initialize(direct, path)
        Guard.run do
          dptr = Util.ptr_of(direct, Direct, "direct")
          file = Args.path(path)
          Util.create_resource do
            ptr = FFI.ncdirectf_from_file(dptr, file)
            if ptr.null?
              raise DirectError, "ncdirectf_from_file(#{file.inspect}) ha restituito NULL (file mancante o non " \
                                 "decodificabile? contesto senza multimedia?)"
            end

            @ptr = ptr
            @closed = false
            @owner = nil
            self
          end
        end
      end

      # Libera l'immagine (+ncdirectf_free+). Idempotente; i {Frame} già
      # renderizzati restano validi.
      # @return [nil]
      def close
        Guard.run do
          return nil if @closed

          @closed = true
          FFI.ncdirectf_free(@ptr)
          nil
        end
      end
      alias_method :free, :close

      # Scala l'immagine per il terminale senza disegnarla (+ncdirectf_render+):
      # la disegna {Frame#raster}. L'immagine resta riusabile.
      #
      # @param direct [Direct] contesto aperto
      # @param blitter [Symbol, Integer] come in {Direct#render_image}
      # @param scale [Symbol, Integer] come in {Direct#render_image}
      # @return [Frame]
      # @raise [DirectError] se il render fallisce (per esempio un'immagine più
      #   piccola di una cella con scale: :none)
      # @raise [TypeError, ArgumentError] se un argomento non è valido
      # @raise [ClosedError] se l'immagine o direct sono chiusi
      def render(direct, blitter: :default, scale: :scale)
        Guard.run do
          dptr = Util.ptr_of(direct, Direct, "direct")
          vopts = Args.visual_options(blitter, scale)
          v = FFI.ncdirectf_render(dptr, to_ptr, vopts)
          raise DirectError, "ncdirectf_render ha restituito NULL" if v.null?

          Frame.new(v, direct)
        end
      end

      # Geometria di un render (+ncdirectf_geom+). Senza un tty usa
      # LINES/COLUMNS mentre il render usa 24x80: le dimensioni affidabili sono
      # quelle di {Frame#dims}.
      #
      # @param direct [Direct] contesto aperto
      # @param blitter [Symbol, Integer] come in {Direct#render_image}
      # @param scale [Symbol, Integer] come in {Direct#render_image}
      # @return [Visual::Geometry] i campi di +ncvgeom+, come
      #   {Visual#geometry}: pixy/pixx = pixel dell'immagine, rcelly/rcellx =
      #   celle del render, scaley/scalex = pixel per cella, blitter = il
      #   blitter scelto, ...
      # @raise [DirectError] se il blitter non è disponibile
      # @raise [TypeError, ArgumentError] se un argomento non è valido
      # @raise [ClosedError] se l'immagine o direct sono chiusi
      def geometry(direct, blitter: :default, scale: :scale)
        Guard.run do
          dptr = Util.ptr_of(direct, Direct, "direct")
          vopts = Args.visual_options(blitter, scale)
          g = FFI::NcVgeom.new
          Util.check!(FFI.ncdirectf_geom(dptr, to_ptr, vopts, g), DirectError, "ncdirectf_geom")
          Visual::Geometry.new(g)
        end
      end
    end

    # Immagine già scalata, pronta da disegnare una sola volta (+ncdirectv*+:
    # un piano senza pila). La crea {Direct#render_frame} o {Image#render}.
    #
    # Si libera solo disegnandola con {#raster}: {#close} la abbandona senza
    # liberarla, e lo stesso succede ai frame non disegnati quando il contesto
    # si chiude (ICH-222, won't fix). In 3.0.18 non esiste un free sicuro:
    # +ncdirect_raster_frame+ la libera con +free_plane+, che la libreria non
    # esporta; +ncplane_destroy+ legge il contesto notcurses del piano, che un
    # ncdirectv non ha, e va in crash; +ncdirectf_free+ libera un'altra
    # struttura (l'{Image}). Liberare a mano i campi interni del piano
    # dipenderebbe dal layout della struct. Per non perdere memoria disegna
    # ogni frame che crei.
    class Frame
      include Resource

      # @param ptr [::FFI::Pointer] ncdirectv* restituito dal C
      # @param direct [Direct] contesto che lo disegnerà
      # @api private
      def initialize(ptr, direct)
        @ptr = ptr
        @closed = false
        @owner = direct
      end

      # @return [Array(Integer, Integer)] [righe, colonne] del frame
      #   (+ncplane_dim_yx+)
      # @raise [ClosedError] se il frame è già stato disegnato o abbandonato, o
      #   se il contesto è chiuso
      def dims
        Guard.run do
          rows = ::FFI::MemoryPointer.new(:uint)
          cols = ::FFI::MemoryPointer.new(:uint)
          FFI.ncplane_dim_yx(to_ptr, rows, cols)
          [rows.read_uint, cols.read_uint]
        end
      end

      # Disegna il frame dalla riga del cursore e lo libera
      # (+ncdirect_raster_frame+). Ogni riga finisce con un newline; con :center
      # e :right un frame più largo del terminale parte dalla colonna 0. Dopo la
      # chiamata il frame è chiuso, anche se fallisce. Con il blitter :pixel, o
      # con align :center/:right su un terminale senza hpa, il C chiede la
      # posizione del cursore al terminale e la attende senza il GVL.
      #
      # @param align [Symbol] :left, :center o :right
      # @return [nil]
      # @raise [DirectError] se la scrittura fallisce
      # @raise [ArgumentError] se align non è valido (il frame resta usabile)
      # @raise [ClosedError] se il frame è già stato disegnato o abbandonato, o
      #   se il contesto è chiuso
      def raster(align: :left)
        Guard.run do
          ptr = to_ptr
          dptr = Util.ptr_of(@owner, Direct, "direct")
          a = Args.align(align)
          @closed = true # il C libera il piano su tutti i percorsi: un secondo raster sarebbe un double free
          Util.check!(FFI.ncdirect_raster_frame(dptr, ptr, a), DirectError, "ncdirect_raster_frame")
          nil
        end
      end

      # Abbandona il frame senza disegnarlo. La memoria C resta allocata: in
      # 3.0.18 non esiste un free sicuro (vedi la descrizione della classe).
      # Idempotente.
      # @return [nil]
      def close
        @closed = true
        nil
      end
    end

    private

    # Controlli di {#stream} e scelta del bitmap.
    # @return [Boolean] true se i frame sono bitmap
    def stream_bitmap?(align, blitter, scale)
      Guard.run do
        ptr = to_ptr
        Args.align(align)
        vopts = Args.visual_options(blitter, scale)
        # il C disegna un bitmap con queste due condizioni (lookup_blitset, blit.c:1320-1328); senza la grafica a
        # pixel :pixel degrada a un blitter di celle, e lo stream resta quello delle celle
        vopts[:blitter] == FFI::NCBLIT_PIXEL && FFI.ncdirect_check_pixel_support(ptr).positive?
      end
    end

    # Un frame di {#stream}: risalita sul frame precedente (rows righe),
    # render e raster.
    # @return [Integer] righe del frame
    def stream_frame(image, rows, bitmap, align, blitter, scale)
      Guard.run do
        # a ogni frame: un close arrivato durante il blocco o il frame precedente ferma qui lo stream (ClosedError)
        ptr = to_ptr
        # il raster lascia il cursore sotto il frame (direct.c:558), non sull'ultima
        # riga come presume ncdirect_stream (direct.c:1550-1559). Con le celle ritorno ignorato come nel C;
        # con un bitmap una risalita fallita solleva DirectError, come i movimenti qui sotto
        if rows.positive?
          bitmap ? cursor_up(count: rows) : FFI.ncdirect_cursor_up(ptr, rows)
        end
        frame = image.render(self, blitter: blitter, scale: scale)
        rows, = frame.dims
        # dopo un bitmap che finisce sull'ultima riga il C manda una CUP sotto lo schermo (direct.c:607-613): lo
        # schermo scorre o no secondo il terminale, e il cursore è nello stesso punto nei due casi. Quindi il
        # bitmap non deve finire lì: il cursore scende di rows righe (VT: lo schermo scorre se serve, la colonna
        # resta) e risale, e sotto il frame resta una riga libera. Un frame alto quanto lo schermo non ha una riga
        # libera: il C lo porta alla riga 0 (direct.c:444) e lascia il cursore sull'ultima riga; la risalita qui
        # sopra si ferma poi alla riga 0, da dove partono i frame successivi (ICH-567). Un movimento fallito
        # solleva DirectError: il frame partirebbe da un'altra riga
        if bitmap && rows < FFI.ncdirect_dim_y(ptr)
          cursor_down(count: rows)
          cursor_up(count: rows)
        end
        frame.raster(align: align)
        rows
      end
    end

    # Decodifica il frame successivo di {#stream}. L'immagine non usa il
    # contesto (ncdirectf_from_file è ncvisual_from_file, direct.c:1596-1598;
    # ffmpeg_decode legge solo i dati del visual, ffmpeg.c:309-330); la
    # decodifica sta in un'operazione perché un close dal blocco o da un altro
    # thread fermi lo stream qui, con ClosedError.
    # @return [Boolean] true se c'è un altro frame
    def stream_decode(image)
      Guard.run do
        to_ptr
        rc = FFI.ncvisual_decode(image.to_ptr)
        Util.check!(rc, DirectError, "ncvisual_decode")
        rc.zero?
      end
    end

    # +ncdirect_stop+ scrive il proprio reset sullo stdout della libc anche
    # con un altro output (direct.c:841): fino a unmute_stdout! il fd 1 punta
    # a /dev/null. Il fd salvato sta in @muted_stdout, non in una variabile
    # locale: un'eccezione asincrona arrivata a metà non lascia lo stdout su
    # /dev/null, perché unmute_stdout! gira nell'ensure. Con il fd 1 chiuso
    # non c'è niente da proteggere. Il fd 1 si sposta con dup2, non con
    # IO#reopen: su Ruby 3.1-3.4 reopen avvisa gli altri thread fermi sul
    # fd 1, e la loro operazione solleva IOError (ICH-630). Un fd 1 in sola
    # lettura resta com'è: il C non riesce a scriverci il reset, e close
    # solleva DirectError come senza il wrapper.
    def mute_stdout!
      stdout = IO.for_fd(1, autoclose: false)
      return if (stdout.fcntl(Fcntl::F_GETFL) & Fcntl::O_ACCMODE) == Fcntl::O_RDONLY
      begin
        $stdout.flush # il testo di Ruby non ancora scritto va sullo stdout vero
      rescue
        nil # $stdout può essere un IO chiuso o un oggetto senza flush: lo stop si fa lo stesso
      end
      # anche il testo che codice C ha lasciato nel buffer dello stdout della libc: lo stop lo svuoterebbe con il
      # fd 1 già su /dev/null (fflush in fbuf_finalize, fbuf.h:321; ICH-560). NULL: tutti gli stream di output, senza
      # il simbolo stdout, che su macOS ha un altro nome. Ritorno ignorato, come sopra: lo stop si fa lo stesso
      FFI.fflush(nil)
      @muted_cloexec = stdout.close_on_exec?
      @muted_stdout = stdout.dup
      File.open(File::NULL, "w") { |null| dup2!(null.fileno, 1) }
    rescue SystemCallError, IOError
      nil
    end

    # Rimette il fd 1 salvato da mute_stdout!, se c'è.
    def unmute_stdout!
      Thread.handle_interrupt(Object => :never) do
        saved = @muted_stdout
        return unless saved

        dup2!(saved.fileno, 1)
        IO.for_fd(1, autoclose: false).close_on_exec = @muted_cloexec # dup2 toglie FD_CLOEXEC
        @muted_stdout = nil
        saved.close
      end
    end

    # dup2 della libc: un -1 diventa SystemCallError.
    def dup2!(from, to)
      raise SystemCallError.new("dup2", ::FFI.errno) if FFI.dup2(from, to) == -1
    end

    # Stato Ruby di un contesto chiuso: FILE* chiuso (se fclose), registro libero.
    # @return [nil]
    def mark_closed!(fclose:)
      @closed = true
      @input_io = nil # il fd è di notcurses: lo chiude ncdirect_stop
      @out = nil # il fd è del FILE*: l'IO non si chiude (output_io)
      FFI.fclose(@fp) if fclose
      @init_relay&.stop # stop, registro e close in quest'ordine: vedi Context#mark_closed!
      Notcurses.release_context(self)
      @init_relay&.close
      nil
    end

    # Un IO di Ruby sul fd dell'output, per le scritture lunghe senza GVL ({#write_text}); nil se il fd non si trova
    # o non si apre in scrittura: le scritture restano su fputs. Con un FILE* NULL l'output è lo stdout della libc,
    # il fd 1. "wb": i byte come sono, anche con Encoding.default_internal impostato. Il fd è del FILE*: l'IO non lo
    # chiude (autoclose: false) e non si chiude mai, perché prima di Ruby 4.0 la close di un IO avvisa i thread fermi
    # sullo stesso numero di fd (ICH-628).
    # @param fp [::FFI::Pointer] il FILE* dell'output
    # @return [IO, nil]
    def output_io(fp)
      fd = fp.null? ? 1 : FFI.fileno(fp)
      return nil if fd.negative?

      io = IO.for_fd(fd, "wb", autoclose: false)
      io.sync = true
      io
    rescue SystemCallError
      nil
    end

    # Scrive text con i colori chans, per {#putstr} e {#print_aligned}. Di solito con +ncdirect_putstr+, cioè fputs
    # sul FILE* (direct.c:42-47, termdesc.h:258-266), che aspetta il terminale tenendo il GVL. Un testo oltre
    # LONG_WRITE byte, a porta libera ({Guard.exclusive}) e senza altri thread che calcolano, si scrive senza GVL
    # (ICH-612): +ncdirect_putstr+ con "" per i soli colori (activate_channels, direct.c:15-39; fputs di "" non
    # scrive), +ncdirect_flush+ per svuotare stdio (termdesc.h:285-296), poi IO#write sul fd, come fa fbuf_finalize
    # per le immagini (fbuf.h:317-329). Non una gemella _nogvl di +ncdirect_putstr+: Ruby sveglia un thread senza GVL
    # con un segnale (Thread#raise, trap), la write torna con EINTR e fputs non la ripete, così parte del testo si
    # perde e la chiamata fallisce; IO#write la ripete. La porta rinvia le eccezioni asincrone alla fine del testo;
    # una SignalException (Ctrl-C) passa subito, altrimenti un terminale fermo non si interromperebbe.
    # @param ptr [::FFI::Pointer] il contesto
    # @param chans [Integer] i canali
    # @param text [String] testo UTF-8 valido
    # @return [nil]
    # @raise [DirectError] se la scrittura fallisce
    def write_text(ptr, chans, text)
      out = @out
      release = out && @release_gvl && text.bytesize > LONG_WRITE && !Plane.computing_elsewhere?
      Guard.exclusive(release) do |free|
        # il ritorno è quello di fputs (1 con glibc): conta solo il segno
        next Util.check!(FFI.ncdirect_putstr(ptr, chans, text), DirectError, "ncdirect_putstr") unless free

        begin
          # Colori e flush girano nel C con il GVL e non ripetono la write dopo EINTR: su un terminale prima il
          # thread aspetta in Ruby, senza GVL, che l'output accetti dati, così con il terminale fermo un segnale
          # con un gestore trap non li fa fallire (review della PR #54). Il buffer di stdio di un tty è 1024 byte,
          # e un tty che accetta dati ne accetta di più; resta la finestra di un terminale che si ferma fra
          # l'attesa e il flush. Solo su un terminale: una pipe con l'ultimo slot pieno a metà non segnala POLLOUT
          # ma accetta la write, e l'attesa fermerebbe per sempre una scrittura che riesce. Sugli altri output, e
          # con un FILE* del chiamante con un buffer più grande, il flush tiene il limite di EINTR.
          Thread.handle_interrupt(SignalException => :immediate) { out.wait_writable } if out.tty?
          Util.check!(FFI.ncdirect_putstr(ptr, chans, ""), DirectError, "ncdirect_putstr")
          Util.check!(FFI.ncdirect_flush(ptr), DirectError, "ncdirect_flush")
          Thread.handle_interrupt(SignalException => :immediate) { out.write(text) }
        rescue SystemCallError, IOError => e
          raise DirectError, "scrittura sull'output fallita (#{e.class}: #{e.message})"
        end
      end
      nil
    end

    def check_output!(output)
      case output
      when NilClass, String then nil
      when ::FFI::Pointer
        raise ArgumentError, "output è un puntatore NULL: usa nil per lo stdout" if output.null?
      else raise TypeError, "output deve essere nil, String o ::FFI::Pointer (FILE*), non #{Util.class_name(output)}"
      end
    end

    # Con output: nil riapre il terminale dello stdout (ICH-610, {Util.tty_reopen_path}); se non si riapre, NULL: il
    # C usa lo stdout della libc. "ae": niente O_TRUNC se il fd 1 cambia nel frattempo, e O_CLOEXEC.
    # @return [Array(::FFI::Pointer, Boolean)] FILE* e true se va chiuso da close
    def open_output(output)
      return [output, false] if ::FFI::Pointer === output

      if NilClass === output
        path = Util.tty_reopen_path(1)
        fp = path ? FFI.fopen(path, "ae") : ::FFI::Pointer::NULL
        return [fp, !fp.null?]
      end

      fp = FFI.fopen(Util.string!(output, "output"), "w")
      raise InitError, "fopen(#{Util.shown(output)}, \"w\") fallita" if fp.null?

      [fp, true]
    end

    # +ncdirect_stop+ scrive il reset sullo stdout della libc (direct.c:838-841): il fd 1 va su /dev/null durante lo
    # stop quando lo stdout non è l'output. Con output: nil senza il terminale riaperto l'output è lo stdout; con il
    # terminale riaperto il reset va bene finché il fd 1 è un terminale, e dopo un $stdout.reopen su un file
    # finirebbe nel file.
    # @param fp [::FFI::Pointer] il FILE* dell'output
    # @param default_output [Boolean] true con output: nil
    def mute_stop?(fp, default_output)
      return false if fp.null?
      return true unless default_output

      !IO.for_fd(1, autoclose: false).tty?
    rescue SystemCallError, IOError
      false
    end

    def rgb8!(r, g, b)
      Util.uint8!(r, "r")
      Util.uint8!(g, "g")
      Util.uint8!(b, "b")
    end

    # Maschera degli stili, rifiutando quelli che il C non accetta.
    def supported_styles!(ptr, styles)
      mask = Util.styles_value(styles)
      extra = mask & ~FFI.ncdirect_supported_styles(ptr)
      return mask if extra.zero?

      names = Util.styles_symbols(extra)
      names = format("0x%04x", extra) if names.empty?
      raise ArgumentError, "stili non supportati dal terminale: #{names.inspect}"
    end

    # Colonna di ncdirect_align (direct.c:411-426): 0 se il testo non sta.
    def aligned_x(align, width, cols)
      return 0 if width > cols

      (align == FFI::NCALIGN_CENTER) ? (cols - width) / 2 : cols - width
    end

    # Sei caratteri di un box come vettore wchar_t (UL, UR, LL, LR, HL, VL).
    def box_chars(set)
      chars = Util.string!(set, "set").chars
      unless chars.size == 6 && chars.all? { |c| FFI.wcwidth(c.ord) == 1 }
        raise ArgumentError, "set = #{Util.shown(set)}: servono 6 caratteri larghi una colonna"
      end

      ::FFI::MemoryPointer.new(:int32, 6).put_array_of_int32(0, chars.map(&:ord))
    end

    # Ripete il blocco finché restituisce un valore, attendendo l'input fuori
    # dal C (come Context#wait_input): ogni get che consuma un evento svuota la
    # pipe di prontezza, quindi si riprova sempre prima di attendere.
    # @param timeout [Float, nil] già validato
    def wait_input(timeout)
      deadline = timeout && (Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout)
      loop do
        result = yield
        return result unless result.nil?
        return nil if timeout&.zero?

        remaining = deadline && (deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC))
        return nil if remaining && remaining <= 0

        # il descrittore è di notcurses: autoclose false, lo chiude ncdirect_stop
        @input_io ||= IO.for_fd(inputready_fd, autoclose: false)
        @input_io.wait_readable(remaining)
      end
    rescue SystemCallError, IOError
      to_ptr # un close durante l'attesa (gestore trap) ha chiuso il descrittore: ClosedError
      raise
    end
  end

  # Prima di ogni fork (Process._fork, Ruby >= 3.1, gira nel processo che fa il
  # fork) svuota il buffer stdio del {Direct} aperto: altrimenti il figlio ne
  # eredita una copia, e la libc la scrive quando il figlio esce (testo
  # duplicato sul terminale). Vale anche per un Direct ereditato da un fork
  # precedente (fork annidati): il buffer è quello del processo corrente.
  # Process.daemon e spawn non passano da Process._fork.
  # @api private
  module DirectForkFlush
    # @return [Integer] il valore di Process._fork (0 nel figlio, il pid del
    #   figlio nel padre)
    def _fork
      ctx = Notcurses.active_context
      # solo fflush della libc, nessuno stato di notcurses; il ritorno non conta: un fflush fallito non deve
      # impedire il fork. Un altro thread che scrive con il Direct fra il flush e il fork lascia testo nel
      # buffer copiato: come tutto notcurses, Direct va usato da un solo thread, fork compreso.
      Guard.run { FFI.ncdirect_flush(ctx.to_ptr) } if ctx.is_a?(Direct) && !ctx.closed?
      super
    end
  end
  private_constant :DirectForkFlush
  Process.singleton_class.prepend(DirectForkFlush)
end
