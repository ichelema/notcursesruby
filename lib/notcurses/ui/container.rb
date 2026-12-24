# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module UI
    # Container: arranges the children in rows (+direction: :vertical+) or in
    # columns (+:horizontal+), in order of creation, with an optional border and
    # an optional title. Each child takes all the space across the axis.
    #
    # Along the axis, first the children with +size:+ receive their size, in
    # order of creation and as long as there is space; then the rest is divided
    # among the others in proportion to +weight:+ (default 1). A child that is
    # left without space is hidden ({Component#visible?} false).
    #
    # @example
    #   form = Notcurses::UI::Container.new(app.root, border: true, title: 'Login')
    #   Notcurses::UI::Label.new(form, text: 'Name:', size: 1)
    #   row = Notcurses::UI::Container.new(form, direction: :horizontal, size: 1)
    class Container
      include Component

      # @return [Array<Symbol>] allowed directions
      DIRECTIONS = %i[vertical horizontal].freeze

      # @return [Symbol] :vertical or :horizontal
      attr_reader :direction

      # @return [String, nil] title, in the top border
      attr_reader :title

      # @param parent [Container, App] container (an App only for {App#root})
      # @param direction [Symbol] :vertical (children in rows) or :horizontal
      #   (children in columns)
      # @param border [Boolean] true = rounded border; the children are inside
      #   it
      # @param title [String, nil] title in the top border (with border: true),
      #   truncated to the width
      # @param channels [Channels, Integer] colors of the border and of the
      #   background
      # @param size [Integer, nil] fixed size in the container, >= 1
      # @param weight [Integer, nil] share of the remaining space, >= 1 (default 1)
      # @raise [ArgumentError] with an unknown direction, a title with
      #   characters that are not allowed (like {Label}), size and weight
      #   together, if channels has the background with alpha :highcontrast, or
      #   like {Component}
      # @raise [TypeError] if an argument has the wrong type
      # @raise [ClosedError] if the container or the App is closed
      def initialize(parent, direction: :vertical, border: false, title: nil, channels: 0, size: nil, weight: nil)
        raise ArgumentError, "direction = #{direction.inspect} is not valid: use :vertical or :horizontal" unless DIRECTIONS.include?(direction)

        @direction = direction
        @border = Util.bool!(border, "border")
        @title = title.nil? ? nil : Text.check!(title, "title", Text.host(parent))
        @channels = Util.plane_channels_value(channels, "channels")
        @children = []
        @closing = false
        attach_component!(parent, size: size, weight: weight)
      end

      # @return [Boolean] true if the container has the border
      def border? = @border

      # @return [Array<Component>] children, in order of creation
      def children = @children.dup

      # Like {Component#layout}, then arranges the children.
      #
      # @param rows [Integer] rows, >= 0
      # @param cols [Integer] columns, >= 0
      # @return [self]
      # @raise [TypeError, ArgumentError] if rows or cols is not an integer >= 0
      # @raise [ClosedError] if the container is closed
      # @raise [Exception] the exception of the drawing of a child
      def layout(rows, cols)
        super
        layout_children if @visible
        self
      end

      # Adds a child and does the layout again. The child calls it at creation.
      #
      # @param child [Component]
      # @return [self]
      # @api private
      def add_child(child)
        @children << child
        @app.keeping_focus { layout_children } if @visible
        self
      end

      # Removes a child and does the layout again (not during the close of the
      # container); if no component has the focus, the App gives it to a
      # component that the layout has shown ({App#restore_focus}). The child
      # calls it when it closes.
      #
      # @param child [Component]
      # @return [self]
      # @raise [Exception] the first exception, of the drawing of a child or of
      #   the component that takes the focus
      # @api private
      def remove_child(child)
        @children.delete(child)
        return self unless @visible && !@closing

        # a hidden sibling may have the space now, even if its first drawing raises (ICH-461)
        Util.run_steps(-> { @app.keeping_focus { layout_children } }, -> { @app.restore_focus })
        self
      end

      private

      def draw
        rows, cols = @plane.dims
        @plane.set_base(egc: " ", channels: @channels)
        return unless @border && rows >= 2 && cols >= 2

        @plane.perimeter(set: :rounded, channels: @channels)
        return unless @title

        @plane.channels = @channels
        put_text(0, " #{@title} ", x: 1, cols: cols - 2)
      end

      def close_parts
        @closing = true
        # even with a Ctrl-C or a throw the other children close: no plane stays open (ICH-459)
        Util.run_steps(*children.reverse.map { |child| -> { child.close } })
      end

      def layout_children
        rows, cols = @plane.dims
        inset = @border ? 1 : 0
        vertical = @direction == :vertical
        along, across = [rows - (2 * inset), cols - (2 * inset)].map { |n| [n, 0].max }
        along, across = across, along unless vertical
        pos = inset
        @children.zip(distribute(along)) do |child, n|
          if n.zero? || across.zero?
            child.layout(0, 0)
            next
          end

          vertical ? child.plane.move(pos, inset) : child.plane.move(inset, pos)
          vertical ? child.layout(n, across) : child.layout(across, n)
          pos += n
        end
      end

      # Space along the axis for each child: the fixed sizes in order, then the
      # rest by weight, with cumulative rounding (the sum is exact).
      def distribute(space)
        left = space
        fixed = @children.map do |child|
          next unless child.layout_size

          n = [child.layout_size, left].min
          left -= n
          n
        end
        weights = @children.map { |child| child.layout_size ? 0 : child.layout_weight }
        total = weights.sum
        acc = 0
        fixed.zip(weights).map do |n, weight|
          next n if n

          start = left * acc / total
          acc += weight
          (left * acc / total) - start
        end
      end
    end
  end
end
