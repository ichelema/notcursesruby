# frozen_string_literal: true

require "fcntl"
require "io/nonblock"

module Notcurses
  # Support functions shared by the wrappers: validation at the boundaries,
  # strings, ALLOC memory, error codes, conversion of Ruby symbols into C
  # constants, protection of the callbacks.
  #
  # @api private
  module Util
    module_function

    INT32 = (-0x8000_0000..0x7fff_ffff)
    UINT8 = (0..0xff)
    UINT16 = (0..0xffff)
    UINT32 = (0..0xffff_ffff)
    UINT64 = (0..0xffff_ffff_ffff_ffff)
    NONNEG_INT = (0..0x7fff_ffff)
    INT64 = (-0x8000_0000_0000_0000..0x7fff_ffff_ffff_ffff)
    # Seconds of wait for the input: beyond time_t IO#wait_readable raises
    # RangeError; 2^31 - 1 (about 68 years) also fits in a 32-bit time_t.
    TIMEOUT = (0.0..0x7fff_ffff.to_f)

    ALPHAS = {
      opaque: FFI::NCALPHA_OPAQUE,
      blend: FFI::NCALPHA_BLEND,
      transparent: FFI::NCALPHA_TRANSPARENT,
      highcontrast: FFI::NCALPHA_HIGHCONTRAST
    }.freeze

    ALIGNS = {
      unaligned: FFI::NCALIGN_UNALIGNED,
      left: FFI::NCALIGN_LEFT,
      center: FFI::NCALIGN_CENTER,
      right: FFI::NCALIGN_RIGHT,
      top: FFI::NCALIGN_TOP,
      bottom: FFI::NCALIGN_BOTTOM
    }.freeze

    STYLES = {
      italic: FFI::NCSTYLE_ITALIC,
      underline: FFI::NCSTYLE_UNDERLINE,
      undercurl: FFI::NCSTYLE_UNDERCURL,
      bold: FFI::NCSTYLE_BOLD,
      struck: FFI::NCSTYLE_STRUCK
    }.freeze

    # Names of notcurses_str_blitter/notcurses_lex_blitter as symbols.
    BLITTERS = {
      default: FFI::NCBLIT_DEFAULT,
      ascii: FFI::NCBLIT_1x1,
      half: FFI::NCBLIT_2x1,
      quad: FFI::NCBLIT_2x2,
      sextant: FFI::NCBLIT_3x2,
      octant: FFI::NCBLIT_4x2,
      braille: FFI::NCBLIT_BRAILLE,
      pixel: FFI::NCBLIT_PIXEL,
      four_by_one: FFI::NCBLIT_4x1,
      eight_by_one: FFI::NCBLIT_8x1
    }.freeze

    # Blitters for the images (Visual, Plane#as_rgba, Direct): only the plots
    # need 4x1 and 8x1. Their blitset has a NULL egcs (blit.c:1279, 1282): on a
    # terminal with quadrants ncplane_as_rgba causes a SIGSEGV and the blits cut
    # the image.
    IMAGE_BLITTERS = BLITTERS.except(:four_by_one, :eight_by_one).freeze

    SCALES = {
      none: FFI::NCSCALE_NONE,
      scale: FFI::NCSCALE_SCALE,
      stretch: FFI::NCSCALE_STRETCH,
      none_hires: FFI::NCSCALE_NONE_HIRES,
      scale_hires: FFI::NCSCALE_SCALE_HIRES
    }.freeze

    LOGLEVELS = {
      silent: FFI::NCLOGLEVEL_SILENT,
      panic: FFI::NCLOGLEVEL_PANIC,
      fatal: FFI::NCLOGLEVEL_FATAL,
      error: FFI::NCLOGLEVEL_ERROR,
      warning: FFI::NCLOGLEVEL_WARNING,
      info: FFI::NCLOGLEVEL_INFO,
      verbose: FFI::NCLOGLEVEL_VERBOSE,
      debug: FFI::NCLOGLEVEL_DEBUG,
      trace: FFI::NCLOGLEVEL_TRACE
    }.freeze

    EVTYPES = {
      unknown: FFI::NCTYPE_UNKNOWN,
      press: FFI::NCTYPE_PRESS,
      repeat: FFI::NCTYPE_REPEAT,
      release: FFI::NCTYPE_RELEASE
    }.freeze

    PIXEL_IMPLS = {
      none: FFI::NCPIXEL_NONE,
      sixel: FFI::NCPIXEL_SIXEL,
      linuxfb: FFI::NCPIXEL_LINUXFB,
      iterm2: FFI::NCPIXEL_ITERM2,
      kitty_static: FFI::NCPIXEL_KITTY_STATIC,
      kitty_animated: FFI::NCPIXEL_KITTY_ANIMATED,
      kitty_selfref: FFI::NCPIXEL_KITTY_SELFREF
    }.freeze

    # notcurses version of the private layouts that the wrapper reads
    # (Context::Internals, Plane::Internals, Visual::Internals,
    # Reader::Internals): internal.h, egcpool.h, fbuf.h, visual-details.h and
    # reader.c of that version.
    PRIVATE_LAYOUT_VERSION = [3, 0, 18].freeze

    # true if the loaded library has the private layouts of the wrapper
    # (PRIVATE_LAYOUT_VERSION): only then do the workarounds read the private
    # fields.
    #
    # @return [Boolean]
    def private_layouts? = Notcurses.lib_version_components.first(3) == PRIVATE_LAYOUT_VERSION

    # --- validation ---

    # Name of the class of value for an error message, without calling methods
    # of value: a user object can redefine class, or derive from BasicObject and
    # not have it (ICH-773). Kernel#class and Module#to_s are looked up at each
    # call: a non-main Ractor cannot read an UnboundMethod in a constant, and
    # the messages of {string!} are also needed in the jobs of
    # EventLoop#background (ICH-780).
    # @param value [BasicObject] rejected value
    # @return [String] name of the class, like Module#to_s
    def class_name(value) = Module.instance_method(:to_s).bind_call(Kernel.instance_method(:class).bind_call(value))

    # true if error says that value does not have one of the methods names: a
    # NoMethodError with value as the receiver and one of those names. A
    # NoMethodError raised inside a method that value has (on another object, on
    # another method, or raised by hand, without a receiver) gives false
    # (ICH-773). BasicObject#equal? of the core is looked up at each call, as in
    # {class_name}: in a constant, a non-main Ractor could not read it
    # (ICH-780).
    # @param error [NoMethodError] error to examine
    # @param value [BasicObject] checked value
    # @param names [Array<Symbol>] methods requested from value
    # @return [Boolean]
    def missing_on?(error, value, *names)
      return false unless names.include?(error.name)

      BasicObject.instance_method(:equal?).bind_call(error.receiver, value)
    rescue ArgumentError # NameError#receiver: no receiver
      false
    end

    # @param value [Object] value to check
    # @param name [String] name used in the error message
    # @param range [Range] allowed range
    # @return [Integer] value
    # @raise [TypeError] if value is not an Integer
    # @raise [ArgumentError] if value is outside range
    def integer!(value, name, range)
      # Integer === and not is_a?: an object that redefines is_a? would reach the C code, and ruby-ffi calls its to_int
      # in the conversion, after the pointers have been read (ICH-773)
      raise TypeError, "#{name} must be Integer, not #{class_name(value)}" unless Integer === value
      raise ArgumentError, "#{name} = #{value} is outside the range #{range}" unless range.cover?(value)

      value
    end

    # C int (32 bits, signed).
    # @param value [Object] value to check
    # @param name [String] name used in the error message
    # @return [Integer] value
    # @raise [TypeError] if value is not an Integer
    # @raise [ArgumentError] if value is outside the range
    def int!(value, name) = integer!(value, name, INT32)

    # C unsigned (32 bits).
    # @param value [Object] value to check
    # @param name [String] name used in the error message
    # @return [Integer] value
    # @raise [TypeError] if value is not an Integer
    # @raise [ArgumentError] if value is outside the range
    def uint!(value, name) = integer!(value, name, UINT32)

    # uint8_t (0..255).
    # @param value [Object] value to check
    # @param name [String] name used in the error message
    # @return [Integer] value
    # @raise [TypeError] if value is not an Integer
    # @raise [ArgumentError] if value is outside the range
    def uint8!(value, name) = integer!(value, name, UINT8)

    # uint16_t (0..65535).
    # @param value [Object] value to check
    # @param name [String] name used in the error message
    # @return [Integer] value
    # @raise [TypeError] if value is not an Integer
    # @raise [ArgumentError] if value is outside the range
    def uint16!(value, name) = integer!(value, name, UINT16)

    # uint32_t.
    # @param value [Object] value to check
    # @param name [String] name used in the error message
    # @return [Integer] value
    # @raise [TypeError] if value is not an Integer
    # @raise [ArgumentError] if value is outside the range
    def uint32!(value, name) = integer!(value, name, UINT32)

    # uint64_t.
    # @param value [Object] value to check
    # @param name [String] name used in the error message
    # @return [Integer] value
    # @raise [TypeError] if value is not an Integer
    # @raise [ArgumentError] if value is outside the range
    def uint64!(value, name) = integer!(value, name, UINT64)

    # int64_t.
    # @param value [Object] value to check
    # @param name [String] name used in the error message
    # @return [Integer] value
    # @raise [TypeError] if value is not an Integer
    # @raise [ArgumentError] if value is outside the range
    def int64!(value, name) = integer!(value, name, INT64)

    # Non-negative C int (sizes, counts).
    # @param value [Object] value to check
    # @param name [String] name used in the error message
    # @return [Integer] value
    # @raise [TypeError] if value is not an Integer
    # @raise [ArgumentError] if value is outside the range
    def nonneg_int!(value, name) = integer!(value, name, NONNEG_INT)

    # Region for the C functions with begy, begx (-1 = cursor) and leny, lenx (0 =
    # up to the edge). In Ruby nil means the cursor or "up to the edge", and the
    # special values of C are rejected.
    # @param y [Integer, nil] starting row, >= 0; nil = row of the cursor
    # @param x [Integer, nil] starting column, >= 0; nil = column of the cursor
    # @param rows [Integer, nil] rows, >= 1; nil = up to the edge
    # @param cols [Integer, nil] columns, >= 1; nil = up to the edge
    # @return [Array(Integer, Integer, Integer, Integer)] begy, begx, leny, lenx
    #   of C
    # @raise [TypeError] if a value is neither Integer nor nil
    # @raise [ArgumentError] if y or x is negative, or if rows or cols is less
    #   than 1
    def c_region(y, x, rows, cols)
      # NilClass === and not nil?: the callers have already read the pointer, and nil? would be user code (ICH-780)
      [(NilClass === y) ? -1 : nonneg_int!(y, "y"),
        (NilClass === x) ? -1 : nonneg_int!(x, "x"),
        (NilClass === rows) ? 0 : integer!(rows, "rows", 1..UINT32.max),
        (NilClass === cols) ? 0 : integer!(cols, "cols", 1..UINT32.max)]
    end

    # @param value [Object] value to check
    # @param name [String] name used in the error message
    # @param range [Range, nil] allowed range, or nil for no limit
    # @return [Float]
    # @raise [TypeError] if value is not a real Numeric, or if its to_f does not
    #   return a Float
    # @raise [ArgumentError] if value is not finite or is outside range
    def float!(value, name, range = nil)
      # the result of the call counts, not respond_to?: a proxy can handle the methods with method_missing. A method
      # that value does not have gives TypeError; a NoMethodError raised inside a method that value has propagates
      # (ICH-773)
      real = begin
        value.is_a?(Numeric) && value.real?
      rescue NoMethodError => e
        raise unless missing_on?(e, value, :is_a?, :real?)
      end
      raise TypeError, "#{name} must be a real number, not #{class_name(value)}" unless real

      f = begin
        value.to_f
      rescue NoMethodError => e
        raise unless missing_on?(e, value, :to_f)

        raise TypeError, "#{name} must be a real number, not #{class_name(value)}"
      end
      # a redefined to_f can return a user object, which would reach the C code (ICH-773)
      raise TypeError, "#{name}: #{class_name(value)}#to_f must return a Float, not #{class_name(f)}" unless Float === f

      # value in the message only if it is a core number: the to_s of another Numeric is user code (ICH-773)
      shown = (Integer === value || Float === value || Rational === value) ? value : f
      raise ArgumentError, "#{name} = #{shown} is not a finite number" unless f.finite?
      raise ArgumentError, "#{name} = #{shown} is outside the range #{range}" if range && !range.cover?(f)

      f
    end

    # @param value [Object] value to check
    # @param name [String] name used in the error message
    # @return [Boolean] value
    # @raise [TypeError] if value is not true or false
    def bool!(value, name)
      raise TypeError, "#{name} must be true or false, not #{shown(value)}" unless [true, false].include?(value)

      value
    end

    # Ruby boolean as a C integer (for the +unsigned+ parameters used as bool).
    # @param value [Object] value to check
    # @param name [String] name used in the error message
    # @return [Integer] 1 or 0
    # @raise [TypeError] if value is not true or false
    def c_bool(value, name) = bool!(value, name) ? 1 : 0

    # String to pass to the C code: valid UTF-8, with no NUL inside.
    #
    # A BINARY String (ASCII-8BIT) is read as UTF-8 bytes; the other encodings
    # are converted to UTF-8. The result is always a core String, and never
    # value itself: the methods of a String subclass, or the singleton methods
    # of value, are not called.
    # @param value [Object] value to check
    # @param name [String] name used in the error message
    # @return [String] UTF-8 string
    # @raise [TypeError] if value is not a String
    # @raise [ArgumentError] if value contains NUL, is not valid UTF-8 or cannot
    #   be converted to UTF-8
    def string!(value, name)
      # String === and a copy made by the core: many callers have already read the pointer, and is_a? or the methods of
      # a subclass would be user code. String.new does not call methods of the argument (ICH-780)
      raise TypeError, "#{name} must be String, not #{class_name(value)}" unless String === value

      s = String.new(value)
      if s.encoding == Encoding::BINARY
        s.force_encoding(Encoding::UTF_8)
      elsif s.encoding != Encoding::UTF_8
        s = s.encode(Encoding::UTF_8)
      end
      raise ArgumentError, "#{name} is not valid UTF-8" unless s.valid_encoding?
      raise ArgumentError, "#{name} contains a NUL byte" if s.include?("\0")

      s
    rescue EncodingError => e
      raise ArgumentError, "#{name} cannot be converted to UTF-8 (#{e.message})"
    end

    # Like {string!}, but accepts nil (NULL).
    # @param value [String, nil] string to check
    # @param name [String] name used in the error message
    # @return [String, nil] UTF-8 string, or nil
    # @raise [TypeError] if value is neither String nor nil
    # @raise [ArgumentError] if value contains NUL or is not valid UTF-8
    def string_or_nil!(value, name) = (NilClass === value) ? nil : string!(value, name)

    # NUL-terminated string in C memory, to keep referenced as long as the C
    # code uses it (const char* fields of the option structs).
    # @param value [String, nil] string to copy
    # @param name [String] name used in the error message
    # @return [::FFI::MemoryPointer, nil]
    # @raise [TypeError] if value is neither String nor nil
    # @raise [ArgumentError] if value contains NUL or is not valid UTF-8
    def c_string(value, name)
      return nil if NilClass === value

      ::FFI::MemoryPointer.from_string(string!(value, name))
    end

    # Copy of a user Array into a core Array, for use after a pointer has been
    # read: +Array.new+ calls neither the methods of the subclass nor the
    # singleton methods (ICH-789).
    # @param value [Object] value to check
    # @param name [String] name used in the error message
    # @return [Array] core copy with the same elements
    # @raise [TypeError] if value is not an Array
    def array!(value, name)
      raise TypeError, "#{name} must be Array, not #{class_name(value)}" unless Array === value

      Array.new(value)
    end

    # Like {array!}, for a Hash: +Hash#update+ on an empty core Hash calls
    # neither the methods of the subclass nor the singleton methods (ICH-789).
    # @param value [Object] value to check
    # @param name [String] name used in the error message
    # @return [Hash] core copy with the same pairs
    # @raise [TypeError] if value is not a Hash
    def hash!(value, name)
      raise TypeError, "#{name} must be Hash, not #{class_name(value)}" unless Hash === value

      {}.update(value)
    end

    # Like +Array(value)+, without calling +to_ary+ or +to_a+ of the argument:
    # an Array (also a subclass) becomes a core copy, nil an empty Array, any
    # other value an Array with only that element (ICH-789).
    # @param value [Object] a value or an Array of values
    # @return [Array]
    def list(value)
      case value
      when Array then Array.new(value)
      when NilClass then []
      else [value]
      end
    end

    # @param value [Object] object of the wrapper (or +nil+ if nil_ok)
    # @param klass [Class] expected class, with {Resource}
    # @param name [String] name used in the error message
    # @param nil_ok [Boolean] if true, nil becomes NULL
    # @return [::FFI::Pointer]
    # @raise [TypeError] if value is not an instance of klass, or if its @ptr is
    #   not a non-NULL ::FFI::Pointer
    # @raise [ClosedError] if value or its owner is closed
    def ptr_of(value, klass, name, nil_ok: false)
      # Module#=== and not nil? or is_a?: an object that lies would pass its to_ptr to the C code (ICH-780)
      return ::FFI::Pointer::NULL if nil_ok && NilClass === value
      raise TypeError, "#{name} must be #{klass.name}, not #{class_name(value)}" unless klass === value

      # closed? and @ptr are read with the methods of the wrapper: a redefined to_ptr or closed? (subclass or singleton)
      # is user code, and it can close the object and return the freed pointer (ICH-789)
      raise ClosedError, "#{class_name(value)}: object already closed" if klass.instance_method(:closed?).bind_call(value)

      ptr = Kernel.instance_method(:instance_variable_get).bind_call(value, :@ptr)
      unless ::FFI::Pointer === ptr
        raise TypeError, "#{name}: #{class_name(value)} has no valid C pointer (#{class_name(ptr)})"
      end
      raise TypeError, "#{name}: #{class_name(value)} has a NULL C pointer" if ::FFI::Pointer.instance_method(:null?).bind_call(ptr)

      ptr
    end

    # Context of a plane received as an argument: it is read from the ivar with
    # the bound core method, not with +context+ (a redefined method can close
    # the plane, ICH-789).
    # @param plane [Plane] received plane
    # @return [Context] context of the plane
    # @raise [TypeError] if plane is not a Notcurses::Plane
    def context_of(plane)
      raise TypeError, "plane must be Notcurses::Plane, not #{class_name(plane)}" unless Plane === plane

      Kernel.instance_method(:instance_variable_get).bind_call(plane, :@context)
    end

    # Prepend characters (Grapheme_Cluster_Break=Prepend), such as U+0600, the Arabic number sign: they join the next
    # character. The list is written by hand because the C code takes them from libunistring, while \p{...} changes with
    # the version of Ruby: Ruby 3.1 does not know U+0890, U+0891, U+113D1 and U+11F02, Ruby 3.2-3.4 do not know U+113D1.
    # U+11A3A is a Prepend only in the older versions of Unicode.
    PREPENDS = "\u0600-\u0605\u06DD\u070F\u0890\u0891\u08E2\u0D4E\u{110BD}\u{110CD}\u{111C2}\u{111C3}\u{113D1}" \
               "\u{1193F}\u{11941}\u{11A3A}\u{11A84}-\u{11A89}\u{11D46}\u{11F02}"
    # Characters to which notcurses 3.0.18 joins all the text that follows, also past the end of the grapheme cluster: a
    # ZWJ (egcpool.h:130-132) and, because utf8_egc_len compares each character with the first one of the piece and not
    # with the previous one (egcpool.h:123), the Prepend characters and the leading Hangul jamo (U+1100-115F,
    # U+A960-A97C), which join the syllables that follow (ICH-795).
    JOINS_REST = /[\u200D#{PREPENDS}\u1100-\u115F\uA960-\uA97C]/

    # The text split after each grapheme cluster with a character of
    # {JOINS_REST}, to which notcurses would join everything that follows.
    # @param str [String] valid UTF-8 text
    # @return [Array<String>] [str] if str has none of those characters
    def joined_segments(str)
      return [str] if str.ascii_only? || !str.match?(JOINS_REST)

      segments = [+""]
      str.each_grapheme_cluster do |g|
        segments.last << g
        segments << +"" if g.match?(JOINS_REST)
      end
      segments.pop if segments.last.empty?
      segments
    end

    # Columns of a text already split by {joined_segments}: the sum of
    # +ncstrwidth+ over the pieces. {Notcurses.strwidth} uses it, and
    # {Plane#putstr} calls it on the pieces that it has already split, without
    # segmenting the text again (ICH-594).
    # @api private
    # @param text [String] whole text, for the error message
    # @param segments [Array<String>] the pieces of text
    # @return [Integer] columns, >= 0
    # @raise [ArgumentError] if notcurses cannot measure a piece
    def segments_width(text, segments)
      validbytes = ::FFI::MemoryPointer.new(:int)
      offset = 0
      segments.sum do |seg|
        cols = FFI.ncstrwidth(seg, validbytes, nil)
        if cols.negative?
          raise ArgumentError,
            "text = #{shown(text)}: notcurses cannot measure the text from byte #{offset + validbytes.read_int}"
        end

        offset += seg.bytesize
        cols
      end
    end

    # EGC for an error message: the start and the number of bytes of a long EGC
    # (an EGC can have millions of combining marks).
    # @param egc [String] UTF-8 EGC
    # @return [String] egc.inspect, or the start and the number of bytes
    def egc_label(egc) = (egc.bytesize > 32) ? "#{egc[0, 3].inspect}... (#{egc.bytesize} bytes)" : egc.inspect

    # Maximum number of bytes of a character that the C code loads into the
    # egcpool of a plane without risk: with the final NUL a longer one exceeds
    # POOL_MAXIMUM_BYTES (16 MiB, egcpool.h:36), which egcpool_grow rejects
    # (egcpool.h:61-63), and with an empty pool egcpool_stash then reads a NULL
    # pool->pool (egcpool.c:50-66): SIGSEGV.
    # @api private
    MAX_EGC_BYTES = (1 << 24) - 1

    # Maximum size of an egcpool (POOL_MAXIMUM_BYTES, egcpool.h:36).
    # @api private
    POOL_BYTES = 1 << 24

    # Rejects a text longer than a character of the egcpool. margin is the
    # number of bytes that the C code can join to the text in the same
    # character.
    # @api private
    # @param text [String] UTF-8 text
    # @param name [String] name used in the error message
    # @param margin [Integer]
    # @return [String] text
    # @raise [ArgumentError] if text takes more than MAX_EGC_BYTES - margin
    #   bytes
    def egc_bytes!(text, name, margin: 0)
      limit = MAX_EGC_BYTES - margin
      return text if text.bytesize <= limit

      raise ArgumentError, "#{name} = #{egc_label(text)} exceeds #{limit} bytes: it does not fit in the egcpool of notcurses (16 MiB)"
    end

    # {egc_bytes!} for a text that a widget passes whole to the C code. It
    # counts the text and not its characters, and leaves 2 bytes: the C code
    # writes some texts as " %s " (selector.c:103, 630, 718), and the two spaces
    # join a text that starts with a ZWJ (egcpool.h:130-132).
    # @api private
    # @param text [String] UTF-8 text
    # @param name [String] name used in the error message
    # @return [String] text
    # @raise [ArgumentError] if text takes more than MAX_EGC_BYTES - 2 bytes
    def widget_bytes!(text, name) = egc_bytes!(text, name, margin: 2)

    # Regional indicators: two in a row make a flag.
    REGIONAL_INDICATOR = /[\u{1F1E6}-\u{1F1FF}]/

    # Rejects a lone regional indicator (a grapheme cluster with only one
    # indicator): notcurses 3.0.18 counts it as 1 column wide (+wcwidth+),
    # Ghostty 1.4 and Kitty 0.51 draw it 2 columns wide (measured on
    # 2026-11-23), and the text after it shifts on the screen (ICH-586). A flag
    # is 2 columns wide for notcurses and for the two terminals.
    # @api private
    # @param str [String] valid UTF-8 text
    # @param name [String] name used in the error message
    # @param graphemes [Array<String>, nil] the grapheme clusters of str, if the
    #   caller already has them: this avoids another pass over the text
    #   (ICH-594)
    # @return [void]
    # @raise [ArgumentError] if str contains a lone regional indicator
    def lone_regional_indicator!(str, name, graphemes = nil)
      return unless str.match?(REGIONAL_INDICATOR)

      lone = (graphemes || str.each_grapheme_cluster).find { |g| g.scan(REGIONAL_INDICATOR).size == 1 }
      return unless lone

      raise ArgumentError, "#{name} contains #{egc_label(lone)}, a lone regional indicator: notcurses counts it as " \
                           "1 column wide, the terminals draw it 2 columns wide, and the text after it shifts (two indicators " \
                           "make a flag)"
    end

    # Viramas that join the next consonant into a conjunct (Indic_Conjunct_Break=Linker of Unicode 17): Devanagari,
    # Bengali, Gujarati, Oriya, Telugu, Malayalam, Burmese, Khmer, Tai Tham, Balinese, Sundanese, Javanese, Meetei
    # Mayek, Kharoshthi, Chakma, Tulu-Tigalari, Dives Akuru, Zanabazar, Soyombo, Kawi. Kitty 0.51 draws the conjunct 1
    # column wide, while notcurses 3.0.18 and Ghostty 1.4 make it 2 columns wide (ICH-590).
    CONJUNCT_LINKERS = [0x094D, 0x09CD, 0x0ACD, 0x0B4D, 0x0C4D, 0x0D4D, 0x1039, 0x17D2, 0x1A60, 0x1B44, 0x1BAB, 0xA9C0,
      0xAAF6, 0x10A3F, 0x11133, 0x113D0, 0x1193E, 0x11A47, 0x11A99, 0x11F42].pack("U*").freeze
    # Searches the bytes: a text without the bytes with which the viramas start (0xE0, 0xE1, 0xEA, 0xF0), like ASCII and
    # CJK, takes 3-5 ms per 6 MB; an Indic, Thai or emoji text without viramas pays for the search at each character (6
    # MB in 94-219 ms, 2026-12-08).
    # frozen: Regexp.union, unlike a literal, does not return a frozen Regexp, and a non-main Ractor could not read it
    CONJUNCT_LINKER_BYTES = Regexp.union(CONJUNCT_LINKERS.chars.map(&:b)).freeze
    CONJUNCT_LINKER = /[#{CONJUNCT_LINKERS}](?![\u200C\u200D])/

    # The text with U+200C (ZWNJ) after each virama of {CONJUNCT_LINKERS} that
    # is not already followed by U+200C or U+200D.
    # @api private
    # @param str [String] valid UTF-8 text
    # @return [String] a new String
    def break_conjuncts(str)
      return str.dup unless str.b.match?(CONJUNCT_LINKER_BYTES)

      str.gsub(CONJUNCT_LINKER, "\\0\u200C")
    end

    # --- from C to Ruby ---

    # String returned by a :string of FFI (BINARY copy), in UTF-8.
    # @param str [String, nil] string returned by FFI
    # @return [String, nil]
    def utf8(str)
      str&.force_encoding(Encoding::UTF_8)
    end

    # Reads a char* allocated by the C code (ALLOC memory), frees it with {free}
    # and returns the UTF-8 String. NULL becomes nil.
    # @param ptr [::FFI::Pointer, nil] pointer to a char* allocated by the C
    #   code
    # @return [String, nil] valid UTF-8: the bytes that are not valid UTF-8
    #   become U+FFFD
    def take_string(ptr)
      return nil if ptr.nil? || ptr.null?

      begin
        ptr.read_string.force_encoding(Encoding::UTF_8).scrub
      ensure
        free(ptr)
      end
    end

    # Frees ALLOC memory of the C code of notcurses with +ncpalette_free+, which
    # is only a free(p) inside libnotcurses-core: it uses the allocator of
    # notcurses even with LD_PRELOAD (ICH-449). Since the fix of ICH-483
    # FFI.free is ncpalette_free too (the reason is in the comment of free in
    # ffi/functions.rb).
    # @param ptr [::FFI::Pointer] non-NULL pointer allocated by the C code
    # @return [void]
    def free(ptr) = FFI.ncpalette_free(FFI::NcPalette.new(ptr))

    # @param rc [Integer] code returned by the C function
    # @param error [Class] exception to raise
    # @param what [String] name of the C function, for the error message
    # @return [Integer] rc
    # @raise [error] if rc < 0
    def check!(rc, error, what)
      raise error, "#{what} failed (#{rc})" if rc.negative?

      rc
    end

    # @param ptr [::FFI::Pointer, nil] pointer returned by the C function
    # @param error [Class] exception to raise
    # @param what [String] name of the C function, for the error message
    # @return [::FFI::Pointer] ptr
    # @raise [error] if ptr is nil or NULL
    # @raise [TypeError] if ptr is neither nil nor a ::FFI::Pointer
    def check_ptr!(ptr, error, what)
      # NilClass === and ::FFI::Pointer === do not call nil? or null? of the argument (ICH-789)
      raise error, "#{what} returned NULL" if NilClass === ptr
      raise TypeError, "#{what}: #{class_name(ptr)} is not a ::FFI::Pointer" unless ::FFI::Pointer === ptr
      raise error, "#{what} returned NULL" if ::FFI::Pointer.instance_method(:null?).bind_call(ptr)

      ptr
    end

    # Bit of a flag if the boolean option is on: the bits are combined with +|+.
    # @param value [Object] boolean option
    # @param bit [Integer] bit to turn on
    # @param name [String] name used in the error message
    # @return [Integer] bit or 0
    # @raise [TypeError] if value is not true or false
    def flag(value, bit, name) = bool!(value, name) ? bit : 0

    # --- symbols <-> C constants ---

    # Text of an argument for an error message, without calling its methods: a
    # String (also a subclass) shows the original bytes with the bound
    # String#inspect; the core values use inspect; any other object shows its
    # class (ICH-773, ICH-780, ICH-789).
    # @param value [BasicObject] value to show
    # @return [String]
    def shown(value)
      # no method of value: String#inspect of the core for each String (also one with an inspect of its own), inspect
      # for the core values that cannot have one of their own, the class for any other object (ICH-773)
      case value
      when String then String.instance_method(:inspect).bind_call(value) # at each call, for the Ractors (ICH-780)
      when Symbol, Integer, Float, NilClass, TrueClass, FalseClass then value.inspect
      else "#<#{class_name(value)}>"
      end
    end

    # Symbol of the table, or one of the integer C constants of the table.
    # @param table [Hash{Symbol => Integer}] table of symbols and C constants
    # @param value [Symbol, Integer] symbol or C constant
    # @param name [String] name used in the error message
    # @return [Integer] C value
    # @raise [ArgumentError] if value is neither a key nor a value of table
    def enum_value(table, value, name)
      return value if Integer === value && table.value?(value)
      # only a Symbol reaches the table: for any other object the lookup would call its hash and eql? (ICH-773). The
      # values are Integer, so nil only means "missing key".
      found = table[value] if Symbol === value
      return found if found

      raise ArgumentError, "#{name} = #{shown(value)} is not valid: use one of #{table.keys.map(&:inspect).join(", ")}"
    end

    # @param table [Hash{Symbol => Integer}] table of symbols and C constants
    # @param value [Integer] C constant
    # @return [Symbol, Integer] symbol of the C value (the value itself if unknown)
    def enum_symbol(table, value)
      table.key(value) || value
    end

    # Alpha as a symbol (:opaque, :blend, :transparent, :highcontrast) or as an
    # NCALPHA_* constant.
    # @param alpha [Symbol, Integer] symbol or NCALPHA_* constant
    # @return [Integer]
    # @raise [ArgumentError] if alpha is not valid
    def alpha_value(alpha) = enum_value(ALPHAS, alpha, "alpha")

    # @param value [Integer] NCALPHA_* constant
    # @return [Symbol]
    def alpha_symbol(value) = enum_symbol(ALPHAS, value)

    # @param align [Symbol, Integer] symbol or NCALIGN_* constant
    # @return [Integer]
    # @raise [ArgumentError] if align is not valid
    def align_value(align) = enum_value(ALIGNS, align, "align")

    # Valid bits of a channel: the bits 0x87000000 are service bits (with all
    # four on, the rasterizer does not emit the background) and some C setters
    # copy them where they must not: the wrapper never passes them to the C
    # code.
    CHANNEL_MASK = 0x78ff_ffff
    CHANNELS_MASK = (CHANNEL_MASK << 32) | CHANNEL_MASK

    # uint64_t value of a channels parameter: {Channels} or Integer, without the
    # service bits.
    # @param value [Channels, Integer] channels
    # @param name [String] name used in the error message
    # @return [Integer]
    # @raise [TypeError] if value is neither Channels nor Integer
    # @raise [ArgumentError] if an Integer value is outside uint64_t
    def channels_value(value, name = "channels")
      case value
      when Channels then uint64!(own_value(Channels, value), name) & CHANNELS_MASK
      when Integer then uint64!(value, name) & CHANNELS_MASK
      else raise TypeError, "#{name} must be Notcurses::Channels or Integer, not #{class_name(value)}"
      end
    end

    # Value of a {Channels}, {Channel} or {Pixel} read with the reader of klass,
    # not with that of value: a subclass can redefine value, and the caller may
    # have already read a pointer. The UnboundMethod is looked up at each call:
    # in a constant, a non-main Ractor could not read it. A subclass that skips
    # initialize can put any object in @value: the caller validates it
    # (ICH-780).
    # @param klass [Class] Channels, Channel or Pixel
    # @param value [Object] instance of klass
    # @return [Object] the value read, to validate
    # @raise [TypeError] if value is not an instance of klass
    def own_value(klass, value) = klass.instance_method(:value).bind_call(value)

    # Like {channels_value}, for the write colors of a plane: notcurses does not
    # allow alpha :highcontrast for the background (+ncplane_set_channels+).
    # @param value [Channels, Integer] channels
    # @param name [String] name used in the error message
    # @return [Integer]
    # @raise [TypeError] if value is neither Channels nor Integer
    # @raise [ArgumentError] if an Integer value is outside uint64_t or the
    #   background has alpha :highcontrast
    def plane_channels_value(value, name = "channels")
      channels = channels_value(value, name)
      raise ArgumentError, "#{name}: alpha :highcontrast is not allowed for the background" if Channels.new(value: channels).bg_alpha == :highcontrast

      channels
    end

    # uint32_t value of a channel parameter: {Channel} or Integer, without the
    # service bits.
    # @param value [Channel, Integer] channel
    # @param name [String] name used in the error message
    # @return [Integer]
    # @raise [TypeError] if value is neither Channel nor Integer
    # @raise [ArgumentError] if an Integer value is outside uint32_t
    def channel_value(value, name = "channel")
      case value
      when Channel then uint32!(own_value(Channel, value), name) & CHANNEL_MASK
      when Integer then uint32!(value, name) & CHANNEL_MASK
      else raise TypeError, "#{name} must be Notcurses::Channel or Integer, not #{class_name(value)}"
      end
    end

    # Alignment used to compute a position: it rejects :unaligned, for which
    # notcurses_align returns -INT_MAX.
    # @param align [Symbol, Integer] symbol or NCALIGN_* constant
    # @return [Integer]
    # @raise [ArgumentError] if align is not valid
    def placement_align_value(align)
      value = align_value(align)
      raise ArgumentError, "align = :unaligned is not allowed: use :left, :center, :right, :top or :bottom" if value == FFI::NCALIGN_UNALIGNED

      value
    end

    # @param blitter [Symbol, Integer] symbol or NCBLIT_* constant
    # @return [Integer]
    # @raise [ArgumentError] if blitter is not valid
    def blitter_value(blitter) = enum_value(BLITTERS, blitter, "blitter")

    # @param blitter [Symbol, Integer] symbol or NCBLIT_* constant of {IMAGE_BLITTERS}
    # @return [Integer]
    # @raise [ArgumentError] if blitter is not valid or is :four_by_one or :eight_by_one
    def image_blitter_value(blitter) = enum_value(IMAGE_BLITTERS, blitter, "blitter")

    # @param scale [Symbol, Integer] symbol or NCSCALE_* constant
    # @return [Integer]
    # @raise [ArgumentError] if scale is not valid
    def scale_value(scale) = enum_value(SCALES, scale, "scale")

    # Styles as an Integer mask (0..0xffff), a symbol or an Array of symbols.
    # @param styles [Integer, Symbol, Array<Symbol>] styles
    # @return [Integer]
    # @raise [ArgumentError] if a style is not valid
    def styles_value(styles)
      case styles
      when Integer then uint16!(styles, "styles")
      when Symbol then enum_value(STYLES, styles, "styles")
      # the copy made by the core and class_name: reduce or class of a user argument are user code (ICH-789)
      when Array then Array.new(styles).reduce(0) { |mask, s| mask | enum_value(STYLES, s, "styles") }
      else raise TypeError, "styles must be Integer, Symbol or Array of Symbol, not #{class_name(styles)}"
      end
    end

    # Styles of several arguments (on_styles(*styles), off_styles(*styles)) in a
    # single mask.
    # @param list [Array<Integer, Symbol, Array<Symbol>>] styles
    # @return [Integer]
    # @raise [TypeError, ArgumentError] if list is not an Array or a style is
    #   not valid
    def styles_mask(list) = array!(list, "styles").reduce(0) { |mask, s| mask | styles_value(s) }

    # @param mask [Integer] mask of styles
    # @return [Array<Symbol>] styles that are on in the mask
    def styles_symbols(mask)
      STYLES.select { |_sym, bit| (mask & bit) != 0 }.keys
    end

    # --- callback ---

    # Runs the block of a callback called by the C code. A Ruby exception must
    # not cross the C frames: it is saved in box (only the first one) and the C
    # code receives fallback. The wrapper raises it again with {reraise!} after
    # the return to Ruby. break, return and throw, which are not exceptions,
    # stop here too: box receives a LocalJumpError. Thread#kill instead goes
    # through (this is how FdPlane and Subprocess stop the reading thread). The
    # block runs in a blocking context ({Guard.blocking}): under a Fiber
    # scheduler the callback is not suspended in the middle of the C call.
    # @param box [Array<Exception>] container of the first exception
    # @param fallback [Object] value returned to the C code if the block raises
    # @return [Object] the value of the block, or fallback if it raises
    def guard(box, fallback)
      state = :running
      result = Guard.blocking { yield }
      state = :done
      result
    rescue Exception => e # rubocop:disable Lint/RescueException
      state = :raised
      box << e if box.empty?
      fallback
    ensure
      if state == :running && Thread.current.status != "aborting"
        box << LocalJumpError.new("break, return or throw cannot leave a callback called by notcurses") if box.empty?
        return fallback # rubocop:disable Lint/EnsureReturn
      end
    end

    # Runs the block in a blocking context, where sleep and I/O do not go
    # through the Fiber scheduler (ICH-604). A callback called by notcurses runs
    # inside a C call: if it is suspended, another Fiber can re-enter notcurses,
    # and the stack of the ffi frames, which holds the exception of the
    # callback, is per thread and not per Fiber (ffi 1.17.4,
    # ext/ffi_c/Thread.c:57-91, Function.c:613-616 and 1017). On Ruby 4.0 the
    # Fiber is suspended even without I/O: after a signal the blocking points
    # call the yield hook of the scheduler (thread.c:207-235). Without a
    # scheduler for the current Fiber (no scheduler, or a Fiber that is already
    # blocking) it only runs the block: Fiber.current.blocking? is not enough,
    # because it is false in every Fiber.new even without a scheduler. On Ruby
    # 3.1, without Fiber.blocking, it uses a new blocking Fiber: inside the
    # block Fiber.current and the Fiber-local values change, and a throw becomes
    # UncaughtThrowError.
    # @return [Object] the value of the block
    def blocking(&block)
      return yield unless Fiber.current_scheduler
      return Fiber.blocking(&block) if Fiber.respond_to?(:blocking)

      Fiber.new(blocking: true, &block).resume
    end

    # Raises again the first exception saved by {guard} and empties box.
    # @param box [Array<Exception>] container filled by {guard}
    # @return [nil] if box is empty
    # @raise [Exception] the first saved exception
    def reraise!(box)
      return if box.empty?

      error = box.first
      box.clear
      raise error
    end

    # Runs the steps in order: each step runs even if an earlier one raises (any
    # exception, also Interrupt) or exits with throw, because the remaining
    # steps run in an ensure. The first exit wins: the first exception, even if
    # later steps exit with throw; without earlier exceptions, the first throw,
    # and the exceptions and the throws of the remaining steps are lost. During
    # a Thread#kill the remaining steps run, then the thread stops (unless a
    # remaining step in turn exits with throw). The close of the Notcurses::UI
    # components (ICH-459) and Plane#resize_marginalized (ICH-760) use it.
    # @param steps [Array<#call>] the steps
    # @return [nil]
    # @raise [Exception] the first exception of the steps
    def run_steps(*steps)
      error = nil
      started = 0
      finished = false
      begin
        steps.each do |step|
          started += 1
          step.call
        rescue Exception => e # rubocop:disable Lint/RescueException
          error ||= e
        end
        finished = true
      ensure
        unless finished # a step exited with throw (or a Thread#kill): the remaining steps run anyway
          steps.drop(started).each { |step| run_step_after_exit(step) }
          raise error if error && Thread.current.status != "aborting" # the first exception beats the throw; never stops a kill
        end
      end
      raise error if error
    end

    # Runs a remaining step of {run_steps} after a non-local exit: its exception
    # or its throw does not replace the first exit. During a Thread#kill it
    # holds nothing back, like {guard}.
    # @param step [#call] the step
    # @return [nil]
    def run_step_after_exit(step)
      step.call
      nil
    rescue Exception # rubocop:disable Lint/RescueException
      nil # the first exit wins
    ensure
      return nil unless Thread.current.status == "aborting" # rubocop:disable Lint/EnsureReturn -- stops a throw from step
    end

    # Internal thread of the init of {Context} and {Direct}: it calls the C
    # function and, if the caller does not adopt the context, runs the rollback.
    # The thread is the only owner of the rollback: a second Ctrl-C or a
    # Thread#kill of the caller does not skip it (ICH-226). The caller pushes
    # true into go to start the init (false: it gives up before the init), then
    # true if it adopts the pointer read from ready. The thread defers the
    # interrupts for its whole life: the rollback finishes even at the exit of
    # the process. An error of the rollback is discarded (ICH-577): the join of
    # the caller would raise it instead of the exception for which the caller
    # gave up. At the end the thread closes the terminal saved in
    # {PendingInit#tty}.
    # @param go [Thread::Queue] the decisions of the caller
    # @param ready [Thread::Queue] the pointer, or the exception of the C call
    # @param start [Proc] the C call of the init
    # @param undo [Proc] the rollback: it receives the pointer, or nil if the
    #   init has not started
    # @return [PendingInit] the init in progress, with the thread
    def init_thread(go, ready, start, undo)
      pending = PendingInit.new
      pending.thread = Thread.new do # rubocop:disable ThreadSafety/NewThread -- the thread owns the rollback
        Thread.current.report_on_exception = false
        Thread.handle_interrupt(Object => :never) do
          ptr = nil
          if go.pop
            ptr = ::FFI::Pointer::NULL
            begin
              ready << (ptr = start.call)
            rescue Exception => e # rubocop:disable Lint/RescueException
              ready << e
            end
            next if go.pop
          end
          begin
            undo.call(ptr)
          rescue Exception # rubocop:disable Lint/RescueException
            nil # the ensure of undo takes care of the registry, the FILE* and TERM anyway
          end
        ensure
          close_init_tty(pending.tty)
        end
      end
      pending
    end

    # Seconds that {Context.new} and {Direct.new}, interrupted by a signal, give
    # the terminal to answer the queries of the init (ICH-576).
    INIT_GRACE = 2

    # An init of {Context} or {Direct} in progress (ICH-576): the thread of
    # {init_thread}, the deadline of the wait (Float of the monotonic clock, nil
    # until a caller gives up because of a signal or the process exits) and the
    # terminal of {save_init_tty}. With a terminal that never answers the init
    # stays in the C code forever (+pthread_cond_wait+ without a timeout,
    # in.c:2924-2925), and no signal wakes it up.
    PendingInit = Struct.new(:thread, :deadline, :tty)

    # Monotonic clock, in seconds.
    # @return [Float]
    def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    # dup2 of the libc: a -1 becomes SystemCallError. The target fd loses its
    # close_on_exec.
    # @param from [Integer] the fd to copy
    # @param to [Integer] the fd that becomes a copy of from
    # @return [void]
    # @raise [SystemCallError] if dup2 fails
    def dup2!(from, to)
      raise SystemCallError.new("dup2", ::FFI.errno) if FFI.dup2(from, to) == -1
    end

    # Saves, before the init, the terminal state that the C code changes while
    # it waits for the replies to the queries: the termios (+cbreak_mode+,
    # termdesc.c:1371-1381) and the flags of fd 0 (O_NONBLOCK, in.c:1973). The
    # terminal is that of the C code (+get_tty_fd+, fd.c:455-485): the output if
    # it is a tty, otherwise /dev/tty. With a FILE* passed as output the fd is
    # not known, and /dev/tty is used.
    # @param output [String, ::FFI::Pointer, nil] the output of the init
    # @param seq [String] the sequences that undo those sent by the init (pop of
    #   the kitty keyboard, exit from the alternate screen)
    # @return [Array(IO, FFI::Termios, Integer, String), nil] nil without a tty:
    #   in that case the C code does not query the terminal and does not wait
    def save_init_tty(output, seq)
      io = IO.for_fd(1, autoclose: false) if output.nil?
      io = File.open(output, File::RDWR | File::NOCTTY | File::NONBLOCK) if output.is_a?(String) && File.chardev?(output)
      unless io&.tty?
        close_init_tty([io])
        io = File.open("/dev/tty", File::RDWR | File::NOCTTY | File::NONBLOCK)
      end
      termios = FFI::Termios.new
      if FFI.tcgetattr(io.fileno, termios).negative?
        close_init_tty([io])
        return
      end

      [io, termios, fd0_fcntl(Fcntl::F_GETFL), seq]
    rescue SystemCallError, IOError
      close_init_tty([io])
      nil
    end

    # fcntl on fd 0 of the process, even if +$stdin+ has been reassigned.
    # @param cmd [Integer] F_GETFL or F_SETFL
    # @param arg [Integer] the flags of F_SETFL
    # @return [Integer, nil] the result, nil if fd 0 is closed
    def fd0_fcntl(cmd, arg = 0)
      IO.for_fd(0, autoclose: false).fcntl(cmd, arg)
    rescue SystemCallError, IOError
      nil
    end

    # Path to reopen the terminal of the fd with a new open (ICH-610). notcurses
    # sets O_NONBLOCK on fd 0 (in.c:1973), and in a terminal fd 1 shares the
    # open file description of fd 0 (same open), and so also the flag: the stdio
    # writes of Direct get EAGAIN instead of waiting (termdesc.h:258-284). A new
    # open has an open file description of its own, which is blocking; the tty
    # of notcurses is a dup of it too (fd.c:455-485). The path /proc/self/fd/N
    # (Linux) reopens the same terminal.
    # @param fd [Integer] the fd to reopen
    # @return [String, nil] nil if the fd is not a writable terminal, if /proc
    #   is missing (macOS) or if the fd points to /dev/tty or to the master of a
    #   pty (/dev/ptmx: a new open would give another pty)
    def tty_reopen_path(fd)
      io = IO.for_fd(fd, autoclose: false)
      return unless io.tty? && (io.fcntl(Fcntl::F_GETFL) & Fcntl::O_ACCMODE) != Fcntl::O_RDONLY

      path = "/proc/self/fd/#{fd}"
      target = File.readlink(path)
      path unless target == "/dev/tty" || target.end_with?("/ptmx")
    rescue SystemCallError, IOError
      nil
    end

    # @param fd [Integer]
    # @return [Boolean, nil] the O_NONBLOCK flag of the fd; nil if the fd is
    #   closed
    def nonblock?(fd)
      IO.for_fd(fd, autoclose: false).nonblock?
    rescue SystemCallError, IOError
      nil
    end

    # Turns off O_NONBLOCK of the fd if the init turned it on (fallback of
    # ICH-610, when the terminal cannot be reopened with {tty_reopen_path}). The
    # flag belongs to the open file description: it is also turned off on fd 0,
    # which shares it, and the stop of notcurses puts back the one from before
    # the init (in.c:2663). The input thread of notcurses reads fd 0 only once
    # after each poll that reports data (in.c:2179, 2556-2568): a blocking fd 0
    # does not stop it.
    # @param fd [Integer]
    # @param before [Boolean, nil] the flag before the init ({nonblock?})
    # @return [Boolean] true if the flag was on and has been turned off
    def undo_nonblock(fd, before)
      return false unless before == false && nonblock?(fd)

      IO.for_fd(fd, autoclose: false).nonblock = false
      true
    rescue SystemCallError, IOError
      false
    end

    # Restores the terminal saved by {save_init_tty}, like the error path of the
    # init in the C code (termdesc.c:1538-1552): first the sequences, then the
    # termios; then the flags of fd 0.
    # @param tty [Array, nil] the value of {save_init_tty}
    # @return [void]
    def restore_init_tty(tty)
      return unless tty

      io, termios, stdin_flags, seq = tty
      io.write_nonblock(seq, exception: false) unless seq.empty?
      FFI.tcsetattr(io.fileno, FFI::TCSANOW, termios)
      fd0_fcntl(Fcntl::F_SETFL, stdin_flags) if stdin_flags
    end

    # Closes the IO of {save_init_tty}, but not the one of fd 1 borrowed with
    # autoclose: false (ICH-628): Ruby does not close fds 0-2, and on Ruby
    # 3.1-3.4 IO#close would notify the other threads that use the same fd
    # number, whose operation (for example a $stdout.write) raises IOError. The
    # GC of that IO does not notify anyone.
    # @param tty [Array, nil] the value of {save_init_tty}
    # @return [void]
    def close_init_tty(tty)
      io = tty&.first
      io.close if io&.autoclose?
    rescue IOError
      nil
    end

    # Waits for the rollback of the init thread, after the caller of new has
    # given up the init. After a signal (SignalException: SIGTERM, Ctrl-C) or an
    # exit (SystemExit, also from a +trap+ handler of the signal) it waits at
    # most until the deadline of INIT_GRACE seconds (ICH-576): with a terminal
    # that never answers the init does not return. With the other exceptions
    # (error is nil for Thread#kill) it waits without a limit (ICH-226).
    # @param pending [PendingInit, nil] the init in progress
    # @param error [Exception, nil] the exception for which the caller gives up
    # @return [void]
    def await_init(pending, error)
      return unless pending
      return pending.thread.join unless error.is_a?(SignalException) || error.is_a?(SystemExit)

      pending.deadline ||= monotonic + INIT_GRACE
      pending.thread.join([pending.deadline - monotonic, 0].max)
    end

    # Called from the +at_exit+ hook: if the process exits with an init stuck in
    # the C code, Ruby would wait forever for the init thread
    # (+rb_thread_terminate_all+, after the hooks). A watchdog thread waits for
    # the init until the deadline, and up to one second more for the +at_exit+
    # hooks that still have to run; then it restores the terminal
    # ({restore_init_tty}) and ends the process as Ruby would do with error
    # ({force_exit}). The thread is created with the interrupts deferred: the
    # kill at exit does not stop it.
    # @param pending [PendingInit, nil] the init in progress
    # @param error [Exception, nil] the exception of the exit (+$!+)
    # @return [void]
    def watch_init(pending, error)
      return unless pending&.thread&.alive?

      pending.deadline ||= monotonic + INIT_GRACE
      Thread.handle_interrupt(Object => :never) do
        Thread.new do # rubocop:disable ThreadSafety/NewThread -- it must survive the kill at exit
          Thread.current.report_on_exception = false
          init = pending.thread
          # Thread.main is no longer alive when Ruby, after the end of the hooks, waits for the other threads
          until !init.alive? || (monotonic > pending.deadline && (!Thread.main.alive? || monotonic > pending.deadline + 1))
            init.join(0.05)
          end
          next unless init.alive?

          begin
            restore_init_tty(pending.tty)
          rescue Exception # rubocop:disable Lint/RescueException
            nil
          end
          force_exit(error)
        end
      end
    end

    # Ends the process without waiting for the other threads, with the outcome
    # that Ruby would give at exit for error: death by the signal of a
    # SignalException (with the backtrace of Interrupt on stderr, like Ruby),
    # the status of a SystemExit, 0 without an error, 1 with the message for the
    # other exceptions. It skips the finalizers and the +atexit+ functions of C.
    # @param error [Exception, nil] the exception of the exit
    # @return [void] does not return
    def force_exit(error)
      [$stdout, $stderr].each do |io|
        io.flush
      rescue IOError, SystemCallError
        nil
      end
      case error
      when nil then Process.exit!(0)
      when SystemExit then Process.exit!(error.status)
      when SignalException
        warn error.full_message(highlight: false) if error.is_a?(Interrupt)
        Signal.trap(error.signo, "SYSTEM_DEFAULT")
        Process.kill(error.signo, Process.pid)
        sleep 1 # a signal whose default does not end the process
        Process.exit!(128 + error.signo)
      else
        warn error.full_message(highlight: false)
        Process.exit!(1)
      end
    end

    # Optional block of the methods that create resources: without a block it
    # returns the resource, with a block it passes the resource to the block and
    # closes it at the end.
    # @param resource [#close] resource to pass to the block
    # @return [Object] the resource, or the value of the block
    def with_resource(resource)
      return resource unless block_given?

      begin
        yield resource
      ensure
        resource.close
      end
    end

    # Creates a resource with a blocking C call (+blocking: true+) and wraps it
    # with the asynchronous exceptions deferred (ICH-474): a Thread#raise, a
    # Timeout or a Thread#kill arrives when the resource is already assigned,
    # and the ensure closes it. During the call Ruby wakes up the C code anyway
    # (+open+ of a FIFO without a writer exits with EINTR). On Ruby 3.1, 3.2 and
    # 3.3 the Interrupt of a signal cannot be deferred and can still lose the
    # resource. A window also remains after the handover: an exception that
    # arrives on return from this method (or from the caller), with the resource
    # already passed to the caller, leaves the resource without an owner. With
    # user it behaves like {with_resource}.
    # @param user [Proc, nil] the block of the caller
    # @yieldreturn [#close] the created resource
    # @return [Object] the resource, or the value of user
    def create_resource(user = nil)
      resource = nil
      keep = false
      begin
        Thread.handle_interrupt(Object => :never) { resource = yield }
      ensure
        # delivery point after the C call: in a thread with :on_blocking (FdPlane) the kill of close would arrive only
        # at the next wait
        sleep 0 if Thread.pending_interrupt?
      end
      return user.call(resource) if user

      keep = true
      resource
    ensure
      resource&.close unless keep
    end
  end
end
