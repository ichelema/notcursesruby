# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module UI
    # Pulsante: l'etichetta su una riga colorata, con 3 spazi per lato (meno in
    # un piano stretto), al centro del piano; il resto del piano mostra lo
    # sfondo del contenitore. Invio, Spazio (senza Ctrl e Alt) o un clic con
    # BUTTON1 chiamano il blocco; un drag non ripete il clic (vedi {App}). Con
    # il focus usa focused_channels e sottolinea l'etichetta.
    #
    # @example
    #   Notcurses::UI::Button.new(app.root, 'Esci', size: 3) { app.stop }
    class Button
      include Component

      # Colori senza il focus: crema su grigio.
      CHANNELS = Channels.rgb(0xff, 0xf7, 0xdb, 0x88, 0x8b, 0x7e)

      # Colori con il focus: crema su rosa.
      ACTIVE_CHANNELS = Channels.rgb(0xff, 0xf7, 0xdb, 0xf2, 0x5d, 0x94)

      # @return [String] etichetta
      attr_reader :label

      # @param parent [Container] contenitore
      # @param label [String] etichetta, una riga (le regole di {Label})
      # @param channels [Channels, Integer] colori senza il focus
      # @param focused_channels [Channels, Integer] colori con il focus
      # @param size [Integer, nil] dimensione fissa nel contenitore, >= 1
      # @param weight [Integer, nil] quota dello spazio restante, >= 1 (default 1)
      # @yieldparam button [Button] il pulsante
      # @raise [ArgumentError] senza blocco, con un'etichetta non ammessa, con
      #   size e weight insieme, se channels o focused_channels hanno lo
      #   sfondo con alpha :highcontrast
      # @raise [TypeError] se un argomento ha il tipo sbagliato
      # @raise [ClosedError] se il contenitore è chiuso
      def initialize(parent, label, channels: CHANNELS, focused_channels: ACTIVE_CHANNELS, size: nil, weight: nil, &block)
        raise ArgumentError, "Button: serve un blocco" unless block

        @label = Text.check!(label, "label", Text.host(parent))
        @channels = Util.plane_channels_value(channels, "channels")
        @focused_channels = Util.plane_channels_value(focused_channels, "focused_channels")
        @block = block
        attach_component!(parent, size: size, weight: weight)
      end

      # Cambia l'etichetta e ridisegna.
      #
      # @param label [String] come in {#initialize}
      # @raise [ArgumentError, TypeError] se l'etichetta non è ammessa
      # @raise [ClosedError] se il componente è chiuso
      def label=(label)
        to_ptr
        @label = Text.check!(label, "label", @plane)
        redraw
      end

      # @return [Boolean] true
      def focusable? = true

      # Invio, Spazio o un clic con BUTTON1 chiamano il blocco. Durante un
      # drag {App} offre le pressioni ripetute a {#offer_drag}, non a questo
      # metodo: il blocco scatta una volta.
      #
      # @param input [Input] l'evento
      # @return [Boolean] true se l'evento attiva il pulsante
      # @raise [Exception] l'eccezione del blocco
      def offer_input(input)
        return false if input.release?

        hit = if input.mouse?
          input.id == Key::BUTTON1 && input.press?
        else
          [Key::ENTER, Key::SPACE].include?(input.id) && !input.ctrl? && !input.alt?
        end
        return false unless hit

        @block.call(self)
        true
      end

      private

      def draw
        rows, cols = @plane.dims
        y = rows / 2
        pad = " " * ((cols - Notcurses.strwidth(@label)) / 2).clamp(0, 3)
        @plane.set_base(egc: " ", channels: Channels.new.with_bg_alpha(:transparent))
        @plane.channels = focused? ? @focused_channels : @channels
        @plane.styles = 0
        put_text(y, "#{pad}#{@label}#{pad}", align: :center)
        @plane.styles = :underline if focused?
        put_text(y, @label, align: :center) # solo l'etichetta è sottolineata, non gli spazi
      end
    end
  end
end
