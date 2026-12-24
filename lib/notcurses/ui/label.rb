# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module UI
    # Static text: one row of the plane for each line of the text ("\n"),
    # truncated to the width; the extra lines are not visible. It does not take
    # the focus.
    #
    # @example
    #   Notcurses::UI::Label.new(app.root, text: "Line 1\nLine 2", align: :center, size: 2)
    class Label
      include Component

      # @return [Array<Symbol>] allowed alignments
      ALIGNS = %i[left center right].freeze

      # @return [String] text
      attr_reader :text

      # @return [Symbol] :left, :center or :right
      attr_reader :align

      # @param parent [Container] container
      # @param text [String] text; "\n" separates the lines. Not allowed: TAB,
      #   other control characters, U+2028, U+2029, isolated zero-width
      #   characters (the rules of {Plane#putstr})
      # @param align [Symbol] :left, :center or :right
      # @param styles [Integer, Symbol, Array<Symbol>] styles of the text
      # @param channels [Channels, Integer] colors of the text and of the
      #   background
      # @param size [Integer, nil] fixed size in the container, >= 1
      # @param weight [Integer, nil] share of the remaining space, >= 1 (default 1)
      # @raise [ArgumentError] with a text or an alignment that is not allowed,
      #   with size and weight together, if channels has the background with
      #   alpha :highcontrast
      # @raise [TypeError] if an argument has the wrong type
      # @raise [ClosedError] if the container is closed
      def initialize(parent, text: "", align: :left, styles: [], channels: 0, size: nil, weight: nil)
        @text = Text.check!(text, "text", Text.host(parent), newlines: true)
        raise ArgumentError, "align = #{align.inspect} is not valid: use :left, :center or :right" unless ALIGNS.include?(align)

        @align = align
        @styles = Util.styles_value(styles)
        @channels = Util.plane_channels_value(channels, "channels")
        attach_component!(parent, size: size, weight: weight)
      end

      # Changes the text and redraws.
      #
      # @param text [String] as in {#initialize}
      # @raise [ArgumentError, TypeError] if the text is not allowed
      # @raise [ClosedError] if the component is closed
      def text=(text)
        to_ptr
        @text = Text.check!(text, "text", @plane, newlines: true)
        redraw
      end

      private

      def draw
        @plane.set_base(egc: " ", channels: @channels)
        @plane.styles = @styles
        @plane.channels = @channels
        @text.split("\n").first(@plane.dim_y).each_with_index { |line, y| put_text(y, line, align: @align) }
      end
    end
  end
end
