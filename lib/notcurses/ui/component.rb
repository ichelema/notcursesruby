# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module UI
    # Colors of the components with the focus, except {Button} (and of the
    # selected item of a {ListView} with the focus): white on blue, readable on
    # a light terminal and on a dark one.
    FOCUSED_CHANNELS = Channels.rgb(0xff, 0xff, 0xff, 0x00, 0x5f, 0xaf)

    # Colors of a {TextInput} without the focus: black on light gray, so the
    # field is visible even when it is empty.
    FIELD_CHANNELS = Channels.rgb(0x00, 0x00, 0x00, 0xbc, 0xbc, 0xbc)

    # Text of the components: check, truncation, wrapping and cleaning.
    # @api private
    module Text
      # Characters that notcurses can write as zero-width EGCs, with the Unicode
      # categories of Ruby: a first filter, with a message of its own. It does
      # not see U+3164 and U+FFA0 (letters with wcwidth 0) and, on Ruby 3.1-3.4,
      # the marks of Unicode 14 and later: {Plane#check_text!} does the exact
      # check, with +wcwidth+ and the pieces into which the C code splits the
      # text (ICH-683).
      ZERO_WIDTH = /[\p{Mn}\p{Me}\p{Cf}ᅠ-ᇿힰ-퟿]/

      module_function

      # Checks the text of a component with the rules of {Plane#putstr}, so an
      # error comes out at the creation and not at a later layout.
      # {Plane#check_text!} checks on plane the rules that depend on notcurses
      # (the graphemes that notcurses 3.0.18 splits with a piece 0 columns wide,
      # like the keycap "1️⃣").
      #
      # @param text [String] text
      # @param name [String] name used in the error message
      # @param plane [Plane, nil] plane for the check of notcurses: the one of
      #   the component, or the one of {host} before the creation; nil = only
      #   the rules that Ruby sees by itself
      # @param newlines [Boolean] true = "\n" allowed (it separates the lines)
      # @return [String] frozen UTF-8 copy
      # @raise [TypeError] if text is not a String
      # @raise [ArgumentError] if text is not valid UTF-8 or contains NUL, TAB,
      #   "\n" (without newlines), another control character, U+2028, U+2029, an
      #   isolated zero-width character, a lone regional indicator (notcurses
      #   counts it as 1 column wide, the terminals draw it 2 columns wide), a
      #   grapheme that notcurses writes with a piece 0 columns wide or a
      #   character of 16 MiB or more ({Plane#check_text!})
      def check!(text, name, plane, newlines: false)
        str = Util.string!(text, name)
        raise ArgumentError, "#{name} contiene un TAB: espandilo prima (per esempio con String#gsub)" if str.include?("\t")
        raise ArgumentError, "#{name} contiene un a capo" if !newlines && str.include?("\n")
        raise ArgumentError, "#{name} contiene un carattere di controllo" if str.match?(/(?!\n)\p{Cc}/)
        raise ArgumentError, "#{name} contiene U+2028 o U+2029, che notcurses tronca a un byte" if str.match?(/[\u2028\u2029]/)
        if str.match?(ZERO_WIDTH) && str.each_grapheme_cluster.any? { |g| zero_width?(g) }
          raise ArgumentError, "#{name} contiene un carattere di larghezza zero isolato"
        end
        Util.lone_regional_indicator!(str, name)

        plane&.check_text!(str, name) unless str.ascii_only?
        -str
      end

      # Plane for {check!} when the component does not have its own yet: the one
      # of the container, or the stdplane for an App.
      #
      # @param parent [Object] the parent passed to the constructor
      # @return [Plane, nil] nil if parent is not a Container or an App, or if
      #   it is closed: the creation of the component then gives the error
      def host(parent)
        case parent
        when Container then parent.plane unless parent.closed?
        when App then parent.context.stdplane unless parent.closed?
        end
      end

      # @param grapheme [String] a grapheme cluster
      # @return [Boolean] true if notcurses measures it 0 columns wide
      def zero_width?(grapheme) = grapheme.match?(ZERO_WIDTH) && Notcurses.strwidth(grapheme).zero?

      # The longest prefix of str that fits in cols columns, without splitting a
      # grapheme cluster.
      #
      # @param str [String] text without control characters
      # @param cols [Integer] available columns
      # @return [String]
      def truncate(str, cols)
        return "" unless cols.positive?
        return str[0, cols] if str.ascii_only?
        return str if Notcurses.strwidth(str) <= cols

        width = 0
        out = +""
        str.each_grapheme_cluster do |g|
          width += Notcurses.strwidth(g)
          break if width > cols

          out << g
        end
        out
      end

      # Lines of the text, word-wrapped to cols columns: "\n" ends a paragraph,
      # the spaces between the words become one, a word wider than cols wraps
      # where needed.
      #
      # @param str [String] text without control characters, except "\n"
      # @param cols [Integer] columns, >= 1
      # @return [Array<String>]
      def wrap(str, cols)
        str.split("\n", -1).flat_map do |paragraph|
          lines = [+""]
          width = 0
          paragraph.split(" ").each do |word|
            wlen = Notcurses.strwidth(word)
            if width.positive? && width + 1 + wlen <= cols
              lines.last << " " << word
              width += 1 + wlen
              next
            end
            lines << +"" if width.positive?
            width = 0
            word.each_grapheme_cluster do |g|
              gw = Notcurses.strwidth(g)
              if width.positive? && width + gw > cols
                lines << +""
                width = 0
              end
              lines.last << g
              width += gw
            end
          end
          lines
        end
      end

      # A line of arbitrary bytes made writable: invalid UTF-8, control
      # characters, U+2028, U+2029 and isolated zero-width characters become
      # "?"; TAB becomes spaces up to the next column that is a multiple of 8.
      #
      # @param bytes [String] line without "\n", in any encoding
      # @return [String] UTF-8
      def clean(bytes)
        str = bytes.dup.force_encoding(Encoding::UTF_8).scrub("?")
        str.gsub!(/(?!\t)[\p{Cc}\u2028\u2029]/, "?")
        str = expand_tabs(str) if str.include?("\t")
        return str unless str.match?(ZERO_WIDTH)

        str.each_grapheme_cluster.map { |g| zero_width?(g) ? "?" : g }.join
      end

      # @param str [String] text without control characters except TAB
      # @return [String] str with the TABs expanded (tab stops every 8 columns)
      def expand_tabs(str)
        col = 0
        str.split(/(\t)/).map do |part|
          if part == "\t"
            n = 8 - (col % 8)
            col += n
            " " * n
          else
            col += Notcurses.strwidth(part)
            part
          end
        end.join
      end
    end
    private_constant :Text

    # Protocol of the components of an {App}: the composite widgets
    # ({Container}, {Label}, {Button}, {TextInput}, {ListView}, {LogView},
    # {Dialog}) and the components written by the user.
    #
    # Each component has a plane of its own, a child of the plane of the
    # container (of the stdplane for {App#root} and for a {Dialog}). The
    # container decides position and size with {#layout}; at each layout the
    # component redraws everything from its own state ({#redraw}), so it does
    # not depend on the content of the plane after a resize. With 0 rows or 0
    # columns the component is hidden: the plane becomes 1x1 outside the screen,
    # and Tab and the mouse skip it.
    #
    # Lifecycle: {#close} closes the children, removes the component from the
    # container (which does the layout again) and from the App, then closes the
    # plane. {App#close} (also from {Context#close}) closes all the components.
    #
    # Threads: like {App}, only from the thread of the loop.
    #
    # To write a component: the class includes the module, calls
    # +attach_component!(parent, size:, weight:)+ at the end of +initialize+ and
    # implements the private method +draw+, which draws on {#plane} (already
    # erased). If +draw+ raises during the creation, the component closes and
    # +new+ propagates the exception. A focusable component redefines
    # {#focusable?} and {#offer_input}, and draws the state of the focus from
    # {#focused?}.
    #
    # @example A clock
    #   class Clock
    #     include Notcurses::UI::Component
    #
    #     def initialize(parent, size: 1)
    #       attach_component!(parent, size: size, weight: nil)
    #     end
    #
    #     private
    #
    #     def draw = plane.putstr(Time.now.strftime('%T')[0, plane.dim_x], y: 0, x: 0)
    #   end
    #   clock = Clock.new(app.root)
    #   app.every(1) { clock.redraw }
    module Component
      include Resource

      # Position of the hidden planes, outside the screen.
      OFFSCREEN = -65_536
      private_constant :OFFSCREEN

      # @return [App]
      attr_reader :app

      # @return [Container, nil] container; nil for {App#root} and {Dialog}
      attr_reader :parent

      # @return [Integer, nil] fixed size along the axis of the container, or
      #   nil (the weight is used)
      # @api private
      attr_reader :layout_size

      # @return [Integer] share of the space that remains after the fixed sizes
      # @api private
      attr_reader :layout_weight

      # @return [Context]
      def context = @app.context

      # @return [Plane] plane of the component
      # @raise [ClosedError] if the component is closed
      def plane
        to_ptr
        @plane
      end

      # Handles an event. {App} offers it to the component with the focus (for
      # the mouse, to the component under it), then to the containers above that
      # component, until one consumes it. The key releases do not reach the
      # components; the mouse releases do. The release that ends a drag reaches
      # the component of the press, not the one under the mouse (see
      # {#offer_drag}).
      #
      # @param input [Input] the event
      # @return [Boolean] true if the component consumes the event (default
      #   false)
      def offer_input(input)
        false
      end

      # Handles a movement of the mouse during a drag that started on this
      # component (pointer capture). notcurses delivers the movement with a
      # button pressed as a new press of the same button: {App} offers it here,
      # to the component that received the first press of BUTTON1..3, then to
      # the containers above it, even when the pointer has left the component
      # ({Input#y} and {Input#x} can be outside the plane). The focus does not
      # change. The release that ends the drag reaches {#offer_input} of this
      # component. A movement that nobody consumes reaches {App#on_input}.
      #
      # If the component closes, hides or leaves the active root (a {Dialog}
      # opens), even inside this method, the capture is dropped: the event no
      # longer goes up to the containers, and the rest of the drag, release
      # included, goes only to {App#on_input}, even if the component becomes
      # visible again or the dialog closes. On the Linux console (gpm) {App}
      # does not recognize the drag: this method is not called.
      #
      # @example A cursor that follows the mouse
      #   class Slider
      #     include Notcurses::UI::Component
      #
      #     attr_reader :pos
      #
      #     def initialize(parent)
      #       @pos = 0
      #       attach_component!(parent, size: 1, weight: nil)
      #     end
      #
      #     def offer_input(input) = input.id == Notcurses::Key::BUTTON1 && input.press? && move_to(input.x)
      #     def offer_drag(input) = input.id == Notcurses::Key::BUTTON1 && move_to(input.x)
      #
      #     private
      #
      #     def move_to(x)
      #       @pos = (x - plane.abs_x).clamp(0, plane.dim_x - 1)
      #       redraw
      #       true
      #     end
      #
      #     def draw
      #       @pos = @pos.clamp(0, plane.dim_x - 1) # also after a resize that narrows the plane
      #       plane.putstr('#', y: 0, x: @pos)
      #     end
      #   end
      #   slider = Slider.new(app.root)
      #
      # @param input [Input] the movement: a press of the button of the drag
      # @return [Boolean] true if the component consumes the movement (default
      #   false)
      def offer_drag(input)
        false
      end

      # @return [Boolean] true if the component can have the focus (default
      #   false)
      def focusable? = false

      # @return [Boolean] true if the component has the focus
      def focused? = !closed? && @app.focused.equal?(self)

      # Asks {App#focus} for the focus.
      #
      # @return [self]
      # @raise [ArgumentError] like {App#focus}
      # @raise [ClosedError] if the component is closed
      def focus
        @app.focus(self)
        self
      end

      # @return [Boolean] false if the component is closed, or if the container
      #   (or one of its ancestors) has not given it any space
      def visible?
        return false if closed? || !@visible

        @parent.nil? || @parent.visible?
      end

      # Gives the component its size and redraws it. The container calls it,
      # after it has moved the plane. With 0 rows or 0 columns it hides the
      # component (and the focus passes to the next one).
      #
      # @param rows [Integer] rows, >= 0
      # @param cols [Integer] columns, >= 0
      # @return [self]
      # @raise [TypeError, ArgumentError] if rows or cols is not an integer >= 0
      # @raise [ClosedError] if the component is closed
      # @raise [Exception] the exception of the drawing
      def layout(rows, cols)
        to_ptr
        Util.nonneg_int!(rows, "rows")
        Util.nonneg_int!(cols, "cols")
        if rows.zero? || cols.zero?
          @visible = false
          @app.release_capture(self) # before the resize: a resize callback of a child plane can raise
          @plane.resize(1, 1) unless @plane.dims == [1, 1]
          @plane.move(OFFSCREEN, OFFSCREEN)
          @app.release_focus(self)
        else
          @visible = true
          @plane.resize(rows, cols) unless @plane.dims == [rows, cols]
          redraw
        end
        self
      end

      # Erases the plane and redraws it from the state of the component. On a
      # hidden component it does nothing.
      #
      # @return [self]
      # @raise [ClosedError] if the component is closed
      # @raise [Exception] the exception of the drawing
      def redraw
        to_ptr
        return self unless @visible

        @plane.erase
        draw
        self
      end

      # Position of the terminal cursor when the component has the focus.
      #
      # @return [Array(Integer, Integer), nil] [row, column] in the plane of the
      #   component, or nil (hidden cursor; default)
      def cursor = nil

      # Closes the component: the children, then the plane. The focus passes to
      # the next component; the container does the layout again. Idempotent. If
      # a step raises (the redraw of the component that takes the focus, the
      # close of a child, the layout of the container) or exits with throw, the
      # other steps continue; close raises the first exception again.
      #
      # @return [nil]
      # @raise [PlaneError] if notcurses reports an error when it destroys the
      #   plane (the component counts as closed anyway)
      # @raise [Exception] the first exception of the steps: the component and
      #   the children count as closed anyway
      def close
        return nil if @closed

        # each step runs even if an earlier one raises, with any exception, or exits with throw: the first one counts
        # (ICH-459)
        Util.run_steps(
          -> { @app.release_focus(self) },
          -> { close_parts },
          -> { @app.unregister(self) },
          -> { @parent&.remove_child(self) },
          lambda {
            @closed = true
            @plane.close
          }
        )
        nil
      end

      private

      # Creates the plane of the component and adds the component to the
      # container, which does the layout again. It must be called at the end of
      # initialize.
      #
      # @param parent [Container, App] container; an App only for {App#root} and
      #   for a {Dialog}
      # @param size [Integer, nil] fixed size along the axis of the container
      #   (rows in a vertical container, columns in a horizontal one), >= 1
      # @param weight [Integer, nil] share of the remaining space, >= 1 (default 1)
      # @return [void]
      # @raise [ArgumentError] with size and weight together, or with an App
      #   that already has the root for a component that is not a Dialog
      # @raise [TypeError] if parent is not a Container or an App
      # @raise [ClosedError] if the container or the App is closed
      # @raise [Exception] the exception of the drawing: the component is
      #   already closed
      def attach_component!(parent, size:, weight:)
        raise ArgumentError, "usa size: oppure weight:, non entrambi" if size && weight

        @layout_size = size && Util.integer!(size, "size", 1..Util::NONNEG_INT.max)
        @layout_weight = weight.nil? ? 1 : Util.integer!(weight, "weight", 1..Util::NONNEG_INT.max)
        case parent
        when Container
          host = parent.plane
          @app = parent.app
          @parent = parent
        when App
          raise ClosedError, "Notcurses::UI::App: applicazione già chiusa" if parent.closed?
          unless parent.root.nil? || is_a?(Dialog)
            raise ArgumentError, "#{self.class.name}: sopra l'App stanno solo root e i Dialog (usa app.root)"
          end

          host = parent.context.stdplane
          @app = parent
          @parent = nil
        else raise TypeError, "parent deve essere Notcurses::UI::Container o App, non #{parent.class}"
        end
        @plane = host.create_child(rows: 1, cols: 1, y: OFFSCREEN, x: OFFSCREEN)
        @plane.set_base(egc: " ") # opaque: a Dialog covers what is under it
        @ptr = @plane.to_ptr
        @closed = false
        @visible = false
        close_on_error do
          @parent&.add_child(self)
          @app.attached(self)
        end
      end

      # Runs the block; if the block raises, closes the component (which leaves
      # the container and the App), puts the focus back where it was and
      # propagates the original exception, even if the close fails.
      # @param before [Array] state of the focus to restore ({App#focus_state})
      # @return [void]
      def close_on_error(before = @app.focus_state)
        yield
      rescue Exception => e # rubocop:disable Lint/RescueException
        begin
          close
        rescue
          nil # the error of the creation counts, not the one of the cleanup
        end
        begin
          @app.restore_focus_state(before)
        rescue
          nil # before can no longer have the focus (closed, hidden or outside the dialog)
        end
        raise e
      end

      # Drawing of the component on the plane, which is already erased.
      # @return [void]
      def draw
      end

      # Closes the parts of the component before the plane (the children of a
      # Container).
      # @return [void]
      def close_parts
      end

      # Writes str in row y, from column x, truncated to cols columns and
      # aligned in that space, with the current style and colors of the plane.
      def put_text(y, str, x: 0, cols: @plane.dim_x - x, align: :left)
        line = Text.truncate(str, cols)
        return if line.empty?

        unless align == :left
          gap = cols - Notcurses.strwidth(line)
          x += (align == :center) ? gap / 2 : gap
        end
        @plane.putstr(line, y: y, x: x)
      rescue ArgumentError, PlaneError
        raise if line.nil? || line.ascii_only?

        # the graphemes that notcurses 3.0.18 splits with a piece 0 columns wide (the keycap "1️⃣"), and the long EGCs
        # without space in the egcpool (PlaneError), become "?": the text of LogView (raw bytes) needs this; Text.check!
        # already rejects such text in the other components (ICH-232)
        @plane.move_cursor(y, x)
        line.each_grapheme_cluster do |g|
          @plane.putstr(g)
        rescue ArgumentError, PlaneError
          @plane.putstr("?" * Notcurses.strwidth(g))
        end
      end
    end
  end
end
