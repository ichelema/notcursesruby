# frozen_string_literal: true

module Notcurses
  module UI
    # Job of {EventLoop#background} (ICH-608): a computation that runs in a
    # Ractor, while the loop continues to deliver events. The result reaches the
    # block of background in the thread of the loop, through the queue of
    # {EventLoop#post} ({EventLoop#post_result}: also with the queue full).
    #
    # The job ends in three ways: it delivers the result, it raises an exception
    # (see {EventLoop#background}), or it receives {#cancel}. After {#cancel}
    # neither the block nor on_error: is called, even if the result is already
    # in the queue. A Ractor cannot be stopped from outside: the computation
    # stops only if the job checks {Job.cancelled?}; otherwise it runs to its
    # end, or until the process exits.
    #
    # The cancellation is one byte of native memory: {#cancel} writes it in the
    # main Ractor, and {Job.cancelled?} reads it in the Ractor of the job, with
    # a read-only pointer. The Ractor of the job has no other threads: it ends
    # as soon as the job returns the result, and does not delay the exit of the
    # process.
    #
    # The result is the final value of the Ractor of the job, and passes to the
    # main Ractor without a copy (ICH-619). One thread per process delivers it:
    # the job writes its id in a pipe, and the thread takes the final value with
    # take (Ruby 3.x) or value (Ruby 4.0 and later).
    #
    # On Ruby 4.1 value also waits for the threads that the job has left alive,
    # because it takes over the heap of the Ractor, which must have ended
    # (ractor_value, ractor_sync.c). There the job first stops its threads, and
    # if one does not stop within 0.1 s it sends a copy of the result through a
    # Ractor::Port (ICH-878).
    #
    # Threads: {#cancel} and {#cancelled?} from any thread, not from a +trap+
    # handler (they use a Mutex).
    #
    # @example A job that stops after cancel
    #   module Primes
    #     def self.call(limit)
    #       (2..limit).select do |n|
    #         return nil if Notcurses::UI::Job.cancelled?
    #
    #         (2..Integer.sqrt(n)).none? { |d| (n % d).zero? }
    #       end
    #     end
    #   end
    #
    #   job = app.background(Primes, 2_000_000) { |primes| label.text = "#{primes.size} primes" }
    #   app.on_key("c") { job.cancel }
    class Job
      # Key of the local storage of the Ractor of the job: the pointer to the
      # cancellation byte.
      FLAG_KEY = :notcurses_ui_job_flag

      # Body of each Ractor. Ractor.new isolates the block: no outer variables.
      # The rescue keeps the exception of the job out of stderr (without it,
      # Ruby writes "terminated with exception" on the screen). The message,
      # [:ok, result] or [:error, exception], is the final value of the block:
      # take and value pass it to the main Ractor without a copy, and an
      # exception arrives whole, with the backtrace. With Ractor#send the result
      # was copied (with move: true Ruby 3.4.12 ended in a segmentation fault in
      # the GC, review of PR #49), and on Ruby 3.x a NoMethodError could not be
      # copied; and on Ruby 3.3 and 3.4 the Ractor.receive of the delivery
      # thread hung the process with many concurrent jobs that return many
      # Strings (ICH-619). Before it returns, the body writes the id in the
      # notification pipe ({settle}). port is nil before Ruby 4.1.
      RUNNER = proc do |signal, id, flag, port, job, *args|
        Ractor.current[FLAG_KEY] = flag
        message = begin
          result = begin
            job.call(*args)
          ensure
            # once the id is in the pipe the main Ractor can free the byte
            Ractor.current[FLAG_KEY] = nil
          end
          [:ok, result]
        rescue Exception => e # rubocop:disable Lint/RescueException -- the Exceptions of the job return to the loop too
          [:error, e]
        end
        Job.settle(signal, id, port, message)
        message
      end

      # Seconds that a job of Ruby 4.1 gives to its threads to stop. Most of
      # them stop at once, for example the one that Timeout.timeout leaves in
      # the Ractor, and then the result is not copied.
      GRACE = 0.1
      private_constant :FLAG_KEY, :RUNNER, :GRACE

      @lock = Mutex.new
      # id => [Job, Ractor, Ractor::Port]: the jobs not delivered yet, under @lock; the Ractor is nil until Ractor.new
      # returns, the port before Ruby 4.1. Keeps the cancellation byte alive as long as the Ractor of the job can read it.
      @jobs = {} # rubocop:disable ThreadSafety/MutableClassInstanceVariable -- table that changes, protected by @lock
      @next_id = 0
      @pid = nil # the process of the pipe and of the delivery thread
      @signal = nil # [read end, write end] of the notification pipe
      @warning_lock = Mutex.new # Warning[:experimental] around Ractor.new

      class << self
        # In the Ractor of a job: true after {#cancel} of the job. Outside a job
        # it returns false.
        #
        # @return [Boolean]
        def cancelled?
          flag = Ractor.current[FLAG_KEY]
          !flag.nil? && flag.get_uint8(0) != 0
        end

        # From the body of the Ractor, after the job: writes the id in the
        # notification pipe. With a port (Ruby 4.1) it first stops the threads
        # that the job has left alive, which Ruby would stop anyway at the end
        # of the Ractor, and sends the message through the port if one of them
        # does not stop. The message is in the port before the id is in the
        # pipe: the delivery thread finds it at its first look.
        #
        # A thread that stops can raise an exception here, with Thread#raise or
        # abort_on_exception: without the mask the body would end before the id
        # is written, and the job would never deliver. The exceptions are then
        # discarded, as Ruby does with those that arrive at the end of the
        # Ractor.
        #
        # @param signal [Integer] descriptor of the notification pipe
        # @param id [Integer]
        # @param port [Ractor::Port, nil]
        # @param message [Array(Symbol, Object)]
        # @return [void]
        # @api private
        def settle(signal, id, port, message)
          return notify(signal, id) unless port

          Thread.handle_interrupt(Object => :never) do
            send_copy(port, message) unless stop_threads
            notify(signal, id)
            begin
              # one exception at a time: Ruby looks at the rest of the queue only at the next handle_interrupt
              Thread.handle_interrupt(Object => :immediate) { Thread.pass } while Thread.pending_interrupt?
            rescue Exception # rubocop:disable Lint/RescueException -- any exception of a thread of the job
              retry
            end
          end
        end

        # Starts job.call(*args) in a new Ractor. {EventLoop#background}, which
        # has already checked the arguments, calls it.
        #
        # @param loop [EventLoop] receives the result with
        #   {EventLoop#post_result}
        # @param job [#call] shareable object
        # @param args [Array] arguments of job.call
        # @param on_result [Proc] the block of background
        # @param on_error [#call, nil]
        # @yieldparam handle [Job] the job, before it starts: the loop registers
        #   it
        # @return [Job]
        # @raise [Exception] the error of Ractor.new, for example an argument
        #   that cannot be copied
        # @api private
        def start(loop, job, args, on_result, on_error)
          handle = new(loop, on_result, on_error)
          # The job enters the registry and the loop before Ractor.new.
          # Ractor.new copies the arguments outside the lock: the delivery
          # thread does not wait for the copy. The Ractor enters the registry
          # afterwards, and until then the job is "not ready" (deliver_ready).
          # An exception during the start does not say whether the Ractor has
          # started: with an argument that cannot be copied it has not, with an
          # exception of a trap handler at the end of Ractor.new it has (review
          # of PR #72). For this reason the ensure cancels the job, removes it
          # from the registries and keeps the cancellation byte (abandon); the
          # ensure also covers Thread#kill, so an entry without a Ractor does
          # not stay in the registry.
          id = nil
          started = false
          begin
            signal = @lock.synchronize do
              writer = channel
              @jobs[id = (@next_id += 1)] = [handle, nil]
              writer.fileno
            end
            yield handle
            port = Ractor::Port.new if Ractor.method_defined?(:alive?) # Ruby 4.1: value waits for the threads
            ractor = spawn(signal, id, handle.flag, port, job, args)
            @lock.synchronize { @jobs[id] &&= [handle, ractor, port] }
            started = true
          ensure
            unless started
              # a second Ctrl+C arrives after the cleanup, not halfway through it (on Ruby 3.4 and later also the one of
              # a signal)
              Thread.handle_interrupt(Object => :never) do
                handle.abandon
                @lock.synchronize { @jobs.delete(id) }
                loop.forget_job(handle)
              end
            end
          end
          handle
        end

        private

        # 8 bytes in a single write(2), atomic even with several jobs that write
        # at the same time (PIPE_BUF).
        def notify(signal, id)
          out = IO.for_fd(signal, autoclose: false) # the pipe belongs to the process: the job does not close it
          out.binmode
          out.sync = true
          out.write([id].pack("Q"))
        end

        # Stops the other threads of the Ractor of the job: true if none is left
        # after at most GRACE seconds. The list is read again at each turn: a
        # thread can start another one while it stops, and value would wait for
        # that one too. No join: it would raise the exception of the thread.
        def stop_threads
          deadline = Util.monotonic + GRACE
          until (others = Thread.list - [Thread.current]).empty?
            return false if Util.monotonic > deadline

            others.each(&:kill)
            sleep 0.001
          end
          true
        end

        # Not only StandardError: a result with thousands of nested levels
        # raises SystemStackError. The error in place of an exception of the job
        # has its text and its backtrace; a class of the job can redefine them,
        # and if they raise or cannot be copied either, only the class is left.
        # The text alone can always be copied: {settle} then writes the id.
        def send_copy(port, message)
          port.send(message)
        rescue Exception => e # rubocop:disable Lint/RescueException
          text = copy_error_text(*message, Util.class_name(e))
          begin
            port.send([:error, copy_error(text, *message)])
          rescue Exception # rubocop:disable Lint/RescueException
            port.send([:error, Error.new(text)])
          end
        end

        def copy_error_text(status, value, reason)
          what = (status == :ok) ? "result" : "exception"
          "background: a thread left by the job does not stop, and the #{what} (#{Util.class_name(value)}) cannot be " \
            "copied to the loop (#{reason}): stop the threads of the job before it returns"
        end

        def copy_error(text, status, value)
          return Error.new(text) if status == :ok

          Error.new("#{text}; the exception was: #{value.message}").tap { |error| error.set_backtrace(value.backtrace) }
        end

        # The write end of the notification pipe, under @lock. The pipe and the
        # delivery thread are created at the first job of the process: a single
        # thread, which waits for I/O and not for Ractor messages. The child of
        # fork inherits the pipe but not the thread: at its first job it closes
        # the inherited copies, forgets the jobs of the parent and starts again,
        # and does not write its ids in the pipe of the parent. A new thread
        # inherits the handle_interrupt mask of the thread that creates it: if
        # background runs inside a :never mask, without :immediate the kill at
        # the process exit would stay deferred forever, and the process would
        # not exit.
        # rubocop:disable ThreadSafety/ClassInstanceVariable -- only from start, inside @lock.synchronize
        def channel
          unless @pid == Process.pid
            @signal&.each(&:close)
            @jobs.clear
            @signal = IO.pipe
            # rubocop:disable ThreadSafety/NewThread -- delivery of the results
            Thread.new(@signal.first) { |r| Thread.handle_interrupt(Object => :immediate) { dispatch(r) } }
            # rubocop:enable ThreadSafety/NewThread
            @pid = Process.pid # only with the thread alive: if Thread.new fails, the next job tries again
          end
          @signal.last
        end
        # rubocop:enable ThreadSafety/ClassInstanceVariable

        # Ruby writes "Ractor is experimental" (3.x) or
        # "Ractor API is experimental" (4.0) to stderr at the first successful
        # Ractor.new of the process: in a full-screen application the text goes
        # to the screen. With the category off at that moment Ruby no longer
        # writes it; a Ractor.new that fails does not consume the warning, so
        # the category is turned off at each Ractor.new. The lock serializes the
        # Ractor.new calls of several threads: without it, the second one would
        # read the category already turned off by the first one and would leave
        # it off (review of PR #49).
        def spawn(signal, id, flag, port, job, args)
          @warning_lock.synchronize do
            previous = Warning[:experimental]
            Warning[:experimental] = false
            begin
              Ractor.new(signal, id, flag, port, job, *args, &RUNNER)
            ensure
              Warning[:experimental] = previous
            end
          end
        end

        # Reads the ids from the pipe and delivers the ready jobs. A job that is
        # not ready yet waits in waiting without stopping the others, including
        # those of the other loops: as long as there is one, the thread looks at
        # the pipe every 0.2 ms ({pause}). An interruption that comes out of
        # Thread.new after the thread has been created leaves this thread
        # orphaned: channel closes its pipe at the next job, and the thread ends
        # without writing the backtrace to stderr, that is, on the screen (review
        # of PR #72).
        def dispatch(reader)
          waiting = {} # id => deadline: the id has arrived, the job is not ready yet
          loop do
            if waiting.empty? || IO.select([reader], nil, nil, pause(waiting))
              waiting[reader.read(8).unpack1("Q")] = Util.monotonic + 1
            end
            waiting.delete_if { |id, deadline| deliver_ready(id, deadline) }
          end
        rescue IOError
          raise unless reader.closed?
        end

        # Seconds between two looks at the jobs that are not ready. A job beyond
        # its deadline can wait for long: on Ruby 4.1 for the end of its Ractor,
        # on every version for a start stopped by a trap handler. A new id wakes
        # the thread at once anyway.
        def pause(waiting)
          now = Util.monotonic
          (waiting.each_value.any? { |deadline| deadline > now }) ? 0.0002 : 0.01
        end

        # true if the job with this id has been delivered or discarded, false if
        # it is not ready yet. A job without a Ractor waits for start, even
        # beyond the deadline: start adds the Ractor after Ractor.new, or
        # removes the job if the start fails (a long trap handler can keep it
        # stopped for more than 1 s). A job with the Ractor is delivered when
        # its copy is in the port ({settle}), or when the final value is ready
        # ({ready?}). An id without a job belongs to a job removed by start, and
        # is discarded.
        def deliver_ready(id, deadline)
          handle, ractor, port = @lock.synchronize { @jobs[id] }
          return true unless handle
          return false unless ractor

          message = received(handle, port) if port
          return false unless message || ready?(ractor, deadline)

          @lock.synchronize { @jobs.delete(id) }
          handle.deliver(*(message || final_value(ractor)))
          true
        end

        # The copy that the job has sent, or nil. Ruby builds the copy here, and
        # for a Hash it can call the hash method of the keys: an exception goes
        # to the job, because without the delivery thread no job of the process
        # would deliver any more. A cancelled job has no result to wait for: its
        # Ractor may never end, and {deliver} only removes it from the loop.
        def received(handle, port)
          return [:ok, nil] if handle.cancelled?

          port.receive(timeout: 0)
        rescue Exception => e # rubocop:disable Lint/RescueException
          [:error, e]
        end

        # On Ruby 4.0 value does not wait longer than the end of the block of
        # the job, which comes right after the id in the pipe. On Ruby 3.x take
        # is called only when the Ractor has ended: with the Ractor still alive
        # take waits, and two threads of the same Ractor that wait for a Ractor
        # at the same time hang (fact 4 of the study ICH-601), so a take or a
        # value of the application at the same moment would never return. No
        # method gives this state of a Ractor: inspect writes it at the end
        # ("#<Ractor:#2 file:line terminated>"). A thread that the job leaves
        # alive delays the end of the Ractor: at the deadline take is called
        # anyway, and the value is already there.
        #
        # On Ruby 4.1 value waits for the end of the Ractor: it is never called
        # before, not even at the deadline. alive? (new in 4.1) does not help:
        # it is false already at the end of the block. Without threads
        # ({settle}) the Ractor ends right after the id, except with a Fiber
        # scheduler that the job has left open: that job waits for its close.
        def ready?(ractor, deadline)
          return true if ractor.inspect.end_with?("terminated>")

          !ractor.respond_to?(:alive?) && (ractor.respond_to?(:value) || Util.monotonic > deadline)
        end

        # The message of the job: the final value of its Ractor. An error of
        # take or value reaches the job as an error: there is one delivery
        # thread per process, and it delivers the jobs of all the loops. The
        # value is nil if a thread of the job has killed the one of the Ractor
        # after the job: on Ruby 4.1 the kill arrives at the end of {settle}.
        def final_value(ractor)
          (ractor.respond_to?(:value) ? ractor.value : ractor.take) ||
            [:error, Error.new("background: the job has no result, because its thread was killed")]
        rescue Ractor::RemoteError => e
          [:error, e.cause || e]
        rescue Ractor::Error, Ractor::ClosedError => e # ClosedError is a StopIteration, not a Ractor::Error
          [:error, e]
        end
      end

      # {EventLoop#background} creates it: do not call it directly.
      #
      # @param loop [EventLoop]
      # @param on_result [Proc]
      # @param on_error [#call, nil]
      # @api private
      def initialize(loop, on_result, on_error)
        @loop = loop
        @on_result = on_result
        @on_error = on_error
        @lock = Mutex.new
        @state = :running # :running, :cancelled, :done
        @flag_memory = ::FFI::MemoryPointer.new(:uint8, 1) # zeroed
      end

      # Asks the job to stop and discards the result or the error: after cancel
      # neither the block of {EventLoop#background} nor on_error: is called. The
      # computation stops only if the job checks {Job.cancelled?}. Idempotent; a
      # job that has already been delivered stays as it is.
      #
      # @return [self]
      def cancel
        @lock.synchronize do
          return self unless @state == :running

          @state = :cancelled
          @on_result = @on_error = nil # the closures and their scope do not stay tied to the cancelled Job
        end
        @flag_memory.put_uint8(0, 1)
        self
      end

      # @return [Boolean] true after {#cancel}, if the result had not been
      #   delivered yet
      def cancelled? = @lock.synchronize { @state == :cancelled }

      # From {Job.start}, if the start exits with an exception: cancels the job,
      # and the cancellation byte is never freed, because the job may have
      # started already and may read it. It costs an allocation of 1 byte for
      # each background that fails or is interrupted.
      #
      # @return [self]
      # @api private
      def abandon
        cancel
        @flag_memory.autorelease = false
        self
      end

      # @return [String]
      def inspect = "#<#{self.class.name} #{@lock.synchronize { @state }}>"

      # The cancellation byte for the Ractor of the job: a shareable and
      # read-only pointer (a write raises).
      #
      # @return [FFI::Pointer]
      # @api private
      def flag = Ractor.make_shareable(::FFI::Pointer.new(@flag_memory.address))

      # From the delivery thread: passes the result to the thread of the loop.
      # The check of the cancellation is in the block of post: a cancel between
      # the arrival of the message and the iteration of the loop must take
      # effect, and the queue of post outlives run. With queue_limit the block
      # also enters a full queue ({EventLoop#post_result}): there is one
      # delivery thread per process, and a wait would stop the jobs of all the
      # loops.
      #
      # @param status [Symbol] :ok or :error
      # @param value [Object] the result, or the original exception of the job
      # @return [void]
      # @api private
      def deliver(status, value)
        @loop.post_result do
          @loop.forget_job(self)
          on_result, on_error = finish
          next unless on_result

          if status == :ok
            on_result.call(value)
          elsif value.is_a?(StandardError) && on_error
            on_error.call(value)
          else
            raise value
          end
        end
      end

      private

      # @return [Array(Proc, Object), nil] the callbacks, if the result must be
      #   delivered; the job no longer holds them
      def finish
        @lock.synchronize do
          next nil unless @state == :running

          @state = :done
          callbacks = [@on_result, @on_error]
          @on_result = @on_error = nil
          callbacks
        end
      end
    end
  end
end
