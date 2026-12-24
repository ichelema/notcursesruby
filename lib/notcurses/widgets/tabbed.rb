# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Tabs (+struct nctabbed*+): a row of headers with the names of the tabs and,
  # below it (or above it, with bottom: true), the content plane, which the
  # block of the selected tab draws at each {#redraw}.
  #
  # The tabs form a circular list: {#leftmost} is the first tab shown in the
  # header, {#selected} the selected one. As in notcurses, only {#redraw} draws:
  # the other methods change the state. break, return and throw cannot leave the
  # block of a tab through the C code: they become a LocalJumpError, which comes
  # out of {#redraw} like an exception of the block.
  #
  # @example
  #   tabbed = Notcurses::Tabbed.new(plane, separator: ' | ')
  #   tabbed.add('One') { |_tab, content| content.erase.putstr('first', y: 0, x: 0) }
  #   tabbed.add('Two') { |_tab, content| content.erase.putstr('second', y: 0, x: 0) }
  #   tabbed.next
  #   tabbed.redraw
  #
  # Lifecycle: the Tabbed takes ownership of the plane and, on close, destroys
  # the plane with all its descendants (+ncplane_family_destroy+), including the
  # child planes created by the user, which are then closed. For this reason
  # {#initialize} and {#close} reject a plane that has the plane of another open
  # widget among its descendants.
  #
  # Resize: after a resize of the plane of the widget call {#redraw}, which
  # brings the header to the new width and the content to the remaining rows.
  # The plane must keep at least 2 rows.
  #
  # 3.0.18 bugs, worked around: the header does not follow the width of the
  # plane (+nctabbed_redraw+ requests a resize of the header to -1 rows, which
  # fails: tabbed.c:35,39) and with bottom: true it is on the second-to-last
  # row, over the last row of the content (tabbed.c:37,191); without tabs the C
  # code does not resize the content either (tabbed.c:27-31). +nctabbed_rotate+,
  # +nctab_move_left+ and +nctab_move_right+ without tabs, and a NULL name or
  # separator, crash (tabbed.c:335-363,247,457,480); +nctab_move+ with both
  # after and before has the adjacency check inverted (tabbed.c:305) and does
  # not update the first tab shown; no function checks that a tab belongs to the
  # widget.
  class Tabbed
    include Widget
    extend Resource::ClassMethods

    # Control characters (C0, DEL, C1): rejected in the names and in the
    # separator.
    CONTROL = /[\u0000-\u001f\u007f-\u009f]/
    private_constant :CONTROL

    # Creates the widget on the plane (+nctabbed_create+): a header row and the
    # content plane with the remaining rows.
    #
    # @param plane [Plane] plane of the widget, owned by the wrapper, with at
    #   least 2 rows; its ownership passes to the Tabbed (not the stdplane, not
    #   the plane of another widget)
    # @param selected_channels [Channels, Integer] colors of the name of the
    #   selected tab
    # @param header_channels [Channels, Integer] colors of the other names
    # @param separator_channels [Channels, Integer] colors of the separator
    # @param separator [String, nil] text between the names; nil = none
    # @param bottom [Boolean] NCTABBED_OPTION_BOTTOM: header at the bottom, on
    #   the last row of the plane
    # @raise [ArgumentError] if the separator contains control characters or
    #   characters that notcurses cannot measure, or if it has more than
    #   16,777,213 bytes, which may not fit in the egcpool
    # @raise [TypeError] if an argument has the wrong type
    # @raise [WidgetError] if the plane has fewer than 2 rows (the plane stays
    #   intact), if the plane cannot be given to the widget (stdplane, plane of
    #   a widget or with a widget among its descendants, borrowed plane); inside
    #   a callback called by notcurses (the plane stays intact); if
    #   +nctabbed_create+ fails (in that case notcurses has destroyed the plane
    #   and its descendants)
    # @raise [ClosedError] if the plane is closed
    def initialize(plane, selected_channels: 0, header_channels: 0, separator_channels: 0, separator: nil,
      bottom: false)
      Guard.run do
        claim_plane!(plane)
        Util.context_of(plane).check_not_in_callback!("Tabbed.new", WidgetError)
        rows = FFI.ncplane_dim_y(Util.ptr_of(plane, Plane, "plane"))
        raise WidgetError, "il piano del Tabbed deve avere almeno 2 righe (ne ha #{rows})" if rows < 2

        opts = FFI::NcTabbedOptions.new
        opts[:selchan] = Util.channels_value(selected_channels, "selected_channels")
        opts[:hdrchan] = Util.channels_value(header_channels, "header_channels")
        opts[:sepchan] = Util.channels_value(separator_channels, "separator_channels")
        sep = Util.c_string((NilClass === separator) ? nil : Tabbed.label!(separator, "separator"), "separator")
        opts[:separator] = sep || ::FFI::Pointer::NULL
        opts[:flags] = Util.flag(bottom, FFI::NCTABBED_OPTION_BOTTOM, "bottom")
        victims = Tabbed.descendants(plane)
        children = Tabbed.children(Util.ptr_of(plane, Plane, "plane"))
        ptr = FFI.nctabbed_create(Util.ptr_of(plane, Plane, "plane"), opts)
        if ptr.null?
          victims.each(&:invalidate!)
          plane_destroyed_on_failure!(plane)
          raise WidgetError, "nctabbed_create ha restituito NULL"
        end

        @tabs = {}
        @drawing = false
        attach!(ptr, plane, owns_plane: true)
        @content_plane = Plane.new(FFI.nctabbed_content_plane(ptr), owned: false, context: @context)
        @content_plane.transfer_to(self)
        @bottom = bottom
        # the C code does not expose the plane of the header: it is the new child that is not the content
        # (tabbed.c:187-208)
        header = Tabbed.children(Util.ptr_of(plane, Plane, "plane")) - children - [@content_plane.address]
        @header = ::FFI::Pointer.new(header.fetch(0))
        fit_header!
      end
    end

    # Destroys the widget, the tabs and the plane with all its descendants
    # (+nctabbed_destroy+). Idempotent. From a +trap+ handler, what
    # {Widget#close} says applies.
    #
    # @return [nil]
    # @raise [WidgetError] inside a callback called by notcurses, or if a
    #   descendant of the plane is the plane of another open widget (close that
    #   widget first)
    def close = super
    alias_method :destroy, :close

    # {#close} run at once (see {Widget#close_now}).
    # @api private
    # @return [nil]
    # @raise [WidgetError] like {#close}
    def close_now
      Guard.run do
        return nil if closed?

        @context.check_not_in_callback!("Notcurses::Tabbed#close", WidgetError)
        victims = Tabbed.descendants(@plane, except: @content_plane)
        super
        victims.each(&:invalidate!)
        @tabs.each_value(&:invalidate!)
        @tabs.clear
        nil
      end
    end

    # Plane of the widget (+nctabbed_plane+).
    # @return [Plane]
    # @raise [ClosedError] if the widget is closed
    def plane = Guard.run { @context.plane_for(FFI.nctabbed_plane(to_ptr)) }

    # Content plane (+nctabbed_content_plane+), a child of the plane of the
    # widget: {#redraw} resizes it and passes it to the block of the selected
    # tab. It belongs to the widget ({Plane#close} does nothing).
    #
    # @return [Plane]
    # @raise [ClosedError] if the widget is closed
    def content_plane = Guard.run { @context.plane_for(FFI.nctabbed_content_plane(to_ptr)) }

    # Redraws the header and the content (+nctabbed_redraw+): calls the block of
    # the selected tab with the content plane, then writes the names starting
    # from {#leftmost}. Without tabs it erases the header. It first brings the
    # header and the content to the size of the plane of the widget: after a
    # resize of the plane it is enough to call redraw.
    #
    # @return [self]
    # @raise [Exception] the exception raised by the block of the tab (the names
    #   are written anyway)
    # @raise [WidgetError] inside the block of a tab, or if the plane of the
    #   widget was reduced to fewer than 2 rows (the header and the content stay
    #   as they are)
    # @raise [PlaneError] if the resize of the header or of the content fails
    # @raise [ClosedError] if the widget is closed
    def redraw
      Guard.run do
        ptr = idle!
        view = Util.ptr_of(@plane, Plane, "plane")
        rows = FFI.ncplane_dim_y(view)
        cols = FFI.ncplane_dim_x(view)
        raise WidgetError, "il piano del Tabbed deve avere almeno 2 righe (ne ha #{rows})" if rows < 2

        fit_header!
        # without tabs nctabbed_redraw returns before it resizes the content (tabbed.c:27-31)
        @content_plane.resize(rows - 1, cols) if @tabs.empty? && @content_plane.dims != [rows - 1, cols]
        @drawing = true
        begin
          FFI.nctabbed_redraw(ptr)
        ensure
          @drawing = false
          fit_header! # with bottom: true the C code moves it back to the second-to-last row (tabbed.c:37)
        end
        @context.raise_callback_errors!
        self
      end
    end

    # Scrolls the header until the name of the selected tab is at least partly
    # visible (+nctabbed_ensure_selected_header_visible+). It first brings the
    # header to the width of the plane of the widget, without redrawing it.
    #
    # @return [self]
    # @raise [WidgetError] inside the block of a tab
    # @raise [PlaneError] if the resize of the header fails
    # @raise [ClosedError] if the widget is closed
    def ensure_selected_header_visible
      Guard.run do
        ptr = idle!
        fit_header!
        FFI.nctabbed_ensure_selected_header_visible(ptr)
        self
      end
    end

    # Adds a tab (+nctabbed_add+). Without after: and before: the tab goes right
    # after the selected one; the first tab becomes the selected one and the
    # first shown. It does not select the new tab and does not redraw.
    #
    # @param name [String] name, without control characters
    # @param after [Tab, nil] the new tab goes right after this one
    # @param before [Tab, nil] the new tab goes right before this one; with
    #   both, before must follow after
    # @yieldparam tab [Tab] the tab
    # @yieldparam content [Plane] the content plane
    # @return [Tab]
    # @raise [ArgumentError] if the name is not valid (control characters, or
    #   more than 16,777,213 bytes), if after or before is not an open tab of
    #   this widget, or if they are not adjacent
    # @raise [TypeError] if an argument has the wrong type
    # @raise [WidgetError] if +nctabbed_add+ fails, or inside the block of a tab
    # @raise [ClosedError] if the widget is closed
    def add(name, after: nil, before: nil, &block)
      Guard.run do
        ptr = idle!
        text = Tabbed.label!(name, "name")
        aptr = member_ptr(after, "after", nil_ok: true)
        bptr = member_ptr(before, "before", nil_ok: true)
        if after && before && FFI.nctab_next(aptr).address != bptr.address
          raise ArgumentError, "add: before deve essere il tab subito dopo after"
        end

        tab = Tab.new(self, block)
        function = block ? tab.function : ::FFI::Pointer::NULL
        tptr = FFI.nctabbed_add(ptr, aptr, bptr, function, text, ::FFI::Pointer::NULL)
        Util.check_ptr!(tptr, WidgetError, "nctabbed_add")
        tab.attach!(tptr)
        @tabs[tptr.address] = tab
      end
    end

    # Deletes a tab (+nctabbed_del+). If it was the selected one or the first
    # shown, the role passes to the next tab. It does not redraw.
    #
    # @param tab [Tab] open tab of this widget
    # @return [self]
    # @raise [ArgumentError] if tab is not an open tab of this widget
    # @raise [TypeError] if tab is not a Tab
    # @raise [WidgetError] if +nctabbed_del+ fails, or inside the block of a tab
    # @raise [ClosedError] if the widget is closed
    def delete(tab)
      Guard.run do
        ptr = idle!
        tptr = member_ptr(tab, "tab")
        Util.check!(FFI.nctabbed_del(ptr, tptr), WidgetError, "nctabbed_del")
        @tabs.delete(tptr.address)
        tab.invalidate!
        self
      end
    end

    # @return [Tab, nil] selected tab (+nctabbed_selected+), nil without tabs
    # @raise [ClosedError] if the widget is closed
    def selected = Guard.run { tab_for(FFI.nctabbed_selected(to_ptr)) }

    # @return [Tab, nil] first tab shown in the header (+nctabbed_leftmost+),
    #   nil without tabs
    # @raise [ClosedError] if the widget is closed
    def leftmost = Guard.run { tab_for(FFI.nctabbed_leftmost(to_ptr)) }

    # @return [Integer] number of tabs (+nctabbed_tabcount+)
    # @raise [ClosedError] if the widget is closed
    def tab_count = Guard.run { FFI.nctabbed_tabcount(to_ptr) }
    alias_method :size, :tab_count

    # @return [Boolean] true if the widget has no tabs
    # @raise [ClosedError] if the widget is closed
    def empty? = tab_count.zero?

    # Tabs in the order of the header, starting from {#leftmost}.
    #
    # @return [Array<Tab>]
    # @raise [ClosedError] if the widget is closed
    def tabs
      Guard.run do
        ptr = to_ptr
        tab = FFI.nctabbed_leftmost(ptr)
        Array.new(FFI.nctabbed_tabcount(ptr)) do
          current = tab_for(tab)
          tab = FFI.nctab_next(tab)
          current
        end
      end
    end

    # Selects a tab (+nctabbed_select+). It does not redraw.
    #
    # @param tab [Tab] open tab of this widget
    # @return [Tab, nil] the tab that was selected before
    # @raise [ArgumentError] if tab is not an open tab of this widget
    # @raise [TypeError] if tab is not a Tab
    # @raise [WidgetError] inside the block of a tab
    # @raise [ClosedError] if the widget is closed
    def select(tab)
      Guard.run do
        ptr = idle!
        tab_for(FFI.nctabbed_select(ptr, member_ptr(tab, "tab")))
      end
    end

    # Selects the next tab in the circular list (+nctabbed_next+). It does not
    # redraw.
    #
    # @return [Tab, nil] the new selected tab, nil without tabs
    # @raise [WidgetError] inside the block of a tab
    # @raise [ClosedError] if the widget is closed
    def next = Guard.run { tab_for(FFI.nctabbed_next(idle!)) }

    # Selects the previous tab (+nctabbed_prev+). It does not redraw.
    #
    # @return [Tab, nil] the new selected tab, nil without tabs
    # @raise [WidgetError] inside the block of a tab
    # @raise [ClosedError] if the widget is closed
    def prev = Guard.run { tab_for(FFI.nctabbed_prev(idle!)) }

    # Scrolls the header (+nctabbed_rotate+): with amt > 0 the first tab shown
    # becomes the one amt places further to the left, with amt < 0 the one amt
    # places further to the right. The selection does not change. Without tabs
    # it does nothing (the C code would crash); amt is reduced modulo the number
    # of tabs.
    #
    # @param amt [Integer] places
    # @return [self]
    # @raise [TypeError] if amt is not an Integer
    # @raise [WidgetError] inside the block of a tab
    # @raise [ClosedError] if the widget is closed
    def rotate(amt)
      Guard.run do
        ptr = idle!
        # Integer ===, as in Util.integer!: after the pointer has been read, no code of amt runs (ICH-773)
        raise TypeError, "amt deve essere Integer, non #{Util.class_name(amt)}" unless Integer === amt

        count = FFI.nctabbed_tabcount(ptr)
        return self if count.zero?

        steps = amt.remainder(count)
        FFI.nctabbed_rotate(ptr, steps) unless steps.zero?
        self
      end
    end

    # @return [Channels] colors of the names that are not selected
    #   (+nctabbed_hdrchan+)
    # @raise [ClosedError] if the widget is closed
    def header_channels = Guard.run { Channels.new(value: FFI.nctabbed_hdrchan(to_ptr)) }

    # @return [Channels] colors of the selected name (+nctabbed_selchan+)
    # @raise [ClosedError] if the widget is closed
    def selected_channels = Guard.run { Channels.new(value: FFI.nctabbed_selchan(to_ptr)) }

    # @return [Channels] colors of the separator (+nctabbed_sepchan+)
    # @raise [ClosedError] if the widget is closed
    def separator_channels = Guard.run { Channels.new(value: FFI.nctabbed_sepchan(to_ptr)) }

    # Changes the colors of the names that are not selected
    # (+nctabbed_set_hdrchan+), from the next {#redraw}.
    #
    # @param channels [Channels, Integer]
    # @raise [TypeError, ArgumentError] if channels is not valid
    # @raise [WidgetError] inside the block of a tab
    # @raise [ClosedError] if the widget is closed
    def header_channels=(channels)
      Guard.run { FFI.nctabbed_set_hdrchan(idle!, Util.channels_value(channels, "channels")) }
    end

    # Changes the colors of the selected name (+nctabbed_set_selchan+).
    #
    # @param channels [Channels, Integer]
    # @raise [TypeError, ArgumentError] if channels is not valid
    # @raise [WidgetError] inside the block of a tab
    # @raise [ClosedError] if the widget is closed
    def selected_channels=(channels)
      Guard.run { FFI.nctabbed_set_selchan(idle!, Util.channels_value(channels, "channels")) }
    end

    # Changes the colors of the separator (+nctabbed_set_sepchan+).
    #
    # @param channels [Channels, Integer]
    # @raise [TypeError, ArgumentError] if channels is not valid
    # @raise [WidgetError] inside the block of a tab
    # @raise [ClosedError] if the widget is closed
    def separator_channels=(channels)
      Guard.run { FFI.nctabbed_set_sepchan(idle!, Util.channels_value(channels, "channels")) }
    end

    # @return [String, nil] separator (+nctabbed_separator+), nil if there is
    #   none
    # @raise [ClosedError] if the widget is closed
    def separator = Guard.run { Util.utf8(FFI.nctabbed_separator(to_ptr)) }

    # Changes the separator (+nctabbed_set_separator+). "" = no visible
    # separator (notcurses does not allow going back to NULL).
    #
    # @param separator [String] without control characters
    # @raise [ArgumentError] if separator is nil (the C code would crash) or is
    #   not valid (control characters, or more than 16,777,213 bytes)
    # @raise [TypeError] if separator is not a String
    # @raise [WidgetError] if the copy fails, or inside the block of a tab
    # @raise [ClosedError] if the widget is closed
    def separator=(separator)
      Guard.run do
        ptr = idle!
        raise ArgumentError, 'separator non può essere nil: usa "" per non mostrarlo' if NilClass === separator

        text = Tabbed.label!(separator, "separator")
        Util.check!(FFI.nctabbed_set_separator(ptr, text), WidgetError, "nctabbed_set_separator")
      end
    end

    # @return [Integer] columns of the separator (+nctabbed_separator_width+), 0 if there is none
    # @raise [ClosedError] if the widget is closed
    def separator_width = Guard.run { FFI.nctabbed_separator_width(to_ptr) }

    # Pointer of the widget outside the block of a tab.
    # @api private
    # @raise [WidgetError] inside the block of a tab
    def idle!
      Guard.run do
        raise WidgetError, "Notcurses::Tabbed: metodo non permesso dentro il blocco di un tab" if @drawing

        to_ptr
      end
    end

    # C pointer of an open tab of this widget.
    # @api private
    # @raise [TypeError, ArgumentError] if tab is not an open tab of this widget
    def member_ptr(tab, name, nil_ok: false)
      Guard.run do
        return ::FFI::Pointer::NULL if nil_ok && NilClass === tab
        raise TypeError, "#{name} deve essere Notcurses::Tab, non #{Util.class_name(tab)}" unless Tab === tab

        # closed? and the membership are read without methods of the Tab: a Tab with redefined methods is user code
        # (ICH-789)
        raise ArgumentError, "#{name} non è un tab aperto di questo Tabbed" if Tab.instance_method(:closed?).bind_call(tab)

        ptr = Kernel.instance_method(:instance_variable_get).bind_call(tab, :@ptr)
        addr = (::FFI::Pointer === ptr) ? ::FFI::Pointer.instance_method(:address).bind_call(ptr) : nil
        member = addr ? @tabs[addr] : nil
        unless member && BasicObject.instance_method(:equal?).bind_call(member, tab)
          raise ArgumentError, "#{name} non è un tab aperto di questo Tabbed"
        end

        ptr
      end
    end

    # Ruby Tab of an nctab* of this widget.
    # @api private
    # @return [Tab, nil] nil for NULL
    def tab_for(ptr) = ptr.null? ? nil : @tabs.fetch(ptr.address)

    # Valid text for the names and the separator.
    # @api private
    # @return [String]
    # @raise [TypeError, ArgumentError] if the text is not valid
    def self.label!(value, name)
      text = Util.string!(value, name)
      raise ArgumentError, "#{name} = #{Util.shown(value)} contiene caratteri di controllo" if text.match?(CONTROL)

      Notcurses.strwidth(text)
      Util.widget_bytes!(text, name)
    end

    # Known planes that descend from plane; it rejects those of an open widget,
    # which the family destroy of the C code would destroy under the widget.
    # @api private
    # @return [Array<Plane>]
    # @raise [WidgetError] if a descendant is the plane of another widget
    def self.descendants(plane, except: nil)
      Guard.run do
        ptr = Util.ptr_of(plane, Plane, "plane")
        victims = Util.context_of(plane).tracked_planes.select do |other|
          !other.equal?(plane) && FFI.ncplane_descendant_p(other.address_ptr, ptr) != 0
        end
        if victims.any? { |other| other.widget_plane? && !other.equal?(except) }
          raise WidgetError, "un discendente del piano è il piano di un widget aperto (chiudi prima quel widget)"
        end

        victims
      end
    end

    # Addresses of the direct children of a plane, read from its pile.
    # @api private
    # @param ptr [::FFI::Pointer] C plane
    # @return [Array<Integer>]
    def self.children(ptr)
      Guard.run do
        found = []
        pl = FFI.ncpile_top(ptr)
        until pl.null?
          found << pl.address if pl.address != ptr.address && FFI.ncplane_parent(pl).address == ptr.address
          pl = FFI.ncplane_below(pl)
        end
        found
      end
    end

    private

    # Brings the header to the width of the plane of the widget and, with
    # bottom: true, to its last row: in 3.0.18 nctabbed_redraw requests a resize
    # of the header to -1 rows, which fails without an error (tabbed.c:35, 39),
    # and puts it on the second-to-last row (tabbed.c:37). Plane#resize clears a
    # wide glyph that the new edge cuts.
    def fit_header!
      Guard.run do
        view = Util.ptr_of(@plane, Plane, "plane")
        rows = FFI.ncplane_dim_y(view)
        cols = FFI.ncplane_dim_x(view)
        # a borrowed Plane is reported as closed as soon as the context destroys another plane (Plane#closed?): every
        # call needs a new one
        header = @context.plane_for(@header)
        header.resize(1, cols) unless header.dim_x == cols
        header.move(rows - 1, 0) if @bottom
      end
    end

    def destroy_native
      Guard.run do
        FFI.nctabbed_destroy(@ptr)
      end
    end
  end

  # Tab of a {Tabbed} (+struct nctab*+). It is obtained from {Tabbed#add}; it
  # stays valid until {Tabbed#delete} or until the widget is closed (then
  # ClosedError).
  class Tab
    include Resource

    # @return [Tabbed] widget of the tab
    # @api private
    attr_reader :tabbed

    # @return [#call, nil] block that draws the content when the tab is
    #   selected, called with (tab, content plane)
    attr_reader :callback

    # @api private
    # @return [::FFI::Function] trampoline of the tabcb
    attr_reader :function

    # Tab not inserted yet: {Tabbed#add} creates it before the C call.
    # @api private
    def initialize(tabbed, callback)
      @tabbed = tabbed
      @owner = tabbed
      @callback = callback
      @ptr = nil
      @closed = false
      ctx = tabbed.context
      @function = ::FFI::Function.new(:void, %i[pointer pointer pointer]) do |_tab, plane_ptr, _curry|
        Util.guard(ctx.callback_errors, nil) do
          ctx.callback_scope { @callback&.call(self, ctx.plane_for(plane_ptr)) }
        end
      end
    end

    # @api private
    def attach!(ptr)
      @ptr = ptr
    end

    # Tab deleted by the C code: closed, trampoline released.
    # @api private
    def invalidate!
      @closed = true
      @function = nil
      @callback = nil
    end

    # @return [String] name (+nctab_name+)
    # @raise [ClosedError] if the tab is closed
    def name = Guard.run { Util.utf8(FFI.nctab_name(to_ptr)) }

    # Changes the name (+nctab_set_name+), from the next {Tabbed#redraw}.
    #
    # @param name [String] name, without control characters
    # @raise [ArgumentError, TypeError] if name is not valid (nil included: the
    #   C code would crash; also more than 16,777,213 bytes)
    # @raise [WidgetError] if the copy fails, or inside the block of a tab
    # @raise [ClosedError] if the tab is closed
    def name=(name)
      Guard.run do
        @tabbed.idle!
        ptr = to_ptr
        Util.check!(FFI.nctab_set_name(ptr, Tabbed.label!(name, "name")), WidgetError, "nctab_set_name")
      end
    end

    # @return [Integer] columns of the name (+nctab_name_width+)
    # @raise [ClosedError] if the tab is closed
    def name_width = Guard.run { FFI.nctab_name_width(to_ptr) }

    # @return [Tab] tab on the right in the circular list (+nctab_next+); with a
    #   single tab, the tab itself
    # @raise [ClosedError] if the tab is closed
    def next = Guard.run { @tabbed.tab_for(FFI.nctab_next(to_ptr)) }

    # @return [Tab] tab on the left in the circular list (+nctab_prev+)
    # @raise [ClosedError] if the tab is closed
    def prev = Guard.run { @tabbed.tab_for(FFI.nctab_prev(to_ptr)) }

    # Changes the block of the tab (+nctab_set_cb+), from the next
    # {Tabbed#redraw}.
    #
    # @param callback [#call, nil] object with +call(tab, content_plane)+, or
    #   nil for no drawing
    # @raise [TypeError] if callback does not respond to call
    # @raise [WidgetError] inside the block of a tab
    # @raise [ClosedError] if the tab is closed
    def callback=(callback)
      Guard.run do
        unless NilClass === callback || callback.respond_to?(:call)
          raise TypeError, "callback deve rispondere a call, o essere nil, non #{Util.class_name(callback)}"
        end

        @tabbed.idle!
        FFI.nctab_set_cb(to_ptr, callback ? @function : ::FFI::Pointer::NULL)
        @callback = callback
      end
    end

    # Moves the tab right after the one given in after:, or right before the one
    # given in before: (+nctab_move+): give exactly one of the two. The wrapper
    # keeps the first tab shown consistent: if the tab that moves was the first,
    # the first becomes the one that followed it; if it moves before the first,
    # it becomes the first. The first tab, moved right before the tab on its
    # right in the header, stays where it is and stays the first. It does not
    # redraw.
    #
    # @param after [Tab, nil] open tab of the same widget
    # @param before [Tab, nil] open tab of the same widget
    # @return [self]
    # @raise [ArgumentError] with neither after: nor before:, with both, with a
    #   tab of another widget or with the tab itself
    # @raise [TypeError] if after or before is not a Tab
    # @raise [WidgetError] if +nctab_move+ fails, or inside the block of a tab
    # @raise [ClosedError] if the tab or the widget is closed
    def move(after: nil, before: nil)
      Guard.run do
        nt = @tabbed.idle!
        unless (NilClass === after) ^ (NilClass === before)
          raise ArgumentError, "move: indica esattamente uno tra after: e before:"
        end

        target = after || before
        tptr = @tabbed.member_ptr(target, after ? "after" : "before")
        if BasicObject.instance_method(:equal?).bind_call(target, self)
          raise ArgumentError, "move: un tab non si sposta accanto a se stesso"
        end

        ptr = to_ptr
        left = FFI.nctabbed_leftmost(nt).address
        nxt = FFI.nctab_next(ptr)
        # before its successor the tab does not move: nctab_move leaves the list as it was
        follower = nxt if left == ptr.address && !(before && nxt.address == tptr.address)
        rc = after ? FFI.nctab_move(nt, ptr, tptr, ::FFI::Pointer::NULL) : FFI.nctab_move(nt, ptr, ::FFI::Pointer::NULL, tptr)
        Util.check!(rc, WidgetError, "nctab_move")
        # nctab_move does not update the first tab shown (tabbed.c:303-332)
        if follower
          FFI.nctabbed_rotate(nt, -1) until FFI.nctabbed_leftmost(nt).address == follower.address
        elsif before && left == tptr.address
          FFI.nctabbed_rotate(nt, 1) # the tab is now right before the first one: it becomes the first
        end
        self
      end
    end

    # Swaps the tab with the one on its left (+nctab_move_left+); the first tab
    # shown becomes the last. It does not redraw.
    #
    # @return [self]
    # @raise [WidgetError] inside the block of a tab
    # @raise [ClosedError] if the tab is closed
    def move_left
      Guard.run do
        nt = @tabbed.idle!
        FFI.nctab_move_left(nt, to_ptr)
        self
      end
    end

    # Swaps the tab with the one on its right (+nctab_move_right+); the last tab
    # becomes the first shown. It does not redraw.
    #
    # @return [self]
    # @raise [WidgetError] inside the block of a tab
    # @raise [ClosedError] if the tab is closed
    def move_right
      Guard.run do
        nt = @tabbed.idle!
        FFI.nctab_move_right(nt, to_ptr)
        self
      end
    end
  end
end
