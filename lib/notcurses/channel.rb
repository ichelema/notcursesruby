# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # 32-bit color channel (a C +uint32_t+): 24-bit RGB, or a palette index, or
  # the default color of the terminal, plus two alpha bits.
  #
  # Immutable value object: the +with_*+ methods return a new Channel. Two
  # Channel objects with the same value are equal (+==+, +eql?+, +hash+).
  #
  # @example
  #   red = Notcurses::Channel.rgb(255, 0, 0)
  #   red.rgb                       #=> [255, 0, 0]
  #   red.with_alpha(:blend).alpha  #=> :blend
  class Channel
    # @return [Integer] 32-bit value
    attr_reader :value
    alias_method :to_i, :value

    # @param value [Integer] 32-bit value (0 = default color, opaque)
    # @raise [TypeError] if value is not an Integer
    # @raise [ArgumentError] if value is outside 0..0xffffffff
    def initialize(value: 0)
      @value = Util.uint32!(value, "value")
      freeze
    end

    # Opaque RGB channel (+NCCHANNEL_INITIALIZER+).
    #
    # @param r [Integer] 0..255
    # @param g [Integer] 0..255
    # @param b [Integer] 0..255
    # @return [Channel]
    # @raise [TypeError] if a component is not an Integer
    # @raise [ArgumentError] if a component is outside 0..255
    def self.rgb(r, g, b)
      Util.uint8!(r, "r")
      Util.uint8!(g, "g")
      Util.uint8!(b, "b")
      new(value: FFI.NCCHANNEL_INITIALIZER(r, g, b))
    end

    # Opaque RGB channel from a 0xRRGGBB value.
    #
    # @param rgb [Integer] 0..0xffffff
    # @return [Channel]
    # @raise [TypeError, ArgumentError] if rgb is not an Integer in 0..0xffffff
    def self.rgb24(rgb) = new.with_rgb24(rgb)

    # Channel with a palette index.
    #
    # @param index [Integer] 0..255
    # @return [Channel]
    # @raise [TypeError, ArgumentError] if index is not an Integer in 0..255
    def self.palindex(index) = new.with_palindex(index)

    # Channel with the default color of the terminal (value 0).
    # @return [Channel]
    def self.default = new

    # @return [Integer] red component, 0..255 (+ncchannel_r+)
    def r = FFI.ncchannel_r(@value)

    # @return [Integer] green component, 0..255 (+ncchannel_g+)
    def g = FFI.ncchannel_g(@value)

    # @return [Integer] blue component, 0..255 (+ncchannel_b+)
    def b = FFI.ncchannel_b(@value)

    # @return [Array(Integer, Integer, Integer)] [r, g, b] (+ncchannel_rgb8+)
    def rgb
      ptrs = Array.new(3) { ::FFI::MemoryPointer.new(:uint) }
      FFI.ncchannel_rgb8(@value, *ptrs)
      ptrs.map(&:read_uint)
    end

    # @return [Integer] color as 0xRRGGBB (+ncchannel_rgb+)
    def rgb24 = FFI.ncchannel_rgb(@value)

    # @return [Symbol] :opaque, :blend, :transparent or :highcontrast (+ncchannel_alpha+)
    def alpha = Util.alpha_symbol(FFI.ncchannel_alpha(@value))

    # @return [Integer] palette index, 0..255; meaningful only if {#palindex?} is true (+ncchannel_palindex+)
    def palindex = FFI.ncchannel_palindex(@value)

    # @return [Boolean] true if the channel uses the default color (+ncchannel_default_p+)
    def default? = FFI.ncchannel_default_p(@value)

    # @return [Boolean] true if the channel uses a palette index (+ncchannel_palindex_p+)
    def palindex? = FFI.ncchannel_palindex_p(@value)

    # @return [Boolean] true if the channel uses an RGB color
    #   (+ncchannel_rgb_p+)
    def rgb? = FFI.ncchannel_rgb_p(@value)

    # New channel with an RGB color; the alpha does not change
    # (+ncchannel_set_rgb8+).
    #
    # @param r [Integer] 0..255
    # @param g [Integer] 0..255
    # @param b [Integer] 0..255
    # @return [Channel]
    # @raise [TypeError] if a component is not an Integer
    # @raise [ArgumentError] if a component is outside 0..255
    def with_rgb(r, g, b)
      Util.uint8!(r, "r")
      Util.uint8!(g, "g")
      Util.uint8!(b, "b")
      update { |ptr| Util.check!(FFI.ncchannel_set_rgb8(ptr, r, g, b), ArgumentError, "ncchannel_set_rgb8") }
    end

    # New channel with the RGB color 0xRRGGBB (+ncchannel_set+).
    #
    # @param rgb [Integer] 0..0xffffff
    # @return [Channel]
    # @raise [TypeError] if rgb is not an Integer
    # @raise [ArgumentError] if rgb is outside 0..0xffffff
    def with_rgb24(rgb)
      Util.integer!(rgb, "rgb", 0..0xffffff)
      update { |ptr| Util.check!(FFI.ncchannel_set(ptr, rgb), ArgumentError, "ncchannel_set") }
    end

    # New channel with an RGB color, with the components clipped to 0..255
    # (+ncchannel_set_rgb8_clipped+).
    #
    # @param r [Integer] any int; < 0 becomes 0, > 255 becomes 255
    # @param g [Integer] like r
    # @param b [Integer] like r
    # @return [Channel]
    # @raise [TypeError, ArgumentError] if a component is not a C int
    def with_rgb_clipped(r, g, b)
      Util.int!(r, "r")
      Util.int!(g, "g")
      Util.int!(b, "b")
      update { |ptr| FFI.ncchannel_set_rgb8_clipped(ptr, r, g, b) }
    end

    # New channel with another alpha (+ncchannel_set_alpha+). An alpha other
    # than :opaque also marks the channel as not default.
    #
    # @param alpha [Symbol, Integer] :opaque, :blend, :transparent,
    #   :highcontrast, or an NCALPHA_* constant
    # @return [Channel]
    # @raise [ArgumentError] if alpha is not valid
    def with_alpha(alpha)
      a = Util.alpha_value(alpha)
      update { |ptr| Util.check!(FFI.ncchannel_set_alpha(ptr, a), ArgumentError, "ncchannel_set_alpha") }
    end

    # New channel with a palette index; opaque alpha (+ncchannel_set_palindex+).
    #
    # @param index [Integer] 0..255
    # @return [Channel]
    # @raise [TypeError, ArgumentError] if index is not an Integer in 0..255
    def with_palindex(index)
      Util.integer!(index, "index", 0...FFI::NCPALETTESIZE)
      update { |ptr| Util.check!(FFI.ncchannel_set_palindex(ptr, index), ArgumentError, "ncchannel_set_palindex") }
    end

    # New channel with the default color; opaque alpha (+ncchannel_set_default+).
    # @return [Channel]
    def with_default = update { |ptr| FFI.ncchannel_set_default(ptr) }

    # @param other [Object] object to compare
    # @return [Boolean]
    def ==(other) = Channel === other && other.value == @value
    alias_method :eql?, :==

    # @return [Integer]
    def hash = [Channel, @value].hash

    # @return [String]
    def inspect
      mode = if default? then "default"
      elsif palindex? then "palindex=#{palindex}"
      else format("rgb=%06x", rgb24)
      end
      format("#<Notcurses::Channel 0x%<v>08x %<mode>s alpha=%<a>s>", v: @value, mode: mode, a: alpha)
    end

    private

    # Applies an inline function that changes a uint32_t*, and returns the new
    # channel.
    def update
      ptr = ::FFI::MemoryPointer.new(:uint32)
      ptr.write_uint32(@value)
      yield ptr
      Channel.new(value: ptr.read_uint32)
    end
  end

  # 64-bit pair of channels (a C +uint64_t+): foreground in the high 32 bits,
  # background in the low 32 bits.
  #
  # Immutable value object: the +with_*+ methods return a new Channels.
  #
  # @example
  #   ch = Notcurses::Channels.combine(Notcurses::Channel.rgb(255, 255, 255),
  #                                    Notcurses::Channel.rgb(0, 0, 64))
  #   ch.fg.rgb  #=> [255, 255, 255]
  class Channels
    # @return [Integer] 64-bit value
    attr_reader :value
    alias_method :to_i, :value

    # @param value [Integer] 64-bit value (0 = both channels default)
    # @raise [TypeError] if value is not an Integer
    # @raise [ArgumentError] if value is outside 0..0xffffffffffffffff
    def initialize(value: 0)
      @value = Util.uint64!(value, "value")
      freeze
    end

    # Pair of channels from a foreground and a background
    # (+ncchannels_combine+).
    #
    # @param fg [Channel] foreground
    # @param bg [Channel] background
    # @return [Channels]
    # @raise [TypeError] if fg or bg is not a Channel
    def self.combine(fg, bg)
      raise TypeError, "fg deve essere Notcurses::Channel, non #{Util.class_name(fg)}" unless Channel === fg
      raise TypeError, "bg deve essere Notcurses::Channel, non #{Util.class_name(bg)}" unless Channel === bg

      new(value: FFI.ncchannels_combine(Util.uint32!(Util.own_value(Channel, fg), "fg"),
        Util.uint32!(Util.own_value(Channel, bg), "bg")))
    end

    # Pair of opaque RGB channels (+NCCHANNELS_INITIALIZER+).
    #
    # @param fr [Integer] red of the foreground, 0..255
    # @param fg [Integer] green of the foreground, 0..255
    # @param fb [Integer] blue of the foreground, 0..255
    # @param br [Integer] red of the background, 0..255
    # @param bg [Integer] green of the background, 0..255
    # @param bb [Integer] blue of the background, 0..255
    # @return [Channels]
    # @raise [TypeError, ArgumentError] if a component is not an Integer in
    #   0..255
    def self.rgb(fr, fg, fb, br, bg, bb)
      {fr: fr, fg: fg, fb: fb, br: br, bg: bg, bb: bb}.each { |name, v| Util.uint8!(v, name.to_s) }
      new(value: FFI.NCCHANNELS_INITIALIZER(fr, fg, fb, br, bg, bb))
    end

    # @return [Channel] foreground channel (+ncchannels_fchannel+)
    def fg = Channel.new(value: FFI.ncchannels_fchannel(@value))

    # @return [Channel] background channel (+ncchannels_bchannel+)
    def bg = Channel.new(value: FFI.ncchannels_bchannel(@value))

    # Only the color and alpha bits of the two channels, without the service
    # bits (+ncchannels_channels+).
    # @return [Channels]
    def masked = Channels.new(value: FFI.ncchannels_channels(@value))

    # Foreground and background swapped, without touching the service bits; an
    # alpha that would become illegal changes to :opaque (+ncchannels_reverse+).
    # @return [Channels]
    def reverse = Channels.new(value: FFI.ncchannels_reverse(@value))

    # @return [Array(Integer, Integer, Integer)] [r, g, b] of the foreground (+ncchannels_fg_rgb8+)
    def fg_rgb = rgb8_of { |ptrs| FFI.ncchannels_fg_rgb8(@value, *ptrs) }

    # @return [Array(Integer, Integer, Integer)] [r, g, b] of the background (+ncchannels_bg_rgb8+)
    def bg_rgb = rgb8_of { |ptrs| FFI.ncchannels_bg_rgb8(@value, *ptrs) }

    # @return [Integer] foreground as 0xRRGGBB (+ncchannels_fg_rgb+)
    def fg_rgb24 = FFI.ncchannels_fg_rgb(@value)

    # @return [Integer] background as 0xRRGGBB (+ncchannels_bg_rgb+)
    def bg_rgb24 = FFI.ncchannels_bg_rgb(@value)

    # @return [Symbol] alpha of the foreground (+ncchannels_fg_alpha+)
    def fg_alpha = Util.alpha_symbol(FFI.ncchannels_fg_alpha(@value))

    # @return [Symbol] alpha of the background (+ncchannels_bg_alpha+)
    def bg_alpha = Util.alpha_symbol(FFI.ncchannels_bg_alpha(@value))

    # @return [Integer] palette index of the foreground (+ncchannels_fg_palindex+)
    def fg_palindex = FFI.ncchannels_fg_palindex(@value)

    # @return [Integer] palette index of the background
    #   (+ncchannels_bg_palindex+)
    def bg_palindex = FFI.ncchannels_bg_palindex(@value)

    # @return [Boolean] (+ncchannels_fg_default_p+)
    def fg_default? = FFI.ncchannels_fg_default_p(@value)

    # @return [Boolean] (+ncchannels_bg_default_p+)
    def bg_default? = FFI.ncchannels_bg_default_p(@value)

    # @return [Boolean] (+ncchannels_fg_palindex_p+)
    def fg_palindex? = FFI.ncchannels_fg_palindex_p(@value)

    # @return [Boolean] (+ncchannels_bg_palindex_p+)
    def bg_palindex? = FFI.ncchannels_bg_palindex_p(@value)

    # @return [Boolean] (+ncchannels_fg_rgb_p+)
    def fg_rgb? = FFI.ncchannels_fg_rgb_p(@value)

    # @return [Boolean] (+ncchannels_bg_rgb_p+)
    def bg_rgb? = FFI.ncchannels_bg_rgb_p(@value)

    # New pair with another foreground channel (+ncchannels_set_fchannel+).
    #
    # @param channel [Channel]
    # @return [Channels]
    # @raise [TypeError] if channel is not a Channel
    def with_fg(channel) = update { |ptr| FFI.ncchannels_set_fchannel(ptr, channel_value(channel)) }

    # New pair with another background channel (+ncchannels_set_bchannel+).
    #
    # @param channel [Channel]
    # @return [Channels]
    # @raise [TypeError] if channel is not a Channel
    def with_bg(channel) = update { |ptr| FFI.ncchannels_set_bchannel(ptr, channel_value(channel)) }

    # New pair with the color and alpha bits of other; the service bits of this
    # pair stay (+ncchannels_set_channels+).
    #
    # @param other [Channels]
    # @return [Channels]
    # @raise [TypeError] if other is not Channels
    def with_channels(other)
      raise TypeError, "other deve essere Notcurses::Channels, non #{Util.class_name(other)}" unless Channels === other

      value = Util.uint64!(Util.own_value(Channels, other), "other")
      update { |ptr| FFI.ncchannels_set_channels(ptr, value) }
    end

    # RGB foreground (+ncchannels_set_fg_rgb8+).
    #
    # @param r [Integer] 0..255
    # @param g [Integer] 0..255
    # @param b [Integer] 0..255
    # @return [Channels]
    # @raise [TypeError, ArgumentError] if a component is not an Integer in
    #   0..255
    def with_fg_rgb(r, g, b)
      rgb8!(r, g, b)
      update { |ptr| Util.check!(FFI.ncchannels_set_fg_rgb8(ptr, r, g, b), ArgumentError, "ncchannels_set_fg_rgb8") }
    end

    # RGB background (+ncchannels_set_bg_rgb8+).
    #
    # @param r [Integer] 0..255
    # @param g [Integer] 0..255
    # @param b [Integer] 0..255
    # @return [Channels]
    # @raise [TypeError, ArgumentError] if a component is not an Integer in
    #   0..255
    def with_bg_rgb(r, g, b)
      rgb8!(r, g, b)
      update { |ptr| Util.check!(FFI.ncchannels_set_bg_rgb8(ptr, r, g, b), ArgumentError, "ncchannels_set_bg_rgb8") }
    end

    # 0xRRGGBB foreground (+ncchannels_set_fg_rgb+).
    #
    # @param rgb [Integer] 0..0xffffff
    # @return [Channels]
    # @raise [TypeError, ArgumentError] if rgb is not an Integer in 0..0xffffff
    def with_fg_rgb24(rgb)
      Util.integer!(rgb, "rgb", 0..0xffffff)
      update { |ptr| Util.check!(FFI.ncchannels_set_fg_rgb(ptr, rgb), ArgumentError, "ncchannels_set_fg_rgb") }
    end

    # 0xRRGGBB background (+ncchannels_set_bg_rgb+).
    #
    # @param rgb [Integer] 0..0xffffff
    # @return [Channels]
    # @raise [TypeError, ArgumentError] if rgb is not an Integer in 0..0xffffff
    def with_bg_rgb24(rgb)
      Util.integer!(rgb, "rgb", 0..0xffffff)
      update { |ptr| Util.check!(FFI.ncchannels_set_bg_rgb(ptr, rgb), ArgumentError, "ncchannels_set_bg_rgb") }
    end

    # RGB foreground with the components clipped to 0..255
    # (+ncchannels_set_fg_rgb8_clipped+).
    #
    # @param r [Integer] C int
    # @param g [Integer] C int
    # @param b [Integer] C int
    # @return [Channels]
    # @raise [TypeError, ArgumentError] if a component is not a C int
    def with_fg_rgb_clipped(r, g, b)
      int3!(r, g, b)
      update { |ptr| FFI.ncchannels_set_fg_rgb8_clipped(ptr, r, g, b) }
    end

    # RGB background with the components clipped to 0..255
    # (+ncchannels_set_bg_rgb8_clipped+).
    #
    # @param r [Integer] C int
    # @param g [Integer] C int
    # @param b [Integer] C int
    # @return [Channels]
    # @raise [TypeError, ArgumentError] if a component is not a C int
    def with_bg_rgb_clipped(r, g, b)
      int3!(r, g, b)
      update { |ptr| FFI.ncchannels_set_bg_rgb8_clipped(ptr, r, g, b) }
    end

    # Alpha of the foreground (+ncchannels_set_fg_alpha+).
    #
    # @param alpha [Symbol, Integer] :opaque, :blend, :transparent, :highcontrast
    # @return [Channels]
    # @raise [ArgumentError] if alpha is not valid
    def with_fg_alpha(alpha)
      a = Util.alpha_value(alpha)
      update { |ptr| Util.check!(FFI.ncchannels_set_fg_alpha(ptr, a), ArgumentError, "ncchannels_set_fg_alpha") }
    end

    # Alpha of the background (+ncchannels_set_bg_alpha+). The background does
    # not allow :highcontrast.
    #
    # @param alpha [Symbol, Integer] :opaque, :blend, :transparent
    # @return [Channels]
    # @raise [ArgumentError] if alpha is not valid or is :highcontrast
    def with_bg_alpha(alpha)
      a = Util.alpha_value(alpha)
      raise ArgumentError, "alpha :highcontrast non è ammessa per lo sfondo" if a == FFI::NCALPHA_HIGHCONTRAST

      update { |ptr| Util.check!(FFI.ncchannels_set_bg_alpha(ptr, a), ArgumentError, "ncchannels_set_bg_alpha") }
    end

    # Palette index of the foreground (+ncchannels_set_fg_palindex+).
    #
    # @param index [Integer] 0..255
    # @return [Channels]
    # @raise [TypeError, ArgumentError] if index is not an Integer in 0..255
    def with_fg_palindex(index)
      Util.integer!(index, "index", 0...FFI::NCPALETTESIZE)
      update { |ptr| Util.check!(FFI.ncchannels_set_fg_palindex(ptr, index), ArgumentError, "ncchannels_set_fg_palindex") }
    end

    # Palette index of the background (+ncchannels_set_bg_palindex+).
    #
    # @param index [Integer] 0..255
    # @return [Channels]
    # @raise [TypeError, ArgumentError] if index is not an Integer in 0..255
    def with_bg_palindex(index)
      Util.integer!(index, "index", 0...FFI::NCPALETTESIZE)
      update { |ptr| Util.check!(FFI.ncchannels_set_bg_palindex(ptr, index), ArgumentError, "ncchannels_set_bg_palindex") }
    end

    # Foreground with the default color (+ncchannels_set_fg_default+).
    # @return [Channels]
    def with_fg_default = update { |ptr| FFI.ncchannels_set_fg_default(ptr) }

    # Background with the default color (+ncchannels_set_bg_default+).
    # @return [Channels]
    def with_bg_default = update { |ptr| FFI.ncchannels_set_bg_default(ptr) }

    # @param other [Object] object to compare
    # @return [Boolean]
    def ==(other) = Channels === other && other.value == @value
    alias_method :eql?, :==

    # @return [Integer]
    def hash = [Channels, @value].hash

    # @return [String]
    def inspect = format("#<Notcurses::Channels 0x%<v>016x fg=%<fg>s bg=%<bg>s>", v: @value, fg: fg.inspect, bg: bg.inspect)

    private

    def update
      ptr = ::FFI::MemoryPointer.new(:uint64)
      ptr.write_uint64(@value)
      yield ptr
      Channels.new(value: ptr.read_uint64)
    end

    def rgb8_of
      ptrs = Array.new(3) { ::FFI::MemoryPointer.new(:uint) }
      yield ptrs
      ptrs.map(&:read_uint)
    end

    def channel_value(channel)
      raise TypeError, "channel deve essere Notcurses::Channel, non #{Util.class_name(channel)}" unless Channel === channel

      Util.uint32!(Util.own_value(Channel, channel), "channel")
    end

    def rgb8!(r, g, b)
      Util.uint8!(r, "r")
      Util.uint8!(g, "g")
      Util.uint8!(b, "b")
    end

    def int3!(r, g, b)
      Util.int!(r, "r")
      Util.int!(g, "g")
      Util.int!(b, "b")
    end
  end
end
