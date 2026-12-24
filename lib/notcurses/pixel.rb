# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # 32-bit RGBA pixel, in the memory format of notcurses and libav: the bytes
  # are R, G, B, A in this order, so the value read as a little-endian
  # +uint32_t+ is 0xAABBGGRR (ABGR).
  #
  # Immutable value object: the +with_*+ methods return a new Pixel.
  #
  # @example
  #   px = Notcurses::Pixel.rgb(255, 128, 0)
  #   px.to_a          #=> [255, 128, 0, 255]
  #   px.with_a(0).a   #=> 0
  class Pixel
    # @return [Integer] 32-bit value, as a +uint32_t+ in memory
    attr_reader :value
    alias_method :to_i, :value

    # @param value [Integer] 32-bit value
    # @raise [TypeError] if value is not an Integer
    # @raise [ArgumentError] if value is outside 0..0xffffffff
    def initialize(value: 0)
      @value = Util.uint32!(value, "value")
      freeze
    end

    # Opaque pixel (alpha 255) (+ncpixel+).
    #
    # @param r [Integer] 0..255
    # @param g [Integer] 0..255
    # @param b [Integer] 0..255
    # @return [Pixel]
    # @raise [TypeError, ArgumentError] if a component is not an Integer in
    #   0..255
    def self.rgb(r, g, b)
      Util.uint8!(r, "r")
      Util.uint8!(g, "g")
      Util.uint8!(b, "b")
      new(value: FFI.ncpixel(r, g, b))
    end

    # Pixel with an explicit alpha.
    #
    # @param r [Integer] 0..255
    # @param g [Integer] 0..255
    # @param b [Integer] 0..255
    # @param a [Integer] 0..255 (0 transparent, 255 opaque)
    # @return [Pixel]
    # @raise [TypeError, ArgumentError] if a component is not an Integer in
    #   0..255
    def self.rgba(r, g, b, a) = rgb(r, g, b).with_a(a)

    # @return [Integer] red, 0..255 (+ncpixel_r+)
    def r = FFI.ncpixel_r(@value)

    # @return [Integer] green, 0..255 (+ncpixel_g+)
    def g = FFI.ncpixel_g(@value)

    # @return [Integer] blue, 0..255 (+ncpixel_b+)
    def b = FFI.ncpixel_b(@value)

    # @return [Integer] alpha, 0..255 (+ncpixel_a+)
    def a = FFI.ncpixel_a(@value)

    # @return [Array(Integer, Integer, Integer, Integer)] [r, g, b, a]
    def to_a = [r, g, b, a]

    # @param r [Integer] 0..255
    # @return [Pixel] (+ncpixel_set_r+)
    # @raise [TypeError, ArgumentError] if r is not an Integer in 0..255
    def with_r(r) = set_component(r, "r") { |ptr, v| FFI.ncpixel_set_r(ptr, v) }

    # @param g [Integer] 0..255
    # @return [Pixel] (+ncpixel_set_g+)
    # @raise [TypeError, ArgumentError] if g is not an Integer in 0..255
    def with_g(g) = set_component(g, "g") { |ptr, v| FFI.ncpixel_set_g(ptr, v) }

    # @param b [Integer] 0..255
    # @return [Pixel] (+ncpixel_set_b+)
    # @raise [TypeError, ArgumentError] if b is not an Integer in 0..255
    def with_b(b) = set_component(b, "b") { |ptr, v| FFI.ncpixel_set_b(ptr, v) }

    # @param a [Integer] 0..255
    # @return [Pixel] (+ncpixel_set_a+)
    # @raise [TypeError, ArgumentError] if a is not an Integer in 0..255
    def with_a(a) = set_component(a, "a") { |ptr, v| FFI.ncpixel_set_a(ptr, v) }

    # New pixel with other RGB components; the alpha does not change
    # (+ncpixel_set_rgb8+).
    #
    # @param r [Integer] 0..255
    # @param g [Integer] 0..255
    # @param b [Integer] 0..255
    # @return [Pixel]
    # @raise [TypeError, ArgumentError] if a component is not an Integer in
    #   0..255
    def with_rgb(r, g, b)
      Util.uint8!(r, "r")
      Util.uint8!(g, "g")
      Util.uint8!(b, "b")
      update { |ptr| Util.check!(FFI.ncpixel_set_rgb8(ptr, r, g, b), ArgumentError, "ncpixel_set_rgb8") }
    end

    # @param other [Object] object to compare
    # @return [Boolean]
    def ==(other) = Pixel === other && other.value == @value
    alias_method :eql?, :==

    # @return [Integer]
    def hash = [Pixel, @value].hash

    # @return [String]
    def inspect = format("#<Notcurses::Pixel r=%<r>d g=%<g>d b=%<b>d a=%<a>d>", r: r, g: g, b: b, a: a)

    private

    def set_component(value, name)
      Util.uint8!(value, name)
      update { |ptr| Util.check!(yield(ptr, value), ArgumentError, "ncpixel_set_#{name}") }
    end

    def update
      ptr = ::FFI::MemoryPointer.new(:uint32)
      ptr.write_uint32(@value)
      yield ptr
      Pixel.new(value: ptr.read_uint32)
    end
  end
end
