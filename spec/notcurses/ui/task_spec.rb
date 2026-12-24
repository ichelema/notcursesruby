# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../../support/nc_helpers"

# rubocop:disable ThreadSafety/NewThread -- the specs test stop and async from another thread and a pipe fed by a thread

# ICH-607: EventLoop#async (also App#async) creates a Task on top of the
# scheduler of run (ICH-606): the block waits for I/O, sleep and queues without
# stopping the loop, and the Task can be stopped (stop), can be waited for
# (wait) and yields the loop (pass).
RSpec.describe Notcurses::UI::Task do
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

  it "Task::Stop does not inherit from StandardError" do
    expect(described_class::Stop.ancestors).to include(Exception)
    expect(described_class::Stop.ancestors).not_to include(StandardError)
  end

  it "async: the block starts at once, runs until the first wait, and receives the Task" do
    ev = new_loop
    log = []
    task = nil
    ev.post do
      task = ev.async do |t|
        log << [:start, t.class]
        sleep 0.01
        log << [:end, t.equal?(task)]
        ev.stop
      end
      log << [:handler, task.class, task.alive?]
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(log).to eq([[:start, described_class], [:handler, described_class, true], [:end, true]])
    expect(task).not_to be_alive
  end

  it "async before run: the block starts at the start of run" do
    ev = new_loop
    log = []
    task = ev.async do
      log << :start
      sleep 0.01
      ev.stop
    end
    expect(log).to be_empty
    expect(task).to be_alive
    expect(run_loop(ev)).to eq(:stop)
    expect(log).to eq([:start])
    expect(task).not_to be_alive
  end

  it "async: without a block raises ArgumentError" do
    ev = new_loop
    expect { ev.async }.to raise_error(ArgumentError, /block/)
  end

  it "async from another thread during run raises Error, and the advice of the error works" do
    ev = new_loop
    error = nil
    seen = []
    ev.post do
      Thread.new do
        ev.async { seen << :never }
      rescue Notcurses::Error => e
        error = e
        ev.post { ev.async { seen << :posted && ev.stop } } # the advice of the message
      end
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(error.message).to include("post { async { ... } }")
    expect(seen).to eq([:posted])
  end

  describe "App#async" do
    let(:app) { Notcurses::UI::App.new(nc) }

    after { app.close }

    it "a task reads a pipe and writes into a LogView" do
      log = Notcurses::UI::LogView.new(app.root)
      r, w = IO.pipe
      reader = app.async do
        loop { log.append(r.readpartial(4096)) }
      rescue EOFError
        app.stop
      ensure
        r.close
      end
      writer = Thread.new do
        w.write("riga 1\n")
        sleep 0.05
        w.write("riga 2\n")
        w.close
      end
      timed_out = false
      app.after(5) { app.stop && (timed_out = true) }
      expect(app.run).to eq(:stop)
      writer.join
      expect(timed_out).to be(false)
      expect(log.lines).to include("riga 1", "riga 2")
      expect(reader).not_to be_alive
      expect(r).to be_closed
    end
  end

  describe "#wait" do
    it "a task waits for another task and receives the value of the block" do
      ev = new_loop
      got = nil
      ev.post do
        worker = ev.async do
          sleep 0.02
          42
        end
        ev.async do
          got = worker.wait
          ev.stop
        end
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(got).to eq(42)
    end

    it "several tasks wait for the same task and all of them resume" do
      ev = new_loop
      got = []
      ev.post do
        worker = ev.async do
          sleep 0.02
          :done
        end
        2.times { |i| ev.async { got << [i, worker.wait] } }
        ev.async do
          worker.wait
          sleep 0.01
          ev.stop
        end
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(got).to contain_exactly([0, :done], [1, :done])
    end

    it "from a handler: on a finished task returns the value, on one that has not finished raises Error; the advice works" do
      ev = new_loop
      results = {}
      ev.post do
        done = ev.async { :immediate }
        results[:done] = done.wait
        worker = ev.async do
          sleep 0.02
          :done
        end
        begin
          worker.wait
        rescue Notcurses::Error => e
          results[:error] = e
        end
        ev.async do # the advice of the message: wait from a task
          results[:advice] = worker.wait
          ev.stop
        end
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(results[:done]).to eq(:immediate)
      expect(results[:error].message).to include("async { task.wait }")
      expect(results[:advice]).to eq(:done)
    end

    it "outside run, on a task that has not finished, raises Error" do
      ev = new_loop
      task = ev.async { :never }
      expect { task.wait }.to raise_error(Notcurses::Error, /async \{ task.wait \}/)
    end

    it "a task that waits for itself raises Error" do
      ev = new_loop
      error = nil
      ev.post do
        ev.async do |t|
          sleep 0.01
          t.wait
        rescue Notcurses::Error => e
          error = e
          ev.stop
        end
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(error.message).to include("itself")
    end

    it "on a stopped task returns nil" do
      ev = new_loop
      got = :unset
      ev.post do
        task = ev.async { sleep 10 }
        task.stop
        got = task.wait
        ev.stop
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(got).to be_nil
    end
  end

  describe "#stop" do
    it "from a handler: Task::Stop arrives at once, the ensure runs and a rescue => e does not catch it" do
      ev = new_loop
      seen = []
      ev.post do
        task = ev.async do
          sleep 10
        rescue
          seen << :rescued
        ensure
          seen << [:ensure, $!.class]
        end
        ret = task.stop
        seen << [:after_stop, task.alive?, ret.equal?(task)]
        ev.stop
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(seen).to eq([[:ensure, described_class::Stop], [:after_stop, false, true]])
    end

    it "from another task: the ensure of the stopped task runs before stop returns" do
      ev = new_loop
      seen = []
      ev.post do
        victim = ev.async do
          sleep 10
        ensure
          seen << :ensure
        end
        ev.async do
          victim.stop
          seen << [:stopped, victim.alive?]
          ev.stop
        end
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(seen).to eq([:ensure, [:stopped, false]])
    end

    it "the task on itself: it stops there, and run continues" do
      ev = new_loop
      seen = []
      task = ev.async do |t|
        seen << :a
        t.stop
        seen << :never
      end
      ev.after(0.05) { ev.stop }
      expect(run_loop(ev)).to eq(:stop)
      expect(seen).to eq([:a])
      expect(task).not_to be_alive
    end

    it "a task stopped before it starts does not start" do
      ev = new_loop
      seen = []
      task = ev.async { seen << :never }
      task.stop
      expect(task).not_to be_alive
      ev.post { ev.stop }
      expect(run_loop(ev)).to eq(:stop)
      expect(seen).to be_empty
      expect(task.wait).to be_nil
    end

    it "on a finished task does nothing" do
      ev = new_loop
      task = nil
      ev.post do
        task = ev.async { :value }
        task.stop
        ev.stop
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(task.wait).to eq(:value)
    end

    it "from a Fiber that a handler resumes with resume: Task::Stop arrives after the end of the handler" do
      ev = new_loop
      seen = []
      ev.post do
        victim = ev.async do
          sleep 10
        ensure
          seen << :ensure
        end
        Enumerator.new { |y| y << victim.stop }.next
        seen << [:after_stop, victim.alive?]
        ev.post do
          seen << [:next_turn, victim.alive?]
          ev.stop
        end
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(seen).to eq([[:after_stop, true], :ensure, [:next_turn, false]])
    end

    it "from another thread raises Error, and the advice of the error works" do
      ev = new_loop
      error = nil
      seen = []
      ev.post do
        task = ev.async do
          sleep 10
        ensure
          seen << :ensure
        end
        Thread.new do
          task.stop
        rescue Notcurses::Error => e
          error = e
          ev.post do # the advice of the message
            task.stop
            ev.stop
          end
        end
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(error.message).to include("post { task.stop }")
      expect(seen).to eq([:ensure])
    end
  end

  it "a nested run uses the scheduler of the outer run: its tasks do not advance and stay alive until the outer run exits" do
    ev = new_loop
    seen = []
    ev.post do
      inner = Notcurses::UI::EventLoop.new(nc)
      task = inner.async do
        sleep 0.01 # does not finish during the 0.1 s of the nested run
        seen << :slept
        sleep 10
      ensure
        seen << :ensure
      end
      inner.after(0.1) { inner.stop }
      inner.run
      seen << [:inner_done, task.alive?]
      ev.stop
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to eq([[:inner_done, true], :ensure])
  end

  it "a task that run discards before it starts counts as finished, and wakes up a thread in wait" do
    ev = new_loop
    seen = []
    task = waiter = nil
    ev.post do
      # from a Fiber that the handler resumes with resume the task starts in the next iteration, which does not come
      task = Enumerator.new { |y| y << ev.async { seen << :never } }.next
      waiter = Thread.new { task.wait }
      sleep 0.01 until waiter.status == "sleep"
      ev.stop
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(waiter.join(2)).to be_truthy
    expect(waiter.value).to be_nil
    expect(task).not_to be_alive
    expect(seen).to be_empty
  ensure
    waiter&.kill
  end

  it "a task whose ensure waits again on exit from run counts as finished, and wakes up a thread in wait" do
    ev = new_loop
    seen = []
    task = waiter = nil
    ev.post do
      task = ev.async do
        sleep 10
      ensure
        seen << :ensure
        sleep 0.01 # on exit from run this wait no longer ends
        seen << :never
      end
      waiter = Thread.new { task.wait }
      sleep 0.01 until waiter.status == "sleep"
      ev.stop
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(waiter.join(2)).to be_truthy
    expect(waiter.value).to be_nil
    expect(task).not_to be_alive
    expect(seen).to eq([:ensure])
  ensure
    waiter&.kill
  end

  # The thread of the loop is the one of run, not the one that creates the task:
  # before the fix wait from a handler hung the process, hence a child process.
  it "a task created by another thread before run: wait from a handler raises Error, stop stops it" do
    script = <<~RUBY
      require "notcurses"
      $stdout.sync = true
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(5) { ev.stop }
        seen = []
        task = Thread.new do
          ev.async do
            sleep 10
          ensure
            seen << :ensure
          end
        end.value
        ev.post do
          begin
            task.wait
          rescue Notcurses::Error => e
            seen << e.class
          end
          task.stop
          seen << task.alive?
          ev.stop
        end
        ev.run
        puts "seen \#{seen.inspect}"
      end
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 10)
    expect(timed_out).to be(false), output
    expect(output).to include("seen [Notcurses::Error, :ensure, false]")
    expect(status).to be_success
  end

  it "on exit from run the live tasks receive Task::Stop, also those of Fiber.schedule, and their ensure clauses run" do
    ev = new_loop
    seen = []
    task = ev.async do
      sleep 10
    rescue
      seen << :rescued
    ensure
      seen << [:task, $!.class]
    end
    ev.post do
      Fiber.schedule do
        sleep 10
      ensure
        seen << [:fiber, $!.class]
      end
      ev.stop
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to contain_exactly([:task, described_class::Stop], [:fiber, described_class::Stop])
    expect(task).not_to be_alive
    expect(task.wait).to be_nil
    expect(Fiber.scheduler).to be_nil
  end

  it "an unhandled exception of a task comes out of run after the cleanup; after that wait returns nil" do
    ev = new_loop
    task = ev.async do
      sleep 0.01
      raise ArgumentError, "from the task"
    end
    expect { ev.run }.to raise_error(ArgumentError, "from the task")
    expect(ev).not_to be_running
    expect(Fiber.scheduler).to be_nil
    expect(task).not_to be_alive
    expect(task.wait).to be_nil
  end

  it "pass: two tasks alternate, and it returns the Task" do
    ev = new_loop
    log = []
    ret = nil
    ev.post do
      ev.async do |t|
        3.times do
          log << :a
          ret = t.pass
        end
      end
      ev.async do |t|
        3.times do
          log << :b
          t.pass
        end
        ev.stop
      end
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(log).to eq(%i[a b a b a b])
    expect(ret).to be_a(described_class)
  end

  # A stream that is always ready (/dev/zero) never makes the task wait: without pass the loop stays stopped in the
  # task. The child reads the keys from a pipe on fd 0.
  it "with a stream that is always ready and pass, input and render continue" do
    script = <<~RUBY
      require "notcurses"
      $stdout.sync = true
      keys_r, keys_w = IO.pipe
      STDIN.reopen(keys_r) # notcurses reads the keys from fd 0
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: false }
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        zero = File.open("/dev/zero")
        bytes = 0
        ev.async do |task|
          loop do
            bytes += zero.readpartial(65_536).bytesize
            task.pass
          end
        end
        keys = []
        ev.on_key("a") { keys << :a }
        ev.on_key("q") { keys << :q && ev.stop }
        ev.after(5) { keys << :timeout && ev.stop }
        Thread.new do
          sleep 0.3
          keys_w.write("a")
          sleep 0.3
          keys_w.write("q")
        end
        renders = nc.stats.renders
        reason = ev.run
        puts "reason \#{reason} keys \#{keys.inspect} renders \#{nc.stats.renders - renders >= 5} bytes \#{bytes.positive?}"
      end
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 15)
    expect(timed_out).to be(false), output
    expect(output).to include("reason stop keys [:a, :q] renders true bytes true")
    expect(status).to be_success
  end
end
# rubocop:enable ThreadSafety/NewThread
