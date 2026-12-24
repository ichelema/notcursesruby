# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Common parts of the notcurses widgets (Selector, MultiSelector, Menu,
  # Reader, Reel, Tabbed, Tree, Plot, ProgBar) and of the other C objects tied
  # to a plane (FdPlane, Subprocess).
  #
  # Lifecycle. A widget belongs to its {Context}, which closes it before
  # +notcurses_stop+ and before {Context#drop_planes} (with some widgets still
  # alive the C code would do a double free). Almost all the widgets take
  # ownership of the plane that they receive and destroy it on close: from the
  # moment they take it, {Plane#close} on that plane does nothing, its resize
  # callback cannot be changed, and the plane is closed when the widget closes.
  # The GC never destroys a widget: close it with {#close}, or use +open+ with a
  # block.
  #
  # Threads: as for the rest of notcurses, use a widget from only one thread at
  # a time.
  #
  # For those who write a widget: the class includes the module, extends
  # {Resource::ClassMethods}, implements the private method +destroy_native+
  # (the C destructor, called only once by {#close}), keeps every
  # +::FFI::Function+ in +@callbacks+ and, after a successful creation, calls
  # +attach!+.
  module Widget
    include Resource

    # @return [Context] context of the widget
    attr_reader :context

    # Plane of the widget.
    #
    # @return [Plane]
    # @raise [ClosedError] if the widget is closed
    def plane
      Guard.run do
        to_ptr
        @plane
      end
    end

    # Destroys the widget and, if the widget owns it, the plane. Idempotent.
    #
    # From a +trap+ handler that has interrupted a wrapper operation (for
    # example on the plane of the widget), the destruction happens at the end of
    # the interrupted operation: until then the widget stays open. An error of
    # the destruction is raised by the interrupted operation (ICH-540).
    #
    # With a wrapper operation in progress that does not belong to the caller (a
    # Fiber or a thread created by a +trap+ handler, a thread that is not the
    # main one: the cases and the limits of {Plane#close}), the destruction
    # waits until no operation is in progress in the process: until then the
    # widget stays open, and an error of the destruction becomes a warning on
    # stderr (ICH-725).
    #
    # @return [nil]
    # @raise [WidgetError] inside a callback called by notcurses (the C code is
    #   still using the widget)
    def close
      mode = Guard.deferral
      return close_now unless mode
      return nil if @closed

      @context.check_not_in_callback!("#{self.class.name}#close", WidgetError)
      return Guard.later { close_now } if mode == :fiber

      Guard.defer_idle(@idle_close ||= Guard::IdleJob.new { close_now })
    end
    alias_method :destroy, :close

    # {#close} run at once, also from a +trap+ handler: the wrapper uses it when
    # it closes a widget inside one of its own operations (for example
    # {Context#drop_planes}, which then destroys the planes). A single operation
    # covers the whole close: the deferred calls do not run halfway through it.
    # While the context is closing it does nothing: the widget stays among the
    # children, and the stop closes it.
    #
    # @api private
    # @return [nil]
    # @raise [WidgetError] like {#close}
    def close_now
      Guard.run do
        return nil if closed?

        @context.check_not_in_callback!("#{self.class.name}#close", WidgetError)
        begin
          destroy_native
        ensure
          @closed = true
          @plane.invalidate! if @owns_plane
          @context.planes_destroyed!
          @context.disown(self)
          @callbacks = nil
        end
        nil
      end
    end

    private

    # Checks a plane that is given to a widget that takes ownership of it.
    #
    # @return [Plane] plane
    # @raise [TypeError] if plane is not a Plane
    # @raise [WidgetError] if the plane is the stdplane, already belongs to a
    #   widget (the C code would destroy the plane and the other widget) or is
    #   not owned by the wrapper (borrowed plane)
    # @raise [ClosedError] if the plane is closed
    def claim_plane!(plane)
      Guard.run do
        # Plane === and not is_a?: an object that lies would get as far as its own to_ptr (ICH-780)
        raise TypeError, "plane deve essere Notcurses::Plane, non #{Util.class_name(plane)}" unless Plane === plane

        # the state of the plane (pointer, stdplane, widget, owned) is read without methods of the plane: a singleton
        # method stdplane?, widget_plane? or owned? could lie (ICH-789)
        ptr = Util.ptr_of(plane, Plane, "plane")
        ctx = Util.context_of(plane)
        stdptr = FFI.notcurses_stdplane(Util.ptr_of(ctx, Context, "context"))
        raise WidgetError, "lo stdplane non si può dare a un widget" if ptr.address == stdptr.address

        ivar = Kernel.instance_method(:instance_variable_get)
        raise WidgetError, "il piano appartiene già a un widget" if ivar.bind_call(plane, :@widget_plane) == true
        raise WidgetError, "il piano non è posseduto dal wrapper (preso in prestito?)" unless ivar.bind_call(plane, :@owned)

        plane
      end
    end

    # Completes a successful creation.
    #
    # @param ptr [::FFI::Pointer] C pointer of the widget
    # @param plane [Plane] plane of the widget
    # @param owns_plane [Boolean] true if the C destructor destroys the plane
    def attach!(ptr, plane, owns_plane: true)
      @ptr = ptr
      @context = Util.context_of(plane)
      @owner = @context
      @closed = false
      @callbacks ||= []
      @plane = plane
      @owns_plane = owns_plane
      plane.transfer_to(self) if owns_plane
      @context.adopt(self)
    end

    # Failed creation after which the C code has destroyed the plane that it
    # received.
    def plane_destroyed_on_failure!(plane)
      ctx = Util.context_of(plane)
      plane.invalidate!
      ctx.planes_destroyed!
    end

    # Text for the C code: valid UTF-8 that fits in the egcpool (see
    # {Util.widget_bytes!}), without control characters. For control characters
    # ncstrwidth returns -1, and the C code does not always check it (titles and
    # descriptions: width (unsigned)-1 and a broken layout, selector.c:308, 413,
    # 909-913, menu.c:159).
    def text!(value, name)
      text = Util.string!(value, name)
      if text.match?(/\p{Cc}/) || FFI.ncstrwidth(text, nil, nil).negative?
        raise ArgumentError, "#{name} = #{Util.shown(value)} contiene caratteri di controllo o non stampabili"
      end

      Util.widget_bytes!(text, name)
    end

    # Entries of items as a core Array: a Hash becomes its pairs. They are core
    # copies, because the methods of a subclass of Array or Hash are user code
    # (ICH-789).
    def item_list(items)
      case items
      when Hash then Util.hash!(items, "items").to_a
      when Array then Util.array!(items, "items")
      else raise TypeError, "items deve essere un Array o un Hash, non #{Util.class_name(items)}"
      end
    end

    # MemoryPointer of a text that is already validated (held in keep until the
    # C function returns), NULL for nil.
    def c_text(text, keep)
      return ::FFI::Pointer::NULL if text.nil?

      keep << ::FFI::MemoryPointer.from_string(text)
      keep.last
    end

    # C struct of the event; nil for an empty event (id 0, as when the timeout
    # of notcurses_get expires, or (uint32_t)-1), which must not be offered to
    # the C code: for example an id 0 opens the first section of a menu
    # (menu.c:746).
    def input_struct(input)
      raise TypeError, "input deve essere Notcurses::Input, non #{Util.class_name(input)}" unless Input === input

      id = input.id
      return nil if id.zero? || (Integer === id && id == 0xffff_ffff)

      ni = input.to_ffi
      raise TypeError, "input.to_ffi deve essere Notcurses::FFI::NcInput, non #{Util.class_name(ni)}" unless FFI::NcInput === ni

      ni
    end
  end
end
