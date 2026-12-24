# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module UI
    # Centered modal window: title, word-wrapped text and a row of buttons. As
    # long as it is open it is the active root of the {App}: focus, Tab and
    # mouse stay inside the dialog (the keys of {EventLoop#on_key} stay active).
    # A button or Esc closes the dialog and then calls the block with the label
    # of the button, or with nil for Esc. When the dialog closes, the focus goes
    # back to where it was before.
    #
    # @example
    #   Notcurses::UI::Dialog.new(app, text: 'Quit?', buttons: %w[Yes No]) do |choice|
    #     app.stop if choice == 'Yes'
    #   end
    class Dialog < Container
      # Row of the buttons: divides the space like a {Container}, but as long as
      # there is one column per button no button stays hidden (ICH-460).
      # @api private
      class ButtonRow < Container
        private

        # The button with 0 columns takes a column from the widest one: with the
        # weights of the labels (ICH-293) a narrow row hid the shortest label.
        # With a wide row no button gets to 0.
        def distribute(space)
          shares = super
          return shares if space < shares.size

          while (empty = shares.index(0))
            shares[shares.index(shares.max)] -= 1
            shares[empty] = 1
          end
          shares
        end
      end
      private_constant :ButtonRow

      # @return [String] text
      attr_reader :text

      # @return [Array<String>] labels of the buttons (frozen)
      attr_reader :buttons

      # @param app [App] application
      # @param text [String] text; "\n" ends a paragraph (the rules of {Label})
      # @param title [String, nil] title in the border
      # @param buttons [Array<String>] labels of the buttons, at least one
      # @param channels [Channels, Integer] colors of the dialog; the buttons
      #   have the default colors of {Button}
      # @yieldparam choice [String, nil] the label of the button, nil for Esc
      # @raise [ArgumentError] with a text or a label that is not allowed,
      #   without buttons, or if channels has the background with alpha
      #   :highcontrast
      # @raise [TypeError] if app is not an App, buttons is not an Array of
      #   String, or an argument has the wrong type
      # @raise [ClosedError] if the App is closed
      # @raise [Exception] the exception of the drawing: the dialog is already
      #   closed and the focus is back where it was
      def initialize(app, text:, title: nil, buttons: ["OK"], channels: 0, &block)
        raise TypeError, "app deve essere Notcurses::UI::App, non #{app.class}" unless app.is_a?(App)

        host = Text.host(app)
        @text = Text.check!(text, "text", host, newlines: true)
        raise TypeError, "buttons deve essere Array, non #{buttons.class}" unless buttons.is_a?(Array)
        raise ArgumentError, "buttons è vuoto: serve almeno un pulsante" if buttons.empty?

        @buttons = buttons.each_with_index.map { |label, i| Text.check!(label, "buttons[#{i}]", host) }.freeze
        @block = block
        @body = nil
        before = app.focus_state # before the dialog takes the focus
        super(app, border: true, title: title, channels: channels)
        close_on_error(before) do
          @body = Label.new(self, text: "", align: :center, channels: channels)
          row = ButtonRow.new(self, direction: :horizontal, size: 1, channels: channels)
          # the weights are the widths that place adds up: each label fits whole
          @buttons.each do |label|
            Button.new(row, label, weight: Notcurses.strwidth(label) + 7) { finish(label) }
          end
          place(*app.context.dims)
        end
      end

      # Esc closes the dialog and calls the block with nil.
      #
      # @param input [Input] the event
      # @return [Boolean] true for Esc
      # @raise [Exception] the exception of the block
      def offer_input(input)
        return false unless input.id == Key::ESC && !input.release?

        finish(nil)
        true
      end

      # Closes the dialog without calling the block; the focus goes back to
      # where it was before the opening. Idempotent. The dialog closes even if
      # the redraw of the focus that goes back raises.
      #
      # @return [nil]
      # @raise [PlaneError] like {Component#close}
      # @raise [Exception] the first exception, of the redraw of the focus that
      #   goes back or of the steps of {Component#close}
      def close
        return nil if @closed

        # the first exception counts, even if the close after it raises another one (ICH-459)
        Util.run_steps(-> { @app.close_modal(self) }, -> { super })
        nil
      end

      # Size and position at the center of the rendering area: as wide as the
      # text, the title and the buttons need, within rows x cols.
      #
      # @param rows [Integer] rows of the rendering area
      # @param cols [Integer] columns of the rendering area
      # @return [self]
      # @api private
      def place(rows, cols)
        text = @text.split("\n").map { |line| Notcurses.strwidth(line) }.max || 0
        buttons = @buttons.sum { |label| Notcurses.strwidth(label) + 7 }
        title = @title ? Notcurses.strwidth(@title) + 2 : 0
        width = ([text, buttons, title].max + 4).clamp(1, cols)
        lines = Text.wrap(@text, [width - 4, 1].max)
        height = (lines.size + 4).clamp(1, rows)
        @body&.text = lines.join("\n")
        plane.move((rows - height) / 2, (cols - width) / 2)
        layout(height, width)
      end

      private

      def finish(choice)
        close
        @block&.call(choice)
      end
    end
  end
end
