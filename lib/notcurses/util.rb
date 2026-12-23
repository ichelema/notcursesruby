# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "fcntl"
require "io/nonblock"

module Notcurses
  # Funzioni di supporto comuni ai wrapper: validazione ai confini, stringhe,
  # memoria ALLOC, codici di errore, conversione dei simboli Ruby nelle costanti
  # C, protezione dei callback.
  #
  # @api private
  module Util
    module_function

    INT32 = (-0x8000_0000..0x7fff_ffff)
    UINT8 = (0..0xff)
    UINT16 = (0..0xffff)
    UINT32 = (0..0xffff_ffff)
    UINT64 = (0..0xffff_ffff_ffff_ffff)
    NONNEG_INT = (0..0x7fff_ffff)
    INT64 = (-0x8000_0000_0000_0000..0x7fff_ffff_ffff_ffff)
    # Secondi di attesa dell'input: oltre time_t IO#wait_readable solleva
    # RangeError; 2^31 - 1 (circa 68 anni) sta anche in un time_t a 32 bit.
    TIMEOUT = (0.0..0x7fff_ffff.to_f)

    ALPHAS = {
      opaque: FFI::NCALPHA_OPAQUE,
      blend: FFI::NCALPHA_BLEND,
      transparent: FFI::NCALPHA_TRANSPARENT,
      highcontrast: FFI::NCALPHA_HIGHCONTRAST
    }.freeze

    ALIGNS = {
      unaligned: FFI::NCALIGN_UNALIGNED,
      left: FFI::NCALIGN_LEFT,
      center: FFI::NCALIGN_CENTER,
      right: FFI::NCALIGN_RIGHT,
      top: FFI::NCALIGN_TOP,
      bottom: FFI::NCALIGN_BOTTOM
    }.freeze

    STYLES = {
      italic: FFI::NCSTYLE_ITALIC,
      underline: FFI::NCSTYLE_UNDERLINE,
      undercurl: FFI::NCSTYLE_UNDERCURL,
      bold: FFI::NCSTYLE_BOLD,
      struck: FFI::NCSTYLE_STRUCK
    }.freeze

    # Nomi di notcurses_str_blitter/notcurses_lex_blitter come simboli.
    BLITTERS = {
      default: FFI::NCBLIT_DEFAULT,
      ascii: FFI::NCBLIT_1x1,
      half: FFI::NCBLIT_2x1,
      quad: FFI::NCBLIT_2x2,
      sextant: FFI::NCBLIT_3x2,
      octant: FFI::NCBLIT_4x2,
      braille: FFI::NCBLIT_BRAILLE,
      pixel: FFI::NCBLIT_PIXEL,
      four_by_one: FFI::NCBLIT_4x1,
      eight_by_one: FFI::NCBLIT_8x1
    }.freeze

    # Blitter delle immagini (Visual, Plane#as_rgba, Direct): 4x1 e 8x1 servono
    # solo ai plot. Il loro blitset ha egcs NULL (blit.c:1279, 1282): con i
    # quadranti ncplane_as_rgba va in SIGSEGV e i blit tagliano l'immagine.
    IMAGE_BLITTERS = BLITTERS.except(:four_by_one, :eight_by_one).freeze

    SCALES = {
      none: FFI::NCSCALE_NONE,
      scale: FFI::NCSCALE_SCALE,
      stretch: FFI::NCSCALE_STRETCH,
      none_hires: FFI::NCSCALE_NONE_HIRES,
      scale_hires: FFI::NCSCALE_SCALE_HIRES
    }.freeze

    LOGLEVELS = {
      silent: FFI::NCLOGLEVEL_SILENT,
      panic: FFI::NCLOGLEVEL_PANIC,
      fatal: FFI::NCLOGLEVEL_FATAL,
      error: FFI::NCLOGLEVEL_ERROR,
      warning: FFI::NCLOGLEVEL_WARNING,
      info: FFI::NCLOGLEVEL_INFO,
      verbose: FFI::NCLOGLEVEL_VERBOSE,
      debug: FFI::NCLOGLEVEL_DEBUG,
      trace: FFI::NCLOGLEVEL_TRACE
    }.freeze

    EVTYPES = {
      unknown: FFI::NCTYPE_UNKNOWN,
      press: FFI::NCTYPE_PRESS,
      repeat: FFI::NCTYPE_REPEAT,
      release: FFI::NCTYPE_RELEASE
    }.freeze

    PIXEL_IMPLS = {
      none: FFI::NCPIXEL_NONE,
      sixel: FFI::NCPIXEL_SIXEL,
      linuxfb: FFI::NCPIXEL_LINUXFB,
      iterm2: FFI::NCPIXEL_ITERM2,
      kitty_static: FFI::NCPIXEL_KITTY_STATIC,
      kitty_animated: FFI::NCPIXEL_KITTY_ANIMATED,
      kitty_selfref: FFI::NCPIXEL_KITTY_SELFREF
    }.freeze

    # Versione di notcurses dei layout privati che il wrapper legge
    # (Context::Internals, Plane::Internals, Visual::Internals,
    # Reader::Internals): internal.h, egcpool.h, fbuf.h, visual-details.h e
    # reader.c di quella versione.
    PRIVATE_LAYOUT_VERSION = [3, 0, 18].freeze

    # true se la libreria caricata ha i layout privati del wrapper
    # (PRIVATE_LAYOUT_VERSION): solo allora i workaround leggono i campi privati.
    #
    # @return [Boolean]
    def private_layouts? = Notcurses.lib_version_components.first(3) == PRIVATE_LAYOUT_VERSION

    # --- validazione ---

    # Nome della classe di value per un messaggio d'errore, senza chiamare
    # metodi di value: un oggetto dell'utente può ridefinire class, o derivare
    # da BasicObject e non averlo (ICH-773). Kernel#class e Module#to_s si
    # chiedono a ogni chiamata: in una costante un UnboundMethod non è
    # leggibile da un Ractor non principale, e i messaggi di {string!} servono
    # anche nei job di EventLoop#background (ICH-780).
    # @param value [BasicObject] valore rifiutato
    # @return [String] nome della classe, come Module#to_s
    def class_name(value) = Module.instance_method(:to_s).bind_call(Kernel.instance_method(:class).bind_call(value))

    # true se error dice che a value manca uno dei metodi names: un
    # NoMethodError con value come destinatario e uno di quei nomi. Un
    # NoMethodError nato dentro un metodo che value ha (su un altro oggetto, su
    # un altro metodo, o sollevato a mano, senza destinatario) dà false
    # (ICH-773). BasicObject#equal? del core si chiede a ogni chiamata, come in
    # {class_name}: in una costante non sarebbe leggibile da un Ractor non
    # principale (ICH-780).
    # @param error [NoMethodError] errore da esaminare
    # @param value [BasicObject] valore controllato
    # @param names [Array<Symbol>] metodi chiesti a value
    # @return [Boolean]
    def missing_on?(error, value, *names)
      return false unless names.include?(error.name)

      BasicObject.instance_method(:equal?).bind_call(error.receiver, value)
    rescue ArgumentError # NameError#receiver: nessun destinatario
      false
    end

    # @param value [Object] valore da controllare
    # @param name [String] nome usato nel messaggio d'errore
    # @param range [Range] intervallo ammesso
    # @return [Integer] value
    # @raise [TypeError] se value non è Integer
    # @raise [ArgumentError] se value è fuori da range
    def integer!(value, name, range)
      # Integer === e non is_a?: un oggetto che ridefinisce is_a? arriverebbe al C, e ruby-ffi ne chiama to_int
      # nella conversione, dopo la lettura dei puntatori (ICH-773)
      raise TypeError, "#{name} deve essere Integer, non #{class_name(value)}" unless Integer === value
      raise ArgumentError, "#{name} = #{value} fuori dall'intervallo #{range}" unless range.cover?(value)

      value
    end

    # int del C (32 bit con segno).
    # @param value [Object] valore da controllare
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Integer] value
    # @raise [TypeError] se value non è un Integer
    # @raise [ArgumentError] se value è fuori dall'intervallo
    def int!(value, name) = integer!(value, name, INT32)

    # unsigned del C (32 bit).
    # @param value [Object] valore da controllare
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Integer] value
    # @raise [TypeError] se value non è un Integer
    # @raise [ArgumentError] se value è fuori dall'intervallo
    def uint!(value, name) = integer!(value, name, UINT32)

    # uint8_t (0..255).
    # @param value [Object] valore da controllare
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Integer] value
    # @raise [TypeError] se value non è un Integer
    # @raise [ArgumentError] se value è fuori dall'intervallo
    def uint8!(value, name) = integer!(value, name, UINT8)

    # uint16_t (0..65535).
    # @param value [Object] valore da controllare
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Integer] value
    # @raise [TypeError] se value non è un Integer
    # @raise [ArgumentError] se value è fuori dall'intervallo
    def uint16!(value, name) = integer!(value, name, UINT16)

    # uint32_t.
    # @param value [Object] valore da controllare
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Integer] value
    # @raise [TypeError] se value non è un Integer
    # @raise [ArgumentError] se value è fuori dall'intervallo
    def uint32!(value, name) = integer!(value, name, UINT32)

    # uint64_t.
    # @param value [Object] valore da controllare
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Integer] value
    # @raise [TypeError] se value non è un Integer
    # @raise [ArgumentError] se value è fuori dall'intervallo
    def uint64!(value, name) = integer!(value, name, UINT64)

    # int64_t.
    # @param value [Object] valore da controllare
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Integer] value
    # @raise [TypeError] se value non è un Integer
    # @raise [ArgumentError] se value è fuori dall'intervallo
    def int64!(value, name) = integer!(value, name, INT64)

    # int del C non negativo (dimensioni, conteggi).
    # @param value [Object] valore da controllare
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Integer] value
    # @raise [TypeError] se value non è un Integer
    # @raise [ArgumentError] se value è fuori dall'intervallo
    def nonneg_int!(value, name) = integer!(value, name, NONNEG_INT)

    # Regione per le funzioni C con begy, begx (-1 = cursore) e leny, lenx (0
    # = fino al bordo). In Ruby nil vale cursore o «fino al bordo», e i valori
    # speciali del C sono rifiutati.
    # @param y [Integer, nil] riga di partenza, >= 0; nil = riga del cursore
    # @param x [Integer, nil] colonna di partenza, >= 0; nil = colonna del cursore
    # @param rows [Integer, nil] righe, >= 1; nil = fino al bordo
    # @param cols [Integer, nil] colonne, >= 1; nil = fino al bordo
    # @return [Array(Integer, Integer, Integer, Integer)] begy, begx, leny, lenx del C
    # @raise [TypeError] se un valore non è Integer né nil
    # @raise [ArgumentError] se y o x sono negativi, o rows o cols valgono meno di 1
    def c_region(y, x, rows, cols)
      # NilClass === e non nil?: i chiamanti hanno già letto il puntatore, e nil? sarebbe codice dell'utente (ICH-780)
      [(NilClass === y) ? -1 : nonneg_int!(y, "y"),
        (NilClass === x) ? -1 : nonneg_int!(x, "x"),
        (NilClass === rows) ? 0 : integer!(rows, "rows", 1..UINT32.max),
        (NilClass === cols) ? 0 : integer!(cols, "cols", 1..UINT32.max)]
    end

    # @param value [Object] valore da controllare
    # @param name [String] nome usato nel messaggio d'errore
    # @param range [Range, nil] intervallo ammesso, o nil per nessun limite
    # @return [Float]
    # @raise [TypeError] se value non è Numeric reale, o se il suo to_f non
    #   restituisce un Float
    # @raise [ArgumentError] se value non è finito o è fuori da range
    def float!(value, name, range = nil)
      # conta l'esito della chiamata, non respond_to?: un proxy può gestire i metodi con method_missing. Un metodo che
      # manca a value dà TypeError; un NoMethodError nato dentro un metodo che value ha si propaga (ICH-773)
      real = begin
        value.is_a?(Numeric) && value.real?
      rescue NoMethodError => e
        raise unless missing_on?(e, value, :is_a?, :real?)
      end
      raise TypeError, "#{name} deve essere un numero reale, non #{class_name(value)}" unless real

      f = begin
        value.to_f
      rescue NoMethodError => e
        raise unless missing_on?(e, value, :to_f)

        raise TypeError, "#{name} deve essere un numero reale, non #{class_name(value)}"
      end
      # un to_f ridefinito può restituire un oggetto dell'utente, che arriverebbe al C (ICH-773)
      raise TypeError, "#{name}: #{class_name(value)}#to_f deve restituire un Float, non #{class_name(f)}" unless Float === f

      # value nel messaggio solo se è un numero del core: il to_s di un altro Numeric è codice dell'utente (ICH-773)
      shown = (Integer === value || Float === value || Rational === value) ? value : f
      raise ArgumentError, "#{name} = #{shown} non è un numero finito" unless f.finite?
      raise ArgumentError, "#{name} = #{shown} fuori dall'intervallo #{range}" if range && !range.cover?(f)

      f
    end

    # @param value [Object] valore da controllare
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Boolean] value
    # @raise [TypeError] se value non è true o false
    def bool!(value, name)
      raise TypeError, "#{name} deve essere true o false, non #{shown(value)}" unless [true, false].include?(value)

      value
    end

    # Booleano Ruby come intero C (per i parametri +unsigned+ usati come bool).
    # @param value [Object] valore da controllare
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Integer] 1 o 0
    # @raise [TypeError] se value non è true o false
    def c_bool(value, name) = bool!(value, name) ? 1 : 0

    # Stringa da passare al C: UTF-8 valido, senza NUL interni.
    #
    # Una String BINARY (ASCII-8BIT) è letta come byte UTF-8; le altre
    # codifiche sono convertite in UTF-8. Il risultato è sempre una String del
    # core, diversa da value: i metodi di una sottoclasse di String, o i metodi
    # singleton di value, non vengono chiamati.
    # @param value [Object] valore da controllare
    # @param name [String] nome usato nel messaggio d'errore
    # @return [String] stringa UTF-8
    # @raise [TypeError] se value non è String
    # @raise [ArgumentError] se value contiene NUL, non è UTF-8 valido o non è
    #   convertibile in UTF-8
    def string!(value, name)
      # String === e una copia del core: molti chiamanti hanno già letto il puntatore, e is_a? o i metodi di una
      # sottoclasse sarebbero codice dell'utente. String.new non chiama metodi dell'argomento (ICH-780)
      raise TypeError, "#{name} deve essere String, non #{class_name(value)}" unless String === value

      s = String.new(value)
      if s.encoding == Encoding::BINARY
        s.force_encoding(Encoding::UTF_8)
      elsif s.encoding != Encoding::UTF_8
        s = s.encode(Encoding::UTF_8)
      end
      raise ArgumentError, "#{name} non è UTF-8 valido" unless s.valid_encoding?
      raise ArgumentError, "#{name} contiene un byte NUL" if s.include?("\0")

      s
    rescue EncodingError => e
      raise ArgumentError, "#{name} non è convertibile in UTF-8 (#{e.message})"
    end

    # Come {string!}, ma accetta nil (NULL).
    # @param value [String, nil] stringa da controllare
    # @param name [String] nome usato nel messaggio d'errore
    # @return [String, nil] stringa UTF-8, o nil
    # @raise [TypeError] se value non è String né nil
    # @raise [ArgumentError] se value contiene NUL o non è UTF-8 valido
    def string_or_nil!(value, name) = (NilClass === value) ? nil : string!(value, name)

    # Stringa NUL-terminata in memoria C, da tenere referenziata finché il C
    # la usa (campi const char* delle struct di opzioni).
    # @param value [String, nil] stringa da copiare
    # @param name [String] nome usato nel messaggio d'errore
    # @return [::FFI::MemoryPointer, nil]
    # @raise [TypeError] se value non è String né nil
    # @raise [ArgumentError] se value contiene NUL o non è UTF-8 valido
    def c_string(value, name)
      return nil if NilClass === value

      ::FFI::MemoryPointer.from_string(string!(value, name))
    end

    # Copia di un Array dell'utente in un Array del core, prima di usarlo dopo
    # la lettura di un puntatore: +Array.new+ non chiama i metodi della
    # sottoclasse né i metodi singleton (ICH-789).
    # @param value [Object] valore da controllare
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Array] copia del core con gli stessi elementi
    # @raise [TypeError] se value non è Array
    def array!(value, name)
      raise TypeError, "#{name} deve essere Array, non #{class_name(value)}" unless Array === value

      Array.new(value)
    end

    # Come {array!}, per un Hash: +Hash#update+ su un Hash vuoto del core non
    # chiama i metodi della sottoclasse né i metodi singleton (ICH-789).
    # @param value [Object] valore da controllare
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Hash] copia del core con le stesse coppie
    # @raise [TypeError] se value non è Hash
    def hash!(value, name)
      raise TypeError, "#{name} deve essere Hash, non #{class_name(value)}" unless Hash === value

      {}.update(value)
    end

    # Come +Array(value)+, senza chiamare +to_ary+ o +to_a+ dell'argomento: un
    # Array (anche sottoclasse) diventa una copia del core, nil un Array vuoto,
    # ogni altro valore un Array con quel solo elemento (ICH-789).
    # @param value [Object] un valore o un Array di valori
    # @return [Array]
    def list(value)
      case value
      when Array then Array.new(value)
      when NilClass then []
      else [value]
      end
    end

    # @param value [Object] oggetto del wrapper (o +nil+ se nil_ok)
    # @param klass [Class] classe attesa, con {Resource}
    # @param name [String] nome usato nel messaggio d'errore
    # @param nil_ok [Boolean] se true, nil diventa NULL
    # @return [::FFI::Pointer]
    # @raise [TypeError] se value non è un'istanza di klass, o il suo @ptr non è
    #   un ::FFI::Pointer non NULL
    # @raise [ClosedError] se value o il suo proprietario sono chiusi
    def ptr_of(value, klass, name, nil_ok: false)
      # Module#=== e non nil? o is_a?: un oggetto che mente passerebbe il suo to_ptr al C (ICH-780)
      return ::FFI::Pointer::NULL if nil_ok && NilClass === value
      raise TypeError, "#{name} deve essere #{klass.name}, non #{class_name(value)}" unless klass === value

      # closed? e @ptr si leggono con i metodi del wrapper: un to_ptr o un closed? ridefinito (sottoclasse o
      # singleton) è codice dell'utente e può chiudere l'oggetto e restituire il puntatore liberato (ICH-789)
      raise ClosedError, "#{class_name(value)}: oggetto già chiuso" if klass.instance_method(:closed?).bind_call(value)

      ptr = Kernel.instance_method(:instance_variable_get).bind_call(value, :@ptr)
      unless ::FFI::Pointer === ptr
        raise TypeError, "#{name}: #{class_name(value)} non ha un puntatore C valido (#{class_name(ptr)})"
      end
      raise TypeError, "#{name}: #{class_name(value)} ha un puntatore C NULL" if ::FFI::Pointer.instance_method(:null?).bind_call(ptr)

      ptr
    end

    # Contesto di un piano ricevuto come argomento: si legge dall'ivar con il
    # metodo del core legato, non con +context+ (un metodo ridefinito può
    # chiudere il piano, ICH-789).
    # @param plane [Plane] piano ricevuto
    # @return [Context] contesto del piano
    # @raise [TypeError] se plane non è un Notcurses::Plane
    def context_of(plane)
      raise TypeError, "plane deve essere Notcurses::Plane, non #{class_name(plane)}" unless Plane === plane

      Kernel.instance_method(:instance_variable_get).bind_call(plane, :@context)
    end

    # Il testo spezzato dopo ogni grapheme cluster con uno ZWJ (U+200D):
    # notcurses 3.0.18 unisce al carattere con lo ZWJ tutto quello che segue.
    # @param str [String] testo UTF-8 valido
    # @return [Array<String>] [str] se str non contiene ZWJ
    def zwj_segments(str)
      return [str] unless str.include?("\u200D")

      segments = [+""]
      str.each_grapheme_cluster do |g|
        segments.last << g
        segments << +"" if g.include?("\u200D")
      end
      segments.pop if segments.last.empty?
      segments
    end

    # Colonne di un testo già spezzato da {zwj_segments}: la somma di
    # +ncstrwidth+ sui pezzi. {Notcurses.strwidth} la usa, e {Plane#putstr}
    # la chiama sui pezzi che ha già spezzato, senza segmentare di nuovo il
    # testo (ICH-594).
    # @api private
    # @param text [String] testo intero, per il messaggio d'errore
    # @param segments [Array<String>] i pezzi di text
    # @return [Integer] colonne, >= 0
    # @raise [ArgumentError] se notcurses non riesce a misurare un pezzo
    def segments_width(text, segments)
      validbytes = ::FFI::MemoryPointer.new(:int)
      offset = 0
      segments.sum do |seg|
        cols = FFI.ncstrwidth(seg, validbytes, nil)
        if cols.negative?
          raise ArgumentError,
            "text = #{shown(text)}: notcurses non riesce a misurare il testo dal byte #{offset + validbytes.read_int}"
        end

        offset += seg.bytesize
        cols
      end
    end

    # EGC per un messaggio d'errore: l'inizio e i byte di un EGC lungo (un EGC
    # può avere milioni di segni combinanti).
    # @param egc [String] EGC UTF-8
    # @return [String] egc.inspect, oppure l'inizio e i byte
    def egc_label(egc) = (egc.bytesize > 32) ? "#{egc[0, 3].inspect}... (#{egc.bytesize} byte)" : egc.inspect

    # Byte di un carattere che il C carica nell'egcpool di un piano senza
    # rischi: con il NUL finale uno più lungo supera POOL_MAXIMUM_BYTES (16 MiB,
    # egcpool.h:36), che egcpool_grow rifiuta (egcpool.h:61-63), e con il pool
    # vuoto egcpool_stash legge poi pool->pool NULL (egcpool.c:50-66): SIGSEGV.
    # @api private
    MAX_EGC_BYTES = (1 << 24) - 1

    # Rifiuta un testo più lungo di un carattere dell'egcpool. margin sono i
    # byte che il C può unire al testo nello stesso carattere.
    # @api private
    # @param text [String] testo UTF-8
    # @param name [String] nome usato nel messaggio d'errore
    # @param margin [Integer]
    # @return [String] text
    # @raise [ArgumentError] se text occupa più di MAX_EGC_BYTES - margin byte
    def egc_bytes!(text, name, margin: 0)
      limit = MAX_EGC_BYTES - margin
      return text if text.bytesize <= limit

      raise ArgumentError, "#{name} = #{egc_label(text)} supera #{limit} byte: non entra nell'egcpool di notcurses (16 MiB)"
    end

    # {egc_bytes!} per un testo che un widget passa intero al C. Conta il testo
    # e non i suoi caratteri, e lascia 2 byte: il C scrive alcuni testi come
    # " %s " (selector.c:103, 630, 718), e i due spazi si uniscono a un testo
    # che comincia con uno ZWJ (egcpool.h:130-132).
    # @api private
    # @param text [String] testo UTF-8
    # @param name [String] nome usato nel messaggio d'errore
    # @return [String] text
    # @raise [ArgumentError] se text occupa più di MAX_EGC_BYTES - 2 byte
    def widget_bytes!(text, name) = egc_bytes!(text, name, margin: 2)

    # Indicatori regionali: due in fila formano una bandiera.
    REGIONAL_INDICATOR = /[\u{1F1E6}-\u{1F1FF}]/

    # Rifiuta un indicatore regionale da solo (un grapheme cluster con un solo
    # indicatore): notcurses 3.0.18 lo conta largo 1 colonna (+wcwidth+),
    # Ghostty 1.4 e Kitty 0.51 lo disegnano largo 2 (misurato il 2026-11-23),
    # e il testo dopo si sposta sullo schermo (ICH-586). Una bandiera è larga
    # 2 per notcurses e per i due terminali.
    # @api private
    # @param str [String] testo UTF-8 valido
    # @param name [String] nome usato nel messaggio d'errore
    # @param graphemes [Array<String>, nil] i grapheme cluster di str, se il
    #   chiamante li ha già: evita una nuova passata sul testo (ICH-594)
    # @return [void]
    # @raise [ArgumentError] se str contiene un indicatore regionale da solo
    def lone_regional_indicator!(str, name, graphemes = nil)
      return unless str.match?(REGIONAL_INDICATOR)

      lone = (graphemes || str.each_grapheme_cluster).find { |g| g.scan(REGIONAL_INDICATOR).size == 1 }
      return unless lone

      raise ArgumentError, "#{name} contiene #{egc_label(lone)}, un indicatore regionale da solo: notcurses lo conta " \
                           "largo 1 colonna, i terminali lo disegnano largo 2 e il testo dopo si sposta (due indicatori " \
                           "formano una bandiera)"
    end

    # Virama che uniscono la consonante dopo in un coniugato (Indic_Conjunct_Break=Linker di Unicode 17):
    # devanagari, bengali, gujarati, oriya, telugu, malayalam, birmano, khmer, tai tham, balinese, sundanese,
    # giavanese, meetei mayek, kharoshthi, chakma, tulu-tigalari, dives akuru, zanabazar, soyombo, kawi. Kitty 0.51
    # disegna il coniugato largo 1 colonna, notcurses 3.0.18 e Ghostty 1.4 largo 2 (ICH-590).
    CONJUNCT_LINKERS = [0x094D, 0x09CD, 0x0ACD, 0x0B4D, 0x0C4D, 0x0D4D, 0x1039, 0x17D2, 0x1A60, 0x1B44, 0x1BAB, 0xA9C0,
      0xAAF6, 0x10A3F, 0x11133, 0x113D0, 0x1193E, 0x11A47, 0x11A99, 0x11F42].pack("U*").freeze
    # Cerca sui byte: un testo senza i byte con cui cominciano i virama (0xE0, 0xE1, 0xEA, 0xF0: ASCII, CJK) esce in
    # 3-5 ms per 6 MB; un testo indiano, thai o emoji senza virama la paga a ogni carattere (6 MB in 94-219 ms,
    # 2026-12-08).
    # frozen: Regexp.union, a differenza di un letterale, non lo è, e un Ractor non principale non la leggerebbe
    CONJUNCT_LINKER_BYTES = Regexp.union(CONJUNCT_LINKERS.chars.map(&:b)).freeze
    CONJUNCT_LINKER = /[#{CONJUNCT_LINKERS}](?![\u200C\u200D])/

    # Il testo con U+200C (ZWNJ) dopo ogni virama di {CONJUNCT_LINKERS} che non ha già dopo U+200C o U+200D.
    # @api private
    # @param str [String] testo UTF-8 valido
    # @return [String] String nuova
    def break_conjuncts(str)
      return str.dup unless str.b.match?(CONJUNCT_LINKER_BYTES)

      str.gsub(CONJUNCT_LINKER, "\\0\u200C")
    end

    # --- dal C a Ruby ---

    # Stringa restituita da un :string di FFI (copia BINARY) in UTF-8.
    # @param str [String, nil] stringa restituita da FFI
    # @return [String, nil]
    def utf8(str)
      str&.force_encoding(Encoding::UTF_8)
    end

    # Legge un char* allocato dal C (memoria ALLOC), lo libera con {free} e
    # restituisce la String UTF-8. NULL diventa nil.
    # @param ptr [::FFI::Pointer, nil] puntatore a un char* allocato dal C
    # @return [String, nil] UTF-8 valido: i byte che non sono UTF-8 valido
    #   diventano U+FFFD
    def take_string(ptr)
      return nil if ptr.nil? || ptr.null?

      begin
        ptr.read_string.force_encoding(Encoding::UTF_8).scrub
      ensure
        free(ptr)
      end
    end

    # Libera memoria ALLOC del C di notcurses con +ncpalette_free+, solo free(p)
    # dentro libnotcurses-core: usa l'allocatore di notcurses anche con
    # LD_PRELOAD (ICH-449). Dal fix di ICH-483 anche FFI.free è ncpalette_free
    # (il perché è nel commento di free in ffi/functions.rb).
    # @param ptr [::FFI::Pointer] puntatore non NULL allocato dal C
    # @return [void]
    def free(ptr) = FFI.ncpalette_free(FFI::NcPalette.new(ptr))

    # @param rc [Integer] codice restituito dal C
    # @param error [Class] eccezione da sollevare
    # @param what [String] nome della funzione C, per il messaggio d'errore
    # @return [Integer] rc
    # @raise [error] se rc < 0
    def check!(rc, error, what)
      raise error, "#{what} fallita (#{rc})" if rc.negative?

      rc
    end

    # @param ptr [::FFI::Pointer, nil] puntatore restituito dal C
    # @param error [Class] eccezione da sollevare
    # @param what [String] nome della funzione C, per il messaggio d'errore
    # @return [::FFI::Pointer] ptr
    # @raise [error] se ptr è nil o NULL
    # @raise [TypeError] se ptr non è nil né un ::FFI::Pointer
    def check_ptr!(ptr, error, what)
      # NilClass === e ::FFI::Pointer === non chiamano nil? o null? dell'argomento (ICH-789)
      raise error, "#{what} ha restituito NULL" if NilClass === ptr
      raise TypeError, "#{what}: #{class_name(ptr)} non è ::FFI::Pointer" unless ::FFI::Pointer === ptr
      raise error, "#{what} ha restituito NULL" if ::FFI::Pointer.instance_method(:null?).bind_call(ptr)

      ptr
    end

    # Bit di un flag se l'opzione booleana è attiva: si combinano con +|+.
    # @param value [Object] opzione booleana
    # @param bit [Integer] bit da attivare
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Integer] bit oppure 0
    # @raise [TypeError] se value non è true o false
    def flag(value, bit, name) = bool!(value, name) ? bit : 0

    # --- simboli <-> costanti C ---

    # Testo di un argomento per un messaggio d'errore, senza chiamarne metodi:
    # una String (anche sottoclasse) mostra i byte originali con
    # String#inspect legato; i valori del core con inspect; ogni altro oggetto
    # con la classe (ICH-773, ICH-780, ICH-789).
    # @param value [BasicObject] valore da mostrare
    # @return [String]
    def shown(value)
      # nessun metodo di value: String#inspect del core per ogni String (anche con un suo inspect), inspect per i
      # valori del core che non possono averne uno proprio, la classe per ogni altro oggetto (ICH-773)
      case value
      when String then String.instance_method(:inspect).bind_call(value) # a ogni chiamata, per i Ractor (ICH-780)
      when Symbol, Integer, Float, NilClass, TrueClass, FalseClass then value.inspect
      else "#<#{class_name(value)}>"
      end
    end

    # Simbolo della tabella, oppure una delle costanti C intere della tabella.
    # @param table [Hash{Symbol => Integer}] tabella simboli e costanti C
    # @param value [Symbol, Integer] simbolo o costante C
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Integer] valore C
    # @raise [ArgumentError] se value non è una chiave né un valore di table
    def enum_value(table, value, name)
      return value if Integer === value && table.value?(value)
      # solo un Symbol arriva alla tabella: di un altro oggetto la ricerca chiamerebbe hash ed eql? (ICH-773).
      # I valori sono Integer, quindi nil vuol dire solo «chiave assente».
      found = table[value] if Symbol === value
      return found if found

      raise ArgumentError, "#{name} = #{shown(value)} non valido: usa uno di #{table.keys.map(&:inspect).join(", ")}"
    end

    # @param table [Hash{Symbol => Integer}] tabella simboli e costanti C
    # @param value [Integer] costante C
    # @return [Symbol, Integer] simbolo del valore C (il valore stesso se sconosciuto)
    def enum_symbol(table, value)
      table.key(value) || value
    end

    # Alpha come simbolo (:opaque, :blend, :transparent, :highcontrast) o come
    # costante NCALPHA_*.
    # @param alpha [Symbol, Integer] simbolo o costante NCALPHA_*
    # @return [Integer]
    # @raise [ArgumentError] se alpha non è valido
    def alpha_value(alpha) = enum_value(ALPHAS, alpha, "alpha")

    # @param value [Integer] costante NCALPHA_*
    # @return [Symbol]
    def alpha_symbol(value) = enum_symbol(ALPHAS, value)

    # @param align [Symbol, Integer] simbolo o costante NCALIGN_*
    # @return [Integer]
    # @raise [ArgumentError] se align non è valido
    def align_value(align) = enum_value(ALIGNS, align, "align")

    # Bit validi di un canale: i bit 0x87000000 sono di servizio (con tutti e
    # quattro attivi il rasterizzatore non emette lo sfondo) e alcuni setter C
    # li copiano dove non devono: il wrapper non li passa mai al C.
    CHANNEL_MASK = 0x78ff_ffff
    CHANNELS_MASK = (CHANNEL_MASK << 32) | CHANNEL_MASK

    # Valore uint64_t di un parametro channels: {Channels} o Integer, senza i
    # bit di servizio.
    # @param value [Channels, Integer] canali
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Integer]
    # @raise [TypeError] se value non è Channels né Integer
    # @raise [ArgumentError] se value Integer è fuori da uint64_t
    def channels_value(value, name = "channels")
      case value
      when Channels then uint64!(own_value(Channels, value), name) & CHANNELS_MASK
      when Integer then uint64!(value, name) & CHANNELS_MASK
      else raise TypeError, "#{name} deve essere Notcurses::Channels o Integer, non #{class_name(value)}"
      end
    end

    # Valore di un {Channels}, {Channel} o {Pixel} letto con il reader di klass,
    # non con quello di value: una sottoclasse può ridefinire value, e il
    # chiamante può aver già letto un puntatore. L'UnboundMethod si chiede a
    # ogni chiamata: in una costante non sarebbe leggibile da un Ractor non
    # principale. Una sottoclasse che salta initialize può mettere in @value
    # un oggetto qualsiasi: il chiamante lo valida (ICH-780).
    # @param klass [Class] Channels, Channel o Pixel
    # @param value [Object] istanza di klass
    # @return [Object] il valore letto, da validare
    # @raise [TypeError] se value non è un'istanza di klass
    def own_value(klass, value) = klass.instance_method(:value).bind_call(value)

    # Come {channels_value}, per i colori di scrittura di un piano: notcurses
    # non ammette l'alpha :highcontrast per lo sfondo (+ncplane_set_channels+).
    # @param value [Channels, Integer] canali
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Integer]
    # @raise [TypeError] se value non è Channels né Integer
    # @raise [ArgumentError] se value Integer è fuori da uint64_t o lo sfondo
    #   ha alpha :highcontrast
    def plane_channels_value(value, name = "channels")
      channels = channels_value(value, name)
      raise ArgumentError, "#{name}: l'alpha :highcontrast non è ammessa per lo sfondo" if Channels.new(value: channels).bg_alpha == :highcontrast

      channels
    end

    # Valore uint32_t di un parametro channel: {Channel} o Integer, senza i bit
    # di servizio.
    # @param value [Channel, Integer] canale
    # @param name [String] nome usato nel messaggio d'errore
    # @return [Integer]
    # @raise [TypeError] se value non è Channel né Integer
    # @raise [ArgumentError] se value Integer è fuori da uint32_t
    def channel_value(value, name = "channel")
      case value
      when Channel then uint32!(own_value(Channel, value), name) & CHANNEL_MASK
      when Integer then uint32!(value, name) & CHANNEL_MASK
      else raise TypeError, "#{name} deve essere Notcurses::Channel o Integer, non #{class_name(value)}"
      end
    end

    # Allineamento usato per calcolare una posizione: rifiuta :unaligned, per
    # cui notcurses_align restituisce -INT_MAX.
    # @param align [Symbol, Integer] simbolo o costante NCALIGN_*
    # @return [Integer]
    # @raise [ArgumentError] se align non è valido
    def placement_align_value(align)
      value = align_value(align)
      raise ArgumentError, "align = :unaligned non ammesso: usa :left, :center, :right, :top o :bottom" if value == FFI::NCALIGN_UNALIGNED

      value
    end

    # @param blitter [Symbol, Integer] simbolo o costante NCBLIT_*
    # @return [Integer]
    # @raise [ArgumentError] se blitter non è valido
    def blitter_value(blitter) = enum_value(BLITTERS, blitter, "blitter")

    # @param blitter [Symbol, Integer] simbolo o costante NCBLIT_* di {IMAGE_BLITTERS}
    # @return [Integer]
    # @raise [ArgumentError] se blitter non è valido o è :four_by_one o :eight_by_one
    def image_blitter_value(blitter) = enum_value(IMAGE_BLITTERS, blitter, "blitter")

    # @param scale [Symbol, Integer] simbolo o costante NCSCALE_*
    # @return [Integer]
    # @raise [ArgumentError] se scale non è valido
    def scale_value(scale) = enum_value(SCALES, scale, "scale")

    # Stili come maschera Integer (0..0xffff), simbolo o Array di simboli.
    # @param styles [Integer, Symbol, Array<Symbol>] stili
    # @return [Integer]
    # @raise [ArgumentError] se uno stile non è valido
    def styles_value(styles)
      case styles
      when Integer then uint16!(styles, "styles")
      when Symbol then enum_value(STYLES, styles, "styles")
      # la copia del core e class_name: il reduce o il class di un argomento dell'utente sono codice dell'utente (ICH-789)
      when Array then Array.new(styles).reduce(0) { |mask, s| mask | enum_value(STYLES, s, "styles") }
      else raise TypeError, "styles deve essere Integer, Symbol o Array di Symbol, non #{class_name(styles)}"
      end
    end

    # Stili di più argomenti (on_styles(*styles), off_styles(*styles)) in una
    # sola maschera.
    # @param list [Array<Integer, Symbol, Array<Symbol>>] stili
    # @return [Integer]
    # @raise [TypeError, ArgumentError] se list non è Array o uno stile non è valido
    def styles_mask(list) = array!(list, "styles").reduce(0) { |mask, s| mask | styles_value(s) }

    # @param mask [Integer] maschera di stili
    # @return [Array<Symbol>] stili attivi nella maschera
    def styles_symbols(mask)
      STYLES.select { |_sym, bit| (mask & bit) != 0 }.keys
    end

    # --- callback ---

    # Esegue il blocco di un callback chiamato dal C. Un'eccezione Ruby non deve
    # attraversare i frame C: viene salvata in box (solo la prima) e il C riceve
    # fallback. Il wrapper la rilancia con {reraise!} dopo il ritorno al Ruby.
    # Anche break, return e throw, che non sono eccezioni, si fermano qui: in box
    # finisce una LocalJumpError. Thread#kill invece passa (FdPlane e
    # Subprocess fermano così il thread di lettura).
    # Il blocco gira in un contesto bloccante ({Guard.blocking}): sotto un Fiber
    # scheduler il callback non si sospende a metà della chiamata C.
    # @param box [Array<Exception>] contenitore della prima eccezione
    # @param fallback [Object] valore restituito al C se il blocco solleva
    # @return [Object] il valore del blocco, o fallback se solleva
    def guard(box, fallback)
      state = :running
      result = Guard.blocking { yield }
      state = :done
      result
    rescue Exception => e # rubocop:disable Lint/RescueException
      state = :raised
      box << e if box.empty?
      fallback
    ensure
      if state == :running && Thread.current.status != "aborting"
        box << LocalJumpError.new("break, return o throw non possono uscire da un callback chiamato da notcurses") if box.empty?
        return fallback # rubocop:disable Lint/EnsureReturn
      end
    end

    # Esegue il blocco in un contesto bloccante, dove sleep e I/O non passano
    # dal Fiber scheduler (ICH-604). Un callback chiamato da notcurses gira
    # dentro una chiamata C: se si sospende, un altro Fiber può rientrare in
    # notcurses, e la pila dei frame di ffi, che tiene l'eccezione del
    # callback, è per thread e non per Fiber (ffi 1.17.4,
    # ext/ffi_c/Thread.c:57-91, Function.c:613-616 e 1017). Su Ruby 4.0 il
    # Fiber si sospende anche senza I/O: dopo un segnale i punti bloccanti
    # chiamano l'hook yield dello scheduler (thread.c:207-235). Senza uno
    # scheduler per il Fiber corrente (nessuno scheduler, oppure Fiber già
    # bloccante) esegue il blocco e basta: Fiber.current.blocking? non basta,
    # perché è falso in ogni Fiber.new anche senza scheduler. Su Ruby 3.1,
    # senza Fiber.blocking, usa un Fiber bloccante nuovo: dentro il blocco
    # cambiano Fiber.current e i valori locali al Fiber, e un throw diventa
    # UncaughtThrowError.
    # @return [Object] il valore del blocco
    def blocking(&block)
      return yield unless Fiber.current_scheduler
      return Fiber.blocking(&block) if Fiber.respond_to?(:blocking)

      Fiber.new(blocking: true, &block).resume
    end

    # Rilancia la prima eccezione salvata da {guard} e svuota box.
    # @param box [Array<Exception>] contenitore riempito da {guard}
    # @return [nil] se box è vuoto
    # @raise [Exception] la prima eccezione salvata
    def reraise!(box)
      return if box.empty?

      error = box.first
      box.clear
      raise error
    end

    # Esegue i passi in ordine: ogni passo gira anche se uno prima solleva
    # (con ogni eccezione, anche Interrupt) o esce con throw, perché i passi
    # rimasti girano in un ensure. Vince la prima uscita: la prima eccezione,
    # anche se dopo dei passi escono con throw; senza eccezioni prima, il
    # primo throw, e le eccezioni e i throw dei passi rimasti si perdono.
    # Durante un Thread#kill i passi rimasti girano, poi il thread si ferma
    # (se un passo rimasto non esce a sua volta con throw). Lo usano la
    # chiusura dei componenti di Notcurses::UI (ICH-459) e
    # Plane#resize_marginalized (ICH-760).
    # @param steps [Array<#call>] i passi
    # @return [nil]
    # @raise [Exception] la prima eccezione dei passi
    def run_steps(*steps)
      error = nil
      started = 0
      finished = false
      begin
        steps.each do |step|
          started += 1
          step.call
        rescue Exception => e # rubocop:disable Lint/RescueException
          error ||= e
        end
        finished = true
      ensure
        unless finished # un passo è uscito con throw (o un Thread#kill): i passi rimasti girano lo stesso
          steps.drop(started).each { |step| run_step_after_exit(step) }
          raise error if error && Thread.current.status != "aborting" # la prima eccezione vale più del throw; non ferma un kill
        end
      end
      raise error if error
    end

    # Un passo rimasto di {run_steps} dopo un'uscita non locale: la sua
    # eccezione o il suo throw non sostituiscono la prima uscita. Durante un
    # Thread#kill non trattiene niente, come {guard}.
    # @param step [#call] il passo
    # @return [nil]
    def run_step_after_exit(step)
      step.call
      nil
    rescue Exception # rubocop:disable Lint/RescueException
      nil # vince la prima uscita
    ensure
      return nil unless Thread.current.status == "aborting" # rubocop:disable Lint/EnsureReturn -- ferma il throw del passo
    end

    # Thread interno dell'init di {Context} e {Direct}: chiama il C e, se il
    # chiamante non adotta il contesto, esegue il rollback. Il thread è
    # l'unico proprietario del rollback: un secondo Ctrl-C o un Thread#kill
    # del chiamante non lo saltano (ICH-226). Il chiamante scrive in go true
    # per partire (false: rinuncia prima dell'init), poi true se adotta il
    # puntatore letto da ready. Il thread rimanda le interruzioni per tutta
    # la sua vita: anche all'uscita del processo il rollback finisce. Un
    # errore del rollback viene scartato (ICH-577): il join del chiamante lo
    # rilancerebbe al posto dell'eccezione per cui il chiamante ha rinunciato.
    # Alla fine il thread chiude il terminale salvato in {PendingInit#tty}.
    # @param go [Thread::Queue] le decisioni del chiamante
    # @param ready [Thread::Queue] il puntatore, o l'eccezione della chiamata C
    # @param start [Proc] la chiamata C dell'init
    # @param undo [Proc] il rollback: riceve il puntatore, o nil se l'init non
    #   è partito
    # @return [PendingInit] l'init in corso, con il thread
    def init_thread(go, ready, start, undo)
      pending = PendingInit.new
      pending.thread = Thread.new do # rubocop:disable ThreadSafety/NewThread -- il thread è il proprietario del rollback
        Thread.current.report_on_exception = false
        Thread.handle_interrupt(Object => :never) do
          ptr = nil
          if go.pop
            ptr = ::FFI::Pointer::NULL
            begin
              ready << (ptr = start.call)
            rescue Exception => e # rubocop:disable Lint/RescueException
              ready << e
            end
            next if go.pop
          end
          begin
            undo.call(ptr)
          rescue Exception # rubocop:disable Lint/RescueException
            nil # il registro, il FILE* e TERM li sistema comunque l'ensure di undo
          end
        ensure
          close_init_tty(pending.tty)
        end
      end
      pending
    end

    # Secondi che {Context.new} e {Direct.new}, interrotti da un segnale,
    # concedono al terminale per rispondere alle query dell'init (ICH-576).
    INIT_GRACE = 2

    # Un init di {Context} o {Direct} in corso (ICH-576): il thread di
    # {init_thread}, la scadenza dell'attesa (Float del clock monotono, nil
    # finché nessuno rinuncia per un segnale o il processo non esce) e il
    # terminale di {save_init_tty}. Con un terminale che non risponde mai
    # l'init resta per sempre nel C (+pthread_cond_wait+ senza timeout,
    # in.c:2924-2925), e nessun segnale lo sveglia.
    PendingInit = Struct.new(:thread, :deadline, :tty)

    # Clock monotono, in secondi.
    # @return [Float]
    def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    # dup2 della libc: un -1 diventa SystemCallError. Il fd to perde il suo
    # close_on_exec.
    # @param from [Integer] il fd da copiare
    # @param to [Integer] il fd che diventa una copia di from
    # @return [void]
    # @raise [SystemCallError] se dup2 fallisce
    def dup2!(from, to)
      raise SystemCallError.new("dup2", ::FFI.errno) if FFI.dup2(from, to) == -1
    end

    # Salva, prima dell'init, il terminale che il C cambia mentre aspetta le
    # risposte alle query: il termios (+cbreak_mode+, termdesc.c:1371-1381)
    # e i flag del fd 0 (O_NONBLOCK, in.c:1973). Il terminale è quello del C
    # (+get_tty_fd+, fd.c:455-485): l'output se è un tty, altrimenti
    # /dev/tty. Con un FILE* passato come output il fd non si conosce, e vale
    # /dev/tty.
    # @param output [String, ::FFI::Pointer, nil] l'output dell'init
    # @param seq [String] le sequenze che annullano quelle mandate dall'init
    #   (pop della tastiera kitty, uscita dallo schermo alternativo)
    # @return [Array(IO, FFI::Termios, Integer, String), nil] nil senza un tty:
    #   allora il C non interroga il terminale e non aspetta
    def save_init_tty(output, seq)
      io = IO.for_fd(1, autoclose: false) if output.nil?
      io = File.open(output, File::RDWR | File::NOCTTY | File::NONBLOCK) if output.is_a?(String) && File.chardev?(output)
      unless io&.tty?
        close_init_tty([io])
        io = File.open("/dev/tty", File::RDWR | File::NOCTTY | File::NONBLOCK)
      end
      termios = FFI::Termios.new
      if FFI.tcgetattr(io.fileno, termios).negative?
        close_init_tty([io])
        return
      end

      [io, termios, fd0_fcntl(Fcntl::F_GETFL), seq]
    rescue SystemCallError, IOError
      close_init_tty([io])
      nil
    end

    # fcntl sul fd 0 del processo, anche se +$stdin+ è stato riassegnato.
    # @param cmd [Integer] F_GETFL o F_SETFL
    # @param arg [Integer] i flag di F_SETFL
    # @return [Integer, nil] il risultato, nil se il fd 0 è chiuso
    def fd0_fcntl(cmd, arg = 0)
      IO.for_fd(0, autoclose: false).fcntl(cmd, arg)
    rescue SystemCallError, IOError
      nil
    end

    # Percorso per riaprire il terminale del fd con un open nuovo (ICH-610).
    # notcurses mette il fd 0 in O_NONBLOCK (in.c:1973), e in un terminale
    # il fd 1 condivide il file aperto del fd 0 (stesso open), quindi anche il
    # flag: le scritture stdio di Direct ricevono EAGAIN invece di aspettare
    # (termdesc.h:258-284). Un open nuovo ha un file aperto suo, bloccante;
    # anche il tty di notcurses ne è un dup (fd.c:455-485). Il percorso
    # /proc/self/fd/N (Linux) riapre lo stesso terminale.
    # @param fd [Integer] il fd da riaprire
    # @return [String, nil] nil se il fd non è un terminale scrivibile, se
    #   /proc manca (macOS) o se il fd punta a /dev/tty o al master di un pty
    #   (/dev/ptmx: un open nuovo darebbe un altro pty)
    def tty_reopen_path(fd)
      io = IO.for_fd(fd, autoclose: false)
      return unless io.tty? && (io.fcntl(Fcntl::F_GETFL) & Fcntl::O_ACCMODE) != Fcntl::O_RDONLY

      path = "/proc/self/fd/#{fd}"
      target = File.readlink(path)
      path unless target == "/dev/tty" || target.end_with?("/ptmx")
    rescue SystemCallError, IOError
      nil
    end

    # @param fd [Integer]
    # @return [Boolean, nil] il flag O_NONBLOCK del fd; nil se il fd è chiuso
    def nonblock?(fd)
      IO.for_fd(fd, autoclose: false).nonblock?
    rescue SystemCallError, IOError
      nil
    end

    # Spegne O_NONBLOCK del fd se l'init l'ha acceso (ripiego di ICH-610,
    # quando il terminale non si riapre con {tty_reopen_path}). Il flag è del
    # file aperto: si spegne anche sul fd 0 che lo condivide, e lo stop di
    # notcurses rimette quello di prima dell'init (in.c:2663). Il thread di
    # input di notcurses legge il fd 0 una volta sola dopo ogni poll che
    # segnala dati (in.c:2179, 2556-2568): un fd 0 bloccante non lo ferma.
    # @param fd [Integer]
    # @param before [Boolean, nil] il flag prima dell'init ({nonblock?})
    # @return [Boolean] true se il flag era acceso e l'ha spento
    def undo_nonblock(fd, before)
      return false unless before == false && nonblock?(fd)

      IO.for_fd(fd, autoclose: false).nonblock = false
      true
    rescue SystemCallError, IOError
      false
    end

    # Ripristina il terminale salvato da {save_init_tty}, come il percorso
    # d'errore dell'init nel C (termdesc.c:1538-1552): prima le sequenze, poi
    # il termios; poi i flag del fd 0.
    # @param tty [Array, nil] il valore di {save_init_tty}
    # @return [void]
    def restore_init_tty(tty)
      return unless tty

      io, termios, stdin_flags, seq = tty
      io.write_nonblock(seq, exception: false) unless seq.empty?
      FFI.tcsetattr(io.fileno, FFI::TCSANOW, termios)
      fd0_fcntl(Fcntl::F_SETFL, stdin_flags) if stdin_flags
    end

    # Chiude l'IO di {save_init_tty}, ma non quello del fd 1 preso in
    # prestito con autoclose: false (ICH-628): Ruby non chiude i fd 0-2, e su
    # Ruby 3.1-3.4 IO#close avviserebbe gli altri thread che usano lo stesso
    # numero di fd, la cui operazione (per esempio un $stdout.write) solleva
    # IOError. Il GC di quell'IO non avvisa nessuno.
    # @param tty [Array, nil] il valore di {save_init_tty}
    # @return [void]
    def close_init_tty(tty)
      io = tty&.first
      io.close if io&.autoclose?
    rescue IOError
      nil
    end

    # Il chiamante di new ha rinunciato all'init e aspetta il rollback del
    # thread di init. Dopo un segnale (SignalException: SIGTERM, Ctrl-C) o
    # un exit (SystemExit, anche da un gestore +trap+ del segnale) aspetta al
    # più fino alla scadenza di INIT_GRACE secondi (ICH-576): con un
    # terminale che non risponde mai l'init non torna. Con le altre eccezioni
    # (error nil per Thread#kill) aspetta senza limite (ICH-226).
    # @param pending [PendingInit, nil] l'init in corso
    # @param error [Exception, nil] l'eccezione per cui il chiamante rinuncia
    # @return [void]
    def await_init(pending, error)
      return unless pending
      return pending.thread.join unless error.is_a?(SignalException) || error.is_a?(SystemExit)

      pending.deadline ||= monotonic + INIT_GRACE
      pending.thread.join([pending.deadline - monotonic, 0].max)
    end

    # Dall'hook +at_exit+: se il processo esce con un init fermo nel C, Ruby
    # aspetterebbe per sempre il thread di init (+rb_thread_terminate_all+,
    # dopo gli hook). Un thread di controllo aspetta l'init fino alla
    # scadenza, e fino a un secondo in più per gli hook +at_exit+ ancora da
    # eseguire; poi ripristina il terminale ({restore_init_tty}) e chiude il
    # processo come farebbe Ruby con error ({force_exit}). Il thread nasce con
    # le interruzioni rimandate: il kill dell'uscita non lo ferma.
    # @param pending [PendingInit, nil] l'init in corso
    # @param error [Exception, nil] l'eccezione dell'uscita (+$!+)
    # @return [void]
    def watch_init(pending, error)
      return unless pending&.thread&.alive?

      pending.deadline ||= monotonic + INIT_GRACE
      Thread.handle_interrupt(Object => :never) do
        Thread.new do # rubocop:disable ThreadSafety/NewThread -- deve sopravvivere al kill dell'uscita
          Thread.current.report_on_exception = false
          init = pending.thread
          # Thread.main non è più vivo quando Ruby, finiti gli hook, aspetta gli altri thread
          until !init.alive? || (monotonic > pending.deadline && (!Thread.main.alive? || monotonic > pending.deadline + 1))
            init.join(0.05)
          end
          next unless init.alive?

          begin
            restore_init_tty(pending.tty)
          rescue Exception # rubocop:disable Lint/RescueException
            nil
          end
          force_exit(error)
        end
      end
    end

    # Chiude il processo senza aspettare gli altri thread, con l'esito che
    # Ruby darebbe all'uscita per error: la morte per il segnale di una
    # SignalException (con il backtrace di Interrupt su stderr, come Ruby),
    # lo stato di una SystemExit, 0 senza errore, 1 con il messaggio per le
    # altre eccezioni. Salta finalizzatori e +atexit+ del C.
    # @param error [Exception, nil] l'eccezione dell'uscita
    # @return [void] non torna
    def force_exit(error)
      [$stdout, $stderr].each do |io|
        io.flush
      rescue IOError, SystemCallError
        nil
      end
      case error
      when nil then Process.exit!(0)
      when SystemExit then Process.exit!(error.status)
      when SignalException
        warn error.full_message(highlight: false) if error.is_a?(Interrupt)
        Signal.trap(error.signo, "SYSTEM_DEFAULT")
        Process.kill(error.signo, Process.pid)
        sleep 1 # un segnale il cui default non chiude il processo
        Process.exit!(128 + error.signo)
      else
        warn error.full_message(highlight: false)
        Process.exit!(1)
      end
    end

    # Blocco opzionale dei metodi che creano risorse: senza blocco restituisce
    # la risorsa, con il blocco la passa al blocco e la chiude alla fine.
    # @param resource [#close] risorsa da passare al blocco
    # @return [Object] la risorsa, o il valore del blocco
    def with_resource(resource)
      return resource unless block_given?

      begin
        yield resource
      ensure
        resource.close
      end
    end

    # Crea una risorsa con una chiamata C bloccante (+blocking: true+) e la
    # incapsula con le eccezioni asincrone rimandate (ICH-474): un
    # Thread#raise, un Timeout o un Thread#kill arrivano a risorsa già
    # assegnata, e l'ensure la chiude. Durante la chiamata Ruby sveglia
    # comunque il C (+open+ di una FIFO senza writer esce con EINTR). Su
    # Ruby 3.1, 3.2 e 3.3 l'Interrupt di un segnale non si rimanda e può
    # ancora perdere la risorsa. Resta una finestra anche dopo la consegna:
    # un'eccezione arrivata al ritorno di questo metodo (o del chiamante),
    # con la risorsa già passata al chiamante, la lascia senza proprietario.
    # Con user si comporta come {with_resource}.
    # @param user [Proc, nil] il blocco del chiamante
    # @yieldreturn [#close] la risorsa creata
    # @return [Object] la risorsa, o il valore di user
    def create_resource(user = nil)
      resource = nil
      keep = false
      begin
        Thread.handle_interrupt(Object => :never) { resource = yield }
      ensure
        # punto di consegna dopo la chiamata C: in un thread con :on_blocking (FdPlane) il kill di close
        # arriverebbe solo all'attesa successiva
        sleep 0 if Thread.pending_interrupt?
      end
      return user.call(resource) if user

      keep = true
      resource
    ensure
      resource&.close unless keep
    end
  end
end
