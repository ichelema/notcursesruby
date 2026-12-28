# frozen_string_literal: true

module Notcurses
  # Content of a cell: a grapheme cluster (EGC), the styles and the colors.
  #
  # A Cell is an immutable Ruby value, without C memory, and can be used with
  # any plane. The wrapper copies it into a temporary +nccell+ of the
  # destination plane only during the C call (+nccell_prime+, the call,
  # +nccell_release+). A C +nccell+ must not be kept longer: an EGC of more than
  # 4 bytes lives in the egcpool of the plane that loaded it, and {Plane#erase},
  # the resizes and the destruction of the plane free it (a +nccell+ kept longer
  # would become a use-after-free, or would read the EGC of another cell).
  #
  # {Plane#at}, {Plane#base} and {Context#at} return a Cell.
  #
  # Cell.new checks the EGC with the rules of Ruby (a single grapheme cluster,
  # no control characters). It cannot use those of notcurses: a Cell has no
  # plane, and notcurses splits a grapheme only with a plane (+nccell_load+).
  # notcurses 3.0.18 splits into more than one character some graphemes that are
  # a single one for Ruby, and the writes of those cells ({Plane#putc},
  # {Plane#set_base}; {Plane#polyfill}, {Plane#hline}, {Plane#vline},
  # {Plane#box} and {Plane#gradient} for those 1 column wide) raise CellError
  # with the pieces and with what to use ({Plane#putegc} raises CellError for
  # the first two cases below, ArgumentError for the others, like
  # {Plane#putstr}):
  # - Devanagari conjuncts ("क्ष"): two characters, each 1 column wide;
  #   {Plane#putstr} writes them in two adjacent cells. Only since Unicode 15.1
  #   (Ruby 4.0): before that Ruby splits them too, and Cell.new rejects them.
  #   Kitty 0.51 draws the conjunct 1 column wide, even in two adjacent cells:
  #   on Kitty, write the text returned by {Notcurses.break_conjuncts};
  # - flags ("🇮🇹", two regional indicators): two characters, each 1 column wide;
  #   {Plane#putstr} writes them in two adjacent cells. Ghostty 1.4 and Kitty
  #   0.51 draw the flag 2 columns wide, as notcurses counts it; a terminal that
  #   does not group the graphemes (for example libghostty-vt without mode 2027)
  #   draws each indicator 2 columns wide, and the text after the flag shifts. A
  #   lone regional indicator, which Ghostty and Kitty also draw 2 columns wide,
  #   is rejected by Cell.new and {Plane#putstr};
  # - Hangul syllables written with the L, V and T jamo ("한"): the T jamo is 0
  #   columns wide; the composed form ("한", String#unicode_normalize(:nfc)) can
  #   be written;
  # - keycaps ("1️⃣"): U+20E3 is 0 columns wide, and {Plane#putstr} rejects it
  #   too.
  # Composed Hangul syllables, emoji with ZWJ and combining marks ("é") are
  # written in one cell.
  #
  # Cell.new also accepts a character 0 columns wide on its own (a combining
  # mark, U+200B, the Hangul filler U+3164), but the write methods of {Plane}
  # reject it with ArgumentError: the terminal would not advance, and the text
  # after it would shift.
  #
  # @example
  #   red = Notcurses::Channels.rgb(255, 0, 0, 0, 0, 0)
  #   plane.putc(Notcurses::Cell.new(egc: '★', styles: :bold, channels: red), y: 0, x: 0)
  class Cell
    # @return [String] UTF-8 grapheme cluster ("" for an empty cell)
    attr_reader :egc
    # @return [Array<Symbol>] active styles
    attr_reader :styles
    # @return [Channels] foreground and background colors
    attr_reader :channels
    # @return [Integer] columns taken by the EGC: 2 for a wide glyph, 0 for ""
    #   and for zero-width characters, which {Plane#putc} rejects
    attr_reader :width

    # @param egc [String, Integer] a grapheme cluster ("" = empty cell), or a
    #   Unicode codepoint
    # @param styles [Integer, Symbol, Array<Symbol>] styles
    # @param channels [Channels, Integer] colors (the bits that notcurses uses
    #   internally are set to zero)
    # @raise [TypeError] if an argument does not have the right type
    # @raise [ArgumentError] if egc is not valid UTF-8, contains NUL, more than
    #   one grapheme cluster, a control character or a lone regional indicator
    #   (notcurses counts it as 1 column wide, the terminals draw it 2 columns
    #   wide), or if it takes 16 MiB or more: it does not fit in the egcpool of
    #   any plane
    # @raise [RangeError] if the codepoint is not valid
    def initialize(egc: " ", styles: [], channels: 0)
      text = Cell.egc!(egc)
      assign(text, Util.styles_symbols(Util.styles_value(styles)), Channels.new(value: Util.channels_value(channels)),
        Notcurses.strwidth(text))
    end

    # The copy made by {#dup} and {#clone} is frozen like the original: a Cell
    # is an immutable value, and the writes trust its data (ICH-794).
    # @api private
    def initialize_copy(other)
      super
      freeze
    end

    # Cell with the data read from the C code, without checks (the C code can
    # also return EGCs that Cell.new rejects). The "\n" cell, which ncplane_put
    # of 3.0.18 leaves under the cursor after a newline and which the C code
    # draws as a space, becomes the empty cell "".
    # @api private
    # @param egc [String] EGC (UTF-8 or BINARY copy)
    # @param stylemask [Integer]
    # @param channels [Integer]
    # @param width [Integer, nil] columns; nil = computed with +ncstrwidth+
    # @return [Cell]
    def self.from_c(egc, stylemask, channels, width = nil)
      egc, width = "", 0 if egc == "\n"
      text = egc.dup.force_encoding(Encoding::UTF_8).freeze
      if width.nil?
        width = FFI.ncstrwidth(text, nil, nil)
        width = 1 if width.negative?
      end
      styles = Util.styles_symbols(stylemask)
      chans = Channels.new(value: channels)
      allocate.instance_exec { assign(text, styles, chans, width) }
    end

    # Checks an EGC for Cell.new.
    # @api private
    # @return [String] frozen UTF-8 EGC
    def self.egc!(value, name = "egc") = egc_with_graphemes!(value, name).first

    # Copies a user Cell into a plain Cell of exactly this class before it is
    # used after a pointer has been read: the redefined methods (subclass or
    # singleton) are user code. An exact, frozen Cell without singleton methods
    # is already safe and is returned as it is: {#initialize} and the copies
    # freeze it (ICH-794). Otherwise the instance variables are read with the
    # bound core method and validated as in {#initialize} (ICH-789).
    # @api private
    # @param cell [Cell] user cell
    # @return [Cell] an exact, frozen Cell
    # @raise [TypeError] if cell is not a Cell or an instance variable does not
    #   have the right type
    # @raise [ArgumentError, RangeError] if the EGC or the styles are not valid
    def self.own!(cell)
      raise TypeError, "cell must be Notcurses::Cell, not #{Util.class_name(cell)}" unless Cell === cell

      klass = Kernel.instance_method(:class).bind_call(cell)
      return cell if Cell.equal?(klass) && Kernel.instance_method(:frozen?).bind_call(cell) &&
        Kernel.instance_method(:singleton_methods).bind_call(cell).empty?

      get = Kernel.instance_method(:instance_variable_get)
      text = egc!(get.bind_call(cell, :@egc))
      styles = Util.styles_symbols(Util.uint16!(Util.styles_value(get.bind_call(cell, :@styles)), "styles"))
      channels = Channels.new(value: Util.channels_value(get.bind_call(cell, :@channels)))
      allocate.instance_exec { assign(text, styles, channels, Notcurses.strwidth(text)) }
    end

    # Like {egc!}, and also returns the grapheme clusters of the text, so that
    # {Plane#putegc} does not segment it a second time (ICH-594).
    # @api private
    # @return [Array(String, Array<String>)] frozen UTF-8 EGC and its grapheme
    #   clusters; nil in place of the graphemes for a text of a single
    #   character, which is a single grapheme
    def self.egc_with_graphemes!(value, name)
      # Integer === and not is_a?: Plane#putegc gets here after the pointer has been read, and the chr of a fake integer
      # would be user code (ICH-773)
      value = value.chr(Encoding::UTF_8) if Integer === value
      text = Util.egc_bytes!(Util.string!(value, name), name) # before the graphemes: on a huge text they cost seconds
      graphemes = text.grapheme_clusters if text.length > 1
      # the messages show the original bytes of the String passed, with the bound String#inspect: the inspect of a
      # subclass would be user code (ICH-780, ICH-789)
      raise ArgumentError, "#{name} = #{Util.shown(value)} contains more than one grapheme cluster" if graphemes && graphemes.size > 1
      raise ArgumentError, "#{name} = #{Util.shown(value)} contains a control character" if text.match?(/\p{Cc}/)

      Util.lone_regional_indicator!(text, name, graphemes)
      [text.freeze, graphemes] # Util.string! already returns a copy (ICH-780)
    end

    # CellError for an EGC that notcurses 3.0.18 splits into more than one
    # character: the message says into which pieces and what to use (see
    # {Cell}).
    # @api private
    # @param plane_ptr [::FFI::Pointer] ncplane* for +nccell_load+
    # @param egc [String] UTF-8 EGC
    # @return [CellError, nil] nil if notcurses reads egc as a single character,
    #   or if a piece does not load (for example with a full egcpool)
    def self.split_error(plane_ptr, egc)
      pieces = []
      cell = FFI::NcCell.new
      off = 0
      while off < egc.bytesize
        len = FFI.nccell_load(plane_ptr, cell, egc.byteslice(off..))
        return nil unless len.positive?

        pieces << [egc.byteslice(off, len), cell[:width]]
        off += len
      end
      return nil if pieces.size < 2

      head = "notcurses 3.0.18 splits #{Util.egc_label(egc)} into #{pieces.size} characters " \
             "(#{pieces.map { |s, _| Util.egc_label(s) }.join(", ")})"
      zero, = pieces.find { |_, width| width.zero? }
      return CellError.new("#{head} and a cell holds only one: use Plane#putstr, which writes them in adjacent cells") unless zero

      message = "#{head}, and #{Util.egc_label(zero)} is 0 columns wide: it does not fit in a cell and Plane#putstr rejects it"
      composed = egc.unicode_normalize(:nfc)
      # the composed form can be longer (U+0344): past the limit Cell.new rejects it
      if composed != egc && composed.bytesize <= Util::MAX_EGC_BYTES && split_error(plane_ptr, composed).nil?
        message += "; use the composed form #{Util.egc_label(composed)} (String#unicode_normalize(:nfc))"
      end
      CellError.new(message)
    ensure
      FFI.nccell_release(plane_ptr, cell) if cell
    end

    # @return [Boolean] true for a wide glyph (2 columns)
    def wide? = @width > 1

    # @return [Boolean] true for an empty cell (EGC "")
    def empty? = @egc.empty?

    # Copy with some fields changed.
    #
    # @param egc [String, Integer] new EGC
    # @param styles [Integer, Symbol, Array<Symbol>] new styles
    # @param channels [Channels, Integer] new colors
    # @return [Cell]
    # @raise [TypeError, ArgumentError, RangeError] as in {#initialize}
    def with(egc: @egc, styles: @styles, channels: @channels)
      Cell.new(egc: egc, styles: styles, channels: channels)
    end

    # Copies the cell into nccell, bound to the egcpool of the plane
    # (+nccell_prime+). The caller releases nccell with +nccell_release+ on the
    # same plane.
    # @api private
    # @param plane_ptr [::FFI::Pointer] ncplane*
    # @param nccell [FFI::NcCell] zeroed cell, or one already bound to plane_ptr
    # @return [FFI::NcCell, nil] nccell; nil if +nccell_prime+ does not load the
    #   whole EGC: the egcpool of the plane has no room, or notcurses splits the
    #   EGC. The caller tells the two cases apart with {Plane#unloadable_cell!}
    # @raise [ArgumentError] if the EGC does not fit in any egcpool: Cell.new
    #   already rejects it, but a Cell built with allocate has not passed that
    #   check
    def load_into(plane_ptr, nccell)
      # core copy: the bytesize of a String subclass would be user code
      egc = Util.egc_bytes!(String.new(@egc), "egc")
      mask = Util.styles_value(@styles)
      rc = FFI.nccell_prime(plane_ptr, nccell, egc, mask, @channels.value & Util::CHANNELS_MASK)
      return nccell if rc == egc.bytesize

      # after an error the cell can look like the right half of a wide glyph
      FFI.nccell_release(plane_ptr, nccell)
      nil
    end

    # @param other [Object] object to compare
    # @return [Boolean] same EGC, styles and colors
    def ==(other) = Cell === other && [egc, styles, channels] == [other.egc, other.styles, other.channels]
    alias_method :eql?, :==

    # @return [Integer]
    def hash = [Cell, egc, styles, channels].hash

    # @return [String] the EGC
    def to_s = @egc

    # @return [String]
    def inspect = "#<Notcurses::Cell egc=#{egc.inspect} width=#{width} styles=#{styles.inspect} #{channels.inspect}>"

    private

    def assign(egc, styles, channels, width)
      @egc = egc
      @styles = styles.frozen? ? styles : styles.dup.freeze
      @channels = channels
      @width = width
      freeze
    end
  end
end
