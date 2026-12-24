# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "timeout"
require_relative "../../support/nc_helpers"

# rubocop:disable ThreadSafety/NewThread -- the specs test unblock, post, stop and close from another thread

# ICH-606: during run the loop is also the Fiber scheduler of the thread. The
# tasks (Fiber.schedule) wait for I/O, sleep, Queue and Timeout without stopping
# the loop; the handlers stay on the Fiber of the loop, which is blocking.
RSpec.describe "Fiber scheduler of Notcurses::UI::EventLoop" do
  include_context "with a notcurses context"

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Loop with a safety timer: a missed wake-up makes the example fail (:timeout)
  # instead of hanging the suite.
  def new_loop(context = nc)
    ev = Notcurses::UI::EventLoop.new(context)
    ev.after(5) { ev.stop && (@timed_out = true) }
    ev
  end

  def run_loop(ev, **opts)
    @timed_out = false
    reason = ev.run(**opts)
    @timed_out ? :timeout : reason
  end

  # Script for a child process: a loop on a silent context, with the setup
  # block, which receives ev; the child prints "ok" after run.
  def child_script(setup)
    <<~RUBY
      require "notcurses"
      $stdout.sync = true
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(5) { ev.stop }
        #{setup}
        ev.run
      end
      puts "ok"
    RUBY
  end

  it "run installs the scheduler only for its own duration, and the handlers stay blocking" do
    ev = new_loop
    seen = nil
    ev.post do
      seen = [Fiber.scheduler.nil?, Fiber.current.blocking?]
      ev.stop
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to eq([false, true])
    expect(Fiber.scheduler).to be_nil
  end

  it "fiber: Fiber.schedule starts at once, runs until the first wait, then returns to the handler" do
    ev = new_loop
    log = []
    ev.post do
      fiber = Fiber.schedule do
        log << :task_start
        sleep 0.01
        log << :task_end
        ev.stop
      end
      log << [:handler, fiber.class, fiber.alive?]
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(log).to eq([:task_start, [:handler, Fiber, true], :task_end])
  end

  it "io_wait: a task reads a pipe without stopping the loop; timeout and write" do
    ev = new_loop
    r, w = IO.pipe
    got = {}
    ev.post do
      Fiber.schedule do
        got[:timeout] = r.wait_readable(0.05)
        got[:writable] = w.wait_writable(1).equal?(w)
        got[:data] = r.readpartial(10)
        ev.stop
      end
    end
    ev.after(0.2) { got[:timer] = true } # the loop serves the timers while the task waits
    writer = Thread.new do
      sleep 0.4
      w.write("ciao")
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(got).to eq(timeout: nil, writable: true, timer: true, data: "ciao")
    writer.join
  ensure
    r&.close
    w&.close
  end

  it "io_wait: two tasks wait on the same IO and both resume" do
    ev = new_loop
    r, w = IO.pipe
    woken = []
    ev.post do
      2.times do |i|
        Fiber.schedule do
          r.wait_readable
          woken << i
          ev.stop if woken.size == 2
        end
      end
      ev.after(0.05) { w.write("x") }
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(woken.sort).to eq([0, 1])
  ensure
    r&.close
    w&.close
  end

  # IO#close of an IO that a task waits on: on Ruby 4.0 close goes through fiber_interrupt and waits for the end of the
  # operation of the task. In a child process, because a missed wake-up hangs close (rule 11).
  context "an IO closed while a task waits on it" do
    # Ruby 3.1-3.4: close leaves the wait of the task in a list on the stack of close (thread.c:2682-2750 of 3.4.12);
    # from the thread of the loop close exits with IOError, and the exit of the task writes to the removed list
    # (segfault on 3.4.12). Ruby defect, documented in the YARD of EventLoop.
    before { skip "Ruby #{RUBY_VERSION}: closing an IO that a task waits on is safe only from Ruby 4.0 on" if RUBY_VERSION < "4.0" }

    def closing(closer)
      script = child_script(<<~RUBY)
        r, w = IO.pipe
        ev.post do
          Fiber.schedule do
            r.read(1)
          rescue IOError => e
            puts "task: \#{e.class}"
            ev.after(0.05) { ev.stop }
          end
          #{closer}
        end
      RUBY
      output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
      expect(timed_out).to be(false), output
      expect(status).to be_success, output
      output
    end

    # on Ruby 4.0 close ends after the task has left the operation: the order of the two lines changes
    it "from another task: the waiting task receives IOError" do
      expect(closing('Fiber.schedule { r.close; puts "closed" }').lines.sort).to eq(["closed\n", "ok\n", "task: IOError\n"])
    end

    it "from another thread: the waiting task receives IOError" do
      expect(closing('Thread.new { r.close; puts "closed" }').lines.sort).to eq(["closed\n", "ok\n", "task: IOError\n"])
    end

    it "from a handler: close raises Error and the IO stays open; the advice of the error works" do
      output = closing(<<~RUBY)
        begin
          r.close
          puts "closed"
        rescue Notcurses::Error => e
          puts "Error: \#{e.message[/close the .*/]}, open: \#{!r.closed?}"
          Fiber.schedule { r.close } # the advice of the message
        end
      RUBY
      expect(output).to eq("Error: close the IO from another task or from another thread, open: true\ntask: IOError\nok\n")
    end
  end

  it "kernel_sleep: sleep in a task does not stop the loop; sleep(0) yields to the other tasks" do
    ev = new_loop
    log = []
    t0 = nil
    ev.post do
      t0 = clock
      Fiber.schedule do
        sleep 0.2
        log << [:slept, clock - t0 >= 0.2]
        ev.stop
      end
      Fiber.schedule {
        3.times {
          log << :a
          sleep(0)
        }
      }
      Fiber.schedule {
        3.times {
          log << :b
          sleep(0)
        }
      }
    end
    ev.after(0.05) { log << :timer }
    expect(run_loop(ev)).to eq(:stop)
    expect(log).to eq([:a, :b, :a, :b, :a, :b, :timer, [:slept, true]])
  end

  it "block and unblock: Queue#pop in a task waits for the push of another thread; ConditionVariable with a timeout" do
    ev = new_loop
    queue = Thread::Queue.new
    got = {}
    ev.post do
      Fiber.schedule do
        mutex = Thread::Mutex.new
        t0 = clock
        mutex.synchronize { Thread::ConditionVariable.new.wait(mutex, 0.05) }
        got[:waited] = clock - t0 >= 0.05
        got[:popped] = queue.pop
        ev.stop
      end
    end
    pusher = Thread.new do
      sleep 0.2
      queue << :valore
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(got).to eq(waited: true, popped: :valore)
    pusher.join
  end

  it "timeout_after: Timeout.timeout in a task raises in the task, and the loop continues" do
    ev = new_loop
    got = nil
    ev.post do
      Fiber.schedule do
        Timeout.timeout(0.05) { sleep 5 }
      rescue Timeout::Error => e
        got = e.class
        ev.after(0.05) { ev.stop }
      end
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(got).to eq(Timeout::Error)
  end

  it "fiber_interrupt: from another thread and from a task the exception reaches the waiting task; from a handler Error" do
    ev = new_loop
    r, w = IO.pipe
    log = []
    ev.post do
      scheduler = Fiber.scheduler
      first = Fiber.schedule do
        r.read(1)
      rescue IOError => e
        log << [:first, e.message]
      end
      Thread.new { scheduler.fiber_interrupt(first, IOError.new("from the thread")) }
      ev.after(0.1) do
        second = Fiber.schedule do
          r.read(1)
        rescue IOError => e
          log << [:second, e.message]
        end
        Fiber.schedule { scheduler.fiber_interrupt(second, IOError.new("from the task")) }
        begin
          scheduler.fiber_interrupt(second, IOError.new("from the handler"))
        rescue Notcurses::Error => e
          log << [:handler, e.message[/close the .*/]]
        end
        ev.after(0.05) { ev.stop }
      end
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(log).to eq([[:first, "from the thread"], [:handler, "close the IO from another task or from another thread"],
      [:second, "from the task"]])
  ensure
    r&.close
    w&.close
  end

  it "yield: the hook yields the loop to the other ready tasks" do
    ev = new_loop
    log = []
    ev.post do
      %i[a b].each do |name|
        Fiber.schedule do
          3.times do
            log << name
            Fiber.scheduler.yield
          end
          ev.stop if name == :b
        end
      end
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(log).to eq(%i[a b a b a b])
  end

  it "close: on exit from run the waiting tasks receive an exception that is not a StandardError and their ensure clauses run" do
    ev = new_loop
    seen = []
    ev.post do
      Fiber.schedule do
        sleep 10
      rescue
        seen << :rescued
      ensure
        seen << [:ensure, $!.is_a?(Exception) && !$!.is_a?(StandardError)]
      end
      ev.stop
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to eq([[:ensure, true]])
    expect(Fiber.scheduler).to be_nil
  end

  it "close: the exception of the ensure of a task comes out of run after the cleanup" do
    ev = new_loop
    ev.post do
      Fiber.schedule do
        sleep 10
      ensure
        raise "ensure of the task"
      end
      ev.stop
    end
    expect { ev.run }.to raise_error(RuntimeError, "ensure of the task")
    expect(Fiber.scheduler).to be_nil
    expect(ev).not_to be_running
  end

  it "an unhandled exception of a task comes out of run, like the exception of a handler" do
    ev = new_loop
    ev.post {
      Fiber.schedule {
        sleep 0.01
        raise ArgumentError, "from the task"
      }
    }
    expect { ev.run }.to raise_error(ArgumentError, "from the task")
    expect(Fiber.scheduler).to be_nil
    expect(ev).not_to be_running
  end

  it "with Ruby 4.0 a task that writes to a pipe writes nothing to stderr (IO::Buffer warning)" do
    script = child_script(<<~RUBY)
      r, w = IO.pipe
      ev.post do
        Fiber.schedule do
          w.write("x" * 100)
          r.read(100)
          ev.stop
        end
      end
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("ok\n")
  end

  context "post and stop wake up the loop with a waiting task" do
    def waiting_loop
      ev = new_loop
      ev.post { Fiber.schedule { Thread::Queue.new.pop } } # waits forever
      ev
    end

    it "from another thread" do
      ev = waiting_loop
      log = []
      Thread.new do
        sleep 0.1
        ev.post { log << :post }
        sleep 0.1
        ev.stop
      end
      t0 = clock
      expect(run_loop(ev)).to eq(:stop)
      expect(clock - t0).to be < 2
      expect(log).to eq([:post])
    end

    it "from a trap handler" do
      ev = waiting_loop
      log = []
      old1 = Signal.trap("USR1") { ev.post { log << :post } }
      old2 = Signal.trap("USR2") { ev.stop }
      Thread.new do
        sleep 0.1
        Process.kill("USR1", Process.pid)
        sleep 0.1
        Process.kill("USR2", Process.pid)
      end
      t0 = clock
      expect(run_loop(ev)).to eq(:stop)
      expect(clock - t0).to be < 2
      expect(log).to eq([:post])
    ensure
      Signal.trap("USR1", old1 || "DEFAULT")
      Signal.trap("USR2", old2 || "DEFAULT")
    end
  end

  context "scheduler already active" do
    # minimal external scheduler, like the one of Async
    let(:external) do
      Class.new do
        def io_wait(_io, events, _timeout) = events
        def block(*) = true
        def unblock(*) = nil
        def kernel_sleep(*) = true
        def fiber_interrupt(*) = nil
        def close = nil
        def fiber(&) = Fiber.new(blocking: false, &).tap(&:resume)
      end
    end

    it "run inside an external scheduler raises Error, without changing the terminal" do
      ev = new_loop
      Fiber.set_scheduler(external.new)
      expect { ev.run }.to raise_error(Notcurses::Error, /scheduler/)
      expect(ev).not_to be_running
    ensure
      Fiber.set_scheduler(nil)
    end

    it "a run nested in a handler is still allowed and uses the scheduler of the outer run" do
      outer = new_loop
      seen = nil
      outer.post do
        scheduler = Fiber.scheduler
        inner = new_loop
        inner.post do
          seen = Fiber.scheduler.equal?(scheduler)
          inner.stop
        end
        seen = [inner.run, seen]
        outer.stop
      end
      expect(run_loop(outer)).to eq(:stop)
      expect(seen).to eq([:stop, true])
    end
  end

  # Before: FiberError (attempt to transfer to a resuming fiber), because the wait returned to the Fiber of the loop,
  # which was stopped in the resume of Enumerator#next.
  it "a Fiber that a handler resumes with resume (Enumerator#next) waits in a blocking way, as without a scheduler" do
    ev = new_loop
    r, w = IO.pipe
    queue = Thread::Queue.new
    log = []
    ev.post do
      e = Enumerator.new do |y|
        sleep 0.01
        y << :sleep
        Thread.new { (sleep 0.05) && queue.push(:queue) }
        y << queue.pop
        Thread.new { (sleep 0.05) && w.write("x") }
        y << r.read(1)
        y << begin
          Timeout.timeout(0.05) { sleep 1 }
        rescue Timeout::Error
          :timeout
        end
        Fiber.schedule do
          log << :task
          ev.stop
        end
        y << :scheduled
      end
      log.concat(Array.new(5) { e.next })
      log << :handler
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(log).to eq([:sleep, :queue, "x", :timeout, :scheduled, :handler, :task])
  ensure
    r&.close
    w&.close
  end

  # Review of ICH-606, finding 1: an unblock that arrived before the blocking wait registered the Fiber was lost, and
  # the process stayed stopped. In a child process with a timeout (rule 11).
  it "an Enumerator#next on a Queue filled by another thread does not lose wake-ups" do
    script = child_script(<<~RUBY)
      queue = Thread::Queue.new
      count = 20_000
      ev.post do
        producer = Thread.new do
          count.times do |i|
            queue << i
            Thread.pass
          end
        end
        e = Enumerator.new { |y| loop { y << queue.pop } }
        got = Array.new(count) { e.next }
        producer.join
        puts "delivered: \#{got.size}, in order: \#{got == (0...count).to_a}"
        ev.stop
      end
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 30)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("delivered: 20000, in order: true\nok\n")
  end

  # Review of ICH-606, finding 2: an unblock left in the queue after the timeout of the wait resumed the next wait of
  # the task. ConditionVariable#wait goes through kernel_sleep on Ruby 3.1 too.
  it "an unblock that arrives during the timeout of a wait does not shorten the next wait of the task" do
    ev = new_loop
    mutex = Thread::Mutex.new
    cond = Thread::ConditionVariable.new
    slept = nil
    ev.post do
      Fiber.schedule do
        mutex.synchronize { cond.wait(mutex, 0.1) } # expires while the handler below holds the loop
        t0 = clock
        sleep 0.3
        slept = clock - t0
        ev.stop
      end
      Thread.new { (sleep 0.15) && mutex.synchronize { cond.signal } } # unblock in the queue with the loop stopped
      sleep 0.25 # blocking: the timer of the wait and the unblock arrive in the same iteration
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(slept).to be >= 0.3
  end

  it "run in a non-blocking Fiber without a scheduler: the handlers run in a blocking way" do
    ev = new_loop
    seen = nil
    ev.post do
      sleep 0.01 # blocking: it does not go through the scheduler
      seen = Fiber.current.blocking?
      ev.stop
    end
    reason = Fiber.new(blocking: false) { run_loop(ev) }.resume
    expect(reason).to eq(:stop)
    expect(seen).to be_truthy
    expect(Fiber.scheduler).to be_nil
  end

  context "render" do
    it "with a task that is always ready the loop does at most max_fps renders per second" do
      ev = new_loop
      turns = 0
      ev.post do
        Fiber.schedule do
          t0 = clock
          while clock - t0 < 0.5
            turns += 1
            sleep(0)
          end
          ev.stop
        end
      end
      renders = nc.stats.renders
      expect(run_loop(ev, max_fps: 20)).to eq(:stop)
      expect(turns).to be > 100
      expect(nc.stats.renders - renders).to be_between(3, 14) # 0.5 s at 20 per second, plus start and exit
    end

    it "when the loop is about to wait, it renders right after the work of a task" do
      ev = new_loop
      wakes = 0
      ev.post do
        Fiber.schedule do
          5.times do
            sleep 0.02
            wakes += 1
          end
          ev.stop
        end
      end
      renders = nc.stats.renders
      expect(run_loop(ev, max_fps: 1)).to eq(:stop)
      expect(wakes).to eq(5)
      expect(nc.stats.renders - renders).to be >= 6 # start and one render for each wake-up
    end

    it "the internal timers that were stopped leave the list of the timers" do
      ev = new_loop
      r, w = IO.pipe
      ev.post do
        Fiber.schedule do
          200.times do
            w.write("x")
            r.wait_readable(60)
            r.read(1)
          end
          ev.stop
        end
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(ev.instance_variable_get(:@timers).size).to eq(1) # only the safety timer of new_loop
    ensure
      r&.close
      w&.close
    end
  end

  it "max_fps: a finite number greater than 0, also in App#run" do
    ev = new_loop
    expect { ev.run(max_fps: "60") }.to raise_error(TypeError, /max_fps/)
    [0, -1, Float::INFINITY].each do |bad|
      expect { ev.run(max_fps: bad) }.to raise_error(ArgumentError, /max_fps/)
    end
    expect(ev).not_to be_running
    app = Notcurses::UI::App.new(nc)
    expect { app.run(max_fps: nil) }.to raise_error(TypeError, /max_fps/)
    app.post { app.stop }
    expect(app.run(max_fps: 30.5)).to eq(:stop)
  ensure
    app&.close
  end
end
# rubocop:enable ThreadSafety/NewThread
