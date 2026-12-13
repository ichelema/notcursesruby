# Generated from notcurses 3.0.17
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module UI
    # Applicazione: un {EventLoop} con i componenti, il focus e le finestre
    # modali.
    #
    # Focus. Un solo componente alla volta, o nessuno. Il primo componente
    # focusabile e visibile che nasce prende il focus se nessuno lo ha.
    # Quando il componente con il focus si chiude o diventa invisibile, il
    # focus passa al successivo; se nessun candidato è visibile, il focus
    # resta a nessuno. Dopo un resize e dopo la chiusura di un componente, se
    # nessuno ha il focus, l'App lo dà al componente che lo aveva perso (se è
    # ancora aperto, visibile e nella radice attiva), altrimenti al primo
    # candidato visibile. Un {#focus}(nil) esplicito resta dopo i layout e i
    # resize, finché un componente non prende il focus (un componente nuovo,
    # Tab, un clic, {#focus}); nel {Dialog} che si apre non vale, e torna
    # quando il dialogo si chiude. Tab e Shift+Tab seguono l'ordine
    # dell'albero dei componenti (in profondità, nell'ordine di creazione)
    # dalla radice attiva: il {Dialog} in cima, se c'è, altrimenti {#root}.
    #
    # Consegna di un evento ({#dispatch}): un tasto va al componente con il
    # focus (alla radice attiva se nessuno ha il focus: così Esc arriva a un
    # {Dialog}), un evento del mouse al componente sotto il puntatore (una
    # pressione di BUTTON1..3 gli dà anche il focus, se è focusabile). Se il
    # componente non lo consuma ({Component#offer_input}), l'evento sale ai
    # contenitori, fino alla radice attiva; poi {#on_key}, Tab e Shift+Tab,
    # infine {#on_input}.
    #
    # Drag: notcurses consegna il movimento con un tasto premuto come nuove
    # pressioni dello stesso tasto. Una pressione di BUTTON1..3 con lo stesso
    # tasto già premuto (senza rilascio) è un movimento del drag: non cambia
    # il focus e va a {Component#offer_drag} del componente che ha ricevuto
    # la prima pressione (cattura del puntatore), poi ai suoi contenitori,
    # anche fuori dal componente; se nessuno lo consuma, a {#on_input}. Il
    # rilascio va a {Component#offer_input} dello stesso componente. Così
    # un drag non ripete il clic, e gli altri componenti non lo vedono. Ogni
    # tasto ha la sua cattura. Se il componente si chiude, si nasconde o
    # esce dalla radice attiva (si apre un {Dialog}), o se la pressione non
    # cade su un componente, il drag, rilascio compreso, va solo a
    # {#on_input}. Un rilascio perso costa un clic: la pressione dopo è un
    # movimento del drag. notcurses scarta gli eventi del mouse nei margini
    # del contesto (+margins:+), anche il rilascio, secondo le dimensioni
    # che conosce: un drag che finisce lì lo perde (subito dopo un resize
    # che stringe il terminale una colonna dei margini nuovi può ancora
    # arrivare). La rotella (BUTTON4 e BUTTON5) non ha rilascio e non cambia.
    # Sulla console Linux ({Context#detected_terminal} "FBcon" o "VT") il
    # mouse viene da gpm, che manda ogni evento come pressione di BUTTON1,
    # anche il rilascio: lì ogni pressione è un clic, e un drag ripete il clic.
    #
    # Resize: {#root} prende sempre tutta l'area di rendering e i dialoghi si
    # ricentrano, prima degli handler di {#on_resize}.
    #
    # Cursore del terminale: prima di ogni render l'App lo mette dove dice
    # {Component#cursor} del componente con il focus, o lo nasconde.
    #
    # Ciclo di vita: l'App appartiene al contesto, che la chiude con
    # {Context#close}; {#close} chiude i dialoghi e {#root}.
    #
    # Thread: come {EventLoop}, solo dal thread del ciclo (o prima di
    # {#run}); gli altri thread usano {#post} o {#try_post}.
    #
    # @example
    #   reason, text = Notcurses::Context.open do |nc|
    #     app = Notcurses::UI::App.new(nc)
    #     form = Notcurses::UI::Container.new(app.root, border: true, title: 'Accesso')
    #     Notcurses::UI::Label.new(form, text: 'Nome:', size: 1)
    #     name = Notcurses::UI::TextInput.new(form, size: 1)
    #     Notcurses::UI::Button.new(form, 'Entra', size: 3) { app.stop }
    #     app.on_key('x', ctrl: true) { app.stop }
    #     [app.run, name.text] # :stop, :eof o :interrupt (Ctrl+C)
    #   end
    #   puts "#{reason}: #{text}" # dopo il blocco: la chiusura esce dallo schermo alternativo
    #
    # @example Un task legge un processo figlio senza thread ({EventLoop#async})
    #   Notcurses::Context.open do |nc|
    #     app = Notcurses::UI::App.new(nc)
    #     log = Notcurses::UI::LogView.new(app.root)
    #     app.async do |task|
    #       IO.popen(%w[ping -c 3 localhost]) do |io|
    #         loop do
    #           log.append(io.readpartial(4096))
    #           task.pass # con un flusso sempre pieno, input e render continuano
    #         end
    #       rescue EOFError
    #         log.append("fine\n")
    #       end
    #     end
    #     app.on_key('q') { app.stop }
    #     app.run
    #   end
    class App < EventLoop
      MOUSE_FOCUS = [Key::BUTTON1, Key::BUTTON2, Key::BUTTON3].freeze
      LINUX_CONSOLE = /\A(?:FBcon|VT)(?: |\z)/

      # La cattura del drag di una pressione: il componente catturato, nil
      # quando la cattura cade. È pronta alla fine del cambio di focus della
      # pressione: un oggetto per pressione, così il codice che gira nel
      # frattempo non può farla tornare dopo averla fatta cadere. Non uno
      # Struct: l'elenco dei rilasci in consegna la toglie con Array#delete,
      # che confronta con ==, e due catture uguali sono comunque diverse.
      class Capture
        attr_accessor :target, :ready

        def initialize(target)
          @target = target
          @ready = false
        end
      end
      private_constant :MOUSE_FOCUS, :LINUX_CONSOLE, :Capture

      # @return [Container] radice dei componenti: un Container verticale
      #   grande quanto l'area di rendering
      attr_reader :root

      # @return [Component, nil] componente con il focus
      attr_reader :focused

      # @param context [Context] contesto aperto
      # @param queue_limit [Integer, nil] limite della coda di {#post}, come
      #   in {EventLoop#initialize}; nil (il default) la lascia senza limite
      # @raise [TypeError] se context non è un Context, o queue_limit non è un
      #   Integer o nil
      # @raise [ArgumentError] se queue_limit non è fra 1 e 2**31 - 1
      # @raise [ClosedError] se il contesto è chiuso
      def initialize(context, queue_limit: nil)
        super
        @components = {} # indirizzo del piano => componente
        @stale = [] # componenti da ridisegnare prima del render (redraw_later)
        @modals = []
        @saved_focus = []
        @focused = nil
        @lost_focus = nil # componente nascosto senza un sostituto visibile
        @focus_off = false # focus(nil) esplicito nella radice attiva
        @cursor_at = nil
        @held = {} # tasto BUTTON1..3 premuto e non ancora rilasciato => la sua Capture
        @releasing = [] # Capture dei rilasci in consegna, già tolte da held
        # sulla console Linux il mouse viene da gpm, che manda solo pressioni (gpm.c:31)
        @releases = !LINUX_CONSOLE.match?(context.detected_terminal.to_s.b) # la versione può non essere UTF-8
        @closed = false
        @closing = false
        @root = nil
        context.adopt(self)
        Container.new(self)
      end

      # @return [Boolean] true dopo {#close}, o se il contesto è chiuso
      def closed? = @closed || context.closed?

      # Come {EventLoop#run}, anche per i tasti di controllo.
      #
      # @param no_flow_control [Boolean] disattiva IXON durante run: Ctrl+S e
      #   Ctrl+Q arrivano come tasti
      # @param no_linesigs [Boolean] disattiva ISIG durante run: Ctrl+C,
      #   Ctrl+Z e Ctrl+\ arrivano come tasti
      # @param max_fps [Numeric] render al secondo, al massimo, con un task
      #   ancora pronto (vedi {EventLoop#run})
      # @return [Symbol] :stop, :eof o :interrupt
      # @raise [ClosedError] se l'App o il contesto sono chiusi
      # @raise [Error] se il ciclo è già in esecuzione, o se nel thread è attivo
      #   il Fiber scheduler di un'altra libreria
      # @raise [ContextError] se il terminale rifiuta il cambio di IXON o ISIG
      #   (non sostituisce l'eccezione di un handler)
      # @raise [TypeError] se no_flow_control o no_linesigs non è un Boolean, o
      #   max_fps non è un numero
      # @raise [ArgumentError] se max_fps non è un numero finito maggiore di 0
      # @raise [Exception] l'eccezione di un handler, di un componente, di un
      #   timer, di un blocco di {#post}, di un task o di un job di
      #   {#background}
      def run(no_flow_control: false, no_linesigs: false, max_fps: 60)
        raise ClosedError, "Notcurses::UI::App: applicazione già chiusa" if closed?

        super
      end

      # Chiude i dialoghi aperti e {#root}, con tutti i componenti; durante
      # {#run} ferma anche il ciclo (come {#stop}). Idempotente; la chiama
      # anche {Context#close}.
      #
      # @return [nil]
      # @raise [PlaneError] se notcurses segnala un errore alla distruzione di
      #   un piano (l'App risulta comunque chiusa)
      def close
        return nil if @closed

        stop if running?
        @closing = true
        begin
          @modals.reverse.each(&:close)
          @root&.close
        ensure
          @closed = true
          @focused = nil
          @modals.clear
          @saved_focus.clear
          @held.clear
          @components.clear
          @stale.clear
          context.disown(self)
        end
        nil
      end

      # Dà il focus a un componente (nil = a nessuno) e ridisegna il
      # componente che lo perde e quello che lo prende. nil resta dopo i
      # layout e i resize (il paragrafo «Focus» della classe).
      #
      # @param component [Component, nil]
      # @return [self]
      # @raise [ArgumentError] se il componente è di un'altra App, non è
      #   focusabile, non è visibile o sta fuori dalla finestra modale aperta
      # @raise [TypeError] se component non è un Component né nil
      # @raise [ClosedError] se il componente è chiuso
      def focus(component)
        unless component.nil?
          raise TypeError, "component deve essere Notcurses::UI::Component, non #{component.class}" unless component.is_a?(Component)

          component.to_ptr
          raise ArgumentError, "il componente è di un'altra App" unless component.app.equal?(self)
          raise ArgumentError, "#{component.class.name} non può avere il focus" unless component.focusable?
          raise ArgumentError, "il componente non è visibile" unless component.visible?
          raise ArgumentError, "il componente è fuori dalla finestra modale aperta" unless inside?(component, active_root)
        end
        @lost_focus = nil # una scelta esplicita, anche nil, vale più di quella da ripristinare
        @focus_off = component.nil?
        change_focus(component)
        self
      end

      # Passa il focus al componente successivo (Tab), in modo circolare.
      #
      # @return [Component, nil] il componente con il focus; nil se nessun
      #   componente visibile può averlo
      def focus_next = cycle_focus(1) && @focused # i ridisegni possono averlo spostato

      # Passa il focus al componente precedente (Shift+Tab), in modo circolare.
      #
      # @return [Component, nil] il componente con il focus; nil se nessun
      #   componente visibile può averlo
      def focus_prev = cycle_focus(-1) && @focused

      # Componente sotto un punto: il primo piano dall'alto della pila dello
      # stdplane che contiene il punto e appartiene a un componente visibile
      # della radice attiva (direttamente o con l'antenato più vicino). I
      # piani che non sono di un componente non fermano la ricerca.
      #
      # @param y [Integer] riga dell'area di rendering
      # @param x [Integer] colonna dell'area di rendering
      # @return [Component, nil]
      # @raise [TypeError, ArgumentError] se y o x non sono int del C
      # @raise [ClosedError] se il contesto è chiuso
      def component_at(y, x)
        top = active_root
        plane = context.top
        while plane
          if plane.translate_abs(y, x).last
            component = owner_of(plane)
            return component if component&.visible? && inside?(component, top)
          end
          plane = plane.below
        end
        nil
      end

      # Consegna un evento: al componente con il focus (o sotto il mouse, o
      # alla radice attiva se nessuno ha il focus) e ai suoi contenitori, poi
      # {#on_key}, Tab e Shift+Tab, infine {#on_input}.
      #
      # @param input [Input]
      # @return [Boolean] true se un componente, un tasto di {#on_key} o Tab
      #   ha consumato l'evento
      # @raise [TypeError] se input non è un Input
      # @raise [Exception] l'eccezione di un componente o di un handler
      def dispatch(input)
        input!(input)
        return true if offer(input) || key_binding(input) || focus_key(input)

        input_handlers(input)
        false
      end

      # Registra un componente appena creato: la radice, un dialogo o un
      # figlio. Lo chiama {Component} alla creazione.
      #
      # @param component [Component]
      # @return [void]
      # @api private
      def attached(component)
        @components[component.plane.address] = component
        if component.parent
          # un piano nuovo va in cima alla pila: i dialoghi devono restare sopra
          @modals.each { |dialog| dialog.plane.move_family_top } unless @modals.empty? || inside?(component, @modals.last)
        elsif @root.nil?
          @root = component
          component.plane.move(0, 0)
          component.layout(*context.dims)
        else
          @modals << component
          # ogni cattura del drag esce dalla radice attiva e cade, anche quella di una pressione che cambia il focus
          (@held.values + @releasing).each { |capture| capture.target = nil }
          # anche il focus che un resize deve ridare, e un focus(nil) esplicito, che nel dialogo non vale
          @saved_focus << [@focused || @lost_focus, @focus_off]
          @focus_off = false
          change_focus(nil)
          component.place(*context.dims)
        end
        return unless @focused.nil? && component.focusable? && component.visible? && inside?(component, active_root)

        change_focus(component)
      end

      # Il componente si chiude o si nasconde: se il focus è nel componente
      # (o in un suo discendente), passa al successivo. Se un componente è
      # già da ridare (un dialogo che si chiude dopo una scelta del focus
      # fallita), passa prima a quello. Se la scelta solleva, il focus va a
      # nessuno e il componente che lo aveva resta da ridare.
      #
      # @param component [Component]
      # @return [void]
      # @api private
      def release_focus(component)
        release_capture(component)
        return unless @focused && inside?(@focused, component)
        return @focused = nil if @closing

        lost = @focused
        begin
          if @lost_focus # c'è insieme al focus solo se la scelta di close_modal ha sollevato: il dialogo è già fuori
            change_focus(focus_target)
          else
            order = focus_candidates(all: true)
            index = order.index(@focused)
            order = order.rotate(index + 1) if index
            change_focus(order.find { |c| c.visible? && !inside?(c, component) })
          end
        ensure
          @focused = nil if @focused.equal?(lost) # il focus non resta nel componente che si chiude o si nasconde
          # resized lo ridà quando torna visibile, anche dopo un errore; non copre il focus salvato da un
          # dialogo che si chiude, già messo da close_modal se la sua scelta ha sollevato
          @lost_focus ||= lost if @focused.nil?
        end
      end

      # Il componente si nasconde o si chiude: la cattura del drag nel
      # componente (o in un suo discendente) cade subito, anche se torna
      # visibile prima del movimento dopo; anche la cattura di una pressione
      # che sta cambiando il focus o di un rilascio in consegna. Lo chiamano
      # {#release_focus} e {Component#layout}, prima del resize del piano,
      # che può sollevare.
      #
      # @param component [Component]
      # @return [void]
      # @api private
      def release_capture(component)
        (@held.values + @releasing).each do |capture|
          capture.target = nil if capture.target && inside?(capture.target, component)
        end
      end

      # @param component [Component] componente chiuso
      # @return [void]
      # @api private
      def unregister(component)
        @components.delete(component.plane.address)
      end

      # Ridisegna il componente una volta sola, prima del render successivo:
      # più cambi nello stesso giro del ciclo costano un solo disegno. Lo
      # chiama {LogView} durante {#run}.
      #
      # @param component [Component]
      # @return [void]
      # @api private
      def redraw_later(component)
        @stale << component unless @stale.include?(component)
      end

      # Il dialogo si chiude: il focus torna dove era prima dell'apertura,
      # anche a nessuno dopo un {#focus}(nil) esplicito (o al primo
      # componente della nuova radice attiva). Se il dialogo non è in cima,
      # il dialogo sopra tornerà dove sarebbe tornato questo.
      #
      # @param dialog [Dialog]
      # @return [void]
      # @raise [Exception] l'eccezione del ridisegno di un componente: il
      #   focus è già passato
      # @api private
      def close_modal(dialog)
        index = @modals.index(dialog)
        return unless index

        @modals.delete_at(index)
        saved = @saved_focus.delete_at(index)
        return if @closing

        if index < @modals.size
          @saved_focus[index] = saved # lo stato salvato dal dialogo sopra stava dentro questo dialogo
          return
        end

        focus, off = saved
        @lost_focus = (off || focus.nil? || focus.closed?) ? nil : focus # se è nascosto, resized lo ridà
        @focus_off = off
        change_focus(off ? nil : focus_target) # una sola transizione: il focus è al suo posto prima dei ridisegni
      end

      # Stato del focus prima di una creazione: il componente con il focus,
      # quello che un resize deve ridare e il {#focus}(nil) esplicito.
      #
      # @return [Array(Component, Component, Boolean)] i due componenti (o
      #   nil) e true dopo un focus(nil) esplicito
      # @api private
      def focus_state = [@focused, @lost_focus, @focus_off]

      # Rimette lo stato del focus dopo una creazione fallita.
      #
      # @param state [Array(Component, Component, Boolean)] valore di
      #   {#focus_state}
      # @return [void]
      # @raise [ArgumentError, ClosedError] come {#focus}, se il componente
      #   non può più avere il focus
      # @api private
      def restore_focus_state(state)
        focused, lost, off = state
        focus(focused) unless @focused.equal?(focused)
      ensure
        if @focused.nil?
          @lost_focus = lost
          @focus_off = off
        end
      end

      # Dopo un layout che può mostrare dei componenti (un resize, la
      # chiusura di un componente): se nessuno ha il focus, e non per un
      # {#focus}(nil) esplicito, lo dà al componente che lo aveva perso, se è
      # ancora aperto, visibile e nella radice attiva, altrimenti al primo
      # candidato visibile.
      #
      # @return [void]
      # @raise [Exception] l'eccezione del disegno del componente che prende
      #   il focus
      # @api private
      def restore_focus
        return if @focused || @focus_off || @closing

        target = focus_target
        change_focus(target) if target
      end

      # Esegue un layout (il blocco) che può nascondere il componente con il
      # focus: se alla fine nessuno ha il focus, il componente da ridare è
      # quello che lo aveva prima del layout, non l'ultimo che lo ha perso,
      # anche se il blocco solleva.
      #
      # @return [void]
      # @raise [Exception] l'eccezione del blocco
      # @api private
      def keeping_focus
        before = @focused
        yield
      ensure
        # durante il layout il focus può passare a un candidato che si nasconde subito dopo: conta quello di prima
        @lost_focus = before if before && @lost_focus
      end

      private

      def active_root = @modals.last || @root

      # Il componente che ha perso il focus, se è ancora un candidato, o il
      # primo candidato visibile. Il componente da ridare deve stare
      # nell'albero (un componente che si sta chiudendo è già fuori dal
      # contenitore) e si controlla senza visitare il resto dell'albero; il
      # primo candidato si cerca senza chiedere focusable? a quelli dopo.
      def focus_target
        lost = @lost_focus
        return lost if lost && in_tree?(lost) && lost.visible? && lost.focusable?

        enum_for(:each_node, active_root).find { |c| c.visible? && c.focusable? }
      end

      # @return [Boolean] true se component sta nell'albero della radice
      #   attiva: ogni contenitore sulla strada verso la radice lo ha ancora
      #   fra i figli (un componente che si chiude ha ancora il parent)
      def in_tree?(component)
        node = component
        until node.equal?(active_root)
          parent = node.parent
          return false if parent.nil? || parent.children.none? { |c| c.equal?(node) }

          node = parent
        end
        true
      end

      # @return [Boolean] true se component è ancestor o un suo discendente
      def inside?(component, ancestor)
        node = component
        node = node.parent until node.nil? || node.equal?(ancestor)
        !node.nil?
      end

      def owner_of(plane)
        component = nil
        until plane.nil? || (component = @components[plane.address])
          plane = plane.parent
        end
        component
      end

      def change_focus(component)
        if component
          @lost_focus = nil
          @focus_off = false
        end
        return if component.equal?(@focused)

        old = @focused
        @focused = component
        old.redraw if old && !old.closed?
        component.redraw if component && !component.closed? # il ridisegno di old può averlo chiuso
      end

      def cycle_focus(step)
        order = focus_candidates
        return nil if order.empty?

        index = order.index(@focused)
        target = if index then order[(index + step) % order.size]
        else step.positive? ? order.first : order.last
        end
        change_focus(target)
        target
      end

      # Componenti focusabili della radice attiva, nell'ordine di Tab.
      def focus_candidates(all: false)
        enum_for(:each_node, active_root).select { |c| c.focusable? && (all || c.visible?) }
      end

      # Passa al blocco component e i suoi discendenti, nell'ordine di Tab.
      def each_node(component, &block)
        yield component
        component.children.each { |child| each_node(child, &block) } if component.is_a?(Container)
      end

      # @return [Boolean] true se un componente ha consumato l'evento
      def offer(input)
        if input.mouse?
          # notcurses 3.0.17 perde il bit del movimento (in.c:610-620): durante un drag ogni cella arriva come una
          # nuova pressione dello stesso tasto. I tasti premuti costano un solo clic se un rilascio si perde.
          return offer_captured(input) if @held.key?(input.id) && (input.press? || input.release?)

          target = component_at(input.y, input.x)
          if MOUSE_FOCUS.include?(input.id) && input.press?
            # il ridisegno del cambio di focus può far cadere la cattura (un Dialog, il componente nascosto) o
            # aprirne un'altra (un rilascio e una pressione): la cattura di questa pressione non torna
            capture = @held[input.id] = Capture.new(target) if @releases
            change_focus(target) if target&.focusable? && !target.equal?(@focused)
            capture&.ready = true # dopo il cambio di focus: se solleva, il tasto resta premuto senza cattura
            unless target.nil? || capturable?(target) # nascosto o sotto un Dialog: pressione e drag solo a on_input
              capture&.target = nil
              target = nil
            end
          end
        else
          return false if input.release?

          target = @focused || active_root
        end
        offer_up(target) { |component| component.offer_input(input) }
      end

      # Un movimento del drag va a offer_drag del componente catturato e dei
      # suoi contenitori, il rilascio a offer_input; senza cattura, a nessuno.
      # Il movimento e il rilascio non salgono più se un componente fa cadere
      # la cattura durante la consegna, anche se poi la ripristina (un
      # Dialog aperto e chiuso, il componente nascosto e rimostrato).
      # @return [Boolean] true se un componente ha consumato l'evento
      def offer_captured(input)
        id = input.id
        capture = @held[id]
        target = captor(capture)
        unless input.release?
          return offer_up(target) do |component|
            # anche una cattura nuova dello stesso componente (un rilascio e una pressione) ferma la risalita
            break false unless @held[id].equal?(capture) && captor(capture)

            component.offer_drag(input)
          end
        end

        @held.delete(id) # prima dei callback: una pressione che mandano è un clic nuovo
        @releasing << capture # ma la cattura può ancora cadere: release_capture e un Dialog la trovano qui
        begin
          offer_up(target) do |component|
            break false unless captor(capture)

            component.offer_input(input)
          end
        ensure
          @releasing.delete(capture)
        end
      end

      # Il componente catturato, se la cattura è pronta e il componente è
      # ancora visibile e nella radice attiva; altrimenti la cattura cade per
      # il resto del drag, anche se il componente torna visibile o il dialogo
      # si chiude.
      # @return [Component, nil]
      def captor(capture)
        target = capture.target
        return nil unless capture.ready && target
        return target if capturable?(target)

        capture.target = nil
      end

      def capturable?(component) = component.visible? && in_tree?(component)

      # Offre l'evento (il blocco) a target e ai suoi contenitori, fino alla
      # radice attiva, fino a quando uno lo consuma. Con target nil, false.
      # @return [Boolean] true se un componente ha consumato l'evento
      def offer_up(target)
        top = active_root
        while target && !target.closed?
          return true if yield(target)
          break if target.equal?(top)

          target = target.parent
        end
        false
      end

      # Tab e Shift+Tab, senza Ctrl, Alt e gli altri modificatori.
      def focus_key(input)
        mods = input.modifiers
        return false unless input.id == Key::TAB && !input.release? && mods.nobits?(MOD_CTRL | MOD_ALT | MOD_OTHER)

        !cycle_focus(mods.anybits?(MOD_SHIFT) ? -1 : 1).nil? # consumato se c'era un candidato
      end

      def resized(rows, cols)
        keeping_focus do
          @root.layout(rows, cols)
          @modals.each { |dialog| dialog.place(rows, cols) }
        end
        restore_focus
        super
      end

      def render_frame
        # una vista alla volta esce dalla lista prima del disegno: un disegno che solleva non si ripete a ogni render, e
        # le viste dopo di essa restano in coda
        stale, @stale = @stale, []
        begin
          while (component = stale.shift)
            component.redraw unless component.closed?
          end
        ensure
          stale.each { |rest| redraw_later(rest) }
        end
        update_cursor
        super
      end

      def update_cursor
        component = @focused
        pos = component&.visible? ? component.cursor : nil
        at = pos && [component.plane.abs_y + pos[0], component.plane.abs_x + pos[1]]
        return if at == @cursor_at

        @cursor_at = at
        at ? context.cursor_enable(y: at[0], x: at[1]) : context.cursor_disable
      rescue ContextError
        nil # senza un tty notcurses non nasconde il cursore (provato su /dev/null)
      end
    end
  end
end
