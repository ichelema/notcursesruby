# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Piano di disegno (+struct ncplane*+): una matrice di celle con posizione,
  # z-order, cursore, stili e colori. I piani formano pile; ogni piano è legato a
  # un genitore (la radice di una pila è legata a se stessa).
  #
  # Ciclo di vita. Un piano appartiene al suo {Context}: diventa inutilizzabile
  # (ClosedError) dopo {#close}, dopo la chiusura del contesto o dopo
  # {Context#drop_planes}. Tre stati:
  # - posseduto (creato con {#create_child}, {#duplicate}, {Context#create_pile}, ...):
  #   {#close} lo distrugge;
  # - conosciuto ma non posseduto (lo stdplane, il piano di un widget): {#close}
  #   non fa nulla, il proprietario lo distrugge;
  # - preso in prestito (un piano ottenuto per navigazione, per esempio con
  #   {#above}, che il wrapper non ha creato): resta valido finché nel contesto
  #   non viene distrutto un piano; dopo va riottenuto.
  #
  # Il GC non distrugge mai un piano: il piano vive finché lo distruggi o finché
  # il contesto si chiude, come nel C. Due wrapper dello stesso piano sono {#==};
  # un wrapper chiuso è uguale solo ai wrapper creati senza distruzioni di piani
  # fra le due creazioni (il C riusa gli indirizzi dei piani distrutti).
  #
  # @example
  #   child = nc.stdplane.create_child(rows: 5, cols: 20, y: 2, x: :center)
  #   child.putstr('ciao', y: 0, x: 0)
  #   child.close
  #
  # Callback. Dentro un callback chiamato da notcurses (resize:, widget) non si
  # possono distruggere o riparentare piani: il C sta ancora percorrendo le sue
  # liste (use-after-free). Il wrapper lo impedisce con un'eccezione. Né si può
  # ridimensionare o ruotare di nuovo il piano che è in rotazione (vedi
  # {#rotate_cw}): il C copierebbe oltre il framebuffer.
  #
  # Righe dopo uno scroll. Dopo il primo scroll notcurses 3.0.18 sbaglia
  # l'ordine delle righe quando duplica, ridimensiona, ruota, fonde o sfuma un
  # piano. Il wrapper lo corregge in {#duplicate}, {#resize},
  # {#resize_region}, {#resize_maximize}, {#resize_marginalized},
  # {#autogrow=}, {#rotate_cw}, {#rotate_ccw}, {#merge_down} (sul piano di
  # destinazione) e {FadeContext}: le righe restano nell'ordine che si vede.
  # Prima di un resize, e quando si accende l'autogrow, il wrapper raddrizza
  # le righe con due resize del C, il primo con una colonna in più: i callback
  # di resize dei figli girano due volte in più e vedono quella larghezza, con
  # le righe già dritte. Se un callback fa scorrere il piano durante il secondo
  # resize, il wrapper ripete i due resize una volta sola: con un callback che
  # fa scorrere il piano a ogni resize il bug resta. Un gestore +trap+ che
  # scrive sul piano durante questi passi può scrivere sulla riga sbagliata.
  # Se il secondo dei due resize fallisce (memoria esaurita) il piano resta
  # con una colonna in più e il metodo solleva PlaneError.
  #
  # Bug noto di 3.0.18 non aggirato: su un piano che ha fatto scroll i resize
  # che il C fa da solo permutano o perdono righe. Sono il resize dello
  # stdplane quando il terminale cambia dimensione, quello di un figlio con
  # resize: :maximize e quello di un blit +:pixel+ su un piano esistente. Un
  # piano con un bitmap non viene raddrizzato.
  #
  # Bug noto di 3.0.18 non aggirato: se un piano con un bitmap viene spostato,
  # anche insieme al genitore, e prima del render un'altra operazione stacca o
  # sostituisce il bitmap (per esempio {#resize}, {#erase}, la distruzione del
  # piano o un altro blit +:pixel+), il render non ridisegna le celle che il
  # bitmap copriva. Con sixel l'immagine vecchia può restare sullo schermo.
  # {Context#refresh} seguito da {Context#render} la toglie: il refresh pulisce
  # lo schermo e riscrive ogni cella, ma cancella anche gli altri bitmap, che
  # il render dopo ridisegna. Con lo spostamento per ultimo il render ridisegna
  # le celle giuste.
  #
  # Campi privati. Alcuni workaround ({#duplicate}, {#merge_down}, {#at},
  # {#contents}, {#resize}, {#resize_region}, {#resize_maximize}, il
  # controllo dei glifi larghi tagliati, l'ordine delle righe dopo uno scroll)
  # leggono o scrivono campi privati del piano C: lo fanno solo con la
  # libreria 3.0.18 e se quei campi coincidono con i valori dell'API pubblica;
  # altrimenti non fanno nulla e il bug resta. {#resize_marginalized} di una
  # radice legge un campo privato del contesto C, con la stessa libreria.
  class Plane
    include Resource

    # Simboli accettati da resize: e da {#set_resize_callback}. :realign usa la
    # funzione C; :maximize passa dal trampolino Ruby di {#maximize_callback},
    # così la guardia di rotazione vale anche nel callback; :marginalized e
    # :placewithin usano {#resize_marginalized} e {#resize_placewithin}, scritti
    # in Ruby: +ncplane_resize_marginalized+ di 3.0.18 usa la posizione corrente
    # come margine alto e sinistro, quindi non riporta il piano ai margini di
    # creazione, e +ncplane_resize_placewithin+ di 3.0.18 confronta coordinate
    # assolute con le dimensioni del genitore.
    RESIZE_CALLBACKS = %i[maximize realign marginalized placewithin].freeze

    # Funzioni C dei callback nativi.
    NATIVE_RESIZE_CALLBACKS = {maximize: "ncplane_resize_maximize", realign: "ncplane_resize_realign"}.freeze
    private_constant :NATIVE_RESIZE_CALLBACKS

    # Allineamenti del testo in {#putstr} e {#puttext}.
    TEXT_ALIGNS = %i[left center right].freeze

    # Set di glifi con un nome per {#box} e {#perimeter}.
    BOX_SETS = %i[light heavy rounded double ascii].freeze

    # Lati di un box: [bit NCBOXMASK_* per hide:, bit NCBOXGRAD_* per gradient:].
    BOX_SIDES = {
      top: [FFI::NCBOXMASK_TOP, FFI::NCBOXGRAD_TOP],
      right: [FFI::NCBOXMASK_RIGHT, FFI::NCBOXGRAD_RIGHT],
      bottom: [FFI::NCBOXMASK_BOTTOM, FFI::NCBOXGRAD_BOTTOM],
      left: [FFI::NCBOXMASK_LEFT, FFI::NCBOXGRAD_LEFT]
    }.freeze
    private_constant :BOX_SIDES

    # Caratteri che si legano al carattere vicino nello stesso grapheme
    # cluster (UAX #29). Un EGC di più di 4 byte, che notcurses copia
    # nell'egcpool, ha più di un codepoint e quindi ne contiene almeno uno:
    # un testo senza questi caratteri non ha EGC da scrivere a parte (vedi
    # {#with_glyph_kept}).
    GRAPHEME_JOINERS = /\p{Grapheme_Cluster_Break=Extend} | \p{Grapheme_Cluster_Break=ZWJ}
                       | \p{Grapheme_Cluster_Break=SpacingMark} | \p{Grapheme_Cluster_Break=Prepend}
                       | \p{Grapheme_Cluster_Break=Regional_Indicator} | \p{Grapheme_Cluster_Break=L}
                       | \p{Grapheme_Cluster_Break=V} | \p{Grapheme_Cluster_Break=T}
                       | \p{Grapheme_Cluster_Break=LV} | \p{Grapheme_Cluster_Break=LVT}/x
    private_constant :GRAPHEME_JOINERS

    # Spazi tra le parole per {#puttext} (senza gli spazi non separabili).
    WORD_SPACES = /[\p{Zs}&&[^   ]]+/
    private_constant :WORD_SPACES

    # Primo blocco che egcpool_grow alloca (POOL_MINIMUM_ALLOC, cioè BUFSIZ di
    # glibc, egcpool.h:35 e 54-56): vedi {#nc_pieces}.
    SPARE_BYTES = 8192
    private_constant :SPARE_BYTES

    # Caratteri che output_text! controlla uno per uno: controlli (tranne
    # "\n"), U+2028, U+2029 e indicatori regionali. Una sola scansione del
    # testo dice se serve guardare oltre. Cerca i byte UTF-8 di quei caratteri
    # (C2 80..9F, E2 80 A8..A9, F0 9F 87 A6..BF) in un testo UTF-8 valido, dove
    # non possono comparire a metà di un altro carattere: su un EGC da 6 MB
    # costa 5 ms, contro 210 ms della stessa ricerca con le proprietà Unicode.
    TEXT_SUSPECTS = /\xC2[\x80-\x9F]|[\x00-\x09\x0B-\x1F\x7F]|\xE2\x80[\xA8\xA9]|\xF0\x9F\x87[\xA6-\xBF]/n
    private_constant :TEXT_SUSPECTS

    # Un solo carattere ASCII stampabile: larghezza 1, un solo EGC e niente da
    # controllare (putegc salta nccell_load e ncstrwidth).
    PRINTABLE_ASCII_CHAR = /\A[ -~]\z/
    private_constant :PRINTABLE_ASCII_CHAR

    # Stato di un piano letto per una scrittura (ICH-594). Ogni lettura è una
    # chiamata FFI con due MemoryPointer: dimensioni, cursore, scrolling e
    # autogrow si leggono la prima volta che servono, e poi si ricordano finché
    # il C non può averli cambiati. Una scrittura C sposta il cursore di una
    # larghezza nota; su un piano che scorre o cresce cambia anche le
    # dimensioni e il cursore in modo non noto (notcurses.c:1876-1907:
    # scroll_down o ncplane_resize_simple a fine riga; 1981-1984: render dello
    # stdplane che scorre). {#advance!} calcola il cursore sul primo caso e
    # dimentica lo stato nel secondo: la lettura dopo lo rilegge. Lo crea un
    # metodo del piano dentro Guard.run, con il puntatore già controllato.
    class WriteState
      # @return [::FFI::Pointer] ncplane* del piano
      attr_reader :ptr

      # @param ptr [::FFI::Pointer] ncplane* del piano
      def initialize(ptr)
        @ptr = ptr
      end

      # @return [Array(Integer, Integer)] righe e colonne (+ncplane_dim_yx+)
      def dims
        @dims ||= begin
          rows = ::FFI::MemoryPointer.new(:uint)
          cols = ::FFI::MemoryPointer.new(:uint)
          FFI.ncplane_dim_yx(ptr, rows, cols)
          [rows.read_uint, cols.read_uint]
        end
      end

      # @return [Integer] righe
      def rows = dims[0]

      # @return [Integer] colonne
      def cols = dims[1]

      # @return [Array(Integer, Integer)] riga e colonna del cursore (+ncplane_cursor_yx+)
      def cursor
        @cursor ||= begin
          y = ::FFI::MemoryPointer.new(:uint)
          x = ::FFI::MemoryPointer.new(:uint)
          FFI.ncplane_cursor_yx(ptr, y, x)
          [y.read_uint, x.read_uint]
        end
      end

      # @return [Boolean] lo scrolling del piano (+ncplane_scrolling_p+)
      def scrolling?
        @scrolling = FFI.ncplane_scrolling_p(ptr) if @scrolling.nil?
        @scrolling
      end

      # @return [Boolean] l'autogrow del piano (+ncplane_autogrow_p+)
      def autogrow?
        @autogrow = FFI.ncplane_autogrow_p(ptr) if @autogrow.nil?
        @autogrow
      end

      # @return [Boolean] true se una scrittura C non fa scorrere né crescere il piano
      def fixed? = !(scrolling? || autogrow?)

      # Il cursore è in (y, x): il chiamante lo ha appena spostato con il C.
      def move_to(y, x)
        @cursor = [y, x]
      end

      # Dopo una scrittura C riuscita di width colonne in (y, x), con -1 per
      # "dal cursore". Se il cursore non è noto resta da leggere: la lettura dopo
      # una scrittura dà la posizione giusta.
      def advance!(y, x, width)
        at = @cursor
        if fixed? && (at || (y >= 0 && x >= 0))
          @cursor = [y.negative? ? at[0] : y, (x.negative? ? at[1] : x) + width]
        else
          forget!
        end
      end

      # La prossima lettura del cursore rilegge dal C.
      def forget_cursor!
        @cursor = nil
      end

      # La prossima lettura di dimensioni e cursore rilegge dal C.
      def forget!
        @dims = @cursor = nil
      end
    end
    private_constant :WriteState

    CORNERS = %w[ul ur ll lr].freeze
    private_constant :CORNERS

    # Campi privati di +struct ncplane+ fino ad autogrow (notcurses 3.0.18,
    # src/lib/internal.h:76-125): l'API pubblica non lascia leggere o scrivere
    # fb, egcpool, cella base, sprite, valign e fixedbound. I workaround li
    # usano solo attraverso internals, che controlla la versione della libreria
    # e i campi.
    #
    # @api private
    class Internals < ::FFI::Struct
      layout :fb, :pointer, :logrow, :int, :x, :uint, :y, :uint, :absx, :int, :absy, :int,
        :lenx, :uint, :leny, :uint,
        :pool, :pointer, :poolsize, :int, :poolused, :int, :poolwrite, :int, # egcpool
        :channels, :uint64, :pile, :pointer, :above, :pointer, :below, :pointer,
        :bnext, :pointer, :bprev, :pointer, :blist, :pointer, :boundto, :pointer,
        :sprite, :pointer, :tam, :pointer, :userptr, :pointer, :resizecb, :pointer,
        :basecell, FFI::NcCell, :name, :pointer, :halign, :int, :valign, :int,
        :stylemask, :uint16, :margin_b, :int, :margin_r, :int,
        :scrolling, :bool, :fixedbound, :bool, :autogrow, :bool
    end
    private_constant :Internals

    # Byte di una cella (sizeof(nccell)).
    CELL_BYTES = FFI::NcCell.size
    # unpack del byte width di ogni cella di una copia del framebuffer.
    CELL_WIDTH = "x#{FFI::NcCell.offset_of(:width)}Cx#{CELL_BYTES - FFI::NcCell.offset_of(:width) - 1}".freeze
    # unpack di gcluster e width di una cella (fb_half).
    CELL_HALF = "Lx#{FFI::NcCell.offset_of(:width) - FFI::NcCell.offset_of(:gcluster) - 4}C".freeze
    private_constant :CELL_BYTES, :CELL_WIDTH, :CELL_HALF

    # @return [Context] contesto a cui appartiene il piano
    attr_reader :context

    # Avvolge un puntatore ncplane* esistente. Di solito non serve chiamarlo: i
    # piani si ottengono da {Context#stdplane}, {#create_child} e dagli altri
    # metodi che restituiscono piani.
    #
    # @param ptr [::FFI::Pointer] ncplane* non NULL
    # @param owned [Boolean] true se {#close} deve distruggere il piano
    # @param context [Context, nil] contesto del piano; nil = il contesto attivo
    # @param owner [Resource, nil] proprietario la cui chiusura invalida il piano
    #   (default: il contesto)
    # @param tracked [Boolean] false = piano preso in prestito (vedi la classe)
    # @raise [PlaneError] se ptr è NULL
    # @raise [ArgumentError] se il piano ha già un wrapper aperto e il nuovo è
    #   tracciato o posseduto (un secondo wrapper si crea con owned: false,
    #   tracked: false)
    # @raise [ClosedError] se non c'è un Context attivo
    def initialize(ptr, owned: true, context: nil, owner: nil, tracked: true)
      Util.check_ptr!(ptr, PlaneError, "ncplane*")
      ctx = context || Notcurses.active_context
      raise ClosedError, "nessun Notcurses::Context attivo per il piano" unless Context === ctx
      # tracciato sfratterebbe il wrapper esistente e i suoi callback (il C chiamerebbe un
      # trampolino raccolto dal GC); posseduto distruggerebbe il piano sotto il wrapper esistente
      if (tracked || owned) && ctx.tracked_plane(ptr.address)
        raise ArgumentError, "il piano ha già un Plane aperto: usa quello (o owned: false, tracked: false)"
      end

      @ptr = ptr
      @context = ctx
      @owner = owner || ctx
      @owned = owned
      @closed = false
      @callbacks = []
      @margins = nil
      @born = ctx.generation
      if tracked
        @generation = nil
        ctx.track_plane(self)
      else
        @generation = ctx.generation
      end
    end

    # @return [Boolean] true se il piano è chiuso, se il suo proprietario è
    #   chiuso, o se è preso in prestito e nel frattempo è stato distrutto un piano
    def closed?
      return true if super
      return false if @generation.nil?

      @generation != @context.generation
    end

    # @return [Boolean] true se {#close} distrugge il piano
    def owned? = @owned && !closed?

    # @return [Boolean] true per lo stdplane del contesto
    def stdplane? = !closed? && @context.stdplane.equal?(self)

    # Distrugge il piano (+ncplane_destroy+). I figli legati al piano passano al
    # suo genitore (o diventano radici di nuove pile, se il piano era una
    # radice). No-op se il piano è già chiuso o non è posseduto.
    #
    # Da un gestore +trap+ che ha interrotto un'operazione del wrapper (per
    # esempio un {#putstr} sullo stesso piano), la distruzione avviene alla
    # fine dell'operazione interrotta: fino ad allora il piano resta aperto, e
    # un render nel gestore lo disegna ancora. Un errore della distruzione
    # esce dall'operazione interrotta (ICH-540).
    #
    # Con un'operazione del wrapper in corso che non è del chiamante, la
    # distruzione aspetta che nessuna operazione sia in corso nel processo, e
    # fino ad allora il piano resta aperto ({#closed?} è false al ritorno).
    # Vale dentro un gestore +trap+ per un Fiber o un thread creato dal
    # gestore (<tt>Thread.new { plane.close }.join</tt>) e per il gestore a
    # riposo mentre un altro thread è in un'operazione, e fuori dai gestori
    # per un thread non principale. Un'operazione lunga di un altro thread
    # (per esempio {Visual#stream}) tiene quindi aperto il piano fino alla sua
    # uscita. La distruzione gira nel thread che esce per ultimo dalle
    # operazioni: un suo errore diventa un avviso su stderr (ICH-725).
    #
    # Limiti: il thread principale fuori dai gestori distrugge subito, anche
    # se un altro thread sta usando il piano (un contesto si usa da un thread
    # alla volta); lo stesso vale per un Fiber o un Enumerator creato fuori
    # dal gestore e ripreso dentro il gestore, e per un gestore che chiude,
    # dall'operazione che ha interrotto nel thread principale, un piano in
    # uso in un altro thread. Il rinvio non riserva il piano: un thread che
    # entra in un'operazione fra il controllo «nessuna operazione in corso» e
    # la distruzione usa un piano che sta per essere distrutto.
    #
    # @return [nil]
    # @raise [PlaneError] dentro un callback chiamato da notcurses, o se
    #   notcurses segnala un errore nel riaggancio dei figli (in questo caso il
    #   piano risulta comunque distrutto)
    def close
      mode = Guard.deferral
      return close_now unless mode
      return nil if closed? || !@owned

      @context.check_not_in_callback!("Plane#close", PlaneError)
      return Guard.later { close_now } if mode == :fiber

      Guard.defer_idle(@idle_close ||= Guard::IdleJob.new { close_now })
    end
    alias_method :destroy, :close

    # Distrugge il piano e tutti i suoi discendenti (+ncplane_family_destroy+).
    # I wrapper dei discendenti diventano chiusi.
    #
    # Da un gestore +trap+ che ha interrotto un'operazione del wrapper, i
    # controlli avvengono subito, salvo quello sui widget aperti, e la
    # distruzione alla fine dell'operazione interrotta, come in {#close}: il
    # controllo dei widget avviene con la distruzione, così conta un
    # {Widget#close} chiamato prima nello stesso gestore, rinviato anche lui
    # (ICH-540). Un limite: se il gestore chiama quel {Widget#close} da un
    # Fiber o da un thread nuovo mentre un altro thread è dentro un'operazione
    # del wrapper, il close del widget aspetta quel thread e la distruzione
    # no. La distruzione solleva allora PlaneError (widget aperto) e la
    # famiglia resta aperta: ripeti family_destroy quando il widget è chiuso.
    #
    # Con un'operazione del wrapper in corso che non è del chiamante (un Fiber
    # o un thread creato da un gestore +trap+, un thread non principale: i
    # casi e i limiti di {#close}), la distruzione aspetta che nessuna
    # operazione sia in corso nel processo. Subito avvengono solo i controlli
    # sul piano chiuso, non posseduto o dentro un callback; un errore degli
    # altri controlli o della distruzione diventa un avviso su stderr, e la
    # famiglia resta aperta (ICH-725).
    #
    # @return [nil]
    # @raise [PlaneError] se un discendente è il piano di un widget aperto
    #   (chiudi prima il widget), se il piano non è posseduto, dentro un
    #   callback chiamato da notcurses, o se notcurses segnala un errore
    # @raise [ClosedError] se il piano è chiuso
    def family_destroy
      mode = Guard.deferral
      return family_destroy_now unless mode

      if mode == :fiber
        family_victims(widgets: false)
        return Guard.later { family_destroy_now }
      end
      # a riposo: solo i controlli che non entrano in Guard.run (vedi Guard.defer_idle)
      raise ClosedError, "#{self.class.name}: oggetto già chiuso" if closed?
      raise PlaneError, "family_destroy: il piano non è posseduto dal wrapper" unless @owned

      @context.check_not_in_callback!("Plane#family_destroy", PlaneError)
      Guard.defer_idle(@idle_family ||= Guard::IdleJob.new { family_destroy_now })
    end

    # --- creazione ---

    # Crea un piano figlio legato a questo (+ncplane_create+). Il figlio è del
    # chiamante: va chiuso con {#close} (o usa il blocco).
    #
    # @param rows [Integer, nil] righe, >= 1 (omesso se margins: è dato)
    # @param cols [Integer, nil] colonne, >= 1 (omesso se margins: è dato)
    # @param y [Integer, Symbol] riga relativa al genitore, oppure :top, :center,
    #   :bottom (allineamento verticale, NCPLANE_OPTION_VERALIGNED)
    # @param x [Integer, Symbol] colonna relativa al genitore, oppure :left,
    #   :center, :right (allineamento orizzontale, NCPLANE_OPTION_HORALIGNED)
    # @param margins [Array(Integer, Integer, Integer, Integer), nil] margini
    #   [alto, destra, basso, sinistra] rispetto al genitore: il piano occupa lo
    #   spazio rimanente (almeno 1x1); esclude rows, cols, y e x. Il wrapper
    #   passa i margini con NCPLANE_OPTION_MARGINALIZED: il C calcola posizione
    #   e dimensioni dalle dimensioni del genitore al momento della creazione,
    #   e il piano C ricorda i margini basso e destro
    # @param name [String, nil] nome (per il debug)
    # @param fixed [Boolean] NCPLANE_OPTION_FIXED: non scorre con un genitore che scorre
    # @param autogrow [Boolean] NCPLANE_OPTION_AUTOGROW: cresce per contenere l'output
    # @param vscroll [Boolean] NCPLANE_OPTION_VSCROLL: scorre verticalmente
    # @param resize [Symbol, #call, nil] callback quando il genitore cambia
    #   dimensione: :maximize, :realign, :marginalized (solo con margins:),
    #   :placewithin (vedi {RESIZE_CALLBACKS}) o un oggetto con +call(plane)+.
    #   Un callback che ridimensiona il piano durante una sua rotazione riceve
    #   PlaneError (vedi {Plane#rotate_cw})
    # @return [Plane] il figlio; con un blocco, il valore del blocco (il figlio
    #   viene distrutto alla fine)
    # @raise [PlaneError] se +ncplane_create+ fallisce
    # @raise [TypeError, ArgumentError] se un'opzione non è valida, o se il piano
    #   avrebbe più di 2^31 - 1 celle (rows * cols)
    # @raise [ClosedError] se il piano è chiuso
    def create_child(rows: nil, cols: nil, y: 0, x: 0, margins: nil, name: nil, fixed: false,
      autogrow: false, vscroll: false, resize: nil, &block)
      created = Guard.run do
        to_ptr # un piano chiuso dà ClosedError prima degli errori sulle opzioni
        opts, keep = Plane.build_options(context: @context, rows: rows, cols: cols, y: y, x: x,
          margins: margins, name: name, fixed: fixed, autogrow: autogrow,
          vscroll: vscroll, resize: resize)
        # riletto: durante build_options un trap o il codice dell'utente (resize.respond_to?) può chiudere il piano
        ptr = FFI.ncplane_create(to_ptr, opts)
        Util.check_ptr!(ptr, PlaneError, "ncplane_create")
        child = Plane.new(ptr, owned: true, context: @context)
        child.adopt_options!(keep)
        child
      end
      Util.with_resource(created, &block)
    end

    # Opzioni C di un nuovo piano (+ncplane_options+).
    #
    # @api private
    # @return [Array(FFI::NcPlaneOptions, Hash)] la struct e gli oggetti da tenere vivi
    def self.build_options(context:, rows:, cols:, y:, x:, margins: nil, name: nil, fixed: false,
      autogrow: false, vscroll: false, resize: nil)
      opts = FFI::NcPlaneOptions.new
      opts[:flags] = Util.flag(fixed, FFI::NCPLANE_OPTION_FIXED, "fixed") |
        Util.flag(autogrow, FFI::NCPLANE_OPTION_AUTOGROW, "autogrow") |
        Util.flag(vscroll, FFI::NCPLANE_OPTION_VSCROLL, "vscroll")
      if NilClass === margins
        raise ArgumentError, "resize: :marginalized richiede margins:" if Symbol === resize && resize == :marginalized

        opts[:rows] = Util.integer!(rows, "rows", 1..Util::UINT32.max)
        opts[:cols] = Util.integer!(cols, "cols", 1..Util::UINT32.max)
        area!(rows, cols)
        opts[:y], vflag = position(y, "y", %i[top center bottom], FFI::NCPLANE_OPTION_VERALIGNED)
        opts[:x], hflag = position(x, "x", %i[left center right], FFI::NCPLANE_OPTION_HORALIGNED)
        opts[:flags] |= vflag | hflag
      else
        unless NilClass === rows && NilClass === cols && Integer === y && y == 0 && Integer === x && x == 0
          raise ArgumentError, "margins: esclude rows:, cols:, y: e x: (il piano occupa lo spazio del genitore)"
        end

        margins = margins!(margins)
        # il C calcola le dimensioni dal genitore (o dalla pila) e rifiuta rows e cols diversi da 0
        # (notcurses.c:579-585, 595-605)
        opts[:flags] |= FFI::NCPLANE_OPTION_MARGINALIZED
        opts[:y] = margins[0]
        opts[:x] = margins[3]
        opts[:rows] = 0
        opts[:cols] = 0
        opts[:margin_b] = margins[2]
        opts[:margin_r] = margins[1]
      end
      keep = {margins: margins}
      keep[:name] = Util.c_string(name, "name")
      opts[:name] = keep[:name] || ::FFI::Pointer::NULL
      fn, callable = resize_function(context, resize)
      opts[:resizecb] = fn || ::FFI::Pointer::NULL
      keep[:resizecb] = fn
      keep[:resize] = callable
      [opts, keep]
    end

    # Rifiuta un piano con più di 2^31 - 1 celle (ICH-792). ncplane_resize_internal calcola l'area in int
    # (notcurses.c:881-884): fino a 2^32 - 1 celle la malloc fallisce, da 2^32 l'area si riavvolge e il C scrive oltre
    # il buffer. ncplane_new_internal la calcola in size_t (notcurses.c:539-546, 611), ma l'indice di una cella è un
    # int (nfbcellidx, internal.h:479-495): con abbastanza memoria il piano nasce, e una scrittura in fondo dà SIGSEGV.
    # @api private
    # @param rows [Integer] righe, già controllate
    # @param cols [Integer] colonne, già controllate
    # @param target [String] che cosa ha quelle misure, per il messaggio
    # @return [void]
    # @raise [ArgumentError] se rows * cols supera 2^31 - 1
    def self.area!(rows, cols, target: "un piano di notcurses")
      return if rows * cols <= Util::INT32.max

      raise ArgumentError, "#{rows}x#{cols} celle: troppe per #{target} (al massimo #{Util::INT32.max})"
    end

    # Margini validati, congelati.
    # @api private
    # @return [Array(Integer, Integer, Integer, Integer)]
    def self.margins!(margins)
      raise TypeError, "margins deve essere [alto, destra, basso, sinistra]" unless Array === margins

      list = Array.new(margins) # copia del core: size e each_with_index non sono metodi dell'argomento (ICH-789)
      raise TypeError, "margins deve essere [alto, destra, basso, sinistra]" unless list.size == 4

      list.each_with_index.map { |v, i| Util.integer!(v, "margins[#{i}]", Util::NONNEG_INT) }.freeze
    end

    # Dimensioni di un piano con margini dentro un'area: almeno 1x1.
    # @api private
    # @return [Array(Integer, Integer)] [righe, colonne]
    def self.marginalized_dims(area_dims, margins)
      top, right, bottom, left = margins
      [[area_dims[0] - top - bottom, 1].max, [area_dims[1] - left - right, 1].max]
    end

    # Porta una radice appena creata con margins: alle misure di
    # {Context#area_dims}. Il C le calcola dallo stdplane (notcurses.c:595-605),
    # che dopo un resize del terminale e il render di un'altra pila è vecchio;
    # la pila nuova nasce invece con le misure nuove del terminale
    # (notcurses.c:525-526), e il callback di resize può non partire più
    # (ICH-759). Con l'area uguale a {Context#dims}, sempre con una libreria
    # diversa dalla 3.0.18, resta la misura calcolata dal C. Una radice nuova
    # non ha figli: il resize non chiama callback.
    # @api private
    # @param context [Context]
    # @param ptr [::FFI::Pointer] ncplane* della radice
    # @param margins [Array(Integer, Integer, Integer, Integer), nil] nil = radice
    #   senza margins:, resta com'è
    # @return [Boolean] false se il resize fallisce: il chiamante distrugge il piano
    def self.fit_new_root(context, ptr, margins)
      return true if margins.nil?

      area = context.area_dims
      area == context.dims || FFI.ncplane_resize_simple(ptr, *marginalized_dims(area, margins)).zero?
    end

    # Coordinata intera o simbolo di allineamento.
    # @api private
    def self.position(value, name, aligns, flag)
      if Symbol === value
        raise ArgumentError, "#{name} = #{Util.shown(value)} non valido: usa un Integer o #{aligns.map(&:inspect).join(", ")}" unless aligns.include?(value)

        [Util.align_value(value), flag]
      else
        [Util.int!(value, name), 0]
      end
    end

    # Categoria di un resize:, senza effetti: nil, uno dei simboli o :callable. respond_to?(:call) è il
    # codice dell'utente che il contratto ammette; i controlli di stato del chiamante vengono dopo (ICH-789).
    # @api private
    # @param resize [Symbol, #call, nil] valore di resize:
    # @return [Symbol, nil] nil, uno dei {RESIZE_CALLBACKS} o :callable
    # @raise [TypeError, ArgumentError] se resize non è valido
    def self.resize_kind(resize)
      case resize
      when nil then nil
      when *RESIZE_CALLBACKS then resize
      when Symbol
        raise ArgumentError,
          "resize = #{Util.shown(resize)} non valido: usa #{RESIZE_CALLBACKS.map(&:inspect).join(", ")} o un oggetto con call"
      else
        raise TypeError, "resize deve essere un Symbol o rispondere a call, non #{Util.class_name(resize)}" unless resize.respond_to?(:call)

        :callable
      end
    end

    # Puntatore a funzione C per resize: (simbolo nativo o callable Ruby).
    # @api private
    # @param resize [Symbol, #call, nil] valore di resize:
    # @param kind [Symbol, nil] categoria di resize, già calcolata da {resize_kind}
    # @return [Array(::FFI::Pointer, Object)] [puntatore o nil, valore Ruby da restituire con {#resize_callback}]
    def self.resize_function(context, resize, kind: resize_kind(resize))
      case kind
      when nil then [nil, nil]
      when :maximize then [ruby_resize_function(context, ->(plane) { plane.maximize_callback }), resize]
      when :realign then [native_function(NATIVE_RESIZE_CALLBACKS.fetch(:realign)), resize]
      when :marginalized then [ruby_resize_function(context, ->(plane) { plane.resize_marginalized }), resize]
      when :placewithin then [ruby_resize_function(context, ->(plane) { plane.resize_placewithin }), resize]
      else # :callable
        # prima che il C lo installi, dentro la Guard.run del chiamante: il veto di Guard.exclusive lo vede (ICH-609)
        context.user_resize!
        [ruby_resize_function(context, resize), resize]
      end
    end

    # Trampolino C → Ruby per un callback di resize: le eccezioni restano nel
    # contesto e il C riceve -1. Prima del callback rimette la cella base dei
    # piani che il C ha appena ridimensionato senza conservare niente
    # (keeping_base_cell): il callback può riempire l'egcpool (ICH-531). Nella
    # stessa lista c'è l'azzeramento di logrow dei piani che il C ha appena
    # riscritto dopo uno scroll (rewriting_rows, ICH-214).
    # @api private
    # @return [::FFI::Function]
    def self.ruby_resize_function(context, callable)
      box = context.callback_errors
      ::FFI::Function.new(:int, [:pointer]) do |plane_ptr|
        Util.guard(box, -1) do
          context.callback_scope do
            context.base_restores.each { |restore| restore.call(false) }
            callable.call(context.plane_for(plane_ptr))
          end
          0
        end
      end
    end

    # Indirizzo di una funzione esportata da libnotcurses-core.
    # @api private
    def self.native_function(name)
      FFI.ffi_libraries.each do |lib|
        sym = lib.find_function(name)
        return sym if sym
      end
      raise PlaneError, "funzione nativa #{name} non trovata"
    end

    # true se un altro thread Ruby sta calcolando, cioè è in stato "run". Un
    # thread che dorme, aspetta un IO o un Mutex, o è dentro una chiamata C
    # senza GVL è in stato "sleep"; uno appena creato, o appena svegliato da
    # Queue#push, ConditionVariable#signal o Thread#wakeup, resta in "run"
    # finché non prende il GVL, anche se non calcola. Lo usa l'a capo delle
    # scritture sullo stdplane che scorre (ICH-611): con un thread che calcola
    # una chiamata senza GVL riprende solo al turno del GVL (100 ms per
    # thread), una volta per riga, e 50 righe passerebbero da 15 ms a 5 s
    # (benchmark/gvl/scroll.rb). Thread.list non vede i thread degli altri
    # Ractor, che hanno un GVL loro.
    # @api private
    # @return [Boolean]
    def self.computing_elsewhere? = Thread.list.any? { |t| !t.equal?(Thread.current) && t.status == "run" }

    # Duplica il piano: stessa geometria, contenuto, cursore, stile, canali,
    # cella base, nome e callback di resize; nessun figlio (+ncplane_dup+). Il
    # duplicato è del chiamante, sta subito sopra l'originale nello z-order e
    # nella stessa posizione sullo schermo, legato allo stesso genitore (o
    # all'originale, se questo è una radice). Non si chiama +dup+ per non
    # ridefinire Object#dup.
    #
    # Bug di 3.0.18 aggirati: il C posiziona la copia usando le coordinate
    # assolute come relative, la mette in cima alla pila e azzera scrolling e
    # autogrow; il wrapper sposta la copia e ripristina i due flag. Il C non
    # copia nemmeno il flag fixed e l'allineamento verticale (per
    # {#resize_realign}): il wrapper li scrive nei campi privati della copia
    # (vedi "Campi privati" nella classe). Un callback di resize interno di un
    # widget non viene copiato (con il C la copia andrebbe in crash al primo
    # resize). Di un piano che ha fatto scroll il C copia le righe nell'ordine
    # della memoria: il wrapper dà alla copia la stessa riga in cima, e la
    # copia mostra le righe nell'ordine dell'originale.
    #
    # @return [Plane] il duplicato; con un blocco, il valore del blocco (il
    #   duplicato viene distrutto alla fine)
    # @raise [PlaneError] se +ncplane_dup+ fallisce
    # @raise [ClosedError] se il piano è chiuso
    def duplicate(&block)
      created = Guard.run do
        src = to_ptr
        top = (from = internals(src)) && from[:logrow]
        ptr = FFI.ncplane_dup(src, ::FFI::Pointer::NULL)
        Util.check_ptr!(ptr, PlaneError, "ncplane_dup")
        # ncplane_dup copia il framebuffer in ordine fisico e lascia logrow a 0 (notcurses.c:786-791) (ICH-214):
        # prima di ogni altra chiamata sulla copia, che la leggerebbe con le righe ruotate
        if top && (to = internals(ptr))
          to[:logrow] = top % to[:leny]
        end
        copy = Plane.new(ptr, owned: true, context: @context)
        # il resizecb copiato dal C: un trampolino Ruby deve restare vivo anche per la copia
        copy.adopt_options!(margins: @margins, resizecb: @resize_fn, resize: @resize)
        fn = FFI.ncplane_resizecb(src)
        FFI.ncplane_set_resizecb(ptr, ::FFI::Pointer::NULL) unless fn.null? || own_resize_function?(fn) || native_resize_symbol(fn)
        root? ? copy.move(0, 0) : copy.move(*yx)
        copy.move_above(self)
        copy.scrolling = true if scrolling?
        copy.autogrow = true if autogrow?
        # ncplane_dup crea la copia con flags = 0 e copia solo halign (notcurses.c:779, 796) (ICH-216)
        if (from = internals(src)) && (to = internals(ptr))
          to[:fixedbound] = from[:fixedbound]
          to[:valign] = from[:valign]
        end
        copy
      end
      Util.with_resource(created, &block)
    end

    # --- resize ---

    # Ridimensiona il piano tenendo l'origine e il contenuto che ci sta
    # (+ncplane_resize_simple+). Chiama i callback di resize dei figli.
    #
    # Un glifo largo tagliato dal nuovo bordo destro diventa una cella vuota:
    # notcurses 3.0.18 ne lascia la metà sinistra nell'ultima colonna, e la
    # scrittura successiva su quella cella andrebbe oltre la riga (oltre il
    # framebuffer, sull'ultima riga). Lo stesso vale per i resize che fa il C:
    # lo stdplane quando il terminale si restringe e i figli con
    # resize: :maximize; lì la cella si svuota alla prima scrittura sul piano,
    # o prima del resize successivo fatto con {#resize}, {#resize_region} o
    # {#resize_maximize} (ICH-561: dopo, il bordo tagliato può finire dentro il
    # piano), se le colonne sono cambiate dall'ultimo controllo. Lo stato del controllo
    # vale per il piano C: lo tiene il Plane tracciato del piano, e i Plane presi
    # in prestito (tracked: false) usano il suo; senza un Plane tracciato aperto
    # ogni scrittura controlla i bordi.
    #
    # Il controllo legge le celle dei bordi con +ncplane_at_yx_cell+, che copia
    # l'EGC nell'egcpool del piano e fallisce se il pool è pieno (16 MiB; solo
    # per gli EGC di più di 4 byte). Quelle celle il wrapper le legge con
    # +ncplane_at_yx+, che non usa il pool, e ne misura la larghezza: anche un
    # glifo largo che notcurses non riesce a rileggere, se viene tagliato,
    # diventa una cella vuota. Questa lettura usa i campi privati del piano
    # per riconoscere un piano con un bitmap (vedi "Campi privati" nella
    # classe): senza, quelle celle non contano come glifi.
    #
    # Su un piano che ha fatto scroll le righe restano nell'ordine che si vede:
    # prima del resize il wrapper le raddrizza con due resize in più, il primo
    # con una colonna in più (vedi "Righe dopo uno scroll" nella classe).
    #
    # Bug di 3.0.18 aggirato: un resize che perde celle non rilascia
    # dall'egcpool gli EGC di più di 4 byte delle colonne tagliate dopo la riga
    # 0 e delle righe tolte insieme a un cambio di colonne (a colonne invariate
    # il C rilascia le righe tolte, ma per riga logica: dopo uno scroll quelle
    # sbagliate), e dopo qualche resize una scrittura di un EGC lungo falliva
    # per pool pieno. Prima della chiamata C il wrapper legge dal
    # framebuffer gli EGC nel pool e, al ritorno, rilascia quelli che nessuna
    # cella usa più, anche se un callback di un figlio ha sollevato. Lo spazio
    # torna libero al ritorno del resize, non dentro i callback di resize dei
    # figli. Restano nel pool gli EGC persi nei resize che il C fa da solo: lo
    # stdplane quando il terminale si restringe e il blit :pixel. Il workaround
    # legge i campi privati del piano (vedi "Campi privati" nella classe): con
    # una libreria diversa dalla 3.0.18 il bug resta. Un gestore
    # trap che fra la lettura e il rilascio riscrive il piano può far
    # rilasciare l'EGC di una cella appena scritta: il controllo prima di ogni
    # rilascio restringe la finestra, non la chiude.
    #
    # La lettura costa con l'area del piano, non con le celle perse (Ruby 4.0,
    # mediane di più resize): niente senza EGC nel pool o se il resize non
    # perde celle; 1,6 ms invece di 0,3 per una colonna in meno su un piano
    # 50x200 con un solo EGC lungo; 6 ms invece di 0,2 portando a 25x100 un
    # piano 50x200 pieno di EGC da 5 byte; nel caso peggiore misurato, un
    # piano 1000x1000 pieno di EGC da 5 byte, 330 ms invece di 11 per una riga
    # e una colonna in meno e 640 ms invece di 3 portandolo a 500x500.
    #
    # @param rows [Integer] nuove righe, >= 1
    # @param cols [Integer] nuove colonne, >= 1
    # @return [self]
    # @raise [PlaneError] se il resize fallisce (per esempio sullo stdplane), se
    #   il piano è in rotazione (vedi {#rotate_cw}) o se fallisce un callback
    #   nativo di un figlio (il resize resta applicato)
    # @raise [Exception] l'eccezione di un callback Ruby di resize di un figlio
    # @raise [TypeError, ArgumentError] se rows o cols non sono validi, o se il
    #   piano avrebbe più di 2^31 - 1 celle (rows * cols): il C calcola l'area in
    #   un int, e da 2^32 celle scrive oltre il buffer. Il piano resta com'era
    # @raise [ClosedError] se il piano è chiuso
    def resize(rows, cols)
      Guard.run do
        Util.integer!(rows, "rows", 1..Util::UINT32.max)
        Util.integer!(cols, "cols", 1..Util::UINT32.max)
        Plane.area!(rows, cols)
        ptr = to_ptr
        @context.check_not_rotating!("Plane#resize", ptr.address)
        rc = straighten_rows!(ptr)
        settle_cut_glyphs!(ptr)
        # dimensioni di adesso: i callback dei figli nei resize di straighten_rows! le possono cambiare
        loses = rows < FFI.ncplane_dim_y(ptr) || cols < FFI.ncplane_dim_x(ptr)
        lost = loses ? pooled_before_resize(ptr) : []
        rc |= FFI.ncplane_resize_simple(ptr, rows, cols)
        release_unused!(ptr, lost)
        clear_cut_glyphs!(ptr, force: true)
        @context.raise_callback_errors!
        Util.check!(rc, PlaneError, "ncplane_resize_simple")
        self
      end
    end

    # Ridimensiona il piano conservando una regione (+ncplane_resize+). La
    # regione (keep_y, keep_x, keep_rows, keep_cols) resta ferma sullo schermo
    # e nel nuovo piano finisce in (-y_off, -x_off): l'origine del piano si
    # sposta di (keep_y + y_off, keep_x + x_off). Il resto del piano è vuoto.
    #
    # Il wrapper rifiuta i casi in cui notcurses 3.0.18 sbaglia: offset
    # positivi, una regione che non entra nel nuovo piano (con x_off < 0 il C
    # scrive oltre il buffer), un resize che il C ignora (stesse dimensioni e
    # regione da (0, 0)) e y_off diverso da 0 con la larghezza intera
    # conservata (il C sposta l'origine ma non il contenuto).
    #
    # Bug di 3.0.18 aggirato: con keep_x > 0 il C rilascia per errore gli EGC
    # di più di 4 byte di una parte della regione conservata, e quelle celle
    # restano vuote o mostrano l'EGC di un'altra cella. Il wrapper fa allora il
    # resize in due passi: prima con qualche riga vuota in più in alto, poi le
    # toglie. In quel caso, cioè quando keep_x + x_off > -y_off * cols, i
    # callback di resize dei figli vengono chiamati due volte: la prima con il
    # piano più alto e spostato in su rispetto al risultato. Su un piano che ha
    # fatto scroll le righe restano nell'ordine che si vede, come in {#resize}
    # (altri due resize prima, vedi "Righe dopo uno scroll" nella classe).
    # Un callback che nel primo passo ridimensiona il piano lavora
    # sul piano intermedio: ne può togliere le righe conservate invece di
    # quelle vuote in più, e il secondo passo allora fallisce (PlaneError).
    # Costo del resize in due passi su un piano 50x200 (Ruby 4.0, mediane):
    # 0,25 ms senza EGC nel pool, 2,5 ms con un solo EGC lungo, 3,3 ms con il
    # piano pieno di EGC da 5 byte, il caso peggiore misurato (lettura del
    # framebuffer prima di ogni passo, vedi sotto).
    #
    # Bug di 3.0.18 aggirato: un resize che non conserva niente (keep_rows 0)
    # svuota l'egcpool, e la cella base con un EGC di più di 4 byte finiva su
    # un pool liberato (SIGSEGV in {#base}). Il wrapper rimette la cella base
    # dopo il resize, o prima del primo callback Ruby di resize di un figlio:
    # il callback vede la base com'era, e se riempie l'egcpool (16 MiB) sono le
    # sue scritture a fallire, non la base. Se il callback cambia la base, il
    # wrapper lascia la sua. Se il resize fallisce senza cambiare il piano, la
    # base resta com'era.
    #
    # Bug di 3.0.18 aggirato, come in {#resize} (stessi limiti e costo): gli EGC
    # di più di 4 byte delle celle perse (righe o colonne fuori dalla regione)
    # tornano liberi nell'egcpool al ritorno del resize. Nel resize in due passi
    # anche l'EGC che un callback scrive nelle righe in più del primo passo.
    #
    # Un glifo largo tagliato che resta sul bordo del piano diventa una cella
    # vuota, come in {#resize}: con keep_x dentro un glifo largo ne resterebbe
    # la metà destra in colonna 0, e la scrittura successiva andrebbe nella riga
    # sopra (prima del framebuffer, sulla riga 0). Con x_off < 0 la metà destra
    # può finire nell'ultima colonna, e anche lì diventa una cella vuota; dentro
    # il piano resta finché una scrittura non la copre: lì il C non scrive fuori
    # dalla riga.
    #
    # @param rows [Integer] righe dopo il resize, >= 1
    # @param cols [Integer] colonne dopo il resize, >= 1
    # @param keep_y [Integer] riga della regione da conservare, >= 0
    # @param keep_x [Integer] colonna della regione da conservare, >= 0
    # @param keep_rows [Integer] righe da conservare (0 = niente: anche
    #   keep_cols deve essere 0)
    # @param keep_cols [Integer] colonne da conservare
    # @param y_off [Integer] <= 0
    # @param x_off [Integer] <= 0
    # @return [self]
    # @raise [PlaneError] se il resize fallisce (stdplane, regione fuori dal
    #   piano), se il piano è in rotazione (vedi {#rotate_cw}) o se fallisce un
    #   callback nativo di un figlio
    # @raise [TypeError, ArgumentError] se un argomento non è valido, o se il
    #   piano avrebbe più di 2^31 - 1 celle, come in {#resize}: conta anche il
    #   piano intermedio del resize in due passi (vedi sopra)
    # @raise [ClosedError] se il piano è chiuso
    def resize_region(rows:, cols:, keep_y: 0, keep_x: 0, keep_rows: 0, keep_cols: 0, y_off: 0, x_off: 0)
      Guard.run do
        cur_rows, cur_cols = dims
        Util.integer!(rows, "rows", 1..Util::UINT32.max)
        Util.integer!(cols, "cols", 1..Util::UINT32.max)
        Util.integer!(keep_y, "keep_y", Util::NONNEG_INT)
        Util.integer!(keep_x, "keep_x", Util::NONNEG_INT)
        Util.integer!(keep_rows, "keep_rows", Util::NONNEG_INT)
        Util.integer!(keep_cols, "keep_cols", Util::NONNEG_INT)
        Util.integer!(y_off, "y_off", Util::INT32.min..0)
        Util.integer!(x_off, "x_off", Util::INT32.min..0)
        Plane.area!(rows, cols)
        if keep_rows.zero? != keep_cols.zero?
          raise ArgumentError, "keep_rows e keep_cols devono essere entrambi 0 o entrambi > 0"
        end
        if keep_rows - y_off > rows || keep_cols - x_off > cols
          raise ArgumentError, "la regione conservata non entra nel nuovo piano (serve keep_rows - y_off <= rows " \
                               "e keep_cols - x_off <= cols)"
        end
        if keep_y.zero? && keep_x.zero? && [rows, cols] == [cur_rows, cur_cols] && [keep_rows, keep_cols] != [rows, cols]
          raise ArgumentError, "notcurses 3.0.18 ignora un resize con le stesse dimensioni e la regione in (0, 0)"
        end
        if keep_rows.positive? && keep_y.zero? && keep_cols == cur_cols && cols == cur_cols && !y_off.zero?
          raise ArgumentError, "con la larghezza intera conservata da (0, 0) notcurses 3.0.18 non sposta il contenuto: " \
                               "y_off deve essere 0"
        end

        # una regione fuori dal piano la rifiuta il C, senza toccare il piano (notcurses.c:845-852): prima non
        # servono né il controllo del piano intermedio né i due resize di straighten_rows!, che chiamano i
        # callback dei figli
        inside = keep_y + keep_rows <= cur_rows && keep_x + keep_cols <= cur_cols
        # Il ciclo che rilascia gli EGC delle celle perse (notcurses.c:998-1000) parte dall'indice nel
        # framebuffer nuovo, riga di destinazione * cols - x_off + keep_cols, usato come colonna di quello
        # vecchio: finché è minore di keep_x + keep_cols rilascia EGC della regione conservata (ICH-215).
        # extra righe vuote in più in alto portano la prima riga copiata oltre quel punto; il secondo resize
        # le toglie (con keep_x == 0 il ciclo non tocca la regione).
        extra = keep_rows.zero? ? 0 : [((keep_x + x_off + cols - 1) / cols) + y_off, 0].max
        Plane.area!(rows + extra, cols, target: "il piano intermedio di resize_region") if inside

        ptr = to_ptr
        @context.check_not_rotating!("Plane#resize_region", ptr.address)
        straight = inside ? straighten_rows!(ptr) : 0
        settle_cut_glyphs!(ptr)
        # il C rifiuta senza toccare il piano lo stdplane e una regione fuori dal piano (notcurses.c:845-852,
        # 1016), controllati qui, e una malloc fallita (notcurses.c:921), controllata dopo il primo passo: negli
        # altri casi il primo resize è applicato e va completato, anche quando ha restituito il -1 del callback di
        # un figlio (che può anche aver spostato il piano)
        two_steps = extra.positive? && address != @context.stdplane.address && inside
        # senza regione il C svuota il pool (notcurses.c:956-960); con la regione uguale al piano intero non perde
        # celle. Dimensioni di adesso: i callback dei figli nei resize di straighten_rows! le possono cambiare
        whole = keep_y.zero? && keep_x.zero? && keep_rows == FFI.ncplane_dim_y(ptr) && keep_cols == FFI.ncplane_dim_x(ptr)
        lost = (keep_rows.zero? || whole) ? [] : pooled_before_resize(ptr)
        # fb dopo la lettura del framebuffer, subito prima della chiamata C: un gestore trap che durante la lettura
        # ridimensiona il piano cambia l'indirizzo, e con fb letto prima un primo passo rifiutato sembrerebbe riuscito
        st = two_steps && internals(ptr)
        fb = st && st[:fb].address
        rc = keeping_base_cell(keep_rows.zero?) do
          FFI.ncplane_resize(ptr, keep_y, keep_x, keep_rows, keep_cols, y_off - extra, x_off, rows + extra, cols)
        end
        st = two_steps && internals(ptr)
        # con la malloc fallita (notcurses.c:921) il primo passo non ha toccato il piano (fb uguale): niente secondo
        if two_steps && !(fb && st && st[:fb].address == fb)
          # il C scrive il framebuffer nuovo in ordine logico ma lascia logrow (bug di ICH-214): su un piano che
          # ha già fatto scroll il secondo passo leggerebbe le righe sbagliate e ne perderebbe una
          st[:logrow] = 0 if st
          # il secondo passo perde le righe in più, dove un callback del primo passo può aver scritto
          lost |= pooled_before_resize(ptr)
          rc |= FFI.ncplane_resize(ptr, extra, 0, rows, cols, 0, 0, rows, cols)
        end
        release_unused!(ptr, lost)
        clear_cut_glyphs!(ptr, force: true) # con keep_x > 0 il contenuto si sposta anche a dimensioni invariate
        @context.raise_callback_errors!
        Util.check!(rc | straight, PlaneError, "ncplane_resize")
        self
      end
    end

    # Ridimensiona il piano alle dimensioni della pila, cioè del terminale
    # (+ncplane_resize_maximize+), tenendo l'origine. Anche per un figlio la
    # misura è la pila, non il genitore. Un glifo largo tagliato dal nuovo bordo
    # diventa una cella vuota, come in {#resize}. Su un piano che ha fatto
    # scroll le righe restano nell'ordine che si vede, come in {#resize}; non
    # sullo stdplane, che il wrapper non può raddrizzare. Gli EGC di più di 4
    # byte delle celle perse tornano liberi nell'egcpool, come in {#resize}
    # (stessi limiti); vale anche per i figli con resize: :maximize. Il wrapper
    # non conosce la misura della pila: se il piano ha EGC nel pool legge il
    # framebuffer anche quando il resize non perde celle.
    #
    # @return [self]
    # @raise [PlaneError] se il resize fallisce, se il piano è in rotazione
    #   (vedi {#rotate_cw}) o se fallisce un callback nativo di un figlio
    # @raise [ClosedError] se il piano è chiuso
    def resize_maximize
      Guard.run do
        ptr = to_ptr
        @context.check_not_rotating!("Plane#resize_maximize", ptr.address)
        rc = straighten_rows!(ptr)
        settle_cut_glyphs!(ptr)
        lost = pooled_before_resize(ptr) # la misura della pila (notcurses.c:2751-2753) il wrapper non la legge
        rc |= FFI.ncplane_resize_maximize(ptr)
        release_unused!(ptr, lost)
        clear_cut_glyphs!(ptr, force: true)
        @context.raise_callback_errors!
        Util.check!(rc, PlaneError, "ncplane_resize_maximize")
        self
      end
    end

    # Richiama +ncplane_resize_maximize+ dal trampolino Ruby del resizecb
    # :maximize: la guardia di rotazione vale anche qui (ICH-637).
    # @api private
    # @raise [PlaneError] se il piano è in rotazione o se il C fallisce
    def maximize_callback
      Guard.run do
        ptr = to_ptr
        @context.check_not_rotating!("Plane#resize_maximize", ptr.address)
        lost = pooled_before_resize(ptr) # come resize_maximize (ICH-639)
        rc = FFI.ncplane_resize_maximize(ptr)
        release_unused!(ptr, lost)
        Util.check!(rc, PlaneError, "ncplane_resize_maximize")
      end
    end

    # Ridimensiona e riposiziona il piano secondo i margini dati alla creazione
    # (margins:): il piano torna in (alto, sinistra) e occupa il genitore meno
    # i margini, almeno 1x1. Per una radice, al posto del genitore c'è l'area di
    # rendering letta all'ultimo render di una pila qualsiasi: dopo un resize
    # del terminale basta il {#render_pile} della sua pila, anche prima di
    # {Context#render}. Con una libreria diversa dalla 3.0.18 l'area è
    # {Context#dims}, che cambia solo con {Context#render} o {Context#refresh}.
    #
    # Il piano torna in (alto, sinistra) anche se il resize solleva. Dopo
    # l'eccezione del callback di un figlio il resize è già applicato; se il
    # resize è rifiutato (piano in rotazione, memoria esaurita) le dimensioni
    # sono quelle di prima, e una chiamata successiva le corregge. I callback di
    # resize dei figli girano prima dello spostamento: vedono il piano nella
    # posizione di prima, e i margini vincono su un loro {#move} del piano.
    # Se il piano ha un bitmap e un'eccezione asincrona (un segnale,
    # Thread#raise) ferma il resize prima che arrivi al C, il resize della
    # chiamata successiva segue lo spostamento: vale il bug noto sullo
    # spostamento di un piano con un bitmap (vedi la descrizione della classe).
    #
    # Scritto in Ruby perché +ncplane_resize_marginalized+ di 3.0.18 fa
    # un'altra cosa: lascia il piano dov'è e usa la posizione corrente come
    # margine alto e sinistro (notcurses.c:2742-2743), legge i margini basso e
    # destro dal piano C, che le copie di {#duplicate} non hanno
    # (notcurses.c:766-781), e per una radice usa le dimensioni della pila, che
    # prima del primo render non tolgono i margini del contesto
    # (notcurses.c:525-526). Come callback nativo salterebbe anche la guardia di
    # rotazione e l'ordine delle righe dopo uno scroll.
    #
    # @return [self]
    # @raise [PlaneError] se il piano non è stato creato con margins:, se il
    #   resize fallisce, o se il piano è in rotazione e le dimensioni devono
    #   cambiare (vedi {#rotate_cw})
    # @raise [Exception] l'eccezione di un callback Ruby di resize di un figlio
    # @raise [ClosedError] se il piano è chiuso
    def resize_marginalized
      Guard.run do
        ptr = to_ptr
        raise PlaneError, "resize_marginalized: il piano non è stato creato con margins:" unless @margins

        parent_ptr = FFI.ncplane_parent(ptr)
        area = (parent_ptr.address == address) ? @context.area_dims : [FFI.ncplane_dim_y(parent_ptr), FFI.ncplane_dim_x(parent_ptr)]
        rows, cols = Plane.marginalized_dims(area, @margins)
        # il move dopo il resize: sprixel_hide salva la posizione del piano come zona del bitmap da ridisegnare
        # (sprite.c:83-93), e con il move prima sarebbe quella nuova
        Util.run_steps(
          -> { resize(rows, cols) unless [rows, cols] == dims },
          -> { move(@margins[0], @margins[3]) }
        )
        self
      end
    end

    # Riallinea il piano al genitore secondo gli allineamenti di creazione
    # (y:/x: simbolici) (+ncplane_resize_realign+).
    #
    # @return [self]
    # @raise [PlaneError] se il piano è una radice o non è allineato
    # @raise [ClosedError] se il piano è chiuso
    def resize_realign
      Guard.run do
        ptr = to_ptr
        raise PlaneError, "resize_realign: una radice non ha un genitore a cui allinearsi" if root?

        Util.check!(FFI.ncplane_resize_realign(ptr), PlaneError, "ncplane_resize_realign")
        self
      end
    end

    # Sposta il piano, senza ridimensionarlo, in modo che stia dentro il
    # genitore; se è più grande del genitore preferisce l'angolo in alto a
    # sinistra. No-op per una radice. Scritto in Ruby:
    # +ncplane_resize_placewithin+ di 3.0.18 confronta coordinate assolute con
    # le dimensioni del genitore.
    #
    # @return [self]
    # @raise [ClosedError] se il piano è chiuso
    def resize_placewithin
      Guard.run do
        ptr = to_ptr
        parent_ptr = FFI.ncplane_parent(ptr)
        return self if parent_ptr.address == address

        prows = FFI.ncplane_dim_y(parent_ptr)
        pcols = FFI.ncplane_dim_x(parent_ptr)
        rows, cols = dims
        y, x = yx
        ny = ((y + rows > prows) ? prows - rows : y).clamp(0..)
        nx = ((x + cols > pcols) ? pcols - cols : x).clamp(0..)
        ([ny, nx] == [y, x]) ? self : move(ny, nx)
      end
    end

    # Callback di resize corrente (+ncplane_resizecb+).
    #
    # @return [Symbol, #call, ::FFI::Pointer, nil] uno dei {RESIZE_CALLBACKS},
    #   l'oggetto Ruby impostato dal wrapper, un puntatore a una funzione C che
    #   il wrapper non conosce (per esempio di un widget), o nil
    # @raise [ClosedError] se il piano è chiuso
    def resize_callback
      Guard.run do
        fn = FFI.ncplane_resizecb(to_ptr)
        return nil if fn.null?
        return @resize if own_resize_function?(fn)

        native_resize_symbol(fn) || fn
      end
    end

    # Imposta il callback chiamato quando il genitore cambia dimensione
    # (+ncplane_set_resizecb+). Un callback Ruby riceve questo piano; se
    # solleva un'eccezione, il C riceve -1 e l'eccezione esce dal metodo che ha
    # causato il resize ({Context#render}, {#resize}, l'output che fa crescere
    # un piano con autogrow, ...). Il callback non può distruggere o
    # riparentare piani, né ridimensionare il piano durante una sua rotazione
    # (riceve PlaneError; vedi {#rotate_cw}). break, return e throw non possono
    # uscire attraverso il C: diventano una LocalJumpError, che esce come
    # un'eccezione.
    #
    # @param callback [Symbol, #call, nil] uno dei {RESIZE_CALLBACKS}, un
    #   oggetto con +call(plane)+, o nil per toglierlo
    # @yieldparam plane [Plane] in alternativa a callback
    # @return [self]
    # @raise [PlaneError] sullo stdplane (l'header lo vieta), sul piano di un
    #   widget aperto (il widget può usarlo), con :marginalized
    #   su un piano creato senza margins:, o per un callback scritto in Ruby su
    #   un piano preso in prestito (il wrapper non saprebbe per quanto tenerlo
    #   vivo)
    # @raise [ArgumentError] se si passano sia callback sia un blocco
    # @raise [TypeError, ArgumentError] se callback non è valido
    # @raise [ClosedError] se il piano è chiuso
    def set_resize_callback(callback: nil, &block)
      Guard.run do
        to_ptr # un piano chiuso dà ClosedError prima degli errori sul callback (ICH-789)
        raise ArgumentError, "passa un callback o un blocco, non entrambi" if callback && block
        raise PlaneError, "il resizecb dello stdplane non si può cambiare" if stdplane?
        # alcuni widget (ncmenu) usano il resizecb del loro piano
        raise PlaneError, "il resizecb del piano di un widget non si può cambiare" if widget_plane?

        callback ||= block
        kind = Plane.resize_kind(callback)
        raise PlaneError, "resize :marginalized: il piano non è stato creato con margins:" if kind == :marginalized && @margins.nil?

        # user_resize! e la FFI::Function dopo i controlli di stato: sullo stdplane restano senza effetti (ICH-789)
        fn, value = Plane.resize_function(@context, callback, kind: kind)
        if fn.is_a?(::FFI::Function) && !@generation.nil?
          raise PlaneError, "callback scritto in Ruby su un piano preso in prestito: ottieni il piano dal suo creatore"
        end

        # il callback (respond_to?(:call)) è codice dell'utente e può aver chiuso il piano: puntatore letto dopo (ICH-789)
        FFI.ncplane_set_resizecb(to_ptr, fn || ::FFI::Pointer::NULL)
        @callbacks.delete(@resize_fn) if @resize_fn
        @resize_fn = fn.is_a?(::FFI::Function) ? fn : nil
        @callbacks << @resize_fn if @resize_fn
        @resize = value
        self
      end
    end

    # --- nome, genitore, contesto ---

    # Nome del piano (+ncplane_name+).
    # @return [String, nil]
    # @raise [ClosedError] se il piano è chiuso
    def name = Guard.run { Util.take_string(FFI.ncplane_name(to_ptr)) }

    # Cambia il nome del piano (+ncplane_set_name+).
    #
    # @param name [String, nil] nuovo nome, nil per toglierlo
    # @raise [PlaneError] se la copia del nome fallisce
    # @raise [TypeError, ArgumentError] se name non è una String valida
    # @raise [ClosedError] se il piano è chiuso
    def name=(name)
      Guard.run do
        Util.check!(FFI.ncplane_set_name(to_ptr, Util.string_or_nil!(name, "name")), PlaneError, "ncplane_set_name")
      end
    end

    # Piano a cui questo è legato (+ncplane_parent+).
    # @return [Plane, nil] nil se il piano è la radice di una pila
    # @raise [ClosedError] se il piano è chiuso
    def parent
      Guard.run do
        ptr = FFI.ncplane_parent(to_ptr)
        (ptr.address == address) ? nil : @context.plane_for(ptr)
      end
    end

    # @return [Boolean] true se il piano è la radice di una pila
    # @raise [ClosedError] se il piano è chiuso
    def root? = Guard.run { FFI.ncplane_parent(to_ptr).address == address }

    # Lega il piano a un nuovo genitore (+ncplane_reparent+). I figli del piano
    # passano al vecchio genitore. Con new_parent uguale al piano stesso, il
    # piano diventa la radice di una nuova pila.
    #
    # La posizione assoluta non cambia. Se il piano passa a un'altra pila va
    # subito sopra new_parent; una pila diversa da quella dello stdplane non
    # viene disegnata da {Context#render}.
    #
    # @param new_parent [Plane] nuovo genitore (dello stesso contesto), o self
    # @return [self]
    # @raise [PlaneError] sullo stdplane, dentro un callback chiamato da
    #   notcurses, o se +ncplane_reparent+ fallisce
    # @raise [TypeError] se new_parent non è un Plane
    # @raise [ClosedError] se uno dei piani è chiuso
    def reparent(new_parent)
      Guard.run do
        target = same_context_plane!(new_parent, "new_parent")
        @context.check_not_in_callback!("Plane#reparent", PlaneError)
        Util.check_ptr!(FFI.ncplane_reparent(to_ptr, target), PlaneError, "ncplane_reparent")
        self
      end
    end

    # Come {#reparent}, ma i figli seguono il piano (+ncplane_reparent_family+).
    # Se la famiglia cambia pila, il suo ordine interno nello z-order viene
    # ricostruito dall'ordine di creazione (il figlio più recente in alto).
    #
    # @param new_parent [Plane] nuovo genitore, o self
    # @return [self]
    # @raise [PlaneError] se new_parent è un discendente del piano, sullo
    #   stdplane, dentro un callback chiamato da notcurses, o se la chiamata
    #   fallisce
    # @raise [TypeError] se new_parent non è un Plane
    # @raise [ClosedError] se uno dei piani è chiuso
    def reparent_family(new_parent)
      Guard.run do
        target = same_context_plane!(new_parent, "new_parent")
        @context.check_not_in_callback!("Plane#reparent_family", PlaneError)
        Util.check_ptr!(FFI.ncplane_reparent_family(to_ptr, target), PlaneError, "ncplane_reparent_family")
        self
      end
    end

    # @param ancestor [Plane]
    # @return [Boolean] true se il piano discende da ancestor (+ncplane_descendant_p+)
    # @raise [TypeError] se ancestor non è un Plane
    # @raise [ClosedError] se uno dei piani è chiuso
    def descendant_of?(ancestor)
      Guard.run do
        ptr = to_ptr # un piano chiuso dà ClosedError prima degli errori su ancestor (ICH-789)
        FFI.ncplane_descendant_p(ptr, same_context_plane!(ancestor, "ancestor")) != 0
      end
    end

    # --- pila e render ---

    # Durante una rotazione salta il piano temporaneo (vedi {#rotate_cw}).
    # @return [Plane] piano in cima alla pila di questo piano (+ncpile_top+)
    # @raise [ClosedError] se il piano è chiuso
    def pile_top = Guard.run { @context.plane_in_pile(FFI.ncpile_top(to_ptr), :below) }

    # Durante una rotazione salta il piano temporaneo (vedi {#rotate_cw}).
    # @return [Plane] piano in fondo alla pila di questo piano (+ncpile_bottom+)
    # @raise [ClosedError] se il piano è chiuso
    def pile_bottom = Guard.run { @context.plane_in_pile(FFI.ncpile_bottom(to_ptr), :above) }

    # Disegna la pila di questo piano (+ncpile_render+) e, con rasterize: true,
    # la scrive sul terminale (+ncpile_rasterize+). Serve per le pile diverse
    # da quella dello stdplane, che {Context#render} non disegna. Il terminale
    # mostra una pila alla volta. La scrittura rilascia il GVL come
    # {Context#render} (release_gvl: di {Context#initialize}).
    #
    # Il wrapper non offre il solo rasterize: in 3.0.18 +ncpile_rasterize+ su
    # una pila mai renderizzata va in crash (SIGSEGV).
    #
    # @param rasterize [Boolean] false = calcola il frame senza scriverlo
    # @return [self]
    # @raise [TerminalTooSmallError] se il terminale è più piccolo dei margini
    #   del contesto
    # @raise [RenderError] se il render o la scrittura falliscono
    # @raise [Exception] l'eccezione di un callback Ruby di resize
    # @raise [TypeError] se rasterize non è true o false
    # @raise [ClosedError] se il piano è chiuso
    def render_pile(rasterize: true)
      Guard.run do
        ptr = to_ptr
        Util.bool!(rasterize, "rasterize")
        # come Context#render: ncpile_render (callback di resize) fuori dalla porta, solo il rasterize passa da lì
        pile_render!(ptr)
        return self unless rasterize

        rc = Guard.exclusive(@context.release_gvl?, veto: @context.raster_veto) do |free|
          free ? FFI.ncpile_rasterize_nogvl(ptr) : FFI.ncpile_rasterize(ptr)
        end
        @context.raise_callback_errors!
        Util.check!(rc, RenderError, "ncpile_rasterize")
        self
      end
    end

    # --- geometria ---

    # @return [Integer] righe (+ncplane_dim_y+)
    # @raise [ClosedError] se il piano è chiuso
    def dim_y = Guard.run { FFI.ncplane_dim_y(to_ptr) }

    # @return [Integer] colonne (+ncplane_dim_x+)
    # @raise [ClosedError] se il piano è chiuso
    def dim_x = Guard.run { FFI.ncplane_dim_x(to_ptr) }

    # @return [Array(Integer, Integer)] [righe, colonne] (+ncplane_dim_yx+)
    # @raise [ClosedError] se il piano è chiuso
    def dims = Guard.run { WriteState.new(to_ptr).dims }

    # Geometria in pixel (+ncplane_pixel_geom+).
    #
    # @return [Hash{Symbol => Integer}] :pixel_y e :pixel_x (area di
    #   visualizzazione), :cell_pixel_y e :cell_pixel_x (una cella),
    #   :max_bitmap_y e :max_bitmap_x (bitmap massima, 0 = nessun limite o
    #   bitmap non supportate)
    # @raise [ClosedError] se il piano è chiuso
    def pixel_geom
      Guard.run do
        ptrs = Array.new(6) { ::FFI::MemoryPointer.new(:uint) }
        FFI.ncplane_pixel_geom(to_ptr, *ptrs)
        y, x, cy, cx, my, mx = ptrs.map(&:read_uint)
        {pixel_y: y, pixel_x: x, cell_pixel_y: cy, cell_pixel_x: cx, max_bitmap_y: my, max_bitmap_x: mx}.freeze
      end
    end

    # @return [Array(Integer, Integer)] origine rispetto al genitore (o alla
    #   pila, per una radice) (+ncplane_yx+)
    # @raise [ClosedError] se il piano è chiuso
    def yx
      Guard.run do
        y = ::FFI::MemoryPointer.new(:int)
        x = ::FFI::MemoryPointer.new(:int)
        FFI.ncplane_yx(to_ptr, y, x)
        [y.read_int, x.read_int]
      end
    end

    # @return [Integer] riga dell'origine rispetto al genitore (+ncplane_y+)
    # @raise [ClosedError] se il piano è chiuso
    def y = Guard.run { FFI.ncplane_y(to_ptr) }

    # @return [Integer] colonna dell'origine rispetto al genitore (+ncplane_x+)
    # @raise [ClosedError] se il piano è chiuso
    def x = Guard.run { FFI.ncplane_x(to_ptr) }

    # @return [Array(Integer, Integer)] origine rispetto alla pila (+ncplane_abs_yx+)
    # @raise [ClosedError] se il piano è chiuso
    def abs_yx
      Guard.run do
        y = ::FFI::MemoryPointer.new(:int)
        x = ::FFI::MemoryPointer.new(:int)
        FFI.ncplane_abs_yx(to_ptr, y, x)
        [y.read_int, x.read_int]
      end
    end

    # @return [Integer] riga dell'origine rispetto alla pila (+ncplane_abs_y+)
    # @raise [ClosedError] se il piano è chiuso
    def abs_y = Guard.run { FFI.ncplane_abs_y(to_ptr) }

    # @return [Integer] colonna dell'origine rispetto alla pila (+ncplane_abs_x+)
    # @raise [ClosedError] se il piano è chiuso
    def abs_x = Guard.run { FFI.ncplane_abs_x(to_ptr) }

    # Centro del piano, in coordinate assolute (+ncplane_center_abs+); con un
    # numero pari di righe o colonne preferisce l'alto/sinistra.
    # @return [Array(Integer, Integer)] [y, x]
    # @raise [ClosedError] se il piano è chiuso
    def center_abs
      Guard.run do
        y = ::FFI::MemoryPointer.new(:int)
        x = ::FFI::MemoryPointer.new(:int)
        FFI.ncplane_center_abs(to_ptr, y, x)
        [y.read_int, x.read_int]
      end
    end

    # Converte una coordinata relativa a questo piano in una relativa a dst
    # (+ncplane_translate+).
    #
    # @param y [Integer] riga relativa a questo piano
    # @param x [Integer] colonna relativa a questo piano
    # @param dst [Plane, nil] piano di destinazione; nil = lo stdplane
    # @return [Array(Integer, Integer)] [y, x] relativi a dst
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se uno dei piani è chiuso
    def translate(y, x, dst: nil)
      Guard.run do
        target = (NilClass === dst) ? ::FFI::Pointer::NULL : same_context_plane!(dst, "dst")
        yp = ::FFI::MemoryPointer.new(:int)
        xp = ::FFI::MemoryPointer.new(:int)
        yp.write_int(Util.int!(y, "y"))
        xp.write_int(Util.int!(x, "x"))
        FFI.ncplane_translate(to_ptr, target, yp, xp)
        [yp.read_int, xp.read_int]
      end
    end

    # Converte coordinate assolute in coordinate relative al piano
    # (+ncplane_translate_abs+).
    #
    # @param y [Integer] riga assoluta
    # @param x [Integer] colonna assoluta
    # @return [Array(Integer, Integer, Boolean)] [y, x, true se il punto è nel piano]
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se il piano è chiuso
    def translate_abs(y, x)
      Guard.run do
        yp = ::FFI::MemoryPointer.new(:int)
        xp = ::FFI::MemoryPointer.new(:int)
        yp.write_int(Util.int!(y, "y"))
        xp.write_int(Util.int!(x, "x"))
        inside = FFI.ncplane_translate_abs(to_ptr, yp, xp)
        [yp.read_int, xp.read_int, inside]
      end
    end

    # Colonna a cui deve iniziare un oggetto largo cols per essere allineato
    # nel piano (+ncplane_halign+).
    #
    # @param align [Symbol] :left, :center, :right
    # @param cols [Integer] larghezza dell'oggetto, >= 0
    # @return [Integer]
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se il piano è chiuso
    def halign(align, cols)
      Guard.run do
        Util.integer!(cols, "cols", Util::NONNEG_INT)
        FFI.ncplane_halign(to_ptr, Util.placement_align_value(align), cols)
      end
    end

    # Riga a cui deve iniziare un oggetto alto rows per essere allineato nel
    # piano (+ncplane_valign+).
    #
    # @param align [Symbol] :top, :center, :bottom
    # @param rows [Integer] altezza dell'oggetto, >= 0
    # @return [Integer]
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se il piano è chiuso
    def valign(align, rows)
      Guard.run do
        Util.integer!(rows, "rows", Util::NONNEG_INT)
        FFI.ncplane_valign(to_ptr, Util.placement_align_value(align), rows)
      end
    end

    # --- posizione e z-order ---

    # Sposta il piano rispetto al genitore (+ncplane_move_yx+).
    #
    # @param y [Integer] riga
    # @param x [Integer] colonna
    # @return [self]
    # @raise [PlaneError] se lo spostamento fallisce (per esempio sullo stdplane)
    # @raise [TypeError, ArgumentError] se un argomento non è un int del C
    # @raise [ClosedError] se il piano è chiuso
    def move(y, x)
      Guard.run do
        Util.check!(FFI.ncplane_move_yx(to_ptr, Util.int!(y, "y"), Util.int!(x, "x")), PlaneError, "ncplane_move_yx")
        self
      end
    end

    # Sposta il piano rispetto alla posizione attuale (+ncplane_move_rel+).
    #
    # @param dy [Integer] righe (negativo = in alto)
    # @param dx [Integer] colonne (negativo = a sinistra)
    # @return [self]
    # @raise [PlaneError] se lo spostamento fallisce
    # @raise [TypeError, ArgumentError] se un argomento non è un int del C
    # @raise [ClosedError] se il piano è chiuso
    def move_rel(dy, dx)
      Guard.run do
        Util.check!(FFI.ncplane_move_rel(to_ptr, Util.int!(dy, "dy"), Util.int!(dx, "dx")), PlaneError, "ncplane_move_rel")
        self
      end
    end

    # Porta il piano in cima alla pila (+ncplane_move_top+).
    # @return [self]
    # @raise [ClosedError] se il piano è chiuso
    def move_top
      Guard.run do
        FFI.ncplane_move_top(to_ptr)
        self
      end
    end

    # Porta il piano in fondo alla pila (+ncplane_move_bottom+).
    # @return [self]
    # @raise [ClosedError] se il piano è chiuso
    def move_bottom
      Guard.run do
        FFI.ncplane_move_bottom(to_ptr)
        self
      end
    end

    # Porta il piano e i suoi figli in cima alla pila (+ncplane_move_family_top+).
    # @return [self]
    # @raise [ClosedError] se il piano è chiuso
    def move_family_top
      Guard.run do
        FFI.ncplane_move_family_top(to_ptr)
        self
      end
    end

    # Porta il piano e i suoi figli in fondo alla pila (+ncplane_move_family_bottom+).
    # @return [self]
    # @raise [ClosedError] se il piano è chiuso
    def move_family_bottom
      Guard.run do
        FFI.ncplane_move_family_bottom(to_ptr)
        self
      end
    end

    # Mette il piano subito sopra other (+ncplane_move_above+).
    #
    # @param other [Plane, nil] piano della stessa pila; nil = in fondo alla pila
    # @return [self]
    # @raise [PlaneError] se other è il piano stesso o è in un'altra pila
    # @raise [TypeError] se other non è un Plane
    # @raise [ClosedError] se uno dei piani è chiuso
    def move_above(other)
      Guard.run do
        target = (NilClass === other) ? ::FFI::Pointer::NULL : same_context_plane!(other, "other")
        Util.check!(FFI.ncplane_move_above(to_ptr, target), PlaneError, "ncplane_move_above")
        self
      end
    end

    # Mette il piano subito sotto other (+ncplane_move_below+).
    #
    # @param other [Plane, nil] piano della stessa pila; nil = in cima alla pila
    # @return [self]
    # @raise [PlaneError] se other è il piano stesso o è in un'altra pila
    # @raise [TypeError] se other non è un Plane
    # @raise [ClosedError] se uno dei piani è chiuso
    def move_below(other)
      Guard.run do
        target = (NilClass === other) ? ::FFI::Pointer::NULL : same_context_plane!(other, "other")
        Util.check!(FFI.ncplane_move_below(to_ptr, target), PlaneError, "ncplane_move_below")
        self
      end
    end

    # Come {#move_above}, con i figli del piano (+ncplane_move_family_above+).
    #
    # @param other [Plane, nil] piano della stessa pila; nil = in fondo alla pila
    # @return [self]
    # @raise [PlaneError] se lo spostamento fallisce
    # @raise [TypeError] se other non è un Plane
    # @raise [ClosedError] se uno dei piani è chiuso
    def move_family_above(other)
      Guard.run do
        target = (NilClass === other) ? ::FFI::Pointer::NULL : same_context_plane!(other, "other")
        Util.check!(FFI.ncplane_move_family_above(to_ptr, target), PlaneError, "ncplane_move_family_above")
        self
      end
    end

    # Come {#move_below}, con i figli del piano (+ncplane_move_family_below+).
    #
    # @param other [Plane, nil] piano della stessa pila; nil = in cima alla pila
    # @return [self]
    # @raise [PlaneError] se lo spostamento fallisce
    # @raise [TypeError] se other non è un Plane
    # @raise [ClosedError] se uno dei piani è chiuso
    def move_family_below(other)
      Guard.run do
        target = (NilClass === other) ? ::FFI::Pointer::NULL : same_context_plane!(other, "other")
        Util.check!(FFI.ncplane_move_family_below(to_ptr, target), PlaneError, "ncplane_move_family_below")
        self
      end
    end

    # Durante una rotazione salta il piano temporaneo (vedi {#rotate_cw}).
    # @return [Plane, nil] piano subito sotto nello z-order (+ncplane_below+)
    # @raise [ClosedError] se il piano è chiuso
    def below = Guard.run { @context.plane_in_pile(FFI.ncplane_below(to_ptr), :below) }

    # Durante una rotazione salta il piano temporaneo (vedi {#rotate_cw}).
    # @return [Plane, nil] piano subito sopra nello z-order (+ncplane_above+)
    # @raise [ClosedError] se il piano è chiuso
    def above = Guard.run { @context.plane_in_pile(FFI.ncplane_above(to_ptr), :above) }

    # --- scrolling ---

    # Abilita o disabilita lo scrolling (+ncplane_set_scrolling+).
    #
    # @param enabled [Boolean]
    # @raise [TypeError] se enabled non è true o false
    # @raise [ClosedError] se il piano è chiuso
    def scrolling=(enabled)
      Guard.run do
        FFI.ncplane_set_scrolling(to_ptr, Util.c_bool(enabled, "enabled"))
      end
    end

    # @return [Boolean] true se il piano scorre (+ncplane_scrolling_p+)
    # @raise [ClosedError] se il piano è chiuso
    def scrolling? = Guard.run { FFI.ncplane_scrolling_p(to_ptr) }

    # Abilita o disabilita la crescita automatica (+ncplane_set_autogrow+):
    # l'output oltre il bordo fa crescere il piano (in basso se il piano
    # scorre, a destra altrimenti) invece di fallire o scorrere.
    #
    # Su un piano che ha fatto scroll, accendere l'autogrow raddrizza prima le
    # righe con due resize, che chiamano i callback di resize dei figli (vedi
    # "Righe dopo uno scroll" nella classe): senza, la crescita perderebbe una
    # riga.
    #
    # @param enabled [Boolean]
    # @raise [PlaneError] sullo stdplane (il C ignora la richiesta), o se uno
    #   dei due resize fallisce
    # @raise [Exception] l'eccezione di un callback Ruby di resize di un figlio
    # @raise [TypeError] se enabled non è true o false
    # @raise [ClosedError] se il piano è chiuso
    def autogrow=(enabled)
      Guard.run do
        ptr = to_ptr
        value = Util.c_bool(enabled, "enabled")
        raise PlaneError, "l'autogrow dello stdplane non si può cambiare" if stdplane?

        # la crescita è un realloc dentro il C, che tratta il framebuffer in ordine fisico (notcurses.c:902-917)
        rc = enabled ? straighten_rows!(ptr) : 0
        FFI.ncplane_set_autogrow(ptr, value)
        @context.raise_callback_errors!
        Util.check!(rc, PlaneError, "ncplane_resize")
      end
    end

    # @return [Boolean] true se il piano cresce da solo (+ncplane_autogrow_p+)
    # @raise [ClosedError] se il piano è chiuso
    def autogrow? = Guard.run { FFI.ncplane_autogrow_p(to_ptr) }

    # Fa scorrere il contenuto del piano di lines righe verso l'alto
    # (+ncplane_scrollup+): le righe nuove in basso sono vuote, i figli non
    # fissi che intersecano il piano salgono con il contenuto. Con l'autogrow
    # il piano cresce invece di scorrere. Il cursore finisce all'inizio
    # dell'ultima riga. Sullo stdplane notcurses esegue anche un render, che
    # rilascia il GVL come {Context#render}.
    #
    # Il C di 3.0.18 tratta ogni riga come un "a capo" dal cursore (con il
    # cursore sopra l'ultima riga sposta solo il cursore): il wrapper porta
    # prima il cursore sull'ultima riga.
    #
    # @param lines [Integer] righe, >= 1
    # @return [self]
    # @raise [PlaneError] se il piano non ha lo scrolling attivo
    # @raise [TerminalTooSmallError] su uno stdplane che scorre, se il
    #   terminale è più piccolo dei margini del contesto
    # @raise [Exception] l'eccezione di un callback Ruby di resize (render dello
    #   stdplane, crescita per autogrow)
    # @raise [TypeError, ArgumentError] se lines non è un intero >= 1
    # @raise [ClosedError] se il piano è chiuso
    def scrollup(lines: 1)
      Guard.run do
        ptr = to_ptr
        Util.integer!(lines, "lines", 1..Util::INT32.max)
        raise PlaneError, "scrollup: il piano non ha lo scrolling attivo" unless scrolling?

        scroll_lines!(ptr, lines, @context.release_gvl? && stdplane?)
        self
      end
    end

    # Fa scorrere il piano quanto basta perché il bordo inferiore di child non
    # superi il suo (+ncplane_scrollup_child+). Il cursore finisce all'inizio
    # dell'ultima riga. Sullo stdplane, se scorre, notcurses esegue anche un
    # render, che rilascia il GVL come {Context#render}.
    #
    # @param child [Plane] discendente non fisso di questo piano
    # @return [self]
    # @raise [PlaneError] se child non è un discendente, se è fisso o se il
    #   piano non ha lo scrolling attivo
    # @raise [TypeError] se child non è un Plane
    # @raise [TerminalTooSmallError] su uno stdplane che scorre, se il
    #   terminale è più piccolo dei margini del contesto
    # @raise [ClosedError] se uno dei piani è chiuso
    def scrollup_child(child)
      Guard.run do
        ptr = to_ptr
        cptr = same_context_plane!(child, "child")
        # sullo stdplane il C fa notcurses_render dentro ncplane_scrollup (notcurses.c:1835)
        rc = Guard.exclusive(@context.release_gvl? && stdplane?, veto: @context.resize_veto) do |free|
          @context.check_margins! if scrollup_child_renders?(ptr, cptr)
          r = free ? FFI.ncplane_scrollup_child_nogvl(ptr, cptr) : FFI.ncplane_scrollup_child(ptr, cptr)
          @context.raise_callback_errors!
          r
        end
        Util.check!(rc, PlaneError, "ncplane_scrollup_child")
        self
      end
    end

    # Ruota il piano di 90° in senso orario (+ncplane_rotate_cw+): le righe
    # diventano colonne/2 e le colonne righe*2, l'origine non cambia. Servono
    # un numero pari di colonne e celle con soli "", " ", "▀", "▄" o "█"; la
    # rotazione perde informazione (cw e poi ccw non restituisce l'originale).
    # La cella base resta com'era (vedi {#resize_region}, resize che non
    # conserva niente). Su un piano che ha fatto scroll ruota le righe
    # nell'ordine che si vede (vedi "Righe dopo uno scroll" nella classe).
    #
    # Durante la rotazione il piano non si può ridimensionare né ruotare di
    # nuovo: il resize invoca i callback dei figli (notcurses.c:807-815, 1009) e
    # rotate_merge copia le celle con le dimensioni del piano temporaneo
    # (fill.c:446-451), scrivendo oltre il framebuffer. Un
    # callback di resize che chiama {#resize}, {#resize_region} o
    # {#resize_maximize} sul piano riceve PlaneError, come il resizecb nativo
    # :maximize (che passa da {#maximize_callback}); il C riceve -1 e salta la
    # copia, poi l'errore esce dal metodo e il piano resta ridimensionato e
    # vuoto. Se il callback cattura l'errore, il C riceve 0 e la rotazione
    # completa normalmente. Lo stesso vale per un blit o uno stream +:pixel+
    # sul piano in rotazione ({Visual#blit}, {Visual.blit_rgba} e simili,
    # {Visual#stream}), che ridurrebbe il piano allo sprixel (visual.c:1127):
    # PlaneError prima del C (ICH-681). Non sono coperti, e possono corrompere
    # la memoria, i widget che ridimensionano il piano dal C, per esempio
    # {Tabbed#redraw} sul piano del contenuto (ICH-735).
    #
    # Dentro il callback la pila contiene anche il piano temporaneo della
    # rotazione, che notcurses distrugge alla fine. {Context#top},
    # {Context#bottom}, {#pile_top}, {#pile_bottom}, {#above} e {#below} lo
    # saltano e restituiscono il piano successivo (ICH-734). Il suo puntatore
    # preso con {Notcurses::FFI} non è protetto: ridimensionarlo, o usarlo dopo
    # la rotazione, può corrompere la memoria.
    #
    # Il wrapper lo riconosce da tre condizioni: non lo traccia, il nome è
    # "copy" e il genitore in C è in rotazione. Un piano tracciato, cioè creato
    # con il wrapper o passato a {#initialize Plane.new} con tracked: true,
    # resta quindi visibile anche con quel nome. Un piano di nome "copy" creato
    # con {Notcurses::FFI} e non tracciato viene saltato se è legato al piano in
    # rotazione, o se è lui la radice in rotazione (in C una radice è genitore
    # di sé stessa, notcurses.c:631). Con la memoria esaurita il nome del piano
    # temporaneo può mancare (notcurses.c:622) o non essere leggibile
    # (notcurses.c:2678), e in quel caso i metodi non lo saltano.
    #
    # @return [self]
    # @raise [PlaneError] se la rotazione non è possibile (anche sullo
    #   stdplane), se il piano è già in rotazione, o se un callback di resize
    #   lo tocca (il piano resta ridimensionato e vuoto)
    # @raise [ClosedError] se il piano è chiuso
    def rotate_cw
      Guard.run do
        ptr = to_ptr
        rc = @context.rotate_plane!(ptr.address, "Plane#rotate_cw") do
          keeping_base_cell { rewriting_rows(ptr) { FFI.ncplane_rotate_cw(ptr) } }
        end
        @context.raise_callback_errors!
        Util.check!(rc, PlaneError, "ncplane_rotate_cw")
        self
      end
    end

    # Ruota il piano di 90° in senso antiorario (+ncplane_rotate_ccw+), con le
    # stesse regole di {#rotate_cw}.
    #
    # @return [self]
    # @raise [PlaneError] se la rotazione non è possibile, se il piano è già in
    #   rotazione o se un callback di resize lo tocca (il piano resta
    #   ridimensionato e vuoto)
    # @raise [ClosedError] se il piano è chiuso
    def rotate_ccw
      Guard.run do
        ptr = to_ptr
        rc = @context.rotate_plane!(ptr.address, "Plane#rotate_ccw") do
          keeping_base_cell { rewriting_rows(ptr) { FFI.ncplane_rotate_ccw(ptr) } }
        end
        @context.raise_callback_errors!
        Util.check!(rc, PlaneError, "ncplane_rotate_ccw")
        self
      end
    end

    # --- cursore ---

    # Sposta il cursore del piano (+ncplane_cursor_move_yx+). Il wrapper
    # controlla la posizione prima della chiamata: il C di 3.0.18 cambia x anche
    # quando poi rifiuta y.
    #
    # @param y [Integer, nil] riga; nil = non cambiarla
    # @param x [Integer, nil] colonna; nil = non cambiarla
    # @return [self]
    # @raise [PlaneError] se la posizione risultante è fuori dal piano
    # @raise [TypeError, ArgumentError] se un argomento non è un int del C né nil
    # @raise [ClosedError] se il piano è chiuso
    def move_cursor(y, x)
      Guard.run do
        ptr = to_ptr
        cy, cx = cursor
        y = (NilClass === y) ? cy : Util.int!(y, "y")
        x = (NilClass === x) ? cx : Util.int!(x, "x")
        cursor_target!(y, x)
        Util.check!(FFI.ncplane_cursor_move_yx(ptr, y, x), PlaneError, "ncplane_cursor_move_yx(#{y}, #{x})")
        self
      end
    end

    # Sposta il cursore rispetto alla posizione attuale
    # (+ncplane_cursor_move_rel+), con lo stesso controllo di {#move_cursor}.
    #
    # @param dy [Integer] righe
    # @param dx [Integer] colonne
    # @return [self]
    # @raise [PlaneError] se la posizione finale è fuori dal piano
    # @raise [TypeError, ArgumentError] se un argomento non è un int del C
    # @raise [ClosedError] se il piano è chiuso
    def move_cursor_rel(dy, dx)
      Guard.run do
        ptr = to_ptr
        Util.int!(dy, "dy")
        Util.int!(dx, "dx")
        cy, cx = cursor
        cursor_target!(cy + dy, cx + dx)
        Util.check!(FFI.ncplane_cursor_move_rel(ptr, dy, dx), PlaneError, "ncplane_cursor_move_rel(#{dy}, #{dx})")
        self
      end
    end

    # Porta il cursore in (0, 0) (+ncplane_home+).
    # @return [self]
    # @raise [ClosedError] se il piano è chiuso
    def home
      Guard.run do
        FFI.ncplane_home(to_ptr)
        self
      end
    end

    # @return [Array(Integer, Integer)] posizione del cursore [y, x] (+ncplane_cursor_yx+)
    # @raise [ClosedError] se il piano è chiuso
    def cursor = Guard.run { WriteState.new(to_ptr).cursor }
    alias_method :cursor_yx, :cursor

    # @return [Integer] riga del cursore (+ncplane_cursor_y+)
    # @raise [ClosedError] se il piano è chiuso
    def cursor_y = Guard.run { FFI.ncplane_cursor_y(to_ptr) }

    # @return [Integer] colonna del cursore (+ncplane_cursor_x+)
    # @raise [ClosedError] se il piano è chiuso
    def cursor_x = Guard.run { FFI.ncplane_cursor_x(to_ptr) }

    # --- contenuto ---

    # Contenuto della cella (y, x) (+ncplane_at_yx+). Sulla metà destra di un
    # glifo largo restituisce il glifo (con stili e canali della metà
    # sinistra); su una cella vuota l'EGC e gli stili della cella base, con i
    # canali della cella. Sulla cella "\n" che notcurses 3.0.18 lascia sotto il
    # cursore dopo un a capo (putstr su un piano che scorre) restituisce l'EGC
    # "": il C la disegna come uno spazio, non come la cella base.
    #
    # Bug di 3.0.18 aggirato: con la metà destra di un glifo largo rimasta da
    # sola in colonna 0 (dopo un resize o una cancellazione parziale)
    # +ncplane_at_yx+ può non tornare più; il wrapper cerca da sé la metà
    # sinistra e, in quel caso, restituisce la cella base.
    #
    # Su un piano con un bitmap (sixel o Kitty) solleva PlaneError, come
    # {#contents}: +ncplane_at_yx+ restituisce lì la sequenza di escape dello
    # sprixel, che con Kitty il C libera dopo il disegno (+strdup(NULL)+,
    # SIGSEGV). Il wrapper riconosce il bitmap dai campi privati del piano (vedi
    # "Campi privati" nella classe): senza, la chiamata va al C.
    #
    # @param y [Integer, nil] riga; nil = riga del cursore
    # @param x [Integer, nil] colonna; nil = colonna del cursore
    # @return [Cell]
    # @raise [ArgumentError, TypeError] se le coordinate sono fuori dal piano
    #   o non sono Integer
    # @raise [PlaneError] se il cursore è oltre l'ultima colonna, se il piano
    #   ha un bitmap o se la lettura fallisce
    # @raise [ClosedError] se il piano è chiuso
    def at(y: nil, x: nil)
      Guard.run do
        ptr = to_ptr
        y, x = cell_coords!(y, x, WriteState.new(ptr))
        st = internals(ptr)
        raise PlaneError, "at(#{y}, #{x}): il piano ha un bitmap e notcurses non ne legge le celle" if st && !st[:sprite].null?

        x -= 1 while x.positive? && wide_right?(ptr, y, x)
        return base if wide_right?(ptr, y, x)

        styles = ::FFI::MemoryPointer.new(:uint16)
        channels = ::FFI::MemoryPointer.new(:uint64)
        egc = FFI.ncplane_at_yx(ptr, y, x, styles, channels)
        Util.check_ptr!(egc, PlaneError, "ncplane_at_yx(#{y}, #{x})")
        Cell.from_c(Util.take_string(egc), styles.read_uint16, channels.read_uint64)
      end
    end

    # Cella base (+ncplane_base+): il contenuto mostrato dove il piano non ha
    # scritto nulla. ncplane_base copia l'EGC della base nell'egcpool: se il
    # pool è pieno, con notcurses 3.0.18 il wrapper legge la base dai campi
    # privati del piano, senza copia, e la lettura riesce lo stesso.
    #
    # @return [Cell]
    # @raise [PlaneError] solo con una versione di notcurses diversa dalla
    #   3.0.18, se l'egcpool del piano (16 MiB) non ha spazio per una copia
    #   dell'EGC della base
    # @raise [ClosedError] se il piano è chiuso
    def base
      Guard.run do
        ptr = to_ptr
        cell = FFI::NcCell.new
        begin
          return cell_content(ptr, cell) unless FFI.ncplane_base(ptr, cell).negative?
        ensure
          FFI.nccell_release(ptr, cell)
        end
        # ncplane_base fallisce solo se la copia nel pool non entra (nccell_duplicate, notcurses.c:1575-1577,
        # render.c:133-139, internal.h:909-926): i 16 byte della base, letti in una volta dai campi privati, e l'EGC
        # dove sta (ICH-592)
        st = internals(ptr)
        raise PlaneError, "ncplane_base fallita: l'egcpool del piano (16 MiB) non ha spazio per una copia della base" unless st

        copy = FFI::NcCell.new
        copy.to_ptr.put_bytes(0, st[:basecell].to_ptr.read_bytes(CELL_BYTES))
        cell_content(ptr, copy)
      end
    end

    # Imposta la cella base (+ncplane_set_base+).
    #
    # @param egc [String] un solo grapheme cluster ("" = nessun carattere)
    # @param styles [Integer, Symbol, Array<Symbol>] stili
    # @param channels [Channels, Integer] colori
    # @return [self]
    # @raise [PlaneError] se l'egcpool del piano (16 MiB) non ha spazio per
    #   l'EGC (il messaggio nomina l'egcpool; la base resta com'era), o se
    #   notcurses rifiuta l'EGC
    # @raise [CellError] se notcurses divide il grapheme in più caratteri (vedi
    #   {Cell}): il C terrebbe solo il primo
    # @raise [TypeError, ArgumentError] se un argomento non è valido (più di un
    #   grapheme cluster, caratteri di controllo, 16 MiB o più, ...)
    # @raise [ClosedError] se il piano è chiuso
    def set_base(egc: " ", styles: 0, channels: 0)
      Guard.run do
        to_ptr # un piano chiuso dà ClosedError prima degli errori sugli argomenti (ICH-789)
        text = Cell.egc!(egc)
        mask = Util.styles_value(styles)
        chans = Util.channels_value(channels)
        ptr = to_ptr # il puntatore dopo la conversione degli argomenti (ICH-789)
        # ncplane_set_base tiene il primo pezzo di un grapheme diviso, senza errore (ICH-217); single_egc! divide
        # anche con l'egcpool pieno
        single_egc!(ptr, text) unless text.ascii_only?
        # con il pool pieno il C ha già scritto stili e canali e rilasciato l'EGC vecchio (notcurses.h:754-756,
        # internal.h:1449, 1464)
        rehearse!(ptr, text) { |copy| FFI.ncplane_set_base(copy, text, mask, chans) }
        Util.check!(FFI.ncplane_set_base(ptr, text, mask, chans), PlaneError, "ncplane_set_base")
        self
      end
    end

    # Testo del piano in una regione, riga dopo riga, senza separatori di riga
    # e senza le celle vuote; un glifo largo compare una volta (come
    # +ncplane_contents+). Salta anche la cella "\n" che notcurses 3.0.18
    # lascia sotto il cursore dopo un a capo (vedi {#at}).
    #
    # Bug di 3.0.18 aggirato: +ncplane_contents+ lascia nell'egcpool del piano
    # una copia di ogni EGC di più di 4 byte a ogni chiamata (il pool cresce
    # fino al limite di 16 MiB): il wrapper legge le celle una per una con
    # +ncplane_at_yx_cell+ e le rilascia. Con il pool pieno quella lettura
    # fallisce sugli EGC di più di 4 byte: il wrapper li legge con
    # +ncplane_at_yx+, che non usa il pool, come {#at}.
    #
    # @param y [Integer] prima riga, 0...righe
    # @param x [Integer] prima colonna, 0...colonne
    # @param rows [Integer, nil] righe; nil = fino al bordo
    # @param cols [Integer, nil] colonne; nil = fino al bordo
    # @return [String] testo UTF-8
    # @raise [ArgumentError, TypeError] se la regione esce dal piano
    # @raise [PlaneError] se la lettura fallisce (per esempio su un piano con
    #   un bitmap)
    # @raise [ClosedError] se il piano è chiuso
    def contents(y: 0, x: 0, rows: nil, cols: nil)
      Guard.run do
        ptr = to_ptr
        prows, pcols = dims
        Util.integer!(y, "y", 0...prows)
        Util.integer!(x, "x", 0...pcols)
        rows = (NilClass === rows) ? prows - y : Util.integer!(rows, "rows", 1..(prows - y))
        cols = (NilClass === cols) ? pcols - x : Util.integer!(cols, "cols", 1..(pcols - x))
        out = String.new(encoding: Encoding::BINARY)
        cell = FFI::NcCell.new
        begin
          y.upto(y + rows - 1) do |yy|
            x.upto(x + cols - 1) do |xx|
              # la cella viene riusata: ncplane_at_yx_cell rilascia prima il contenuto precedente
              len = FFI.ncplane_at_yx_cell(ptr, yy, xx, cell)
              if len.negative?
                out << unpooled_egc(ptr, yy, xx)
                next
              end

              egc = FFI.nccell_extended_gcluster(ptr, cell)
              out << egc if len.positive? && egc != "\n" # la cella che ncplane_put lascia dopo un a capo
            end
          end
        ensure
          FFI.nccell_release(ptr, cell)
        end
        out.force_encoding(Encoding::UTF_8)
      end
    end

    # Cancella tutto il piano (+ncplane_erase+): celle vuote, cursore in
    # (0, 0). Restano la cella base, lo stile e i colori del piano.
    #
    # @return [self]
    # @raise [ClosedError] se il piano è chiuso
    def erase
      Guard.run do
        FFI.ncplane_erase(to_ptr)
        self
      end
    end

    # Cancella un rettangolo di celle (+ncplane_erase_region+), dalla cella
    # (y, x) compresa verso destra e verso il basso, tagliato al bordo. Le
    # celle tornano vuote con stile e colori di default. Se la regione copre
    # solo metà di un glifo largo, anche l'altra metà diventa una cella vuota.
    #
    # @param y [Integer] riga di partenza, 0...righe
    # @param x [Integer] colonna di partenza, 0...colonne
    # @param rows [Integer] righe da cancellare, >= 1
    # @param cols [Integer] colonne da cancellare, >= 1
    # @return [self]
    # @raise [ArgumentError, TypeError] se un argomento non è valido
    # @raise [PlaneError] se la cancellazione fallisce
    # @raise [ClosedError] se il piano è chiuso
    def erase_region(y, x, rows, cols)
      Guard.run do
        ptr = to_ptr
        prows, pcols = dims
        Util.integer!(y, "y", 0...prows)
        Util.integer!(x, "x", 0...pcols)
        Util.integer!(rows, "rows", 1..Util::INT32.max)
        Util.integer!(cols, "cols", 1..Util::INT32.max)
        keep_glyphs_whole(ptr, y, x, [rows, prows - y].min, [cols, pcols - x].min) do
          Util.check!(FFI.ncplane_erase_region(ptr, y, x, rows, cols), PlaneError, "ncplane_erase_region")
        end
        self
      end
    end

    # Fonde questo piano sopra dst (+ncplane_mergedown_simple+): dst prende il
    # risultato del render dei due piani nelle loro posizioni (alpha, cella
    # base, ...); questo piano non cambia.
    #
    # Bug di 3.0.18: +ncplane_mergedown+ ignora la regione che riceve, quindi
    # il wrapper offre solo la fusione completa; lascia anche la metà destra
    # dei glifi larghi di dst con larghezza 0, e il wrapper riscrive quei glifi
    # (il cursore di dst non cambia). Per trovarli legge ogni cella di dst: su
    # un piano grande (per esempio 50x200) la fusione costa qualche
    # millisecondo invece di una frazione. La lettura (+ncplane_at_yx_cell+)
    # copia l'EGC nell'egcpool di dst e fallisce se il pool è pieno (16 MiB;
    # solo per gli EGC di più di 4 byte): quei glifi il wrapper li riscrive
    # leggendo l'EGC con +ncplane_at_yx+, che non usa il pool, con gli stili e
    # i colori della cella. Se nemmeno questa riscrittura riesce, le due metà
    # del glifo diventano celle vuote.
    #
    # Una metà sinistra orfana di src (un glifo largo tagliato da un resize)
    # seguita da un glifo: notcurses disegnerebbe il glifo largo intero, sopra
    # il glifo dopo. Durante la fusione il wrapper la cambia in uno spazio con
    # gli stessi stili e colori (src torna com'era dopo): dst mostra lo spazio
    # e il glifo, con i colori composti come nelle altre celle. Senza i campi
    # privati il glifo largo resta intero.
    #
    # +ncplane_mergedown+ copia anche ogni EGC di più di 4 byte nell'egcpool di
    # dst senza rilasciare le copie vecchie: il pool cresceva a ogni fusione e,
    # al limite di 16 MiB, le celle di dst restavano vuote senza errore. Il
    # wrapper rilascia le copie vecchie, che legge dai campi privati di dst con
    # le condizioni di "Campi privati" nella classe (altrimenti il pool cresce
    # come prima). Durante la fusione le copie vecchie e quelle nuove stanno
    # insieme nel pool: se le nuove non entrano (EGC di dst per più di circa
    # 8 MiB), il wrapper annulla la fusione e solleva PlaneError. Questi
    # controlli raddoppiano circa il costo: su un piano 50x200 la fusione
    # passa da circa 5 a circa 11 ms, e la ricerca delle metà sinistre orfane
    # di src la porta a circa 15 ms.
    #
    # Un gestore +trap+ non deve cambiare dst né src durante merge_down (notcurses
    # non è rientrante). Il wrapper rilegge dst prima di rilasciare o
    # ripristinare, ma questo restringe le finestre, non le chiude: un trap
    # gira anche al ritorno dei metodi C. La fusione può restare a metà
    # (copie vecchie nel pool, PlaneError anche con spazio nel pool) e il
    # processo può andare in crash.
    #
    # Se dst ha fatto scroll, le sue righe restano nell'ordine che si vede
    # (vedi "Righe dopo uno scroll" nella classe).
    #
    # @param dst [Plane] piano di destinazione, della stessa pila
    # @return [self]
    # @raise [PlaneError] se dst è il piano stesso o sta in un'altra pila, se
    #   la fusione fallisce (per esempio con un bitmap), o se l'egcpool di dst
    #   non ha spazio per copiare i suoi EGC (dst non cambia; se un gestore
    #   trap ha cambiato dst durante la fusione, alcune celle restano vuote)
    # @raise [TypeError] se dst non è un Plane
    # @raise [ClosedError] se uno dei piani è chiuso
    def merge_down(dst)
      Guard.run do
        ptr = to_ptr
        target = same_context_plane!(dst, "dst")
        raise PlaneError, "merge_down: dst è il piano stesso" if target.address == ptr.address
        raise PlaneError, "merge_down: dst è in un'altra pila" unless FFI.ncpile_top(ptr).address == FFI.ncpile_top(target).address

        # un'eccezione asincrona fra il rilascio e il ripristino lascerebbe celle con EGC già rilasciati; i gestori
        # trap girano comunque: i controlli di release_unused! e undo_merge! rileggono dst prima di toccarlo
        lost = Thread.handle_interrupt(Object => :never) do
          old = (st = internals(target)) && fb_bytes(st)
          top = st && st[:logrow]
          blanked = blank_orphan_lefts!(ptr)
          begin
            Util.check!(FFI.ncplane_mergedown_simple(ptr, target), PlaneError, "ncplane_mergedown_simple")
            # il C ha scritto il framebuffer nuovo dalla riga 0, nell'ordine che si vede, e ha lasciato logrow
            # (render.c:596-603) (ICH-214); il C fallisce solo prima di cambiare il framebuffer (render.c:521-590)
            st[:logrow] = 0 if st
          ensure
            blanked.each { |cell, bytes| cell.write_bytes(bytes) }
          end
          # il C ha copiato ogni EGC nel framebuffer nuovo e ha liberato quello vecchio senza rilasciarli (ICH-482)
          st = old && internals(target)
          fresh = st && fb_bytes(st)
          if fresh && lost_egc?(fresh, st[:lenx])
            if undo_merge!(target, st, old, fresh)
              st[:logrow] = top # il framebuffer di prima torna con la sua riga in cima
              :undone
            else
              :lost
            end
          else
            release_unused!(target, pooled(old)) if fresh
            nil
          end
        end
        raise PlaneError, "merge_down: l'egcpool di dst non ha spazio per copiare i suoi EGC (dst non è cambiato)" if lost == :undone

        restore_wide_glyphs!(target)
        # glifi larghi nuovi senza le scritture: un resize del C li può tagliare a dimensioni già controllate
        @context.tracked_plane(target.address)&.cut_glyphs_cols = nil
        raise PlaneError, "merge_down: l'egcpool di dst non ha spazio per copiare i suoi EGC (celle di dst vuote)" if lost
        self
      end
    end

    # Converte in grigio i colori delle celle (+ncplane_greyscale+). I colori
    # di default e di palette diventano RGB espliciti (un default diventa
    # nero); la cella base e i colori del piano non cambiano.
    #
    # @return [self]
    # @raise [ClosedError] se il piano è chiuso
    def greyscale
      Guard.run do
        FFI.ncplane_greyscale(to_ptr)
        self
      end
    end

    # --- immagini ---

    # Converte una regione del piano in pixel RGBA (+ncplane_as_rgba+),
    # leggendo ogni cella come un glifo del blitter: ogni cella deve contenere
    # uno spazio o un blocco del blitter (un altro carattere, o una cella mai
    # scritta con la base vuota, fanno fallire la conversione). Le celle con
    # alpha non opaco danno pixel trasparenti (0). Senza argomenti converte
    # tutto il piano; le regole della regione sono quelle di {Visual.from_plane}.
    #
    # @param blitter [Symbol, Integer] blitter di lettura (non :pixel né :default;
    #   :four_by_one e :eight_by_one, solo per i plot, sollevano ArgumentError)
    # @param y [Integer, nil] riga di partenza, >= 0; nil = riga del cursore
    # @param x [Integer, nil] colonna di partenza, >= 0; nil = colonna del cursore
    # @param rows [Integer, nil] righe, >= 1; nil = fino al bordo
    # @param cols [Integer, nil] colonne, >= 1; nil = fino al bordo
    # @return [Array(String, Integer, Integer)] [pixel RGBA (BINARY, 4 byte per
    #   pixel, riga dopo riga), altezza in pixel, larghezza in pixel]
    # @raise [PlaneError] se la conversione fallisce
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se il piano è chiuso
    def as_rgba(blitter, y: 0, x: 0, rows: nil, cols: nil)
      Guard.run do
        ptr = to_ptr
        blit = Util.image_blitter_value(blitter)
        if [FFI::NCBLIT_PIXEL, FFI::NCBLIT_DEFAULT].include?(blit)
          raise ArgumentError, "as_rgba: i blitter :pixel e :default non sono ammessi"
        end

        begy, begx, leny, lenx = Util.c_region(y, x, rows, cols)
        pxy = ::FFI::MemoryPointer.new(:uint)
        pxx = ::FFI::MemoryPointer.new(:uint)
        buf = FFI.ncplane_as_rgba(ptr, blit, begy, begx, leny, lenx, pxy, pxx)
        Util.check_ptr!(buf, PlaneError, "ncplane_as_rgba")
        begin
          height = pxy.read_uint
          width = pxx.read_uint
          [buf.read_bytes(height * width * 4), height, width]
        ensure
          Util.free(buf)
        end
      end
    end

    # Disegna un codice QR da (0, 0) del piano (+ncplane_qrcode+), in un'area
    # di al massimo rows x cols celle. Il cursore deve essere in (0, 0).
    #
    # La build di notcurses senza qrcodegen (per esempio quella di Arch Linux)
    # ha solo uno stub che fallisce: in quel caso una chiamata che supera i
    # controlli degli argomenti e del cursore solleva sempre PlaneError.
    #
    # Glifi larghi (ICH-488): il C disegna il codice con il blitter :half, che
    # scrive ogni cella da sola, e su una metà di un glifo largo lascerebbe
    # l'altra metà orfana. Il wrapper svuota l'altra metà, che diventa una
    # cella vuota, come {Visual.blit_rgba}. Il controllo legge i glifi larghi
    # nelle rows x cols celle da (0, 0): il costo è proporzionale a quell'area.
    #
    # Cursore (ICH-542): il C di 3.0.18 usa la posizione del cursore come
    # indice del proprio buffer di pixel (fill.c:612-616). Con il cursore fuori
    # da (0, 0) scrive oltre il buffer e corrompe la heap, e disegna comunque
    # il codice da (0, 0) del piano (fill.c:625-629). Il wrapper solleva
    # ArgumentError prima della chiamata C. Muovi il cursore in (0, 0) prima
    # della chiamata; per un codice in un'altra posizione disegnalo su un piano
    # figlio ({#create_child} con y: e x:).
    #
    # @param data [String] byte da codificare, non vuoto
    # @param rows [Integer] righe disponibili, >= 1
    # @param cols [Integer] colonne disponibili, >= 1
    # @return [Array(Integer, Integer, Integer)] [versione del QR, righe e
    #   colonne usate]
    # @raise [PlaneError] se il codice non entra nell'area, o senza qrcodegen
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ArgumentError] se il cursore non è in (0, 0)
    # @raise [ClosedError] se il piano è chiuso
    def qrcode(data, rows:, cols:)
      Guard.run do
        to_ptr # un piano chiuso dà ClosedError prima degli errori sugli argomenti (ICH-789)
        raise TypeError, "data deve essere String, non #{Util.class_name(data)}" unless String === data

        # copia del core: empty?, b e bytesize non sono metodi di una sottoclasse di String (ICH-789)
        copy = String.new(data)
        raise ArgumentError, "data non può essere vuoto" if copy.empty?

        ymax = ::FFI::MemoryPointer.new(:uint)
        xmax = ::FFI::MemoryPointer.new(:uint)
        ymax.write_uint(Util.integer!(rows, "rows", 1..Util::INT32.max))
        xmax.write_uint(Util.integer!(cols, "cols", 1..Util::INT32.max))
        bytes = copy.b
        size = bytes.bytesize
        buf = ::FFI::MemoryPointer.new(:uchar, size)
        buf.put_bytes(0, bytes)
        # il C indicizza il proprio buffer di square x square pixel con il cursore (fill.c:612-616): fuori da
        # (0, 0) scrive (y * square + x) * 4 byte oltre il buffer. Il puntatore si rilegge dopo la copia core dei
        # dati (ICH-789): da qui al C non gira altro codice dell'utente
        ptr = to_ptr
        cy, cx = WriteState.new(ptr).cursor
        unless cy.zero? && cx.zero?
          raise ArgumentError, "cursore in (#{cy}, #{cx}): qrcode disegna solo con il cursore in (0, 0). " \
                               "Usa move_cursor(0, 0), oppure un piano figlio per un codice in un'altra posizione"
        end
        # il C disegna il codice da (0, 0) (fill.c:625-629), in al massimo rows x cols celle; il codice può
        # essere più piccolo: il controllo copre anche l'interno
        version = keeping_glyphs_whole(0, 0, rows, cols, all: true) do
          FFI.ncplane_qrcode(ptr, ymax, xmax, buf, size)
        end
        Util.check!(version, PlaneError, "ncplane_qrcode (notcurses compilato senza qrcodegen?)")
        [version, ymax.read_uint, xmax.read_uint]
      end
    end

    # --- testo ---

    # Scrive un testo dal cursore, o da (y, x), con lo stile e i colori del
    # piano (+ncplane_putstr_yx+, +ncplane_putstr+, +ncplane_putstr_stained+).
    # Il cursore avanza dopo il testo. Sui piani che scorrono il testo va a capo
    # e "\n" passa alla riga successiva (sullo stdplane ogni a capo esegue anche
    # un render, che rilascia il GVL se nessun altro thread Ruby sta
    # calcolando: vedi release_gvl: di {Context#initialize}); con l'autogrow il
    # piano cresce.
    #
    # Eccezioni asincrone (Thread#raise, Thread#kill, Timeout, Ctrl-C): il C
    # scrive un EGC per chiamata, e l'eccezione può arrivare fra due EGC; il
    # testo resta scritto fino a lì, con il cursore dopo l'ultimo EGC
    # scritto. Sullo stdplane che scorre, durante il render senza GVL di un a
    # capo l'eccezione arriva appena quella chiamata torna, subito dopo l'EGC
    # che va a capo, e il frame arriva intero al terminale. Per scrivere tutto
    # il testo prima dell'eccezione:
    # Thread.handle_interrupt(Object => :never) { plane.putstr(text) } (su
    # Ruby 3.1-3.3 l'Interrupt di un segnale non si rinvia).
    #
    # Il wrapper controlla il testo prima della chiamata, così il piano non
    # resta scritto a metà:
    # - su un piano che non scorre e non cresce il testo deve entrare nella
    #   riga, dalla colonna di partenza;
    # - con x: o align: il primo carattere deve entrare nella riga (su un piano
    #   che scorre il C di 3.0.18 scriverebbe fuori dalla riga);
    # - TAB rifiutati: con un TAB nell'ultima colonna il C scrive fuori dalla
    #   riga (espandili prima, per esempio con String#gsub);
    # - caratteri rifiutati se notcurses li scrive come un EGC di larghezza zero
    #   (U+200B, un segno combinante isolato, il keycap U+20E3 di "1️⃣", le
    #   vocali hangul separate, i riempitivi hangul U+3164 e U+FFA0): quando li
    #   scrive nella riga, il C li mette in una cella propria, che
    #   {Notcurses.strwidth} non conta; con il cursore a fine riga li rifiuta
    #   dopo aver scritto il testo che li precede; U+2028 e U+2029 (il C li
    #   tronca a un byte). Il controllo fa
    #   dividere al C i pezzi che la scrittura gli passa, che seguono i
    #   grapheme cluster di Ruby: un grapheme di più di 4 byte va al C da solo.
    #   Così lo stesso testo può avere un esito diverso fra versioni di Ruby:
    #   "a\u0897\u0300" si scrive su Ruby 4.0, dove è un grapheme solo, ed è
    #   rifiutato su Ruby 3.1-3.4, che non conoscono U+0897 e lo staccano
    #   dalla "a";
    # - un indicatore regionale da solo: notcurses lo conta largo 1 colonna,
    #   Ghostty 1.4 e Kitty 0.51 lo disegnano largo 2, e il testo dopo si
    #   sposta sullo schermo. Una bandiera (due indicatori) si scrive in due
    #   celle larghe 1: Ghostty e Kitty la disegnano larga 2, un terminale che
    #   non raggruppa i grapheme (libghostty-vt senza il modo 2027) larga 4.
    #
    # Kitty 0.51 disegna largo 1 colonna un coniugato indiano ("क्ष") che
    # notcurses e Ghostty 1.4 contano largo 2: su Kitty il testo dopo si sposta
    # a sinistra e una scrittura successiva lascia residui. Il wrapper non
    # cambia il testo: su Kitty scrivi il testo di {Notcurses.break_conjuncts}.
    #
    # Bug di 3.0.18 aggirati:
    # - dopo uno ZWJ (U+200D) il C unisce tutto il resto del testo allo stesso
    #   carattere; il wrapper spezza il testo dopo ogni grapheme cluster con
    #   uno ZWJ;
    # - dopo una riga piena il cursore resta oltre l'ultima colonna, e lì il C
    #   esegue "\n" con due a capo (notcurses.c:1891 e 1906), lasciando una
    #   riga vuota; il wrapper porta prima il cursore sull'ultima colonna, così
    #   "\n" passa sempre alla riga successiva.
    #
    # @param text [String] testo UTF-8 senza caratteri di controllo, tranne
    #   "\n" sui piani che scorrono
    # @param y [Integer, nil] riga; nil = riga del cursore
    # @param x [Integer, nil] colonna; nil = colonna del cursore
    # @param align [Symbol, nil] :left, :center o :right: allinea il testo
    #   nella riga, al posto di x: (senza "\n")
    # @param stained [Boolean] true = ogni carattere prende stile e colori
    #   della cella che sostituisce (senza "\n"; il testo deve entrare nella
    #   riga)
    # @return [Integer] colonne scritte ("\n" vale 1)
    # @raise [ArgumentError, TypeError] se un argomento non è valido (caratteri
    #   rifiutati, coordinate fuori dal piano, x: insieme ad align:), o se
    #   notcurses caricherebbe un pezzo del testo come un carattere di 16 MiB
    #   o più, che non entra nell'egcpool di nessun piano (prima di scrivere;
    #   un testo più lungo in pezzi più corti si scrive)
    # @raise [PlaneError] se il testo non entra nel piano, se l'egcpool del
    #   piano (16 MiB) non ha spazio per un EGC di più di 4 byte del testo (il
    #   C scrive gli EGC prima e si ferma lì; il glifo dove si ferma e il
    #   cursore restano com'erano; il messaggio nomina l'egcpool e l'EGC), o
    #   se notcurses rifiuta la scrittura (per esempio su un piano con un
    #   bitmap)
    # @raise [RenderError] su uno stdplane che scorre, se fallisce il render
    #   che prima della scrittura lo porta alle dimensioni del terminale
    # @raise [TerminalTooSmallError] su uno stdplane che scorre, se il
    #   terminale è più piccolo dei margini del contesto
    # @raise [Exception] l'eccezione di un callback Ruby di resize (crescita
    #   per autogrow, render dello stdplane che scorre)
    # @raise [ClosedError] se il piano è chiuso
    def putstr(text, y: nil, x: nil, align: nil, stained: false)
      Guard.run do
        ptr = to_ptr
        str, graphemes, columns = output_text!(ptr, text, "text")
        raise ArgumentError, "putstr: usa x: oppure align:, non entrambi" if x && align

        Util.bool!(stained, "stained")
        return 0 if str.empty?

        state = WriteState.new(ptr)
        plan = text_plan(str, graphemes, columns, state.cols)
        write_text!(ptr, str, plan, state, y: y, x: x, align: align, stained: stained)
      end
    end

    # Scrive un testo formattato con Kernel#format (il printf del C non si
    # chiama da Ruby: niente formati C né va_list). Stessi controlli di
    # {#putstr}.
    #
    # @param fmt [String] formato di Kernel#format
    # @param args [Array] argomenti del formato
    # @param y [Integer, nil] riga; nil = riga del cursore
    # @param x [Integer, nil] colonna; nil = colonna del cursore
    # @param align [Symbol, nil] :left, :center o :right, al posto di x:
    # @param stained [Boolean] come in {#putstr}
    # @return [Integer] colonne scritte
    # @raise [ArgumentError, TypeError] se il formato o un argomento non sono
    #   validi
    # @raise [PlaneError, RenderError, TerminalTooSmallError] come {#putstr}
    # @raise [ClosedError] se il piano è chiuso
    def printf(fmt, *args, y: nil, x: nil, align: nil, stained: false)
      putstr(Kernel.format(fmt, *args), y: y, x: x, align: align, stained: stained)
    end

    # Scrive un solo carattere (grapheme cluster) dal cursore, o da (y, x),
    # con lo stile e i colori del piano (+ncplane_putegc_yx+,
    # +ncplane_putegc_stained+). Stessi controlli di {#putstr}; per andare a
    # capo usa putstr("\n"). Sullo stdplane che scorre l'a capo automatico
    # rilascia il GVL come in {#putstr}.
    #
    # @param egc [String, Integer] un grapheme cluster, o un codepoint Unicode
    # @param y [Integer, nil] riga; nil = riga del cursore
    # @param x [Integer, nil] colonna; nil = colonna del cursore
    # @param stained [Boolean] true = prende stile e colori della cella che
    #   sostituisce
    # @return [Integer] colonne scritte
    # @raise [ArgumentError, TypeError, RangeError] se egc non è un solo
    #   grapheme cluster stampabile, se occupa 16 MiB o più (non entra
    #   nell'egcpool di nessun piano), o se le coordinate sono fuori dal piano
    # @raise [CellError] se notcurses divide il grapheme in più caratteri (per
    #   esempio una bandiera)
    # @raise [PlaneError] se il carattere non entra nel piano, se l'egcpool
    #   del piano (16 MiB) non ha spazio per l'EGC (il piano non cambia), o se
    #   notcurses rifiuta la scrittura
    # @raise [TerminalTooSmallError] su uno stdplane che scorre, se il
    #   terminale è più piccolo dei margini del contesto
    # @raise [Exception] l'eccezione di un callback Ruby di resize
    # @raise [ClosedError] se il piano è chiuso
    def putegc(egc, y: nil, x: nil, stained: false)
      Guard.run do
        ptr = to_ptr
        text, cols = egc_to_write!(ptr, egc, stained)
        state = WriteState.new(ptr)
        ty, tx = text_target!(text, cols, state, y: y, x: x, align: nil, stained: stained) { cols }
        rc = with_glyph_kept(ptr, text, ty, tx, state, width: cols, single: true) do
          if stained then FFI.ncplane_putegc_stained(ptr, text, nil)
          elsif egc_line_break?(text, tx, state, cols)
            # senza GVL un altro thread può cambiare la String dell'utente: il C ne legge una copia
            line_break_call do |free|
              free ? FFI.ncplane_putegc_yx_nogvl(ptr, ty, tx, text.dup, nil) : FFI.ncplane_putegc_yx(ptr, ty, tx, text, nil)
            end
          else
            FFI.ncplane_putegc_yx(ptr, ty, tx, text, nil)
          end
        end
        @context.raise_callback_errors!
        raise PlaneError, "ncplane_putegc_yx(#{Util.egc_label(text)}) fallita (#{rc})#{egcpool_hint(ptr, text)}" if rc.negative?

        rc
      end
    end

    # Scrive una cella dal cursore, o da (y, x), con lo stile e i colori della
    # cella (+ncplane_putc_yx+). Una cella vuota ("") lascia una cella
    # trasparente. Stessi controlli di posizione di {#putstr}. Sullo stdplane
    # che scorre l'a capo automatico rilascia il GVL come in {#putstr}.
    #
    # @param cell [Cell]
    # @param y [Integer, nil] riga; nil = riga del cursore
    # @param x [Integer, nil] colonna; nil = colonna del cursore
    # @return [Integer] colonne occupate (1 per una cella vuota)
    # @raise [TypeError] se cell non è una Cell
    # @raise [ArgumentError] se le coordinate sono fuori dal piano
    # @raise [CellError] se notcurses non accetta l'EGC della cella
    # @raise [PlaneError] se la cella non entra nel piano, se l'egcpool del
    #   piano (16 MiB) non ha spazio per l'EGC (una scrittura con una Cell ne
    #   tiene nel pool anche una copia temporanea; il piano resta com'era, il
    #   messaggio nomina l'egcpool), o se notcurses rifiuta la scrittura
    # @raise [TerminalTooSmallError] su uno stdplane che scorre, se il
    #   terminale è più piccolo dei margini del contesto
    # @raise [Exception] l'eccezione di un callback Ruby di resize
    # @raise [ClosedError] se il piano è chiuso
    def putc(cell, y: nil, x: nil)
      Guard.run do
        to_ptr # un piano chiuso dà ClosedError prima degli errori su cell (ICH-789)
        # Cell === e non is_a?, e una Cell dell'utente diventa una Cell esatta del core prima del puntatore (ICH-789)
        cell = Cell.own!(cell)
        ptr = to_ptr

        cols = [cell.width, 1].max
        state = WriteState.new(ptr)
        ty, tx = text_target!(cell.egc, cols, state, y: y, x: x, align: nil, stained: false) { cols }
        rc = with_nccell(ptr, cell) do |nc|
          rehearse!(ptr, cell.egc, state: state) { |copy| FFI.ncplane_putc_yx(copy, ty, tx, nc) } if cell.egc.bytesize > 4
          if egc_line_break?(cell.egc, tx, state, cols)
            line_break_call { |free| free ? FFI.ncplane_putc_yx_nogvl(ptr, ty, tx, nc) : FFI.ncplane_putc_yx(ptr, ty, tx, nc) }
          else
            FFI.ncplane_putc_yx(ptr, ty, tx, nc)
          end
        end
        @context.raise_callback_errors!
        Util.check!(rc, PlaneError, "ncplane_putc_yx(#{Util.egc_label(cell.egc)})")
      end
    end

    # Scrive un testo a capo sulle parole, una riga del piano dopo l'altra,
    # dalla riga y. Ogni riga è allineata in tutta la larghezza del piano;
    # "\n" chiude un paragrafo; gli spazi tra le parole si riducono a uno; una
    # parola più larga del piano va a capo dove serve. Sui piani che scorrono
    # il testo fa scorrere il piano (con l'autogrow il piano cresce; sullo
    # stdplane lo scroll rilascia il GVL come l'a capo di {#putstr}); sugli
    # altri deve entrare nelle righe rimaste. Un'eccezione asincrona durante
    # lo scroll arriva dopo lo scroll e prima della riga: vedi {#putstr}.
    # Tutti i controlli del testo avvengono prima della prima scrittura: un
    # testo che il wrapper rifiuta non lascia righe scritte. Il testo va a
    # capo per la larghezza che il piano ha alla chiamata: una riga più larga
    # di quella larghezza è rifiutata anche se un callback di resize
    # allargherebbe il piano durante la scrittura. Su uno stdplane che scorre
    # un testo di più righe porta prima lo stdplane alle dimensioni del
    # terminale, senza scrivere sul terminale, e va a capo per quella larghezza:
    # i controlli del testo vengono prima, e di nuovo se la larghezza cambia.
    # Se il terminale cambia dimensione durante la scrittura, il render di uno
    # scroll ridimensiona lo stdplane a metà del testo: alcune righe si possono
    # perdere o finire fuori ordine (bug di notcurses 3.0.18, vedi la classe).
    #
    # Scritto in Ruby sopra {#putstr}: +ncplane_puttext+ di 3.0.18 può andare
    # in ciclo infinito (parole con caratteri larghi su piani che scorrono),
    # restituisce errore anche dopo una scrittura completa, allinea a destra
    # lasciando vuota l'ultima colonna e parte dalla colonna del cursore.
    #
    # @param text [String] testo, con le regole di {#putstr} ("\n" ammesso
    #   anche sui piani che non scorrono)
    # @param y [Integer, nil] prima riga; nil = riga del cursore
    # @param align [Symbol] :left, :center o :right
    # @return [Integer] colonne scritte
    # @raise [ArgumentError, TypeError] se un argomento non è valido, o se
    #   notcurses caricherebbe un pezzo di una riga come un carattere di 16 MiB
    #   o più (prima di scrivere qualsiasi riga)
    # @raise [PlaneError] se il testo non entra nel piano (prima di scrivere),
    #   o se l'egcpool del piano (16 MiB) non ha spazio per un EGC di più di 4
    #   byte del testo (le righe e gli EGC prima restano scritti, il glifo
    #   dove notcurses si ferma resta com'era; il messaggio nomina l'egcpool)
    # @raise [RenderError] su uno stdplane che scorre, se fallisce il render
    #   che prima della scrittura lo porta alle dimensioni del terminale
    # @raise [TerminalTooSmallError] su uno stdplane che scorre, se il testo
    #   occupa più righe e il terminale è più piccolo dei margini del contesto
    #   (prima di scrivere)
    # @raise [Exception] l'eccezione di un callback Ruby di resize
    # @raise [ClosedError] se il piano è chiuso
    def puttext(text, y: nil, align: :left)
      Guard.run do
        ptr = to_ptr
        # i pezzi larghi 0 si cercano nelle righe, che la scrittura passa al C: wrap_lines toglie lo spazio dove va a
        # capo, e un segno che nel testo si legava a quello spazio apre la riga da solo
        str, graphemes, = output_text!(ptr, text, "text", measure: false)
        raise ArgumentError, "align = #{Util.shown(align)} non valido: usa :left, :center o :right" unless TEXT_ALIGNS.include?(align)

        state = WriteState.new(ptr)
        rows, cols = state.dims
        row = (NilClass === y) ? state.cursor[0] : Util.integer!(y, "y", 0...rows)
        lines, plans = puttext_rows!(ptr, str, graphemes, cols)
        unless row + lines.size <= rows || state.scrolling?
          raise PlaneError, "puttext: il testo occupa #{lines.size} righe, dalla riga #{row} ne restano #{rows - row}"
        end

        # più righe possono far scorrere lo stdplane, e lo scroll fa un render: se il terminale è cambiato, il C
        # ridimensionerebbe lo stdplane a metà del testo, con le righe fuori ordine (logrow, notcurses.c:1780). Il
        # render viene prima, come per un "\n" in putstr, ma dopo i controlli: un testo rifiutato non chiama i callback
        # di resize. Se la larghezza cambia, il testo va a capo e si controlla di nuovo
        sync_scrolling_stdplane!(ptr, state) { lines.size > 1 }
        lines, plans = puttext_rows!(ptr, str, graphemes, state.cols) unless state.cols == cols
        written = 0
        lines.zip(plans) do |line, plan|
          if row >= state.rows
            # non scrollup: annidato nella Guard.run di puttext terrebbe sempre il GVL (ICH-611)
            scroll_lines!(ptr, 1, scrolling_stdplane?(state) && line_release?)
            state.forget!
            row = state.rows - 1
          end
          if plan
            written += write_text!(ptr, line, plan, state, y: row, x: nil, align: align, stained: false)
            state.fixed? ? state.forget_cursor! : state.forget!
          end
          row += 1
        end
        written
      end
    end

    # Controlla un testo con le regole di {#putstr}, senza scriverlo.
    # Notcurses::UI lo usa per rifiutare il testo di un componente alla
    # creazione: le regole che dipendono da notcurses (per esempio il keycap
    # "1️⃣", che notcurses 3.0.18 divide con un pezzo largo 0) Ruby non le vede
    # da solo (ICH-232).
    # @api private
    # @param text [String] testo
    # @param name [String] nome usato nel messaggio d'errore
    # @return [String] il testo, UTF-8
    # @raise [ArgumentError, TypeError] se {#putstr} rifiuterebbe il testo
    #   (caratteri rifiutati, o un pezzo che notcurses caricherebbe come un
    #   carattere di 16 MiB o più, che non entra mai nell'egcpool); lo spazio
    #   nell'egcpool del piano non è controllato
    # @raise [ClosedError] se il piano è chiuso
    def check_text!(text, name) = Guard.run {
      ptr = to_ptr # un piano chiuso dà ClosedError prima degli errori sugli argomenti (ICH-789)
      # copia del core del nome: i messaggi non chiamano to_s di una sottoclasse di String (ICH-789)
      output_text!(ptr, text, Util.string!(name, "name")).first
    }

    # --- stile e colori dell'output ---

    # @return [Array<Symbol>] stili delle scritture successive (+ncplane_styles+)
    # @raise [ClosedError] se il piano è chiuso
    def styles = Guard.run { Util.styles_symbols(FFI.ncplane_styles(to_ptr)) }

    # Imposta gli stili delle scritture successive (+ncplane_set_styles+). Il
    # terminale può non supportarli tutti (vedi {Context#supported_styles}).
    #
    # @param styles [Integer, Symbol, Array<Symbol>]
    # @raise [TypeError, ArgumentError] se uno stile non è valido
    # @raise [ClosedError] se il piano è chiuso
    def styles=(styles)
      Guard.run do
        to_ptr # un piano chiuso dà ClosedError prima degli errori sugli argomenti (ICH-789)
        mask = Util.styles_value(styles)
        FFI.ncplane_set_styles(to_ptr, mask)
      end
    end

    # Accende alcuni stili, lasciando gli altri come sono (+ncplane_on_styles+).
    #
    # @param styles [Array<Integer, Symbol, Array<Symbol>>]
    # @return [self]
    # @raise [TypeError, ArgumentError] se uno stile non è valido
    # @raise [ClosedError] se il piano è chiuso
    def on_styles(*styles)
      Guard.run do
        to_ptr # un piano chiuso dà ClosedError prima degli errori sugli argomenti (ICH-789)
        mask = Util.styles_mask(styles)
        FFI.ncplane_on_styles(to_ptr, mask)
        self
      end
    end

    # Spegne alcuni stili (+ncplane_off_styles+).
    #
    # @param styles [Array<Integer, Symbol, Array<Symbol>>]
    # @return [self]
    # @raise [TypeError, ArgumentError] se uno stile non è valido
    # @raise [ClosedError] se il piano è chiuso
    def off_styles(*styles)
      Guard.run do
        to_ptr # un piano chiuso dà ClosedError prima degli errori sugli argomenti (ICH-789)
        mask = Util.styles_mask(styles)
        FFI.ncplane_off_styles(to_ptr, mask)
        self
      end
    end

    # @return [Channels] colori delle scritture successive (+ncplane_channels+)
    # @raise [ClosedError] se il piano è chiuso
    def channels = Guard.run { Channels.new(value: FFI.ncplane_channels(to_ptr)) }

    # Imposta i colori delle scritture successive (+ncplane_set_channels+).
    #
    # @param channels [Channels, Integer]
    # @raise [ArgumentError] se lo sfondo ha alpha :highcontrast (non ammesso
    #   da notcurses)
    # @raise [TypeError] se channels non è Channels o Integer
    # @raise [ClosedError] se il piano è chiuso
    def channels=(channels)
      Guard.run do
        FFI.ncplane_set_channels(to_ptr, Util.plane_channels_value(channels))
      end
    end

    # @return [Channel] colore di primo piano (+ncplane_fchannel+)
    # @raise [ClosedError] se il piano è chiuso
    def fchannel = Guard.run { Channel.new(value: FFI.ncplane_fchannel(to_ptr)) }

    # @return [Channel] colore di sfondo (+ncplane_bchannel+)
    # @raise [ClosedError] se il piano è chiuso
    def bchannel = Guard.run { Channel.new(value: FFI.ncplane_bchannel(to_ptr)) }

    # Imposta il colore di primo piano (+ncplane_set_fchannel+).
    # @param channel [Channel, Integer]
    # @raise [TypeError, ArgumentError] se channel non è valido
    # @raise [ClosedError] se il piano è chiuso
    def fchannel=(channel)
      Guard.run do
        FFI.ncplane_set_fchannel(to_ptr, Util.channel_value(channel))
      end
    end

    # Imposta il colore di sfondo (+ncplane_set_bchannel+).
    # @param channel [Channel, Integer]
    # @raise [ArgumentError] se channel ha alpha :highcontrast
    # @raise [TypeError] se channel non è Channel o Integer
    # @raise [ClosedError] se il piano è chiuso
    def bchannel=(channel)
      Guard.run do
        value = Util.channel_value(channel)
        raise ArgumentError, "l'alpha :highcontrast non è ammessa per lo sfondo" if Channel.new(value: value).alpha == :highcontrast

        FFI.ncplane_set_bchannel(to_ptr, value)
      end
    end

    # Componenti RGB del primo piano (+ncplane_fg_rgb8+). Hanno senso solo con
    # un colore RGB: con un colore di palette il blu è l'indice, con il
    # default restano i vecchi bit RGB.
    # @return [Array(Integer, Integer, Integer)] [r, g, b]
    # @raise [ClosedError] se il piano è chiuso
    def fg_rgb = Guard.run { rgb8_of { |r, g, b| FFI.ncplane_fg_rgb8(to_ptr, r, g, b) } }

    # Componenti RGB dello sfondo (+ncplane_bg_rgb8+), come {#fg_rgb}.
    # @return [Array(Integer, Integer, Integer)] [r, g, b]
    # @raise [ClosedError] se il piano è chiuso
    def bg_rgb = Guard.run { rgb8_of { |r, g, b| FFI.ncplane_bg_rgb8(to_ptr, r, g, b) } }

    # Colore RGB del primo piano come 0xRRGGBB (+ncplane_fg_rgb+), con i
    # limiti di {#fg_rgb}.
    # @return [Integer]
    # @raise [ClosedError] se il piano è chiuso
    def fg_rgb24 = Guard.run { FFI.ncplane_fg_rgb(to_ptr) }

    # Colore RGB dello sfondo come 0xRRGGBB (+ncplane_bg_rgb+), con i limiti
    # di {#fg_rgb}.
    # @return [Integer]
    # @raise [ClosedError] se il piano è chiuso
    def bg_rgb24 = Guard.run { FFI.ncplane_bg_rgb(to_ptr) }

    # @return [Symbol] alpha del primo piano (+ncplane_fg_alpha+): :opaque,
    #   :blend, :transparent o :highcontrast
    # @raise [ClosedError] se il piano è chiuso
    def fg_alpha = Guard.run { Util.alpha_symbol(FFI.ncplane_fg_alpha(to_ptr)) }

    # @return [Symbol] alpha dello sfondo (+ncplane_bg_alpha+)
    # @raise [ClosedError] se il piano è chiuso
    def bg_alpha = Guard.run { Util.alpha_symbol(FFI.ncplane_bg_alpha(to_ptr)) }

    # @return [Boolean] true se il primo piano usa il colore di default del
    #   terminale (+ncplane_fg_default_p+)
    # @raise [ClosedError] se il piano è chiuso
    def fg_default? = Guard.run { FFI.ncplane_fg_default_p(to_ptr) }

    # @return [Boolean] true se lo sfondo usa il colore di default del
    #   terminale (+ncplane_bg_default_p+)
    # @raise [ClosedError] se il piano è chiuso
    def bg_default? = Guard.run { FFI.ncplane_bg_default_p(to_ptr) }

    # Primo piano RGB (+ncplane_set_fg_rgb8+). L'alpha non cambia.
    #
    # @param r [Integer] rosso, 0..255
    # @param g [Integer] verde, 0..255
    # @param b [Integer] blu, 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] se un componente non è un Integer in 0..255
    # @raise [ClosedError] se il piano è chiuso
    def set_fg_rgb(r, g, b)
      Guard.run do
        rc = FFI.ncplane_set_fg_rgb8(to_ptr, Util.uint8!(r, "r"), Util.uint8!(g, "g"), Util.uint8!(b, "b"))
        Util.check!(rc, PlaneError, "ncplane_set_fg_rgb8")
        self
      end
    end

    # Sfondo RGB (+ncplane_set_bg_rgb8+). L'alpha non cambia.
    #
    # @param r [Integer] rosso, 0..255
    # @param g [Integer] verde, 0..255
    # @param b [Integer] blu, 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] se un componente non è un Integer in 0..255
    # @raise [ClosedError] se il piano è chiuso
    def set_bg_rgb(r, g, b)
      Guard.run do
        rc = FFI.ncplane_set_bg_rgb8(to_ptr, Util.uint8!(r, "r"), Util.uint8!(g, "g"), Util.uint8!(b, "b"))
        Util.check!(rc, PlaneError, "ncplane_set_bg_rgb8")
        self
      end
    end

    # Primo piano RGB con le componenti portate in 0..255
    # (+ncplane_set_fg_rgb8_clipped+): -5 diventa 0, 300 diventa 255.
    #
    # @param r [Integer] rosso, int del C
    # @param g [Integer] verde, int del C
    # @param b [Integer] blu, int del C
    # @return [self]
    # @raise [TypeError, ArgumentError] se un componente non è un int del C
    # @raise [ClosedError] se il piano è chiuso
    def set_fg_rgb_clipped(r, g, b)
      Guard.run do
        FFI.ncplane_set_fg_rgb8_clipped(to_ptr, Util.int!(r, "r"), Util.int!(g, "g"), Util.int!(b, "b"))
        self
      end
    end

    # Sfondo RGB con le componenti portate in 0..255
    # (+ncplane_set_bg_rgb8_clipped+), come {#set_fg_rgb_clipped}.
    #
    # @param r [Integer] rosso, int del C
    # @param g [Integer] verde, int del C
    # @param b [Integer] blu, int del C
    # @return [self]
    # @raise [TypeError, ArgumentError] se un componente non è un int del C
    # @raise [ClosedError] se il piano è chiuso
    def set_bg_rgb_clipped(r, g, b)
      Guard.run do
        FFI.ncplane_set_bg_rgb8_clipped(to_ptr, Util.int!(r, "r"), Util.int!(g, "g"), Util.int!(b, "b"))
        self
      end
    end

    # Primo piano RGB da 0xRRGGBB (+ncplane_set_fg_rgb+).
    # @param rgb [Integer] 0..0xffffff
    # @return [self]
    # @raise [TypeError, ArgumentError] se rgb non è valido
    # @raise [ClosedError] se il piano è chiuso
    def set_fg_rgb24(rgb)
      Guard.run do
        Util.check!(FFI.ncplane_set_fg_rgb(to_ptr, Util.integer!(rgb, "rgb", 0..0xff_ffff)), PlaneError, "ncplane_set_fg_rgb")
        self
      end
    end

    # Sfondo RGB da 0xRRGGBB (+ncplane_set_bg_rgb+).
    # @param rgb [Integer] 0..0xffffff
    # @return [self]
    # @raise [TypeError, ArgumentError] se rgb non è valido
    # @raise [ClosedError] se il piano è chiuso
    def set_bg_rgb24(rgb)
      Guard.run do
        Util.check!(FFI.ncplane_set_bg_rgb(to_ptr, Util.integer!(rgb, "rgb", 0..0xff_ffff)), PlaneError, "ncplane_set_bg_rgb")
        self
      end
    end

    # Primo piano da un indice della palette del terminale
    # (+ncplane_set_fg_palindex+); l'alpha diventa :opaque. Linee, box e fade
    # convertono il colore di palette in RGB (0, 0, indice).
    # @param index [Integer] 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] se index non è valido
    # @raise [ClosedError] se il piano è chiuso
    def set_fg_palindex(index)
      Guard.run do
        Util.check!(FFI.ncplane_set_fg_palindex(to_ptr, Util.uint8!(index, "index")), PlaneError, "ncplane_set_fg_palindex")
        self
      end
    end

    # Sfondo da un indice della palette (+ncplane_set_bg_palindex+), come
    # {#set_fg_palindex}.
    # @param index [Integer] 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] se index non è valido
    # @raise [ClosedError] se il piano è chiuso
    def set_bg_palindex(index)
      Guard.run do
        Util.check!(FFI.ncplane_set_bg_palindex(to_ptr, Util.uint8!(index, "index")), PlaneError, "ncplane_set_bg_palindex")
        self
      end
    end

    # Alpha del primo piano (+ncplane_set_fg_alpha+). Un alpha diverso da
    # :opaque su un colore di default lo rende un colore esplicito (i vecchi
    # bit RGB o di palette, oppure il nero).
    # @param alpha [Symbol, Integer] :opaque, :blend, :transparent,
    #   :highcontrast, o una costante NCALPHA_*
    # @return [self]
    # @raise [ArgumentError] se alpha non è valido
    # @raise [ClosedError] se il piano è chiuso
    def set_fg_alpha(alpha)
      Guard.run do
        Util.check!(FFI.ncplane_set_fg_alpha(to_ptr, Util.alpha_value(alpha)), PlaneError, "ncplane_set_fg_alpha")
        self
      end
    end

    # Alpha dello sfondo (+ncplane_set_bg_alpha+), come {#set_fg_alpha}.
    # @param alpha [Symbol, Integer] :opaque, :blend o :transparent
    # @return [self]
    # @raise [ArgumentError] se alpha non è valido o è :highcontrast
    # @raise [ClosedError] se il piano è chiuso
    def set_bg_alpha(alpha)
      Guard.run do
        value = Util.alpha_value(alpha)
        raise ArgumentError, "l'alpha :highcontrast non è ammessa per lo sfondo" if value == FFI::NCALPHA_HIGHCONTRAST

        Util.check!(FFI.ncplane_set_bg_alpha(to_ptr, value), PlaneError, "ncplane_set_bg_alpha")
        self
      end
    end

    # Primo piano con il colore di default del terminale
    # (+ncplane_set_fg_default+). I vecchi bit RGB o di palette restano: un
    # {#set_fg_alpha} successivo diverso da :opaque li fa riapparire.
    # @return [self]
    # @raise [ClosedError] se il piano è chiuso
    def set_fg_default
      Guard.run do
        FFI.ncplane_set_fg_default(to_ptr)
        self
      end
    end

    # Sfondo con il colore di default del terminale (+ncplane_set_bg_default+),
    # come {#set_fg_default}.
    # @return [self]
    # @raise [ClosedError] se il piano è chiuso
    def set_bg_default
      Guard.run do
        FFI.ncplane_set_bg_default(to_ptr)
        self
      end
    end

    # --- linee, box, riempimenti ---

    # Linea orizzontale di len caratteri dal cursore, o da (y, x)
    # (+ncplane_hline+, +ncplane_hline_interp+). Il cursore finisce dopo la
    # linea. Sui piani che scorrono la linea va a capo; sullo stdplane una
    # linea che va a capo rilascia il GVL come l'a capo di {#putstr}.
    #
    # Con from: e to: i colori passano da from a to (to non viene mai
    # raggiunto: l'ultima cella vale from + (to - from) * (len - 1) / len).
    # Senza, la linea usa i colori della cella; in entrambi i casi un colore di
    # palette diventa RGB (0, 0, indice).
    #
    # @param cell [Cell, String] carattere largo 1 colonna; una String usa
    #   stile e colori del piano
    # @param len [Integer] caratteri, >= 1: al massimo fino al bordo destro
    #   (righe * colonne sui piani che scorrono o crescono)
    # @param y [Integer, nil] riga; nil = riga del cursore
    # @param x [Integer, nil] colonna; nil = colonna del cursore
    # @param from [Channels, Integer, nil] colori della prima cella
    # @param to [Channels, Integer, nil] colori verso cui sfumare
    # @return [self]
    # @raise [ArgumentError, TypeError] se un argomento non è valido
    # @raise [CellError] se notcurses non accetta il carattere
    # @raise [PlaneError] se il cursore è oltre il bordo, se l'egcpool del
    #   piano (16 MiB) non ha spazio per l'EGC e per le sue copie (il C ne
    #   tiene una per la linea e una per cella; il piano e il cursore restano
    #   com'erano, il messaggio nomina l'egcpool), o se notcurses rifiuta la
    #   scrittura (la linea può restare disegnata in parte)
    # @raise [RenderError, TerminalTooSmallError] su uno stdplane che scorre,
    #   come in {#putstr}
    # @raise [Exception] l'eccezione di un callback Ruby di resize
    # @raise [ClosedError] se il piano è chiuso
    def hline(cell, len, y: nil, x: nil, from: nil, to: nil)
      Guard.run do
        to_ptr # un piano chiuso dà ClosedError prima degli errori su cell (ICH-789)
        cell = Cell.own!(cell) if Cell === cell # una Cell dell'utente prima del puntatore usato dal C (ICH-789)
        ptr = to_ptr
        line = line_cell!(cell, ptr)
        state = WriteState.new(ptr)
        top, left = line_start!(y, x, state)
        rows, cols = state.dims
        max = cols - left
        # una linea più lunga della riga serve solo su un piano che scorre o cresce
        # Integer === e non is_a?: il puntatore è già letto (ICH-780)
        max = rows * cols if !(Integer === len && len.between?(1, max)) && (state.scrolling? || state.autogrow?)
        Util.integer!(len, "len", 1..max)
        c1, c2 = interp_channels!(from, to)
        breaks = scrolling_stdplane?(state) && len > cols - left
        sync_scrolling_stdplane!(ptr, state) { len > cols - left }
        rc = with_nccell(ptr, line) do |nc|
          # free: la gemella senza GVL, con i colori della cella se mancano, come ncplane_hline (inline_reimpl.rb)
          draw = lambda do |target, free = false|
            Util.check!(FFI.ncplane_cursor_move_yx(target, top, left), PlaneError, "ncplane_cursor_move_yx(#{top}, #{left})")
            if free then FFI.ncplane_hline_interp_nogvl(target, nc, len, c1 || nc[:channels], c2 || nc[:channels])
            elsif c1.nil? then FFI.ncplane_hline(target, nc, len)
            else FFI.ncplane_hline_interp(target, nc, len, c1, c2)
            end
          end
          rehearse!(ptr, line.egc, state: state, &draw) if line.egc.bytesize > 4
          # una linea che va a capo: il render è dentro il ciclo di ncplane_putc di ncplane_hline_interp
          # (notcurses.c:2210), una chiamata C sola per tutta la linea (ICH-611)
          breaks ? line_break_call { |free| draw.call(ptr, free) } : draw.call(ptr)
        end
        @context.raise_callback_errors!
        Util.check!(rc, PlaneError, "ncplane_hline_interp")
        self
      end
    end

    # Linea verticale di len caratteri dal cursore, o da (y, x), verso il
    # basso (+ncplane_vline+, +ncplane_vline_interp+). Non fa mai scorrere il
    # piano. Con from: e to: i colori sfumano a passi interi
    # ((to - from) / (len + 1) per cella: con len >= 255 non c'è sfumatura).
    #
    # @param cell [Cell, String] carattere largo 1 colonna; una String usa
    #   stile e colori del piano
    # @param len [Integer] caratteri, 1..(righe sotto il cursore)
    # @param y [Integer, nil] riga; nil = riga del cursore
    # @param x [Integer, nil] colonna; nil = colonna del cursore
    # @param from [Channels, Integer, nil] colori della prima cella
    # @param to [Channels, Integer, nil] colori verso cui sfumare
    # @return [self]
    # @raise [ArgumentError, TypeError] se un argomento non è valido
    # @raise [CellError] se notcurses non accetta il carattere
    # @raise [PlaneError] se il cursore è oltre il bordo, se l'egcpool del
    #   piano (16 MiB) non ha spazio per l'EGC e per le sue copie (come in
    #   {#hline}), o se notcurses rifiuta la scrittura
    # @raise [ClosedError] se il piano è chiuso
    def vline(cell, len, y: nil, x: nil, from: nil, to: nil)
      Guard.run do
        to_ptr # un piano chiuso dà ClosedError prima degli errori su cell (ICH-789)
        cell = Cell.own!(cell) if Cell === cell # una Cell dell'utente prima del puntatore usato dal C (ICH-789)
        ptr = to_ptr
        line = line_cell!(cell, ptr)
        state = WriteState.new(ptr)
        top, left = line_start!(y, x, state)
        Util.integer!(len, "len", 1..(state.rows - top))
        c1, c2 = interp_channels!(from, to)
        rc = with_nccell(ptr, line) do |nc|
          draw = lambda do |target|
            Util.check!(FFI.ncplane_cursor_move_yx(target, top, left), PlaneError, "ncplane_cursor_move_yx(#{top}, #{left})")
            c1.nil? ? FFI.ncplane_vline(target, nc, len) : FFI.ncplane_vline_interp(target, nc, len, c1, c2)
          end
          rehearse!(ptr, line.egc, state: state, &draw) if line.egc.bytesize > 4
          draw.call(ptr)
        end
        Util.check!(rc, PlaneError, "ncplane_vline_interp")
        self
      end
    end

    # Disegna un box di rows x cols celle con l'angolo superiore sinistro nel
    # cursore, o in (y, x) (+ncplane_box+). Il cursore finisce a destra
    # dell'angolo inferiore destro.
    #
    # @param rows [Integer] righe, >= 2, dentro il piano
    # @param cols [Integer] colonne, >= 2, dentro il piano
    # @param y [Integer, nil] riga dell'angolo; nil = riga del cursore
    # @param x [Integer, nil] colonna dell'angolo; nil = colonna del cursore
    # @param set [Symbol, String, Array<Cell>] glifi: :light, :heavy,
    #   :rounded, :double, :ascii (senza UTF-8 notcurses usa :ascii), una
    #   String di 6 caratteri (ul ur ll lr hl vl) o 6 Cell con stile e colori
    #   propri; ogni glifo deve essere largo 1 colonna
    # @param styles [Integer, Symbol, Array<Symbol>] stili (non con 6 Cell)
    # @param channels [Channels, Integer] colori (non con 6 Cell)
    # @param hide [Array<Symbol>] lati da non disegnare: :top, :right,
    #   :bottom, :left
    # @param gradient [Array<Symbol>] lati con i colori sfumati tra i due
    #   angoli (glifo e stile di hl/vl; il secondo angolo non viene raggiunto)
    # @param corners [Integer] 0..3: lati adiacenti disegnati che servono
    #   perché un angolo venga disegnato (0 = sempre, 3 = mai)
    # @return [self]
    # @raise [ArgumentError, TypeError] se un argomento non è valido (anche un
    #   box che non entra nel piano)
    # @raise [CellError] se notcurses non accetta un glifo
    # @raise [PlaneError] se l'egcpool del piano (16 MiB) non ha spazio per i
    #   glifi e per le loro copie (come in {#hline}; il piano e il cursore
    #   restano com'erano, il messaggio nomina l'egcpool), o se notcurses
    #   rifiuta il disegno (il box può restare disegnato in parte)
    # @raise [ClosedError] se il piano è chiuso
    def box(rows, cols, y: nil, x: nil, set: :light, styles: 0, channels: 0, hide: [], gradient: [], corners: 0)
      Guard.run do
        to_ptr # un piano chiuso dà ClosedError prima degli errori sugli argomenti (ICH-789)
        top, left = line_start!(y, x)
        prows, pcols = dims
        Util.integer!(rows, "rows", 2..[prows - top, 2].max)
        Util.integer!(cols, "cols", 2..[pcols - left, 2].max)
        raise ArgumentError, "il box #{rows}x#{cols} in (#{top}, #{left}) esce dal piano #{prows}x#{pcols}" if top + rows > prows || left + cols > pcols

        ctl = box_ctlword(hide, gradient, corners)
        rc = with_box_cells(set, styles, channels) do |target, ul, ur, ll, lr, hl, vl|
          Util.check!(FFI.ncplane_cursor_move_yx(target, top, left), PlaneError, "ncplane_cursor_move_yx(#{top}, #{left})")
          FFI.ncplane_box(target, ul, ur, ll, lr, hl, vl, top + rows - 1, left + cols - 1, ctl)
        end
        Util.check!(rc, PlaneError, "ncplane_box")
        self
      end
    end

    # Box lungo il bordo del piano: {#box} di tutto il piano da (0, 0).
    #
    # @param set [Symbol, String, Array<Cell>] come in {#box}
    # @param styles [Integer, Symbol, Array<Symbol>] come in {#box}
    # @param channels [Channels, Integer] come in {#box}
    # @param hide [Array<Symbol>] come in {#box}
    # @param gradient [Array<Symbol>] come in {#box}
    # @param corners [Integer] come in {#box}
    # @return [self]
    # @raise [ArgumentError] se il piano ha meno di 2 righe o 2 colonne, e come {#box}
    # @raise [ClosedError] se il piano è chiuso
    def perimeter(set: :light, styles: 0, channels: 0, hide: [], gradient: [], corners: 0)
      box(dim_y, dim_x, y: 0, x: 0, set: set, styles: styles, channels: channels, hide: hide, gradient: gradient,
        corners: corners)
    end

    # Riempimento a macchia d'olio dalla cella (y, x) (+ncplane_polyfill_yx+):
    # sostituisce con cell la regione 4-connessa di celle con lo stesso EGC
    # della cella di partenza (stile e colori non contano). Riempire celle
    # vuote sovrascrive anche le metà destre dei glifi larghi. Se il
    # riempimento copre solo metà di un glifo largo, l'altra metà diventa una
    # cella vuota. Il cursore non si sposta.
    #
    # @param cell [Cell, String] carattere largo 1 colonna; una String usa
    #   stile e colori del piano
    # @param y [Integer, nil] riga di partenza; nil = riga del cursore
    # @param x [Integer, nil] colonna di partenza; nil = colonna del cursore
    # @return [Integer] celle riempite (0 se la cella di partenza ha già l'EGC di cell)
    # @raise [ArgumentError, TypeError] se un argomento non è valido
    # @raise [CellError] se notcurses non accetta il carattere
    # @raise [PlaneError] se l'egcpool del piano (16 MiB) non ha spazio per il
    #   carattere e per le sue copie (una per cella; il piano resta com'era,
    #   il messaggio nomina l'egcpool), o se il riempimento fallisce
    # @raise [ClosedError] se il piano è chiuso
    def polyfill(cell, y: nil, x: nil)
      Guard.run do
        to_ptr # un piano chiuso dà ClosedError prima degli errori su cell (ICH-789)
        cell = Cell.own!(cell) if Cell === cell # una Cell dell'utente prima del puntatore usato dal C (ICH-789)
        ptr = to_ptr
        fill = line_cell!(cell, ptr)
        top, left = line_start!(y, x)
        with_nccells(ptr, [fill]) do |nc|
          rehearse!(ptr, fill.egc) { |copy| FFI.ncplane_polyfill_yx(copy, top, left, nc) }
          keep_glyphs_whole(ptr, 0, 0, dim_y, dim_x, all: true, long_fill: fill.egc.bytesize > 4) do # regione non nota
            Util.check!(FFI.ncplane_polyfill_yx(ptr, top, left, nc), PlaneError, "ncplane_polyfill_yx")
          end
        end
      end
    end

    # Riempie un rettangolo con egc e colori sfumati tra i quattro angoli
    # (+ncplane_gradient+). Il contenuto precedente si perde; un glifo largo
    # coperto solo a metà diventa una cella vuota anche nell'altra metà. Il
    # cursore non si sposta. Il wrapper controlla i vincoli del C prima della chiamata (il
    # C fallirebbe dopo aver già cambiato celle): per primo piano e sfondo, o
    # tutti gli angoli hanno il colore di default o nessuno, gli alpha sono
    # uguali, niente colori di palette; con una riga servono ul == ll e
    # ur == lr, con una colonna ul == ur e ll == lr, in un'area 1x1 quattro
    # angoli uguali.
    #
    # @param egc [String] carattere largo 1 colonna, o "" (celle vuote colorate)
    # @param ul [Channels, Integer] colori dell'angolo superiore sinistro
    # @param ur [Channels, Integer] superiore destro
    # @param ll [Channels, Integer] inferiore sinistro
    # @param lr [Channels, Integer] inferiore destro
    # @param y [Integer] prima riga
    # @param x [Integer] prima colonna
    # @param rows [Integer, nil] righe; nil = fino al bordo
    # @param cols [Integer, nil] colonne; nil = fino al bordo
    # @param styles [Integer, Symbol, Array<Symbol>] stili delle celle
    # @return [Integer] celle scritte
    # @raise [ArgumentError, TypeError] se un argomento non è valido
    # @raise [CellError] se notcurses non accetta egc
    # @raise [PlaneError] se l'egcpool del piano (16 MiB) non ha spazio per le
    #   copie di egc (una per cella; il piano resta com'era, il messaggio
    #   nomina l'egcpool), o se il riempimento fallisce
    # @raise [ClosedError] se il piano è chiuso
    def gradient(egc, ul, ur, ll, lr, y: 0, x: 0, rows: nil, cols: nil, styles: 0)
      Guard.run do
        to_ptr # un piano chiuso dà ClosedError prima degli errori sugli argomenti (ICH-789)
        text = Cell.egc!(egc)
        unless text.empty?
          raise ArgumentError, "gradient: egc #{Util.egc_label(text)} deve essere largo 1 colonna" unless Notcurses.strwidth(text) == 1

          single_egc!(to_ptr, text)
        end
        corners = corner_values([ul, ur, ll, lr], 64)
        top, left, height, width = region!(y, x, rows, cols)
        corners_shape!(corners, height, width, rows_rule: true)
        mask = Util.styles_value(styles)
        ptr = to_ptr # il puntatore dopo il codice dell'utente (ICH-789)
        # con il pool pieno il C ha già scritto le celle prima, e azzerato i canali di quella che fallisce (fill.c:259-263)
        rehearse!(ptr, text) { |copy| FFI.ncplane_gradient(copy, top, left, height, width, text, mask, *corners) }
        keep_glyphs_whole(ptr, top, left, height, width, long_fill: text.bytesize > 4) do
          Util.check!(FFI.ncplane_gradient(ptr, top, left, height, width, text, mask, *corners), PlaneError, "ncplane_gradient")
        end
      end
    end

    # Riempie un rettangolo con mezzi blocchi "▀" a doppia risoluzione
    # verticale (+ncplane_gradient2x1+): ogni cella ha due righe di colore,
    # sfumate tra i quattro angoli; lo stile delle celle resta. Con un angolo
    # di default primo piano e sfondo diventano di default. Vincoli come in
    # {#gradient}, su canali singoli; con una colonna servono ul == ur e
    # ll == lr. Un glifo largo coperto solo a metà diventa una cella vuota
    # anche nell'altra metà. Serve un terminale UTF-8.
    #
    # @param ul [Channel, Integer] colore dell'angolo superiore sinistro
    # @param ur [Channel, Integer] superiore destro
    # @param ll [Channel, Integer] inferiore sinistro
    # @param lr [Channel, Integer] inferiore destro
    # @param y [Integer] prima riga
    # @param x [Integer] prima colonna
    # @param rows [Integer, nil] righe; nil = fino al bordo
    # @param cols [Integer, nil] colonne; nil = fino al bordo
    # @return [Integer] celle scritte
    # @raise [ArgumentError, TypeError] se un argomento non è valido
    # @raise [PlaneError] senza UTF-8, o se il riempimento fallisce
    # @raise [ClosedError] se il piano è chiuso
    def gradient2x1(ul, ur, ll, lr, y: 0, x: 0, rows: nil, cols: nil)
      Guard.run do
        to_ptr # un piano chiuso dà ClosedError prima degli errori sugli argomenti (ICH-789)
        corners = corner_values([ul, ur, ll, lr], 32)
        top, left, height, width = region!(y, x, rows, cols)
        corners_shape!(corners, height, width, rows_rule: false)
        raise PlaneError, "gradient2x1 richiede un terminale UTF-8" unless @context.can_utf8?

        ptr = to_ptr # il puntatore dopo il codice dell'utente (ICH-789)
        keep_glyphs_whole(ptr, top, left, height, width) do
          Util.check!(FFI.ncplane_gradient2x1(ptr, top, left, height, width, *corners), PlaneError,
            "ncplane_gradient2x1")
        end
      end
    end

    # Sfuma i colori di un rettangolo tra i quattro angoli lasciando EGC e
    # stili (+ncplane_stain+). Le celle vuote e le metà destre dei glifi larghi
    # non cambiano. Non tocca gli EGC: su metà di un glifo largo non lascia
    # metà orfane. Vincoli sui colori come in {#gradient}, senza quelli sulla
    # forma.
    #
    # @param ul [Channels, Integer] colori dell'angolo superiore sinistro
    # @param ur [Channels, Integer] superiore destro
    # @param ll [Channels, Integer] inferiore sinistro
    # @param lr [Channels, Integer] inferiore destro
    # @param y [Integer] prima riga
    # @param x [Integer] prima colonna
    # @param rows [Integer, nil] righe; nil = fino al bordo
    # @param cols [Integer, nil] colonne; nil = fino al bordo
    # @return [Integer] celle del rettangolo (anche quelle non cambiate)
    # @raise [ArgumentError, TypeError] se un argomento non è valido
    # @raise [PlaneError] se l'operazione fallisce
    # @raise [ClosedError] se il piano è chiuso
    def stain(ul, ur, ll, lr, y: 0, x: 0, rows: nil, cols: nil)
      Guard.run do
        to_ptr # un piano chiuso dà ClosedError prima degli errori sugli argomenti (ICH-789)
        corners = corner_values([ul, ur, ll, lr], 64)
        top, left, height, width = region!(y, x, rows, cols)
        ptr = to_ptr # il puntatore dopo il codice dell'utente (ICH-789)
        Util.check!(FFI.ncplane_stain(ptr, top, left, height, width, *corners), PlaneError, "ncplane_stain")
      end
    end

    # Imposta gli stili di un rettangolo lasciando EGC e colori
    # (+ncplane_format+; il nome evita di nascondere Kernel#format). Non tocca
    # gli EGC: su metà di un glifo largo non lascia metà orfane.
    #
    # @param styles [Integer, Symbol, Array<Symbol>]
    # @param y [Integer] prima riga
    # @param x [Integer] prima colonna
    # @param rows [Integer, nil] righe; nil = fino al bordo
    # @param cols [Integer, nil] colonne; nil = fino al bordo
    # @return [Integer] celle del rettangolo
    # @raise [ArgumentError, TypeError] se un argomento non è valido
    # @raise [PlaneError] se l'operazione fallisce
    # @raise [ClosedError] se il piano è chiuso
    def restyle(styles, y: 0, x: 0, rows: nil, cols: nil)
      Guard.run do
        to_ptr # un piano chiuso dà ClosedError prima degli errori sugli argomenti (ICH-789)
        mask = Util.styles_value(styles)
        top, left, height, width = region!(y, x, rows, cols)
        ptr = to_ptr # il puntatore dopo il codice dell'utente (ICH-789)
        Util.check!(FFI.ncplane_format(ptr, top, left, height, width, mask), PlaneError, "ncplane_format")
      end
    end

    # --- dissolvenze ---

    # Sfuma i colori del piano verso il nero in seconds secondi, cella base
    # compresa; i colori non vengono ripristinati. A ogni passo il wrapper
    # renderizza la pila del piano ({#render_pile}), chiama il blocco (se c'è)
    # e dorme fino al passo successivo; se è in ritardo salta passi, ma esegue
    # sempre l'ultimo. I colori di palette diventano RGB.
    #
    # Scritto in Ruby sopra {FadeContext}: +ncplane_fadeout+ di 3.0.18
    # renderizza la pila standard invece di quella del piano, dorme tenendo il
    # GVL e con un callback lento non arriva al nero.
    #
    # @param seconds [Numeric] durata, > 0
    # @yieldparam plane [Plane] il piano, dopo il render di ogni passo
    # @yieldreturn [Object] :stop per fermare la dissolvenza
    # @return [self]
    # @raise [PlaneError] se il terminale non permette le dissolvenze
    #   ({Context#can_fade?})
    # @raise [RenderError] se un render fallisce
    # @raise [TerminalTooSmallError] se il terminale è più piccolo dei margini
    #   del contesto (i colori del passo sono già applicati)
    # @raise [TypeError, ArgumentError] se seconds non è valido
    # @raise [ClosedError] se il piano è chiuso
    def fadeout(seconds, &block)
      duration = fade_seconds!(seconds)
      fade_context { |fc| fade_steps(fc, :fadeout, duration, block) }
      self
    end

    # Porta i colori del piano dal nero a quelli attuali in seconds secondi,
    # come {#fadeout} (la cella base non cambia). Al termine il piano ha di
    # nuovo i colori di partenza.
    #
    # @param seconds [Numeric] durata, > 0
    # @yieldparam plane [Plane] il piano, dopo il render di ogni passo
    # @yieldreturn [Object] :stop per fermare la dissolvenza
    # @return [self]
    # @raise [PlaneError] se il terminale non permette le dissolvenze
    # @raise [RenderError] se un render fallisce
    # @raise [TerminalTooSmallError] se il terminale è più piccolo dei margini
    #   del contesto (i colori del passo sono già applicati)
    # @raise [TypeError, ArgumentError] se seconds non è valido
    # @raise [ClosedError] se il piano è chiuso
    def fadein(seconds, &block)
      duration = fade_seconds!(seconds)
      fade_context { |fc| fade_steps(fc, :fadein, duration, block) }
      self
    end

    # Pulsa: dissolvenza dal nero ai colori attuali e ritorno al nero, ogni
    # fase in seconds secondi, finché il blocco non restituisce :stop.
    #
    # Scritto in Ruby: +ncplane_pulse+ di 3.0.18 resta nero dopo il primo
    # ciclo e senza callback non ritorna mai.
    #
    # @param seconds [Numeric] durata di ogni fase, > 0
    # @yieldparam plane [Plane] il piano, dopo il render di ogni passo
    # @yieldreturn [Object] :stop per fermare
    # @return [self]
    # @raise [ArgumentError] senza blocco, o se seconds non è valido
    # @raise [PlaneError] se il terminale non permette le dissolvenze
    # @raise [RenderError] se un render fallisce
    # @raise [TerminalTooSmallError] se il terminale è più piccolo dei margini
    #   del contesto (i colori del passo sono già applicati)
    # @raise [TypeError] se seconds non è un numero
    # @raise [ClosedError] se il piano è chiuso
    def pulse(seconds, &block)
      raise ArgumentError, "pulse richiede un blocco (restituisci :stop per fermare)" unless block

      duration = fade_seconds!(seconds)
      fade_context do |fc|
        loop do
          break if fade_steps(fc, :fadein, duration, block) == :stop
          break if fade_steps(fc, :fadeout, duration, block) == :stop
        end
      end
      self
    end

    # Fotografa i colori attuali del piano per una dissolvenza passo per passo
    # (+ncfadectx_setup+), per esempio dentro un ciclo di input.
    #
    # @return [FadeContext] il contesto; con un blocco, il valore del blocco
    #   (il contesto viene liberato alla fine)
    # @raise [PlaneError] se il terminale non permette le dissolvenze
    # @raise [ClosedError] se il piano è chiuso
    def fade_context(&block)
      Util.with_resource(FadeContext.new(self), &block)
    end

    # --- registro interno ---

    # @api private
    # @return [Integer] indirizzo del ncplane*
    def address = @ptr.address

    # Puntatore senza il controllo di chiusura, per confronti interni.
    # @api private
    def address_ptr = @ptr

    # Marca il piano come distrutto dal C (senza chiamare il distruttore).
    # @api private
    def invalidate!
      @closed = true
      @callbacks.clear
      @context.untrack_plane(self) if @generation.nil?
    end

    # Marca il piano come chiuso prima del distruttore C di un suo antenato
    # ({#family_destroy}); callback e registro li toglie poi {#invalidate!}.
    # Con false lo riapre: il distruttore C non è partito.
    # @api private
    def mark_closed!(closed)
      @closed = closed
    end

    # Il piano passa a un nuovo proprietario (un widget): {#close} non lo
    # distrugge più, e il piano si chiude con il proprietario.
    # @api private
    def transfer_to(owner)
      @owned = false
      @owner = owner
      @widget_plane = true
    end

    # @api private
    # @return [Boolean] true se il piano appartiene a un widget
    def widget_plane? = @widget_plane == true

    # Tiene vivo un ::FFI::Function finché il piano esiste.
    # @api private
    def retain_callback(fn)
      @callbacks << fn
    end

    # Applica al nuovo piano le parti delle opzioni da ricordare.
    # @api private
    def adopt_options!(keep)
      @margins = keep[:margins]
      @resize_fn = keep[:resizecb].is_a?(::FFI::Function) ? keep[:resizecb] : nil
      @callbacks << @resize_fn if @resize_fn
      @resize = keep[:resize]
    end

    # Esegue il blocco (un blit C che scrive celle di questo piano nel
    # rettangolo dato) e poi svuota l'altra metà dei glifi larghi che il blit
    # ha coperto solo a metà, come i riempimenti (ICH-450, ICH-486). Il
    # controllo legge solo i glifi a cavallo dei lati del rettangolo (ICH-549):
    # il costo è proporzionale alle sue righe. Con all: true legge anche quelli
    # dentro, per un blit che non scrive ogni cella del rettangolo: con
    # notcurses 3.0.18 il wrapper copia dal framebuffer, una riga alla volta,
    # le celle del rettangolo e chiede al C solo le celle larghe (ICH-556); con
    # un'altra versione o su un piano con un bitmap legge ogni cella, e il costo
    # è proporzionale all'area. Su un piano con un bitmap legge le celle dal
    # framebuffer, perché il C non le legge (ICH-669); con un'altra versione,
    # lì, non vede i glifi. La parte del rettangolo fuori dal piano
    # non conta.
    # @api private
    # @param top [Integer] prima riga del rettangolo
    # @param left [Integer] prima colonna del rettangolo
    # @param height [Integer] righe del rettangolo
    # @param width [Integer] colonne del rettangolo
    # @param all [Boolean] true = controlla anche i glifi dentro il rettangolo
    # @yieldreturn [Object] il risultato del blit
    # @return [Object] il valore del blocco
    # @raise [ClosedError] se il piano è chiuso
    def keeping_glyphs_whole(top, left, height, width, all: false, &block)
      Guard.run do
        # Visual lo chiama sul piano ricevuto: puntatore e misure senza to_ptr e dims, che un metodo ridefinito
        # renderebbe codice dell'utente dopo la lettura del puntatore (ICH-789)
        ptr = Util.ptr_of(self, Plane, "plane")
        rows, cols = WriteState.new(ptr).dims
        bottom = [top + height, rows].min
        right = [left + width, cols].min
        top = [top, 0].max
        left = [left, 0].max
        next yield if bottom <= top || right <= left # il blit non scrive celle del piano

        keep_glyphs_whole(ptr, top, left, bottom - top, right - left, all: all, &block)
      end
    end

    # Svuota le metà sinistre dei glifi larghi nell'ultima colonna del piano:
    # lì una metà sinistra è sempre orfana. Serve dopo un blit :pixel, che
    # riduce il piano allo sprixel tenendo l'origine (ncplane_resize in
    # ncvisual_render_pixels, visual.c:1127) e taglia il glifo a cavallo del
    # bordo nuovo (ICH-561). Legge e scrive le celle nei campi privati, in
    # ordine fisico: dopo il blit ncplane_at_yx_cell fallisce su ogni cella
    # (notcurses.c:279-283), il resize sposta le righe su un piano che ha
    # fatto scroll (notcurses.c:976-994), e
    # ncplane_erase_region su un piano 1x1 toglierebbe il bitmap
    # (ncplane_erase). La cella si svuota come nel ciclo di
    # ncplane_erase_region: nccell_release, poi nccell_init. Senza internals
    # (libreria diversa dalla 3.0.18) non cambia niente.
    # @api private
    # @return [nil]
    # @raise [ClosedError] se il piano è chiuso
    def clear_cut_lefts!
      Guard.run do
        # il puntatore con i metodi del wrapper, senza to_ptr del piano che Visual riceve come argomento (ICH-789)
        ptr = Util.ptr_of(self, Plane, "plane")
        st = internals(ptr)
        next if st.nil?

        cols = st[:lenx]
        st[:leny].times do |row|
          cell = FFI::NcCell.new(st[:fb] + (((row * cols) + cols - 1) * CELL_BYTES))
          next unless FFI.nccell_wide_left_p(cell)

          FFI.nccell_release(ptr, cell)
          FFI.nccell_init(cell)
        end
        nil
      end
    end

    private

    # Fotografia dei colori per {FadeContext} (+ncfadectx_setup+), sul
    # puntatore del piano letto con Util.ptr_of: un to_ptr ridefinito sul piano
    # non gira (ICH-789). Il C legge i colori nell'ordine che si vede
    # (fade.c:36-38) e i passi li scrivono nell'ordine della memoria (fade.c:122,
    # 185): su un piano che ha fatto scroll il wrapper porta logrow a 0 per la
    # sola lettura, così i due ordini coincidono (ICH-214). Uno scroll fatto da
    # un gestore trap durante la chiamata sposta logrow: il ripristino lo somma
    # a quello di prima.
    # @return [::FFI::Pointer] ncfadectx*, NULL se il terminale non permette le
    #   dissolvenze
    def fade_setup_ptr(ptr)
      st = internals(ptr)
      top = st ? st[:logrow] : 0
      return FFI.ncfadectx_setup(ptr) if top.zero?

      st[:logrow] = 0
      begin
        FFI.ncfadectx_setup(ptr)
      ensure
        st[:logrow] = (st[:logrow] + top) % st[:leny]
      end
    end

    # {#close} eseguito subito.
    def close_now
      Guard.run do
        return nil if closed? || !@owned

        ctx = @context
        ctx.check_not_in_callback!("Plane#close", PlaneError)
        # prima del C: i piani presi in prestito sono già invalidi se un'eccezione asincrona ferma la pulizia
        ctx.planes_destroyed!
        begin
          rc = FFI.ncplane_destroy(@ptr)
        ensure
          # anche con un'eccezione asincrona al ritorno del C: il piano è già liberato, e un close rimasto in
          # coda (Guard::IdleJob) non deve chiamare il distruttore una seconda volta. @closed è la prima
          # scrittura di invalidate!; il resto è pulizia che può mancare
          invalidate!
          ctx.planes_destroyed!
        end
        Util.check!(rc, PlaneError, "ncplane_destroy")
        nil
      end
    end

    # {#family_destroy} eseguito subito.
    def family_destroy_now
      Guard.run do
        ptr, victims = family_victims
        ctx = @context
        # Prima del C i wrapper della famiglia sono chiusi e i piani presi in prestito invalidi: un'eccezione
        # asincrona durante la pulizia dopo il C non lascia aperto un wrapper di un piano liberato. La radice
        # per ultima, subito prima del C: con un'eccezione prima resta aperta, e la distruzione si può ripetere
        ctx.planes_destroyed!
        begin
          victims.each { |plane| plane.mark_closed!(true) }
        rescue Exception # rubocop:disable Lint/RescueException
          # il C non è partito: i discendenti sono vivi, e i loro wrapper tornano aperti
          victims.each { |plane| plane.mark_closed!(false) }
          raise
        end
        begin
          @closed = true
          rc = FFI.ncplane_family_destroy(ptr)
        ensure
          victims.each(&:invalidate!)
          invalidate!
          ctx.planes_destroyed!
        end
        Util.check!(rc, PlaneError, "ncplane_family_destroy")
        nil
      end
    end

    # I controlli di {#family_destroy}; con widgets: false senza quello sui
    # widget aperti (il gestore +trap+, che rinvia la distruzione).
    # @return [Array(::FFI::Pointer, Array<Plane>)] il puntatore e i wrapper
    #   dei discendenti
    def family_victims(widgets: true)
      Guard.run do
        ptr = to_ptr
        raise PlaneError, "family_destroy: il piano non è posseduto dal wrapper" unless @owned

        @context.check_not_in_callback!("Plane#family_destroy", PlaneError)
        victims = @context.tracked_planes.select do |plane|
          !plane.equal?(self) && FFI.ncplane_descendant_p(plane.address_ptr, ptr) != 0
        end
        if widgets && victims.any?(&:widget_plane?)
          raise PlaneError, "family_destroy: un discendente è il piano di un widget aperto (chiudi prima il widget)"
        end

        [ptr, victims]
      end
    end

    # Puntatore di un altro piano dello stesso contesto. Piano ===, @context e @ptr si leggono senza
    # chiamare is_a?, context o to_ptr di un oggetto dell'utente (ICH-789).
    def same_context_plane!(plane, name)
      Guard.run do
        raise TypeError, "#{name} deve essere Notcurses::Plane, non #{Util.class_name(plane)}" unless Plane === plane
        raise ArgumentError, "#{name} appartiene a un altro contesto" unless Util.context_of(plane).equal?(@context)

        Util.ptr_of(plane, Plane, name)
      end
    end

    # true se fn è il trampolino Ruby impostato dal wrapper su questo piano.
    def own_resize_function?(fn) = !@resize_fn.nil? && @resize_fn.address == fn.address

    # Simbolo del callback nativo con indirizzo fn, o nil.
    def native_resize_symbol(fn)
      NATIVE_RESIZE_CALLBACKS.each { |sym, name| return sym if Plane.native_function(name).address == fn.address }
      nil
    end

    def cursor_target!(y, x)
      rows, cols = dims
      return if y.between?(0, rows - 1) && x.between?(0, cols - 1)

      raise PlaneError, "cursore in (#{y}, #{x}) fuori dal piano #{rows}x#{cols}"
    end

    # Coordinate di una cella: nil = quella del cursore.
    # @return [Array(Integer, Integer)]
    def cell_coords!(y, x, state)
      rows, cols = state.dims
      if NilClass === y || NilClass === x
        cy, cx = state.cursor
        # dopo un output che riempie la riga il cursore resta a x == colonne
        raise PlaneError, "il cursore (#{cy}, #{cx}) è oltre il bordo del piano" unless cy < rows && cx < cols
      end
      y = (NilClass === y) ? cy : Util.integer!(y, "y", 0...rows)
      x = (NilClass === x) ? cx : Util.integer!(x, "x", 0...cols)
      [y, x]
    end

    # Campi privati di ptr; nil (niente workaround) se la libreria non è la 3.0.18 o i campi non coincidono con i getter.
    def internals(ptr)
      return nil unless Util.private_layouts?

      st = Internals.new(ptr)
      st if st[:leny] == FFI.ncplane_dim_y(ptr) && st[:lenx] == FFI.ncplane_dim_x(ptr) &&
        st[:scrolling] == FFI.ncplane_scrolling_p(ptr) && st[:autogrow] == FFI.ncplane_autogrow_p(ptr)
    end

    # Esegue il blocco, una chiamata C che riscrive il framebuffer di ptr dalla riga fisica 0 nell'ordine che si
    # vede, ma lascia logrow com'era dopo l'ultimo scroll (ICH-214): il resize che copia le celle
    # (notcurses.c:975-1005) e la rotazione (fill.c:446-451). Dopo, porta logrow a 0. Il C ha riscritto il
    # framebuffer se è riuscito, o se il framebuffer è cambiato (un callback nativo di un figlio ha restituito -1
    # dopo il resize, notcurses.c:1005-1008); con una rotazione rifiutata o una malloc fallita non lo tocca.
    # Il wrapper scrive solo l'intero logrow, che il C riduce modulo le righe (internal.h:486-489): un gestore
    # trap che scrive sul piano prima di questa scrittura trova le righe ruotate. Con early (un resize, che
    # chiama i callback dei figli dopo aver riscritto il framebuffer, notcurses.c:1005-1008) logrow va a 0
    # prima del primo callback Ruby di resize (ruby_resize_function): il callback vede le righe dritte, un suo
    # resize del piano non rientra in straighten_rows! e un suo scroll resta (review della PR #57). Senza early
    # (la rotazione, che scrive le celle dopo i callback del suo resize) logrow va a 0 solo dopo la chiamata.
    # @return [Integer] il ritorno del blocco
    def rewriting_rows(ptr, early: false)
      st = internals(ptr)
      fb = st && st[:fb].address
      zeroed = false
      zero = lambda do |_done|
        next if zeroed

        st[:logrow] = 0
        zeroed = true
      end
      @context.base_restores << zero if early && st
      rc = yield
      st[:logrow] = 0 if st && !zeroed && (rc.zero? || st[:fb].address != fb)
      rc
    ensure
      @context.base_restores.delete(zero)
    end

    # Rimette le righe di ptr nell'ordine fisico dopo uno scroll (logrow diverso da 0), prima di un resize o
    # della crescita per autogrow: a colonne invariate il C riusa il framebuffer com'è (realloc,
    # notcurses.c:902-917), rilascia gli EGC per riga logica (907-912) e aggiunge o toglie le righe in fondo
    # alla memoria, quindi perde o sposta righe (ICH-214). Due resize del C a contenuto invariato, il primo con
    # una colonna in più, passano dal percorso che copia le righe nell'ordine che si vede (notcurses.c:918-921,
    # 970-1003): con keepx e xoff a 0 il ciclo di rilascio di notcurses.c:998-1000 tocca solo la colonna in più.
    # I callback di resize dei figli girano due volte; un glifo largo che uno di loro scrive sulla colonna in più
    # resta tagliato dal secondo resize, e il controllo dei bordi lo svuota. Se un callback ha ridimensionato il
    # piano durante il primo resize, il secondo non serve. Se un callback fa scorrere il piano nel secondo
    # resize, logrow torna diverso da 0 e il resize del chiamante sbaglierebbe ancora: il wrapper ripete i due
    # resize una volta sola (again), perché un callback che fa scorrere il piano a ogni resize non finirebbe mai.
    # Non tocca lo stdplane (ncplane_resize lo rifiuta,
    # notcurses.c:1016) né un piano con un bitmap (il resize lo staccherebbe, notcurses.c:875-877, 923-937).
    # @return [Integer] 0, o il valore negativo di un callback nativo di un figlio (i resize restano applicati)
    def straighten_rows!(ptr, again: true)
      st = internals(ptr)
      return 0 if st.nil? || st[:logrow].zero? || !st[:sprite].null? || !st[:tam].null? ||
        ptr.address == @context.stdplane.address

      rows, cols = dims
      wider = [rows, cols + 1]
      settle_cut_glyphs!(ptr)
      fb = st[:fb].address
      rc = rewriting_rows(ptr, early: true) { FFI.ncplane_resize(ptr, 0, 0, rows, cols, 0, 0, rows, cols + 1) }
      Util.check!(rc, PlaneError, "ncplane_resize") if st[:fb].address == fb # malloc fallita: piano invariato
      if dims == wider
        cursor = [st[:y], st[:x]]
        # il resize che toglie la colonna in più rilascia gli EGC delle celle perse solo sulla riga 0
        # (notcurses.c:998-1000: parte dall'indice nel framebuffer nuovo): quelli che un callback ha scritto
        # sulle altre righe resterebbero nell'egcpool. Li rilascia prima il C, svuotando la colonna
        Util.check!(FFI.ncplane_erase_region(ptr, 0, cols, rows, 1), PlaneError, "ncplane_erase_region")
        back = rewriting_rows(ptr, early: true) { FFI.ncplane_resize(ptr, 0, 0, rows, cols, 0, 0, rows, cols) }
        rc |= back
        # con la malloc fallita il C restituisce -1 e non tocca il piano. La larghezza da sola non basta: un
        # callback può aver riallargato il piano dopo un resize riuscito
        if back != 0 && dims == wider
          @context.raise_callback_errors!
          raise PlaneError, "ncplane_resize fallita: il piano che ha fatto scroll è rimasto con una colonna in più " \
                            "(#{wider.join("x")})"
        end
        # il C ha portato sull'ultima colonna un cursore fermo a fine riga (x == colonne, notcurses.c:942-944), e
        # la scrittura dopo coprirebbe l'ultimo carattere. ncplane_cursor_move_yx rifiuta x == colonne
        # (notcurses.c:732): il wrapper scrive il campo privato, se nessun callback ha spostato il cursore
        st[:x] = cols if cursor[1] == cols && [st[:y], st[:x]] == [cursor[0], cols - 1] && dims == [rows, cols]
      end
      clear_cut_glyphs!(ptr, force: true)
      rc |= straighten_rows!(ptr, again: false) if again
      rc
    end

    # Esegue il blocco, che fa un resize del C senza conservare niente (anche la rotazione, che ridimensiona il
    # piano a vuoto): notcurses.c:956-960 svuota l'egcpool, ma la cella base tiene il suo offset e Plane#base va
    # in SIGSEGV (ICH-489). Con un EGC di più di 4 byte, che sta nel pool, la cella base diventa uno spazio
    # durante la chiamata. Il wrapper scrive lo spazio nel campo privato senza rilasciare l'EGC: il C non può
    # usarne lo spazio nel pool, e senza spazio la base non tornerebbe più (ICH-531). Se il C non ha fatto il
    # resize (framebuffer uguale: rotazione rifiutata, malloc fallita) la base torna con i suoi byte; se l'ha
    # fatto, con ncplane_set_base nel pool svuotato, prima del primo callback Ruby di resize
    # (ruby_resize_function), che può riempire il pool, o dopo la chiamata. Una base cambiata nel frattempo da
    # un callback o da un trap vince. Con active falso (un resize che conserva celle, e quindi il pool) o senza
    # internals il blocco gira senza altro.
    def keeping_base_cell(active = true)
      Guard.run do
        ptr = to_ptr
        st = internals(ptr) if active
        return yield unless st && st[:basecell][:gcluster] >> 24 == 1 # EGC nel pool (cell_extended_p)

        cell = st[:basecell]
        saved = cell.to_ptr.read_bytes(CELL_BYTES)
        egc = FFI.nccell_extended_gcluster(ptr, cell)
        fb = st[:fb].address
        # gcluster " " (htole), width 1, stessi stili e canali; preparato prima: una sola scrittura
        temporary = space_bytes(saved)
        # una volta sola: dopo il ripristino un callback può impostare una base uguale allo spazio provvisorio
        restored = false
        restore = lambda do |done|
          next if restored || cell.to_ptr.read_bytes(CELL_BYTES) != temporary

          if st[:fb].address != fb
            Util.check!(FFI.ncplane_set_base(ptr, egc, cell[:stylemask], cell[:channels]), PlaneError, "ncplane_set_base")
            restored = true
          elsif done
            cell.to_ptr.write_bytes(saved)
          end
        end
        begin
          @context.base_restores << restore
          cell.to_ptr.write_bytes(temporary)
          yield
        ensure
          @context.base_restores.delete(restore)
          restore.call(true) unless closed?
        end
      end
    end

    # Byte di una nccell con uno spazio (htole) largo 1 al posto dell'EGC di bytes, con gli stessi stili e canali.
    def space_bytes(bytes) = " \0\0\0".b + bytes.byteslice(4, 1) + "\x01".b + bytes.byteslice(6..)

    # Metà sinistre orfane di ptr (glifi larghi tagliati da un resize) seguite da un glifo: ncplane_mergedown
    # disegnerebbe il glifo largo intero e lascerebbe la cella dopo senza EGC e con i colori della metà sinistra
    # (render.c:471-485). Per la fusione il wrapper le cambia in uno spazio con gli stessi stili e canali, senza
    # rilasciare l'EGC dal pool (ICH-532): il C compone lo spazio e il glifo dopo come le altre celle. Senza
    # internals non cambia niente.
    # @return [Array<Array(::FFI::Pointer, String)>] celle cambiate con i loro byte di prima, da riscrivere dopo
    def blank_orphan_lefts!(ptr)
      st = internals(ptr)
      return [] if st.nil?

      cols = st[:lenx]
      cells = fb_bytes(st).unpack("LxCx#{CELL_BYTES - 6}" * (st[:leny] * cols)).each_slice(2).to_a
      fb = st[:fb]
      cells.each_index.filter_map do |i|
        gcluster, width = cells[i]
        next if i % cols == cols - 1 || gcluster == 0 || width < 2 || cells[i + 1][0] == 0

        cell = fb + (i * CELL_BYTES)
        bytes = cell.read_bytes(CELL_BYTES)
        cell.write_bytes(space_bytes(bytes))
        [cell, bytes]
      end
    end

    # EGC della cella (y, x) letto con ncplane_at_yx (strdup, senza passare dall'egcpool) quando
    # ncplane_at_yx_cell non riesce a copiarlo nel pool pieno (ICH-490). PlaneError su un piano con un bitmap,
    # dove ncplane_at_yx copierebbe la sequenza dello sprixel (vedi unreadable_half), e senza internals, dove
    # il bitmap non si riconosce.
    def unpooled_egc(ptr, y, x)
      st = internals(ptr)
      egc = FFI.ncplane_at_yx(ptr, y, x, nil, nil) if st && st[:sprite].null?
      raise PlaneError, "ncplane_at_yx_cell(#{y}, #{x}) fallita" if egc.nil? || egc.null?

      Util.take_string(egc).b # contents accumula byte, come nccell_extended_gcluster
    end

    # Byte del framebuffer di st (Internals), in ordine fisico. CELL_BYTES invece di NcCell.size (un metodo
    # Ruby) restringe la finestra fra la lettura di fb e quella dei byte, dove un gestore trap può
    # ridimensionare il piano; non la chiude: un trap gira anche al ritorno dei metodi C.
    def fb_bytes(st) = st[:fb].read_bytes(st[:leny] * st[:lenx] * CELL_BYTES)

    # gcluster delle celle in bytes che tengono l'EGC nell'egcpool (byte alto 0x01, cell_extended_p di
    # egcpool.h:199).
    def pooled(bytes)
      bytes.unpack("Lx#{FFI::NcCell.size - 4}" * (bytes.bytesize / FFI::NcCell.size)).select { |g| g >> 24 == 1 }
    end

    # Rilascia dall'egcpool di ptr gli EGC dei gcluster dati. Prima di ogni rilascio rilegge il pool da st
    # (Internals di ptr): un gestore trap che ha svuotato il piano lo lascia NULL (SIGSEGV in nccell_release).
    # Con un blocco rilascia solo i gcluster per cui il blocco, chiamato subito prima, dà true. Restringe la
    # finestra, non la chiude: il trap può girare anche fra il controllo e il rilascio.
    def release_gclusters!(ptr, st, gclusters)
      cell = FFI::NcCell.new
      gclusters.each do |gcluster|
        cell[:gcluster] = gcluster
        next if st[:pool].null? || (gcluster & 0xffffff) >= st[:poolsize] || (block_given? && !yield(gcluster))

        FFI.nccell_release(ptr, cell)
      end
    end

    # Rilascia gli EGC dei gcluster dati (copie vecchie di merge_down, celle perse da un resize, ICH-215 e
    # ICH-639) che nessuna cella usa più. Salta quelli ancora nel framebuffer e quelli che il C ha già
    # rilasciato (primo byte 0: egcpool_release, egcpool.h:172-180, toglierebbe comunque un byte da
    # poolused); rilascia solo da un inizio di EGC (byte prima 0). I callback di resize dei figli e i gestori
    # trap possono svuotare o riscrivere il pool (Plane#erase, set_base): salta un pool vuoto, gli offset
    # oltre il pool di adesso e la cella base, che non sta nel framebuffer. I controlli sul pool girano subito
    # prima di ogni rilascio, dopo la lettura del framebuffer: un trap che nel frattempo riscrive il piano può
    # aver riusato l'offset (restringe la finestra, non la chiude).
    def release_unused!(ptr, gclusters)
      return if gclusters.empty?

      st = internals(ptr)
      return if st.nil?

      unused = gclusters - pooled(fb_bytes(st)) - [st[:basecell][:gcluster]]
      release_gclusters!(ptr, st, unused) do |g|
        idx = g & 0xffffff
        # pool riletto per ogni cella: un trap lo può liberare. != 0 e non nonzero?, che chiama zero? sotto la
        # guardia di ricorsione di Ruby: un trap che lì chiama nonzero? sullo stesso intero riceve NameError
        pool = st[:pool]
        !pool.null? && idx < st[:poolsize] && pool.get_uint8(idx) != 0 && (idx.zero? || pool.get_uint8(idx - 1) == 0)
      end
    end

    # gcluster delle celle di ptr che tengono l'EGC nell'egcpool, letti subito prima di una chiamata C di resize
    # che conserva celle e può perderne (ICH-639): ncplane_resize_internal non rilascia gli EGC delle celle perse,
    # salvo le colonne tagliate della riga 0 (il ciclo di notcurses.c:998-1000 usa l'indice del framebuffer nuovo
    # come colonna di quello vecchio) e le righe del ramo realloc (notcurses.c:902-917, per riga logica: con
    # logrow diverso da 0 sono righe sbagliate). Dopo la chiamata, e quindi dopo i callback dei figli, il
    # chiamante passa la lista a release_unused!, che decide sullo stato di allora: la lista dà solo i
    # candidati. Vuota senza campi privati, con il pool vuoto o senza EGC nel pool (poolused 0): lì non c'è
    # niente da perdere, e il framebuffer non si legge.
    def pooled_before_resize(ptr)
      st = internals(ptr)
      return [] if st.nil? || st[:pool].null? || st[:poolused].zero?

      pooled(fb_bytes(st))
    end

    # Annulla merge_down: rilascia le copie nuove (fresh) e riscrive il framebuffer di prima (old). Se un
    # gestore trap ha cambiato dst dopo la lettura di old, la fusione resta com'è: con dimensioni diverse la
    # scrittura andrebbe oltre il framebuffer, con un pool svuotato le celle punterebbero a EGC liberati.
    # true se ha riscritto il framebuffer di prima. Il controllo prima della scrittura è una sola espressione,
    # senza blocchi né lambda (ICH-529): un trap che gira dopo il suo ultimo metodo non si può escludere.
    def undo_merge!(ptr, st, old, fresh)
      size = old.bytesize
      top = pooled(old).map { |g| g & 0xffffff }.max || -1
      return false unless size == st[:leny] * st[:lenx] * CELL_BYTES && !st[:pool].null? && top < st[:poolsize]

      release_gclusters!(ptr, st, pooled(fresh))
      return false unless size == st[:leny] * st[:lenx] * CELL_BYTES && !st[:pool].null? && top < st[:poolsize]

      st[:fb].write_bytes(old)
      true
    end

    # true se in bytes (righe di cols celle) c'è una cella che ncplane_mergedown non è riuscita a copiare:
    # cell_duplicate_far scrive la larghezza e poi, senza spazio nel pool, lascia gcluster a 0
    # (internal.h:909-922). Salta la cella dopo una metà sinistra: postpaint_cell ne azzera il gcluster e
    # lascia la larghezza (render.c:471-485), anche quando la metà sinistra è orfana e lì c'era un glifo.
    def lost_egc?(bytes, cols)
      cells = bytes.unpack("LxCx#{CELL_BYTES - 6}" * (bytes.bytesize / CELL_BYTES)).each_slice(2).to_a
      cells.each_with_index.any? do |(g, w), i|
        pg, pw = cells[i - 1] unless (i % cols).zero?
        g.zero? && w.positive? && !(pg && pg != 0 && pw >= 2) # != 0: vedi release_unused!
      end
    end

    # true se la cella (y, x) è la metà destra di un glifo largo.
    def wide_right?(ptr, y, x) = half_at(ptr, y, x) == :right

    # Dopo ncplane_mergedown la metà destra di ogni glifo largo di dst ha width
    # 0 (render.c:393-395, 471-485): per notcurses non è più una metà destra, e
    # una scrittura sulla metà sinistra non la cancella; da lì si arriva a una
    # metà destra orfana e a scritture fuori dalla riga (ICH-481). Il wrapper
    # riscrive quei glifi con ncplane_putc_yx, che rimette la metà destra; il
    # cursore di dst torna dov'era. Un glifo che ncplane_at_yx_cell non riesce
    # a leggere (egcpool pieno) lo riscrive rewrite_unreadable! (ICH-485).
    def restore_wide_glyphs!(dst)
      rows = ::FFI::MemoryPointer.new(:uint)
      cols = ::FFI::MemoryPointer.new(:uint)
      FFI.ncplane_dim_yx(dst, rows, cols)
      cy = ::FFI::MemoryPointer.new(:uint)
      cx = ::FFI::MemoryPointer.new(:uint)
      FFI.ncplane_cursor_yx(dst, cy, cx)
      cell = FFI::NcCell.new
      moved = false
      rows.read_uint.times do |y|
        (cols.read_uint - 1).times do |x|
          if FFI.ncplane_at_yx_cell(dst, y, x, cell).negative?
            moved = true if stale_right_half?(dst, y, x + 1) && rewrite_unreadable!(dst, y, x, 2)
            next
          end

          begin
            if FFI.nccell_wide_left_p(cell) && stale_right_half?(dst, y, x + 1)
              Util.check!(FFI.ncplane_putc_yx(dst, y, x, cell), PlaneError, "ncplane_putc_yx")
              moved = true
            end
          ensure
            FFI.nccell_release(dst, cell)
          end
        end
      end
      restore_cursor!(dst, cy.read_uint, cx.read_uint, cols.read_uint) if moved
    end

    # Rimette il cursore di ptr in (y, x). ncplane_cursor_move_yx rifiuta
    # x == colonne (notcurses.c:732-734), dove resta il cursore dopo una
    # scrittura che riempie la riga: lì il wrapper riscrive con il suo stesso
    # contenuto l'ultima cella della riga (la metà sinistra, se è una metà
    # destra), e ncplane_putc_yx lascia il cursore subito dopo. Se notcurses
    # non riesce a leggere quella cella (egcpool pieno) la riscrive
    # rewrite_unreadable!, con lo stesso effetto sul cursore (ICH-485).
    def restore_cursor!(ptr, y, x, cols)
      return Util.check!(FFI.ncplane_cursor_move_yx(ptr, y, x), PlaneError, "ncplane_cursor_move_yx") if x < cols

      last = (cols > 1 && wide_right?(ptr, y, cols - 1)) ? cols - 2 : cols - 1
      cell = FFI::NcCell.new
      return rewrite_unreadable!(ptr, y, last, 0) if FFI.ncplane_at_yx_cell(ptr, y, last, cell).negative?

      begin
        Util.check!(FFI.ncplane_putc_yx(ptr, y, last, cell), PlaneError, "ncplane_putc_yx")
      ensure
        FFI.nccell_release(ptr, cell)
      end
    end

    # Riscrive la cella (y, x) con il suo stesso contenuto quando ncplane_at_yx_cell non la legge (egcpool
    # pieno): ncplane_at_yx copia l'EGC con strdup, senza passare dal pool, e ncplane_putegc_yx lo rimette
    # con gli stili e i canali della cella al posto di quelli del piano, ripristinati subito dopo.
    # ncplane_put rilascia la vecchia copia prima di salvare la nuova, quindi nel pool lo spazio c'è. Un EGC
    # più stretto di min_width resta com'è. Se la scrittura fallisce svuota la cella e quella dopo, cioè le
    # due metà di un glifo largo.
    # @return [Boolean] true se ha scritto (il cursore finisce dopo il glifo) o svuotato la cella
    def rewrite_unreadable!(ptr, y, x, min_width)
      styles = ::FFI::MemoryPointer.new(:uint16)
      channels = ::FFI::MemoryPointer.new(:uint64)
      egc = Util.take_string(FFI.ncplane_at_yx(ptr, y, x, styles, channels))
      return false if egc.nil? || FFI.ncstrwidth(egc, nil, nil) < min_width

      rc = put_egc_colored(ptr, y, x, egc, styles.read_uint16, channels.read_uint64)
      FFI.ncplane_erase_region(ptr, y, x, 1, 2) if rc.negative?
      true
    end

    # Scrive egc in (y, x) con ncplane_putegc_yx, che mette nel pool solo la copia della cella, con gli stili e i
    # canali dati al posto di quelli del piano (notcurses.c:2004-2015), che rimette subito dopo. I canali del piano
    # vengono dai campi privati, se ci sono: ncplane_channels scarta i bit di NC_NOBACKGROUND_MASK,
    # ncplane_set_channels li scrive (notcurses.h:340-362).
    # @return [Integer] il ritorno di ncplane_putegc_yx
    def put_egc_colored(ptr, y, x, egc, styles, channels)
      st = internals(ptr)
      plane_channels = st ? st[:channels] : FFI.ncplane_channels(ptr)
      plane_styles = FFI.ncplane_styles(ptr)
      begin
        FFI.ncplane_set_styles(ptr, styles)
        FFI.ncplane_set_channels(ptr, channels)
        FFI.ncplane_putegc_yx(ptr, y, x, egc, nil)
      ensure
        FFI.ncplane_set_styles(ptr, plane_styles)
        FFI.ncplane_set_channels(ptr, plane_channels)
      end
    end

    # true se (y, x) è vuota e larga meno di 2: la metà destra lasciata da ncplane_mergedown, con larghezza 0
    # (render.c:393-395) o con quella della cella di src sotto una metà sinistra orfana (render.c:471-485,
    # ICH-530). Una metà destra vera ha larghezza 2 e non conta.
    def stale_right_half?(ptr, y, x)
      cell = FFI::NcCell.new
      return false if FFI.ncplane_at_yx_cell(ptr, y, x, cell).negative?

      cell[:gcluster].zero? && cell[:width] < 2
    ensure
      FFI.nccell_release(ptr, cell) if cell
    end

    # :left o :right se (y, x) è una metà di un glifo largo, :none se no, nil se
    # la cella non si può leggere (piano con un bitmap: kept_glyph conta su quel
    # nil, e keep_glyphs_whole lì legge con fb_half). ncplane_at_yx_cell
    # duplica l'EGC nell'egcpool, quindi fallisce anche con il pool pieno, ma
    # solo per gli EGC di più di 4 byte, che stanno nel pool: quelle celle le
    # legge unreadable_half.
    def half_at(ptr, y, x)
      cell = FFI::NcCell.new
      return unreadable_half(ptr, y, x) if FFI.ncplane_at_yx_cell(ptr, y, x, cell).negative?

      if FFI.nccell_wide_left_p(cell) then :left
      elsif FFI.nccell_wide_right_p(cell) then :right
      else :none
      end
    ensure
      FFI.nccell_release(ptr, cell) if cell
    end

    # half_at per una cella che ncplane_at_yx_cell non legge (ICH-487). Con l'egcpool pieno è una cella con
    # un EGC di più di 4 byte, quindi mai una metà destra, che non ha un EGC: ncplane_at_yx copia l'EGC con
    # strdup, senza passare dal pool, e la larghezza dice se è una metà sinistra. Su un piano con un bitmap
    # ncplane_at_yx copierebbe invece la sequenza dello sprixel (notcurses.c:236-243), che con Kitty è già
    # stata liberata dopo il disegno (kitty.c:1186-1188: strdup(NULL)): nil, come senza internals.
    def unreadable_half(ptr, y, x)
      st = internals(ptr)
      return nil if st.nil? || !st[:sprite].null?

      egc = FFI.ncplane_at_yx(ptr, y, x, nil, nil)
      return nil if egc.null?

      (FFI.ncstrwidth(Util.take_string(egc), nil, nil) > 1) ? :left : :none
    end

    # Cancella le metà orfane che un resize lascia sul bordo tagliando un glifo
    # largo: la metà sinistra (larga 2) nell'ultima colonna, la metà destra in
    # colonna 0 o, senza la sua metà sinistra (resize_region con x_off < 0),
    # nell'ultima colonna. Su quelle celle ncplane_put di 3.0.18 scrive fuori
    # dalla riga (notcurses.c:1920-1930, 1959-1965). Senza force legge le righe
    # solo se le colonne sono cambiate dall'ultima volta: così copre anche i
    # resize fatti dal C (stdplane nel render, callback :maximize). Un cambio di
    # sole righe non sposta le celle di bordo (le righe nuove sono vuote), e
    # un piano che scorre con autogrow cresce di una riga a ogni a capo.
    # Le metà orfane che nascono senza resize (erase_region, gradient,
    # gradient2x1 e polyfill su una sola metà) le svuotano quei metodi.
    # Con size ([righe, colonne] già lette) non rilegge le dimensioni.
    def clear_cut_glyphs!(ptr, force: false, size: nil)
      rows, cols = size || dims
      owner = cut_glyphs_owner
      return if !force && owner&.cut_glyphs_cols == cols

      clear_orphan_halves!(ptr, 0...rows, [0, cols - 1], cols)
      owner&.cut_glyphs_cols = cols
    end

    # Prima di un resize fatto da Ruby: svuota le metà orfane che un resize del C ha lasciato sui bordi di adesso,
    # se le colonne sono cambiate dall'ultimo controllo. Dopo il resize quei bordi possono finire dentro il piano,
    # dove clear_cut_glyphs! non guarda più: succede quando il callback di resize di un figlio riallarga il piano
    # che un blit :pixel ha appena ridotto (visual.c:1127; review della PR #56, ICH-561). Durante quel callback lo
    # sprixel è staccato dal piano (visual.c:1123-1124) e le celle si leggono. Con il bitmap attaccato non legge
    # niente: le celle non si leggono, e ogni tentativo scrive un errore nel log del C (notcurses.c:273-276).
    def settle_cut_glyphs!(ptr)
      st = internals(ptr)
      clear_cut_glyphs!(ptr) unless st && !st[:sprite].null?
    end

    # Plane che tiene lo stato di clear_cut_glyphs! per il piano C (ICH-448):
    # quello tracciato, l'unico per piano nel registro del contesto. nil se il
    # piano C non ha un Plane tracciato aperto: allora non c'è una cache.
    def cut_glyphs_owner = @generation.nil? ? self : @context.tracked_plane(address)

    # Svuota le metà orfane dei glifi larghi nelle colonne xs delle righe ys
    # (colonne fuori dal piano ignorate). ncplane_put di 3.0.18 scrive fuori
    # dalla riga partendo da una metà destra orfana (notcurses.c:1959-1965).
    def clear_orphan_halves!(ptr, ys, xs, cols = FFI.ncplane_dim_x(ptr))
      xs = xs.select { |x| x >= 0 && x < cols }.uniq
      ys.each do |y|
        xs.each do |x|
          next unless orphan_half?(ptr, y, x, cols)

          Util.check!(FFI.ncplane_erase_region(ptr, y, x, 1, 1), PlaneError, "ncplane_erase_region")
        end
      end
    end

    # true se (y, x) è una metà di glifo largo senza l'altra metà: una metà
    # sinistra nell'ultima colonna, una metà destra in colonna 0 o senza la
    # metà sinistra prima. Una metà sinistra seguita da una cella vuota non
    # conta: una metà destra con width 0 è uguale a una cella vuota, e
    # notcurses ne lascia (ncplane_mergedown, che restore_wide_glyphs!
    # corregge; la vista del Reader, ICH-484).
    def orphan_half?(ptr, y, x, cols)
      case half_at(ptr, y, x)
      when :left then x == cols - 1
      when :right then x.zero? || !wide_left?(ptr, y, x - 1)
      else false
      end
    end

    # Esegue il blocco (un riempimento C che cambia le celle una per una nel
    # rettangolo dato) e poi svuota l'altra metà dei glifi larghi che ha
    # coperto solo a metà. I glifi da controllare si leggono prima della
    # chiamata: quelli a cavallo dei lati del rettangolo, e con all: true anche
    # quelli dentro. Una metà sinistra che half_at non riesce a leggere
    # (nil: da ICH-487 non più per l'egcpool pieno) conta come glifo se la
    # metà destra c'è. Dopo la chiamata la stessa cella illeggibile è ancora
    # quella di prima, salvo con long_fill (il riempimento scrive un EGC di più
    # di 4 byte): allora nel dubbio si svuotano le due metà. La pulizia gira
    # anche se il blocco solleva: il C può fallire dopo aver già cambiato celle
    # (egcpool pieno), e in quel caso cerca anche le metà destre orfane nel
    # rettangolo. Su un piano con un bitmap le metà si leggono dal framebuffer
    # (fb_half, ICH-669): lì ncplane_at_yx_cell fallisce sempre, ma i blitter
    # di celle, polyfill e gradient scrivono le celle (blit.c:1107-1215,
    # fill.c:36-41). Senza internals (libreria diversa dalla 3.0.18) il
    # controllo non vede i glifi e le metà restano.
    def keep_glyphs_whole(ptr, top, left, height, width, all: false, long_fill: false)
      ys = top...(top + height)
      xs = all ? ((left - 1)...(left + width)) : [left - 1, left + width - 1]
      bitmap = bitmap_internals(ptr)
      wide = wide_cells(ptr, ys, xs) if all
      glyphs = ys.flat_map { |y| (wide ? wide[y] : xs).select { |x| glyph_at?(ptr, y, x, bitmap) }.map { |x| [y, x] } }
      done = false
      rc = yield
      done = true
      rc
    ensure
      # le dimensioni dopo il blocco; ptr_of rilegge il piano senza dims e to_ptr, che su un piano ricevuto da Visual
      # sarebbero metodi dell'utente, e dà ClosedError se il blocco l'ha chiuso (ICH-789)
      rows, cols = WriteState.new(Util.ptr_of(self, Plane, "plane")).dims if glyphs
      glyphs&.each do |y, x|
        next if y >= rows || x + 1 >= cols

        left_half = glyph_half(ptr, y, x, bitmap) || (long_fill ? nil : :left)
        right_half = glyph_half(ptr, y, x + 1, bitmap)
        next if left_half == :left && right_half == :right

        [(x if left_half != :none), (x + 1 if right_half == :right)].compact.each do |cx|
          Util.check!(FFI.ncplane_erase_region(ptr, y, cx, 1, 1), PlaneError, "ncplane_erase_region")
        end
      end
      clear_orphan_halves!(ptr, ys, left..(left + width)) if glyphs && !done
    end

    # Per ogni riga di ys, le colonne x di xs (un intervallo) con la cella
    # x + 1 larga (width >= 2) nel framebuffer, letto dai campi privati con una
    # copia per riga delle sole celle del rettangolo (ICH-556): le sole dove
    # glyph_at? può valere true, perché ncplane_at_yx_cell copia width dalla
    # cella del framebuffer (notcurses.c:296-297, internal.h:913). La riga y sta
    # nella riga fisica (y + logrow) % leny (internal.h:486-495). nil senza
    # internals, su un piano con un bitmap (decisione del piano di ICH-556) o
    # se le dimensioni cambiano fra due righe: glyph_at? legge ogni cella. Un
    # gestore trap che ridimensiona il piano fra due righe farebbe leggere
    # oltre il framebuffer: le dimensioni si rileggono prima di ogni copia, e
    # resta la finestra fra il controllo e la copia della stessa riga.
    # @return [Hash{Integer => Array<Integer>}, nil]
    def wide_cells(ptr, ys, xs)
      st = internals(ptr)
      return if st.nil? || !st[:sprite].null?

      rows = st[:leny]
      cols = st[:lenx]
      first = xs.min + 1 # la cella x + 1 della prima colonna
      count = [xs.max + 1, cols - 1].min - first + 1
      return if count <= 0 # piano rimpicciolito dopo il ritaglio del rettangolo (trap)

      ys.to_h do |y|
        return nil unless st[:leny] == rows && st[:lenx] == cols

        offset = ((((y + st[:logrow]) % rows) * cols) + first) * CELL_BYTES
        widths = st[:fb].get_bytes(offset, count * CELL_BYTES).unpack(CELL_WIDTH * count)
        [y, (widths.max < 2) ? [] : (0...count).select { |i| widths[i] >= 2 }.map { |i| first + i - 1 }]
      end
    end

    # true se (y, x + 1) è una metà destra e (y, x) la sua metà sinistra, o una
    # cella che notcurses non riesce a leggere. bitmap come in glyph_half.
    def glyph_at?(ptr, y, x, bitmap)
      # misura con la FFI e ptr: dim_x del piano sarebbe un metodo ridefinito su un piano ricevuto (ICH-789)
      x >= 0 && x + 1 < FFI.ncplane_dim_x(ptr) && glyph_half(ptr, y, x + 1, bitmap) == :right &&
        glyph_half(ptr, y, x, bitmap) != :none
    end

    # Campi privati di ptr (Internals) se il piano ha un bitmap, nil altrimenti o senza internals: per
    # keep_glyphs_whole, che su un piano con un bitmap legge le metà con fb_half (ICH-669).
    def bitmap_internals(ptr)
      st = internals(ptr)
      st unless st.nil? || st[:sprite].null?
    end

    # half_at, o fb_half se bitmap (bitmap_internals) c'è.
    def glyph_half(ptr, y, x, bitmap) = bitmap ? fb_half(bitmap, y, x) : half_at(ptr, y, x)

    # half_at letto dal framebuffer di st (Internals), senza ncplane_at_yx_cell, che su un piano con un bitmap
    # fallisce e scrive un errore nel log del C (notcurses.c:273-277): width >= 2 e gcluster diverso da 0 è una
    # metà sinistra, uguale a 0 una metà destra, come nccell_wide_left_p e nccell_wide_right_p. La riga y sta nella
    # riga fisica (y + logrow) % leny (internal.h:486-495). Le dimensioni si rileggono prima della copia della
    # cella: un gestore trap che ridimensiona il piano fra il controllo e la copia resta possibile, come in
    # wide_cells. nil fuori dal piano.
    def fb_half(st, y, x)
      rows = st[:leny]
      cols = st[:lenx]
      return nil unless y >= 0 && y < rows && x >= 0 && x < cols

      offset = ((((y + st[:logrow]) % rows) * cols) + x) * CELL_BYTES
      gcluster, width = st[:fb].get_bytes(offset, CELL_BYTES).unpack(CELL_HALF)
      return :none if width < 2

      gcluster.zero? ? :right : :left
    end

    # Su uno stdplane che scorre ogni a capo ("\n" o a capo automatico) fa un
    # render dentro ncplane_put (notcurses.c:1981-1984), che lo restringe se il
    # terminale si è ristretto: il resto della stessa chiamata C scriverebbe su
    # una metà orfana. Se il blocco dà true (la scrittura può andare a capo)
    # ncpile_render porta prima lo stdplane alle dimensioni del terminale
    # (render.c:1579). Il render può cambiare le dimensioni: lo stato si
    # rilegge.
    def sync_scrolling_stdplane!(ptr, state)
      return unless scrolling_stdplane?(state) && yield

      pile_render!(ptr)
      state.forget!
      clear_cut_glyphs!(ptr, size: state.dims)
    end

    # +ncpile_render+ della pila di ptr: prima il controllo dei margini del
    # contesto (ICH-816), poi gli errori dei callback di resize e del C.
    def pile_render!(ptr)
      @context.check_margins!
      rc = FFI.ncpile_render(ptr)
      @context.raise_callback_errors!
      @context.margins_crossed!("ncpile_render") if rc.negative?
      Util.check!(rc, RenderError, "ncpile_render")
    end

    # true su uno stdplane che scorre: ogni a capo, anche automatico e fuori
    # dall'ultima riga, fa notcurses_render dentro ncplane_put
    # (notcurses.c:1981-1984), cioè scrive un frame sul terminale. putegc e
    # putc lo chiedono a ogni chiamata: se il piano è lo stdplane non cambia
    # mai, e si chiede al contesto una volta sola (benchmark/plane_writes.rb).
    def scrolling_stdplane?(state) = on_stdplane? && state.scrolling?

    # true se il piano è lo stdplane, chiesto al contesto una volta sola.
    def on_stdplane?
      @on_stdplane = address == @context.stdplane.address if @on_stdplane.nil?
      @on_stdplane
    end

    # Corpo di {#scrollup}, dentro la Guard.run del chiamante: {#puttext} lo
    # chiama dalla sua, perché uno scrollup annidato conta due operazioni e
    # terrebbe sempre il GVL. Sullo stdplane il C fa anche notcurses_render
    # (notcurses.c:1810-1811): la scrittura del frame, e i callback di resize
    # (veto). release dice se la chiamata può rilasciare il GVL.
    def scroll_lines!(ptr, lines, release)
      rc = Guard.exclusive(release, veto: @context.resize_veto) do |free|
        @context.check_margins! if on_stdplane? # prima del cursore, che senza lo scroll resta dov'era
        FFI.ncplane_cursor_move_yx(ptr, dim_y - 1, 0)
        r = free ? FFI.ncplane_scrollup_nogvl(ptr, lines) : FFI.ncplane_scrollup(ptr, lines)
        @context.raise_callback_errors!
        r
      end
      Util.check!(rc, PlaneError, "ncplane_scrollup")
    end

    # true se +ncplane_scrollup_child+ arriva al render dello stdplane. Il C
    # esce prima con un figlio non discendente o fisso, con un figlio che non
    # supera il bordo e senza lo scrolling (notcurses.c:1798-1837). fixedbound è
    # un campo privato: con un'altra libreria un figlio fisso vale come gli altri.
    def scrollup_child_renders?(ptr, cptr)
      on_stdplane? && FFI.ncplane_scrolling_p(ptr) && FFI.ncplane_descendant_p(cptr, ptr) != 0 &&
        !internals(cptr)&.[](:fixedbound) && FFI.ncplane_abs_y(cptr) + FFI.ncplane_dim_y(cptr) > dim_y
    end

    # true se l'a capo di una scrittura sullo stdplane che scorre può
    # rilasciare il GVL: release_gvl: true e nessun altro thread Ruby che
    # calcola ({Plane.computing_elsewhere?}, ICH-611). Guard.exclusive
    # aggiunge le sue condizioni (nessun altro thread nel wrapper, veto).
    def line_release? = @context.release_gvl? && !Plane.computing_elsewhere?

    # true se text, scritto dalla colonna col di un piano largo cols, va a
    # capo prima del suo primo EGC: "\n", oppure l'EGC non entra nella riga
    # (ncplane_put, notcurses.c:1876-1908). width è la larghezza dell'EGC;
    # senza, serve solo nell'ultima colonna, e come il C la prende dal primo
    # codepoint (utf8_egc_len, egcpool.h:148-150). Una previsione sbagliata
    # costa solo tempo: la gemella è la stessa funzione C.
    def line_break?(text, col, cols, width: nil)
      return true if text.start_with?("\n") || col >= cols
      return false if col < cols - 1

      (width || FFI.ncstrwidth(text.byteslice(0, 4).force_encoding(Encoding::UTF_8)[0], nil, nil)) > 1
    end

    # true se un solo EGC largo width, scritto nella colonna tx (-1 =
    # cursore), va a capo sullo stdplane che scorre ({#putegc}, {#putc}).
    # Lo scrolling, una lettura dal C, per ultimo: quasi sempre l'EGC non va
    # a capo (review della PR #51).
    def egc_line_break?(egc, tx, state, width)
      on_stdplane? && line_break?(egc, tx.negative? ? state.cursor[1] : tx, state.cols, width: width) && state.scrolling?
    end

    # Esegue la chiamata C di una scrittura che va a capo sullo stdplane che
    # scorre, cioè che scrive un frame (ICH-611). Il blocco riceve free da
    # Guard.exclusive: true = chiama la gemella _nogvl. Il veto dei callback
    # di resize dell'utente vale come per {#scrollup}: il render del C li
    # chiama. Gli errori dei callback escono dentro la porta, come lì.
    def line_break_call
      Guard.exclusive(line_release?, veto: @context.resize_veto) do |free|
        @context.check_margins!
        rc = yield free
        @context.raise_callback_errors!
        rc
      end
    end

    # Scrive str dal punto (y, x) (-1 = cursore) sullo stdplane che scorre,
    # come FFI.ncplane_putstr_yx (inline_reimpl.rb): una ncplane_putegc_yx
    # per EGC, con il resto della stringa, avanzando dei byte che il C ha
    # consumato, così la stringa non si spezza mai (le segmentazioni di Ruby
    # e del C differiscono). La colonna la segue il wrapper: l'EGC che va a
    # capo ({#line_break?}) passa da {#line_break_call}, gli altri tengono il
    # GVL. Dopo un a capo rilegge cursore e dimensioni: il render può
    # restringere lo stdplane. width sono le colonne di str, misurate dal
    # chiamante: quando il resto entra nella riga lo scrive tutto insieme.
    # @return [Integer] colonne scritte; come ncplane_putstr_yx, negative se
    #   il C fallisce
    def put_breaking_lines(ptr, y, x, str, state, width)
      col = x.negative? ? state.cursor[1] : x
      cols = state.cols
      used = ::FFI::MemoryPointer.new(:size_t)
      bytes = str.b
      off = 0
      ret = 0
      while off < bytes.bytesize
        rest = bytes.byteslice(off..)
        breaks = line_break?(rest, col, cols)
        # "\n" sta solo all'inizio di un segmento (text_segments): se il resto entra nella riga nessun EGC va
        # più a capo, e basta il ciclo di ncplane_putstr_yx, senza una previsione per EGC (review della PR #51)
        if !breaks && col + width - ret <= cols
          rc = FFI.ncplane_putstr_yx(ptr, y, x, rest)
          return rc.negative? ? rc - ret : ret + rc
        end
        rc = if breaks
          line_break_call do |free|
            free ? FFI.ncplane_putegc_yx_nogvl(ptr, y, x, rest, used) : FFI.ncplane_putegc_yx(ptr, y, x, rest, used)
          end
        else
          FFI.ncplane_putegc_yx(ptr, y, x, rest, used)
        end
        return -ret if rc.negative?

        bytes_used = used.read(:size_t)
        break if bytes_used.zero?

        y = x = -1
        off += bytes_used
        ret += rc
        if breaks
          state.forget!
          col = state.cursor[1]
          cols = state.cols
        else
          col += rc
        end
      end
      ret
    end

    # true se la cella (y, x) è la metà sinistra di un glifo largo.
    def wide_left?(ptr, y, x) = half_at(ptr, y, x) == :left

    # Cell con il contenuto di una nccell legata all'egcpool del piano ptr.
    def cell_content(ptr, cell)
      Cell.from_c(FFI.nccell_extended_gcluster(ptr, cell) || +"", cell[:stylemask], cell[:channels], cell[:width])
    end

    # --- helper dell'output ---

    # Testo da scrivere: String UTF-8 senza i caratteri che notcurses 3.0.18
    # scrive male (vedi {#putstr}). Il testo si segmenta in grapheme al massimo
    # una volta, solo se serve (indicatori regionali, caratteri di larghezza
    # zero): chi scrive riusa i grapheme (ICH-594). Una sola scansione cerca i
    # caratteri rifiutati; se ne trova uno sospetto, i controlli in ordine
    # dicono quale.
    # Con measure: false salta la ricerca dei pezzi larghi 0 e di quelli
    # troppo lunghi: la fa chi passa al C pezzi diversi da quelli di {#putstr}
    # ({#puttext} per riga, Menu sul nome intero).
    # @return [Array(String, Array<String>, Hash)] il testo, i suoi grapheme
    #   cluster e le colonne dei grapheme che ha misurato (vedi
    #   {#zero_width_segments!}); nil al posto degli ultimi due se il testo
    #   non li ha richiesti
    def output_text!(ptr, text, name, graphemes = nil, measure: true)
      str = Util.string!(text, name)
      ascii = str.ascii_only?
      if (ascii ? str : str.b).match?(TEXT_SUSPECTS)
        raise ArgumentError, "#{name} contiene un TAB: espandilo prima (per esempio con String#gsub)" if str.include?("\t")
        raise ArgumentError, "#{name} contiene un carattere di controllo" if str.match?(/(?!\n)\p{Cc}/)
        raise ArgumentError, "#{name} contiene U+2028 o U+2029, che notcurses tronca a un byte" if str.match?(/[\u2028\u2029]/)

        graphemes ||= str.grapheme_clusters if str.match?(Util::REGIONAL_INDICATOR)
        Util.lone_regional_indicator!(str, name, graphemes)
      end
      return [str, graphemes, nil] if ascii || !measure

      if str.bytesize > Util::MAX_EGC_BYTES
        graphemes = write_graphemes(str, graphemes)
        text_segments(str, graphemes).each { |seg, _| long_pieces!(ptr, seg) }
      end
      return [str, graphemes, nil] unless zero_width_candidate?(str)

      graphemes ||= str.grapheme_clusters
      [str, graphemes, zero_width_segments!(ptr, text_segments(str, graphemes), name)]
    end

    # Rifiuta seg, una String che la scrittura passa al C ({#text_segments}),
    # se un suo pezzo non entra nell'egcpool (ICH-794). Il pezzo del C può
    # essere molto più lungo di un grapheme di Ruby, perché dopo un carattere
    # Prepend (U+0600) il C unisce tutto il resto (egcpool.h:123). Un segmento
    # ASCII ha solo pezzi da 1 byte. Quando il resto del segmento sta nel
    # limite, nessun pezzo può più superarlo.
    # @raise [ArgumentError] se un pezzo supera il limite (da {#nc_pieces})
    def long_pieces!(ptr, seg)
      rest = seg.bytesize
      return if rest <= Util::MAX_EGC_BYTES || seg.ascii_only?

      nc_pieces(ptr, seg) do |piece, _width|
        rest -= piece.bytesize
        break if rest <= Util::MAX_EGC_BYTES
      end
    end

    # true se str ha un codepoint da cui notcurses può ricavare un pezzo largo
    # 0: un pezzo ha le colonne del suo primo carattere con wcwidth diverso da
    # 0, e un wcwidth negativo vale 1 (egcpool.h:134-150), quindi un pezzo
    # largo 0 ha solo caratteri con wcwidth 0. Con wcwidth, come il C, e non
    # con le categorie Unicode di Ruby, che non contengono U+3164 e U+FFA0
    # (lettere con wcwidth 0) e cambiano con la versione di Ruby (ICH-683).
    # Anche wcwidth negativo, per il locale ASCII: lì ogni carattere non ASCII
    # vale -1, e nccell_load lo rifiuta. I caratteri ASCII si saltano: un
    # controllo ha wcwidth -1, ma il testo arriva senza controlli tranne "\n".
    def zero_width_candidate?(str)
      str.each_codepoint.any? { |cp| cp >= 0x80 && !FFI.wcwidth(cp).positive? }
    end

    # Byte di str dopo l'ultimo codepoint candidato (vedi
    # {#zero_width_candidate?}), nil se non ce n'è. Cerca dalla fine: di
    # solito l'ultimo candidato è vicino alla fine del segmento.
    def zero_width_end(str)
      tail = 0
      str.reverse.each_codepoint do |cp|
        size = case cp
        when 0...0x80 then 1
        when 0x80...0x800 then 2
        when 0x800...0x10000 then 3
        else 4
        end
        return str.bytesize - tail if cp >= 0x80 && !FFI.wcwidth(cp).positive?

        tail += size
      end
      nil
    end

    # Rifiuta un testo che notcurses scrive con un pezzo largo 0: quando lo
    # scrive nella riga, il C lo mette in una cella propria e sposta il
    # cursore di una colonna (notcurses.c:1957), che ncstrwidth non conta; con
    # il cursore a fine riga
    # (x == colonne) un pezzo largo 0 non va a capo (notcurses.c:1876-1890) e
    # ncplane_cursor_move_yx lo rifiuta (notcurses.c:1903 e 749), dopo che il
    # testo prima è già scritto. segments sono i pezzi di
    # {#text_segments} che la scrittura passa al C: il C li divide uno per uno
    # dal primo byte (notcurses.h:2277-2296), e un pezzo finisce quando un
    # carattere si stacca dal primo carattere del pezzo, non dal precedente
    # (egcpool.h:123): un grapheme di Ruby misurato da solo può dare pezzi
    # diversi. Un segmento senza candidati non si carica; in un segmento di
    # più grapheme la misura si ferma dopo il pezzo dell'ultimo candidato,
    # perché un pezzo largo 0 comincia con un candidato. Un segmento di un
    # solo grapheme corto già misurato nella chiamata non si ricarica
    # (ICH-594).
    # @return [Hash{String => Integer}] le colonne di ogni segmento di un solo
    #   grapheme misurato, cioè la somma dei suoi pezzi: ncstrwidth le somma
    #   allo stesso modo (notcurses.c:3304-3326), e chi scrive non rimisura il
    #   grapheme
    def zero_width_segments!(ptr, segments, name)
      columns = {}
      segments.each do |seg, single|
        next if seg.ascii_only?

        if single
          next if seg.bytesize <= 32 && columns.key?(seg)
          next unless zero_width_candidate?(seg)
        else
          last = zero_width_end(seg)
          next unless last
        end

        cols = 0
        off = 0
        read = nc_pieces(ptr, seg) do |piece, width|
          if width.zero?
            raise ArgumentError, "#{name}: notcurses 3.0.18 scrive #{Util.egc_label(piece)} (in #{Util.egc_label(seg)}) " \
                                 "come un carattere di larghezza zero, in una cella propria"
          end

          cols += width
          off += piece.bytesize
          break off if !single && off >= last
        end
        raise ArgumentError, "#{name}: notcurses non accetta #{Util.egc_label(seg)}" if read < (single ? seg.bytesize : last)

        columns[seg] = cols if single
      end
      columns
    end

    # Passa al blocco i pezzi in cui notcurses divide str (+nccell_load+), con
    # le loro colonne. Un pezzo di più di 4 byte che l'egcpool del piano non ha
    # spazio per caricare si carica su un piano temporaneo con il pool vuoto:
    # la segmentazione non dipende dal pool, e lo spazio per la scrittura lo
    # controlla il C, che prima rilascia gli EGC delle celle che sovrascrive
    # (ICH-533). Il testo arriva UTF-8 valido e senza caratteri di controllo:
    # allora +nccell_load+ fallisce solo in +egcpool_stash+, per un pezzo di
    # più di 4 byte (+pool_blit_direct+, internal.h:1447-1468). Il testo si
    # copia una volta in un buffer con il NUL finale, e ogni +nccell_load+
    # riceve il puntatore al pezzo successivo: passare il resto del testo
    # come String lo copierebbe a ogni pezzo, con un tempo che cresce con il
    # quadrato dei pezzi (ICH-683). Il C vede al più {Util::MAX_EGC_BYTES} byte
    # per volta: un pezzo più lungo non entra mai nell'egcpool, e con il pool
    # vuoto il processo terminerebbe con SIGSEGV. Uno str di SPARE_BYTES byte
    # o più si carica subito sul piano temporaneo: la misura di un testo che
    # poi è rifiutato farebbe crescere l'egcpool di ptr, fino a 16 MiB, e
    # resterebbe così fino a un erase (ICH-794). Uno str più corto (anche un
    # segmento di un testo lungo) entra nei primi SPARE_BYTES byte del pool,
    # quelli che alloca ogni EGC di più di 4 byte, e non vale il costo di un
    # piano.
    # @return [Integer] byte letti: meno di str.bytesize se notcurses rifiuta
    #   un pezzo; il valore del break, se il blocco esce con break
    # @raise [ArgumentError] se un pezzo non entra in nessun egcpool (più di
    #   Util::MAX_EGC_BYTES byte)
    def nc_pieces(ptr, str)
      cell = FFI::NcCell.new
      target = (str.bytesize < SPARE_BYTES) ? ptr : spare_plane(ptr) # la cella si rilascia sul suo piano
      buf = ::FFI::MemoryPointer.from_string(str)
      off = 0
      while off < str.bytesize
        cut = egc_window_end(str, off)
        len = load_piece(target, cell, buf, off, cut)
        if cut && len == cut - off && !piece_ends_at?(target, str, off, cut)
          raise ArgumentError, "un carattere di #{Util::MAX_EGC_BYTES + 1} byte o più, che comincia con " \
                               "#{str.byteslice(off, 16).scrub("").inspect}, non entra nell'egcpool di notcurses (16 MiB)"
        end
        unless len.positive?
          break unless target.equal?(ptr) && str.bytesize - off > 4

          target = spare_plane(ptr) # il caricamento fallito ha già rilasciato la cella
          next
        end
        yield str.byteslice(off, len), cell[:width]
        off += len
      end
      off
    ensure
      FFI.nccell_release(target, cell) if cell
      FFI.ncplane_destroy(target) unless target.nil? || target.equal?(ptr)
    end

    # Byte di str dove {#nc_pieces} mette un NUL temporaneo, perché il C veda
    # al più Util::MAX_EGC_BYTES byte da off: il primo byte di un carattere,
    # così il C non legge un carattere tagliato. nil se il resto del testo è
    # più corto.
    def egc_window_end(str, off)
      return if str.bytesize - off <= Util::MAX_EGC_BYTES

      cut = off + Util::MAX_EGC_BYTES
      cut -= 1 while (str.getbyte(cut) & 0xC0) == 0x80
      cut
    end

    # true se il pezzo che comincia al byte off finisce al byte cut anche senza
    # il NUL temporaneo. utf8_egc_len (egcpool.h:104-154) decide la fine con
    # tre dati: il primo carattere del pezzo (prevw), uno ZWJ già visto
    # (injoin: dopo, ogni carattere si unisce) e un variation selector, che
    # chiude il pezzo e ne fa parte. La sonda ha il primo carattere, uno ZWJ
    # se il pezzo ne ha uno nel mezzo, l'ultimo carattere prima di cut e
    # quello a cut: il C la divide prima dell'ultimo carattere se e solo se
    # divide lì il pezzo intero. La sonda ha al più 15 byte.
    def piece_ends_at?(ptr, str, off, cut)
      first = str.byteslice(off, 4).scrub("")[0]
      last = str.byteslice(cut - 4, 4).scrub("")[-1]
      after = str.byteslice(cut, 4).scrub("")[0]
      middle = str.byteslice(off + first.bytesize, cut - off - first.bytesize - last.bytesize)
      probe = "#{first}#{"\u200D" if middle.include?("\u200D")}#{last}#{after}"
      nc_pieces(ptr, probe) { |piece, _| break piece.bytesize == probe.bytesize - after.bytesize } == true
    end

    # nccell_load del pezzo che comincia al byte off di buf; con cut, il NUL
    # temporaneo al byte cut ferma il C lì, e il byte torna com'era anche se
    # la chiamata è interrotta.
    def load_piece(target, cell, buf, off, cut)
      return FFI.nccell_load_ptr(target, cell, buf + off) unless cut

      saved = buf.get_uint8(cut)
      begin
        buf.put_uint8(cut, 0)
        FFI.nccell_load_ptr(target, cell, buf + off)
      ensure
        buf.put_uint8(cut, saved)
      end
    end

    # Piano 1x1 figlio di ptr, con l'egcpool vuoto, per {#nc_pieces} e
    # {#single_egc!}: il chiamante lo distrugge prima che arrivi un render.
    def spare_plane(ptr)
      opts = FFI::NcPlaneOptions.new
      opts[:rows] = 1
      opts[:cols] = 1
      Util.check_ptr!(FFI.ncplane_create(ptr, opts), PlaneError, "ncplane_create")
    end

    # Quello che {#write_text!} ricava dal testo str, già controllato da
    # output_text!, prima di scriverlo su un piano largo cols colonne: i
    # grapheme cluster, se il testo ha caratteri che si legano, i pezzi per il
    # C e le loro colonne. graphemes sono i grapheme cluster di str e columns
    # le colonne dei grapheme misurati, se output_text! li ha già (nil = non
    # segmentato).
    #
    # Sta fuori da write_text! perché per Ruby la ricerca con una regex su un
    # testo lungo (da Ruby 3.2) e la divisione in grapheme cluster (su Ruby
    # 3.1) sono attese: lì arriva un'interruzione rimandata con
    # Thread.handle_interrupt(Object => :on_blocking), come il kill di
    # {FdPlane#close}. Chi scrive più volte ({#puttext}) calcola il piano di
    # ogni scrittura prima della prima: dopo non restano attese, e il testo
    # non resta a metà (ICH-227).
    # @return [Array] [grapheme cluster o nil, pezzi, colonne dei pezzi, cols]
    # @raise [PlaneError] se cols è 1 e str ha un carattere largo 2
    def text_plan(str, graphemes, columns, cols)
      graphemes = write_graphemes(str, graphemes)
      narrow_plane_text!(str, graphemes) if cols == 1
      segments = text_segments(str, graphemes)
      # le colonne di un grapheme già misurato da output_text! non si misurano di nuovo
      widths = segments.map { |seg, single| (single && columns&.[](seg)) || Util.segments_width(seg, [seg]) }
      [graphemes, segments, widths, cols]
    end

    # I grapheme cluster con cui {#text_segments} divide str per la
    # scrittura: graphemes, se il chiamante li ha già, oppure quelli di str se
    # ha caratteri che si legano; nil se ogni codepoint è un grapheme cluster.
    # Una regola sola per {#text_plan} e per la misura delle righe di
    # {#puttext}, che deve vedere gli stessi segmenti della scrittura
    # (ICH-683).
    def write_graphemes(str, graphemes)
      graphemes || (str.grapheme_clusters if !str.ascii_only? && str.match?(GRAPHEME_JOINERS))
    end

    # Rifiuta str su un piano largo 1 colonna, se ha un carattere largo 2.
    # graphemes sono i grapheme cluster del {#text_plan} di str: nil per un
    # testo senza caratteri che si legano, dove ogni codepoint è un grapheme
    # cluster. Non divide il testo e non lo cerca con una regex, che per Ruby
    # sono attese: {#write_text!} lo chiama anche a metà testo, dopo un
    # resize, e lì un'interruzione rimandata lascerebbe il testo a metà
    # (ICH-227).
    def narrow_plane_text!(str, graphemes)
      return unless (graphemes || str.each_char).any? { |g| Util.segments_width(g, [g]) > 1 }

      raise PlaneError, "un carattere largo 2 colonne non entra in un piano largo 1"
    end

    # Scrive str, già controllato da output_text!, come {#putstr}. plan è il
    # {#text_plan} di str. state è lo stato letto del piano: {#puttext} lo
    # passa a ogni riga, e il piano si legge una volta sola (ICH-594). Sui
    # piani che non scorrono e non crescono i segmenti non rileggono niente:
    # il C sposta il cursore della larghezza scritta (notcurses.c:1956-1978) e
    # non cambia le dimensioni. Sugli altri, dopo ogni segmento si rilegge.
    def write_text!(ptr, str, plan, state, y:, x:, align:, stained:)
      graphemes, segments, widths, planned_cols = plan
      # il piano è sceso a 1 colonna dopo text_plan: lo stdplane che scorre, nel render di un a capo, o un piano
      # con l'autogrow ristretto da un callback di resize
      narrow_plane_text!(str, graphemes) if state.cols == 1 && planned_cols != 1
      total = widths.sum
      # uno x: che non è Integer si rifiuta qui, con l'errore di coord!: la previsione dell'a capo lo prenderebbe per
      # il cursore, e lo stdplane farebbe il render prima del rifiuto. Integer === e NilClass ===: dopo la lettura del
      # puntatore non gira codice di x (ICH-773)
      raise TypeError, "x deve essere Integer, non #{Util.class_name(x)}" unless NilClass === x || Integer === x

      # con align: il testo parte da una colonna che lo contiene, non dal cursore: se non è più largo del piano non va a
      # capo e il render non serve (ICH-622). Se è più largo text_target! lo rifiuta, ma dopo il render: il terminale può
      # essersi allargato
      sync_scrolling_stdplane!(ptr, state) do
        str.include?("\n") || total > state.cols - (align ? 0 : x || state.cursor[1])
      end
      ty, tx = text_target!(str, total, state, y: y, x: x, align: align, stained: stained) do
        Notcurses.strwidth(graphemes ? graphemes.first : str[0])
      end
      written = 0
      last = segments.size - 1
      # ogni a capo dello stdplane che scorre scrive un frame: l'EGC che va a capo può rilasciare il GVL (ICH-611)
      breaking = !stained && scrolling_stdplane?(state)
      segments.each_with_index do |(seg, single), i|
        # un piano che scorre o cresce cambia dimensioni e cursore a ogni scrittura, e lo scroll
        # dello stdplane fa un render, che può restringerlo a metà testo
        clear_cut_glyphs!(ptr, size: state.dims) if i.positive? && !state.fixed?
        sy = i.zero? ? ty : -1
        sx = i.zero? ? tx : -1
        # "\n" con il cursore oltre l'ultima colonna: due a capo nel C (vedi il YARD)
        if seg.start_with?("\n") && (i.positive? || tx == -1) && state.cursor[1] == state.cols
          Util.check!(FFI.ncplane_cursor_move_yx(ptr, sy, state.cols - 1), PlaneError, "ncplane_cursor_move_yx")
          state.forget_cursor!
        end
        rc = with_glyph_kept(ptr, seg, sy, sx, state, width: widths[i], single: single) do
          if stained then FFI.ncplane_putstr_stained(ptr, seg)
          elsif breaking then put_breaking_lines(ptr, sy, sx, seg, state, widths[i])
          elsif i.zero? then FFI.ncplane_putstr_yx(ptr, ty, tx, seg)
          else FFI.ncplane_putstr(ptr, seg)
          end
        end
        @context.raise_callback_errors!
        written += rc.abs
        if rc != widths[i]
          raise PlaneError, "putstr: notcurses ha scritto #{written} colonne su #{total}#{egcpool_hint(ptr, seg, rc.abs)}"
        end

        state.advance!(sy, sx, widths[i]) if i < last
      end
      written
    end

    # Pezzi in cui putstr divide str per il C: dopo ogni grapheme con uno ZWJ
    # (notcurses 3.0.18 unisce a quel carattere tutto il resto), prima di ogni
    # "\n" e intorno a ogni EGC di più di 4 byte, che passa dal pool e si
    # scrive a parte (vedi {#with_glyph_kept}). Senza grapheme (un testo senza
    # caratteri che si legano) ogni codepoint è un grapheme cluster: si
    # divide solo prima di "\n".
    # @return [Array<Array(String, Boolean)>] [pezzo, true se è un solo grapheme cluster]
    def text_segments(str, graphemes)
      return str.split(/(?=\n)/).map { |seg| [seg, false] } unless graphemes
      # un grapheme solo, per esempio un EGC da 6 MB: senza copiarlo e senza cercarvi lo ZWJ (ICH-683)
      return [[graphemes.first, true]] if graphemes.size == 1

      segments = []
      seg = +""
      count = 0
      prev_long = false
      graphemes.each do |g|
        long = g.bytesize > 4
        if count.positive? && (g == "\n" || long || prev_long)
          segments << [seg, count == 1]
          seg = +""
          count = 0
        end
        seg << g
        count += 1
        prev_long = long
        next unless g.include?("\u200D")

        segments << [seg, count == 1]
        seg = +""
        count = 0
      end
      segments << [seg, count == 1] if count.positive?
      segments
    end

    # Esegue il blocco, la scrittura C di text in (y, x) (-1 = cursore), e ne
    # restituisce il valore. Con l'egcpool pieno ncplane_put svuota il glifo di
    # arrivo e gli dà gli stili e i colori del piano prima di fallire
    # (notcurses.c:1914-1953): per un solo EGC di più di 4 byte, l'unico che
    # passa dal pool, il wrapper legge prima quel glifo e, se la scrittura
    # fallisce, lo riscrive e rimette il cursore (review di ICH-533). Una
    # scrittura che andrà a capo non tocca la riga di arrivo. single dice se
    # text è un solo grapheme cluster, e width quante colonne occupa: il
    # chiamante li sa già, e il testo non si segmenta né si misura di nuovo
    # (ICH-594). Cursore e colonne vengono dallo stato letto.
    def with_glyph_kept(ptr, text, y, x, state, width:, single:)
      return yield unless single && text.bytesize > 4

      cy, cx = state.cursor
      ty = y.negative? ? cy : y
      tx = x.negative? ? cx : x
      kept = kept_glyph(ptr, ty, tx) if tx + width <= state.cols
      rc = yield
      if kept && rc != width
        # pool_blit_direct scrive la larghezza prima di egcpool_stash (internal.h:1446-1466): dopo un EGC largo la
        # cella di arrivo resta con gcluster 0 e larghezza 2, una metà destra, e ncplane_put del ripristino andrebbe a
        # svuotare la cella a sinistra, in (0, 0) fuori dal framebuffer (notcurses.c:1920-1926). Con width > 1 il
        # piano ha almeno due colonne: la regione 1x1 non è mai il piano intero (notcurses.c:2529-2537).
        FFI.ncplane_erase_region(ptr, ty, tx, 1, 1) if width > 1
        restore_glyph!(ptr, kept, cy, cx, state.cols)
      end
      rc
    end

    # [y, colonna, EGC, stili, canali] del glifo che copre (y, x); nil su un
    # piano con un bitmap, dove il C rifiuta la scrittura prima di toccare le
    # celle. ncplane_at_yx_cell dà "" per una cella vuota, dove ncplane_at_yx
    # darebbe l'EGC e gli stili della base (notcurses.c:255-264). Se non
    # riesce a copiare l'EGC nel pool pieno, la cella ha un EGC di più di 4
    # byte: lo copia ncplane_at_yx, con strdup, senza passare dal pool.
    def kept_glyph(ptr, y, x)
      half = half_at(ptr, y, x)
      return nil if half.nil?

      left = (half == :right) ? x - 1 : x
      cell = FFI::NcCell.new
      unless FFI.ncplane_at_yx_cell(ptr, y, left, cell).negative?
        return [y, left, FFI.nccell_extended_gcluster(ptr, cell) || +"", cell[:stylemask], cell[:channels]]
      end

      styles = ::FFI::MemoryPointer.new(:uint16)
      channels = ::FFI::MemoryPointer.new(:uint64)
      egc = Util.take_string(FFI.ncplane_at_yx(ptr, y, left, styles, channels))
      egc && [y, left, egc, styles.read_uint16, channels.read_uint64]
    ensure
      FFI.nccell_release(ptr, cell) if cell
    end

    # Riscrive il glifo di kept_glyph e porta il cursore in (cy, cx), su un
    # piano di cols colonne. Il C ha già rilasciato la copia vecchia
    # (notcurses.c:1925-1929, egcpool.h:172-182): nel pool entra una copia del
    # glifo, non due. Un EGC di più di 4 byte passa da put_egc_colored, con
    # una copia sola; nccell_prime e ncplane_putc_yx ne terrebbero due, la
    # nccell e la cella (ICH-591). Un EGC più corto, fuori dal pool, resta su
    # quella strada.
    def restore_glyph!(ptr, kept, cy, cx, cols)
      y, x, egc, styles, channels = kept
      if egc.bytesize > 4
        put_egc_colored(ptr, y, x, egc, styles, channels)
      else
        cell = FFI::NcCell.new
        FFI.ncplane_putc_yx(ptr, y, x, cell) if FFI.nccell_prime(ptr, cell, egc, styles, channels) == egc.bytesize
      end
      restore_cursor!(ptr, cy, cx, cols)
    ensure
      FFI.nccell_release(ptr, cell) if cell
    end

    # Motivo da aggiungere al messaggio di una scrittura di text fallita dopo
    # cols colonne: l'EGC dove il C si è fermato, se è di più di 4 byte e
    # l'egcpool del piano non ha spazio per caricarlo (ICH-533). Gli EGC prima
    # restano scritti.
    def egcpool_hint(ptr, text, cols = 0)
      stop = text.each_grapheme_cluster.find { |g| (cols -= Notcurses.strwidth(g)).negative? }
      return "" unless stop && stop.bytesize > 4

      cell = FFI::NcCell.new
      FFI.nccell_load(ptr, cell, stop).positive? ? "" : ": l'egcpool del piano (16 MiB) non ha spazio per #{Util.egc_label(stop)}"
    ensure
      FFI.nccell_release(ptr, cell) if cell
    end

    # Controlla dove scrivere un testo di total colonne e restituisce [y, x]
    # per il C (-1 = cursore). Il blocco dà la larghezza del primo carattere:
    # serve solo se il testo non entra, e un carattere non è mai più largo del
    # testo che lo contiene. Con stained porta il cursore nella posizione di
    # partenza. Legge lo stato dal state, solo ciò che serve. Lo chiamano
    # metodi che sono già dentro Guard.run.
    def text_target!(str, total, state, y:, x:, align:, stained:)
      ptr = state.ptr
      clear_cut_glyphs!(ptr, size: state.dims)
      rows, cols = state.dims
      newline = str.include?("\n")
      # NilClass === e non nil?: il puntatore è già letto, e nil? sarebbe codice dell'utente (ICH-780)
      row = (NilClass === y) ? state.cursor[0] : coord!(y, "y", rows)
      col = if align
        raise ArgumentError, "align = #{Util.shown(align)} non valido: usa :left, :center o :right" unless TEXT_ALIGNS.include?(align)
        raise ArgumentError, 'align: non ammette "\n"' if newline
        raise PlaneError, "il testo (#{total} colonne) è più largo del piano (#{cols})" if total > cols

        FFI.notcurses_align(cols, Util.placement_align_value(align), total) # come halign, senza rileggere le colonne
      else
        (NilClass === x) ? state.cursor[1] : coord!(x, "x", cols)
      end
      raise PlaneError, '"\n" richiede un piano che scorre (scrolling = true)' if newline && !state.scrolling?

      if total > cols && (width = yield) > cols
        raise PlaneError, "un carattere largo #{width} non entra nel piano largo #{cols}"
      end

      explicit_x = !(NilClass === x && NilClass === align)
      if explicit_x && col + total > cols && (width = yield) + col > cols
        raise PlaneError, "il carattere largo #{width} non entra nella riga dalla colonna #{col}"
      end
      if (col >= cols || col + total > cols) && (stained || state.fixed?)
        raise PlaneError, "il testo (#{total} colonne) non entra nella riga dalla colonna #{col} (piano largo #{cols})"
      end
      return [(NilClass === y) ? -1 : row, explicit_x ? col : -1] unless stained

      raise ArgumentError, 'stained: non ammette "\n"' if newline

      cy, cx = state.cursor
      unless row == cy && col == cx
        Util.check!(FFI.ncplane_cursor_move_yx(ptr, row, col), PlaneError, "ncplane_cursor_move_yx(#{row}, #{col})")
        state.move_to(row, col)
      end
      [-1, -1]
    end

    # Come Util.integer!(value, name, 0...limit), senza creare l'intervallo
    # quando il valore è valido. Integer ===, come in Util.integer! (ICH-773).
    def coord!(value, name, limit)
      (Integer === value && value >= 0 && value < limit) ? value : Util.integer!(value, name, 0...limit)
    end

    # Controlla l'EGC di {#putegc} e restituisce il testo UTF-8 e le sue colonne.
    # Un EGC di al massimo 4 byte che ha già passato tutti i controlli si ricorda
    # nel contesto (vedi {Context#checked_egcs}): la volta dopo non si controlla
    # di nuovo. Un EGC che solleva un errore non si ricorda mai.
    # @return [Array(String, Integer)]
    def egc_to_write!(ptr, egc, stained)
      checked = @context.checked_egcs
      # String === e una copia del core, anche come risultato: con una sottoclasse o un metodo singleton la ricerca
      # chiamerebbe eql? dell'utente, e la String dell'utente arriverebbe al C (ICH-780)
      if String === egc
        key = String.new(egc)
        # un carattere ASCII stampabile, come in line_cell!: niente da controllare, largo 1 colonna, e mai nella cache
        printable = key.bytesize == 1 && key.ascii_only? && key.match?(PRINTABLE_ASCII_CHAR)
        cols = printable ? 1 : checked[key]
        if cols
          Util.bool!(stained, "stained")
          return [key, cols]
        end
      end

      text, graphemes = Cell.egc_with_graphemes!(egc, "egc")
      raise ArgumentError, "egc vuoto: serve un carattere" if text.empty?

      # un carattere ASCII stampabile: niente da controllare, largo 1 colonna
      ascii = text.match?(PRINTABLE_ASCII_CHAR)
      output_text!(ptr, text, "egc", graphemes) unless ascii
      Util.bool!(stained, "stained")
      return [text, 1] if ascii

      cols = single_egc!(ptr, text)
      if text.bytesize <= 4
        checked.clear if checked.size >= 4096
        checked[text] = cols
      end
      [text, cols]
    end

    # Controlla che notcurses legga text come un solo EGC (+nccell_load+), e ne
    # restituisce le colonne: sono quelle che +ncstrwidth+ somma sui pezzi
    # (notcurses.c:3304-3326), senza una seconda chiamata (ICH-594).
    def single_egc!(ptr, text)
      pieces = 0
      cols = 0
      read = nc_pieces(ptr, text) do |_piece, width|
        pieces += 1
        cols += width
      end
      return cols if read == text.bytesize && pieces == 1

      spare = spare_plane(ptr) # i pezzi del messaggio non fanno crescere l'egcpool di ptr
      raise Cell.split_error(spare, text) || CellError.new("notcurses non legge #{Util.egc_label(text)} come un solo carattere")
    ensure
      FFI.ncplane_destroy(spare) if spare
    end

    # Copia le Cell in nccell temporanee del piano, esegue il blocco e le
    # rilascia: una nccell non deve sopravvivere all'operazione. Una cella che
    # non si carica è divisa da notcurses (CellError, controllo con il pool
    # vuoto di {#nc_pieces}) o non trova spazio nell'egcpool (PlaneError).
    def with_nccells(ptr, cells)
      ncs = cells.map { FFI::NcCell.new }
      cells.each_with_index do |cell, i|
        next if cell.load_into(ptr, ncs[i])

        unloadable_cell!(ptr, cell)
      end
      yield(*ncs)
    ensure
      ncs&.each { |nc| FFI.nccell_release(ptr, nc) }
    end

    # {#with_nccells} per una sola cella: senza gli array (ICH-594).
    def with_nccell(ptr, cell)
      nc = FFI::NcCell.new
      unloadable_cell!(ptr, cell) unless cell.load_into(ptr, nc)
      yield nc
    ensure
      FFI.nccell_release(ptr, nc) if nc
    end

    # Una cella che non si carica è divisa da notcurses (CellError, controllo
    # con il pool vuoto di {#nc_pieces}) o non trova spazio nell'egcpool.
    def unloadable_cell!(ptr, cell)
      single_egc!(ptr, cell.egc)
      raise PlaneError, "l'egcpool del piano (16 MiB) non ha spazio per #{Util.egc_label(cell.egc)}"
    end

    # Prova la scrittura del blocco su una copia del piano e solleva
    # PlaneError se lì fallisce: con un EGC di più di 4 byte una scrittura
    # fallita cambia il piano. Il C rilascia e ricolora la cella di arrivo
    # prima di copiare l'EGC nell'egcpool (notcurses.c:1914-1953), le linee e
    # i box si fermano dopo le prime celle e lasciano nel pool la loro copia
    # di lavoro (notcurses.c:2210-2214, 2271-2275), polyfill e gradient si
    # fermano dopo le prime celle (fill.c:40-42, 259-263), set_base perde la
    # base vecchia (internal.h:1449-1464). Con argomenti già controllati, una
    # scrittura con un EGC lungo fallisce solo in egcpool_stash
    # (egcpool.c:27-98). ncplane_dup copia framebuffer, cursore, cella base e
    # pool byte per byte (notcurses.c:787-801, egcpool.h:219-233), quindi le
    # nccell caricate su ptr valgono anche sulla copia; non copia scrolling,
    # autogrow (flags 0, notcurses.c:779) e logrow, che il wrapper ripristina.
    # Limiti: un callback Ruby di resize che cambia il pool durante la
    # scrittura vera, e lo sprite di un piano con un bitmap (la copia non lo
    # ha, ma il C rifiuta comunque prima di cambiare celle, notcurses.c:1853).
    #
    # @param egcs [Array<String>] EGC della scrittura: senza EGC lunghi niente prova
    # @param state [WriteState, nil] stato già letto del piano: scrolling e
    #   autogrow non si rileggono (ICH-594); nil = li legge rehearse!
    # @yieldparam copy [::FFI::Pointer] la copia, da usare al posto di ptr
    # @yieldreturn [Integer] il ritorno della funzione C
    def rehearse!(ptr, *egcs, state: nil)
      long = egcs.select { |egc| egc.bytesize > 4 }
      return if long.empty?

      state ||= WriteState.new(ptr)
      copy = Util.check_ptr!(FFI.ncplane_dup(ptr, ::FFI::Pointer::NULL), PlaneError, "ncplane_dup")
      begin
        FFI.ncplane_set_resizecb(copy, ::FFI::Pointer::NULL)
        FFI.ncplane_set_scrolling(copy, 1) if state.scrolling?
        FFI.ncplane_set_autogrow(copy, 1) if state.autogrow?
        if (from = internals(ptr)) && (to = internals(copy))
          to[:logrow] = from[:logrow]
        end
        rc = yield copy
      ensure
        FFI.ncplane_destroy(copy)
      end
      return unless rc.negative?

      raise PlaneError, "l'egcpool del piano (16 MiB) non ha spazio per #{long.map { |egc| Util.egc_label(egc) }.join(", ")}"
    end

    # Righe di {#puttext} per una larghezza di cols colonne e, per ognuna, il
    # piano di scrittura di text_plan (nil per una riga vuota). Fa tutti i
    # controlli del testo che dipendono dalle righe, prima della prima
    # scrittura: vedi text_plan (ICH-227).
    # @return [Array(Array<String>, Array<Array, nil>)]
    def puttext_rows!(ptr, str, graphemes, cols)
      lines, too_wide = wrap_lines(str, cols)
      # i grapheme di una riga sono quelli che text_plan userebbe: una riga che è tutto il testo riusa quelli del testo
      measured = lines.map do |line|
        next if line.empty?

        line_graphemes = write_graphemes(line, (graphemes if line == str))
        if line.bytesize > Util::MAX_EGC_BYTES
          text_segments(line, line_graphemes).each { |seg, _| long_pieces!(ptr, seg) }
        end
        if !line.ascii_only? && zero_width_candidate?(line)
          columns = zero_width_segments!(ptr, text_segments(line, line_graphemes), "text")
        end
        [line_graphemes, columns]
      end
      raise PlaneError, "puttext: #{too_wide.inspect} è più largo del piano (#{cols} colonne)" if too_wide

      plans = lines.zip(measured).map do |line, (line_graphemes, columns)|
        next if line.empty?

        plan = text_plan(line, line_graphemes, columns, cols)
        # wrap_lines misura la parola intera, la scrittura i pezzi di text_plan: per pochi testi Unicode la
        # seconda misura è più larga, e il rifiuto di text_target! arriverebbe dopo le righe precedenti
        total = plan[2].sum
        raise PlaneError, "il testo (#{total} colonne) è più largo del piano (#{cols})" if total > cols

        plan
      end
      [lines, plans]
    end

    # Righe del testo a capo sulle parole, per una larghezza di cols colonne,
    # e il primo grapheme più largo di cols (nil se non c'è): chi chiama
    # solleva l'errore dopo aver cercato nelle righe i pezzi larghi 0, così
    # un glifo largo in una riga non nasconde il pezzo largo 0 di un'altra
    # (ICH-683).
    # @return [Array(Array<String>, String)]
    def wrap_lines(str, cols)
      too_wide = nil
      lines = str.split("\n").flat_map do |paragraph|
        lines = [+""]
        width = 0
        paragraph.split(WORD_SPACES).each do |word|
          next if word.empty?

          wlen = Notcurses.strwidth(word)
          if width.positive? && width + 1 + wlen <= cols
            lines.last << " " << word
            width += 1 + wlen
          elsif wlen <= cols
            lines << +"" if width.positive?
            lines.last << word
            width = wlen
          else
            lines << +"" if width.positive?
            width = 0
            word.each_grapheme_cluster do |g|
              gw = Notcurses.strwidth(g)
              too_wide ||= g if gw > cols

              if width + gw > cols
                lines << +""
                width = 0
              end
              lines.last << g
              width += gw
            end
          end
        end
        lines
      end
      [lines, too_wide]
    end

    def rgb8_of
      ptrs = Array.new(3) { ::FFI::MemoryPointer.new(:uint) }
      yield(*ptrs)
      ptrs.map(&:read_uint)
    end

    # Cella di linee e riempimenti, larga 1 colonna. Una String usa stile e
    # colori del piano.
    def line_cell!(cell, ptr)
      # String === e Cell === e non is_a?, e una copia del core della String: il puntatore è già letto, e i metodi
      # dell'argomento sarebbero codice dell'utente (ICH-780)
      if String === cell
        cell = String.new(cell)
        # come Cell.new con stili e colori del piano, senza convertirli in simboli e di nuovo in numeri (ICH-594)
        # un carattere ASCII stampabile passa i controlli di Cell.egc! ed è largo 1 colonna
        printable = cell.bytesize == 1 && cell.ascii_only? && cell.match?(PRINTABLE_ASCII_CHAR)
        text = printable ? cell : Cell.egc!(cell)
        cols = printable ? 1 : Util.segments_width(text, [text])
        cell = Cell.from_c(text, FFI.ncplane_styles(ptr), FFI.ncplane_channels(ptr), cols)
      end
      raise TypeError, "cell deve essere Notcurses::Cell o String, non #{Util.class_name(cell)}" unless Cell === cell
      raise ArgumentError, "il carattere #{Util.egc_label(cell.egc)} deve essere largo 1 colonna" unless cell.width == 1

      cell
    end

    # Posizione di partenza di linee, box e riempimenti (nil = cursore).
    def line_start!(y, x, state = WriteState.new(to_ptr))
      Guard.run do
        clear_cut_glyphs!(to_ptr, size: state.dims)
        cell_coords!(y, x, state)
      end
    end

    # Canali di una linea sfumata: entrambi o nessuno.
    def interp_channels!(from, to)
      # NilClass === e non nil?: il puntatore è già letto (ICH-780)
      return [nil, nil] if NilClass === from && NilClass === to
      raise ArgumentError, "from: e to: vanno dati insieme" if NilClass === from || NilClass === to

      [Util.channels_value(from, "from"), Util.channels_value(to, "to")]
    end

    # Rettangolo delle funzioni d'area dentro il piano: [y, x, righe, colonne].
    def region!(y, x, rows, cols)
      prows, pcols = dims
      Util.integer!(y, "y", 0...prows)
      Util.integer!(x, "x", 0...pcols)
      rows = (NilClass === rows) ? prows - y : Util.integer!(rows, "rows", 1..(prows - y))
      cols = (NilClass === cols) ? pcols - x : Util.integer!(cols, "cols", 1..(pcols - x))
      [y, x, rows, cols]
    end

    # Valori dei quattro angoli di gradient/stain (canali a 64 o 32 bit), con
    # i vincoli del C sui colori.
    def corner_values(corners, bits)
      values = corners.each_with_index.map do |c, i|
        (bits == 64) ? Util.channels_value(c, CORNERS[i]) : Util.channel_value(c, CORNERS[i])
      end
      if bits == 64
        gradient_channels!(values.map { |v| v >> 32 }, "primo piano")
        gradient_channels!(values.map { |v| v & 0xffff_ffff }, "sfondo")
      else
        gradient_channels!(values, "canale")
      end
      values
    end

    def gradient_channels!(values, which)
      chans = values.map { |v| Channel.new(value: v) }
      raise ArgumentError, "#{which}: o tutti gli angoli hanno il colore di default o nessuno" if chans.map(&:default?).uniq.size > 1
      raise ArgumentError, "#{which}: gli angoli devono avere lo stesso alpha" if chans.map(&:alpha).uniq.size > 1
      raise ArgumentError, "#{which}: i colori di palette non si possono sfumare" if chans.any?(&:palindex?)
    end

    # Vincoli del C sugli angoli di un'area di una riga o di una colonna.
    def corners_shape!(corners, rows, cols, rows_rule:)
      ul, ur, ll, lr = corners
      if rows_rule && rows == 1 && cols == 1
        raise ArgumentError, "in un'area 1x1 i quattro angoli devono essere uguali" unless corners.uniq.size == 1
      elsif rows_rule && rows == 1
        raise ArgumentError, "con una sola riga servono ul == ll e ur == lr" unless ul == ll && ur == lr
      elsif cols == 1
        raise ArgumentError, "con una sola colonna servono ul == ur e ll == lr" unless ul == ur && ll == lr
      end
    end

    def box_ctlword(hide, gradient, corners)
      ctl = 0
      Util.list(hide).each { |side| ctl |= box_side!(side, "hide").first }
      Util.list(gradient).each { |side| ctl |= box_side!(side, "gradient").last }
      ctl | (Util.integer!(corners, "corners", 0..3) << FFI::NCBOXCORNER_SHIFT)
    end

    def box_side!(side, name)
      found = (Symbol === side) ? BOX_SIDES[side] : nil
      raise ArgumentError, "#{name}: lato #{Util.shown(side)} non valido: usa :top, :right, :bottom o :left" unless found

      found
    end

    # Le 6 nccell temporanee di un box (ul ur ll lr hl vl). Il blocco riceve
    # prima il piano su cui disegnare: una copia per la prova di {#rehearse!},
    # poi ptr. Gli argomenti dell'utente si convertono prima di leggere il
    # puntatore (ICH-789).
    def with_box_cells(set, styles, channels, &block)
      Guard.run do
        case set
        when Symbol
          mask = Util.styles_value(styles)
          chans = Util.channels_value(channels)
          with_named_box(to_ptr, set, mask, chans, &block)
        when String
          glyphs = Util.string!(set, "set").grapheme_clusters
          raise ArgumentError, "set: servono 6 caratteri (ul ur ll lr hl vl), non #{glyphs.size}" unless glyphs.size == 6

          cells = glyphs.map { |g| Cell.new(egc: g, styles: styles, channels: channels) }
          box_cells(to_ptr, cells, &block)
        when Array
          cells = Util.array!(set, "set")
          raise ArgumentError, "set: servono 6 Notcurses::Cell (ul ur ll lr hl vl)" unless cells.size == 6 && cells.all?(Cell)
          unless Util.styles_value(styles).zero? && Util.channels_value(channels).zero?
            raise ArgumentError, "styles: e channels: non si usano con 6 Cell (ogni Cell ha i suoi)"
          end

          cells = cells.map { |c| Cell.own!(c) }
          box_cells(to_ptr, cells, &block)
        else raise TypeError, "set deve essere Symbol, String o Array di Cell, non #{Util.class_name(set)}"
        end
      end
    end

    def box_cells(ptr, cells)
      wide = cells.find { |c| c.width != 1 }
      raise ArgumentError, "i glifi del box devono essere larghi 1 colonna: #{Util.egc_label(wide.egc)}" if wide

      with_nccells(ptr, cells) do |*ncs|
        rehearse!(ptr, *cells.map(&:egc)) { |copy| yield(copy, *ncs) }
        yield(ptr, *ncs)
      end
    end

    def with_named_box(ptr, set, mask, chans)
      ncs = Array.new(6) { FFI::NcCell.new }
      rc = case set
      when :light then FFI.nccells_light_box(ptr, mask, chans, *ncs)
      when :heavy then FFI.nccells_heavy_box(ptr, mask, chans, *ncs)
      when :rounded then FFI.nccells_rounded_box(ptr, mask, chans, *ncs)
      when :double then FFI.nccells_double_box(ptr, mask, chans, *ncs)
      when :ascii then FFI.nccells_ascii_box(ptr, mask, chans, *ncs)
      else raise ArgumentError, "set = #{Util.shown(set)} non valido: usa #{BOX_SETS.map(&:inspect).join(", ")}, una String o 6 Cell"
      end
      raise CellError, "nccells_#{set}_box fallita" if rc.negative?

      yield(ptr, *ncs) # i glifi dei set hanno al massimo 3 byte: non passano dall'egcpool, niente prova
    ensure
      ncs&.each { |nc| FFI.nccell_release(ptr, nc) }
    end

    def fade_seconds!(seconds)
      value = Util.float!(seconds, "seconds")
      raise ArgumentError, "seconds = #{Util.shown(seconds)} deve essere > 0" unless value.positive?

      value
    end

    # Passi di una dissolvenza da 0 a fc.iterations in duration secondi: a ogni
    # passo render della pila, blocco, attesa; in ritardo salta i passi
    # scaduti, ma esegue sempre l'ultimo.
    # @return [Symbol, nil] :stop se il blocco ha fermato la dissolvenza
    def fade_steps(fc, kind, duration, block)
      max = fc.iterations
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      step = 0
      loop do
        (kind == :fadeout) ? fc.fadeout(step) : fc.fadein(step)
        render_pile
        return :stop if block && block.call(self) == :stop
        return nil if step >= max

        pause = (duration * (step + 1) / max) - (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start)
        sleep(pause) if pause.positive?
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
        step = (elapsed * max / duration).floor.clamp(step + 1, max)
      end
    end

    public

    # Un wrapper chiuso è uguale solo ai wrapper nati nella sua stessa
    # generazione: il C può dare l'indirizzo di un piano distrutto a un piano nuovo.
    # @param other [Object] oggetto da confrontare
    # @return [Boolean] stesso piano C (anche con wrapper diversi)
    def ==(other)
      return false unless Plane === other && other.address == address && other.context.equal?(@context)

      (!closed? && !other.closed?) || other.born == @born
    end
    alias_method :eql?, :==

    # @return [Integer]
    def hash = [Plane, address].hash

    protected

    # @return [Integer] generazione del contesto alla creazione del wrapper
    attr_reader :born

    # Colonne dell'ultimo controllo dei bordi (vedi clear_cut_glyphs!); nil =
    # la prossima scrittura controlla di nuovo.
    # @return [Integer, nil]
    attr_accessor :cut_glyphs_cols
  end

  # Fotografia dei colori di un piano per una dissolvenza passo per passo
  # (+struct ncfadectx*+), da {Plane#fade_context}.
  #
  # Ogni passo cambia i colori del piano e basta: il render (per esempio
  # {Plane#render_pile}) e l'attesa tra i passi sono del chiamante. La
  # fotografia è solo memoria, non dipende dalla vita del piano o del
  # contesto: {#close} la libera, e se dimentichi di chiuderla la libera il GC.
  #
  # Su un piano che ha fatto scroll ogni riga tiene i suoi colori (vedi "Righe
  # dopo uno scroll" in {Plane}), anche sullo stdplane. I colori restano legati
  # alle righe in memoria: se il piano scorre dopo la fotografia, la riga nuova
  # prende i colori fotografati della riga uscita. Dopo un resize del piano i
  # colori non corrispondono più (senza rischi per la memoria).
  #
  # @example
  #   plane.fade_context do |fc|
  #     0.upto(fc.iterations) do |i|
  #       fc.fadeout(i)
  #       plane.render_pile
  #       sleep 0.01
  #     end
  #   end
  class FadeContext
    include Resource

    RELEASER = ->(ptr) { FFI.ncfadectx_free(ptr) }
    private_constant :RELEASER

    # Callback dei passi: senza callback il C renderizza la pila standard (non
    # quella del piano) e dorme tenendo il GVL.
    NOOP_FADER = ::FFI::Function.new(:int, %i[pointer pointer pointer pointer]) { 0 }
    private_constant :NOOP_FADER

    # @return [Plane] piano fotografato
    attr_reader :plane

    # @return [Integer] numero di passi, 1..255 (la componente di colore più
    #   alta del piano)
    attr_reader :iterations

    # Fotografa i colori del piano (+ncfadectx_setup+).
    #
    # @param plane [Plane]
    # @raise [TypeError] se plane non è un Plane
    # @raise [PlaneError] se il terminale non permette le dissolvenze
    # @raise [ClosedError] se il piano è chiuso
    def initialize(plane)
      Guard.run do
        # Plane ===, stato chiuso e @ptr senza metodi dell'utente; il setup lavora su questo puntatore, con il
        # metodo privato legato, e non chiama to_ptr del piano (ICH-789)
        ptr = Util.ptr_of(plane, Plane, "plane")
        raw = Plane.instance_method(:fade_setup_ptr).bind_call(plane, ptr)
        raise TypeError, "ncfadectx_setup: #{Util.class_name(raw)} non è ::FFI::Pointer" unless ::FFI::Pointer === raw
        if ::FFI::Pointer.instance_method(:null?).bind_call(raw)
          raise PlaneError, "ncfadectx_setup ha restituito NULL: il terminale non permette le dissolvenze"
        end

        @ptr = ::FFI::AutoPointer.new(raw, RELEASER)
        @plane = plane
        @iterations = FFI.ncfadectx_iterations(@ptr)
        @closed = false
        @owner = nil
      end
    end

    # Libera la fotografia (+ncfadectx_free+). Idempotente.
    # @return [nil]
    def close
      Guard.run do
        return nil if @closed

        @closed = true
        @ptr.free
        nil
      end
    end
    alias_method :free, :close

    # Colori di un passo verso il nero (+ncplane_fadeout_iteration+): 0 =
    # colori fotografati, {#iterations} = nero. Cambia anche la cella base.
    #
    # @param iteration [Integer] 0..iterations
    # @return [self]
    # @raise [TypeError, ArgumentError] se iteration è fuori intervallo
    # @raise [PlaneError] se notcurses segnala un errore
    # @raise [ClosedError] se la fotografia o il piano sono chiusi
    def fadeout(iteration)
      Guard.run do
        plane_ptr = Util.ptr_of(@plane, Plane, "plane")
        rc = FFI.ncplane_fadeout_iteration(plane_ptr, to_ptr, iteration!(iteration), NOOP_FADER, nil)
        Util.check!(rc, PlaneError, "ncplane_fadeout_iteration")
        self
      end
    end

    # Colori di un passo dal nero (+ncplane_fadein_iteration+): 0 = nero,
    # {#iterations} = colori fotografati. La cella base non cambia.
    #
    # @param iteration [Integer] 0..iterations
    # @return [self]
    # @raise [TypeError, ArgumentError] se iteration è fuori intervallo
    # @raise [PlaneError] se notcurses segnala un errore
    # @raise [ClosedError] se la fotografia o il piano sono chiusi
    def fadein(iteration)
      Guard.run do
        plane_ptr = Util.ptr_of(@plane, Plane, "plane")
        rc = FFI.ncplane_fadein_iteration(plane_ptr, to_ptr, iteration!(iteration), NOOP_FADER, nil)
        Util.check!(rc, PlaneError, "ncplane_fadein_iteration")
        self
      end
    end

    private

    # fuori da 0..iterations il C schiarisce oltre l'originale o non cambia nulla
    def iteration!(value) = Util.integer!(value, "iteration", 0..@iterations)
  end
end
