# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Menu (+ncmenu+): barra di sezioni in cima (o in fondo) a un piano; ogni
  # sezione si srotola in un riquadro di voci.
  #
  # Il menu crea un proprio piano, figlio di parent, largo quanto parent e
  # alto quanto la sezione più lunga più tre righe, con lo sfondo trasparente;
  # parent resta del chiamante. Il piano del menu segue la larghezza di parent
  # quando parent cambia dimensione (con bottom: true non torna in basso,
  # 3.0.18) e viene distrutto alla chiusura (vedi {Widget}). I metodi
  # ridisegnano senza fare render: chiama {Context#render}.
  #
  # Le voci si possono disabilitare ({#set_item_enabled}): una voce
  # disabilitata è grigia e saltata dalla navigazione; una sezione senza voci
  # abilitate e senza separatori ha l'intestazione grigia e non si srotola.
  #
  # Scorciatoie: quelle delle sezioni le gestisce {#offer_input}, che le
  # confronta con l'evento come +ncinput_equal_p+ (id, modificatori, e y, x
  # in celle e pixel, che per un tasto valgono 0); quelle delle voci il C le
  # mostra accanto alla voce ("Alt+", "Ctrl+") ma non le gestisce: confrontale
  # nell'applicazione con {Item#shortcut} ({Input#==}). Il wrapper scrive le
  # scorciatoie come notcurses produce gli eventi: con Ctrl, Shift o CapsLock
  # una lettera ASCII minuscola diventa maiuscola (Ctrl+q arriva come 'Q' con
  # Ctrl), evtype :press, coordinate 0.
  #
  # Mouse: {#offer_input} e {#mouse_selected} trovano una voce nelle celle in
  # cui è disegnata, anche nelle sezioni allineate a destra e in quelle che
  # notcurses sposta a sinistra perché non entrano nel piano; un clic su un
  # separatore non cambia la selezione.
  #
  # NCMENU_OPTION_HIDING non è offerto: in 3.0.18 non è implementato.
  #
  # @example
  #   quit = Notcurses::Input.synthesize('Q'.ord, modifiers: [:ctrl]) # Ctrl+q
  #   menu = Notcurses::Menu.new(nc.stdplane, sections: [
  #     { name: 'File', shortcut: Notcurses::Input.synthesize('f'.ord, modifiers: [:alt]),
  #       items: ['Nuovo', nil, { desc: 'Esci', shortcut: quit }] },
  #     :right,
  #     { name: 'Aiuto', items: ['Informazioni'] }
  #   ])
  #   loop do
  #     ev = nc.get
  #     break if ev == quit || (ev.id == Notcurses::Key::ENTER && menu.selected&.desc == 'Esci')
  #     nc.render if menu.offer_input(ev)
  #   end
  class Menu
    include Widget
    extend Resource::ClassMethods

    # Byte ammessi per i nomi delle sezioni, in tutto (1 MiB). Il C tiene i
    # nomi nell'egcpool del piano del menu, che cresce a raddoppi fino a 16
    # MiB (egcpool.h:36, 47-73): con un nome che non entra la scrittura della
    # barra fallisce e +ncmenu_create+ termina il processo. Sotto questo
    # limite il pool tiene i nomi e una copia di un loro grapheme, per la
    # sottolineatura della scorciatoia (menu.c:337-346, internal.h:909-926;
    # +ncplane_put+ rilascia la cella prima di ricaricarla,
    # notcurses.c:1926, 1951), e non supera gli 8 MiB.
    SECTION_NAMES_MAX_BYTES = 1 << 20

    # Voce di un menu, come la restituiscono {Menu#selected},
    # {Menu#mouse_selected}, {Menu#next_item} e {Menu#prev_item}. Value object
    # immutabile.
    class Item
      # @return [String] nome della sezione della voce
      attr_reader :section
      # @return [String] descrizione della voce
      attr_reader :desc
      # @return [Input, nil] scorciatoia mostrata accanto alla voce
      attr_reader :shortcut

      # @api private
      def initialize(section, desc, shortcut)
        @section = section
        @desc = desc
        @shortcut = shortcut
        freeze
      end

      # @return [String]
      def inspect = "#<Notcurses::Menu::Item #{@section.inspect} / #{@desc.inspect}>"
    end

    # Crea il menu (+ncmenu_create+) e ne disegna l'intestazione.
    #
    # @param parent [Plane] piano su cui sta il menu (anche lo stdplane): resta
    #   del chiamante
    # @param sections [Array<Hash, Symbol>] sezioni, da sinistra a destra.
    #   Ogni sezione è un Hash +{ name: String, items: Array, shortcut: Input
    #   o nil }+; ogni voce di +items+ è una String (la descrizione), un Hash
    #   +{ desc: String, shortcut: Input o nil }+ o nil (separatore
    #   orizzontale), e serve almeno una voce che non sia un separatore. Il
    #   simbolo +:right+ (al massimo uno, non da solo) allinea a destra la
    #   sezione che lo segue: dopo +:right+ va una sola sezione. La
    #   scorciatoia di una voce deve essere un carattere stampabile sotto
    #   U+0800: da U+0800 il C scrive oltre il buffer della descrizione, da
    #   U+10000 (e per ogni {Key}) il processo termina (menu.c:103-124).
    #   Se notcurses 3.0.18 non riesce a scrivere la barra, +ncmenu_create+
    #   libera due volte il menu e il processo termina (menu.c:428-436,
    #   825-833): per questo il nome di una sezione segue le regole di
    #   {Plane#putstr} (per esempio niente indicatore regionale da solo) e
    #   non ha caratteri che notcurses scrive larghi zero (U+200B, il
    #   riempitivo hangul U+3164), i nomi occupano in tutto al massimo
    #   {SECTION_NAMES_MAX_BYTES} byte, e in una sezione con una scorciatoia
    #   la lettera, se è nel nome, sta nella colonna del suo grapheme.
    #   notcurses 3.0.18 cerca la lettera come +towlower+ di libc (anche
    #   maiuscola o minuscola) e ne conta la colonna per codepoint, con
    #   +wcwidth+ (menu.c:43-61): dopo un'emoji con ZWJ o con il tono della
    #   pelle, o dopo una consonante indiana con un segno vocalico, la colonna
    #   è sbagliata. Una lettera che il nome non contiene va sempre bene, e
    #   così una lettera con la colonna per codepoint negativa (dopo un
    #   codepoint che la libc non conosce, con +wcwidth+ -1): notcurses non
    #   la sottolinea, e la scorciatoia apre la sezione. Con
    #   il locale ASCII, l'unico con cui notcurses parte oltre a UTF-8, un
    #   nome non ASCII è rifiutato in ogni sezione, con o senza scorciatoia
    # @param bottom [Boolean] NCMENU_OPTION_BOTTOM: barra in fondo a parent
    # @param header_channels [Channels, Integer] colori della barra e dei bordi
    # @param section_channels [Channels, Integer] colori delle voci (la voce
    #   selezionata li inverte)
    # @raise [WidgetError] se +ncmenu_create+ fallisce, o dentro un callback
    #   chiamato da notcurses
    # @raise [TypeError, ArgumentError] se un'opzione non è valida
    # @raise [ClosedError] se parent è chiuso
    def initialize(parent, sections:, bottom: false, header_channels: 0, section_channels: 0)
      Guard.run do
        raise TypeError, "parent deve essere Notcurses::Plane, non #{Util.class_name(parent)}" unless Plane === parent

        Util.ptr_of(parent, Plane, "parent") # ClosedError prima degli errori delle sezioni (ICH-789)
        ctx = Util.context_of(parent)
        ctx.check_not_in_callback!("Menu.new", WidgetError)
        @sections = mirror_sections(parent, sections)
        keep = [] # MemoryPointer di stringhe e vettori: il C li copia durante la chiamata
        secs = ::FFI::MemoryPointer.new(FFI::NcMenuSection, @sections.size)
        @sections.each_with_index do |sec, si|
          next if sec.nil? # divisore: struct azzerata (name NULL)

          s = FFI::NcMenuSection.new(secs + (si * FFI::NcMenuSection.size))
          s[:name] = c_text(sec[:name], keep)
          s[:itemcount] = sec[:items].size
          s[:items] = c_items(sec[:items], si, keep)
          put_input(s[:shortcut], sec[:shortcut]) if sec[:shortcut]
        end
        opts = FFI::NcMenuOptions.new
        opts[:sections] = secs
        opts[:sectioncount] = @sections.size
        opts[:headerchannels] = Util.channels_value(header_channels, "header_channels")
        opts[:sectionchannels] = Util.channels_value(section_channels, "section_channels")
        opts[:flags] = Util.flag(bottom, FFI::NCMENU_OPTION_BOTTOM, "bottom")
        # il puntatore del parent si rilegge dopo le sezioni, che eseguono codice dell'utente (ICH-789)
        ptr = Util.check_ptr!(FFI.ncmenu_create(Util.ptr_of(parent, Plane, "parent"), opts), WidgetError, "ncmenu_create")
        # il piano del menu lo crea il C e lo distrugge ncmenu_destroy
        attach!(ptr, Plane.new(FFI.ncmenu_plane(ptr), owned: false, context: ctx))
        @bottom = bottom
      end
    end

    # Piano del menu (+ncmenu_plane+): figlio di parent, creato dal menu. Non
    # cambiarne lo userptr: il C ci tiene il menu.
    #
    # @return [Plane]
    # @raise [ClosedError] se il menu è chiuso
    def plane = Guard.run { @context.plane_for(FFI.ncmenu_plane(to_ptr)) }

    # Srotola una sezione (+ncmenu_unroll+), chiudendo quella aperta, e
    # seleziona la sua prima voce abilitata se non ne aveva una selezionata.
    #
    # @param index [Integer] posizione della sezione in sections: (il
    #   divisore conta), 0...sections.size
    # @return [Boolean] true se la sezione è aperta; false, senza cambiare
    #   nulla, per il divisore e per una sezione senza voci abilitate
    # @raise [WidgetError] se il disegno fallisce
    # @raise [TypeError, ArgumentError] se index non è un indice valido
    # @raise [ClosedError] se il menu è chiuso
    def unroll(index)
      Guard.run do
        ptr = to_ptr
        Util.integer!(index, "index", 0...@sections.size)
        return false unless unrollable?(index)

        Util.check!(FFI.ncmenu_unroll(ptr, index), WidgetError, "ncmenu_unroll")
        true
      end
    end

    # Chiude la sezione aperta (+ncmenu_rollup+); senza sezioni aperte non fa
    # nulla.
    #
    # @return [self]
    # @raise [WidgetError] se il disegno dell'intestazione fallisce
    # @raise [ClosedError] se il menu è chiuso
    def rollup
      Guard.run do
        Util.check!(FFI.ncmenu_rollup(to_ptr), WidgetError, "ncmenu_rollup")
        self
      end
    end

    # Srotola la sezione successiva che si può aprire, dopo l'ultima la prima
    # (+ncmenu_nextsection+); senza sezioni aperte parte dalla prima.
    #
    # @return [Boolean] true se una sezione è aperta; false, senza chiamare il
    #   C, se nessuna sezione si può aprire (il C resterebbe in un ciclo
    #   infinito, menu.c:566-574)
    # @raise [WidgetError] se il disegno fallisce
    # @raise [ClosedError] se il menu è chiuso
    def next_section
      Guard.run do
        ptr = to_ptr
        return false unless any_unrollable?

        Util.check!(FFI.ncmenu_nextsection(ptr), WidgetError, "ncmenu_nextsection")
        true
      end
    end

    # Srotola la sezione precedente che si può aprire, prima della prima
    # l'ultima (+ncmenu_prevsection+); senza sezioni aperte parte dall'ultima.
    #
    # @return [Boolean] true se una sezione è aperta; false, senza chiamare il
    #   C, se nessuna sezione si può aprire (il C resterebbe in un ciclo
    #   infinito, menu.c:581-589)
    # @raise [WidgetError] se il disegno fallisce
    # @raise [ClosedError] se il menu è chiuso
    def prev_section
      Guard.run do
        ptr = to_ptr
        return false unless any_unrollable?

        Util.check!(FFI.ncmenu_prevsection(ptr), WidgetError, "ncmenu_prevsection")
        true
      end
    end

    # Seleziona la voce abilitata successiva della sezione aperta, dopo
    # l'ultima la prima (+ncmenu_nextitem+). Senza sezioni aperte srotola la
    # prima sezione e si sposta dalla sua voce selezionata.
    #
    # @return [Item, nil] la voce selezionata (come {#selected}); nil, senza
    #   cambiare nulla, se nessuna sezione si può aprire
    # @raise [WidgetError] se il disegno fallisce
    # @raise [ClosedError] se il menu è chiuso
    def next_item
      Guard.run do
        ptr = to_ptr
        return nil unless item_move_ready?(ptr)

        Util.check!(FFI.ncmenu_nextitem(ptr), WidgetError, "ncmenu_nextitem")
        selected
      end
    end

    # Seleziona la voce abilitata precedente della sezione aperta, prima della
    # prima l'ultima (+ncmenu_previtem+). Senza sezioni aperte srotola la
    # prima sezione e si sposta dalla sua voce selezionata.
    #
    # @return [Item, nil] la voce selezionata (come {#selected}); nil, senza
    #   cambiare nulla, se nessuna sezione si può aprire
    # @raise [WidgetError] se il disegno fallisce
    # @raise [ClosedError] se il menu è chiuso
    def prev_item
      Guard.run do
        ptr = to_ptr
        return nil unless item_move_ready?(ptr)

        Util.check!(FFI.ncmenu_previtem(ptr), WidgetError, "ncmenu_previtem")
        selected
      end
    end

    # Voce selezionata nella sezione aperta (+ncmenu_selected+).
    #
    # @return [Item, nil] nil se nessuna sezione è aperta, se la sezione non
    #   ha una voce selezionata, o se la voce selezionata è disabilitata (in
    #   3.0.18 disabilitare una voce non sposta la selezione)
    # @raise [ClosedError] se il menu è chiuso
    def selected
      Guard.run do
        ni = FFI::NcInput.new
        item_at(FFI.ncmenu_selected(to_ptr, ni), ni)
      end
    end

    # Voce sotto un clic, senza cambiare la selezione. Serve per decidere da
    # sé, prima di {#offer_input}, cosa fare di un clic.
    #
    # Scritto in Ruby: +ncmenu_mouse_selected+ di 3.0.18 cerca le voci in
    # colonne diverse da quelle in cui +ncmenu_unroll+ le disegna, per le
    # sezioni allineate a destra con il nome più lungo delle voci e per le
    # sezioni spostate a sinistra perché non entravano (menu.c:471-475,
    # 657-664). Il wrapper ricalcola il riquadro come lo disegna il C.
    #
    # @param click [Input] evento del mouse: conta solo il rilascio del tasto 1
    #   ({Key::BUTTON1}, evtype :release), con le coordinate dell'area di
    #   rendering, su una voce abilitata della sezione aperta
    # @return [Item, nil] la voce, o nil
    # @raise [TypeError] se click non è un Input
    # @raise [ClosedError] se il menu è chiuso
    def mouse_selected(click)
      Guard.run do
        to_ptr # ClosedError prima degli errori dell'evento (ICH-789)
        ni = input_struct(click)
        ptr = to_ptr
        return nil unless ni && button1_release?(ni)

        y, x, inside = translate_abs(ni[:y], ni[:x])
        sec, index = item_under(ptr, y, x) if inside
        sec && sec[:items][index]
      end
    end

    # Passa un evento al menu (+ncmenu_offer_input+). Consuma:
    # - il rilascio del tasto 1 sull'intestazione: srotola la sezione sotto il
    #   clic, o la chiude se è già aperta; altrove sull'intestazione chiude la
    #   sezione aperta;
    # - il rilascio del tasto 1 su una voce abilitata della sezione aperta: la
    #   seleziona (il C di 3.0.18 restituisce false, il wrapper true);
    # - la scorciatoia di una sezione che si può aprire: la srotola;
    # - con una sezione aperta: sinistra e destra cambiano sezione, su, giù e
    #   la rotella cambiano voce, Esc chiude la sezione.
    # I clic fuori dal menu non chiudono la sezione aperta, e le scorciatoie
    # delle voci non sono gestite. Un clic su un separatore, su una voce
    # disabilitata o fuori dalle voci non cambia nulla. Ridisegna il piano,
    # senza render.
    #
    # Bug di 3.0.18 aggirati nei clic sulle voci: il C legge il flag non
    # inizializzato dei separatori (menu.c:172-175, 722), e un clic su un
    # separatore poteva togliere la selezione; cerca le voci in colonne
    # diverse da quelle disegnate (vedi {#mouse_selected}), che dopo un resize
    # possono essere fuori dal piano. Fuori dalla barra il wrapper trova da sé
    # la voce sotto il clic e non passa il clic al C: sposta la selezione
    # sulla voce con +ncmenu_nextitem+. Se la sezione aperta non entra nel
    # piano, notcurses non la disegna e nessuna voce riceve il clic.
    #
    # @param input [Input] evento, per esempio da {Context#get}
    # @return [Boolean] true se il menu ha consumato l'evento; false anche per
    #   un evento vuoto (id 0, che il C confonderebbe con la scorciatoia
    #   vuota di una sezione, o 0xffffffff)
    # @raise [TypeError] se input non è un Input
    # @raise [ClosedError] se il menu è chiuso
    def offer_input(input)
      Guard.run do
        to_ptr # ClosedError prima degli errori dell'evento (ICH-789)
        ni = input_struct(input)
        ptr = to_ptr
        return false if ni.nil?
        return FFI.ncmenu_offer_input(ptr, ni) unless button1_release?(ni)

        y, x, inside = translate_abs(ni[:y], ni[:x])
        return false unless inside # come il C (menu.c:715-717)
        return FFI.ncmenu_offer_input(ptr, ni) if y == (@bottom ? plane_dims[0] - 1 : 0) # barra

        sec, index = item_under(ptr, y, x)
        return false if sec.nil?

        # non con ncmenu_offer_input: la colonna in cui cerca la voce può essere fuori dal piano (menu.c:657-664,
        # 715-717). ncmenu_nextitem salta separatori e voci disabilitate e ridisegna (menu.c:599-611)
        item = sec[:items][index]
        sec[:items].size.times do
          break if selected.equal?(item)

          FFI.ncmenu_nextitem(ptr)
        end
        selected.equal?(item)
      end
    end

    # Abilita o disabilita una voce (+ncmenu_item_set_status+) e ridisegna.
    #
    # Bug di 3.0.18 aggirati. La logica del C è invertita: una chiamata che
    # cambia lo stato aggiorna solo il flag della voce, una seconda con lo
    # stesso valore aggiorna contatore, intestazione e disegno; il wrapper
    # tiene lo stato e chiama il C due volte, solo quando lo stato cambia. Il
    # C confronta con strcmp i nomi delle sezioni e le descrizioni delle voci
    # che precedono quella cercata e va in segfault sul divisore e sui
    # separatori (menu.c:788-791): il wrapper rifiuta le sezioni dopo il
    # divisore e le voci precedute da un separatore. Con nomi ripetuti vale la
    # prima sezione e la prima voce, come nel C.
    #
    # @param section [String] nome della sezione
    # @param item [String] descrizione della voce
    # @param enabled [Boolean]
    # @return [self]
    # @raise [ArgumentError] se la sezione o la voce non esistono
    # @raise [WidgetError] per una sezione dopo il divisore o una voce dopo un
    #   separatore, o se +ncmenu_item_set_status+ fallisce
    # @raise [TypeError] se un argomento non ha il tipo giusto
    # @raise [ClosedError] se il menu è chiuso
    def set_item_enabled(section, item, enabled)
      Guard.run do
        ptr = to_ptr
        Util.bool!(enabled, "enabled")
        si, ii = locate!(section, item)
        divider = @sections.index(nil)
        if divider && si > divider
          raise WidgetError, "set_item_enabled: la sezione #{Util.shown(section)} viene dopo il divisore " \
                             "(notcurses 3.0.18 andrebbe in segfault)"
        end
        sec = @sections[si]
        if sec[:items].first(ii).include?(nil)
          raise WidgetError, "set_item_enabled: la voce #{Util.shown(item)} viene dopo un separatore " \
                             "(notcurses 3.0.18 andrebbe in segfault)"
        end
        return self if sec[:enabled][ii] == enabled

        2.times do
          rc = FFI.ncmenu_item_set_status(ptr, sec[:name], sec[:items][ii].desc, enabled)
          Util.check!(rc, WidgetError, "ncmenu_item_set_status")
        end
        sec[:enabled][ii] = enabled
        self
      end
    end

    # @param section [String] nome della sezione (con nomi ripetuti, la prima)
    # @param item [String] descrizione della voce (con voci ripetute, la prima)
    # @return [Boolean] true se la voce è abilitata (vedi {#set_item_enabled})
    # @raise [ArgumentError] se la sezione o la voce non esistono
    # @raise [TypeError] se un argomento non è una String
    # @raise [ClosedError] se il menu è chiuso
    def item_enabled?(section, item)
      Guard.run do
        to_ptr
        si, ii = locate!(section, item)
        @sections[si][:enabled][ii]
      end
    end

    private

    def destroy_native = Guard.run { FFI.ncmenu_destroy(to_ptr) }

    # Controlli del nome di una sezione sulla barra: check_zero_width! e
    # check_text! di Plane chiamano to_ptr, ridefinibile dall'utente sul parent
    # ricevuto (ICH-789). Si usa il puntatore di Util.ptr_of e i metodi di Plane
    # che ricevono il puntatore (nc_pieces, output_text!).
    def check_name!(parent, text, name)
      Guard.run do
        ptr = Util.ptr_of(parent, Plane, "parent")
        check_zero_width!(parent, ptr, text, name)
        Plane.instance_method(:output_text!).bind_call(parent, ptr, text, Util.string!(name, "name"))
      end
    end

    # Rifiuta un testo con un pezzo che notcurses scrive largo zero, in una
    # cella propria, anche quando {Plane#check_text!} non lo vede. {Plane#check_text!}
    # sceglie i grapheme da misurare con le categorie Unicode di Ruby, che
    # cambiano con la versione di Ruby e non contengono, per esempio, il
    # riempitivo hangul U+3164. Qui la scelta la fa +wcwidth+, come in
    # notcurses (egcpool.h:134): se un codepoint ha +wcwidth+ zero o negativo,
    # notcurses divide in pezzi il testo intero (+nccell_load+), non un
    # grapheme di Ruby per volta, perché decide dove finisce un pezzo dal suo
    # primo carattere
    # (egcpool.h:123) e può staccare un jamo finale da una sillaba che per
    # Ruby è un grapheme solo. Menu lo usa per un nome che il C scrive
    # in uno spazio calcolato con +ncstrwidth+, dove una cella in più esce dal
    # piano (ICH-640). Costa una chiamata a +wcwidth+ per codepoint. Se un
    # solo codepoint ha +wcwidth+ zero o negativo, costa anche una chiamata a
    # +nccell_load+ per pezzo di tutto il testo, e ogni chiamata riceve il
    # resto del testo: il tempo cresce con il quadrato della lunghezza. Non è
    # per le scritture, né per testi lunghi. Misurato su Ruby 4.0.7, con
    # l'egcpool del piano lontano dal limite di 16 MiB e un testo di 1 MiB:
    # niente per un testo ASCII; 0,04 s per 349.525 glifi CJK (nessuna
    # +nccell_load+); 1,8 s per 349.525 lettere con un accento combinante;
    # 5,2 s nel caso peggiore, una lettera con un accento combinante e poi
    # lettere ASCII (1.048.574 pezzi; 1,3 s a 512 KiB, 0,4 s a 256 KiB). Un
    # testo di 6 byte con un accento costa 0,1 ms. Con l'egcpool del piano
    # quasi pieno il costo è un altro: ogni pezzo di più di 4 byte cerca il
    # suo posto nel pool un byte per volta (egcpool.c:56-90). Con 8 byte
    # liberi su 16 MiB, 2.000 pezzi da 5 byte (10 KB) costano 15,9 s, cioè
    # 8 ms per pezzo; con 64 byte liberi 0,8 ms per pezzo; con 2 MB liberi
    # 0,01 s in tutto.
    # Lavora sul puntatore già letto con Util.ptr_of: un to_ptr ridefinito sul
    # piano ricevuto non gira (ICH-789).
    def check_zero_width!(plane, ptr, text, name)
      return if text.ascii_only? || text.each_codepoint.all? { |cp| FFI.wcwidth(cp).positive? }

      read = Plane.instance_method(:nc_pieces).bind_call(plane, ptr, text) do |piece, width|
        next unless width.zero?

        codes = piece.each_codepoint.first(4).map { |cp| format("U+%04X", cp) }.join(" ")
        raise ArgumentError, "#{name} = #{Util.egc_label(text)}: notcurses 3.0.18 scrive #{codes} come un " \
                             "carattere di larghezza zero, in una cella propria"
      end
      raise ArgumentError, "#{name}: notcurses non accetta #{Util.egc_label(text)}" if read < text.bytesize
    end

    # Colonna, dall'inizio di +text+, del pezzo che notcurses scrive per il
    # carattere al byte +byte+. I pezzi sono quelli di una scrittura di tutto
    # il testo (egcpool.h:104-154), e ognuno occupa le colonne del suo primo
    # carattere largo: un carattere dentro un pezzo sta nella colonna del
    # pezzo. Serve a {Menu.new} per sapere in quale cella notcurses scrive la
    # lettera di una scorciatoia. Divide il testo come {#check_zero_width!},
    # fino al pezzo del byte, e il tempo cresce con il quadrato dei pezzi
    # prima del byte. Misurato su Ruby 4.0.7 in {Menu.new}, con l'egcpool del
    # piano lontano dal limite e un nome di 1 MiB: 0,14 s con la lettera
    # all'inizio di un nome in hindi; 5,4-6,0 s con 1 MiB di lettere ASCII che
    # finisce con la lettera e una consonante indiana con un segno vocalico,
    # in un ordine o nell'altro (prima di ICH-684 Menu.new rifiutava quel nome
    # in 0,3 s). Il caso peggiore è lo stesso nome con un carattere largo zero
    # all'inizio, per esempio una e con U+0301: {Menu.new} lo divide due
    # volte, in {#check_zero_width!} e qui, e impiega 10,6-11,2 s (prima di
    # ICH-684 rifiutava quel nome in 5,4-5,7 s).
    # Con l'egcpool quasi pieno ogni pezzo di più di 4 byte costa come in
    # {#check_zero_width!}.
    # Legge il piano con Util.ptr_of: un to_ptr ridefinito sul piano ricevuto
    # non gira (ICH-789).
    def piece_column(plane, text, byte, name)
      Guard.run do
        ptr = Util.ptr_of(plane, Plane, "parent")
        col = 0
        off = 0
        reached = Plane.instance_method(:nc_pieces).bind_call(plane, ptr, text) do |piece, width|
          break true if off + piece.bytesize > byte

          col += width
          off += piece.bytesize
        end
        raise ArgumentError, "#{name}: notcurses non accetta #{Util.egc_label(text)}" unless reached == true

        col
      end
    end

    # Traduce un punto assoluto nelle coordinate del piano del menu: translate_abs
    # di Plane chiama to_ptr (ICH-789).
    def translate_abs(y, x)
      Guard.run do
        ptr = Util.ptr_of(@plane, Plane, "plane")
        yp = ::FFI::MemoryPointer.new(:int)
        xp = ::FFI::MemoryPointer.new(:int)
        yp.write_int(Util.int!(y, "y"))
        xp.write_int(Util.int!(x, "x"))
        inside = FFI.ncplane_translate_abs(ptr, yp, xp)
        [yp.read_int, xp.read_int, inside]
      end
    end

    # Righe e colonne del piano del menu, con la FFI diretta (ICH-789).
    def plane_dims
      Guard.run do
        ptr = Util.ptr_of(@plane, Plane, "plane")
        [FFI.ncplane_dim_y(ptr), FFI.ncplane_dim_x(ptr)]
      end
    end

    # Specchio Ruby delle sezioni: nil per il divisore; per le altre
    # { name:, shortcut:, items: [Item o nil], enabled: [Boolean o nil],
    # xoff:, bodycols: }. xoff e bodycols sono quelli che calcola il C
    # (menu.c:138-165, 202-211): la colonna del nome nella barra, negativa
    # (dal bordo destro) dopo il divisore, e le colonne della voce più larga.
    #
    # Rifiuta le sezioni con cui write_header fallisce dentro ncmenu_create
    # (menu.c:295-358, 428): lì il C distrugge il piano, il distruttore del
    # widget libera sezioni e menu (notcurses.c:482-489, menu.c:825-833) e
    # ncmenu_create li libera di nuovo (menu.c:432-436). Il processo termina
    # (ICH-640).
    def mirror_sections(parent, sections)
      raise TypeError, "sections deve essere un Array, non #{Util.class_name(sections)}" unless Array === sections

      # copia del core: i metodi di una sottoclasse di Array o Hash sono codice dell'utente (ICH-789)
      sections = Util.array!(sections, "sections")
      raise ArgumentError, "sections deve avere almeno una sezione" if sections.empty?
      raise ArgumentError, "sections ammette al massimo un divisore :right" if sections.count { |s| :right.equal?(s) } > 1
      if sections.size == 1 && :right.equal?(sections[0])
        raise ArgumentError, "il divisore :right non può essere l'unica sezione"
      end

      # ogni sezione dopo il divisore prende xoff = -(colonne + 2) (menu.c:207-208): write_header scrive
      # la seconda da dimx - 2, e un nome scritto a metà è un errore (menu.c:316-336, notcurses.h:2283-2285)
      divider = sections.index { |s| :right.equal?(s) }
      if divider && sections.size - divider > 2
        raise ArgumentError, "sections ammette una sola sezione dopo il divisore :right, non " \
                             "#{sections.size - divider - 1}: notcurses 3.0.18 scrive le altre sopra il bordo " \
                             "destro della barra"
      end

      xoff = 2
      right = false
      bytes = 0
      sections.each_with_index.map do |sec, si|
        if :right.equal?(sec)
          right = true
          next nil
        end

        where = "sections[#{si}]"
        raise TypeError, "#{where} deve essere un Hash o :right, non #{Util.shown(sec)}" unless Hash === sec

        sec = Util.hash!(sec, where)
        extra = sec.keys.reject { |k| Symbol === k && (k == :name || k == :items || k == :shortcut) }
        unless extra.empty?
          raise ArgumentError, "#{where}: chiavi sconosciute [#{extra.map { |k| Util.shown(k) }.join(", ")}]"
        end
        name_at = "#{where}[:name]"
        name = text!(sec[:name], name_at)
        bytes += name.bytesize
        if bytes > SECTION_NAMES_MAX_BYTES
          raise ArgumentError, "sections: i nomi delle sezioni occupano più di #{SECTION_NAMES_MAX_BYTES} byte in " \
                               "tutto (#{name_at} porta il totale a #{bytes})"
        end
        # un pezzo di larghezza zero occupa una cella (notcurses.c:1957) che ncstrwidth non conta: il nome
        # di una sezione a destra esce dal bordo. check_text! sceglie i caratteri da misurare con le categorie
        # Unicode di Ruby e non vede, per esempio, U+3164: check_zero_width! li sceglie con wcwidth
        check_name!(parent, name, name_at)
        items = sec[:items]
        raise TypeError, "#{where}[:items] deve essere un Array, non #{Util.class_name(items)}" unless Array === items
        items = Util.array!(items, "#{where}[:items]")
        raise ArgumentError, "#{where} deve avere almeno una voce che non sia un separatore" if items.compact.empty?

        entries = items.each_with_index.map { |it, ii| mirror_item(name, it, "#{where}[:items][#{ii}]") }
        cols = FFI.ncstrwidth(name, nil, nil)
        shortcut = shortcut!(sec[:shortcut], "#{where}[:shortcut]", item: false)
        underline_in_name!(parent, name, cols, shortcut.id, name_at) if shortcut
        mirror = {name: name, shortcut: shortcut,
                  items: entries, enabled: entries.map { |entry| entry && true },
                  xoff: right ? -(cols + 2) : xoff, bodycols: entries.compact.map { |entry| item_cols(entry) }.max}
        xoff += cols + 2
        mirror
      end
    end

    # Con una scorciatoia write_header sottolinea nel nome la cella del suo
    # carattere (menu.c:337-345), alla colonna che ncmenu_create conta per
    # codepoint ({#find_letter}). La cella giusta è la prima del pezzo che
    # notcurses scrive per quel carattere ({#piece_column}): con un'altra
    # colonna il C sottolinea un'altra cella o, fuori dal piano, fallisce e
    # libera due volte il menu (ICH-640). Il C decodifica il nome con mbrtowc
    # secondo il locale (menu.c:50): con un contesto aperto il locale è UTF-8,
    # dove i caratteri sono quelli di each_char, o ASCII (notcurses.c:1208-1220),
    # dove Widget#text! rifiuta già ogni nome non ASCII.
    def underline_in_name!(parent, name, cols, letter, where)
      return if name.ascii_only?

      char, by_codepoint, byte = find_letter(name, letter)
      # con la colonna negativa (un codepoint con wcwidth -1 prima della lettera) ncmenu_create la tiene
      # (menu.c:230-233) e write_header non sottolinea niente (menu.c:337)
      return if char.nil? || by_codepoint.negative?

      # Un pezzo è largo quanto il suo primo carattere largo (egcpool.h:130-144): con i wcwidth non negativi e
      # la loro somma uguale a ncstrwidth ogni pezzo ha al più un carattere largo, e una lettera larga sta
      # nella colonna del suo pezzo. Così il nome si divide solo quando le due misure sono diverse.
      widths = name.each_codepoint.map { |cp| FFI.wcwidth(cp) }
      return if FFI.wcwidth(char.ord).positive? && widths.sum == cols && widths.none?(&:negative?)

      col = piece_column(parent, name, byte, where)
      return if col == by_codepoint

      raise ArgumentError, "#{where} = #{Util.egc_label(name)}: notcurses 3.0.18 cerca la scorciatoia nel nome per " \
                           "codepoint e sottolineerebbe la colonna #{by_codepoint} del nome, ma #{char.inspect} è " \
                           "nella colonna #{col}: togli la scorciatoia della sezione (shortcut: nil) o scegli una " \
                           "lettera che il nome non contiene, né maiuscola né minuscola"
    end

    # Primo carattere del nome uguale alla lettera per towlower, con la sua
    # colonna per codepoint (la somma, anche negativa, dei wcwidth dei
    # caratteri prima) e il suo offset in byte, come mbstr_find_codepoint
    # (menu.c:43-61); nil se il nome non contiene la lettera.
    def find_letter(name, letter)
      target = FFI.towlower(letter)
      col = 0
      byte = 0
      name.each_char do |char|
        return [char, col, byte] if FFI.towlower(char.ord) == target

        col += FFI.wcwidth(char.ord)
        byte += char.bytesize
      end
      nil
    end

    # Colonne di una voce nel riquadro: la descrizione e, con una scorciatoia,
    # due spazi e il suo testo ("Alt+", "Ctrl+" e il carattere: menu.c:94-126,
    # 159-162).
    def item_cols(item)
      cols = FFI.ncstrwidth(item.desc, nil, nil)
      key = item.shortcut
      return cols if key.nil?

      mods = key.modifiers
      label = "#{"Alt+" if mods.anybits?(FFI::NCKEY_MOD_ALT)}#{"Ctrl+" if mods.anybits?(FFI::NCKEY_MOD_CTRL)}" \
              "#{[key.id].pack("U")}"
      cols + 2 + FFI.ncstrwidth(label, nil, nil)
    end

    def button1_release?(ni) = ni[:id] == Key::BUTTON1 && ni[:evtype] == FFI::NCTYPE_RELEASE

    # Voce abilitata disegnata nel punto (y, x) del piano del menu. Il
    # riquadro è quello di ncmenu_unroll (menu.c:466-476, 484-485): parte da
    # xoff, o dal bordo destro per le sezioni dopo il divisore, e si sposta a
    # sinistra se non entra; se non entra neanche così, il C non lo disegna
    # (menu.c:473-482) e nessuna voce è cliccabile. La sezione aperta si
    # ricava dalla voce selezionata, che porta la sua posizione (vedi
    # c_items); senza una voce selezionata nessuna voce abilitata è cliccabile.
    #
    # @return [Array(Hash, Integer), nil] la sezione aperta e l'indice della voce
    def item_under(ptr, y, x)
      selected = FFI::NcInput.new
      return nil if FFI.ncmenu_selected(ptr, selected).nil?

      sec = @sections[selected[:ypx]]
      dimy, dimx = plane_dims
      body = sec[:bodycols]
      left = sec[:xoff].negative? ? dimx + sec[:xoff] - 2 : sec[:xoff]
      left = dimx - (body + 4) if left + body + 2 >= dimx
      return nil if left.negative?

      index = @bottom ? y - (dimy - sec[:items].size) + 2 : y - 2
      return nil unless x.between?(left + 1, left + body) && index.between?(0, sec[:items].size - 1) && sec[:enabled][index]

      [sec, index]
    end

    # @return [Item, nil] nil per un separatore
    def mirror_item(section, item, where)
      case item
      when nil then nil
      when String then Item.new(section, text!(item, where), nil)
      when Hash
        item = Util.hash!(item, where)
        extra = item.keys.reject { |k| Symbol === k && (k == :desc || k == :shortcut) }
        unless extra.empty?
          raise ArgumentError, "#{where}: chiavi sconosciute [#{extra.map { |k| Util.shown(k) }.join(", ")}]"
        end

        Item.new(section, text!(item[:desc], "#{where}[:desc]"), shortcut!(item[:shortcut], "#{where}[:shortcut]", item: true))
      else raise TypeError, "#{where} deve essere una String, un Hash o nil (separatore), non #{Util.class_name(item)}"
      end
    end

    # Scorciatoia come notcurses produce l'evento del tasto (in.c:490-498):
    # lettera ASCII minuscola resa maiuscola con Ctrl, Shift o CapsLock,
    # evtype :press, y = x = ypx = xpx = 0 (Input.synthesize).
    def shortcut!(input, where, item:)
      return nil if NilClass === input
      raise TypeError, "#{where} deve essere Notcurses::Input o nil, non #{Util.class_name(input)}" unless Input === input

      id = input.id
      raise ArgumentError, "#{where}: un Input con id 0 non è una scorciatoia (usa nil)" if id.zero?
      if item && !(id.between?(0x20, 0x7ff) && !id.between?(0x7f, 0x9f))
        raise ArgumentError, "#{where}: la scorciatoia di una voce deve essere un carattere stampabile sotto U+0800 " \
                             "(notcurses 3.0.18 scrive oltre il buffer della descrizione), non #{format("0x%x", id)}"
      end
      modifiers = input.modifiers
      upcase = modifiers.anybits?(FFI::NCKEY_MOD_CTRL | FFI::NCKEY_MOD_SHIFT | FFI::NCKEY_MOD_CAPSLOCK)
      id -= 0x20 if upcase && id.between?(0x61, 0x7a)
      Input.synthesize(id, modifiers: modifiers)
    end

    # Vettore C delle voci di una sezione. Ogni voce porta in ypx/xpx della
    # sua scorciatoia, campi che il C non usa per le voci, la posizione
    # (sezione, voce): ncmenu_selected ricopia la scorciatoia, e il wrapper
    # riconosce la voce, e la sezione aperta, anche con descrizioni ripetute.
    def c_items(items, si, keep)
      vec = ::FFI::MemoryPointer.new(FFI::NcMenuItem, items.size)
      keep << vec
      items.each_with_index do |item, ii|
        next if item.nil? # separatore: desc NULL

        entry = FFI::NcMenuItem.new(vec + (ii * FFI::NcMenuItem.size))
        entry[:desc] = c_text(item.desc, keep)
        put_input(entry[:shortcut], item.shortcut) if item.shortcut
        entry[:shortcut][:ypx] = si
        entry[:shortcut][:xpx] = ii
      end
      vec
    end

    # Copia l'evento nella struct ncinput annidata dst.
    def put_input(dst, input)
      Guard.run do
        dst.to_ptr.put_bytes(0, input.to_ffi.to_ptr.get_bytes(0, FFI::NcInput.size))
      end
    end

    # @return [Item, nil] voce con la posizione copiata dal C in ni; nil se
    #   desc è NULL o la voce è disabilitata
    def item_at(desc, ni)
      return nil if desc.nil?

      sec = ni[:ypx].negative? ? nil : @sections[ni[:ypx]]
      return nil if sec.nil? || ni[:xpx].negative? || !sec[:enabled][ni[:xpx]]

      sec[:items][ni[:xpx]]
    end

    # Il C srotola una sezione solo se ha un nome e il suo contatore (voci
    # abilitate più separatori, menu.c:178) è positivo.
    def unrollable?(index)
      sec = @sections[index]
      !sec.nil? && sec[:enabled].any? { |state| state != false }
    end

    def any_unrollable? = @sections.each_index.any? { |i| unrollable?(i) }

    # ncmenu_nextitem e ncmenu_previtem senza sezioni aperte srotolano la
    # sezione 0; se non si può aprire leggono e scrivono sections[-1]
    # (menu.c:599, 620). Senza una voce selezionata il wrapper apre prima la
    # prima sezione che si può aprire.
    def item_move_ready?(ptr)
      return true if unrollable?(0) || !FFI.ncmenu_selected(ptr, nil).nil?

      first = @sections.each_index.find { |i| unrollable?(i) }
      return false if first.nil?

      Util.check!(FFI.ncmenu_unroll(ptr, first), WidgetError, "ncmenu_unroll")
      true
    end

    # Posizione della prima sezione con quel nome e della sua prima voce con
    # quella descrizione, come le cerca il C.
    def locate!(section, item)
      name = Util.string!(section, "section")
      desc = Util.string!(item, "item")
      si = @sections.index { |sec| sec && sec[:name] == name }
      raise ArgumentError, "sezione #{Util.shown(section)} inesistente" if si.nil?

      ii = @sections[si][:items].index { |entry| entry&.desc == desc }
      raise ArgumentError, "voce #{Util.shown(item)} inesistente nella sezione #{Util.shown(section)}" if ii.nil?

      [si, ii]
    end
  end
end
