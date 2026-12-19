# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Selettore multiplo (+ncmultiselector+): elenco di opzioni con una casella
  # ciascuna; lo spazio commuta la voce corrente, frecce, PagSu/PagGiù, rotella
  # e clic spostano la voce corrente. L'elenco è fisso: il C non permette di
  # aggiungere o togliere voci.
  #
  # Il widget prende possesso del piano ricevuto (vedi {Widget}): lo
  # ridimensiona alle righe e colonne che servono, lo ridisegna a ogni
  # cambiamento e lo distrugge alla chiusura (i figli del piano passano al suo
  # genitore). I metodi ridisegnano senza fare render: chiama {Context#render}.
  # Il piano deve mantenere almeno 2 righe: con una sola riga il disegno del
  # C non finisce (vedi {#offer_input}).
  # Caselle, frecce e bordi sono disegnati in UTF-8 anche su un terminale che
  # non lo supporta (3.0.18).
  #
  # @example
  #   plane = nc.stdplane.create_child(rows: 1, cols: 1, y: 1, x: 1)
  #   ms = Notcurses::MultiSelector.new(plane, items: [['pane', '1 €', true], ['latte', '2 €']])
  #   ms.offer_input(Notcurses::Input.synthesize(' '.ord))
  #   ms.selected #=> [false, false]
  class MultiSelector
    include Widget
    extend Resource::ClassMethods

    # Crea il selettore multiplo sul piano (+ncmultiselector_create+) e lo
    # disegna.
    #
    # @param plane [Plane] piano posseduto dal wrapper, non lo stdplane e non
    #   già di un widget: passa al widget. Il suo genitore (per una radice, il
    #   piano stesso) deve avere almeno 5 righe (7 con title) e le colonne che
    #   servono: il wrapper lo controlla prima, perché il C distruggerebbe il piano
    # @param items [Array<String, Array>, Hash{String => String}] voci, almeno
    #   una: una String (opzione), un Array [opzione, descrizione = "",
    #   selezionata = false] (descrizione nil = vuota), oppure un Hash opzione
    #   => descrizione
    # @param title [String, nil] titolo, in un riquadro sopra il corpo
    # @param secondary [String, nil] testo sul bordo superiore del corpo
    # @param footer [String, nil] testo sul bordo inferiore del corpo
    # @param max_display [Integer] voci visibili al massimo, 0..UINT_MAX (0 = tutte)
    # @param op_channels [Channels, Integer] colori delle opzioni (la voce
    #   corrente li inverte)
    # @param desc_channels [Channels, Integer] colori delle descrizioni e delle caselle
    # @param title_channels [Channels, Integer] colori del titolo
    # @param foot_channels [Channels, Integer] colori di secondary e footer
    # @param box_channels [Channels, Integer] colori dei bordi
    # @raise [WidgetError] se il genitore è troppo piccolo; se
    #   +ncmultiselector_create+ fallisce (il piano risulta distrutto); se il
    #   piano è lo stdplane, è già di un widget o non è posseduto; dentro un
    #   callback chiamato da notcurses
    # @raise [TypeError, ArgumentError] se un'opzione non è valida (anche items
    #   vuoto: con 0 voci lo spazio va in segfault, selector.c:818)
    # @raise [ClosedError] se il piano è chiuso
    # @raise [Exception] l'eccezione di un callback Ruby di resize di un figlio
    #   del piano: il resize fallito fa fallire la creazione
    def initialize(plane, items:, title: nil, secondary: nil, footer: nil, max_display: 0,
      op_channels: 0, desc_channels: 0, title_channels: 0, foot_channels: 0, box_channels: 0)
      Guard.run do
        claim_plane!(plane)
        ctx = Util.context_of(plane)
        ctx.check_not_in_callback!("MultiSelector.new", WidgetError)
        entries = item_entries(items)
        title = text!(title, "title") unless NilClass === title
        secondary = text!(secondary, "secondary") unless NilClass === secondary
        footer = text!(footer, "footer") unless NilClass === footer
        keep = [] # MemoryPointer delle stringhe: il C le copia durante la chiamata
        opts = FFI::NcMultiselectorOptions.new
        opts[:title] = c_text(title, keep)
        opts[:secondary] = c_text(secondary, keep)
        opts[:footer] = c_text(footer, keep)
        # una voce azzerata in più (option NULL) termina il vettore
        vec = ::FFI::MemoryPointer.new(FFI::NcMselectorItem, entries.size + 1)
        entries.each_with_index do |(option, desc, on), i|
          item = FFI::NcMselectorItem.new(vec + (i * FFI::NcMselectorItem.size))
          item[:option] = c_text(option, keep)
          item[:desc] = c_text(desc, keep)
          item[:selected] = on
        end
        opts[:items] = vec
        opts[:maxdisplay] = Util.uint!(max_display, "max_display")
        opts[:opchannels] = Util.channels_value(op_channels, "op_channels")
        opts[:descchannels] = Util.channels_value(desc_channels, "desc_channels")
        opts[:titlechannels] = Util.channels_value(title_channels, "title_channels")
        opts[:footchannels] = Util.channels_value(foot_channels, "foot_channels")
        opts[:boxchannels] = Util.channels_value(box_channels, "box_channels")
        check_room!(plane, entries, title, secondary, footer)
        ptr = FFI.ncmultiselector_create(Util.ptr_of(plane, Plane, "plane"), opts)
        if ptr.null?
          plane_destroyed_on_failure!(plane)
          ctx.raise_callback_errors!
          raise WidgetError, "ncmultiselector_create ha restituito NULL (il piano è stato distrutto)"
        end
        attach!(ptr, plane)
        @count = entries.size
      end
    end

    # Piano del widget (+ncmultiselector_plane+): lo stesso Plane passato a
    # {#initialize}.
    #
    # @return [Plane]
    # @raise [ClosedError] se il widget è chiuso
    def plane = Guard.run { @context.plane_for(FFI.ncmultiselector_plane(to_ptr)) }

    # Stato delle caselle (+ncmultiselector_selected+), nell'ordine delle voci.
    # Con notcurses 3.0.17 la voce 0 risulta sempre false: quella versione non
    # la scrive (+while(--count)+, corretto nella 3.0.18 in selector.c:1006).
    #
    # @return [Array<Boolean>] un elemento per voce
    # @raise [WidgetError] se +ncmultiselector_selected+ fallisce
    # @raise [ClosedError] se il widget è chiuso
    def selected
      Guard.run do
        buf = ::FFI::MemoryPointer.new(:bool, @count)
        Util.check!(FFI.ncmultiselector_selected(to_ptr, buf, @count), WidgetError, "ncmultiselector_selected")
        buf.get_array_of_uint8(0, @count).map { |b| b != 0 }
      end
    end

    # Passa un evento al widget (+ncmultiselector_offer_input+): lo spazio
    # commuta la voce corrente; frecce su e giù e rotella spostano la voce
    # corrente di una, PagSu e PagGiù di una pagina; un clic (rilascio del
    # tasto 1) sulle frecce di scorrimento o su una voce la rende corrente. I
    # rilasci dei tasti e Invio non sono consumati. Ridisegna il piano, senza
    # render.
    #
    # @param input [Input] evento, per esempio da {Context#get}
    # @return [Boolean] true se il widget ha consumato l'evento; false anche
    #   per un evento vuoto (id 0 o 0xffffffff)
    # @raise [TypeError] se input non è un Input
    # @raise [WidgetError] se il piano del widget ha una sola riga, prima
    #   della chiamata C: in 3.0.18 il ciclo del disegno confronta un unsigned
    #   con righe - 2 e gira circa 2^32 volte (selector.c:696)
    # @raise [ClosedError] se il widget è chiuso
    def offer_input(input)
      Guard.run do
        to_ptr # ClosedError prima degli errori dell'evento (ICH-789)
        ni = input_struct(input)
        ptr = to_ptr
        rows = FFI.ncplane_dim_y(FFI.ncmultiselector_plane(ptr))
        raise WidgetError, "il piano del MultiSelector deve avere almeno 2 righe (ne ha #{rows})" if rows < 2
        return false if ni.nil?

        FFI.ncmultiselector_offer_input(ptr, ni)
      end
    end

    private

    def destroy_native = Guard.run { FFI.ncmultiselector_destroy(to_ptr) }

    # @return [Array<Array(String, String, Boolean)>] terne validate [opzione,
    #   descrizione, selezionata]; la descrizione nil diventa "" (con NULL il
    #   create va in segfault, selector.c:942, 951)
    def item_entries(items)
      unless Array === items || Hash === items
        raise TypeError, "items deve essere un Array o un Hash, non #{Util.class_name(items)}"
      end

      # copia del core: i metodi di una sottoclasse di Array o Hash sono codice dell'utente (ICH-789)
      items = (Hash === items) ? Util.hash!(items, "items").to_a : Util.array!(items, "items")
      raise ArgumentError, "items deve avere almeno una voce (con 0 voci lo spazio va in segfault in 3.0.18)" if items.empty?

      items.each_with_index.map do |item, i|
        item = [item] if String === item
        item = Util.array!(item, "items[#{i}]") if Array === item
        unless Array === item && item.size.between?(1, 3)
          raise TypeError,
            "items[#{i}] deve essere una String o [opzione, descrizione, selezionata], non #{Util.shown(item)}"
        end

        option, desc, on = item
        [text!(option, "items[#{i}] (opzione)"), text!(desc || "", "items[#{i}] (descrizione)"),
          Util.bool!((NilClass === on) ? false : on, "items[#{i}] (selezionata)")]
      end
    end

    # +ncmultiselector_create+ fallisce, e distrugge il piano, se il genitore
    # non ha le righe o le colonne che servono (selector.c:865-880).
    def check_room!(plane, entries, title, secondary, footer)
      Guard.run do
        parent = FFI.ncplane_parent(Util.ptr_of(plane, Plane, "plane"))
        rows = FFI.ncplane_dim_y(parent)
        cols = FFI.ncplane_dim_x(parent)
        need_rows = (NilClass === title) ? 5 : 7
        longest = entries.map { |option, desc, _| width(option) + width(desc) }.max
        need_cols = [longest + 7, width(secondary) + 2, width(footer) + 2, width(title) + 4].max
        return if rows >= need_rows && cols >= need_cols

        raise WidgetError, "il genitore del piano (#{rows}x#{cols}) è troppo piccolo per il selettore multiplo " \
                           "(servono #{need_rows} righe e #{need_cols} colonne)"
      end
    end

    # Colonne di un testo già validato, 0 per nil.
    def width(text) = (NilClass === text) ? 0 : FFI.ncstrwidth(text, nil, nil)
  end
end
