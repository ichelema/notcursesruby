# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Bar plot of a series of samples (+ncuplot+ with uint64_t values, +ncdplot+
  # with double values: a single class, where +type:+ makes the choice).
  #
  # The plot keeps a window of {#slot_count} consecutive samples: x is the index
  # of the sample (for example a point in time), y its value. An x past the
  # window makes it advance: the oldest samples are lost and the new columns
  # start from 0. The number of slots is decided at creation (columns of the
  # plane multiplied by the width of the blitter, or range_x:) and does not
  # change with the plane. Each sample redraws the plane, without a render: call
  # {Context#render}.
  #
  # The plot takes ownership of the plane that it receives (see {Widget}), even
  # if the C creation fails, and destroys it on close (the children of the plane
  # move to its parent).
  #
  # Domain. With min == max == 0 (the default) the domain adapts to the samples;
  # with min < max it is fixed: the values outside it are stored but drawn at
  # the edge, and {#add_sample}/ {#set_sample} return false.
  #
  # 3.0.18 bugs, worked around:
  # - after a jump of the window of at least slot_count (also the first sample
  #   with a large x) +ncuplot_sample+ and the check of the domain read the
  #   wrong slot (+x % slotcount+ against the circular index, plot.c:595,616,635
  #   against 657): the wrapper shifts the x values passed to the C code so that
  #   each jump ends on a multiple of slot_count, and the two indexes always
  #   match;
  # - +ncuplot_set_sample+ with x behind the window writes outside the buffer
  #   (plot.c:657,701): the wrapper does not call it;
  # - x >= 2^63 becomes a negative index (plot.c:595,616): with the shift the C
  #   code receives small x values;
  # - with label_ticks: on a plane of 7 columns or fewer the C code writes
  #   outside the plane (plot.c:290): rejected at creation and at each sample
  #   (the plane may have been resized);
  # - a blitter outside the enum aborts the process (blit.c:1374): the wrapper
  #   accepts only the symbols of {Util::BLITTERS}.
  #
  # Known limits of 3.0.18: the title without label_ticks is written at column 7
  # minus its length in bytes (visible only up to 8 bytes, beyond that it does
  # not appear); print_sample: prints a slot near the most recent one, not
  # always the last; with negative double values and label_ticks: the labels are
  # wrong (C conversion from a negative double to an unsigned integer); with
  # label_ticks: from about 1.84e17 (2^64/100) up, with :uint64 and with
  # :double, the labels are wrong, while the samples keep their value. The C
  # code converts the value multiplied by 100 into an unsigned 64-bit integer
  # (plot.c:298-306): outside the range the result depends on the notcurses
  # build ("184.47P" on x86-64-v4, "0.00" on generic x86-64). With exponential:
  # and :uint64 the top row multiplies integers: the value multiplied by 100
  # starts again from 0 past 2^64 (2e17 gives "15.53P").
  #
  # @example
  #   plane = nc.stdplane.create_child(rows: 5, cols: 40)
  #   plot = Notcurses::Plot.new(plane, type: :double, blitter: :braille, label_ticks: true, title: 'CPU')
  #   plot.add_sample(0, 12.5)
  #   plot.add_sample(1, 40.0)
  #   nc.render
  #   plot.close
  class Plot
    include Widget
    extend Resource::ClassMethods

    # Types of the values.
    TYPES = %i[uint64 double].freeze

    # Columns in the width of one cell for the cell blitters (blit.c:1230): the
    # pixel blitter uses the pixels of a cell.
    BLITTER_WIDTHS = {
      FFI::NCBLIT_1x1 => 1, FFI::NCBLIT_2x1 => 1, FFI::NCBLIT_2x2 => 2, FFI::NCBLIT_3x2 => 2,
      FFI::NCBLIT_4x2 => 2, FFI::NCBLIT_BRAILLE => 2, FFI::NCBLIT_4x1 => 1, FFI::NCBLIT_8x1 => 1
    }.freeze
    private_constant :BLITTER_WIDTHS

    # Creates the plot on the plane (+ncuplot_create+ or +ncdplot_create+) and
    # draws it empty.
    #
    # The blitter is chosen in Ruby with the same chain of fallbacks as the C
    # code (braille, then octants, sextants, quadrants, half blocks, ASCII; 8x1
    # and 4x1 require the quadrants; pixel requires pixel support), and the C
    # code receives the blitter already chosen: this way the number of slots
    # that the wrapper computes is the same as in the C code.
    #
    # @param plane [Plane] plane owned by the wrapper, not the stdplane and not
    #   already owned by a widget: its ownership passes to the plot
    # @param type [Symbol] :uint64 (integer values 0..2^64-1) or :double (finite
    #   Float)
    # @param min [Integer, Float] minimum of the fixed domain (0 with max 0 =
    #   automatic domain)
    # @param max [Integer, Float] maximum of the fixed domain, >= min
    # @param blitter [Symbol, Integer] blitter (see {Util::BLITTERS}): :default
    #   (8x1 with UTF-8, otherwise ASCII), :ascii, :half, :quad, :sextant,
    #   :octant, :braille, :pixel, :four_by_one, :eight_by_one
    # @param range_x [Integer] slots requested, 0..INT_MAX: 0, or more than the
    #   columns of the plane, = columns multiplied by the width of the blitter
    # @param title [String, nil] title (copied by the C code), without control
    #   characters
    # @param max_channels [Channels, Integer] colors of the top row (the C code
    #   makes a gradient of the rows from min_channels to max_channels)
    # @param min_channels [Channels, Integer] colors of the bottom row
    # @param legend_style [Integer, Symbol, Array<Symbol>] styles of the labels,
    #   of the title and of the printed sample
    # @param label_ticks [Boolean] NCPLOT_OPTION_LABELTICKSD: labels of the
    #   values on the left (7 columns; the plane must have at least 8). From
    #   about 1.84e17 up the labels are wrong (limit of 3.0.18, see the class)
    # @param exponential [Boolean] NCPLOT_OPTION_EXPONENTIALD: exponential value
    #   axis
    # @param no_degrade [Boolean] NCPLOT_OPTION_NODEGRADE: error instead of a
    #   fallback blitter
    # @param detect_max_only [Boolean] NCPLOT_OPTION_DETECTMAXONLY: with the
    #   automatic domain it adapts only the maximum (the minimum stays 0)
    # @param print_sample [Boolean] NCPLOT_OPTION_PRINTSAMPLE: prints a recent
    #   sample at the top right
    # @raise [WidgetError] if the blitter is not available with no_degrade (the
    #   plane stays intact); with label_ticks on a plane of 7 columns or fewer
    #   (the plane stays intact); if the C function returns NULL (the plane is
    #   then destroyed); if the plane is the stdplane, already belongs to a
    #   widget or is not owned; inside a callback called by notcurses
    # @raise [TypeError, ArgumentError] if an option is not valid: type, values
    #   of the domain (min == max other than 0, max < min, detect_max_only with
    #   the fixed domain), blitter, a title of more than 16,777,213 bytes, which
    #   may not fit in the egcpool
    # @raise [ClosedError] if the plane is closed
    # @raise [Exception] the exception of a Ruby resize callback of a child of
    #   the plane
    def initialize(plane, type: :uint64, min: 0, max: 0, blitter: :default, range_x: 0, title: nil,
      max_channels: 0, min_channels: 0, legend_style: 0, label_ticks: false,
      exponential: false, no_degrade: false, detect_max_only: false, print_sample: false)
      Guard.run do
        raise ArgumentError, "type = #{Util.shown(type)} is not valid: use :uint64 or :double" unless TYPES.include?(type)

        @double = type == :double
        @min = value!(min, "min")
        @max = value!(max, "max")
        check_domain!(detect_max_only)
        @label_ticks = Util.bool!(label_ticks, "label_ticks")
        opts = FFI::NcPlotOptions.new
        opts[:maxchannels] = Util.channels_value(max_channels, "max_channels")
        opts[:minchannels] = Util.channels_value(min_channels, "min_channels")
        opts[:legendstyle] = Util.styles_value(legend_style)
        opts[:rangex] = Util.nonneg_int!(range_x, "range_x")
        title_ptr = Util.c_string((NilClass === title) ? nil : title!(title), "title") # the C code copies it (strdup)
        opts[:title] = title_ptr || ::FFI::Pointer::NULL
        flags = Util.flag(@label_ticks, FFI::NCPLOT_OPTION_LABELTICKSD, "label_ticks") |
          Util.flag(exponential, FFI::NCPLOT_OPTION_EXPONENTIALD, "exponential") |
          Util.flag(detect_max_only, FFI::NCPLOT_OPTION_DETECTMAXONLY, "detect_max_only") |
          Util.flag(print_sample, FFI::NCPLOT_OPTION_PRINTSAMPLE, "print_sample")
        requested = Util.blitter_value(blitter)
        Util.bool!(no_degrade, "no_degrade")
        claim_plane!(plane)
        ctx = Util.context_of(plane)
        ctx.check_not_in_callback!("Plot.new", WidgetError)
        cols = FFI.ncplane_dim_x(Util.ptr_of(plane, Plane, "plane"))
        if @label_ticks && cols <= FFI::NCPREFIXCOLUMNS
          raise WidgetError,
            "label_ticks: requires a plane of at least #{FFI::NCPREFIXCOLUMNS + 1} columns (it has #{cols})"
        end

        @blitter = resolve_blitter(ctx, plane, requested, no_degrade)
        width = (@blitter == FFI::NCBLIT_PIXEL) ? pixel_geom(plane)[:cell_pixel_x] : BLITTER_WIDTHS.fetch(@blitter)
        @slot_count = slot_count_for(cols, width, opts[:rangex])
        opts[:gridtype] = @blitter
        # the blitter is already chosen: with NODEGRADE the C code cannot choose another one (and another number of
        # slots)
        opts[:flags] = flags | FFI::NCPLOT_OPTION_NODEGRADE
        ptr = if @double
          FFI.ncdplot_create(Util.ptr_of(plane, Plane, "plane"), opts, @min, @max)
        else
          FFI.ncuplot_create(Util.ptr_of(plane, Plane, "plane"), opts, @min, @max)
        end
        if ptr.null?
          plane_destroyed_on_failure!(plane) # "takes ownership of n on all paths" (plot.c:677)
          ctx.raise_callback_errors!
          what = @double ? "ncdplot_create" : "ncuplot_create"
          raise WidgetError, "#{what} returned NULL (the plane has been destroyed)"
        end

        # window in user coordinates (newest) and in those of the C code (newest_c): user x = C x + base
        @newest = 0
        @newest_c = 0
        @base = 0
        attach!(ptr, plane)
        ctx.raise_callback_errors!
      end
    end

    # Plane of the plot (+ncuplot_plane+, +ncdplot_plane+): the same Plane
    # passed to {#initialize}.
    #
    # @return [Plane]
    # @raise [ClosedError] if the plot is closed
    def plane = Guard.run { @context.plane_for(@double ? FFI.ncdplot_plane(to_ptr) : FFI.ncuplot_plane(to_ptr)) }

    # @return [Symbol] :uint64 or :double
    # @raise [ClosedError] if the plot is closed
    def type
      Guard.run do
        to_ptr
        @double ? :double : :uint64
      end
    end

    # Blitter that is really used, after any fallbacks.
    #
    # @return [Symbol] one of the symbols of {Util::BLITTERS} (never :default)
    # @raise [ClosedError] if the plot is closed
    def blitter
      Guard.run do
        to_ptr
        Util.enum_symbol(Util::BLITTERS, @blitter)
      end
    end

    # Number of samples in the window, fixed from the creation (the C library
    # has no function to read it: the wrapper computes it like +create_*+).
    #
    # @return [Integer]
    # @raise [ClosedError] if the plot is closed
    def slot_count
      Guard.run do
        to_ptr
        @slot_count
      end
    end

    # Values of x that are accepted by {#sample} and, without making the window
    # advance, by {#add_sample}/ {#set_sample}: the last {#slot_count}, up to
    # the highest one seen (0 before the first sample).
    #
    # @return [Range<Integer>]
    # @raise [ClosedError] if the plot is closed
    def window
      Guard.run do
        to_ptr
        [@newest - @slot_count + 1, 0].max..@newest
      end
    end

    # Adds y to the sample x (+ncuplot_add_sample+, +ncdplot_add_sample+) and
    # redraws. An x past the window makes it advance to x.
    #
    # @param x [Integer] index of the sample, 0..2^64-1
    # @param y [Integer, Float] value to add: Integer 0..2^64-1 for :uint64,
    #   finite number for :double
    # @return [Boolean] true if the sample was added and the plot redrawn; false
    #   if x is behind the window (the sample is discarded, as in the C code) or
    #   if, with the fixed domain, the new value is outside [min, max] (the
    #   value is stored, but the plot will be redrawn only at the next sample)
    # @raise [TypeError, ArgumentError] if x or y is not valid, or if the sum
    #   does not fit in the type (over 2^64-1 for :uint64, not finite for
    #   :double: the C code would truncate it silently)
    # @raise [WidgetError] if the redraw fails, or if with label_ticks the plane
    #   was reduced to 7 columns or fewer (the C code would write outside the
    #   plane)
    # @raise [Exception] the exception of a Ruby resize callback
    # @raise [ClosedError] if the plot is closed
    def add_sample(x, y)
      Guard.run do
        to_ptr # ClosedError before the errors of the arguments
        # to_f of y is user code: it runs before the read of the pointer and the check of the plane, because it can
        # close the plot or reduce its plane (ICH-780)
        value = value!(y, "y")
        Util.uint64!(x, "x")
        ptr = to_ptr
        check_width!
        xc, base = c_coordinate(x)
        return false if xc.nil?

        if x <= @newest
          total = read_sample(ptr, xc) + value
          raise ArgumentError, "add_sample: the sum #{total} does not fit in the type #{type}" unless valid_value?(total)
        end
        rc = @double ? FFI.ncdplot_add_sample(ptr, xc, value) : FFI.ncuplot_add_sample(ptr, xc, value)
        advance!(x, xc, base)
        @context.raise_callback_errors!
        sample_result(ptr, xc, rc, "add_sample")
      end
    end

    # Replaces the value of the sample x (+ncuplot_set_sample+,
    # +ncdplot_set_sample+) and redraws. An x past the window makes it advance
    # to x.
    #
    # 3.0.18 bug, worked around: with x behind the window the C code writes
    # outside the buffer of the samples; the wrapper returns false without
    # calling it.
    #
    # @param x [Integer] index of the sample, 0..2^64-1
    # @param y [Integer, Float] new value: Integer 0..2^64-1 for :uint64, finite
    #   number for :double
    # @return [Boolean] like {#add_sample}
    # @raise [TypeError, ArgumentError] if x or y is not valid
    # @raise [WidgetError] like {#add_sample}
    # @raise [Exception] the exception of a Ruby resize callback
    # @raise [ClosedError] if the plot is closed
    def set_sample(x, y)
      Guard.run do
        to_ptr # ClosedError before the errors of the arguments
        # to_f of y before the read of the pointer and before check_width!, as in add_sample (ICH-780)
        value = value!(y, "y")
        Util.uint64!(x, "x")
        ptr = to_ptr
        check_width!
        xc, base = c_coordinate(x)
        return false if xc.nil?

        # safety net for the write outside the buffer: read_sample raises if the C code sees xc outside the window
        read_sample(ptr, xc) if x <= @newest
        rc = @double ? FFI.ncdplot_set_sample(ptr, xc, value) : FFI.ncuplot_set_sample(ptr, xc, value)
        advance!(x, xc, base)
        @context.raise_callback_errors!
        sample_result(ptr, xc, rc, "set_sample")
      end
    end

    # Value of the sample x (+ncuplot_sample+, +ncdplot_sample+).
    #
    # @param x [Integer] index of the sample, 0..2^64-1
    # @return [Integer, Float, nil] the value (0 for a sample in the window that
    #   was never written); nil if x is outside the window ({#window})
    # @raise [TypeError, ArgumentError] if x is not an integer 0..2^64-1
    # @raise [ClosedError] if the plot is closed
    def sample(x)
      Guard.run do
        ptr = to_ptr
        Util.uint64!(x, "x")
        return nil unless window.cover?(x)

        read_sample(ptr, x - @base)
      end
    end

    private

    # +ncuplot_destroy+ / +ncdplot_destroy+: they also destroy the plane.
    def destroy_native = Guard.run { @double ? FFI.ncdplot_destroy(to_ptr) : FFI.ncuplot_destroy(to_ptr) }

    # Geometry of the plane in pixels, measured directly with the FFI on the pointer of Util.ptr_of: pixel_geom is a
    # method that the user can redefine (ICH-789).
    def pixel_geom(plane)
      Guard.run do
        ptr = Util.ptr_of(plane, Plane, "plane")
        ptrs = Array.new(6) { ::FFI::MemoryPointer.new(:uint) }
        FFI.ncplane_pixel_geom(ptr, *ptrs)
        y, x, cy, cx, my, mx = ptrs.map(&:read_uint)
        {pixel_y: y, pixel_x: x, cell_pixel_y: cy, cell_pixel_x: cx, max_bitmap_y: my, max_bitmap_x: mx}.freeze
      end
    end

    # Value of the type of the plot (uint64 Integer or finite Float).
    def value!(value, name) = @double ? Util.float!(value, name) : Util.uint64!(value, name)

    def valid_value?(value) = @double ? value.finite? : Util::UINT64.cover?(value)

    # Rules of +create_*+ (plot.c:447-462), checked before the plane is touched.
    def check_domain!(detect_max_only)
      if @min == @max && !@min.zero?
        raise ArgumentError, "min == max (#{@min}) is valid only for 0, the automatic domain"
      end
      raise ArgumentError, "max (#{@max}) < min (#{@min})" if @max < @min
      if Util.bool!(detect_max_only, "detect_max_only") && @min != @max
        raise ArgumentError, "detect_max_only: requires the automatic domain (min: 0, max: 0)"
      end

      @fixed = @min != @max
    end

    # Title without control characters (the C code writes it with printf).
    def title!(title)
      text = Util.string!(title, "title")
      raise ArgumentError, "title = #{Util.shown(title)} contains control characters" if text.match?(/\p{Cc}/)

      Util.widget_bytes!(text, "title")
    end

    # Blitter that +lookup_blitset+ (blit.c:1297-1375) chooses for the
    # capabilities of the terminal; DEFAULT is +ncplot_defblitter+
    # (blitset.h:51).
    def resolve_blitter(ctx, plane, requested, no_degrade)
      caps = ctx.capabilities
      id = if requested == FFI::NCBLIT_DEFAULT
        caps.utf8? ? FFI::NCBLIT_8x1 : FFI::NCBLIT_1x1
      else
        requested
      end
      loop do
        available, fallback = blitter_support(ctx, caps, plane, id)
        return id if available

        if no_degrade
          raise WidgetError, "blitter #{Util.enum_symbol(Util::BLITTERS, id).inspect} not available " \
                             "on this terminal (no_degrade: true)"
        end

        id = fallback
      end
    end

    # @return [Array(Boolean, Integer)] [available, fallback]
    def blitter_support(ctx, caps, plane, id)
      case id
      when FFI::NCBLIT_BRAILLE then [caps.braille?, FFI::NCBLIT_4x2]
      when FFI::NCBLIT_4x2 then [caps.octants?, FFI::NCBLIT_3x2]
      when FFI::NCBLIT_PIXEL then [pixel_plot?(ctx, plane), FFI::NCBLIT_3x2]
      when FFI::NCBLIT_8x1 then [caps.quadrants?, FFI::NCBLIT_4x1]
      when FFI::NCBLIT_4x1 then [caps.quadrants?, FFI::NCBLIT_2x1]
      when FFI::NCBLIT_3x2 then [caps.sextants?, FFI::NCBLIT_2x2]
      when FFI::NCBLIT_2x2 then [caps.quadrants?, FFI::NCBLIT_2x1]
      when FFI::NCBLIT_2x1 then [caps.halfblocks?, FFI::NCBLIT_1x1]
      else [true, nil] # NCBLIT_1x1
      end
    end

    # Pixel only with the size of the cell in pixels: with 0 the number of slots
    # would be 0 and the C code would divide by zero (x % slotcount).
    def pixel_plot?(ctx, plane)
      geom = pixel_geom(plane)
      ctx.pixel_support != :none && geom[:cell_pixel_x].positive? && geom[:cell_pixel_y].positive?
    end

    # Number of slots of +create_*+ (plot.c:483-498).
    def slot_count_for(cols, width, range_x)
      scaled = cols * width
      prefix = FFI::NCPREFIXCOLUMNS * width
      count = (range_x.zero? || cols < range_x) ? scaled : range_x
      count = scaled - prefix if @label_ticks && count + prefix > scaled && scaled > prefix
      count
    end

    # With label_ticks and 7 columns or fewer +finalx+ underflows (plot.c:290)
    # and the redraw writes outside the plane. The width is read directly with
    # the FFI on the pointer of the plane: dim_x is a method that the user can
    # redefine (ICH-789).
    def check_width!
      Guard.run do
        return unless @label_ticks

        cols = FFI.ncplane_dim_x(Util.ptr_of(@plane, Plane, "plane"))
        return if cols > FFI::NCPREFIXCOLUMNS

        raise WidgetError, "the plane of the plot has #{cols} columns: with label_ticks it needs at least " \
                           "#{FFI::NCPREFIXCOLUMNS + 1} (the C code would write outside the plane)"
      end
    end

    # C coordinate of x: [xc, base], or nil if x is behind the window. A jump of
    # at least slot_count resets the window and the C code starts again from
    # slot 0: the wrapper then chooses an xc that is a multiple of slot_count,
    # so the index +x % slotcount+ used by sample and by the check of the domain
    # stays equal to the circular index of the write (3.0.18 bug, plot.c:595
    # against 657).
    def c_coordinate(x)
      if x > @newest
        if x - @newest >= @slot_count
          xc = ((@newest_c + (2 * @slot_count) - 1) / @slot_count) * @slot_count
          base = x - xc
        else
          base = @base
          xc = x - base
        end
        raise ArgumentError, "x = #{x}: the window of the plot cannot advance further" if xc > Util::INT64.max

        [xc, base]
      elsif x > @newest - @slot_count
        [x - @base, @base]
      end
    end

    # Records the advance of the window made by the C code (window_slide never
    # fails).
    def advance!(x, xc, base)
      return unless x > @newest

      @newest = x
      @newest_c = xc
      @base = base
    end

    # Value of the C slot xc (inside the window).
    def read_sample(ptr, xc)
      if @double
        buf = ::FFI::MemoryPointer.new(:double)
        rc = FFI.ncdplot_sample(ptr, xc, buf)
      else
        buf = ::FFI::MemoryPointer.new(:uint64)
        rc = FFI.ncuplot_sample(ptr, xc, buf)
      end
      raise WidgetError, "the window of the plot does not match the C code (C x = #{xc})" unless rc.zero?

      @double ? buf.read_double : buf.read_uint64
    end

    # -1 from add/set: with the fixed domain the sample is stored but outside
    # [min, max] (plot.c:583-586, 706-708); otherwise the redraw failed.
    def sample_result(ptr, xc, rc, what)
      return true if rc.zero?

      value = read_sample(ptr, xc)
      return false if @fixed && (value < @min || value > @max)

      raise WidgetError, "#{what}: redrawing the plot failed (#{rc})"
    end
  end
end
