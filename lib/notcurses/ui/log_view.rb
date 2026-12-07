# Generated from notcurses 3.0.17
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module UI
    # Ultime righe di un testo che cresce, per esempio l'uscita di un
    # {Subprocess} o di un {FdPlane}. Le righe stanno in Ruby (al massimo
    # max_lines): il piano non scorre mai, quindi un resize ridisegna tutto
    # senza il bug delle righe permutate di notcurses 3.0.17.
    #
    # {#append} accetta anche i byte grezzi del thread di lettura: la riga
    # non finita (anche un carattere UTF-8 spezzato fra due blocchi) resta da
    # parte fino al "\n" successivo. Ogni riga, finita o no, tiene al massimo
    # max_line_bytes byte: oltre il limite i byte più vecchi escono, a partire
    # da un inizio di carattere UTF-8. "\r" sostituisce la riga: resta
    # l'ultimo pezzo non vuoto fra due "\r", e il limite vale per quel pezzo,
    # quindi una barra di avanzamento mostra l'ultimo valore ("10%\r20%\r30%"
    # mostra "30%") e la sua memoria resta limitata. I "\r" in coda non
    # cancellano niente: "\r\n" vale "\n", anche in due blocchi. Memoria
    # delle righe nel caso peggiore: max_lines righe da max_line_bytes byte,
    # più la riga non finita (con i default 1000 righe da 65 536 byte,
    # 62,5 MiB). Per tenere righe più lunghe alza max_line_bytes.
    # Il testo viene ripulito solo al disegno, solo per le righe visibili
    # (UTF-8 non valido e caratteri di controllo diventano "?", TAB diventa
    # spazi). Non prende il focus.
    #
    # Disegno: durante {App#run} {#append} e {#clear} cambiano subito
    # {#lines}, ma il piano si ridisegna una volta sola, prima del render
    # successivo: un flusso di blocchi costa un disegno per render, non uno
    # per blocco. Dentro un handler, quindi, il piano mostra ancora il testo
    # di prima: per leggerlo aggiornato chiama {#redraw}, e quello che
    # l'handler scrive sul piano dopo {#append} il render lo cancella. Un
    # errore del disegno esce da {App#run}. Se run esce senza un render (per
    # l'eccezione di un handler, per un task che ferma il ciclo prima del
    # primo giro, o per un {#append} nell'ensure di un task, che gira
    # all'uscita di run), la vista si ridisegna al primo render del run
    # successivo. Fuori da run il disegno è subito.
    #
    # Thread: {#append} solo dal thread del ciclo; il thread di lettura passa
    # i dati con {EventLoop#post}. Senza queue_limit ({EventLoop#initialize})
    # un processo che scrive più in fretta del ciclo fa crescere la coda e la
    # memoria; con queue_limit il thread di lettura attende quando la coda è
    # piena, e il processo attende sulla pipe.
    #
    # @example
    #   app = Notcurses::UI::App.new(nc, queue_limit: 64)
    #   log = Notcurses::UI::LogView.new(app.root)
    #   Notcurses::Subprocess.new(log.plane, 'ping', '-c', '3', 'localhost') do |_s, bytes|
    #     app.post { log.append(bytes) unless log.closed? }
    #   end
    class LogView
      include Component

      # @return [Integer] righe tenute in memoria
      attr_reader :max_lines

      # @return [Integer] byte tenuti al massimo in ogni riga, finita o no,
      #   dopo l'ultimo "\r"; un "\r" in coda della riga non finita non conta.
      #   {#lines} può restituire più byte: sostituisce i byte non validi con
      #   U+FFFD (3 byte)
      attr_reader :max_line_bytes

      # @param parent [Container] contenitore
      # @param max_lines [Integer] righe finite da tenere, >= 1: le più
      #   vecchie escono per prime
      # @param max_line_bytes [Integer] byte da tenere in ogni riga, finita o
      #   no, >= 4 (un carattere UTF-8 spezzato in coda alla riga non finita
      #   deve starci): i più vecchi escono per primi; un "\r" in coda non
      #   conta
      # @param channels [Channels, Integer] colori del testo e dello sfondo
      # @param size [Integer, nil] dimensione fissa nel contenitore, >= 1
      # @param weight [Integer, nil] quota dello spazio restante, >= 1 (default 1)
      # @raise [ArgumentError] se max_lines è minore di 1, se max_line_bytes
      #   è minore di 4, con size e weight insieme, se channels ha lo sfondo
      #   con alpha :highcontrast
      # @raise [TypeError] se un argomento ha il tipo sbagliato
      # @raise [ClosedError] se il contenitore è chiuso
      def initialize(parent, max_lines: 1000, max_line_bytes: 65_536, channels: 0, size: nil, weight: nil)
        @max_lines = Util.integer!(max_lines, 'max_lines', 1..Util::NONNEG_INT.max)
        @max_line_bytes = Util.integer!(max_line_bytes, 'max_line_bytes', 4..Util::NONNEG_INT.max)
        @channels = Util.plane_channels_value(channels, 'channels')
        @lines = []
        @partial = ''.b
        attach_component!(parent, size: size, weight: weight)
      end

      # Aggiunge testo e ridisegna: durante {App#run} prima del render
      # successivo, fuori da run subito. In ogni riga "\r" sostituisce il
      # testo prima di lui (resta l'ultimo pezzo non vuoto); ogni riga, finita
      # o no, tiene al massimo {#max_line_bytes} byte di quel pezzo, gli
      # ultimi.
      #
      # @param data [String] testo o byte grezzi, anche con righe non finite
      # @return [self]
      # @raise [TypeError] se data non è String
      # @raise [ClosedError] se il componente è chiuso
      def append(data)
        to_ptr
        raise TypeError, "data deve essere String, non #{data.class}" unless data.is_a?(String)

        parts = (@partial + data.b).split("\n", -1)
        partial = parts.pop || ''.b # "".split("\n", -1) è []
        text = bound(partial)
        text = ''.b + text if text.equal?(partial) # l'ultima parte di split condivide il buffer di tutto il blocco
        # un solo "\r" in coda basta per "\r\n" in due blocchi; fuori dal limite, così non toglie testo nel taglio
        text << "\r" if partial.end_with?("\r")
        @partial = text
        @lines.concat(parts.map { |line| bound(line) })
        @lines.shift(@lines.size - @max_lines) if @lines.size > @max_lines
        changed
      end

      # Toglie tutte le righe e ridisegna, come {#append}.
      #
      # @return [self]
      # @raise [ClosedError] se il componente è chiuso
      def clear
        to_ptr
        @lines.clear
        @partial = ''.b
        changed
      end

      # @return [Array<String>] righe in memoria, con la riga non finita in
      #   fondo se c'è (il testo dopo "\r", senza i "\r" in coda); UTF-8,
      #   con i byte non validi sostituiti da U+FFFD
      def lines
        all = @partial.empty? ? @lines : @lines + [@partial[latest(@partial)]]
        all.map { |line| line.dup.force_encoding(Encoding::UTF_8).scrub }
      end

      private

      # Durante run un solo disegno per render (ICH-605): 2,8 ms per un piano 60x200, contro 0,08 ms di append.
      def changed
        @app.running? ? @app.redraw_later(self) : redraw
        self
      end

      # Byte del testo più recente di line: l'ultimo pezzo non vuoto fra due "\r", senza i "\r" in coda.
      def latest(line)
        stop = line.rindex(/[^\r]/)&.succ || 0
        cr = stop.positive? && line.rindex("\r", stop - 1)
        (cr ? cr + 1 : 0)...stop
      end

      # Il testo più recente di line ({latest}) senza i byte più vecchi oltre max_line_bytes: line stessa se non cambia,
      # altrimenti una String nuova, perché una fetta lunga condivide il buffer di line e la riga tenuta tratterrebbe
      # tutto il blocco (ICH-596: 20 righe da 4 MB tagliate a 65 536 byte trattenevano 80 MB). Il taglio parte da un
      # inizio di carattere UTF-8: salta al massimo 3 byte di continuazione (0b10xxxxxx), quanti ne ha un carattere
      # valido. Con max_line_bytes >= 4 il taglio resta prima dell'ultimo byte e non tocca un carattere spezzato in coda.
      def bound(line)
        range = latest(line)
        cut = range.begin
        if range.size > @max_line_bytes
          cut = range.end - @max_line_bytes
          stop = cut + 3
          cut += 1 while cut < stop && (line.getbyte(cut) & 0xC0) == 0x80
        end
        return line if cut.zero? && range.end == line.bytesize

        ''.b + line.byteslice(cut...range.end)
      end

      def draw
        rows = @plane.dim_y
        @plane.set_base(egc: ' ', channels: @channels)
        @plane.channels = @channels
        shown = @partial.empty? ? @lines.last(rows) : @lines.last(rows - 1) << @partial[latest(@partial)]
        shown.each_with_index { |line, y| put_text(y, Text.clean(line)) }
      end
    end
  end
end
