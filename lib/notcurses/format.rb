# frozen_string_literal: true

module Notcurses
  class << self
    # Number with the prefix of the metric system (+ncnmetric+): 1500 → "1.50K",
    # 0.002 (2 with decimal: 1000) → "2.00m". The micro prefix is "u" until the
    # process has created a UTF-8 context, then "µ".
    #
    # @param value [Integer] value, 0..2**64-1, already multiplied by decimal
    # @param decimal [Integer] scale factor of value (1 = none; 1000 = three
    #   decimal digits), 1..(2**64-1)/10
    # @param base [Integer] 1000 (K, M, G, ...) or 1024
    # @param omit_decimal [Boolean] true = no decimal part when it is zero
    # @param suffix [String, nil] an ASCII character to add after the prefix
    #   (for example "i" for KiB), only if there is a prefix
    # @return [String]
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ArgumentError] if 0 < value < decimal and value * base**k exceeds
    #   2**64-1 before it reaches decimal (possible only with decimal above
    #   (2**64-1)/base). notcurses 3.0.18 bug: +ncnmetric+ does not check for
    #   the overflow and would return wrong digits and a wrong prefix
    # @raise [Error] if the formatting fails
    def metric(value, decimal: 1, base: 1000, omit_decimal: false, suffix: nil)
      Util.uint64!(value, "value")
      Util.integer!(decimal, "decimal", 1..(Util::UINT64.max / 10))
      # with other bases the prefixes run out before the values and the C code writes a NUL. Integer/Float === before
      # the comparison: base == 1000, to_i and to_int (ruby-ffi calls it in the conversion to :uintmax_t) would be user
      # code, and an invalid base would reach ncnmetric (ICH-789)
      valid = (Integer === base || Float === base) && (base == 1000 || base == 1024)
      raise ArgumentError, "base = #{Util.shown(base)} is not valid: use 1000 or 1024" unless valid

      # 1000.0 and 1024.0 pass the check above: the C function receives the integer base
      base = base.to_i
      check_metric_overflow!(value, decimal, base)

      omit = Util.c_bool(omit_decimal, "omit_decimal")
      uprefix = 0
      unless NilClass === suffix
        text = Util.string!(suffix, "suffix")
        raise ArgumentError, "suffix must be a printable ASCII character" unless text.match?(/\A[[:print:]]\z/) && text.ascii_only?

        uprefix = text.ord
      end
      # 64 bytes with s = 63: ncnmetric can write one byte past s
      buf = ::FFI::MemoryPointer.new(:char, 64)
      metric_result(FFI.ncnmetric(value, 63, decimal, buf, omit, base, uprefix), "ncnmetric")
    end

    # Metric prefix in base 1000, at most +FFI::NCPREFIXCOLUMNS+ columns
    # (+ncqprefix+).
    #
    # @param value [Integer] 0..2**64-1
    # @param decimal [Integer] as in {.metric}
    # @param omit_decimal [Boolean] as in {.metric}
    # @return [String]
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ArgumentError] if the value/decimal pair overflows in base 1000
    #   (notcurses 3.0.18 bug, as in {.metric})
    # @raise [Error] if the formatting fails
    def si_prefix(value, decimal: 1, omit_decimal: false)
      buf = prefix_buffer(value, decimal, 1000)
      metric_result(FFI.ncqprefix(value, decimal, buf, Util.c_bool(omit_decimal, "omit_decimal")), "ncqprefix")
    end

    # Prefix in base 1024 without "i", at most +FFI::NCIPREFIXCOLUMNS+ columns
    # (+nciprefix+): 1536 → "1.50K".
    #
    # @param value [Integer] 0..2**64-1
    # @param decimal [Integer] as in {.metric}
    # @param omit_decimal [Boolean] as in {.metric}
    # @return [String]
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ArgumentError] if the value/decimal pair overflows in base 1024
    #   (notcurses 3.0.18 bug, as in {.metric})
    # @raise [Error] if the formatting fails
    def binary_prefix(value, decimal: 1, omit_decimal: false)
      buf = prefix_buffer(value, decimal, 1024)
      metric_result(FFI.nciprefix(value, decimal, buf, Util.c_bool(omit_decimal, "omit_decimal")), "nciprefix")
    end

    # Prefix in base 1024 with "i", at most +FFI::NCBPREFIXCOLUMNS+ columns
    # (+ncbprefix+): 1024 → "1.00Ki".
    #
    # @param value [Integer] 0..2**64-1
    # @param decimal [Integer] as in {.metric}
    # @param omit_decimal [Boolean] as in {.metric}
    # @return [String]
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ArgumentError] if the value/decimal pair overflows in base 1024
    #   (notcurses 3.0.18 bug, as in {.metric})
    # @raise [Error] if the formatting fails
    def byte_prefix(value, decimal: 1, omit_decimal: false)
      buf = prefix_buffer(value, decimal, 1024)
      metric_result(FFI.ncbprefix(value, decimal, buf, Util.c_bool(omit_decimal, "omit_decimal")), "ncbprefix")
    end

    # Blitter from its C name (+notcurses_lex_blitter+), case-insensitive:
    # "ascii", "half", "quad", "sex", "oct", "braille", "pixel", "fourstep",
    # "eightstep", "default".
    #
    # @param name [String]
    # @return [Symbol] symbol for blitter: (:ascii, :half, :quad, :sextant,
    #   :octant, :braille, :pixel, :four_by_one, :eight_by_one, :default)
    # @raise [TypeError, ArgumentError] if name is not the name of a blitter
    def parse_blitter(name)
      out = ::FFI::MemoryPointer.new(:int)
      rc = FFI.notcurses_lex_blitter(Util.string!(name, "name"), out)
      raise ArgumentError, "unknown blitter #{Util.shown(name)} (notcurses_lex_blitter)" if rc.negative?

      Util.enum_symbol(Util::BLITTERS, out.read_int)
    end

    # C name of a blitter (+notcurses_str_blitter+).
    #
    # @param blitter [Symbol, Integer] symbol for blitter: or NCBLIT_* constant
    # @return [String]
    # @raise [ArgumentError] if blitter is not valid
    def blitter_name(blitter)
      name = FFI.notcurses_str_blitter(Util.blitter_value(blitter))
      raise ArgumentError, "blitter #{Util.shown(blitter)} has no name (notcurses_str_blitter)" if name.nil?

      Util.utf8(name)
    end

    # Scaling mode from its C name (+notcurses_lex_scalemode+),
    # case-insensitive: "none", "scale", "stretch", "hires", "scalehi"
    # ("inflate", mentioned by the header, is not accepted).
    #
    # @param name [String]
    # @return [Symbol] :none, :scale, :stretch, :none_hires, :scale_hires
    # @raise [TypeError, ArgumentError] if name is not the name of a scaling
    #   mode
    def parse_scale(name)
      out = ::FFI::MemoryPointer.new(:int)
      rc = FFI.notcurses_lex_scalemode(Util.string!(name, "name"), out)
      raise ArgumentError, "unknown scaling mode #{Util.shown(name)} (notcurses_lex_scalemode)" if rc.negative?

      Util.enum_symbol(Util::SCALES, out.read_int)
    end

    # C name of a scaling mode (+notcurses_str_scalemode+).
    #
    # @param scale [Symbol, Integer] symbol for scale: or NCSCALE_* constant
    # @return [String]
    # @raise [ArgumentError] if scale is not valid
    def scale_name(scale)
      name = FFI.notcurses_str_scalemode(Util.scale_value(scale))
      raise ArgumentError, "scaling mode #{Util.shown(scale)} has no name (notcurses_str_scalemode)" if name.nil?

      Util.utf8(name)
    end

    # Converts UCS-32 codepoints to UTF-8 (+notcurses_ucs32_to_utf8+). In Ruby
    # +codepoints.pack('U*')+ does the same.
    #
    # @param codepoints [Array<Integer>] Unicode codepoints (no surrogates)
    # @return [String] UTF-8 text
    # @raise [TypeError] if codepoints is not an Array of Integer
    # @raise [ArgumentError] if a codepoint is not valid
    def ucs32_to_utf8(codepoints)
      list = Util.array!(codepoints, "codepoints")
      return +"" if list.empty?

      list.each_with_index { |cp, i| Util.integer!(cp, "codepoints[#{i}]", 0..0x10ffff) }
      count = Util.uint!(list.size, "codepoints.size")
      src = ::FFI::MemoryPointer.new(:uint32, count)
      src.write_array_of_uint32(list)
      # 4 bytes per codepoint are always enough: with a small buffer the C function would leak memory
      buflen = 4 * count
      buf = ::FFI::MemoryPointer.new(:uchar, buflen)
      len = FFI.notcurses_ucs32_to_utf8(src, count, buf, buflen)
      raise ArgumentError, "codepoints contains an invalid codepoint (notcurses_ucs32_to_utf8)" if len.negative?

      buf.read_bytes(len).force_encoding(Encoding::UTF_8)
    end

    # Columns that a string takes on the terminal, with the rules of notcurses
    # (+ncstrwidth+): an EGC counts as the width of its first character that has
    # a width; "\t" and "\n" count as 1. The result depends on the locale
    # (LC_CTYPE): before a context is opened, it is that of the process.
    #
    # 3.0.18 bug, worked around: after a ZWJ (U+200D), a Prepend character (such
    # as U+0600, the Arabic number sign) or a leading Hangul jamo (U+1100-115F,
    # U+A960-A97C) +ncstrwidth+ joins the rest of the text to the same EGC and
    # counts it as 0 columns. The wrapper measures the text split after each
    # grapheme cluster with one of these characters, as {Plane#putstr} writes
    # it: "👩‍🚀abc" counts as 5 columns, not 2, and "가나다" with decomposed
    # syllables (the NFD form of the file names of macOS) as 6, not 2. The
    # grapheme clusters are those of Ruby (String#each_grapheme_cluster), which
    # follow the Unicode version of Ruby: for a ZWJ sequence that is not an
    # emoji (for example a Devanagari conjunct), or for a Prepend that Ruby does
    # not know (for example U+0890 on Ruby 3.1), the result can change with the
    # Ruby version, like the write of {Plane#putstr}.
    #
    # A Prepend counts 1 column together with the character that follows it, as
    # Kitty 0.51 draws it; Ghostty draws it in a column of its own (see
    # {Plane#putstr}).
    #
    # An Indic conjunct ("क्ष") counts as 2 columns, as in Ghostty 1.4; Kitty
    # 0.51 draws it 1 column wide (see {break_conjuncts}).
    #
    # @param text [String]
    # @return [Integer] columns, >= 0
    # @raise [TypeError] if text is not a String
    # @raise [ArgumentError] if text is not valid UTF-8, contains NUL or a
    #   character that notcurses rejects (for example a control character)
    def strwidth(text)
      str = Util.string!(text, "text")
      # the original text only for the message: Util.shown shows its bytes without calling its methods (ICH-789)
      Util.segments_width(text, Util.joined_segments(str))
    end

    # The text with U+200C (ZWNJ) after each virama that joins the next
    # consonant into a conjunct ("क्ष" → "क्\u200Cष"), only for writing to Kitty
    # (see below).
    #
    # notcurses 3.0.18 splits a conjunct into two characters, each 1 column
    # wide, and counts it as 2 columns wide, like Ghostty 1.4; Kitty 0.51 draws
    # it 1 column wide, even when the consonant arrives with a later write in
    # the next cell. On Kitty the text after the conjunct shifts one column to
    # the left, and a later write leaves residues. With U+200C after the virama
    # Kitty counts the same columns as notcurses (measured on 2026-12-07 on
    # Devanagari, Bengali, Gujarati, Oriya, Telugu and Malayalam, also with the
    # vowel signs after the consonant). No write method does this by itself: on
    # Kitty, call it on the text to write with {Plane#putstr} and the other text
    # methods, also on a piece that ends with a virama.
    #
    # Only for Kitty, for example with
    # <tt>nc.detected_terminal.start_with?("Kitty")</tt>
    # ({Context#detected_terminal}): on Ghostty 1.4 the method makes the text
    # worse. Ghostty draws a consonant with a spacing vowel sign ("रा", "रि",
    # "री", "रो") 2 columns wide, while notcurses counts it as 1 column wide,
    # also without the method. In a conjunct ("त्रि") the whole cluster counts
    # as 2 and hides the difference; the method splits it ("त्\u200Cरि") and on
    # Ghostty the text after it shifts.
    #
    # Limits (measured on 2026-12-08 on Kitty 0.51.1):
    # - Burmese and Tai Tham: some vowel signs (for example "ကာ", U+102C) are 0
    #   columns wide for Kitty and 1 for notcurses, also without a virama and
    #   without the method: after those syllables the text stays shifted;
    # - a virama already followed by U+200D (the half form) stays as it is: on
    #   Ruby 3.1-3.4 notcurses counts the conjunct as 2 columns wide and Kitty
    #   as 1, on Ruby 4.0 both count it as 1;
    # - on Ruby 3.1-3.4 {Plane#putstr} rejects with ArgumentError the text of
    #   the method for a virama that the Unicode version of Ruby does not know
    #   (U+113D0, Tulu-Tigalari, up to Ruby 3.4; U+11F42, Kawi, on Ruby 3.1):
    #   for Ruby the virama with U+200C is a character 0 columns wide.
    #
    # Visible effects: the virama is visible (there is no ligature of the
    # conjunct); for Burmese, Khmer and the other scripts in which the virama
    # stacks the consonants, a sign appears that is usually not written.
    # {Plane#contents} and {Plane#at} also return the U+200C. A virama already
    # followed by U+200C or by U+200D (the half form) stays as it is. The method
    # is idempotent.
    #
    # The viramas are those of Unicode 17 that Kitty 0.51 joins (InCB=Linker):
    # Devanagari, Bengali, Gujarati, Oriya, Telugu, Malayalam, Burmese, Khmer
    # and 12 other scripts. Gurmukhi, Tamil and Kannada are not needed: Kitty
    # also draws them 2 columns wide.
    #
    # Cost (measured on 2026-12-07 and 2026-12-08, Ruby 4.0.7 and 3.1.7): a
    # short text without viramas 0.3-0.4 µs, with a conjunct 1.5-1.9 µs. On 6
    # MB: ASCII and CJK 3-5 ms, because the text does not have the bytes with
    # which the viramas start; a text with those bytes but without viramas
    # (Devanagari, Thai, emoji) 94-219 ms; Hindi 149-239 ms. Worst case
    # measured: 6 MB of only consonant + virama pairs, 235-471 ms.
    #
    # @param text [String]
    # @return [String] a new UTF-8 String, even if it does not change
    # @raise [TypeError] if text is not a String
    # @raise [ArgumentError] if text is not valid UTF-8 or contains NUL
    def break_conjuncts(text) = Util.break_conjuncts(Util.string!(text, "text"))

    private

    def prefix_buffer(value, decimal, base)
      Util.uint64!(value, "value")
      Util.integer!(decimal, "decimal", 1..(Util::UINT64.max / 10))
      check_metric_overflow!(value, decimal, base)
      ::FFI::MemoryPointer.new(:char, 64)
    end

    # 3.0.18 bug: with 0 < value < decimal ncnmetric multiplies value by base up
    # to decimal without a working overflow check (metric.c:53-59). The loop
    # here repeats that of the C code with Ruby Integers.
    def check_metric_overflow!(value, decimal, base)
      v = value
      v *= base while v.positive? && v < decimal
      return if v <= Util::UINT64.max

      raise ArgumentError,
        "value = #{value}, decimal = #{decimal}: in base #{base} the ncnmetric calculation exceeds 2**64-1 " \
        "(notcurses 3.0.18 bug)"
    end

    def metric_result(str, what)
      raise Error, "#{what} returned NULL" if str.nil?

      Util.utf8(str)
    end
  end
end
