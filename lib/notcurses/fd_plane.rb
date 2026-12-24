# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Reads an IO in a thread and passes the data to a block, which writes it on a
  # plane: the equivalent of +ncfdplane+, written in pure Ruby.
  #
  # Why not the C version: in 3.0.18 +ncfdplane_destroy+ called while a Ruby
  # callback is in progress (or from the callback) hangs the whole interpreter
  # (the pthread is cancelled inside the ruby-ffi trampoline); with follow the C
  # thread runs at 100% CPU at the end of the file; the return value of the
  # callback does not stop the reading. Here the thread is a Ruby Thread with
  # +IO#readpartial+: none of these hangs is possible, and {#close} stops it
  # even while it waits for data.
  #
  # As in C: the creation turns on the scrolling of the plane; the plane does
  # not pass to the FdPlane (it still belongs to the caller and is not
  # destroyed); the IO does, and {#close} closes it (+ncfdplane_destroy+ closes
  # the fd). The block receives the FdPlane and the bytes read (at most
  # {CHUNK_SIZE}), and writes on the plane with the normal APIs: the wrapper
  # does not write anything.
  #
  # Threads. The block and on_done: run in the reading thread, not in the one
  # that created the FdPlane. The calls to notcurses hold the GVL, so two C
  # calls do not overlap, except {Visual#stream} and the calls that read a file
  # ({Visual.from_file}, {Visual#decode}, {Visual#decode_loop}), which release
  # it: during these calls the block runs at the same time as their C code (do
  # not write on the same pile without a lock). The write of the frame
  # ({Context#render}, {Plane#render_pile}, ...) releases the GVL only when no
  # other thread is inside the wrapper, and meanwhile a wrapper call made by the
  # block waits at its entry: that call does not overlap the C code either (see
  # release_gvl: of {Context#initialize}). The block can interrupt a sequence of
  # calls of the main thread (for example putstr followed by render) between one
  # call and the next. The wrapper adds no locks: if the block and the main
  # thread use the same objects, synchronize them yourself (for example with a
  # Mutex around the write and the render), or pass the data to the main thread
  # with a Queue. Do not close the plane while the FdPlane is open: if you close
  # it between two runs of the block, the block finds a closed plane
  # (ClosedError); during a run of the block the access is not protected. Inside
  # the block the asynchronous interrupts (Thread#kill, Thread#raise, Timeout)
  # arrive only at the waits (sleep, IO, Queue, ..., also the wait at the entry
  # of a call while another thread writes the frame without the GVL) and at the
  # calls that release the GVL ({Visual#stream} and the reads of a file:
  # {Visual.from_file}, {Visual#decode}, {Visual#decode_loop}), not between any
  # two C calls of the wrapper. During a read the interrupt wakes up the C call
  # and arrives on its return: {Visual.from_file} first destroys the visual that
  # it may have created, which closes the file, and the kill of {#close} arrives
  # after that.
  #
  # For Ruby, two operations on strings are waits too, and the text methods of
  # the wrapper use them to check the text: the search with a regex in a text
  # that is not short (since Ruby 3.2: in the measurements 60 accented letters
  # are enough) and the split into grapheme clusters (on Ruby 3.1 always, since
  # 3.2 only for a cluster of more than one hundred codepoints). At those points
  # an interrupt can stop the method. {Plane#putstr} and {Plane#puttext} do
  # these checks before the first write: the text is written in full or it is
  # not written. There are two exceptions. On the scrolling stdplane an
  # interrupt can arrive at a newline (see {Plane#putstr}). On a plane with
  # autogrow, notcurses calls the resize callbacks of the children inside the
  # write, each time the plane grows: a Ruby callback that waits (sleep, IO,
  # Queue, ...) is a wait of the block, and there {#close} stops the write. The
  # plane has already grown and the text is written up to that point. If the
  # plane scrolls (the creation of the FdPlane turns on the scrolling), the
  # cursor is at the start of the written row: a later write without coordinates
  # covers it. If the block has turned off the scrolling, the plane grows in
  # width and the cursor stays after the written text. The other methods that
  # write more than once do not have this guarantee. To write the text in any
  # case: Thread.handle_interrupt(Object => :never) { f.plane.putstr(text) }.
  # Inside that mask {#close} also waits for a resize callback that waits: the
  # callback must not wait for the thread that calls close.
  #
  # Errors of the block. An exception in the block or in on_done: stops the
  # reading (on_done: is not called), and {#close} raises it again after it has
  # freed everything; {Context#close} raises it again after +notcurses_stop+.
  #
  # The context closes the FdPlane before +notcurses_stop+ and before
  # {Context#drop_planes}.
  #
  # @example The lines added to a log, for 5 seconds
  #   plane = nc.stdplane.create_child(rows: 10, cols: 60)
  #   # putstr rejects the control characters (except "\n") and invalid UTF-8
  #   clean = ->(bytes) { bytes.force_encoding('UTF-8').scrub('?').gsub(/[\x00-\x09\x0b-\x1f\x7f]/, ' ') }
  #   show = ->(f, bytes) { f.plane.putstr(clean.call(bytes)) }
  #   Notcurses::FdPlane.open(plane, File.open('app.log'), follow: true, on_data: show) do
  #     50.times { nc.render; sleep 0.1 }
  #   end
  class FdPlane
    include Widget
    extend Resource::ClassMethods

    # Maximum number of bytes read for each call of the block (BUFSIZ of glibc,
    # as in C).
    CHUNK_SIZE = 8192

    # Seconds of wait between two read attempts after the end of the file, with
    # follow: true (the C code reads again at once, in a continuous loop).
    FOLLOW_INTERVAL = 0.1

    # Starts reading io in a thread (pure Ruby: replaces +ncfdplane_create+).
    # The thread starts at once: the block can be called before new returns.
    #
    # @param plane [Plane] plane on which the block writes: it still belongs to
    #   the caller (it is not destroyed); the wrapper turns on its scrolling
    # @param io [IO] source of the data (pipe, file, socket, ...): it passes to
    #   the FdPlane, which closes it in {#close}. If the creation fails it still
    #   belongs to the caller
    # @param follow [Boolean] true = at the end of the file it keeps waiting for
    #   data, like +tail -f+ (it tries again every {FOLLOW_INTERVAL} seconds);
    #   false = the end of the file ends the reading
    # @param on_data [#call, nil] alternative to the block, useful with +open+:
    #   +call(fdplane, bytes)+
    # @param on_done [#call, nil] called once, in the reading thread, when the
    #   reading ends by itself: +call(fdplane, error)+, with error nil at the
    #   end of the file (without follow) or the read exception (IOError or
    #   SystemCallError, like the fderrno of +ncfdplane_done_cb+). It is not
    #   called after {#close} nor after an exception in the block
    # @yieldparam fdplane [FdPlane] this object ({Widget#plane} is the plane)
    # @yieldparam bytes [String] bytes read (BINARY String, 1..{CHUNK_SIZE}):
    #   they can contain NUL, control characters and UTF-8 characters split
    #   between two calls; {Plane#putstr} rejects them, so clean them first (see
    #   the example of the class)
    # @raise [ArgumentError] if the data block is missing, if both the block and
    #   on_data: are given, if io is closed
    # @raise [TypeError] if plane is not a Plane, io is not an IO, follow is not
    #   a Boolean, on_data:/on_done: do not respond to call
    # @raise [ClosedError] if the plane is closed
    # @raise [ThreadError] if the thread cannot be created
    def initialize(plane, io, follow: false, on_data: nil, on_done: nil, &block)
      callbacks = callbacks!(on_data, on_done, block)
      raise TypeError, "io must be an IO, not #{Util.class_name(io)}" unless IO === io
      raise ArgumentError, "io is closed" if io.closed?

      start!(plane, io, Util.bool!(follow, "follow"), callbacks)
    end

    # C pointer of the plane (+ncplane*+): the FdPlane is pure Ruby and has no C
    # object of its own. The check for a closed object needs it.
    #
    # @return [::FFI::Pointer]
    # @raise [ClosedError] if the FdPlane is closed
    def to_ptr = super

    # @return [Boolean] true when the reading has ended by itself: end of the
    #   file without follow, read error or exception in the block (in this case
    #   {#close} raises it again)
    # @raise [ClosedError] if the FdPlane is closed
    def done?
      to_ptr
      !@thread.alive?
    end

    # Stops the reading and closes io (pure Ruby: replaces +ncfdplane_destroy+).
    # The thread is stopped even if it is waiting for data; if it is inside the
    # block, the block is interrupted at its first wait (sleep, IO, Queue, ...)
    # or finishes, and close waits for it: a block that computes without end
    # does not stop, and an +IO#readpartial+/+sysread+ of the block that started
    # after the close request waits for its data (limit of Ruby 4.0: use
    # +wait_readable+). During the wait the object is not closed yet: the block
    # in progress can use +plane+ until the end. When it is called from the
    # block itself it does not wait (the thread exits after the block). It does
    # not destroy the plane. Idempotent.
    #
    # @return [nil]
    # @raise [Exception] the first exception raised by the block or by on_done:
    #   (only once: later calls return nil)
    def close
      return @result if @closed || @stopping

      @stopping = true # stops the reading; @closed only after the block in progress, which still uses the object
      begin
        @result = shutdown
      ensure
        @closed = true
      end
      @context.disown(self)
      Util.reraise!(@errors)
      @result
    end
    alias_method :destroy, :close
    # @api private: close does not destroy the plane, so it is never deferred (see Widget#close_now)
    alias_method :close_now, :close

    private

    # The data block (or on_data:) and on_done:, checked.
    # @return [Array(#call, #call)]
    def callbacks!(on_data, on_done, block)
      raise ArgumentError, "pass the data block or on_data:, not both" if on_data && block

      data = on_data || block
      raise ArgumentError, "a block for the data is required (or on_data:)" if NilClass === data
      raise TypeError, "on_data: must be an object that responds to call, not #{Util.class_name(data)}" unless data.respond_to?(:call)
      unless NilClass === on_done || on_done.respond_to?(:call)
        raise TypeError, "on_done: must be an object that responds to call, not #{Util.class_name(on_done)}"
      end

      [data, on_done]
    end

    # Registers the object in the context and starts the reading thread.
    def start!(plane, io, follow, (on_data, on_done))
      raise TypeError, "plane must be Notcurses::Plane, not #{Util.class_name(plane)}" unless Plane === plane

      # the scrolling on the pointer of Util.ptr_of: plane.scrolling= would call to_ptr of the received plane (ICH-789)
      Guard.run do
        ptr = Util.ptr_of(plane, Plane, "plane")
        FFI.ncplane_set_scrolling(ptr, 1) # 1 = true, like ncfdplane_create (fd.c:108)
      end
      @io = io
      @follow = follow
      @on_data = on_data
      @on_done = on_done
      @errors = []
      @result = nil
      @stopping = false
      attach!(Util.ptr_of(plane, Plane, "plane"), plane, owns_plane: false)
      begin
        @thread = Thread.new { run }
      rescue Exception # rubocop:disable Lint/RescueException
        @closed = true
        @context.disown(self)
        raise
      end
      @thread.name = self.class.name
    end

    # Body of the thread. The kill of {#close} arrives at once during the waits
    # of the wrapper (:immediate), and inside the block only at the waits of the
    # block (:on_blocking): not between any two C calls of the wrapper, because
    # that would leave its state inconsistent with the C code. For Ruby, the
    # calls that release the GVL and the checks of the text are waits too (see
    # the comment of the class).
    def run
      Thread.handle_interrupt(Object => :on_blocking) do
        Util.guard(@errors, nil) do
          error = read_loop
          finish(error) unless @stopping
        end
      end
    end

    # @return [Exception, nil] read error, or nil at the end of the file or
    #   after close
    def read_loop
      until @stopping
        data = read_chunk
        case data
        when String
          return nil if @stopping

          @on_data.call(self, data)
        when :eof
          return nil unless @follow

          Thread.handle_interrupt(Object => :immediate) { sleep FOLLOW_INTERVAL }
        else
          return data
        end
      end
      nil
    end

    # @return [String, :eof, Exception]
    def read_chunk
      Thread.handle_interrupt(Object => :immediate) { @io.readpartial(CHUNK_SIZE) }
    rescue EOFError
      :eof
    rescue IOError, SystemCallError => e
      e
    end

    # End of the reading (in the reading thread).
    def finish(error) = @on_done&.call(self, error)

    # Stops the thread and closes io.
    # @return [nil] the value of {#close}
    def shutdown
      stop_reader
      @io.close
      nil
    end

    def stop_reader
      return if Thread.current.equal?(@thread) # close from the block: the thread exits after the block

      @thread.kill
      @thread.join
    end
  end
end
