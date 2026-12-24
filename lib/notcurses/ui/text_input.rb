# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module UI
    # Single-line text field, written in Ruby (not on top of {Reader}):
    # insertion, Backspace, Delete, arrows, Home, End; the text scrolls
    # horizontally to keep the cursor visible, also with wide glyphs. The cursor
    # moves by grapheme cluster. Enter calls the block, if there is one. The
    # keys with Ctrl or Alt are not consumed (they are left for
    # {EventLoop#on_key}). The text is in the first row of the plane.
    #
    # @example
    #   name = Notcurses::UI::TextInput.new(form, size: 1) { |input| greet(input.text) }
    class TextInput
      include Component

      # @return [String] text
      attr_reader :text

      # @return [Integer] position of the cursor: grapheme clusters before the cursor
      attr_reader :position

      # @param parent [Container] container
      # @param text [String] initial text, one line (the rules of {Label}); the
      #   cursor goes to the end
      # @param channels [Channels, Integer] colors without the focus
      # @param focused_channels [Channels, Integer] colors with the focus
      # @param size [Integer, nil] fixed size in the container, >= 1
      # @param weight [Integer, nil] share of the remaining space, >= 1 (default 1)
      # @yieldparam input [TextInput] the field, when Enter arrives
      # @raise [ArgumentError] with a text that is not allowed, with size and
      #   weight together, if channels or focused_channels have the background
      #   with alpha :highcontrast
      # @raise [TypeError] if an argument has the wrong type
      # @raise [ClosedError] if the container is closed
      def initialize(parent, text: "", channels: FIELD_CHANNELS, focused_channels: FOCUSED_CHANNELS, size: nil, weight: nil,
        &block)
        @text = Text.check!(text, "text", Text.host(parent))
        @position = @text.grapheme_clusters.size
        @first = 0
        @cursor_col = 0
        @channels = Util.plane_channels_value(channels, "channels")
        @focused_channels = Util.plane_channels_value(focused_channels, "focused_channels")
        @block = block
        attach_component!(parent, size: size, weight: weight)
      end

      # Changes the text, moves the cursor to the end and redraws.
      #
      # @param text [String] as in {#initialize}
      # @raise [ArgumentError, TypeError] if the text is not allowed
      # @raise [ClosedError] if the component is closed
      def text=(text)
        to_ptr
        @text = Text.check!(text, "text", @plane)
        @position = @text.grapheme_clusters.size
        @first = 0
        redraw
      end

      # @return [Boolean] true
      def focusable? = true

      # @return [Array(Integer, Integer)] [0, column of the cursor in the plane]
      def cursor = [0, @cursor_col]

      # Edits the text with the keyboard. A character that the text does not
      # allow (for example a combining mark at the start) is not inserted, and
      # the event is not consumed.
      #
      # @param input [Input] the event
      # @return [Boolean] true if the event is consumed
      # @raise [Exception] the exception of the block
      def offer_input(input)
        return false if input.mouse? || input.release? || input.ctrl? || input.alt?

        graphemes = @text.grapheme_clusters
        case input.id
        when Key::LEFT then @position -= 1 if @position.positive?
        when Key::RIGHT then @position += 1 if @position < graphemes.size
        when Key::HOME then @position = 0
        when Key::END_KEY then @position = graphemes.size
        when Key::BACKSPACE
          return true unless @position.positive?

          @position -= 1
          graphemes.delete_at(@position)
          @text = -graphemes.join
        when Key::DEL
          return true if @position >= graphemes.size

          graphemes.delete_at(@position)
          @text = -graphemes.join
        when Key::ENTER
          return false unless @block

          @block.call(self)
          return true
        else
          # eff_text: with the kitty protocol utf8 is the key without Shift ("1" for "!")
          return false unless insert(graphemes, input.eff_text)
        end
        redraw
        true
      end

      private

      # @return [Boolean] true if the text allows the character
      def insert(graphemes, str)
        return false if str.empty? || str.match?(/\p{Cc}/)

        before = graphemes[0...@position].join + str
        @text = Text.check!(before + graphemes[@position..].join, "text", @plane)
        @position = before.grapheme_clusters.size
        true
      rescue ArgumentError
        false
      end

      def draw
        cols = @plane.dim_x
        channels = focused? ? @focused_channels : @channels
        @plane.set_base(egc: " ", channels: channels)
        @plane.channels = channels
        graphemes = @text.grapheme_clusters
        @position = [@position, graphemes.size].min
        widths = graphemes.map { |g| Notcurses.strwidth(g) }
        # the grapheme under the cursor (or one cell after the last character) stays inside the field
        under = widths[@position] || 1
        @first = @position if @position < @first
        @first += 1 while @first < @position && widths[@first...@position].sum + under > cols
        @first -= 1 while @first.positive? && widths[(@first - 1)...@position].sum + under <= cols
        @cursor_col = widths[@first...@position].sum
        put_text(0, graphemes[@first..].join)
      end
    end
  end
end
