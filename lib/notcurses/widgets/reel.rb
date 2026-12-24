# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Reel: a column of tablets of variable height among which the focus moves,
  # like +struct ncreel*+ of notcurses.
  #
  # Written in Ruby on top of {Plane}: in 3.0.18 ncreel corrupts the heap during
  # normal navigation (+trim_reel_overhang+ destroys the plane of a tablet that
  # is still bound to the widget and then reads it, reel.c:494-544), so the
  # wrapper does not call any +ncreel_*+ or +nctablet_*+ function. Each visible
  # tablet has a border plane (a child of the plane of the reel) and a data
  # plane (a child of the border), created again at each redraw; the border is
  # rounded, as in the C code.
  #
  # @example
  #   reel = Notcurses::Reel.new(plane, focused_channels: Notcurses::Channels.rgb(255, 255, 0, 0, 0, 0))
  #   3.times do |i|
  #     reel.add do |tablet, _draw_from_top|
  #       tablet.plane.putstr("tablet #{i}", y: 0, x: 0)
  #       1
  #     end
  #   end
  #   reel.next
  #
  # Drawing. The block of a tablet receives +(tablet, draw_from_top)+ and draws
  # in {Tablet#plane} starting from the first row; the plane is as tall as the
  # data space of the reel. The block returns the number of rows used (Integer,
  # limited to 0..rows of the plane; 0 = the tablet has no data plane and takes
  # only its horizontal borders, or an empty row if it has none). The tablet
  # with the focus is drawn first and has the full height; draw_from_top is
  # false for the tablets above the focus: if the reel cuts them, their lower
  # part stays visible (put it at the bottom), while for the tablets below the
  # focus the upper part stays visible. Inside the block it is not possible to
  # call the methods that change the reel, to create widgets or to destroy
  # planes (WidgetError). The block runs inside the operation of the method that
  # redraws: a Fiber suspended in the block (for example an external Enumerator
  # left halfway) defers the stop of the context until it resumes (see
  # {Context#close}).
  #
  # Layout: the tablet with the focus stays where it was, if possible; one that
  # comes from below (or from above) rests against the bottom (or top) edge;
  # there is an empty row between two tablets; the empty space stays at the
  # bottom; a tablet at the edge that does not fit is cut, and its border on the
  # side of the cut is not drawn.
  #
  # Differences from ncreel of 3.0.18:
  # - infinite_scroll: and circular: work as the header promises; the C code
  #   validates them and then ignores them (reel.c:774-781): its list is always
  #   circular, in the navigation and in the drawing (like infinite_scroll:
  #   true, circular: true);
  # - without after: and before: {#add} puts the tablet at the end of the list
  #   (the C code puts it right before the one with the focus);
  # - if the tablet with the focus is deleted, the focus goes to the next one
  #   or, if it was the last, to the previous one (in the C code it always goes
  #   to the next one in the circular list);
  # - at each redraw the plane of the reel is erased (the base cell stays);
  # - a tablet above the focus can be cut at the top and one below it at the
  #   bottom, but the block is called only once per redraw, also for the tablets
  #   that then do not fit;
  # - PgUp, PgDn and clicks, as in 3.0.18, are not handled by {#offer_input}.
  #
  # Lifecycle: like the other widgets (see {Widget}): the reel takes ownership
  # of the plane and destroys it with {#close} (the children created by the user
  # move to the parent; the planes of the tablets are destroyed). There is no C
  # object: {#to_ptr} returns the +ncplane*+ of the reel.
  class Reel
    include Widget
    extend Resource::ClassMethods

    # Sides of the masks (+NCBOXMASK_*+): a side that is in the mask is not drawn.
    SIDES = {
      top: FFI::NCBOXMASK_TOP, right: FFI::NCBOXMASK_RIGHT, bottom: FFI::NCBOXMASK_BOTTOM, left: FFI::NCBOXMASK_LEFT
    }.freeze

    # Space of the reel for the tablets (rows and columns of the plane of the
    # reel) and borders of the tablets (1 = side drawn).
    Geometry = Struct.new(:top, :bottom, :left, :width, :tb_top, :tb_bottom, :tb_left, :tb_right) do
      # @return [Integer] rows of the horizontal borders of a tablet (0..2)
      def tbv = tb_top + tb_bottom
      # @return [Integer] rows available for the data of a tablet
      def data_rows = bottom - top + 1 - tbv
      # @return [Integer] columns available for the data of a tablet
      def data_cols = width - tb_left - tb_right
    end
    private_constant :Geometry

    # Place of a tablet in the layout: row, visible rows, cut side.
    Slot = Struct.new(:tablet, :y, :rows, :cut)
    private_constant :Slot

    # Creates the reel on the plane and draws the border.
    #
    # @param plane [Plane] plane of the reel, owned by the wrapper; its
    #   ownership passes to the reel (not the stdplane, not the plane of another
    #   widget)
    # @param border_mask [Integer, Array<Symbol>] sides of the border of the
    #   reel that must not be drawn: an NCBOXMASK_* mask (0..15) or an Array of
    #   :top, :right, :bottom, :left
    # @param border_channels [Channels, Integer] colors of the border of the
    #   reel
    # @param tablet_mask [Integer, Array<Symbol>] sides of the border of the
    #   tablets that must not be drawn, like border_mask
    # @param tablet_channels [Channels, Integer] colors of the border of the
    #   tablets
    # @param focused_channels [Channels, Integer] colors of the border of the
    #   tablet with the focus
    # @param infinite_scroll [Boolean] NCREEL_OPTION_INFINITESCROLL: the
    #   navigation does not stop at the ends (from the last tablet it goes to
    #   the first and vice versa)
    # @param circular [Boolean] NCREEL_OPTION_CIRCULAR, requires
    #   infinite_scroll: the drawing is circular too: the last tablets appear
    #   above the first one and the first ones below the last one, even when the
    #   space would be enough to show them in order
    # @raise [ArgumentError] with a mask outside 0..15 or with an unknown side,
    #   or with circular: true without infinite_scroll: true
    # @raise [TypeError] if an argument has the wrong type
    # @raise [WidgetError] if the plane cannot be given to the reel (stdplane,
    #   plane of a widget, borrowed plane); inside a callback called by
    #   notcurses (the plane stays intact)
    # @raise [ClosedError] if the plane is closed
    def initialize(plane, border_mask: 0, border_channels: 0, tablet_mask: 0, tablet_channels: 0,
      focused_channels: 0, infinite_scroll: false, circular: false)
      Guard.run do
        claim_plane!(plane)
        Util.context_of(plane).check_not_in_callback!("Reel.new", WidgetError)
        @border_mask = mask!(border_mask, "border_mask")
        @tablet_mask = mask!(tablet_mask, "tablet_mask")
        @border_channels = Util.channels_value(border_channels, "border_channels")
        @tablet_channels = Util.channels_value(tablet_channels, "tablet_channels")
        @focused_channels = Util.channels_value(focused_channels, "focused_channels")
        @infinite_scroll = Util.bool!(infinite_scroll, "infinite_scroll")
        @circular = Util.bool!(circular, "circular")
        raise ArgumentError, "circular: true richiede infinite_scroll: true" if @circular && !@infinite_scroll

        @tablets = []
        @focused = nil
        @direction = :down
        @drawing = false
        attach!(Util.ptr_of(plane, Plane, "plane"), plane, owns_plane: true)
        layout_redraw
      end
    end

    # Destroys the planes of the tablets and the plane of the reel (the children
    # created by the user move to the parent). Idempotent. From a +trap+
    # handler, what {Widget#close} says applies.
    #
    # @return [nil]
    # @raise [WidgetError] inside the block of a tablet or another callback, or
    #   if a plane of a tablet holds another open widget (close that widget
    #   first)
    def close = super
    alias_method :destroy, :close

    # {#close} run at once (see {Widget#close_now}).
    # @api private
    # @return [nil]
    # @raise [WidgetError] like {#close}
    def close_now
      Guard.run do
        return nil if closed?

        @context.check_not_in_callback!("Notcurses::Reel#close", WidgetError)
        check_hosted_widgets!(@tablets)
        super
        @tablets.each(&:invalidate!)
        @tablets = []
        @focused = nil
        nil
      end
    end

    # Adds a tablet and redraws. The first tablet of an empty reel takes the
    # focus.
    #
    # @param after [Tablet, nil] the new tablet goes right after this one
    # @param before [Tablet, nil] the new tablet goes right before this one;
    #   with both, before must follow after (the last and the first are also
    #   valid, as in the circular list of the C code); with neither, at the end
    # @yieldparam tablet [Tablet] the tablet to draw
    # @yieldparam draw_from_top [Boolean] false for the tablets above the focus
    # @yieldreturn [Integer] rows used
    # @return [Tablet]
    # @raise [ArgumentError] without a block, if after or before is not an open
    #   tablet of this reel or if they are not adjacent
    # @raise [TypeError] if after or before is not a Tablet, or if a block does
    #   not return an Integer
    # @raise [WidgetError] inside the block of a tablet
    # @raise [Exception] the exception of a block during the redraw (the tablet
    #   stays added; no tablet stays drawn)
    # @raise [ClosedError] if the reel is closed
    def add(after: nil, before: nil, &block)
      Guard.run do
        idle!
        raise ArgumentError, "add richiede un blocco che disegna il tablet" unless block

        ai = (NilClass === after) ? nil : index_of(after, "after")
        bi = (NilClass === before) ? nil : index_of(before, "before")
        if ai && bi && bi != (ai + 1) % @tablets.size
          raise ArgumentError, "add: before deve essere il tablet subito dopo after"
        end

        tablet = Tablet.new(self, block)
        @tablets.insert(ai ? ai + 1 : bi || @tablets.size, tablet)
        @focused ||= tablet
        layout_redraw
        tablet
      end
    end

    # Deletes a tablet, with its planes, and redraws. If it had the focus, the
    # focus goes to the next one or, if it was the last, to the previous one.
    #
    # @param tablet [Tablet] open tablet of this reel
    # @return [self]
    # @raise [ArgumentError] if tablet is not an open tablet of this reel
    # @raise [TypeError] if tablet is not a Tablet, or if a block does not
    #   return an Integer
    # @raise [WidgetError] inside the block of a tablet, or if a plane of the
    #   tablet holds another open widget
    # @raise [Exception] the exception of a block during the redraw (the tablet
    #   stays deleted)
    # @raise [ClosedError] if the reel is closed
    def delete(tablet)
      Guard.run do
        idle!
        i = index_of(tablet, "tablet")
        check_hosted_widgets!([tablet])
        wipe(tablet)
        @tablets.delete_at(i)
        tablet.invalidate!
        if @focused.equal?(tablet)
          @focused = @tablets[i] || @tablets[i - 1]
          @direction = :down
        end
        layout_redraw
        self
      end
    end

    # Redraws the reel: the border and the visible tablets, by calling their
    # blocks. The planes of the tablets of the previous redraw are destroyed.
    #
    # @return [self]
    # @raise [WidgetError] inside the block of a tablet, or if a plane of a
    #   tablet holds another open widget
    # @raise [TypeError] if a block does not return an Integer
    # @raise [Exception] the exception of a block (no tablet stays drawn; the
    #   reel stays usable)
    # @raise [ClosedError] if the reel is closed
    def redraw
      Guard.run do
        idle!
        layout_redraw
        self
      end
    end

    # Moves the focus to the next tablet and redraws. At the last tablet the
    # focus stays there, or goes to the first one with infinite_scroll: true.
    #
    # @return [Tablet, nil] the tablet with the focus, nil if the reel is empty
    # @raise [TypeError] if a block does not return an Integer
    # @raise [WidgetError] inside the block of a tablet
    # @raise [Exception] the exception of a block during the redraw
    # @raise [ClosedError] if the reel is closed
    def next
      move_focus(1)
    end

    # Moves the focus to the previous tablet and redraws. At the first tablet
    # the focus stays there, or goes to the last one with infinite_scroll: true.
    #
    # @return [Tablet, nil] the tablet with the focus, nil if the reel is empty
    # @raise [TypeError] if a block does not return an Integer
    # @raise [WidgetError] inside the block of a tablet
    # @raise [Exception] the exception of a block during the redraw
    # @raise [ClosedError] if the reel is closed
    def prev
      move_focus(-1)
    end

    # Passes an event to the reel, like +ncreel_offer_input+: the Up arrow and
    # the wheel up call {#prev}, the Down arrow and the wheel down call {#next}.
    #
    # @param input [Input] event
    # @return [Boolean] true if the event was consumed (also with an empty
    #   reel); false for releases and for the other events
    # @raise [TypeError] if input is not an Input, or if a block does not return
    #   an Integer
    # @raise [WidgetError] inside the block of a tablet
    # @raise [Exception] the exception of a block during the redraw
    # @raise [ClosedError] if the reel is closed
    def offer_input(input)
      raise TypeError, "input deve essere Notcurses::Input, non #{Util.class_name(input)}" unless Input === input

      Guard.run do
        idle! # ClosedError before the errors of the event (ICH-789)
        release = input.release?
        id = input.id
        idle! # read again after the event, which is user code (ICH-789)
        return false if release

        case id
        when Key::UP, Key::SCROLL_UP then prev
        when Key::DOWN, Key::SCROLL_DOWN then self.next
        else return false
        end
        true
      end
    end

    # @return [Tablet, nil] tablet with the focus, nil if the reel is empty
    # @raise [ClosedError] if the reel is closed
    def focused
      Guard.run do
        to_ptr
        @focused
      end
    end

    # @return [Array<Tablet>] tablets in order
    # @raise [ClosedError] if the reel is closed
    def tablets
      Guard.run do
        to_ptr
        @tablets.dup
      end
    end

    # @return [Integer] number of tablets
    # @raise [ClosedError] if the reel is closed
    def tablet_count
      Guard.run do
        to_ptr
        @tablets.size
      end
    end
    alias_method :size, :tablet_count

    # @return [Boolean] true if the reel has no tablets
    # @raise [ClosedError] if the reel is closed
    def empty? = tablet_count.zero?

    private

    def destroy_native
      Guard.run do
        @tablets.each { |tablet| wipe(tablet) }
        FFI.ncplane_destroy(@ptr)
      end
    end

    # Pointer of the plane of the reel, outside the blocks of the tablets.
    def idle!
      Guard.run do
        raise WidgetError, "Notcurses::Reel: metodo non permesso dentro il blocco di un tablet" if @drawing

        to_ptr
      end
    end

    # @return [Integer] mask 0..15
    def mask!(value, name)
      case value
      when Integer then Util.integer!(value, name, 0..0xf)
      when Array
        Util.array!(value, name).reduce(0) do |mask, side|
          unless Symbol === side
            raise ArgumentError, "#{name}: lato #{Util.shown(side)} non valido: usa :top, :right, :bottom o :left"
          end

          mask | SIDES.fetch(side) do
            raise ArgumentError, "#{name}: lato #{Util.shown(side)} non valido: usa :top, :right, :bottom o :left"
          end
        end
      else raise TypeError, "#{name} deve essere Integer o Array di Symbol, non #{Util.class_name(value)}"
      end
    end

    # @return [Integer] index of an open tablet of this reel
    def index_of(tablet, name)
      raise TypeError, "#{name} deve essere Notcurses::Tablet, non #{Util.class_name(tablet)}" unless Tablet === tablet

      # closed? of the Tablet is read with the method of the wrapper: a redefined method is user code (ICH-789)
      i = Tablet.instance_method(:closed?).bind_call(tablet) ? nil : @tablets.index { |t| t.equal?(tablet) }
      raise ArgumentError, "#{name} non è un tablet aperto di questo Reel" unless i

      i
    end

    def move_focus(step)
      Guard.run do
        idle!
        return nil if @tablets.empty?

        i = @tablets.index(@focused) + step
        i = @infinite_scroll ? i % @tablets.size : i.clamp(0, @tablets.size - 1)
        @focused = @tablets[i]
        @direction = step.positive? ? :down : :up
        layout_redraw
        @focused
      end
    end

    def layout_redraw
      @drawing = true
      begin
        layout!
      ensure
        @drawing = false
      end
    end

    def layout!
      check_hosted_widgets!(@tablets)
      @tablets.each { |tablet| wipe(tablet) }
      erase_reel_plane
      draw_border(@plane, @border_mask, @border_channels)
      geo = geometry
      if @focused.nil? || geo.data_rows < 1 || geo.data_cols < 1
        @tablets.each { |tablet| tablet.y = nil }
        return
      end

      @heights = {}
      done = false
      begin
        apply(arrange_all(geo), geo)
        done = true
      ensure
        unless done
          @tablets.each do |tablet|
            wipe(tablet)
            tablet.y = nil
          end
        end
      end
    end

    def geometry
      rows, cols = reel_plane_dims
      top = side?(@border_mask, :top)
      left = side?(@border_mask, :left)
      Geometry.new(top, rows - 1 - side?(@border_mask, :bottom), left, cols - left - side?(@border_mask, :right),
        side?(@tablet_mask, :top), side?(@tablet_mask, :bottom), side?(@tablet_mask, :left),
        side?(@tablet_mask, :right))
    end

    # @return [Integer] 1 if the side is drawn, 0 if it is in the mask
    def side?(mask, side) = (mask & SIDES.fetch(side)).zero? ? 1 : 0

    # Final layout: the focus in its place, then no empty space at the top and,
    # if there is space left at the bottom, the tablets above that did not fit.
    def arrange_all(geo)
      ups, downs = sequences
      focus_rows = rows_of(@focused, true, geo)
      want = @focused.y || ((@direction == :up) ? geo.top : geo.bottom - focus_rows + 1)
      top = want.clamp(geo.top, geo.bottom - focus_rows + 1)
      plan = arrange(top, focus_rows, geo, ups, downs)
      top -= top_gap(plan, geo)
      plan = arrange(top, focus_rows, geo, ups, downs)
      last = plan[:slots].last
      bottom_gap = geo.bottom - (last.y + last.rows - 1)
      if bottom_gap.positive? && plan[:down_done] && !plan[:up_done]
        top += bottom_gap
        plan = arrange(top, focus_rows, geo, ups, downs)
        top -= top_gap(plan, geo)
        plan = arrange(top, focus_rows, geo, ups, downs)
      end
      plan[:slots]
    end

    # Empty rows above the topmost tablet.
    def top_gap(plan, geo) = plan[:slots].first.y - geo.top

    # Tablets above the focus (starting from the nearest) and below it. In the
    # circular drawing each tablet goes on the side that is nearer to the focus
    # in the circular list.
    def sequences
      f = @tablets.index(@focused)
      n = @tablets.size
      return [@tablets[0...f].reverse, @tablets[(f + 1)..]] unless @circular

      above = (n - 1) / 2
      [(1..above).map { |k| @tablets[(f - k) % n] }, (1..(n - 1 - above)).map { |k| @tablets[(f + k) % n] }]
    end

    # Places of the tablets with the focus at row top: upwards, then downwards.
    # @return [Hash] :slots from the top, :up_done/:down_done = side exhausted
    def arrange(top, focus_rows, geo, ups, downs)
      slots = [Slot.new(@focused, top, focus_rows, nil)]
      up_done = true
      frontier = top - 2 # last free row above (one empty row between the tablets)
      ups.each do |tablet|
        space = frontier - geo.top + 1
        up_done = false
        break if space < geo.tb_bottom + 1

        rows = rows_of(tablet, false, geo)
        if rows > space
          slots.unshift(Slot.new(tablet, geo.top, space, :top))
          break
        end
        slots.unshift(Slot.new(tablet, frontier - rows + 1, rows, nil))
        frontier -= rows + 1
        up_done = true
      end
      down_done = true
      frontier = top + focus_rows + 1 # first free row below
      downs.each do |tablet|
        space = geo.bottom - frontier + 1
        down_done = false
        break if space < geo.tb_top + 1

        rows = rows_of(tablet, true, geo)
        if rows > space
          slots.push(Slot.new(tablet, frontier, space, :bottom))
          break
        end
        slots.push(Slot.new(tablet, frontier, rows, nil))
        frontier += rows + 1
        down_done = true
      end
      {slots: slots, up_done: up_done, down_done: down_done}
    end

    # Creates the planes of the tablet as tall as the whole data space and calls
    # the block once per redraw.
    # @return [Integer] data rows used
    def measure(tablet, from_top, geo)
      @heights.fetch(tablet) do
        border = create_child_plane(rows: geo.data_rows + geo.tbv, cols: geo.width, y: geo.top, x: geo.left, name: "tab")
        border.transfer_to(self)
        data = border.create_child(rows: geo.data_rows, cols: geo.data_cols, y: geo.tb_top, x: geo.tb_left, name: "tdat")
        data.transfer_to(self)
        tablet.planes = [border, data]
        rows = @context.callback_scope { tablet.callback.call(tablet, from_top) }
        # Integer === and not is_a?: an object that lies would get as far as clamp (ICH-780)
        raise TypeError, "il blocco del tablet deve restituire le righe usate (Integer), non #{Util.class_name(rows)}" unless Integer === rows

        @heights[tablet] = rows.clamp(0, [geo.data_rows, data.dim_y].min)
      end
    end

    # Rows of the tablet with its borders: at least one, because without
    # horizontal borders a tablet with 0 rows used takes an empty row
    # (Plane#resize rejects 0).
    def rows_of(tablet, from_top, geo) = [measure(tablet, from_top, geo) + geo.tbv, 1].max

    # Moves the planes of the tablets to their place and draws the borders.
    def apply(slots, geo)
      placed = slots.to_h { |slot| [slot.tablet, slot] }
      @tablets.each do |tablet|
        slot = placed[tablet]
        if slot
          place(tablet, slot, geo)
        else
          wipe(tablet)
        end
        tablet.y = slot&.y
      end
    end

    def place(tablet, slot, geo)
      border, data = tablet.planes
      mask = @tablet_mask | (slot.cut ? SIDES.fetch(slot.cut) : 0)
      shown_top = side?(mask, :top)
      visible = slot.rows - shown_top - side?(mask, :bottom)
      used = @heights.fetch(tablet)
      if used.zero? || visible < 1
        destroy_family(data)
        tablet.planes = [border]
      else
        if slot.cut == :top && visible < used
          # cut at the top: the last rows of the content stay
          data.resize_region(rows: visible, cols: geo.data_cols, keep_y: used - visible, keep_rows: visible,
            keep_cols: [data.dim_x, geo.data_cols].min)
        else
          data.resize([visible, used].min, geo.data_cols)
        end
        data.move(shown_top, geo.tb_left)
      end
      border.resize(slot.rows, geo.width) unless border.dim_y == slot.rows
      border.move(slot.y, geo.left)
      draw_border(border, mask, @focused.equal?(tablet) ? @focused_channels : @tablet_channels)
    end

    # Erases the plane of the reel: erase calls to_ptr on the received plane (ICH-789).
    def erase_reel_plane
      Guard.run { FFI.ncplane_erase(Util.ptr_of(@plane, Plane, "plane")) }
    end

    # Rows and columns of the plane of the reel, read directly with the FFI
    # (ICH-789).
    def reel_plane_dims
      Guard.run do
        ptr = Util.ptr_of(@plane, Plane, "plane")
        [FFI.ncplane_dim_y(ptr), FFI.ncplane_dim_x(ptr)]
      end
    end

    # Child of the plane of the reel, like Plane#create_child, on the pointer of
    # Util.ptr_of: create_child calls to_ptr on the received plane (ICH-789).
    def create_child_plane(rows:, cols:, y:, x:, name:)
      Guard.run do
        Util.ptr_of(@plane, Plane, "plane")
        opts, keep = Plane.build_options(context: @context, rows: rows, cols: cols, y: y, x: x, name: name)
        ptr = Util.ptr_of(@plane, Plane, "plane")
        child_ptr = Util.check_ptr!(FFI.ncplane_create(ptr, opts), PlaneError, "ncplane_create")
        child = Plane.new(child_ptr, owned: true, context: @context)
        Plane.instance_method(:adopt_options!).bind_call(child, keep)
        child
      end
    end

    # Rounded border; where a side is missing, the corners become lines.
    def draw_border(plane, mask, channels)
      Guard.run do
        ptr = Util.ptr_of(plane, Plane, "plane")
        rows = FFI.ncplane_dim_y(ptr)
        cols = FFI.ncplane_dim_x(ptr)
        return if mask == 0xf || rows < 2 || cols < 2

        top, right, bottom, left = %i[top right bottom left].map { |side| side?(mask, side) == 1 }
        ul, ur, ll, lr, hl, vl = @context.can_utf8? ? %w[╭ ╮ ╰ ╯ ─ │] : %w[+ + + + - |]
        glyphs = [corner(top, left, ul, hl, vl), corner(top, right, ur, hl, vl), corner(bottom, left, ll, hl, vl),
          corner(bottom, right, lr, hl, vl), hl, vl].join
        hide = SIDES.select { |_side, bit| (mask & bit).nonzero? }.keys
        box_border(plane, ptr, rows, cols, glyphs, channels, hide)
      end
    end

    # Plane#perimeter (box of the whole plane) on the pointer already read:
    # dim_y, dim_x and box of Plane call to_ptr (ICH-789). The pieces come from
    # box_cells and box_ctlword of Plane, which receive the pointer.
    def box_border(plane, ptr, rows, cols, glyphs, channels, hide)
      Plane.instance_method(:clear_cut_glyphs!).bind_call(plane, ptr, size: [rows, cols])
      cells = glyphs.grapheme_clusters.map { |g| Cell.new(egc: g, styles: 0, channels: channels) }
      ctl = Plane.instance_method(:box_ctlword).bind_call(plane, hide, [], 1)
      rc = Plane.instance_method(:box_cells).bind_call(plane, ptr, cells) do |target, ul, ur, ll, lr, hl, vl|
        Util.check!(FFI.ncplane_cursor_move_yx(target, 0, 0), PlaneError, "ncplane_cursor_move_yx(0, 0)")
        FFI.ncplane_box(target, ul, ur, ll, lr, hl, vl, rows - 1, cols - 1, ctl)
      end
      Util.check!(rc, PlaneError, "ncplane_box")
    end

    def corner(horizontal, vertical, glyph, hl, vl)
      return glyph if horizontal && vertical

      horizontal ? hl : vl
    end

    # Destroys the planes of the tablet and marks their wrappers as closed.
    def wipe(tablet)
      return unless tablet.planes

      destroy_family(tablet.planes.first)
      tablet.planes = nil
    end

    def destroy_family(plane)
      victims = descendants(plane)
      FFI.ncplane_family_destroy(plane.address_ptr)
      victims.each(&:invalidate!)
      plane.invalidate!
      @context.planes_destroyed!
    end

    def descendants(plane)
      ptr = plane.address_ptr
      @context.tracked_planes.select do |other|
        !other.equal?(plane) && FFI.ncplane_descendant_p(other.address_ptr, ptr) != 0
      end
    end

    # The planes of the tablets are destroyed with their descendants: a widget
    # open on one of them would be left with a freed plane.
    def check_hosted_widgets!(tablets)
      tablets.each do |tablet|
        own = tablet.planes
        next if own.nil?
        next unless descendants(own.first).any? { |plane| plane.widget_plane? && own.none? { |o| o.equal?(plane) } }

        raise WidgetError, "un piano di un tablet ospita un widget aperto: chiudi prima quel widget"
      end
    end
  end

  # Tablet of a {Reel}: an element of the column, drawn by its block. It is
  # obtained from {Reel#add}; it stays valid until {Reel#delete} or until the
  # reel is closed (then ClosedError).
  class Tablet
    # @return [#call] block that draws the tablet
    # @api private
    attr_reader :callback

    # @return [Array<Plane>, nil] [border, data] or [border]; nil if not drawn
    # @api private
    attr_accessor :planes

    # @return [Integer, nil] row of the border in the last redraw, nil if not visible
    # @api private
    attr_accessor :y

    # @api private
    def initialize(reel, callback)
      @reel = reel
      @callback = callback
      @closed = false
      @planes = nil
      @y = nil
    end

    # Data plane of the tablet: it is valid until the next redraw of the reel
    # (then the wrapper destroys it and creates another one).
    #
    # @return [Plane, nil] nil if the tablet is not visible or its block
    #   returned 0
    # @raise [ClosedError] if the tablet is closed
    def plane
      raise ClosedError, "Notcurses::Tablet: oggetto già chiuso" if closed?

      (@planes && @planes.size == 2) ? @planes.last : nil
    end

    # @return [Boolean] true after {Reel#delete} or after the reel has been
    #   closed
    def closed? = @closed || @reel.closed?

    # @api private
    def invalidate!
      @closed = true
      @planes = nil
      @callback = nil
    end

    # @return [String]
    def inspect = closed? ? "#<Notcurses::Tablet (chiuso)>" : "#<Notcurses::Tablet y=#{@y.inspect}>"
  end
end
