# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Lifecycle shared by the wrappers of opaque pointers.
  #
  # Each class that includes the module sets +@ptr+, +@closed+ and, optionally,
  # +@owner+: the resource whose closing also invalidates this one (for example
  # the context for a plane, the widget for the plane of the widget). Each class
  # defines its own +close+, which calls the C destructor only once.
  #
  # == Redefined methods
  #
  # A redefined method (singleton method or subclass) on an object of the
  # wrapper is not supported: this applies to the object itself, the objects
  # passed as arguments, the context and the owner. The wrapper reads with its
  # own methods only the pointer, the "closed" state and the context of the
  # arguments, and converts each {Cell} into a value (ICH-789).
  #
  # @api private
  module Resource
    # @return [Boolean] true after +close+/+destroy+, or if the owner is closed
    def closed?
      return true if @closed
      return true if @owner&.closed?

      false
    end

    # C pointer, to pass the object to an FFI function.
    #
    # @return [::FFI::Pointer]
    # @raise [ClosedError] if the object or its owner is closed
    def to_ptr
      raise ClosedError, "#{self.class.name}: object already closed" if closed?

      @ptr
    end

    # @return [String]
    def inspect
      return "#<#{self.class.name} (closed)>" if closed?

      format("#<%<cls>s 0x%<addr>x>", cls: self.class.name, addr: @ptr.address)
    end

    # Constructor with a block: +SomeClass.open(...) { |obj| ... }+.
    module ClassMethods
      # Creates the object with +new+. Without a block it returns the object;
      # with a block it passes the object to the block, closes it at the end
      # (also after an exception) and returns the value of the block.
      #
      # @param args [Array] positional arguments of +new+
      # @param kwargs [Hash] keyword arguments of +new+
      # @return [Object] the object, or the value of the block
      def open(*args, **kwargs, &block)
        Util.with_resource(new(*args, **kwargs), &block)
      end
    end
  end
end
