# frozen_string_literal: true

require "io/console"
require "io/nonblock"
begin
  require "pty"
rescue LoadError
  nil # without pty the init reads the terminal directly (InitRelay.start)
end

module Notcurses
  # Relay between the terminal and notcurses during the init (ICH-820).
  #
  # The input thread of notcurses treats an incomplete escape sequence as keys
  # when it takes up the whole buffer that was read (+process_melange+,
  # in.c:2413), and does not reset the state of the automaton (+amata.used+). A
  # reply of the terminal split between two reads gave keys that were never
  # pressed, or failed the assert of in.c:2229; with the reply to DA1 split the
  # init never returned (+inputlayer_get_responses+, in.c:2921-2925). The
  # replies are about 7 KB, and the kernel splits a long write every 2048 bytes:
  # a terminal under load is enough.
  #
  # During the init fd 0 is the slave of an internal pty. A Ruby thread reads
  # the terminal and writes only whole sequences to the pty, without changing
  # the bytes or their order; at the end fd 0 is the terminal again ({#finish}).
  #
  # After the swap the thread of notcurses can still be stopped in the +ppoll+
  # that it started before (in.c:2562): the kernel wakes it up only for the pty,
  # and when it wakes up it looks at the file that is now fd 0. So the same Ruby
  # thread waits for the first data from the terminal and wakes up notcurses
  # with a byte in the pty, which nobody reads ({#wake}).
  #
  # After a late error of the init the thread of notcurses still runs, and
  # nothing can stop it (notcurses.c:1396-1411). Left on fd 0, it could read the
  # replies to the next init, which waited for them forever (ICH-874): before
  # the swap it gets the end of the input ({#dismiss}).
  #
  # The same error discards the input of the terminal (TCSAFLUSH,
  # notcurses.c:147, 1402), and so does a Ctrl-C: what IO.select has seen may be
  # gone at the read, which must not wait (ICH-886). O_NONBLOCK belongs to the
  # open file, which stdin and stdout share, so the relay reads the terminal
  # from an open of its own ({#reopen_terminal}). If the terminal cannot be
  # reopened, the shared flag is on during each read. Limits of that case: with
  # Ruby threads that compute, the read gets the GVL back, and turns the flag
  # off, up to 100 ms per thread later. Until then a write that does not try
  # again after EAGAIN (the stdio of C, another process) loses text if the
  # terminal is full; and a process that ends there, or that the kernel stops in
  # the read (SIGTTIN), leaves the flag on.
  #
  # The thread defers the interrupts for its whole life: a Thread#kill would
  # leave the init stuck or, after the init, the input. {#stop} stops it, and
  # runs in {Context#close}, in {Direct#close}, in the rollback of the init and
  # in the +at_exit+ hook. Nobody closes a context opened or adopted after that
  # hook (for example in the tests of +minitest/autorun+): {#wake} checks
  # whether the main thread is still alive, otherwise at exit Ruby would wait
  # for the thread forever.
  #
  # Without a Mutex: {#stop} and {#close} can be called from a +trap+ handler.
  #
  # @api private
  class InitRelay
    # Seconds of wait for the rest of a lone Esc, or of a 2-byte introducer:
    # they can be a key (Esc, Alt+[). A longer incomplete sequence is certainly
    # a reply, and waits for its rest. A reply cut there, with the rest arriving
    # later, therefore goes through in two pieces: limit written in the YARD of
    # {Context#initialize}.
    HOLD = 0.05
    # Bytes of one write to the pty: above 2048 the kernel splits it.
    BLOCK = 1024
    # Bytes that can stay in the pty before notcurses has read them. The read
    # buffer holds 4096 of them: a block that does not fit is split.
    ROOM = 3072
    # Maximum wait, in seconds, for notcurses to read what is in the pty: when
    # it exceeds ROOM, and before the swap at the end of the init. A swap with
    # bytes still in the pty loses them, and the +read+ that was looking for
    # them can count as the end of the input for notcurses (in.c:2180-2191): the
    # second wait is long, and ends as soon as the pty is empty. After a failed
    # init the first one also tells whether somebody reads ({#dismiss}).
    DRAIN = 0.05
    LAST_DRAIN = 5
    # Seconds between two wakeups, if notcurses has not left the ppoll yet.
    RETRY = 0.01
    # Seconds between two checks for the exit of the process, after the init.
    EXIT_CHECK = 0.5
    ESC = 0x1b
    private_constant :HOLD, :BLOCK, :ROOM, :DRAIN, :LAST_DRAIN, :RETRY, :EXIT_CHECK, :ESC

    class << self
      # Puts the relay in the place of the fd. Without a terminal, outside Linux
      # and MRI, or if something fails (for example no free fd, or no devpts)
      # nothing changes.
      # @param fd [Integer] the fd from which notcurses reads
      # @return [InitRelay, nil]
      def start(fd: 0)
        io = IO.for_fd(fd, autoclose: false)
        new(io) if supported? && io.tty?
      rescue
        nil # PTY.open raises RuntimeError, not SystemCallError
      end

      # Calls the block, that is, the C function of the init, and then
      # {#finish}.
      # @param relay [InitRelay, nil]
      # @return [::FFI::Pointer] the value of the block
      def around(relay)
        ptr = yield
      ensure
        relay&.finish(!ptr.nil? && !ptr.null?)
      end

      # Number of bytes of the first whole sequence of buf: an escape sequence,
      # or the text up to the next Esc.
      # @param buf [String] bytes (ASCII-8BIT)
      # @return [Integer, nil] nil if buf is empty or the sequence is incomplete
      def unit_size(buf)
        return if buf.empty?
        return [buf.index("\e") || buf.bytesize, BLOCK].min unless buf.getbyte(0) == ESC

        case buf.getbyte(1)
        when nil then nil
        when ESC then 1 # a pressed Esc, then another sequence
        when 0x5b # CSI: up to the final byte
          last = buf.index(/[\x40-\x7e\e]/n, 2)
          last && ((buf.getbyte(last) == ESC) ? last : last + 1)
        when 0x5d, 0x50, 0x5f, 0x5e, 0x58 then string_size(buf) # OSC, DCS, APC, PM, SOS
        when 0x4f # SS3
          third = buf.getbyte(2)
          third && ((third == ESC) ? 2 : 3)
        else 2 # Alt+key
        end
      end

      private

      # A string ends with BEL or with Esc \. An Esc followed by anything else
      # interrupts it, as in notcurses, and starts the next sequence.
      def string_size(buf)
        last = buf.index(/[\a\e]/n, 2)
        return unless last
        return last + 1 unless buf.getbyte(last) == ESC

        after = buf.getbyte(last + 1)
        after && ((after == 0x5c) ? last + 2 : last)
      end

      # The swap of the fd relies on the ppoll of Linux, which looks up the fd
      # by number again when it wakes up.
      def supported?
        RUBY_ENGINE == "ruby" && RUBY_PLATFORM.include?("linux") && !!defined?(::PTY)
      end
    end

    # @param io [IO] the fd from which notcurses reads, borrowed (autoclose:
    #   false)
    def initialize(io)
      @io = io
      @pid = Process.pid
      @pumped = Thread::Queue.new # from the thread: the pump has finished
      @swapped = Thread::Queue.new # to the thread: true if the fd is the terminal again and the init has succeeded
      @ios = []
      @unread = 0 # bytes written since the last time the pty was empty
      redirect_to_pty
    rescue
      @swapped << false
      stop if @stop_w
      @thread&.join
      @ios.each(&:close)
      raise
    end

    # End of the init: puts the terminal back in the place of the fd. With a
    # successful init it first waits until notcurses has read everything, and
    # the terminal gets O_NONBLOCK as the C code left it on the pty. After a
    # failed init the terminal keeps its flag, and a thread left by notcurses is
    # sent away first ({#dismiss}). It does not raise: the caller would lose the
    # pointer of the init.
    # @param ready [Boolean] true if the init has succeeded
    # @return [void]
    def finish(ready)
      attempt { ready ? settle : dismiss }
      attempt { @terminal.nonblock = @slave.nonblock? } if ready
      swapped = attempt { redirect(@terminal) }
      attempt { @slave.close }
    ensure
      @swapped << (ready && swapped)
      stop unless ready
    end

    # Asks the thread to finish, without waiting for it. Idempotent. In a child
    # of a fork it does nothing: the pipe is shared with the parent.
    # @return [void]
    def stop
      # an error: the thread has finished, and has closed the pipe or only its own side
      attempt { @stop_w.write_nonblock("\0", exception: false) } if @pid == Process.pid
    end

    # Stops the thread, which closes all the fds, and waits for it. Idempotent.
    # In a child of a fork it closes only the copies of the fds.
    # @return [void]
    def close
      return @ios.each(&:close) unless @pid == Process.pid

      stop
      @thread.join
    end

    private

    def redirect_to_pty
      @cloexec = @io.close_on_exec?
      @ios.push(@terminal = @io.dup)
      @ios.push(@input = reopen_terminal || @terminal)
      @ios.push(*(@master, @slave = PTY.open))
      @slave.raw!
      @slave.nonblock = @terminal.nonblock? # C saves the flag of the fd and puts it back at the stop (in.c:1973, 2663)
      @ios.push(*(@stop_r, @stop_w = IO.pipe))
      # the interrupts stay deferred in the thread too, which is created with this mask
      # rubocop:disable ThreadSafety/NewThread -- it is the purpose of the class
      @thread = Thread.handle_interrupt(Object => :never) { Thread.new { run } }
      # rubocop:enable ThreadSafety/NewThread
      @thread.name = "notcurses-relay"
      redirect(@slave)
    end

    # The terminal with an open file of its own, as {Direct} does for stdout
    # (ICH-610). With the open of libc, which holds the GVL: after a File.open
    # each Ruby thread that computes adds about 100 ms to the init.
    # @return [IO, nil] nil if it cannot be reopened, for example the tty of
    #   another user after su
    def reopen_terminal
      path = Util.tty_reopen_path(@terminal.fileno)
      fd = path ? FFI.open(path, File::RDONLY | File::NOCTTY | File::NONBLOCK) : -1
      return if fd.negative?

      IO.for_fd(fd).tap { |io| io.close_on_exec = true }
    end

    # dup2 of target onto the fd, which keeps its close_on_exec.
    # @return [true]
    def redirect(target)
      Util.dup2!(target.fileno, @io.fileno)
      @io.close_on_exec = @cloexec
      true
    end

    # An error of a step does not stop the steps after it: the value is nil.
    def attempt
      yield
    rescue SystemCallError, IOError
      nil
    end

    # Stops the pump and waits until notcurses has read everything.
    def settle
      stop
      @pumped.pop
      wait_drained(LAST_DRAIN)
    end

    # Gives the end of the input to the thread that notcurses leaves after a late
    # error: its +read+ returns 0, and it never looks at the fd again
    # (in.c:2180-2191, 2524). A ^D counts as the end of the input only in the
    # canonical mode, and wait_drained sees when it has been read; closing the
    # master would not tell.
    #
    # The thread is there if O_NONBLOCK is on (set before its start, in.c:1973,
    # and off again after a clean stop, in.c:2663) and if somebody reads the
    # pty: a late error comes after the replies, but a key can have just arrived.
    # The flag alone is not enough: the terminal could have it before the init,
    # and it stays on if the thread cannot be created. Without a reader the waits
    # of {LAST_DRAIN} would last until their limit. Without a terminal for the output there are no replies, and
    # the thread stays on the fd: limit in the YARD of {Context#initialize}.
    def dismiss
      return unless @slave.nonblock? && @unread.positive? && wait_drained(DRAIN)

      settle
      @slave.cooked!
      @master.write_nonblock("\x04")
      wait_drained(LAST_DRAIN)
    end

    # Body of the thread. The pump also finishes by itself, if the terminal
    # closes.
    def run
      attempt { pump }
      @pumped << true
      attempt { wake } if @swapped.pop
    ensure
      @ios.each(&:close)
    end

    # Passes the sequences from the terminal to the pty until {#stop}. At the
    # stop it gives {HOLD} seconds to the rest of a sequence, then passes what
    # it has.
    def pump
      pending = "".b
      stop_at = nil
      until stop_at && pending.empty?
        # when to pass an incomplete sequence without waiting for the rest
        limit = stop_at || (Util.monotonic + HOLD if pending.bytesize.between?(1, 2))
        ready, = IO.select([@input, @stop_r], nil, nil, limit && [limit - Util.monotonic, 0].max)
        next write(pending) if ready.nil?

        if ready.include?(@input)
          pending << read_input
          forward(pending)
        end
        if ready.include?(@stop_r)
          @stop_r.readpartial(1)
          stop_at ||= Util.monotonic + HOLD
        end
      end
    end

    # What the terminal has now, without waiting: empty if the input is gone after
    # the select. IO#nonblock does nothing if the flag is already on (reopened
    # terminal).
    # @return [String]
    def read_input
      @input.nonblock { @input.read_nonblock(65_536) }
    rescue IO::WaitReadable
      ""
    end

    # Writes the whole sequences at the start of pending, in blocks, and removes
    # them.
    def forward(pending)
      block = "".b
      while (size = InitRelay.unit_size(pending))
        write(block) if block.bytesize + size > BLOCK
        block << pending.slice!(0, size)
      end
      write(block)
    end

    # Writes data to the pty and then empties data. The waits are few, and the
    # write holds the GVL: with other threads that compute, each release costs
    # up to 100 ms per thread. After a failed init the pty is closed, and the
    # data is lost: the pump still finishes the sequence that it has started, so
    # that its second half does not reach the next context as keys.
    def write(data)
      return if data.empty?

      attempt do
        if (@unread += data.bytesize) > ROOM
          wait_drained(DRAIN)
          @unread = data.bytesize
        end
        written = @master.write_nonblock(data, exception: false)
        written = 0 if written == :wait_writable
        @master.write(data.byteslice(written..)) if written < data.bytesize
      end
      data.clear
    end

    # Waits until the pty is empty. IO.select and not FIONREAD, which does not
    # count the bytes still in transit in the kernel.
    # @return [Boolean] false if the pty is not empty after the given seconds
    def wait_drained(seconds)
      limit = Util.monotonic + seconds
      while IO.select([@slave], nil, nil, 0)
        return false if Util.monotonic >= limit

        sleep 0.00005
      end
      true
    end

    # Wakes up the ppoll of notcurses left on the pty when the terminal has
    # data, until notcurses leaves it. Once may not be enough: another process
    # (for example an editor started by the application) can read the data
    # first, and notcurses goes back to waiting on the pty. Only with data: for
    # notcurses an empty read counts as the end of the input (in.c:2180-2191).
    # With the slave closed, the pty stays open only for that ppoll: when it
    # ends, the master becomes readable (hangup). The main thread is no longer
    # alive when Ruby, after the end of the +at_exit+ hooks, waits for the other
    # threads.
    def wake
      ends = [@master, @stop_r]
      while Thread.main.alive?
        ready, = IO.select([@terminal, *ends], nil, nil, EXIT_CHECK)
        next unless ready
        break if ready.intersect?(ends)

        @master.write("\0")
        break if IO.select(ends, nil, nil, RETRY)
      end
    end
  end
  private_constant :InitRelay
end
