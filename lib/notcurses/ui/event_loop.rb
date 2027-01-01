# frozen_string_literal: true

module Notcurses
  module UI
    # Timer of an {EventLoop}, created by {EventLoop#after} or
    # {EventLoop#every}: a deadline that the loop checks at each iteration, not
    # a thread and not a sleep. The block runs in the thread of the loop.
    class Timer
      # @return [Float, nil] seconds between two executions; nil for a timer of
      #   {EventLoop#after}
      attr_reader :interval

      # @return [Float] deadline, on the CLOCK_MONOTONIC clock
      # @api private
      attr_accessor :deadline

      # @return [Integer] creation order: decides between two equal deadlines
      # @api private
      attr_reader :seq

      # {EventLoop} creates it: do not call it directly.
      #
      # @param deadline [Float] first deadline (CLOCK_MONOTONIC)
      # @param interval [Float, nil] seconds between two executions, nil = once
      # @param seq [Integer] creation order
      # @param block [Proc] block to run, receives the timer
      # @param internal [Boolean] deadline of a wait of the Fiber scheduler of
      #   run: it does not count as work of the iteration
      # @api private
      def initialize(deadline, interval, seq, block, internal: false)
        @deadline = deadline
        @interval = interval
        @seq = seq
        @block = block
        @active = true
        @internal = internal
      end

      # Stops the timer: the block is no longer called. Idempotent.
      #
      # @return [self]
      def cancel
        @active = false
        self
      end

      # @return [Boolean] true as long as the block can still be called
      def active? = @active

      # @return [Boolean] true for the deadline of a wait of the Fiber scheduler
      #   of run
      # @api private
      def internal? = @internal

      # Runs the block. A timer of {EventLoop#after} becomes inactive before the
      # block.
      #
      # @return [void]
      # @api private
      def fire
        @active = false if @interval.nil?
        @block.call(self)
      end

      # @return [String]
      def inspect
        format("#<%<cls>s %<kind>s%<state>s>", cls: self.class.name, kind: @interval ? "every #{@interval}s" : "once",
          state: @active ? "" : " (stopped)")
      end
    end

    # Event loop: waits for the input of the terminal, the blocks of the other
    # threads ({#post}) and the timers, delivers each event and renders the
    # screen at most once per iteration. It is used on its own, or through
    # {App}, which adds components and focus.
    #
    # One iteration of {#run}: +IO.select+ on the pipe of the input thread of
    # the context (which reads the keys from notcurses, see {#run}) and on a
    # wake-up pipe, with the timeout of the first timer; then, in this order,
    # the signaled resize, all the input that is ready, the blocks of {#post},
    # the expired timers, and a {Context#render} if the iteration has delivered
    # something. {#run} also renders the screen at startup. The first iteration
    # of each {#run} does not wait: it delivers at once the events that the
    # previous run has left (when it exited with {#stop} or with an exception).
    #
    # Threads. The handlers, the timers and the blocks of {#post} run in the
    # thread that runs {#run}. Only that thread calls notcurses, except for the
    # input thread of the context, which during run reads the keys with
    # +notcurses_getvec+ (notcurses allows it in parallel with the render; see
    # {Context#get}). {#post}, {#try_post} and {#stop} are the only methods for
    # the other threads and for the +trap+ handlers (they use a Queue and a byte
    # on the pipe, without waiting for a Mutex, which cannot be used in a trap).
    # With queue_limit ({#initialize}) the queue of {#post} has a limit, and a
    # producer faster than the loop waits (see {#post}). The other methods must
    # be called from the thread of the loop, or before {#run}. The loop does not
    # add locks: another thread that calls notcurses during {#run} does so at
    # the same time as the loop. For +FdPlane+ and +Subprocess+ the block of the
    # reader thread passes the data with {#post} (see {LogView}). The render
    # releases the GVL while it writes the frame, if no other thread is inside
    # the wrapper (release_gvl: of {Context#initialize}): the other Ruby threads
    # run, but the tasks of {#async} stay stopped until the end of the render,
    # because the Fiber scheduler does not see the FFI calls.
    #
    # Resize. If the context does not have the SIGWINCH handler of notcurses
    # ({Context#no_winch_sighandler?}, the default), {#run} installs
    # +trap('WINCH')+ and removes it at the end: the handler wakes up the loop,
    # which calls {Context#refresh} and the handlers of {#on_resize}. With the
    # handler of notcurses the loop reacts instead to {Key::RESIZE}, which
    # notcurses 3.0.18 queues only when other input arrives. In both cases, if
    # after a render the size has changed (missed resize), the next iteration
    # applies it. The handlers run only if the size changes.
    #
    # Terminal smaller than the margins of the context (margins: of
    # {Context#initialize}). The loop skips the drawing and continues: input,
    # timers and tasks run, the handlers of {#on_resize} do not. The drawing
    # resumes, with the updates that arrived in the meantime, at the resize that
    # makes the terminal large enough again. Until then the screen stays frozen,
    # but keys and clicks reach the components: for example Enter activates the
    # {Button} with the focus. If user code calls {Context#render} or
    # {Context#refresh} in a handler, a timer or a task, {TerminalTooSmallError}
    # propagates out of {#run} like any other exception.
    #
    # Ctrl+Z and fg. Without the handler of notcurses, its SIGCONT handler,
    # which redraws the whole screen after the process resumes, is missing too:
    # in that case {#run} also installs +trap('CONT')+, with the same rules as
    # WINCH. After fg the loop calls {Context#refresh}, which removes from the
    # screen the text written by the shell; the handlers of {#on_resize} run
    # only if the size has changed. With the handler of notcurses, {#on_input}
    # receives {Key::SIGNAL} instead. While the process is stopped the terminal
    # stays in the mode of notcurses (alternate screen, mouse tracking):
    # notcurses 3.0.18 does not handle SIGTSTP.
    #
    # The loop does not listen to a context that discards the input
    # ({Context#drain_input?}): it serves only timers, {#post} and resize.
    #
    # Tasks. During {#run} the loop is also the Fiber scheduler of the thread:
    # {#async} creates a {Task}, a Fiber that starts at once and runs until its
    # first wait, and that can be stopped ({Task#stop}) and waited for
    # ({Task#wait}); +Fiber.schedule+ in a handler creates a task without the
    # {Task} object. When a task waits for I/O (a pipe, a socket), +sleep+, a
    # Queue, a Mutex or +Timeout.timeout+, the loop continues to deliver events,
    # and resumes the task in the iteration in which the wait ends. The handlers
    # stay on the Fiber of the loop, which is blocking: inside a handler +sleep+
    # and I/O stop the loop as they do without tasks, even in a Fiber that the
    # handler resumes with resume (for example +Enumerator#next+), and a
    # +Fiber.schedule+ called in such a Fiber starts in the next iteration. A
    # task that reads a stream that is always ready never waits, and stops the
    # loop until it yields with {Task#pass} (or +sleep(0)+). When run exits, the
    # tasks that are still waiting receive {Task::Stop}, which does not inherit
    # from StandardError, and their ensure clauses run; for a nested run this
    # happens when the outer run exits (see {#run}).
    #
    # Computation. A task shares the time of the thread of the loop, and a heavy
    # computation stops the loop anyway: {#background} runs the computation in a
    # Ractor, on another core, and delivers the result to the loop.
    #
    # Closing an IO that a task waits on. On Ruby 4.0 a close from another task
    # or from another thread raises IOError in the task; a close from a handler
    # raises Error and leaves the IO open, because close would wait forever for
    # the end of the operation of the task. On Ruby 3.1-3.4 do not close that IO
    # from the thread of the loop: because of a Ruby defect, close leaves the
    # wait of the task linked to the memory of the close call, and when the task
    # leaves the wait the process can crash (segmentation fault with Ruby
    # 3.4.12). Close it after the task has stopped waiting on it.
    #
    # @example
    #   Notcurses::Context.open do |nc|
    #     ev = Notcurses::UI::EventLoop.new(nc)
    #     ev.on_key('q') { ev.stop }
    #     ev.every(1) { nc.stdplane.putstr(Time.now.strftime('%T'), y: 0, x: 0) }
    #     ev.run # => :stop, :eof or :interrupt
    #   end
    class EventLoop
      MOD_CTRL = FFI::NCKEY_MOD_CTRL
      MOD_ALT = FFI::NCKEY_MOD_ALT
      MOD_SHIFT = FFI::NCKEY_MOD_SHIFT
      MOD_OTHER = FFI::NCKEY_MOD_META | FFI::NCKEY_MOD_SUPER | FFI::NCKEY_MOD_HYPER
      MOD_LOCKS = FFI::NCKEY_MOD_CAPSLOCK | FFI::NCKEY_MOD_NUMLOCK
      # the signals that notcurses raises for Ctrl+C, Ctrl+Z and Ctrl+\
      # (in.c:506-516)
      LINE_SIGNALS = {"C".ord => "INT", "Z".ord => "STOP", "\\".ord => "QUIT"}.freeze
      # id with which each signal key arrives: without Ctrl notcurses does not make it uppercase, and the repeat and the
      # release of a held key arrive without Ctrl if the user releases Ctrl first
      SIGNAL_KEYS = {"C".ord => "C".ord, "c".ord => "C".ord, "Z".ord => "Z".ord, "z".ord => "Z".ord,
                     "\\".ord => "\\".ord}.freeze
      # The ids that the input thread passes to line_signal: C, Z and \ always, c and z only while the key is held
      # (held, {Context#held_signal_keys}). Each filtered event costs an Input and slows down the emptying of the queue:
      # a burst of c or z must not lose the Ctrl+C sooner than a burst of other letters does.
      SignalIds = Struct.new(:held) do
        def key?(id)
          key = SIGNAL_KEYS[id]
          !key.nil? && (key == id || held.key?(key))
        end
      end
      private_constant :MOD_CTRL, :MOD_ALT, :MOD_SHIFT, :MOD_OTHER, :MOD_LOCKS, :LINE_SIGNALS, :SIGNAL_KEYS, :SignalIds

      # @return [Context]
      attr_reader :context

      # @param context [Context] open context
      # @param queue_limit [Integer, nil] maximum number of {#post} blocks in
      #   the queue: beyond it, the other threads wait. nil (the default) leaves
      #   the queue without a limit
      # @raise [TypeError] if context is not a Context, or queue_limit is not an
      #   Integer or nil
      # @raise [ArgumentError] if queue_limit is not between 1 and 2**31 - 1
      # @raise [ClosedError] if the context is closed
      def initialize(context, queue_limit: nil)
        raise TypeError, "context must be Notcurses::Context, not #{context.class}" unless context.is_a?(Context)

        Util.integer!(queue_limit, "queue_limit", 1..Util::NONNEG_INT.max) unless queue_limit.nil?
        context.to_ptr
        @context = context
        @queue_limit = queue_limit
        @queue = queue_limit ? SizedQueue.new(queue_limit) : Queue.new
        @loop_thread = nil # the thread of the last run: its posts do not wait
        @timers = []
        @seq = 0
        @key_bindings = []
        @input_handlers = []
        @resize_handlers = []
        @running = false
        @line_signals = false
        @stop_requested = false
        @resize_requested = false
        @wake_w = nil
        @scheduler = nil # Scheduler during run, if run has installed it
        @tasks = [] # Tasks of async created outside run: they start when run starts
        @jobs = {} # Jobs of background not delivered yet: they receive cancel when run exits
        @dirty = false # work of an iteration that is not rendered yet
        @frame = 0.0
        @last_render = 0.0
      end

      # Runs the loop in the current thread until {#stop}, the end of the input
      # ({Key::EOF}) or an Interrupt. To receive Ctrl-C as an Interrupt (with
      # the default no_quit_sighandlers: true of the context) the loop must run
      # in the main thread. An exception of a handler propagates out of run
      # after run has removed the traps and closed the wake-up pipe. If a
      # handler closes the context, run exits at the end of the iteration.
      #
      # Control keys. By default the terminal consumes Ctrl+S and Ctrl+Q (flow
      # control, IXON) and turns Ctrl+C, Ctrl+Z and Ctrl+\ into signals (ISIG):
      # Ctrl-C makes run exit with :interrupt. With no_flow_control: true Ctrl+S
      # and Ctrl+Q reach {#on_key}; with no_linesigs: true Ctrl+C, Ctrl+Z and
      # Ctrl+\ reach it, and Ctrl-C no longer stops the loop: the application
      # needs an exit key of its own. run touches only the flags that are on at
      # startup, and at the end, even after an exception, it turns them on
      # again: the terminal goes back to its state before run. If a handler has
      # closed the context, notcurses has already restored the terminal and run
      # does not touch it. run reads and changes IXON and ISIG on the terminal
      # from which notcurses reads the keys (stdin if it is a tty, otherwise
      # /dev/tty).
      #
      # With the kitty keyboard protocol (Kitty, Ghostty) Ctrl+C arrives as a
      # sequence and not as a byte, and the terminal does not raise the signal.
      # notcurses would raise it, from a flag of its own that stty does not
      # change, only with Ctrl alone and also for the repeat and the release: at
      # startup run takes this duty away from notcurses
      # ({Context#linesigs_disable}, then it restores ISIG to its previous
      # state), if the flag is on ({Context#linesigs_flag?}). During run an
      # input thread of the context reads the keys as soon as they arrive, even
      # while a handler, a timer or a block of {#post} occupies the loop. With
      # ISIG on, the thread immediately raises the same signal (SIGINT, SIGSTOP,
      # SIGQUIT) in the process, once per press, and the loop does not deliver
      # these keys (with or without CapsLock and NumLock, and not even the
      # repeats and the releases). The repeat and the release of the key that
      # raised the signal do not reach later runs either, even with no_linesigs,
      # even those of another EventLoop on the same context, even after another
      # signal key has been pressed, even if the user releases Ctrl before the
      # key. The same applies to the Ctrl+C of xterm with modifyOtherKeys
      # ("\e[27;5;99~"). The control bytes (0x03 with a remapped intr, input
      # from a pipe) arrive as keys instead, also with kitty. run reads ISIG
      # only at startup: stty, {Context#linesigs_disable} or
      # {Context#linesigs_enable} during run do not change the choice
      # ({Context#linesigs_enable} gives the duty back to notcurses: two signals
      # per press); to receive the keys, no_linesigs is required.
      #
      # The input thread keeps the queue of notcurses (8192 events) empty. Two
      # limits: the thread needs the GVL to read, so a handler that holds it
      # (Ruby code holds it for a time slice of 100 ms, a C call that does not
      # release it holds it for its whole duration) delays the signal, and if
      # more than 8192 keys arrive in the meantime notcurses discards the extra
      # ones, Ctrl+C included, without a signal; notcurses delivers the events
      # (+notcurses_getvec+, about 1.5 µs each) more slowly than it queues them,
      # so even with the thread free a long burst can fill the queue. In the
      # tests on a fake pty, on an idle machine, 10000 keys in one burst did not
      # lose anything; with other processes that occupied the CPU even the
      # Ctrl+C after 10000 keys was lost, rarely, and with 20000-50000 keys,
      # under load, in about one test run out of six.
      #
      # A second Ctrl+C (or another asynchronous exception) while run cleans up
      # arrives at the end of the cleanup: run raises Interrupt instead of
      # returning :interrupt, with the terminal, the traps and the input thread
      # already back in order. On Ruby 3.1, 3.2 and 3.3 the Interrupt of a
      # signal cannot be deferred: it interrupts the cleanup, which starts again
      # (its steps are idempotent) and finishes before run raises the Interrupt.
      # Limit of these versions (ICH-539): a second signal delivered after the
      # interruption, before the cleanup starts again, makes run exit with the
      # Interrupt and skips the remaining steps. Depending on the step that was
      # interrupted, the WINCH and CONT traps of run stay installed, the wake-up
      # pipes stay open, ISIG or IXON do not go back to their previous state,
      # and {#running?} stays true: a new run of the same loop raises Error, and
      # another EventLoop is needed. This takes two signals, the second one
      # within a few steps of code: in the tests with 200 signals 0.2 ms apart
      # the window was never seen.
      #
      # After run the flag of notcurses stays off: outside run a Ctrl+C of kitty
      # raises no signals and stays in the queue, and the input thread of the
      # next run handles it when it reads it. {Context#linesigs_enable} gives
      # the duty back to notcurses, with the repeats and the releases. With a
      # context that discards the input ({Context#drain_input?}) run does not
      # read the keys and leaves the duty to notcurses, which discards the key
      # and raises the signal. Limits of notcurses 3.0.18: without a terminal
      # (input from a pipe, no /dev/tty) linesigs_disable does not turn the flag
      # off; with input and output on two different terminals notcurses changes
      # ISIG on the output one, run on the input one; for a Ctrl+C that arrived
      # before run took over the duty (at the first run, or after
      # {Context#linesigs_enable}) notcurses raises the signal, and the key
      # stays in the queue: the input thread raises the signal again, while with
      # no_linesigs it delivers the key to {#on_key}; when run starts, a 0x03
      # byte that arrives at the moment in which ISIG is off is a key.
      #
      # Fiber scheduler. run installs the scheduler of the tasks (see the class)
      # and removes it at the end. With a task that is still ready (it has
      # yielded to the loop, or has just been unblocked) the loop renders at
      # most max_fps times per second; when it is about to wait, or to exit, it
      # renders at once. A scheduler of another library that is already active
      # in the thread (for example inside +Async { }+) makes run raise Error. A
      # run in a handler of another run uses the scheduler of that run: the
      # tasks of the outer run stay stopped until the end of the nested run, and
      # the tasks started by the nested run do not advance until the nested run
      # exits, and stay alive until the outer run exits. Called from a
      # non-blocking Fiber, run runs the loop in a blocking context; on Ruby 3.1
      # this is a new Fiber, and the handlers do not see the Fiber-local values,
      # like +Thread.current[:x]+. An exception that a task does not handle,
      # also in its ensure at the exit, propagates out of run like the exception
      # of a handler.
      #
      # @param no_flow_control [Boolean] turns IXON off during run
      # @param no_linesigs [Boolean] turns ISIG off during run
      #   ({Context#linesigs_disable})
      # @param max_fps [Numeric] maximum number of renders per second with a
      #   task that is still ready: a finite number greater than 0
      # @return [Symbol] :stop, :eof or :interrupt
      # @raise [Error] if the loop is already running, or if the Fiber scheduler
      #   of another library is active in the thread
      # @raise [ClosedError] if the context is closed
      # @raise [ContextError] if the terminal rejects the change of IXON or
      #   ISIG; an error of the final restore does not replace the exception of
      #   a handler, which stays the one that is raised
      # @raise [TypeError] if no_flow_control or no_linesigs is not a Boolean,
      #   or max_fps is not a number
      # @raise [ArgumentError] if max_fps is not a finite number greater than 0
      # @raise [Exception] the exception of a handler, of a timer, of a block of
      #   {#post}, of a task or of a job of {#background}
      def run(no_flow_control: false, no_linesigs: false, max_fps: 60)
        no_flow_control = Util.bool!(no_flow_control, "no_flow_control")
        no_linesigs = Util.bool!(no_linesigs, "no_linesigs")
        frame = frame_interval(max_fps)
        raise Error, "EventLoop#run: the loop is already running" if @running

        outer = Fiber.scheduler
        if outer && !outer.is_a?(Scheduler)
          raise Error, "EventLoop#run: the thread already has an active Fiber scheduler, #{outer.class} (for example " \
                       "inside Async { }): call run outside that scheduler"
        end

        @context.to_ptr
        @running = true
        @loop_thread = Thread.current
        wake_r = nil
        winch = false
        ixon = false
        linesigs = false
        filter = nil
        # here and not in the ensure: between the entry into the ensure and the protected begin an Interrupt would skip
        # the cleanup
        pending = nil
        interrupted = nil
        task_error = nil
        done = false
        begin
          ixon = @context.flow_control_disable if no_flow_control
          # linesigs? raises an error if ISIG is not known: with no_linesigs this happens as before, without it the loop
          # raises no signals
          isig = (no_linesigs || !FFI::ISIG.nil?) && @context.linesigs?
          if FFI::ISIG && !@context.drain_input?
            if @context.linesigs_flag?
              # notcurses raises the signals of the kitty and xterm keys from a flag of its own, which stty does not
              # change, also for repeats and releases (in.c:506): only linesigs_disable turns it off, together with ISIG
              linesigs = isig # from here ISIG can stay off: restore_terminal turns it on again
              @context.linesigs_disable
              if isig && !no_linesigs
                @context.isig_enable
                linesigs = false
              end
            elsif no_linesigs && isig
              # flag already off: linesigs_disable would write a warning (in.c:2841), ISIG is enough
              linesigs = true
              @context.isig_disable
            end
          elsif no_linesigs && isig
            # with drain_input notcurses discards the keys without queuing them (in.c:518): the signal stays its duty
            @context.linesigs_disable
            linesigs = true
          end
          @line_signals = isig && !no_linesigs
          wake_r, @wake_w = IO.pipe
          # before the input thread: the SIGINT of a Ctrl+C that is already in the queue must not arrive between the two
          # traps
          if @context.no_winch_sighandler?
            @old_winch = Signal.trap("WINCH") { resize_signal }
            # the same flag also removes the SIGCONT handler of notcurses: after fg a refresh is needed
            @old_cont = Signal.trap("CONT") { resize_signal }
            winch = true
          end
          # the input thread of the context reads the keys and raises the signals as soon as they arrive, even with the
          # loop busy; @input becomes readable when there are events to deliver
          unless @context.drain_input?
            # the filter exists before the start: the ensure removes it even if an Interrupt arrives before @input is
            # set
            filter = ->(input) { line_signal(input) }
            @input = @context.input_reader_start(SignalIds.new(@context.held_signal_keys), &filter)
          end
          @reason = :stop
          @dims = @context.dims
          render_frame
          @frame = frame
          # a nested run uses the scheduler of the outer run
          Fiber.set_scheduler(@scheduler = Scheduler.new(self)) unless outer
          # the handlers run on the Fiber of the loop, which must be blocking: sleep and I/O do not go through the
          # scheduler
          Util.blocking { cycle([@input, wake_r].compact, wake_r) }
          @reason
        rescue Interrupt
          :interrupt
        rescue Exception => e # rubocop:disable Lint/RescueException
          # the exception with which run exits: in the ensure $! is also the exception of an outer rescue that calls run
          pending = e
          raise
        ensure
          begin
            # a second Ctrl+C (or another asynchronous exception) arrives after the cleanup, not halfway through it
            Thread.handle_interrupt(Object => :never) do
              # first of all: the next steps (join of the input thread) run without a scheduler, also outside
              # Util.blocking; close stops the waiting tasks, and the ensure clauses of the tasks run with the context
              # open
              if @scheduler
                Fiber.set_scheduler(nil)
                task_error ||= @scheduler.failure
                @scheduler = nil
              end
              # even with the result already in the queue of post: the block is no longer called
              @jobs.each_key(&:cancel)
              @jobs.clear
              # from here the input thread raises no more signals
              stopped = @context.input_reader_stop(filter) if filter
              interrupted ||= stopped
              # nil would mean IGNORE, which the child processes would inherit
              if winch
                Signal.trap("WINCH", @old_winch || "SYSTEM_DEFAULT")
                Signal.trap("CONT", @old_cont || "SYSTEM_DEFAULT")
              end
              @wake_w&.close
              @wake_w = nil
              wake_r&.close
              @input = nil
              @stop_requested = false
              @running = false
              restore_terminal(ixon, linesigs, pending || interrupted)
              done = true
            end
          rescue SignalException => e
            # on Ruby 3.1, 3.2 and 3.3 handle_interrupt does not defer the Interrupt of a signal: the cleanup, made of
            # idempotent steps, starts again
            interrupted ||= e
            retry unless done
          end
          raise interrupted if interrupted && pending.nil?
          raise task_error if task_error && pending.nil?
        end
      end

      # Asks {#run} to exit at the end of the iteration, without delivering
      # other events: run returns :stop. It can be called from any thread and
      # from a +trap+ handler. If it is called while run is not in progress, it
      # applies to the next run, which exits after the initial render.
      #
      # @return [self]
      def stop
        @stop_requested = true
        wake
        self
      end

      # Runs the block in the thread of the loop, in the next iteration, in
      # order of arrival. It can be called from any thread and from a +trap+
      # handler. A block added while run is not in progress waits for the next
      # run.
      #
      # Without queue_limit ({#initialize}) the queue has no limit: a producer
      # faster than the loop makes it grow. With queue_limit and the queue full,
      # post from another thread waits for the loop to remove a block, even
      # while run is not in progress (until the next run); a Thread#kill during
      # the wait leaves the queue as it was. From the thread of the loop
      # (handlers, timers, blocks of post, tasks of {#async}, +trap+ handlers of
      # the thread that runs run) post does not wait, because only that thread
      # empties the queue: with the queue full it queues beyond the limit. The
      # thread of the loop is the one of the last run, even after that run has
      # ended; before the first run there is none, and a thread that fills the
      # queue before it calls run hangs in the post that waits. In a +trap+
      # handler post never waits, whatever thread run is in: there not even
      # Ctrl+C would stop a wait. With the queue full it queues beyond the
      # limit; to discard the block, use {#try_post} in the trap. The result of
      # a job of {#background} also enters beyond the limit, one block per job.
      # While blocks arrive beyond the limit, another thread that waits can also
      # queue beyond the limit for a moment: the queue goes back to the limit
      # when the loop removes those blocks.
      #
      # @yield block to run in the thread of the loop
      # @return [self]
      # @raise [ArgumentError] without a block
      def post(&block)
        raise ArgumentError, "post: a block is required" unless block

        enqueue(block, (Thread.current.equal?(@loop_thread) || trap_context?) ? :over : :wait)
        wake
        self
      end

      # Like {#post}, but it never waits: with queue_limit ({#initialize}) and
      # the queue full it does not queue the block, not even from the thread of
      # the loop. It can be called from any thread and from a +trap+ handler.
      #
      # @yield block to run in the thread of the loop
      # @return [Boolean] true if the block is in the queue, false if the queue
      #   is full; without queue_limit always true
      # @raise [ArgumentError] without a block
      def try_post(&block)
        raise ArgumentError, "try_post: a block is required" unless block
        return false unless enqueue(block, :try)

        wake
        true
      end

      # Like {#post}, but with the queue full it always queues beyond the limit:
      # for the delivery thread of the jobs of {#background}, one per process,
      # which must not wait on the queue of one loop and stop the other loops.
      # One extra block per job, and the jobs start from the thread of the loop.
      #
      # @yield block to run in the thread of the loop
      # @return [void]
      # @api private
      def post_result(&block)
        enqueue(block, :over)
        wake
      end

      # Creates a {Task}: the block runs in a Fiber of the scheduler of {#run},
      # and waits for I/O, +sleep+, Queue, Mutex and +Timeout.timeout+ without
      # stopping the loop. During run the block starts at once and runs until
      # its first wait; outside run it starts when the next run starts. Like
      # +Fiber.schedule+: called from a Fiber that a handler resumes with resume
      # (for example +Enumerator#next+), the block starts in the next iteration.
      #
      # @yieldparam task [Task] the task
      # @return [Task]
      # @raise [ArgumentError] without a block
      # @raise [Error] during run, from a thread other than the thread of the
      #   loop
      # @raise [Exception] the exception that the block raises before its first
      #   wait
      def async(&block)
        raise ArgumentError, "async: a block is required" unless block

        if @running && !Fiber.scheduler.is_a?(Scheduler)
          raise Error, "EventLoop#async: call it from the thread of the loop; from another thread use post { async { ... } }"
        end

        task = Task.new(block)
        @running ? task.start : @tasks << task
        task
      end

      # Runs job.call(*args) in a Ractor and passes the result to the block, in
      # the thread of the loop, through the queue of {#post} (ICH-608); with
      # queue_limit ({#initialize}) the result also enters a full queue, beyond
      # the limit, one block per job. The loop continues to deliver events while
      # the job computes: a computation of a few hundred ms in a handler, or in
      # a Thread, delays each key by the same time. The wrapper and notcurses
      # stay in the main Ractor: the job only computes on Ruby data and returns
      # Ruby data, for example RGBA pixels that the block draws with
      # {Visual.from_rgba} or {Visual.blit_rgba}. Called outside run, the job
      # starts at once, and the result arrives in the next run.
      #
      # The job. An object that is shareable between Ractors and responds to
      # call, usually a module with +self.call+: a lambda of the program does
      # not work, because its self (main) is not shareable. The job can use the
      # libraries loaded earlier in the main Ractor, but not the constants that
      # are not frozen (Ractor::IsolationError), and on Ruby 3.1 it cannot call
      # +require+.
      #
      # The arguments. An argument that is not shareable is copied here, in the
      # thread of the loop, which stays stopped during the copy: 59-92 ms for an
      # Array of 200,000 Strings in the tests. A large input must be passed
      # frozen (for example with +Ractor.make_shareable+), and then it is not
      # copied. An argument that cannot be copied (for example a Proc) makes
      # this call raise.
      #
      # The result. It is not copied: it is the final value of the Ractor of the
      # job, and it reaches the block as it is, even with a Proc inside
      # (ICH-619; for the exception of Ruby 4.1 see the threads of a job, below).
      # A Thread, an IO, a Mutex or an object with native memory (for example an
      # FFI::MemoryPointer) in the result are not supported: they belong to the
      # Ractor of the job, which has ended. In the tests, 5 per case on Ruby
      # 3.1.7, 3.4.12 and 4.0.7, the thread of the loop stopped for at most 16 ms
      # while a job created and delivered 200,000 Strings, and for 2 ms with 16
      # MB of String data or 1,000,000 Floats (with the copy of the earlier
      # implementation, up to 62 ms).
      #
      # The errors. A StandardError of the job reaches on_error:, in the thread
      # of the loop, as it is: with its class and the backtrace of the job, even
      # a NoMethodError (for the exception of Ruby 4.1 see the threads of a job,
      # below). Without on_error:, and for the other exceptions, it propagates
      # out of {#run} like the exception of a handler. An exception of the block
      # or of on_error: propagates out of {#run}. If a thread of the job kills
      # the one of the job (+Thread#kill+) right after the computation, the
      # result can be lost, and a {Notcurses::Error} arrives in its place: on
      # Ruby 4.1 when the threads of the job stop within 0.1 s (if one does not,
      # the result arrives as a copy), on the earlier versions only if the kill
      # comes before the Ractor has ended.
      #
      # The cancellation. After {Job#cancel} neither the block nor on_error: is
      # called, even if the result is already in the queue. The computation
      # stops only if the job checks {Job.cancelled?}. When {#run} exits, each
      # job not delivered yet receives {Job#cancel}; run does not wait for the
      # Ractors, and a job that does not check {Job.cancelled?} runs to its end,
      # or until the process exits. A background call that exits with an
      # exception (for example a Ctrl+C during the copy of the arguments)
      # cancels its job at once, and the job may have started already.
      #
      # The delivery. A single thread per process delivers the results of all
      # the jobs: the job writes its id in a pipe, and the thread takes the
      # final value of the Ractor with +take+ (Ruby 3.x) or +value+ (Ruby 4.0
      # and later), without waiting for Ractor messages. On Ruby 3.x the thread
      # takes it when the Ractor of the job has ended, because two threads of the
      # same Ractor that wait for a Ractor at the same time hang: in this way the
      # application can wait for its own Ractors (+take+, +value+,
      # +Ractor.select+, +Ractor.receive+) even while the jobs deliver. A thread
      # that the job leaves alive delays the end of its Ractor: on Ruby 3.x the
      # result of that job arrives anyway, after about 1 s, and in the meantime
      # the other jobs deliver. In the child of +fork+ the first background
      # starts again with a pipe and a thread of its own, and the jobs of the
      # parent do not reach the child.
      #
      # The threads of a job on Ruby 4.1. There +value+ also waits for the
      # threads of the Ractor, so at its end the job stops those it has left
      # alive (Ruby stops them anyway). If one is still alive after 0.1 s, for
      # example because of a slow ensure, the result arrives as a copy, with the
      # rules of +Ractor::Port#send+: 200,000 Strings arrive 142 to 204 ms after
      # the end of the job instead of 7 to 10 ms, and the copy stops the thread
      # of the loop for 13 to 60 ms, instead of at most 21 ms without a copy (20
      # deliveries each on Ruby 4.1.0). A result or an exception that cannot be
      # copied, for example with a Proc inside, reaches on_error: as a
      # {Notcurses::Error}, with the text and the backtrace of the exception,
      # and an exception of the copy as it is; because of a Ruby defect the copy
      # of a Hash can lose keys, if they refer back to the Hash and define
      # +hash+ on their content. A job that stops its threads and waits for them
      # (+thread.kill.join+) before it returns has no copy. A job that leaves a
      # Fiber scheduler open delivers when the scheduler has closed, and never if
      # it does not close. The other jobs do not wait in any of these cases.
      #
      # Limit of Ruby 3.3 and 3.4. With many jobs at work, a Ractor wait of the
      # application (+take+, +value+, +Ractor.select+, +Ractor.receive+) can
      # hang the whole process, because of a Ruby defect in the wait for
      # Ractors: in the tests, with 8 jobs 20 times, 300 Strings per result and
      # a thread that continuously waits for a Ractor of its own, 3 runs out of
      # 30 on Ruby 3.3.13 and 1 out of 30 on 3.4.12, never on Ruby 3.1.7, 3.2.11,
      # 4.0.7 and 4.1.0. background itself does not wait for Ractors: before
      # ICH-619 its delivery thread, stopped in +Ractor.receive+, hung the
      # process in this way in about one run out of four with 8 jobs 20 times and
      # 300 Strings per result.
      #
      # The performance. The measurements of the study ICH-601, with 4 jobs on 4
      # cores: the latency of the keys improves on all the versions (median from
      # 188-442 ms to 0.1-8.4 ms), while the total time depends on the version:
      # on Ruby 3.x a workload that creates many objects can be slower than the
      # serial computation (down to 0.70x), on Ruby 4.0 the tested workloads are
      # from 1.75x to 3.09x faster. A job that creates very large Arrays
      # (+unpack+ and +pack+ of millions of bytes) also stops the thread of the
      # loop, for tens of ms.
      #
      # The first Ractor of the process would write an "experimental" warning to
      # stderr, that is, on the screen: background turns off the category
      # +Warning[:experimental]+ around each +Ractor.new+, and for that moment
      # another thread does not see its own experimental warnings.
      #
      # @example
      #   module Histogram
      #     def self.call(data) = data.each_byte.tally
      #   end
      #
      #   job = app.background(Histogram, File.binread(path).freeze,
      #                        on_error: ->(e) { log.append("error: #{e.message}\n") }) do |counts|
      #     log.append("#{counts.size} different bytes\n")
      #   end
      #   app.on_key('c') { job.cancel }
      #
      # @param job [#call] object shareable between Ractors, usually a module
      #   with +self.call+
      # @param args [Array] arguments of job.call: they are copied, except the
      #   shareable ones
      # @param on_error [#call, nil] receives the StandardError of the job, in
      #   the thread of the loop
      # @yieldparam result [Object] the value of job.call(*args)
      # @return [Job]
      # @raise [ArgumentError] without a block, or if job does not respond to
      #   call or is not shareable
      # @raise [TypeError] if on_error does not respond to call
      # @raise [Error] during run, from a thread other than the thread of the
      #   loop
      # @raise [Exception] the error of +Ractor.new+, for example an argument
      #   that cannot be copied
      def background(job, *args, on_error: nil, &block)
        raise ArgumentError, "background: a block is required" unless block
        unless job.respond_to?(:call) && Ractor.shareable?(job)
          raise ArgumentError, "background: job must respond to call and be shareable between Ractors (usually " \
                               "a module with self.call), not #{job.class}"
        end
        raise TypeError, "on_error: must be an object that responds to call, not #{on_error.class}" unless on_error.nil? || on_error.respond_to?(:call)
        if @running && !Fiber.scheduler.is_a?(Scheduler)
          raise Error, "EventLoop#background: call it from the thread of the loop; from another thread use post { background(...) }"
        end

        # the job joins the jobs of the loop before it starts; if the start exits with an exception, Job.start cancels
        # the job and removes it
        Job.start(self, job, args, block, on_error) { |started| @jobs[started] = true }
      end

      # Runs the block once, in the thread of the loop, after the given number
      # of seconds.
      #
      # @param seconds [Numeric] wait, >= 0
      # @yieldparam timer [Timer] the timer
      # @return [Timer]
      # @raise [ArgumentError] without a block, or if seconds is negative or not
      #   finite
      # @raise [TypeError] if seconds is not a number
      def after(seconds, &block)
        raise ArgumentError, "after: a block is required" unless block

        add_timer(Util.float!(seconds, "seconds", 0.0..), nil, block)
      end

      # Runs the block in the thread of the loop, each time the given number of
      # seconds has passed. If the loop is late by more than one interval, the
      # missed executions are not made up for. An exception of the block
      # propagates out of {#run}, and the timer stays scheduled: it fires again
      # in the next run, until {Timer#cancel}.
      #
      # @param seconds [Numeric] interval, > 0
      # @yieldparam timer [Timer] the timer (for example for {Timer#cancel})
      # @return [Timer]
      # @raise [ArgumentError] without a block, or if seconds is not a finite
      #   number greater than 0
      # @raise [TypeError] if seconds is not a number
      def every(seconds, &block)
        raise ArgumentError, "every: a block is required" unless block

        interval = Util.float!(seconds, "seconds", 0.0..)
        raise ArgumentError, "every: seconds must be greater than 0" unless interval.positive?

        add_timer(interval, interval, block)
      end

      # Global key: the block receives the event when nobody else consumes it
      # (in {App}: after the component with the focus and its containers). The
      # first registered key that matches applies, and the event counts as
      # consumed.
      #
      # Matching: only presses and repeats (not the releases or the mouse);
      # Ctrl, Alt and Shift as requested, CapsLock and NumLock ignored, Meta,
      # Super and Hyper absent. With ctrl: true an ASCII letter also matches in
      # uppercase: notcurses delivers Ctrl+c as 'C' with Ctrl. A printable
      # character matches the typed character ({Input#eff_text}, for example '!'
      # for Shift+1), so Shift does not count (it is already in the character,
      # for example 'Q'); it counts for the other codes, like {Key::TAB}
      # (Shift+Tab).
      #
      # Limit of the kitty keyboard protocol (Kitty, Ghostty): Alt or Ctrl with
      # Shift and a symbol arrive as the key without Shift and without text
      # (Alt+Shift+1 is "\e[49;4u", with eff_text "1"), so on_key('!', alt:
      # true) matches only on the classic terminals.
      #
      # Control keys: notcurses 3.0.18 turns off only ECHO, ICANON and ICRNL in
      # the terminal, so by default Ctrl+C, Ctrl+Z and Ctrl+\ stay signals
      # (ISIG) and Ctrl+S and Ctrl+Q stay the flow control (IXON): they do not
      # arrive here. They arrive with {#run}(no_flow_control: true) for Ctrl+S
      # and Ctrl+Q and with {#run}(no_linesigs: true) for Ctrl+C, Ctrl+Z and
      # Ctrl+\. This also applies with the kitty protocol, where CapsLock and
      # NumLock are added to the modifiers: {#run} raises these keys as signals
      # (see {#run}). {#dispatch} of a constructed event always delivers them.
      #
      # @param key [String, Integer] a character (a String of one codepoint) or
      #   a code: a codepoint or a {Key} constant
      # @param ctrl [Boolean] with Ctrl
      # @param alt [Boolean] with Alt
      # @param shift [Boolean] with Shift (only for the codes that are not
      #   printable)
      # @yieldparam input [Input] the event
      # @return [self]
      # @raise [ArgumentError] without a block, or with a String that is not a
      #   single codepoint
      # @raise [TypeError] if key is neither a String nor an Integer, or an
      #   option is not a Boolean
      def on_key(key, ctrl: false, alt: false, shift: false, &block)
        raise ArgumentError, "on_key: a block is required" unless block

        id = key_id(key)
        ctrl = Util.bool!(ctrl, "ctrl")
        id -= 0x20 if ctrl && id.between?(0x61, 0x7a) # 'a'..'z': notcurses delivers them in uppercase with Ctrl
        @key_bindings << [id, ctrl, Util.bool!(alt, "alt"), Util.bool!(shift, "shift"), block]
        self
      end

      # Handler of the input that nobody has consumed (neither a component, nor
      # {#on_key}, nor the focus navigation of {App}). All the handlers are
      # called, in order of registration; the value of the block does not
      # matter.
      #
      # @yieldparam input [Input] the event
      # @return [self]
      # @raise [ArgumentError] without a block
      def on_input(&block)
        raise ArgumentError, "on_input: a block is required" unless block

        @input_handlers << block
        self
      end

      # Handlers of the terminal resize, called when the size changes (in {App},
      # after the layout of the components).
      #
      # @yieldparam rows [Integer] rows of the rendering area
      # @yieldparam cols [Integer] columns of the rendering area
      # @return [self]
      # @raise [ArgumentError] without a block
      def on_resize(&block)
        raise ArgumentError, "on_resize: a block is required" unless block

        @resize_handlers << block
        self
      end

      # Delivers an event as if it came from the terminal: first {#on_key},
      # then, if no key matches, the handlers of {#on_input}. It is meant for
      # the events constructed with {Input.synthesize} and for tests. Only
      # {#run} handles {Key::EOF} and {Key::RESIZE}.
      #
      # @param input [Input]
      # @return [Boolean] true if a key of {#on_key} has consumed the event
      # @raise [TypeError] if input is not an Input
      # @raise [Exception] the exception of a handler
      def dispatch(input)
        input!(input)
        return true if key_binding(input)

        input_handlers(input)
        false
      end

      # @return [Boolean] true during {#run}
      def running? = @running

      # Inserts a timer in the list, by deadline and then by creation.
      #
      # @param timer [Timer]
      # @return [Timer] timer
      # @api private
      def schedule(timer)
        index = @timers.bsearch_index do |t|
          t.deadline > timer.deadline || (t.deadline == timer.deadline && t.seq > timer.seq)
        end
        @timers.insert(index || @timers.size, timer)
        timer
      end

      # Internal timer of the Fiber scheduler of run: the deadline of a wait of
      # a task. It does not count as work of the iteration.
      #
      # @param seconds [Float] wait, >= 0
      # @yield the block, in the thread of the loop
      # @return [Timer]
      # @api private
      def add_internal_timer(seconds, &block)
        @seq += 1
        schedule(Timer.new(clock + seconds, nil, @seq, block, internal: true))
      end

      # Stops timer and removes it from the list: otherwise a task that waits
      # with a timeout and resumes earlier would leave a stopped timer in the
      # list for each wait, until the deadline.
      #
      # @param timer [Timer]
      # @return [nil]
      # @api private
      def unschedule(timer)
        timer.cancel
        index = @timers.bsearch_index do |t|
          t.deadline > timer.deadline || (t.deadline == timer.deadline && t.seq >= timer.seq)
        end
        @timers.delete_at(index) if index && @timers[index].equal?(timer)
        nil
      end

      # Removes job from the open jobs: its result has reached the loop.
      #
      # @param job [Job]
      # @return [void]
      # @api private
      def forget_job(job)
        @jobs.delete(job)
      end

      # Wakes up the loop: one byte on the wake-up pipe. From any thread and
      # from the +trap+ handlers; without run it does nothing.
      #
      # @return [void]
      # @api private
      def wake
        @wake_w&.write_nonblock("\0", exception: false)
      rescue IOError, Errno::EPIPE
        nil # pipe closed by run in another thread: the loop has ended
      end

      private

      def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      # @return [Float] seconds between two renders with a task that is still
      #   ready
      def frame_interval(max_fps)
        fps = Util.float!(max_fps, "max_fps")
        raise ArgumentError, "max_fps = #{max_fps}: it must be a number greater than 0" unless fps.positive?

        1.0 / fps
      end

      # The iterations of run, in the blocking Fiber of the loop. The first
      # iteration does not wait: the previous run may have left events in the
      # queue of notcurses with the readiness pipe already empty.
      def cycle(watched, wake_r)
        @scheduler&.loop_fiber = Fiber.current
        @tasks.shift.start until @tasks.empty? # from the Fiber of the loop: each task starts at once
        wait = false
        until @stop_requested
          # before select_timeout: a closed IO makes the task ready
          readers, writers, priority = @scheduler ? @scheduler.io_sets : Scheduler::NO_IO
          begin
            ready = IO.select(readers.empty? ? watched : watched + readers, writers, priority, wait ? select_timeout : 0)
          rescue IOError
            # another thread has closed the IO of a task during IO.select: in the next iteration io_sets finds it closed
            raise unless [readers, writers, priority].any? { |ios| ios.any?(&:closed?) }

            ready = nil
          end
          wait = true
          drain(wake_r)
          step(ready)
        end
      end

      # @raise [TypeError] if input is not an Input
      def input!(input)
        raise TypeError, "input must be Notcurses::Input, not #{input.class}" unless input.is_a?(Input)
      end

      # @return [Integer] the code of key
      def key_id(key)
        case key
        when Integer then Util.uint32!(key, "key")
        when String
          raise ArgumentError, "key = #{Util.shown(key)}: it must be a single character (one codepoint)" unless Util.string!(key, "key").length == 1

          key.ord
        else raise TypeError, "key must be String or Integer, not #{key.class}"
        end
      end

      def add_timer(delay, interval, block)
        @seq += 1
        schedule(Timer.new(clock + delay, interval, @seq, block))
      end

      # Handler of trap('WINCH') and trap('CONT'): only a flag and a byte on the
      # pipe.
      def resize_signal
        @resize_requested = true
        wake
      end

      # Turns on again the IXON and ISIG flags that run has turned off, trying
      # both; the signal flag of notcurses stays off (see {#run}), except with
      # drain_input. With the context closed, notcurses_stop has already
      # restored the terminal as it was before the init. An error does not
      # replace pending, the exception that is propagating out of run.
      def restore_terminal(ixon, linesigs, pending)
        return if @context.closed?

        error = nil
        begin
          @context.flow_control_enable if ixon
        rescue ContextError => e
          error = e
        end
        begin
          if linesigs
            @context.drain_input? ? @context.linesigs_enable : @context.isig_enable
          end
        rescue ContextError => e
          error ||= e
        end
        raise error if error && !pending
      end

      # true if post runs in a trap handler: there Ruby defers the other
      # signals, and not even Ctrl+C would stop a wait. Ruby has no API to know
      # this: Mutex#lock raises ThreadError in a trap, and a new Mutex is never
      # contended. It also raises in a finalizer that the GC runs with the same
      # mask as the traps (not always: it depends on how Ruby runs it), where
      # the signals are deferred in the same way: there post queues beyond the
      # limit. The handlers run in the main thread: in the other threads, and
      # without a limit, there is no probe.
      def trap_context?
        @queue_limit && Thread.current.equal?(Thread.main) && Mutex.new.synchronize { false }
      rescue ThreadError
        true
      end

      # Queues a block of post. With the limit: :wait waits for a slot, :try
      # returns false with the queue full, :over widens the queue by one slot
      # (from the thread of the loop, but also from the delivery thread of the
      # jobs). Only run_posted brings max back toward the limit: there are no
      # separate counters, which a trap or a kill between two steps would leave
      # inconsistent.
      #
      # @return [Boolean] false only for :try with the queue full
      def enqueue(block, mode)
        if @queue_limit.nil? || mode == :wait
          @queue.push(block)
        else
          @queue.push(block, true)
        end
        true
      rescue ThreadError # queue full; another thread can take the new slot before this push
        return false if mode == :try

        @queue.max += 1
        retry
      end

      def drain(reader)
        loop do
          data = reader.read_nonblock(4096, exception: false)
          break if data.nil? || data == :wait_readable
        end
      end

      # Timeout of IO.select: 0 with blocks in the queue, a resize to apply or a
      # ready task, nil without timers. At most one day: beyond time_t IO.select
      # raises RangeError (after(Float::MAX)); the loop wakes up, finds no
      # expired timers and waits again.
      def select_timeout
        return 0 if @resize_requested || !@queue.empty? || @scheduler&.ready?

        timer = @timers.first
        timer && (timer.deadline - clock).clamp(0, 86_400)
      end

      def live? = !@stop_requested && !@context.closed?

      # @param ready [Array(Array<IO>, Array<IO>, Array<IO>), nil] the result of
      #   IO.select, for the tasks that wait on an IO
      def step(ready = nil)
        worked = false
        worked |= handle_resize(refresh: true) if @resize_requested && live?
        worked |= read_input if @input && live?
        worked |= run_posted
        worked |= run_timers
        @scheduler&.resume_ready(*ready) { live? }
        if @context.closed?
          @stop_requested = true
        else
          ran = @scheduler&.ran!
          @dirty = true if worked || ran
          # with a task that is still ready the next iteration does not wait: at most one render every @frame seconds
          throttled = !@stop_requested && @scheduler&.ready? && clock - @last_render < @frame
          render_frame if @dirty && !throttled
        end
      end

      # @return [Boolean] true if it has delivered at least one event
      def read_input
        worked = false
        while live? && (input = @context.get(timeout: 0))
          worked = true
          case input.id
          when Key::EOF
            @reason = :eof
            @stop_requested = true
          when Key::RESIZE then handle_resize(refresh: true)
          else dispatch(input) # the input thread has already discarded the signal keys (line_signal)
          end
        end
        worked
      end

      # Only the blocks that are in the queue at the start of the step.
      def run_posted
        count = @queue.size
        count.times do
          break unless live?

          # before the pop: the queue widened by the posts of the thread of the loop goes back toward the limit without
          # waking up a waiting producer
          @queue.max -= 1 if @queue_limit && @queue.max > @queue_limit
          @queue.pop(true).call
        end
        count.positive?
      end

      # Only the timers that have expired and already exist at the start of the
      # step: a timer created or rescheduled here expires later.
      def run_timers
        now = clock
        limit = @seq
        worked = false
        while live? && (timer = @timers.first) && timer.deadline <= now && timer.seq <= limit
          @timers.shift
          next unless timer.active?

          worked = true unless timer.internal? # the resumed task counts by itself (Scheduler#ran!)
          begin
            timer.fire
          ensure
            # even if the block raises: an active every stays scheduled
            reschedule(timer) if timer.interval && timer.active?
          end
        end
        worked
      end

      def reschedule(timer)
        now = clock
        timer.deadline += timer.interval
        timer.deadline = now + timer.interval if timer.deadline <= now # no bursts after a delay
        schedule(timer)
      end

      # @return [Boolean] true if the size has changed
      def handle_resize(refresh:)
        @resize_requested = false
        begin
          dims = refresh ? @context.refresh : @context.dims
        rescue TerminalTooSmallError
          return false # skipped frame: the resize that makes the terminal large enough again comes back here
        end
        return false if dims == @dims

        @dims = dims
        resized(*dims)
        true
      end

      # New size: {App} adds the layout here.
      def resized(rows, cols)
        @resize_handlers.each { |handler| handler.call(rows, cols) }
      end

      def render_frame
        begin
          @context.render
          @dirty = false
          # resize that was not signaled (before run, or with the handler of notcurses): the next iteration applies it
          @resize_requested = true if @context.dims != @dims
        rescue TerminalTooSmallError
          # skipped frame (ICH-816): it is still to be drawn, also at the first render of run, before the loop. Without
          # @resize_requested, which would remove the wait from each iteration
          @dirty = true
        end
        @last_render = clock # also for a skipped frame: max_fps limits the attempts too
      end

      # @return [Boolean] true if a key of on_key has consumed the event
      def key_binding(input)
        return false if input.release? || input.mouse?

        binding = @key_bindings.find { |b| key_match?(b, input) }
        return false unless binding

        binding.last.call(input)
        true
      end

      def key_match?((id, ctrl, alt, shift, _block), input)
        mods = input.modifiers
        return false unless mods.nobits?(MOD_OTHER) && mods.anybits?(MOD_CTRL) == ctrl && mods.anybits?(MOD_ALT) == alt
        # a character matches the typed text: with the kitty protocol id is the key without Shift
        return (input.eff_text.empty? ? input.id : input.eff_text.ord) == id if printable?(id)

        input.id == id && mods.anybits?(MOD_SHIFT) == shift
      end

      # Filter of the input thread ({Context#input_reader_start}), called in
      # that thread for the events with an id of SignalIds: it raises the signal
      # as soon as the key arrives, once per press, also with CapsLock or
      # NumLock (kitty protocol) and with the loop busy. run has taken this duty
      # away from notcurses 3.0.18, which would raise the signal only with Ctrl
      # alone and also for repeats and releases (in.c:506). With ISIG on, these
      # keys are not delivered. A classic byte is not a signal: notcurses checks
      # Ctrl before it turns 0x03 into 'C' (in.c:539), and the ctrl field of the
      # struct stays false (also with kitty, which makes it :press). The repeat
      # and the release of the key that raised the signal do not reach the later
      # runs either, even without Ctrl (the user releases Ctrl before the key):
      # the key stays in {Context#held_signal_keys} until its release or until
      # it is pressed again, with or without Ctrl.
      # @return [Boolean] true if the event must be discarded
      def line_signal(input)
        key = SIGNAL_KEYS[input.id]
        return false unless key

        held = @context.held_signal_keys
        if input.press?
          held.delete(key)
        elsif held.key?(key)
          held.delete(key) if input.release?
          return true
        end
        return false unless @line_signals && input.ctrl_field? && (input.modifiers & ~MOD_LOCKS) == MOD_CTRL

        if input.press?
          held[key] = true # before the signal: the main thread handles it at once, even with another run
          # like raise() in notcurses: pid 0 would also hit the group (the children of Subprocess)
          Process.kill(LINE_SIGNALS[key], Process.pid)
        end
        true
      end

      def printable?(id) = id >= 0x20 && id != 0x7f && id <= 0x10ffff && !Key.synthesized?(id)

      def input_handlers(input)
        @input_handlers.each { |handler| handler.call(input) }
      end
    end
  end
end
