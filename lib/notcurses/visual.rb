# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Immagine o video (+struct ncvisual*+): una matrice di pixel RGBA (vedi
  # {Pixel}) da disegnare su un piano con {#blit}.
  #
  # Si crea da un file multimediale ({.open}, {.from_file}: tutto ciò che
  # ffmpeg sa aprire con uno stream video) o da pixel in memoria
  # ({.from_rgba}, {.from_bgra}, {.from_rgb_packed}, {.from_rgb_loose},
  # {.from_palidx}, {.from_sixel}, {.from_plane}). I costruttori copiano i
  # dati: la String sorgente si può riusare subito.
  #
  # Ciclo di vita. Serve un {Context} attivo: in notcurses 3.0.18 un ncvisual
  # creato senza contesto va in crash alla distruzione. Il visual appartiene al
  # contesto: {#close} lo distrugge, e {Context#close} chiude i visual ancora
  # aperti; da quel momento ogni metodo solleva ClosedError. Il GC non
  # distrugge mai un visual. Nessun piano tiene un riferimento al visual: si
  # può chiudere subito dopo {#blit}, e resta aperto e usabile dopo
  # {Context#drop_planes}.
  #
  # Thread: notcurses non è thread-safe; usa il visual dal thread del contesto.
  #
  # @example
  #   Notcurses::Visual.open('foto.png') do |visual|
  #     plane = visual.blit(plane: nc.stdplane, child: true, scale: :scale)
  #     nc.render
  #     plane.close
  #   end
  class Visual
    include Resource

    # Allineamento delle righe che ffmpeg aggiunge allo stride interno
    # (+rowalign+ di src/media/ffmpeg.c).
    ROW_ALIGN = 64
    # Registri di colore del decoder sixel di notcurses (MAXCOLORS di sixel.h).
    SIXEL_COLORS = 65_535
    # Corpo di un sixel che il decoder di 3.0.18 legge senza uscire dai buffer.
    SIXEL_BODY = /\A(?>[?-~$-]|#\d{1,5}(?>;2;\d{1,3};\d{1,3};\d{1,3})?|!\d{1,9}[?-~])*\z/
    private_constant :ROW_ALIGN, :SIXEL_COLORS, :SIXEL_BODY

    # Campi di +struct ncvisual+ (notcurses 3.0.18, src/lib/visual-details.h:22-29):
    # l'API pubblica legge e scrive un pixel alla volta. {#rotate} li usa solo
    # attraverso Internal.buffer, che controlla la versione della libreria e i
    # campi; +details+ non si tocca.
    #
    # @api private
    class Internals < ::FFI::Struct
      layout :details, :pointer, :data, :pointer, :pixx, :uint, :pixy, :uint, :rowstride, :uint, :owndata, :bool
    end
    private_constant :Internals

    # Geometria di un blit calcolata da notcurses (+ncvgeom+), copiata in un
    # oggetto immutabile. I campi in pixel si riferiscono all'immagine, quelli
    # in celle al piano.
    class Geometry
      # @return [Integer] righe dell'immagine, in pixel
      attr_reader :pixy
      # @return [Integer] colonne dell'immagine, in pixel
      attr_reader :pixx
      # @return [Integer] altezza di una cella in pixel (0 se il terminale non la comunica)
      attr_reader :cdimy
      # @return [Integer] larghezza di una cella in pixel (0 se il terminale non la comunica)
      attr_reader :cdimx
      # @return [Integer] righe disegnate, in pixel, dopo lo scaling
      attr_reader :rpixy
      # @return [Integer] colonne disegnate, in pixel, dopo lo scaling
      attr_reader :rpixx
      # @return [Integer] righe di celle occupate
      attr_reader :rcelly
      # @return [Integer] colonne di celle occupate
      attr_reader :rcellx
      # @return [Integer] pixel per cella in verticale con il blitter scelto
      attr_reader :scaley
      # @return [Integer] pixel per cella in orizzontale con il blitter scelto
      attr_reader :scalex
      # @return [Integer] prima riga della regione disegnata, in pixel
      attr_reader :begy
      # @return [Integer] prima colonna della regione disegnata, in pixel
      attr_reader :begx
      # @return [Integer] righe della regione disegnata, in pixel
      attr_reader :leny
      # @return [Integer] colonne della regione disegnata, in pixel
      attr_reader :lenx
      # @return [Integer] righe massime di una bitmap (blitter :pixel; altrimenti 0)
      attr_reader :maxpixely
      # @return [Integer] colonne massime di una bitmap (blitter :pixel; altrimenti 0)
      attr_reader :maxpixelx
      # @return [Symbol, Integer] blitter che notcurses userà (:ascii, :half, ...)
      attr_reader :blitter

      # @param geom [FFI::NcVgeom] struct compilata da +ncvisual_geom+
      # @raise [TypeError] se geom non è un FFI::NcVgeom
      def initialize(geom)
        raise TypeError, "geom deve essere Notcurses::FFI::NcVgeom, non #{Util.class_name(geom)}" unless FFI::NcVgeom === geom

        @pixy = geom[:pixy]
        @pixx = geom[:pixx]
        @cdimy = geom[:cdimy]
        @cdimx = geom[:cdimx]
        @rpixy = geom[:rpixy]
        @rpixx = geom[:rpixx]
        @rcelly = geom[:rcelly]
        @rcellx = geom[:rcellx]
        @scaley = geom[:scaley]
        @scalex = geom[:scalex]
        @begy = geom[:begy]
        @begx = geom[:begx]
        @leny = geom[:leny]
        @lenx = geom[:lenx]
        @maxpixely = geom[:maxpixely]
        @maxpixelx = geom[:maxpixelx]
        @blitter = Util.enum_symbol(Util::BLITTERS, geom[:blitter])
        freeze
      end

      # @return [Hash{Symbol => Integer, Symbol}] i campi, nell'ordine di +ncvgeom+
      def to_h
        {pixy: @pixy, pixx: @pixx, cdimy: @cdimy, cdimx: @cdimx, rpixy: @rpixy, rpixx: @rpixx,
         rcelly: @rcelly, rcellx: @rcellx, scaley: @scaley, scalex: @scalex, begy: @begy, begx: @begx,
         leny: @leny, lenx: @lenx, maxpixely: @maxpixely, maxpixelx: @maxpixelx, blitter: @blitter}
      end

      # @param other [Object] oggetto da confrontare
      # @return [Boolean]
      def ==(other) = Geometry === other && other.to_h == to_h
      alias_method :eql?, :==

      # @return [Integer]
      def hash = [Geometry, to_h].hash

      # @return [String]
      def inspect
        "#<Notcurses::Visual::Geometry #{@pixy}x#{@pixx} px -> #{@rcelly}x#{@rcellx} celle blitter=#{@blitter.inspect}>"
      end
    end

    # @return [Context] contesto a cui appartiene il visual
    attr_reader :context

    # Avvolge un ncvisual* appena creato e lo registra nel contesto, che lo
    # chiude prima di +notcurses_stop+. Di solito non serve chiamarlo: usa i
    # costruttori +from_*+.
    #
    # @api private
    # @param ptr [::FFI::Pointer] ncvisual* non NULL, di proprietà del chiamante
    # @param context [Context] il contesto attivo
    # @param file [Boolean] true se il visual viene da +ncvisual_from_file+
    # @raise [VisualError] se ptr è NULL
    # @raise [TypeError] se ptr non è un ::FFI::Pointer o context non è un Context
    def initialize(ptr, context, file: false)
      Util.check_ptr!(ptr, VisualError, "ncvisual*")
      raise TypeError, "context deve essere Notcurses::Context, non #{Util.class_name(context)}" unless Context === context

      @ptr = ptr
      @context = context
      @owner = context
      @closed = false
      @file = file
      @in_use = [] # un oggetto per operazione in corso sul visual (visual_guard): rinviano ncvisual_destroy
      @reshaping = false # true mentre rotate tiene il buffer dei pixel (reshaping)
      @frame_spent = false # il segno della chiamata che può aver svuotato il frame di ffmpeg (refresh_frame!)
      @stream_mark = nil # il segno di stream finché la chiamata C dello stream è in corso (stream_function)
      @stream_depth = 0 # i callback aperti nel thread all'ingresso della chiamata C dello stream
      @claims = [] # richieste di ncvisual_destroy: la esegue solo la prima (release_native!)
      @destroyed = false
      context.adopt(self)
    end

    # --- costruttori ---

    # Apre un file multimediale, come {.from_file}; con un blocco passa il
    # visual al blocco e lo chiude alla fine, come File.open.
    #
    # @param path [String, #to_path] percorso del file
    # @yieldparam visual [Visual]
    # @return [Visual] il visual; con un blocco, il valore del blocco
    # @raise [VisualError] se +ncvisual_from_file+ restituisce NULL
    # @raise [TypeError, ArgumentError] se path non è un percorso valido
    # @raise [ClosedError] se non c'è un Context attivo
    def self.open(path, &block) = from_file(path, &block)

    # Carica un'immagine o un video e ne decodifica il primo frame
    # (+ncvisual_from_file+). Formati: tutto ciò che ffmpeg apre con uno stream
    # video (PNG, JPEG, GIF, MKV, ...).
    #
    # Thread: la chiamata C apre e legge il file con ffmpeg senza il GVL (una
    # FIFO, un URL o un file system lento non hanno limite di tempo): gli altri
    # thread Ruby girano, ma non devono usare lo stesso contesto finché la
    # chiamata non torna. La chiamata C non usa il contesto: un {Context#close}
    # durante la lettura (da un altro thread o dall'hook at_exit) ferma subito
    # notcurses, e al ritorno from_file distrugge il visual appena creato e
    # solleva ClosedError. Un'eccezione asincrona (Ctrl-C, Thread#raise,
    # Timeout, il kill di {FdPlane#close}) sveglia la chiamata C (per esempio
    # l'apertura di una FIFO senza writer) e arriva al suo ritorno: from_file
    # distrugge il visual eventualmente creato, che chiude il file, prima di
    # sollevarla. Limite: su Ruby 3.1, 3.2 e 3.3 l'Interrupt di un segnale
    # (Ctrl-C) non si rimanda, e il visual creato dal C può restare allocato,
    # con il file aperto, fino alla fine del processo. Su ogni versione
    # un'eccezione arrivata proprio al ritorno di from_file, dopo la consegna
    # del visual, lo lascia al contesto, che lo distrugge con {Context#close}.
    #
    # @param path [String, #to_path] percorso del file
    # @yieldparam visual [Visual] (facoltativo) il visual, chiuso alla fine del blocco
    # @return [Visual] il visual; con un blocco, il valore del blocco
    # @raise [VisualError] se il file non esiste, non è multimediale, non ha uno
    #   stream video, o se notcurses non ha ffmpeg (contesto aperto con core: true)
    # @raise [TypeError, ArgumentError] se path non è un percorso valido
    # @raise [ClosedError] se non c'è un Context attivo, o se il contesto viene
    #   chiuso durante la lettura
    def self.from_file(path, &block)
      ctx = Internal.context!
      file = Util.string!(File.path(path), "path")
      raise ArgumentError, "path è vuoto" if file.empty?

      Util.create_resource(block) do
        # la chiamata C non usa il contesto: un close durante la lettura lo ferma subito
        ptr = FFI.ncvisual_from_file(file)
        if ptr.null?
          raise VisualError, "ncvisual_from_file(#{file.inspect}) ha restituito NULL (file inesistente, non " \
                             "multimediale o senza stream video? contesto aperto con core: true?)"
        end
        Guard.run do
          ctx.to_ptr # contesto chiuso durante la lettura: il visual non ha più un contesto a cui appartenere
          new(ptr, ctx, file: true)
        rescue ClosedError
          FFI.ncvisual_destroy(ptr)
          raise
        end
      end
    end

    # Visual da pixel RGBA (+ncvisual_from_rgba+): 4 byte per pixel, R, G, B,
    # A in quest'ordine (il formato di {Pixel}).
    #
    # Bug di 3.0.18 aggirati: il C accetta rowstride < cols * 4 lasciando pixel
    # non inizializzati (visual.c:784) e, senza ffmpeg, con rowstride >
    # cols * 4 scrive oltre il buffer (visual.c:768, 801). Il wrapper valida
    # rowstride e passa al C righe compatte.
    #
    # @param data [String] pixel, almeno rows * rowstride byte
    # @param rows [Integer] righe, >= 1
    # @param cols [Integer] colonne, >= 1
    # @param rowstride [Integer, nil] byte per riga in data, multiplo di 4 e
    #   >= cols * 4; nil = cols * 4
    # @yieldparam visual [Visual] (facoltativo) il visual, chiuso alla fine del blocco
    # @return [Visual] il visual; con un blocco, il valore del blocco
    # @raise [VisualError] se +ncvisual_from_rgba+ restituisce NULL
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se non c'è un Context attivo
    def self.from_rgba(data, rows:, cols:, rowstride: nil, &block)
      ctx = Internal.context!
      buf = Internal.pixel_buffer(data, rows, cols, 4, rowstride)
      wrap(ctx, FFI.ncvisual_from_rgba(buf, rows, cols * 4, cols), "ncvisual_from_rgba", &block)
    end

    # Visual da pixel RGB compatti (+ncvisual_from_rgb_packed+): 3 byte per
    # pixel, R, G, B, con la stessa alpha per tutti.
    #
    # @param data [String] pixel, almeno rows * rowstride byte
    # @param rows [Integer] righe, >= 1
    # @param cols [Integer] colonne, >= 1
    # @param rowstride [Integer, nil] byte per riga, multiplo di 3 e >= cols * 3;
    #   nil = cols * 3
    # @param alpha [Integer] alpha dei pixel, 0..255 (il C, fuori intervallo,
    #   mette 0 senza errore)
    # @yieldparam visual [Visual] (facoltativo) il visual, chiuso alla fine del blocco
    # @return [Visual] il visual; con un blocco, il valore del blocco
    # @raise [VisualError] se +ncvisual_from_rgb_packed+ restituisce NULL
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se non c'è un Context attivo
    def self.from_rgb_packed(data, rows:, cols:, rowstride: nil, alpha: 255, &block)
      ctx = Internal.context!
      Util.uint8!(alpha, "alpha")
      buf = Internal.pixel_buffer(data, rows, cols, 3, rowstride)
      wrap(ctx, FFI.ncvisual_from_rgb_packed(buf, rows, cols * 3, cols, alpha), "ncvisual_from_rgb_packed", &block)
    end

    # Visual da pixel RGBx (+ncvisual_from_rgb_loose+): 4 byte per pixel, R, G,
    # B e un byte ignorato, sostituito da alpha.
    #
    # Bug di 3.0.18 aggirato: con rowstride maggiore dello stride interno il C
    # copia righe intere oltre il buffer (heap overflow, visual.c:884). Il
    # wrapper passa al C righe compatte.
    #
    # @param data [String] pixel, almeno rows * rowstride byte
    # @param rows [Integer] righe, >= 1
    # @param cols [Integer] colonne, >= 1
    # @param rowstride [Integer, nil] byte per riga, multiplo di 4 e >= cols * 4;
    #   nil = cols * 4
    # @param alpha [Integer] alpha dei pixel, 0..255 (il C, fuori intervallo,
    #   lascia il quarto byte di data)
    # @yieldparam visual [Visual] (facoltativo) il visual, chiuso alla fine del blocco
    # @return [Visual] il visual; con un blocco, il valore del blocco
    # @raise [VisualError] se +ncvisual_from_rgb_loose+ restituisce NULL
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se non c'è un Context attivo
    def self.from_rgb_loose(data, rows:, cols:, rowstride: nil, alpha: 255, &block)
      ctx = Internal.context!
      Util.uint8!(alpha, "alpha")
      buf = Internal.pixel_buffer(data, rows, cols, 4, rowstride)
      wrap(ctx, FFI.ncvisual_from_rgb_loose(buf, rows, cols * 4, cols, alpha), "ncvisual_from_rgb_loose", &block)
    end

    # Visual da pixel BGRA (+ncvisual_from_bgra+): 4 byte per pixel, B, G, R, A.
    #
    # @param data [String] pixel, almeno rows * rowstride byte
    # @param rows [Integer] righe, >= 1
    # @param cols [Integer] colonne, >= 1
    # @param rowstride [Integer, nil] byte per riga, multiplo di 4 e >= cols * 4;
    #   nil = cols * 4
    # @yieldparam visual [Visual] (facoltativo) il visual, chiuso alla fine del blocco
    # @return [Visual] il visual; con un blocco, il valore del blocco
    # @raise [VisualError] se +ncvisual_from_bgra+ restituisce NULL
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se non c'è un Context attivo
    def self.from_bgra(data, rows:, cols:, rowstride: nil, &block)
      ctx = Internal.context!
      buf = Internal.pixel_buffer(data, rows, cols, 4, rowstride)
      wrap(ctx, FFI.ncvisual_from_bgra(buf, rows, cols * 4, cols), "ncvisual_from_bgra", &block)
    end

    # Visual da pixel indicizzati in una palette: ogni pixel occupa pstride byte
    # e il primo è l'indice.
    #
    # Bug di 3.0.18 aggirato: +ncvisual_from_palidx+ ignora i colori della
    # palette (visual.c:969): una voce con il colore di default diventa un
    # colore ricavato dall'indice e qualsiasi altra voce un pixel trasparente.
    # Il wrapper non lo chiama: costruisce in Ruby i pixel RGBA dalla palette e
    # crea il visual come {.from_rgba}. Ogni voce dà RGB = colore del canale e
    # alpha 0 se l'alpha del canale è +:transparent+, altrimenti 255 (blend e
    # highcontrast non hanno senso per un pixel: opaco); una voce con il colore
    # di default diventa il bianco 0xffffff. Una voce con un indice di palette
    # ({Channel.palindex}) non ha un colore RGB e solleva ArgumentError
    # (ICH-551). Costo proporzionale all'area.
    #
    # @param data [String] indici, almeno rows * rowstride byte
    # @param rows [Integer] righe, >= 1
    # @param cols [Integer] colonne, >= 1
    # @param palette [Array<Channel>] da 1 a 256 voci; ogni indice di data deve
    #   essere < palette.size
    # @param rowstride [Integer, nil] byte per riga, multiplo di pstride e >=
    #   cols * pstride; nil = cols * pstride
    # @param pstride [Integer] byte per pixel, >= 1
    # @yieldparam visual [Visual] (facoltativo) il visual, chiuso alla fine del blocco
    # @return [Visual] il visual; con un blocco, il valore del blocco
    # @raise [VisualError] se un indice di data è >= palette.size, o se
    #   +ncvisual_from_rgba+ restituisce NULL
    # @raise [TypeError, ArgumentError] se un argomento non è valido (anche una
    #   voce di palette con un indice di palette)
    # @raise [ClosedError] se non c'è un Context attivo
    def self.from_palidx(data, rows:, cols:, palette:, rowstride: nil, pstride: 1, &block)
      Internal.context!
      Util.integer!(pstride, "pstride", 1..Util::INT32.max)
      palette = Util.array!(palette, "palette")
      unless (1..FFI::NCPALETTESIZE).cover?(palette.size)
        raise ArgumentError, "palette ha #{palette.size} voci: ne servono da 1 a #{FFI::NCPALETTESIZE}"
      end

      colors = palette.each_with_index.map do |channel, i|
        raise TypeError, "palette[#{i}] deve essere Notcurses::Channel, non #{Util.class_name(channel)}" unless Channel === channel

        # valore letto con il reader del core legato e canale esatto: value, alpha e gli altri metodi della
        # sottoclasse non girano (ICH-789)
        channel = Channel.new(value: Util.own_value(Channel, channel))
        raise ArgumentError, "palette[#{i}] ha un indice di palette, non un colore RGB" if channel.palindex?

        r, g, b = channel.default? ? [255, 255, 255] : channel.rgb
        [r, g, b, (channel.alpha == :transparent) ? 0 : 255].pack("C4")
      end
      buf = Internal.pixel_buffer(data, rows, cols, pstride, rowstride)
      indices = buf.get_bytes(0, rows * cols * pstride)
      rgba = Array.new(rows * cols) do |i|
        index = indices.getbyte(i * pstride)
        colors.fetch(index) { raise VisualError, "indice #{index} di data >= palette.size (#{colors.size})" }
      end.join
      from_rgba(rgba, rows: rows, cols: cols, &block)
    end

    # Visual dal contenuto di un piano (+ncvisual_from_plane+): ogni cella
    # diventa i pixel del blitter (per esempio 2 righe per cella con :half). Le
    # celle devono contenere solo spazi o i blocchi del blitter. Senza
    # argomenti converte tutto il piano, come {Plane#as_rgba}.
    #
    # @param plane [Plane]
    # @param blitter [Symbol, Integer] blitter con cui leggere le celle (:ascii,
    #   :half, ...; non :default né :pixel). :four_by_one e :eight_by_one
    #   (solo per i plot) sollevano ArgumentError
    # @param y [Integer, nil] riga di partenza, >= 0; nil = riga del cursore
    # @param x [Integer, nil] colonna di partenza, >= 0; nil = colonna del cursore
    # @param rows [Integer, nil] righe, >= 1; nil = fino al bordo
    # @param cols [Integer, nil] colonne, >= 1; nil = fino al bordo
    # @yieldparam visual [Visual] (facoltativo) il visual, chiuso alla fine del blocco
    # @return [Visual] il visual; con un blocco, il valore del blocco
    # @raise [VisualError] se il C restituisce NULL: blitter :default, :pixel o
    #   non disponibile, regione fuori dal piano, celle con altri glifi o mai scritte
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se il piano è chiuso
    def self.from_plane(plane, blitter:, y: 0, x: 0, rows: nil, cols: nil, &block)
      created = Guard.run do
        raise TypeError, "plane deve essere Notcurses::Plane, non #{Util.class_name(plane)}" unless Plane === plane

        begy, begx, leny, lenx = Util.c_region(y, x, rows, cols)
        # puntatore e contesto del piano con i metodi del wrapper: to_ptr e context dell'utente non girano (ICH-789)
        plane_ptr = Util.ptr_of(plane, Plane, "plane")
        ctx = Util.context_of(plane)
        ptr = FFI.ncvisual_from_plane(plane_ptr, Util.image_blitter_value(blitter), begy, begx, leny, lenx)
        wrap(ctx, ptr, "ncvisual_from_plane (blitter :default o :pixel? regione fuori dal piano? celle " \
                       "con glifi diversi da spazi e blocchi?)")
      end
      # il blocco gira fuori dall'operazione (ICH-541): un Fiber sospeso nel blocco non tiene in attesa lo stop
      Util.with_resource(created, &block)
    end

    # Visual da una sequenza sixel (+ncvisual_from_sixel+), per esempio
    # "\ePq#0;2;100;0;0#0~~\e\\".
    #
    # Il decoder di 3.0.18 scrive o legge fuori dai buffer con indici di colore
    # >= 65535, definizioni di colore troncate, "!" senza cifre e, se rows non è
    # un multiplo di 6, con le righe dell'ultima banda oltre rows (sixel.h:131,
    # 167, 180). Il wrapper controlla la sequenza prima della chiamata e accetta
    # solo ciò che il decoder legge in sicurezza: "#n" (n < 65535) con una
    # definizione ";2;r;g;b" facoltativa, dati "?".."~", "!n" seguito da un
    # dato, "$" e "-", fino al primo ESC; l'intestazione prima del primo "#" o
    # "-" viene saltata. Con rows non multiplo di 6 decodifica le bande intere
    # e ritaglia.
    #
    # @param sixel [String] la sequenza
    # @param rows [Integer] righe dell'immagine, >= 1
    # @param cols [Integer] colonne dell'immagine, >= 1
    # @yieldparam visual [Visual] (facoltativo) il visual, chiuso alla fine del blocco
    # @return [Visual] il visual; con un blocco, il valore del blocco
    # @raise [ArgumentError] se la sequenza non rispetta la sintassi accettata
    # @raise [VisualError] se il decoder la rifiuta (per esempio dati oltre rows
    #   o cols)
    # @raise [TypeError] se un argomento ha il tipo sbagliato
    # @raise [ClosedError] se non c'è un Context attivo
    def self.from_sixel(sixel, rows:, cols:, &block)
      ctx = Internal.context!
      text = Util.string!(sixel, "sixel")
      Internal.dims!(rows, cols)
      tall = (rows + 5) / 6 * 6
      Internal.dims!(tall, cols)
      Internal.sixel_check!(text)
      ptr = Util.check_ptr!(FFI.ncvisual_from_sixel(text, tall, cols), VisualError, "ncvisual_from_sixel")
      unless tall == rows
        begin
          cropped = Internal.crop(ptr, 0, 0, rows, cols)
        ensure
          FFI.ncvisual_destroy(ptr)
        end
        ptr = cropped
      end
      wrap(ctx, ptr, "ncvisual_from_sixel", &block)
    end

    # --- funzioni senza visual ---

    # Blitter che notcurses sceglie per i media con blitter: :default
    # (+ncvisual_media_defblitter+).
    #
    # @param scale [Symbol] :none, :scale, :stretch, :none_hires, :scale_hires
    # @return [Symbol] per esempio :half
    # @raise [ArgumentError] se scale non è valido
    # @raise [ClosedError] se non c'è un Context attivo
    def self.media_default_blitter(scale: :none)
      Guard.run do
        ctx = Internal.context!
        Util.enum_symbol(Util::BLITTERS, FFI.ncvisual_media_defblitter(ctx.to_ptr, Util.scale_value(scale)))
      end
    end

    # Disegna pixel RGBA su un piano senza creare un Visual, come
    # +ncblit_rgba+: il wrapper copia i pixel in un ncvisual temporaneo
    # (+ncvisual_from_rgba+), che serve anche al controllo dei glifi larghi, e
    # lo disegna con +ncvisual_blit+ (ICH-562).
    #
    # Glifi larghi (ICH-486): il C scrive ogni cella da sola, e un blit su una
    # metà di un glifo largo lascerebbe l'altra metà orfana. Il wrapper svuota
    # l'altra metà, che diventa una cella vuota, come {Plane#polyfill}. Il
    # controllo legge solo i glifi a cavallo dei lati del rettangolo del blit
    # (ICH-549): il costo è proporzionale alle righe del blit. Con :braille,
    # che non tocca le celle con soli pixel trasparenti, cerca anche i glifi
    # dentro il rettangolo: con notcurses 3.0.18 in una copia del framebuffer
    # del piano, circa 1 ms su un piano 60x200 senza glifi larghi (ICH-556),
    # più le letture di celle di ogni glifo largo nel rettangolo; con
    # un'altra versione, o su un piano con un bitmap, cella per cella, con un
    # costo proporzionale all'area del blit. Su un piano con un bitmap (un
    # blit :pixel senza child:, che lascia le celle sotto il bitmap) notcurses
    # non legge le celle: il wrapper le legge dal framebuffer (ICH-669), circa
    # 2 ms per un blit su un piano 20x80, 3 ms con il piano pieno di glifi
    # larghi. Con una libreria diversa dalla 3.0.18 su un piano con un bitmap
    # il controllo non vede i glifi, e le metà restano orfane.
    #
    # @param data [String] pixel R, G, B, A; almeno rows * rowstride byte
    # @param plane [Plane] piano su cui disegnare (non se ne crea uno nuovo)
    # @param rows [Integer] righe dell'immagine, >= 1
    # @param cols [Integer] colonne dell'immagine, >= 1
    # @param rowstride [Integer, nil] byte per riga, multiplo di 4 e >= cols * 4;
    #   nil = cols * 4
    # @param options [Hash] y:, x:, scale:, blitter:, pxoffy:, pxoffx:,
    #   no_degrade:, blend:, no_interpolate:, transcolor:, come in {#blit}
    # @return [Plane] plane
    # @raise [VisualError] se il visual temporaneo o +ncvisual_blit+ falliscono;
    #   prima del disegno, come in {#blit}, se +ncvisual_geom+ rifiuta le
    #   opzioni (ICH-769) o se il bitmap :pixel è degenere o, con lo scaling,
    #   più largo del piano (ICH-750)
    # @raise [PlaneError] se il blitter è :pixel e il piano è in rotazione ({Plane#rotate_cw})
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se il piano è chiuso
    def self.blit_rgba(data, plane:, rows:, cols:, rowstride: nil, **options)
      Guard.run do
        buf = Internal.pixel_buffer(data, rows, cols, 4, rowstride)
        blit_buffer(plane, rows, cols, "ncvisual_blit", options, pixels: buf) do |vopts, src, ctx|
          FFI.ncvisual_blit(ctx.to_ptr, src, vopts).null? ? -1 : 0
        end
      end
    end

    # Disegna pixel BGRx su un piano (+ncblit_bgrx+): 4 byte per pixel, B, G,
    # R e un byte ignorato; i pixel sono opachi.
    #
    # Glifi larghi: come in {.blit_rgba}.
    #
    # @param data [String] pixel, almeno rows * rowstride byte
    # @param plane [Plane] piano su cui disegnare
    # @param rows [Integer] righe, >= 1
    # @param cols [Integer] colonne, >= 1
    # @param rowstride [Integer, nil] byte per riga, multiplo di 4 e >= cols * 4;
    #   nil = cols * 4
    # @param options [Hash] come in {.blit_rgba}
    # @return [Plane] plane
    # @raise [VisualError] se +ncblit_bgrx+ fallisce, o prima del disegno
    #   come in {.blit_rgba}
    # @raise [PlaneError] se il blitter è :pixel e il piano è in rotazione ({Plane#rotate_cw})
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se il piano è chiuso
    def self.blit_bgrx(data, plane:, rows:, cols:, rowstride: nil, **options)
      buf = Internal.pixel_buffer(data, rows, cols, 4, rowstride)
      blit_buffer(plane, rows, cols, "ncblit_bgrx", options, pixels: buf) { |vopts| FFI.ncblit_bgrx(buf, cols * 4, vopts) }
    end

    # Disegna pixel RGBx su un piano (+ncblit_rgb_loose+): 4 byte per pixel,
    # R, G, B e un byte ignorato, sostituito da alpha.
    #
    # Glifi larghi: come in {.blit_rgba}.
    #
    # @param data [String] pixel, almeno rows * rowstride byte
    # @param plane [Plane] piano su cui disegnare
    # @param rows [Integer] righe, >= 1
    # @param cols [Integer] colonne, >= 1
    # @param rowstride [Integer, nil] byte per riga, multiplo di 4 e >= cols * 4;
    #   nil = cols * 4
    # @param alpha [Integer] alpha dei pixel, 0..255
    # @param options [Hash] come in {.blit_rgba}
    # @return [Plane] plane
    # @raise [VisualError] se +ncblit_rgb_loose+ fallisce, o prima del disegno
    #   come in {.blit_rgba}
    # @raise [PlaneError] se il blitter è :pixel e il piano è in rotazione ({Plane#rotate_cw})
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se il piano è chiuso
    def self.blit_rgb_loose(data, plane:, rows:, cols:, rowstride: nil, alpha: 255, **options)
      Util.uint8!(alpha, "alpha")
      buf = Internal.pixel_buffer(data, rows, cols, 4, rowstride)
      blit_buffer(plane, rows, cols, "ncblit_rgb_loose", options, pixels: buf) do |vopts|
        FFI.ncblit_rgb_loose(buf, cols * 4, vopts, alpha)
      end
    end

    # Disegna pixel RGB compatti su un piano: 3 byte per pixel, R, G, B.
    #
    # Bug di 3.0.18 aggirato: +ncblit_rgb_packed+ legge i pixel con passo di 1
    # byte invece di 3 (visual.c:494) e disegna colori sbagliati. Il wrapper non
    # la usa: crea un visual temporaneo con +ncvisual_from_rgb_packed+, che è
    # corretta, e lo disegna con +ncvisual_blit+.
    #
    # Glifi larghi: come in {.blit_rgba}.
    #
    # @param data [String] pixel, almeno rows * rowstride byte
    # @param plane [Plane] piano su cui disegnare
    # @param rows [Integer] righe, >= 1
    # @param cols [Integer] colonne, >= 1
    # @param rowstride [Integer, nil] byte per riga, multiplo di 3 e >= cols * 3;
    #   nil = cols * 3
    # @param alpha [Integer] alpha dei pixel, 0..255
    # @param options [Hash] come in {.blit_rgba}
    # @return [Plane] plane
    # @raise [VisualError] se il visual temporaneo o +ncvisual_blit+ falliscono;
    #   prima del disegno, come in {#blit}, se +ncvisual_geom+ rifiuta le
    #   opzioni (ICH-769) o se il bitmap :pixel è degenere o, con lo scaling,
    #   più largo del piano (ICH-750)
    # @raise [PlaneError] se il blitter è :pixel e il piano è in rotazione ({Plane#rotate_cw})
    # @raise [TypeError, ArgumentError] se un argomento non è valido
    # @raise [ClosedError] se il piano è chiuso
    def self.blit_rgb_packed(data, plane:, rows:, cols:, rowstride: nil, alpha: 255, **options)
      Guard.run do
        raise TypeError, "plane deve essere Notcurses::Plane, non #{Util.class_name(plane)}" unless Plane === plane

        Util.uint8!(alpha, "alpha")
        buf = Internal.pixel_buffer(data, rows, cols, 3, rowstride)
        blit_buffer(plane, rows, cols, "ncvisual_blit", options, pixels: buf, packed_alpha: alpha) do |vopts, src, ctx|
          FFI.ncvisual_blit(ctx.to_ptr, src, vopts).null? ? -1 : 0
        end
      end
    end

    # @param ctx [Context] contesto proprietario
    # @param ptr [::FFI::Pointer] puntatore restituito dal C
    # @param what [String] nome della funzione C, per il messaggio d'errore
    # @return [Visual] il visual creato; con un blocco, il valore del blocco
    # @raise [VisualError] se ptr è NULL
    def self.wrap(ctx, ptr, what, &block)
      raise VisualError, "#{what} ha restituito NULL" if ptr.null?

      Util.with_resource(new(ptr, ctx), &block)
    end

    # Esegue una ncblit_* sul piano: leny/lenx = l'immagine intera. Il
    # rettangolo del blit si calcola su un ncvisual temporaneo con i byte di
    # pixels: conta solo la sua dimensione, uguale a quella del ncvisual che la
    # ncblit_* crea nel C (blit.c:1463). Il blocco riceve vopts e il ncvisual*
    # temporaneo: {.blit_rgba} e {.blit_rgb_packed} lo disegnano, senza un
    # secondo ncvisual nel C. Il temporaneo non ha un wrapper {Visual}: la sua
    # distruzione non passa da {#close}, vietato nei callback (ICH-736).
    # @param plane [Plane] piano su cui disegnare
    # @param rows [Integer] righe dell'immagine
    # @param cols [Integer] colonne dell'immagine
    # @param what [String] nome della funzione C, per il messaggio d'errore
    # @param options [Hash] come in {.blit_rgba}
    # @param pixels [::FFI::Pointer] rows * cols pixel di 4 byte, R, G, B, A;
    #   di 3 byte, R, G, B, con packed_alpha
    # @param packed_alpha [Integer, nil] alpha dei pixel di 3 byte: il
    #   temporaneo viene da +ncvisual_from_rgb_packed+
    # @return [Plane] plane
    # @raise [TypeError] se plane non è un Plane
    # @raise [VisualError] se la funzione C fallisce
    def self.blit_buffer(plane, rows, cols, what, options, pixels:, packed_alpha: nil)
      Guard.run do
        raise TypeError, "plane deve essere Notcurses::Plane, non #{Util.class_name(plane)}" unless Plane === plane

        ctx = Util.context_of(plane)
        vopts = Internal.options(ctx, plane, **options)
        vopts[:leny] = rows
        vopts[:lenx] = cols
        src = nil
        rc = begin
          # un'eccezione asincrona al ritorno della chiamata C arriva dopo l'assegnazione, dentro il begin: solo la
          # creazione è protetta, il blit resta interrompibile
          Thread.handle_interrupt(Object => :never) do
            src = if packed_alpha
              FFI.ncvisual_from_rgb_packed(pixels, rows, cols * 3, cols, packed_alpha)
            else
              FFI.ncvisual_from_rgba(pixels, rows, cols * 4, cols)
            end
          end
          if src.null?
            raise VisualError, "#{what}: ncvisual_from_#{packed_alpha ? "rgb_packed" : "rgba"} ha restituito NULL"
          end

          # riletto (ICH-765) prima della geometria e del disegno, come in Visual#blit: la coda di Internal.options e
          # il controllo dei glifi larghi possono chiudere plane dopo che Internal.options ne ha salvato l'indirizzo
          vopts[:n] = Util.ptr_of(plane, Plane, "plane")
          Internal.keeping_glyphs_whole(ctx, plane, src, vopts) do
            vopts[:n] = Util.ptr_of(plane, Plane, "plane")
            yield vopts, src, ctx
          end
        ensure
          # nessun metodo C prima della distruzione: un'eccezione asincrona al suo ritorno la salterebbe (ICH-736);
          # ncvisual_destroy(NULL) non fa niente (visual.c:1231-1232)
          FFI.ncvisual_destroy(src) if src
        end
        ctx.raise_callback_errors!
        Util.check!(rc, VisualError, what)
        plane
      end
    end
    private_class_method :wrap, :blit_buffer

    # --- ciclo di vita ---

    # Distrugge il visual (+ncvisual_destroy+). Idempotente. I piani su cui è
    # stato disegnato non cambiano.
    #
    # Durante un metodo che usa il visual (ogni metodo d'istanza, per esempio
    # {#at}, {#rotate}, {#blit} o {#decode}), in un altro thread o interrotto
    # da un gestore +trap+, il visual risulta subito chiuso, e
    # +ncvisual_destroy+ avviene dopo la fine del metodo, anche se il close
    # arriva da un Fiber o da un thread creato dal gestore (ICH-682). Dopo
    # {#decode}, {#decode_loop} e {#stream} avviene al loro ritorno, nel loro
    # thread: le operazioni in corso in altri thread su altri oggetti non la
    # rinviano. Dopo gli altri metodi, e dopo una chiamata che gira dentro
    # un'altra operazione del suo thread (per esempio {#decode} nel blocco di
    # {#stream} di un altro visual), la distruzione va invece in coda: avviene
    # all'uscita dell'ultima operazione del wrapper in corso nel processo,
    # anche se quell'operazione non usa questo visual (ICH-668). Lo stesso
    # vale per un close da un gestore +trap+ che ha interrotto un'operazione
    # del thread corrente che non usa il visual. Un Fiber sospeso dentro un
    # metodo del visual tiene il visual, e il close del contesto, fino alla
    # sua ripresa. Dopo un'eccezione asincrona arrivata prima della
    # distruzione, un close successivo (o il close del contesto) la esegue.
    #
    # @return [nil]
    # @raise [VisualError] dentro un callback chiamato da notcurses nel thread
    #   corrente (per esempio il blocco di {#stream}, mentre il C usa il visual)
    def close
      return nil if @destroyed

      unless @closed
        ctx = @context
        ctx.check_not_in_callback!("Visual#close", VisualError) if ctx.in_callback?
        @closed = true # prima di leggere le operazioni in corso
      end
      return nil unless @in_use.empty? # lo distrugge visual_guard all'uscita

      Guard.running_here? ? Guard.defer(self) : release_native!
      nil
    end
    alias_method :destroy, :close

    # +ncvisual_destroy+, una sola volta: da {#close}, all'uscita di
    # visual_guard o dalla coda di {Guard}. Non fa niente mentre un metodo
    # usa il visual (visual_guard): lo ripete visual_guard alla sua uscita.
    #
    # @api private
    # @return [nil]
    def release_native!
      return nil if @destroyed || !@in_use.empty?

      claim = Object.new
      destroying = false
      begin
        # una sola esecuzione: come in Context#release_native!
        @claims << claim
        return nil unless @claims.first.equal?(claim)

        # prima della chiamata: Ruby consegna un'eccezione asincrona al suo ritorno, a visual già liberato
        @destroyed = destroying = true
        FFI.ncvisual_destroy(@ptr)
      ensure
        @claims.clear if !destroying && @claims.first.equal?(claim) # interrotta prima: un close la ripete
      end
      @context.disown(self)
      nil
    end

    # --- geometria ---

    # Dimensioni dell'immagine in pixel (+ncvisual_geom+ senza contesto).
    #
    # @return [Array(Integer, Integer)] [righe, colonne]
    # @raise [VisualError] se +ncvisual_geom+ fallisce
    # @raise [ClosedError] se il visual è chiuso
    def dims
      Guard.run do
        visual_guard { Internal.pixel_dims(to_ptr) }
      end
    end

    # Geometria che avrebbe {#blit} con le stesse opzioni (+ncvisual_geom+):
    # blitter scelto, dimensioni dopo lo scaling, celle occupate. Non disegna.
    # Con una regione il wrapper la calcola, come {#blit}, sulla copia della
    # regione; pixy, pixx, begy e begx restano quelli del visual. Con plane:
    # senza child: e il blitter :pixel solleva lo stesso VisualError di
    # {#blit} quando il bitmap è degenere o, con lo scaling (scale: :stretch,
    # :scale o :scale_hires), più largo del piano (ICH-750). Senza scaling
    # (scale: :none o :none_hires) un bitmap che non entra nel piano lo
    # rifiuta già +ncvisual_geom+, contando una cella in più con
    # pxoffy/pxoffx (vedi {#blit}): geometry solleva «ncvisual_geom fallita
    # (-1)», {#blit} l'errore della geometria (ICH-769).
    #
    # @param plane [Plane, nil] come in {#blit}
    # @param child [Boolean] come in {#blit}
    # @param begy [Integer] come in {#blit}
    # @param begx [Integer] come in {#blit}
    # @param leny [Integer] come in {#blit}
    # @param lenx [Integer] come in {#blit}
    # @param options [Hash] le altre opzioni di {#blit}
    # @return [Geometry]
    # @raise [VisualError] se +ncvisual_geom+ fallisce (per esempio blitter non
    #   disponibile con no_degrade: true, o senza scaling un bitmap :pixel che
    #   non entra nel piano), o se {#blit} con le stesse opzioni
    #   rifiuterebbe il bitmap :pixel prima del C (ICH-750)
    # @raise [TypeError, ArgumentError] se un'opzione non è valida
    # @raise [ClosedError] se il visual, il piano o il contesto sono chiusi
    def geometry(plane: nil, child: false, begy: 0, begx: 0, leny: 0, lenx: 0, **options)
      Guard.run do
        visual_guard do
          ctx = @context
          vopts = Internal.options(ctx, plane, **options)
          Internal.child!(vopts, plane, child)
          geom = FFI::NcVgeom.new
          rc = with_region(to_ptr, begy, begx, leny, lenx) do |src, original|
            # riletto (ICH-765): la coda di Internal.options e il ritaglio della regione possono chiudere plane dopo
            # che Internal.options ne ha salvato l'indirizzo; il puntatore del piano si legge con i metodi del wrapper
            # (ICH-789)
            vopts[:n] = Util.ptr_of(plane, Plane, "plane") if plane
            r = FFI.ncvisual_geom(ctx.to_ptr, src, vopts, geom)
            geom[:pixy], geom[:pixx], geom[:begy], geom[:begx] = original if original
            r
          end
          Util.check!(rc, VisualError, "ncvisual_geom")
          # lo stesso rifiuto di blit su un piano esistente (ICH-750)
          if geom[:blitter] == FFI::NCBLIT_PIXEL && plane && !child
            Internal.check_pixel_fit!(geom, FFI.ncplane_dim_x(Util.ptr_of(plane, Plane, "plane")))
          end
          Geometry.new(geom)
        end
      end
    end

    # --- frame ---

    # Decodifica il frame successivo (+ncvisual_decode+): i pixel del visual
    # diventano quelli del nuovo frame. {.from_file} ha già decodificato il
    # primo; un'immagine ha un solo frame.
    #
    # Thread: la chiamata C legge il file senza il GVL, come in {.from_file}:
    # gli altri thread Ruby girano, ma non devono usare lo stesso contesto
    # finché la chiamata non torna. La chiamata C usa solo il visual: un close
    # del contesto durante la chiamata (da un altro thread, dall'hook at_exit o
    # alla fine del blocco di {Context.open}) ferma subito notcurses; un close
    # del contesto o del visual lascia il visual in uso fino al ritorno della
    # chiamata, che lo distrugge. Dentro un'altra operazione del wrapper nello
    # stesso thread (per esempio da un gestore +trap+ che ha interrotto
    # {#rotate} o {#blit}) la distruzione avviene invece all'uscita
    # dell'operazione più esterna, che usa ancora il visual (ICH-668). La
    # chiamata in corso finisce, la successiva solleva ClosedError. Il close
    # non interrompe la chiamata C: una lettura
    # bloccata (per esempio da una FIFO) tiene il visual fino al suo ritorno,
    # e all'uscita del processo Ruby attende il thread.
    #
    # Fine del media (ICH-748): il visual conserva l'ultimo frame. {#at} lo
    # legge, e {#blit}, {#create_plane}, {#resize} e {#stream} lo disegnano.
    # A fine media il C svuota il frame di ffmpeg, e un disegno farebbe
    # abortire il processo in libswscale: il wrapper rimette valido il frame
    # con una copia dei pixel (+ncvisual_resize_noninterpolative+ alle stesse
    # misure) subito prima della prima di quelle chiamate. La copia avviene
    # una volta: circa 6 ms per un frame 1920x1080 e 25 ms per un 3840x2160
    # (Ruby 4.0.7, misura del 2026-12-15). Durante {#rotate} dello stesso
    # visual (da un gestore +trap+) quelle chiamate sollevano invece
    # VisualError: la copia riallocherebbe il buffer che rotate scrive.
    #
    # Pixel del decoder (ICH-763). Con un file che ffmpeg dà già in RGBA
    # (rawvideo rgba, PNG e APNG rgba, QOI, TIFF e PAM rgba, HAP, DXV) i pixel
    # del visual sono il buffer del decoder, e con rawvideo il C lo libera
    # alla decodifica successiva, anche quando questa arriva alla fine o
    # fallisce. Per questi formati il wrapper copia i pixel nel visual prima
    # di ogni decodifica, tenendo il GVL: 3,3 ms per un frame 1920x1080 e
    # 12,5 ms per un 3840x2160 (Ruby 4.0.7, misura del 2026-12-17); gli altri
    # formati non hanno la copia. Così, dopo la fine o dopo un errore di
    # decodifica, {#at} e {#blit} leggono l'ultimo frame decodificato. Con una
    # versione di notcurses diversa dalla 3.0.18 il wrapper non legge i campi
    # privati e non copia: lì, con rawvideo rgba, {#at} e {#blit} dopo la fine
    # leggono memoria liberata.
    #
    # Limiti. Un gestore +trap+ che porta lo stesso visual alla fine fra la
    # copia del frame di ICH-748 e la chiamata C che disegna (poche istruzioni
    # Ruby) fa ancora abortire il processo. Un gestore +trap+ che arriva
    # durante la copia dei pixel del decoder e decodifica lo stesso visual
    # fino all'ultimo frame lascia i pixel al decoder: con rawvideo rgba,
    # dopo la fine, {#at} e {#blit} leggono memoria liberata. Un gestore
    # +trap+ che durante una delle due copie ridimensiona o ruota lo stesso
    # visual perde il suo cambio: la copia usa le misure lette prima del
    # gestore e riporta il visual a quelle misure, con i pixel stirati.
    #
    # @return [Boolean] true se c'è un nuovo frame, false a fine stream (il
    #   visual conserva l'ultimo frame; il C restituisce 1, che non è un errore)
    # @raise [VisualError] se il visual non viene da un file, se la
    #   decodifica o la copia dei pixel del decoder falliscono, o durante
    #   {#rotate} dello stesso visual (da un gestore +trap+ o da un callback)
    # @raise [ClosedError] se il visual è chiuso
    def decode
      visual_guard do
        reshape_free!("Visual#decode")
        ptr = to_ptr
        # prima del segno: un gestore trap che disegna durante la copia trova il frame valido e non toglie il segno
        own_pixels!(ptr, "Visual#decode")
        # prima del C: a fine media il C svuota il frame (refresh_frame!); senza un file il C non lo tocca (ffmpeg.c:310)
        mark = @frame_spent = Object.new if @file
        rc = FFI.ncvisual_decode(ptr)
        raise VisualError, "ncvisual_decode fallita (il visual non viene da un file?)" if rc.negative?

        frame_restored(mark) if rc.zero?
        rc.zero?
      end
    end

    # Come {#decode}, ma a fine stream riparte dal primo frame
    # (+ncvisual_decode_loop+). Come {#decode}, la chiamata C legge il file
    # senza il GVL: gli altri thread Ruby girano, ma non devono usare lo stesso
    # contesto finché la chiamata non torna. Un close del visual o del
    # contesto durante la chiamata si comporta come in {#decode}.
    #
    # Dopo il riavvolgimento il primo {#blit}, {#create_plane}, {#resize} o
    # {#stream} rifà la copia del frame descritta in {#decode} (ICH-748): il C
    # non controlla che il primo frame sia arrivato. La copia azzera la durata
    # del frame, quindi uno {#stream} subito dopo mostra il primo frame senza
    # attesa.
    #
    # Pixel del decoder (ICH-763): come {#decode}, prima di ogni chiamata il
    # wrapper copia i pixel che appartengono al decoder. A fine media il C
    # riavvolge e li sostituisce nella stessa chiamata; la copia serve quando
    # la decodifica o il riavvolgimento falliscono: {#at} e {#blit} leggono
    # allora l'ultimo frame decodificato.
    #
    # @return [Boolean] true se c'è il frame successivo, false se è ripartito
    #   dall'inizio (il visual contiene il primo frame)
    # @raise [VisualError] se il visual non viene da un file, se la
    #   decodifica, il riavvolgimento o la copia dei pixel del decoder
    #   falliscono, o durante {#rotate} dello stesso visual (da un gestore
    #   +trap+ o da un callback)
    # @raise [ClosedError] se il visual è chiuso
    def decode_loop
      visual_guard do
        reshape_free!("Visual#decode_loop")
        ptr = to_ptr
        own_pixels!(ptr, "Visual#decode_loop")
        mark = @frame_spent = Object.new if @file
        rc = FFI.ncvisual_decode_loop(ptr)
        raise VisualError, "ncvisual_decode_loop fallita (il visual non viene da un file?)" if rc.negative?

        # dopo il riavvolgimento (1) il C controlla solo l'errore della seconda decodifica, non la fine
        # (ffmpeg.c:568-572): il segno resta
        frame_restored(mark) if rc.zero?
        rc.zero?
      end
    end

    # --- trasformazioni ---

    # Ruota il visual, come +ncvisual_rotate+; le dimensioni si adattano
    # all'immagine ruotata: contano solo i pixel con RGBA diverso da 0, e si
    # tagliano i bordi di pixel con i quattro byte a 0 (un pixel trasparente
    # con un colore, alpha 0 e RGB diverso da 0, conta). notcurses garantisce
    # solo ±π/2. Quattro rotazioni di π/2 ridanno l'immagine di partenza solo
    # se non ha bordi di pixel a 0: la prima rotazione li taglia, e le
    # successive ruotano l'immagine ritagliata.
    #
    # Bug di 3.0.18 aggirati: +ncvisual_rotate+ perde la prima riga e la prima
    # colonna di pixel a qualsiasi angolo, anche 0 (visual.c:746 confronta con
    # +>+ invece di +>=+), e le immagini di una sola riga o colonna diventano
    # trasparenti. Con bordi trasparenti diversi sui lati perde anche pixel
    # opachi: ruota il riquadro dei pixel opachi attorno al suo centro e i
    # pixel attorno al centro dell'immagine (visual.c:658-705). Il wrapper non
    # lo chiama: ripete in Ruby l'algoritmo del C con il confronto corretto e
    # con il riquadro ruotato attorno al centro dell'immagine. Ai multipli di
    # π/2 nessun pixel opaco si perde; agli altri angoli più pixel possono
    # finire nella stessa posizione e sovrapporsi, come nel C. Le dimensioni
    # seguono il riquadro vero dei pixel diversi da 0:
    # +ncvisual_bounding_box+ del C (visual.c:537-628)
    # a volte lo calcola più stretto (due pixel sulla diagonale di un 2x2 danno
    # una sola colonna), e in quei casi le dimensioni sono diverse da quelle
    # del C. Il wrapper porta il visual alle dimensioni nuove con
    # +ncvisual_resize_noninterpolative+ e scrive i pixel ruotati.
    #
    # Con notcurses 3.0.18 il wrapper legge e scrive i pixel in blocco, dai campi
    # privati del visual: circa 0,2 s per un'immagine 1024x1024 (0,9 s con una
    # chiamata C per pixel). Durante la rotazione {#resize},
    # {#resize_noninterpolative}, {#rotate}, {#decode}, {#decode_loop} e
    # {#stream} sullo stesso visual (da un gestore +trap+ o da un callback)
    # sollevano VisualError: riallocherebbero il buffer che il wrapper sta
    # scrivendo. Con un'altra versione di notcurses il wrapper usa
    # +ncvisual_at_yx+ e +ncvisual_set_yx+, una chiamata C per pixel. Il costo è
    # proporzionale all'area. Un'eccezione asincrona (per esempio
    # +Thread#raise+) arriva dopo la scrittura dei pixel: il visual è tutto
    # ruotato o com'era.
    #
    # @param radians [Numeric] angolo; positivo = senso antiorario
    # @return [self]
    # @raise [VisualError] se la rotazione fallisce (per esempio nessun pixel
    #   opaco), o se il visual è già in rotazione (un gestore +trap+ o un
    #   callback durante {#rotate})
    # @raise [TypeError, ArgumentError] se radians non è un numero finito
    # @raise [ClosedError] se il visual è chiuso
    def rotate(radians)
      Guard.run do
        visual_guard do
          to_ptr # visual chiuso: ClosedError prima degli errori su radians (ICH-789)
          rads = Util.float!(radians, "radians")
          ptr = to_ptr # riletto dopo il to_f dell'utente: il puntatore usato dal C (ICH-789)
          reshaping do
            rows, cols = Internal.pixel_dims(ptr)
            bulk = Internal.buffer(ptr, rows, cols)
            bytes = bulk ? Internal.read_buffer(bulk, rows, cols) : Internal.read_pixels(ptr, rows, cols)
            rotated = Internal.rotate_pixels(bytes, rows, cols, rads)
            raise VisualError, "ncvisual_rotate fallita (nessun pixel opaco?)" if rotated.nil?

            data, new_rows, new_cols = rotated
            Internal.dims!(new_rows, new_cols)
            # resize e scrittura senza eccezioni asincrone in mezzo: il visual è tutto ruotato o tutto com'era
            Thread.handle_interrupt(Object => :never) do
              Util.check!(FFI.ncvisual_resize_noninterpolative(ptr, new_rows, new_cols), VisualError,
                "ncvisual_resize_noninterpolative(#{new_rows}, #{new_cols})")
              bulk &&= Internal.buffer(ptr, new_rows, new_cols)
              bulk ? Internal.write_buffer(bulk, data, new_rows, new_cols) : Internal.write_pixels(ptr, data, new_cols)
            end
          end
          self
        end
      end
    end

    # Ridimensiona l'immagine con interpolazione (+ncvisual_resize+; senza
    # ffmpeg come {#resize_noninterpolative}). Dopo la fine del media
    # ridimensiona l'ultimo frame (vedi {#decode}).
    #
    # @param rows [Integer] nuove righe in pixel, >= 1
    # @param cols [Integer] nuove colonne in pixel, >= 1
    # @return [self]
    # @raise [VisualError] se il resize fallisce (anche la copia dell'ultimo
    #   frame dopo la fine del media), o durante {#rotate} dello stesso visual
    #   (da un gestore +trap+ o da un callback)
    # @raise [TypeError, ArgumentError] se rows o cols non sono validi
    # @raise [ClosedError] se il visual è chiuso
    def resize(rows, cols)
      Guard.run do
        visual_guard do
          reshape_free!("Visual#resize")
          Internal.dims!(rows, cols)
          ptr = to_ptr
          refresh_frame!(ptr, "Visual#resize")
          Util.check!(FFI.ncvisual_resize(ptr, rows, cols), VisualError, "ncvisual_resize(#{rows}, #{cols})")
          self
        end
      end
    end

    # Ridimensiona l'immagine senza interpolazione, senza colori nuovi
    # (+ncvisual_resize_noninterpolative+). Il wrapper rifiuta 0 righe o
    # colonne, che il C di 3.0.18 accetta producendo un visual vuoto.
    #
    # @param rows [Integer] nuove righe in pixel, >= 1
    # @param cols [Integer] nuove colonne in pixel, >= 1
    # @return [self]
    # @raise [VisualError] se il resize fallisce, o durante {#rotate} dello
    #   stesso visual (da un gestore +trap+ o da un callback)
    # @raise [TypeError, ArgumentError] se rows o cols non sono validi
    # @raise [ClosedError] se il visual è chiuso
    def resize_noninterpolative(rows, cols)
      Guard.run do
        visual_guard do
          reshape_free!("Visual#resize_noninterpolative")
          Internal.dims!(rows, cols)
          rc = FFI.ncvisual_resize_noninterpolative(to_ptr, rows, cols)
          Util.check!(rc, VisualError, "ncvisual_resize_noninterpolative(#{rows}, #{cols})")
          self
        end
      end
    end

    # Riempimento a macchia d'olio (+ncvisual_polyfill_yx+): il pixel (y, x) e
    # quelli collegati (in 4 direzioni) che hanno il suo stesso valore
    # diventano pixel.
    #
    # @param y [Integer] riga, 0...righe
    # @param x [Integer] colonna, 0...colonne
    # @param pixel [Pixel, Integer] nuovo valore (Integer: il valore a 32 bit di {Pixel})
    # @return [Integer] pixel cambiati (0 se (y, x) vale già pixel)
    # @raise [VisualError] se il riempimento fallisce (memoria)
    # @raise [TypeError, ArgumentError] se un argomento non è valido o (y, x) è
    #   fuori dal visual
    # @raise [ClosedError] se il visual è chiuso
    def polyfill(y, x, pixel)
      Guard.run do
        visual_guard do
          value = Internal.pixel_value(pixel)
          ptr = point!(y, x) { to_ptr }
          Util.check!(FFI.ncvisual_polyfill_yx(ptr, y, x, value), VisualError, "ncvisual_polyfill_yx")
        end
      end
    end

    # Pixel in (y, x) (+ncvisual_at_yx+).
    #
    # @param y [Integer] riga, 0...righe
    # @param x [Integer] colonna, 0...colonne
    # @return [Pixel]
    # @raise [TypeError, ArgumentError] se un argomento non è valido o (y, x) è
    #   fuori dal visual
    # @raise [VisualError] se +ncvisual_at_yx+ fallisce
    # @raise [ClosedError] se il visual è chiuso
    def at(y, x)
      Guard.run do
        visual_guard do
          ptr = point!(y, x) { to_ptr }
          out = ::FFI::MemoryPointer.new(:uint32)
          Util.check!(FFI.ncvisual_at_yx(ptr, y, x, out), VisualError, "ncvisual_at_yx")
          Pixel.new(value: out.read_uint32)
        end
      end
    end

    # Cambia il pixel in (y, x) (+ncvisual_set_yx+).
    #
    # @param y [Integer] riga, 0...righe
    # @param x [Integer] colonna, 0...colonne
    # @param pixel [Pixel, Integer] nuovo valore (Integer: il valore a 32 bit di {Pixel})
    # @return [self]
    # @raise [TypeError, ArgumentError] se un argomento non è valido o (y, x) è
    #   fuori dal visual
    # @raise [VisualError] se +ncvisual_set_yx+ fallisce
    # @raise [ClosedError] se il visual è chiuso
    def set(y, x, pixel)
      Guard.run do
        visual_guard do
          value = Internal.pixel_value(pixel)
          ptr = point!(y, x) { to_ptr }
          Util.check!(FFI.ncvisual_set_yx(ptr, y, x, value), VisualError, "ncvisual_set_yx")
          self
        end
      end
    end

    # --- disegno ---

    # Disegna il visual (+ncvisual_blit+). Destinazione:
    # - plane: nil: un piano nuovo, radice di una nuova pila (che
    #   {Context#render} non disegna: usa {Plane#render_pile});
    # - plane: p: disegna in p, con y e x posizione nel piano;
    # - plane: p, child: true: un piano nuovo figlio di p, grande quanto
    #   l'immagine, con y e x posizione nel genitore.
    # Il piano nuovo è del chiamante: chiudilo con {Plane#close}.
    #
    # Dopo la fine del media (un {#decode} che restituisce false, o uno
    # {#stream} arrivato alla fine) disegna l'ultimo frame: la prima volta il
    # wrapper ne fa una copia (vedi {#decode}, ICH-748).
    #
    # Glifi larghi: con plane: p, senza child:, come in {.blit_rgba}. Con un
    # blitter che diventa :pixel (ICH-550) il C non scrive celle: i glifi larghi
    # sotto il bitmap restano interi nel piano, e tornano visibili quando un
    # resize toglie il bitmap. Il C riduce però il piano alle dimensioni del
    # bitmap, dall'origine (visual.c:1127): un glifo largo a cavallo del
    # nuovo bordo destro perde la metà destra, e il wrapper svuota la metà
    # sinistra rimasta (ICH-561), così tolto il bitmap restano due celle vuote
    # e non una metà orfana. Lo fa anche quando il blit solleva dopo aver
    # ridotto il piano (callback di resize di un piano figlio). Con una
    # libreria diversa dalla 3.0.18 il wrapper non legge le celle sotto il
    # bitmap, e la metà sinistra resta.
    #
    # Posizione con :pixel su plane: p, senza child: (ICH-636): il bitmap
    # parte sempre dall'origine del piano, quindi y: e x: numerici devono
    # essere 0 (il C rifiuta gli altri valori, VisualError). Con y: e x:
    # simbolici il piano, ridotto al bitmap, si sposta dentro l'area che
    # occupava prima del blit, senza perdere righe: :top e :left lo lasciano
    # dov'è, :center, :bottom e :right lo spostano come in {Plane#move_rel},
    # e i suoi figli lo seguono. Con scale: :none, se il bitmap ha le stesse
    # dimensioni in celle, la posizione è quella del piano nuovo di
    # child: true dentro p; con sixel il bitmap di child: true si arrotonda a
    # bande di 6 pixel e può essere alto una riga in più di p, e uscire da p
    # in alto, quello del blit su p no (visual.c:187, 377). Per allineare nel
    # genitore di p, usa child: true sul genitore. L'area è quella del momento del blit:
    # dopo un resize che riporta il piano alle dimensioni di prima, un nuovo
    # blit con y: :bottom lo sposta ancora, a partire dalla posizione nuova.
    # Il wrapper sposta il piano dopo la chiamata C: un render da un gestore
    # +trap+ arrivato in mezzo mostra il bitmap ancora nell'origine, e se il
    # gestore solleva il piano resta lì. Con un blit fallito il piano non si
    # sposta. Un move del piano fatto durante il blit da un callback di
    # resize di un figlio vale solo sugli assi non simbolici: sugli altri
    # vale l'area di prima del blit.
    #
    # Larghezza con :pixel su plane: p, senza child: (ICH-750): con lo
    # scaling (scale: :stretch, :scale o :scale_hires) il C parte dalle
    # colonne di p in pixel e ci somma pxoffx, quindi
    # il bitmap può occupare una colonna più di p, e il C non riesce a ridurre
    # p al bitmap (visual.c:353-357, 1127). Il wrapper legge la geometria del
    # C (la stessa di {#geometry}) e, se il bitmap è più largo di p, solleva
    # VisualError prima del C: p resta com'era, compreso il bitmap già
    # disegnato, che il C farebbe sparire. Con pxoffx: 0 il bitmap non supera
    # la larghezza di p, e con sixel nemmeno su un piano più largo della
    # larghezza massima del terminale, dove il C si ferma. Né l'uno né l'altro
    # caso garantisce il blit: lo stesso controllo rifiuta anche un bitmap
    # degenere, che lo scaling riduce a 0 pixel (per esempio un'immagine di
    # 1x1000 pixel con scale: :scale) o con pxoffy/pxoffx più grandi del
    # bitmap (anche con scale: :stretch, se il C riduce l'altezza prima di
    # togliere pxoffy): il C solleverebbe e lascerebbe p in uno stato che fa
    # abortire il processo al close di p. {#geometry} con le stesse opzioni
    # solleva lo stesso errore senza disegnare. Senza scaling (scale: :none o
    # :none_hires) il bitmap non si adatta a p: +ncvisual_geom+ rifiuta un
    # bitmap che occupa più righe o più colonne di p, e conta una riga in più
    # con pxoffy e una colonna in più con pxoffx (visual.c:327-339; per
    # esempio un bitmap di 1x1 pixel con pxoffx: 1 non entra in un piano di
    # 1x1 celle). Il blit dà allora l'errore della geometria (sotto), non
    # quello di ICH-750 sulla larghezza.
    #
    # Opzioni che il C rifiuta già nella geometria (ICH-769): con plane: p,
    # senza child:, il wrapper calcola la geometria prima del disegno, e se
    # +ncvisual_geom+ la rifiuta (per esempio pxoffy/pxoffx con un blitter di
    # celle, un blitter non disponibile con no_degrade: true, :pixel sullo
    # stdplane, o senza scaling un bitmap :pixel che non entra in p) solleva
    # VisualError «ncvisual_geom ha restituito un errore: il visual non si
    # può disegnare nel piano con queste opzioni», senza chiamare
    # +ncvisual_blit+, che rifarebbe lo stesso calcolo e ripeterebbe la riga
    # di log di notcurses (visual.c:1155-1160). p resta com'era. Con
    # plane: nil o child: true il wrapper non calcola la geometria a parte, e
    # gli stessi casi danno «ncvisual_blit ha restituito NULL (...)».
    #
    # Con :pixel, child: true e lo scaling (ICH-751) il piano nuovo può uscire
    # dal genitore: il C parte dalle dimensioni del genitore in pixel, ci somma
    # pxoffy e pxoffx e, con sixel, arrotonda l'altezza in su a bande di 6
    # pixel, senza riportare il piano dentro il genitore (visual.c:150-192,
    # internal.h:827-845). Con y: e x: a 0 o simbolici il figlio può avere
    # fino a 2 righe in più con sixel (1 con Kitty) e una colonna in più con
    # pxoffx, e con y: :bottom o x: :right la sua origine può essere negativa,
    # sopra o a sinistra del genitore. Con y: e x: numerici il C toglie y e x
    # dalle dimensioni del genitore (visual.c:166-174), e con valori negativi
    # il figlio può crescere anche di più; con un genitore più basso di -y
    # righe il confronto senza segno di visual.c:166 parte dall'altezza della
    # pila. Le misure dipendono da scale:, dalle celle e dal protocollo del
    # terminale: per esempio, su un genitore 1x10 con y: -2, x: -2, pxoffy: 15
    # e pxoffx: 5, su celle 8x16 e 24 righe, il figlio è 23x13 con sixel e
    # 29x13 con Kitty con scale: :stretch, 6x13 e 5x13 con scale: :scale.
    # notcurses non taglia un figlio ai bordi del genitore: le righe e le
    # colonne in più coprono quello che c'è intorno. {#geometry} con le stesse
    # opzioni dà le dimensioni del figlio (rcelly e rcellx).
    #
    # Bug di 3.0.18 aggirato: con una regione diversa dall'immagine intera il C
    # ridimensiona dall'inizio dei dati ignorando begy/begx, poi legge oltre il
    # buffer ridimensionato (ffmpeg.c:586); con no_interpolate o senza ffmpeg la
    # regione viene ignorata. Il wrapper copia la regione in un visual
    # temporaneo, pixel per pixel (costo proporzionale all'area), e disegna quello.
    #
    # @param plane [Plane, nil] piano di destinazione, o il genitore con child: true
    # @param child [Boolean] NCVISUAL_OPTION_CHILDPLANE: crea un figlio di plane
    # @param begy [Integer] prima riga della regione, in pixel, >= 0
    # @param begx [Integer] prima colonna della regione, in pixel, >= 0
    # @param leny [Integer] righe della regione, 0 = fino al bordo
    # @param lenx [Integer] colonne della regione, 0 = fino al bordo
    # @param options [Hash] le opzioni seguenti
    # @option options [Integer, Symbol] :y (0) riga, oppure :top, :center,
    #   :bottom (NCVISUAL_OPTION_VERALIGNED; richiede plane:); con :pixel su
    #   plane: p sposta il piano (vedi sopra)
    # @option options [Integer, Symbol] :x (0) colonna, oppure :left, :center,
    #   :right (NCVISUAL_OPTION_HORALIGNED; richiede plane:); con :pixel su
    #   plane: p sposta il piano (vedi sopra)
    # @option options [Symbol] :scale (:none) :none, :scale, :stretch,
    #   :none_hires, :scale_hires
    # @option options [Symbol] :blitter (:default) :default, :ascii, :half,
    #   :quad, :sextant, :octant, :braille, :pixel; :four_by_one e
    #   :eight_by_one (solo per i plot) sollevano ArgumentError
    # @option options [Integer] :pxoffy (0) offset verticale in pixel nella
    #   prima cella (solo :pixel)
    # @option options [Integer] :pxoffx (0) offset orizzontale in pixel nella
    #   prima cella (solo :pixel)
    # @option options [Boolean] :no_degrade (false) NCVISUAL_OPTION_NODEGRADE:
    #   errore invece di ripiegare su un blitter più semplice
    # @option options [Boolean] :blend (false) NCVISUAL_OPTION_BLEND: colori in
    #   NCALPHA_BLEND
    # @option options [Boolean] :no_interpolate (false)
    #   NCVISUAL_OPTION_NOINTERPOLATE: scaling senza interpolazione
    # @option options [Integer, nil] :transcolor (nil) colore 0xRRGGBB da
    #   rendere trasparente (NCVISUAL_OPTION_ADDALPHA)
    # @return [Plane] plane, oppure il piano nuovo
    # @raise [VisualError] se +ncvisual_blit+ restituisce NULL (con plane: nil
    #   o child: true il messaggio suggerisce le cause: blitter non
    #   disponibile con no_degrade: true, pxoffy/pxoffx con un blitter di
    #   celle, con child: true un bitmap :pixel senza scaling più grande di
    #   plane, ...; con plane: senza child: quelle cause danno l'errore della
    #   geometria, e il messaggio non ha consigli); prima del disegno, con
    #   plane: senza child:, se +ncvisual_geom+ rifiuta le opzioni (ICH-769,
    #   vedi sopra), o se il bitmap :pixel è più largo del piano con lo
    #   scaling, o degenere (ICH-750, vedi sopra); dopo la fine del media,
    #   se la copia dell'ultimo frame fallisce o durante {#rotate} dello stesso
    #   visual (da un gestore +trap+)
    # @raise [PlaneError] se il blitter è :pixel e plane è in rotazione
    #   ({Plane#rotate_cw}, da un callback di resize o da un gestore +trap+):
    #   il blit ridurrebbe il piano durante la copia delle celle. Non vale con
    #   child: true, che disegna in un piano nuovo (ICH-681)
    # @raise [Exception] l'eccezione di un callback Ruby di resize (il blitter
    #   :pixel ridimensiona il piano)
    # @raise [TypeError, ArgumentError] se un'opzione non è valida (anche una
    #   regione fuori dal visual, child: true o y:/x: simbolici senza plane:)
    # @raise [ClosedError] se il visual, il piano o il contesto sono chiusi
    def blit(plane: nil, child: false, begy: 0, begx: 0, leny: 0, lenx: 0, **options)
      Guard.run do
        visual_guard do
          ctx = @context
          vopts = Internal.options(ctx, plane, **options)
          Internal.child!(vopts, plane, child)
          created = NilClass === plane || child
          ptr = with_region(to_ptr, begy, begx, leny, lenx) do |src, original|
            # riletto (ICH-765), come in geometry, prima della geometria di Internal.keeping_glyphs_whole; e di nuovo
            # prima del disegno, dopo il controllo dei glifi larghi, che esegue altro codice Ruby
            vopts[:n] = Util.ptr_of(plane, Plane, "plane") if plane
            draw = lambda do
              vopts[:n] = Util.ptr_of(plane, Plane, "plane") if plane
              refresh_frame!(src, "Visual#blit") unless original # la copia di una regione ha un frame suo
              FFI.ncvisual_blit(ctx.to_ptr, src, vopts)
            end
            created ? draw.call : Internal.keeping_glyphs_whole(ctx, plane, src, vopts, &draw)
          end
          if ptr.null?
            ctx.planes_destroyed! if created # il C distrugge il piano che aveva creato
            ctx.raise_callback_errors!
            # con plane: senza child: una geometria rifiutata solleva già in Internal.keeping_glyphs_whole (ICH-769),
            # e i consigli, tutti errori della geometria, non c'entrano
            raise VisualError, "ncvisual_blit ha restituito NULL" unless created

            raise VisualError, "ncvisual_blit ha restituito NULL (blitter non disponibile con no_degrade? " \
                               "pxoffy/pxoffx con un blitter di celle? con child: true, un bitmap :pixel senza " \
                               "scaling più grande del genitore?)"
          end
          result = created ? Plane.new(ptr, owned: true, context: ctx) : plane
          ctx.raise_callback_errors!
          result
        end
      end
    end

    # Crea un piano e ci disegna il visual (+ncvisualplane_create+): come
    # {Plane#create_child} sul genitore (o {Context#create_pile} senza parent:)
    # seguito da {#blit} nel piano nuovo, che viene distrutto se il blit
    # fallisce. L'immagine parte dall'angolo del piano. Il piano è del chiamante.
    # Dopo la fine del media disegna l'ultimo frame, come {#blit}. Con :pixel
    # il bitmap passa dal controllo di {#blit} su un piano esistente: con lo
    # scaling (scale: :stretch, :scale o :scale_hires) un bitmap che con
    # pxoffx occupa più colonne del piano, o un bitmap degenere, viene
    # rifiutato prima del blit con lo stesso errore di {#blit}, e il piano
    # nuovo viene distrutto (ICH-764). Senza scaling (scale: :none o
    # :none_hires) un bitmap che non entra nel piano, contando una riga in più
    # con pxoffy e una colonna in più con pxoffx, lo rifiuta già
    # +ncvisual_geom+, con un altro messaggio (vedi {#blit}).
    #
    # @param rows [Integer, nil] righe del piano, >= 1 (omesso con margins:)
    # @param cols [Integer, nil] colonne del piano, >= 1 (omesso con margins:)
    # @param parent [Plane, nil] genitore; nil = radice di una nuova pila
    # @param y [Integer, Symbol] riga del piano; simboli come in
    #   {Plane#create_child}, solo con parent:
    # @param x [Integer, Symbol] colonna del piano; simboli solo con parent:
    # @param margins [Array(Integer, Integer, Integer, Integer), nil] come in
    #   {Plane#create_child}; senza parent: come in {Context#create_pile}
    # @param name [String, nil] nome del piano
    # @param fixed [Boolean] come in {Plane#create_child}
    # @param autogrow [Boolean] come in {Plane#create_child}
    # @param vscroll [Boolean] come in {Plane#create_child}
    # @param resize [Symbol, #call, nil] callback di resize, come in {Plane#create_child}
    # @param begy [Integer] regione, come in {#blit}
    # @param begx [Integer] regione, come in {#blit}
    # @param leny [Integer] regione, come in {#blit}
    # @param lenx [Integer] regione, come in {#blit}
    # @param options [Hash] scale:, blitter:, pxoffy:, pxoffx:, no_degrade:,
    #   blend:, no_interpolate:, transcolor:, come in {#blit}
    # @yieldparam plane [Plane] (facoltativo) il piano, distrutto alla fine del blocco
    # @return [Plane] il piano; con un blocco, il valore del blocco
    # @raise [VisualError] se la creazione del piano o il blit falliscono;
    #   prima del blit, con :pixel, se il bitmap è degenere o, con lo
    #   scaling, occupa più colonne del piano (ICH-750, come in {#blit}); se
    #   +ncvisual_geom+ fallisce (per esempio, senza scaling, un bitmap :pixel
    #   che non entra nel piano); dopo la fine del media, come in {#blit}
    # @raise [Exception] l'eccezione di un callback Ruby di resize
    # @raise [TypeError, ArgumentError] se un'opzione non è valida, o con più di
    #   2^31 - 1 celle, come in {Plane#create_child}
    # @raise [ClosedError] se il visual, parent o il contesto sono chiusi
    def create_plane(rows: nil, cols: nil, parent: nil, y: 0, x: 0, margins: nil, name: nil, fixed: false,
      autogrow: false, vscroll: false, resize: nil, begy: 0, begx: 0, leny: 0, lenx: 0,
      **options, &block)
      created = Guard.run do
        visual_guard do
          ctx = @context
          vopts = Internal.options(ctx, parent, **options)
          if NilClass === parent && (Symbol === y || Symbol === x)
            raise ArgumentError, "create_plane: y: e x: simbolici richiedono parent: (una pila non ha un genitore)"
          end

          # un genitore o un contesto chiuso dà ClosedError prima degli errori sulle opzioni, anche se il genitore
          # è stato chiuso dopo Internal.options, che ne ha già letto il puntatore
          parent ? Util.ptr_of(parent, Plane, "plane") : ctx.to_ptr
          opts, keep = Plane.build_options(context: ctx, rows: rows, cols: cols, y: y, x: x,
            margins: margins, name: name, fixed: fixed, autogrow: autogrow,
            vscroll: vscroll, resize: resize)
          failed = nil
          ptr = with_region(to_ptr, begy, begx, leny, lenx) do |src, original|
            # riletto (ICH-762): build_options (resize.respond_to?) e il ritaglio della regione possono chiudere
            # parent dopo Internal.options, che ne ha salvato l'indirizzo
            vopts[:n] = Util.ptr_of(parent, Plane, "plane") if parent
            # i passi di ncvisualplane_create (notcurses.h:3487-3513), con il controllo di Visual#blit su un piano
            # esistente fra la creazione e il blit (ICH-764): dopo un blit :pixel degenere ncplane_destroy libera il
            # TAM con le misure del piano e il processo abortisce (visual.c:1075-1095, internal.h:777-783)
            newn = parent ? FFI.ncplane_create(vopts[:n], opts) : FFI.ncpile_create(ctx.to_ptr, opts)
            if newn.null?
              failed = "il piano non è stato creato (#{parent ? "ncplane_create" : "ncpile_create"} ha restituito NULL)"
              next newn
            end
            drawn = false
            begin
              unless parent || Plane.fit_new_root(ctx, newn, keep[:margins])
                failed = "ncplane_resize_simple fallita: il piano non ha le misure dei margini"
                next ::FFI::Pointer::NULL
              end
              vopts[:n] = newn
              geom = FFI::NcVgeom.new
              if FFI.ncvisual_geom(ctx.to_ptr, src, vopts, geom).negative?
                # ncvisual_blit rifarebbe lo stesso calcolo, fallirebbe e ne ripeterebbe il log (visual.c:1155-1160)
                failed = Internal::GEOMETRY_FAILED
                next ::FFI::Pointer::NULL
              end
              Internal.check_pixel_fit!(geom, FFI.ncplane_dim_x(newn)) if geom[:blitter] == FFI::NCBLIT_PIXEL
              refresh_frame!(src, "Visual#create_plane") unless original # l'ultimo passo Ruby prima del C
              result = FFI.ncvisual_blit(ctx.to_ptr, src, vopts)
              drawn = !result.null?
              result
            ensure
              # senza un blit riuscito il piano non arriva al chiamante: il distruttore è la prima chiamata, perché
              # un'eccezione asincrona al ritorno di un'altra chiamata lo salterebbe
              unless drawn
                FFI.ncplane_destroy(newn)
                ctx.planes_destroyed!
              end
            end
          end
          if ptr.null?
            ctx.raise_callback_errors!
            raise VisualError, failed || "ncvisual_blit ha restituito NULL"
          end
          plane = Plane.new(ptr, owned: true, context: ctx)
          plane.adopt_options!(keep)
          ctx.raise_callback_errors!
          plane
        end
      end
      Util.with_resource(created, &block)
    end

    # Piano con il sottotitolo del frame corrente (+ncvisual_subtitle_plane+),
    # figlio di parent. Ha senso per un video con sottotitoli, dopo {#decode}.
    # Il piano è del chiamante.
    #
    # @param parent [Plane]
    # @return [Plane, nil] il piano, o nil se nel frame corrente non c'è un sottotitolo
    # @raise [TypeError, ArgumentError] se parent non è un Plane del contesto
    # @raise [ClosedError] se il visual o parent sono chiusi
    def subtitle_plane(parent)
      Guard.run do
        visual_guard do
          raise TypeError, "parent deve essere Notcurses::Plane, non #{Util.class_name(parent)}" unless Plane === parent
          raise ArgumentError, "parent appartiene a un altro contesto" unless Util.context_of(parent).equal?(@context)

          parent_ptr = Util.ptr_of(parent, Plane, "plane")
          ptr = FFI.ncvisual_subtitle_plane(parent_ptr, to_ptr)
          ptr.null? ? nil : Plane.new(ptr, owned: true, context: @context)
        end
      end
    end

    # Riproduce il video dal frame corrente alla fine (+ncvisual_stream+):
    # disegna ogni frame come {#blit} e poi chiama il blocco. Bloccante.
    #
    # Dopo la fine del media (anche dopo uno stream arrivato alla fine)
    # disegna l'ultimo frame una volta, chiama il blocco una volta, con
    # l'istante d'inizio dello stream, e restituisce true, o false se il
    # blocco restituisce :stop (vedi {#decode}, ICH-748). Nel blocco, e nei
    # callback di resize che il C chiama mentre disegna il frame, il frame è
    # valido: {#blit} e {#create_plane} dello stesso visual non ne fanno una
    # copia. Dopo uno stream fermato dal blocco, anche con un'eccezione, o
    # da un'eccezione di un callback di resize, uno stream nuovo riparte dal
    # frame corrente con i suoi tempi.
    #
    # Senza blocco fa il lavoro dello streamer di notcurses
    # (+ncvisual_simple_streamer+): render del contesto dopo ogni frame e
    # attesa fino all'istante del frame successivo; il render mostra solo la
    # pila dello stdplane, quindi passa un piano di quella pila. Con il blocco,
    # render e attesa sono compito del blocco.
    #
    # Piano: con plane: nil notcurses crea al primo frame una nuova pila e la
    # distrugge alla fine; con plane: p disegna in p, cancellandolo prima di
    # ogni frame. child: e le regioni non sono ammessi: in 3.0.18 child: true
    # crea un piano nuovo a ogni frame e li lascia tutti tranne l'ultimo
    # (ffmpeg.c:528), e la regione ha il bug descritto in {#blit}.
    #
    # Il blocco riceve il piano del frame e l'istante in cui mostrarlo, in
    # secondi di Process::CLOCK_MONOTONIC. Per fermare lo stream restituisce
    # :stop (anche con next :stop); break, return e throw non possono uscire
    # attraverso i frame C di notcurses: diventano una LocalJumpError, che
    # ferma lo stream come un'eccezione. Dentro il blocco non si possono
    # distruggere piani né chiudere visual. Un'eccezione del blocco ferma lo
    # stream ed esce da questo metodo.
    #
    # Thread: il blocco gira sul thread chiamante. La chiamata C rilascia il
    # GVL (decodifica e disegno; senza blocco anche l'attesa fra i frame) e lo
    # riprende per il blocco: durante lo stream gli altri thread Ruby girano,
    # ma non devono usare lo stesso contesto finché lo stream non torna. Un
    # close del visual o del contesto durante lo stream (da un altro thread,
    # dall'hook at_exit o da un gestore +trap+) ferma lo stream al frame
    # successivo, che non viene disegnato, e stream solleva ClosedError; la
    # chiusura fisica avviene al ritorno, nel thread dello stream, oppure,
    # se lo stream gira dentro un'altra operazione del wrapper nello stesso
    # thread (per esempio da un gestore +trap+ che ha interrotto {#rotate}),
    # all'uscita dell'operazione più esterna (ICH-668). Se il
    # processo esce prima di quel frame, il terminale può restare non
    # ripristinato.
    #
    # Pixel del decoder (ICH-763): come in {#decode}, per i formati che ffmpeg
    # dà già in RGBA il wrapper copia i pixel nel visual dopo ogni blocco che
    # non ferma lo stream, prima che il C decodifichi il frame successivo,
    # tenendo il GVL. La copia si somma al tempo di ogni frame (3,3 ms per
    # 1920x1080, 12,5 ms per 3840x2160). Dopo uno stream arrivato alla fine,
    # {#at} e {#blit} leggono l'ultimo frame.
    #
    # Fiber: il blocco gira dentro la chiamata C, che dopo il blocco usa
    # ancora il contesto e il piano (ffmpeg.c:513-548). Un Fiber sospeso nel
    # blocco (per esempio un Enumerator esterno lasciato a metà) tiene quindi
    # lo stream in corso, e il thread risulta ancora dentro un callback: un
    # close del contesto resta in attesa finché il Fiber non riprende, anche
    # all'uscita del processo (il terminale resta non ripristinato, ICH-737),
    # e i metodi vietati nei callback sollevano un
    # errore (per esempio close di questo visual o di un piano). Dopo il close
    # del contesto, riprendere l'Enumerator (+next+) fa finire lo stream: lo
    # stop avviene, e +next+ solleva ClosedError (ICH-541).
    #
    # Con :pixel su plane: e y: o x: simbolici il piano si sposta come in
    # {#blit}, dopo ogni frame e prima del blocco, dentro l'area che occupava
    # prima dello stream (ICH-636). Lo spostamento è relativo a quello del
    # frame precedente: un move del blocco fra due frame resta, mentre un
    # move fatto durante il frame da un callback di resize di un figlio vale
    # solo sugli assi non simbolici, come in {#blit}.
    #
    # Primo frame su plane: p (ICH-750): il C cancella p prima di ogni frame
    # (ffmpeg.c:511-521). Se il primo frame non si può disegnare (geometria
    # che fallisce con qualunque blitter, o un bitmap :pixel più largo di p o
    # degenere, come in {#blit}), stream solleva VisualError prima del C, e p
    # resta com'era. I frame dopo il primo il C li disegna prima di tornare a
    # Ruby: un frame che non entra (per esempio di altre proporzioni con
    # scale: :scale, o dopo un resize di p nel blocco) fa fallire lo stream
    # come prima, con p cancellato e senza il suo bitmap, e un frame degenere
    # lascia p in uno stato che fa abortire il processo al close di p. Senza
    # plane:, con lo scaling e pxoffx, il piano creato al primo frame può
    # essere largo una colonna più del terminale e dal secondo frame il C lo
    # usa come piano esistente: lo stream fallisce dal secondo frame (con
    # Kitty e scale: :stretch; con sixel il bitmap si ferma alla larghezza
    # massima del terminale).
    #
    # @param plane [Plane, nil] piano di destinazione
    # @param timescale [Numeric] moltiplicatore delle durate dei frame, > 0
    #   (0.5 = velocità doppia)
    # @param options [Hash] y:, x:, scale:, blitter:, pxoffy:, pxoffx:,
    #   no_degrade:, blend:, no_interpolate:, transcolor:, come in {#blit}
    # @yieldparam plane [Plane] piano del frame (preso in prestito se l'ha
    #   creato notcurses: valido solo dentro il blocco)
    # @yieldparam deadline [Float] istante del frame, CLOCK_MONOTONIC
    # @yieldreturn [Object] :stop per fermare lo stream
    # @return [Boolean] true se lo stream è arrivato alla fine, false se il
    #   blocco l'ha fermato
    # @raise [VisualError] se il visual non viene da un file (in 3.0.18 il C
    #   andrebbe in crash), se il primo frame non si può disegnare («ncvisual_geom
    #   fallita (-1): il primo frame non si può disegnare nel piano», prima del
    #   C, con plane: ICH-750 e senza ICH-775) o se +ncvisual_stream+ fallisce (anche la copia
    #   dell'ultimo frame dopo la fine del media o dei pixel del decoder), o
    #   durante {#rotate} dello stesso visual (da un gestore +trap+ o da un
    #   callback)
    # @raise [PlaneError] se il blitter è :pixel e il piano è in rotazione
    #   ({Plane#rotate_cw}): all'ingresso, oppure dopo un frame se la rotazione
    #   è cominciata durante lo stream ed è ancora in corso (ICH-681)
    # @raise [TerminalTooSmallError] senza blocco, se il terminale è più piccolo
    #   dei margini del contesto
    # @raise [Exception] l'eccezione sollevata dal blocco o da un callback di resize
    # @raise [TypeError, ArgumentError] se un'opzione non è valida
    # @raise [ClosedError] se il visual, il piano o il contesto sono chiusi,
    #   anche durante lo stream
    def stream(plane: nil, timescale: 1.0, **options, &block)
      Guard.run do
        visual_guard(own_runs: 1) do # la Guard.run di stream non è un'operazione esterna
          to_ptr # visual chiuso: ClosedError prima degli errori su timescale (ICH-789)
          reshape_free!("Visual#stream")
          raise VisualError, "stream: il visual non viene da un file (from_file/open)" unless @file

          scale = Util.float!(timescale, "timescale")
          raise ArgumentError, "timescale = #{scale} deve essere > 0" unless scale.positive?
          ptr = to_ptr # riletto dopo il to_f dell'utente: il puntatore usato dal C (ICH-789)

          ctx = @context
          vopts = Internal.options(ctx, plane, **options)
          geom = FFI::NcVgeom.new
          # riletto (ICH-765): la coda di Internal.options può chiudere plane dopo che ne ha salvato l'indirizzo;
          # il puntatore del piano si legge con i metodi del wrapper (ICH-789)
          vopts[:n] = Util.ptr_of(plane, Plane, "plane") if plane
          # se ncvisual_geom fallisce, fallisce anche il primo ncvisual_blit, prima del resize (visual.c:1155-1160)
          rc = FFI.ncvisual_geom(ctx.to_ptr, ptr, vopts, geom)
          blitter = rc.negative? ? nil : geom[:blitter]
          Internal.stream_not_rotating!(ctx, vopts, blitter)
          # il C cancella il piano prima del primo frame (ffmpeg.c:511-521): un primo frame che fallirà si rifiuta
          # prima, e il piano resta com'era (ICH-750). Anche senza plane:, dove il C ripeterebbe il calcolo e il suo
          # log in ncvisual_geom e ncvisual_blit (ffmpeg.c:519-521, visual.c:1155-1160): n è NULL in tutti e due
          # (ICH-775)
          raise VisualError, "ncvisual_geom fallita (#{rc}): il primo frame non si può disegnare nel piano" unless blitter
          if plane && blitter == FFI::NCBLIT_PIXEL
            Internal.check_pixel_fit!(geom, FFI.ncplane_dim_x(Util.ptr_of(plane, Plane, "plane"))) # riletto (ICH-765)
            realign = stream_aligner(plane, vopts)
          end
          fn = stream_function(ctx, block, realign)
          # riletto di nuovo prima di refresh_frame!, l'ultimo passo Ruby (ICH-765): stream_aligner e stream_function
          # eseguono codice Ruby dopo la geometria. Il C copia le opzioni all'avvio e i frame dopo il primo usano la
          # copia (ffmpeg.c:501); nel blocco i piani non si chiudono
          vopts[:n] = Util.ptr_of(plane, Plane, "plane") if plane
          refresh_frame!(ptr, "Visual#stream") # il segno durante lo stream lo scrive stream_function
          errors = ctx.callback_errors.size
          @stream_depth = ctx.thread_callback_depth # i callback aperti dallo stream sono più profondi
          begin
            rc = FFI.ncvisual_stream(ctx.to_ptr, ptr, scale, fn, vopts, nil)
          ensure
            ctx.planes_destroyed! # il piano creato da notcurses non esiste più
            mark = @stream_mark
            @stream_mark = nil # il segno dello stream resta in @frame_spent; fuori dal C vale come gli altri
          end
          # un errore salvato da un callback ferma lo stream senza un'altra decodifica: il blit fallisce dopo una
          # decodifica riuscita (ffmpeg.c:521-525), o il blocco solleva (544-549). Il frame è valido
          frame_restored(mark) if rc.negative? && ctx.callback_errors.size > errors
          ctx.raise_callback_errors!
          to_ptr # un close arrivato durante lo stream lo ha fermato al frame successivo: ClosedError
          raise VisualError, "ncvisual_stream fallita (#{rc})" if rc.negative?

          rc.zero?
        end
      end
    end

    private

    # Esegue il blocco di {#rotate}, che legge i campi privati del visual e poi
    # scrive nel suo buffer di pixel: fino alla fine del blocco le operazioni
    # che riallocano il buffer (reshape_free!) sollevano VisualError. Un gestore
    # trap gira anche fra la lettura dei campi e la scrittura, e
    # Thread.handle_interrupt non lo rinvia: senza questo rifiuto il wrapper
    # scriverebbe in un buffer liberato.
    def reshaping
      reshape_free!("Visual#rotate")
      begin
        @reshaping = true
        yield
      ensure
        @reshaping = false
      end
    end

    # @raise [VisualError] se {#rotate} dello stesso visual è in corso
    # @raise [ClosedError] se {#rotate} è in corso e il visual è chiuso
    def reshape_free!(name)
      return unless @reshaping

      to_ptr # un visual chiuso durante la rotazione solleva ClosedError, come stream e come fuori dalla rotazione
      raise VisualError, "#{name} durante Visual#rotate dello stesso visual (da un gestore trap o da un callback): " \
                         "il buffer dei pixel è in uso"
    end

    # Rimette valido il frame di ffmpeg, che il C svuota a fine media
    # (ICH-748): avcodec_receive_frame chiama av_frame_unref
    # (avcodec.h:2411-2414) e ffmpeg_decode restituisce 1 con il frame vuoto
    # (ffmpeg.c:325, 350), mentre pixel, misure e rowstride del visual
    # restano. Una chiamata C che legge il frame passerebbe il suo formato (-1)
    # a sws_getCachedContext (ffmpeg.c:595), che fa abortire il processo.
    # +ncvisual_resize_noninterpolative+ alle stesse misure copia i pixel in un
    # buffer del visual (visual.c:998-1011; resize_bitmap copia pixel per pixel,
    # internal.h:1728) e rimette il frame in RGBA con le misure del visual
    # (ffmpeg_details_seed, ffmpeg.c:673-680). decode e decode_loop mettono
    # il segno prima del C, stream all'uscita di ogni blocco che continua
    # (stream_function); il chiamante esegue questo metodo come
    # ultima cosa prima della chiamata C che legge il frame. ptr è il
    # puntatore del visual, letto dal chiamante dentro visual_guard (ICH-682).
    def refresh_frame!(ptr, name)
      mark = @frame_spent
      return unless mark
      # il segno dello stream in corso, dentro un callback aperto dalla sua chiamata C (callback di resize del blit,
      # ffmpeg.c:521): il C ha appena decodificato il frame che disegna, e il segno vale solo per la decodifica dopo
      # il blocco. Non in un callback aperto prima dello stream (lo stream gira nel blocco di un altro stream)
      return if mark.equal?(@stream_mark) && @context.thread_callback_depth > @stream_depth

      copy_pixels!(ptr, name, "l'ultimo frame del media")
      frame_restored(mark)
    end

    # Toglie il segno di {#refresh_frame!} se è ancora mark, quello messo (o
    # letto) dal chiamante prima della chiamata C che ha lasciato il frame
    # valido. Un gestore trap che dopo quella chiamata ha portato il visual
    # alla fine ha messo un segno suo, che resta.
    def frame_restored(mark)
      @frame_spent = false if @frame_spent.equal?(mark)
    end

    # Rende il visual proprietario dei suoi pixel (ICH-763). Con un frame già
    # RGBA force_rgba non copia (ffmpeg.c:241-243): ffmpeg_decode passa a
    # ncvisual_set_data il buffer del frame del decoder, con owned false
    # (ffmpeg.c:370). Con rawvideo quel buffer è il pacchetto, che
    # av_packet_unref libera alla decodifica successiva (ffmpeg.c:350-356)
    # anche quando questa arriva alla fine o fallisce, e i pixel del visual
    # restano appesi. +ncvisual_resize_noninterpolative+ alle stesse misure
    # copia i pixel in un buffer del visual (visual.c:998-1011), che
    # ncvisual_set_data libera quando il frame successivo lo sostituisce
    # (visual-details.h:32-41). Il chiamante la esegue prima della chiamata C
    # che decodifica e prima del segno di refresh_frame!. Senza i campi
    # privati (un'altra versione di notcurses) non copia. ptr è il puntatore
    # del visual, letto dal chiamante dentro visual_guard (ICH-682).
    def own_pixels!(ptr, name)
      return unless Util.private_layouts?
      return if Internals.new(ptr)[:owndata]

      copy_pixels!(ptr, name, "i pixel del decoder")
    end

    # Copia i pixel del visual in un buffer suo, alle stesse misure
    # (+ncvisual_resize_noninterpolative+), per refresh_frame! e own_pixels!.
    # @raise [VisualError] durante {#rotate} dello stesso visual o se la copia
    #   fallisce (il messaggio dice name e purpose)
    def copy_pixels!(ptr, name, purpose)
      reshape_free!(name) # la copia rialloca il buffer che rotate sta scrivendo
      rows, cols = Internal.pixel_dims(ptr)
      Util.check!(FFI.ncvisual_resize_noninterpolative(ptr, rows, cols), VisualError,
        "#{name}: ncvisual_resize_noninterpolative(#{rows}, #{cols}) per #{purpose}")
    end

    # Esegue il blocco come operazione in corso sul visual: ogni metodo
    # d'istanza legge il puntatore solo dentro il blocco (ICH-682). Un
    # {#close} arrivato durante il blocco (da un gestore trap, da un Fiber o da
    # un thread creato dal gestore, o da un altro thread) trova il visual
    # occupato, e il visual viene distrutto all'uscita dell'ultimo blocco in
    # corso. Se il blocco gira dentro un'operazione del thread (la Guard.run
    # del metodo stesso, o un'operazione interrotta da un gestore trap), la
    # distruzione va in coda a {Guard} come in {#close} (ICH-668). own_runs:
    # le Guard.run del chiamante che non contano come operazione esterna
    # ({Guard.running_here?}).
    def visual_guard(own_runs: 0)
      op = Object.new
      begin
        @in_use << op # dentro il begin, con un oggetto unico: l'ensure toglie solo questa operazione
        yield
      ensure
        @in_use.delete(op)
        # un close arrivato durante il blocco; un visual già distrutto non torna in coda
        (Guard.running_here?(own: own_runs) ? Guard.defer(self) : release_native!) if @closed && !@destroyed
      end
    end

    # Trampolino C → Ruby per ncstreamcb: 0 = continua, 1 = fermati, -1 =
    # eccezione (salvata nel contesto e rilanciata da {#stream}). Anche senza
    # blocco: a ogni frame controlla se il visual o il contesto sono stati
    # chiusi durante lo stream, e in quel caso lo ferma.
    # Con :pixel su un piano esistente il C riduce il piano al bitmap a ogni
    # frame e tiene l'origine: dopo il frame (fase :frame) la lambda sposta il
    # piano dentro l'area di prima dello stream, come il blit
    # ({Internal.align_in!}, ICH-636). Dopo il blocco (fase :block_done)
    # ricorda la posizione: un move del blocco fra due frame resta, mentre
    # quello fatto dentro il C da un callback di resize non conta sugli assi
    # simbolici, come nel blit. nil se y: e x: non sono simbolici.
    def stream_aligner(plane, vopts)
      Guard.run do
        aligns = Internal.unalign!(vopts)
        next if aligns.all?(FFI::NCALIGN_UNALIGNED)

        area = Internal.plane_dims(Util.ptr_of(plane, Plane, "plane"))
        last = Internal.plane_yx(Util.ptr_of(plane, Plane, "plane"))
        shift = [0, 0]
        lambda do |phase|
          Guard.run do
            next if Internal.plane_closed?(plane)
            next last = Internal.plane_yx(Util.ptr_of(plane, Plane, "plane")) if phase == :block_done

            moved = Internal.moved_since(plane, last, aligns)
            shift = Internal.align_in!(plane, area, aligns, shift.zip(moved).map(&:sum))
          end
        end
      end
    end

    # realign sposta il piano del frame prima del blocco: anche il frame su
    # cui il blocco ferma lo stream, e quello che il render di
    # default_stream_frame mostra, sono allineati. Un frame scartato per un
    # close del visual non sposta il piano.
    def stream_function(ctx, block, realign)
      box = ctx.callback_errors
      ::FFI::Function.new(:int, %i[pointer pointer pointer pointer]) do |ncv, vopts, tspec, _curry|
        Util.guard(box, -1) do
          ctx.callback_scope do
            next 1 if closed?

            # il C ha appena disegnato questo frame (ffmpeg.c:519-540): fino alla fine del blocco è valido, e un blit
            # del blocco non lo copia. Lo stream fermato qui, anche da un'eccezione, esce senza decodificare
            # (ffmpeg.c:544-549) e lascia il frame valido: una copia cambierebbe i tempi dello stream successivo,
            # perché ffmpeg_details_seed azzera la durata del frame (ffmpeg.c:531, 673-680). Solo il segno dello
            # stream: quello di un decode arrivato alla fine da un callback di resize del blit resta
            frame_restored(@stream_mark)
            realign&.call(:frame)

            deadline = FFI::Timespec.new(tspec)
            at = deadline[:tv_sec] + (deadline[:tv_nsec] / 1e9)
            frame = FFI::NcVisualOptions.new(vopts)
            rc = if block
              (block.call(ctx.plane_for(frame[:n]), at) == :stop) ? 1 : 0
            else
              default_stream_frame(ctx, at)
            end
            realign&.call(:block_done)
            # una rotazione cominciata durante il frame e ancora in corso (un Fiber sospeso nel callback di
            # resize): il frame successivo ridurrebbe il piano. Il C ha già scritto in frame il blitter usato
            # (ffmpeg.c:515-520). Se lo stream si ferma qui il C esce senza altri blit (ffmpeg.c:544-549)
            Internal.stream_not_rotating!(ctx, frame, frame[:blitter]) if rc.zero?
            # lo stream continua: la decodifica dopo il blocco libera i pixel del decoder (ICH-763) e può arrivare
            # alla fine del media (ffmpeg.c:549). ncv è questo visual: il close durante lo stream è rinviato
            if rc.zero?
              own_pixels!(ncv, "Visual#stream")
              @frame_spent = @stream_mark = Object.new
            end
            rc
          end
        end
      end
    end

    # Il lavoro di ncvisual_simple_streamer (visual.c:1244-1263) senza
    # sottotitoli: render del contesto, poi attesa fino all'istante del frame
    # (secondi di CLOCK_MONOTONIC), senza il GVL.
    # @return [Integer] 0, o -1 se il render fallisce
    def default_stream_frame(ctx, at)
      Guard.run do
        ptr = ctx.to_ptr
        ctx.check_margins!
        return -1 unless FFI.notcurses_render(ptr).zero?

        pause = at - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        sleep(pause) if pause.positive?
        0
      end
    end

    # Esegue il blocco con il ncvisual* da disegnare e, se la regione non è
    # l'immagine intera, [righe, colonne, begy, begx] del visual: il ncvisual*
    # è allora una copia temporanea della regione. ptr è il puntatore del
    # visual, letto dal chiamante dentro la sua Guard.run e visual_guard
    # (ICH-682).
    def with_region(ptr, begy, begx, leny, lenx)
      rows, cols = Internal.pixel_dims(ptr)
      Util.uint!(begy, "begy")
      Util.uint!(begx, "begx")
      Util.uint!(leny, "leny")
      Util.uint!(lenx, "lenx")
      raise ArgumentError, "regione da (#{begy}, #{begx}) fuori dal visual #{rows}x#{cols}" if begy >= rows || begx >= cols

      leny = rows - begy if leny.zero?
      lenx = cols - begx if lenx.zero?
      if begy + leny > rows || begx + lenx > cols
        raise ArgumentError, "regione (#{begy}, #{begx}) #{leny}x#{lenx} fuori dal visual #{rows}x#{cols}"
      end
      return yield(ptr, nil) if leny == rows && lenx == cols

      copy = Internal.crop(ptr, begy, begx, leny, lenx)
      begin
        yield copy, [rows, cols, begy, begx]
      ensure
        FFI.ncvisual_destroy(copy)
      end
    end

    # Controlla (y, x) e restituisce il puntatore del visual, che il blocco
    # legge dopo i controlli sugli interi: il chiamante lo esegue dentro
    # visual_guard (ICH-682).
    def point!(y, x)
      Util.uint!(y, "y")
      Util.uint!(x, "x")
      ptr = yield
      rows, cols = Internal.pixel_dims(ptr)
      raise ArgumentError, "(#{y}, #{x}) fuori dal visual #{rows}x#{cols}" unless y < rows && x < cols

      ptr
    end

    # Funzioni interne condivise dai metodi di classe e di istanza.
    #
    # @api private
    module Internal
      module_function

      # Messaggio di VisualError quando ncvisual_geom rifiuta le opzioni prima del disegno ({Visual#create_plane},
      # {keeping_glyphs_whole}, ICH-764 e ICH-769).
      GEOMETRY_FAILED = "ncvisual_geom ha restituito un errore: il visual non si può disegnare nel piano con queste " \
                        "opzioni"

      # Il contesto attivo: in 3.0.18 un ncvisual creato senza contesto va in
      # crash alla distruzione (details NULL, ffmpeg.c:735).
      def context!
        ctx = Notcurses.active_context
        return ctx if Context === ctx && !ctx.closed?

        raise ClosedError, "nessun Notcurses::Context attivo: un Visual si crea solo con un contesto aperto"
      end

      # ncvisual_options da opzioni Ruby; plane resta referenziato dal chiamante.
      def options(ctx, plane, y: 0, x: 0, scale: :none, blitter: :default, pxoffy: 0, pxoffx: 0,
        no_degrade: false, blend: false, no_interpolate: false, transcolor: nil)
        Guard.run do
          vopts = FFI::NcVisualOptions.new
          unless NilClass === plane
            raise TypeError, "plane deve essere Notcurses::Plane, non #{Util.class_name(plane)}" unless Plane === plane
            raise ArgumentError, "plane appartiene a un altro contesto" unless Util.context_of(plane).equal?(ctx)

            vopts[:n] = Util.ptr_of(plane, Plane, "plane")
          end
          vopts[:y], vflag = Plane.position(y, "y", %i[top center bottom], FFI::NCVISUAL_OPTION_VERALIGNED)
          vopts[:x], hflag = Plane.position(x, "x", %i[left center right], FFI::NCVISUAL_OPTION_HORALIGNED)
          raise ArgumentError, "y: e x: simbolici richiedono plane:" if NilClass === plane && (vflag | hflag).positive?

          vopts[:scaling] = Util.scale_value(scale)
          vopts[:blitter] = Util.image_blitter_value(blitter)
          vopts[:pxoffy] = Util.uint!(pxoffy, "pxoffy")
          vopts[:pxoffx] = Util.uint!(pxoffx, "pxoffx")
          flags = vflag | hflag |
            Util.flag(no_degrade, FFI::NCVISUAL_OPTION_NODEGRADE, "no_degrade") |
            Util.flag(blend, FFI::NCVISUAL_OPTION_BLEND, "blend") |
            Util.flag(no_interpolate, FFI::NCVISUAL_OPTION_NOINTERPOLATE, "no_interpolate")
          unless NilClass === transcolor
            vopts[:transcolor] = Util.integer!(transcolor, "transcolor", 0..0xffffff)
            flags |= FFI::NCVISUAL_OPTION_ADDALPHA
          end
          vopts[:flags] = flags
          vopts
        end
      end

      def child!(vopts, plane, child)
        return unless Util.bool!(child, "child")
        raise ArgumentError, "child: true richiede plane: (il genitore del piano nuovo)" if NilClass === plane

        vopts[:flags] |= FFI::NCVISUAL_OPTION_CHILDPLANE
      end

      # Dimensioni [righe, colonne] di un piano sul puntatore dato (ncplane_dim_yx): Visual non chiama dims di un piano
      # ricevuto, che rilegge to_ptr del piano (ICH-789).
      def plane_dims(ptr)
        rows = ::FFI::MemoryPointer.new(:uint)
        cols = ::FFI::MemoryPointer.new(:uint)
        FFI.ncplane_dim_yx(ptr, rows, cols)
        [rows.read_uint, cols.read_uint]
      end

      # Posizione [riga, colonna] di un piano sul puntatore dato (ncplane_yx): come {plane_dims} (ICH-789).
      def plane_yx(ptr)
        y = ::FFI::MemoryPointer.new(:int)
        x = ::FFI::MemoryPointer.new(:int)
        FFI.ncplane_yx(ptr, y, x)
        [y.read_int, x.read_int]
      end

      # Stato chiuso di un piano ricevuto: Plane#closed? del wrapper, non un closed? ridefinito sul piano (ICH-789).
      def plane_closed?(plane) = Plane.instance_method(:closed?).bind_call(plane)

      # Esegue il blocco, che disegna il ncvisual* src su plane con vopts,
      # dentro {Plane#keeping_glyphs_whole} sul rettangolo di celle del blit
      # (ICH-549). Il rettangolo viene da ncvisual_geom, la funzione con cui
      # ncvisual_blit lo calcola (visual.c:1155): se fallisce qui, fallirebbe
      # anche il blit, prima di scrivere, dopo aver rifatto il calcolo e
      # ripetuto la riga di log (visual.c:1155-1160; ncblit_bgrx e
      # ncblit_rgb_loose passano da ncvisual_blit con un visual delle stesse
      # misure, blit.c:1408-1467). Il blocco quindi non parte, e il wrapper
      # solleva VisualError ({GEOMETRY_FAILED}, ICH-769). Con y: o x:
      # simbolici la posizione è quella di visual.c:435-440. I blitter di
      # celle riscrivono ogni cella del rettangolo, anche quelle trasparenti;
      # :braille invece non tocca una
      # cella con soli pixel trasparenti (blit.c:1203-1206), e il controllo
      # copre anche l'interno. Un blitter che il C risolve in :pixel non scrive
      # celle, e dopo il blit le celle del piano non si leggono più
      # (notcurses.c:279-283): nessun controllo, i glifi sotto il bitmap restano
      # interi (ICH-550). Il blit però riduce il piano allo sprixel, tenendo
      # l'origine se y: e x: non sono simbolici (visual.c:1127), e può tagliare
      # un glifo largo sul bordo destro: dopo il blit, anche se solleva,
      # {Plane#clear_cut_lefts!} svuota la metà sinistra rimasta (ICH-561).
      # Prima del blit il piano non si tocca. Gli allineamenti non arrivano al
      # C, che li applicherebbe male ({unalign!}): dopo un blit riuscito il
      # wrapper sposta il piano dentro l'area di prima ({align_in!}, ICH-636).
      # Quel resize non passa dalle guardie di {Plane#resize}: sul piano in
      # rotazione rotate_merge copierebbe poi le celle con le dimensioni
      # vecchie (fill.c:446-451), quindi il blit :pixel viene rifiutato prima
      # del C, che così non crea nessuno sprixel (visual.c:1076-1094) (ICH-681).
      # Per lo stesso motivo un bitmap che non entra nel piano, o degenere,
      # viene rifiutato prima del C ({check_pixel_fit!}, ICH-750).
      # Il blocco restituisce il piano (NULL se il blit fallisce) o un codice
      # del C (negativo se fallisce).
      def keeping_glyphs_whole(ctx, plane, src, vopts, &block)
        Guard.run do
          geom = FFI::NcVgeom.new
          raise VisualError, GEOMETRY_FAILED if FFI.ncvisual_geom(ctx.to_ptr, src, vopts, geom).negative?

          # dopo ncvisual_geom le chiamate C sul piano rileggono il suo puntatore, non vopts[:n] (ICH-765)
          if geom[:blitter] == FFI::NCBLIT_PIXEL
            # riletto dopo ncvisual_geom (ICH-765): check_not_rotating! usa l'indirizzo di questa rilettura (ICH-789)
            ptr = Util.ptr_of(plane, Plane, "plane")
            ctx.check_not_rotating!("il blit :pixel", ptr.address)
            check_pixel_fit!(geom, FFI.ncplane_dim_x(ptr))
            aligns = unalign!(vopts)
            symbolic = !aligns.all?(FFI::NCALIGN_UNALIGNED)
            if symbolic
              # misure e posizione con la FFI sul puntatore di Util.ptr_of: dims e yx del piano ricevuto sono
              # metodi ridefinibili (ICH-789)
              area = plane_dims(Util.ptr_of(plane, Plane, "plane"))
              origin = plane_yx(Util.ptr_of(plane, Plane, "plane"))
            end
            begin
              result = yield
              drawn = result.is_a?(Integer) ? !result.negative? : !result.null?
              if symbolic && drawn && !plane_closed?(plane)
                align_in!(plane, area, aligns, moved_since(plane, origin, aligns))
              end
              next result
            ensure
              plane.clear_cut_lefts! unless plane_closed?(plane)
            end
          end

          y = vopts[:y]
          x = vopts[:x]
          if (vopts[:flags] & FFI::NCVISUAL_OPTION_VERALIGNED) != 0
            y = FFI.ncplane_valign(Util.ptr_of(plane, Plane, "plane"), y, geom[:rpixy] / geom[:scaley])
          end
          if (vopts[:flags] & FFI::NCVISUAL_OPTION_HORALIGNED) != 0
            x = FFI.ncplane_halign(Util.ptr_of(plane, Plane, "plane"), x, geom[:rpixx] / geom[:scalex])
          end
          braille = geom[:blitter] == FFI::NCBLIT_BRAILLE
          plane.keeping_glyphs_whole(y, x, geom[:rcelly], geom[:rcellx], all: braille, &block)
        end
      end

      # Rifiuta prima del C un bitmap :pixel che il C non può disegnare su un
      # piano esistente (ICH-750); geom viene da ncvisual_geom, che fa lo stesso
      # calcolo di ncvisual_blit (visual.c:452, 1155), e cols sono le colonne
      # del piano. Con lo scaling il C parte dalle colonne del piano in pixel e
      # ci somma pxoffx (visual.c:353-357), senza riportare la larghezza nel
      # piano (in altezza sì, visual.c:379-382); il resize che riduce il piano
      # allo sprixel (visual.c:1127) chiede rcellx colonne dall'origine e
      # fallisce (notcurses.c:849-851). Prima di quel resize il C ha già
      # riciclato lo sprite del piano, e sul fallimento lo nasconde
      # (visual.c:1075-1095, 1128-1135): il bitmap già presente sparirebbe.
      # Degenere: scale_visual tronca una misura a 0 (visual-details.h:45-52),
      # o la sottrazione di pxoffy/pxoffx su un unsigned scende sotto zero
      # (visual.c:384-385), e i pixel superano le celle. Lì fallisce
      # ncvisual_blit_internal (visual.c:1095), che lascia un TAM di
      # rcelly x rcellx celle: destroy_tam lo libera con le misure del piano
      # (internal.h:779-785), e il close del piano fa abortire il processo.
      # @raise [VisualError] se il bitmap è degenere o più largo del piano
      def check_pixel_fit!(geom, cols)
        rcelly = geom[:rcelly]
        rcellx = geom[:rcellx]
        rpixy = geom[:rpixy]
        rpixx = geom[:rpixx]
        zero = [rcelly, rcellx, rpixy, rpixx].any?(&:zero?)
        if zero || rpixy > rcelly * geom[:cdimy] || rpixx > rcellx * geom[:cdimx]
          raise VisualError, "bitmap :pixel degenere: #{rpixy}x#{rpixx} pixel in #{rcelly}x#{rcellx} celle (lo " \
                             "scaling lo riduce a zero, o pxoffy/pxoffx superano il bitmap): il C lascerebbe il " \
                             "piano in uno stato che fa abortire il processo al close"
        end
        return if rcellx <= cols

        raise VisualError, "il bitmap :pixel occupa #{rcellx} colonne, il piano ne ha #{cols}: con lo scaling il " \
                           "C somma pxoffx alla larghezza del piano (con pxoffx: 0 il bitmap non supera la larghezza " \
                           "del piano)"
      end

      # Solleva se il piano di vopts è in rotazione e blitter è :pixel:
      # ncvisual_stream disegna ogni frame con ncvisual_blit (ffmpeg.c:513-521),
      # che riduce il piano allo sprixel (visual.c:1127) come in
      # {keeping_glyphs_whole} (ICH-681). Senza piano non c'è niente da
      # controllare: il C ne crea uno nuovo.
      # @raise [PlaneError] se il piano è in rotazione
      def stream_not_rotating!(ctx, vopts, blitter)
        return unless blitter == FFI::NCBLIT_PIXEL && !vopts[:n].null?

        ctx.check_not_rotating!("lo stream :pixel", vopts[:n].address)
      end

      # Toglie da vopts gli allineamenti di y: e x:, per un blit :pixel su un
      # piano esistente. Il C li applica male (ICH-636): con :top e :left usa
      # l'enum (1) come spostamento, :center, :bottom e :right li calcola sul
      # genitore (visual.c:1098-1117), e il resize che riduce il piano li
      # applica dalla posizione del piano e scarta le prime righe
      # (visual.c:1127, notcurses.c:953). Senza flag e con 0 il C tiene
      # l'origine. Su un piano esistente i flag non cambiano la geometria del
      # bitmap (visual.c:351-366).
      # @return [Array(Integer, Integer)] gli allineamenti NCALIGN_* di y e x,
      #   NCALIGN_UNALIGNED per un asse con una posizione numerica
      def unalign!(vopts)
        [[FFI::NCVISUAL_OPTION_VERALIGNED, :y], [FFI::NCVISUAL_OPTION_HORALIGNED, :x]].map do |flag, axis|
          next FFI::NCALIGN_UNALIGNED if (vopts[:flags] & flag).zero?

          align = vopts[axis]
          vopts[:flags] &= ~flag
          vopts[axis] = 0
          align
        end
      end

      # Quanto plane si è spostato da before sugli assi simbolici di aligns, 0
      # su quelli numerici: il move di un callback di resize durante la
      # chiamata C, che sugli assi simbolici non conta (vale l'area di prima).
      # @return [Array(Integer, Integer)]
      def moved_since(plane, before, aligns)
        Guard.run do
          plane_yx(Util.ptr_of(plane, Plane, "plane")).zip(before, aligns).map do |now, was, align|
            (align == FFI::NCALIGN_UNALIGNED) ? 0 : now - was
          end
        end
      end

      # Sposta plane, appena ridotto al bitmap, dove gli allineamenti di
      # {unalign!} mettono le sue dimensioni dentro area, le dimensioni di
      # prima: come ncplane_create mette il piano di child: true nel genitore
      # (visual.c:1166-1184). Un asse con un'eccedenza resta all'inizio.
      # shift è quanto il piano è già spostato dall'inizio dell'area: il
      # move fatto da un callback di resize durante il C ({moved_since}) e,
      # nello stream, l'offset applicato al frame prima (un move del blocco
      # resta).
      # @return [Array(Integer, Integer)] lo spostamento dall'inizio dell'area
      def align_in!(plane, area, aligns, shift)
        Guard.run do
          next shift if aligns.all?(FFI::NCALIGN_UNALIGNED)

          offset = plane_dims(Util.ptr_of(plane, Plane, "plane")).zip(area, aligns).map do |size, avail, align|
            (align == FFI::NCALIGN_UNALIGNED) ? 0 : [FFI.notcurses_align(avail, align, size), 0].max
          end
          dy, dx = offset.zip(shift).map { |now, before| now - before }
          unless dy.zero? && dx.zero?
            ptr = Util.ptr_of(plane, Plane, "plane")
            Util.check!(FFI.ncplane_move_rel(ptr, dy, dx), PlaneError, "ncplane_move_rel")
          end
          offset
        end
      end

      # Dimensioni in pixel tali che ogni dimensione in byte del C (righe di
      # bpp byte per pixel, stride arrotondato da ffmpeg compreso) resti in un int.
      def dims!(rows, cols, bpp = 4)
        Util.integer!(rows, "rows", 1..Util::INT32.max)
        Util.integer!(cols, "cols", 1..Util::INT32.max)
        return if rows * ((cols * [bpp, 4].max) + ROW_ALIGN) <= Util::INT32.max

        raise ArgumentError, "#{rows}x#{cols} pixel: troppi per notcurses (le dimensioni in byte sono int del C)"
      end

      # Copia compatta (stride cols * bpp) delle righe di data: il C non legge
      # mai oltre il buffer e non riceve stride che gestisce male.
      # @return [::FFI::MemoryPointer]
      def pixel_buffer(data, rows, cols, bpp, stride)
        # String === e copia del core: is_a?, bytesize e byteslice dell'argomento sono codice dell'utente (ICH-789)
        raise TypeError, "data deve essere String, non #{Util.class_name(data)}" unless String === data

        data = String.new(data)
        dims!(rows, cols, bpp)
        line = cols * bpp
        stride = Util.integer!(stride || line, "rowstride", line..Util::INT32.max)
        raise ArgumentError, "rowstride = #{stride} non è un multiplo di #{bpp}" unless (stride % bpp).zero?
        if data.bytesize < rows * stride
          raise ArgumentError, "data ha #{data.bytesize} byte: ne servono rows * rowstride = #{rows * stride}"
        end

        bytes = if stride == line
          data.byteslice(0, rows * line)
        else
          Array.new(rows) { |row| data.byteslice(row * stride, line) }.join
        end
        ::FFI::MemoryPointer.new(:uint8, bytes.bytesize).put_bytes(0, bytes)
      end

      # [righe, colonne] in pixel del ncvisual* ptr (+ncvisual_geom+ senza
      # contesto), per i metodi che occupano già il visual: {Visual#dims} lo
      # occuperebbe una seconda volta (ICH-682).
      def pixel_dims(ptr)
        geom = FFI::NcVgeom.new
        Util.check!(FFI.ncvisual_geom(nil, ptr, nil, geom), VisualError, "ncvisual_geom")
        [geom[:pixy], geom[:pixx]]
      end

      # Nuovo ncvisual* con la regione di ptr, da distruggere dal chiamante.
      def crop(ptr, begy, begx, leny, lenx)
        out = ::FFI::MemoryPointer.new(:uint32, leny * lenx)
        px = ::FFI::MemoryPointer.new(:uint32)
        leny.times do |dy|
          row = Array.new(lenx) do |dx|
            FFI.ncvisual_at_yx(ptr, begy + dy, begx + dx, px)
            px.read_uint32
          end
          out.put_array_of_uint32(4 * dy * lenx, row)
        end
        Util.check_ptr!(FFI.ncvisual_from_rgba(out, leny, lenx * 4, lenx), VisualError, "ncvisual_from_rgba")
      end

      # Campi privati (Internals) del ncvisual* ptr, se la libreria è la 3.0.18
      # e i campi descrivono rows x cols pixel come li alloca il C: data non
      # NULL, rowstride multiplo di 4 e di almeno cols pixel (visual.c:779-807,
      # 998-1011). nil altrimenti: i pixel si leggono e si scrivono uno per uno.
      # @return [Internals, nil]
      def buffer(ptr, rows, cols)
        return unless Util.private_layouts?

        st = Internals.new(ptr)
        stride = st[:rowstride]
        st if st[:pixy] == rows && st[:pixx] == cols && !st[:data].null? && (stride % 4).zero? && stride >= cols * 4
      end

      # I pixel del buffer st (rows x cols) in una sola lettura, senza il
      # padding delle righe: rows * cols valori a 32 bit nativi.
      # @return [String]
      def read_buffer(st, rows, cols)
        line = cols * 4
        stride = st[:rowstride]
        bytes = st[:data].read_bytes(((rows - 1) * stride) + line)
        (stride == line) ? bytes : Array.new(rows) { |row| bytes.byteslice(row * stride, line) }.join
      end

      # Scrive data (rows x cols valori, a righe) nel buffer st in una sola
      # scrittura, con il padding delle righe a 0. La scrittura resta dentro
      # il buffer di rows * rowstride byte di ncvisual_resize_noninterpolative
      # (internal.h:1737), e un gestore trap non può fermarla a metà.
      def write_buffer(st, data, rows, cols)
        line = cols * 4
        stride = st[:rowstride]
        bytes = data.pack("L*")
        bytes = Array.new(rows) { |row| bytes.byteslice(row * line, line).ljust(stride, "\0") }.join if stride != line
        st[:data].put_bytes(0, bytes) # rows * stride byte, padding dell'ultima riga compreso
      end

      # I pixel di ptr (rows x cols), a righe, con ncvisual_at_yx, come
      # read_buffer.
      # @return [String]
      def read_pixels(ptr, rows, cols)
        px = ::FFI::MemoryPointer.new(:uint32)
        Array.new(rows * cols) do |i|
          Util.check!(FFI.ncvisual_at_yx(ptr, i / cols, i % cols, px), VisualError, "ncvisual_at_yx")
          px.read_uint32
        end.pack("L*")
      end

      # Scrive ogni valore di data (a righe di cols pixel) con ncvisual_set_yx.
      def write_pixels(ptr, data, cols)
        data.each_with_index do |value, i|
          Util.check!(FFI.ncvisual_set_yx(ptr, i / cols, i % cols, value), VisualError, "ncvisual_set_yx")
        end
      end

      # Porting di ncvisual_rotate (visual.c:707-763) con due correzioni. Il ciclo
      # sui pixel copia anche la prima riga e la prima colonna (+>=+ al posto di
      # +>+, visual.c:746). Gli angoli del riquadro dei pixel reali ruotano attorno
      # al centro dell'immagine, come i pixel: il C li ruota attorno al centro del
      # riquadro (visual.c:658-705), e con bordi trasparenti diversi sui lati i
      # pixel finiscono fuori. Un pixel è reale se vale diverso da 0. Ogni pixel
      # finisce dove lo porta rotate_point di visual.c, con gli stessi prodotti
      # in virgola mobile: quelli che dipendono solo dalla colonna si calcolano
      # una volta per colonna, quelli della riga una volta per riga.
      # @param bytes [String] rows * cols valori a 32 bit nativi, a righe
      # @param rads [Float] angolo, positivo = senso antiorario
      # @return [Array(Array<Integer>, Integer, Integer), nil] pixel, righe e colonne
      #   del risultato; nil se non ci sono pixel reali
      def rotate_pixels(bytes, rows, cols, rads)
        rads = -rads # il C usa un piano cartesiano sinistrorso
        stheta = Math.sin(rads)
        ctheta = Math.cos(rads)
        pixels = bytes.unpack("L*")
        box = bounding_box(bytes, pixels, rows, cols)
        return if box.nil?

        top, bottom, left, right = box
        centy = (rows - 1) / 2
        centx = (cols - 1) / 2
        across = Array.new(cols) { |x| (x - centx) * stheta }
        down = Array.new(cols) { |x| (x - centx) * ctheta }
        turn = ->(y, x) { [(across[x] + ((y - centy) * ctheta)).round, (down[x] - ((y - centy) * stheta)).round] }
        corners = [turn.call(top, left), turn.call(top, right), turn.call(bottom, right), turn.call(bottom, left)]
        offy = corners.map(&:first).min
        offx = corners.map(&:last).min
        out_rows = corners.map(&:first).max - offy + 1
        out_cols = corners.map(&:last).max - offx + 1

        # la rotazione è lineare e round è monotono: ogni pixel del riquadro finisce fra gli angoli ruotati, e i
        # pixel fuori dal riquadro valgono 0, come lo sfondo di data
        data = Array.new(out_rows * out_cols, 0)
        (top..bottom).each do |y|
          cy = (y - centy) * ctheta
          sy = (y - centy) * stheta
          row = y * cols
          x = left
          while x <= right
            pixel = pixels[row + x]
            data[((((across[x] + cy).round - offy) * out_cols) + (down[x] - sy).round) - offx] = pixel if pixel != 0
            x += 1
          end
        end
        [data, out_rows, out_cols]
      end

      # Il riquadro dei pixel reali (diversi da 0), come ncvisual_bounding_box:
      # le righe con un byte diverso da 0, poi le colonne in quelle righe.
      # @param bytes [String] rows * cols valori a 32 bit, a righe
      # @param pixels [Array<Integer>] gli stessi valori, bytes.unpack('L*')
      # @return [Array(Integer, Integer, Integer, Integer), nil] prima e ultima riga,
      #   prima e ultima colonna; nil se non ce ne sono
      def bounding_box(bytes, pixels, rows, cols)
        line = cols * 4
        blank = "\0".b * line
        ys = (0...rows).reject { |y| bytes.byteslice(y * line, line) == blank }
        return if ys.empty?

        xs = ys.flat_map do |y|
          row = pixels[y * cols, cols]
          [row.index { |pixel| pixel != 0 }, row.rindex { |pixel| pixel != 0 }]
        end
        [ys.first, ys.last, xs.min, xs.max]
      end

      # @raise [ArgumentError] se il decoder sixel di 3.0.18 uscirebbe dai buffer
      def sixel_check!(text)
        start = text.index(/[#-]/)
        raise ArgumentError, "sixel senza dati: manca '#' o '-' dopo l'intestazione" if start.nil?

        body = text[start...(text.index("\e", start) || text.size)]
        return if SIXEL_BODY.match?(body) && body.scan(/#(\d+)/).all? { |(n)| n.to_i < SIXEL_COLORS }

        raise ArgumentError, 'sixel non accettato: ammessi "#n" (n < 65535) con ";2;r;g;b" facoltativo, ' \
                             'dati "?".."~", "!n" seguito da un dato, "$" e "-"'
      end

      def pixel_value(pixel)
        case pixel
        when Pixel then Util.uint32!(Util.own_value(Pixel, pixel), "pixel") # non il value di una sottoclasse (ICH-780)
        when Integer then Util.uint32!(pixel, "pixel")
        else raise TypeError, "pixel deve essere Notcurses::Pixel o Integer, non #{Util.class_name(pixel)}"
        end
      end
    end
    private_constant :Internal
  end
end
