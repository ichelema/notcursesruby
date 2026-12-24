# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Ruby thread that, during {UI::EventLoop#run}, reads the keys of a {Context}:
  # it waits on +notcurses_inputready_fd+ without the GVL and empties the queue
  # of notcurses in blocks with +notcurses_getvec+. The events with an id in the
  # filter of the innermost run (the signal keys) become {Input} objects at once
  # and go through the filter, which can discard them; the others stay in the
  # buffer as raw blocks, and {Context#get} and {Context#getvec} make {Input}
  # objects of them when they take them. The pipe {#ready_io} becomes readable
  # when the buffer receives events. In this way the filter raises the signal of
  # Ctrl+C, Ctrl+Z and Ctrl+\ as soon as the key arrives, even with the loop
  # busy in a handler. To empty the queue of notcurses (8192 events) quickly,
  # the thread reads only the id of the other events: building an {Input} costs
  # about 60 times as much as reading the id. The C thread of notcurses,
  # however, does not wait: with the queue full it discards the new keys (the
  # limits are in {UI::EventLoop#run}).
  #
  # notcurses allows +notcurses_get+ in parallel with +notcurses_render+, with
  # only one thread at a time in the input stack (notcurses_input.3): while the
  # thread runs, {Context#get} reads only the buffer. +notcurses_getvec+ does
  # not release the GVL, so a read does not overlap the Ruby code of the other
  # threads. During a write of the frame without the GVL ({Guard.exclusive}) the
  # read waits at the entry of {Context#getvec_into}, like the calls of the
  # other threads. {Context#close} stops the thread before +notcurses_stop+
  # ({#halt}). The events left in the buffer after run go to the next
  # {Context#get} or to the next run.
  #
  # The buffer and the pipes use only operations that are atomic under the GVL,
  # without a Mutex: {#halt} can be called from a +trap+ handler. The thread
  # adds at the end of the buffer; only the thread that takes the events removes
  # from the head.
  #
  # @api private
  class InputReader
    # Events per C call.
    BLOCK = 256
    # Bytes of an event (sizeof(ncinput)) and position of the id field.
    EVENT_BYTES = FFI::NcInput.size
    ID_OFFSET = FFI::NcInput.offset_of(:id)
    private_constant :BLOCK, :EVENT_BYTES, :ID_OFFSET

    # @param inputready_fd [Proc] returns the descriptor of
    #   +notcurses_inputready_fd+
    # @param getvec [Proc] called with (buffer, slots): it writes in the buffer
    #   the events that are in the queue, without waiting (+notcurses_getvec+),
    #   and returns how many they are, 0 with the queue empty; it can raise
    #   InputError
    def initialize(inputready_fd, getvec)
      @inputready_fd = inputready_fd
      @getvec = getvec
      @pending = []
      @filters = []
      @thread = nil
      @gate = nil
      @stop = false
      @ready_r = @ready_w = @stop_r = @stop_w = nil
    end

    # Adds the filter of a run and, if the thread is not running, starts it.
    #
    # @param filter [Proc] called in the thread with the {Input} of each event
    #   read that has an id in ids; a truthy value discards the event
    # @param ids [#key?] ids of the events to filter (a Hash, or an object with
    #   key?, which the thread calls for each event)
    # @return [IO] the pipe {#ready_io}
    def start(filter, ids)
      # an asynchronous exception arrives later, with the filter and the thread registered; on Ruby 3.1, 3.2 and 3.3 the
      # Interrupt of a signal cannot be deferred, and the stop of the caller finds the filter anyway (see also
      # start_thread)
      Thread.handle_interrupt(Object => :never) do
        # the filter before the thread: the first event read must already go through the filter
        @filters.push([filter, ids])
        start_thread unless @thread&.alive? # a dead thread (read error) is no longer of use
      end
      @ready_r
    end

    # Removes the filter of a run, if there is one (an exception can arrive
    # before {#start} registers it). With no other runs it stops the thread and
    # closes the pipes; the buffer stays.
    #
    # Idempotent: on Ruby 3.1, 3.2 and 3.3 the Interrupt of a signal cannot be
    # deferred and can interrupt stop halfway; called again, stop finishes the
    # job.
    #
    # @param filter [Proc] the filter passed to {#start}
    # @return [Exception, nil] the Interrupt of a signal that arrived during the
    #   wait for the thread on Ruby 3.1, 3.2 and 3.3 (see {#halt}), to raise
    #   after the cleanup of the caller; a deferred exception arrives instead at
    #   the end of stop
    def stop(filter)
      # all or nothing: an asynchronous exception halfway would leave behind the filters, the thread and the pipes of
      # the finished run
      Thread.handle_interrupt(Object => :never) do
        index = @filters.rindex { |registered, _| registered.equal?(filter) }
        # halt before the last filter is removed: the thread must not read keys without a filter
        interrupted = halt if index && @filters.size == 1
        @filters.delete_at(index) if index
        if @filters.empty?
          # one at a time, first closed and then forgotten: an interrupted stop leaves open only pipes that it still
          # knows, and close on a pipe already closed does nothing
          @ready_r&.close
          @ready_r = nil
          @ready_w&.close
          @ready_w = nil
          @stop_r&.close
          @stop_r = nil
          @stop_w&.close
          @stop_w = nil
        end
        interrupted
      end
    end

    # Stops the thread and waits for it: after the return the thread no longer
    # calls notcurses. It wakes up the code that waits on {#ready_io} (a
    # {Context#get} in a handler), which goes back to reading: with the context
    # closed it raises ClosedError. Idempotent; it can be called from a +trap+
    # handler, also while another halt waits for the same thread.
    #
    # An asynchronous exception does not interrupt the wait: halt defers it, and
    # at the end of its block rescues it and returns it (inside a
    # Thread.handle_interrupt of the caller it arrives instead at the end of
    # that one). Ruby 3.1, 3.2 and 3.3 do not defer the Interrupt of a signal:
    # halt rescues it during the wait, waits for the thread again and returns
    # it. Limit of these versions (ICH-539): a second signal delivered after the
    # rescue, before the wait starts again, is raised out of halt with the
    # thread still alive (the thread stops by itself shortly afterwards, because
    # halt has already asked it to stop).
    #
    # @return [Exception, nil] the rescued exception
    def halt
      @gate&.close # a thread that has started but is not registered yet exits without reading
      thread = @thread
      return nil unless thread

      @stop = true
      @stop_w.write_nonblock("\0", exception: false)
      interrupted = nil
      begin
        Thread.handle_interrupt(Object => :never) { thread.join }
      rescue Exception => e # rubocop:disable Lint/RescueException
        interrupted ||= e
        retry if thread.alive? # the context must not be closed under the thread
      end
      @thread = nil if @thread.equal?(thread)
      @ready_w&.write_nonblock("\0", exception: false)
      interrupted
    end

    # @return [Boolean] true if the thread is running: the events come only from
    #   the buffer
    def active? = !@thread.nil? && @thread.alive?

    # @return [Boolean] true if the buffer has events (or an error) to take
    def pending? = !@pending.empty?

    # @return [IO, nil] pipe that becomes readable when the thread puts events
    #   in the buffer; nil outside run
    def ready_io = @ready_r

    # Takes the first event of the buffer. It first empties the pipe
    # {#ready_io}: the code that waits on {#ready_io} must call take until it
    # returns nil. {Key::EOF} stays in the buffer, as in notcurses, which
    # returns it at each read: all the readers see it (a {Context#get} in a
    # handler, a nested run and the loop that called them).
    #
    # @return [Input, nil] nil with the buffer empty
    # @raise [InputError] the read error of the thread, at its place in the
    #   sequence of the events
    def take
      drain(@ready_r)
      item = @pending.first
      return nil if item.nil?
      return take_raw(item) if item.is_a?(Array)
      return item if eof?(item)

      @pending.shift
      raise item if item.is_a?(Exception)

      item
    end

    # Takes up to count events of the buffer, and stops before an error and
    # after {Key::EOF}, which stays in the buffer (see {#take}).
    #
    # @param count [Integer] maximum, >= 1
    # @return [Array<Input>] the events taken, can be empty
    # @raise [InputError] the error of the thread, if it is the first item of
    #   the buffer
    def take_many(count)
      drain(@ready_r)
      events = []
      while events.size < count && (item = @pending.first)
        if item.is_a?(Exception)
          raise @pending.shift if events.empty?

          break
        end
        if eof?(item)
          events << item
          break
        end
        events << (item.is_a?(Array) ? take_raw(item) : @pending.shift)
      end
      events
    end

    private

    def start_thread
      begin
        input = IO.for_fd(@inputready_fd.call, autoclose: false) # the descriptor belongs to notcurses
        @ready_r, @ready_w = IO.pipe if @ready_r.nil?
        @stop_r, @stop_w = IO.pipe if @stop_r.nil?
      rescue Exception # rubocop:disable Lint/RescueException
        @filters.pop
        raise
      end
      drain(@stop_r)
      @stop = false
      @ready_w.write_nonblock("\0", exception: false) unless @pending.empty? # events of the previous run
      # the thread reads only after it has been registered in @thread: an asynchronous exception before that (on Ruby
      # 3.1, 3.2 and 3.3 the Interrupt of a signal cannot be deferred) does not leave a thread that no halt waits for
      gate = @gate = Thread::Queue.new
      # rubocop:disable ThreadSafety/NewThread -- it is the purpose of the class
      @thread = Thread.new do
        # the thread is created inside the :never of start: without :immediate Thread#kill would not stop it
        Thread.handle_interrupt(Object => :immediate) { pump(input) if gate.pop }
      end
      # rubocop:enable ThreadSafety/NewThread
      @thread.name = "notcurses-input"
      gate.push(true) unless gate.closed?
    end

    # Body of the thread: a read error goes into the buffer, in place of the
    # event, and ends the thread. It reads the queue before it waits: notcurses
    # empties the readiness pipe at each read, even with other events in the
    # queue (read before run or left by a halt). After Key::EOF notcurses has
    # nothing else to give: the thread only waits for halt.
    def pump(input)
      scratch = ::FFI::MemoryPointer.new(EVENT_BYTES, BLOCK, false)
      watched = [input, @stop_r]
      until @stop
        read = false
        until @stop || watched.size == 1
          count = @getvec.call(scratch, BLOCK)
          break if count.zero?

          read = true
          block = ::FFI::MemoryPointer.new(EVENT_BYTES, count, false)
          block.put_bytes(0, scratch.get_bytes(0, count * EVENT_BYTES))
          watched = [@stop_r] if scan(block, count)
          break if count < BLOCK # block not full: the queue is empty
        end
        @ready_w.write_nonblock("\0", exception: false) if read
        IO.select(watched) unless @stop
      end
    rescue Exception => e # rubocop:disable Lint/RescueException
      @pending << e
      @ready_w&.write_nonblock("\0", exception: false)
    end

    # Puts the count events of block in the buffer: as raw segments, except
    # those with an id of the filter, which become Input objects and go through
    # the filter. It stops after Key::EOF (the C code fills the rest of the
    # block with EOF).
    # @return [Boolean] true if it has found Key::EOF
    def scan(block, count)
      from = 0
      count.times do |i|
        id = block.get_uint32((i * EVENT_BYTES) + ID_OFFSET)
        if id == Key::EOF
          push_raw(block, from, i)
          # an Input of its own, which take leaves in the buffer; only one, even if a later run reads EOF again
          @pending << input_at(block, i) unless eof?(@pending.last)
          return true
        end
        # the filter of the innermost run when the event arrives: a nested run can start in the middle of the block
        filter, ids = @filters.last
        next unless ids&.key?(id)

        push_raw(block, from, i)
        from = i + 1
        event = input_at(block, i)
        @pending << event unless filter.call(event)
      end
      push_raw(block, from, count)
      false
    end

    # A raw segment is [block, first event to take, exclusive end].
    def push_raw(block, from, to)
      @pending << [block, from, to] if to > from
    end

    def take_raw(item)
      block, index, to = item
      if index + 1 == to
        @pending.shift
      else
        item[1] = index + 1
      end
      input_at(block, index)
    end

    def input_at(block, index) = Input.new(FFI::NcInput.new(block + (index * EVENT_BYTES)))

    def eof?(item) = item.is_a?(Input) && item.id == Key::EOF

    def drain(reader)
      return if reader.nil?

      loop do
        data = reader.read_nonblock(4096, exception: false)
        break if data.nil? || data == :wait_readable
      end
    end
  end
  private_constant :InputReader
end
