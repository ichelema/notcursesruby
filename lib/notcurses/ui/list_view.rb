# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module UI
    # List with a selected item and scrolling, written in Ruby (not on top of
    # {Selector}): arrows, PgUp, PgDn, Home, End, mouse wheel, click with
    # BUTTON1 on an item. Enter calls the block, if there is one. With the focus
    # the selected item uses focused_channels on the whole row, without the
    # focus it is in bold. One item per row, truncated to the width.
    #
    # @example
    #   list = Notcurses::UI::ListView.new(app.root, items: %w[one two three]) { |l| open(l.selected_item) }
    class ListView
      include Component

      # @return [Array<String>] items (frozen)
      attr_reader :items

      # @return [Integer, nil] index of the selected item; nil with an empty
      #   list
      attr_reader :selected

      # @param parent [Container] container
      # @param items [Array<String>] items, one line each (the rules of {Label})
      # @param channels [Channels, Integer] colors of the items
      # @param focused_channels [Channels, Integer] colors of the selected item
      #   with the focus
      # @param size [Integer, nil] fixed size in the container, >= 1
      # @param weight [Integer, nil] share of the remaining space, >= 1 (default 1)
      # @yieldparam list [ListView] the list, when Enter arrives
      # @raise [ArgumentError] with an item that is not allowed, with size and
      #   weight together, if channels or focused_channels have the background
      #   with alpha :highcontrast
      # @raise [TypeError] if items is not an Array of String, or an argument
      #   has the wrong type
      # @raise [ClosedError] if the container is closed
      def initialize(parent, items: [], channels: 0, focused_channels: FOCUSED_CHANNELS, size: nil, weight: nil, &block)
        @items = items!(items, Text.host(parent))
        @selected = @items.empty? ? nil : 0
        @top = 0
        @channels = Util.plane_channels_value(channels, "channels")
        @focused_channels = Util.plane_channels_value(focused_channels, "focused_channels")
        @block = block
        attach_component!(parent, size: size, weight: weight)
      end

      # Changes the items and redraws. The selected item stays at the same index
      # (the last one, if the list becomes shorter).
      #
      # @param items [Array<String>] as in {#initialize}
      # @raise [ArgumentError, TypeError] if the items are not allowed
      # @raise [ClosedError] if the component is closed
      def items=(items)
        to_ptr
        @items = items!(items, @plane)
        @selected = @items.empty? ? nil : [@selected || 0, @items.size - 1].min
        redraw
      end

      # Selects an item and redraws (the list scrolls to the item).
      #
      # @param index [Integer] index, 0...items.size
      # @raise [TypeError, ArgumentError] if index is not an index of the list
      # @raise [ClosedError] if the component is closed
      def selected=(index)
        to_ptr
        @selected = Util.integer!(index, "index", 0...@items.size)
        redraw
      end

      # @return [String, nil] the selected item
      def selected_item = @selected && @items[@selected]

      # @return [Boolean] true
      def focusable? = true

      # Moves the selection, or calls the block with Enter.
      #
      # @param input [Input] the event
      # @return [Boolean] true if the event is consumed
      # @raise [Exception] the exception of the block
      def offer_input(input)
        return false if input.release? || input.ctrl? || input.alt? || @items.empty?

        if input.id == Key::ENTER
          return false unless @block

          @block.call(self)
          return true
        end
        index = target_index(input)
        return false if index.nil?

        @selected = index.clamp(0, @items.size - 1)
        redraw
        true
      end

      private

      # @param host [Plane, nil] plane for the check of notcurses (see {Text.check!})
      # @raise [TypeError, ArgumentError] if the items are not allowed
      def items!(items, host)
        raise TypeError, "items deve essere Array, non #{items.class}" unless items.is_a?(Array)

        items.each_with_index.map { |item, i| Text.check!(item, "items[#{i}]", host) }.freeze
      end

      def target_index(input)
        page = [@plane.dim_y - 1, 1].max
        case input.id
        when Key::UP, Key::SCROLL_UP then @selected - 1
        when Key::DOWN, Key::SCROLL_DOWN then @selected + 1
        when Key::PGUP then @selected - page
        when Key::PGDOWN then @selected + page
        when Key::HOME then 0
        when Key::END_KEY then @items.size - 1
        when Key::BUTTON1
          index = @top + input.y - @plane.abs_y
          index if index < @items.size
        end
      end

      def draw
        rows, cols = @plane.dims
        @plane.set_base(egc: " ", channels: @channels)
        return if @items.empty?

        @top = @selected if @selected < @top
        @top = @selected - rows + 1 if @selected >= @top + rows
        @top = @top.clamp(0, [@items.size - rows, 0].max)
        @items[@top, rows].each_with_index do |item, row|
          chosen = @top + row == @selected
          highlight = chosen && focused?
          @plane.channels = highlight ? @focused_channels : @channels
          @plane.styles = (chosen && !highlight) ? :bold : 0
          line = Text.truncate(item, cols)
          line += " " * (cols - Notcurses.strwidth(line)) if highlight
          put_text(row, line)
        end
      end
    end
  end
end
