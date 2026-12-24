# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Progress bar (+ncprogbar+) that takes the whole plane: horizontal if the
  # plane has more columns than rows (in 3.0.18 without the factor of 2 of the
  # header), otherwise vertical. It fills from left to right or from bottom to
  # top (the other way around with retrograde: true), with a gradient between
  # the colors of the four corners and a resolution of 1/8 of a cell.
  #
  # The bar takes ownership of the plane that it receives (see {Widget}) and
  # destroys it on close. At creation it draws nothing; each {#progress=}
  # repaints the whole plane (the previous content is lost), without a render.
  # The plane can be resized: the orientation is computed again at the next
  # drawing.
  #
  # The colors of the example, which differ between left and right, require a
  # plane at least 2 columns wide, and without UTF-8 also at least 2 rows tall:
  # see the rule of the colors in {#initialize}.
  #
  # @example
  #   plane = nc.stdplane.create_child(rows: 1, cols: 40, y: 10, x: 2)
  #   bar = Notcurses::ProgBar.new(plane, ul_channel: Notcurses::Channel.rgb(0, 80, 0),
  #                                ur_channel: Notcurses::Channel.rgb(0, 255, 0),
  #                                bl_channel: Notcurses::Channel.rgb(0, 80, 0),
  #                                br_channel: Notcurses::Channel.rgb(0, 255, 0))
  #   bar.progress = 0.25
  #   nc.render
  class ProgBar
    include Widget
    extend Resource::ClassMethods

    # Creates the bar on the plane (+ncprogbar_create+). The four colors must be
    # consistent for the gradient (all default or none, the same alpha, no
    # palette indexes), otherwise {#progress=} fails.
    #
    # Rule of 3.0.18 on the size of the plane (fill.c:192-197,238-255): on a
    # plane 1 column wide, and without UTF-8 ({Context#can_utf8?} false) also on
    # a plane 1 row tall, ul_channel must be equal to ur_channel and bl_channel
    # to br_channel. Without UTF-8 a 1x1 plane requires all four colors to be
    # equal. The rule applies at each {#progress=}, to the current size of the
    # plane: a bar can start to fail after a resize.
    #
    # @param plane [Plane] plane owned by the wrapper, not the stdplane and not
    #   already owned by a widget: its ownership passes to the bar
    # @param ul_channel [Channel, Integer] color of the top left corner
    # @param ur_channel [Channel, Integer] color of the top right corner
    # @param bl_channel [Channel, Integer] color of the bottom left corner
    # @param br_channel [Channel, Integer] color of the bottom right corner
    # @param retrograde [Boolean] NCPROGBAR_OPTION_RETROGRADE: it fills from
    #   right to left or from top to bottom
    # @raise [WidgetError] if +ncprogbar_create+ fails (the plane is then
    #   destroyed); if the plane is the stdplane, already belongs to a widget or
    #   is not owned; inside a callback called by notcurses
    # @raise [TypeError, ArgumentError] if an option is not valid
    # @raise [ClosedError] if the plane is closed
    def initialize(plane, ul_channel: 0, ur_channel: 0, bl_channel: 0, br_channel: 0, retrograde: false)
      Guard.run do
        claim_plane!(plane)
        ctx = Util.context_of(plane)
        ctx.check_not_in_callback!("ProgBar.new", WidgetError)
        opts = FFI::NcProgbarOptions.new
        opts[:ulchannel] = Util.channel_value(ul_channel, "ul_channel")
        opts[:urchannel] = Util.channel_value(ur_channel, "ur_channel")
        opts[:blchannel] = Util.channel_value(bl_channel, "bl_channel")
        opts[:brchannel] = Util.channel_value(br_channel, "br_channel")
        opts[:flags] = Util.flag(retrograde, FFI::NCPROGBAR_OPTION_RETROGRADE, "retrograde")
        ptr = FFI.ncprogbar_create(Util.ptr_of(plane, Plane, "plane"), opts)
        if ptr.null?
          plane_destroyed_on_failure!(plane)
          raise WidgetError, "ncprogbar_create ha restituito NULL (il piano è stato distrutto)"
        end
        attach!(ptr, plane)
        @progress_set = false
      end
    end

    # Plane of the bar (+ncprogbar_plane+): the same Plane passed to
    # {#initialize}.
    #
    # @return [Plane]
    # @raise [ClosedError] if the bar is closed
    def plane = Guard.run { @context.plane_for(FFI.ncprogbar_plane(to_ptr)) }

    # Current progress (+ncprogbar_progress+).
    #
    # 3.0.18 bug, worked around: the C code does not initialize the value at
    # creation (progbar.c:18-23); before the first {#progress=} the wrapper
    # returns 0.0.
    #
    # @return [Float] 0.0..1.0 (it can differ by a few ulps from the value that
    #   was set, see {#progress=})
    # @raise [ClosedError] if the bar is closed
    def progress
      Guard.run do
        ptr = to_ptr
        @progress_set ? FFI.ncprogbar_progress(ptr) : 0.0
      end
    end

    # Sets the progress and redraws the bar (+ncprogbar_set_progress+), without
    # a render.
    #
    # 3.0.18 bugs, worked around: NaN passes the check of the C code (undefined
    # behavior in the drawing), and the wrapper rejects it; for some values (for
    # example 0.8333333333333333 on 18 cells) the rounding brings the index of
    # the edge glyph to 8, past the array of the glyphs (progbar.c:124: the C
    # function returns -1 and leaves the bar half drawn): the wrapper lowers the
    # value by a few ulps, just enough to stay inside the array.
    #
    # @param value [Numeric] 0.0..1.0
    # @raise [WidgetError] if +ncprogbar_set_progress+ fails (for example with
    #   colors that are not consistent for the gradient, or that differ between
    #   left and right on a plane 1 column wide or, without UTF-8, 1 row tall:
    #   see the rule in {#initialize}): {#progress} still returns the new value,
    #   which the C code stored before the drawing
    # @raise [TypeError, ArgumentError] if value is not a finite real number in
    #   0..1
    # @raise [ClosedError] if the bar is closed
    def progress=(value)
      Guard.run do
        to_ptr # ClosedError before the errors of the value (ICH-789)
        # float! calls the user to_f by contract: before the read of the pointer that the C code uses (ICH-789)
        p = edge_safe(Util.float!(value, "progress", 0.0..1.0))
        rc = FFI.ncprogbar_set_progress(to_ptr, p)
        @progress_set = true # the C code stores p even if the drawing then fails
        Util.check!(rc, WidgetError, "ncprogbar_set_progress")
      end
    end

    private

    def destroy_native = Guard.run { FFI.ncprogbar_destroy(to_ptr) }

    # Arithmetic of progbar_redraw in the 3.0.18 build (disassembled: notcurses
    # compiles with -freciprocal-math, so range * p instead of p / (1 / range)):
    # chunks = trunc(range * p), index of the edge glyph = trunc((p - (1 /
    # range) * chunks) * (range * 8)). With chunks >= range the C code does not
    # draw the edge. Lowers p until the index is < 8.
    def edge_safe(p)
      Guard.run do
        view = Util.ptr_of(@plane, Plane, "plane")
        rows = FFI.ncplane_dim_y(view)
        cols = FFI.ncplane_dim_x(view)
        range = (cols > rows) ? cols : rows
        loop do
          chunks = (range * p).to_i
          return p if chunks >= range || ((p - ((1.0 / range) * chunks)) * (range * 8.0)).to_i < 8

          p = p.prev_float
        end
      end
    end
  end
end
