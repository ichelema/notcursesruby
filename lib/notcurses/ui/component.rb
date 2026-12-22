# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module UI
    # Colori dei componenti con il focus, tranne {Button} (e della voce scelta
    # di un {ListView} con il focus): bianco su blu, leggibili su un terminale
    # chiaro e su uno scuro.
    FOCUSED_CHANNELS = Channels.rgb(0xff, 0xff, 0xff, 0x00, 0x5f, 0xaf)

    # Colori di un {TextInput} senza il focus: nero su grigio chiaro, così il
    # campo si vede anche vuoto.
    FIELD_CHANNELS = Channels.rgb(0x00, 0x00, 0x00, 0xbc, 0xbc, 0xbc)

    # Testo dei componenti: controllo, taglio, a capo e pulizia.
    # @api private
    module Text
      # Caratteri che notcurses può scrivere come EGC di larghezza zero, con le
      # categorie Unicode di Ruby: un primo filtro, con un messaggio proprio.
      # Non vede U+3164 e U+FFA0 (lettere con wcwidth 0) e, su Ruby 3.1-3.4, i
      # segni di Unicode 14 e successivi: il controllo esatto, con +wcwidth+ e
      # i pezzi del C, lo fa {Plane#check_text!} (ICH-683).
      ZERO_WIDTH = /[\p{Mn}\p{Me}\p{Cf}ᅠ-ᇿힰ-퟿]/

      module_function

      # Controlla il testo di un componente con le regole di {Plane#putstr},
      # così un errore esce alla creazione e non a un layout successivo. Le
      # regole che dipendono da notcurses (i grapheme che notcurses 3.0.18
      # divide con un pezzo largo 0, come il keycap "1️⃣") le controlla
      # {Plane#check_text!} su plane.
      #
      # @param text [String] testo
      # @param name [String] nome usato nel messaggio d'errore
      # @param plane [Plane, nil] piano per il controllo di notcurses: quello
      #   del componente, o quello di {host} prima della creazione; nil = solo
      #   le regole che Ruby vede da solo
      # @param newlines [Boolean] true = "\n" ammesso (separa le righe)
      # @return [String] copia UTF-8 frozen
      # @raise [TypeError] se text non è String
      # @raise [ArgumentError] se text non è UTF-8 valido o contiene NUL, TAB,
      #   "\n" (senza newlines), un altro carattere di controllo, U+2028,
      #   U+2029, un carattere di larghezza zero isolato, un indicatore
      #   regionale da solo (notcurses lo conta largo 1, i terminali lo
      #   disegnano largo 2), un grapheme che notcurses scrive con un pezzo
      #   largo 0 o un carattere di 16 MiB o più ({Plane#check_text!})
      def check!(text, name, plane, newlines: false)
        str = Util.string!(text, name)
        raise ArgumentError, "#{name} contiene un TAB: espandilo prima (per esempio con String#gsub)" if str.include?("\t")
        raise ArgumentError, "#{name} contiene un a capo" if !newlines && str.include?("\n")
        raise ArgumentError, "#{name} contiene un carattere di controllo" if str.match?(/(?!\n)\p{Cc}/)
        raise ArgumentError, "#{name} contiene U+2028 o U+2029, che notcurses tronca a un byte" if str.match?(/[\u2028\u2029]/)
        if str.match?(ZERO_WIDTH) && str.each_grapheme_cluster.any? { |g| zero_width?(g) }
          raise ArgumentError, "#{name} contiene un carattere di larghezza zero isolato"
        end
        Util.lone_regional_indicator!(str, name)

        plane&.check_text!(str, name) unless str.ascii_only?
        -str
      end

      # Piano per {check!} quando il componente non ha ancora il suo: quello
      # del contenitore, o lo stdplane per un'App.
      #
      # @param parent [Object] il genitore passato al costruttore
      # @return [Plane, nil] nil se parent non è un Container o un'App, o se è
      #   chiuso: l'errore lo dà poi la creazione del componente
      def host(parent)
        case parent
        when Container then parent.plane unless parent.closed?
        when App then parent.context.stdplane unless parent.closed?
        end
      end

      # @param grapheme [String] un grapheme cluster
      # @return [Boolean] true se notcurses lo misura largo 0 colonne
      def zero_width?(grapheme) = grapheme.match?(ZERO_WIDTH) && Notcurses.strwidth(grapheme).zero?

      # Il prefisso più lungo di str che entra in cols colonne, senza
      # spezzare un grapheme cluster.
      #
      # @param str [String] testo senza caratteri di controllo
      # @param cols [Integer] colonne disponibili
      # @return [String]
      def truncate(str, cols)
        return "" unless cols.positive?
        return str[0, cols] if str.ascii_only?
        return str if Notcurses.strwidth(str) <= cols

        width = 0
        out = +""
        str.each_grapheme_cluster do |g|
          width += Notcurses.strwidth(g)
          break if width > cols

          out << g
        end
        out
      end

      # Righe del testo a capo sulle parole per cols colonne: "\n" chiude un
      # paragrafo, gli spazi fra le parole diventano uno, una parola più larga
      # di cols va a capo dove serve.
      #
      # @param str [String] testo senza caratteri di controllo, tranne "\n"
      # @param cols [Integer] colonne, >= 1
      # @return [Array<String>]
      def wrap(str, cols)
        str.split("\n", -1).flat_map do |paragraph|
          lines = [+""]
          width = 0
          paragraph.split(" ").each do |word|
            wlen = Notcurses.strwidth(word)
            if width.positive? && width + 1 + wlen <= cols
              lines.last << " " << word
              width += 1 + wlen
              next
            end
            lines << +"" if width.positive?
            width = 0
            word.each_grapheme_cluster do |g|
              gw = Notcurses.strwidth(g)
              if width.positive? && width + gw > cols
                lines << +""
                width = 0
              end
              lines.last << g
              width += gw
            end
          end
          lines
        end
      end

      # Una riga di byte qualsiasi resa scrivibile: UTF-8 non valido,
      # caratteri di controllo, U+2028, U+2029 e caratteri di larghezza zero
      # isolati diventano "?"; TAB diventa spazi fino alla colonna multipla
      # di 8.
      #
      # @param bytes [String] riga senza "\n", in qualsiasi codifica
      # @return [String] UTF-8
      def clean(bytes)
        str = bytes.dup.force_encoding(Encoding::UTF_8).scrub("?")
        str.gsub!(/(?!\t)[\p{Cc}\u2028\u2029]/, "?")
        str = expand_tabs(str) if str.include?("\t")
        return str unless str.match?(ZERO_WIDTH)

        str.each_grapheme_cluster.map { |g| zero_width?(g) ? "?" : g }.join
      end

      # @param str [String] testo senza caratteri di controllo tranne TAB
      # @return [String] str con i TAB espansi (tabulazioni ogni 8 colonne)
      def expand_tabs(str)
        col = 0
        str.split(/(\t)/).map do |part|
          if part == "\t"
            n = 8 - (col % 8)
            col += n
            " " * n
          else
            col += Notcurses.strwidth(part)
            part
          end
        end.join
      end
    end
    private_constant :Text

    # Protocollo dei componenti di un'{App}: i widget composti ({Container},
    # {Label}, {Button}, {TextInput}, {ListView}, {LogView}, {Dialog}) e i
    # componenti scritti dall'utente.
    #
    # Ogni componente ha un piano proprio, figlio del piano del contenitore
    # (dello stdplane per {App#root} e per un {Dialog}). Il contenitore decide
    # posizione e dimensioni con {#layout}; a ogni layout il componente
    # ridisegna tutto dal proprio stato ({#redraw}), così non dipende dal
    # contenuto del piano dopo un resize. Con 0 righe o 0 colonne il
    # componente è nascosto: il piano diventa 1x1 fuori dallo schermo, e Tab e
    # mouse lo saltano.
    #
    # Ciclo di vita: {#close} chiude i figli, toglie il componente dal
    # contenitore (che rifà il layout) e dall'App, poi chiude il piano.
    # {App#close} (anche da {Context#close}) chiude tutti i componenti.
    #
    # Thread: come {App}, solo dal thread del ciclo.
    #
    # Per scrivere un componente: la classe include il modulo, alla fine di
    # +initialize+ chiama +attach_component!(parent, size:, weight:)+ e
    # implementa il metodo privato +draw+, che disegna su {#plane} (già
    # cancellato). Se +draw+ solleva durante la creazione, il componente si
    # chiude e +new+ propaga l'eccezione. Un componente focusabile
    # ridefinisce {#focusable?} e {#offer_input}, e disegna lo stato del
    # focus da {#focused?}.
    #
    # @example Un orologio
    #   class Clock
    #     include Notcurses::UI::Component
    #
    #     def initialize(parent, size: 1)
    #       attach_component!(parent, size: size, weight: nil)
    #     end
    #
    #     private
    #
    #     def draw = plane.putstr(Time.now.strftime('%T')[0, plane.dim_x], y: 0, x: 0)
    #   end
    #   clock = Clock.new(app.root)
    #   app.every(1) { clock.redraw }
    module Component
      include Resource

      # Posizione dei piani nascosti, fuori dallo schermo.
      OFFSCREEN = -65_536
      private_constant :OFFSCREEN

      # @return [App]
      attr_reader :app

      # @return [Container, nil] contenitore; nil per {App#root} e {Dialog}
      attr_reader :parent

      # @return [Integer, nil] dimensione fissa lungo l'asse del contenitore,
      #   o nil (si usa il peso)
      # @api private
      attr_reader :layout_size

      # @return [Integer] quota dello spazio che resta dopo le dimensioni fisse
      # @api private
      attr_reader :layout_weight

      # @return [Context]
      def context = @app.context

      # @return [Plane] piano del componente
      # @raise [ClosedError] se il componente è chiuso
      def plane
        to_ptr
        @plane
      end

      # Gestisce un evento. {App} lo offre al componente con il focus (al
      # componente sotto il mouse per il mouse), poi ai contenitori sopra di
      # lui, fino a quando uno lo consuma. I rilasci dei tasti non arrivano ai
      # componenti; quelli del mouse sì. Il rilascio che chiude un drag arriva
      # al componente della pressione, non a quello sotto il mouse (vedi
      # {#offer_drag}).
      #
      # @param input [Input] l'evento
      # @return [Boolean] true se il componente consuma l'evento (default false)
      def offer_input(input)
        false
      end

      # Gestisce un movimento del mouse durante un drag partito su questo
      # componente (cattura del puntatore). notcurses consegna il movimento
      # con un tasto premuto come una nuova pressione dello stesso tasto:
      # {App} la offre qui, al componente che ha ricevuto la prima pressione
      # di BUTTON1..3, poi ai contenitori sopra di lui, anche quando il
      # puntatore è uscito dal componente ({Input#y} e {Input#x} possono
      # stare fuori dal piano). Il focus non cambia. Il rilascio che chiude
      # il drag arriva a {#offer_input} di questo componente. Un movimento che
      # nessuno consuma arriva a {App#on_input}.
      #
      # Se il componente si chiude, si nasconde o esce dalla radice attiva
      # (si apre un {Dialog}), anche dentro questo metodo, la cattura cade:
      # l'evento non sale più ai contenitori, e il resto del drag, rilascio
      # compreso, va solo a {App#on_input}, anche se il componente torna
      # visibile o il dialogo si chiude. Sulla console Linux (gpm) {App} non
      # riconosce il drag: questo metodo non viene chiamato.
      #
      # @example Un cursore che segue il mouse
      #   class Slider
      #     include Notcurses::UI::Component
      #
      #     attr_reader :pos
      #
      #     def initialize(parent)
      #       @pos = 0
      #       attach_component!(parent, size: 1, weight: nil)
      #     end
      #
      #     def offer_input(input) = input.id == Notcurses::Key::BUTTON1 && input.press? && move_to(input.x)
      #     def offer_drag(input) = input.id == Notcurses::Key::BUTTON1 && move_to(input.x)
      #
      #     private
      #
      #     def move_to(x)
      #       @pos = (x - plane.abs_x).clamp(0, plane.dim_x - 1)
      #       redraw
      #       true
      #     end
      #
      #     def draw
      #       @pos = @pos.clamp(0, plane.dim_x - 1) # anche dopo un resize che stringe il piano
      #       plane.putstr('#', y: 0, x: @pos)
      #     end
      #   end
      #   slider = Slider.new(app.root)
      #
      # @param input [Input] il movimento: una pressione del tasto del drag
      # @return [Boolean] true se il componente consuma il movimento (default
      #   false)
      def offer_drag(input)
        false
      end

      # @return [Boolean] true se il componente può avere il focus (default false)
      def focusable? = false

      # @return [Boolean] true se il componente ha il focus
      def focused? = !closed? && @app.focused.equal?(self)

      # Chiede il focus ad {App#focus}.
      #
      # @return [self]
      # @raise [ArgumentError] come {App#focus}
      # @raise [ClosedError] se il componente è chiuso
      def focus
        @app.focus(self)
        self
      end

      # @return [Boolean] false se il componente è chiuso, o se il contenitore
      #   (o un suo antenato) non gli ha dato spazio
      def visible?
        return false if closed? || !@visible

        @parent.nil? || @parent.visible?
      end

      # Dà al componente le sue dimensioni e lo ridisegna. Lo chiama il
      # contenitore, che prima sposta il piano. Con 0 righe o 0 colonne
      # nasconde il componente (e il focus passa al successivo).
      #
      # @param rows [Integer] righe, >= 0
      # @param cols [Integer] colonne, >= 0
      # @return [self]
      # @raise [TypeError, ArgumentError] se rows o cols non sono interi >= 0
      # @raise [ClosedError] se il componente è chiuso
      # @raise [Exception] l'eccezione del disegno
      def layout(rows, cols)
        to_ptr
        Util.nonneg_int!(rows, "rows")
        Util.nonneg_int!(cols, "cols")
        if rows.zero? || cols.zero?
          @visible = false
          @app.release_capture(self) # prima del resize: un callback di resize di un piano figlio può sollevare
          @plane.resize(1, 1) unless @plane.dims == [1, 1]
          @plane.move(OFFSCREEN, OFFSCREEN)
          @app.release_focus(self)
        else
          @visible = true
          @plane.resize(rows, cols) unless @plane.dims == [rows, cols]
          redraw
        end
        self
      end

      # Cancella il piano e lo ridisegna dallo stato del componente. Su un
      # componente nascosto non fa nulla.
      #
      # @return [self]
      # @raise [ClosedError] se il componente è chiuso
      # @raise [Exception] l'eccezione del disegno
      def redraw
        to_ptr
        return self unless @visible

        @plane.erase
        draw
        self
      end

      # Posizione del cursore del terminale quando il componente ha il focus.
      #
      # @return [Array(Integer, Integer), nil] [riga, colonna] nel piano del
      #   componente, o nil (cursore nascosto; default)
      def cursor = nil

      # Chiude il componente: i figli, poi il piano. Il focus passa al
      # componente successivo; il contenitore rifà il layout. Idempotente.
      # Se un passo solleva (il ridisegno del componente che prende il focus,
      # la chiusura di un figlio, il layout del contenitore) o esce con
      # throw, gli altri passi continuano; close rilancia la prima eccezione.
      #
      # @return [nil]
      # @raise [PlaneError] se notcurses segnala un errore alla distruzione
      #   del piano (il componente risulta comunque chiuso)
      # @raise [Exception] la prima eccezione dei passi: il componente e i
      #   figli risultano comunque chiusi
      def close
        return nil if @closed

        # ogni passo gira anche se uno prima solleva, con ogni eccezione, o esce con throw: conta la prima (ICH-459)
        Util.run_steps(
          -> { @app.release_focus(self) },
          -> { close_parts },
          -> { @app.unregister(self) },
          -> { @parent&.remove_child(self) },
          lambda {
            @closed = true
            @plane.close
          }
        )
        nil
      end

      private

      # Crea il piano del componente e lo aggiunge al contenitore, che rifà
      # il layout. Va chiamato alla fine di initialize.
      #
      # @param parent [Container, App] contenitore; un'App solo per
      #   {App#root} e per un {Dialog}
      # @param size [Integer, nil] dimensione fissa lungo l'asse del
      #   contenitore (righe in un contenitore verticale, colonne in uno
      #   orizzontale), >= 1
      # @param weight [Integer, nil] quota dello spazio restante, >= 1
      #   (default 1)
      # @return [void]
      # @raise [ArgumentError] con size e weight insieme, o con un'App che ha
      #   già la radice per un componente che non è un Dialog
      # @raise [TypeError] se parent non è un Container o un'App
      # @raise [ClosedError] se il contenitore o l'App sono chiusi
      # @raise [Exception] l'eccezione del disegno: il componente è già chiuso
      def attach_component!(parent, size:, weight:)
        raise ArgumentError, "usa size: oppure weight:, non entrambi" if size && weight

        @layout_size = size && Util.integer!(size, "size", 1..Util::NONNEG_INT.max)
        @layout_weight = weight.nil? ? 1 : Util.integer!(weight, "weight", 1..Util::NONNEG_INT.max)
        case parent
        when Container
          host = parent.plane
          @app = parent.app
          @parent = parent
        when App
          raise ClosedError, "Notcurses::UI::App: applicazione già chiusa" if parent.closed?
          unless parent.root.nil? || is_a?(Dialog)
            raise ArgumentError, "#{self.class.name}: sopra l'App stanno solo root e i Dialog (usa app.root)"
          end

          host = parent.context.stdplane
          @app = parent
          @parent = nil
        else raise TypeError, "parent deve essere Notcurses::UI::Container o App, non #{parent.class}"
        end
        @plane = host.create_child(rows: 1, cols: 1, y: OFFSCREEN, x: OFFSCREEN)
        @plane.set_base(egc: " ") # opaco: un Dialog copre quello che sta sotto
        @ptr = @plane.to_ptr
        @closed = false
        @visible = false
        close_on_error do
          @parent&.add_child(self)
          @app.attached(self)
        end
      end

      # Esegue il blocco; se il blocco solleva, chiude il componente (che
      # esce dal contenitore e dall'App), rimette il focus dove era e
      # propaga l'eccezione originale, anche se la chiusura fallisce.
      # @param before [Array] stato del focus da rimettere ({App#focus_state})
      # @return [void]
      def close_on_error(before = @app.focus_state)
        yield
      rescue Exception => e # rubocop:disable Lint/RescueException
        begin
          close
        rescue
          nil # conta l'errore della creazione, non quello della pulizia
        end
        begin
          @app.restore_focus_state(before)
        rescue
          nil # before non può più avere il focus (chiuso, nascosto o fuori dal dialogo)
        end
        raise e
      end

      # Disegno del componente sul piano già cancellato.
      # @return [void]
      def draw
      end

      # Chiude le parti del componente prima del piano (i figli di un Container).
      # @return [void]
      def close_parts
      end

      # Scrive str nella riga y, dalla colonna x, tagliato a cols colonne e
      # allineato in quello spazio, con stile e colori attuali del piano.
      def put_text(y, str, x: 0, cols: @plane.dim_x - x, align: :left)
        line = Text.truncate(str, cols)
        return if line.empty?

        unless align == :left
          gap = cols - Notcurses.strwidth(line)
          x += (align == :center) ? gap / 2 : gap
        end
        @plane.putstr(line, y: y, x: x)
      rescue ArgumentError, PlaneError
        raise if line.nil? || line.ascii_only?

        # i grapheme che notcurses 3.0.18 divide con un pezzo largo 0 (il keycap "1️⃣"), e gli EGC lunghi senza
        # spazio nell'egcpool (PlaneError), diventano "?": serve al testo di LogView (byte grezzi); il testo degli
        # altri componenti lo rifiuta già Text.check! (ICH-232)
        @plane.move_cursor(y, x)
        line.each_grapheme_cluster do |g|
          @plane.putstr(g)
        rescue ArgumentError, PlaneError
          @plane.putstr("?" * Notcurses.strwidth(g))
        end
      end
    end
  end
end
