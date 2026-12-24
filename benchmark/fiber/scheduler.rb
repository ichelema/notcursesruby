# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/in.c
# frozen_string_literal: true

# Prototype of the study ICH-600: a minimal Fiber scheduler in pure Ruby, with
# IO.select, for Ruby 3.1-4.0. The final code is Notcurses::UI::Scheduler
# (ICH-606), which run.rb measures; this file stays for hook.rb (study ICH-602).
# It implements only the hooks that the measurements of the prototype needed
# (io_wait, kernel_sleep, block, unblock, fiber, close) and those that Ruby 4.0
# requires (fiber_interrupt, yield). It resumes the Fibers with resume and
# Fiber.yield: the design uses transfer, like io-event, because Fiber.yield
# returns to the code that called resume, which with nested Fibers is not the
# loop.
#
# The loop (#run) runs in the Fiber that calls it, usually the root Fiber of the
# thread, which is blocking: IO.select and the idle block (the render) do not go
# through the scheduler. The Fibers of the application are non-blocking: a wait
# suspends them with Fiber.yield and the loop resumes them with resume.
#
# unblock can come from another thread or from a trap handler: it uses only a
# Thread::Queue and write_nonblock on the wake-up pipe, without a Mutex (inside
# a trap Mutex#synchronize raises ThreadError, fase3-design.md section 1).
class ProtoScheduler
  # Exception with which #close unblocks the Fibers that are still waiting. It
  # does not inherit from StandardError: a generic rescue of the application
  # does not catch it.
  class Stop < Exception; end # rubocop:disable Lint/InheritException

  # @param idle [#call, nil] called in the Fiber of the loop before each wait,
  #   if at least one Fiber has resumed since the previous wait, with true if
  #   the loop is about to wait and false if a Fiber is still ready (#pass): the
  #   wait will have timeout 0
  def initialize(idle: nil)
    @idle = idle
    @readers = {} # io => fiber
    @writers = {} # io => fiber
    @deadlines = {} # fiber => deadline (CLOCK_MONOTONIC, seconds)
    @blocked = {} # fiber => true, stopped in block or kernel_sleep
    @ready = Thread::Queue.new # Fibers unblocked by unblock, also from another thread
    @interrupts = Thread::Queue.new # [fiber, exception] of fiber_interrupt
    @wake_r, @wake_w = IO.pipe
    @ran = false
    silence_io_buffer_warning
  end

  # Runs the loop until the block returns true. The block is checked after each
  # iteration: the code that asks for the exit must wake up the loop (#wake).
  def run
    until yield
      resume_ready
      break if yield

      if @ran
        @ran = false
        @idle&.call(@ready.empty?)
      end
      select_once
    end
  end

  # Wakes up the loop from any thread, also from a trap.
  def wake = @wake_w.write_nonblock(".", exception: false)

  # Hook: waits until io is ready for events, at most timeout seconds.
  # @return [Integer, false] the ready events, or false if the timeout has
  #   expired
  def io_wait(io, events, timeout)
    fiber = Fiber.current
    @readers[io] = fiber if events.anybits?(IO::READABLE)
    @writers[io] = fiber if events.anybits?(IO::WRITABLE)
    @deadlines[fiber] = clock + timeout if timeout
    Fiber.yield
  ensure
    @readers.delete(io) if @readers[io].equal?(fiber)
    @writers.delete(io) if @writers[io].equal?(fiber)
    @deadlines.delete(fiber)
  end

  # Hook: sleep in a non-blocking Fiber.
  def kernel_sleep(duration = nil)
    block(:sleep, duration)
    true
  end

  # Hook: Mutex, Queue, ConditionVariable and join in a non-blocking Fiber.
  # @return [Boolean] true if unblocked, false if the timeout has expired
  def block(_blocker, timeout = nil)
    fiber = Fiber.current
    @blocked[fiber] = true
    @deadlines[fiber] = clock + timeout if timeout
    Fiber.yield
  ensure
    @blocked.delete(fiber)
    @deadlines.delete(fiber)
  end

  # Hook: unblocks fiber; it can be called from any thread.
  def unblock(_blocker, fiber)
    @ready.push(fiber)
    wake
  end

  # Yields to the loop: the other ready Fibers, the render and the wait for I/O
  # (without a timeout) run before the current Fiber resumes. It is meant for a
  # Fiber that reads a stream that is always ready, which otherwise never goes
  # through io_wait and stops the loop.
  def pass
    fiber = Fiber.current
    @blocked[fiber] = true
    @ready.push(fiber)
    Fiber.yield
  ensure
    @blocked.delete(fiber)
  end

  # Hook of Ruby 4.0, after a signal handled at a blocking point (thread.c):
  # yields to the loop like #pass. Without it, Ruby calls kernel_sleep(0).
  def yield = pass

  # Hook of Ruby 4.0: for example IO#close of an IO that fiber waits on. Ruby
  # calls it with the interrupts masked, also from another thread, and without
  # the hook it writes a warning at Fiber.set_scheduler: the loop raises the
  # exception, as async does (FiberInterrupt in scheduler.rb).
  def fiber_interrupt(fiber, exception)
    @interrupts.push([fiber, exception])
    wake
  end

  # Hook of Fiber.schedule: the block starts at once and runs until its first
  # wait.
  def fiber(&block)
    fiber = Fiber.new(blocking: false, &block)
    @ran = true
    fiber.resume
    fiber
  end

  # Hook: Fiber.set_scheduler(nil) and the end of the thread. It does not run
  # the waiting Fibers to their end (an input Fiber never ends): it unblocks
  # them with Stop, so that their ensure clauses run. If the ensure of a Fiber
  # raises, the others receive Stop anyway and close raises the first exception
  # again, after it has closed the wake-up pipe.
  def close
    failure = nil
    waiting = (@readers.values + @writers.values + @deadlines.keys + @blocked.keys).uniq
    waiting.each do |fiber|
      fiber.raise(Stop) if fiber.alive?
    rescue Stop
      nil
    rescue Exception => e # rubocop:disable Lint/RescueException -- the other Fibers must be stopped anyway
      failure ||= e
    end
    raise failure if failure
  ensure
    @wake_r.close
    @wake_w.close
  end

  private

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def resume(fiber, value)
    @ran = true
    fiber.resume(value)
  end

  # Fibers unblocked by unblock or stopped in #pass: only those in the queue at
  # the start, and only if they are still stopped (a timeout may have resumed
  # them already). A Fiber that calls pass again resumes in the next iteration,
  # after the render and the wait for I/O.
  def resume_ready
    @interrupts.size.times do
      fiber, exception = @interrupts.pop(true)
      next unless fiber.alive?

      @ran = true
      fiber.raise(exception) # an exception that the Fiber does not handle propagates out of run
    end
    @ready.size.times do
      fiber = @ready.pop(true)
      resume(fiber, true) if @blocked.key?(fiber)
    end
  end

  # Ruby 4.0 creates an IO::Buffer for each write from a non-blocking Fiber,
  # even without the io_write hook (io.c, rb_io_write_memory), and the first
  # IO::Buffer of the process writes "IO::Buffer is experimental" to stderr: in
  # a full-screen application the text ends up on the screen. The warning comes
  # out only once per process (static flag in io_buffer.c, set even with the
  # category off): this method consumes it here, with the category off for a
  # moment.
  def silence_io_buffer_warning
    return unless defined?(IO::Buffer)

    previous = Warning[:experimental]
    Warning[:experimental] = false
    IO::Buffer.new(1)
  ensure
    Warning[:experimental] = previous unless previous.nil?
  end

  def next_timeout
    return 0 unless @ready.empty?

    deadline = @deadlines.values.min
    deadline && [deadline - clock, 0].max
  end

  def select_once
    readable, writable = IO.select([@wake_r, *@readers.keys], @writers.keys, nil, next_timeout)
    events = Hash.new(0)
    readable&.each do |io|
      next drain_wake if io.equal?(@wake_r)

      fiber = @readers[io]
      events[fiber] |= IO::READABLE if fiber
    end
    writable&.each do |io|
      fiber = @writers[io]
      events[fiber] |= IO::WRITABLE if fiber
    end
    events.each { |fiber, ev| resume(fiber, ev) }
    expire
  end

  # Resumes with false the Fibers whose deadline has passed.
  def expire
    now = clock
    @deadlines.select { |_, deadline| deadline <= now }.each_key do |fiber|
      resume(fiber, false) if @deadlines[fiber]&.<=(now)
    end
  end

  def drain_wake
    loop do
      data = @wake_r.read_nonblock(4096, exception: false)
      break if data.nil? || data == :wait_readable
    end
  end
end
