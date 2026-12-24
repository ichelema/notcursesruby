# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module UI
    # Task of {EventLoop#async} (ICH-607): a Fiber of the scheduler of
    # {EventLoop#run}. When the block waits for I/O (a pipe, a socket), +sleep+,
    # a Queue, a Mutex or +Timeout.timeout+, the loop continues to deliver
    # events and resumes the task in the iteration in which the wait ends.
    #
    # The task ends in three ways: the block returns a value ({#wait} returns
    # it), the task receives {Stop} ({#stop} or the exit of run), or the block
    # raises an exception, which propagates out of {EventLoop#run} like the
    # exception of a handler.
    #
    # A task that reads a stream that is always ready (a pipe that is always
    # full, a file) never waits, and stops input and render until it yields to
    # the loop with {#pass}.
    #
    # Threads: {#stop} and {#wait} from the thread of the loop, like
    # {EventLoop}; the other threads use {EventLoop#post}.
    #
    # @example
    #   reader = app.async do |task|
    #     loop do
    #       log.append(io.readpartial(4096))
    #       task.pass
    #     end
    #   rescue EOFError
    #     log.append("end\n")
    #   end
    #   app.on_key('s') { reader.stop }
    class Task
      # Exception with which {Task#stop} and the exit of {EventLoop#run} stop a
      # task, including one of +Fiber.schedule+. It does not inherit from
      # StandardError: a +rescue => e+ of the task does not catch it, and the
      # ensure of the task runs.
      class Stop < Exception; end # rubocop:disable Lint/InheritException

      # @param block [Proc] the block of {EventLoop#async}
      # @api private
      def initialize(block)
        @block = block
        @thread = nil # the thread of the loop, from start: async outside run can come from another thread
        @fiber = nil
        @scheduler = nil # the scheduler that started the task
        @state = :pending # :pending (not started), :started, :stopped (stopped before it started)
        @value = nil
        @finished = Thread::Queue.new # closed at the end of the task: wakes up the callers that are waiting in wait
      end

      # Starts the task with +Fiber.schedule+, in the thread of the loop during
      # run.
      #
      # @return [self]
      # @api private
      def start
        return self if finished? # stopped before it started

        @thread = Thread.current
        @scheduler = Fiber.scheduler
        # before Fiber.schedule: the block can end before schedule returns (body removes the task)
        @scheduler.track(self)
        Fiber.schedule { body }
        self
      end

      # The task no longer advances: {#stop} stops it before it starts, or the
      # scheduler discards it when it closes (a task that has not started yet,
      # or that is stopped in an ensure that waits again). The task counts as
      # finished, and the callers that wait in {#wait} resume with nil.
      #
      # @return [void]
      # @api private
      def abandon
        return if finished?

        @state = :stopped if @state == :pending
        @finished.close
      end

      # @return [Boolean] true until the task has finished (also before it
      #   starts)
      def alive? = !finished?

      # Waits for the end of the task.
      #
      # @return [Object, nil] the value of the block; nil if the task was
      #   stopped or ended with an exception
      # @raise [Error] if the task has not finished and the wait would block the
      #   loop that runs it: from a handler, outside run or from the task itself
      def wait
        return @value if finished?
        raise Error, "Task#wait: un task non può attendere sé stesso" if Fiber.current.equal?(@fiber)

        unless suspendable?
          raise Error, "Task#wait: il task non è finito, e qui l'attesa fermerebbe il ciclo che lo fa avanzare " \
                       "(un handler, o fuori da run): attendi da un altro task, per esempio app.async { task.wait }"
        end

        @finished.pop
        @value
      end

      # Stops the task: the task receives {Stop} at the point where it waits,
      # and its ensure runs before stop returns, except for an ensure that waits
      # again (the task then ends in a later iteration). When another task calls
      # it, that task yields to the loop and resumes afterwards. From a Fiber
      # that a handler resumes with resume (for example +Enumerator#next+) the
      # task receives {Stop} after the end of the handler: right after stop
      # {#alive?} is still true. A task that has not started yet will not start;
      # called from the task itself, it raises {Stop} there. A finished task
      # stays as it is.
      #
      # @return [self]
      # @raise [Error] from a thread other than the thread of the loop
      # @raise [Stop] if called from the task itself
      def stop
        if @thread && !Thread.current.equal?(@thread)
          raise Error, "Task#stop: chiamalo dal thread del ciclo; da un altro thread usa post { task.stop }"
        end
        return self if finished?

        if @state == :pending
          abandon
        elsif Fiber.current.equal?(@fiber)
          raise Stop
        else
          @scheduler.stop(@fiber)
        end
        self
      end

      # Yields to the loop: the other ready tasks, the events and the render
      # come before the current task resumes. Outside a task it does nothing.
      #
      # @return [self]
      def pass
        sleep(0) # sleep(0) calls the yield hook of the scheduler
        self
      end

      private

      def finished? = @finished.closed?

      # wait can suspend the current Fiber: from a thread other than the thread
      # of the loop, or from a task that the loop has started with transfer.
      # Before the task starts the thread of the loop is not known: only from a
      # task.
      def suspendable?
        return true if @thread && !Thread.current.equal?(@thread)

        scheduler = Fiber.scheduler
        !Fiber.current.blocking? && scheduler.is_a?(Scheduler) && scheduler.transferring?
      end

      def body
        return unless @state == :pending # stopped before it started

        @fiber = Fiber.current
        @state = :started
        @value = @block.call(self)
      rescue Stop
        nil # stopped: wait returns nil
      ensure
        @block = nil # the closure and its scope do not stay tied to the finished Task
        @scheduler.untrack(self)
        @finished.close
      end
    end
  end
end
