# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module UI
    # Fiber scheduler of {EventLoop#run} (ICH-606): {EventLoop#run} installs it
    # for the duration of the run. The tasks are the non-blocking Fibers created
    # with +Fiber.schedule+ and with {EventLoop#async}; when they wait (I/O,
    # sleep, Queue, Mutex, Timeout) they return to the Fiber of the loop, which
    # resumes them in the iteration in which the wait ends. The handlers run on
    # the Fiber of the loop, which is blocking: Ruby does not call the hooks
    # from there.
    #
    # The Fibers are restarted with transfer: Fiber.yield would return to the
    # code that called resume, which with nested Fibers is not the loop. A task
    # that ends returns to the Fiber of the loop, and an exception that the task
    # does not handle comes out there, that is, out of {EventLoop#run}.
    #
    # A wait returns to the loop only if the loop is stopped in a transfer to a
    # task (@transferring). A non-blocking Fiber that a handler resumes with
    # resume (for example Enumerator#next) waits instead in a blocking way, as
    # without a scheduler: the Fiber of the loop is stopped in resume, and a
    # transfer to it would raise FiberError. The blocking waits use only
    # IO.select, which without the io_select hook does not go through the
    # scheduler.
    #
    # Each wait has a token ({Wait}): a wake-up resumes the task only if the
    # token is still the one of the wait in progress, so a late wake-up (an
    # unblock after a timeout, a timer that has already expired) does not resume
    # the task in a different wait. The deadlines are internal timers of
    # {EventLoop}, which do not count as work: the resumed task decides whether
    # there is a render.
    #
    # Threads and traps. {#unblock} and {#fiber_interrupt} are also called from
    # other threads and from the +trap+ handlers: they use only a Thread::Queue
    # and a byte on a pipe, without a Mutex. The other methods run in the thread
    # of the loop.
    #
    # @api private
    class Scheduler
      # Wait in progress of a task. kind: :io (io_wait), :block (block), :sleep
      # (kernel_sleep), :ready (ready to resume: yield, sleep(0), a task that
      # has started a Fiber), :start (task not started yet). unblock wakes up
      # :block and :sleep.
      Wait = Struct.new(:fiber, :kind, :io, :events, :timer)
      # message of Ruby for an operation on a closed IO
      CLOSED = "closed stream"
      private_constant :Wait, :CLOSED

      # {#io_sets} without tasks that wait on an IO: no allocation per iteration
      NO_IO = [[].freeze, [].freeze, [].freeze].freeze

      # @return [Exception, nil] the first exception that came out of a task
      #   during {#close}
      attr_reader :failure

      # @param event_loop [EventLoop] the loop: internal timers and wake-up
      def initialize(event_loop)
        @event_loop = event_loop
        @thread = Thread.current
        @loop_fiber = Fiber.current
        @waits = {}.compare_by_identity # fiber => Wait in progress
        @ready = Thread::Queue.new # ready Waits; Fibers of unblock, also from other threads
        @interrupts = Thread::Queue.new # [fiber, exception] of fiber_interrupt, also from another thread
        @transferring = false # the Fiber of the loop is stopped in a transfer to a task
        @sync_fiber = nil # Fiber in a blocking wait (see the class)
        @sync_r = @sync_w = nil
        @tasks = {}.compare_by_identity # Tasks of async launched and not finished (track)
        @failure = nil
        @ran = false
        @closing = false
        silence_io_buffer_warning
      end

      # Fiber of the loop: the tasks that wait return here.
      attr_writer :loop_fiber

      # @return [Boolean] true if a task can resume without waiting: the next
      #   iteration of the loop does not wait
      def ready? = !(@ready.empty? && @interrupts.empty?)

      # @return [Boolean] true if the loop is stopped in a transfer to a task: a
      #   wait of the current Fiber returns to the loop (see the class)
      def transferring? = @transferring

      # Task of {EventLoop#async} launched and not finished yet: {#close}
      # discards those that remain ({Task#abandon}), including a task that has
      # not started yet or that is stopped in a new wait of its ensure.
      #
      # @param task [Task]
      # @return [void]
      def track(task)
        @tasks[task] = true
      end

      # The task has finished: {#close} does not discard it.
      #
      # @param task [Task]
      # @return [void]
      def untrack(task)
        @tasks.delete(task)
      end

      # @return [Boolean] true if a task has resumed since the last call
      def ran!
        ran = @ran
        @ran = false
        ran
      end

      # The IOs that the tasks wait on, for IO.select. An IO closed while a task
      # waits on it does not go to IO.select, which would raise IOError in the
      # loop: the task receives IOError in the next iteration. Just resuming the
      # task is not enough: Ruby 3.4 calls io_wait again on the closed IO
      # without raising, and the loop would spin.
      #
      # @return [Array(Array<IO>, Array<IO>, Array<IO>)] read, write, priority
      def io_sets
        return NO_IO if @waits.empty?

        sets = [[], [], []]
        @waits.each_value do |wait|
          next unless wait.kind == :io
          next @interrupts.push([wait.fiber, IOError.new(CLOSED)]) if wait.io.closed?

          sets[0] << wait.io if wait.events.anybits?(IO::READABLE)
          sets[1] << wait.io if wait.events.anybits?(IO::WRITABLE)
          sets[2] << wait.io if wait.events.anybits?(IO::PRIORITY)
        end
        sets
      end

      # Resumes the tasks: those with a ready IO, the exceptions of
      # {#fiber_interrupt}, and the ready tasks that are in the queue at the
      # start (a task that yields again resumes in the next iteration, after the
      # render and the wait). It stops when the block returns false.
      #
      # @param readable [Array<IO>, nil] IOs ready for reading (IO.select)
      # @param writable [Array<IO>, nil] IOs ready for writing
      # @param priority [Array<IO>, nil] IOs with priority data
      # @yieldreturn [Boolean] true if the loop still delivers events
      # @return [void]
      # @raise [Exception] the exception that a task does not handle
      def resume_ready(readable = nil, writable = nil, priority = nil, &live)
        resume_io(readable, writable, priority, &live) if !@waits.empty? && (readable || writable || priority)
        resume_interrupts(&live) unless @interrupts.empty?
        @ready.size.times do
          break unless yield

          entry = @ready.pop(true)
          if entry.is_a?(Fiber)
            wait = @waits[entry]
            # also :sleep: Mutex#sleep and ConditionVariable#wait go through kernel_sleep, and unblock wakes them up
            resume(wait, true) if wait && %i[block sleep].include?(wait.kind)
          else
            resume(entry, (entry.kind == :io) ? entry.events : true)
          end
        end
      end

      # Hook: waits until io is ready for events.
      #
      # @param io [IO]
      # @param events [Integer] IO::READABLE, IO::WRITABLE, IO::PRIORITY
      # @param timeout [Numeric, nil] seconds, nil = no limit
      # @return [Integer, false] the ready events, false if the timeout has
      #   expired
      # @raise [IOError] if io is closed
      def io_wait(io, events, timeout)
        raise IOError, CLOSED if io.closed?
        return sync_io_wait(io, events, timeout) unless @transferring

        wait(:io, timeout, false, io, events)
      end

      # Hook: Mutex, Queue, ConditionVariable and join in a task.
      #
      # @param _blocker [Object]
      # @param timeout [Numeric, nil] seconds, nil = no limit
      # @return [Boolean] true if unblocked by {#unblock}, false if the timeout
      #   has expired
      def block(_blocker, timeout = nil)
        return sync_wait(timeout) unless @transferring

        wait(:block, timeout, false)
      end

      # Hook: unblocks a task stopped in {#block} or in {#kernel_sleep} (for
      # example Mutex#sleep). From any thread and from the +trap+ handlers.
      #
      # @param _blocker [Object]
      # @param fiber [Fiber]
      # @return [void]
      def unblock(_blocker, fiber)
        @ready.push(fiber)
        @event_loop.wake
        # after the push: a blocking wait in progress wakes up and looks for its Fiber in @ready (sync_wait)
        return unless @sync_fiber

        begin
          @sync_w.write_nonblock("\0", exception: false)
        rescue IOError
          nil # pipe closed by close: the wait has already ended
        end
      end

      # Hook: sleep in a task. sleep(0) yields to the loop like {#yield}.
      #
      # @param duration [Numeric, nil] seconds, nil = forever
      # @return [true]
      def kernel_sleep(duration = nil)
        if !@transferring
          sync_wait(duration)
        elsif duration&.zero?
          self.yield
        else
          wait(:sleep, duration, true)
        end
        true
      end

      # Hook: yields to the other ready tasks, to the render and to the wait for
      # I/O (without a timeout). Ruby 4.0 calls it after a signal handled at a
      # blocking point (thread.c:207-235).
      #
      # @return [void]
      def yield
        return unless @transferring

        wait = Wait.new(Fiber.current, :ready)
        @ready.push(wait) unless @closing
        suspend(wait)
      end

      # Hook of Ruby 4.0: IO#close of an IO that fiber waits on. Ruby calls it
      # with the interrupts masked, also from another thread; the loop raises
      # exception in the task in the next iteration. After the hook, IO#close
      # waits for the operation of the task to finish (rb_thread_io_close_wait
      # in thread.c:2914-2928), and to finish it the task takes the mutex that
      # close holds (thread.c:1826-1840). If the loop cannot run (close from a
      # handler, or from a Fiber that a handler has resumed with resume), close
      # would sleep forever: there the hook raises Error, which propagates out
      # of IO#close; the IO stays open, and a close after the end of the task
      # closes it.
      #
      # @param fiber [Fiber]
      # @param exception [Exception]
      # @return [void]
      # @raise [Error] from the thread of the loop, when the loop cannot run
      def fiber_interrupt(fiber, exception)
        if Thread.current.equal?(@thread) && (Fiber.current.blocking? || !@transferring)
          raise Error, "IO#close: a task (Fiber.schedule) is waiting on this IO, and close from a handler would block " \
                       "the loop: close the IO from another task or from another thread"
        end

        @interrupts.push([fiber, exception])
        @event_loop.wake
      end

      # Hook of Fiber.schedule: the block starts at once and runs until its
      # first wait. When a task calls it, that task resumes in a later
      # iteration; when a Fiber that a handler has resumed with resume calls it,
      # the block starts in the next iteration.
      #
      # @return [Fiber] the task
      def fiber(&)
        fiber = Fiber.new(blocking: false, &)
        current = Fiber.current
        if current.equal?(@loop_fiber)
          switch { fiber.transfer }
        elsif !@transferring
          wait = Wait.new(fiber, :start)
          @waits[fiber] = wait
          @ready.push(wait)
        else
          from_task(current) { fiber.transfer }
        end
        fiber
      end

      # Hook of Timeout.timeout in a task: when the time expires, exception
      # reaches the task at the point where it waits. A task that at that moment
      # does not wait in one of these hooks (for example it waits in a Fiber of
      # its own, with resume) does not receive it. Outside a task (see the
      # class) a thread raises exception when the time expires, like Timeout
      # without a scheduler.
      #
      # @param duration [Numeric] seconds
      # @param exception [Class, Exception]
      # @param message [String]
      # @return [Object] the value of the block
      def timeout_after(duration, exception, message, &)
        return sync_timeout(duration, exception, message, &) unless @transferring

        fiber = Fiber.current
        timer = @event_loop.add_internal_timer(duration.to_f) { interrupt(fiber, exception, message) }
        yield duration
      ensure
        @event_loop.unschedule(timer) if timer
      end

      # Sends {Task::Stop} to fiber, if it waits in one of these hooks
      # ({Task#stop}). From the Fiber of the loop the task resumes at once. From
      # a task, the calling task goes among the ready ones and resumes in a
      # later iteration, after the end (or the new wait) of fiber, as in
      # {#fiber}. From a Fiber that a handler resumes with resume, fiber
      # receives it after the end of the handler (resume_ready of the same
      # iteration): there a transfer would raise FiberError.
      #
      # @param fiber [Fiber]
      # @return [void]
      def stop(fiber)
        return if @closing || !@waits.key?(fiber)

        current = Fiber.current
        return interrupt(fiber, Task::Stop) if current.equal?(@loop_fiber)
        return @interrupts.push([fiber, Task::Stop]) unless @transferring

        from_task(current) { fiber.raise(Task::Stop) }
      end

      # Hook: Fiber.set_scheduler(nil), at the end of run. Sends {Task::Stop} to
      # the waiting tasks, so that their ensure clauses run; a task that waits
      # again inside its ensure stays stopped and does not resume, and a task
      # that has not started yet does not start; the remaining tasks of
      # {EventLoop#async} count as finished ({Task#abandon}). It never raises:
      # if close raises, Ruby 3.1 leaves the scheduler set. The first exception
      # that came out of a task stays in {#failure}. Idempotent: after an
      # interruption run calls it again.
      #
      # @return [nil]
      def close
        @closing = true
        @loop_fiber = Fiber.current
        @waits.each_pair.to_a.each do |fiber, wait|
          next if wait.kind == :start || !@waits.key?(fiber) || !fiber.alive?

          switch { fiber.raise(Task::Stop) }
        rescue Task::Stop
          nil
        rescue Exception => e # rubocop:disable Lint/RescueException -- the other tasks must be stopped anyway
          @failure ||= e
        end
        @waits.clear
        @tasks.each_key(&:abandon) # not started, or stopped in an ensure that waits: their waiters resume
        @sync_r&.close
        @sync_w&.close
        nil
      end

      private

      # Wait of a task; during {#close} the task stays stopped forever.
      # @return the value of the wake-up, or timeout_value once the deadline has
      #   passed
      def wait(kind, timeout, timeout_value, io = nil, events = nil)
        wait = Wait.new(Fiber.current, kind, io, events)
        if timeout && !@closing
          wait.timer = @event_loop.add_internal_timer([timeout.to_f, 0.0].max) do
            # an unblock left in the queue for the expired wait would resume the next wait of the task
            take_unblock(wait.fiber) if @waits[wait.fiber].equal?(wait) && kind != :io
            resume(wait, timeout_value)
          end
        end
        suspend(wait)
      end

      def suspend(wait)
        return @loop_fiber.transfer if @closing

        @waits[wait.fiber] = wait
        @loop_fiber.transfer
      ensure
        @waits.delete(wait.fiber) if @waits[wait.fiber].equal?(wait)
        @event_loop.unschedule(wait.timer) if wait.timer
      end

      # Transfer from the Fiber of the loop to a task: as long as the task runs,
      # its waits return to the loop.
      def switch
        @ran = true
        @transferring = true
        yield
      ensure
        @transferring = false
      end

      # The task current hands the control over to another Fiber in the block (Fiber.schedule or {#stop} from a task):
      # it stays among the ready ones and resumes in a later iteration.
      def from_task(current)
        wait = Wait.new(current, :ready)
        @ready.push(wait)
        @waits[current] = wait
        yield
      ensure
        @waits.delete(current) if @waits[current].equal?(wait)
      end

      # Resumes the task of wait with value, if wait is still its current wait.
      def resume(wait, value)
        return unless @waits[wait.fiber].equal?(wait)

        @waits.delete(wait.fiber) if wait.kind == :start # the task has no suspend that removes the wait
        switch { wait.fiber.transfer(value) }
      end

      # Raises exception in the task, if it waits in one of these hooks.
      def interrupt(fiber, exception, message = nil)
        return unless @waits.key?(fiber)

        switch { message ? fiber.raise(exception, message) : fiber.raise(exception) }
      end

      # Ruby 4.0 calls fiber_interrupt once for each operation open on the IO, even two for the same task: the second
      # one would hit the next wait of the task, so only one counts per task and per iteration.
      def resume_interrupts
        interrupted = {}.compare_by_identity
        @interrupts.size.times do
          break unless yield

          fiber, exception = @interrupts.pop(true)
          next if interrupted.key?(fiber)

          interrupted[fiber] = true
          interrupt(fiber, exception)
        end
      end

      def resume_io(readable, writable, priority)
        ready = Hash.new(0).compare_by_identity
        readable&.each { |io| ready[io] |= IO::READABLE }
        writable&.each { |io| ready[io] |= IO::WRITABLE }
        priority&.each { |io| ready[io] |= IO::PRIORITY }
        @waits.values.each do |wait|
          next unless wait.kind == :io
          break unless yield

          events = ready[wait.io] & wait.events
          resume(wait, events) unless events.zero?
        end
      end

      # Blocking io_wait (see the class).
      def sync_io_wait(io, events, timeout)
        sets = [IO::READABLE, IO::WRITABLE, IO::PRIORITY].map { |event| events.anybits?(event) ? [io] : nil }
        ready = IO.select(*sets, timeout)
        return false unless ready

        [IO::READABLE, IO::WRITABLE, IO::PRIORITY].each_with_index.sum { |event, i| ready[i].empty? ? 0 : event }
      end

      # Blocking block and sleep (see the class). unblock puts the Fiber in @ready, and then, if a blocking wait is in
      # progress, writes a byte on the pipe: the Fiber looks for itself in @ready before and after each IO.select, so an
      # unblock that arrived before @sync_fiber was set is not lost. A byte for another Fiber wakes up the wait, which
      # does not find its Fiber and waits again.
      # @return [Boolean] true if unblocked, false if the timeout has expired
      def sync_wait(timeout)
        fiber = Fiber.current
        deadline = timeout && (clock + [timeout.to_f, 0.0].max)
        @sync_r, @sync_w = IO.pipe unless @sync_r
        @sync_fiber = fiber
        loop do
          nil while @sync_r.read_nonblock(64, exception: false).is_a?(String)
          return true if take_unblock(fiber)

          remaining = deadline && (deadline - clock)
          return false if remaining && remaining <= 0

          IO.select([@sync_r], nil, nil, remaining)
        end
      ensure
        @sync_fiber = nil
      end

      # Removes the unblocks of fiber from @ready; the other elements go back into the queue. Only from the thread of
      # the loop.
      # @return [Boolean] true if it has found at least one
      def take_unblock(fiber)
        found = false
        @ready.size.times do
          entry = @ready.pop(true)
          entry.equal?(fiber) ? (found = true) : @ready.push(entry)
        end
        found
      end

      def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      # Blocking timeout_after (see the class): like Timeout without a
      # scheduler.
      def sync_timeout(duration, exception, message)
        thread = Thread.current
        # rubocop:disable ThreadSafety/NewThread -- like the thread of Timeout: raises exception when the time expires
        watcher = Thread.new do
          sleep duration
          thread.raise(exception, message)
        end
        # rubocop:enable ThreadSafety/NewThread
        yield duration
      ensure
        watcher&.kill # without join: join would go through this scheduler
      end

      # Ruby 4.0 creates an IO::Buffer for each write from a non-blocking Fiber,
      # even without the io_write hook (io.c:1325-1335), and the first
      # IO::Buffer of the process writes "IO::Buffer is experimental" to stderr:
      # in a full-screen application the text ends up on the screen. The warning
      # comes out only once per process (static flag in io_buffer.c:170-183, set
      # even with the category off): this method consumes it here, with the
      # category off for a moment (D6 of the study ICH-600). Afterwards, Ruby no
      # longer writes it in the process.
      def silence_io_buffer_warning
        return unless defined?(IO::Buffer)

        previous = Warning[:experimental]
        Warning[:experimental] = false
        IO::Buffer.new(1)
      ensure
        Warning[:experimental] = previous unless previous.nil?
      end
    end
    private_constant :Scheduler
  end
end
