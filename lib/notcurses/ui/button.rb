# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module UI
    # Button: the label on a colored row, with 3 spaces on each side (fewer in a
    # narrow plane), at the center of the plane; the rest of the plane shows the
    # background of the container. Enter, Space (without Ctrl and Alt) or a
    # click with BUTTON1 calls the block; a drag does not repeat the click (see
    # {App}). With the focus it uses focused_channels and underlines the label.
    #
    # @example
    #   Notcurses::UI::Button.new(app.root, 'Exit', size: 3) { app.stop }
    class Button
      include Component

      # Colors without the focus: cream on gray.
      CHANNELS = Channels.rgb(0xff, 0xf7, 0xdb, 0x88, 0x8b, 0x7e)

      # Colors with the focus: cream on pink.
      ACTIVE_CHANNELS = Channels.rgb(0xff, 0xf7, 0xdb, 0xf2, 0x5d, 0x94)

      # @return [String] label
      attr_reader :label

      # @param parent [Container] container
      # @param label [String] label, one line (the rules of {Label})
      # @param channels [Channels, Integer] colors without the focus
      # @param focused_channels [Channels, Integer] colors with the focus
      # @param size [Integer, nil] fixed size in the container, >= 1
      # @param weight [Integer, nil] share of the remaining space, >= 1 (default 1)
      # @yieldparam button [Button] the button
      # @raise [ArgumentError] without a block, with a label that is not
      #   allowed, with size and weight together, if channels or
      #   focused_channels have the background with alpha :highcontrast
      # @raise [TypeError] if an argument has the wrong type
      # @raise [ClosedError] if the container is closed
      def initialize(parent, label, channels: CHANNELS, focused_channels: ACTIVE_CHANNELS, size: nil, weight: nil, &block)
        raise ArgumentError, "Button: a block is required" unless block

        @label = Text.check!(label, "label", Text.host(parent))
        @channels = Util.plane_channels_value(channels, "channels")
        @focused_channels = Util.plane_channels_value(focused_channels, "focused_channels")
        @block = block
        attach_component!(parent, size: size, weight: weight)
      end

      # Changes the label and redraws.
      #
      # @param label [String] as in {#initialize}
      # @raise [ArgumentError, TypeError] if the label is not allowed
      # @raise [ClosedError] if the component is closed
      def label=(label)
        to_ptr
        @label = Text.check!(label, "label", @plane)
        redraw
      end

      # @return [Boolean] true
      def focusable? = true

      # Enter, Space or a click with BUTTON1 calls the block. During a drag
      # {App} offers the repeated presses to {#offer_drag}, not to this method:
      # the block runs once.
      #
      # @param input [Input] the event
      # @return [Boolean] true if the event activates the button
      # @raise [Exception] the exception of the block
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
        put_text(y, @label, align: :center) # only the label is underlined, not the spaces
      end
    end
  end
end
