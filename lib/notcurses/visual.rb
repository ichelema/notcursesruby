# frozen_string_literal: true

module Notcurses
  # Image or video (+struct ncvisual*+): a matrix of RGBA pixels (see {Pixel})
  # to draw on a plane with {#blit}.
  #
  # It is created from a multimedia file ({.open}, {.from_file}: anything with a
  # video stream that ffmpeg can open) or from pixels in memory ({.from_rgba},
  # {.from_bgra}, {.from_rgb_packed}, {.from_rgb_loose}, {.from_palidx},
  # {.from_sixel}, {.from_plane}). The constructors copy the data: the source
  # String can be reused at once.
  #
  # Lifecycle. An active {Context} is required: in notcurses 3.0.18 an ncvisual
  # created without a context crashes when it is destroyed. The visual belongs
  # to the context: {#close} destroys it, and {Context#close} closes the visuals
  # that are still open; from then on every method raises ClosedError. The GC
  # never destroys a visual. No plane keeps a reference to the visual: it can be
  # closed right after {#blit}, and it stays open and usable after
  # {Context#drop_planes}.
  #
  # Threads: notcurses is not thread-safe; use the visual from the thread of the
  # context.
  #
  # @example
  #   Notcurses::Visual.open('photo.png') do |visual|
  #     plane = visual.blit(plane: nc.stdplane, child: true, scale: :scale)
  #     nc.render
  #     plane.close
  #   end
  class Visual
    include Resource

    # Row alignment that ffmpeg adds to the internal stride (+rowalign+ in
    # src/media/ffmpeg.c).
    ROW_ALIGN = 64
    # Color registers of the notcurses sixel decoder (MAXCOLORS in sixel.h).
    SIXEL_COLORS = 65_535
    # Body of a sixel that the 3.0.18 decoder reads without going outside the
    # buffers.
    SIXEL_BODY = /\A(?>[?-~$-]|#\d{1,5}(?>;2;\d{1,3};\d{1,3};\d{1,3})?|!\d{1,9}[?-~])*\z/
    private_constant :ROW_ALIGN, :SIXEL_COLORS, :SIXEL_BODY

    # Fields of +struct ncvisual+ (notcurses 3.0.18,
    # src/lib/visual-details.h:22-29): the public API reads and writes one pixel
    # at a time. {#rotate} uses them only through Internal.buffer, which checks
    # the version of the library and the fields; +details+ must not be touched.
    #
    # @api private
    class Internals < ::FFI::Struct
      layout :details, :pointer, :data, :pointer, :pixx, :uint, :pixy, :uint, :rowstride, :uint, :owndata, :bool
    end
    private_constant :Internals

    # Geometry of a blit computed by notcurses (+ncvgeom+), copied into an
    # immutable object. The fields in pixels refer to the image, those in cells
    # to the plane.
    class Geometry
      # @return [Integer] rows of the image, in pixels
      attr_reader :pixy
      # @return [Integer] columns of the image, in pixels
      attr_reader :pixx
      # @return [Integer] height of a cell in pixels (0 if the terminal does not report it)
      attr_reader :cdimy
      # @return [Integer] width of a cell in pixels (0 if the terminal does not report it)
      attr_reader :cdimx
      # @return [Integer] drawn rows, in pixels, after the scaling
      attr_reader :rpixy
      # @return [Integer] drawn columns, in pixels, after the scaling
      attr_reader :rpixx
      # @return [Integer] rows of cells occupied
      attr_reader :rcelly
      # @return [Integer] columns of cells occupied
      attr_reader :rcellx
      # @return [Integer] vertical pixels per cell with the chosen blitter
      attr_reader :scaley
      # @return [Integer] horizontal pixels per cell with the chosen blitter
      attr_reader :scalex
      # @return [Integer] first row of the drawn region, in pixels
      attr_reader :begy
      # @return [Integer] first column of the drawn region, in pixels
      attr_reader :begx
      # @return [Integer] rows of the drawn region, in pixels
      attr_reader :leny
      # @return [Integer] columns of the drawn region, in pixels
      attr_reader :lenx
      # @return [Integer] maximum rows of a bitmap (:pixel blitter; otherwise 0)
      attr_reader :maxpixely
      # @return [Integer] maximum columns of a bitmap (:pixel blitter; otherwise 0)
      attr_reader :maxpixelx
      # @return [Symbol, Integer] blitter that notcurses will use (:ascii,
      #   :half, ...)
      attr_reader :blitter

      # @param geom [FFI::NcVgeom] struct filled in by +ncvisual_geom+
      # @raise [TypeError] if geom is not an FFI::NcVgeom
      def initialize(geom)
        raise TypeError, "geom must be Notcurses::FFI::NcVgeom, not #{Util.class_name(geom)}" unless FFI::NcVgeom === geom

        @pixy = geom[:pixy]
        @pixx = geom[:pixx]
        @cdimy = geom[:cdimy]
        @cdimx = geom[:cdimx]
        @rpixy = geom[:rpixy]
        @rpixx = geom[:rpixx]
        @rcelly = geom[:rcelly]
        @rcellx = geom[:rcellx]
        @scaley = geom[:scaley]
        @scalex = geom[:scalex]
        @begy = geom[:begy]
        @begx = geom[:begx]
        @leny = geom[:leny]
        @lenx = geom[:lenx]
        @maxpixely = geom[:maxpixely]
        @maxpixelx = geom[:maxpixelx]
        @blitter = Util.enum_symbol(Util::BLITTERS, geom[:blitter])
        freeze
      end

      # @return [Hash{Symbol => Integer, Symbol}] the fields, in the order of +ncvgeom+
      def to_h
        {pixy: @pixy, pixx: @pixx, cdimy: @cdimy, cdimx: @cdimx, rpixy: @rpixy, rpixx: @rpixx,
         rcelly: @rcelly, rcellx: @rcellx, scaley: @scaley, scalex: @scalex, begy: @begy, begx: @begx,
         leny: @leny, lenx: @lenx, maxpixely: @maxpixely, maxpixelx: @maxpixelx, blitter: @blitter}
      end

      # @param other [Object] object to compare
      # @return [Boolean]
      def ==(other) = Geometry === other && other.to_h == to_h
      alias_method :eql?, :==

      # @return [Integer]
      def hash = [Geometry, to_h].hash

      # @return [String]
      def inspect
        "#<Notcurses::Visual::Geometry #{@pixy}x#{@pixx} px -> #{@rcelly}x#{@rcellx} cells blitter=#{@blitter.inspect}>"
      end
    end

    # @return [Context] context that the visual belongs to
    attr_reader :context

    # Wraps a newly created ncvisual* and registers it in the context, which
    # closes it before +notcurses_stop+. There is usually no need to call it:
    # use the +from_*+ constructors.
    #
    # @api private
    # @param ptr [::FFI::Pointer] non-NULL ncvisual*, owned by the caller
    # @param context [Context] the active context
    # @param file [Boolean] true if the visual comes from +ncvisual_from_file+
    # @raise [VisualError] if ptr is NULL
    # @raise [TypeError] if ptr is not a ::FFI::Pointer or context is not a
    #   Context
    def initialize(ptr, context, file: false)
      Util.check_ptr!(ptr, VisualError, "ncvisual*")
      raise TypeError, "context must be Notcurses::Context, not #{Util.class_name(context)}" unless Context === context

      @ptr = ptr
      @context = context
      @owner = context
      @closed = false
      @file = file
      @in_use = [] # one object per operation in progress on the visual (visual_guard): they defer ncvisual_destroy
      @reshaping = false # true while rotate holds the pixel buffer (reshaping)
      @frame_spent = false # the mark of the call that may have emptied the ffmpeg frame (refresh_frame!)
      @stream_mark = nil # the mark of stream while the C call of the stream is in progress (stream_function)
      @stream_depth = 0 # the callbacks open in the thread at the entry of the C call of the stream
      @claims = [] # requests for ncvisual_destroy: only the first one runs it (release_native!)
      @destroyed = false
      context.adopt(self)
    end

    # --- constructors ---

    # Opens a multimedia file, like {.from_file}; with a block it passes the
    # visual to the block and closes it at the end, like File.open.
    #
    # @param path [String, #to_path] path of the file
    # @yieldparam visual [Visual]
    # @return [Visual] the visual; with a block, the value of the block
    # @raise [VisualError] if +ncvisual_from_file+ returns NULL
    # @raise [TypeError, ArgumentError] if path is not a valid path
    # @raise [ClosedError] if there is no active Context
    def self.open(path, &block) = from_file(path, &block)

    # Loads an image or a video and decodes its first frame
    # (+ncvisual_from_file+). Formats: anything with a video stream that ffmpeg
    # opens (PNG, JPEG, GIF, MKV, ...).
    #
    # Threads: the C call opens and reads the file with ffmpeg without the GVL
    # (a FIFO, a URL or a slow file system has no time limit): the other Ruby
    # threads run, but they must not use the same context until the call
    # returns. The C call does not use the context: a {Context#close} during the
    # read (from another thread or from the at_exit hook) stops notcurses at
    # once, and when the call returns, from_file destroys the visual just
    # created and raises ClosedError. An asynchronous exception (Ctrl-C,
    # Thread#raise, Timeout, the kill of {FdPlane#close}) wakes the C call (for
    # example the opening of a FIFO without a writer) and arrives on its return:
    # before it raises the exception, from_file destroys the visual, if one was
    # created, which closes the file. Limit: on Ruby 3.1, 3.2 and 3.3 the
    # Interrupt of a signal (Ctrl-C) cannot be deferred, and the visual created
    # by the C code can stay allocated, with the file open, until the end of the
    # process. On every version, an exception that arrives exactly when
    # from_file returns, after the visual has been handed over, leaves the
    # visual to the context, which destroys it with {Context#close}.
    #
    # @param path [String, #to_path] path of the file
    # @yieldparam visual [Visual] (optional) the visual, closed at the end of
    #   the block
    # @return [Visual] the visual; with a block, the value of the block
    # @raise [VisualError] if the file does not exist, is not multimedia, has no
    #   video stream, or if notcurses has no ffmpeg (context opened with core:
    #   true)
    # @raise [TypeError, ArgumentError] if path is not a valid path
    # @raise [ClosedError] if there is no active Context, or if the context is
    #   closed during the read
    def self.from_file(path, &block)
      ctx = Internal.context!
      file = Util.string!(File.path(path), "path")
      raise ArgumentError, "path is empty" if file.empty?

      Util.create_resource(block) do
        # the C call does not use the context: a close during the read stops the context at once
        ptr = FFI.ncvisual_from_file(file)
        if ptr.null?
          raise VisualError, "ncvisual_from_file(#{file.inspect}) returned NULL (missing file, not a multimedia " \
                             "file, or no video stream? context opened with core: true?)"
        end
        Guard.run do
          ctx.to_ptr # context closed during the read: the visual no longer has a context to belong to
          new(ptr, ctx, file: true)
        rescue ClosedError
          FFI.ncvisual_destroy(ptr)
          raise
        end
      end
    end

    # Visual from RGBA pixels (+ncvisual_from_rgba+): 4 bytes per pixel, R, G,
    # B, A in this order (the format of {Pixel}).
    #
    # 3.0.18 bugs, worked around: the C function accepts rowstride < cols * 4
    # and leaves pixels uninitialized (visual.c:784) and, without ffmpeg, with
    # rowstride > cols * 4 it writes past the end of the buffer (visual.c:768,
    # 801). The wrapper validates rowstride and passes packed rows to the C
    # function.
    #
    # @param data [String] pixels, at least rows * rowstride bytes
    # @param rows [Integer] rows, >= 1
    # @param cols [Integer] columns, >= 1
    # @param rowstride [Integer, nil] bytes per row in data, a multiple of 4 and
    #   >= cols * 4; nil = cols * 4
    # @yieldparam visual [Visual] (optional) the visual, closed at the end of
    #   the block
    # @return [Visual] the visual; with a block, the value of the block
    # @raise [VisualError] if +ncvisual_from_rgba+ returns NULL
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if there is no active Context
    def self.from_rgba(data, rows:, cols:, rowstride: nil, &block)
      ctx = Internal.context!
      buf = Internal.pixel_buffer(data, rows, cols, 4, rowstride)
      wrap(ctx, FFI.ncvisual_from_rgba(buf, rows, cols * 4, cols), "ncvisual_from_rgba", &block)
    end

    # Visual from packed RGB pixels (+ncvisual_from_rgb_packed+): 3 bytes per
    # pixel, R, G, B, with the same alpha for all of them.
    #
    # @param data [String] pixels, at least rows * rowstride bytes
    # @param rows [Integer] rows, >= 1
    # @param cols [Integer] columns, >= 1
    # @param rowstride [Integer, nil] bytes per row, a multiple of 3 and >= cols *
    #   3; nil = cols * 3
    # @param alpha [Integer] alpha of the pixels, 0..255 (for a value out of
    #   range the C function sets 0 without an error)
    # @yieldparam visual [Visual] (optional) the visual, closed at the end of
    #   the block
    # @return [Visual] the visual; with a block, the value of the block
    # @raise [VisualError] if +ncvisual_from_rgb_packed+ returns NULL
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if there is no active Context
    def self.from_rgb_packed(data, rows:, cols:, rowstride: nil, alpha: 255, &block)
      ctx = Internal.context!
      Util.uint8!(alpha, "alpha")
      buf = Internal.pixel_buffer(data, rows, cols, 3, rowstride)
      wrap(ctx, FFI.ncvisual_from_rgb_packed(buf, rows, cols * 3, cols, alpha), "ncvisual_from_rgb_packed", &block)
    end

    # Visual from RGBx pixels (+ncvisual_from_rgb_loose+): 4 bytes per pixel, R,
    # G, B and an ignored byte, replaced by alpha.
    #
    # 3.0.18 bug, worked around: with a rowstride larger than the internal
    # stride the C function copies whole rows past the end of the buffer (heap
    # overflow, visual.c:884). The wrapper passes packed rows to the C function.
    #
    # @param data [String] pixels, at least rows * rowstride bytes
    # @param rows [Integer] rows, >= 1
    # @param cols [Integer] columns, >= 1
    # @param rowstride [Integer, nil] bytes per row, a multiple of 4 and >= cols *
    #   4; nil = cols * 4
    # @param alpha [Integer] alpha of the pixels, 0..255 (for a value out of
    #   range the C function keeps the fourth byte of data)
    # @yieldparam visual [Visual] (optional) the visual, closed at the end of
    #   the block
    # @return [Visual] the visual; with a block, the value of the block
    # @raise [VisualError] if +ncvisual_from_rgb_loose+ returns NULL
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if there is no active Context
    def self.from_rgb_loose(data, rows:, cols:, rowstride: nil, alpha: 255, &block)
      ctx = Internal.context!
      Util.uint8!(alpha, "alpha")
      buf = Internal.pixel_buffer(data, rows, cols, 4, rowstride)
      wrap(ctx, FFI.ncvisual_from_rgb_loose(buf, rows, cols * 4, cols, alpha), "ncvisual_from_rgb_loose", &block)
    end

    # Visual from BGRA pixels (+ncvisual_from_bgra+): 4 bytes per pixel, B, G,
    # R, A.
    #
    # @param data [String] pixels, at least rows * rowstride bytes
    # @param rows [Integer] rows, >= 1
    # @param cols [Integer] columns, >= 1
    # @param rowstride [Integer, nil] bytes per row, a multiple of 4 and >= cols *
    #   4; nil = cols * 4
    # @yieldparam visual [Visual] (optional) the visual, closed at the end of
    #   the block
    # @return [Visual] the visual; with a block, the value of the block
    # @raise [VisualError] if +ncvisual_from_bgra+ returns NULL
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if there is no active Context
    def self.from_bgra(data, rows:, cols:, rowstride: nil, &block)
      ctx = Internal.context!
      buf = Internal.pixel_buffer(data, rows, cols, 4, rowstride)
      wrap(ctx, FFI.ncvisual_from_bgra(buf, rows, cols * 4, cols), "ncvisual_from_bgra", &block)
    end

    # Visual from pixels that are indexes into a palette: each pixel takes
    # pstride bytes, and the first one is the index.
    #
    # 3.0.18 bug, worked around: +ncvisual_from_palidx+ ignores the colors of
    # the palette (visual.c:969): an entry with the default color becomes a
    # color derived from the index, and any other entry becomes a transparent
    # pixel. The wrapper does not call it: it builds the RGBA pixels from the
    # palette in Ruby and creates the visual like {.from_rgba}. Each entry gives
    # RGB = color of the channel, and alpha 0 if the alpha of the channel is
    # +:transparent+, otherwise 255 (blend and highcontrast make no sense for a
    # pixel: it is opaque); an entry with the default color becomes white,
    # 0xffffff. An entry with a palette index ({Channel.palindex}) has no RGB
    # color and raises ArgumentError (ICH-551). The cost is proportional to the
    # area.
    #
    # @param data [String] indexes, at least rows * rowstride bytes
    # @param rows [Integer] rows, >= 1
    # @param cols [Integer] columns, >= 1
    # @param palette [Array<Channel>] from 1 to 256 entries; each index in data
    #   must be < palette.size
    # @param rowstride [Integer, nil] bytes per row, a multiple of pstride and
    #   >= cols * pstride; nil = cols * pstride
    # @param pstride [Integer] bytes per pixel, >= 1
    # @yieldparam visual [Visual] (optional) the visual, closed at the end of
    #   the block
    # @return [Visual] the visual; with a block, the value of the block
    # @raise [VisualError] if an index in data is >= palette.size, or if
    #   +ncvisual_from_rgba+ returns NULL
    # @raise [TypeError, ArgumentError] if an argument is not valid (including a
    #   palette entry with a palette index)
    # @raise [ClosedError] if there is no active Context
    def self.from_palidx(data, rows:, cols:, palette:, rowstride: nil, pstride: 1, &block)
      Internal.context!
      Util.integer!(pstride, "pstride", 1..Util::INT32.max)
      palette = Util.array!(palette, "palette")
      unless (1..FFI::NCPALETTESIZE).cover?(palette.size)
        raise ArgumentError, "palette has #{palette.size} entries: it needs from 1 to #{FFI::NCPALETTESIZE}"
      end

      colors = palette.each_with_index.map do |channel, i|
        raise TypeError, "palette[#{i}] must be Notcurses::Channel, not #{Util.class_name(channel)}" unless Channel === channel

        # value read with the bound reader of the core, and an exact channel: value, alpha and the other methods of the
        # subclass do not run (ICH-789)
        channel = Channel.new(value: Util.own_value(Channel, channel))
        raise ArgumentError, "palette[#{i}] has a palette index, not an RGB color" if channel.palindex?

        r, g, b = channel.default? ? [255, 255, 255] : channel.rgb
        [r, g, b, (channel.alpha == :transparent) ? 0 : 255].pack("C4")
      end
      buf = Internal.pixel_buffer(data, rows, cols, pstride, rowstride)
      indices = buf.get_bytes(0, rows * cols * pstride)
      rgba = Array.new(rows * cols) do |i|
        index = indices.getbyte(i * pstride)
        colors.fetch(index) { raise VisualError, "index #{index} in data >= palette.size (#{colors.size})" }
      end.join
      from_rgba(rgba, rows: rows, cols: cols, &block)
    end

    # Visual from the content of a plane (+ncvisual_from_plane+): each cell
    # becomes the pixels of the blitter (for example 2 rows per cell with
    # :half). The cells must contain only spaces or the blocks of the blitter.
    # Without arguments it converts the whole plane, like {Plane#as_rgba}.
    #
    # @param plane [Plane]
    # @param blitter [Symbol, Integer] blitter used to read the cells (:ascii,
    #   :half, ...; not :default and not :pixel). :four_by_one and :eight_by_one
    #   (only for plots) raise ArgumentError
    # @param y [Integer, nil] starting row, >= 0; nil = row of the cursor
    # @param x [Integer, nil] starting column, >= 0; nil = column of the cursor
    # @param rows [Integer, nil] rows, >= 1; nil = up to the edge
    # @param cols [Integer, nil] columns, >= 1; nil = up to the edge
    # @yieldparam visual [Visual] (optional) the visual, closed at the end of
    #   the block
    # @return [Visual] the visual; with a block, the value of the block
    # @raise [VisualError] if the C function returns NULL: blitter :default,
    #   :pixel or not available, region outside the plane, cells with other
    #   glyphs or never written
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if the plane is closed
    def self.from_plane(plane, blitter:, y: 0, x: 0, rows: nil, cols: nil, &block)
      created = Guard.run do
        raise TypeError, "plane must be Notcurses::Plane, not #{Util.class_name(plane)}" unless Plane === plane

        begy, begx, leny, lenx = Util.c_region(y, x, rows, cols)
        # pointer and context of the plane read with the methods of the wrapper: a user to_ptr or context does not run
        # (ICH-789)
        plane_ptr = Util.ptr_of(plane, Plane, "plane")
        ctx = Util.context_of(plane)
        ptr = FFI.ncvisual_from_plane(plane_ptr, Util.image_blitter_value(blitter), begy, begx, leny, lenx)
        wrap(ctx, ptr, "ncvisual_from_plane (blitter :default or :pixel? region outside the plane? cells " \
                       "with glyphs other than spaces and blocks?)")
      end
      # the block runs outside the operation (ICH-541): a Fiber suspended in the block does not keep the stop waiting
      Util.with_resource(created, &block)
    end

    # Visual from a sixel sequence (+ncvisual_from_sixel+), for example
    # "\ePq#0;2;100;0;0#0~~\e\\".
    #
    # The 3.0.18 decoder writes or reads outside the buffers with color indexes
    # >= 65535, truncated color definitions, "!" without digits and, if rows is
    # not a multiple of 6, with the rows of the last band beyond rows
    # (sixel.h:131, 167, 180). The wrapper checks the sequence before the call
    # and accepts only what the decoder reads safely: "#n" (n < 65535) with an
    # optional definition ";2;r;g;b", data "?".."~", "!n" followed by a data
    # character, "$" and "-", up to the first ESC; the header before the first
    # "#" or "-" is skipped. When rows is not a multiple of 6 it decodes the
    # whole bands and crops.
    #
    # @param sixel [String] the sequence
    # @param rows [Integer] rows of the image, >= 1
    # @param cols [Integer] columns of the image, >= 1
    # @yieldparam visual [Visual] (optional) the visual, closed at the end of
    #   the block
    # @return [Visual] the visual; with a block, the value of the block
    # @raise [ArgumentError] if the sequence does not follow the accepted syntax
    # @raise [VisualError] if the decoder rejects it (for example data beyond
    #   rows or cols)
    # @raise [TypeError] if an argument has the wrong type
    # @raise [ClosedError] if there is no active Context
    def self.from_sixel(sixel, rows:, cols:, &block)
      ctx = Internal.context!
      text = Util.string!(sixel, "sixel")
      Internal.dims!(rows, cols)
      tall = (rows + 5) / 6 * 6
      Internal.dims!(tall, cols)
      Internal.sixel_check!(text)
      ptr = Util.check_ptr!(FFI.ncvisual_from_sixel(text, tall, cols), VisualError, "ncvisual_from_sixel")
      unless tall == rows
        begin
          cropped = Internal.crop(ptr, 0, 0, rows, cols)
        ensure
          FFI.ncvisual_destroy(ptr)
        end
        ptr = cropped
      end
      wrap(ctx, ptr, "ncvisual_from_sixel", &block)
    end

    # --- functions without a visual ---

    # Blitter that notcurses chooses for media with blitter: :default
    # (+ncvisual_media_defblitter+).
    #
    # @param scale [Symbol] :none, :scale, :stretch, :none_hires, :scale_hires
    # @return [Symbol] for example :half
    # @raise [ArgumentError] if scale is not valid
    # @raise [ClosedError] if there is no active Context
    def self.media_default_blitter(scale: :none)
      Guard.run do
        ctx = Internal.context!
        Util.enum_symbol(Util::BLITTERS, FFI.ncvisual_media_defblitter(ctx.to_ptr, Util.scale_value(scale)))
      end
    end

    # Draws RGBA pixels on a plane without creating a Visual, like
    # +ncblit_rgba+: the wrapper copies the pixels into a temporary ncvisual
    # (+ncvisual_from_rgba+), which the check of the wide glyphs also needs, and
    # draws it with +ncvisual_blit+ (ICH-562).
    #
    # Wide glyphs (ICH-486): the C code writes each cell on its own, and a blit
    # on one half of a wide glyph would leave the other half orphaned. The
    # wrapper clears the other half, which becomes an empty cell, like
    # {Plane#polyfill}. The check reads only the glyphs that straddle the sides
    # of the rectangle of the blit (ICH-549): the cost is proportional to the
    # rows of the blit. With :braille, which does not touch the cells that have
    # only transparent pixels, it also looks for the glyphs inside the
    # rectangle: with notcurses 3.0.18 it looks in a copy of the framebuffer of
    # the plane, about 1 ms on a 60x200 plane without wide glyphs (ICH-556),
    # plus the cell reads of each wide glyph in the rectangle; with another
    # version, or on a plane with a bitmap, it looks cell by cell, with a cost
    # proportional to the area of the blit. On a plane with a bitmap (a :pixel
    # blit without child:, which leaves the cells under the bitmap) notcurses
    # does not read the cells: the wrapper reads them from the framebuffer
    # (ICH-669), about 2 ms for a blit on a 20x80 plane, 3 ms with the plane
    # full of wide glyphs. With a library other than 3.0.18, on a plane with a
    # bitmap the check does not see the glyphs, and the halves stay orphaned.
    #
    # @param data [String] R, G, B, A pixels; at least rows * rowstride bytes
    # @param plane [Plane] plane to draw on (no new plane is created)
    # @param rows [Integer] rows of the image, >= 1
    # @param cols [Integer] columns of the image, >= 1
    # @param rowstride [Integer, nil] bytes per row, a multiple of 4 and >= cols *
    #   4; nil = cols * 4
    # @param options [Hash] y:, x:, scale:, blitter:, pxoffy:, pxoffx:,
    #   no_degrade:, blend:, no_interpolate:, transcolor:, as in {#blit}
    # @return [Plane] plane
    # @raise [VisualError] if the temporary visual or +ncvisual_blit+ fails;
    #   before the drawing, as in {#blit}, if +ncvisual_geom+ rejects the
    #   options (ICH-769) or if the :pixel bitmap is degenerate or, with
    #   scaling, wider than the plane (ICH-750)
    # @raise [PlaneError] if the blitter is :pixel and the plane is being
    #   rotated ({Plane#rotate_cw})
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if the plane is closed
    def self.blit_rgba(data, plane:, rows:, cols:, rowstride: nil, **options)
      Guard.run do
        buf = Internal.pixel_buffer(data, rows, cols, 4, rowstride)
        blit_buffer(plane, rows, cols, "ncvisual_blit", options, pixels: buf) do |vopts, src, ctx|
          FFI.ncvisual_blit(ctx.to_ptr, src, vopts).null? ? -1 : 0
        end
      end
    end

    # Draws BGRx pixels on a plane (+ncblit_bgrx+): 4 bytes per pixel, B, G, R
    # and an ignored byte; the pixels are opaque.
    #
    # Wide glyphs: as in {.blit_rgba}.
    #
    # @param data [String] pixels, at least rows * rowstride bytes
    # @param plane [Plane] plane to draw on
    # @param rows [Integer] rows, >= 1
    # @param cols [Integer] columns, >= 1
    # @param rowstride [Integer, nil] bytes per row, a multiple of 4 and >= cols *
    #   4; nil = cols * 4
    # @param options [Hash] as in {.blit_rgba}
    # @return [Plane] plane
    # @raise [VisualError] if +ncblit_bgrx+ fails, or before the drawing as in
    #   {.blit_rgba}
    # @raise [PlaneError] if the blitter is :pixel and the plane is being
    #   rotated ({Plane#rotate_cw})
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if the plane is closed
    def self.blit_bgrx(data, plane:, rows:, cols:, rowstride: nil, **options)
      buf = Internal.pixel_buffer(data, rows, cols, 4, rowstride)
      blit_buffer(plane, rows, cols, "ncblit_bgrx", options, pixels: buf) { |vopts| FFI.ncblit_bgrx(buf, cols * 4, vopts) }
    end

    # Draws RGBx pixels on a plane (+ncblit_rgb_loose+): 4 bytes per pixel, R,
    # G, B and an ignored byte, replaced by alpha.
    #
    # Wide glyphs: as in {.blit_rgba}.
    #
    # @param data [String] pixels, at least rows * rowstride bytes
    # @param plane [Plane] plane to draw on
    # @param rows [Integer] rows, >= 1
    # @param cols [Integer] columns, >= 1
    # @param rowstride [Integer, nil] bytes per row, a multiple of 4 and >= cols *
    #   4; nil = cols * 4
    # @param alpha [Integer] alpha of the pixels, 0..255
    # @param options [Hash] as in {.blit_rgba}
    # @return [Plane] plane
    # @raise [VisualError] if +ncblit_rgb_loose+ fails, or before the drawing as
    #   in {.blit_rgba}
    # @raise [PlaneError] if the blitter is :pixel and the plane is being
    #   rotated ({Plane#rotate_cw})
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if the plane is closed
    def self.blit_rgb_loose(data, plane:, rows:, cols:, rowstride: nil, alpha: 255, **options)
      Util.uint8!(alpha, "alpha")
      buf = Internal.pixel_buffer(data, rows, cols, 4, rowstride)
      blit_buffer(plane, rows, cols, "ncblit_rgb_loose", options, pixels: buf) do |vopts|
        FFI.ncblit_rgb_loose(buf, cols * 4, vopts, alpha)
      end
    end

    # Draws packed RGB pixels on a plane: 3 bytes per pixel, R, G, B.
    #
    # 3.0.18 bug, worked around: +ncblit_rgb_packed+ reads the pixels with a
    # step of 1 byte instead of 3 (visual.c:494) and draws wrong colors. The
    # wrapper does not use it: it creates a temporary visual with
    # +ncvisual_from_rgb_packed+, which is correct, and draws it with
    # +ncvisual_blit+.
    #
    # Wide glyphs: as in {.blit_rgba}.
    #
    # @param data [String] pixels, at least rows * rowstride bytes
    # @param plane [Plane] plane to draw on
    # @param rows [Integer] rows, >= 1
    # @param cols [Integer] columns, >= 1
    # @param rowstride [Integer, nil] bytes per row, a multiple of 3 and >= cols *
    #   3; nil = cols * 3
    # @param alpha [Integer] alpha of the pixels, 0..255
    # @param options [Hash] as in {.blit_rgba}
    # @return [Plane] plane
    # @raise [VisualError] if the temporary visual or +ncvisual_blit+ fails;
    #   before the drawing, as in {#blit}, if +ncvisual_geom+ rejects the
    #   options (ICH-769) or if the :pixel bitmap is degenerate or, with
    #   scaling, wider than the plane (ICH-750)
    # @raise [PlaneError] if the blitter is :pixel and the plane is being
    #   rotated ({Plane#rotate_cw})
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if the plane is closed
    def self.blit_rgb_packed(data, plane:, rows:, cols:, rowstride: nil, alpha: 255, **options)
      Guard.run do
        raise TypeError, "plane must be Notcurses::Plane, not #{Util.class_name(plane)}" unless Plane === plane

        Util.uint8!(alpha, "alpha")
        buf = Internal.pixel_buffer(data, rows, cols, 3, rowstride)
        blit_buffer(plane, rows, cols, "ncvisual_blit", options, pixels: buf, packed_alpha: alpha) do |vopts, src, ctx|
          FFI.ncvisual_blit(ctx.to_ptr, src, vopts).null? ? -1 : 0
        end
      end
    end

    # @param ctx [Context] owner context
    # @param ptr [::FFI::Pointer] pointer returned by the C function
    # @param what [String] name of the C function, for the error message
    # @return [Visual] the visual created; with a block, the value of the block
    # @raise [VisualError] if ptr is NULL
    def self.wrap(ctx, ptr, what, &block)
      raise VisualError, "#{what} returned NULL" if ptr.null?

      Util.with_resource(new(ptr, ctx), &block)
    end

    # Runs an ncblit_* on the plane: leny/lenx = the whole image. The rectangle
    # of the blit is computed on a temporary ncvisual with the bytes of pixels:
    # only its size matters, and it is equal to the size of the ncvisual that
    # the ncblit_* creates in the C code (blit.c:1463). The block receives
    # vopts, the temporary ncvisual* and the context: {.blit_rgba} and
    # {.blit_rgb_packed} draw it, without a second ncvisual in the C code. The
    # temporary ncvisual has no {Visual} wrapper: its destruction does not go
    # through {#close}, which is forbidden in callbacks (ICH-736).
    # @param plane [Plane] plane to draw on
    # @param rows [Integer] rows of the image
    # @param cols [Integer] columns of the image
    # @param what [String] name of the C function, for the error message
    # @param options [Hash] as in {.blit_rgba}
    # @param pixels [::FFI::Pointer] rows * cols pixels of 4 bytes, R, G, B, A;
    #   of 3 bytes, R, G, B, with packed_alpha
    # @param packed_alpha [Integer, nil] alpha of the pixels of 3 bytes: the
    #   temporary ncvisual comes from +ncvisual_from_rgb_packed+
    # @return [Plane] plane
    # @raise [TypeError] if plane is not a Plane
    # @raise [VisualError] if the C function fails
    def self.blit_buffer(plane, rows, cols, what, options, pixels:, packed_alpha: nil)
      Guard.run do
        raise TypeError, "plane must be Notcurses::Plane, not #{Util.class_name(plane)}" unless Plane === plane

        ctx = Util.context_of(plane)
        vopts = Internal.options(ctx, plane, **options)
        vopts[:leny] = rows
        vopts[:lenx] = cols
        src = nil
        rc = begin
          # an asynchronous exception on return from the C call arrives after the assignment, inside the begin: only the
          # creation is protected, the blit can still be interrupted
          Thread.handle_interrupt(Object => :never) do
            src = if packed_alpha
              FFI.ncvisual_from_rgb_packed(pixels, rows, cols * 3, cols, packed_alpha)
            else
              FFI.ncvisual_from_rgba(pixels, rows, cols * 4, cols)
            end
          end
          if src.null?
            raise VisualError, "#{what}: ncvisual_from_#{packed_alpha ? "rgb_packed" : "rgba"} returned NULL"
          end

          # read again (ICH-765) before the geometry and before the drawing, as in Visual#blit: the last part of
          # Internal.options and the check of the wide glyphs can close plane after Internal.options has saved its
          # address
          vopts[:n] = Util.ptr_of(plane, Plane, "plane")
          Internal.keeping_glyphs_whole(ctx, plane, src, vopts) do
            vopts[:n] = Util.ptr_of(plane, Plane, "plane")
            yield vopts, src, ctx
          end
        ensure
          # no C method before the destruction: an asynchronous exception on its return would skip the destruction
          # (ICH-736); ncvisual_destroy(NULL) does nothing (visual.c:1231-1232)
          FFI.ncvisual_destroy(src) if src
        end
        ctx.raise_callback_errors!
        Util.check!(rc, VisualError, what)
        plane
      end
    end
    private_class_method :wrap, :blit_buffer

    # --- lifecycle ---

    # Destroys the visual (+ncvisual_destroy+). Idempotent. The planes on which
    # it was drawn do not change.
    #
    # During a method that uses the visual (every instance method, for example
    # {#at}, {#rotate}, {#blit} or {#decode}), in another thread or interrupted
    # by a +trap+ handler, the visual appears closed at once, and
    # +ncvisual_destroy+ happens after the end of the method, even if the close
    # comes from a Fiber or a thread created by the handler (ICH-682). After
    # {#decode}, {#decode_loop} and {#stream} it happens on their return, in
    # their thread: the operations in progress in other threads on other objects
    # do not defer it. After the other methods, and after a call that runs
    # inside another operation of its thread (for example {#decode} in the block
    # of {#stream} of another visual), the destruction goes into the queue
    # instead: it happens at the exit of the last wrapper operation in progress
    # in the process, even if that operation does not use this visual (ICH-668).
    # The same applies to a close from a +trap+ handler that has interrupted an
    # operation of the current thread that does not use the visual. A Fiber
    # suspended inside a method of the visual holds the visual, and the close of
    # the context, until it is resumed. After an asynchronous exception that
    # arrived before the destruction, a later close (or the close of the
    # context) runs it.
    #
    # @return [nil]
    # @raise [VisualError] inside a callback that notcurses calls in the current
    #   thread (for example the block of {#stream}, while the C code uses the
    #   visual)
    def close
      return nil if @destroyed

      unless @closed
        ctx = @context
        ctx.check_not_in_callback!("Visual#close", VisualError) if ctx.in_callback?
        @closed = true # before reading the operations in progress
      end
      return nil unless @in_use.empty? # visual_guard destroys it at its exit

      Guard.running_here? ? Guard.defer(self) : release_native!
      nil
    end
    alias_method :destroy, :close

    # +ncvisual_destroy+, only once: from {#close}, at the exit of visual_guard
    # or from the queue of {Guard}. It does nothing while a method uses the
    # visual (visual_guard): visual_guard repeats it at its exit.
    #
    # @api private
    # @return [nil]
    def release_native!
      return nil if @destroyed || !@in_use.empty?

      claim = Object.new
      destroying = false
      begin
        # it runs only once: as in Context#release_native!
        @claims << claim
        return nil unless @claims.first.equal?(claim)

        # before the call: Ruby delivers an asynchronous exception on its return, when the visual is already freed
        @destroyed = destroying = true
        FFI.ncvisual_destroy(@ptr)
      ensure
        @claims.clear if !destroying && @claims.first.equal?(claim) # interrupted before the call: a close repeats it
      end
      @context.disown(self)
      nil
    end

    # --- geometry ---

    # Size of the image in pixels (+ncvisual_geom+ without a context).
    #
    # @return [Array(Integer, Integer)] [rows, columns]
    # @raise [VisualError] if +ncvisual_geom+ fails
    # @raise [ClosedError] if the visual is closed
    def dims
      Guard.run do
        visual_guard { Internal.pixel_dims(to_ptr) }
      end
    end

    # Geometry that {#blit} would have with the same options (+ncvisual_geom+):
    # chosen blitter, size after the scaling, cells occupied. It does not draw.
    # With a region the wrapper computes it, like {#blit}, on the copy of the
    # region; pixy, pixx, begy and begx stay those of the visual. With plane:
    # without child: and with the :pixel blitter, it raises the same VisualError
    # as {#blit} when the bitmap is degenerate or, with scaling (scale:
    # :stretch, :scale or :scale_hires), wider than the plane (ICH-750). Without
    # scaling (scale: :none or :none_hires), +ncvisual_geom+ itself already
    # rejects a bitmap that does not fit in the plane, counting one more cell
    # with pxoffy/pxoffx (see {#blit}): geometry raises
    # "ncvisual_geom failed (-1)", {#blit} raises the geometry error (ICH-769).
    #
    # @param plane [Plane, nil] as in {#blit}
    # @param child [Boolean] as in {#blit}
    # @param begy [Integer] as in {#blit}
    # @param begx [Integer] as in {#blit}
    # @param leny [Integer] as in {#blit}
    # @param lenx [Integer] as in {#blit}
    # @param options [Hash] the other options of {#blit}
    # @return [Geometry]
    # @raise [VisualError] if +ncvisual_geom+ fails (for example an unavailable
    #   blitter with no_degrade: true, or, without scaling, a :pixel bitmap that
    #   does not fit in the plane), or if {#blit} with the same options would
    #   reject the :pixel bitmap before the C call (ICH-750)
    # @raise [TypeError, ArgumentError] if an option is not valid
    # @raise [ClosedError] if the visual, the plane or the context is closed
    def geometry(plane: nil, child: false, begy: 0, begx: 0, leny: 0, lenx: 0, **options)
      Guard.run do
        visual_guard do
          ctx = @context
          vopts = Internal.options(ctx, plane, **options)
          Internal.child!(vopts, plane, child)
          geom = FFI::NcVgeom.new
          rc = with_region(to_ptr, begy, begx, leny, lenx) do |src, original|
            # read again (ICH-765): the last part of Internal.options and the crop of the region can close plane after
            # Internal.options has saved its address; the pointer of the plane is read with the methods of the wrapper
            # (ICH-789)
            vopts[:n] = Util.ptr_of(plane, Plane, "plane") if plane
            r = FFI.ncvisual_geom(ctx.to_ptr, src, vopts, geom)
            geom[:pixy], geom[:pixx], geom[:begy], geom[:begx] = original if original
            r
          end
          Util.check!(rc, VisualError, "ncvisual_geom")
          # the same rejection as blit on an existing plane (ICH-750)
          if geom[:blitter] == FFI::NCBLIT_PIXEL && plane && !child
            Internal.check_pixel_fit!(geom, FFI.ncplane_dim_x(Util.ptr_of(plane, Plane, "plane")))
          end
          Geometry.new(geom)
        end
      end
    end

    # --- frame ---

    # Decodes the next frame (+ncvisual_decode+): the pixels of the visual
    # become those of the new frame. {.from_file} has already decoded the first
    # one; an image has only one frame.
    #
    # Threads: the C call reads the file without the GVL, as in {.from_file}:
    # the other Ruby threads run, but they must not use the same context until
    # the call returns. The C call uses only the visual: a close of the context
    # during the call (from another thread, from the at_exit hook or at the end
    # of the block of {Context.open}) stops notcurses at once; a close of the
    # context or of the visual leaves the visual in use until the call returns,
    # and the call then destroys it. Inside another wrapper operation in the
    # same thread (for example from a +trap+ handler that has interrupted
    # {#rotate} or {#blit}) the destruction happens instead at the exit of the
    # outermost operation, which still uses the visual (ICH-668). The call in
    # progress finishes, the next one raises ClosedError. The close does not
    # interrupt the C call: a blocked read (for example from a FIFO) holds the
    # visual until it returns, and at process exit Ruby waits for the thread.
    #
    # End of the media (ICH-748): the visual keeps the last frame. {#at} reads
    # it, and {#blit}, {#create_plane}, {#resize} and {#stream} draw it. At the
    # end of the media the C code empties the ffmpeg frame, and drawing it would
    # make the process abort in libswscale: the wrapper makes the frame valid
    # again with a copy of the pixels (+ncvisual_resize_noninterpolative+ at the
    # same size) right before the first of those calls. The copy happens once:
    # about 6 ms for a 1920x1080 frame and 25 ms for a 3840x2160 one (Ruby
    # 4.0.7, measured on 2026-12-15). During {#rotate} of the same visual (from
    # a +trap+ handler) those calls raise VisualError instead: the copy would
    # reallocate the buffer that rotate writes.
    #
    # Pixels of the decoder (ICH-763). With a file that ffmpeg already delivers
    # in RGBA (rawvideo rgba, PNG and APNG rgba, QOI, TIFF and PAM rgba, HAP,
    # DXV) the pixels of the visual are the buffer of the decoder, and with
    # rawvideo the C code frees it at the next decode, even when that decode
    # reaches the end or fails. For these formats the wrapper copies the pixels
    # into the visual before each decode, holding the GVL: 3.3 ms for a
    # 1920x1080 frame and 12.5 ms for a 3840x2160 one (Ruby 4.0.7, measured on
    # 2026-12-17); the other formats have no copy. In this way, after the end or
    # after a decode error, {#at} and {#blit} read the last decoded frame. With
    # a version of notcurses other than 3.0.18 the wrapper does not read the
    # private fields and does not copy: there, with rawvideo rgba, {#at} and
    # {#blit} read freed memory after the end.
    #
    # Limits. A +trap+ handler that brings the same visual to the end between
    # the copy of the frame of ICH-748 and the C call that draws (a few Ruby
    # instructions) still makes the process abort. A +trap+ handler that arrives
    # during the copy of the pixels of the decoder and decodes the same visual
    # up to the last frame leaves the pixels to the decoder: with rawvideo rgba,
    # after the end, {#at} and {#blit} read freed memory. A +trap+ handler that
    # resizes or rotates the same visual during one of the two copies loses its
    # change: the copy uses the size read before the handler and brings the
    # visual back to that size, with stretched pixels.
    #
    # @return [Boolean] true if there is a new frame, false at the end of the
    #   stream (the visual keeps the last frame; the C function returns 1, which
    #   is not an error)
    # @raise [VisualError] if the visual does not come from a file, if the
    #   decode or the copy of the pixels of the decoder fails, or during
    #   {#rotate} of the same visual (from a +trap+ handler or from a callback)
    # @raise [ClosedError] if the visual is closed
    def decode
      visual_guard do
        reshape_free!("Visual#decode")
        ptr = to_ptr
        # before the mark: a trap handler that draws during the copy finds the frame valid and does not remove the mark
        own_pixels!(ptr, "Visual#decode")
        # before the C call: at the end of the media the C code empties the frame (refresh_frame!); without a file the C
        # code does not touch it (ffmpeg.c:310)
        mark = @frame_spent = Object.new if @file
        rc = FFI.ncvisual_decode(ptr)
        raise VisualError, "ncvisual_decode failed (the visual does not come from a file?)" if rc.negative?

        frame_restored(mark) if rc.zero?
        rc.zero?
      end
    end

    # Decodes like {#decode}, but at the end of the stream starts again from the
    # first frame (+ncvisual_decode_loop+). As in {#decode}, the C call reads
    # the file without the GVL: the other Ruby threads run, but they must not
    # use the same context until the call returns. A close of the visual or of
    # the context during the call behaves as in {#decode}.
    #
    # After the rewind, the first {#blit}, {#create_plane}, {#resize} or
    # {#stream} makes again the copy of the frame described in {#decode}
    # (ICH-748): the C code does not check that the first frame has arrived. The
    # copy resets the duration of the frame to zero, so a {#stream} right after
    # it shows the first frame without a wait.
    #
    # Pixels of the decoder (ICH-763): as in {#decode}, before each call the
    # wrapper copies the pixels that belong to the decoder. At the end of the
    # media the C code rewinds and replaces them in the same call; the copy is
    # needed when the decode or the rewind fails: {#at} and {#blit} then read
    # the last decoded frame.
    #
    # @return [Boolean] true if there is a next frame, false if it has started
    #   again from the beginning (the visual contains the first frame)
    # @raise [VisualError] if the visual does not come from a file, if the
    #   decode, the rewind or the copy of the pixels of the decoder fails, or
    #   during {#rotate} of the same visual (from a +trap+ handler or from a
    #   callback)
    # @raise [ClosedError] if the visual is closed
    def decode_loop
      visual_guard do
        reshape_free!("Visual#decode_loop")
        ptr = to_ptr
        own_pixels!(ptr, "Visual#decode_loop")
        mark = @frame_spent = Object.new if @file
        rc = FFI.ncvisual_decode_loop(ptr)
        raise VisualError, "ncvisual_decode_loop failed (the visual does not come from a file?)" if rc.negative?

        # after the rewind (1) the C code checks only the error of the second decode, not the end (ffmpeg.c:568-572):
        # the mark stays
        frame_restored(mark) if rc.zero?
        rc.zero?
      end
    end

    # --- transformations ---

    # Rotates the visual, like +ncvisual_rotate+; the size adapts to the rotated
    # image: only the pixels with RGBA other than 0 count, and the borders of
    # pixels with all four bytes at 0 are trimmed (a transparent pixel with a
    # color, alpha 0 and RGB other than 0, counts). notcurses guarantees only
    # ±π/2. Four rotations by π/2 give back the original image only if it has no
    # borders of pixels at 0: the first rotation trims them, and the next ones
    # rotate the trimmed image.
    #
    # 3.0.18 bugs, worked around: +ncvisual_rotate+ loses the first row and the
    # first column of pixels at any angle, even 0 (visual.c:746 compares with
    # +>+ instead of +>=+), and images of a single row or column become
    # transparent. With transparent borders that are not the same on all sides
    # it also loses opaque pixels: it rotates the bounding box of the opaque
    # pixels around the center of the box, and the pixels around the center of
    # the image (visual.c:658-705). The wrapper does not call it: it repeats the
    # algorithm of the C code in Ruby, with the correct comparison and with the
    # bounding box rotated around the center of the image. At the multiples of
    # π/2 no opaque pixel is lost; at the other angles several pixels can end up
    # in the same position and overlap, as in the C code. The size follows the
    # true bounding box of the pixels other than 0: the C function
    # +ncvisual_bounding_box+ (visual.c:537-628) sometimes computes a narrower
    # one (two pixels on the diagonal of a 2x2 image give a single column), and
    # in those cases the size differs from the one of the C code. The wrapper
    # brings the visual to the new size with +ncvisual_resize_noninterpolative+
    # and writes the rotated pixels.
    #
    # With notcurses 3.0.18 the wrapper reads and writes the pixels in bulk,
    # from the private fields of the visual: about 0.2 s for a 1024x1024 image
    # (0.9 s with one C call per pixel). During the rotation {#resize},
    # {#resize_noninterpolative}, {#rotate}, {#decode}, {#decode_loop} and
    # {#stream} on the same visual (from a +trap+ handler or from a callback)
    # raise VisualError: they would reallocate the buffer that the wrapper is
    # writing. With another version of notcurses the wrapper uses
    # +ncvisual_at_yx+ and +ncvisual_set_yx+, one C call per pixel. The cost is
    # proportional to the area. An asynchronous exception (for example
    # +Thread#raise+) arrives after the pixels have been written: the visual is
    # either fully rotated or as it was.
    #
    # @param radians [Numeric] angle; positive = counterclockwise
    # @return [self]
    # @raise [VisualError] if the rotation fails (for example no opaque pixel),
    #   or if the visual is already being rotated (a +trap+ handler or a
    #   callback during {#rotate})
    # @raise [TypeError, ArgumentError] if radians is not a finite number
    # @raise [ClosedError] if the visual is closed
    def rotate(radians)
      Guard.run do
        visual_guard do
          to_ptr # closed visual: ClosedError before the errors about radians (ICH-789)
          rads = Util.float!(radians, "radians")
          ptr = to_ptr # read again after the user to_f: the pointer used by the C code (ICH-789)
          reshaping do
            rows, cols = Internal.pixel_dims(ptr)
            bulk = Internal.buffer(ptr, rows, cols)
            bytes = bulk ? Internal.read_buffer(bulk, rows, cols) : Internal.read_pixels(ptr, rows, cols)
            rotated = Internal.rotate_pixels(bytes, rows, cols, rads)
            raise VisualError, "ncvisual_rotate failed (no opaque pixels?)" if rotated.nil?

            data, new_rows, new_cols = rotated
            Internal.dims!(new_rows, new_cols)
            # resize and write without asynchronous exceptions in between: the visual is either fully rotated or fully
            # as it was
            Thread.handle_interrupt(Object => :never) do
              Util.check!(FFI.ncvisual_resize_noninterpolative(ptr, new_rows, new_cols), VisualError,
                "ncvisual_resize_noninterpolative(#{new_rows}, #{new_cols})")
              bulk &&= Internal.buffer(ptr, new_rows, new_cols)
              bulk ? Internal.write_buffer(bulk, data, new_rows, new_cols) : Internal.write_pixels(ptr, data, new_cols)
            end
          end
          self
        end
      end
    end

    # Resizes the image with interpolation (+ncvisual_resize+; without ffmpeg,
    # like {#resize_noninterpolative}). After the end of the media it resizes
    # the last frame (see {#decode}).
    #
    # @param rows [Integer] new rows in pixels, >= 1
    # @param cols [Integer] new columns in pixels, >= 1
    # @return [self]
    # @raise [VisualError] if the resize fails (also the copy of the last frame
    #   after the end of the media), or during {#rotate} of the same visual
    #   (from a +trap+ handler or from a callback)
    # @raise [TypeError, ArgumentError] if rows or cols is not valid
    # @raise [ClosedError] if the visual is closed
    def resize(rows, cols)
      Guard.run do
        visual_guard do
          reshape_free!("Visual#resize")
          Internal.dims!(rows, cols)
          ptr = to_ptr
          refresh_frame!(ptr, "Visual#resize")
          Util.check!(FFI.ncvisual_resize(ptr, rows, cols), VisualError, "ncvisual_resize(#{rows}, #{cols})")
          self
        end
      end
    end

    # Resizes the image without interpolation and without new colors
    # (+ncvisual_resize_noninterpolative+). The wrapper rejects 0 rows or
    # columns, which the 3.0.18 C code accepts, producing an empty visual.
    #
    # @param rows [Integer] new rows in pixels, >= 1
    # @param cols [Integer] new columns in pixels, >= 1
    # @return [self]
    # @raise [VisualError] if the resize fails, or during {#rotate} of the same
    #   visual (from a +trap+ handler or from a callback)
    # @raise [TypeError, ArgumentError] if rows or cols is not valid
    # @raise [ClosedError] if the visual is closed
    def resize_noninterpolative(rows, cols)
      Guard.run do
        visual_guard do
          reshape_free!("Visual#resize_noninterpolative")
          Internal.dims!(rows, cols)
          rc = FFI.ncvisual_resize_noninterpolative(to_ptr, rows, cols)
          Util.check!(rc, VisualError, "ncvisual_resize_noninterpolative(#{rows}, #{cols})")
          self
        end
      end
    end

    # Flood fill (+ncvisual_polyfill_yx+): the pixel at (y, x) and the pixels
    # connected to it (in 4 directions) that have its same value are set to
    # pixel.
    #
    # @param y [Integer] row, 0...rows
    # @param x [Integer] column, 0...columns
    # @param pixel [Pixel, Integer] new value (Integer: the 32-bit value of
    #   {Pixel})
    # @return [Integer] pixels changed (0 if (y, x) already has the value of
    #   pixel)
    # @raise [VisualError] if the fill fails (memory)
    # @raise [TypeError, ArgumentError] if an argument is not valid or (y, x) is
    #   outside the visual
    # @raise [ClosedError] if the visual is closed
    def polyfill(y, x, pixel)
      Guard.run do
        visual_guard do
          value = Internal.pixel_value(pixel)
          ptr = point!(y, x) { to_ptr }
          Util.check!(FFI.ncvisual_polyfill_yx(ptr, y, x, value), VisualError, "ncvisual_polyfill_yx")
        end
      end
    end

    # Pixel at (y, x) (+ncvisual_at_yx+).
    #
    # @param y [Integer] row, 0...rows
    # @param x [Integer] column, 0...columns
    # @return [Pixel]
    # @raise [TypeError, ArgumentError] if an argument is not valid or (y, x) is
    #   outside the visual
    # @raise [VisualError] if +ncvisual_at_yx+ fails
    # @raise [ClosedError] if the visual is closed
    def at(y, x)
      Guard.run do
        visual_guard do
          ptr = point!(y, x) { to_ptr }
          out = ::FFI::MemoryPointer.new(:uint32)
          Util.check!(FFI.ncvisual_at_yx(ptr, y, x, out), VisualError, "ncvisual_at_yx")
          Pixel.new(value: out.read_uint32)
        end
      end
    end

    # Changes the pixel at (y, x) (+ncvisual_set_yx+).
    #
    # @param y [Integer] row, 0...rows
    # @param x [Integer] column, 0...columns
    # @param pixel [Pixel, Integer] new value (Integer: the 32-bit value of
    #   {Pixel})
    # @return [self]
    # @raise [TypeError, ArgumentError] if an argument is not valid or (y, x) is
    #   outside the visual
    # @raise [VisualError] if +ncvisual_set_yx+ fails
    # @raise [ClosedError] if the visual is closed
    def set(y, x, pixel)
      Guard.run do
        visual_guard do
          value = Internal.pixel_value(pixel)
          ptr = point!(y, x) { to_ptr }
          Util.check!(FFI.ncvisual_set_yx(ptr, y, x, value), VisualError, "ncvisual_set_yx")
          self
        end
      end
    end

    # --- drawing ---

    # Draws the visual (+ncvisual_blit+). Destination:
    # - plane: nil: a new plane, root of a new pile (which {Context#render} does
    #   not draw: use {Plane#render_pile});
    # - plane: p: draws in p, with y and x as the position in the plane;
    # - plane: p, child: true: a new plane, child of p, as large as the image,
    #   with y and x as the position in the parent.
    # The new plane belongs to the caller: close it with {Plane#close}.
    #
    # After the end of the media (a {#decode} that returns false, or a {#stream}
    # that has reached the end) it draws the last frame: the first time, the
    # wrapper makes a copy of it (see {#decode}, ICH-748).
    #
    # Wide glyphs: with plane: p, without child:, as in {.blit_rgba}. With a
    # blitter that becomes :pixel (ICH-550) the C code does not write cells: the
    # wide glyphs under the bitmap stay whole in the plane, and become visible
    # again when a resize removes the bitmap. However, the C code shrinks the
    # plane to the size of the bitmap, from the origin (visual.c:1127): a wide
    # glyph that straddles the new right edge loses its right half, and the
    # wrapper clears the left half that remains (ICH-561), so that once the
    # bitmap is removed two empty cells remain and not an orphaned half. It does
    # so also when the blit raises after it has shrunk the plane (resize
    # callback of a child plane). With a library other than 3.0.18 the wrapper
    # does not read the cells under the bitmap, and the left half stays.
    #
    # Position with :pixel on plane: p, without child: (ICH-636): the bitmap
    # always starts at the origin of the plane, so numeric y: and x: must be 0
    # (the C code rejects the other values, VisualError). With symbolic y: and
    # x: the plane, shrunk to the bitmap, moves inside the area that it took
    # before the blit, without losing rows: :top and :left leave it where it is,
    # :center, :bottom and :right move it as in {Plane#move_rel}, and its
    # children follow it. With scale: :none, if the bitmap has the same size in
    # cells, the position is that of the new plane of child: true inside p; with
    # sixel the bitmap of child: true is rounded to bands of 6 pixels and can be
    # one row taller than p, and extend beyond the top of p, while the bitmap of
    # the blit on p cannot (visual.c:187, 377). To align in the parent of p, use
    # child: true on the parent. The area is the one at the time of the blit:
    # after a resize that brings the plane back to its previous size, a new blit
    # with y: :bottom moves it again, starting from the new position. The
    # wrapper moves the plane after the C call: a render from a +trap+ handler
    # that arrives in between shows the bitmap still at the origin, and if the
    # handler raises, the plane stays there. With a failed blit the plane does
    # not move. A move of the plane made during the blit by a resize callback of
    # a child counts only on the axes that are not symbolic: on the others, the
    # area before the blit counts.
    #
    # Width with :pixel on plane: p, without child: (ICH-750): with scaling
    # (scale: :stretch, :scale or :scale_hires) the C code starts from the
    # columns of p in pixels and adds pxoffx to them, so the bitmap can take one
    # column more than p, and the C code cannot shrink p to the bitmap
    # (visual.c:353-357, 1127). The wrapper reads the geometry of the C code
    # (the same as {#geometry}) and, if the bitmap is wider than p, raises
    # VisualError before the C call: p stays as it was, including the bitmap
    # already drawn, which the C code would make disappear. With pxoffx: 0 the
    # bitmap does not exceed the width of p; with sixel it does not exceed it
    # either on a plane wider than the maximum width of the terminal, where the
    # C code stops. Neither case guarantees the blit: the same check also
    # rejects a degenerate bitmap, which the scaling reduces to 0 pixels (for
    # example an image of 1x1000 pixels with scale: :scale) or which has
    # pxoffy/pxoffx larger than the bitmap (also with scale: :stretch, if the C
    # code reduces the height before it subtracts pxoffy): the C call would fail
    # and leave p in a state that makes the process abort on the close of p.
    # {#geometry} with the same options raises the same error without drawing.
    # Without scaling (scale: :none or :none_hires) the bitmap does not adapt to
    # p: +ncvisual_geom+ rejects a bitmap that takes more rows or more columns
    # than p, and counts one more row with pxoffy and one more column with
    # pxoffx (visual.c:327-339; for example a bitmap of 1x1 pixels with pxoffx:
    # 1 does not fit in a plane of 1x1 cells). The blit then gives the geometry
    # error (below), not the ICH-750 one about the width.
    #
    # Options that the C code already rejects in the geometry (ICH-769): with
    # plane: p, without child:, the wrapper computes the geometry before the
    # drawing, and if +ncvisual_geom+ rejects it (for example pxoffy/pxoffx with
    # a cell blitter, an unavailable blitter with no_degrade: true, :pixel on
    # the stdplane, or, without scaling, a :pixel bitmap that does not fit in p)
    # it raises VisualError "ncvisual_geom returned an error: the visual cannot
    # be drawn in the plane with these options", without calling
    # +ncvisual_blit+, which would do the same computation again and repeat the
    # log line of notcurses (visual.c:1155-1160). p stays as it was. With plane:
    # nil or child: true the wrapper does not compute the geometry separately,
    # and the same cases give "ncvisual_blit returned NULL (...)".
    #
    # With :pixel, child: true and scaling (ICH-751) the new plane can extend
    # outside the parent: the C code starts from the size of the parent in
    # pixels, adds pxoffy and pxoffx to it and, with sixel, rounds the height up
    # to bands of 6 pixels, without bringing the plane back inside the parent
    # (visual.c:150-192, internal.h:827-845). With y: and x: at 0 or symbolic
    # the child can have up to 2 more rows with sixel (1 with Kitty) and one
    # more column with pxoffx, and with y: :bottom or x: :right its origin can
    # be negative, above or to the left of the parent. With numeric y: and x:
    # the C code subtracts y and x from the size of the parent
    # (visual.c:166-174), and with negative values the child can grow even more;
    # with a parent that has fewer than -y rows, the unsigned comparison of
    # visual.c:166 starts from the height of the pile. The sizes depend on
    # scale:, on the cells and on the protocol of the terminal: for example, on
    # a 1x10 parent with y: -2, x: -2, pxoffy: 15 and pxoffx: 5, on 8x16 cells
    # and 24 rows, the child is 23x13 with sixel and 29x13 with Kitty with
    # scale: :stretch, 6x13 and 5x13 with scale: :scale. notcurses does not cut
    # a child at the edges of the parent: the extra rows and columns cover what
    # is around it. {#geometry} with the same options gives the size of the
    # child (rcelly and rcellx).
    #
    # 3.0.18 bug, worked around: with a region other than the whole image the C
    # code resizes from the start of the data, ignoring begy/begx, then reads
    # past the end of the resized buffer (ffmpeg.c:586); with no_interpolate or
    # without ffmpeg the region is ignored. The wrapper copies the region into a
    # temporary visual, pixel by pixel (cost proportional to the area), and
    # draws that one.
    #
    # @param plane [Plane, nil] destination plane, or the parent with child:
    #   true
    # @param child [Boolean] NCVISUAL_OPTION_CHILDPLANE: creates a child of
    #   plane
    # @param begy [Integer] first row of the region, in pixels, >= 0
    # @param begx [Integer] first column of the region, in pixels, >= 0
    # @param leny [Integer] rows of the region, 0 = up to the edge
    # @param lenx [Integer] columns of the region, 0 = up to the edge
    # @param options [Hash] the following options
    # @option options [Integer, Symbol] :y (0) row, or :top, :center, :bottom
    #   (NCVISUAL_OPTION_VERALIGNED; requires plane:); with :pixel on plane: p
    #   it moves the plane (see above)
    # @option options [Integer, Symbol] :x (0) column, or :left, :center, :right
    #   (NCVISUAL_OPTION_HORALIGNED; requires plane:); with :pixel on plane: p
    #   it moves the plane (see above)
    # @option options [Symbol] :scale (:none) :none, :scale, :stretch,
    #   :none_hires, :scale_hires
    # @option options [Symbol] :blitter (:default) :default, :ascii, :half,
    #   :quad, :sextant, :octant, :braille, :pixel; :four_by_one and
    #   :eight_by_one (only for plots) raise ArgumentError
    # @option options [Integer] :pxoffy (0) vertical offset in pixels in the
    #   first cell (only :pixel)
    # @option options [Integer] :pxoffx (0) horizontal offset in pixels in the
    #   first cell (only :pixel)
    # @option options [Boolean] :no_degrade (false) NCVISUAL_OPTION_NODEGRADE:
    #   an error instead of falling back to a simpler blitter
    # @option options [Boolean] :blend (false) NCVISUAL_OPTION_BLEND: colors in
    #   NCALPHA_BLEND
    # @option options [Boolean] :no_interpolate (false)
    #   NCVISUAL_OPTION_NOINTERPOLATE: scaling without interpolation
    # @option options [Integer, nil] :transcolor (nil) color 0xRRGGBB to make
    #   transparent (NCVISUAL_OPTION_ADDALPHA)
    # @return [Plane] plane, or the new plane
    # @raise [VisualError] if +ncvisual_blit+ returns NULL (with plane: nil or
    #   child: true the message suggests the causes: an unavailable blitter with
    #   no_degrade: true, pxoffy/pxoffx with a cell blitter, with child: true a
    #   :pixel bitmap without scaling that is larger than plane, ...; with
    #   plane: without child: those causes give the geometry error, and the
    #   message has no hints); before the drawing, with plane: without child:,
    #   if +ncvisual_geom+ rejects the options (ICH-769, see above), or if the
    #   :pixel bitmap is wider than the plane with scaling, or degenerate
    #   (ICH-750, see above); after the end of the media, if the copy of the
    #   last frame fails or during {#rotate} of the same visual (from a +trap+
    #   handler)
    # @raise [PlaneError] if the blitter is :pixel and plane is being rotated
    #   ({Plane#rotate_cw}, from a resize callback or from a +trap+ handler):
    #   the blit would shrink the plane during the copy of the cells. This does
    #   not apply with child: true, which draws in a new plane (ICH-681)
    # @raise [Exception] the exception of a Ruby resize callback (the :pixel
    #   blitter resizes the plane)
    # @raise [TypeError, ArgumentError] if an option is not valid (also a region
    #   outside the visual, child: true or symbolic y:/x: without plane:)
    # @raise [ClosedError] if the visual, the plane or the context is closed
    def blit(plane: nil, child: false, begy: 0, begx: 0, leny: 0, lenx: 0, **options)
      Guard.run do
        visual_guard do
          ctx = @context
          vopts = Internal.options(ctx, plane, **options)
          Internal.child!(vopts, plane, child)
          created = NilClass === plane || child
          ptr = with_region(to_ptr, begy, begx, leny, lenx) do |src, original|
            # read again (ICH-765), as in geometry, before the geometry of Internal.keeping_glyphs_whole; and once more
            # before the drawing, after the check of the wide glyphs, which runs other Ruby code
            vopts[:n] = Util.ptr_of(plane, Plane, "plane") if plane
            draw = lambda do
              vopts[:n] = Util.ptr_of(plane, Plane, "plane") if plane
              refresh_frame!(src, "Visual#blit") unless original # the copy of a region has its own frame
              FFI.ncvisual_blit(ctx.to_ptr, src, vopts)
            end
            created ? draw.call : Internal.keeping_glyphs_whole(ctx, plane, src, vopts, &draw)
          end
          if ptr.null?
            ctx.planes_destroyed! if created # the C code destroys the plane that it had created
            ctx.raise_callback_errors!
            # with plane: without child: a rejected geometry already raises in Internal.keeping_glyphs_whole (ICH-769),
            # and the hints, which are all geometry errors, do not apply
            raise VisualError, "ncvisual_blit returned NULL" unless created

            raise VisualError, "ncvisual_blit returned NULL (blitter not available with no_degrade? " \
                               "pxoffy/pxoffx with a cell blitter? with child: true, a :pixel bitmap without " \
                               "scaling that is larger than the parent?)"
          end
          result = created ? Plane.new(ptr, owned: true, context: ctx) : plane
          ctx.raise_callback_errors!
          result
        end
      end
    end

    # Creates a plane and draws the visual in it (+ncvisualplane_create+): like
    # {Plane#create_child} on the parent (or {Context#create_pile} without
    # parent:) followed by {#blit} in the new plane, which is destroyed if the
    # blit fails. The image starts at the corner of the plane. The plane belongs
    # to the caller. After the end of the media it draws the last frame, like
    # {#blit}. With :pixel the bitmap goes through the check of {#blit} on an
    # existing plane: with scaling (scale: :stretch, :scale or :scale_hires) a
    # bitmap that with pxoffx takes more columns than the plane, or a degenerate
    # bitmap, is rejected before the blit with the same error as {#blit}, and
    # the new plane is destroyed (ICH-764). Without scaling (scale: :none or
    # :none_hires), +ncvisual_geom+ itself already rejects a bitmap that does
    # not fit in the plane, counting one more row with pxoffy and one more
    # column with pxoffx, with a different message (see {#blit}).
    #
    # @param rows [Integer, nil] rows of the plane, >= 1 (omitted with margins:)
    # @param cols [Integer, nil] columns of the plane, >= 1 (omitted with
    #   margins:)
    # @param parent [Plane, nil] parent; nil = root of a new pile
    # @param y [Integer, Symbol] row of the plane; symbols as in
    #   {Plane#create_child}, only with parent:
    # @param x [Integer, Symbol] column of the plane; symbols only with parent:
    # @param margins [Array(Integer, Integer, Integer, Integer), nil] as in
    #   {Plane#create_child}; without parent: as in {Context#create_pile}
    # @param name [String, nil] name of the plane
    # @param fixed [Boolean] as in {Plane#create_child}
    # @param autogrow [Boolean] as in {Plane#create_child}
    # @param vscroll [Boolean] as in {Plane#create_child}
    # @param resize [Symbol, #call, nil] resize callback, as in
    #   {Plane#create_child}
    # @param begy [Integer] region, as in {#blit}
    # @param begx [Integer] region, as in {#blit}
    # @param leny [Integer] region, as in {#blit}
    # @param lenx [Integer] region, as in {#blit}
    # @param options [Hash] scale:, blitter:, pxoffy:, pxoffx:, no_degrade:,
    #   blend:, no_interpolate:, transcolor:, as in {#blit}
    # @yieldparam plane [Plane] (optional) the plane, destroyed at the end of
    #   the block
    # @return [Plane] the plane; with a block, the value of the block
    # @raise [VisualError] if the creation of the plane or the blit fails;
    #   before the blit, with :pixel, if the bitmap is degenerate or, with
    #   scaling, takes more columns than the plane (ICH-750, as in {#blit}); if
    #   +ncvisual_geom+ fails (for example, without scaling, a :pixel bitmap
    #   that does not fit in the plane); after the end of the media, as in
    #   {#blit}
    # @raise [Exception] the exception of a Ruby resize callback
    # @raise [TypeError, ArgumentError] if an option is not valid, or with more
    #   than 2^31 - 1 cells, as in {Plane#create_child}
    # @raise [ClosedError] if the visual, parent or the context is closed
    def create_plane(rows: nil, cols: nil, parent: nil, y: 0, x: 0, margins: nil, name: nil, fixed: false,
      autogrow: false, vscroll: false, resize: nil, begy: 0, begx: 0, leny: 0, lenx: 0,
      **options, &block)
      created = Guard.run do
        visual_guard do
          ctx = @context
          vopts = Internal.options(ctx, parent, **options)
          if NilClass === parent && (Symbol === y || Symbol === x)
            raise ArgumentError, "create_plane: symbolic y: and x: require parent: (a pile has no parent)"
          end

          # a closed parent or context gives ClosedError before the errors about the options, even if the parent was
          # closed after Internal.options, which has already read its pointer
          parent ? Util.ptr_of(parent, Plane, "plane") : ctx.to_ptr
          opts, keep = Plane.build_options(context: ctx, rows: rows, cols: cols, y: y, x: x,
            margins: margins, name: name, fixed: fixed, autogrow: autogrow,
            vscroll: vscroll, resize: resize)
          failed = nil
          ptr = with_region(to_ptr, begy, begx, leny, lenx) do |src, original|
            # read again (ICH-762): build_options (resize.respond_to?) and the crop of the region can close parent after
            # Internal.options, which has saved its address
            vopts[:n] = Util.ptr_of(parent, Plane, "plane") if parent
            # the steps of ncvisualplane_create (notcurses.h:3487-3513), with the check of Visual#blit on an existing
            # plane between the creation and the blit (ICH-764): after a degenerate :pixel blit ncplane_destroy frees
            # the TAM with the size of the plane and the process aborts (visual.c:1075-1095, internal.h:777-783)
            newn = parent ? FFI.ncplane_create(vopts[:n], opts) : FFI.ncpile_create(ctx.to_ptr, opts)
            if newn.null?
              failed = "the plane was not created (#{parent ? "ncplane_create" : "ncpile_create"} returned NULL)"
              next newn
            end
            drawn = false
            begin
              unless parent || Plane.fit_new_root(ctx, newn, keep[:margins])
                failed = "ncplane_resize_simple failed: the plane does not have the size set by the margins"
                next ::FFI::Pointer::NULL
              end
              vopts[:n] = newn
              geom = FFI::NcVgeom.new
              if FFI.ncvisual_geom(ctx.to_ptr, src, vopts, geom).negative?
                # ncvisual_blit would do the same computation again, fail and repeat its log (visual.c:1155-1160)
                failed = Internal::GEOMETRY_FAILED
                next ::FFI::Pointer::NULL
              end
              Internal.check_pixel_fit!(geom, FFI.ncplane_dim_x(newn)) if geom[:blitter] == FFI::NCBLIT_PIXEL
              refresh_frame!(src, "Visual#create_plane") unless original # the last Ruby step before the C call
              result = FFI.ncvisual_blit(ctx.to_ptr, src, vopts)
              drawn = !result.null?
              result
            ensure
              # without a successful blit the plane does not reach the caller: the destructor is the first call, because
              # an asynchronous exception on return from another call would skip it
              unless drawn
                FFI.ncplane_destroy(newn)
                ctx.planes_destroyed!
              end
            end
          end
          if ptr.null?
            ctx.raise_callback_errors!
            raise VisualError, failed || "ncvisual_blit returned NULL"
          end
          plane = Plane.new(ptr, owned: true, context: ctx)
          plane.adopt_options!(keep)
          ctx.raise_callback_errors!
          plane
        end
      end
      Util.with_resource(created, &block)
    end

    # Plane with the subtitle of the current frame (+ncvisual_subtitle_plane+),
    # child of parent. It makes sense for a video with subtitles, after
    # {#decode}. The plane belongs to the caller.
    #
    # @param parent [Plane]
    # @return [Plane, nil] the plane, or nil if the current frame has no
    #   subtitle
    # @raise [TypeError, ArgumentError] if parent is not a Plane of the context
    # @raise [ClosedError] if the visual or parent is closed
    def subtitle_plane(parent)
      Guard.run do
        visual_guard do
          raise TypeError, "parent must be Notcurses::Plane, not #{Util.class_name(parent)}" unless Plane === parent
          raise ArgumentError, "parent belongs to another context" unless Util.context_of(parent).equal?(@context)

          parent_ptr = Util.ptr_of(parent, Plane, "plane")
          ptr = FFI.ncvisual_subtitle_plane(parent_ptr, to_ptr)
          ptr.null? ? nil : Plane.new(ptr, owned: true, context: @context)
        end
      end
    end

    # Plays the video from the current frame to the end (+ncvisual_stream+):
    # draws each frame like {#blit} and then calls the block. Blocking.
    #
    # After the end of the media (also after a stream that has reached the end)
    # it draws the last frame once, calls the block once, with the start instant
    # of the stream, and returns true, or false if the block returns :stop (see
    # {#decode}, ICH-748). In the block, and in the resize callbacks that the C
    # code calls while it draws the frame, the frame is valid: {#blit} and
    # {#create_plane} of the same visual do not make a copy of it. After a
    # stream stopped by the block, also with an exception, or by an exception of
    # a resize callback, a new stream starts again from the current frame with
    # its own timing.
    #
    # Without a block it does the work of the notcurses streamer
    # (+ncvisual_simple_streamer+): render of the context after each frame and
    # wait until the instant of the next frame; the render shows only the pile
    # of the stdplane, so pass a plane of that pile. With a block, the render
    # and the wait are up to the block.
    #
    # Plane: with plane: nil notcurses creates a new pile at the first frame and
    # destroys it at the end; with plane: p it draws in p, and erases it before
    # each frame. child: and the regions are not allowed: in 3.0.18 child: true
    # creates a new plane at each frame and leaves all of them except the last
    # one (ffmpeg.c:528), and the region has the bug described in {#blit}.
    #
    # The block receives the plane of the frame and the instant at which to show
    # it, in seconds of Process::CLOCK_MONOTONIC. To stop the stream it returns
    # :stop (also with next :stop); break, return and throw cannot leave through
    # the C frames of notcurses: they become a LocalJumpError, which stops the
    # stream like an exception. Inside the block, planes cannot be destroyed and
    # visuals cannot be closed. An exception of the block stops the stream and
    # leaves this method.
    #
    # Threads: the block runs on the calling thread. The C call releases the GVL
    # (decode and draw; without a block also the wait between the frames) and
    # takes it back for the block: during the stream the other Ruby threads run,
    # but they must not use the same context until the stream returns. A close
    # of the visual or of the context during the stream (from another thread,
    # from the at_exit hook or from a +trap+ handler) stops the stream at the
    # next frame, which is not drawn, and stream raises ClosedError; the
    # physical close happens on return, in the thread of the stream, or, if the
    # stream runs inside another wrapper operation in the same thread (for
    # example from a +trap+ handler that has interrupted {#rotate}), at the exit
    # of the outermost operation (ICH-668). If the process exits before that
    # frame, the terminal may stay unrestored.
    #
    # Pixels of the decoder (ICH-763): as in {#decode}, for the formats that
    # ffmpeg already delivers in RGBA the wrapper copies the pixels into the
    # visual after each block that does not stop the stream, before the C code
    # decodes the next frame, holding the GVL. The copy adds to the time of each
    # frame (3.3 ms for 1920x1080, 12.5 ms for 3840x2160). After a stream that
    # has reached the end, {#at} and {#blit} read the last frame.
    #
    # Fiber: the block runs inside the C call, which after the block still uses
    # the context and the plane (ffmpeg.c:513-548). A Fiber suspended in the
    # block (for example an external Enumerator left halfway) therefore keeps
    # the stream in progress, and the thread still appears to be inside a
    # callback: a close of the context keeps waiting until the Fiber resumes,
    # also at process exit (the terminal stays unrestored, ICH-737), and the
    # methods that are forbidden in callbacks raise an error (for example close
    # of this visual or of a plane). After the close of the context, resuming
    # the Enumerator (+next+) makes the stream finish: the stop happens, and
    # +next+ raises ClosedError (ICH-541).
    #
    # With :pixel on plane: and symbolic y: or x: the plane moves as in {#blit},
    # after each frame and before the block, inside the area that it took before
    # the stream (ICH-636). The movement is relative to that of the previous
    # frame: a move made by the block between two frames stays, while a move
    # made during the frame by a resize callback of a child counts only on the
    # axes that are not symbolic, as in {#blit}.
    #
    # First frame on plane: p (ICH-750): the C code erases p before each frame
    # (ffmpeg.c:511-521). If the first frame cannot be drawn (a geometry that
    # fails, with any blitter, or a :pixel bitmap that is wider than p or
    # degenerate, as in {#blit}), stream raises VisualError before the C call,
    # and p stays as it was. The C code draws the frames after the first one
    # before it returns to Ruby: a frame that does not fit (for example one with
    # other proportions with scale: :scale, or after a resize of p in the block)
    # makes the stream fail as before, with p erased and without its bitmap, and
    # a degenerate frame leaves p in a state that makes the process abort on the
    # close of p. Without plane:, with scaling and pxoffx, the plane created at
    # the first frame can be one column wider than the terminal, and from the
    # second frame on the C code uses it as an existing plane: the stream fails
    # from the second frame on (with Kitty and scale: :stretch; with sixel the
    # bitmap stops at the maximum width of the terminal).
    #
    # @param plane [Plane, nil] destination plane
    # @param timescale [Numeric] multiplier of the durations of the frames, > 0
    #   (0.5 = double speed)
    # @param options [Hash] y:, x:, scale:, blitter:, pxoffy:, pxoffx:,
    #   no_degrade:, blend:, no_interpolate:, transcolor:, as in {#blit}
    # @yieldparam plane [Plane] plane of the frame (borrowed if notcurses
    #   created it: valid only inside the block)
    # @yieldparam deadline [Float] instant of the frame, CLOCK_MONOTONIC
    # @yieldreturn [Object] :stop to stop the stream
    # @return [Boolean] true if the stream has reached the end, false if the
    #   block has stopped it
    # @raise [VisualError] if the visual does not come from a file (in 3.0.18
    #   the C code would crash), if the first frame cannot be drawn
    #   ("ncvisual_geom failed (-1): the first frame cannot be drawn in the
    #   plane", before the C call, with plane: ICH-750 and without it ICH-775)
    #   or if +ncvisual_stream+ fails (also the copy of the last frame after the
    #   end of the media or of the pixels of the decoder), or during {#rotate}
    #   of the same visual (from a +trap+ handler or from a callback)
    # @raise [PlaneError] if the blitter is :pixel and the plane is being
    #   rotated ({Plane#rotate_cw}): at the entry, or after a frame if the
    #   rotation started during the stream and is still in progress (ICH-681)
    # @raise [TerminalTooSmallError] without a block, if the terminal is smaller
    #   than the margins of the context
    # @raise [Exception] the exception raised by the block or by a resize
    #   callback
    # @raise [TypeError, ArgumentError] if an option is not valid
    # @raise [ClosedError] if the visual, the plane or the context is closed,
    #   also during the stream
    def stream(plane: nil, timescale: 1.0, **options, &block)
      Guard.run do
        visual_guard(own_runs: 1) do # the Guard.run of stream is not an outer operation
          to_ptr # closed visual: ClosedError before the errors about timescale (ICH-789)
          reshape_free!("Visual#stream")
          raise VisualError, "stream: the visual does not come from a file (from_file/open)" unless @file

          scale = Util.float!(timescale, "timescale")
          raise ArgumentError, "timescale = #{scale} must be > 0" unless scale.positive?
          ptr = to_ptr # read again after the user to_f: the pointer used by the C code (ICH-789)

          ctx = @context
          vopts = Internal.options(ctx, plane, **options)
          geom = FFI::NcVgeom.new
          # read again (ICH-765): the last part of Internal.options can close plane after the address of plane has been
          # saved; the pointer of the plane is read with the methods of the wrapper (ICH-789)
          vopts[:n] = Util.ptr_of(plane, Plane, "plane") if plane
          # if ncvisual_geom fails, the first ncvisual_blit also fails, before the resize (visual.c:1155-1160)
          rc = FFI.ncvisual_geom(ctx.to_ptr, ptr, vopts, geom)
          blitter = rc.negative? ? nil : geom[:blitter]
          Internal.stream_not_rotating!(ctx, vopts, blitter)
          # the C code erases the plane before the first frame (ffmpeg.c:511-521): a first frame that will fail is
          # rejected earlier, and the plane stays as it was (ICH-750). Also without plane:, where the C code would
          # repeat the computation and its log in ncvisual_geom and ncvisual_blit (ffmpeg.c:519-521,
          # visual.c:1155-1160): n is NULL in both (ICH-775)
          raise VisualError, "ncvisual_geom failed (#{rc}): the first frame cannot be drawn in the plane" unless blitter
          if plane && blitter == FFI::NCBLIT_PIXEL
            Internal.check_pixel_fit!(geom, FFI.ncplane_dim_x(Util.ptr_of(plane, Plane, "plane"))) # re-read (ICH-765)
            realign = stream_aligner(plane, vopts)
          end
          fn = stream_function(ctx, block, realign)
          # read once more before refresh_frame!, the last Ruby step (ICH-765): stream_aligner and stream_function run
          # Ruby code after the geometry. The C code copies the options at the start, and the frames after the first one
          # use the copy (ffmpeg.c:501); in the block the planes cannot be closed
          vopts[:n] = Util.ptr_of(plane, Plane, "plane") if plane
          refresh_frame!(ptr, "Visual#stream") # during the stream, stream_function writes the mark
          errors = ctx.callback_errors.size
          @stream_depth = ctx.thread_callback_depth # the callbacks opened by the stream are deeper
          begin
            rc = FFI.ncvisual_stream(ctx.to_ptr, ptr, scale, fn, vopts, nil)
          ensure
            ctx.planes_destroyed! # the plane created by notcurses no longer exists
            mark = @stream_mark
            @stream_mark = nil # the stream mark stays in @frame_spent; outside the C code it counts like the others
          end
          # an error saved by a callback stops the stream without another decode: the blit fails after a successful
          # decode (ffmpeg.c:521-525), or the block raises (544-549). The frame is valid
          frame_restored(mark) if rc.negative? && ctx.callback_errors.size > errors
          ctx.raise_callback_errors!
          to_ptr # a close that arrived during the stream has stopped it at the next frame: ClosedError
          raise VisualError, "ncvisual_stream failed (#{rc})" if rc.negative?

          rc.zero?
        end
      end
    end

    private

    # Runs the block of {#rotate}, which reads the private fields of the visual
    # and then writes into its pixel buffer: until the end of the block, the
    # operations that reallocate the buffer (reshape_free!) raise VisualError. A
    # trap handler also runs between the read of the fields and the write, and
    # Thread.handle_interrupt does not defer it: without this rejection the
    # wrapper would write into a freed buffer.
    def reshaping
      reshape_free!("Visual#rotate")
      begin
        @reshaping = true
        yield
      ensure
        @reshaping = false
      end
    end

    # @raise [VisualError] if {#rotate} of the same visual is in progress
    # @raise [ClosedError] if {#rotate} is in progress and the visual is closed
    def reshape_free!(name)
      return unless @reshaping

      to_ptr # a visual closed during the rotation raises ClosedError, as in stream and as outside the rotation
      raise VisualError, "#{name} during Visual#rotate of the same visual (from a trap handler or from a callback): " \
                         "the pixel buffer is in use"
    end

    # Makes the ffmpeg frame, which the C code empties at the end of the media,
    # valid again (ICH-748): avcodec_receive_frame calls av_frame_unref
    # (avcodec.h:2411-2414) and ffmpeg_decode returns 1 with the empty frame
    # (ffmpeg.c:325, 350), while the pixels, the size and the rowstride of the
    # visual stay. A C call that reads the frame would pass its format (-1) to
    # sws_getCachedContext (ffmpeg.c:595), which makes the process abort.
    # +ncvisual_resize_noninterpolative+ at the same size copies the pixels into
    # a buffer of the visual (visual.c:998-1011; resize_bitmap copies pixel by
    # pixel, internal.h:1728) and sets the frame back to RGBA with the size of
    # the visual (ffmpeg_details_seed, ffmpeg.c:673-680). decode and decode_loop
    # set the mark before the C call, stream sets it at the exit of each block
    # that continues (stream_function); the caller runs this method as the last
    # thing before the C call that reads the frame. ptr is the pointer of the
    # visual, read by the caller inside visual_guard (ICH-682).
    def refresh_frame!(ptr, name)
      mark = @frame_spent
      return unless mark
      # the mark of the stream in progress, inside a callback opened by its C call (resize callback of the blit,
      # ffmpeg.c:521): the C code has just decoded the frame that it draws, and the mark applies only to the decode
      # after the block. Not in a callback opened before the stream (the stream runs in the block of another stream)
      return if mark.equal?(@stream_mark) && @context.thread_callback_depth > @stream_depth

      copy_pixels!(ptr, name, "the last frame of the media")
      frame_restored(mark)
    end

    # Removes the mark of {#refresh_frame!} if it is still mark, the one set (or
    # read) by the caller before the C call that left the frame valid. A trap
    # handler that has brought the visual to the end after that call has set a
    # mark of its own, which stays.
    def frame_restored(mark)
      @frame_spent = false if @frame_spent.equal?(mark)
    end

    # Makes the visual the owner of its pixels (ICH-763). With a frame that is
    # already RGBA force_rgba does not copy (ffmpeg.c:241-243): ffmpeg_decode
    # passes to ncvisual_set_data the buffer of the frame of the decoder, with
    # owned false (ffmpeg.c:370). With rawvideo that buffer is the packet, which
    # av_packet_unref frees at the next decode (ffmpeg.c:350-356), even when
    # that decode reaches the end or fails, and the pixels of the visual are
    # left dangling. +ncvisual_resize_noninterpolative+ at the same size copies
    # the pixels into a buffer of the visual (visual.c:998-1011), which
    # ncvisual_set_data frees when the next frame replaces it
    # (visual-details.h:32-41). The caller makes this copy before the C call
    # that decodes and before the mark of refresh_frame!. Without the private
    # fields (another version of notcurses) it does not copy. ptr is the pointer
    # of the visual, read by the caller inside visual_guard (ICH-682).
    def own_pixels!(ptr, name)
      return unless Util.private_layouts?
      return if Internals.new(ptr)[:owndata]

      copy_pixels!(ptr, name, "the pixels of the decoder")
    end

    # Copies the pixels of the visual into a buffer of its own, at the same size
    # (+ncvisual_resize_noninterpolative+), for refresh_frame! and own_pixels!.
    # @raise [VisualError] during {#rotate} of the same visual or if the copy
    #   fails (the message says name and purpose)
    def copy_pixels!(ptr, name, purpose)
      reshape_free!(name) # the copy reallocates the buffer that rotate is writing
      rows, cols = Internal.pixel_dims(ptr)
      Util.check!(FFI.ncvisual_resize_noninterpolative(ptr, rows, cols), VisualError,
        "#{name}: ncvisual_resize_noninterpolative(#{rows}, #{cols}) for #{purpose}")
    end

    # Runs the block as an operation in progress on the visual: each instance
    # method reads the pointer only inside the block (ICH-682). A {#close} that
    # arrives during the block (from a trap handler, from a Fiber or a thread
    # created by the handler, or from another thread) finds the visual busy, and
    # the visual is destroyed at the exit of the last block in progress. If the
    # block runs inside an operation of the thread (the Guard.run of the method
    # itself, or an operation interrupted by a trap handler), the destruction
    # goes into the queue of {Guard} as in {#close} (ICH-668). own_runs: the
    # Guard.run calls of the caller that do not count as an outer operation
    # ({Guard.running_here?}).
    def visual_guard(own_runs: 0)
      op = Object.new
      begin
        @in_use << op # inside the begin, with a unique object: the ensure removes only this operation
        yield
      ensure
        @in_use.delete(op)
        # a close that arrived during the block; a visual already destroyed does not go back into the queue
        (Guard.running_here?(own: own_runs) ? Guard.defer(self) : release_native!) if @closed && !@destroyed
      end
    end

    # With :pixel on an existing plane the C code shrinks the plane to the
    # bitmap at each frame and keeps the origin: after the frame (phase :frame)
    # the lambda moves the plane inside the area that it had before the stream,
    # like the blit ({Internal.align_in!}, ICH-636). After the block (phase
    # :block_done) it remembers the position: a move made by the block between
    # two frames stays, while one made inside the C code by a resize callback
    # does not count on the symbolic axes, as in the blit. nil if y: and x: are
    # not symbolic.
    def stream_aligner(plane, vopts)
      Guard.run do
        aligns = Internal.unalign!(vopts)
        next if aligns.all?(FFI::NCALIGN_UNALIGNED)

        area = Internal.plane_dims(Util.ptr_of(plane, Plane, "plane"))
        last = Internal.plane_yx(Util.ptr_of(plane, Plane, "plane"))
        shift = [0, 0]
        lambda do |phase|
          Guard.run do
            next if Internal.plane_closed?(plane)
            next last = Internal.plane_yx(Util.ptr_of(plane, Plane, "plane")) if phase == :block_done

            moved = Internal.moved_since(plane, last, aligns)
            shift = Internal.align_in!(plane, area, aligns, shift.zip(moved).map(&:sum))
          end
        end
      end
    end

    # C → Ruby trampoline for ncstreamcb: 0 = continue, 1 = stop, -1 = exception
    # (saved in the context and raised again by {#stream}). Also without a
    # block: at each frame it checks whether the visual or the context has been
    # closed during the stream, and in that case it stops the stream.
    # realign moves the plane of the frame before the block: the frame on which
    # the block stops the stream, and the one that the render of
    # default_stream_frame shows, are aligned too. A frame dropped because of a
    # close of the visual does not move the plane.
    def stream_function(ctx, block, realign)
      box = ctx.callback_errors
      ::FFI::Function.new(:int, %i[pointer pointer pointer pointer]) do |ncv, vopts, tspec, _curry|
        Util.guard(box, -1) do
          ctx.callback_scope do
            next 1 if closed?

            # the C code has just drawn this frame (ffmpeg.c:519-540): it is valid until the end of the block, and a
            # blit made by the block does not copy it. A stream stopped here, also by an exception, exits without
            # decoding (ffmpeg.c:544-549) and leaves the frame valid: a copy would change the timing of the next stream,
            # because ffmpeg_details_seed resets the duration of the frame to zero (ffmpeg.c:531, 673-680). Only the
            # mark of the stream: the mark of a decode that reached the end from a resize callback of the blit stays
            frame_restored(@stream_mark)
            realign&.call(:frame)

            deadline = FFI::Timespec.new(tspec)
            at = deadline[:tv_sec] + (deadline[:tv_nsec] / 1e9)
            frame = FFI::NcVisualOptions.new(vopts)
            rc = if block
              (block.call(ctx.plane_for(frame[:n]), at) == :stop) ? 1 : 0
            else
              default_stream_frame(ctx, at)
            end
            realign&.call(:block_done)
            # a rotation that started during the frame and is still in progress (a Fiber suspended in the resize
            # callback): the next frame would shrink the plane. The C code has already written into frame the blitter
            # used (ffmpeg.c:515-520). If the stream stops here, the C code exits without other blits (ffmpeg.c:544-549)
            Internal.stream_not_rotating!(ctx, frame, frame[:blitter]) if rc.zero?
            # the stream continues: the decode after the block frees the pixels of the decoder (ICH-763) and can reach
            # the end of the media (ffmpeg.c:549). ncv is this visual: the close during the stream is deferred
            if rc.zero?
              own_pixels!(ncv, "Visual#stream")
              @frame_spent = @stream_mark = Object.new
            end
            rc
          end
        end
      end
    end

    # The work of ncvisual_simple_streamer (visual.c:1244-1263) without
    # subtitles: render of the context, then wait until the instant of the frame
    # (seconds of CLOCK_MONOTONIC), without the GVL. Like Context#render, it
    # draws again a frame that has lost a long EGC (ICH-806).
    # @return [Integer] 0, or -1 if the render fails
    def default_stream_frame(ctx, at)
      Guard.run do
        draw = lambda do
          ptr = ctx.to_ptr
          ctx.check_margins!
          ctx.stdplane.keeping_row_end { FFI.notcurses_render(ptr) }.zero?
        end
        return -1 unless draw.call

        ctx.complete_frame! { return -1 unless draw.call }
        pause = at - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        sleep(pause) if pause.positive?
        0
      end
    end

    # Runs the block with the ncvisual* to draw and, if the region is not the
    # whole image, [rows, columns, begy, begx] of the visual: the ncvisual* is
    # then a temporary copy of the region. ptr is the pointer of the visual,
    # read by the caller inside its own Guard.run and visual_guard (ICH-682).
    def with_region(ptr, begy, begx, leny, lenx)
      rows, cols = Internal.pixel_dims(ptr)
      Util.uint!(begy, "begy")
      Util.uint!(begx, "begx")
      Util.uint!(leny, "leny")
      Util.uint!(lenx, "lenx")
      raise ArgumentError, "region from (#{begy}, #{begx}) outside the #{rows}x#{cols} visual" if begy >= rows || begx >= cols

      leny = rows - begy if leny.zero?
      lenx = cols - begx if lenx.zero?
      if begy + leny > rows || begx + lenx > cols
        raise ArgumentError, "region (#{begy}, #{begx}) #{leny}x#{lenx} outside the #{rows}x#{cols} visual"
      end
      return yield(ptr, nil) if leny == rows && lenx == cols

      copy = Internal.crop(ptr, begy, begx, leny, lenx)
      begin
        yield copy, [rows, cols, begy, begx]
      ensure
        FFI.ncvisual_destroy(copy)
      end
    end

    # Checks (y, x) and returns the pointer of the visual, which the block reads
    # after the checks on the integers: the caller runs this method inside
    # visual_guard (ICH-682).
    def point!(y, x)
      Util.uint!(y, "y")
      Util.uint!(x, "x")
      ptr = yield
      rows, cols = Internal.pixel_dims(ptr)
      raise ArgumentError, "(#{y}, #{x}) outside the #{rows}x#{cols} visual" unless y < rows && x < cols

      ptr
    end

    # Internal functions shared by the class methods and the instance methods.
    #
    # @api private
    module Internal
      module_function

      # VisualError message when ncvisual_geom rejects the options before the drawing ({Visual#create_plane},
      # {keeping_glyphs_whole}, ICH-764 and ICH-769).
      GEOMETRY_FAILED = "ncvisual_geom returned an error: the visual cannot be drawn in the plane with these " \
                        "options"

      # The active context: in 3.0.18 an ncvisual created without a context
      # crashes when it is destroyed (details NULL, ffmpeg.c:735).
      def context!
        ctx = Notcurses.active_context
        return ctx if Context === ctx && !ctx.closed?

        raise ClosedError, "no active Notcurses::Context: a Visual can be created only with an open context"
      end

      # ncvisual_options from Ruby options; plane stays referenced by the
      # caller.
      def options(ctx, plane, y: 0, x: 0, scale: :none, blitter: :default, pxoffy: 0, pxoffx: 0,
        no_degrade: false, blend: false, no_interpolate: false, transcolor: nil)
        Guard.run do
          vopts = FFI::NcVisualOptions.new
          unless NilClass === plane
            raise TypeError, "plane must be Notcurses::Plane, not #{Util.class_name(plane)}" unless Plane === plane
            raise ArgumentError, "plane belongs to another context" unless Util.context_of(plane).equal?(ctx)

            vopts[:n] = Util.ptr_of(plane, Plane, "plane")
          end
          vopts[:y], vflag = Plane.position(y, "y", %i[top center bottom], FFI::NCVISUAL_OPTION_VERALIGNED)
          vopts[:x], hflag = Plane.position(x, "x", %i[left center right], FFI::NCVISUAL_OPTION_HORALIGNED)
          raise ArgumentError, "symbolic y: and x: require plane:" if NilClass === plane && (vflag | hflag).positive?

          vopts[:scaling] = Util.scale_value(scale)
          vopts[:blitter] = Util.image_blitter_value(blitter)
          vopts[:pxoffy] = Util.uint!(pxoffy, "pxoffy")
          vopts[:pxoffx] = Util.uint!(pxoffx, "pxoffx")
          flags = vflag | hflag |
            Util.flag(no_degrade, FFI::NCVISUAL_OPTION_NODEGRADE, "no_degrade") |
            Util.flag(blend, FFI::NCVISUAL_OPTION_BLEND, "blend") |
            Util.flag(no_interpolate, FFI::NCVISUAL_OPTION_NOINTERPOLATE, "no_interpolate")
          unless NilClass === transcolor
            vopts[:transcolor] = Util.integer!(transcolor, "transcolor", 0..0xffffff)
            flags |= FFI::NCVISUAL_OPTION_ADDALPHA
          end
          vopts[:flags] = flags
          vopts
        end
      end

      def child!(vopts, plane, child)
        return unless Util.bool!(child, "child")
        raise ArgumentError, "child: true requires plane: (the parent of the new plane)" if NilClass === plane

        vopts[:flags] |= FFI::NCVISUAL_OPTION_CHILDPLANE
      end

      # Size [rows, columns] of a plane from the given pointer (ncplane_dim_yx): Visual does not call dims of a received
      # plane, which reads to_ptr of the plane again (ICH-789).
      def plane_dims(ptr)
        rows = ::FFI::MemoryPointer.new(:uint)
        cols = ::FFI::MemoryPointer.new(:uint)
        FFI.ncplane_dim_yx(ptr, rows, cols)
        [rows.read_uint, cols.read_uint]
      end

      # Position [row, column] of a plane from the given pointer (ncplane_yx): like {plane_dims} (ICH-789).
      def plane_yx(ptr)
        y = ::FFI::MemoryPointer.new(:int)
        x = ::FFI::MemoryPointer.new(:int)
        FFI.ncplane_yx(ptr, y, x)
        [y.read_int, x.read_int]
      end

      # Closed state of a received plane: Plane#closed? of the wrapper, not a closed? redefined on the plane (ICH-789).
      def plane_closed?(plane) = Plane.instance_method(:closed?).bind_call(plane)

      # Runs the block, which draws the ncvisual* src on plane with vopts,
      # inside {Plane#keeping_glyphs_whole} on the rectangle of cells of the
      # blit (ICH-549). The rectangle comes from ncvisual_geom, the function
      # with which ncvisual_blit computes it (visual.c:1155): if it fails here,
      # the blit would also fail, before it writes, after it has done the
      # computation again and repeated the log line (visual.c:1155-1160;
      # ncblit_bgrx and ncblit_rgb_loose go through ncvisual_blit with a visual
      # of the same size, blit.c:1408-1467). So the block does not start, and
      # the wrapper raises VisualError ({GEOMETRY_FAILED}, ICH-769). With
      # symbolic y: or x: the position is that of visual.c:435-440. The cell
      # blitters rewrite each cell of the rectangle, also the transparent ones;
      # :braille instead does not touch a cell that has only transparent pixels
      # (blit.c:1203-1206), and the check also covers the inside. A blitter that
      # the C code resolves to :pixel does not write cells, and after the blit
      # the cells of the plane can no longer be read (notcurses.c:279-283): no
      # check, the glyphs under the bitmap stay whole (ICH-550). However, the
      # blit shrinks the plane to the sprixel, keeping the origin if y: and x:
      # are not symbolic (visual.c:1127), and can cut a wide glyph at the right
      # edge: after the blit, even if it raises, {Plane#clear_cut_lefts!} clears
      # the left half that remains (ICH-561). Before the blit the plane is not
      # touched. The alignments do not reach the C code, which would apply them
      # wrongly ({unalign!}): after a successful blit the wrapper moves the
      # plane inside the area that it had before ({align_in!}, ICH-636). The
      # resize of the blit does not go through the guards of {Plane#resize}: on
      # the plane being rotated, rotate_merge would then copy the cells with the
      # old size (fill.c:446-451), so the :pixel blit is rejected before the C
      # code, which in this way does not create any sprixel (visual.c:1076-1094)
      # (ICH-681). For the same reason a bitmap that does not fit in the plane,
      # or a degenerate one, is rejected before the C code ({check_pixel_fit!},
      # ICH-750). The block returns the plane (NULL if the blit fails) or a
      # return code of the C function (negative if it fails).
      def keeping_glyphs_whole(ctx, plane, src, vopts, &block)
        Guard.run do
          geom = FFI::NcVgeom.new
          raise VisualError, GEOMETRY_FAILED if FFI.ncvisual_geom(ctx.to_ptr, src, vopts, geom).negative?

          # after ncvisual_geom the C calls on the plane read its pointer again, not vopts[:n] (ICH-765)
          if geom[:blitter] == FFI::NCBLIT_PIXEL
            # read again after ncvisual_geom (ICH-765): check_not_rotating! uses the address from this new read
            # (ICH-789)
            ptr = Util.ptr_of(plane, Plane, "plane")
            ctx.check_not_rotating!("the :pixel blit", ptr.address)
            check_pixel_fit!(geom, FFI.ncplane_dim_x(ptr))
            aligns = unalign!(vopts)
            symbolic = !aligns.all?(FFI::NCALIGN_UNALIGNED)
            if symbolic
              # size and position with the FFI on the pointer of Util.ptr_of: dims and yx of the received plane are
              # methods that can be redefined (ICH-789)
              area = plane_dims(Util.ptr_of(plane, Plane, "plane"))
              origin = plane_yx(Util.ptr_of(plane, Plane, "plane"))
            end
            begin
              result = yield
              drawn = result.is_a?(Integer) ? !result.negative? : !result.null?
              if symbolic && drawn && !plane_closed?(plane)
                align_in!(plane, area, aligns, moved_since(plane, origin, aligns))
              end
              next result
            ensure
              plane.clear_cut_lefts! unless plane_closed?(plane)
            end
          end

          y = vopts[:y]
          x = vopts[:x]
          if (vopts[:flags] & FFI::NCVISUAL_OPTION_VERALIGNED) != 0
            y = FFI.ncplane_valign(Util.ptr_of(plane, Plane, "plane"), y, geom[:rpixy] / geom[:scaley])
          end
          if (vopts[:flags] & FFI::NCVISUAL_OPTION_HORALIGNED) != 0
            x = FFI.ncplane_halign(Util.ptr_of(plane, Plane, "plane"), x, geom[:rpixx] / geom[:scalex])
          end
          braille = geom[:blitter] == FFI::NCBLIT_BRAILLE
          plane.keeping_glyphs_whole(y, x, geom[:rcelly], geom[:rcellx], all: braille, &block)
        end
      end

      # Rejects, before the C code, a :pixel bitmap that the C code cannot draw
      # on an existing plane (ICH-750); geom comes from ncvisual_geom, which
      # does the same computation as ncvisual_blit (visual.c:452, 1155), and
      # cols are the columns of the plane. With scaling the C code starts from
      # the columns of the plane in pixels and adds pxoffx to them
      # (visual.c:353-357), without bringing the width back inside the plane (it
      # does so for the height, visual.c:379-382); the resize that shrinks the
      # plane to the sprixel (visual.c:1127) asks for rcellx columns from the
      # origin and fails (notcurses.c:849-851). Before that resize the C code
      # has already recycled the sprite of the plane, and on failure it hides
      # the sprite (visual.c:1075-1095, 1128-1135): the bitmap already present
      # would disappear. Degenerate: scale_visual truncates a size to 0
      # (visual-details.h:45-52), or the subtraction of pxoffy/pxoffx on an
      # unsigned value goes below zero (visual.c:384-385), and the pixels exceed
      # the cells. There ncvisual_blit_internal fails (visual.c:1095) and leaves
      # a TAM of rcelly x rcellx cells: destroy_tam frees it with the size of
      # the plane (internal.h:779-785), and the close of the plane makes the
      # process abort.
      # @raise [VisualError] if the bitmap is degenerate or wider than the plane
      def check_pixel_fit!(geom, cols)
        rcelly = geom[:rcelly]
        rcellx = geom[:rcellx]
        rpixy = geom[:rpixy]
        rpixx = geom[:rpixx]
        zero = [rcelly, rcellx, rpixy, rpixx].any?(&:zero?)
        if zero || rpixy > rcelly * geom[:cdimy] || rpixx > rcellx * geom[:cdimx]
          raise VisualError, "degenerate :pixel bitmap: #{rpixy}x#{rpixx} pixels in #{rcelly}x#{rcellx} cells (the " \
                             "scaling reduces it to zero, or pxoffy/pxoffx exceed the bitmap): the C code would leave the " \
                             "plane in a state that aborts the process on close"
        end
        return if rcellx <= cols

        raise VisualError, "the :pixel bitmap takes #{rcellx} columns, the plane has #{cols}: with scaling the " \
                           "C code adds pxoffx to the width of the plane (with pxoffx: 0 the bitmap does not exceed the width " \
                           "of the plane)"
      end

      # Raises if the plane of vopts is being rotated and blitter is :pixel:
      # ncvisual_stream draws each frame with ncvisual_blit (ffmpeg.c:513-521),
      # which shrinks the plane to the sprixel (visual.c:1127) as in
      # {keeping_glyphs_whole} (ICH-681). Without a plane there is nothing to
      # check: the C code creates a new one.
      # @raise [PlaneError] if the plane is being rotated
      def stream_not_rotating!(ctx, vopts, blitter)
        return unless blitter == FFI::NCBLIT_PIXEL && !vopts[:n].null?

        ctx.check_not_rotating!("the :pixel stream", vopts[:n].address)
      end

      # Removes from vopts the alignments of y: and x:, for a :pixel blit on an
      # existing plane. The C code applies them wrongly (ICH-636): with :top and
      # :left it uses the enum (1) as an offset, it computes :center, :bottom
      # and :right on the parent (visual.c:1098-1117), and the resize that
      # shrinks the plane applies them from the position of the plane and
      # discards the first rows (visual.c:1127, notcurses.c:953). Without the
      # flag and with 0 the C code keeps the origin. On an existing plane the
      # flags do not change the geometry of the bitmap (visual.c:351-366).
      # @return [Array(Integer, Integer)] the NCALIGN_* alignments of y and x,
      #   NCALIGN_UNALIGNED for an axis with a numeric position
      def unalign!(vopts)
        [[FFI::NCVISUAL_OPTION_VERALIGNED, :y], [FFI::NCVISUAL_OPTION_HORALIGNED, :x]].map do |flag, axis|
          next FFI::NCALIGN_UNALIGNED if (vopts[:flags] & flag).zero?

          align = vopts[axis]
          vopts[:flags] &= ~flag
          vopts[axis] = 0
          align
        end
      end

      # How far plane has moved from the position before, on the symbolic axes
      # of aligns, 0 on the numeric ones: the move of a resize callback during
      # the C call, which does not count on the symbolic axes (the previous area
      # counts).
      # @return [Array(Integer, Integer)]
      def moved_since(plane, before, aligns)
        Guard.run do
          plane_yx(Util.ptr_of(plane, Plane, "plane")).zip(before, aligns).map do |now, was, align|
            (align == FFI::NCALIGN_UNALIGNED) ? 0 : now - was
          end
        end
      end

      # Moves plane, just shrunk to the bitmap, to where the alignments of
      # {unalign!} place its size inside area, the previous size: as
      # ncplane_create places the plane of child: true in the parent
      # (visual.c:1166-1184). An axis on which the plane exceeds the area stays
      # at the start. shift is how far the plane has already moved from the
      # start of the area: the move made by a resize callback during the C code
      # ({moved_since}) and, in the stream, the offset applied at the previous
      # frame (a move made by the block stays).
      # @return [Array(Integer, Integer)] the offset from the start of the area
      def align_in!(plane, area, aligns, shift)
        Guard.run do
          next shift if aligns.all?(FFI::NCALIGN_UNALIGNED)

          offset = plane_dims(Util.ptr_of(plane, Plane, "plane")).zip(area, aligns).map do |size, avail, align|
            (align == FFI::NCALIGN_UNALIGNED) ? 0 : [FFI.notcurses_align(avail, align, size), 0].max
          end
          dy, dx = offset.zip(shift).map { |now, before| now - before }
          unless dy.zero? && dx.zero?
            ptr = Util.ptr_of(plane, Plane, "plane")
            Util.check!(FFI.ncplane_move_rel(ptr, dy, dx), PlaneError, "ncplane_move_rel")
          end
          offset
        end
      end

      # Sizes in pixels such that each size in bytes of the C code (rows of bpp bytes per pixel, including the stride
      # rounded by ffmpeg) fits in an int.
      def dims!(rows, cols, bpp = 4)
        Util.integer!(rows, "rows", 1..Util::INT32.max)
        Util.integer!(cols, "cols", 1..Util::INT32.max)
        return if rows * ((cols * [bpp, 4].max) + ROW_ALIGN) <= Util::INT32.max

        raise ArgumentError, "#{rows}x#{cols} pixels: too many for notcurses (the sizes in bytes are C ints)"
      end

      # Packed copy (stride cols * bpp) of the rows of data: the C code never
      # reads past the end of the buffer and does not receive strides that it
      # handles wrongly.
      # @return [::FFI::MemoryPointer]
      def pixel_buffer(data, rows, cols, bpp, stride)
        # String === and a copy made by the core: is_a?, bytesize and byteslice of the argument are user code (ICH-789)
        raise TypeError, "data must be String, not #{Util.class_name(data)}" unless String === data

        data = String.new(data)
        dims!(rows, cols, bpp)
        line = cols * bpp
        stride = Util.integer!(stride || line, "rowstride", line..Util::INT32.max)
        raise ArgumentError, "rowstride = #{stride} is not a multiple of #{bpp}" unless (stride % bpp).zero?
        if data.bytesize < rows * stride
          raise ArgumentError, "data has #{data.bytesize} bytes: it needs rows * rowstride = #{rows * stride}"
        end

        bytes = if stride == line
          data.byteslice(0, rows * line)
        else
          Array.new(rows) { |row| data.byteslice(row * stride, line) }.join
        end
        ::FFI::MemoryPointer.new(:uint8, bytes.bytesize).put_bytes(0, bytes)
      end

      # [rows, columns] in pixels of the ncvisual* ptr (+ncvisual_geom+ without
      # a context), for the methods that already occupy the visual:
      # {Visual#dims} would occupy it a second time (ICH-682).
      def pixel_dims(ptr)
        geom = FFI::NcVgeom.new
        Util.check!(FFI.ncvisual_geom(nil, ptr, nil, geom), VisualError, "ncvisual_geom")
        [geom[:pixy], geom[:pixx]]
      end

      # New ncvisual* with the region of ptr, which the caller must destroy.
      def crop(ptr, begy, begx, leny, lenx)
        out = ::FFI::MemoryPointer.new(:uint32, leny * lenx)
        px = ::FFI::MemoryPointer.new(:uint32)
        leny.times do |dy|
          row = Array.new(lenx) do |dx|
            FFI.ncvisual_at_yx(ptr, begy + dy, begx + dx, px)
            px.read_uint32
          end
          out.put_array_of_uint32(4 * dy * lenx, row)
        end
        Util.check_ptr!(FFI.ncvisual_from_rgba(out, leny, lenx * 4, lenx), VisualError, "ncvisual_from_rgba")
      end

      # Private fields (Internals) of the ncvisual* ptr, if the library is
      # 3.0.18 and the fields describe rows x cols pixels as the C code
      # allocates them: data not NULL, rowstride a multiple of 4 and at least
      # cols pixels long (visual.c:779-807, 998-1011). Otherwise nil: the pixels
      # are read and written one by one.
      # @return [Internals, nil]
      def buffer(ptr, rows, cols)
        return unless Util.private_layouts?

        st = Internals.new(ptr)
        stride = st[:rowstride]
        st if st[:pixy] == rows && st[:pixx] == cols && !st[:data].null? && (stride % 4).zero? && stride >= cols * 4
      end

      # The pixels of the buffer st (rows x cols) in a single read, without the
      # padding of the rows: rows * cols native 32-bit values.
      # @return [String]
      def read_buffer(st, rows, cols)
        line = cols * 4
        stride = st[:rowstride]
        bytes = st[:data].read_bytes(((rows - 1) * stride) + line)
        (stride == line) ? bytes : Array.new(rows) { |row| bytes.byteslice(row * stride, line) }.join
      end

      # Writes data (rows x cols values, row by row) into the buffer st in a
      # single write, with the padding of the rows set to 0. The write stays
      # inside the buffer of rows * rowstride bytes of
      # ncvisual_resize_noninterpolative (internal.h:1737), and a trap handler
      # cannot stop it halfway.
      def write_buffer(st, data, rows, cols)
        line = cols * 4
        stride = st[:rowstride]
        bytes = data.pack("L*")
        bytes = Array.new(rows) { |row| bytes.byteslice(row * line, line).ljust(stride, "\0") }.join if stride != line
        st[:data].put_bytes(0, bytes) # rows * stride bytes, including the padding of the last row
      end

      # The pixels of ptr (rows x cols), row by row, with ncvisual_at_yx, like
      # read_buffer.
      # @return [String]
      def read_pixels(ptr, rows, cols)
        px = ::FFI::MemoryPointer.new(:uint32)
        Array.new(rows * cols) do |i|
          Util.check!(FFI.ncvisual_at_yx(ptr, i / cols, i % cols, px), VisualError, "ncvisual_at_yx")
          px.read_uint32
        end.pack("L*")
      end

      # Writes each value of data (in rows of cols pixels) with ncvisual_set_yx.
      def write_pixels(ptr, data, cols)
        data.each_with_index do |value, i|
          Util.check!(FFI.ncvisual_set_yx(ptr, i / cols, i % cols, value), VisualError, "ncvisual_set_yx")
        end
      end

      # Port of ncvisual_rotate (visual.c:707-763) with two corrections. The
      # loop over the pixels also copies the first row and the first column
      # (+>=+ instead of +>+, visual.c:746). The corners of the bounding box of
      # the real pixels rotate around the center of the image, like the pixels:
      # the C code rotates them around the center of the box (visual.c:658-705),
      # and with transparent borders that are not the same on all sides the
      # pixels end up outside. A pixel is real if its value is not 0. Each pixel
      # ends up where rotate_point of visual.c takes it, with the same
      # floating-point products: those that depend only on the column are
      # computed once per column, those of the row once per row.
      # @param bytes [String] rows * cols native 32-bit values, row by row
      # @param rads [Float] angle, positive = counterclockwise
      # @return [Array(Array<Integer>, Integer, Integer), nil] pixels, rows and
      #   columns of the result; nil if there are no real pixels
      def rotate_pixels(bytes, rows, cols, rads)
        rads = -rads # the C code uses a left-handed Cartesian plane
        stheta = Math.sin(rads)
        ctheta = Math.cos(rads)
        pixels = bytes.unpack("L*")
        box = bounding_box(bytes, pixels, rows, cols)
        return if box.nil?

        top, bottom, left, right = box
        centy = (rows - 1) / 2
        centx = (cols - 1) / 2
        across = Array.new(cols) { |x| (x - centx) * stheta }
        down = Array.new(cols) { |x| (x - centx) * ctheta }
        turn = ->(y, x) { [(across[x] + ((y - centy) * ctheta)).round, (down[x] - ((y - centy) * stheta)).round] }
        corners = [turn.call(top, left), turn.call(top, right), turn.call(bottom, right), turn.call(bottom, left)]
        offy = corners.map(&:first).min
        offx = corners.map(&:last).min
        out_rows = corners.map(&:first).max - offy + 1
        out_cols = corners.map(&:last).max - offx + 1

        # the rotation is linear and round is monotonic: each pixel of the box ends up between the rotated corners, and
        # the pixels outside the box are 0, like the background of data
        data = Array.new(out_rows * out_cols, 0)
        (top..bottom).each do |y|
          cy = (y - centy) * ctheta
          sy = (y - centy) * stheta
          row = y * cols
          x = left
          while x <= right
            pixel = pixels[row + x]
            data[((((across[x] + cy).round - offy) * out_cols) + (down[x] - sy).round) - offx] = pixel if pixel != 0
            x += 1
          end
        end
        [data, out_rows, out_cols]
      end

      # The bounding box of the real pixels (other than 0), like
      # ncvisual_bounding_box: the rows with a byte other than 0, then the
      # columns in those rows.
      # @param bytes [String] rows * cols 32-bit values, row by row
      # @param pixels [Array<Integer>] the same values, bytes.unpack('L*')
      # @return [Array(Integer, Integer, Integer, Integer), nil] first and last
      #   row, first and last column; nil if there are none
      def bounding_box(bytes, pixels, rows, cols)
        line = cols * 4
        blank = "\0".b * line
        ys = (0...rows).reject { |y| bytes.byteslice(y * line, line) == blank }
        return if ys.empty?

        xs = ys.flat_map do |y|
          row = pixels[y * cols, cols]
          [row.index { |pixel| pixel != 0 }, row.rindex { |pixel| pixel != 0 }]
        end
        [ys.first, ys.last, xs.min, xs.max]
      end

      # @raise [ArgumentError] if the 3.0.18 sixel decoder would go outside the
      #   buffers
      def sixel_check!(text)
        start = text.index(/[#-]/)
        raise ArgumentError, "sixel without data: '#' or '-' is missing after the header" if start.nil?

        body = text[start...(text.index("\e", start) || text.size)]
        return if SIXEL_BODY.match?(body) && body.scan(/#(\d+)/).all? { |(n)| n.to_i < SIXEL_COLORS }

        raise ArgumentError, 'sixel not accepted: it can contain "#n" (n < 65535) with an optional ";2;r;g;b", ' \
                             'data "?".."~", "!n" followed by a data character, "$" and "-"'
      end

      def pixel_value(pixel)
        case pixel
        when Pixel then Util.uint32!(Util.own_value(Pixel, pixel), "pixel") # not the value of a subclass (ICH-780)
        when Integer then Util.uint32!(pixel, "pixel")
        else raise TypeError, "pixel must be Notcurses::Pixel or Integer, not #{Util.class_name(pixel)}"
        end
      end
    end
    private_constant :Internal
  end
end
