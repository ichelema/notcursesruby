# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Copy of the palette of the terminal (+ncpalette*+): 256 RGB entries. The
  # changes stay in the copy until you call {#use}.
  #
  # The C memory is freed with {#close} (+ncpalette_free+) or, if you forget to
  # close it, when the GC collects the object: the palette is only memory, it
  # does not depend on the life of the context.
  #
  # @example
  #   pal = nc.palette
  #   pal.set_rgb(1, 255, 0, 0)
  #   pal.use if nc.can_change_color?
  #   pal.close
  class Palette
    include Resource
    extend Resource::ClassMethods

    # Releaser of the AutoPointer: it does not capture the Palette object (which
    # would otherwise never be collected).
    RELEASER = ->(ptr) { FFI.ncpalette_free(FFI::NcPalette.new(ptr)) }
    private_constant :RELEASER

    # Number of entries of the palette.
    SIZE = FFI::NCPALETTESIZE

    # @return [Context] context from which the palette was read
    attr_reader :context

    # Copies the current palette of the context (+ncpalette_new+).
    #
    # @param context [Context]
    # @raise [TypeError] if context is not a Context
    # @raise [ContextError] if +ncpalette_new+ returns NULL
    # @raise [ClosedError] if the context is closed
    def initialize(context)
      Guard.run do
        raw = FFI.ncpalette_new(Util.ptr_of(context, Context, "context"))
        raise ContextError, "ncpalette_new ha restituito NULL" if raw.null?

        @context = context
        @ptr = ::FFI::AutoPointer.new(raw.to_ptr, RELEASER)
        @struct = FFI::NcPalette.new(@ptr)
        @closed = false
        @owner = nil
      end
    end

    # Frees the copy (+ncpalette_free+). Idempotent.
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

    # @return [Integer] number of entries (256)
    def size = SIZE

    # Color of an entry (+ncpalette_get+).
    #
    # @param index [Integer] 0..255
    # @return [Integer] 0xRRGGBB
    # @raise [TypeError, ArgumentError] if index is not an Integer in 0..255
    # @raise [ClosedError] if the palette is closed
    def [](index)
      check_index!(index)
      out = ::FFI::MemoryPointer.new(:uint32)
      Util.check!(FFI.ncpalette_get(struct!, index, out), ArgumentError, "ncpalette_get")
      out.read_uint32
    end

    # Components of an entry (+ncpalette_get_rgb8+).
    #
    # @param index [Integer] 0..255
    # @return [Array(Integer, Integer, Integer)] [r, g, b]
    # @raise [TypeError, ArgumentError] if index is not an Integer in 0..255
    # @raise [ClosedError] if the palette is closed
    def rgb(index)
      check_index!(index)
      ptrs = Array.new(3) { ::FFI::MemoryPointer.new(:uint) }
      # the C function returns (int) of the whole channel, negative if bit 31 is
      # set: with the index already checked, the value does not indicate an
      # error
      FFI.ncpalette_get_rgb8(struct!, index, *ptrs)
      ptrs.map(&:read_uint)
    end

    # Sets an entry from a 0xRRGGBB value (+ncpalette_set+).
    #
    # @param index [Integer] 0..255
    # @param rgb [Integer] 0..0xffffff
    # @return [Integer] rgb
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if the palette is closed
    def []=(index, rgb)
      check_index!(index)
      Util.integer!(rgb, "rgb", 0..0xffffff)
      Util.check!(FFI.ncpalette_set(struct!, index, rgb), ArgumentError, "ncpalette_set")
    end

    # Sets an entry from its components (+ncpalette_set_rgb8+).
    #
    # @param index [Integer] 0..255
    # @param r [Integer] 0..255
    # @param g [Integer] 0..255
    # @param b [Integer] 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if the palette is closed
    def set_rgb(index, r, g, b)
      check_index!(index)
      Util.uint8!(r, "r")
      Util.uint8!(g, "g")
      Util.uint8!(b, "b")
      Util.check!(FFI.ncpalette_set_rgb8(struct!, index, r, g, b), ArgumentError, "ncpalette_set_rgb8")
      self
    end

    # Installs the palette in the terminal (+ncpalette_use+).
    #
    # @return [self]
    # @raise [ContextError] if the terminal cannot change the palette
    # @raise [ClosedError] if the palette or the context is closed
    def use
      Guard.run do
        Util.check!(FFI.ncpalette_use(Util.ptr_of(@context, Context, "context"), struct!), ContextError, "ncpalette_use")
        self
      end
    end

    # @return [Array<Integer>] the 256 entries as 0xRRGGBB
    # @raise [ClosedError] if the palette is closed
    def to_a = Array.new(SIZE) { |i| self[i] }

    private

    def struct!
      Guard.run do
        to_ptr
        @struct
      end
    end

    def check_index!(index) = Util.integer!(index, "index", 0...SIZE)
  end
end
