# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Wrapper operations in progress in the process, and physical closes that are
  # waiting.
  #
  # A close of {Context} or {Direct} called while a wrapper operation uses the C
  # pointers (from a +trap+ handler that then returns to the interrupted code,
  # or from another thread during a C call without the GVL) marks the root
  # closed for new calls at once, but defers the stop: the last operation that
  # exits runs it, in its own thread. The same applies to the +ncvisual_destroy+
  # of a {Visual#close} called inside an operation of the current thread (a
  # +trap+ handler, see {running_here?}), and to what the exit of a {Visual}
  # method does, on a visual closed during the method, inside its own operation
  # or inside another operation of the thread (ICH-668, ICH-682). There is a
  # single counter for the process because notcurses allows only one context.
  #
  # An object is in the queue at most once ({defer}); a repeated close, or the
  # at_exit hook, queues again a close that an asynchronous exception has
  # removed from the queue, and +release_native!+ runs the close only once.
  #
  # The objects that the context owns ({Plane#close}, {Plane#family_destroy},
  # {Widget#close}) use a second queue, +@later+ (ICH-540): when they are called
  # from a +trap+ handler that has interrupted an operation ({deferral} :fiber),
  # they queue their immediate form ({later}, +close_now+ and
  # +family_destroy_now+), which the main thread runs at the exit of the
  # outermost operation of the interrupted Fiber (an Enumerator can suspend a
  # Fiber inside an operation while the other Fibers of the thread open and
  # close others). The immediate form does not queue itself again, even if it
  # runs inside another handler. Until then the object stays open: there is no
  # half-done state to undo if the interrupted operation destroys the same
  # object, because the call, when it runs, checks again whether the object is
  # closed.
  #
  # Code that does not have the operation in progress on its own stack cannot
  # use +@later+: a Fiber or a thread created by the handler, an idle handler
  # while another thread is in an operation, a thread that is not the main one
  # ({deferral} :idle, ICH-725). The immediate form then goes into the first
  # queue as an {IdleJob} ({defer_idle}), and runs when no operation is in
  # progress in the process, in the thread whose exit empties the operations;
  # until then the object stays open. An IdleJob waits for the +@later+ calls
  # that are still pending, stays in the queue until it has finished, and its
  # error is a warning.
  #
  # No locks. Each update is a single C call (+<<+ and +pop+ of an Array for the
  # operations in progress, +[]=+ and +shift+ of an identity Hash for the
  # queue), which neither a trap handler nor a thread switch interrupts halfway:
  # with an integer and <tt>+= 1</tt>, on Ruby 3.1 an update was lost between
  # the main thread and the reader of a {Subprocess} stopped with Thread#kill.
  # The code that closes writes the closed state and the queue before it reads
  # the operations in progress; the code that exits removes its own operation
  # before it reads the queue: at least one of the two sees the other, and
  # +shift+ gives each entry of the queue to only one of them.
  #
  # == Exclusive gate (ICH-609)
  #
  # Two C calls of the wrapper do not overlap because they hold the GVL. A call
  # that releases it to wait for the terminal (the write of the frame) goes
  # through {exclusive}: it releases the GVL only if no other thread is inside a
  # wrapper operation, and meanwhile any other thread that enters {run} waits at
  # the entry. The operations that hold the GVL alternate as before: the wrapper
  # does not serialize the methods.
  #
  # State, next to the operations and the queue:
  # - +@gate+: a Mutex taken only with +try_lock+. It says who can write
  #   +@exclusive+; nobody waits for it, so a busy gate makes the call hold the
  #   GVL and does not stop anyone.
  # - +@exclusive+: the Thread inside a call without the GVL, or nil. Each {run}
  #   reads it: it is the only cost on the fast path.
  # - +@waiting+: one element for each thread stopped at the entry.
  # - +@handing+: one element for each thread that, at the end of its call
  #   without the GVL, hands the GVL over to the threads that wait (+hand_off+).
  #   Its operation stays in +@ops+, because it continues afterwards (a write by
  #   EGC still uses the pointer of the plane), but the thread that takes the
  #   gate does not count it (review of PR #51).
  #
  # Protocol, with the same indivisible steps as the counter. A thread that
  # enters {run} writes its operation, then reads +@exclusive+: if it belongs to
  # another thread, it removes its operation, waits and starts again. A thread
  # that wants the exclusive access is already inside a {run}: it takes +@gate+,
  # writes +@exclusive+, then counts the operations; if its own is the only one
  # it releases the GVL, otherwise it frees the gate and holds the GVL. At least
  # one of the two sees the other: while a thread is in the C code without the
  # GVL, no other thread is in the body of a {run}.
  #
  # The owner is the Thread, not the Fiber: an internal callback of the wrapper
  # (:marginalized, :placewithin) called by the C code inside the exclusive call
  # re-enters {run} from the same thread and passes, also on Ruby 3.1, where
  # {Util.blocking} runs it in a new Fiber. A user callback never runs with the
  # gate closed (veto of {exclusive}): it could wait for another thread that
  # uses the wrapper. The threads that wait use +sleep+, which also works in a
  # +trap+ handler (Mutex#lock raises ThreadError there), and they do not count
  # as an operation in progress: they do not prevent the exclusive access of the
  # next render and do not defer the close of the context, except for the thread
  # that waits inside +hand_off+: its operation stays in progress and defers the
  # close (+@handing+). A child created with +fork+ (Process._fork) starts again
  # with an empty gate: the thread that held it does not exist in the child.
  #
  # The measurements are in benchmark/gvl/ (study ICH-602): run.rb for the
  # pauses of the other threads, facts.rb with the counters of gate.rb for the
  # gate.
  #
  # @api private
  module Guard
    # How often, in seconds, a thread that waits at the entry reads the gate
    # again.
    WAIT_STEP_S = 0.0002
    # For how many seconds at most the exclusive thread, at the end of the call,
    # hands the GVL over to the threads that have waited: without this, in a
    # tight render loop the threads that wait never get in.
    HAND_OFF_S = 0.002
    HAND_OFF_STEP_S = 0.0001
    # Fiber-local key (Thread#[]): in the new blocking Fiber of {blocking} (Ruby
    # 3.1 with a scheduler), the Fiber of the operation, whose run is not on the
    # stack of the new Fiber.
    OP_FIBER = :notcurses_guard_op_fiber
    private_constant :WAIT_STEP_S, :HAND_OFF_S, :HAND_OFF_STEP_S, :OP_FIBER

    # rubocop:disable ThreadSafety/ClassInstanceVariable, ThreadSafety/MutableClassInstanceVariable -- state of the
    # process, updated without interruption points
    @ops = [] # one element per operation in progress
    @pending = {}.compare_by_identity # queued closes, in order of arrival: object => true
    @gate = Mutex.new
    @exclusive = nil
    @waiting = [] # one element per thread stopped at the entry
    @handing = [] # one element per thread inside hand_off: its operation continues afterwards
    @later = [] # [Fiber, call] deferred by a trap handler of the main thread (ICH-540)

    # Close of an object of the context, deferred until no operation is in
    # progress in the process ({defer_idle}, ICH-725). The job is the immediate
    # form of the close (+close_now+, +family_destroy_now+), which checks again
    # by itself whether the object is already closed. The code that runs the job
    # is not the code that asked for the close: an error of the wrapper becomes
    # a warning and does not leave the unrelated operation that empties the
    # queue.
    class IdleJob
      # The last {Guard.later} call in the queue at the time of the request (or
      # nil): the job waits only for the calls requested before it.
      # @return [Array, nil]
      attr_accessor :after

      def initialize(&job)
        @job = job
        @claims = [] # requests to run the job: only the first one runs it
      end

      # Runs the job and removes it from the queue. After an asynchronous
      # exception the job stays in the queue, for the exit of the next
      # operation: the job checks again whether the object is already closed.
      # Each request removes its entry from +@claims+ with a single C call, the
      # first of the ensure: an asynchronous exception, which arrives on return
      # from a C call, does not leave the job assigned to a finished run.
      #
      # @return [Boolean] false if another thread is running it
      # @raise [Exception] an asynchronous exception that arrived during the job
      def release_native!
        claim = Object.new
        done = false
        begin
          @claims << claim
          return false unless @claims.first.equal?(claim)

          begin
            @job.call
          rescue ClosedError
            nil
          rescue Error => e
            warn "notcurses: chiusura rinviata fallita: #{e.message} (#{e.class})"
          end
          done = true
        ensure
          @claims.delete(claim)
          Guard.forget(self) if done
        end
        true
      end
    end

    class << self
      # @return [Integer] wrapper operations in progress
      def busy = @ops.size

      # Runs the block as an operation in progress: a close requested during the
      # block happens at its exit (or at the exit of the last operation still in
      # progress). If another thread is in a call without the GVL ({exclusive}),
      # it first waits for that call to finish. At the exit of the outermost
      # operation of the main thread it runs the calls deferred with {later}.
      #
      # @return [Object] the value of the block
      # @raise [Exception] the exception of the block, or the error of the close
      #   or of the deferred call run at the exit
      def run
        @ops << true
        counted = true
        begin
          while (owner = @exclusive) && !owner.equal?(Thread.current)
            # a thread that waits is not an operation in progress: as at the exit, it first removes its own, then reads
            # the queue
            counted = false # rubocop:disable Lint/UselessAssignment -- read by the ensure if an exception arrives here
            @ops.pop
            settle(nil) if @ops.empty? && !@pending.empty?
            wait_gate
            @ops << true
            counted = true
          end
          yield
        rescue Exception => e # rubocop:disable Lint/RescueException
          failed = e
          raise
        ensure
          if counted # only once per call, even if the ensure runs again
            counted = false # rubocop:disable Lint/UselessAssignment -- read by an ensure that runs again
            @ops.pop
            settle(failed) if @ops.empty? && !@pending.empty?
          end
          resume(failed) unless @later.empty?
        end
      end

      # Runs the block, from inside a {run} of the thread, and tells it whether
      # the C call can release the GVL. With enabled the block runs inside
      # {Util.blocking} and <tt>Thread.handle_interrupt(Object => :never)</tt>:
      # an asynchronous exception (Thread#raise, Timeout) arrives at its exit,
      # after the return value of the C function; without this, it would arrive
      # inside ruby-ffi on return from the C function, and the value would be
      # lost. When it is nested in another operation of the same thread, when
      # the gate is busy or when another thread is inside the wrapper, free is
      # false: the call holds the GVL. On Ruby 3.1 with a scheduler the block
      # runs in a new Fiber, which records the Fiber of the operation for
      # {running_here?} and {later}.
      #
      # The gate closes only around a C call that cannot call a user Ruby
      # callback: a callback that waits for another thread that uses the wrapper
      # would stay stopped forever (review of PR #50). veto says whether the
      # call can do so; it is read before the gate and again with the gate
      # closed, after the count: the code that registers a callback does it
      # inside a {run}, so either it is still inside (free is false) or the veto
      # is already true.
      #
      # @param enabled [Boolean] false = free is false and the block runs as
      #   before (Context.new with release_gvl: false)
      # @param veto [#call, nil] true = the C call can call a user Ruby
      #   callback: free is false
      # @yieldparam free [Boolean] true = no other thread is inside the wrapper,
      #   and none enters until the block returns
      # @return [Object] the value of the block
      # @raise [Exception] the exception of the block
      def exclusive(enabled, veto: nil)
        return yield false unless enabled && !veto&.call

        blocking do
          Thread.handle_interrupt(Object => :never) do
            nested = @gate.owned? # nested in the same Fiber: the gate already belongs to this thread
            free = false
            begin
              if !nested && @gate.try_lock
                @exclusive = Thread.current # first the flag...
                # ...then the operations in progress (only mine, besides the threads that hand the gate over) and the
                # veto
                free = @ops.size - @handing.size == 1 && !veto&.call
                leave_gate unless free
              end
              yield free
            ensure
              # based on the state, not on free: an exception that arrives after try_lock does not leave the gate closed
              if !nested && @gate.owned?
                leave_gate
                hand_off unless @waiting.empty?
              end
            end
          end
        end
      end

      # {Util.blocking} for the code that runs inside an operation of the
      # thread: the C call of {exclusive} and the callbacks called by the C code
      # ({Util.guard}). On Ruby 3.1 with a scheduler the run of the operation is
      # not on the stack of the new blocking Fiber: the first thing the block
      # does is to write the Fiber of the operation in OP_FIBER, which
      # {running_here?} and {later} read. The loop of EventLoop, outside the
      # operations, uses {Util.blocking}.
      #
      # @return [Object] the value of the block
      # @raise [Exception] the exception of the block
      def blocking
        op_fiber = Fiber.current
        Util.blocking do
          Thread.current[OP_FIBER] = op_fiber unless Fiber.current.equal?(op_fiber) # first of all: see OP_FIBER
          yield
        end
      end

      # Queues the physical close of obj (+release_native!+). The caller has
      # already marked obj closed for new calls. An object already in the queue
      # does not enter a second time: the exit of each method on a visual that
      # is closed and not yet destroyed asks for the close again (ICH-682). The
      # check and the insertion are a single C call: a +trap+ handler does not
      # run between the two.
      #
      # @param obj [Context, Direct, Visual]
      # @return [nil]
      def defer(obj)
        @pending[obj] = true
        nil
      end

      # true if the current thread is inside a wrapper operation: for example a
      # +trap+ handler that has interrupted {run}. It reads the stack of the
      # Fiber, so only its callers pay the cost ({Visual#close} and the exit of
      # a {Visual} method on a closed visual); in the new Fiber of {blocking} on
      # Ruby 3.1 it reads the mark of blocking. A +trap+ handler that runs in
      # the +ensure+ of a {run}, after it has removed its operation, still sees
      # its frame: the answer can be true, and the close stays in the queue
      # until the exit of the last operation of the process (accepted window,
      # like the others of the +trap+ handlers).
      #
      # @param own [Integer] number of {run} calls of the caller that do not
      #   count: for example 1 for the exit of {Visual#stream}, which opens its
      #   {run} right before it occupies the visual (ICH-668)
      # @return [Boolean]
      def running_here?(own: 0)
        return false if @ops.size <= own
        return true if Thread.current[OP_FIBER]

        caller_locations.count { |l| l.path == __FILE__ && l.base_label == "run" } > own
      end

      # How the current caller must close an object of the context
      # ({Plane#close}, {Plane#family_destroy}, {Widget#close}):
      # - nil: at once. No operation is in progress, or the caller is the main
      #   thread outside the +trap+ handlers (also inside an operation), or a
      #   thread that is not the main one with only its own operations in
      #   progress.
      # - :fiber: the caller is a +trap+ handler with the interrupted operation
      #   on its stack ({running_here?}): the close goes into {later} (ICH-540).
      #   This also applies in an idle handler inside an operation opened by the
      #   handler itself: for this reason, when the wrapper closes an object
      #   inside one of its own operations it uses the immediate close
      #   (+close_now+; for example +drop_planes+ closes the widgets before it
      #   destroys their planes).
      # - :idle: there is an operation in progress that is not on the stack of
      #   the caller, and the caller is in a +trap+ handler (a new Fiber created
      #   by the handler, or an idle handler while another thread is in an
      #   operation) or in a thread that is not the main one (including one
      #   created by a handler): the close goes into {defer_idle} (ICH-725).
      #
      # Ruby does not say whether the code is in a trap: there Mutex#synchronize
      # raises ThreadError, even on a new Mutex (behavior tested from Ruby 3.1
      # to 4.0, not documented). The answer follows the Fiber: a Fiber created
      # outside the handler and resumed inside the handler does not appear to be
      # in a trap, and closes at once (accepted limit, in the YARD of
      # {Plane#close}).
      #
      # @return [Symbol, nil]
      def deferral
        return nil if @ops.empty?

        if Thread.current.equal?(Thread.main)
          begin
            return Mutex.new.synchronize { nil }
          rescue ThreadError
            return running_here? ? :fiber : :idle
          end
        end
        return nil if Thread.current[OP_FIBER] # blocking Fiber of Ruby 3.1: inside an operation of this thread

        own = caller_locations.count { |l| l.path == __FILE__ && l.base_label == "run" }
        (@ops.size > own) ? :idle : nil
      end

      # Queues the close of an object of the context, which runs when no
      # operation is in progress in the process, from the thread whose exit
      # empties the operations (ICH-725). It does not enter {run}: a thread
      # created by a +trap+ handler during a call without the GVL of the main
      # thread would wait there for the gate, with the main thread stopped in
      # the join. The same job does not enter twice (see {defer}).
      #
      # @param job [IdleJob] always the same one for the same close
      # @return [nil]
      # @raise [Exception] an asynchronous exception that arrived during the
      #   close, if no operation is in progress
      def defer_idle(job)
        # a repeated request keeps the place of the first one, still in the queue
        job.after = @later.last unless @pending.key?(job)
        @pending[job] = true
        settle_if_idle
      end

      # Removes from the queue a job that has run.
      #
      # @param job [IdleJob]
      # @return [nil]
      def forget(job)
        @pending.delete(job)
        nil
      end

      # Queues a call that the main thread runs at the exit of the outermost
      # operation of the current Fiber, that is, the one interrupted by the
      # handler (see {deferral}). The call checks again by itself whether the
      # object is already closed.
      #
      # @return [nil]
      def later(&job)
        @later << [Thread.current[OP_FIBER] || Fiber.current, job]
        nil
      end

      # Runs the queued closes if no operation is in progress.
      #
      # @return [nil]
      # @raise [Exception] the error of a close
      def settle_if_idle
        settle(nil) if @ops.empty? && !@pending.empty?
        nil
      end

      # In the child of a fork: the gate becomes empty again. The thread that
      # held it in the parent does not exist in the child, and each {run} would
      # wait for it forever.
      #
      # @return [nil]
      def reset_gate_after_fork
        @gate = Mutex.new
        @exclusive = nil
        @waiting = []
        @handing = []
        nil
      end

      private

      def leave_gate
        @exclusive = nil # first of all: the threads that wait read only this
        @gate.unlock
      end

      # Waits for another thread to finish its call without the GVL. sleep and
      # not Mutex#lock: it also works in a trap handler.
      def wait_gate
        @waiting << true
        begin
          sleep WAIT_STEP_S while (owner = @exclusive) && !owner.equal?(Thread.current)
        ensure
          @waiting.pop
        end
      end

      # Hands the GVL over until the threads that have waited at the entry are
      # in, for HAND_OFF_S at most. Meanwhile the operation of this thread is in
      # +@handing+ (the C function has already returned), which {exclusive} does
      # not count: a thread that enters can in turn have the exclusive access,
      # for example the block of an FdPlane that renders. Then this thread
      # leaves +@handing+ and waits, in +@handing+ again, if in the meantime
      # another thread is in a call without the GVL. The operation stays in
      # +@ops+, so no deferred close happens: the operation continues after the
      # call, and a write by EGC still uses the pointer (review of PR #51).
      #
      # An exception that the mask of {exclusive} does not defer (a trap handler
      # that raises, the Interrupt of a signal on Ruby 3.1-3.3) can arrive after
      # any C call: the handing flag changes right before each write of
      # +@handing+, so the ensure removes the element only if it is there
      # (review of PR #51).
      def hand_off
        handing = false
        begin
          handing = true # the flag right before the C call: an exception arrives only after the call
          @handing << true
          limit = Util.monotonic + HAND_OFF_S
          sleep HAND_OFF_STEP_S until @waiting.empty? || Util.monotonic > limit
          loop do
            handing = false
            @handing.pop # before reading the gate: a thread that takes it later counts this operation
            break unless (owner = @exclusive) && !owner.equal?(Thread.current)

            handing = true
            @handing << true
            wait_gate
          end
        ensure
          @handing.pop if handing
        end
      end

      # With failed (an exception already in flight from the block) the error of
      # a close becomes a warning: it does not replace that exception.
      #
      # An {IdleJob} stays in the queue until it has finished, and removes
      # itself: an asynchronous exception that arrives before or during the
      # close does not lose the request. If another thread is running it, the
      # loop stops.
      def settle(failed)
        while @ops.empty? && (obj = ready)
          begin
            if obj.is_a?(IdleJob)
              break unless obj.release_native!
            elsif @pending.delete(obj) # delete: only one run per object
              obj.release_native!
            end
          rescue Exception => e # rubocop:disable Lint/RescueException
            raise unless failed

            warn "notcurses: chiusura rinviata fallita: #{e.message} (#{e.class})"
            break
          end
        end
      end

      # The next close of +@pending+ to run. An {IdleJob} waits for the {later}
      # calls requested before it and still in the queue ({IdleJob#after}): the
      # two queues keep the order of the requests of the same handler, for
      # example the close of a widget and the family_destroy of its ancestor, in
      # either order. This holds if no other thread is inside an operation:
      # otherwise each {IdleJob} waits for that thread and the {later} calls do
      # not, including the ones requested afterwards (limit in the YARD of
      # {Plane#family_destroy}). +keys+ is a copy: a +trap+ handler can write
      # the queue during the search.
      def ready
        return @pending.first&.first if @later.empty?

        @pending.keys.find { |obj| !obj.is_a?(IdleJob) || !@later.include?(obj.after) }
      end

      # Runs the {later} calls, only in the main thread, at the exit of the
      # outermost operation of their Fiber: inside a nested operation (also that
      # of the deferred call itself, which opens its own) or in a handler that
      # has interrupted an operation, there is another run on the stack. It
      # stops in front of the call of another Fiber that is still alive: the
      # operation of that Fiber can be suspended (an Enumerator), and the calls
      # after it wait with it, in the order of the queue. A call leaves the
      # queue after it has run: an asynchronous exception between the two makes
      # it run again, and the call checks again whether the object is closed; an
      # asynchronous exception during the call removes it from the queue, like
      # an error of the call itself. A ClosedError means that the object is
      # already closed. An error does not stop the calls after it: it is raised
      # at the end, and the errors that follow become warnings, as they all do
      # with failed (an exception already in flight) and as in settle. After
      # each call, each {IdleJob} that was waiting for it ({ready}) runs, before
      # the next call.
      def resume(failed)
        # before reading the stack, which is expensive: the call of a suspended Fiber can stay at the head for long
        return unless Thread.current.equal?(Thread.main) && runnable?(@later.first)

        # on Ruby 3.1-3.3, with an exception in flight, the ensure of run has its own frame ("ensure in run")
        runs = caller_locations.count do |l|
          l.path == __FILE__ && l.base_label == "run" && !l.label.start_with?("ensure in ", "rescue in ")
        end
        return if runs > 1

        error = nil
        while runnable?(entry = @later.first)
          job = entry.last
          begin
            job.call
          rescue ClosedError
            nil
          rescue Exception => e # rubocop:disable Lint/RescueException
            if failed || error
              warn "notcurses: chiusura rinviata fallita: #{e.message} (#{e.class})"
            else
              error = e
            end
          end
          @later.shift
          # each IdleJob that was waiting for this call, before the next call and even if this call has raised: the
          # error is the one recorded here, not $!, which inside a rescue of the caller is an exception already handled
          settle(failed || error) if @ops.empty? && !@pending.empty?
        end
        raise error if error
      end

      # true if the queued call (a [Fiber, call] entry of {later}) can run in
      # the current Fiber: it belongs to this Fiber, or its own Fiber has
      # finished.
      def runnable?(entry)
        return false unless entry

        fiber = entry.first
        fiber.equal?(Fiber.current) || !fiber.alive?
      end
    end
    # rubocop:enable ThreadSafety/ClassInstanceVariable, ThreadSafety/MutableClassInstanceVariable
  end

  # Resets the gate of {Guard} in the child of every fork (Process._fork, Ruby
  # >= 3.1). Process.daemon does not go through Process._fork, but with an open
  # context it raises an error before the fork (DaemonGuard in context.rb).
  # @api private
  module GuardForkReset
    # @return [Integer] the value of Process._fork (0 in the child, the pid of
    #   the child in the parent)
    def _fork
      pid = super
      Guard.reset_gate_after_fork if pid.zero?
      pid
    end
  end
  private_constant :GuardForkReset
  Process.singleton_class.prepend(GuardForkReset)
end
