# frozen_string_literal: true

module Notcurses
  # Drawing plane (+struct ncplane*+): a matrix of cells with position, z-order,
  # cursor, styles and colors. The planes form piles; each plane is bound to a
  # parent (the root of a pile is bound to itself).
  #
  # Lifecycle. A plane belongs to its {Context}: it becomes unusable
  # (ClosedError) after {#close}, after the context is closed or after
  # {Context#drop_planes}. Three states:
  # - owned (created with {#create_child}, {#duplicate}, {Context#create_pile},
  #   ...): {#close} destroys it;
  # - known but not owned (the stdplane, the plane of a widget): {#close} does
  #   nothing, the owner destroys it;
  # - borrowed (a plane obtained by navigation, for example with {#above}, that
  #   the wrapper did not create): it stays valid until a plane is destroyed in
  #   the context; after that, get it again.
  #
  # The GC never destroys a plane: the plane lives until you destroy it or until
  # the context is closed, as in C. Two wrappers of the same plane are {#==}; a
  # closed wrapper is equal only to the wrappers created with no destruction of
  # planes between the two creations (C reuses the addresses of the destroyed
  # planes).
  #
  # @example
  #   child = nc.stdplane.create_child(rows: 5, cols: 20, y: 2, x: :center)
  #   child.putstr('hello', y: 0, x: 0)
  #   child.close
  #
  # Callbacks. Inside a callback called by notcurses (resize:, widget) you
  # cannot destroy or reparent planes: the C code is still walking its lists
  # (use-after-free). The wrapper prevents this with an exception. You also
  # cannot resize, or rotate again, the plane that is being rotated (see
  # {#rotate_cw}): the C code would copy past the framebuffer.
  #
  # Rows after a scroll. After the first scroll notcurses 3.0.18 gets the order
  # of the rows wrong when it duplicates, resizes, rotates, merges or fades a
  # plane. The wrapper corrects it in {#duplicate}, {#resize}, {#resize_region},
  # {#resize_maximize}, {#resize_marginalized}, {#autogrow=}, {#rotate_cw},
  # {#rotate_ccw}, {#merge_down} (on the destination plane) and {FadeContext}:
  # the rows stay in the visible order. Before a resize, and when autogrow is
  # turned on, the wrapper straightens the rows with two C resizes, the first
  # one with one extra column: the resize callbacks of the children run two more
  # times and see that width, with the rows already straight. If a callback
  # makes the plane scroll during the second resize, the wrapper repeats the two
  # resizes only once: with a callback that makes the plane scroll at every
  # resize the bug remains. A +trap+ handler that writes on the plane during
  # these steps can write on the wrong row. If the second of the two resizes
  # fails (out of memory), the plane is left with one extra column and the
  # method raises PlaneError.
  #
  # Resize callbacks set with {Notcurses::FFI}. A callback that
  # +ncplane_set_resizecb+ sets directly on a child also sees the rows in the
  # visible order, and can resize the plane or make it scroll. In the two C
  # resizes that straighten the rows, and in those of a {#resize_region} in two
  # steps, the wrapper replaces the callback of the first of these children with
  # a function of its own, which puts the callback back, sets the rows straight
  # and calls the callback. Until then {#resize_callback} of that
  # child returns the function, and a +trap+ handler that changes the children
  # of the plane, or their callbacks, can lose its change or leave the rows out
  # of order. The function counts as a callback: a handler that runs inside it
  # cannot destroy or reparent planes. During a rotation ({#rotate_cw},
  # {#rotate_ccw}) a callback set with {Notcurses::FFI} must not give the plane
  # another size: the check of the wrapper does not stop it, and the C code can
  # write past the framebuffer.
  #
  # Known 3.0.18 bug, not worked around: on a plane that has scrolled, the
  # resizes that the C code does by itself permute or lose rows. They are the
  # resize of the stdplane when the terminal changes size, the resize of a child
  # with resize: :maximize and the resize of a +:pixel+ blit on an existing
  # plane. A plane with a bitmap is not straightened.
  #
  # Known 3.0.18 bug, not worked around: if a plane with a bitmap is moved, even
  # together with its parent, and before the render another operation detaches
  # or replaces the bitmap (for example {#resize}, {#erase}, the destruction of
  # the plane or another +:pixel+ blit), the render does not redraw the cells
  # that the bitmap covered. With sixel the old image can stay on the screen.
  # {Context#refresh} followed by {Context#render} removes it: the refresh
  # clears the screen and rewrites every cell, but it also deletes the other
  # bitmaps, which the next render redraws. If the move comes last, the render
  # redraws the right cells.
  #
  # Private fields. Some workarounds ({#duplicate}, {#merge_down}, {#at},
  # {#contents}, {#resize}, {#resize_region}, {#resize_maximize}, the check for
  # cut wide glyphs, the order of the rows after a scroll) read or write private
  # fields of the C plane: they do it only with library version 3.0.18, and only
  # if those fields match the values of the public API; otherwise they do
  # nothing and the bug remains. {#resize_marginalized} of a root reads a
  # private field of the C context, with the same library. The scroll of the
  # stdplane writes a private field of its pile ({#scrolling=}).
  class Plane
    include Resource

    # Symbols accepted by resize: and by {#set_resize_callback}. :realign uses
    # the C function; :maximize goes through the Ruby trampoline of
    # {#maximize_callback}, so the rotation guard also applies inside the
    # callback; :marginalized and :placewithin use {#resize_marginalized} and
    # {#resize_placewithin}, written in Ruby: +ncplane_resize_marginalized+ of
    # 3.0.18 uses the current position as the top and left margins, so it does
    # not bring the plane back to the margins given at creation, and
    # +ncplane_resize_placewithin+ of 3.0.18 compares absolute coordinates with
    # the size of the parent.
    RESIZE_CALLBACKS = %i[maximize realign marginalized placewithin].freeze

    # C functions of the native callbacks.
    NATIVE_RESIZE_CALLBACKS = {maximize: "ncplane_resize_maximize", realign: "ncplane_resize_realign"}.freeze
    private_constant :NATIVE_RESIZE_CALLBACKS

    # Text alignments in {#putstr} and {#puttext}.
    TEXT_ALIGNS = %i[left center right].freeze

    # Named glyph sets for {#box} and {#perimeter}.
    BOX_SETS = %i[light heavy rounded double ascii].freeze

    # Sides of a box: [NCBOXMASK_* bit for hide:, NCBOXGRAD_* bit for
    # gradient:].
    BOX_SIDES = {
      top: [FFI::NCBOXMASK_TOP, FFI::NCBOXGRAD_TOP],
      right: [FFI::NCBOXMASK_RIGHT, FFI::NCBOXGRAD_RIGHT],
      bottom: [FFI::NCBOXMASK_BOTTOM, FFI::NCBOXGRAD_BOTTOM],
      left: [FFI::NCBOXMASK_LEFT, FFI::NCBOXGRAD_LEFT]
    }.freeze
    private_constant :BOX_SIDES

    # Characters that join the adjacent character in the same grapheme cluster
    # (UAX #29). An EGC of more than 4 bytes, which notcurses copies into the
    # egcpool, has more than one codepoint and so contains at least one of them:
    # a text without these characters has no EGC to write separately (see
    # {#with_glyph_kept}). {Util::JOINS_REST} has the classes ZWJ, Prepend and
    # L, also with the characters that the Unicode version of Ruby does not know
    # (ICH-795).
    GRAPHEME_JOINERS = /#{Util::JOINS_REST} | \p{Grapheme_Cluster_Break=Extend}
                       | \p{Grapheme_Cluster_Break=SpacingMark} | \p{Grapheme_Cluster_Break=Regional_Indicator}
                       | \p{Grapheme_Cluster_Break=V} | \p{Grapheme_Cluster_Break=T}
                       | \p{Grapheme_Cluster_Break=LV} | \p{Grapheme_Cluster_Break=LVT}/x
    private_constant :GRAPHEME_JOINERS

    # Spaces between words for {#puttext} (without the non-breaking spaces).
    WORD_SPACES = /[\p{Zs}&&[^   ]]+/
    private_constant :WORD_SPACES

    # First block that egcpool_grow allocates (POOL_MINIMUM_ALLOC, that is, the
    # BUFSIZ of glibc, egcpool.h:35 and 54-56): see {#nc_pieces}.
    SPARE_BYTES = 8192
    private_constant :SPARE_BYTES

    # Characters that output_text! checks one by one: control characters (except
    # "\n"), U+2028, U+2029 and regional indicators. A single scan of the text
    # tells whether a closer check is needed. It searches for the UTF-8 bytes of
    # those characters (C2 80..9F, E2 80 A8..A9, F0 9F 87 A6..BF) in valid UTF-8
    # text, where they cannot appear in the middle of another character: on a 6
    # MB EGC it costs 5 ms, against 210 ms for the same search with the Unicode
    # properties.
    TEXT_SUSPECTS = /\xC2[\x80-\x9F]|[\x00-\x09\x0B-\x1F\x7F]|\xE2\x80[\xA8\xA9]|\xF0\x9F\x87[\xA6-\xBF]/n
    private_constant :TEXT_SUSPECTS

    # A single printable ASCII character: width 1, a single EGC and nothing to
    # check (putegc skips nccell_load and ncstrwidth).
    PRINTABLE_ASCII_CHAR = /\A[ -~]\z/
    private_constant :PRINTABLE_ASCII_CHAR

    # State of a plane read for a write (ICH-594). Each read is an FFI call with
    # two MemoryPointer objects: the size, the cursor, scrolling and autogrow
    # are read the first time they are needed, and then remembered until the C
    # code may have changed them. A C write moves the cursor by a known width;
    # on a plane that scrolls or grows it also changes the size and the cursor
    # in a way that is not known (notcurses.c:1876-1907: scroll_down or
    # ncplane_resize_simple at the end of the row; 1981-1984: render of the
    # scrolling stdplane). {#advance!} computes the cursor in the first case and
    # forgets the state in the second: the next read reads it again. A method of
    # the plane creates it inside Guard.run, with the pointer already checked.
    class WriteState
      # @return [::FFI::Pointer] ncplane* of the plane
      attr_reader :ptr

      # @param ptr [::FFI::Pointer] ncplane* of the plane
      def initialize(ptr)
        @ptr = ptr
      end

      # @return [Array(Integer, Integer)] rows and columns (+ncplane_dim_yx+)
      def dims
        @dims ||= begin
          rows = ::FFI::MemoryPointer.new(:uint)
          cols = ::FFI::MemoryPointer.new(:uint)
          FFI.ncplane_dim_yx(ptr, rows, cols)
          [rows.read_uint, cols.read_uint]
        end
      end

      # @return [Integer] rows
      def rows = dims[0]

      # @return [Integer] columns
      def cols = dims[1]

      # @return [Array(Integer, Integer)] row and column of the cursor (+ncplane_cursor_yx+)
      def cursor
        @cursor ||= begin
          y = ::FFI::MemoryPointer.new(:uint)
          x = ::FFI::MemoryPointer.new(:uint)
          FFI.ncplane_cursor_yx(ptr, y, x)
          [y.read_uint, x.read_uint]
        end
      end

      # @return [Boolean] the scrolling flag of the plane
      #   (+ncplane_scrolling_p+)
      def scrolling?
        @scrolling = FFI.ncplane_scrolling_p(ptr) if @scrolling.nil?
        @scrolling
      end

      # @return [Boolean] the autogrow flag of the plane (+ncplane_autogrow_p+)
      def autogrow?
        @autogrow = FFI.ncplane_autogrow_p(ptr) if @autogrow.nil?
        @autogrow
      end

      # @return [Boolean] true if a C write neither scrolls nor grows the plane
      def fixed? = !(scrolling? || autogrow?)

      # The cursor is at (y, x): the caller has just moved it with a C call.
      def move_to(y, x)
        @cursor = [y, x]
      end

      # After a successful C write of width columns at (y, x), with -1 for
      # "from the cursor". If the cursor is not known, it remains to be read: a
      # read after a write gives the right position.
      def advance!(y, x, width)
        at = @cursor
        if fixed? && (at || (y >= 0 && x >= 0))
          @cursor = [y.negative? ? at[0] : y, (x.negative? ? at[1] : x) + width]
        else
          forget!
        end
      end

      # The next read of the cursor reads it from C again.
      def forget_cursor!
        @cursor = nil
      end

      # The next read of the size and of the cursor reads them from C again.
      def forget!
        @dims = @cursor = nil
      end
    end
    private_constant :WriteState

    CORNERS = %w[ul ur ll lr].freeze
    private_constant :CORNERS

    # Private fields of +struct ncplane+ up to autogrow (notcurses 3.0.18,
    # src/lib/internal.h:76-125): the public API gives no way to read or write
    # fb, egcpool, the base cell, sprite, valign and fixedbound. The workarounds
    # use them only through internals, which checks the version of the library
    # and the fields.
    #
    # @api private
    class Internals < ::FFI::Struct
      layout :fb, :pointer, :logrow, :int, :x, :uint, :y, :uint, :absx, :int, :absy, :int,
        :lenx, :uint, :leny, :uint,
        :pool, :pointer, :poolsize, :int, :poolused, :int, :poolwrite, :int, # egcpool
        :channels, :uint64, :pile, :pointer, :above, :pointer, :below, :pointer,
        :bnext, :pointer, :bprev, :pointer, :blist, :pointer, :boundto, :pointer,
        :sprite, :pointer, :tam, :pointer, :userptr, :pointer, :resizecb, :pointer,
        :basecell, FFI::NcCell, :name, :pointer, :halign, :int, :valign, :int,
        :stylemask, :uint16, :margin_b, :int, :margin_r, :int,
        :scrolling, :bool, :fixedbound, :bool, :autogrow, :bool
    end
    private_constant :Internals

    # Private fields of +struct ncpile+ up to scrolls (notcurses 3.0.18,
    # src/lib/internal.h:317-329): scrolls is the number of rows by which the
    # next render and rasterize of the pile scroll the terminal, and the public
    # API gives no way to write it. {#scroll_in_step!} uses it through
    # pile_internals.
    #
    # @api private
    class PileInternals < ::FFI::Struct
      layout :top, :pointer, :bottom, :pointer, :roots, :pointer, :crender, :pointer, :nc, :pointer,
        :prev, :pointer, :next, :pointer, :crenderlen, :size_t, :dimy, :uint, :dimx, :uint,
        :cellpxx, :uint, :cellpxy, :uint, :scrolls, :int
    end
    private_constant :PileInternals

    # Bytes of a cell (sizeof(nccell)).
    CELL_BYTES = FFI::NcCell.size
    # unpack format of the width byte of each cell of a copy of the framebuffer.
    CELL_WIDTH = "x#{FFI::NcCell.offset_of(:width)}Cx#{CELL_BYTES - FFI::NcCell.offset_of(:width) - 1}".freeze
    # unpack format of gcluster and width of a cell (fb_half).
    CELL_HALF = "Lx#{FFI::NcCell.offset_of(:width) - FFI::NcCell.offset_of(:gcluster) - 4}C".freeze
    private_constant :CELL_BYTES, :CELL_WIDTH, :CELL_HALF

    # @return [Context] context that the plane belongs to
    attr_reader :context

    # Wraps an existing ncplane* pointer. Usually there is no need to call it:
    # planes come from {Context#stdplane}, {#create_child} and the other methods
    # that return planes.
    #
    # @param ptr [::FFI::Pointer] non-NULL ncplane*
    # @param owned [Boolean] true if {#close} must destroy the plane
    # @param context [Context, nil] context of the plane; nil = the active
    #   context
    # @param owner [Resource, nil] owner whose closing invalidates the plane
    #   (default: the context)
    # @param tracked [Boolean] false = borrowed plane (see the class)
    # @raise [PlaneError] if ptr is NULL
    # @raise [ArgumentError] if the plane already has an open wrapper and the
    #   new one is tracked or owned (a second wrapper is created with owned:
    #   false, tracked: false)
    # @raise [ClosedError] if there is no active Context
    def initialize(ptr, owned: true, context: nil, owner: nil, tracked: true)
      Util.check_ptr!(ptr, PlaneError, "ncplane*")
      ctx = context || Notcurses.active_context
      raise ClosedError, "no active Notcurses::Context for the plane" unless Context === ctx
      # a tracked one would evict the existing wrapper and its callbacks (the C code would call a trampoline collected
      # by the GC); an owned one would destroy the plane under the existing wrapper
      if (tracked || owned) && ctx.tracked_plane(ptr.address)
        raise ArgumentError, "the plane already has an open Plane: use that one (or owned: false, tracked: false)"
      end

      @ptr = ptr
      @context = ctx
      @owner = owner || ctx
      @owned = owned
      @closed = false
      @callbacks = []
      @margins = nil
      @born = ctx.generation
      if tracked
        @generation = nil
        ctx.track_plane(self)
      else
        @generation = ctx.generation
      end
    end

    # @return [Boolean] true if the plane is closed, if its owner is closed, or if it is borrowed and a plane has been
    #   destroyed in the meantime
    def closed?
      return true if super
      return false if @generation.nil?

      @generation != @context.generation
    end

    # @return [Boolean] true if {#close} destroys the plane
    def owned? = @owned && !closed?

    # @return [Boolean] true for the stdplane of the context
    def stdplane? = !closed? && @context.stdplane.equal?(self)

    # Destroys the plane (+ncplane_destroy+). The children bound to the plane
    # move to its parent (or become roots of new piles, if the plane was a
    # root). No-op if the plane is already closed or is not owned.
    #
    # From a +trap+ handler that has interrupted a wrapper operation (for
    # example a {#putstr} on the same plane), the destruction happens at the end
    # of the interrupted operation: until then the plane stays open, and a
    # render in the handler still draws it. An error of the destruction is
    # raised by the interrupted operation (ICH-540).
    #
    # With a wrapper operation in progress that does not belong to the caller,
    # the destruction waits until no operation is in progress in the process,
    # and until then the plane stays open ({#closed?} is false on return).
    # Inside a +trap+ handler this applies to a Fiber or a thread created by the
    # handler (<tt>Thread.new { plane.close }.join</tt>) and to an idle handler
    # while another thread is in an operation; outside the handlers it applies
    # to a thread that is not the main one. A long operation of another thread
    # (for example {Visual#stream}) therefore keeps the plane open until its
    # exit. The destruction runs in the thread that is the last to exit the
    # operations: an error of the destruction becomes a warning on stderr
    # (ICH-725).
    #
    # Limits: the main thread outside the handlers destroys at once, even if
    # another thread is using the plane (a context is used by one thread at a
    # time); the same applies to a Fiber or an Enumerator created outside the
    # handler and resumed inside the handler, and to a handler that closes, from
    # the operation that it has interrupted in the main thread, a plane in use
    # in another thread. The deferral does not reserve the plane: a thread that
    # enters an operation between the check "no operation in progress" and the
    # destruction uses a plane that is about to be destroyed.
    #
    # @return [nil]
    # @raise [PlaneError] inside a callback called by notcurses, or if notcurses
    #   reports an error while it rebinds the children (in this case the plane
    #   is destroyed anyway)
    def close
      mode = Guard.deferral
      return close_now unless mode
      return nil if closed? || !@owned

      @context.check_not_in_callback!("Plane#close", PlaneError)
      return Guard.later { close_now } if mode == :fiber

      Guard.defer_idle(@idle_close ||= Guard::IdleJob.new { close_now })
    end
    alias_method :destroy, :close

    # Destroys the plane and all its descendants (+ncplane_family_destroy+). The
    # wrappers of the descendants become closed.
    #
    # From a +trap+ handler that has interrupted a wrapper operation, the checks
    # happen at once, except the check for open widgets, and the destruction
    # happens at the end of the interrupted operation, as in {#close}: the check
    # for widgets happens together with the destruction, so a {Widget#close}
    # called earlier in the same handler, which is deferred too, counts
    # (ICH-540). One limit: if the handler calls that {Widget#close} from a new
    # Fiber or a new thread while another thread is inside a wrapper operation,
    # the close of the widget waits for that thread and the destruction does
    # not. The destruction then raises PlaneError (open widget) and the family
    # stays open: call family_destroy again when the widget is closed.
    #
    # With a wrapper operation in progress that does not belong to the caller (a
    # Fiber or a thread created by a +trap+ handler, a thread that is not the
    # main one: the cases and the limits of {#close}), the destruction waits
    # until no operation is in progress in the process. Only the checks for a
    # closed plane, for a plane that is not owned and for a call inside a
    # callback happen at once; an error of the other checks or of the
    # destruction becomes a warning on stderr, and the family stays open
    # (ICH-725).
    #
    # @return [nil]
    # @raise [PlaneError] if a descendant is the plane of an open widget (close
    #   the widget first), if the plane is not owned, inside a callback called
    #   by notcurses, or if notcurses reports an error
    # @raise [ClosedError] if the plane is closed
    def family_destroy
      mode = Guard.deferral
      return family_destroy_now unless mode

      if mode == :fiber
        family_victims(widgets: false)
        return Guard.later { family_destroy_now }
      end
      # idle: only the checks that do not enter Guard.run (see Guard.defer_idle)
      raise ClosedError, "#{self.class.name}: object already closed" if closed?
      raise PlaneError, "family_destroy: the wrapper does not own the plane" unless @owned

      @context.check_not_in_callback!("Plane#family_destroy", PlaneError)
      Guard.defer_idle(@idle_family ||= Guard::IdleJob.new { family_destroy_now })
    end

    # --- creation ---

    # Creates a child plane bound to this one (+ncplane_create+). The child
    # belongs to the caller: close it with {#close} (or use the block).
    #
    # @param rows [Integer, nil] rows, >= 1 (omitted if margins: is given)
    # @param cols [Integer, nil] columns, >= 1 (omitted if margins: is given)
    # @param y [Integer, Symbol] row relative to the parent, or :top, :center,
    #   :bottom (vertical alignment, NCPLANE_OPTION_VERALIGNED)
    # @param x [Integer, Symbol] column relative to the parent, or :left,
    #   :center, :right (horizontal alignment, NCPLANE_OPTION_HORALIGNED)
    # @param margins [Array(Integer, Integer, Integer, Integer), nil] margins
    #   [top, right, bottom, left] relative to the parent: the plane takes the
    #   remaining space (at least 1x1); excludes rows, cols, y and x. The
    #   wrapper passes the margins with NCPLANE_OPTION_MARGINALIZED: the C code
    #   computes the position and the size from the size of the parent at
    #   creation time, and the C plane remembers the bottom and right margins
    # @param name [String, nil] name (for debugging)
    # @param fixed [Boolean] NCPLANE_OPTION_FIXED: does not scroll with a parent
    #   that scrolls
    # @param autogrow [Boolean] NCPLANE_OPTION_AUTOGROW: grows to contain the
    #   output
    # @param vscroll [Boolean] NCPLANE_OPTION_VSCROLL: scrolls vertically
    # @param resize [Symbol, #call, nil] callback for when the parent changes
    #   size: :maximize, :realign, :marginalized (only with margins:),
    #   :placewithin (see {RESIZE_CALLBACKS}) or an object that responds to
    #   +call(plane)+. A callback that resizes the plane during a rotation of
    #   that plane gets PlaneError (see {Plane#rotate_cw})
    # @return [Plane] the child; with a block, the value of the block (the child
    #   is destroyed at the end)
    # @raise [PlaneError] if +ncplane_create+ fails
    # @raise [TypeError, ArgumentError] if an option is not valid, or if the
    #   plane would have more than 2^31 - 1 cells (rows * cols)
    # @raise [ClosedError] if the plane is closed
    def create_child(rows: nil, cols: nil, y: 0, x: 0, margins: nil, name: nil, fixed: false,
      autogrow: false, vscroll: false, resize: nil, &block)
      created = Guard.run do
        to_ptr # a closed plane raises ClosedError before the errors about the options
        opts, keep = Plane.build_options(context: @context, rows: rows, cols: cols, y: y, x: x,
          margins: margins, name: name, fixed: fixed, autogrow: autogrow,
          vscroll: vscroll, resize: resize)
        # read again: during build_options a trap or user code (resize.respond_to?) can close the plane
        ptr = FFI.ncplane_create(to_ptr, opts)
        Util.check_ptr!(ptr, PlaneError, "ncplane_create")
        child = Plane.new(ptr, owned: true, context: @context)
        child.adopt_options!(keep)
        child
      end
      Util.with_resource(created, &block)
    end

    # C options of a new plane (+ncplane_options+).
    #
    # @api private
    # @return [Array(FFI::NcPlaneOptions, Hash)] the struct and the objects to
    #   keep alive
    def self.build_options(context:, rows:, cols:, y:, x:, margins: nil, name: nil, fixed: false,
      autogrow: false, vscroll: false, resize: nil)
      opts = FFI::NcPlaneOptions.new
      opts[:flags] = Util.flag(fixed, FFI::NCPLANE_OPTION_FIXED, "fixed") |
        Util.flag(autogrow, FFI::NCPLANE_OPTION_AUTOGROW, "autogrow") |
        Util.flag(vscroll, FFI::NCPLANE_OPTION_VSCROLL, "vscroll")
      if NilClass === margins
        raise ArgumentError, "resize: :marginalized requires margins:" if Symbol === resize && resize == :marginalized

        opts[:rows] = Util.integer!(rows, "rows", 1..Util::UINT32.max)
        opts[:cols] = Util.integer!(cols, "cols", 1..Util::UINT32.max)
        area!(rows, cols)
        opts[:y], vflag = position(y, "y", %i[top center bottom], FFI::NCPLANE_OPTION_VERALIGNED)
        opts[:x], hflag = position(x, "x", %i[left center right], FFI::NCPLANE_OPTION_HORALIGNED)
        opts[:flags] |= vflag | hflag
      else
        unless NilClass === rows && NilClass === cols && Integer === y && y == 0 && Integer === x && x == 0
          raise ArgumentError, "margins: excludes rows:, cols:, y: and x: (the plane takes the space of the parent)"
        end

        margins = margins!(margins)
        # the C code computes the size from the parent (or from the pile) and rejects rows and cols other than 0
        # (notcurses.c:579-585, 595-605)
        opts[:flags] |= FFI::NCPLANE_OPTION_MARGINALIZED
        opts[:y] = margins[0]
        opts[:x] = margins[3]
        opts[:rows] = 0
        opts[:cols] = 0
        opts[:margin_b] = margins[2]
        opts[:margin_r] = margins[1]
      end
      keep = {margins: margins}
      keep[:name] = Util.c_string(name, "name")
      opts[:name] = keep[:name] || ::FFI::Pointer::NULL
      fn, callable = resize_function(context, resize)
      opts[:resizecb] = fn || ::FFI::Pointer::NULL
      keep[:resizecb] = fn
      keep[:resize] = callable
      [opts, keep]
    end

    # Rejects a plane with more than 2^31 - 1 cells (ICH-792). ncplane_resize_internal computes the area in an int
    # (notcurses.c:881-884): up to 2^32 - 1 cells the malloc fails, from 2^32 the area wraps around and the C code
    # writes past the buffer. ncplane_new_internal computes it in a size_t (notcurses.c:539-546, 611), but the index of
    # a cell is an int (nfbcellidx, internal.h:479-495): with enough memory the plane is created, and a write at the
    # bottom causes a SIGSEGV.
    # @api private
    # @param rows [Integer] rows, already checked
    # @param cols [Integer] columns, already checked
    # @param target [String] what has that size, for the message
    # @return [void]
    # @raise [ArgumentError] if rows * cols exceeds 2^31 - 1
    def self.area!(rows, cols, target: "a notcurses plane")
      return if rows * cols <= Util::INT32.max

      raise ArgumentError, "#{rows}x#{cols} cells: too many for #{target} (at most #{Util::INT32.max})"
    end

    # Address where a plane with that egcpool would start: nccell_load and
    # nccell_release use only the field pool of the plane they receive
    # (notcurses.c:1839-1843, render.c:128-130).
    # @api private
    # @param pool [::FFI::Struct] egcpool of the last frame (Context#frame_pool)
    # @return [::FFI::Pointer]
    def self.pointer_for_pool(pool) = ::FFI::Pointer.new(pool.pointer.address - Internals.offset_of(:pool))

    # Validated margins, frozen.
    # @api private
    # @return [Array(Integer, Integer, Integer, Integer)]
    def self.margins!(margins)
      raise TypeError, "margins must be [top, right, bottom, left]" unless Array === margins

      list = Array.new(margins) # core copy: size and each_with_index are not methods of the argument (ICH-789)
      raise TypeError, "margins must be [top, right, bottom, left]" unless list.size == 4

      list.each_with_index.map { |v, i| Util.integer!(v, "margins[#{i}]", Util::NONNEG_INT) }.freeze
    end

    # Size of a plane with margins inside an area: at least 1x1.
    # @api private
    # @return [Array(Integer, Integer)] [rows, columns]
    def self.marginalized_dims(area_dims, margins)
      top, right, bottom, left = margins
      [[area_dims[0] - top - bottom, 1].max, [area_dims[1] - left - right, 1].max]
    end

    # Brings a root just created with margins: to the size of
    # {Context#area_dims}. The C code computes the size from the stdplane
    # (notcurses.c:595-605), which is out of date after a resize of the terminal
    # and the render of another pile; the new pile instead starts with the new
    # size of the terminal (notcurses.c:525-526), and the resize callback may no
    # longer run (ICH-759). When the area is equal to {Context#dims}, which is
    # always the case with a library other than 3.0.18, the size computed by the
    # C code stays. A new root has no children: the resize does not call any
    # callback.
    # @api private
    # @param context [Context]
    # @param ptr [::FFI::Pointer] ncplane* of the root
    # @param margins [Array(Integer, Integer, Integer, Integer), nil] nil = root
    #   without margins:, it stays as it is
    # @return [Boolean] false if the resize fails: the caller destroys the plane
    def self.fit_new_root(context, ptr, margins)
      return true if margins.nil?

      area = context.area_dims
      area == context.dims || FFI.ncplane_resize_simple(ptr, *marginalized_dims(area, margins)).zero?
    end

    # Integer coordinate or alignment symbol.
    # @api private
    def self.position(value, name, aligns, flag)
      if Symbol === value
        raise ArgumentError, "#{name} = #{Util.shown(value)} is not valid: use an Integer or #{aligns.map(&:inspect).join(", ")}" unless aligns.include?(value)

        [Util.align_value(value), flag]
      else
        [Util.int!(value, name), 0]
      end
    end

    # Category of a resize: argument, without side effects: nil, one of the symbols or :callable. respond_to?(:call) is
    # the user code that the contract allows; the state checks of the caller come afterwards (ICH-789).
    # @api private
    # @param resize [Symbol, #call, nil] value of resize:
    # @return [Symbol, nil] nil, one of the {RESIZE_CALLBACKS} or :callable
    # @raise [TypeError, ArgumentError] if resize is not valid
    def self.resize_kind(resize)
      case resize
      when nil then nil
      when *RESIZE_CALLBACKS then resize
      when Symbol
        raise ArgumentError,
          "resize = #{Util.shown(resize)} is not valid: use #{RESIZE_CALLBACKS.map(&:inspect).join(", ")} or an object that responds to call"
      else
        raise TypeError, "resize must be a Symbol or an object that responds to call, not #{Util.class_name(resize)}" unless resize.respond_to?(:call)

        :callable
      end
    end

    # C function pointer for resize: (native symbol or Ruby callable).
    # @api private
    # @param resize [Symbol, #call, nil] value of resize:
    # @param kind [Symbol, nil] category of resize, already computed by {resize_kind}
    # @return [Array(::FFI::Pointer, Object)] [pointer or nil, Ruby value to return from {#resize_callback}]
    def self.resize_function(context, resize, kind: resize_kind(resize))
      case kind
      when nil then [nil, nil]
      when :maximize then [ruby_resize_function(context, ->(plane) { plane.maximize_callback }), resize]
      when :realign then [native_function(NATIVE_RESIZE_CALLBACKS.fetch(:realign)), resize]
      when :marginalized then [ruby_resize_function(context, ->(plane) { plane.resize_marginalized }), resize]
      when :placewithin then [ruby_resize_function(context, ->(plane) { plane.resize_placewithin }), resize]
      else # :callable
        # before the C code installs it, inside the Guard.run of the caller: the veto of Guard.exclusive sees it
        # (ICH-609)
        context.user_resize!
        [ruby_resize_function(context, resize), resize]
      end
    end

    # C → Ruby trampoline for a resize callback: the exceptions stay in the
    # context and the C code gets -1. Before the callback it puts back the base
    # cell of the planes that the C code has just resized without keeping
    # anything (keeping_base_cell): the callback can fill the egcpool (ICH-531).
    # The same list also holds the reset to zero of logrow for the planes that
    # the C code has just rewritten after a scroll (rewriting_rows, ICH-214)
    # and the cursor of the stdplane past the end of its row (keeping_row_end,
    # ICH-875).
    # Each entry receives the address of the plane that the C code has resized:
    # the parent, because it calls the callbacks of the children of that plane
    # (notcurses.c:807-815). It receives nil for a root plane, which is its own
    # parent: the C code calls its callback when the size of the pile changes,
    # without a resize of the plane (render.c:110-114).
    # @api private
    # @return [::FFI::Function]
    def self.ruby_resize_function(context, callable)
      box = context.callback_errors
      ::FFI::Function.new(:int, [:pointer]) do |plane_ptr|
        Util.guard(box, -1) do
          context.callback_scope do
            run_base_restores(context, plane_ptr)
            callable.call(context.plane_for(plane_ptr))
          end
          0
        end
      end
    end

    # Runs Context#base_restores in the resize callback of plane_ptr.
    # @api private
    def self.run_base_restores(context, plane_ptr)
      parent = FFI.ncplane_parent(plane_ptr)
      resized = parent.address unless parent == plane_ptr
      context.base_restores.each { |restore| restore.call(resized) }
    end

    # C → Ruby function that takes the place of a resize callback that the
    # wrapper has not set, for a single call (before_foreign_callback, ICH-841):
    # it puts that callback back, runs Context#base_restores as
    # {ruby_resize_function} does, and then calls the callback that the plane
    # has at that point, as the C code does: a trap handler can have changed or
    # removed it. The call is outside Util.guard and callback_scope: an exception
    # of the callback goes through the C function as without the wrapper. An exception that
    # arrives earlier, from a trap handler, stays in the context and the C code
    # gets -1.
    # @api private
    # @return [::FFI::Function]
    def self.foreign_resize_function(context)
      ::FFI::Function.new(:int, [:pointer]) do |plane_ptr|
        callback = nil
        rc = Util.guard(context.callback_errors, -1) do
          context.callback_scope do
            put_back_callback(context, plane_ptr)
            run_base_restores(context, plane_ptr)
            callback = FFI.ncplane_resizecb(plane_ptr)
          end
          0
        end
        (rc.zero? && !callback.null?) ? ::FFI::Function.new(:int, [:pointer], callback).call(plane_ptr) : rc
      end
    end

    # Puts the callback of plane_ptr back in the place of
    # {Context#foreign_resize_function}, unless a trap handler has set another
    # one in the meantime. The entry goes away last: if an exception stops this
    # method halfway, the function still finds the callback.
    # @api private
    def self.put_back_callback(context, plane_ptr)
      callback = context.replaced_callbacks[plane_ptr.address]
      FFI.ncplane_set_resizecb(plane_ptr, callback) if FFI.ncplane_resizecb(plane_ptr) == context.foreign_resize_function
      context.replaced_callbacks.delete(plane_ptr.address)
    end

    # Address of a function exported by libnotcurses-core.
    # @api private
    def self.native_function(name)
      FFI.ffi_libraries.each do |lib|
        sym = lib.find_function(name)
        return sym if sym
      end
      raise PlaneError, "native function #{name} not found"
    end

    # true if another Ruby thread is computing, that is, it is in the "run"
    # state. A thread that sleeps, waits for an IO or a Mutex, or is inside a C
    # call without the GVL is in the "sleep" state; a thread just created, or
    # just woken up by Queue#push, ConditionVariable#signal or Thread#wakeup,
    # stays in "run" until it takes the GVL, even if it is not computing. The
    # newline of the writes on the scrolling stdplane uses it (ICH-611): with a
    # thread that computes, a call without the GVL resumes only at its turn of
    # the GVL (100 ms per thread), once per row, and 50 rows would go from 15 ms
    # to 5 s (benchmark/gvl/scroll.rb). Thread.list does not see the threads of
    # the other Ractors, which have a GVL of their own.
    # @api private
    # @return [Boolean]
    def self.computing_elsewhere? = Thread.list.any? { |t| !t.equal?(Thread.current) && t.status == "run" }

    # Duplicates the plane: same geometry, content, cursor, style, channels,
    # base cell, name and resize callback; no children (+ncplane_dup+). The
    # duplicate belongs to the caller and is right above the original in the
    # z-order, at the same position on the screen, bound to the same parent (or
    # to the original, if the original is a root). It is not called +dup+, in
    # order not to redefine Object#dup.
    #
    # 3.0.18 bugs, worked around: the C function positions the copy by using the
    # absolute coordinates as relative ones, puts it at the top of the pile and
    # resets scrolling and autogrow; the wrapper moves the copy and restores the
    # two flags. The C function does not copy the fixed flag and the vertical
    # alignment (for {#resize_realign}) either: the wrapper writes them in the
    # private fields of the copy (see "Private fields" in the class). An
    # internal resize callback of a widget is not copied (with the C function
    # alone the copy would crash at the first resize). For a plane that has
    # scrolled, the C function copies the rows in memory order: the wrapper
    # gives the copy the same top row, and the copy shows the rows in the order
    # of the original.
    #
    # @return [Plane] the duplicate; with a block, the value of the block (the
    #   duplicate is destroyed at the end)
    # @raise [PlaneError] if +ncplane_dup+ fails
    # @raise [ClosedError] if the plane is closed
    def duplicate(&block)
      created = Guard.run do
        src = to_ptr
        top = (from = internals(src)) && from[:logrow]
        ptr = FFI.ncplane_dup(src, ::FFI::Pointer::NULL)
        Util.check_ptr!(ptr, PlaneError, "ncplane_dup")
        # ncplane_dup copies the framebuffer in physical order and leaves logrow at 0 (notcurses.c:786-791) (ICH-214):
        # before any other call on the copy, which would read it with the rows rotated
        if top && (to = internals(ptr))
          to[:logrow] = top % to[:leny]
        end
        copy = Plane.new(ptr, owned: true, context: @context)
        # the resizecb copied by the C function: a Ruby trampoline must stay alive for the copy too
        copy.adopt_options!(margins: @margins, resizecb: @resize_fn, resize: @resize)
        fn = FFI.ncplane_resizecb(src)
        FFI.ncplane_set_resizecb(ptr, ::FFI::Pointer::NULL) unless fn.null? || own_resize_function?(fn) || native_resize_symbol(fn)
        root? ? copy.move(0, 0) : copy.move(*yx)
        copy.move_above(self)
        copy.scrolling = true if scrolling?
        copy.autogrow = true if autogrow?
        # ncplane_dup creates the copy with flags = 0 and copies only halign (notcurses.c:779, 796) (ICH-216)
        if (from = internals(src)) && (to = internals(ptr))
          to[:fixedbound] = from[:fixedbound]
          to[:valign] = from[:valign]
        end
        copy
      end
      Util.with_resource(created, &block)
    end

    # --- resize ---

    # Resizes the plane, keeping its origin and the content that fits
    # (+ncplane_resize_simple+). Calls the resize callbacks of the children.
    #
    # A wide glyph cut by the new right edge becomes an empty cell: notcurses
    # 3.0.18 leaves its left half in the last column, and the next write on that
    # cell would go past the row (past the framebuffer, on the last row). The
    # same applies to the resizes that the C code does: the stdplane when the
    # terminal shrinks and the children with resize: :maximize; there the cell
    # is cleared at the first write on the plane, or before the next resize done
    # with {#resize}, {#resize_region} or {#resize_maximize} (ICH-561: after it,
    # the cut edge can end up inside the plane), if the number of columns has
    # changed since the last check. The state of the check applies to the C
    # plane: the tracked Plane of the plane holds it, and the borrowed Plane
    # objects (tracked: false) use that one; without an open tracked Plane every
    # write checks the edges.
    #
    # The check reads the cells of the edges with +ncplane_at_yx_cell+, which
    # copies the EGC into the egcpool of the plane and fails if the pool is full
    # (16 MiB; only for EGCs of more than 4 bytes). For those cells the wrapper
    # uses +ncplane_at_yx+, which does not use the pool, and measures their
    # width: even a wide glyph that notcurses cannot read back becomes an empty
    # cell if it is cut. This read uses the private fields of the plane to
    # recognize a plane with a bitmap (see "Private fields" in the class):
    # without them, those cells do not count as glyphs.
    #
    # On a plane that has scrolled the rows stay in the visible order: before
    # the resize the wrapper straightens them with two more resizes, the first
    # one with one extra column (see "Rows after a scroll" in the class).
    #
    # 3.0.18 bug, worked around: a resize that loses cells does not release from
    # the egcpool the EGCs of more than 4 bytes of the columns cut in the rows
    # after row 0 and of the rows removed together with a change of the number
    # of columns (when the number of columns does not change, the C code
    # releases the removed rows, but by logical row: after a scroll, the wrong
    # ones), and after some resizes a write of a long EGC failed because the
    # pool was full. Before the C call the wrapper reads the EGCs in the pool
    # from the framebuffer and, on return, releases those that no cell uses
    # anymore, even if a callback of a child has raised. The space becomes free
    # again on return from the resize, not inside the resize callbacks of the
    # children. The EGCs lost in the resizes that the C code does by itself stay
    # in the pool: the stdplane when the terminal shrinks and the :pixel blit.
    # The workaround reads the private fields of the plane (see "Private fields"
    # in the class): with a library other than 3.0.18 the bug remains. A trap
    # handler that rewrites the plane between the read and the release can cause
    # the release of the EGC of a cell just written: the check before each
    # release narrows the window, it does not close it.
    #
    # The cost of the read depends on the area of the plane, not on the lost
    # cells (Ruby 4.0, medians of several resizes): nothing without EGCs in the
    # pool or if the resize does not lose cells; 1.6 ms instead of 0.3 for one
    # column less on a 50x200 plane with a single long EGC; 6 ms instead of 0.2
    # to bring a 50x200 plane full of 5-byte EGCs to 25x100; in the worst case
    # measured, a 1000x1000 plane full of 5-byte EGCs, 330 ms instead of 11 for
    # one row and one column less, and 640 ms instead of 3 to bring it to
    # 500x500.
    #
    # @param rows [Integer] new rows, >= 1
    # @param cols [Integer] new columns, >= 1
    # @return [self]
    # @raise [PlaneError] if the resize fails (for example on the stdplane), if
    #   the plane is being rotated (see {#rotate_cw}) or if a native callback of
    #   a child fails (the resize stays applied)
    # @raise [Exception] the exception of a Ruby resize callback of a child
    # @raise [TypeError, ArgumentError] if rows or cols are not valid, or if the
    #   plane would have more than 2^31 - 1 cells (rows * cols): the C code
    #   computes the area in an int, and from 2^32 cells it writes past the
    #   buffer. The plane stays as it was
    # @raise [ClosedError] if the plane is closed
    def resize(rows, cols)
      Guard.run do
        Util.integer!(rows, "rows", 1..Util::UINT32.max)
        Util.integer!(cols, "cols", 1..Util::UINT32.max)
        Plane.area!(rows, cols)
        ptr = to_ptr
        @context.check_not_rotating!("Plane#resize", ptr.address)
        rc = straighten_rows!(ptr)
        settle_cut_glyphs!(ptr)
        # current size: the callbacks of the children in the resizes of straighten_rows! can change it
        loses = rows < FFI.ncplane_dim_y(ptr) || cols < FFI.ncplane_dim_x(ptr)
        lost = loses ? pooled_before_resize(ptr) : []
        rc |= FFI.ncplane_resize_simple(ptr, rows, cols)
        release_unused!(ptr, lost)
        clear_cut_glyphs!(ptr, force: true)
        @context.raise_callback_errors!
        Util.check!(rc, PlaneError, "ncplane_resize_simple")
        self
      end
    end

    # Resizes the plane, keeping a region (+ncplane_resize+). The region
    # (keep_y, keep_x, keep_rows, keep_cols) stays still on the screen and ends
    # up at (-y_off, -x_off) in the new plane: the origin of the plane moves by
    # (keep_y + y_off, keep_x + x_off). The rest of the plane is empty.
    #
    # The wrapper rejects the cases that notcurses 3.0.18 gets wrong: positive
    # offsets, a region that does not fit in the new plane (with x_off < 0 the C
    # code writes past the buffer), a resize that the C code ignores (same size
    # and region from (0, 0)) and y_off other than 0 when the full width is kept
    # (the C code moves the origin but not the content).
    #
    # 3.0.18 bug, worked around: with keep_x > 0 the C code releases by mistake
    # the EGCs of more than 4 bytes of a part of the kept region, and those
    # cells stay empty or show the EGC of another cell. The wrapper then does
    # the resize in two steps: first with some extra empty rows at the top, then
    # it removes them. In that case, that is, when keep_x + x_off > -y_off *
    # cols, the resize callbacks of the children are called twice: the first
    # time with the plane taller and shifted up compared with the result. On a
    # plane that has scrolled the rows stay in the visible order, as in
    # {#resize} (two other resizes first, see "Rows after a scroll" in the
    # class). A callback that resizes the plane in the first step works on the
    # intermediate plane, with the extra empty rows at the top: a smaller size
    # can cut the kept rows. The second step starts from the plane as the
    # callback leaves it, removes the extra rows from the top and reaches the
    # requested size and position; the cut rows stay empty. A scroll done by the
    # callback in the first step stays, as if it were done on the final plane.
    # Cost of the two-step resize on a 50x200 plane (Ruby 4.0, medians): 0.25 ms
    # without EGCs in the pool, 2.5 ms with a single long EGC, 3.3 ms with the
    # plane full of 5-byte EGCs, the worst case measured (the framebuffer is
    # read before each step, see below). Each step also goes through the
    # children, up to the first one with a resize callback other than :realign:
    # on a 24x80 plane (Ruby 4.1, medians) the resize takes 0.08 ms without
    # children, 0.76 ms with 1,000 children without a callback, and 1.1 ms if
    # they all have resize: :realign, the worst case measured.
    #
    # 3.0.18 bug, worked around: a resize that keeps nothing (keep_rows 0)
    # empties the egcpool, and a base cell with an EGC of more than 4 bytes
    # ended up on a freed pool (SIGSEGV in {#base}). The wrapper puts the base
    # cell back after the resize, or before the first Ruby resize callback of a
    # child: the callback sees the base as it was, and if it fills the egcpool
    # (16 MiB), its own writes fail, not the base. If the callback changes the
    # base, the wrapper leaves the one set by the callback. If the resize fails
    # without changing the plane, the base stays as it was.
    #
    # 3.0.18 bug, worked around, as in {#resize} (same limits and cost): the
    # EGCs of more than 4 bytes of the lost cells (rows or columns outside the
    # region) become free again in the egcpool on return from the resize. In the
    # two-step resize, so does an EGC that a callback writes in the extra rows
    # of the first step.
    #
    # A cut wide glyph that stays on the edge of the plane becomes an empty
    # cell, as in {#resize}: with keep_x inside a wide glyph its right half
    # would stay in column 0, and the next write would go into the row above
    # (before the framebuffer, on row 0). With x_off < 0 the right half can end
    # up in the last column, and there too it becomes an empty cell; inside the
    # plane it stays until a write covers it: there the C code does not write
    # outside the row.
    #
    # @param rows [Integer] rows after the resize, >= 1
    # @param cols [Integer] columns after the resize, >= 1
    # @param keep_y [Integer] row of the region to keep, >= 0
    # @param keep_x [Integer] column of the region to keep, >= 0
    # @param keep_rows [Integer] rows to keep (0 = nothing: keep_cols must be 0
    #   too)
    # @param keep_cols [Integer] columns to keep
    # @param y_off [Integer] <= 0
    # @param x_off [Integer] <= 0
    # @return [self]
    # @raise [PlaneError] if the resize fails (stdplane, region outside the
    #   plane), if the plane is being rotated (see {#rotate_cw}) or if a native
    #   callback of a child fails
    # @raise [Exception] the exception of a Ruby resize callback of a child
    # @raise [TypeError, ArgumentError] if an argument is not valid, or if the
    #   plane would have more than 2^31 - 1 cells, as in {#resize}: the
    #   intermediate plane of the two-step resize counts too (see above)
    # @raise [ClosedError] if the plane is closed
    def resize_region(rows:, cols:, keep_y: 0, keep_x: 0, keep_rows: 0, keep_cols: 0, y_off: 0, x_off: 0)
      Guard.run do
        cur_rows, cur_cols = dims
        Util.integer!(rows, "rows", 1..Util::UINT32.max)
        Util.integer!(cols, "cols", 1..Util::UINT32.max)
        Util.integer!(keep_y, "keep_y", Util::NONNEG_INT)
        Util.integer!(keep_x, "keep_x", Util::NONNEG_INT)
        Util.integer!(keep_rows, "keep_rows", Util::NONNEG_INT)
        Util.integer!(keep_cols, "keep_cols", Util::NONNEG_INT)
        Util.integer!(y_off, "y_off", Util::INT32.min..0)
        Util.integer!(x_off, "x_off", Util::INT32.min..0)
        Plane.area!(rows, cols)
        if keep_rows.zero? != keep_cols.zero?
          raise ArgumentError, "keep_rows and keep_cols must be both 0 or both > 0"
        end
        if keep_rows - y_off > rows || keep_cols - x_off > cols
          raise ArgumentError, "the kept region does not fit in the new plane (it needs keep_rows - y_off <= rows " \
                               "and keep_cols - x_off <= cols)"
        end
        if keep_y.zero? && keep_x.zero? && [rows, cols] == [cur_rows, cur_cols] && [keep_rows, keep_cols] != [rows, cols]
          raise ArgumentError, "notcurses 3.0.18 ignores a resize with the same size and the region at (0, 0)"
        end
        if keep_rows.positive? && keep_y.zero? && keep_cols == cur_cols && cols == cur_cols && !y_off.zero?
          raise ArgumentError, "when the full width is kept from (0, 0), notcurses 3.0.18 does not move the content: " \
                               "y_off must be 0"
        end

        # the C function rejects a region outside the plane, without touching the plane (notcurses.c:845-852): neither
        # the check of the intermediate plane nor the two resizes of straighten_rows!, which call the callbacks of the
        # children, are needed before it
        inside = keep_y + keep_rows <= cur_rows && keep_x + keep_cols <= cur_cols
        # The loop that releases the EGCs of the lost cells (notcurses.c:998-1000) starts from the index in the new
        # framebuffer, destination row * cols - x_off + keep_cols, used as a column of the old one: as long as it is
        # less than keep_x + keep_cols it releases EGCs of the kept region (ICH-215). The extra empty rows at the top
        # (extra) take the first copied row past that point; the second resize removes them (with keep_x == 0 the loop
        # does not touch the region).
        extra = keep_rows.zero? ? 0 : [((keep_x + x_off + cols - 1) / cols) + y_off, 0].max
        Plane.area!(rows + extra, cols, target: "the intermediate plane of resize_region") if inside

        ptr = to_ptr
        @context.check_not_rotating!("Plane#resize_region", ptr.address)
        straight = inside ? straighten_rows!(ptr) : 0
        settle_cut_glyphs!(ptr)
        # the C function refuses the resize, without touching the plane, for the stdplane and for a region outside the
        # plane (notcurses.c:845-852, 1016), checked here, and for a failed malloc (notcurses.c:921), checked after the
        # first step (applied): in the other cases the first resize is applied and must be completed, even when it has
        # returned the -1 of the callback of a child (which may also have moved or resized the plane)
        two_steps = extra.positive? && address != @context.stdplane.address && inside
        # without a region the C function empties the pool (notcurses.c:956-960); with a region equal to the whole plane
        # it does not lose cells. Current size: the callbacks of the children in the resizes of straighten_rows! can
        # change it
        whole = keep_y.zero? && keep_x.zero? && keep_rows == FFI.ncplane_dim_y(ptr) && keep_cols == FFI.ncplane_dim_x(ptr)
        lost = (keep_rows.zero? || whole) ? [] : pooled_before_resize(ptr)
        if two_steps
          # after the read of the framebuffer (pooled_before_resize), because rewriting_rows reads its address: a trap
          # handler that resizes the plane during the read would make a rejected first step look successful
          rc, applied = rewriting_rows(ptr, early: true) do
            FFI.ncplane_resize(ptr, keep_y, keep_x, keep_rows, keep_cols, y_off - extra, x_off, rows + extra, cols)
          end
          if applied
            # A callback of the first step can have changed the size (ICH-793): the second step starts from the current
            # one, or the C code would reject the region. It removes the extra rows that are left at the top; the
            # offset makes up for the missing ones in the position. skip is at least 1: the C code never ignores the
            # resize (notcurses.c:870-873)
            tall, wide = dims
            # with a :maximize resize the C code can have cut a wide glyph on the edge that now goes inside the plane
            settle_cut_glyphs!(ptr) if wide < cols
            skip = [extra, tall].min
            left = [rows, tall - skip].min
            # the second step loses the extra rows, where a callback of the first step may have written
            lost |= pooled_before_resize(ptr) unless left.zero?
            rc |= keeping_base_cell(left.zero?) do
              back, applied = rewriting_rows(ptr, early: true) do
                FFI.ncplane_resize(ptr, skip, 0, left, left.zero? ? 0 : [cols, wide].min, extra - skip, 0, rows, cols)
              end
              # a resize that keeps nothing empties the pool (notcurses.c:956-960), but not if its malloc fails (921)
              lost = [] if left.zero? && applied
              back
            end
          end
        else
          rc = keeping_base_cell(keep_rows.zero?) do
            FFI.ncplane_resize(ptr, keep_y, keep_x, keep_rows, keep_cols, y_off, x_off, rows, cols)
          end
        end
        release_unused!(ptr, lost)
        clear_cut_glyphs!(ptr, force: true) # with keep_x > 0 the content moves even when the size does not change
        @context.raise_callback_errors!
        Util.check!(rc | straight, PlaneError, "ncplane_resize")
        self
      end
    end

    # Resizes the plane to the size of the pile, that is, of the terminal
    # (+ncplane_resize_maximize+), keeping the origin. For a child too the
    # reference size is the pile, not the parent. A wide glyph cut by the new
    # edge becomes an empty cell, as in {#resize}. On a plane that has scrolled
    # the rows stay in the visible order, as in {#resize}; not on the stdplane,
    # which the wrapper cannot straighten. The EGCs of more than 4 bytes of the
    # lost cells become free again in the egcpool, as in {#resize} (same
    # limits); this also applies to the children with resize: :maximize. The
    # wrapper does not know the size of the pile: if the plane has EGCs in the
    # pool, it reads the framebuffer even when the resize does not lose cells.
    #
    # @return [self]
    # @raise [PlaneError] if the resize fails, if the plane is being rotated
    #   (see {#rotate_cw}) or if a native callback of a child fails
    # @raise [Exception] the exception of a Ruby resize callback of a child
    # @raise [ClosedError] if the plane is closed
    def resize_maximize
      Guard.run do
        ptr = to_ptr
        @context.check_not_rotating!("Plane#resize_maximize", ptr.address)
        rc = straighten_rows!(ptr)
        settle_cut_glyphs!(ptr)
        lost = pooled_before_resize(ptr) # the wrapper does not read the size of the pile (notcurses.c:2751-2753)
        rc |= FFI.ncplane_resize_maximize(ptr)
        release_unused!(ptr, lost)
        clear_cut_glyphs!(ptr, force: true)
        @context.raise_callback_errors!
        Util.check!(rc, PlaneError, "ncplane_resize_maximize")
        self
      end
    end

    # Calls +ncplane_resize_maximize+ from the Ruby trampoline of the :maximize
    # resizecb: the rotation guard applies here too (ICH-637).
    # @api private
    # @raise [PlaneError] if the plane is being rotated or if the C function
    #   fails
    def maximize_callback
      Guard.run do
        ptr = to_ptr
        @context.check_not_rotating!("Plane#resize_maximize", ptr.address)
        lost = pooled_before_resize(ptr) # like resize_maximize (ICH-639)
        rc = FFI.ncplane_resize_maximize(ptr)
        release_unused!(ptr, lost)
        Util.check!(rc, PlaneError, "ncplane_resize_maximize")
      end
    end

    # Resizes and repositions the plane according to the margins given at
    # creation (margins:): the plane goes back to (top, left) and takes the
    # parent minus the margins, at least 1x1. For a root, the rendering area
    # read at the last render of any pile takes the place of the parent: after a
    # resize of the terminal the {#render_pile} of its pile is enough, even
    # before {Context#render}. With a library other than 3.0.18 the area is
    # {Context#dims}, which changes only with {Context#render} or
    # {Context#refresh}.
    #
    # The plane goes back to (top, left) even if the resize raises. After the
    # exception of the callback of a child the resize is already applied; if the
    # resize is rejected (plane being rotated, out of memory) the size is the
    # previous one, and a later call corrects it. The resize callbacks of the
    # children run before the move: they see the plane at its previous position,
    # and the margins win over a {#move} of the plane done by those callbacks.
    # If the plane has a bitmap and an asynchronous exception (a signal,
    # Thread#raise) stops the resize before it reaches the C code, the resize of
    # the next call follows the move: the known bug about moving a plane with a
    # bitmap applies (see the description of the class).
    #
    # Written in Ruby because +ncplane_resize_marginalized+ of 3.0.18 does
    # something else: it leaves the plane where it is and uses the current
    # position as the top and left margins (notcurses.c:2742-2743), it reads the
    # bottom and right margins from the C plane, and the copies made by
    # {#duplicate} do not have them (notcurses.c:766-781), and for a root it
    # uses the size of the pile, which before the first render does not subtract
    # the margins of the context (notcurses.c:525-526). As a native callback it
    # would also skip the rotation guard and the order of the rows after a
    # scroll.
    #
    # @return [self]
    # @raise [PlaneError] if the plane was not created with margins:, if the
    #   resize fails, or if the plane is being rotated and the size must change
    #   (see {#rotate_cw})
    # @raise [Exception] the exception of a Ruby resize callback of a child
    # @raise [ClosedError] if the plane is closed
    def resize_marginalized
      Guard.run do
        ptr = to_ptr
        raise PlaneError, "resize_marginalized: the plane was not created with margins:" unless @margins

        parent_ptr = FFI.ncplane_parent(ptr)
        area = (parent_ptr.address == address) ? @context.area_dims : [FFI.ncplane_dim_y(parent_ptr), FFI.ncplane_dim_x(parent_ptr)]
        rows, cols = Plane.marginalized_dims(area, @margins)
        # the move comes after the resize: sprixel_hide saves the position of the plane as the area of the bitmap to
        # redraw (sprite.c:83-93), and with the move first it would be the new one
        Util.run_steps(
          -> { resize(rows, cols) unless [rows, cols] == dims },
          -> { move(@margins[0], @margins[3]) }
        )
        self
      end
    end

    # Realigns the plane to the parent according to the alignments given at
    # creation (symbolic y:/x:) (+ncplane_resize_realign+).
    #
    # @return [self]
    # @raise [PlaneError] if the plane is a root or is not aligned
    # @raise [ClosedError] if the plane is closed
    def resize_realign
      Guard.run do
        ptr = to_ptr
        raise PlaneError, "resize_realign: a root has no parent to align to" if root?

        Util.check!(FFI.ncplane_resize_realign(ptr), PlaneError, "ncplane_resize_realign")
        self
      end
    end

    # Moves the plane, without resizing it, so that it is inside the parent; if
    # it is larger than the parent, it prefers the top left corner. No-op for a
    # root. Written in Ruby: +ncplane_resize_placewithin+ of 3.0.18 compares
    # absolute coordinates with the size of the parent.
    #
    # @return [self]
    # @raise [ClosedError] if the plane is closed
    def resize_placewithin
      Guard.run do
        ptr = to_ptr
        parent_ptr = FFI.ncplane_parent(ptr)
        return self if parent_ptr.address == address

        prows = FFI.ncplane_dim_y(parent_ptr)
        pcols = FFI.ncplane_dim_x(parent_ptr)
        rows, cols = dims
        y, x = yx
        ny = ((y + rows > prows) ? prows - rows : y).clamp(0..)
        nx = ((x + cols > pcols) ? pcols - cols : x).clamp(0..)
        ([ny, nx] == [y, x]) ? self : move(ny, nx)
      end
    end

    # Current resize callback (+ncplane_resizecb+).
    #
    # @return [Symbol, #call, ::FFI::Pointer, nil] one of the
    #   {RESIZE_CALLBACKS}, the Ruby object set by the wrapper, a pointer to a C
    #   function that the wrapper does not know (for example of a widget), or
    #   nil
    # @raise [ClosedError] if the plane is closed
    def resize_callback
      Guard.run do
        fn = FFI.ncplane_resizecb(to_ptr)
        return nil if fn.null?
        return @resize if own_resize_function?(fn)

        native_resize_symbol(fn) || fn
      end
    end

    # Sets the callback called when the parent changes size
    # (+ncplane_set_resizecb+). A Ruby callback receives this plane; if it
    # raises an exception, the C code gets -1 and the exception is raised by the
    # method that caused the resize ({Context#render}, {#resize}, the output
    # that makes a plane with autogrow grow, ...). The callback cannot destroy
    # or reparent planes, nor resize the plane during a rotation of that plane
    # (it gets PlaneError; see {#rotate_cw}). break, return and throw cannot
    # leave through the C code: they become a LocalJumpError, which propagates
    # like an exception.
    #
    # @param callback [Symbol, #call, nil] one of the {RESIZE_CALLBACKS}, an
    #   object that responds to +call(plane)+, or nil to remove it
    # @yieldparam plane [Plane] as an alternative to callback
    # @return [self]
    # @raise [PlaneError] on the stdplane (the header forbids it), on the plane
    #   of an open widget (the widget can use it), with :marginalized on a plane
    #   created without margins:, or for a callback written in Ruby on a
    #   borrowed plane (the wrapper would not know how long to keep it alive)
    # @raise [ArgumentError] if both callback and a block are passed
    # @raise [TypeError, ArgumentError] if callback is not valid
    # @raise [ClosedError] if the plane is closed
    def set_resize_callback(callback: nil, &block)
      Guard.run do
        to_ptr # a closed plane raises ClosedError before the errors about the callback (ICH-789)
        raise ArgumentError, "pass a callback or a block, not both" if callback && block
        raise PlaneError, "the resizecb of the stdplane cannot be changed" if stdplane?
        # some widgets (ncmenu) use the resizecb of their plane
        raise PlaneError, "the resizecb of the plane of a widget cannot be changed" if widget_plane?

        callback ||= block
        kind = Plane.resize_kind(callback)
        raise PlaneError, "resize :marginalized: the plane was not created with margins:" if kind == :marginalized && @margins.nil?

        # user_resize! and the FFI::Function come after the state checks: a call that the stdplane rejects has no side
        # effects (ICH-789)
        fn, value = Plane.resize_function(@context, callback, kind: kind)
        if fn.is_a?(::FFI::Function) && !@generation.nil?
          raise PlaneError, "Ruby callback on a borrowed plane: get the plane from its creator"
        end

        # the callback (respond_to?(:call)) is user code and may have closed the plane: the pointer is read afterwards
        # (ICH-789)
        FFI.ncplane_set_resizecb(to_ptr, fn || ::FFI::Pointer::NULL)
        @callbacks.delete(@resize_fn) if @resize_fn
        @resize_fn = fn.is_a?(::FFI::Function) ? fn : nil
        @callbacks << @resize_fn if @resize_fn
        @resize = value
        self
      end
    end

    # --- name, parent, context ---

    # Name of the plane (+ncplane_name+).
    # @return [String, nil]
    # @raise [ClosedError] if the plane is closed
    def name = Guard.run { Util.take_string(FFI.ncplane_name(to_ptr)) }

    # Changes the name of the plane (+ncplane_set_name+).
    #
    # @param name [String, nil] new name, nil to remove it
    # @raise [PlaneError] if the copy of the name fails
    # @raise [TypeError, ArgumentError] if name is not a valid String
    # @raise [ClosedError] if the plane is closed
    def name=(name)
      Guard.run do
        Util.check!(FFI.ncplane_set_name(to_ptr, Util.string_or_nil!(name, "name")), PlaneError, "ncplane_set_name")
      end
    end

    # Plane that this one is bound to (+ncplane_parent+).
    # @return [Plane, nil] nil if the plane is the root of a pile
    # @raise [ClosedError] if the plane is closed
    def parent
      Guard.run do
        ptr = FFI.ncplane_parent(to_ptr)
        (ptr.address == address) ? nil : @context.plane_for(ptr)
      end
    end

    # @return [Boolean] true if the plane is the root of a pile
    # @raise [ClosedError] if the plane is closed
    def root? = Guard.run { FFI.ncplane_parent(to_ptr).address == address }

    # Binds the plane to a new parent (+ncplane_reparent+). The children of the
    # plane move to the old parent. When new_parent is the plane itself, the
    # plane becomes the root of a new pile.
    #
    # The absolute position does not change. If the plane moves to another pile,
    # it goes right above new_parent; {Context#render} does not draw a pile
    # other than the one of the stdplane.
    #
    # @param new_parent [Plane] new parent (of the same context), or self
    # @return [self]
    # @raise [PlaneError] on the stdplane, inside a callback called by
    #   notcurses, or if +ncplane_reparent+ fails
    # @raise [TypeError] if new_parent is not a Plane
    # @raise [ClosedError] if one of the planes is closed
    def reparent(new_parent)
      Guard.run do
        target = same_context_plane!(new_parent, "new_parent")
        @context.check_not_in_callback!("Plane#reparent", PlaneError)
        Util.check_ptr!(FFI.ncplane_reparent(to_ptr, target), PlaneError, "ncplane_reparent")
        self
      end
    end

    # Like {#reparent}, but the children follow the plane
    # (+ncplane_reparent_family+). If the family moves to another pile, its
    # internal order in the z-order is rebuilt from the order of creation (the
    # most recent child on top).
    #
    # @param new_parent [Plane] new parent, or self
    # @return [self]
    # @raise [PlaneError] if new_parent is a descendant of the plane, on the
    #   stdplane, inside a callback called by notcurses, or if the call fails
    # @raise [TypeError] if new_parent is not a Plane
    # @raise [ClosedError] if one of the planes is closed
    def reparent_family(new_parent)
      Guard.run do
        target = same_context_plane!(new_parent, "new_parent")
        @context.check_not_in_callback!("Plane#reparent_family", PlaneError)
        Util.check_ptr!(FFI.ncplane_reparent_family(to_ptr, target), PlaneError, "ncplane_reparent_family")
        self
      end
    end

    # @param ancestor [Plane]
    # @return [Boolean] true if the plane is a descendant of ancestor
    #   (+ncplane_descendant_p+)
    # @raise [TypeError] if ancestor is not a Plane
    # @raise [ClosedError] if one of the planes is closed
    def descendant_of?(ancestor)
      Guard.run do
        ptr = to_ptr # a closed plane raises ClosedError before the errors about ancestor (ICH-789)
        FFI.ncplane_descendant_p(ptr, same_context_plane!(ancestor, "ancestor")) != 0
      end
    end

    # --- pile and render ---

    # During a rotation it skips the temporary plane (see {#rotate_cw}).
    # @return [Plane] plane at the top of the pile of this plane (+ncpile_top+)
    # @raise [ClosedError] if the plane is closed
    def pile_top = Guard.run { @context.plane_in_pile(FFI.ncpile_top(to_ptr), :below) }

    # During a rotation it skips the temporary plane (see {#rotate_cw}).
    # @return [Plane] plane at the bottom of the pile of this plane
    #   (+ncpile_bottom+)
    # @raise [ClosedError] if the plane is closed
    def pile_bottom = Guard.run { @context.plane_in_pile(FFI.ncpile_bottom(to_ptr), :above) }

    # Draws the pile of this plane (+ncpile_render+) and, with rasterize: true,
    # writes it to the terminal (+ncpile_rasterize+). It is for the piles that
    # {Context#render} does not draw, that is, those other than the pile of the
    # stdplane. The terminal shows one pile at a time. The write releases the
    # GVL like {Context#render} (release_gvl: of {Context#initialize}), and has
    # the same limit for the long characters.
    #
    # The wrapper does not offer rasterize alone: in 3.0.18 +ncpile_rasterize+
    # on a pile that has never been rendered crashes (SIGSEGV).
    #
    # @param rasterize [Boolean] false = computes the frame without writing it
    # @return [self]
    # @raise [TerminalTooSmallError] if the terminal is smaller than the margins
    #   of the context
    # @raise [RenderError] if the render or the write fails
    # @raise [Exception] the exception of a Ruby resize callback
    # @raise [TypeError] if rasterize is not true or false
    # @raise [ClosedError] if the plane is closed
    def render_pile(rasterize: true)
      Guard.run do
        ptr = to_ptr
        Util.bool!(rasterize, "rasterize")
        if rasterize
          draw_pile!(ptr)
          @context.complete_frame! { draw_pile!(to_ptr) unless closed? }
        else
          pile_render!(ptr)
        end
        self
      end
    end

    # --- geometry ---

    # @return [Integer] rows (+ncplane_dim_y+)
    # @raise [ClosedError] if the plane is closed
    def dim_y = Guard.run { FFI.ncplane_dim_y(to_ptr) }

    # @return [Integer] columns (+ncplane_dim_x+)
    # @raise [ClosedError] if the plane is closed
    def dim_x = Guard.run { FFI.ncplane_dim_x(to_ptr) }

    # @return [Array(Integer, Integer)] [rows, columns] (+ncplane_dim_yx+)
    # @raise [ClosedError] if the plane is closed
    def dims = Guard.run { WriteState.new(to_ptr).dims }

    # Geometry in pixels (+ncplane_pixel_geom+).
    #
    # @return [Hash{Symbol => Integer}] :pixel_y and :pixel_x (display area),
    #   :cell_pixel_y and :cell_pixel_x (one cell), :max_bitmap_y and
    #   :max_bitmap_x (largest bitmap, 0 = no limit or bitmaps not supported)
    # @raise [ClosedError] if the plane is closed
    def pixel_geom
      Guard.run do
        ptrs = Array.new(6) { ::FFI::MemoryPointer.new(:uint) }
        FFI.ncplane_pixel_geom(to_ptr, *ptrs)
        y, x, cy, cx, my, mx = ptrs.map(&:read_uint)
        {pixel_y: y, pixel_x: x, cell_pixel_y: cy, cell_pixel_x: cx, max_bitmap_y: my, max_bitmap_x: mx}.freeze
      end
    end

    # @return [Array(Integer, Integer)] origin relative to the parent (or to the
    #   pile, for a root) (+ncplane_yx+)
    # @raise [ClosedError] if the plane is closed
    def yx
      Guard.run do
        y = ::FFI::MemoryPointer.new(:int)
        x = ::FFI::MemoryPointer.new(:int)
        FFI.ncplane_yx(to_ptr, y, x)
        [y.read_int, x.read_int]
      end
    end

    # @return [Integer] row of the origin relative to the parent (+ncplane_y+)
    # @raise [ClosedError] if the plane is closed
    def y = Guard.run { FFI.ncplane_y(to_ptr) }

    # @return [Integer] column of the origin relative to the parent
    #   (+ncplane_x+)
    # @raise [ClosedError] if the plane is closed
    def x = Guard.run { FFI.ncplane_x(to_ptr) }

    # @return [Array(Integer, Integer)] origin relative to the pile (+ncplane_abs_yx+)
    # @raise [ClosedError] if the plane is closed
    def abs_yx
      Guard.run do
        y = ::FFI::MemoryPointer.new(:int)
        x = ::FFI::MemoryPointer.new(:int)
        FFI.ncplane_abs_yx(to_ptr, y, x)
        [y.read_int, x.read_int]
      end
    end

    # @return [Integer] row of the origin relative to the pile (+ncplane_abs_y+)
    # @raise [ClosedError] if the plane is closed
    def abs_y = Guard.run { FFI.ncplane_abs_y(to_ptr) }

    # @return [Integer] column of the origin relative to the pile
    #   (+ncplane_abs_x+)
    # @raise [ClosedError] if the plane is closed
    def abs_x = Guard.run { FFI.ncplane_abs_x(to_ptr) }

    # Center of the plane, in absolute coordinates (+ncplane_center_abs+); with
    # an even number of rows or columns it prefers the top/left.
    # @return [Array(Integer, Integer)] [y, x]
    # @raise [ClosedError] if the plane is closed
    def center_abs
      Guard.run do
        y = ::FFI::MemoryPointer.new(:int)
        x = ::FFI::MemoryPointer.new(:int)
        FFI.ncplane_center_abs(to_ptr, y, x)
        [y.read_int, x.read_int]
      end
    end

    # Converts a coordinate relative to this plane into one relative to dst
    # (+ncplane_translate+).
    #
    # @param y [Integer] row relative to this plane
    # @param x [Integer] column relative to this plane
    # @param dst [Plane, nil] destination plane; nil = the stdplane
    # @return [Array(Integer, Integer)] [y, x] relative to dst
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if one of the planes is closed
    def translate(y, x, dst: nil)
      Guard.run do
        target = (NilClass === dst) ? ::FFI::Pointer::NULL : same_context_plane!(dst, "dst")
        yp = ::FFI::MemoryPointer.new(:int)
        xp = ::FFI::MemoryPointer.new(:int)
        yp.write_int(Util.int!(y, "y"))
        xp.write_int(Util.int!(x, "x"))
        FFI.ncplane_translate(to_ptr, target, yp, xp)
        [yp.read_int, xp.read_int]
      end
    end

    # Converts absolute coordinates into coordinates relative to the plane
    # (+ncplane_translate_abs+).
    #
    # @param y [Integer] absolute row
    # @param x [Integer] absolute column
    # @return [Array(Integer, Integer, Boolean)] [y, x, true if the point is
    #   inside the plane]
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if the plane is closed
    def translate_abs(y, x)
      Guard.run do
        yp = ::FFI::MemoryPointer.new(:int)
        xp = ::FFI::MemoryPointer.new(:int)
        yp.write_int(Util.int!(y, "y"))
        xp.write_int(Util.int!(x, "x"))
        inside = FFI.ncplane_translate_abs(to_ptr, yp, xp)
        [yp.read_int, xp.read_int, inside]
      end
    end

    # Column where an object of width cols must start in order to be aligned in
    # the plane (+ncplane_halign+).
    #
    # @param align [Symbol] :left, :center, :right
    # @param cols [Integer] width of the object, >= 0
    # @return [Integer]
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if the plane is closed
    def halign(align, cols)
      Guard.run do
        Util.integer!(cols, "cols", Util::NONNEG_INT)
        FFI.ncplane_halign(to_ptr, Util.placement_align_value(align), cols)
      end
    end

    # Row where an object of height rows must start in order to be aligned in
    # the plane (+ncplane_valign+).
    #
    # @param align [Symbol] :top, :center, :bottom
    # @param rows [Integer] height of the object, >= 0
    # @return [Integer]
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if the plane is closed
    def valign(align, rows)
      Guard.run do
        Util.integer!(rows, "rows", Util::NONNEG_INT)
        FFI.ncplane_valign(to_ptr, Util.placement_align_value(align), rows)
      end
    end

    # --- position and z-order ---

    # Moves the plane relative to the parent (+ncplane_move_yx+).
    #
    # @param y [Integer] row
    # @param x [Integer] column
    # @return [self]
    # @raise [PlaneError] if the move fails (for example on the stdplane)
    # @raise [TypeError, ArgumentError] if an argument is not a C int
    # @raise [ClosedError] if the plane is closed
    def move(y, x)
      Guard.run do
        Util.check!(FFI.ncplane_move_yx(to_ptr, Util.int!(y, "y"), Util.int!(x, "x")), PlaneError, "ncplane_move_yx")
        self
      end
    end

    # Moves the plane relative to its current position (+ncplane_move_rel+).
    #
    # @param dy [Integer] rows (negative = up)
    # @param dx [Integer] columns (negative = left)
    # @return [self]
    # @raise [PlaneError] if the move fails
    # @raise [TypeError, ArgumentError] if an argument is not a C int
    # @raise [ClosedError] if the plane is closed
    def move_rel(dy, dx)
      Guard.run do
        Util.check!(FFI.ncplane_move_rel(to_ptr, Util.int!(dy, "dy"), Util.int!(dx, "dx")), PlaneError, "ncplane_move_rel")
        self
      end
    end

    # Moves the plane to the top of the pile (+ncplane_move_top+).
    # @return [self]
    # @raise [ClosedError] if the plane is closed
    def move_top
      Guard.run do
        FFI.ncplane_move_top(to_ptr)
        self
      end
    end

    # Moves the plane to the bottom of the pile (+ncplane_move_bottom+).
    # @return [self]
    # @raise [ClosedError] if the plane is closed
    def move_bottom
      Guard.run do
        FFI.ncplane_move_bottom(to_ptr)
        self
      end
    end

    # Moves the plane and its children to the top of the pile
    # (+ncplane_move_family_top+).
    # @return [self]
    # @raise [ClosedError] if the plane is closed
    def move_family_top
      Guard.run do
        FFI.ncplane_move_family_top(to_ptr)
        self
      end
    end

    # Moves the plane and its children to the bottom of the pile (+ncplane_move_family_bottom+).
    # @return [self]
    # @raise [ClosedError] if the plane is closed
    def move_family_bottom
      Guard.run do
        FFI.ncplane_move_family_bottom(to_ptr)
        self
      end
    end

    # Puts the plane right above other (+ncplane_move_above+).
    #
    # @param other [Plane, nil] plane of the same pile; nil = at the bottom of
    #   the pile
    # @return [self]
    # @raise [PlaneError] if other is the plane itself or is in another pile
    # @raise [TypeError] if other is not a Plane
    # @raise [ClosedError] if one of the planes is closed
    def move_above(other)
      Guard.run do
        target = (NilClass === other) ? ::FFI::Pointer::NULL : same_context_plane!(other, "other")
        Util.check!(FFI.ncplane_move_above(to_ptr, target), PlaneError, "ncplane_move_above")
        self
      end
    end

    # Puts the plane right below other (+ncplane_move_below+).
    #
    # @param other [Plane, nil] plane of the same pile; nil = at the top of the
    #   pile
    # @return [self]
    # @raise [PlaneError] if other is the plane itself or is in another pile
    # @raise [TypeError] if other is not a Plane
    # @raise [ClosedError] if one of the planes is closed
    def move_below(other)
      Guard.run do
        target = (NilClass === other) ? ::FFI::Pointer::NULL : same_context_plane!(other, "other")
        Util.check!(FFI.ncplane_move_below(to_ptr, target), PlaneError, "ncplane_move_below")
        self
      end
    end

    # Like {#move_above}, with the children of the plane
    # (+ncplane_move_family_above+).
    #
    # @param other [Plane, nil] plane of the same pile; nil = at the bottom of
    #   the pile
    # @return [self]
    # @raise [PlaneError] if the move fails
    # @raise [TypeError] if other is not a Plane
    # @raise [ClosedError] if one of the planes is closed
    def move_family_above(other)
      Guard.run do
        target = (NilClass === other) ? ::FFI::Pointer::NULL : same_context_plane!(other, "other")
        Util.check!(FFI.ncplane_move_family_above(to_ptr, target), PlaneError, "ncplane_move_family_above")
        self
      end
    end

    # Like {#move_below}, with the children of the plane
    # (+ncplane_move_family_below+).
    #
    # @param other [Plane, nil] plane of the same pile; nil = at the top of the
    #   pile
    # @return [self]
    # @raise [PlaneError] if the move fails
    # @raise [TypeError] if other is not a Plane
    # @raise [ClosedError] if one of the planes is closed
    def move_family_below(other)
      Guard.run do
        target = (NilClass === other) ? ::FFI::Pointer::NULL : same_context_plane!(other, "other")
        Util.check!(FFI.ncplane_move_family_below(to_ptr, target), PlaneError, "ncplane_move_family_below")
        self
      end
    end

    # During a rotation it skips the temporary plane (see {#rotate_cw}).
    # @return [Plane, nil] plane right below in the z-order (+ncplane_below+)
    # @raise [ClosedError] if the plane is closed
    def below = Guard.run { @context.plane_in_pile(FFI.ncplane_below(to_ptr), :below) }

    # During a rotation it skips the temporary plane (see {#rotate_cw}).
    # @return [Plane, nil] plane right above in the z-order (+ncplane_above+)
    # @raise [ClosedError] if the plane is closed
    def above = Guard.run { @context.plane_in_pile(FFI.ncplane_above(to_ptr), :above) }

    # --- scrolling ---

    # Enables or disables scrolling (+ncplane_set_scrolling+).
    #
    # Each scroll of the stdplane also draws a frame. On the alternate screen
    # (the default) the terminal does not scroll: the render writes the cells
    # that change. On the primary screen (cli_mode: or no_alternate_screen: of
    # {Context#initialize}, or after {Context#leave_alternate_screen}) without a
    # top or bottom margin the terminal scrolls too, one row at a time, and the
    # rows that leave the screen enter its scrollback, in order. The C functions
    # of 3.0.18 alone write the new text before they scroll the terminal
    # (render.c:1290, 1303) and, with margins, do not scroll it or scroll the
    # margins too (render.c:1004): the screen had rows in the wrong place until
    # {Context#refresh} (ICH-603, ICH-823).
    #
    # Limits:
    # - a render from a +trap+ handler or from another thread, or a terminal
    #   that changes size, in the middle of a scroll can leave wrong rows on the
    #   screen until {Context#refresh}; on the primary screen a row can enter
    #   the scrollback twice, also if an asynchronous exception stops the write;
    # - on the primary screen with a top or bottom margin nothing enters the
    #   scrollback, and the text that the shell has left under the empty cells of
    #   the plane stays there until {Context#refresh};
    # - on the primary screen a bitmap on a fixed child goes up with the text,
    #   and a plane that covers the first row enters the scrollback in place of
    #   the text below it;
    # - on a terminal without an alternate screen nothing enters the scrollback,
    #   unless the context has cli_mode: or no_alternate_screen:;
    # - {#hline} with a line so long that its first row would leave the stdplane,
    #   a library other than 3.0.18 and the Linux console with a framebuffer have
    #   only the C functions, with their defect.
    #
    # Cost of a putstr of "\n" and one row on a 50x200 stdplane, with a terminal
    # that reads at once: on the alternate screen 0.42 ms and 0.4 KB with short
    # rows, 0.71 ms and 10 KB with full rows, which are all written again; on the
    # primary screen 0.85 ms and 44 bytes, 1.04 ms and 236 bytes. The C function
    # alone took 0.38 ms and 38 bytes, 0.54 ms and 230 bytes. On the primary
    # screen {#scrollup} and {#scrollup_child} of n rows cost n scrolls, and each
    # of them sends again a sixel bitmap that moves with the text (Kitty only
    # gets its new position): with a 320x320 image scrollup(lines: 10) takes 62
    # ms and 5.8 MB, on the alternate screen 6.2 ms and 0.58 MB. The C function
    # alone took 5.6 ms and 0.58 MB.
    #
    # @param enabled [Boolean]
    # @raise [TypeError] if enabled is not true or false
    # @raise [ClosedError] if the plane is closed
    def scrolling=(enabled)
      Guard.run do
        FFI.ncplane_set_scrolling(to_ptr, Util.c_bool(enabled, "enabled"))
      end
    end

    # @return [Boolean] true if the plane scrolls (+ncplane_scrolling_p+)
    # @raise [ClosedError] if the plane is closed
    def scrolling? = Guard.run { FFI.ncplane_scrolling_p(to_ptr) }

    # Enables or disables automatic growth (+ncplane_set_autogrow+): output past
    # the edge makes the plane grow (downward if the plane scrolls, to the right
    # otherwise) instead of failing or scrolling.
    #
    # On a plane that has scrolled, turning autogrow on first straightens the
    # rows with two resizes, which call the resize callbacks of the children
    # (see "Rows after a scroll" in the class): without this, the growth would
    # lose a row.
    #
    # @param enabled [Boolean]
    # @raise [PlaneError] on the stdplane (the C function ignores the request),
    #   or if one of the two resizes fails
    # @raise [Exception] the exception of a Ruby resize callback of a child
    # @raise [TypeError] if enabled is not true or false
    # @raise [ClosedError] if the plane is closed
    def autogrow=(enabled)
      Guard.run do
        ptr = to_ptr
        value = Util.c_bool(enabled, "enabled")
        raise PlaneError, "the autogrow of the stdplane cannot be changed" if stdplane?

        # the growth is a realloc inside the C code, which treats the framebuffer in physical order
        # (notcurses.c:902-917)
        rc = enabled ? straighten_rows!(ptr) : 0
        FFI.ncplane_set_autogrow(ptr, value)
        @context.raise_callback_errors!
        Util.check!(rc, PlaneError, "ncplane_resize")
      end
    end

    # @return [Boolean] true if the plane grows by itself (+ncplane_autogrow_p+)
    # @raise [ClosedError] if the plane is closed
    def autogrow? = Guard.run { FFI.ncplane_autogrow_p(to_ptr) }

    # Scrolls the content of the plane up by lines rows (+ncplane_scrollup+):
    # the new rows at the bottom are empty, and the children that are not fixed
    # and intersect the plane move up with the content. With autogrow the plane
    # grows instead of scrolling. The cursor ends up at the start of the last
    # row. On the stdplane notcurses also runs a render, which releases the GVL
    # like {Context#render}; on the primary screen (see {#scrolling=}) one for
    # each row, for at most the rows of the plane.
    #
    # The C function of 3.0.18 treats each row as a "newline" from the cursor
    # (with the cursor above the last row it only moves the cursor): the wrapper
    # first moves the cursor to the last row.
    #
    # @param lines [Integer] rows, >= 1
    # @return [self]
    # @raise [PlaneError] if scrolling is not enabled on the plane
    # @raise [RenderError] on a stdplane that scrolls the terminal too (see
    #   {#scrolling=}), if the render before the scroll fails
    # @raise [TerminalTooSmallError] on a scrolling stdplane, if the terminal is
    #   smaller than the margins of the context
    # @raise [Exception] the exception of a Ruby resize callback (render of the
    #   stdplane, growth with autogrow)
    # @raise [TypeError, ArgumentError] if lines is not an integer >= 1
    # @raise [ClosedError] if the plane is closed
    def scrollup(lines: 1)
      Guard.run do
        ptr = to_ptr
        Util.integer!(lines, "lines", 1..Util::INT32.max)
        raise PlaneError, "scrollup: scrolling is not enabled on the plane" unless scrolling?

        scroll_lines!(ptr, lines, @context.release_gvl? && stdplane?)
        self
      end
    end

    # Scrolls the plane by just enough rows so that the bottom edge of child
    # does not go past the bottom edge of the plane (+ncplane_scrollup_child+).
    # The cursor ends up at the start of the last row. On the stdplane, if it
    # scrolls, notcurses also runs a render, which releases the GVL like
    # {Context#render}.
    #
    # @param child [Plane] descendant of this plane that is not fixed
    # @return [self]
    # @raise [PlaneError] if child is not a descendant, if it is fixed or if
    #   scrolling is not enabled on the plane
    # @raise [TypeError] if child is not a Plane
    # @raise [RenderError] on a stdplane that scrolls the terminal too (see
    #   {#scrolling=}), if the render before the scroll fails
    # @raise [TerminalTooSmallError] on a scrolling stdplane, if the terminal is
    #   smaller than the margins of the context
    # @raise [Exception] the exception of a Ruby resize callback (render of the
    #   stdplane, growth with autogrow)
    # @raise [ClosedError] if one of the planes is closed
    def scrollup_child(child)
      Guard.run do
        ptr = to_ptr
        cptr = same_context_plane!(child, "child")
        # on the stdplane the C code calls notcurses_render inside ncplane_scrollup (notcurses.c:1835)
        rc = Guard.exclusive(@context.release_gvl? && stdplane?, veto: @context.resize_veto) do |free|
          rows = scrollup_child_rows(ptr, cptr)
          @context.check_margins! if rows.positive?
          r = if rows.positive? && @context.scroll_mode == :terminal
            scroll_rows!(ptr, rows, free) # what the C function does (notcurses.c:1833-1835), one row at a time
          else
            call = -> { free ? FFI.ncplane_scrollup_child_nogvl(ptr, cptr) : FFI.ncplane_scrollup_child(ptr, cptr) }
            scroll_in_step!(ptr, free, call) { rows }
          end
          @context.raise_callback_errors!
          r
        end
        Util.check!(rc, PlaneError, "ncplane_scrollup_child")
        self
      end
    end

    # Rotates the plane by 90° clockwise (+ncplane_rotate_cw+): the rows become
    # columns/2 and the columns become rows*2, the origin does not change. It
    # needs an even number of columns, and cells that contain only "", " ", "▀",
    # "▄" or "█"; the rotation loses information (cw and then ccw does not give
    # back the original). The base cell stays as it was (see {#resize_region}, a
    # resize that keeps nothing). On a plane that has scrolled it rotates the
    # rows in the visible order (see "Rows after a scroll" in the class).
    #
    # During the rotation the plane cannot be resized or rotated again: the
    # resize calls the callbacks of the children (notcurses.c:807-815, 1009) and
    # rotate_merge copies the cells with the size of the temporary plane
    # (fill.c:446-451), writing past the framebuffer. A resize callback that
    # calls {#resize}, {#resize_region} or {#resize_maximize} on the plane gets
    # PlaneError, like the native :maximize resizecb (which goes through
    # {#maximize_callback}); the C code gets -1 and skips the copy, then the
    # method raises the error and the plane stays resized and empty. If the
    # callback rescues the error, the C code gets 0 and the rotation completes
    # normally. The same applies to a +:pixel+ blit or stream on the plane being
    # rotated ({Visual#blit}, {Visual.blit_rgba} and similar, {Visual#stream}),
    # which would shrink the plane to the sprixel (visual.c:1127): PlaneError
    # before the C call (ICH-681). The widgets that resize the plane from C, for
    # example {Tabbed#redraw} on the content plane, are not covered and can
    # corrupt memory (ICH-735).
    #
    # Inside the callback the pile also contains the temporary plane of the
    # rotation, which notcurses destroys at the end. {Context#top},
    # {Context#bottom}, {#pile_top}, {#pile_bottom}, {#above} and {#below} skip
    # it and return the next plane (ICH-734). Its pointer taken with
    # {Notcurses::FFI} is not protected: resizing that plane, or using it after
    # the rotation, can corrupt memory.
    #
    # The wrapper recognizes it by three conditions: the wrapper does not track
    # it, its name is "copy" and its parent in C is being rotated. A tracked
    # plane, that is, one created with the wrapper or passed to
    # {#initialize Plane.new} with tracked: true, therefore stays visible even
    # with that name. A plane named "copy", created with {Notcurses::FFI} and
    # not tracked, is skipped if it is bound to the plane being rotated, or if
    # it is itself the root being rotated (in C a root is its own parent,
    # notcurses.c:631). When memory is exhausted, the name of the temporary
    # plane can be missing (notcurses.c:622) or not readable (notcurses.c:2678),
    # and in that case the methods do not skip it.
    #
    # @return [self]
    # @raise [PlaneError] if the rotation is not possible (also on the
    #   stdplane), if the plane is already being rotated, or if a resize
    #   callback touches it (the plane stays resized and empty)
    # @raise [Exception] the exception of a Ruby resize callback of a child
    # @raise [ClosedError] if the plane is closed
    def rotate_cw
      Guard.run do
        ptr = to_ptr
        rc = @context.rotate_plane!(ptr.address, "Plane#rotate_cw") do
          keeping_base_cell { rewriting_rows(ptr) { FFI.ncplane_rotate_cw(ptr) }.first }
        end
        @context.raise_callback_errors!
        Util.check!(rc, PlaneError, "ncplane_rotate_cw")
        self
      end
    end

    # Rotates the plane by 90° counterclockwise (+ncplane_rotate_ccw+), with the
    # same rules as {#rotate_cw}.
    #
    # @return [self]
    # @raise [PlaneError] if the rotation is not possible, if the plane is
    #   already being rotated or if a resize callback touches it (the plane
    #   stays resized and empty)
    # @raise [Exception] the exception of a Ruby resize callback of a child
    # @raise [ClosedError] if the plane is closed
    def rotate_ccw
      Guard.run do
        ptr = to_ptr
        rc = @context.rotate_plane!(ptr.address, "Plane#rotate_ccw") do
          keeping_base_cell { rewriting_rows(ptr) { FFI.ncplane_rotate_ccw(ptr) }.first }
        end
        @context.raise_callback_errors!
        Util.check!(rc, PlaneError, "ncplane_rotate_ccw")
        self
      end
    end

    # --- cursor ---

    # Moves the cursor of the plane (+ncplane_cursor_move_yx+). The wrapper
    # checks the position before the call: the C function of 3.0.18 changes x
    # even when it then rejects y.
    #
    # @param y [Integer, nil] row; nil = do not change it
    # @param x [Integer, nil] column; nil = do not change it
    # @return [self]
    # @raise [PlaneError] if the resulting position is outside the plane
    # @raise [TypeError, ArgumentError] if an argument is neither a C int nor
    #   nil
    # @raise [ClosedError] if the plane is closed
    def move_cursor(y, x)
      Guard.run do
        ptr = to_ptr
        cy, cx = cursor
        y = (NilClass === y) ? cy : Util.int!(y, "y")
        x = (NilClass === x) ? cx : Util.int!(x, "x")
        cursor_target!(y, x)
        Util.check!(FFI.ncplane_cursor_move_yx(ptr, y, x), PlaneError, "ncplane_cursor_move_yx(#{y}, #{x})")
        self
      end
    end

    # Moves the cursor relative to its current position
    # (+ncplane_cursor_move_rel+), with the same check as {#move_cursor}.
    #
    # @param dy [Integer] rows
    # @param dx [Integer] columns
    # @return [self]
    # @raise [PlaneError] if the final position is outside the plane
    # @raise [TypeError, ArgumentError] if an argument is not a C int
    # @raise [ClosedError] if the plane is closed
    def move_cursor_rel(dy, dx)
      Guard.run do
        ptr = to_ptr
        Util.int!(dy, "dy")
        Util.int!(dx, "dx")
        cy, cx = cursor
        cursor_target!(cy + dy, cx + dx)
        Util.check!(FFI.ncplane_cursor_move_rel(ptr, dy, dx), PlaneError, "ncplane_cursor_move_rel(#{dy}, #{dx})")
        self
      end
    end

    # Moves the cursor to (0, 0) (+ncplane_home+).
    # @return [self]
    # @raise [ClosedError] if the plane is closed
    def home
      Guard.run do
        FFI.ncplane_home(to_ptr)
        self
      end
    end

    # @return [Array(Integer, Integer)] position of the cursor [y, x] (+ncplane_cursor_yx+)
    # @raise [ClosedError] if the plane is closed
    def cursor = Guard.run { WriteState.new(to_ptr).cursor }
    alias_method :cursor_yx, :cursor

    # @return [Integer] row of the cursor (+ncplane_cursor_y+)
    # @raise [ClosedError] if the plane is closed
    def cursor_y = Guard.run { FFI.ncplane_cursor_y(to_ptr) }

    # @return [Integer] column of the cursor (+ncplane_cursor_x+)
    # @raise [ClosedError] if the plane is closed
    def cursor_x = Guard.run { FFI.ncplane_cursor_x(to_ptr) }

    # --- content ---

    # Content of the cell (y, x) (+ncplane_at_yx+). On the right half of a wide
    # glyph it returns the glyph (with the styles and channels of the left
    # half); on an empty cell, the EGC and the styles of the base cell, with the
    # channels of the cell. On the "\n" cell that notcurses 3.0.18 leaves under
    # the cursor after a newline (putstr on a plane that scrolls) it returns the
    # EGC "": the C code draws that cell as a space, not as the base cell.
    #
    # 3.0.18 bug, worked around: with the right half of a wide glyph left alone
    # in column 0 (after a resize or a partial erase) +ncplane_at_yx+ may never
    # return; the wrapper looks for the left half by itself and, in that case,
    # returns the base cell.
    #
    # On a plane with a bitmap (sixel or Kitty) it raises PlaneError, like
    # {#contents}: there +ncplane_at_yx+ returns the escape sequence of the
    # sprixel, which with Kitty the C code frees after drawing it
    # (+strdup(NULL)+, SIGSEGV). The wrapper recognizes the bitmap from the
    # private fields of the plane (see "Private fields" in the class): without
    # them, the call goes to the C code.
    #
    # @param y [Integer, nil] row; nil = row of the cursor
    # @param x [Integer, nil] column; nil = column of the cursor
    # @return [Cell]
    # @raise [ArgumentError, TypeError] if the coordinates are outside the plane
    #   or are not Integer
    # @raise [PlaneError] if the cursor is past the last column, if the plane
    #   has a bitmap or if the read fails
    # @raise [ClosedError] if the plane is closed
    def at(y: nil, x: nil)
      Guard.run do
        ptr = to_ptr
        y, x = cell_coords!(y, x, WriteState.new(ptr))
        st = internals(ptr)
        raise PlaneError, "at(#{y}, #{x}): the plane has a bitmap and notcurses does not read its cells" if st && !st[:sprite].null?

        x -= 1 while x.positive? && wide_right?(ptr, y, x)
        return base if wide_right?(ptr, y, x)

        styles = ::FFI::MemoryPointer.new(:uint16)
        channels = ::FFI::MemoryPointer.new(:uint64)
        egc = FFI.ncplane_at_yx(ptr, y, x, styles, channels)
        Util.check_ptr!(egc, PlaneError, "ncplane_at_yx(#{y}, #{x})")
        Cell.from_c(Util.take_string(egc), styles.read_uint16, channels.read_uint64)
      end
    end

    # Base cell (+ncplane_base+): the content shown where nothing has been
    # written on the plane. ncplane_base copies the EGC of the base into the
    # egcpool: if the pool is full, with notcurses 3.0.18 the wrapper reads the
    # base from the private fields of the plane, without a copy, and the read
    # still succeeds.
    #
    # @return [Cell]
    # @raise [PlaneError] only with a version of notcurses other than 3.0.18, if
    #   the egcpool of the plane (16 MiB) has no room for a copy of the EGC of
    #   the base
    # @raise [ClosedError] if the plane is closed
    def base
      Guard.run do
        ptr = to_ptr
        cell = FFI::NcCell.new
        begin
          return cell_content(ptr, cell) unless FFI.ncplane_base(ptr, cell).negative?
        ensure
          FFI.nccell_release(ptr, cell)
        end
        # ncplane_base fails only if the copy does not fit in the pool (nccell_duplicate, notcurses.c:1575-1577,
        # render.c:133-139, internal.h:909-926): the 16 bytes of the base, read all at once from the private fields, and
        # the EGC where it is (ICH-592)
        st = internals(ptr)
        raise PlaneError, "ncplane_base failed: the egcpool of the plane (16 MiB) has no room for a copy of the base" unless st

        copy = FFI::NcCell.new
        copy.to_ptr.put_bytes(0, st[:basecell].to_ptr.read_bytes(CELL_BYTES))
        cell_content(ptr, copy)
      end
    end

    # Sets the base cell (+ncplane_set_base+).
    #
    # @param egc [String] a single grapheme cluster ("" = no character)
    # @param styles [Integer, Symbol, Array<Symbol>] styles
    # @param channels [Channels, Integer] colors
    # @return [self]
    # @raise [PlaneError] if the egcpool of the plane (16 MiB) has no room for
    #   the EGC (the message names the egcpool; the base stays as it was), or if
    #   notcurses rejects the EGC
    # @raise [CellError] if notcurses splits the grapheme into more than one
    #   character (see {Cell}): the C function would keep only the first one
    # @raise [TypeError, ArgumentError] if an argument is not valid (more than
    #   one grapheme cluster, control characters, a zero-width character such as
    #   U+200B, 16 MiB or more, ...)
    # @raise [ClosedError] if the plane is closed
    def set_base(egc: " ", styles: 0, channels: 0)
      Guard.run do
        to_ptr # a closed plane raises ClosedError before the errors about the arguments (ICH-789)
        text = Cell.egc!(egc)
        mask = Util.styles_value(styles)
        chans = Util.channels_value(channels)
        ptr = to_ptr # the pointer after the conversion of the arguments (ICH-789)
        # ncplane_set_base keeps the first piece of a split grapheme, without an error (ICH-217); single_egc! splits
        # even with a full egcpool
        filled_cell!(text, single_egc!(ptr, text)) unless text.ascii_only?
        # with a full pool the C function has already written styles and channels and released the old EGC
        # (notcurses.h:754-756, internal.h:1449, 1464)
        rehearse!(ptr, text) { |copy| FFI.ncplane_set_base(copy, text, mask, chans) }
        Util.check!(FFI.ncplane_set_base(ptr, text, mask, chans), PlaneError, "ncplane_set_base")
        self
      end
    end

    # Text of the plane in a region, row by row, without row separators and
    # without the empty cells; a wide glyph appears once (like
    # +ncplane_contents+). It also skips the "\n" cell that notcurses 3.0.18
    # leaves under the cursor after a newline (see {#at}).
    #
    # 3.0.18 bug, worked around: +ncplane_contents+ leaves in the egcpool of the
    # plane a copy of every EGC of more than 4 bytes at every call (the pool
    # grows up to the limit of 16 MiB): the wrapper reads the cells one by one
    # with +ncplane_at_yx_cell+ and releases them. With a full pool that read
    # fails on the EGCs of more than 4 bytes: the wrapper reads them with
    # +ncplane_at_yx+, which does not use the pool, like {#at}.
    #
    # @param y [Integer] first row, 0...rows
    # @param x [Integer] first column, 0...columns
    # @param rows [Integer, nil] rows; nil = up to the edge
    # @param cols [Integer, nil] columns; nil = up to the edge
    # @return [String] UTF-8 text
    # @raise [ArgumentError, TypeError] if the region goes outside the plane
    # @raise [PlaneError] if the read fails (for example on a plane with a
    #   bitmap)
    # @raise [ClosedError] if the plane is closed
    def contents(y: 0, x: 0, rows: nil, cols: nil)
      Guard.run do
        ptr = to_ptr
        prows, pcols = dims
        Util.integer!(y, "y", 0...prows)
        Util.integer!(x, "x", 0...pcols)
        rows = (NilClass === rows) ? prows - y : Util.integer!(rows, "rows", 1..(prows - y))
        cols = (NilClass === cols) ? pcols - x : Util.integer!(cols, "cols", 1..(pcols - x))
        out = String.new(encoding: Encoding::BINARY)
        cell = FFI::NcCell.new
        begin
          y.upto(y + rows - 1) do |yy|
            x.upto(x + cols - 1) do |xx|
              # the cell is reused: ncplane_at_yx_cell releases the previous content first
              len = FFI.ncplane_at_yx_cell(ptr, yy, xx, cell)
              if len.negative?
                out << unpooled_egc(ptr, yy, xx)
                next
              end

              egc = FFI.nccell_extended_gcluster(ptr, cell)
              out << egc if len.positive? && egc != "\n" # the cell that ncplane_put leaves after a newline
            end
          end
        ensure
          FFI.nccell_release(ptr, cell)
        end
        out.force_encoding(Encoding::UTF_8)
      end
    end

    # Erases the whole plane (+ncplane_erase+): empty cells, cursor at (0, 0).
    # The base cell, the style and the colors of the plane stay.
    #
    # @return [self]
    # @raise [ClosedError] if the plane is closed
    def erase
      Guard.run do
        FFI.ncplane_erase(to_ptr)
        self
      end
    end

    # Erases a rectangle of cells (+ncplane_erase_region+), from the cell (y, x)
    # included, to the right and downward, cut at the edge. The cells become
    # empty again, with the default style and colors. If the region covers only
    # half of a wide glyph, the other half becomes an empty cell too.
    #
    # @param y [Integer] starting row, 0...rows
    # @param x [Integer] starting column, 0...columns
    # @param rows [Integer] rows to erase, >= 1
    # @param cols [Integer] columns to erase, >= 1
    # @return [self]
    # @raise [ArgumentError, TypeError] if an argument is not valid
    # @raise [PlaneError] if the erase fails
    # @raise [ClosedError] if the plane is closed
    def erase_region(y, x, rows, cols)
      Guard.run do
        ptr = to_ptr
        prows, pcols = dims
        Util.integer!(y, "y", 0...prows)
        Util.integer!(x, "x", 0...pcols)
        Util.integer!(rows, "rows", 1..Util::INT32.max)
        Util.integer!(cols, "cols", 1..Util::INT32.max)
        keep_glyphs_whole(ptr, y, x, [rows, prows - y].min, [cols, pcols - x].min) do
          Util.check!(FFI.ncplane_erase_region(ptr, y, x, rows, cols), PlaneError, "ncplane_erase_region")
        end
        self
      end
    end

    # Merges this plane down onto dst (+ncplane_mergedown_simple+): dst takes
    # the result of the render of the two planes at their positions (alpha, base
    # cell, ...); this plane does not change.
    #
    # 3.0.18 bugs: +ncplane_mergedown+ ignores the region that it receives, so
    # the wrapper offers only the complete merge; it also leaves the right half
    # of the wide glyphs of dst with width 0, and the wrapper rewrites those
    # glyphs (the cursor of dst does not change). To find them it reads every
    # cell of dst: on a large plane (for example 50x200) the merge costs a few
    # milliseconds instead of a fraction of one. The read (+ncplane_at_yx_cell+)
    # copies the EGC into the egcpool of dst and fails if the pool is full (16
    # MiB; only for EGCs of more than 4 bytes): the wrapper rewrites those
    # glyphs by reading the EGC with +ncplane_at_yx+, which does not use the
    # pool, with the styles and the colors of the cell. If this rewrite does not
    # succeed either, the two halves of the glyph become empty cells.
    #
    # An orphaned left half in src (a wide glyph cut by a resize) followed by a
    # glyph: notcurses would draw the whole wide glyph, over the glyph that
    # follows. During the merge the wrapper changes the half into a space with
    # the same styles and colors (afterwards src is again as it was): dst shows
    # the space and the glyph, with the colors composed as in the other cells.
    # Without the private fields the wide glyph stays whole.
    #
    # +ncplane_mergedown+ also copies every EGC of more than 4 bytes into the
    # egcpool of dst without releasing the old copies: the pool grew at every
    # merge and, at the limit of 16 MiB, the cells of dst were left empty
    # without an error. The wrapper releases the old copies, which it reads from
    # the private fields of dst under the conditions of "Private fields" in the
    # class (otherwise the pool grows as before). During the merge the old
    # copies and the new ones are in the pool together: if the new ones do not
    # fit (more than about 8 MiB of EGCs in dst), the wrapper undoes the merge
    # and raises PlaneError. These checks roughly double the cost: on a 50x200
    # plane the merge goes from about 5 to about 11 ms, and the search for the
    # orphaned left halves of src brings it to about 15 ms.
    #
    # A +trap+ handler must not change dst or src during merge_down (notcurses
    # is not reentrant). The wrapper reads dst again before it releases or
    # restores anything, but this narrows the windows, it does not close them: a
    # trap also runs on return from the C methods. The merge can be left half
    # done (old copies in the pool, PlaneError even with room in the pool) and
    # the process can crash.
    #
    # If dst has scrolled, its rows stay in the visible order (see
    # "Rows after a scroll" in the class).
    #
    # @param dst [Plane] destination plane, of the same pile
    # @return [self]
    # @raise [PlaneError] if dst is the plane itself or is in another pile, if
    #   the merge fails (for example with a bitmap), or if the egcpool of dst
    #   has no room to copy its EGCs (dst does not change; if a trap handler has
    #   changed dst during the merge, some cells are left empty)
    # @raise [TypeError] if dst is not a Plane
    # @raise [ClosedError] if one of the planes is closed
    def merge_down(dst)
      Guard.run do
        ptr = to_ptr
        target = same_context_plane!(dst, "dst")
        raise PlaneError, "merge_down: dst is the plane itself" if target.address == ptr.address
        raise PlaneError, "merge_down: dst is in another pile" unless FFI.ncpile_top(ptr).address == FFI.ncpile_top(target).address

        # an asynchronous exception between the release and the restore would leave cells with EGCs already released;
        # the trap handlers run anyway: the checks of release_unused! and undo_merge! read dst again before they touch
        # it
        lost = Thread.handle_interrupt(Object => :never) do
          old = (st = internals(target)) && fb_bytes(st)
          top = st && st[:logrow]
          blanked = blank_orphan_lefts!(ptr)
          begin
            Util.check!(FFI.ncplane_mergedown_simple(ptr, target), PlaneError, "ncplane_mergedown_simple")
            # the C function has written the new framebuffer from row 0, in the visible order, and has left logrow as it
            # was (render.c:596-603) (ICH-214); the C function fails only before it changes the framebuffer
            # (render.c:521-590)
            st[:logrow] = 0 if st
          ensure
            blanked.each { |cell, bytes| cell.write_bytes(bytes) }
          end
          # the C function has copied every EGC into the new framebuffer and has freed the old one without releasing its
          # EGCs (ICH-482)
          st = old && internals(target)
          fresh = st && fb_bytes(st)
          if fresh && lost_egc?(fresh, st[:lenx])
            if undo_merge!(target, st, old, fresh)
              st[:logrow] = top # the previous framebuffer comes back with its own top row
              :undone
            else
              :lost
            end
          else
            release_unused!(target, pooled(old)) if fresh
            nil
          end
        end
        raise PlaneError, "merge_down: the egcpool of dst has no room to copy its EGCs (dst has not changed)" if lost == :undone

        restore_wide_glyphs!(target)
        # new wide glyphs that did not go through the writes: a C resize can cut them at a size already checked
        @context.tracked_plane(target.address)&.cut_glyphs_cols = nil
        raise PlaneError, "merge_down: the egcpool of dst has no room to copy its EGCs (the cells of dst are empty)" if lost
        self
      end
    end

    # Converts the colors of the cells to grayscale (+ncplane_greyscale+).
    # Default and palette colors become explicit RGB (a default color becomes
    # black); the base cell and the colors of the plane do not change.
    #
    # @return [self]
    # @raise [ClosedError] if the plane is closed
    def greyscale
      Guard.run do
        FFI.ncplane_greyscale(to_ptr)
        self
      end
    end

    # --- images ---

    # Converts a region of the plane into RGBA pixels (+ncplane_as_rgba+),
    # reading each cell as a glyph of the blitter: each cell must contain a
    # space or a block of the blitter (another character, or a cell never
    # written when the base cell is empty, makes the conversion fail). The cells
    # whose alpha is not opaque give transparent pixels (0). Without arguments
    # it converts the whole plane; the rules of the region are those of
    # {Visual.from_plane}.
    #
    # @param blitter [Symbol, Integer] blitter used for the read (not :pixel or
    #   :default; :four_by_one and :eight_by_one, only for plots, raise
    #   ArgumentError)
    # @param y [Integer, nil] starting row, >= 0; nil = row of the cursor
    # @param x [Integer, nil] starting column, >= 0; nil = column of the cursor
    # @param rows [Integer, nil] rows, >= 1; nil = up to the edge
    # @param cols [Integer, nil] columns, >= 1; nil = up to the edge
    # @return [Array(String, Integer, Integer)] [RGBA pixels (BINARY, 4 bytes
    #   per pixel, row by row), height in pixels, width in pixels]
    # @raise [PlaneError] if the conversion fails
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if the plane is closed
    def as_rgba(blitter, y: 0, x: 0, rows: nil, cols: nil)
      Guard.run do
        ptr = to_ptr
        blit = Util.image_blitter_value(blitter)
        if [FFI::NCBLIT_PIXEL, FFI::NCBLIT_DEFAULT].include?(blit)
          raise ArgumentError, "as_rgba: the :pixel and :default blitters are not allowed"
        end

        begy, begx, leny, lenx = Util.c_region(y, x, rows, cols)
        pxy = ::FFI::MemoryPointer.new(:uint)
        pxx = ::FFI::MemoryPointer.new(:uint)
        buf = FFI.ncplane_as_rgba(ptr, blit, begy, begx, leny, lenx, pxy, pxx)
        Util.check_ptr!(buf, PlaneError, "ncplane_as_rgba")
        begin
          height = pxy.read_uint
          width = pxx.read_uint
          [buf.read_bytes(height * width * 4), height, width]
        ensure
          Util.free(buf)
        end
      end
    end

    # Draws a QR code from (0, 0) of the plane (+ncplane_qrcode+), in an area of
    # at most rows x cols cells. The cursor must be at (0, 0).
    #
    # A build of notcurses without qrcodegen (for example the one of Arch Linux)
    # has only a stub that fails: in that case a call that passes the checks of
    # the arguments and of the cursor always raises PlaneError.
    #
    # Wide glyphs (ICH-488): the C function draws the code with the :half
    # blitter, which writes each cell on its own, and on one half of a wide
    # glyph it would leave the other half orphaned. The wrapper clears the other
    # half, which becomes an empty cell, like {Visual.blit_rgba}. The check
    # reads the wide glyphs in the rows x cols cells from (0, 0): the cost is
    # proportional to that area.
    #
    # Cursor (ICH-542): the C function of 3.0.18 uses the position of the cursor
    # as an index into its own pixel buffer (fill.c:612-616). With the cursor
    # away from (0, 0) it writes past the buffer and corrupts the heap, and it
    # still draws the code from (0, 0) of the plane (fill.c:625-629). The
    # wrapper raises ArgumentError before the C call. Move the cursor to (0, 0)
    # before the call; for a code in another position, draw it on a child plane
    # ({#create_child} with y: and x:).
    #
    # @param data [String] bytes to encode, not empty
    # @param rows [Integer] available rows, >= 1
    # @param cols [Integer] available columns, >= 1
    # @return [Array(Integer, Integer, Integer)] [version of the QR code, rows
    #   and columns used]
    # @raise [PlaneError] if the code does not fit in the area, or without
    #   qrcodegen
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ArgumentError] if the cursor is not at (0, 0)
    # @raise [ClosedError] if the plane is closed
    def qrcode(data, rows:, cols:)
      Guard.run do
        to_ptr # a closed plane raises ClosedError before the errors about the arguments (ICH-789)
        raise TypeError, "data must be String, not #{Util.class_name(data)}" unless String === data

        # core copy: empty?, b and bytesize are not methods of a String subclass (ICH-789)
        copy = String.new(data)
        raise ArgumentError, "data cannot be empty" if copy.empty?

        ymax = ::FFI::MemoryPointer.new(:uint)
        xmax = ::FFI::MemoryPointer.new(:uint)
        ymax.write_uint(Util.integer!(rows, "rows", 1..Util::INT32.max))
        xmax.write_uint(Util.integer!(cols, "cols", 1..Util::INT32.max))
        bytes = copy.b
        size = bytes.bytesize
        buf = ::FFI::MemoryPointer.new(:uchar, size)
        buf.put_bytes(0, bytes)
        # the C function indexes its own buffer of square x square pixels with the cursor (fill.c:612-616): away from
        # (0, 0) it writes (y * square + x) * 4 bytes past the buffer. The pointer is read again after the core copy of
        # the data (ICH-789): from here to the C call no other user code runs
        ptr = to_ptr
        cy, cx = WriteState.new(ptr).cursor
        unless cy.zero? && cx.zero?
          raise ArgumentError, "cursor at (#{cy}, #{cx}): qrcode draws only with the cursor at (0, 0). " \
                               "Use move_cursor(0, 0), or a child plane for a code in another position"
        end
        # the C function draws the code from (0, 0) (fill.c:625-629), in at most rows x cols cells; the code can be
        # smaller: the check also covers the inside
        version = keeping_glyphs_whole(0, 0, rows, cols, all: true) do
          FFI.ncplane_qrcode(ptr, ymax, xmax, buf, size)
        end
        Util.check!(version, PlaneError, "ncplane_qrcode (notcurses built without qrcodegen?)")
        [version, ymax.read_uint, xmax.read_uint]
      end
    end

    # --- text ---

    # Writes a text from the cursor, or from (y, x), with the style and the
    # colors of the plane (+ncplane_putstr_yx+, +ncplane_putstr+,
    # +ncplane_putstr_stained+). The cursor moves past the text. On planes that
    # scroll the text wraps and "\n" goes to the next row (on the stdplane each
    # wrap or newline also runs a render, which releases the GVL if no other
    # Ruby thread is computing: see release_gvl: of {Context#initialize}; for
    # what the terminal shows, see {#scrolling=}); with autogrow the plane grows.
    #
    # Asynchronous exceptions (Thread#raise, Thread#kill, Timeout, Ctrl-C): the
    # C code writes one EGC per call, and the exception can arrive between two
    # EGCs; the text stays written up to there, with the cursor after the last
    # EGC written. On the scrolling stdplane, during the render without the GVL
    # of a wrap or newline, the exception arrives as soon as that call returns,
    # right after the EGC that goes to the next row, and the whole frame reaches
    # the terminal. To write the whole text before the exception:
    # Thread.handle_interrupt(Object => :never) { plane.putstr(text) } (on Ruby
    # 3.1-3.3 the Interrupt of a signal is not deferred).
    #
    # The wrapper checks the text before the call, so that the plane is not left
    # half written:
    # - on a plane that neither scrolls nor grows the text must fit in the row,
    #   from the starting column;
    # - with x: or align: the first character must fit in the row (on a plane
    #   that scrolls the C function of 3.0.18 would write outside the row);
    # - TABs are rejected: with a TAB in the last column the C function writes
    #   outside the row (expand them first, for example with String#gsub);
    # - characters are rejected if notcurses writes them as a zero-width EGC
    #   (U+200B, an isolated combining mark, the keycap U+20E3 of "1️⃣",
    #   separate Hangul vowels, the final consonant of a decomposed Hangul
    #   syllable, which String#unicode_normalize(:nfc) composes, the Hangul
    #   fillers U+3164 and U+FFA0): when it writes them in the row, the C
    #   function puts them in a cell of their own, which {Notcurses.strwidth}
    #   does not count; with the cursor at the end of the row it rejects them
    #   after it has written the text before them; U+2028 and U+2029 are
    #   rejected too (the C function truncates them to one byte). The check
    #   makes the C code split the pieces that the write passes to it, which
    #   follow the grapheme clusters of Ruby: a grapheme of more than 4 bytes
    #   goes to C on its own. So the same text can have a different outcome
    #   between versions of Ruby: "a\u0897\u0300" is written on Ruby 4.0, where
    #   it is a single grapheme, and is rejected on Ruby 3.1-3.4, which do not
    #   know U+0897 and detach it from the "a";
    # - a lone regional indicator is rejected: notcurses counts it as 1 column
    #   wide, Ghostty 1.4 and Kitty 0.51 draw it 2 columns wide, and the text
    #   after it shifts on the screen. A flag (two indicators) is written in two
    #   cells of width 1: Ghostty and Kitty draw it 2 columns wide, a terminal
    #   that does not group the graphemes (libghostty-vt without mode 2027)
    #   draws it 4 columns wide.
    #
    # Kitty 0.51 draws an Indic conjunct ("क्ष") 1 column wide, but notcurses
    # and Ghostty 1.4 count it as 2 columns wide: on Kitty the text after it
    # shifts to the left and a later write leaves remnants. The wrapper does not
    # change the text: on Kitty, write the text returned by
    # {Notcurses.break_conjuncts}.
    #
    # A Prepend character, such as U+0600 (the Arabic number sign), goes in the
    # same cell as the character that follows it, 1 column wide, as Kitty 0.51
    # draws it: "\u0600123" takes 3 columns. Ghostty draws the Prepend in a
    # column of its own: there the text after it shifts one column to the right,
    # and a later write leaves remnants. If the character that follows is 2
    # columns wide ("\u0600漢") the text after it shifts on both terminals.
    # Measured on 2026-12-26.
    #
    # 3.0.18 bugs, worked around:
    # - after a ZWJ (U+200D), a Prepend character or a leading Hangul jamo
    #   (U+1100-115F, U+A960-A97C) the C function joins the whole rest of the
    #   text to the same character; the wrapper splits the text after each
    #   grapheme cluster that has one of them;
    # - after a full row the cursor stays past the last column, and there the C
    #   function runs "\n" as two newlines (notcurses.c:1891 and 1906), which
    #   leaves an empty row; the wrapper first moves the cursor to the last
    #   column, so that "\n" always goes to the next row;
    # - when the terminal gets narrower, or only changes its rows after a full
    #   row, the resize of the stdplane moves to the last column a cursor that is
    #   no longer in the row, and the text would cover the last character. On a
    #   scrolling stdplane every render leaves that cursor past the end of the
    #   row, and the text goes to the next row (only with notcurses 3.0.18). The
    #   methods that need a cell at the cursor, such as {#hline} without x:, then
    #   raise PlaneError, as after a full row;
    # - the egcpool of the plane, which has the EGCs of more than 4 bytes, does
    #   not grow enough for an EGC of 8 MiB or more if it already has others;
    #   the wrapper first takes it to the maximum of 16 MiB, where it stays
    #   until {#erase}, and the pool of the frames on the screen too, until the
    #   context closes (only with notcurses 3.0.18).
    #
    # @param text [String] UTF-8 text without control characters, except "\n" on
    #   planes that scroll
    # @param y [Integer, nil] row; nil = row of the cursor
    # @param x [Integer, nil] column; nil = column of the cursor
    # @param align [Symbol, nil] :left, :center or :right: aligns the text in
    #   the row, instead of x: (without "\n")
    # @param stained [Boolean] true = each character takes the style and the
    #   colors of the cell that it replaces (without "\n"; the text must fit in
    #   the row)
    # @return [Integer] columns written ("\n" counts as 1)
    # @raise [ArgumentError, TypeError] if an argument is not valid (rejected
    #   characters, coordinates outside the plane, x: together with align:), or
    #   if notcurses would load a piece of the text as a character of 16 MiB or
    #   more, which does not fit in the egcpool of any plane (before writing; a
    #   longer text in shorter pieces is written)
    # @raise [PlaneError] if the text does not fit in the plane, if the egcpool
    #   of the plane (16 MiB) has no room for an EGC of more than 4 bytes of the
    #   text (the C function writes the EGCs before it and stops there; the
    #   glyph where it stops and the cursor stay as they were; the message names
    #   the egcpool and the EGC), or if notcurses rejects the write (for example
    #   on a plane with a bitmap)
    # @raise [RenderError] on a scrolling stdplane, if the render that brings it
    #   to the size of the terminal before the write fails
    # @raise [TerminalTooSmallError] on a scrolling stdplane, if the terminal is
    #   smaller than the margins of the context
    # @raise [Exception] the exception of a Ruby resize callback (growth with
    #   autogrow, render of the scrolling stdplane)
    # @raise [ClosedError] if the plane is closed
    def putstr(text, y: nil, x: nil, align: nil, stained: false)
      Guard.run do
        ptr = to_ptr
        str, graphemes, columns = output_text!(ptr, text, "text")
        raise ArgumentError, "putstr: use x: or align:, not both" if x && align

        Util.bool!(stained, "stained")
        return 0 if str.empty?

        state = WriteState.new(ptr)
        plan = text_plan(str, graphemes, columns, state.cols)
        write_text!(ptr, str, plan, state, y: y, x: x, align: align, stained: stained)
      end
    end

    # Writes a text formatted with Kernel#format (the C printf cannot be called
    # from Ruby: no C formats and no va_list). Same checks as {#putstr}.
    #
    # @param fmt [String] format of Kernel#format
    # @param args [Array] arguments of the format
    # @param y [Integer, nil] row; nil = row of the cursor
    # @param x [Integer, nil] column; nil = column of the cursor
    # @param align [Symbol, nil] :left, :center or :right, instead of x:
    # @param stained [Boolean] as in {#putstr}
    # @return [Integer] columns written
    # @raise [ArgumentError, TypeError] if the format or an argument is not
    #   valid
    # @raise [PlaneError, RenderError, TerminalTooSmallError] as in {#putstr}
    # @raise [ClosedError] if the plane is closed
    def printf(fmt, *args, y: nil, x: nil, align: nil, stained: false)
      putstr(Kernel.format(fmt, *args), y: y, x: x, align: align, stained: stained)
    end

    # Writes a single character (grapheme cluster) at the cursor, or at (y, x),
    # with the style and the colors of the plane (+ncplane_putegc_yx+,
    # +ncplane_putegc_stained+). Same checks as {#putstr}; to go to the next row
    # use putstr("\n"). On the scrolling stdplane the automatic wrap releases
    # the GVL as in {#putstr}.
    #
    # @param egc [String, Integer] a grapheme cluster, or a Unicode codepoint
    # @param y [Integer, nil] row; nil = row of the cursor
    # @param x [Integer, nil] column; nil = column of the cursor
    # @param stained [Boolean] true = takes the style and the colors of the cell
    #   that it replaces
    # @return [Integer] columns written
    # @raise [ArgumentError, TypeError, RangeError] if egc is not a single
    #   printable grapheme cluster, if it takes 16 MiB or more (it does not fit
    #   in the egcpool of any plane), or if the coordinates are outside the
    #   plane
    # @raise [CellError] if notcurses splits the grapheme into more than one
    #   character (for example a flag)
    # @raise [PlaneError] if the character does not fit in the plane, if the
    #   egcpool of the plane (16 MiB) has no room for the EGC (the plane does
    #   not change), or if notcurses rejects the write
    # @raise [RenderError] on a stdplane that scrolls the terminal too (see
    #   {#scrolling=}), if the render before the scroll fails
    # @raise [TerminalTooSmallError] on a scrolling stdplane, if the terminal is
    #   smaller than the margins of the context
    # @raise [Exception] the exception of a Ruby resize callback
    # @raise [ClosedError] if the plane is closed
    def putegc(egc, y: nil, x: nil, stained: false)
      Guard.run do
        ptr = to_ptr
        text, cols = egc_to_write!(ptr, egc, stained)
        state = WriteState.new(ptr)
        ty, tx = text_target!(text, cols, state, y: y, x: x, align: nil, stained: stained) { cols }
        rc = with_glyph_kept(ptr, text, ty, tx, state, width: cols, single: true) do
          if stained then FFI.ncplane_putegc_stained(ptr, text, nil)
          elsif egc_line_break?(text, tx, state, cols)
            # without the GVL another thread can change the user String: the C code reads a copy of it
            egc_break_call(ptr, text, ty, tx, width: cols) do |free|
              free ? FFI.ncplane_putegc_yx_nogvl(ptr, ty, tx, text.dup, nil) : FFI.ncplane_putegc_yx(ptr, ty, tx, text, nil)
            end
          else
            FFI.ncplane_putegc_yx(ptr, ty, tx, text, nil)
          end
        end
        @context.raise_callback_errors!
        raise PlaneError, "ncplane_putegc_yx(#{Util.egc_label(text)}) failed (#{rc})#{egcpool_hint(ptr, text)}" if rc.negative?

        rc
      end
    end

    # Writes a cell at the cursor, or at (y, x), with the style and the colors
    # of the cell (+ncplane_putc_yx+). An empty cell ("") leaves a transparent
    # cell. Same position checks as {#putstr}. On the scrolling stdplane the
    # automatic wrap releases the GVL as in {#putstr}.
    #
    # @param cell [Cell]
    # @param y [Integer, nil] row; nil = row of the cursor
    # @param x [Integer, nil] column; nil = column of the cursor
    # @return [Integer] columns taken (1 for an empty cell)
    # @raise [TypeError] if cell is not a Cell
    # @raise [ArgumentError] if the EGC of the cell is 0 columns wide and not ""
    #   (a zero-width character, also in a Cell read with {#at}; this check comes
    #   before those of the position), or if the coordinates are outside the
    #   plane
    # @raise [CellError] if notcurses does not accept the EGC of the cell
    # @raise [PlaneError] if the cell does not fit in the plane, if the egcpool
    #   of the plane (16 MiB) has no room for the EGC (a write with a Cell also
    #   keeps a temporary copy of it in the pool, so an EGC of 8 MiB or more
    #   never fits; the plane stays as it was, the message names the egcpool),
    #   or if notcurses rejects the write
    # @raise [RenderError] on a stdplane that scrolls the terminal too (see
    #   {#scrolling=}), if the render before the scroll fails
    # @raise [TerminalTooSmallError] on a scrolling stdplane, if the terminal is
    #   smaller than the margins of the context
    # @raise [Exception] the exception of a Ruby resize callback
    # @raise [ClosedError] if the plane is closed
    def putc(cell, y: nil, x: nil)
      Guard.run do
        to_ptr # a closed plane raises ClosedError before the errors about cell (ICH-789)
        # Cell === and not is_a?, and a user Cell becomes an exact core Cell before the pointer is read (ICH-789)
        cell = Cell.own!(cell)
        filled_cell!(cell.egc, cell.width)
        ptr = to_ptr

        cols = [cell.width, 1].max
        state = WriteState.new(ptr)
        ty, tx = text_target!(cell.egc, cols, state, y: y, x: x, align: nil, stained: false) { cols }
        rc = with_nccell(ptr, cell) do |nc|
          rehearse!(ptr, cell.egc, state: state) { |copy| FFI.ncplane_putc_yx(copy, ty, tx, nc) } if cell.egc.bytesize > 4
          if egc_line_break?(cell.egc, tx, state, cols)
            egc_break_call(ptr, cell.egc, ty, tx, width: cols) do |free|
              free ? FFI.ncplane_putc_yx_nogvl(ptr, ty, tx, nc) : FFI.ncplane_putc_yx(ptr, ty, tx, nc)
            end
          else
            FFI.ncplane_putc_yx(ptr, ty, tx, nc)
          end
        end
        @context.raise_callback_errors!
        Util.check!(rc, PlaneError, "ncplane_putc_yx(#{Util.egc_label(cell.egc)})")
      end
    end

    # Writes a text wrapped at the words, one row of the plane after the other,
    # from row y. Each row is aligned in the whole width of the plane; "\n" ends
    # a paragraph; the spaces between the words are reduced to one; a word wider
    # than the plane wraps where needed. On planes that scroll the text makes
    # the plane scroll (with autogrow the plane grows; on the stdplane the
    # scroll releases the GVL like the newline of {#putstr}); on the others it
    # must fit in the remaining rows. An asynchronous exception during the
    # scroll arrives after the scroll and before the row: see {#putstr}. All the
    # checks of the text happen before the first write: a text that the wrapper
    # rejects leaves no written rows. The text wraps to the width that the plane
    # has at the time of the call: a row wider than that width is rejected even
    # if a resize callback would widen the plane during the write. On a
    # scrolling stdplane a text of more than one row first brings the stdplane
    # to the size of the terminal, without writing to the terminal, and wraps to
    # that width: the checks of the text come first, and are repeated if the
    # width changes. If the terminal changes size during the write, the render
    # of a scroll resizes the stdplane in the middle of the text: some rows can
    # be lost or end up out of order (notcurses 3.0.18 bug, see the class).
    #
    # Written in Ruby on top of {#putstr}: +ncplane_puttext+ of 3.0.18 can go
    # into an infinite loop (words with wide characters on planes that scroll),
    # returns an error even after a complete write, aligns to the right leaving
    # the last column empty and starts from the column of the cursor.
    #
    # @param text [String] text, with the rules of {#putstr} ("\n" is allowed
    #   also on planes that do not scroll)
    # @param y [Integer, nil] first row; nil = row of the cursor
    # @param align [Symbol] :left, :center or :right
    # @return [Integer] columns written
    # @raise [ArgumentError, TypeError] if an argument is not valid, or if
    #   notcurses would load a piece of a row as a character of 16 MiB or more
    #   (before writing any row)
    # @raise [PlaneError] if the text does not fit in the plane (before
    #   writing), or if the egcpool of the plane (16 MiB) has no room for an EGC
    #   of more than 4 bytes of the text (the rows and the EGCs before it stay
    #   written, the glyph where notcurses stops stays as it was; the message
    #   names the egcpool)
    # @raise [RenderError] on a scrolling stdplane, if the render that brings it
    #   to the size of the terminal before the write fails
    # @raise [TerminalTooSmallError] on a scrolling stdplane, if the text takes
    #   more than one row and the terminal is smaller than the margins of the
    #   context (before writing)
    # @raise [Exception] the exception of a Ruby resize callback
    # @raise [ClosedError] if the plane is closed
    def puttext(text, y: nil, align: :left)
      Guard.run do
        ptr = to_ptr
        # the pieces of width 0 are searched for in the rows, which the write passes to the C code: wrap_lines removes
        # the space where it wraps, and a mark that was joined to that space in the text starts the row on its own
        str, graphemes, = output_text!(ptr, text, "text", measure: false)
        raise ArgumentError, "align = #{Util.shown(align)} is not valid: use :left, :center or :right" unless TEXT_ALIGNS.include?(align)

        state = WriteState.new(ptr)
        rows, cols = state.dims
        row = (NilClass === y) ? state.cursor[0] : Util.integer!(y, "y", 0...rows)
        lines, plans = puttext_rows!(ptr, str, graphemes, cols)
        unless row + lines.size <= rows || state.scrolling?
          raise PlaneError, "puttext: the text takes #{lines.size} rows, but from row #{row} only #{rows - row} are left"
        end

        # more than one row can make the stdplane scroll, and the scroll runs a render: if the terminal has changed, the
        # C code would resize the stdplane in the middle of the text, with the rows out of order (logrow,
        # notcurses.c:1780). The render comes first, as for a "\n" in putstr, but after the checks: a rejected text does
        # not call the resize callbacks. If the width changes, the text is wrapped and checked again
        sync_scrolling_stdplane!(ptr, state) { lines.size > 1 }
        lines, plans = puttext_rows!(ptr, str, graphemes, state.cols) unless state.cols == cols
        written = 0
        lines.zip(plans) do |line, plan|
          if row >= state.rows
            # not scrollup: nested in the Guard.run of puttext it would always hold the GVL (ICH-611)
            scroll_lines!(ptr, 1, scrolling_stdplane?(state) && line_release?)
            state.forget!
            row = state.rows - 1
          end
          if plan
            written += write_text!(ptr, line, plan, state, y: row, x: nil, align: align, stained: false)
            state.fixed? ? state.forget_cursor! : state.forget!
          end
          row += 1
        end
        written
      end
    end

    # Checks a text with the rules of {#putstr}, without writing it.
    # Notcurses::UI uses it to reject the text of a component at creation: Ruby
    # alone does not see the rules that depend on notcurses (for example the
    # keycap "1️⃣", which notcurses 3.0.18 splits with a piece of width 0)
    # (ICH-232).
    # @api private
    # @param text [String] text
    # @param name [String] name used in the error message
    # @return [String] the text, UTF-8
    # @raise [ArgumentError, TypeError] if {#putstr} would reject the text
    #   (rejected characters, or a piece that notcurses would load as a
    #   character of 16 MiB or more, which never fits in the egcpool); the room
    #   in the egcpool of the plane is not checked
    # @raise [ClosedError] if the plane is closed
    def check_text!(text, name) = Guard.run {
      ptr = to_ptr # a closed plane raises ClosedError before the errors about the arguments (ICH-789)
      # core copy of the name: the messages do not call to_s of a String subclass (ICH-789)
      output_text!(ptr, text, Util.string!(name, "name")).first
    }

    # --- style and colors of the output ---

    # @return [Array<Symbol>] styles of the next writes (+ncplane_styles+)
    # @raise [ClosedError] if the plane is closed
    def styles = Guard.run { Util.styles_symbols(FFI.ncplane_styles(to_ptr)) }

    # Sets the styles of the next writes (+ncplane_set_styles+). The terminal
    # may not support all of them (see {Context#supported_styles}).
    #
    # @param styles [Integer, Symbol, Array<Symbol>]
    # @raise [TypeError, ArgumentError] if a style is not valid
    # @raise [ClosedError] if the plane is closed
    def styles=(styles)
      Guard.run do
        to_ptr # a closed plane raises ClosedError before the errors about the arguments (ICH-789)
        mask = Util.styles_value(styles)
        FFI.ncplane_set_styles(to_ptr, mask)
      end
    end

    # Turns some styles on, leaving the others as they are
    # (+ncplane_on_styles+).
    #
    # @param styles [Array<Integer, Symbol, Array<Symbol>>]
    # @return [self]
    # @raise [TypeError, ArgumentError] if a style is not valid
    # @raise [ClosedError] if the plane is closed
    def on_styles(*styles)
      Guard.run do
        to_ptr # a closed plane raises ClosedError before the errors about the arguments (ICH-789)
        mask = Util.styles_mask(styles)
        FFI.ncplane_on_styles(to_ptr, mask)
        self
      end
    end

    # Turns some styles off (+ncplane_off_styles+).
    #
    # @param styles [Array<Integer, Symbol, Array<Symbol>>]
    # @return [self]
    # @raise [TypeError, ArgumentError] if a style is not valid
    # @raise [ClosedError] if the plane is closed
    def off_styles(*styles)
      Guard.run do
        to_ptr # a closed plane raises ClosedError before the errors about the arguments (ICH-789)
        mask = Util.styles_mask(styles)
        FFI.ncplane_off_styles(to_ptr, mask)
        self
      end
    end

    # @return [Channels] colors of the next writes (+ncplane_channels+)
    # @raise [ClosedError] if the plane is closed
    def channels = Guard.run { Channels.new(value: FFI.ncplane_channels(to_ptr)) }

    # Sets the colors of the next writes (+ncplane_set_channels+).
    #
    # @param channels [Channels, Integer]
    # @raise [ArgumentError] if the background has alpha :highcontrast (not
    #   allowed by notcurses)
    # @raise [TypeError] if channels is not Channels or Integer
    # @raise [ClosedError] if the plane is closed
    def channels=(channels)
      Guard.run do
        FFI.ncplane_set_channels(to_ptr, Util.plane_channels_value(channels))
      end
    end

    # @return [Channel] foreground color (+ncplane_fchannel+)
    # @raise [ClosedError] if the plane is closed
    def fchannel = Guard.run { Channel.new(value: FFI.ncplane_fchannel(to_ptr)) }

    # @return [Channel] background color (+ncplane_bchannel+)
    # @raise [ClosedError] if the plane is closed
    def bchannel = Guard.run { Channel.new(value: FFI.ncplane_bchannel(to_ptr)) }

    # Sets the foreground color (+ncplane_set_fchannel+).
    # @param channel [Channel, Integer]
    # @raise [TypeError, ArgumentError] if channel is not valid
    # @raise [ClosedError] if the plane is closed
    def fchannel=(channel)
      Guard.run do
        FFI.ncplane_set_fchannel(to_ptr, Util.channel_value(channel))
      end
    end

    # Sets the background color (+ncplane_set_bchannel+).
    # @param channel [Channel, Integer]
    # @raise [ArgumentError] if channel has alpha :highcontrast
    # @raise [TypeError] if channel is not Channel or Integer
    # @raise [ClosedError] if the plane is closed
    def bchannel=(channel)
      Guard.run do
        value = Util.channel_value(channel)
        raise ArgumentError, "alpha :highcontrast is not allowed for the background" if Channel.new(value: value).alpha == :highcontrast

        FFI.ncplane_set_bchannel(to_ptr, value)
      end
    end

    # RGB components of the foreground (+ncplane_fg_rgb8+). They make sense only
    # with an RGB color: with a palette color the blue is the index, with the
    # default color the old RGB bits remain.
    # @return [Array(Integer, Integer, Integer)] [r, g, b]
    # @raise [ClosedError] if the plane is closed
    def fg_rgb = Guard.run { rgb8_of { |r, g, b| FFI.ncplane_fg_rgb8(to_ptr, r, g, b) } }

    # RGB components of the background (+ncplane_bg_rgb8+), like {#fg_rgb}.
    # @return [Array(Integer, Integer, Integer)] [r, g, b]
    # @raise [ClosedError] if the plane is closed
    def bg_rgb = Guard.run { rgb8_of { |r, g, b| FFI.ncplane_bg_rgb8(to_ptr, r, g, b) } }

    # RGB color of the foreground as 0xRRGGBB (+ncplane_fg_rgb+), with the
    # limits of {#fg_rgb}.
    # @return [Integer]
    # @raise [ClosedError] if the plane is closed
    def fg_rgb24 = Guard.run { FFI.ncplane_fg_rgb(to_ptr) }

    # RGB color of the background as 0xRRGGBB (+ncplane_bg_rgb+), with the
    # limits of {#fg_rgb}.
    # @return [Integer]
    # @raise [ClosedError] if the plane is closed
    def bg_rgb24 = Guard.run { FFI.ncplane_bg_rgb(to_ptr) }

    # @return [Symbol] alpha of the foreground (+ncplane_fg_alpha+): :opaque,
    #   :blend, :transparent or :highcontrast
    # @raise [ClosedError] if the plane is closed
    def fg_alpha = Guard.run { Util.alpha_symbol(FFI.ncplane_fg_alpha(to_ptr)) }

    # @return [Symbol] alpha of the background (+ncplane_bg_alpha+)
    # @raise [ClosedError] if the plane is closed
    def bg_alpha = Guard.run { Util.alpha_symbol(FFI.ncplane_bg_alpha(to_ptr)) }

    # @return [Boolean] true if the foreground uses the default color of the
    #   terminal (+ncplane_fg_default_p+)
    # @raise [ClosedError] if the plane is closed
    def fg_default? = Guard.run { FFI.ncplane_fg_default_p(to_ptr) }

    # @return [Boolean] true if the background uses the default color of the
    #   terminal (+ncplane_bg_default_p+)
    # @raise [ClosedError] if the plane is closed
    def bg_default? = Guard.run { FFI.ncplane_bg_default_p(to_ptr) }

    # RGB foreground (+ncplane_set_fg_rgb8+). The alpha does not change.
    #
    # @param r [Integer] red, 0..255
    # @param g [Integer] green, 0..255
    # @param b [Integer] blue, 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] if a component is not an Integer in
    #   0..255
    # @raise [ClosedError] if the plane is closed
    def set_fg_rgb(r, g, b)
      Guard.run do
        rc = FFI.ncplane_set_fg_rgb8(to_ptr, Util.uint8!(r, "r"), Util.uint8!(g, "g"), Util.uint8!(b, "b"))
        Util.check!(rc, PlaneError, "ncplane_set_fg_rgb8")
        self
      end
    end

    # RGB background (+ncplane_set_bg_rgb8+). The alpha does not change.
    #
    # @param r [Integer] red, 0..255
    # @param g [Integer] green, 0..255
    # @param b [Integer] blue, 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] if a component is not an Integer in
    #   0..255
    # @raise [ClosedError] if the plane is closed
    def set_bg_rgb(r, g, b)
      Guard.run do
        rc = FFI.ncplane_set_bg_rgb8(to_ptr, Util.uint8!(r, "r"), Util.uint8!(g, "g"), Util.uint8!(b, "b"))
        Util.check!(rc, PlaneError, "ncplane_set_bg_rgb8")
        self
      end
    end

    # RGB foreground with the components clipped to 0..255
    # (+ncplane_set_fg_rgb8_clipped+): -5 becomes 0, 300 becomes 255.
    #
    # @param r [Integer] red, C int
    # @param g [Integer] green, C int
    # @param b [Integer] blue, C int
    # @return [self]
    # @raise [TypeError, ArgumentError] if a component is not a C int
    # @raise [ClosedError] if the plane is closed
    def set_fg_rgb_clipped(r, g, b)
      Guard.run do
        FFI.ncplane_set_fg_rgb8_clipped(to_ptr, Util.int!(r, "r"), Util.int!(g, "g"), Util.int!(b, "b"))
        self
      end
    end

    # RGB background with the components clipped to 0..255
    # (+ncplane_set_bg_rgb8_clipped+), like {#set_fg_rgb_clipped}.
    #
    # @param r [Integer] red, C int
    # @param g [Integer] green, C int
    # @param b [Integer] blue, C int
    # @return [self]
    # @raise [TypeError, ArgumentError] if a component is not a C int
    # @raise [ClosedError] if the plane is closed
    def set_bg_rgb_clipped(r, g, b)
      Guard.run do
        FFI.ncplane_set_bg_rgb8_clipped(to_ptr, Util.int!(r, "r"), Util.int!(g, "g"), Util.int!(b, "b"))
        self
      end
    end

    # RGB foreground from 0xRRGGBB (+ncplane_set_fg_rgb+).
    # @param rgb [Integer] 0..0xffffff
    # @return [self]
    # @raise [TypeError, ArgumentError] if rgb is not valid
    # @raise [ClosedError] if the plane is closed
    def set_fg_rgb24(rgb)
      Guard.run do
        Util.check!(FFI.ncplane_set_fg_rgb(to_ptr, Util.integer!(rgb, "rgb", 0..0xff_ffff)), PlaneError, "ncplane_set_fg_rgb")
        self
      end
    end

    # RGB background from 0xRRGGBB (+ncplane_set_bg_rgb+).
    # @param rgb [Integer] 0..0xffffff
    # @return [self]
    # @raise [TypeError, ArgumentError] if rgb is not valid
    # @raise [ClosedError] if the plane is closed
    def set_bg_rgb24(rgb)
      Guard.run do
        Util.check!(FFI.ncplane_set_bg_rgb(to_ptr, Util.integer!(rgb, "rgb", 0..0xff_ffff)), PlaneError, "ncplane_set_bg_rgb")
        self
      end
    end

    # Foreground from an index of the terminal palette
    # (+ncplane_set_fg_palindex+); the alpha becomes :opaque. Lines, boxes and
    # fades convert the palette color to RGB (0, 0, index).
    # @param index [Integer] 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] if index is not valid
    # @raise [ClosedError] if the plane is closed
    def set_fg_palindex(index)
      Guard.run do
        Util.check!(FFI.ncplane_set_fg_palindex(to_ptr, Util.uint8!(index, "index")), PlaneError, "ncplane_set_fg_palindex")
        self
      end
    end

    # Background from an index of the palette (+ncplane_set_bg_palindex+), like
    # {#set_fg_palindex}.
    # @param index [Integer] 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] if index is not valid
    # @raise [ClosedError] if the plane is closed
    def set_bg_palindex(index)
      Guard.run do
        Util.check!(FFI.ncplane_set_bg_palindex(to_ptr, Util.uint8!(index, "index")), PlaneError, "ncplane_set_bg_palindex")
        self
      end
    end

    # Alpha of the foreground (+ncplane_set_fg_alpha+). An alpha other than
    # :opaque on a default color makes it an explicit color (the old RGB or
    # palette bits, or black).
    # @param alpha [Symbol, Integer] :opaque, :blend, :transparent,
    #   :highcontrast, or an NCALPHA_* constant
    # @return [self]
    # @raise [ArgumentError] if alpha is not valid
    # @raise [ClosedError] if the plane is closed
    def set_fg_alpha(alpha)
      Guard.run do
        Util.check!(FFI.ncplane_set_fg_alpha(to_ptr, Util.alpha_value(alpha)), PlaneError, "ncplane_set_fg_alpha")
        self
      end
    end

    # Alpha of the background (+ncplane_set_bg_alpha+), like {#set_fg_alpha}.
    # @param alpha [Symbol, Integer] :opaque, :blend or :transparent
    # @return [self]
    # @raise [ArgumentError] if alpha is not valid or is :highcontrast
    # @raise [ClosedError] if the plane is closed
    def set_bg_alpha(alpha)
      Guard.run do
        value = Util.alpha_value(alpha)
        raise ArgumentError, "alpha :highcontrast is not allowed for the background" if value == FFI::NCALPHA_HIGHCONTRAST

        Util.check!(FFI.ncplane_set_bg_alpha(to_ptr, value), PlaneError, "ncplane_set_bg_alpha")
        self
      end
    end

    # Foreground with the default color of the terminal
    # (+ncplane_set_fg_default+). The old RGB or palette bits stay: a later
    # {#set_fg_alpha} other than :opaque makes them reappear.
    # @return [self]
    # @raise [ClosedError] if the plane is closed
    def set_fg_default
      Guard.run do
        FFI.ncplane_set_fg_default(to_ptr)
        self
      end
    end

    # Background with the default color of the terminal
    # (+ncplane_set_bg_default+), like {#set_fg_default}.
    # @return [self]
    # @raise [ClosedError] if the plane is closed
    def set_bg_default
      Guard.run do
        FFI.ncplane_set_bg_default(to_ptr)
        self
      end
    end

    # --- lines, boxes, fills ---

    # Horizontal line of len characters from the cursor, or from (y, x)
    # (+ncplane_hline+, +ncplane_hline_interp+). The cursor ends up after the
    # line. On planes that scroll the line wraps; on the stdplane each wrap
    # releases the GVL like the newline of {#putstr}, and the plane scrolls by
    # all the rows that the line needs before the line is drawn. If the first
    # row of the line would leave the plane, the C function scrolls during the
    # line, and the screen can be wrong until {Context#refresh}: see
    # {#scrolling=}. An asynchronous exception arrives after the whole line,
    # except a Ctrl+C on Ruby 3.1-3.3 and an exception raised by a +trap+
    # handler: on a slow terminal they can arrive after the scroll or after a
    # wrap, and the rest of the line is missing.
    #
    # With from: and to: the colors start at from and move toward to (to is
    # never reached: the last cell is from + (to - from) * (len - 1) / len).
    # Without them, the line uses the colors of the cell; in both cases a
    # palette color becomes RGB (0, 0, index). With two different colors a line
    # that wraps on the stdplane is drawn one cell at a time, about 2 µs more per
    # cell: on a 50x200 terminal that reads at once a line of 400 cells takes 1.2
    # ms instead of 0.36, one of 10,000 cells 34 ms instead of 11.
    #
    # @param cell [Cell, String] character 1 column wide; a String uses the
    #   style and the colors of the plane
    # @param len [Integer] characters, >= 1: at most up to the right edge (rows *
    #   columns on planes that scroll or grow)
    # @param y [Integer, nil] row; nil = row of the cursor
    # @param x [Integer, nil] column; nil = column of the cursor
    # @param from [Channels, Integer, nil] colors of the first cell
    # @param to [Channels, Integer, nil] colors that the gradient moves toward
    # @return [self]
    # @raise [ArgumentError, TypeError] if an argument is not valid
    # @raise [CellError] if notcurses does not accept the character
    # @raise [PlaneError] if the cursor is past the edge, if the egcpool of the
    #   plane (16 MiB) has no room for the EGC and for its copies (the C code
    #   keeps one for the line and one per cell; the plane and the cursor stay
    #   as they were, the message names the egcpool), or if notcurses rejects
    #   the write (the line can be left partly drawn)
    # @raise [RenderError, TerminalTooSmallError] on a scrolling stdplane, as in
    #   {#putstr} (the line can be left partly drawn)
    # @raise [Exception] the exception of a Ruby resize callback
    # @raise [ClosedError] if the plane is closed
    def hline(cell, len, y: nil, x: nil, from: nil, to: nil)
      Guard.run do
        to_ptr # a closed plane raises ClosedError before the errors about cell (ICH-789)
        cell = Cell.own!(cell) if Cell === cell # a user Cell first, then the pointer used by the C code (ICH-789)
        ptr = to_ptr
        line = line_cell!(cell, ptr)
        state = WriteState.new(ptr)
        top, left = line_start!(y, x, state)
        rows, cols = state.dims
        max = cols - left
        # a line longer than the row is needed only on a plane that scrolls or grows
        # Integer === and not is_a?: the pointer has already been read (ICH-780)
        max = rows * cols if !(Integer === len && len.between?(1, max)) && (state.scrolling? || state.autogrow?)
        Util.integer!(len, "len", 1..max)
        c1, c2 = interp_channels!(from, to)
        breaks = scrolling_stdplane?(state) && len > cols - left
        sync_scrolling_stdplane!(ptr, state) { len > cols - left }
        rc = with_nccell(ptr, line) do |nc|
          start = ->(target) { Util.check!(FFI.ncplane_cursor_move_yx(target, top, left), PlaneError, "ncplane_cursor_move_yx(#{top}, #{left})") }
          draw = lambda do |target|
            start.call(target)
            c1.nil? ? FFI.ncplane_hline(target, nc, len) : FFI.ncplane_hline_interp(target, nc, len, c1, c2)
          end
          rehearse!(ptr, line.egc, state: state, &draw) if line.egc.bytesize > 4
          next draw.call(ptr) unless breaks

          # the scrolls of the line come first: scroll_in_step! needs a render after all of them. A line longer than the
          # rows from the top of the plane to its end would lose its start: the C code scrolls at each wrap
          up = ((left + len - 1) / state.cols) + top - state.rows + 1
          # after a render that shrinks the stdplane the line can start outside it: start raises, and nothing scrolls
          inside = top < state.rows && left < state.cols
          up = 0 unless inside && up.between?(1, top) && @context.scroll_mode
          # the scrolls and the line are one step, as in the single call of the C function: an asynchronous exception
          # arrives after both
          Thread.handle_interrupt(Object => :never) do
            line_break_call do |free|
              top -= up
              while up.positive?
                # the terminal scrolls one row at a time, and each row asks again whether another thread is computing, like
                # a wrap of the line
                count = (@context.scroll_mode == :terminal) ? 1 : up
                Util.check!(scroll_rows!(ptr, count, free && !Plane.computing_elsewhere?), PlaneError, "ncplane_scrollup")
                up -= count
              end
              start.call(ptr)
              put_breaking_hline(ptr, nc, len, c1 || nc[:channels], c2 || nc[:channels], free)
            rescue Error
              @context.raise_callback_errors! # the error of a callback of an earlier render comes first
              raise
            end
          end
        end
        @context.raise_callback_errors!
        Util.check!(rc, PlaneError, "ncplane_hline_interp")
        self
      end
    end

    # Vertical line of len characters from the cursor, or from (y, x), downward
    # (+ncplane_vline+, +ncplane_vline_interp+). It never makes the plane
    # scroll. With from: and to: the colors change in whole steps ((to - from) /
    # (len + 1) per cell: with len >= 255 there is no gradient).
    #
    # @param cell [Cell, String] character 1 column wide; a String uses the
    #   style and the colors of the plane
    # @param len [Integer] characters, 1..(rows from the cursor down)
    # @param y [Integer, nil] row; nil = row of the cursor
    # @param x [Integer, nil] column; nil = column of the cursor
    # @param from [Channels, Integer, nil] colors of the first cell
    # @param to [Channels, Integer, nil] colors that the gradient moves toward
    # @return [self]
    # @raise [ArgumentError, TypeError] if an argument is not valid
    # @raise [CellError] if notcurses does not accept the character
    # @raise [PlaneError] if the cursor is past the edge, if the egcpool of the
    #   plane (16 MiB) has no room for the EGC and for its copies (as in
    #   {#hline}), or if notcurses rejects the write
    # @raise [ClosedError] if the plane is closed
    def vline(cell, len, y: nil, x: nil, from: nil, to: nil)
      Guard.run do
        to_ptr # a closed plane raises ClosedError before the errors about cell (ICH-789)
        cell = Cell.own!(cell) if Cell === cell # a user Cell first, then the pointer used by the C code (ICH-789)
        ptr = to_ptr
        line = line_cell!(cell, ptr)
        state = WriteState.new(ptr)
        top, left = line_start!(y, x, state)
        Util.integer!(len, "len", 1..(state.rows - top))
        c1, c2 = interp_channels!(from, to)
        rc = with_nccell(ptr, line) do |nc|
          draw = lambda do |target|
            Util.check!(FFI.ncplane_cursor_move_yx(target, top, left), PlaneError, "ncplane_cursor_move_yx(#{top}, #{left})")
            c1.nil? ? FFI.ncplane_vline(target, nc, len) : FFI.ncplane_vline_interp(target, nc, len, c1, c2)
          end
          rehearse!(ptr, line.egc, state: state, &draw) if line.egc.bytesize > 4
          draw.call(ptr)
        end
        Util.check!(rc, PlaneError, "ncplane_vline_interp")
        self
      end
    end

    # Draws a box of rows x cols cells with the top left corner at the cursor,
    # or at (y, x) (+ncplane_box+). The cursor ends up to the right of the
    # bottom right corner.
    #
    # @param rows [Integer] rows, >= 2, inside the plane
    # @param cols [Integer] columns, >= 2, inside the plane
    # @param y [Integer, nil] row of the corner; nil = row of the cursor
    # @param x [Integer, nil] column of the corner; nil = column of the cursor
    # @param set [Symbol, String, Array<Cell>] glyphs: :light, :heavy, :rounded,
    #   :double, :ascii (without UTF-8 notcurses uses :ascii), a String of 6
    #   characters (ul ur ll lr hl vl) or 6 Cells with their own style and
    #   colors; each glyph must be 1 column wide
    # @param styles [Integer, Symbol, Array<Symbol>] styles (not with 6 Cells)
    # @param channels [Channels, Integer] colors (not with 6 Cells)
    # @param hide [Array<Symbol>] sides not to draw: :top, :right, :bottom,
    #   :left
    # @param gradient [Array<Symbol>] sides with a color gradient between the
    #   two corners (glyph and style of hl/vl; the second corner is not reached)
    # @param corners [Integer] 0..3: how many of its adjacent sides must be
    #   drawn for a corner to be drawn (0 = always, 3 = never)
    # @return [self]
    # @raise [ArgumentError, TypeError] if an argument is not valid (also a box
    #   that does not fit in the plane)
    # @raise [CellError] if notcurses does not accept a glyph
    # @raise [PlaneError] if the egcpool of the plane (16 MiB) has no room for
    #   the glyphs and for their copies (as in {#hline}; the plane and the
    #   cursor stay as they were, the message names the egcpool), or if
    #   notcurses rejects the drawing (the box can be left partly drawn)
    # @raise [ClosedError] if the plane is closed
    def box(rows, cols, y: nil, x: nil, set: :light, styles: 0, channels: 0, hide: [], gradient: [], corners: 0)
      Guard.run do
        to_ptr # a closed plane raises ClosedError before the errors about the arguments (ICH-789)
        top, left = line_start!(y, x)
        prows, pcols = dims
        Util.integer!(rows, "rows", 2..[prows - top, 2].max)
        Util.integer!(cols, "cols", 2..[pcols - left, 2].max)
        raise ArgumentError, "the #{rows}x#{cols} box at (#{top}, #{left}) goes outside the #{prows}x#{pcols} plane" if top + rows > prows || left + cols > pcols

        ctl = box_ctlword(hide, gradient, corners)
        rc = with_box_cells(set, styles, channels) do |target, ul, ur, ll, lr, hl, vl|
          Util.check!(FFI.ncplane_cursor_move_yx(target, top, left), PlaneError, "ncplane_cursor_move_yx(#{top}, #{left})")
          FFI.ncplane_box(target, ul, ur, ll, lr, hl, vl, top + rows - 1, left + cols - 1, ctl)
        end
        Util.check!(rc, PlaneError, "ncplane_box")
        self
      end
    end

    # Box along the edge of the plane: {#box} of the whole plane from (0, 0).
    #
    # @param set [Symbol, String, Array<Cell>] as in {#box}
    # @param styles [Integer, Symbol, Array<Symbol>] as in {#box}
    # @param channels [Channels, Integer] as in {#box}
    # @param hide [Array<Symbol>] as in {#box}
    # @param gradient [Array<Symbol>] as in {#box}
    # @param corners [Integer] as in {#box}
    # @return [self]
    # @raise [ArgumentError] if the plane has fewer than 2 rows or 2 columns,
    #   and as in {#box}
    # @raise [ClosedError] if the plane is closed
    def perimeter(set: :light, styles: 0, channels: 0, hide: [], gradient: [], corners: 0)
      box(dim_y, dim_x, y: 0, x: 0, set: set, styles: styles, channels: channels, hide: hide, gradient: gradient,
        corners: corners)
    end

    # Flood fill from the cell (y, x) (+ncplane_polyfill_yx+): replaces with
    # cell the 4-connected region of cells that have the same EGC as the
    # starting cell (style and colors do not count). Filling empty cells also
    # overwrites the right halves of the wide glyphs. If the fill covers only
    # half of a wide glyph, the other half becomes an empty cell. The cursor
    # does not move.
    #
    # @param cell [Cell, String] character 1 column wide; a String uses the
    #   style and the colors of the plane
    # @param y [Integer, nil] starting row; nil = row of the cursor
    # @param x [Integer, nil] starting column; nil = column of the cursor
    # @return [Integer] cells filled (0 if the starting cell already has the EGC
    #   of cell)
    # @raise [ArgumentError, TypeError] if an argument is not valid
    # @raise [CellError] if notcurses does not accept the character
    # @raise [PlaneError] if the egcpool of the plane (16 MiB) has no room for
    #   the character and for its copies (one per cell; the plane stays as it
    #   was, the message names the egcpool), or if the fill fails
    # @raise [ClosedError] if the plane is closed
    def polyfill(cell, y: nil, x: nil)
      Guard.run do
        to_ptr # a closed plane raises ClosedError before the errors about cell (ICH-789)
        cell = Cell.own!(cell) if Cell === cell # a user Cell first, then the pointer used by the C code (ICH-789)
        ptr = to_ptr
        fill = line_cell!(cell, ptr)
        top, left = line_start!(y, x)
        with_nccells(ptr, [fill]) do |nc|
          rehearse!(ptr, fill.egc) { |copy| FFI.ncplane_polyfill_yx(copy, top, left, nc) }
          keep_glyphs_whole(ptr, 0, 0, dim_y, dim_x, all: true, long_fill: fill.egc.bytesize > 4) do # region not known
            Util.check!(FFI.ncplane_polyfill_yx(ptr, top, left, nc), PlaneError, "ncplane_polyfill_yx")
          end
        end
      end
    end

    # Fills a rectangle with egc and a color gradient between the four corners
    # (+ncplane_gradient+). The previous content is lost; if only half of a wide
    # glyph is covered, its other half becomes an empty cell too. The cursor
    # does not move. The wrapper checks the constraints of the C function before
    # the call (the C function would fail after it has already changed some
    # cells): for the foreground and for the background, either all the corners
    # have the default color or none of them, the alphas are equal, no palette
    # colors; one row requires ul == ll and ur == lr, one column requires ul ==
    # ur and ll == lr, a 1x1 area requires four equal corners.
    #
    # @param egc [String] character 1 column wide, or "" (colored empty cells)
    # @param ul [Channels, Integer] colors of the top left corner
    # @param ur [Channels, Integer] top right
    # @param ll [Channels, Integer] bottom left
    # @param lr [Channels, Integer] bottom right
    # @param y [Integer] first row
    # @param x [Integer] first column
    # @param rows [Integer, nil] rows; nil = up to the edge
    # @param cols [Integer, nil] columns; nil = up to the edge
    # @param styles [Integer, Symbol, Array<Symbol>] styles of the cells
    # @return [Integer] cells written
    # @raise [ArgumentError, TypeError] if an argument is not valid
    # @raise [CellError] if notcurses does not accept egc
    # @raise [PlaneError] if the egcpool of the plane (16 MiB) has no room for
    #   the copies of egc (one per cell; the plane stays as it was, the message
    #   names the egcpool), or if the fill fails
    # @raise [ClosedError] if the plane is closed
    def gradient(egc, ul, ur, ll, lr, y: 0, x: 0, rows: nil, cols: nil, styles: 0)
      Guard.run do
        to_ptr # a closed plane raises ClosedError before the errors about the arguments (ICH-789)
        text = Cell.egc!(egc)
        unless text.empty?
          raise ArgumentError, "gradient: egc #{Util.egc_label(text)} must be 1 column wide" unless Notcurses.strwidth(text) == 1

          single_egc!(to_ptr, text)
        end
        corners = corner_values([ul, ur, ll, lr], 64)
        top, left, height, width = region!(y, x, rows, cols)
        corners_shape!(corners, height, width, rows_rule: true)
        mask = Util.styles_value(styles)
        ptr = to_ptr # the pointer after the user code (ICH-789)
        # with a full pool the C function has already written the cells before the one that fails, and zeroed the
        # channels of that one (fill.c:259-263)
        rehearse!(ptr, text) { |copy| FFI.ncplane_gradient(copy, top, left, height, width, text, mask, *corners) }
        keep_glyphs_whole(ptr, top, left, height, width, long_fill: text.bytesize > 4) do
          Util.check!(FFI.ncplane_gradient(ptr, top, left, height, width, text, mask, *corners), PlaneError, "ncplane_gradient")
        end
      end
    end

    # Fills a rectangle with half blocks "▀" at double vertical resolution
    # (+ncplane_gradient2x1+): each cell has two rows of color, with a gradient
    # between the four corners; the style of the cells stays. With a default
    # corner the foreground and the background become default. Constraints as in
    # {#gradient}, on single channels; one column requires ul == ur and ll ==
    # lr. If only half of a wide glyph is covered, its other half becomes an
    # empty cell too. It needs a UTF-8 terminal.
    #
    # @param ul [Channel, Integer] color of the top left corner
    # @param ur [Channel, Integer] top right
    # @param ll [Channel, Integer] bottom left
    # @param lr [Channel, Integer] bottom right
    # @param y [Integer] first row
    # @param x [Integer] first column
    # @param rows [Integer, nil] rows; nil = up to the edge
    # @param cols [Integer, nil] columns; nil = up to the edge
    # @return [Integer] cells written
    # @raise [ArgumentError, TypeError] if an argument is not valid
    # @raise [PlaneError] without UTF-8, or if the fill fails
    # @raise [ClosedError] if the plane is closed
    def gradient2x1(ul, ur, ll, lr, y: 0, x: 0, rows: nil, cols: nil)
      Guard.run do
        to_ptr # a closed plane raises ClosedError before the errors about the arguments (ICH-789)
        corners = corner_values([ul, ur, ll, lr], 32)
        top, left, height, width = region!(y, x, rows, cols)
        corners_shape!(corners, height, width, rows_rule: false)
        raise PlaneError, "gradient2x1 requires a UTF-8 terminal" unless @context.can_utf8?

        ptr = to_ptr # the pointer after the user code (ICH-789)
        keep_glyphs_whole(ptr, top, left, height, width) do
          Util.check!(FFI.ncplane_gradient2x1(ptr, top, left, height, width, *corners), PlaneError,
            "ncplane_gradient2x1")
        end
      end
    end

    # Applies to a rectangle a color gradient between its four corners, leaving
    # EGCs and styles as they are (+ncplane_stain+). The empty cells and the
    # right halves of the wide glyphs do not change. It does not touch the EGCs:
    # on half of a wide glyph it leaves no orphaned halves. Constraints on the
    # colors as in {#gradient}, without those on the shape.
    #
    # @param ul [Channels, Integer] colors of the top left corner
    # @param ur [Channels, Integer] top right
    # @param ll [Channels, Integer] bottom left
    # @param lr [Channels, Integer] bottom right
    # @param y [Integer] first row
    # @param x [Integer] first column
    # @param rows [Integer, nil] rows; nil = up to the edge
    # @param cols [Integer, nil] columns; nil = up to the edge
    # @return [Integer] cells of the rectangle (also those that did not change)
    # @raise [ArgumentError, TypeError] if an argument is not valid
    # @raise [PlaneError] if the operation fails
    # @raise [ClosedError] if the plane is closed
    def stain(ul, ur, ll, lr, y: 0, x: 0, rows: nil, cols: nil)
      Guard.run do
        to_ptr # a closed plane raises ClosedError before the errors about the arguments (ICH-789)
        corners = corner_values([ul, ur, ll, lr], 64)
        top, left, height, width = region!(y, x, rows, cols)
        ptr = to_ptr # the pointer after the user code (ICH-789)
        Util.check!(FFI.ncplane_stain(ptr, top, left, height, width, *corners), PlaneError, "ncplane_stain")
      end
    end

    # Sets the styles of a rectangle, leaving EGCs and colors as they are
    # (+ncplane_format+; the name avoids hiding Kernel#format). It does not
    # touch the EGCs: on half of a wide glyph it leaves no orphaned halves.
    #
    # @param styles [Integer, Symbol, Array<Symbol>]
    # @param y [Integer] first row
    # @param x [Integer] first column
    # @param rows [Integer, nil] rows; nil = up to the edge
    # @param cols [Integer, nil] columns; nil = up to the edge
    # @return [Integer] cells of the rectangle
    # @raise [ArgumentError, TypeError] if an argument is not valid
    # @raise [PlaneError] if the operation fails
    # @raise [ClosedError] if the plane is closed
    def restyle(styles, y: 0, x: 0, rows: nil, cols: nil)
      Guard.run do
        to_ptr # a closed plane raises ClosedError before the errors about the arguments (ICH-789)
        mask = Util.styles_value(styles)
        top, left, height, width = region!(y, x, rows, cols)
        ptr = to_ptr # the pointer after the user code (ICH-789)
        Util.check!(FFI.ncplane_format(ptr, top, left, height, width, mask), PlaneError, "ncplane_format")
      end
    end

    # --- fades ---

    # Fades the colors of the plane to black in the given number of seconds,
    # base cell included; the colors are not restored. At each step the wrapper
    # renders the pile of the plane ({#render_pile}), calls the block (if there
    # is one) and sleeps until the next step; if it is late it skips steps, but
    # it always runs the last one. Palette colors become RGB.
    #
    # Written in Ruby on top of {FadeContext}: +ncplane_fadeout+ of 3.0.18
    # renders the standard pile instead of the pile of the plane, sleeps while
    # it holds the GVL and with a slow callback does not reach black.
    #
    # @param seconds [Numeric] duration, > 0
    # @yieldparam plane [Plane] the plane, after the render of each step
    # @yieldreturn [Object] :stop to stop the fade
    # @return [self]
    # @raise [PlaneError] if the terminal does not allow fades
    #   ({Context#can_fade?})
    # @raise [RenderError] if a render fails
    # @raise [TerminalTooSmallError] if the terminal is smaller than the margins
    #   of the context (the colors of the step are already applied)
    # @raise [TypeError, ArgumentError] if seconds is not valid
    # @raise [ClosedError] if the plane is closed
    def fadeout(seconds, &block)
      duration = fade_seconds!(seconds)
      fade_context { |fc| fade_steps(fc, :fadeout, duration, block) }
      self
    end

    # Brings the colors of the plane from black to the current ones in the given
    # number of seconds, like {#fadeout} (the base cell does not change). At the
    # end the plane has its starting colors again.
    #
    # @param seconds [Numeric] duration, > 0
    # @yieldparam plane [Plane] the plane, after the render of each step
    # @yieldreturn [Object] :stop to stop the fade
    # @return [self]
    # @raise [PlaneError] if the terminal does not allow fades
    # @raise [RenderError] if a render fails
    # @raise [TerminalTooSmallError] if the terminal is smaller than the margins
    #   of the context (the colors of the step are already applied)
    # @raise [TypeError, ArgumentError] if seconds is not valid
    # @raise [ClosedError] if the plane is closed
    def fadein(seconds, &block)
      duration = fade_seconds!(seconds)
      fade_context { |fc| fade_steps(fc, :fadein, duration, block) }
      self
    end

    # Pulses: fades from black to the current colors and back to black, each
    # phase in the given number of seconds, until the block returns :stop.
    #
    # Written in Ruby: +ncplane_pulse+ of 3.0.18 stays black after the first
    # cycle and without a callback it never returns.
    #
    # @param seconds [Numeric] duration of each phase, > 0
    # @yieldparam plane [Plane] the plane, after the render of each step
    # @yieldreturn [Object] :stop to stop
    # @return [self]
    # @raise [ArgumentError] without a block, or if seconds is not valid
    # @raise [PlaneError] if the terminal does not allow fades
    # @raise [RenderError] if a render fails
    # @raise [TerminalTooSmallError] if the terminal is smaller than the margins
    #   of the context (the colors of the step are already applied)
    # @raise [TypeError] if seconds is not a number
    # @raise [ClosedError] if the plane is closed
    def pulse(seconds, &block)
      raise ArgumentError, "pulse requires a block (return :stop to stop)" unless block

      duration = fade_seconds!(seconds)
      fade_context do |fc|
        loop do
          break if fade_steps(fc, :fadein, duration, block) == :stop
          break if fade_steps(fc, :fadeout, duration, block) == :stop
        end
      end
      self
    end

    # Takes a snapshot of the current colors of the plane for a step-by-step
    # fade (+ncfadectx_setup+), for example inside an input loop.
    #
    # @return [FadeContext] the context; with a block, the value of the block
    #   (the context is freed at the end)
    # @raise [PlaneError] if the terminal does not allow fades
    # @raise [ClosedError] if the plane is closed
    def fade_context(&block)
      Util.with_resource(FadeContext.new(self), &block)
    end

    # --- internal registry ---

    # @api private
    # @return [Integer] address of the ncplane*
    def address = @ptr.address

    # Pointer without the closed check, for internal comparisons.
    # @api private
    def address_ptr = @ptr

    # Runs the block, a C call that can render, on the stdplane: every render
    # brings it to the size of the terminal, and the resize moves to the last
    # column a cursor that is no longer in the row (notcurses.c:942-944). On a
    # plane that scrolls the text after it would cover the last character
    # instead of going to the next row (ICH-875). The wrapper writes the private
    # field: +ncplane_cursor_move_yx+ rejects x == columns (notcurses.c:732).
    # Without the private fields the cursor stays in the last column.
    #
    # It does so before the first Ruby resize callback
    # ({Plane.ruby_resize_function}) and at the end of the block: a callback sees
    # the cursor past the end of the row, and where it leaves the cursor counts.
    # Accepted limit: with two resizes in the same block and no Ruby resize
    # callback, the cursor can stay in the last column, and the text after it
    # covers the last character.
    #
    # It has no Guard.run, which around Guard.exclusive would hold the GVL: the
    # caller is already inside an operation on the open context.
    #
    # @api private
    # @return [Object] the value of the block
    def keeping_row_end
      state = WriteState.new(@ptr)
      return yield unless state.scrolling?

      row, column = state.cursor
      size = state.dims
      restore = lambda do |*|
        after = WriteState.new(@ptr)
        next if after.dims == size

        rows, cols = size = after.dims
        moved = column >= cols && after.cursor == [[row, rows - 1].min, cols - 1]
        st = internals(@ptr) if moved
        st[:x] = cols if st
        row, column = WriteState.new(@ptr).cursor # the block can resize it again
      end
      begin
        @context.base_restores << restore
        yield
      ensure
        @context.base_restores.delete(restore)
        restore.call
      end
    end

    # Marks the plane as destroyed by the C code (without calling the
    # destructor).
    # @api private
    def invalidate!
      @closed = true
      @callbacks.clear
      @context.untrack_plane(self) if @generation.nil?
    end

    # Marks the plane as closed before the C destructor of one of its ancestors
    # ({#family_destroy}); {#invalidate!} later removes the callbacks and the
    # registry entry. With false it opens the plane again: the C destructor has
    # not started.
    # @api private
    def mark_closed!(closed)
      @closed = closed
    end

    # The plane moves to a new owner (a widget): {#close} no longer destroys it,
    # and the plane is closed together with the owner.
    # @api private
    def transfer_to(owner)
      @owned = false
      @owner = owner
      @widget_plane = true
    end

    # @api private
    # @return [Boolean] true if the plane belongs to a widget
    def widget_plane? = @widget_plane == true

    # Keeps a ::FFI::Function alive for as long as the plane exists.
    # @api private
    def retain_callback(fn)
      @callbacks << fn
    end

    # Applies to the new plane the parts of the options to remember.
    # @api private
    def adopt_options!(keep)
      @margins = keep[:margins]
      @resize_fn = keep[:resizecb].is_a?(::FFI::Function) ? keep[:resizecb] : nil
      @callbacks << @resize_fn if @resize_fn
      @resize = keep[:resize]
    end

    # Runs the block (a C blit that writes cells of this plane in the given
    # rectangle) and then clears the other half of the wide glyphs that the blit
    # has only half covered, like the fills (ICH-450, ICH-486). The check reads
    # only the glyphs that straddle the sides of the rectangle (ICH-549): the
    # cost is proportional to its rows. With all: true it also reads those
    # inside, for a blit that does not write every cell of the rectangle: with
    # notcurses 3.0.18 the wrapper copies the cells of the rectangle from the
    # framebuffer, one row at a time, and asks the C code only for the wide
    # cells (ICH-556); with another version or on a plane with a bitmap it reads
    # every cell, and the cost is proportional to the area. On a plane with a
    # bitmap it reads the cells from the framebuffer, because the C code does
    # not read them (ICH-669); with another version, there, it does not see the
    # glyphs. The part of the rectangle outside the plane does not count.
    # @api private
    # @param top [Integer] first row of the rectangle
    # @param left [Integer] first column of the rectangle
    # @param height [Integer] rows of the rectangle
    # @param width [Integer] columns of the rectangle
    # @param all [Boolean] true = also checks the glyphs inside the rectangle
    # @yieldreturn [Object] the result of the blit
    # @return [Object] the value of the block
    # @raise [ClosedError] if the plane is closed
    def keeping_glyphs_whole(top, left, height, width, all: false, &block)
      Guard.run do
        # Visual calls it on the plane that it receives: pointer and size without to_ptr and dims, which a redefined
        # method would turn into user code after the pointer has been read (ICH-789)
        ptr = Util.ptr_of(self, Plane, "plane")
        rows, cols = WriteState.new(ptr).dims
        bottom = [top + height, rows].min
        right = [left + width, cols].min
        top = [top, 0].max
        left = [left, 0].max
        next yield if bottom <= top || right <= left # the blit does not write any cell of the plane

        keep_glyphs_whole(ptr, top, left, bottom - top, right - left, all: all, &block)
      end
    end

    # Clears the left halves of the wide glyphs in the last column of the plane:
    # there a left half is always orphaned. It is needed after a :pixel blit,
    # which shrinks the plane to the sprixel, keeping the origin (ncplane_resize
    # in ncvisual_render_pixels, visual.c:1127), and cuts the glyph that
    # straddles the new edge (ICH-561). It reads and writes the cells in the
    # private fields, in physical order: after the blit ncplane_at_yx_cell fails
    # on every cell (notcurses.c:279-283), the resize moves the rows on a plane
    # that has scrolled (notcurses.c:976-994), and ncplane_erase_region on a 1x1
    # plane would remove the bitmap (ncplane_erase). The cell is cleared as in
    # the loop of ncplane_erase_region: nccell_release, then nccell_init.
    # Without internals (a library other than 3.0.18) nothing changes.
    # @api private
    # @return [nil]
    # @raise [ClosedError] if the plane is closed
    def clear_cut_lefts!
      Guard.run do
        # the pointer read with the methods of the wrapper, without to_ptr of the plane that Visual receives as an
        # argument (ICH-789)
        ptr = Util.ptr_of(self, Plane, "plane")
        st = internals(ptr)
        next if st.nil?

        cols = st[:lenx]
        st[:leny].times do |row|
          cell = FFI::NcCell.new(st[:fb] + (((row * cols) + cols - 1) * CELL_BYTES))
          next unless FFI.nccell_wide_left_p(cell)

          FFI.nccell_release(ptr, cell)
          FFI.nccell_init(cell)
        end
        nil
      end
    end

    private

    # Snapshot of the colors for {FadeContext} (+ncfadectx_setup+), on the
    # pointer of the plane read with Util.ptr_of: a to_ptr redefined on the
    # plane does not run (ICH-789). The C function reads the colors in the
    # visible order (fade.c:36-38) and the steps write them in memory order
    # (fade.c:122, 185): on a plane that has scrolled the wrapper sets logrow to
    # 0 for the read only, so that the two orders match (ICH-214). A scroll done
    # by a trap handler during the call moves logrow: the restore adds it to the
    # previous one.
    # @return [::FFI::Pointer] ncfadectx*, NULL if the terminal does not allow
    #   fades
    def fade_setup_ptr(ptr)
      st = internals(ptr)
      top = st ? st[:logrow] : 0
      return FFI.ncfadectx_setup(ptr) if top.zero?

      st[:logrow] = 0
      begin
        FFI.ncfadectx_setup(ptr)
      ensure
        st[:logrow] = (st[:logrow] + top) % st[:leny]
      end
    end

    # {#close} run at once.
    def close_now
      Guard.run do
        return nil if closed? || !@owned

        ctx = @context
        ctx.check_not_in_callback!("Plane#close", PlaneError)
        # before the C call: the borrowed planes are already invalid if an asynchronous exception stops the cleanup
        ctx.planes_destroyed!
        begin
          rc = FFI.ncplane_destroy(@ptr)
        ensure
          # also with an asynchronous exception on return from the C call: the plane is already freed, and a close left
          # in the queue (Guard::IdleJob) must not call the destructor a second time. @closed is the first write of
          # invalidate!; the rest is cleanup that can be missing
          invalidate!
          ctx.planes_destroyed!
        end
        Util.check!(rc, PlaneError, "ncplane_destroy")
        nil
      end
    end

    # {#family_destroy} run at once.
    def family_destroy_now
      Guard.run do
        ptr, victims = family_victims
        ctx = @context
        # Before the C call the wrappers of the family are closed and the borrowed planes are invalid: an asynchronous
        # exception during the cleanup after the C call does not leave open a wrapper of a freed plane. The root comes
        # last, right before the C call: with an earlier exception it stays open, and the destruction can be repeated
        ctx.planes_destroyed!
        begin
          victims.each { |plane| plane.mark_closed!(true) }
        rescue Exception # rubocop:disable Lint/RescueException
          # the C call has not started: the descendants are alive, and their wrappers become open again
          victims.each { |plane| plane.mark_closed!(false) }
          raise
        end
        begin
          @closed = true
          rc = FFI.ncplane_family_destroy(ptr)
        ensure
          victims.each(&:invalidate!)
          invalidate!
          ctx.planes_destroyed!
        end
        Util.check!(rc, PlaneError, "ncplane_family_destroy")
        nil
      end
    end

    # The checks of {#family_destroy}; with widgets: false, without the one for
    # open widgets (the +trap+ handler, which defers the destruction).
    # @return [Array(::FFI::Pointer, Array<Plane>)] the pointer and the wrappers
    #   of the descendants
    def family_victims(widgets: true)
      Guard.run do
        ptr = to_ptr
        raise PlaneError, "family_destroy: the wrapper does not own the plane" unless @owned

        @context.check_not_in_callback!("Plane#family_destroy", PlaneError)
        victims = @context.tracked_planes.select do |plane|
          !plane.equal?(self) && FFI.ncplane_descendant_p(plane.address_ptr, ptr) != 0
        end
        if widgets && victims.any?(&:widget_plane?)
          raise PlaneError, "family_destroy: a descendant is the plane of an open widget (close the widget first)"
        end

        [ptr, victims]
      end
    end

    # Pointer of another plane of the same context. Plane ===, @context and @ptr are read without calling is_a?, context
    # or to_ptr of a user object (ICH-789).
    def same_context_plane!(plane, name)
      Guard.run do
        raise TypeError, "#{name} must be Notcurses::Plane, not #{Util.class_name(plane)}" unless Plane === plane
        raise ArgumentError, "#{name} belongs to another context" unless Util.context_of(plane).equal?(@context)

        Util.ptr_of(plane, Plane, name)
      end
    end

    # Symbol of the native callback with the address of fn, or nil.
    def native_resize_symbol(fn)
      NATIVE_RESIZE_CALLBACKS.each { |sym, name| return sym if Plane.native_function(name).address == fn.address }
      nil
    end

    def cursor_target!(y, x)
      rows, cols = dims
      return if y.between?(0, rows - 1) && x.between?(0, cols - 1)

      raise PlaneError, "cursor at (#{y}, #{x}) outside the #{rows}x#{cols} plane"
    end

    # Coordinates of a cell: nil = those of the cursor.
    # @return [Array(Integer, Integer)]
    def cell_coords!(y, x, state)
      rows, cols = state.dims
      if NilClass === y || NilClass === x
        cy, cx = state.cursor
        # after an output that fills the row the cursor stays at x == columns
        raise PlaneError, "the cursor (#{cy}, #{cx}) is past the edge of the plane" unless cy < rows && cx < cols
      end
      y = (NilClass === y) ? cy : Util.integer!(y, "y", 0...rows)
      x = (NilClass === x) ? cx : Util.integer!(x, "x", 0...cols)
      [y, x]
    end

    # Private fields of ptr; nil (no workaround) if the library is not 3.0.18 or the fields do not match the getters.
    def internals(ptr)
      return nil unless Util.private_layouts?

      st = Internals.new(ptr)
      st if st[:leny] == FFI.ncplane_dim_y(ptr) && st[:lenx] == FFI.ncplane_dim_x(ptr) &&
        st[:scrolling] == FFI.ncplane_scrolling_p(ptr) && st[:autogrow] == FFI.ncplane_autogrow_p(ptr)
    end

    # Runs the block, a C call that rewrites the framebuffer of ptr from physical row 0 in the visible order, but leaves
    # logrow as it was after the last scroll (ICH-214): the resize that copies the cells (notcurses.c:975-1005) and the
    # rotation (fill.c:446-451). Afterwards it sets logrow to 0. The C function has rewritten the framebuffer if it
    # succeeded, or if the framebuffer has changed (a native callback of a child returned -1 after the resize,
    # notcurses.c:1005-1008); with a rejected rotation or a failed malloc it does not touch it. The wrapper writes only
    # the integer logrow, which the C code reduces modulo the rows (internal.h:486-489): a trap handler that writes on
    # the plane before this write finds the rows rotated. With early (a resize, which calls the callbacks of the
    # children after it has rewritten the framebuffer, notcurses.c:1005-1008) logrow goes to 0 before the first Ruby
    # resize callback (ruby_resize_function): the callback sees the rows straight, a resize of the plane done by the
    # callback does not enter straighten_rows! again, and a scroll done by the callback stays (review of PR #57).
    # Without early (the rotation, which writes the cells after the callbacks of its resize) logrow goes to 0 only after
    # the call.
    #
    # The second value says whether the C function has applied the resize. After the callbacks the address of the
    # framebuffer proves nothing: a callback can put the plane back to its previous size, and glibc can give back the
    # address just freed (ICH-793). A Ruby callback of a child of ptr that has started is the proof, because the C code
    # calls the callbacks only after a successful resize. For the callback of another plane the address decides. It is
    # different if the C code has resized ptr, for example before the callback of a grandchild, because the new
    # framebuffer is allocated before the old one is freed (notcurses.c:919, 1008; no caller with early keeps the full
    # width from row 0 with the same columns, so the C code never takes the realloc branch of notcurses.c:902-917). It
    # is the same if a trap handler has resized the other plane before the C call. Without the private fields a failure
    # cannot be told from the -1 of a native callback, and the resize counts as applied. A callback set with
    # Notcurses::FFI does not go through ruby_resize_function: before_foreign_callback runs the same steps before it
    # (ICH-841).
    # @return [Array(Integer, Boolean)] the return value of the block and whether the C function has applied the resize
    def rewriting_rows(ptr, early: false)
      st = internals(ptr)
      fb = st && st[:fb].address
      applied = false
      zero = lambda do |resized|
        next if applied || (resized != ptr.address && st && st[:fb].address == fb)

        st[:logrow] = 0 if st
        applied = true
      end
      @context.base_restores << zero if early
      rc = early ? before_foreign_callback(ptr) { yield } : yield
      zero.call(rc.zero? ? ptr.address : nil)
      [rc, applied]
    ensure
      @context.base_restores.delete(zero)
    end

    # Runs the block, a C resize of ptr, so that Context#base_restores runs also before the resize callbacks of the
    # children that the wrapper has not set (ncplane_set_resizecb of Notcurses::FFI, or a widget): during the block the
    # first child with such a callback has Context#foreign_resize_function in its place, which puts it back and calls it
    # (ICH-841). One child is enough, because the C code calls the children in the order of the list
    # (notcurses.c:807-815) and the restores run once. With the callbacks of the wrapper alone nothing changes.
    def before_foreign_callback(ptr)
      child, callback = foreign_callback(ptr)
      return yield if child.nil?

      begin
        @context.replaced_callbacks[child.address] = callback
        # a trap handler can have changed or removed the callback after foreign_callback: its change stays
        FFI.ncplane_set_resizecb(child, @context.foreign_resize_function) if FFI.ncplane_resizecb(child) == callback
        yield
      ensure
        # The entry is still there if the C code has not called the function, because the resize has failed or because a
        # trap handler has moved the child to another plane. The wrapper touches the child only if it knows that the child
        # is alive. A plane of Notcurses::FFI that is no longer in the list can be gone: if it has only moved, the
        # function stays on it with its entry and puts the callback back at the next resize
        address = child.address
        if @context.replaced_callbacks.key?(address) &&
            (@context.tracked_plane(address) || (!closed? && enum_for(:each_child, ptr).include?(child)))
          Plane.put_back_callback(@context, child)
        end
      end
    end

    # First child of ptr with a resize callback that the wrapper has not set; nil if there is none, or if a Ruby
    # callback of the wrapper, which runs Context#base_restores by itself, comes before it. ncplane_resize_realign does
    # not count: it only moves the child. ncplane_resize_maximize does: it calls the callbacks of the grandchildren.
    # @return [Array(::FFI::Pointer, ::FFI::Pointer), nil] the child and its callback
    def foreign_callback(ptr)
      realign = nil # address, looked up once: each lookup costs more than the rest of the loop
      each_child(ptr) do |child|
        fn = FFI.ncplane_resizecb(child)
        next if fn.null? || fn == (realign ||= Plane.native_function(NATIVE_RESIZE_CALLBACKS.fetch(:realign)))
        return nil if fn == @context.foreign_resize_function || @context.tracked_plane(child.address)&.own_resize_function?(fn)

        return [child, fn]
      end
      nil
    end

    # Yields the children of ptr in the order of the list of the C code (notcurses.c:647-651, 809); none without the
    # private fields.
    # @yieldparam child [::FFI::Pointer]
    def each_child(ptr)
      child = internals(ptr)&.[](:blist)
      until child.nil? || child.null?
        yield child
        child = Internals.new(child)[:bnext]
      end
    end

    # Puts the rows of ptr back in physical order after a scroll (logrow other than 0), before a resize or before the
    # growth with autogrow: when the number of columns does not change the C code reuses the framebuffer as it is
    # (realloc, notcurses.c:902-917), releases the EGCs by logical row (907-912) and adds or removes the rows at the end
    # of the memory, so it loses or moves rows (ICH-214). Two C resizes with unchanged content, the first one with one
    # extra column, go through the path that copies the rows in the visible order (notcurses.c:918-921, 970-1003): with
    # keepx and xoff at 0 the release loop of notcurses.c:998-1000 touches only the extra column. The resize callbacks
    # of the children run twice; a wide glyph that one of them writes on the extra column is cut by the second resize,
    # and the check of the edges clears it. If a callback has resized the plane during the first resize, the second one
    # is not needed. If a callback makes the plane scroll in the second resize, logrow is again other than 0 and the
    # resize of the caller would still go wrong: the wrapper repeats the two resizes only once (again), because with a
    # callback that makes the plane scroll at every resize it would never finish. It does not touch the stdplane
    # (ncplane_resize rejects it, notcurses.c:1016) or a plane with a bitmap (the resize would detach the bitmap,
    # notcurses.c:875-877, 923-937).
    # @return [Integer] 0, or the negative value of a native callback of a child (the resizes stay applied)
    def straighten_rows!(ptr, again: true)
      st = internals(ptr)
      return 0 if st.nil? || st[:logrow].zero? || !st[:sprite].null? || !st[:tam].null? ||
        ptr.address == @context.stdplane.address

      rows, cols = dims
      wider = [rows, cols + 1]
      settle_cut_glyphs!(ptr)
      rc, applied = rewriting_rows(ptr, early: true) { FFI.ncplane_resize(ptr, 0, 0, rows, cols, 0, 0, rows, cols + 1) }
      unless applied # malloc failed: the plane has not changed
        @context.raise_callback_errors!
        Util.check!(rc, PlaneError, "ncplane_resize")
      end
      if dims == wider
        cursor = [st[:y], st[:x]]
        # the resize that removes the extra column releases the EGCs of the lost cells only on row 0
        # (notcurses.c:998-1000: it starts from the index in the new framebuffer): those that a callback has written on
        # the other rows would stay in the egcpool. The C code releases them first, by clearing the column
        Util.check!(FFI.ncplane_erase_region(ptr, 0, cols, rows, 1), PlaneError, "ncplane_erase_region")
        back, applied = rewriting_rows(ptr, early: true) { FFI.ncplane_resize(ptr, 0, 0, rows, cols, 0, 0, rows, cols) }
        rc |= back
        unless applied # malloc failed: the C function has not touched the plane
          @context.raise_callback_errors!
          raise PlaneError, "ncplane_resize failed: the plane, which has scrolled, is left with one extra column " \
                            "(#{wider.join("x")})"
        end
        # the C function has moved to the last column a cursor that was at the end of the row (x == columns,
        # notcurses.c:942-944), and the next write would cover the last character. ncplane_cursor_move_yx rejects x ==
        # columns (notcurses.c:732): the wrapper writes the private field, if no callback has moved the cursor
        st[:x] = cols if cursor[1] == cols && [st[:y], st[:x]] == [cursor[0], cols - 1] && dims == [rows, cols]
      end
      clear_cut_glyphs!(ptr, force: true)
      rc |= straighten_rows!(ptr, again: false) if again
      rc
    end

    # Runs the block, which does a C resize that keeps nothing (the rotation too: it resizes the plane without its
    # content): notcurses.c:956-960 empties the egcpool, but the base cell keeps its offset and Plane#base causes a
    # SIGSEGV (ICH-489). With an EGC of more than 4 bytes, which is in the pool, the base cell becomes a space character
    # during the call. The wrapper writes the space character in the private field without releasing the EGC: the C code
    # cannot use its room in the pool, and without room the base would never come back (ICH-531). If the C function has
    # not done the resize (same framebuffer, with the EGC still in the pool: rejected rotation, failed malloc), the base
    # comes back with its own bytes; if it has, with ncplane_set_base in the emptied pool, before the first Ruby resize
    # callback (ruby_resize_function), which can fill the pool, or after the call. A base changed in the meantime by a
    # callback or by a trap wins. With active false (a resize that keeps cells, and so the pool) or without internals
    # the block runs with nothing else around it.
    def keeping_base_cell(active = true)
      Guard.run do
        ptr = to_ptr
        st = internals(ptr) if active
        return yield unless st && st[:basecell][:gcluster] >> 24 == 1 # EGC in the pool (cell_extended_p)

        cell = st[:basecell]
        saved = cell.to_ptr.read_bytes(CELL_BYTES)
        egc = FFI.nccell_extended_gcluster(ptr, cell)
        offset = cell[:gcluster] & 0xffffff
        fb = st[:fb].address
        # gcluster " " (htole), width 1, same styles and channels; prepared beforehand: a single write
        temporary = space_bytes(saved)
        # only once: after the restore a callback can set a base equal to the temporary space character
        restored = false
        restore = lambda do |resized, done = false|
          next if restored || cell.to_ptr.read_bytes(CELL_BYTES) != temporary

          # The address alone is not enough: a callback set with Notcurses::FFI does not run this restore, and can put
          # the plane back to its previous size, where glibc can give the old address back (ICH-793). The callback of a
          # child of ptr shows that the C code has emptied the pool. The pool itself counts only after the call: before
          # it a trap handler can have erased the plane, and the C code empties the pool again
          pool = st[:pool]
          kept = !pool.null? && offset + egc.bytesize < st[:poolsize] &&
            pool.get_bytes(offset, egc.bytesize + 1) == "#{egc}\0" # with the NUL: a longer EGC can start like egc
          if resized == ptr.address || st[:fb].address != fb || (done && !kept)
            Util.check!(FFI.ncplane_set_base(ptr, egc, cell[:stylemask], cell[:channels]), PlaneError, "ncplane_set_base")
            restored = true
          elsif done
            cell.to_ptr.write_bytes(saved)
          end
        end
        begin
          @context.base_restores << restore
          cell.to_ptr.write_bytes(temporary)
          yield
        ensure
          @context.base_restores.delete(restore)
          restore.call(nil, true) unless closed?
        end
      end
    end

    # Bytes of an nccell with a space character (htole) of width 1 in place of the EGC of bytes, with the same styles
    # and channels.
    def space_bytes(bytes) = " \0\0\0".b + bytes.byteslice(4, 1) + "\x01".b + bytes.byteslice(6..)

    # Orphaned left halves of ptr (wide glyphs cut by a resize) followed by a glyph: ncplane_mergedown would draw the
    # whole wide glyph and would leave the next cell without an EGC and with the colors of the left half
    # (render.c:471-485). For the merge the wrapper changes them into a space character with the same styles and
    # channels, without releasing the EGC from the pool (ICH-532): the C code composes the space character and the next
    # glyph like the other cells. Without internals nothing changes.
    # @return [Array<Array(::FFI::Pointer, String)>] cells changed, with their previous bytes, to write back afterwards
    def blank_orphan_lefts!(ptr)
      st = internals(ptr)
      return [] if st.nil?

      cols = st[:lenx]
      cells = fb_bytes(st).unpack("LxCx#{CELL_BYTES - 6}" * (st[:leny] * cols)).each_slice(2).to_a
      fb = st[:fb]
      cells.each_index.filter_map do |i|
        gcluster, width = cells[i]
        next if i % cols == cols - 1 || gcluster == 0 || width < 2 || cells[i + 1][0] == 0

        cell = fb + (i * CELL_BYTES)
        bytes = cell.read_bytes(CELL_BYTES)
        cell.write_bytes(space_bytes(bytes))
        [cell, bytes]
      end
    end

    # EGC of the cell (y, x) read with ncplane_at_yx (strdup, without going through the egcpool) when ncplane_at_yx_cell
    # cannot copy it into the full pool (ICH-490). PlaneError on a plane with a bitmap, where ncplane_at_yx would copy
    # the sequence of the sprixel (see unreadable_half), and without internals, where the bitmap cannot be recognized.
    def unpooled_egc(ptr, y, x)
      st = internals(ptr)
      egc = FFI.ncplane_at_yx(ptr, y, x, nil, nil) if st && st[:sprite].null?
      raise PlaneError, "ncplane_at_yx_cell(#{y}, #{x}) failed" if egc.nil? || egc.null?

      Util.take_string(egc).b # contents accumulates bytes, like nccell_extended_gcluster
    end

    # Bytes of the framebuffer of st (Internals), in physical order. CELL_BYTES instead of NcCell.size (a Ruby method)
    # narrows the window between the read of fb and the read of the bytes, where a trap handler can resize the plane; it
    # does not close it: a trap also runs on return from the C methods.
    def fb_bytes(st) = st[:fb].read_bytes(st[:leny] * st[:lenx] * CELL_BYTES)

    # gcluster of the cells in bytes that keep the EGC in the egcpool (high byte 0x01, cell_extended_p of
    # egcpool.h:199).
    def pooled(bytes)
      bytes.unpack("Lx#{FFI::NcCell.size - 4}" * (bytes.bytesize / FFI::NcCell.size)).select { |g| g >> 24 == 1 }
    end

    # Releases from the egcpool of ptr the EGCs of the given gclusters. Before each release it reads the pool again from
    # st (Internals of ptr): a trap handler that has erased the plane leaves it NULL (SIGSEGV in nccell_release). With a
    # block it releases only the gclusters for which the block, called right before, returns true. This narrows the
    # window, it does not close it: the trap can also run between the check and the release.
    def release_gclusters!(ptr, st, gclusters)
      cell = FFI::NcCell.new
      gclusters.each do |gcluster|
        cell[:gcluster] = gcluster
        next if st[:pool].null? || (gcluster & 0xffffff) >= st[:poolsize] || (block_given? && !yield(gcluster))

        FFI.nccell_release(ptr, cell)
      end
    end

    # Releases the EGCs of the given gclusters (old copies of merge_down, cells lost by a resize, ICH-215 and ICH-639)
    # that no cell uses anymore. It skips those that are still in the framebuffer and those that the C code has already
    # released (first byte 0: egcpool_release, egcpool.h:172-180, would still take one byte off poolused); it releases
    # only from the start of an EGC (byte before it 0). The resize callbacks of the children and the trap handlers can
    # empty or rewrite the pool (Plane#erase, set_base): it skips an empty pool, the offsets past the current pool and
    # the base cell, which is not in the framebuffer. The checks on the pool run right before each release, after the
    # read of the framebuffer: a trap that rewrites the plane in the meantime may have reused the offset (this narrows
    # the window, it does not close it).
    def release_unused!(ptr, gclusters)
      return if gclusters.empty?

      st = internals(ptr)
      return if st.nil?

      unused = gclusters - pooled(fb_bytes(st)) - [st[:basecell][:gcluster]]
      release_gclusters!(ptr, st, unused) do |g|
        idx = g & 0xffffff
        # the pool is read again for each cell: a trap can free it. != 0 and not nonzero?, which calls zero? under the
        # recursion guard of Ruby: a trap that calls nonzero? there on the same integer gets NameError
        pool = st[:pool]
        !pool.null? && idx < st[:poolsize] && pool.get_uint8(idx) != 0 && (idx.zero? || pool.get_uint8(idx - 1) == 0)
      end
    end

    # gcluster of the cells of ptr that keep the EGC in the egcpool, read right before a C resize call that keeps cells
    # and can lose some (ICH-639): ncplane_resize_internal does not release the EGCs of the lost cells, except for the
    # cut columns of row 0 (the loop of notcurses.c:998-1000 uses the index in the new framebuffer as a column of the
    # old one) and the rows of the realloc branch (notcurses.c:902-917, by logical row: with logrow other than 0 they
    # are the wrong rows). After the call, and so after the callbacks of the children, the caller passes the list to
    # release_unused!, which decides on the state at that time: the list gives only the candidates. It is empty without
    # private fields, with an empty pool or without EGCs in the pool (poolused 0): then there is nothing to lose, and
    # the framebuffer is not read.
    def pooled_before_resize(ptr)
      st = internals(ptr)
      return [] if st.nil? || st[:pool].null? || st[:poolused].zero?

      pooled(fb_bytes(st))
    end

    # Undoes merge_down: releases the new copies (fresh) and writes the previous framebuffer back (old). If a trap
    # handler has changed dst after the read of old, the merge stays as it is: with a different size the write would go
    # past the framebuffer, with an emptied pool the cells would point to freed EGCs. true if it has written the
    # previous framebuffer back. The check before the write is a single expression, without blocks or lambdas (ICH-529):
    # a trap that runs after its last method cannot be ruled out.
    def undo_merge!(ptr, st, old, fresh)
      size = old.bytesize
      top = pooled(old).map { |g| g & 0xffffff }.max || -1
      return false unless size == st[:leny] * st[:lenx] * CELL_BYTES && !st[:pool].null? && top < st[:poolsize]

      release_gclusters!(ptr, st, pooled(fresh))
      return false unless size == st[:leny] * st[:lenx] * CELL_BYTES && !st[:pool].null? && top < st[:poolsize]

      st[:fb].write_bytes(old)
      true
    end

    # true if bytes (rows of cols cells) contains a cell that ncplane_mergedown could not copy: cell_duplicate_far
    # writes the width and then, without room in the pool, leaves gcluster at 0 (internal.h:909-922). It skips the cell
    # after a left half: postpaint_cell zeroes the gcluster of that cell and leaves its width (render.c:471-485), even
    # when the left half is orphaned and there was a glyph there.
    def lost_egc?(bytes, cols)
      cells = bytes.unpack("LxCx#{CELL_BYTES - 6}" * (bytes.bytesize / CELL_BYTES)).each_slice(2).to_a
      cells.each_with_index.any? do |(g, w), i|
        pg, pw = cells[i - 1] unless (i % cols).zero?
        g.zero? && w.positive? && !(pg && pg != 0 && pw >= 2) # != 0: see release_unused!
      end
    end

    # true if the cell (y, x) is the right half of a wide glyph.
    def wide_right?(ptr, y, x) = half_at(ptr, y, x) == :right

    # After ncplane_mergedown the right half of every wide glyph of dst has
    # width 0 (render.c:393-395, 471-485): for notcurses it is no longer a right
    # half, and a write on the left half does not erase it; this leads to an
    # orphaned right half and to writes outside the row (ICH-481). The wrapper
    # rewrites those glyphs with ncplane_putc_yx, which puts the right half
    # back; the cursor of dst goes back to where it was. A glyph that
    # ncplane_at_yx_cell cannot read (full egcpool) is rewritten by
    # rewrite_unreadable! (ICH-485).
    def restore_wide_glyphs!(dst)
      rows = ::FFI::MemoryPointer.new(:uint)
      cols = ::FFI::MemoryPointer.new(:uint)
      FFI.ncplane_dim_yx(dst, rows, cols)
      cy = ::FFI::MemoryPointer.new(:uint)
      cx = ::FFI::MemoryPointer.new(:uint)
      FFI.ncplane_cursor_yx(dst, cy, cx)
      cell = FFI::NcCell.new
      moved = false
      rows.read_uint.times do |y|
        (cols.read_uint - 1).times do |x|
          if FFI.ncplane_at_yx_cell(dst, y, x, cell).negative?
            moved = true if stale_right_half?(dst, y, x + 1) && rewrite_unreadable!(dst, y, x, 2)
            next
          end

          begin
            if FFI.nccell_wide_left_p(cell) && stale_right_half?(dst, y, x + 1)
              Util.check!(FFI.ncplane_putc_yx(dst, y, x, cell), PlaneError, "ncplane_putc_yx")
              moved = true
            end
          ensure
            FFI.nccell_release(dst, cell)
          end
        end
      end
      restore_cursor!(dst, cy.read_uint, cx.read_uint, cols.read_uint) if moved
    end

    # Puts the cursor of ptr back at (y, x). ncplane_cursor_move_yx rejects x ==
    # columns (notcurses.c:732-734), where the cursor stays after a write that
    # fills the row: there the wrapper rewrites the last cell of the row with
    # its own content (the left half, if it is a right half), and
    # ncplane_putc_yx leaves the cursor right after it. If notcurses cannot read
    # that cell (full egcpool), rewrite_unreadable! rewrites it, with the same
    # effect on the cursor (ICH-485).
    def restore_cursor!(ptr, y, x, cols)
      return Util.check!(FFI.ncplane_cursor_move_yx(ptr, y, x), PlaneError, "ncplane_cursor_move_yx") if x < cols

      last = (cols > 1 && wide_right?(ptr, y, cols - 1)) ? cols - 2 : cols - 1
      cell = FFI::NcCell.new
      return rewrite_unreadable!(ptr, y, last, 0) if FFI.ncplane_at_yx_cell(ptr, y, last, cell).negative?

      begin
        Util.check!(FFI.ncplane_putc_yx(ptr, y, last, cell), PlaneError, "ncplane_putc_yx")
      ensure
        FFI.nccell_release(ptr, cell)
      end
    end

    # Rewrites the cell (y, x) with its own content when ncplane_at_yx_cell does not read it (full egcpool):
    # ncplane_at_yx copies the EGC with strdup, without going through the pool, and ncplane_putegc_yx puts it back with
    # the styles and the channels of the cell in place of those of the plane, which are restored right after.
    # ncplane_put releases the old copy before it saves the new one, so there is room in the pool. An EGC narrower than
    # min_width stays as it is. If the write fails, it clears the cell and the next one, that is, the two halves of a
    # wide glyph.
    # @return [Boolean] true if it has written (the cursor ends up after the glyph) or cleared the cell
    def rewrite_unreadable!(ptr, y, x, min_width)
      styles = ::FFI::MemoryPointer.new(:uint16)
      channels = ::FFI::MemoryPointer.new(:uint64)
      egc = Util.take_string(FFI.ncplane_at_yx(ptr, y, x, styles, channels))
      return false if egc.nil? || FFI.ncstrwidth(egc, nil, nil) < min_width

      rc = put_egc_colored(ptr, y, x, egc, styles.read_uint16, channels.read_uint64)
      FFI.ncplane_erase_region(ptr, y, x, 1, 2) if rc.negative?
      true
    end

    # Writes egc at (y, x) with ncplane_putegc_yx, which puts only the copy of the cell in the pool, with the given
    # styles and channels in place of those of the plane (notcurses.c:2004-2015), which it puts back right after. The
    # channels of the plane come from the private fields, if they are available: ncplane_channels drops the bits of
    # NC_NOBACKGROUND_MASK, ncplane_set_channels writes them (notcurses.h:340-362).
    # @return [Integer] the return value of ncplane_putegc_yx
    def put_egc_colored(ptr, y, x, egc, styles, channels)
      st = internals(ptr)
      plane_channels = st ? st[:channels] : FFI.ncplane_channels(ptr)
      plane_styles = FFI.ncplane_styles(ptr)
      begin
        FFI.ncplane_set_styles(ptr, styles)
        FFI.ncplane_set_channels(ptr, channels)
        FFI.ncplane_putegc_yx(ptr, y, x, egc, nil)
      ensure
        FFI.ncplane_set_styles(ptr, plane_styles)
        FFI.ncplane_set_channels(ptr, plane_channels)
      end
    end

    # true if (y, x) is empty and less than 2 columns wide: the right half left by ncplane_mergedown, with width 0
    # (render.c:393-395) or with the width of the cell of src under an orphaned left half (render.c:471-485, ICH-530). A
    # real right half has width 2 and does not count.
    def stale_right_half?(ptr, y, x)
      cell = FFI::NcCell.new
      return false if FFI.ncplane_at_yx_cell(ptr, y, x, cell).negative?

      cell[:gcluster].zero? && cell[:width] < 2
    ensure
      FFI.nccell_release(ptr, cell) if cell
    end

    # :left or :right if (y, x) is a half of a wide glyph, :none if not, nil if
    # the cell cannot be read (plane with a bitmap: kept_glyph relies on that
    # nil, and keep_glyphs_whole reads with fb_half there). ncplane_at_yx_cell
    # duplicates the EGC into the egcpool, so it also fails with a full pool,
    # but only for EGCs of more than 4 bytes, which are in the pool:
    # unreadable_half reads those cells.
    def half_at(ptr, y, x)
      cell = FFI::NcCell.new
      return unreadable_half(ptr, y, x) if FFI.ncplane_at_yx_cell(ptr, y, x, cell).negative?

      if FFI.nccell_wide_left_p(cell) then :left
      elsif FFI.nccell_wide_right_p(cell) then :right
      else :none
      end
    ensure
      FFI.nccell_release(ptr, cell) if cell
    end

    # half_at for a cell that ncplane_at_yx_cell does not read (ICH-487). With a full egcpool it is a cell with an EGC
    # of more than 4 bytes, so never a right half, which has no EGC: ncplane_at_yx copies the EGC with strdup, without
    # going through the pool, and the width tells whether it is a left half. On a plane with a bitmap ncplane_at_yx
    # would instead copy the sequence of the sprixel (notcurses.c:236-243), which with Kitty has already been freed
    # after drawing (kitty.c:1186-1188: strdup(NULL)): nil, as without internals.
    def unreadable_half(ptr, y, x)
      st = internals(ptr)
      return nil if st.nil? || !st[:sprite].null?

      egc = FFI.ncplane_at_yx(ptr, y, x, nil, nil)
      return nil if egc.null?

      (FFI.ncstrwidth(Util.take_string(egc), nil, nil) > 1) ? :left : :none
    end

    # Erases the orphaned halves that a resize leaves on the edge when it cuts a
    # wide glyph: the left half (width 2) in the last column, the right half in
    # column 0 or, without its left half (resize_region with x_off < 0), in the
    # last column. On those cells ncplane_put of 3.0.18 writes outside the row
    # (notcurses.c:1920-1930, 1959-1965). Without force it reads the rows only
    # if the number of columns has changed since the last time: this way it also
    # covers the resizes done by the C code (stdplane in the render, :maximize
    # callback). A change of the number of rows alone does not move the cells on
    # the edge (the new rows are empty), and a plane that scrolls with autogrow
    # grows by one row at each newline. The orphaned halves that appear without
    # a resize (erase_region, gradient, gradient2x1 and polyfill on only one
    # half) are cleared by those methods. With size ([rows, columns] already
    # read) it does not read the size again.
    def clear_cut_glyphs!(ptr, force: false, size: nil)
      rows, cols = size || dims
      owner = cut_glyphs_owner
      return if !force && owner&.cut_glyphs_cols == cols

      clear_orphan_halves!(ptr, 0...rows, [0, cols - 1], cols)
      owner&.cut_glyphs_cols = cols
    end

    # Before a resize done by Ruby: clears the orphaned halves that a C resize has left on the current edges, if the
    # number of columns has changed since the last check. After the resize those edges can end up inside the plane,
    # where clear_cut_glyphs! no longer looks: this happens when the resize callback of a child widens again the plane
    # that a :pixel blit has just shrunk (visual.c:1127; review of PR #56, ICH-561). During that callback the sprixel is
    # detached from the plane (visual.c:1123-1124) and the cells can be read. With the bitmap attached it reads nothing:
    # the cells cannot be read, and every attempt writes an error in the C log (notcurses.c:273-276).
    def settle_cut_glyphs!(ptr)
      st = internals(ptr)
      clear_cut_glyphs!(ptr) unless st && !st[:sprite].null?
    end

    # Plane that holds the state of clear_cut_glyphs! for the C plane (ICH-448):
    # the tracked one, the only one per plane in the registry of the context.
    # nil if the C plane has no open tracked Plane: then there is no cache.
    def cut_glyphs_owner = @generation.nil? ? self : @context.tracked_plane(address)

    # Clears the orphaned halves of wide glyphs in the columns xs of the rows ys
    # (columns outside the plane are ignored). ncplane_put of 3.0.18 writes
    # outside the row when it starts from an orphaned right half
    # (notcurses.c:1959-1965).
    def clear_orphan_halves!(ptr, ys, xs, cols = FFI.ncplane_dim_x(ptr))
      xs = xs.select { |x| x >= 0 && x < cols }.uniq
      ys.each do |y|
        xs.each do |x|
          next unless orphan_half?(ptr, y, x, cols)

          Util.check!(FFI.ncplane_erase_region(ptr, y, x, 1, 1), PlaneError, "ncplane_erase_region")
        end
      end
    end

    # true if (y, x) is a half of a wide glyph without the other half: a left
    # half in the last column, a right half in column 0 or without the left half
    # before it. A left half followed by an empty cell does not count: a right
    # half with width 0 is the same as an empty cell, and notcurses leaves some
    # of them (ncplane_mergedown, which restore_wide_glyphs! corrects; the view
    # of the Reader, ICH-484).
    def orphan_half?(ptr, y, x, cols)
      case half_at(ptr, y, x)
      when :left then x == cols - 1
      when :right then x.zero? || !wide_left?(ptr, y, x - 1)
      else false
      end
    end

    # Runs the block (a C fill that changes the cells one by one in the given
    # rectangle) and then clears the other half of the wide glyphs that it has
    # only half covered. The glyphs to check are read before the call: those
    # that straddle the sides of the rectangle, and with all: true also those
    # inside. A left half that half_at cannot read (nil: since ICH-487 no longer
    # because of a full egcpool) counts as a glyph if the right half is there.
    # After the call the same unreadable cell is still the one from before,
    # except with long_fill (the fill writes an EGC of more than 4 bytes): then,
    # when in doubt, both halves are cleared. The cleanup also runs if the block
    # raises: the C function can fail after it has already changed some cells
    # (full egcpool), and in that case the cleanup also looks for the orphaned
    # right halves in the rectangle. On a plane with a bitmap the halves are
    # read from the framebuffer (fb_half, ICH-669): there ncplane_at_yx_cell
    # always fails, but the cell blitters, polyfill and gradient write the cells
    # (blit.c:1107-1215, fill.c:36-41). Without internals (a library other than
    # 3.0.18) the check does not see the glyphs and the halves stay.
    def keep_glyphs_whole(ptr, top, left, height, width, all: false, long_fill: false)
      ys = top...(top + height)
      xs = all ? ((left - 1)...(left + width)) : [left - 1, left + width - 1]
      bitmap = bitmap_internals(ptr)
      wide = wide_cells(ptr, ys, xs) if all
      glyphs = ys.flat_map { |y| (wide ? wide[y] : xs).select { |x| glyph_at?(ptr, y, x, bitmap) }.map { |x| [y, x] } }
      done = false
      rc = yield
      done = true
      rc
    ensure
      # the size after the block; ptr_of reads the plane again without dims and to_ptr, which on a plane received by
      # Visual would be user methods, and raises ClosedError if the block has closed it (ICH-789)
      rows, cols = WriteState.new(Util.ptr_of(self, Plane, "plane")).dims if glyphs
      glyphs&.each do |y, x|
        next if y >= rows || x + 1 >= cols

        left_half = glyph_half(ptr, y, x, bitmap) || (long_fill ? nil : :left)
        right_half = glyph_half(ptr, y, x + 1, bitmap)
        next if left_half == :left && right_half == :right

        [(x if left_half != :none), (x + 1 if right_half == :right)].compact.each do |cx|
          Util.check!(FFI.ncplane_erase_region(ptr, y, cx, 1, 1), PlaneError, "ncplane_erase_region")
        end
      end
      clear_orphan_halves!(ptr, ys, left..(left + width)) if glyphs && !done
    end

    # For each row of ys, the columns x of xs (a range) whose cell x + 1 is wide
    # (width >= 2) in the framebuffer, read from the private fields with one
    # copy per row of only the cells of the rectangle (ICH-556): the only ones
    # where glyph_at? can be true, because ncplane_at_yx_cell copies width from
    # the cell of the framebuffer (notcurses.c:296-297, internal.h:913). Row y
    # is in the physical row (y + logrow) % leny (internal.h:486-495). nil
    # without internals, on a plane with a bitmap (a decision made in the plan
    # of ICH-556) or if the size changes between two rows: glyph_at? then reads
    # every cell. A trap handler that resizes the plane between two rows would
    # cause a read past the framebuffer: the size is read again before each
    # copy, and the window between the check and the copy of the same row
    # remains.
    # @return [Hash{Integer => Array<Integer>}, nil]
    def wide_cells(ptr, ys, xs)
      st = internals(ptr)
      return if st.nil? || !st[:sprite].null?

      rows = st[:leny]
      cols = st[:lenx]
      first = xs.min + 1 # the cell x + 1 of the first column
      count = [xs.max + 1, cols - 1].min - first + 1
      return if count <= 0 # the plane has shrunk after the rectangle was cropped (trap)

      ys.to_h do |y|
        return nil unless st[:leny] == rows && st[:lenx] == cols

        offset = ((((y + st[:logrow]) % rows) * cols) + first) * CELL_BYTES
        widths = st[:fb].get_bytes(offset, count * CELL_BYTES).unpack(CELL_WIDTH * count)
        [y, (widths.max < 2) ? [] : (0...count).select { |i| widths[i] >= 2 }.map { |i| first + i - 1 }]
      end
    end

    # true if (y, x + 1) is a right half and (y, x) is its left half, or a cell
    # that notcurses cannot read. bitmap as in glyph_half.
    def glyph_at?(ptr, y, x, bitmap)
      # size read with the FFI and ptr: on a received plane, dim_x could be a redefined method (ICH-789)
      x >= 0 && x + 1 < FFI.ncplane_dim_x(ptr) && glyph_half(ptr, y, x + 1, bitmap) == :right &&
        glyph_half(ptr, y, x, bitmap) != :none
    end

    # Private fields of ptr (Internals) if the plane has a bitmap, nil otherwise or without internals: for
    # keep_glyphs_whole, which on a plane with a bitmap reads the halves with fb_half (ICH-669).
    def bitmap_internals(ptr)
      st = internals(ptr)
      st unless st.nil? || st[:sprite].null?
    end

    # half_at, or fb_half if bitmap (bitmap_internals) is present.
    def glyph_half(ptr, y, x, bitmap) = bitmap ? fb_half(bitmap, y, x) : half_at(ptr, y, x)

    # half_at read from the framebuffer of st (Internals), without ncplane_at_yx_cell, which on a plane with a bitmap
    # fails and writes an error in the C log (notcurses.c:273-277): width >= 2 with gcluster other than 0 is a left
    # half, with gcluster equal to 0 a right half, like nccell_wide_left_p and nccell_wide_right_p. Row y is in the
    # physical row (y + logrow) % leny (internal.h:486-495). The size is read again before the copy of the cell: a trap
    # handler that resizes the plane between the check and the copy remains possible, as in wide_cells. nil outside the
    # plane.
    def fb_half(st, y, x)
      rows = st[:leny]
      cols = st[:lenx]
      return nil unless y >= 0 && y < rows && x >= 0 && x < cols

      offset = ((((y + st[:logrow]) % rows) * cols) + x) * CELL_BYTES
      gcluster, width = st[:fb].get_bytes(offset, CELL_BYTES).unpack(CELL_HALF)
      return :none if width < 2

      gcluster.zero? ? :right : :left
    end

    # On a scrolling stdplane every newline ("\n" or an automatic wrap) runs a
    # render inside ncplane_put (notcurses.c:1981-1984), which shrinks the
    # stdplane if the terminal has shrunk: the rest of the same C call would
    # write on an orphaned half. If the block returns true (the write can go to
    # the next row), ncpile_render first brings the stdplane to the size of the
    # terminal (render.c:1579). The render can change the size: the state is
    # read again.
    def sync_scrolling_stdplane!(ptr, state)
      return unless scrolling_stdplane?(state) && yield

      render_before_wrap!(ptr)
      state.forget!
    end

    # +ncpile_render+ of the pile of ptr: first the check of the margins of the
    # context (ICH-816), then the errors of the resize callbacks and of the C
    # function.
    def pile_render!(ptr)
      @context.check_margins!
      rc = @context.stdplane.keeping_row_end { FFI.ncpile_render(ptr) }
      @context.raise_callback_errors!
      @context.margins_crossed!("ncpile_render") if rc.negative?
      Util.check!(rc, RenderError, "ncpile_render")
    end

    # Draws the pile of ptr and writes it to the terminal. Like Context#render:
    # ncpile_render (resize callbacks) outside the gate, only the rasterize goes
    # through it. After a signal the rasterize resizes the stdplane too, also
    # from another pile (render.c:1538-1541).
    def draw_pile!(ptr)
      rc = @context.stdplane.keeping_row_end do
        pile_render!(ptr)
        Guard.exclusive(@context.release_gvl?, veto: @context.raster_veto) do |free|
          free ? FFI.ncpile_rasterize_nogvl(ptr) : FFI.ncpile_rasterize(ptr)
        end
      end
      @context.raise_callback_errors!
      Util.check!(rc, RenderError, "ncpile_rasterize")
    end

    # true on a scrolling stdplane: every newline, even an automatic one and
    # even away from the last row, calls notcurses_render inside ncplane_put
    # (notcurses.c:1981-1984), that is, it writes a frame to the terminal.
    # putegc and putc ask for this at every call: whether the plane is the
    # stdplane never changes, and the context is asked only once
    # (benchmark/plane_writes.rb).
    def scrolling_stdplane?(state) = on_stdplane? && state.scrolling?

    # true if the plane is the stdplane; the context is asked only once.
    def on_stdplane?
      @on_stdplane = address == @context.stdplane.address if @on_stdplane.nil?
      @on_stdplane
    end

    # Body of {#scrollup}, inside the Guard.run of the caller: {#puttext} calls
    # it from its own, because a nested scrollup counts as two operations and
    # would always hold the GVL. On the stdplane the C function also calls
    # notcurses_render (notcurses.c:1810-1811): the write of the frame, and the
    # resize callbacks (veto). release says whether the call can release the
    # GVL.
    def scroll_lines!(ptr, lines, release)
      rc = Guard.exclusive(release, veto: @context.resize_veto) do |free|
        @context.check_margins! if on_stdplane? # before the cursor, which without the scroll stays where it was
        r = scroll_rows!(ptr, lines, free)
        @context.raise_callback_errors!
        r
      end
      Util.check!(rc, PlaneError, "ncplane_scrollup")
    end

    # Scrolls the plane by lines rows from its last row, inside Guard.exclusive.
    # When the terminal scrolls too, the rows go one at a time, for at most the
    # height of the plane: with more rows in one call the second rasterize of
    # {#scroll_terminal!} would draw the plane, still in its place, on the rows
    # that have moved, and emit_scrolls_track counts a cursor move that indn
    # does not do (internal.h:1874). After that the plane is empty, and the
    # other rows only move its children.
    # @return [Integer] the return value of the C function
    def scroll_rows!(ptr, lines, free)
      scroll = lambda do |n|
        FFI.ncplane_cursor_move_yx(ptr, dim_y - 1, 0)
        free ? FFI.ncplane_scrollup_nogvl(ptr, n) : FFI.ncplane_scrollup(ptr, n)
      end
      return scroll.call(lines) unless on_stdplane?

      if @context.scroll_mode == :terminal
        [lines, dim_y].min.times do
          rc = scroll_in_step!(ptr, free, -> { scroll.call(1) }) { 1 }
          lines -= 1
          return rc if rc.negative? || lines.zero?
        end
      end
      scroll_in_step!(ptr, free, -> { scroll.call(lines) }, terminal: false) { lines }
    end

    # Runs call, a C call that scrolls the stdplane by the rows that the block
    # gives and then renders it, so that the terminal shows the plane afterwards
    # (ICH-603, ICH-823; see {Context#scroll_mode}). scroll_down adds 1 to the
    # scrolls of the pile for each row (notcurses.c:1778), and the render scrolls
    # the terminal by that number: from -rows it gets to 0, and the render only
    # writes the cells that change. With the mode :terminal the terminal scrolls
    # first, unless terminal is false. Without rows, and without a mode, only
    # call runs.
    #
    # The number of rows must be the exact one: a render with scrolls below 0
    # forgets the last frame (scroll_lastframe, render.c:950-957) and leaves on
    # the screen the cells that the plane no longer has. The block reads the
    # plane again after each render, which can resize it.
    #
    # A +trap+ handler that renders, or a terminal that changes size, between
    # the first write of scrolls and the end of call leaves a wrong row on the
    # screen until {Context#refresh} (accepted window).
    # @return [Integer] the return value of call
    def scroll_in_step!(ptr, free, call, terminal: true)
      mode = @context.scroll_mode if yield.positive?
      pile = pile_internals(ptr) if mode
      return call.call unless pile

      begin
        scroll_terminal!(ptr, pile, free) { yield } if terminal && mode == :terminal
        pile[:scrolls] = -yield
        call.call
      ensure
        pile[:scrolls] = 0
      end
    end

    # Scrolls the terminal by one row, before the stdplane scrolls, with the C
    # code: the first render and rasterize leave nothing to write, so the
    # rasterize with scrolls 1 only scrolls the terminal, and the render with
    # scrolls 1 moves up the last frame of notcurses (render.c:1572). These two
    # go together: an asynchronous exception arrives after both. The errors of
    # the rasterize do not count, as in the render inside ncplane_put. The block
    # gives the rows of the call, as in {#scroll_in_step!}.
    #
    # After a signal the rasterize refreshes, and can resize the pile
    # (render.c:1538-1541): the next rasterize would read the cells of the last
    # render with the new size (SIGSEGV), and the text would fall on the wide
    # glyphs cut on the edge. The first two start again until the size stays.
    def scroll_terminal!(ptr, pile, free)
      raster = -> { @context.stdplane.keeping_row_end { free ? FFI.ncpile_rasterize_nogvl(ptr) : FFI.ncpile_rasterize(ptr) } }
      size = -> { [pile[:dimy], pile[:dimx]] }
      loop do
        render_before_wrap!(ptr)
        rendered = size.call
        raster.call
        break if size.call == rendered
      end
      return if yield.zero? # the terminal has grown: the cursor is no longer in the last row

      Thread.handle_interrupt(Object => :never) do
        pile[:scrolls] = 1
        raster.call
        pile[:scrolls] = 1
        render_before_wrap!(ptr)
      end
    end

    # {#pile_render!} right before a C call that can wrap: if the terminal has
    # changed size, the render resizes the stdplane.
    def render_before_wrap!(ptr)
      pile_render!(ptr)
      clear_cut_glyphs!(ptr)
    end

    # Private fields of the pile of ptr; nil without internals, or if they do
    # not match the pointer of the context.
    def pile_internals(ptr)
      Guard.run do
        next unless (st = internals(ptr))

        pile = PileInternals.new(st[:pile])
        pile if pile[:nc] == @context.to_ptr
      end
    end

    # Rows by which +ncplane_scrollup_child+ scrolls the stdplane, and then
    # renders it; 0 if it does not. The C function returns earlier with a child
    # that is not a descendant or is fixed, with a child that does not go past
    # the edge and without scrolling (notcurses.c:1798-1837). fixedbound is a
    # private field: with another library a fixed child counts like the others.
    def scrollup_child_rows(ptr, cptr)
      return 0 unless on_stdplane? && FFI.ncplane_scrolling_p(ptr) && FFI.ncplane_descendant_p(cptr, ptr) != 0 &&
        !internals(cptr)&.[](:fixedbound)

      [FFI.ncplane_abs_y(cptr) + FFI.ncplane_dim_y(cptr) - dim_y, 0].max
    end

    # true if the newline of a write on the scrolling stdplane can release the
    # GVL: release_gvl: true and no other Ruby thread that is computing
    # ({Plane.computing_elsewhere?}, ICH-611). Guard.exclusive adds its own
    # conditions (no other thread in the wrapper, veto).
    def line_release? = @context.release_gvl? && !Plane.computing_elsewhere?

    # true if text, written from column col of a plane of width cols, goes to
    # the next row before its first EGC: "\n", or the EGC does not fit in the
    # row (ncplane_put, notcurses.c:1876-1908). width is the width of the EGC;
    # if it is not given, it is needed only in the last column, and like the C
    # code the method takes it from the first codepoint (utf8_egc_len,
    # egcpool.h:148-150). A wrong prediction costs time, because the twin is the
    # same C function, or leaves the terminal to the C code ({#egc_scrolls}).
    def line_break?(text, col, cols, width: nil)
      return true if text.start_with?("\n") || col >= cols
      return false if col < cols - 1

      (width || FFI.ncstrwidth(text.byteslice(0, 4).force_encoding(Encoding::UTF_8)[0], nil, nil)) > 1
    end

    # true if a single EGC, width columns wide, written in column tx (-1 =
    # cursor), wraps on the scrolling stdplane ({#putegc}, {#putc}). Scrolling,
    # a read from C, comes last: almost always the EGC does not wrap (review of
    # PR #51).
    def egc_line_break?(egc, tx, state, width)
      on_stdplane? && line_break?(egc, tx.negative? ? state.cursor[1] : tx, state.cols, width: width) && state.scrolling?
    end

    # Runs the C call of a write that goes to the next row on the scrolling
    # stdplane, that is, one that writes a frame (ICH-611). The block receives
    # free from Guard.exclusive: true = call the _nogvl twin. The veto of the
    # user resize callbacks applies as for {#scrollup}: the render of the C code
    # calls them. The errors of the callbacks are raised inside the gate, as
    # there.
    def line_break_call
      Guard.exclusive(line_release?, veto: @context.resize_veto) do |free|
        @context.check_margins!
        rc = yield free
        @context.raise_callback_errors!
        rc
      end
    end

    # {#line_break_call} for the C write of the EGC at the start of text, width
    # columns wide, at (y, x) (-1 = cursor): with {#scroll_in_step!}, because
    # from the last row the stdplane scrolls.
    def egc_break_call(ptr, text, y, x, width: nil)
      line_break_call do |free|
        call = lambda do
          # the last render before the call can leave the cursor past the last column ({#keeping_row_end}), or a single
          # column, where ncplane_put would write the right half of a wide glyph past the end of the row
          # (notcurses.c:1957-1976)
          if text.start_with?("\n") then one_newline!(ptr, y, x, WriteState.new(ptr))
          elsif line_break?(text, 0, FFI.ncplane_dim_x(ptr), width: width) then wide_in_one_column!
          end
          yield free
        end
        scroll_in_step!(ptr, free, call) { egc_scrolls(ptr, text, y, x, width) }
      end
    end

    # Before a "\n" written at (y, x) (-1 = cursor): with the cursor past the
    # last column the C code runs it as two newlines (notcurses.c:1891 and 1906,
    # see {#putstr}), so the cursor goes to the last column.
    def one_newline!(ptr, y, x, state)
      return unless x == -1 && state.cursor[1] == state.cols

      Util.check!(FFI.ncplane_cursor_move_yx(ptr, y, state.cols - 1), PlaneError, "ncplane_cursor_move_yx")
      state.forget_cursor!
    end

    # Rows by which ncplane_put scrolls the stdplane for that EGC, 0 or 1
    # (notcurses.c:1876-1908): an automatic wrap goes down from the row of the
    # cursor, before the move to y; "\n" goes down from y. {#one_newline!} never
    # leaves both to the same call.
    def egc_scrolls(ptr, text, y, x, width)
      state = WriteState.new(ptr)
      row, col = state.cursor
      row = y if text.start_with?("\n") && !y.negative?
      col = x unless x.negative?
      (row == state.rows - 1 && line_break?(text, col, state.cols, width: width)) ? 1 : 0
    end

    # Writes str from the point (y, x) (-1 = cursor) on the scrolling stdplane,
    # like FFI.ncplane_putstr_yx (inline_reimpl.rb): one ncplane_putegc_yx per
    # EGC, with the rest of the string, moving forward by the bytes that the C
    # function has consumed, so that the string is never split (the
    # segmentations of Ruby and of the C code differ). The wrapper keeps track
    # of the column: the EGC that goes to the next row ({#line_break?}) goes
    # through {#egc_break_call}, the others hold the GVL. After a newline it
    # reads the cursor and the size again: the render can shrink the stdplane.
    # width is the number of columns of str, measured by the caller: when the
    # rest fits in the row, it writes it all at once.
    # @return [Integer] columns written; like ncplane_putstr_yx, negative if the
    #   C function fails
    def put_breaking_lines(ptr, y, x, str, state, width)
      col = x.negative? ? state.cursor[1] : x
      cols = state.cols
      used = ::FFI::MemoryPointer.new(:size_t)
      bytes = str.b
      off = 0
      ret = 0
      while off < bytes.bytesize
        rest = bytes.byteslice(off..)
        breaks = line_break?(rest, col, cols)
        # "\n" is only at the start of a segment (text_segments): if the rest fits in the row no other EGC goes to the
        # next row, and the loop of ncplane_putstr_yx is enough, without a prediction per EGC (review of PR #51)
        if !breaks && col + width - ret <= cols
          rc = FFI.ncplane_putstr_yx(ptr, y, x, rest)
          return rc.negative? ? rc - ret : ret + rc
        end
        rc = if breaks
          egc_break_call(ptr, rest, y, x) do |free|
            free ? FFI.ncplane_putegc_yx_nogvl(ptr, y, x, rest, used) : FFI.ncplane_putegc_yx(ptr, y, x, rest, used)
          end
        else
          FFI.ncplane_putegc_yx(ptr, y, x, rest, used)
        end
        return -ret if rc.negative?

        bytes_used = used.read(:size_t)
        break if bytes_used.zero?

        y = x = -1
        off += bytes_used
        ret += rc
        if breaks
          state.forget!
          # that render can cut the wide glyphs on the edge: ncplane_put on a left half in the last column also empties
          # the cell after it (notcurses.c:1920-1930), in the row below or past the framebuffer (ICH-875)
          clear_cut_glyphs!(ptr, size: state.dims)
          col = state.cursor[1]
          cols = state.cols
        else
          col += rc
        end
      end
      ret
    end

    # Draws from the cursor the line of {#hline} that wraps on the scrolling
    # stdplane, like +ncplane_hline_interp+ (notcurses.c:2162-2216), which
    # renders at each wrap inside a single call: a terminal that shrinks there
    # leaves the halves of the wide glyphs on the edge to the rest of the line
    # (ICH-875). Here each wrap is a call of its own, and the halves are cleared
    # before each piece of a row. Runs inside {#line_break_call}: with free only
    # the cells that wrap, which render, release the GVL.
    # @return [Integer] len; negative if the C function fails
    def put_breaking_hline(ptr, nc, len, c1, c2, free)
      drawn = 0
      while drawn < len
        state = WriteState.new(ptr)
        clear_cut_glyphs!(ptr, size: state.dims)
        room = state.cols - state.cursor[1]
        wraps = room < 1
        @context.check_margins! if wraps
        release = wraps && free && !Plane.computing_elsewhere? # asked at each wrap, like {#line_release?}
        stop = wraps ? drawn + 1 : [drawn + room, len].min
        while drawn < stop
          count = (c1 == c2) ? stop - drawn : 1
          color = interp_color(c1, c2, drawn, len)
          rc = if release then FFI.ncplane_hline_interp_nogvl(ptr, nc, count, color, color)
          else FFI.ncplane_hline_interp(ptr, nc, count, color, color)
          end
          return rc if rc.negative?

          drawn += count
        end
      end
      clear_cut_glyphs!(ptr)
      len
    end

    # Channels of the cell i of a line of len cells from c1 toward c2, as
    # +ncplane_hline_interp+ computes them (notcurses.c:2168-2209): the C
    # division truncates toward zero, and a color stays the default one only if
    # it is the default in both.
    def interp_color(c1, c2, i, len)
      color = (c1 | c2) & ((FFI::NC_BGDEFAULT_MASK << 32) | FFI::NC_BGDEFAULT_MASK)
      [0, 8, 16, 32, 40, 48].each do |shift|
        start = (c1 >> shift) & 0xff
        step = (((c2 >> shift) & 0xff) - start) * i
        color |= (start + ((step - step.remainder(len)) / len)) << shift
      end
      color
    end

    # true if the cell (y, x) is the left half of a wide glyph.
    def wide_left?(ptr, y, x) = half_at(ptr, y, x) == :left

    # Cell with the content of an nccell bound to the egcpool of the plane ptr.
    def cell_content(ptr, cell)
      Cell.from_c(FFI.nccell_extended_gcluster(ptr, cell) || +"", cell[:stylemask], cell[:channels], cell[:width])
    end

    # --- output helpers ---

    # Text to write: a UTF-8 String without the characters that notcurses 3.0.18
    # writes badly (see {#putstr}). The text is split into graphemes at most
    # once, only if needed (regional indicators, zero-width characters): the
    # code that writes reuses the graphemes (ICH-594). A single scan looks for
    # the rejected characters; if it finds a suspect one, the checks, in order,
    # tell which one it is.
    # With measure: false it skips the search for the pieces of width 0 and for
    # those that are too long: the code that passes to C pieces other than those
    # of {#putstr} does that search ({#puttext} per row, Menu on the whole
    # name).
    # @return [Array(String, Array<String>, Hash)] the text, its grapheme
    #   clusters and the columns of the graphemes that it has measured (see
    #   {#zero_width_segments!}); nil in place of the last two if the text did
    #   not require them
    def output_text!(ptr, text, name, graphemes = nil, measure: true)
      str = Util.string!(text, name)
      ascii = str.ascii_only?
      if (ascii ? str : str.b).match?(TEXT_SUSPECTS)
        raise ArgumentError, "#{name} contains a TAB: expand it first (for example with String#gsub)" if str.include?("\t")
        raise ArgumentError, "#{name} contains a control character" if str.match?(/(?!\n)\p{Cc}/)
        raise ArgumentError, "#{name} contains U+2028 or U+2029, which notcurses truncates to one byte" if str.match?(/[\u2028\u2029]/)

        graphemes ||= str.grapheme_clusters if str.match?(Util::REGIONAL_INDICATOR)
        Util.lone_regional_indicator!(str, name, graphemes)
      end
      return [str, graphemes, nil] if ascii || !measure

      if str.bytesize > Util::MAX_EGC_BYTES
        graphemes = write_graphemes(str, graphemes)
        text_segments(str, graphemes).each { |seg, _| long_pieces!(ptr, seg) }
      end
      return [str, graphemes, nil] unless zero_width_candidate?(str)

      graphemes ||= str.grapheme_clusters
      [str, graphemes, zero_width_segments!(ptr, text_segments(str, graphemes), name)]
    end

    # Rejects seg, a String that the write passes to the C code
    # ({#text_segments}), if one of its pieces does not fit in the egcpool
    # (ICH-794). A piece of the C code can be much longer than a grapheme of
    # Ruby: libunistring can know combining marks that Ruby does not know (U+0897
    # on Ruby 3.1-3.4). An ASCII segment has only pieces of 1 byte. When the
    # rest of the segment is within the limit, no piece can exceed it anymore.
    # @raise [ArgumentError] if a piece exceeds the limit (from {#nc_pieces})
    def long_pieces!(ptr, seg)
      rest = seg.bytesize
      return if rest <= Util::MAX_EGC_BYTES || seg.ascii_only?

      nc_pieces(ptr, seg) do |piece, _width|
        rest -= piece.bytesize
        break if rest <= Util::MAX_EGC_BYTES
      end
    end

    # true if str has a codepoint from which notcurses can get a piece of width
    # 0: a piece has the columns of its first character with a wcwidth other
    # than 0, and a negative wcwidth counts as 1 (egcpool.h:134-150), so a piece
    # of width 0 has only characters with wcwidth 0. It uses wcwidth, like the C
    # code, and not the Unicode categories of Ruby, which do not contain U+3164
    # and U+FFA0 (letters with wcwidth 0) and change with the version of Ruby
    # (ICH-683). A codepoint with a negative wcwidth is a candidate too, for the
    # ASCII locale: there every non-ASCII character gives -1, and nccell_load
    # rejects it. The ASCII characters are skipped: a control character has
    # wcwidth -1, but the text arrives without control characters except "\n".
    def zero_width_candidate?(str)
      str.each_codepoint.any? { |cp| cp >= 0x80 && !FFI.wcwidth(cp).positive? }
    end

    # Byte offset in str after the last candidate codepoint (see
    # {#zero_width_candidate?}), nil if there is none. It searches from the end:
    # usually the last candidate is near the end of the segment.
    def zero_width_end(str)
      tail = 0
      str.reverse.each_codepoint do |cp|
        size = case cp
        when 0...0x80 then 1
        when 0x80...0x800 then 2
        when 0x800...0x10000 then 3
        else 4
        end
        return str.bytesize - tail if cp >= 0x80 && !FFI.wcwidth(cp).positive?

        tail += size
      end
      nil
    end

    # Rejects a text that notcurses writes with a piece of width 0: when it
    # writes the piece in the row, the C code puts it in a cell of its own and
    # moves the cursor by one column (notcurses.c:1957), which ncstrwidth does
    # not count; with the cursor at the end of the row (x == columns) a piece of
    # width 0 does not wrap (notcurses.c:1876-1890) and ncplane_cursor_move_yx
    # rejects it (notcurses.c:1903 and 749), after the text before it has
    # already been written. segments are the pieces of {#text_segments} that the
    # write passes to the C code: the C code splits them one by one from the
    # first byte (notcurses.h:2277-2296), and a piece ends when a character
    # breaks from the first character of the piece, not from the previous one
    # (egcpool.h:123): a grapheme of Ruby measured on its own can give different
    # pieces. A segment without candidates is not loaded; in a segment of more
    # than one grapheme the measurement stops after the piece of the last
    # candidate, because a piece of width 0 starts with a candidate. A segment
    # of a single short grapheme already measured in the call is not loaded
    # again (ICH-594).
    # @return [Hash{String => Integer}] the columns of each segment of a single
    #   grapheme that it has measured, that is, the sum of its pieces:
    #   ncstrwidth adds them up in the same way (notcurses.c:3304-3326), and the
    #   code that writes does not measure the grapheme again
    def zero_width_segments!(ptr, segments, name)
      columns = {}
      segments.each do |seg, single|
        next if seg.ascii_only?

        if single
          next if seg.bytesize <= 32 && columns.key?(seg)
          next unless zero_width_candidate?(seg)
        else
          last = zero_width_end(seg)
          next unless last
        end

        cols = 0
        off = 0
        read = nc_pieces(ptr, seg) do |piece, width|
          if width.zero?
            raise ArgumentError, "#{name}: notcurses 3.0.18 writes #{Util.egc_label(piece)} (in #{Util.egc_label(seg)}) " \
                                 "as a zero-width character, in a cell of its own"
          end

          cols += width
          off += piece.bytesize
          break off if !single && off >= last
        end
        raise ArgumentError, "#{name}: notcurses does not accept #{Util.egc_label(seg)}" if read < (single ? seg.bytesize : last)

        columns[seg] = cols if single
      end
      columns
    end

    # Passes to the block the pieces into which notcurses splits str
    # (+nccell_load+), with their columns. A piece of more than 4 bytes that the
    # egcpool of the plane has no room to load is loaded on a temporary plane
    # with an empty pool: the segmentation does not depend on the pool, and the
    # room for the write is checked by the C code, which first releases the EGCs
    # of the cells that it overwrites (ICH-533). The text arrives as valid UTF-8
    # and without control characters: so +nccell_load+ fails only in
    # +egcpool_stash+, for a piece of more than 4 bytes (+pool_blit_direct+,
    # internal.h:1447-1468). The text is copied once into a buffer with the
    # final NUL, and each +nccell_load+ receives the pointer to the next piece:
    # passing the rest of the text as a String would copy it for each piece,
    # with a time that grows with the square of the number of pieces (ICH-683).
    # The C code sees at most {Util::MAX_EGC_BYTES} bytes at a time: a longer
    # piece never fits in the egcpool, and with an empty pool the process would
    # end with a SIGSEGV. A str of SPARE_BYTES bytes or more is loaded directly
    # on the temporary plane: the measurement of a text that is then rejected
    # would make the egcpool of ptr grow, up to 16 MiB, and it would stay that
    # way until an erase (ICH-794). A shorter str (also a segment of a long
    # text) fits in the first SPARE_BYTES bytes of the pool, those that every
    # EGC of more than 4 bytes allocates, and is not worth the cost of a plane.
    # @return [Integer] bytes read: fewer than str.bytesize if notcurses rejects
    #   a piece; the value of the break, if the block exits with break
    # @raise [ArgumentError] if a piece does not fit in any egcpool (more than
    #   Util::MAX_EGC_BYTES bytes)
    def nc_pieces(ptr, str)
      cell = FFI::NcCell.new
      target = (str.bytesize < SPARE_BYTES) ? ptr : spare_plane(ptr) # the cell is released on its own plane
      buf = ::FFI::MemoryPointer.from_string(str)
      off = 0
      while off < str.bytesize
        cut = egc_window_end(str, off)
        len = load_piece(target, cell, buf, off, cut)
        if cut && len == cut - off && !piece_ends_at?(target, str, off, cut)
          raise ArgumentError, "a character of #{Util::MAX_EGC_BYTES + 1} bytes or more, which starts with " \
                               "#{str.byteslice(off, 16).scrub("").inspect}, does not fit in the egcpool of notcurses (16 MiB)"
        end
        unless len.positive?
          break unless target.equal?(ptr) && str.bytesize - off > 4

          target = spare_plane(ptr) # the failed load has already released the cell
          next
        end
        yield str.byteslice(off, len), cell[:width]
        off += len
      end
      off
    ensure
      FFI.nccell_release(target, cell) if cell
      FFI.ncplane_destroy(target) unless target.nil? || target.equal?(ptr)
    end

    # Byte of str where {#nc_pieces} puts a temporary NUL, so that the C code
    # sees at most Util::MAX_EGC_BYTES bytes from off: the first byte of a
    # character, so that the C code does not read a cut character. nil if the
    # rest of the text is shorter.
    def egc_window_end(str, off)
      return if str.bytesize - off <= Util::MAX_EGC_BYTES

      cut = off + Util::MAX_EGC_BYTES
      cut -= 1 while (str.getbyte(cut) & 0xC0) == 0x80
      cut
    end

    # true if the piece that starts at byte off ends at byte cut even without
    # the temporary NUL. utf8_egc_len (egcpool.h:104-154) decides the end from
    # three facts: the first character of the piece (prevw), a ZWJ already seen
    # (injoin: after it, every character joins) and a variation selector, which
    # ends the piece and is part of it. The probe has the first character, a ZWJ
    # if the piece has one in the middle, the last character before cut and the
    # one at cut: the C code splits the probe before its last character if and
    # only if it splits the whole piece there. The probe has at most 15 bytes.
    def piece_ends_at?(ptr, str, off, cut)
      first = str.byteslice(off, 4).scrub("")[0]
      last = str.byteslice(cut - 4, 4).scrub("")[-1]
      after = str.byteslice(cut, 4).scrub("")[0]
      middle = str.byteslice(off + first.bytesize, cut - off - first.bytesize - last.bytesize)
      probe = "#{first}#{"\u200D" if middle.include?("\u200D")}#{last}#{after}"
      nc_pieces(ptr, probe) { |piece, _| break piece.bytesize == probe.bytesize - after.bytesize } == true
    end

    # nccell_load of the piece that starts at byte off of buf; with cut, the
    # temporary NUL at byte cut stops the C code there, and the byte goes back
    # to what it was even if the call is interrupted.
    def load_piece(target, cell, buf, off, cut)
      return FFI.nccell_load_ptr(target, cell, buf + off) unless cut

      saved = buf.get_uint8(cut)
      begin
        buf.put_uint8(cut, 0)
        FFI.nccell_load_ptr(target, cell, buf + off)
      ensure
        buf.put_uint8(cut, saved)
      end
    end

    # 1x1 child plane of ptr, with an empty egcpool, for {#nc_pieces} and
    # {#single_egc!}: the caller destroys it before a render comes.
    def spare_plane(ptr)
      opts = FFI::NcPlaneOptions.new
      opts[:rows] = 1
      opts[:cols] = 1
      Util.check_ptr!(FFI.ncplane_create(ptr, opts), PlaneError, "ncplane_create")
    end

    # What {#write_text!} derives from the text str, already checked by
    # output_text!, before it writes the text on a plane of width cols: the
    # grapheme clusters, if the text has characters that join, the pieces for
    # the C code and their columns. graphemes are the grapheme clusters of str
    # and columns the columns of the measured graphemes, if output_text! already
    # has them (nil = not segmented).
    #
    # It is outside write_text! because for Ruby a regex search on a long text
    # (since Ruby 3.2) and the split into grapheme clusters (on Ruby 3.1) are
    # waits: an interrupt deferred with Thread.handle_interrupt(Object =>
    # :on_blocking), like the kill of {FdPlane#close}, arrives there. The code
    # that writes more than once ({#puttext}) computes the plan of every write
    # before the first one: after that no waits are left, and the text is not
    # left half written (ICH-227).
    # @return [Array] [grapheme clusters or nil, pieces, columns of the pieces,
    #   cols]
    # @raise [PlaneError] if cols is 1 and str has a character 2 columns wide
    def text_plan(str, graphemes, columns, cols)
      graphemes = write_graphemes(str, graphemes)
      narrow_plane_text!(str, graphemes) if cols == 1
      segments = text_segments(str, graphemes)
      # the columns of a grapheme already measured by output_text! are not measured again
      widths = segments.map { |seg, single| (single && columns&.[](seg)) || Util.segments_width(seg, [seg]) }
      [graphemes, segments, widths, cols]
    end

    # The grapheme clusters with which {#text_segments} splits str for the
    # write: graphemes, if the caller already has them, or those of str if it
    # has characters that join; nil if every codepoint is a grapheme cluster. A
    # single rule for {#text_plan} and for the measurement of the rows of
    # {#puttext}, which must see the same segments as the write (ICH-683).
    def write_graphemes(str, graphemes)
      graphemes || (str.grapheme_clusters if !str.ascii_only? && str.match?(GRAPHEME_JOINERS))
    end

    # Rejects str on a plane 1 column wide, if it has a character 2 columns
    # wide. graphemes are the grapheme clusters of the {#text_plan} of str: nil
    # for a text without characters that join, where every codepoint is a
    # grapheme cluster. It does not split the text and does not search it with a
    # regex, which for Ruby are waits: {#write_text!} also calls it in the
    # middle of the text, after a resize, and there a deferred interrupt would
    # leave the text half written (ICH-227).
    def narrow_plane_text!(str, graphemes)
      wide_in_one_column! if (graphemes || str.each_char).any? { |g| Util.segments_width(g, [g]) > 1 }
    end

    def wide_in_one_column! = raise(PlaneError, "a character of width 2 does not fit in a plane of width 1")

    # Writes str, already checked by output_text!, like {#putstr}. plan is the
    # {#text_plan} of str. state is the state read from the plane: {#puttext}
    # passes it for each row, and the plane is read only once (ICH-594). On
    # planes that neither scroll nor grow the segments read nothing again: the C
    # code moves the cursor by the width written (notcurses.c:1956-1978) and
    # does not change the size. On the others, the state is read again after
    # each segment.
    def write_text!(ptr, str, plan, state, y:, x:, align:, stained:)
      graphemes, segments, widths, planned_cols = plan
      total = widths.sum
      # an x: that is not an Integer is rejected here, with the error of coord!: the prediction of the newline would
      # take it for the cursor, and the stdplane would do the render before the rejection. Integer === and NilClass ===:
      # after the pointer has been read no code of x runs (ICH-773)
      raise TypeError, "x must be Integer, not #{Util.class_name(x)}" unless NilClass === x || Integer === x

      # with align: the text starts from a column where it fits, not from the cursor: if it is not wider than the plane
      # it does not wrap and the render is not needed (ICH-622). If it is wider, text_target! rejects it, but after the
      # render: the terminal may have become wider
      sync_scrolling_stdplane!(ptr, state) do
        str.include?("\n") || total > state.cols - (align ? 0 : x || state.cursor[1])
      end
      # the plane went down to 1 column after text_plan: the scrolling stdplane, in the render just above or in that of a
      # newline, or a plane with autogrow shrunk by a resize callback
      narrow_plane_text!(str, graphemes) if state.cols == 1 && planned_cols != 1
      ty, tx = text_target!(str, total, state, y: y, x: x, align: align, stained: stained) do
        # not Notcurses.strwidth, which searches the text with a regex: a wait, like those of narrow_plane_text!
        first = graphemes ? graphemes.first : str[0]
        Util.segments_width(first, [first])
      end
      written = 0
      last = segments.size - 1
      # every newline of the scrolling stdplane writes a frame: the EGC that goes to the next row can release the GVL
      # (ICH-611)
      breaking = !stained && scrolling_stdplane?(state)
      segments.each_with_index do |(seg, single), i|
        # a plane that scrolls or grows changes its size and cursor at each write, and the scroll of the stdplane runs a
        # render, which can shrink it in the middle of the text
        clear_cut_glyphs!(ptr, size: state.dims) if i.positive? && !state.fixed?
        sy = i.zero? ? ty : -1
        sx = i.zero? ? tx : -1
        one_newline!(ptr, sy, sx, state) if seg.start_with?("\n")
        rc = with_glyph_kept(ptr, seg, sy, sx, state, width: widths[i], single: single) do
          if stained then FFI.ncplane_putstr_stained(ptr, seg)
          elsif breaking then put_breaking_lines(ptr, sy, sx, seg, state, widths[i])
          elsif i.zero? then FFI.ncplane_putstr_yx(ptr, ty, tx, seg)
          else FFI.ncplane_putstr(ptr, seg)
          end
        end
        @context.raise_callback_errors!
        written += rc.abs
        if rc != widths[i]
          raise PlaneError, "putstr: notcurses wrote #{written} of #{total} columns#{egcpool_hint(ptr, seg, rc.abs)}"
        end

        state.advance!(sy, sx, widths[i]) if i < last
      end
      written
    end

    # Pieces into which putstr splits str for the C code: after each grapheme
    # with a character of {Util::JOINS_REST} (notcurses 3.0.18 joins all the
    # rest to that character), before each "\n" and around each EGC of more than
    # 4 bytes, which goes through the pool and is written separately (see
    # {#with_glyph_kept}). Without graphemes (a text without characters that
    # join) every codepoint is a grapheme cluster: the text is split only before
    # "\n".
    # @return [Array<Array(String, Boolean)>] [piece, true if it is a single
    #   grapheme cluster]
    def text_segments(str, graphemes)
      return str.split(/(?=\n)/).map { |seg| [seg, false] } unless graphemes
      # a single grapheme, for example a 6 MB EGC: without copying it and without searching it (ICH-683)
      return [[graphemes.first, true]] if graphemes.size == 1

      # one search in place of one per grapheme, but not on a long text, which can have a grapheme of megabytes: there
      # only the graphemes of at most 4 bytes are searched, because a longer one is already a segment of its own
      joins = str.bytesize >= SPARE_BYTES || str.match?(Util::JOINS_REST)
      segments = []
      seg = +""
      count = 0
      prev_long = false
      graphemes.each do |g|
        long = g.bytesize > 4
        if count.positive? && (g == "\n" || long || prev_long)
          segments << [seg, count == 1]
          seg = +""
          count = 0
        end
        seg << g
        count += 1
        prev_long = long
        next if long || !joins || !g.match?(Util::JOINS_REST)

        segments << [seg, count == 1]
        seg = +""
        count = 0
      end
      segments << [seg, count == 1] if count.positive?
      segments
    end

    # Runs the block, the C write of text at (y, x) (-1 = cursor), and returns
    # its value. With a full egcpool ncplane_put clears the target glyph and
    # gives it the styles and the colors of the plane before it fails
    # (notcurses.c:1914-1953): for a single EGC of more than 4 bytes, the only
    # one that goes through the pool, the wrapper first reads that glyph and, if
    # the write fails, rewrites it and puts the cursor back (review of ICH-533).
    # A write that will go to the next row does not touch the target row. single
    # says whether text is a single grapheme cluster, and width how many columns
    # it takes: the caller already knows them, and the text is not segmented or
    # measured again (ICH-594). The cursor and the columns come from the state
    # that has been read.
    def with_glyph_kept(ptr, text, y, x, state, width:, single:)
      return yield unless single && text.bytesize > 4

      grow_pool!(ptr, text)
      cy, cx = state.cursor
      ty = y.negative? ? cy : y
      tx = x.negative? ? cx : x
      kept = kept_glyph(ptr, ty, tx) if tx + width <= state.cols
      rc = yield
      if kept && rc != width
        # pool_blit_direct writes the width before egcpool_stash (internal.h:1446-1466): after a wide EGC the target
        # cell is left with gcluster 0 and width 2, a right half, and the ncplane_put of the restore would go and clear
        # the cell to its left, which at (0, 0) is outside the framebuffer (notcurses.c:1920-1926). With width > 1 the
        # plane has at least two columns: the 1x1 region is never the whole plane (notcurses.c:2529-2537).
        FFI.ncplane_erase_region(ptr, ty, tx, 1, 1) if width > 1
        restore_glyph!(ptr, kept, cy, cx, state.cols)
      end
      rc
    end

    # [y, column, EGC, styles, channels] of the glyph that covers (y, x); nil on
    # a plane with a bitmap, where the C code rejects the write before it
    # touches the cells. ncplane_at_yx_cell gives "" for an empty cell, where
    # ncplane_at_yx would give the EGC and the styles of the base
    # (notcurses.c:255-264). If it cannot copy the EGC into the full pool, the
    # cell has an EGC of more than 4 bytes: ncplane_at_yx copies it, with
    # strdup, without going through the pool.
    def kept_glyph(ptr, y, x)
      half = half_at(ptr, y, x)
      return nil if half.nil?

      left = (half == :right) ? x - 1 : x
      cell = FFI::NcCell.new
      unless FFI.ncplane_at_yx_cell(ptr, y, left, cell).negative?
        return [y, left, FFI.nccell_extended_gcluster(ptr, cell) || +"", cell[:stylemask], cell[:channels]]
      end

      styles = ::FFI::MemoryPointer.new(:uint16)
      channels = ::FFI::MemoryPointer.new(:uint64)
      egc = Util.take_string(FFI.ncplane_at_yx(ptr, y, left, styles, channels))
      egc && [y, left, egc, styles.read_uint16, channels.read_uint64]
    ensure
      FFI.nccell_release(ptr, cell) if cell
    end

    # Rewrites the glyph of kept_glyph and moves the cursor to (cy, cx), on a
    # plane of cols columns. The C code has already released the old copy
    # (notcurses.c:1925-1929, egcpool.h:172-182): one copy of the glyph fits in
    # the pool, not two. An EGC of more than 4 bytes goes through
    # put_egc_colored, with a single copy; nccell_prime and ncplane_putc_yx
    # would keep two, the nccell and the cell (ICH-591). A shorter EGC, outside
    # the pool, stays on that path.
    def restore_glyph!(ptr, kept, cy, cx, cols)
      y, x, egc, styles, channels = kept
      if egc.bytesize > 4
        put_egc_colored(ptr, y, x, egc, styles, channels)
      else
        cell = FFI::NcCell.new
        FFI.ncplane_putc_yx(ptr, y, x, cell) if FFI.nccell_prime(ptr, cell, egc, styles, channels) == egc.bytesize
      end
      restore_cursor!(ptr, cy, cx, cols)
    ensure
      FFI.nccell_release(ptr, cell) if cell
    end

    # Reason to add to the message of a write of text that failed after cols
    # columns: the EGC where the C code stopped, if it has more than 4 bytes and
    # the egcpool of the plane has no room to load it (ICH-533). The EGCs before
    # it stay written.
    def egcpool_hint(ptr, text, cols = 0)
      stop = text.each_grapheme_cluster.find { |g| (cols -= Notcurses.strwidth(g)).negative? }
      return "" unless stop && stop.bytesize > 4

      cell = FFI::NcCell.new
      FFI.nccell_load(ptr, cell, stop).positive? ? "" : ": the egcpool of the plane (16 MiB) has no room for #{Util.egc_label(stop)}"
    ensure
      FFI.nccell_release(ptr, cell) if cell
    end

    # Takes the egcpool of ptr to 16 MiB before the write of egc, if egc has 8
    # MiB or more (ICH-806). egcpool_grow doubles the pool until the added part
    # alone contains the EGC with its NUL (egcpool.h:47-73): from 8 MiB such an
    # EGC would ask for 32 MiB, over the limit, and the write would fail even
    # with enough room (egcpool.c:27-98). A shorter EGC always finds a doubling
    # that contains it, and an empty pool grows by itself. The size of the pool
    # is not compared with the EGC: the reads of the cells before the write copy
    # EGCs into the pool and can make it grow from 4 to 8 MiB. Two temporary
    # EGCs make the pool grow: one of 8 MiB with the NUL, and a short one, in
    # case the first has filled a pool of 8 MiB that was empty. The pool stays
    # at 16 MiB until an erase, even if the write then fails. A trap handler can
    # run after each load, and erase the plane: release_unused! reads the pool
    # again before each release. Without the private fields nothing happens.
    def grow_pool!(ptr, egc)
      return if egc.bytesize < Util::POOL_BYTES / 2

      grow_frame_pool!
      return if (st = internals(ptr)).nil? || st[:poolsize].zero? || st[:poolsize] == Util::POOL_BYTES

      cells = [FFI::NcCell.new, FFI::NcCell.new]
      load_fillers(ptr, cells)
    ensure
      release_unused!(ptr, cells.map { |cell| cell[:gcluster] }.select { |g| g >> 24 == 1 }) if cells
    end

    # Takes to 16 MiB also the egcpool of the last frame, once for each context:
    # the render copies the EGCs of the cells there, row by row, and an EGC of 8
    # MiB or more after a shorter one stayed an empty cell on the screen,
    # without an error (cell_duplicate_far, internal.h:909-925). No method frees
    # this pool before the context closes: the direct release is enough. The
    # search for room starts from poolwrite, which the temporary EGCs move to the
    # middle of the pool: it goes back to where it was, or the next EGC would
    # divide the free room (egcpool.c:56-97) and the frame would be drawn twice
    # ({Context#complete_frame!}).
    def grow_frame_pool!
      Guard.run do
        pool = @context.frame_pool
        next if pool.nil? || pool[:poolsize] == Util::POOL_BYTES

        ptr = Plane.pointer_for_pool(pool)
        write = pool[:poolwrite]
        cells = [FFI::NcCell.new, FFI::NcCell.new]
        load_fillers(ptr, cells)
      ensure
        if cells
          cells.each { |cell| FFI.nccell_release(ptr, cell) }
          pool[:poolwrite] = write
        end
      end
    end

    # Loads the two temporary EGCs of {#grow_pool!} into cells. The caller
    # creates the cells, and so it can release them after an exception.
    def load_fillers(ptr, cells)
      FFI.nccell_load(ptr, cells[0], "a\u0301#{"\u{1D167}" * ((Util::POOL_BYTES / 8) - 1)}")
      FFI.nccell_load(ptr, cells[1], "a\u{1D167}")
    end

    # Checks where to write a text of total columns and returns [y, x] for the C
    # code (-1 = cursor). The block gives the width of the first character: it
    # is needed only if the text does not fit, and a character is never wider
    # than the text that contains it. With stained it moves the cursor to the
    # starting position. It reads the state from state, only what is needed. The
    # methods that call it are already inside Guard.run.
    def text_target!(str, total, state, y:, x:, align:, stained:)
      ptr = state.ptr
      clear_cut_glyphs!(ptr, size: state.dims)
      rows, cols = state.dims
      newline = str.include?("\n")
      # NilClass === and not nil?: the pointer has already been read, and nil? would be user code (ICH-780)
      row = (NilClass === y) ? state.cursor[0] : coord!(y, "y", rows)
      col = if align
        raise ArgumentError, "align = #{Util.shown(align)} is not valid: use :left, :center or :right" unless TEXT_ALIGNS.include?(align)
        raise ArgumentError, 'align: does not allow "\n"' if newline
        raise PlaneError, "the text (#{total} columns) is wider than the plane (#{cols})" if total > cols

        FFI.notcurses_align(cols, Util.placement_align_value(align), total) # like halign, without rereading the columns
      else
        (NilClass === x) ? state.cursor[1] : coord!(x, "x", cols)
      end
      raise PlaneError, '"\n" requires a plane that scrolls (scrolling = true)' if newline && !state.scrolling?

      if total > cols && (width = yield) > cols
        raise PlaneError, "a character of width #{width} does not fit in the plane of width #{cols}"
      end

      explicit_x = !(NilClass === x && NilClass === align)
      if explicit_x && col + total > cols && (width = yield) + col > cols
        raise PlaneError, "the character of width #{width} does not fit in the row from column #{col}"
      end
      if (col >= cols || col + total > cols) && (stained || state.fixed?)
        raise PlaneError, "the text (#{total} columns) does not fit in the row from column #{col} (plane width #{cols})"
      end
      return [(NilClass === y) ? -1 : row, explicit_x ? col : -1] unless stained

      raise ArgumentError, 'stained: does not allow "\n"' if newline

      cy, cx = state.cursor
      unless row == cy && col == cx
        Util.check!(FFI.ncplane_cursor_move_yx(ptr, row, col), PlaneError, "ncplane_cursor_move_yx(#{row}, #{col})")
        state.move_to(row, col)
      end
      [-1, -1]
    end

    # Like Util.integer!(value, name, 0...limit), without creating the range
    # when the value is valid. Integer ===, as in Util.integer! (ICH-773).
    def coord!(value, name, limit)
      (Integer === value && value >= 0 && value < limit) ? value : Util.integer!(value, name, 0...limit)
    end

    # Checks the EGC of {#putegc} and returns the UTF-8 text and its columns. An
    # EGC of at most 4 bytes that has already passed all the checks is
    # remembered in the context (see {Context#checked_egcs}): the next time it
    # is not checked again. An EGC that raises an error is never remembered.
    # @return [Array(String, Integer)]
    def egc_to_write!(ptr, egc, stained)
      checked = @context.checked_egcs
      # String === and a core copy, also as the result: with a subclass or a singleton method the lookup would call the
      # user eql?, and the user String would reach the C code (ICH-780)
      if String === egc
        key = String.new(egc)
        # a printable ASCII character, as in line_cell!: nothing to check, 1 column wide, and never in the cache
        printable = key.bytesize == 1 && key.ascii_only? && key.match?(PRINTABLE_ASCII_CHAR)
        cols = printable ? 1 : checked[key]
        if cols
          Util.bool!(stained, "stained")
          return [key, cols]
        end
      end

      text, graphemes = Cell.egc_with_graphemes!(egc, "egc")
      raise ArgumentError, "empty egc: a character is required" if text.empty?

      # a printable ASCII character: nothing to check, 1 column wide
      ascii = text.match?(PRINTABLE_ASCII_CHAR)
      output_text!(ptr, text, "egc", graphemes) unless ascii
      Util.bool!(stained, "stained")
      return [text, 1] if ascii

      cols = single_egc!(ptr, text)
      if text.bytesize <= 4
        checked.clear if checked.size >= 4096
        checked[text] = cols
      end
      [text, cols]
    end

    # Checks that notcurses reads text as a single EGC (+nccell_load+), and
    # returns its columns: they are those that +ncstrwidth+ adds up over the
    # pieces (notcurses.c:3304-3326), without a second call (ICH-594).
    def single_egc!(ptr, text)
      pieces = 0
      cols = 0
      read = nc_pieces(ptr, text) do |_piece, width|
        pieces += 1
        cols += width
      end
      return cols if read == text.bytesize && pieces == 1

      spare = spare_plane(ptr) # the pieces of the message do not make the egcpool of ptr grow
      raise Cell.split_error(spare, text) || CellError.new("notcurses does not read #{Util.egc_label(text)} as a single character")
    ensure
      FFI.ncplane_destroy(spare) if spare
    end

    # Rejects an EGC 0 columns wide, other than "", in {#putc} and {#set_base}:
    # the C code counts it as 1 column (nccell_cols, notcurses.h:885-887) and
    # putc moves the cursor by one (notcurses.c:1957), but the terminal does not
    # advance, and what follows shifts on the screen (ICH-796). cols are the
    # columns of egc, which the caller already knows: no C call. The message shows
    # the escapes: these characters do not show, and U+200B would look like "".
    def filled_cell!(egc, cols)
      return if cols.positive? || egc.empty?

      label = Util.egc_label(egc).gsub(/[^[:ascii:]]/) { |char| char.dump[1..-2] }
      raise ArgumentError, "a zero-width character cannot fill a cell: #{label}"
    end

    # Copies the Cells into temporary nccells of the plane, runs the block and
    # releases them: an nccell must not outlive the operation. A cell that does
    # not load is split by notcurses (CellError, checked with the empty pool of
    # {#nc_pieces}) or finds no room in the egcpool (PlaneError).
    def with_nccells(ptr, cells)
      ncs = cells.map { FFI::NcCell.new }
      cells.each_with_index do |cell, i|
        next if cell.load_into(ptr, ncs[i])

        unloadable_cell!(ptr, cell)
      end
      yield(*ncs)
    ensure
      ncs&.each { |nc| FFI.nccell_release(ptr, nc) }
    end

    # {#with_nccells} for a single cell: without the arrays (ICH-594).
    def with_nccell(ptr, cell)
      nc = FFI::NcCell.new
      unloadable_cell!(ptr, cell) unless cell.load_into(ptr, nc)
      yield nc
    ensure
      FFI.nccell_release(ptr, nc) if nc
    end

    # A cell that does not load is split by notcurses (CellError, checked with
    # the empty pool of {#nc_pieces}) or finds no room in the egcpool. "Every
    # copy": the write of a Cell keeps the nccell and at least one cell in the
    # pool, so an EGC of 8 MiB or more never fits, whatever the pool contains.
    def unloadable_cell!(ptr, cell)
      single_egc!(ptr, cell.egc)
      raise PlaneError, "the egcpool of the plane (16 MiB) has no room for every copy of #{Util.egc_label(cell.egc)}"
    end

    # Rehearses the write of the block on a copy of the plane and raises
    # PlaneError if it fails there: with an EGC of more than 4 bytes a failed
    # write changes the plane. The C code releases and recolors the target cell
    # before it copies the EGC into the egcpool (notcurses.c:1914-1953), lines
    # and boxes stop after the first cells and leave their working copy in the
    # pool (notcurses.c:2210-2214, 2271-2275), polyfill and gradient stop after
    # the first cells (fill.c:40-42, 259-263), set_base loses the old base
    # (internal.h:1449-1464). With arguments that have already been checked, a
    # write with a long EGC fails only in egcpool_stash (egcpool.c:27-98).
    # ncplane_dup copies framebuffer, cursor, base cell and pool byte by byte
    # (notcurses.c:787-801, egcpool.h:219-233), so the nccells loaded on ptr are
    # valid on the copy too; it does not copy scrolling, autogrow (flags 0,
    # notcurses.c:779) and logrow, which the wrapper restores. Limits: a Ruby
    # resize callback that changes the pool during the real write, and the
    # sprite of a plane with a bitmap (the copy does not have it, but the C code
    # rejects the write anyway before it changes any cell, notcurses.c:1853).
    #
    # @param egcs [Array<String>] EGCs of the write: without long EGCs there is
    #   no rehearsal
    # @param state [WriteState, nil] state of the plane already read: scrolling
    #   and autogrow are not read again (ICH-594); nil = rehearse! reads them
    # @yieldparam copy [::FFI::Pointer] the copy, to use in place of ptr
    # @yieldreturn [Integer] the return value of the C function
    def rehearse!(ptr, *egcs, state: nil)
      long = egcs.select { |egc| egc.bytesize > 4 }
      return if long.empty?

      long.each { |egc| grow_pool!(ptr, egc) } # before the copy, which gets a pool of the same size
      state ||= WriteState.new(ptr)
      copy = Util.check_ptr!(FFI.ncplane_dup(ptr, ::FFI::Pointer::NULL), PlaneError, "ncplane_dup")
      begin
        FFI.ncplane_set_resizecb(copy, ::FFI::Pointer::NULL)
        FFI.ncplane_set_scrolling(copy, 1) if state.scrolling?
        FFI.ncplane_set_autogrow(copy, 1) if state.autogrow?
        if (from = internals(ptr)) && (to = internals(copy))
          to[:logrow] = from[:logrow]
        end
        rc = yield copy
      ensure
        FFI.ncplane_destroy(copy)
      end
      return unless rc.negative?

      raise PlaneError, "the egcpool of the plane (16 MiB) has no room for every copy of #{long.map { |egc| Util.egc_label(egc) }.join(", ")}"
    end

    # Rows of {#puttext} for a width of cols columns and, for each one, the
    # write plan of text_plan (nil for an empty row). It does all the checks of
    # the text that depend on the rows, before the first write: see text_plan
    # (ICH-227).
    # @return [Array(Array<String>, Array<Array, nil>)]
    def puttext_rows!(ptr, str, graphemes, cols)
      lines, too_wide = wrap_lines(str, cols)
      # the graphemes of a row are those that text_plan would use: a row that is the whole text reuses those of the text
      measured = lines.map do |line|
        next if line.empty?

        line_graphemes = write_graphemes(line, (graphemes if line == str))
        if line.bytesize > Util::MAX_EGC_BYTES
          text_segments(line, line_graphemes).each { |seg, _| long_pieces!(ptr, seg) }
        end
        if !line.ascii_only? && zero_width_candidate?(line)
          columns = zero_width_segments!(ptr, text_segments(line, line_graphemes), "text")
        end
        [line_graphemes, columns]
      end
      raise PlaneError, "puttext: #{too_wide.inspect} is wider than the plane (#{cols} columns)" if too_wide

      plans = lines.zip(measured).map do |line, (line_graphemes, columns)|
        next if line.empty?

        plan = text_plan(line, line_graphemes, columns, cols)
        # wrap_lines measures the whole word, the write measures the pieces of text_plan: for a few Unicode texts the
        # second measurement is wider, and the rejection by text_target! would come after the previous rows
        total = plan[2].sum
        raise PlaneError, "the text (#{total} columns) is wider than the plane (#{cols})" if total > cols

        plan
      end
      [lines, plans]
    end

    # Rows of the text wrapped at the words, for a width of cols columns, and
    # the first grapheme wider than cols (nil if there is none): the caller
    # raises the error after it has searched the rows for the pieces of width 0,
    # so that a wide glyph in one row does not hide the piece of width 0 of
    # another one (ICH-683).
    # @return [Array(Array<String>, String)]
    def wrap_lines(str, cols)
      too_wide = nil
      lines = str.split("\n").flat_map do |paragraph|
        lines = [+""]
        width = 0
        paragraph.split(WORD_SPACES).each do |word|
          next if word.empty?

          wlen = Notcurses.strwidth(word)
          if width.positive? && width + 1 + wlen <= cols
            lines.last << " " << word
            width += 1 + wlen
          elsif wlen <= cols
            lines << +"" if width.positive?
            lines.last << word
            width = wlen
          else
            lines << +"" if width.positive?
            width = 0
            word.each_grapheme_cluster do |g|
              gw = Notcurses.strwidth(g)
              too_wide ||= g if gw > cols

              if width + gw > cols
                lines << +""
                width = 0
              end
              lines.last << g
              width += gw
            end
          end
        end
        lines
      end
      [lines, too_wide]
    end

    def rgb8_of
      ptrs = Array.new(3) { ::FFI::MemoryPointer.new(:uint) }
      yield(*ptrs)
      ptrs.map(&:read_uint)
    end

    # Cell of lines and fills, 1 column wide. A String uses the style and the
    # colors of the plane.
    def line_cell!(cell, ptr)
      # String === and Cell === and not is_a?, and a core copy of the String: the pointer has already been read, and the
      # methods of the argument would be user code (ICH-780)
      if String === cell
        cell = String.new(cell)
        # like Cell.new with the styles and the colors of the plane, without converting them to symbols and back to
        # numbers (ICH-594)
        # a printable ASCII character passes the checks of Cell.egc! and is 1 column wide
        printable = cell.bytesize == 1 && cell.ascii_only? && cell.match?(PRINTABLE_ASCII_CHAR)
        text = printable ? cell : Cell.egc!(cell)
        cols = printable ? 1 : Util.segments_width(text, [text])
        cell = Cell.from_c(text, FFI.ncplane_styles(ptr), FFI.ncplane_channels(ptr), cols)
      end
      raise TypeError, "cell must be Notcurses::Cell or String, not #{Util.class_name(cell)}" unless Cell === cell
      raise ArgumentError, "the character #{Util.egc_label(cell.egc)} must be 1 column wide" unless cell.width == 1

      cell
    end

    # Starting position of lines, boxes and fills (nil = cursor).
    def line_start!(y, x, state = WriteState.new(to_ptr))
      Guard.run do
        clear_cut_glyphs!(to_ptr, size: state.dims)
        cell_coords!(y, x, state)
      end
    end

    # Channels of a line with a color gradient: both or neither.
    def interp_channels!(from, to)
      # NilClass === and not nil?: the pointer has already been read (ICH-780)
      return [nil, nil] if NilClass === from && NilClass === to
      raise ArgumentError, "from: and to: must be given together" if NilClass === from || NilClass === to

      [Util.channels_value(from, "from"), Util.channels_value(to, "to")]
    end

    # Rectangle of the area functions inside the plane: [y, x, rows, columns].
    def region!(y, x, rows, cols)
      prows, pcols = dims
      Util.integer!(y, "y", 0...prows)
      Util.integer!(x, "x", 0...pcols)
      rows = (NilClass === rows) ? prows - y : Util.integer!(rows, "rows", 1..(prows - y))
      cols = (NilClass === cols) ? pcols - x : Util.integer!(cols, "cols", 1..(pcols - x))
      [y, x, rows, cols]
    end

    # Values of the four corners of gradient/stain (64-bit or 32-bit channels),
    # with the constraints of the C code on the colors.
    def corner_values(corners, bits)
      values = corners.each_with_index.map do |c, i|
        (bits == 64) ? Util.channels_value(c, CORNERS[i]) : Util.channel_value(c, CORNERS[i])
      end
      if bits == 64
        gradient_channels!(values.map { |v| v >> 32 }, "foreground")
        gradient_channels!(values.map { |v| v & 0xffff_ffff }, "background")
      else
        gradient_channels!(values, "channel")
      end
      values
    end

    def gradient_channels!(values, which)
      chans = values.map { |v| Channel.new(value: v) }
      raise ArgumentError, "#{which}: either all the corners have the default color or none of them" if chans.map(&:default?).uniq.size > 1
      raise ArgumentError, "#{which}: the corners must have the same alpha" if chans.map(&:alpha).uniq.size > 1
      raise ArgumentError, "#{which}: a gradient cannot use palette colors" if chans.any?(&:palindex?)
    end

    # Constraints of the C code on the corners of an area of one row or one
    # column.
    def corners_shape!(corners, rows, cols, rows_rule:)
      ul, ur, ll, lr = corners
      if rows_rule && rows == 1 && cols == 1
        raise ArgumentError, "in a 1x1 area the four corners must be equal" unless corners.uniq.size == 1
      elsif rows_rule && rows == 1
        raise ArgumentError, "a single row requires ul == ll and ur == lr" unless ul == ll && ur == lr
      elsif cols == 1
        raise ArgumentError, "a single column requires ul == ur and ll == lr" unless ul == ur && ll == lr
      end
    end

    def box_ctlword(hide, gradient, corners)
      ctl = 0
      Util.list(hide).each { |side| ctl |= box_side!(side, "hide").first }
      Util.list(gradient).each { |side| ctl |= box_side!(side, "gradient").last }
      ctl | (Util.integer!(corners, "corners", 0..3) << FFI::NCBOXCORNER_SHIFT)
    end

    def box_side!(side, name)
      found = (Symbol === side) ? BOX_SIDES[side] : nil
      raise ArgumentError, "#{name}: side #{Util.shown(side)} is not valid: use :top, :right, :bottom or :left" unless found

      found
    end

    # The 6 temporary nccells of a box (ul ur ll lr hl vl). The first argument
    # of the block is the plane to draw on: a copy for the rehearsal of
    # {#rehearse!}, then ptr. The user arguments are converted before the
    # pointer is read (ICH-789).
    def with_box_cells(set, styles, channels, &block)
      Guard.run do
        case set
        when Symbol
          mask = Util.styles_value(styles)
          chans = Util.channels_value(channels)
          with_named_box(to_ptr, set, mask, chans, &block)
        when String
          glyphs = Util.string!(set, "set").grapheme_clusters
          raise ArgumentError, "set: 6 characters are required (ul ur ll lr hl vl), not #{glyphs.size}" unless glyphs.size == 6

          cells = glyphs.map { |g| Cell.new(egc: g, styles: styles, channels: channels) }
          box_cells(to_ptr, cells, &block)
        when Array
          cells = Util.array!(set, "set")
          raise ArgumentError, "set: 6 Notcurses::Cell are required (ul ur ll lr hl vl)" unless cells.size == 6 && cells.all?(Cell)
          unless Util.styles_value(styles).zero? && Util.channels_value(channels).zero?
            raise ArgumentError, "styles: and channels: cannot be used with 6 Cells (each Cell has its own)"
          end

          cells = cells.map { |c| Cell.own!(c) }
          box_cells(to_ptr, cells, &block)
        else raise TypeError, "set must be Symbol, String or Array of Cell, not #{Util.class_name(set)}"
        end
      end
    end

    def box_cells(ptr, cells)
      wide = cells.find { |c| c.width != 1 }
      raise ArgumentError, "the glyphs of the box must be 1 column wide: #{Util.egc_label(wide.egc)}" if wide

      with_nccells(ptr, cells) do |*ncs|
        rehearse!(ptr, *cells.map(&:egc)) { |copy| yield(copy, *ncs) }
        yield(ptr, *ncs)
      end
    end

    def with_named_box(ptr, set, mask, chans)
      ncs = Array.new(6) { FFI::NcCell.new }
      rc = case set
      when :light then FFI.nccells_light_box(ptr, mask, chans, *ncs)
      when :heavy then FFI.nccells_heavy_box(ptr, mask, chans, *ncs)
      when :rounded then FFI.nccells_rounded_box(ptr, mask, chans, *ncs)
      when :double then FFI.nccells_double_box(ptr, mask, chans, *ncs)
      when :ascii then FFI.nccells_ascii_box(ptr, mask, chans, *ncs)
      else raise ArgumentError, "set = #{Util.shown(set)} is not valid: use #{BOX_SETS.map(&:inspect).join(", ")}, a String or 6 Cells"
      end
      raise CellError, "nccells_#{set}_box failed" if rc.negative?

      yield(ptr, *ncs) # the glyphs of the sets have at most 3 bytes: they do not go through the egcpool, no rehearsal
    ensure
      ncs&.each { |nc| FFI.nccell_release(ptr, nc) }
    end

    def fade_seconds!(seconds)
      value = Util.float!(seconds, "seconds")
      raise ArgumentError, "seconds = #{Util.shown(seconds)} must be > 0" unless value.positive?

      value
    end

    # Steps of a fade from 0 to fc.iterations in duration seconds: at each step,
    # render of the pile, block, wait; when it is late it skips the expired
    # steps, but it always runs the last one.
    # @return [Symbol, nil] :stop if the block has stopped the fade
    def fade_steps(fc, kind, duration, block)
      max = fc.iterations
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      step = 0
      loop do
        (kind == :fadeout) ? fc.fadeout(step) : fc.fadein(step)
        render_pile
        return :stop if block && block.call(self) == :stop
        return nil if step >= max

        pause = (duration * (step + 1) / max) - (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start)
        sleep(pause) if pause.positive?
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
        step = (elapsed * max / duration).floor.clamp(step + 1, max)
      end
    end

    public

    # A closed wrapper is equal only to the wrappers created in its own
    # generation: the C code can give the address of a destroyed plane to a new
    # plane.
    # @param other [Object] object to compare
    # @return [Boolean] same C plane (even with different wrappers)
    def ==(other)
      return false unless Plane === other && other.address == address && other.context.equal?(@context)

      (!closed? && !other.closed?) || other.born == @born
    end
    alias_method :eql?, :==

    # @return [Integer]
    def hash = [Plane, address].hash

    protected

    # true if fn is the Ruby trampoline that the wrapper has set on this plane.
    def own_resize_function?(fn) = !@resize_fn.nil? && @resize_fn.address == fn.address

    # @return [Integer] generation of the context when the wrapper was created
    attr_reader :born

    # Columns at the last check of the edges (see clear_cut_glyphs!); nil = the
    # next write checks again.
    # @return [Integer, nil]
    attr_accessor :cut_glyphs_cols
  end

  # Snapshot of the colors of a plane for a step-by-step fade (+struct
  # ncfadectx*+), from {Plane#fade_context}.
  #
  # Each step changes only the colors of the plane: the render (for example
  # {Plane#render_pile}) and the wait between the steps are up to the caller.
  # The snapshot is only memory, it does not depend on the life of the plane or
  # of the context: {#close} frees it, and if you forget to close it the GC
  # frees it.
  #
  # On a plane that has scrolled each row keeps its own colors (see
  # "Rows after a scroll" in {Plane}), also on the stdplane. The colors stay
  # bound to the rows in memory: if the plane scrolls after the snapshot, the
  # new row takes the snapshot colors of the row that scrolled out. After a
  # resize of the plane the colors no longer match (without risks for the
  # memory).
  #
  # @example
  #   plane.fade_context do |fc|
  #     0.upto(fc.iterations) do |i|
  #       fc.fadeout(i)
  #       plane.render_pile
  #       sleep 0.01
  #     end
  #   end
  class FadeContext
    include Resource

    RELEASER = ->(ptr) { FFI.ncfadectx_free(ptr) }
    private_constant :RELEASER

    # Callback of the steps: without a callback the C code renders the standard
    # pile (not the pile of the plane) and sleeps while it holds the GVL.
    NOOP_FADER = ::FFI::Function.new(:int, %i[pointer pointer pointer pointer]) { 0 }
    private_constant :NOOP_FADER

    # @return [Plane] plane of the snapshot
    attr_reader :plane

    # @return [Integer] number of steps, 1..255 (the highest color component of
    #   the plane)
    attr_reader :iterations

    # Takes a snapshot of the colors of the plane (+ncfadectx_setup+).
    #
    # @param plane [Plane]
    # @raise [TypeError] if plane is not a Plane
    # @raise [PlaneError] if the terminal does not allow fades
    # @raise [ClosedError] if the plane is closed
    def initialize(plane)
      Guard.run do
        # Plane ===, closed state and @ptr without user methods; the setup works on this pointer, with the bound private
        # method, and does not call to_ptr of the plane (ICH-789)
        ptr = Util.ptr_of(plane, Plane, "plane")
        raw = Plane.instance_method(:fade_setup_ptr).bind_call(plane, ptr)
        raise TypeError, "ncfadectx_setup: #{Util.class_name(raw)} is not a ::FFI::Pointer" unless ::FFI::Pointer === raw
        if ::FFI::Pointer.instance_method(:null?).bind_call(raw)
          raise PlaneError, "ncfadectx_setup returned NULL: the terminal does not allow fades"
        end

        @ptr = ::FFI::AutoPointer.new(raw, RELEASER)
        @plane = plane
        @iterations = FFI.ncfadectx_iterations(@ptr)
        @closed = false
        @owner = nil
      end
    end

    # Frees the snapshot (+ncfadectx_free+). Idempotent.
    # @return [nil]
    def close
      Guard.run do
        return nil if @closed

        @closed = true
        @ptr.free
        nil
      end
    end
    alias_method :free, :close

    # Colors of a step toward black (+ncplane_fadeout_iteration+): 0 = snapshot
    # colors, {#iterations} = black. It also changes the base cell.
    #
    # @param iteration [Integer] 0..iterations
    # @return [self]
    # @raise [TypeError, ArgumentError] if iteration is out of range
    # @raise [PlaneError] if notcurses reports an error
    # @raise [ClosedError] if the snapshot or the plane is closed
    def fadeout(iteration)
      Guard.run do
        plane_ptr = Util.ptr_of(@plane, Plane, "plane")
        rc = FFI.ncplane_fadeout_iteration(plane_ptr, to_ptr, iteration!(iteration), NOOP_FADER, nil)
        Util.check!(rc, PlaneError, "ncplane_fadeout_iteration")
        self
      end
    end

    # Colors of a step from black (+ncplane_fadein_iteration+): 0 = black,
    # {#iterations} = snapshot colors. The base cell does not change.
    #
    # @param iteration [Integer] 0..iterations
    # @return [self]
    # @raise [TypeError, ArgumentError] if iteration is out of range
    # @raise [PlaneError] if notcurses reports an error
    # @raise [ClosedError] if the snapshot or the plane is closed
    def fadein(iteration)
      Guard.run do
        plane_ptr = Util.ptr_of(@plane, Plane, "plane")
        rc = FFI.ncplane_fadein_iteration(plane_ptr, to_ptr, iteration!(iteration), NOOP_FADER, nil)
        Util.check!(rc, PlaneError, "ncplane_fadein_iteration")
        self
      end
    end

    private

    # outside 0..iterations the C code makes the colors brighter than the
    # original or changes nothing
    def iteration!(value) = Util.integer!(value, "iteration", 0..@iterations)
  end
end
