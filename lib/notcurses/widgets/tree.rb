# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Albero di voci navigabile (+struct nctree*+): voci annidate, una delle
  # quali ha il fuoco; il blocco dato a {#initialize} disegna le voci visibili.
  #
  # Voci. +items+ è un Array: ogni elemento è una foglia (un oggetto qualsiasi
  # che non sia un Array o un Hash) oppure un Hash, in cui ogni coppia
  # +valore => figli+ è una voce con i suoi figli (un Array o un Hash dello
  # stesso formato, anche vuoti). Una voce si indica con il suo percorso: un
  # Array di indici, uno per livello ([1, 0] è il primo figlio della seconda
  # voce).
  #
  # @example
  #   items = ['README', { 'lib' => ['notcurses.rb', { 'widgets' => ['tree.rb'] }] }]
  #   tree = Notcurses::Tree.new(plane, items: items, indent: 2) do |item_plane, value, distance|
  #     next 0 unless item_plane # voce uscita dallo schermo
  #     item_plane.putstr(distance.zero? ? "> #{value}" : value.to_s, y: 0, x: 0)
  #     1
  #   end
  #   tree.next
  #   tree.redraw
  #
  # Disegno. Il blocco riceve +(plane, value, distance)+: il piano della voce,
  # vuoto, largo quanto l'albero meno l'indentazione e alto quanto lo spazio
  # rimasto nella direzione di disegno (per la voce con il fuoco, disegnata
  # per prima, quanto l'albero); il valore della voce; la distanza
  # dalla voce con il fuoco (0 = il fuoco, negativa per le voci sopra,
  # positiva per quelle sotto). Il blocco restituisce le righe usate (Integer,
  # ridotto a 1..righe del piano) e il piano viene ridotto a quelle righe. Per
  # una voce sopra il fuoco che non entra, il blocco può scegliere la parte
  # finale del suo contenuto. Una voce spinta fuori dallo schermo riceve plane
  # nil (notcurses ha appena distrutto il suo piano) e il ritorno non conta.
  # Il piano vale solo durante il blocco. Dentro il blocco non si possono
  # chiamare i metodi dell'albero, creare widget né distruggere piani
  # (WidgetError). break, return e throw non possono uscire dal blocco
  # attraverso il C: diventano una LocalJumpError, che esce come
  # un'eccezione del blocco.
  #
  # Ridisegno: come in notcurses, disegnano solo {#initialize} e {#redraw};
  # gli altri metodi cambiano lo stato e lasciano il ridisegno al chiamante.
  #
  # Riga del fuoco. Le voci possono avere altezze diverse. A ogni {#redraw}
  # la voce con il fuoco resta nella riga in cui era nell'ultimo disegno; se
  # lì non sta intera, l'albero scorre solo quanto serve per mostrarla tutta.
  # Una voce che non era disegnata entra dal fondo se viene dopo la voce che
  # aveva il fuoco nell'ultimo disegno, dall'alto se viene prima (se quella
  # voce è stata cancellata, vale il posto che aveva). Sopra la
  # prima voce non restano righe vuote. In fondo non restano righe vuote se
  # sopra ci sono voci nascoste o tagliate, per esempio dopo {#add},
  # {#delete} o un resize: la voce con il fuoco scende di quelle righe (una
  # voce è tagliata quando il blocco restituisce più righe di quelle del suo
  # piano). Finché le voci entrano tutte nel
  # piano, ogni voce sta quindi nella riga data dalle altezze delle voci
  # sopra. Conta solo il fuoco al momento del disegno: vale lo stesso dopo
  # più {#next} e {#prev}, {#goto}, {#add} e {#delete}. Una voce più alta
  # dell'albero mostra le prime righe.
  #
  # Ciclo di vita: l'albero prende possesso del piano e lo distrugge con
  # {#close} (i figli del piano passano al suo genitore). Nel C non è legato
  # al piano: il {Context} lo chiude prima di +notcurses_stop+ e di
  # {Context#drop_planes}.
  #
  # Bug di 3.0.18 aggirati dal wrapper:
  # - +nctree_del+ legge +spec[-1]+ come ultimo indice (tree.c:253): il
  #   wrapper mette l'ultimo indice davanti al vettore;
  # - dopo +nctree_add+ (realloc, tree.c:182-186) e +nctree_del+ il fuoco del
  #   C punta a memoria liberata: il wrapper riporta il fuoco sulla stessa
  #   voce (HOME più +nctree_next+), o sulla voce che prende il posto di
  #   quella cancellata;
  # - +nctree_focused+, +nctree_next+, +nctree_prev+ e +nctree_offer_input+
  #   su un albero vuoto dereferenziano NULL (tree.c:351,398,607): il wrapper
  #   non chiama il C;
  # - +nctree_del+ con il percorso vuoto causa un double free (tree.c:250):
  #   rifiutato;
  # - +nctree_goto+ è uno stub (tree.c:610-616): {#goto} è scritto in Ruby;
  # - le voci di più righe sopra il fuoco si sovrapponevano e i piani già
  #   creati non cambiavano altezza né larghezza (tree.c:419-456): il wrapper
  #   impila le voci da sé e le adatta alla larghezza corrente dell'albero;
  # - con voci di altezze diverse la riga del fuoco si spostava: +nctree_prev+
  #   toglie alla riga l'altezza della voce che perde il fuoco e
  #   +nctree_next+ la ferma all'ultima riga del piano, dove una voce di più
  #   righe resta tagliata (tree.c:349-361,396-408): il wrapper sceglie la
  #   riga da sé (vedi "Riga del fuoco");
  # - un'indentazione più larga del piano crea piani di larghezza negativa
  #   (tree.c:444): rifiutata.
  class Tree
    include Widget
    extend Resource::ClassMethods

    # Terminatore dei percorsi del C.
    UINT_MAX = 0xffff_ffff
    private_constant :UINT_MAX

    # Voce interna: id (il curry passato al C), valore dell'utente, figli.
    Node = Struct.new(:id, :value, :children)
    private_constant :Node

    # Crea l'albero sul piano (+nctree_create+) e lo disegna una prima volta.
    #
    # @param plane [Plane] piano dell'albero, posseduto dal wrapper; diventa
    #   dell'albero (non lo stdplane, non il piano di un altro widget)
    # @param items [Array, Hash] voci (vedi la descrizione della classe)
    # @param indent [Integer] colonne di indentazione per livello, 0..INT_MAX;
    #   l'indentazione della voce più profonda deve stare nel piano
    # @param draw [#call, nil] alternativa al blocco, utile con +open+:
    #   +call(plane, value, distance)+
    # @yieldparam plane [Plane, nil] piano della voce, nil se la voce esce dallo schermo
    # @yieldparam value [Object] valore della voce
    # @yieldparam distance [Integer] distanza dalla voce con il fuoco
    # @yieldreturn [Integer] righe usate
    # @raise [ArgumentError] senza blocco né draw: (o con entrambi), con voci o
    #   indent non validi, con un'indentazione che non entra nel piano, o se il
    #   blocco sposta una voce troppo a sinistra (vedi {#redraw})
    # @raise [TypeError] se plane non è un Plane, le voci non sono Array/Hash o
    #   draw: non risponde a call
    # @raise [WidgetError] se il piano non si può dare all'albero (stdplane,
    #   piano di un widget, piano preso in prestito); dentro un callback
    #   chiamato da notcurses (piano intatto); se +nctree_create+ fallisce (in
    #   quel caso notcurses ha distrutto il piano)
    # @raise [Exception] l'eccezione del blocco durante il primo disegno: in
    #   quel caso l'albero viene distrutto, con il piano
    # @raise [ClosedError] se il piano è chiuso
    def initialize(plane, items: [], indent: 0, draw: nil, &block)
      Guard.run do
        raise ArgumentError, "passa il blocco di disegno oppure draw:, non entrambi" if draw && block

        draw ||= block
        raise ArgumentError, "Tree.new richiede un blocco che disegna le voci (oppure draw:)" if NilClass === draw
        raise TypeError, "draw: deve rispondere a call, non #{Util.class_name(draw)}" unless draw.respond_to?(:call)

        claim_plane!(plane)
        Util.context_of(plane).check_not_in_callback!("Tree.new", WidgetError)
        Util.integer!(indent, "indent", Util::NONNEG_INT)
        @context = Util.context_of(plane)
        @tree_plane = plane
        @draw = draw
        @indent = indent
        @drawing = false
        @next_id = 0
        @rows = {} # id della voce => riga, dall'ultimo disegno riuscito
        @pass = {} # lo stesso, per il disegno in corso
        @nodes = {}
        @roots = build_nodes(items, "items")
        check_indent!(max_depth(@roots), FFI.ncplane_dim_x(Util.ptr_of(plane, Plane, "plane")), ArgumentError)
        fn = ::FFI::Function.new(:int, %i[pointer pointer int]) { |pl, curry, dist| draw_item(pl, curry, dist) }
        @callbacks = [fn]
        keep = []
        opts = FFI::NcTreeOptions.new
        opts[:items] = item_array(@roots, keep)
        opts[:count] = @roots.size
        opts[:nctreecb] = fn
        opts[:indentcols] = indent
        ptr = FFI.nctree_create(Util.ptr_of(plane, Plane, "plane"), opts)
        if ptr.null?
          plane_destroyed_on_failure!(plane)
          raise WidgetError, "nctree_create ha restituito NULL"
        end

        attach!(ptr, plane, owns_plane: true)
        @rows = @pass
        @focus_id = @roots.first&.id
        return if @context.callback_errors.empty?

        close_now # subito anche in un gestore trap: il widget non è mai uscito da new
        @context.raise_callback_errors!
      end
    end

    # Ridisegna le voci visibili (+nctree_redraw+), chiamando il blocco per
    # ognuna. La riga della voce con il fuoco la sceglie il wrapper (vedi
    # "Riga del fuoco" nella classe). Se il disegno lascia righe vuote sopra
    # la prima voce, il wrapper disegna ancora senza quelle righe, finché ne
    # restano; se lascia righe vuote in fondo con voci nascoste o tagliate
    # sopra, disegna ancora con il fuoco più in basso. In questi casi il
    # blocco viene chiamato più volte per le voci visibili.
    #
    # @return [self]
    # @raise [WidgetError] se +nctree_redraw+ fallisce, se il piano è troppo
    #   stretto per l'indentazione della voce più profonda, o dentro il blocco
    # @raise [Exception] l'eccezione sollevata dal blocco (il disegno si ferma
    #   lì; l'albero resta utilizzabile)
    # @raise [ArgumentError] se il blocco sposta una voce così a sinistra che il
    #   suo piano, largo fino al bordo destro dell'albero, avrebbe più di
    #   2^31 - 1 celle (vedi {Plane#resize}). La voce torna nella colonna di
    #   prima e l'albero resta utilizzabile
    # @raise [ClosedError] se l'albero è chiuso
    def redraw
      Guard.run do
        ptr = idle!
        cols = FFI.ncplane_dim_x(Util.ptr_of(@plane, Plane, "plane"))
        check_indent!(max_depth(@roots), cols, WidgetError)
        rc = draw_pass(ptr)
        unless rc.zero? || @nodes.empty?
          # la riga attiva del C può essere oltre il piano dopo un resize (tree.c:522)
          refocus(ptr, focused_node(ptr).id)
          rc = draw_pass(ptr)
        end
        Util.check!(rc, WidgetError, "nctree_redraw")
        return self if @nodes.empty?

        focus = focused_node(ptr).id
        close_top_gap(ptr, focus)
        # righe vuote in fondo con voci nascoste o tagliate sopra: il fuoco scende di quelle righe, una volta sola
        free = FFI.ncplane_dim_y(Util.ptr_of(@plane, Plane, "plane")) - @frontier_bottom
        if free.positive? && (@cut_above || !@pass.key?(@roots.first.id))
          Util.check!(draw_pass(ptr, @pass.fetch(focus) + free), WidgetError, "nctree_redraw")
          close_top_gap(ptr, focus) # le voci sopra possono usare meno righe di quelle liberate
        end
        @rows = @pass
        @focus_id = focus
        self
      end
    end

    # Passa un evento all'albero (+nctree_offer_input+): frecce su e giù,
    # PgUp e PgDn (una voce), Home (prima voce), End (ultima). Non ridisegna:
    # chiama {#redraw}.
    #
    # @param input [Input] evento
    # @return [Boolean] true se l'evento è stato consumato; false per gli
    #   altri eventi, per i rilasci di tasto e su un albero vuoto
    # @raise [TypeError] se input non è un Input
    # @raise [WidgetError] dentro il blocco di disegno
    # @raise [ClosedError] se l'albero è chiuso
    def offer_input(input)
      raise TypeError, "input deve essere Notcurses::Input, non #{Util.class_name(input)}" unless Input === input

      Guard.run do
        idle! # ClosedError prima dell'evento (ICH-789)
        return false if @nodes.empty?

        # l'evento si legge prima della lettura del puntatore usata dal C (ICH-789)
        ni = input.to_ffi
        raise TypeError, "input.to_ffi deve essere Notcurses::FFI::NcInput, non #{Util.class_name(ni)}" unless FFI::NcInput === ni

        FFI.nctree_offer_input(idle!, ni)
      end
    end

    # Valore della voce con il fuoco (+nctree_focused+).
    #
    # @return [Object, nil] nil se l'albero è vuoto
    # @raise [WidgetError] dentro il blocco di disegno
    # @raise [ClosedError] se l'albero è chiuso
    def focused
      Guard.run do
        ptr = idle!
        @nodes.empty? ? nil : focused_node(ptr).value
      end
    end

    # Percorso della voce con il fuoco.
    #
    # @return [Array<Integer>, nil] nil se l'albero è vuoto
    # @raise [WidgetError] dentro il blocco di disegno
    # @raise [ClosedError] se l'albero è chiuso
    def focused_path
      Guard.run do
        ptr = idle!
        @nodes.empty? ? nil : path_of(focused_node(ptr).id)
      end
    end

    # Sposta il fuoco sulla voce successiva in pre-ordine: il primo figlio, poi
    # il fratello, poi il fratello di un antenato (+nctree_next+). All'ultima
    # voce il fuoco non cambia. Non ridisegna.
    #
    # @return [Object, nil] valore della voce con il fuoco; nil se l'albero è vuoto
    # @raise [WidgetError] dentro il blocco di disegno
    # @raise [ClosedError] se l'albero è chiuso
    def next
      Guard.run do
        ptr = idle!
        @nodes.empty? ? nil : @nodes.fetch(FFI.nctree_next(ptr).address).value
      end
    end

    # Sposta il fuoco sulla voce precedente in pre-ordine (+nctree_prev+).
    # Alla prima voce il fuoco non cambia. Non ridisegna.
    #
    # @return [Object, nil] valore della voce con il fuoco; nil se l'albero è vuoto
    # @raise [WidgetError] dentro il blocco di disegno
    # @raise [ClosedError] se l'albero è chiuso
    def prev
      Guard.run do
        ptr = idle!
        @nodes.empty? ? nil : @nodes.fetch(FFI.nctree_prev(ptr).address).value
      end
    end

    # Sposta il fuoco sulla voce del percorso. Scritto in Ruby: +nctree_goto+
    # di 3.0.18 è uno stub che non sposta il fuoco (tree.c:610-616). Il
    # wrapper porta il fuoco sulla prima voce e poi lo avanza con
    # +nctree_next+. Non ridisegna.
    #
    # @param path [Array<Integer>] percorso di una voce esistente
    # @return [Object] valore della voce
    # @raise [ArgumentError, TypeError] se il percorso non è valido
    # @raise [WidgetError] dentro il blocco di disegno
    # @raise [ClosedError] se l'albero è chiuso
    def goto(path)
      Guard.run do
        idle! # ClosedError prima degli errori del percorso (ICH-789)
        p = path!(path)
        ptr = idle! # riletto dopo il percorso dell'utente (ICH-789)
        node = node_at(p)
        refocus(ptr, node.id)
        node.value
      end
    end

    # Aggiunge una voce senza figli nella posizione del percorso
    # (+nctree_add+): l'ultimo indice va da 0 al numero dei fratelli (in fondo).
    # Il fuoco resta sulla voce che lo aveva; in un albero vuoto passa alla
    # nuova voce. Non ridisegna.
    #
    # @param path [Array<Integer>] posizione della nuova voce
    # @param value [Object] valore della voce
    # @return [self]
    # @raise [ArgumentError, TypeError] se il percorso non è valido, o se
    #   l'indentazione del nuovo livello non entra nel piano
    # @raise [WidgetError] se +nctree_add+ fallisce, o dentro il blocco di disegno
    # @raise [ClosedError] se l'albero è chiuso
    def add(path, value)
      Guard.run do
        idle! # ClosedError prima degli errori del percorso (ICH-789)
        p = path!(path, insert: true)
        cols = FFI.ncplane_dim_x(Util.ptr_of(@plane, Plane, "plane")) # letto prima del puntatore usato dal C (ICH-789)
        check_indent!(p.size, cols, ArgumentError)
        ptr = idle! # riletto dopo il percorso e la larghezza dell'utente (ICH-789)
        focus_id = @nodes.empty? ? nil : focused_node(ptr).id
        node = new_node(value, [])
        item = FFI::NcTreeItem.new
        item[:curry] = ::FFI::Pointer.new(node.id)
        item[:subs] = ::FFI::Pointer::NULL
        item[:subcount] = 0
        spec = ::FFI::MemoryPointer.new(:uint, p.size + 1)
        spec.write_array_of_uint(p + [UINT_MAX])
        rc = FFI.nctree_add(ptr, spec, item)
        if rc.negative?
          @nodes.delete(node.id)
          raise WidgetError, "nctree_add fallita (#{rc})"
        end

        level(p[0...-1]).insert(p.last, node)
        refocus(ptr, focus_id || node.id)
        self
      end
    end

    # Cancella la voce del percorso e tutti i suoi discendenti (+nctree_del+),
    # con i loro piani. Se il fuoco era dentro la parte cancellata passa alla
    # voce che prende il suo posto in pre-ordine (o all'ultima). Non ridisegna.
    #
    # @param path [Array<Integer>] percorso di una voce esistente, non vuoto
    # @return [self]
    # @raise [ArgumentError, TypeError] se il percorso non è valido (anche
    #   vuoto: in 3.0.18 porta a un double free)
    # @raise [WidgetError] se +nctree_del+ fallisce, o dentro il blocco di disegno
    # @raise [ClosedError] se l'albero è chiuso
    def delete(path)
      Guard.run do
        idle! # ClosedError prima degli errori del percorso (ICH-789)
        p = path!(path)
        ptr = idle! # riletto dopo il percorso dell'utente (ICH-789)
        victim = node_at(p)
        gone = preorder([victim]).map(&:id)
        focus_id = focused_node(ptr).id
        index = preorder(@roots).index(victim)
        # nctree_del legge spec[-1] come ultimo indice (tree.c:253): l'ultimo indice va anche davanti
        buf = ::FFI::MemoryPointer.new(:uint, p.size + 2)
        buf.write_array_of_uint([p.last] + p + [UINT_MAX])
        rc = FFI.nctree_del(ptr, buf + ::FFI.type_size(:uint))
        @context.planes_destroyed!
        Util.check!(rc, WidgetError, "nctree_del")
        level(p[0...-1]).delete_at(p.last)
        gone.each { |id| @nodes.delete(id) }
        return self if @roots.empty?

        order = preorder(@roots)
        # il fuoco dell'ultimo disegno non c'è più: in follows_last_focus? vale la voce che lo precedeva
        @focus_id = index.zero? ? nil : order[index - 1].id if gone.include?(@focus_id)
        focus_id = order[[index, order.size - 1].min].id if gone.include?(focus_id)
        refocus(ptr, focus_id)
        self
      end
    end

    # @return [Integer] numero di voci, a tutti i livelli
    # @raise [ClosedError] se l'albero è chiuso
    def count
      Guard.run do
        to_ptr
        @nodes.size
      end
    end
    alias_method :size, :count

    # @return [Boolean] true se l'albero non ha voci
    # @raise [ClosedError] se l'albero è chiuso
    def empty? = count.zero?

    # Piano dell'albero (+nctree_plane+): quello dato a {#initialize}.
    #
    # @return [Plane]
    # @raise [ClosedError] se l'albero è chiuso
    def plane = Guard.run { @context.plane_for(FFI.nctree_plane(to_ptr)) }

    private

    def destroy_native
      Guard.run do
        FFI.nctree_destroy(@ptr)
      end
    end

    # Puntatore dell'albero, fuori dal blocco di disegno.
    def idle!
      Guard.run do
        raise WidgetError, "Notcurses::Tree: metodo non permesso dentro il blocco di disegno" if @drawing

        to_ptr
      end
    end

    # Un disegno del C. focus_row forza la riga della voce con il fuoco.
    # @return [Integer] esito di nctree_redraw
    def draw_pass(ptr, focus_row = nil)
      @pass = {}
      @cut_above = false # una voce sopra il fuoco ha chiesto più righe di quelle libere
      @focus_row = focus_row
      rc = FFI.nctree_redraw(ptr)
      @context.planes_destroyed!
      @context.raise_callback_errors!
      rc
    ensure
      @focus_row = nil
    end

    # Ridisegna finché sopra la prima voce restano righe vuote. Ogni disegno
    # alza il fuoco di almeno una riga: i disegni sono al massimo quante le
    # righe del piano.
    def close_top_gap(ptr, focus)
      while (gap = @pass[@roots.first.id])&.positive?
        Util.check!(draw_pass(ptr, @pass.fetch(focus) - gap), WidgetError, "nctree_redraw")
      end
    end

    # Trampolino di nctreecb. Il wrapper decide da sé la posizione delle voci:
    # il C mette le voci sopra il fuoco a partire dalla loro prima riga, non
    # cambia l'altezza dei piani già creati e sbaglia la riga del fuoco
    # (vedi focus_row). Le frontiere seguono quelle del C, che le ricalcola
    # dalla posizione finale dei piani (tree.c:469-474).
    def draw_item(plane_ptr, curry, distance)
      Util.guard(@context.callback_errors, -1) do
        @context.planes_destroyed! if plane_ptr.null? # il C ha appena distrutto il piano della voce
        node = @nodes.fetch(curry.address)
        avail = prepare_item(plane_ptr, distance) unless plane_ptr.null?
        @drawing = true
        rows = begin
          @context.callback_scope { @draw.call(@context.plane_for(plane_ptr), node.value, distance) }
        ensure
          @drawing = false
        end
        place_item(plane_ptr, rows, distance, avail, node.id) unless plane_ptr.null?
        0
      end
    end

    # Piano vuoto alto quanto lo spazio libero nella direzione di disegno. Il
    # fuoco (distance 0) arriva per primo e ha tutto l'albero: la sua riga si
    # sceglie dopo, quando il blocco ha detto quante righe usa.
    # @return [Integer] righe disponibili
    def prepare_item(ptr, distance)
      height = FFI.ncplane_dim_y(@tree_plane.address_ptr)
      avail = if distance.zero?
        height
      elsif distance.negative?
        @frontier_top + 1
      else
        height - @frontier_bottom
      end
      raise WidgetError, "nctree: nessuna riga libera per la voce (distance #{distance})" unless avail.positive?

      resize_item(ptr, avail)
      FFI.ncplane_erase(ptr)
      avail
    end

    # Riduce il piano alle righe usate e lo mette nella riga del fuoco o
    # contro la sua frontiera.
    def place_item(ptr, rows, distance, avail, id)
      # Integer === e non is_a?: il puntatore del piano della voce è già letto (ICH-780)
      raise TypeError, "il blocco del Tree deve restituire le righe usate (Integer), non #{Util.class_name(rows)}" unless Integer === rows

      @cut_above ||= distance.negative? && rows > avail
      rows = rows.clamp(1, avail)
      resize_item(ptr, rows)
      y = if distance.zero?
        focus_row(id, avail - rows)
      elsif distance.negative?
        @frontier_top - rows + 1
      else
        @frontier_bottom
      end
      Util.check!(FFI.ncplane_move_yx(ptr, y, FFI.ncplane_x(ptr)), WidgetError, "ncplane_move_yx")
      @frontier_top = y - 1 if distance <= 0
      @frontier_bottom = y + rows if distance >= 0
      @pass[id] = y
    end

    # Riga della voce con il fuoco, fra 0 e last (l'ultima riga in cui la voce
    # sta intera). La riga attiva del C non serve: nctree_prev le toglie
    # l'altezza della voce che perde il fuoco invece di quella che lo prende
    # (tree.c:349-361), e nctree_next la ferma all'ultima riga senza guardare
    # l'altezza della voce nuova (tree.c:396-408). Il wrapper tiene la voce
    # nella riga dell'ultimo disegno; una voce che non era disegnata entra dal
    # fondo se segue il fuoco di allora, dall'alto negli altri casi. Dopo il
    # disegno il C rilegge la riga attiva dalla posizione del piano (tree.c:550).
    def focus_row(id, last)
      row = @focus_row || @rows[id]
      row ||= follows_last_focus?(id) ? last : 0
      row.clamp(0, last)
    end

    def follows_last_focus?(id)
      order = preorder(@roots).map(&:id)
      before = order.index(@focus_id)
      !before.nil? && order.index(id) > before
    end

    # Anche la larghezza: il C la fissa solo alla creazione del piano (tree.c:456).
    # Almeno 1 colonna: il blocco può aver spostato il piano oltre il bordo destro.
    # Spostato molto a sinistra, il piano può superare il limite di Plane.area! (ICH-792).
    def resize_item(ptr, rows)
      tree_cols = FFI.ncplane_dim_x(@tree_plane.address_ptr)
      cols = [tree_cols - FFI.ncplane_x(ptr), 1].max
      return if FFI.ncplane_dim_y(ptr) == rows && FFI.ncplane_dim_x(ptr) == cols

      Plane.area!(rows, cols)
      rc = FFI.ncplane_resize_simple(ptr, rows, cols)
      Util.check!(rc, WidgetError, "ncplane_resize_simple")
    rescue ArgumentError, WidgetError
      # il piano ha ancora la larghezza di prima e torna nella sua colonna: da quella nuova ogni disegno dopo
      # fallirebbe qui, prima di chiamare il blocco
      FFI.ncplane_move_yx(ptr, FFI.ncplane_y(ptr), tree_cols - FFI.ncplane_dim_x(ptr))
      raise
    end

    # Voci Ruby dalle voci dell'utente.
    # @return [Array<Node>]
    def build_nodes(items, name)
      if Hash === items
        return Util.hash!(items, name).map do |value, subs|
          new_node(value, build_nodes(subs, "i figli di #{Util.shown(value)}"))
        end
      end
      raise TypeError, "#{name} deve essere un Array o un Hash, non #{Util.class_name(items)}" unless Array === items

      # copia del core: i metodi di una sottoclasse di Array o Hash sono codice dell'utente (ICH-789)
      Util.array!(items, name).each_with_index.flat_map do |entry, i|
        case entry
        when Hash
          Util.hash!(entry, "#{name}[#{i}]").map do |value, subs|
            new_node(value, build_nodes(subs, "i figli di #{Util.shown(value)}"))
          end
        when Array then raise TypeError, "#{name}[#{i}] è un Array: per una voce con figli usa un Hash { valore => [figli] }"
        else [new_node(entry, [])]
        end
      end
    end

    def new_node(value, children)
      @next_id += 1 # curry non nullo e univoco (goto_last_item si ferma su un curry ripetuto)
      @nodes[@next_id] = Node.new(@next_id, value, children)
    end

    # Vettore C di nctree_item per un livello; keep tiene vivi i vettori annidati.
    def item_array(nodes, keep)
      return ::FFI::Pointer::NULL if nodes.empty?

      buf = ::FFI::MemoryPointer.new(FFI::NcTreeItem, nodes.size)
      keep << buf
      nodes.each_with_index do |node, i|
        item = FFI::NcTreeItem.new(buf + (i * FFI::NcTreeItem.size))
        item[:curry] = ::FFI::Pointer.new(node.id)
        item[:subs] = item_array(node.children, keep)
        item[:subcount] = node.children.size
      end
      buf
    end

    def max_depth(nodes)
      nodes.map { |node| 1 + max_depth(node.children) }.max || 0
    end

    # La voce più profonda deve avere almeno una colonna (tree.c:444).
    def check_indent!(depth, cols, error)
      return if depth.zero? || ((depth - 1) * @indent) < cols

      raise error, "indent #{@indent} al livello #{depth} non entra nel piano largo #{cols}"
    end

    # @return [Array<Integer>] path, validato
    def path!(path, insert: false)
      path = Util.array!(path, "path") # copia del core: i metodi della sottoclasse sono dell'utente (ICH-789)
      raise ArgumentError, "path vuoto: indica almeno un indice" if path.empty?

      nodes = @roots
      path.each_with_index do |idx, depth|
        last = depth == path.size - 1
        limit = (last && insert) ? nodes.size : nodes.size - 1
        Util.integer!(idx, "path[#{depth}]", 0..[limit, 0].max)
        if idx > limit
          shown = path.map { |v| Util.shown(v) }.join(", ")
          raise ArgumentError, "path [#{shown}]: al livello #{depth} non c'è la voce #{idx}"
        end

        nodes = nodes[idx].children unless last
      end
      path
    end

    def node_at(path) = level(path[0...-1])[path.last]

    # Figli della voce del percorso ([] = le voci di primo livello).
    def level(path) = path.reduce(@roots) { |nodes, idx| nodes[idx].children }

    def preorder(nodes, out = [])
      nodes.each do |node|
        out << node
        preorder(node.children, out)
      end
      out
    end

    def path_of(id, nodes = @roots, prefix = [])
      nodes.each_with_index do |node, i|
        return prefix + [i] if node.id == id

        found = path_of(id, node.children, prefix + [i])
        return found if found
      end
      nil
    end

    def focused_node(ptr) = @nodes.fetch(FFI.nctree_focused(ptr).address)

    # Fuoco sulla voce id: HOME (goto_first_item ricalcola curitem e percorso,
    # tree.c:113-124), poi nctree_next fino alla voce. Solo su un albero non vuoto.
    def refocus(ptr, id)
      ni = FFI::NcInput.new
      ni[:id] = FFI::NCKEY_HOME
      ni[:evtype] = FFI::NCTYPE_PRESS
      FFI.nctree_offer_input(ptr, ni)
      steps = preorder(@roots).index { |node| node.id == id }
      steps.times { FFI.nctree_next(ptr) }
    end
  end
end
