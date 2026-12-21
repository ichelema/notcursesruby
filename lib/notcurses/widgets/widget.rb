# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Parti comuni dei widget di notcurses (Selector, MultiSelector, Menu,
  # Reader, Reel, Tabbed, Tree, Plot, ProgBar) e degli altri oggetti C legati a
  # un piano (FdPlane, Subprocess).
  #
  # Ciclo di vita. Un widget appartiene al suo {Context}, che lo chiude prima di
  # +notcurses_stop+ e prima di {Context#drop_planes} (con alcuni widget vivi il
  # C farebbe un double free). Quasi tutti i widget prendono possesso del piano
  # ricevuto e lo distruggono alla chiusura: da quel momento {Plane#close} su
  # quel piano non fa nulla, il suo callback di resize non si può cambiare e il
  # piano risulta chiuso quando il widget si chiude. Il GC non distrugge mai un
  # widget: chiudilo con {#close}, o usa +open+ con un blocco.
  #
  # Thread: come per il resto di notcurses, usa un widget da un solo thread
  # alla volta.
  #
  # Per chi scrive un widget: la classe include il modulo, estende
  # {Resource::ClassMethods}, implementa il metodo privato +destroy_native+ (il
  # distruttore C, chiamato una sola volta da {#close}), tiene i
  # +::FFI::Function+ in +@callbacks+ e, dopo una creazione riuscita, chiama
  # +attach!+.
  module Widget
    include Resource

    # @return [Context] contesto del widget
    attr_reader :context

    # Piano del widget.
    #
    # @return [Plane]
    # @raise [ClosedError] se il widget è chiuso
    def plane
      Guard.run do
        to_ptr
        @plane
      end
    end

    # Distrugge il widget e, se è suo, il piano. Idempotente.
    #
    # Da un gestore +trap+ che ha interrotto un'operazione del wrapper (per
    # esempio sul piano del widget), la distruzione avviene alla fine
    # dell'operazione interrotta: fino ad allora il widget resta aperto. Un
    # errore della distruzione esce dall'operazione interrotta (ICH-540).
    #
    # Con un'operazione del wrapper in corso che non è del chiamante (un Fiber
    # o un thread creato da un gestore +trap+, un thread non principale: i
    # casi e i limiti di {Plane#close}), la distruzione aspetta che nessuna
    # operazione sia in corso nel processo: fino ad allora il widget resta
    # aperto, e un errore della distruzione diventa un avviso su stderr
    # (ICH-725).
    #
    # @return [nil]
    # @raise [WidgetError] dentro un callback chiamato da notcurses (il C sta
    #   ancora usando il widget)
    def close
      mode = Guard.deferral
      return close_now unless mode
      return nil if @closed

      @context.check_not_in_callback!("#{self.class.name}#close", WidgetError)
      return Guard.later { close_now } if mode == :fiber

      Guard.defer_idle(@idle_close ||= Guard::IdleJob.new { close_now })
    end
    alias_method :destroy, :close

    # {#close} eseguito subito, anche da un gestore +trap+: lo usa il wrapper
    # quando chiude un widget dentro una sua operazione (per esempio
    # {Context#drop_planes}, che poi distrugge i piani). Una sola operazione
    # per tutta la chiusura: le chiamate rinviate non girano a metà. Con il
    # contesto in chiusura non fa niente: il widget resta fra i figli, e lo
    # chiude lo stop.
    #
    # @api private
    # @return [nil]
    # @raise [WidgetError] come {#close}
    def close_now
      Guard.run do
        return nil if closed?

        @context.check_not_in_callback!("#{self.class.name}#close", WidgetError)
        begin
          destroy_native
        ensure
          @closed = true
          @plane.invalidate! if @owns_plane
          @context.planes_destroyed!
          @context.disown(self)
          @callbacks = nil
        end
        nil
      end
    end

    private

    # Controlla un piano da dare a un widget che ne prende possesso.
    #
    # @return [Plane] plane
    # @raise [TypeError] se plane non è un Plane
    # @raise [WidgetError] se il piano è lo stdplane, appartiene già a un widget
    #   (il C distruggerebbe il piano e l'altro widget) o non è posseduto dal
    #   wrapper (piano preso in prestito)
    # @raise [ClosedError] se il piano è chiuso
    def claim_plane!(plane)
      Guard.run do
        # Plane === e non is_a?: un oggetto che mente arriverebbe fino al suo to_ptr (ICH-780)
        raise TypeError, "plane deve essere Notcurses::Plane, non #{Util.class_name(plane)}" unless Plane === plane

        # lo stato del piano (puntatore, stdplane, widget, posseduto) si legge senza metodi del piano: un metodo
        # singleton di stdplane?, widget_plane? o owned? potrebbe mentire (ICH-789)
        ptr = Util.ptr_of(plane, Plane, "plane")
        ctx = Util.context_of(plane)
        stdptr = FFI.notcurses_stdplane(Util.ptr_of(ctx, Context, "context"))
        raise WidgetError, "lo stdplane non si può dare a un widget" if ptr.address == stdptr.address

        ivar = Kernel.instance_method(:instance_variable_get)
        raise WidgetError, "il piano appartiene già a un widget" if ivar.bind_call(plane, :@widget_plane) == true
        raise WidgetError, "il piano non è posseduto dal wrapper (preso in prestito?)" unless ivar.bind_call(plane, :@owned)

        plane
      end
    end

    # Completa una creazione riuscita.
    #
    # @param ptr [::FFI::Pointer] puntatore C del widget
    # @param plane [Plane] piano del widget
    # @param owns_plane [Boolean] true se il distruttore C distrugge il piano
    def attach!(ptr, plane, owns_plane: true)
      @ptr = ptr
      @context = Util.context_of(plane)
      @owner = @context
      @closed = false
      @callbacks ||= []
      @plane = plane
      @owns_plane = owns_plane
      plane.transfer_to(self) if owns_plane
      @context.adopt(self)
    end

    # Creazione fallita dopo la quale il C ha distrutto il piano ricevuto.
    def plane_destroyed_on_failure!(plane)
      ctx = Util.context_of(plane)
      plane.invalidate!
      ctx.planes_destroyed!
    end

    # Testo per il C: UTF-8 valido, che entra nell'egcpool (vedi
    # {Util.widget_bytes!}), senza caratteri di controllo. Per questi
    # ncstrwidth restituisce -1, e il C non sempre lo controlla (titoli e
    # descrizioni: larghezza (unsigned)-1 e layout rotto, selector.c:308, 413,
    # 909-913, menu.c:159).
    def text!(value, name)
      text = Util.string!(value, name)
      if text.match?(/\p{Cc}/) || FFI.ncstrwidth(text, nil, nil).negative?
        raise ArgumentError, "#{name} = #{Util.shown(value)} contiene caratteri di controllo o non stampabili"
      end

      Util.widget_bytes!(text, name)
    end

    # Voci di items come Array del core: un Hash diventa le sue coppie. Copie
    # del core, perché i metodi di una sottoclasse di Array o Hash sono codice
    # dell'utente (ICH-789).
    def item_list(items)
      case items
      when Hash then Util.hash!(items, "items").to_a
      when Array then Util.array!(items, "items")
      else raise TypeError, "items deve essere un Array o un Hash, non #{Util.class_name(items)}"
      end
    end

    # MemoryPointer di un testo già validato (tenuta in keep fino al ritorno
    # del C), NULL per nil.
    def c_text(text, keep)
      return ::FFI::Pointer::NULL if text.nil?

      keep << ::FFI::MemoryPointer.from_string(text)
      keep.last
    end

    # Struct C dell'evento; nil per un evento vuoto (id 0, come allo scadere
    # del timeout di notcurses_get, o (uint32_t)-1), da non offrire al C: per
    # esempio un id 0 apre la prima sezione di un menu (menu.c:746).
    def input_struct(input)
      raise TypeError, "input deve essere Notcurses::Input, non #{Util.class_name(input)}" unless Input === input

      id = input.id
      return nil if id.zero? || (Integer === id && id == 0xffff_ffff)

      ni = input.to_ffi
      raise TypeError, "input.to_ffi deve essere Notcurses::FFI::NcInput, non #{Util.class_name(ni)}" unless FFI::NcInput === ni

      ni
    end
  end
end
