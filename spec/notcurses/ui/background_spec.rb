# frozen_string_literal: true

require "timeout"
require_relative "../../support/nc_helpers"

# Jobs of the specs: modules, because a job must be shareable between Ractors.
module BackgroundSpecJobs
  module Square
    def self.call(x) = x * x
  end

  module ThreadId
    def self.call = Thread.current.object_id
  end

  module Big
    def self.call(n) = "x" * n
  end

  module Size
    def self.call(a) = a.size
  end

  # Runs until Job#cancel: without the check the Ractor would stay alive.
  module Spin
    def self.call
      n = 0
      n += 1 until Notcurses::UI::Job.cancelled?
      n
    end
  end

  module Fail
    def self.call(klass) = raise(klass, "failed in the job")
  end

  module NoMethod
    def self.call = nil.undefined_in_job
  end

  # The same non-frozen object twice in the result: with move: true it arrived broken (review of PR #49).
  module Repeated
    def self.call
      s = +"x"
      [s, s, {a: s, b: s}]
    end
  end

  module ReadFlag
    def self.call = Notcurses::UI::Job.cancelled?
  end

  # With the copy of the result a Proc did not pass (allocator undefined for Proc) and arrived as an error.
  module ProcResult
    def self.call = proc { 6 * 7 }
  end

  # A nested Ractor: with a second thread in the Ractor of the job, on Ruby 3.x the wait would hang.
  module Nested
    def self.call
      inner = Ractor.new { 6 * 7 }
      inner.respond_to?(:value) ? inner.value : inner.take
    end
  end
end

RSpec.describe Notcurses::UI::EventLoop, "#background" do
  include_context "with a notcurses context"

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Loop with a safety timer: a result that does not arrive makes the example fail (:timeout).
  def new_loop
    ev = described_class.new(nc)
    ev.after(5) { ev.stop && (@timed_out = true) }
    ev
  end

  def run_loop(ev)
    @timed_out = false
    reason = ev.run
    @timed_out ? :timeout : reason
  end

  # Waits until only the main Ractor is left: the Ractor of a job ends as soon as the job returns.
  def wait_ractors(limit = 3)
    deadline = clock + limit
    sleep 0.01 until Ractor.count == 1 || clock > deadline
    Ractor.count
  end

  def registered = Notcurses::UI::Job.instance_variable_get(:@jobs)

  it "checks the arguments before it starts a Ractor" do
    ev = new_loop
    expect { ev.background(BackgroundSpecJobs::Square, 2) }.to raise_error(ArgumentError, /a block is required/)
    expect { ev.background(->(x) { x }, 2) { nil } }.to raise_error(ArgumentError, /a module with self.call/)
    expect { ev.background(42) { nil } }.to raise_error(ArgumentError, /respond to call/)
    expect { ev.background(BackgroundSpecJobs::Square, 2, on_error: 1) { nil } }.to raise_error(TypeError, /on_error/)
    expect(Ractor.count).to eq(1)
  end

  it "an argument that cannot be copied raises in the caller, and the job does not stay registered" do
    ev = new_loop
    before = registered.size
    expect { ev.background(BackgroundSpecJobs::Square, proc { 1 }) { nil } }.to raise_error do |e|
      expect(e).to be_a(TypeError).or be_a(Ractor::Error) # Ractor::Error from Ruby 4.1 on
    end
    expect(registered.size).to eq(before)
    expect(ev.instance_variable_get(:@jobs)).to be_empty
  end

  # Review of PR #72: Ractor.new copied the arguments with the lock of the registry held, and the delivery thread did
  # not deliver the jobs of the other loops until the end of the copy (with 1,500,000 Strings, 600-850 ms).
  it "Ractor.new copies the arguments without the lock of the registry" do
    lock = Notcurses::UI::Job.instance_variable_get(:@lock)
    held = nil
    allow(Notcurses::UI::Job).to receive(:spawn).and_wrap_original do |original, *args|
      held = lock.owned?
      original.call(*args)
    end
    ev = new_loop
    ev.background(BackgroundSpecJobs::Square, 4) { ev.stop }
    expect(run_loop(ev)).to eq(:stop)
    expect(held).to be(false)
  end

  it "the block receives the result in the thread of the loop, and the job runs in another thread" do
    ev = new_loop
    seen = []
    done = -> { ev.stop if seen.size == 3 }
    ev.background(BackgroundSpecJobs::Square, 12) { |r| seen << [r, Thread.current] && done.call }
    ev.background(BackgroundSpecJobs::ThreadId) { |id| seen << [:job_thread, id != Thread.current.object_id] && done.call }
    ev.background(BackgroundSpecJobs::Big, 1 << 20) { |s| seen << [:big, s.size] && done.call }
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to contain_exactly([144, Thread.current], [:job_thread, true], [:big, 1 << 20])
    expect(ev.instance_variable_get(:@jobs)).to be_empty
  end

  it "a result with the same non-frozen object twice arrives intact" do
    ev = new_loop
    seen = nil
    errors = []
    ev.background(BackgroundSpecJobs::Repeated, on_error: lambda { |e|
      errors << e
      ev.stop
    }) do |r|
      seen = r
      ev.stop
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(errors).to be_empty
    s, again, hash = seen
    expect([s, again, hash[:a], hash[:b]].map { |x| x.upcase }).to eq(%w[X X X X])
    expect(again).to equal(s)
  end

  it "a job called outside run delivers at the next run" do
    ev = new_loop
    seen = []
    ev.background(BackgroundSpecJobs::Square, 3) do |r|
      seen << r
      ev.stop
    end
    expect(wait_ractors).to eq(1)
    expect(seen).to be_empty
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to eq([9])
  end

  it "a StandardError of the job goes to on_error:, with the backtrace of the job" do
    ev = new_loop
    errors = []
    ev.background(BackgroundSpecJobs::Fail, ArgumentError, on_error: lambda { |e|
      errors << e
      ev.stop
    }) { raise "the block must not run" }
    expect(run_loop(ev)).to eq(:stop)
    expect(errors.map(&:class)).to eq([ArgumentError])
    expect(errors.first.message).to eq("failed in the job")
    expect(errors.first.backtrace.first).to include("background_spec.rb")
  end

  it "without on_error: a StandardError comes out of run" do
    ev = new_loop
    ev.background(BackgroundSpecJobs::Fail, KeyError) { nil }
    expect { ev.run }.to raise_error(KeyError, "failed in the job")
    expect(ev).not_to be_running
  end

  it "an exception that is not a StandardError comes out of run even with on_error:" do
    ev = new_loop
    errors = []
    ev.background(BackgroundSpecJobs::Fail, NotImplementedError, on_error: ->(e) { errors << e }) { nil }
    expect { ev.run }.to raise_error(NotImplementedError)
    expect(errors).to be_empty
  end

  it "an exception of the block or of on_error: comes out of run" do
    ev = new_loop
    ev.background(BackgroundSpecJobs::Square, 2) { raise IndexError, "from the block" }
    expect { ev.run }.to raise_error(IndexError, "from the block")
    ev = new_loop
    ev.background(BackgroundSpecJobs::Fail, ArgumentError, on_error: ->(_e) { raise RangeError, "from on_error" }) { nil }
    expect { ev.run }.to raise_error(RangeError, "from on_error")
  end

  # The result is the final value of the Ractor of the job, and is not copied (ICH-619): with the copy, on Ruby 3.x a
  # NoMethodError did not pass (allocator undefined for RubyVM::InstructionSequence) and arrived as a RuntimeError.
  it "a NoMethodError of the job arrives as it is, with the backtrace of the job, on every version" do
    ev = new_loop
    errors = []
    ev.background(BackgroundSpecJobs::NoMethod, on_error: lambda { |e|
      errors << e
      ev.stop
    }) { nil }
    expect(run_loop(ev)).to eq(:stop)
    expect(errors.map(&:class)).to eq([NoMethodError])
    expect(errors.first.message).to include("undefined_in_job")
    expect(errors.first.backtrace.first).to include("background_spec.rb")
  end

  it "a Proc in the result arrives and can be called: the result is not copied" do
    ev = new_loop
    seen = nil
    errors = []
    ev.background(BackgroundSpecJobs::ProcResult, on_error: lambda { |e|
      errors << e
      ev.stop
    }) do |r|
      seen = r
      ev.stop
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(errors).to be_empty
    expect(seen.call).to eq(42)
  end

  it "after cancel the computation stops, if the job checks Job.cancelled?, and the block does not run" do
    ev = new_loop
    seen = []
    job = ev.background(BackgroundSpecJobs::Spin) { |n| seen << n }
    ev.after(0.05) { job.cancel }
    ev.after(0.3) { ev.stop }
    expect(run_loop(ev)).to eq(:stop)
    expect(job).to be_cancelled
    expect(wait_ractors).to eq(1)
    expect(seen).to be_empty
    expect(job.cancel).to equal(job)
  end

  it "after cancel the block does not run even with the result already in the queue of post" do
    ev = new_loop
    seen = []
    job = ev.background(BackgroundSpecJobs::Square, 5) { |r| seen << r }
    queue = ev.instance_variable_get(:@queue)
    deadline = clock + 3
    sleep 0.01 until !queue.empty? || clock > deadline
    expect(queue).not_to be_empty
    job.cancel
    ev.post { ev.stop }
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to be_empty
    expect(ev.instance_variable_get(:@jobs)).to be_empty
  end

  it "on exit from run the jobs not delivered receive cancel, and run does not wait for them" do
    ev = new_loop
    seen = []
    job = ev.background(BackgroundSpecJobs::Spin) { |n| seen << n }
    ev.after(0.05) { ev.stop }
    started = clock
    expect(run_loop(ev)).to eq(:stop)
    expect(clock - started).to be < 1
    expect(job).to be_cancelled
    expect(ev.instance_variable_get(:@jobs)).to be_empty
    expect(wait_ractors).to eq(1)
    ev.post { ev.stop }
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to be_empty
  end

  it "a delivered job does not appear cancelled, and cancel after the delivery changes nothing" do
    ev = new_loop
    job = ev.background(BackgroundSpecJobs::Square, 4) { ev.stop }
    expect(run_loop(ev)).to eq(:stop)
    expect(job.cancel).to equal(job)
    expect(job).not_to be_cancelled
    expect(job.inspect).to include("done")
  end

  # Without a lock the second thread read the category already turned off by the first one, and restored it turned off
  # (review of PR #49). The large argument lengthens the copy inside Ractor.new, and therefore the window.
  it "two threads that call background at the same time leave Warning[:experimental] as it was" do
    previous = Warning[:experimental]
    Warning[:experimental] = true
    ev = new_loop
    big = Array.new(1_000_000) { |i| "s#{i}" }
    seen = []
    threads = Array.new(2) do
      Thread.new { ev.background(BackgroundSpecJobs::Size, big) { |n| seen << n } } # rubocop:disable ThreadSafety/NewThread -- two callers together
    end
    threads.each(&:join)
    expect(Warning[:experimental]).to be(true)
    ev.every(0.01) { ev.stop if seen.size == 2 }
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to eq([1_000_000, 1_000_000])
  ensure
    Warning[:experimental] = previous
  end

  # From another thread during run the job could deliver before it entered the open jobs, and stay there until the end
  # of run (review of PR #49): like async, background raises, and the message suggests post.
  it "during run, from another thread, raises Error; with post the job starts from the thread of the loop" do
    ev = new_loop
    seen = []
    error = nil
    ev.after(0.05) do
      Thread.new do # rubocop:disable ThreadSafety/NewThread -- a caller outside the thread of the loop
        ev.background(BackgroundSpecJobs::Square, 2) { |r| seen << r }
      rescue Notcurses::Error => e
        error = e
        ev.post do
          ev.background(BackgroundSpecJobs::Square, 3) do |r|
            seen << r
            ev.stop
          end
        end
      end
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(error&.message).to include("post { background(...) }")
    expect(seen).to eq([9])
    expect(ev.instance_variable_get(:@jobs)).to be_empty
  end

  it "Job.cancelled? outside a job is false" do
    expect(Notcurses::UI::Job.cancelled?).to be(false)
  end

  it "a job can wait for its own nested Ractor" do
    ev = new_loop
    seen = []
    ev.background(BackgroundSpecJobs::Nested) do |r|
      seen << r
      ev.stop
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to eq([42])
  end

  it "App inherits background" do
    app = Notcurses::UI::App.new(nc)
    seen = []
    app.after(5) { app.stop }
    app.background(BackgroundSpecJobs::Square, 6) do |r|
      seen << r
      app.stop
    end
    expect(app.run).to eq(:stop)
    expect(seen).to eq([36])
  ensure
    app&.close
  end
end

# The body of the Ractor of a job, run here in the main Ractor with a real pipe: the coverage does not count the code
# that runs in the other Ractors.
RSpec.describe Notcurses::UI::Job, "body of the Ractor" do
  let(:runner) { described_class.const_get(:RUNNER) }
  let(:handle) { described_class.new(nil, proc {}, nil) }
  let(:pipe) { IO.pipe }

  after { pipe.each(&:close) }

  # The ids that the body wrote into the pipe, 8 bytes each. A missing id raises instead of waiting forever.
  def ids(count) = Array.new(count) { pipe.first.read_nonblock(8).unpack1("Q") }

  it "returns the result as the final value, writes the id into the pipe, and the job reads the cancellation flag" do
    first = runner.call(pipe.last.fileno, 7, handle.flag, nil, BackgroundSpecJobs::Square, 9)
    handle.cancel
    second = runner.call(pipe.last.fileno, 8, handle.flag, nil, BackgroundSpecJobs::ReadFlag)
    expect([first, second]).to eq([[:ok, 81], [:ok, true]])
    expect(ids(2)).to eq([7, 8])
    expect(described_class.cancelled?).to be(false) # the body removes the flag after the job
    expect(pipe.last).not_to be_closed # the pipe belongs to the whole process: the body does not close it
  end

  it "returns the original exception, with the backtrace of the job" do
    standard = runner.call(pipe.last.fileno, 1, handle.flag, nil, BackgroundSpecJobs::Fail, KeyError)
    other = runner.call(pipe.last.fileno, 2, handle.flag, nil, BackgroundSpecJobs::Fail, NotImplementedError)
    expect([standard.first, standard.last.class, other.first, other.last.class])
      .to eq([:error, KeyError, :error, NotImplementedError])
    expect(standard.last.backtrace.first).to include("background_spec.rb")
    expect(ids(2)).to eq([1, 2])
  end

  # With a port (Ruby 4.1), in the main Ractor like the rest of the group: Thread.list is replaced, otherwise the body
  # would stop the threads of rspec.
  describe "with a port" do
    let(:port_class) do
      Class.new do
        attr_reader :messages

        def initialize(*errors) = (@errors, @messages = errors, [])

        # Like Ractor::Port#send: with an error left, the message cannot be copied.
        def send(message) = (error = @errors.shift) ? raise(error) : @messages << message
      end
    end

    # A thread that stops after as many calls to kill as stops_after says.
    let(:thread_class) do
      Class.new do
        attr_reader :kills

        def initialize(stops_after, &on_kill) = (@stops_after, @on_kill, @kills = stops_after, on_kill, 0)

        def kill = (@kills += 1) && @on_kill&.call

        def alive? = @kills < @stops_after
      end
    end

    def list(threads)
      allow(Thread).to receive(:list) { [Thread.current, *threads.select(&:alive?)] }
    end

    def run(port, job, *args) = runner.call(pipe.last.fileno, 5, handle.flag, port, job, *args)

    it "sends nothing without other threads, or when they stop in time" do
      port = port_class.new
      list([])
      expect(run(port, BackgroundSpecJobs::Square, 9)).to eq([:ok, 81])
      list([thread = thread_class.new(3)])
      expect(run(port, BackgroundSpecJobs::Square, 9)).to eq([:ok, 81])
      expect([port.messages, thread.kills, ids(2)]).to eq([[], 3, [5, 5]])
    end

    it "a thread started by another one that stops is stopped too" do
      second = thread_class.new(1)
      threads = [first = thread_class.new(1) { threads << second }]
      list(threads)
      run(port = port_class.new, BackgroundSpecJobs::Square, 9)
      expect([first.kills, second.kills, port.messages]).to eq([1, 1, []])
    end

    it "sends the message when a thread does not stop within 0.1 s, and then writes the id" do
      list([thread_class.new(Float::INFINITY)])
      t0 = Notcurses::Util.monotonic
      run(port = port_class.new, BackgroundSpecJobs::Square, 9)
      expect(Notcurses::Util.monotonic - t0).to be_between(0.1, 1)
      expect([port.messages, ids(1)]).to eq([[[:ok, 81]], [5]])
    end

    it "sends an error when the result or the exception cannot be copied, even with an error that is not a StandardError" do
      list([thread_class.new(Float::INFINITY)])
      results = [[BackgroundSpecJobs::ProcResult, TypeError.new("no")], [BackgroundSpecJobs::Fail, SystemStackError.new("deep"), KeyError]]
      texts = results.map do |job, error, *args|
        run(port = port_class.new(error), job, *args)
        status, sent = port.messages.fetch(0)
        [status, sent.class, sent.message]
      end
      expect(texts).to match([[:error, Notcurses::Error, /the result \(Proc\) cannot be copied to the loop \(TypeError\)/],
        [:error, Notcurses::Error, /the exception \(KeyError\) cannot be copied to the loop \(SystemStackError\)/]])
      expect(ids(2)).to eq([5, 5])
    end

    # Review of PR #125: only the class of the exception arrived.
    it "the error in place of an exception that cannot be copied has its text and its backtrace" do
      list([thread_class.new(Float::INFINITY)])
      run(port = port_class.new(TypeError.new("no")), BackgroundSpecJobs::Fail, KeyError)
      error = port.messages.fetch(0).last
      expect(error.message).to end_with("before it returns; the exception was: failed in the job")
      expect(error.backtrace.first).to include("background_spec.rb")
    end

    it "an exception whose message raises still gives an error, and the id is written" do
      list([thread_class.new(Float::INFINITY)])
      hostile = Class.new(StandardError) { def message = raise("in message") }
      run(port = port_class.new(TypeError.new("no")), BackgroundSpecJobs::Fail, hostile)
      expect(port.messages.fetch(0).last.message).to end_with("before it returns")
      expect(ids(1)).to eq([5])
    end

    # Targeted review of PR #125: a class that redefines backtrace with objects that cannot be copied. The second send
    # raised, and the job never delivered.
    it "an exception whose text or backtrace cannot be read or copied gives an error with the class alone" do
      list([thread_class.new(Float::INFINITY)])
      invalid = Class.new(StandardError) { def backtrace = 42 }
      cases = [[KeyError, TypeError.new("no"), TypeError.new("no backtrace")], [invalid, TypeError.new("no")]]
      cases.each do |klass, *errors|
        run(port = port_class.new(*errors), BackgroundSpecJobs::Fail, klass)
        status, error = port.messages.fetch(0)
        expect([status, error.message, error.backtrace]).to match([:error, /before it returns\z/, nil])
      end
      expect(ids(2)).to eq([5, 5])
    end

    it "discards the exceptions that a thread raises here while it stops, and writes the id once" do
      job = Thread.current
      raiser = -> { Thread.new { job.raise("late") }.join } # rubocop:disable ThreadSafety/NewThread -- Thread#raise from another thread
      list([thread_class.new(2, &raiser)])
      expect(run(port = port_class.new, BackgroundSpecJobs::Square, 9)).to eq([:ok, 81])
      expect([port.messages, ids(1), pipe.first.wait_readable(0)]).to eq([[], [5], nil])
    end
  end
end

# The final value of the Ractor of a job and the delivery of the ready jobs, with fake Ractors: the coverage runs on
# Ruby 4.1, which has no take.
RSpec.describe Notcurses::UI::Job, "final value" do
  def final_value(ractor) = described_class.send(:final_value, ractor)

  def deliver_ready(id, deadline) = described_class.send(:deliver_ready, id, deadline)

  # Like a Ractor of Ruby 3.x: no value, and the state at the end of inspect, "terminated" after as many calls as
  # running says.
  let(:ractor3) do
    Class.new do
      def initialize(running) = (@running = running)

      def inspect = (@running -= 1).positive? ? "#<Ractor:#9 job.rb:1 running>" : "#<Ractor:#9 job.rb:1 terminated>"

      def take = [:ok, @running]
    end
  end

  # A Ractor whose value raises error.
  let(:failing) do
    Class.new do
      def initialize(error) = (@error = error)

      def value = raise(@error)
    end
  end

  # A fake job: it remembers the delivery.
  let(:job_class) do
    Struct.new(:delivered, :cancelled) do
      def deliver(*message) = (self.delivered = message)

      def cancelled? = cancelled == true
    end
  end

  # Like a Ractor of Ruby 4.1: alive? is false already at the end of the block, before the Ractor has ended.
  let(:ractor41) do
    Class.new(ractor3) do
      undef_method :take

      def alive? = false

      def value = [:ok, @running]
    end
  end

  it "a Ractor is ready when it appears finished; on Ruby 4.0 at once, on Ruby 3.x at the deadline, on Ruby 4.1 never before" do
    later = Notcurses::Util.monotonic + 60
    ready = ->(ractor, deadline) { described_class.send(:ready?, ractor, deadline) }
    [ractor3, ractor41].each do |klass|
      ractor = klass.new(2)
      expect([ready.call(ractor, later), ready.call(ractor, later)]).to eq([false, true])
    end
    expect(ready.call(failing.new(nil), later)).to be(true)
    expect([ready.call(ractor3.new(9), 0), ready.call(ractor41.new(9), 0)]).to eq([true, false])
    expect([final_value(ractor3.new(1)), final_value(ractor41.new(1))]).to eq([[:ok, 1]] * 2)
  end

  # The port of Ruby 4.1, with the copy that the job has sent, or whose copy fails on arrival.
  it "a copy in the port is delivered at once, without the final value, and an error of the copy goes to the job" do
    registry = described_class.instance_variable_get(:@jobs)
    lock = described_class.instance_variable_get(:@lock)
    port_class = Struct.new(:message) do
      def receive(timeout:) = message.is_a?(Exception) ? raise(message) : message
    end
    error = NoMethodError.new("in hash")
    delivered = [[:ok, 7], error, nil].map do |message|
      handle = job_class.new
      lock.synchronize { registry[-2] = [handle, ractor41.new(100), port_class.new(message)] }
      [deliver_ready(-2, 0), handle.delivered]
    end
    expect(delivered).to eq([[true, [:ok, 7]], [true, [:error, error]], [false, nil]])
  ensure
    lock&.synchronize { registry.delete(-2) }
  end

  # The negative ids never arrive in the pipe: the real delivery thread does not touch them.
  it "a job that is not ready waits without delivering; at the deadline it is delivered, and without a Ractor it waits for start" do
    registry = described_class.instance_variable_get(:@jobs)
    lock = described_class.instance_variable_get(:@lock)
    later = Notcurses::Util.monotonic + 60
    alive = job_class.new
    lock.synchronize { registry[-1] = [alive, nil] }
    expect(deliver_ready(-1, later)).to be(false) # in start, Ractor.new has not returned yet
    expect(deliver_ready(-1, 0)).to be(false) # even after the deadline: start adds the Ractor, or removes the job
    lock.synchronize { registry[-1] = [alive, ractor3.new(100)] }
    expect(deliver_ready(-1, later)).to be(false) # Ractor still alive
    expect(alive.delivered).to be_nil
    expect(deliver_ready(-1, 0)).to be(true) # expired: take arrives anyway
    expect(alive.delivered&.first).to eq(:ok)
    expect(deliver_ready(-3, later)).to be(true) # unknown id: for example a job removed by start
    expect(registry.keys & [-1]).to be_empty
  ensure
    lock&.synchronize { registry.delete(-1) }
  end

  # Review of PR #125: on Ruby 4.1 the job waits for the end of its Ractor without a deadline, and with a Fiber scheduler
  # that does not close the delivery thread looked every 0.2 ms forever, even after cancel.
  it "with a port, a cancelled job does not wait for the end of its Ractor" do
    registry = described_class.instance_variable_get(:@jobs)
    lock = described_class.instance_variable_get(:@lock)
    port = Struct.new(:calls) { def receive(timeout:) = nil }.new
    handle = job_class.new
    lock.synchronize { registry[-4] = [handle, ractor41.new(100), port] }
    expect(deliver_ready(-4, 0)).to be(false)
    handle.cancelled = true
    expect(deliver_ready(-4, 0)).to be(true)
    expect([handle.delivered, registry.key?(-4)]).to eq([[:ok, nil], false])
  ensure
    lock&.synchronize { registry.delete(-4) }
  end

  it "looks at the jobs that are not ready every 0.2 ms up to their deadline, and then every 10 ms" do
    now = Notcurses::Util.monotonic
    pause = ->(*deadlines) { described_class.send(:pause, deadlines.each_with_index.to_h { |at, id| [id, at] }) }
    expect([pause.call(now + 60), pause.call(now - 1, now + 60), pause.call(now - 1, now - 2)]).to eq([0.0002, 0.0002, 0.01])
  end

  it "the delivery thread waits for pause between two looks, and a new id wakes it at once" do
    reader, writer = IO.pipe
    looks = Queue.new
    allow(described_class).to receive(:pause).and_return(30)
    allow(described_class).to receive(:deliver_ready) { |id, _deadline| (looks << id) && false }
    thread = Thread.new { described_class.send(:dispatch, reader) } # rubocop:disable ThreadSafety/NewThread -- the delivery thread
    writer.write([7].pack("Q"))
    expect(Timeout.timeout(5) { looks.pop }).to eq(7)
    sleep 0.1
    expect(looks).to be_empty
    writer.write([8].pack("Q"))
    expect(Timeout.timeout(5) { [looks.pop, looks.pop] }).to eq([7, 8])
  ensure
    thread&.kill&.join
    [reader, writer].each { |io| io&.close }
  end

  # Review of PR #125: a thread of the job killed the one of the Ractor after the job, the final value was nil, and the
  # delivery thread ended with an ArgumentError: no job of the process delivered any more.
  it "a final value that is not a message, because the thread of the Ractor was killed, becomes an error of the job" do
    [Struct.new(:value), Struct.new(:take)].each do |klass|
      status, error = final_value(klass.new(nil))
      expect([status, error.class, error.message]).to match([:error, Notcurses::Error, /thread was killed/])
    end
  end

  it "an error of take or value arrives as an error of the job, with the cause of Ractor::RemoteError" do
    cause = KeyError.new("in the job")
    remote = begin
      begin
        raise cause
      rescue KeyError
        raise Ractor::RemoteError, "remote"
      end
    rescue Ractor::RemoteError => e
      e
    end
    closed = Ractor::ClosedError.new("closed")
    expect(final_value(failing.new(remote))).to eq([:error, cause])
    expect(final_value(failing.new(closed))).to eq([:error, closed])
  end
end

RSpec.describe Notcurses::UI::Job, "in a new process" do
  # The "experimental" warning appears only once per process, at the first successful Ractor.new: it needs a process
  # without Ractors. The first Ractor.new fails (a Proc cannot be copied) and does not use up the warning.
  it "stderr stays empty: no experimental warning and no terminated with exception" do
    script = <<~RUBY
      require "notcurses"
      module Fail
        def self.call = raise(ArgumentError, "failed")
      end
      module Square
        def self.call(x) = x * x
      end
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(5) { ev.stop }
        begin
          ev.background(Square, proc { 1 }) { nil }
        rescue TypeError, Ractor::Error # Ractor::Error from Ruby 4.1 on
          nil
        end
        seen = []
        ev.background(Fail, on_error: ->(e) { seen << e.message }) { nil }
        ev.background(Square, 3) { |r| seen << r }
        ev.every(0.01) { ev.stop if seen.size == 2 }
        ev.run
        $stdout.write("seen \#{seen.sort_by(&:to_s).inspect}\\n")
      end
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("seen [9, \"failed\"]\n")
  end

  # With move: true Ruby 3.4.12 had a segmentation fault in the GC already with 2 concurrent jobs that return non-frozen
  # Strings (review of PR #49): the case runs in a child, and the suite survives the crash.
  it "several concurrent jobs that return non-frozen Strings all deliver, without a crash" do
    script = <<~RUBY
      require "notcurses"
      module Strings
        def self.call(id) = Array.new(10) { |k| "\#{id}-\#{k}" }
      end
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      Notcurses::Context.open(**opts) do |nc|
        got = []
        3.times do |wave|
          ev = Notcurses::UI::EventLoop.new(nc)
          ev.after(10) { ev.stop }
          5.times do |i|
            ev.background(Strings, wave * 5 + i) do |r|
              got << r
              ev.stop if got.size == (wave + 1) * 5
            end
          end
          ev.run
        end
        $stdout.write("delivered \#{got.size}, Strings \#{got.flatten.size}\\n")
      end
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 30)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("delivered 15, Strings 150\n")
  end

  # With a second thread in the Ractor of the job (the prototype of study ICH-601) the exit took about 1 s.
  it "the exit of the process with a job that does not check Job.cancelled? has no delay" do
    script = <<~RUBY
      require "notcurses"
      module Forever
        def self.call = loop { nil }
      end
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.background(Forever) { nil }
        ev.after(0.1) { ev.stop }
        ev.run
      end
      $stdout.write("exit \#{Process.clock_gettime(Process::CLOCK_MONOTONIC)}\\n")
      exit 0
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    ended = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    at = output[/\Aexit (\d+\.\d+)\n\z/, 1]
    expect(at).not_to be_nil, output
    expect(ended - Float(at)).to be < 0.5
  end

  # ICH-619: on Ruby 3.3 and 3.4 the Ractor.receive of the delivery thread hung the whole process with many concurrent
  # jobs that return many Strings: about one run in four with 8 jobs for 20 waves and 300 Strings. Here 8 jobs for 200
  # waves, ten times that load in the same process.
  it "many concurrent jobs that return many Strings all deliver, without hanging the process" do
    script = <<~RUBY
      require "notcurses"
      module Strings
        def self.call(n) = Array.new(n) { |i| "s\#{i}" }
      end
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      got = 0
      Notcurses::Context.open(**opts) do |nc|
        200.times do
          ev = Notcurses::UI::EventLoop.new(nc)
          ev.after(10) { ev.stop }
          seen = 0
          8.times do
            ev.background(Strings, 300) do |r|
              seen += 1 if r.size == 300 && r.last == "s299"
              ev.stop if seen == 8
            end
          end
          ev.run
          got += seen
        end
      end
      $stdout.write("delivered \#{got}\\n")
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 60)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("delivered 1600\n")
  end

  # Before ICH-619 the delivery thread stayed in Ractor.receive: on Ruby 3.1 a take of the application did not return,
  # on 3.3 and 3.4 it returned but the process did not exit (fact 4 of study ICH-601: two threads of the same Ractor
  # that wait for a Ractor at the same time hang). The second part tests the window between the id in the pipe and the
  # end of the Ractor of the job: on Ruby 3.x the delivery thread does not enter take until the Ractor has finished.
  it "the application waits for its own Ractor after a job and during a delivery, and the process exits" do
    script = <<~RUBY
      require "notcurses"
      Warning[:experimental] = false
      def wait_for(r) = r.respond_to?(:value) ? r.value : r.take
      module Square
        def self.call(x) = x * x
      end
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      got = nil
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(5) { ev.stop }
        ev.background(Square, 3) do |r|
          got = r
          ev.stop
        end
        ev.run
      end
      after = wait_for(Ractor.new { 6 * 7 })
      # like the delivery thread, with a fake job (negative id, which never arrives in the pipe)
      busy = Ractor.new do
        sleep 0.3
        [:ok, 5]
      end
      job = Struct.new(:message) { def deliver(*message) = (self.message = message) }.new
      Notcurses::UI::Job.instance_variable_get(:@lock).synchronize do
        Notcurses::UI::Job.instance_variable_get(:@jobs)[-1] = [job, busy]
      end
      deadline = Notcurses::Util.monotonic + 5
      taker = Thread.new { sleep 0.0002 until Notcurses::UI::Job.send(:deliver_ready, -1, deadline) }
      sleep 0.05
      during = wait_for(Ractor.new { 7 * 6 })
      taker.join
      $stdout.write("delivered \#{got}, after \#{after}, during \#{during}, value \#{job.message.inspect}\\n")
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("delivered 9, after 42, during 42, value [:ok, 5]\n")
  end

  # The pipe and the delivery thread belong to the process: the child of fork does not have the thread, and would write
  # its ids into the pipe of the parent. The first background of the child starts again with a pipe and a thread of its
  # own.
  it "in the child of fork background delivers, and the parent keeps delivering" do
    script = <<~RUBY
      require "notcurses"
      module Square
        def self.call(x) = x * x
      end
      OPTS = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      def square(x)
        got = :none
        Notcurses::Context.open(**OPTS) do |nc|
          ev = Notcurses::UI::EventLoop.new(nc)
          ev.after(3) { ev.stop }
          ev.background(Square, x) do |r|
            got = r
            ev.stop
          end
          ev.run
        end
        got
      end
      before = square(3)
      rd, wr = IO.pipe
      pid = fork do
        rd.close
        wr.write(square(4).to_s)
        wr.close
        exit!(0)
      end
      wr.close
      child = rd.read
      Process.wait(pid)
      $stdout.write("parent \#{before}, child \#{child}, parent after \#{square(5)}\\n")
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("parent 9, child 16, parent after 25\n")
  end

  # On Ruby 3.x the delivery thread waits until the Ractor of the job appears finished, and a thread left alive by the
  # job delays the end of the Ractor: after 1 s the thread takes the value anyway. On Ruby 4.0 value does not wait for
  # the thread.
  it "a job that leaves a live thread in its Ractor delivers within about 1 s" do
    script = <<~RUBY
      require "notcurses"
      module Lingering
        def self.call
          Thread.new { sleep 3 }
          :done
        end
      end
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      got = nil
      elapsed = nil
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(5) { ev.stop }
        t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        ev.background(Lingering) do |r|
          got = r
          elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
          ev.stop
        end
        ev.run
      end
      $stdout.write("\#{got.inspect} \#{elapsed.round(2)}\\n")
      $stdout.flush
      exit!(0) # without waiting for the thread left by the job
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    result, elapsed = output.split
    expect(result).to eq(":done"), output
    expect(Float(elapsed)).to be < 1.8
  end

  # Review of PR #72: a Ctrl+C during the copy of a large argument arrived, on Ruby 3.4 and 4.0, after the start of the
  # job and before the loop registered it: on exit from run the job did not receive cancel and kept working. Another
  # process sends the signal, 30 ms after the start of background: it arrives during the copy of 400,000 Strings. Second
  # round of review: the cancelled job stayed forever in the registry of Job, even if it had never started.
  it "a Ctrl+C during background does not leave a job at work after run, nor in the registry of Job" do
    script = <<~RUBY
      require "notcurses"
      module Spin
        def self.call(_data)
          n = 0
          n += 1 until Notcurses::UI::Job.cancelled?
          n
        end
      end
      big = Array.new(400_000) { |i| "s\#{i}" }
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      reason = nil
      got = 0
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(5) { ev.stop }
        ev.after(0.01) do
          Process.detach(Process.spawn("sleep 0.03; kill -INT \#{Process.pid}"))
          ev.background(Spin, big) { got += 1 }
        end
        reason = ev.run
      end
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 2
      sleep 0.01 until Ractor.count == 1 || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      registry = Notcurses::UI::Job.instance_variable_get(:@jobs)
      $stdout.write("\#{reason}, Ractor \#{Ractor.count}, blocks \#{got}, registry \#{registry.size}\\n")
      $stdout.flush
      exit!(0) # without waiting for a job still at work
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("interrupt, Ractor 1, blocks 0, registry 0\n")
  end

  # Review of PR #72: an interruption right after Ractor.new left the started job out of the registry of Job, and the
  # cancellation byte could be freed while the job was reading it. Second round: a StandardError from a trap handler
  # after Ractor.new removed the started job from the registries without cancelling it, and an exception that is not a
  # StandardError left the job that never started in the registries forever. Now every exception of the start cancels
  # the job and removes it from the registries, and the byte is no longer freed. Here spawn raises after Ractor.new, or
  # instead of Ractor.new.
  it "an exception of the start cancels the job, removes it from the registries and keeps the cancellation byte" do
    script = <<~RUBY
      require "notcurses"
      module Spin
        def self.call
          n = 0
          n += 1 until Notcurses::UI::Job.cancelled?
          n
        end
      end
      Notcurses::UI::Job.singleton_class.prepend(Module.new do
        def new(*) = ($job = super)

        private

        def spawn(*)
          raise SystemStackError, "stack level too deep" if $raise == SystemStackError

          super.tap { raise $raise }
        end
      end)
      registry = Notcurses::UI::Job.instance_variable_get(:@jobs)
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        [Interrupt, RuntimeError, SystemStackError].each do |klass|
          $raise = klass
          error = begin
            ev.background(Spin) { nil }
          rescue klass => e
            e
          end
          deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 3
          sleep 0.01 until Ractor.count == 1 || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
          freeable = $job.instance_variable_get(:@flag_memory).autorelease?
          $stdout.write("\#{error.class}: loop \#{ev.instance_variable_get(:@jobs).size}, registry \#{registry.size}, " \\
                        "cancelled \#{$job.cancelled?}, freeable byte \#{freeable}, Ractor \#{Ractor.count}\\n")
        end
      end
      $stdout.flush
      exit!(0) # without waiting for a job still at work
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 30)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq(%w[Interrupt RuntimeError SystemStackError].map do |name|
      "#{name}: loop 0, registry 0, cancelled true, freeable byte false, Ractor 1\n"
    end.join)
  end

  # Second round of review of PR #72: at the deadline of 1 s the delivery thread discarded a job still without a Ractor
  # in the registry, even if the job had started and start had not finished (for example because of a long trap handler
  # during Ractor.new), and the result was lost. Here spawn returns 1.5 s after Ractor.new.
  it "a job whose Ractor enters the registry after more than 1 s still delivers" do
    script = <<~RUBY
      require "notcurses"
      module Square
        def self.call(x) = x * x
      end
      Notcurses::UI::Job.singleton_class.prepend(Module.new do
        private

        def spawn(*)
          super.tap { sleep 1.5 }
        end
      end)
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      got = nil
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(5) { ev.stop }
        ev.background(Square, 3) do |r|
          got = r
          ev.stop
        end
        ev.run
      end
      $stdout.write("\#{got.inspect}\\n")
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("9\n")
  end

  # Review of PR #72: the process already appeared served before the delivery thread was created, and after a failed
  # Thread.new no background delivered any more.
  it "if the delivery thread is not created, the next background creates it and delivers" do
    script = <<~RUBY
      require "notcurses"
      module Square
        def self.call(x) = x * x
      end
      Thread.singleton_class.prepend(Module.new do
        def new(*args, &block)
          if !@failed && caller_locations(1, 1).first.path.end_with?("ui/job.rb")
            @failed = true
            raise ThreadError, "can't create Thread: Resource temporarily unavailable"
          end
          super
        end
      end)
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(3) { ev.stop }
        first = begin
          ev.background(Square, 2) { nil }
        rescue ThreadError => e
          e.class
        end
        got = nil
        ev.background(Square, 3) do |r|
          got = r
          ev.stop
        end
        ev.run
        $stdout.write("first \#{first}, then \#{got.inspect}\\n")
      end
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("first ThreadError, then 9\n")
  end

  # Second round of review of PR #72: an interruption that comes out of Thread.new with the thread already created left
  # an orphaned delivery thread. The next background closed its pipe, and the thread died writing the backtrace of
  # IOError to stderr, that is to the screen. The output of the child includes stderr.
  it "an orphaned delivery thread ends silently when the next background closes its pipe" do
    script = <<~RUBY
      require "notcurses"
      module Square
        def self.call(x) = x * x
      end
      Thread.singleton_class.prepend(Module.new do
        def new(*args, &block)
          thread = super
          if !$orphan && caller_locations(1, 1).first.path.end_with?("ui/job.rb")
            $orphan = thread
            raise Interrupt
          end
          thread
        end
      end)
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(3) { ev.stop }
        first = begin
          ev.background(Square, 2) { nil }
        rescue Interrupt => e
          e.class
        end
        got = nil
        ev.background(Square, 3) do |r|
          got = r
          ev.stop
        end
        ev.run
        orphan = begin
          $orphan.join(2) ? $orphan.status.inspect : "alive"
        rescue IOError => e
          e.class
        end
        $stdout.write("first \#{first}, then \#{got.inspect}, orphan \#{orphan}\\n")
      end
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("first Interrupt, then 9, orphan false\n")
  end

  # Review of PR #72: the delivery thread waited for one job at a time, and on Ruby 3.x three jobs like these delayed
  # the other jobs too, in series, by 1, 2 and 3 s. The thread left alive has a slow ensure: on Ruby 3.4 the Ractor
  # stops it at the end of the block, and the ensure keeps the Ractor alive. On Ruby 4.1 value waits for that ensure,
  # and all the jobs arrived after 3 s (ICH-878).
  it "several jobs that leave a live thread do not delay the others, and deliver within about 1 s" do
    script = <<~RUBY
      require "notcurses"
      module Lingering
        def self.call
          thread = Thread.new do
            sleep 3
          ensure
            sleep 3
          end
          Thread.pass until thread.stop? # a thread stopped before it starts does not run its ensure
          :done
        end
      end
      module Square
        def self.call(x) = x * x
      end
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      times = {}
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(8) { ev.stop }
        t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        done = lambda do |key|
          times[key] = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0).round(2)
          ev.stop if times.size == 4
        end
        3.times { |i| ev.background(Lingering) { done.call("lingering\#{i}") } }
        ev.after(0.05) { ev.background(Square, 2) { done.call("square") } }
        ev.run
      end
      $stdout.write(times.sort.map { |k, v| "\#{k}=\#{v}" }.join(" ") + "\\n")
      $stdout.flush
      exit!(0) # without waiting for the threads left by the jobs
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    times = output.scan(/(\w+)=([\d.]+)/).to_h { |k, v| [k, Float(v)] }
    expect(times.keys).to eq(%w[lingering0 lingering1 lingering2 square]), output
    expect(times["square"]).to be < 0.6, output
    expect(times.values_at("lingering0", "lingering1", "lingering2")).to all(be < 1.6), output
  end
end

# Ruby 4.1: the final value of a Ractor arrives only when its threads have ended too, so a job that leaves a thread that
# does not stop delivers a copy. The earlier versions do not wait for the threads.
RSpec.describe Notcurses::UI::Job, "with a thread left alive by the job" do
  # In a child process, starts the jobs together ("name" => "Module") and a job that only computes 0.3 and 1.3 s later.
  # Returns the lines "name: result" and the seconds from the start of each job.
  def deliveries(definitions, jobs)
    script = <<~RUBY
      require "notcurses"
      require "timeout"
      # A thread with an ensure that lasts. It has started: a thread stopped before that does not run its ensure.
      def leave_thread(seconds = 2.5, &at_end)
        thread = Thread.new do
          Thread.current.report_on_exception = false
          sleep
        ensure
          at_end&.call
          sleep seconds
        end
        Thread.pass until thread.stop?
      end
      module Square
        def self.call = 3 * 3
      end
      #{definitions}
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      jobs = { #{jobs.map { |name, job| "#{name.inspect} => #{job}" }.join(", ")} }
      lines = []
      clock = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(5) { ev.stop }
        start = lambda do |name, job|
          t0 = clock.call
          deliver = lambda do |text|
            lines << "\#{name}: \#{text} | \#{(clock.call - t0).round(2)}"
            ev.stop if lines.size == jobs.size + 2
          end
          ev.background(job, on_error: ->(e) { deliver.call("\#{e.class} \#{e.message}") }) do |r|
            deliver.call(r.is_a?(Proc) ? "Proc \#{r.call}" : r.inspect)
          end
        end
        jobs.each { |name, job| start.call(name, job) }
        [0.3, 1.3].each { |at| ev.after(at) { start.call("square\#{at}", Square) } }
        ev.run
      end
      $stdout.write(lines.join("\n") + "\n")
      $stdout.flush
      exit!(0) # without waiting for the threads left by the jobs
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    results = output.scan(/^([\w.]+): (.*) \| ([\d.]+)$/).to_h { |name, text, time| [name, [text, Float(time)]] }
    expect(results.keys).to match_array([*jobs.keys, "square0.3", "square1.3"]), output
    expect(results.values_at("square0.3", "square1.3")).to all(match(["9", be < 0.6])), output
    results
  end

  def value_waits? = Ractor.method_defined?(:alive?)

  # The threads were listed only once: B, started by the ensure of A, was not stopped nor counted, and after 1 s value
  # waited for it in the delivery thread.
  it "a thread that starts another one while it stops does not delay the other jobs" do
    definitions = <<~RUBY
      module Respawn
        def self.call
          leave_thread(0) { leave_thread }
          :done
        end
      end
    RUBY
    expect(deliveries(definitions, "respawn" => "Respawn")).to include("respawn" => [":done", be < 1.6])
  end

  # The exception reached the body of the Ractor before the id was in the pipe, and the job never delivered.
  it "an exception that the thread raises in the job while it stops does not lose the result" do
    definitions = <<~RUBY
      module RaiseInJob
        def self.call
          job = Thread.current
          leave_thread { job.raise("from the thread") }
          :done
        end
      end
      module AbortOnException
        def self.call
          thread = Thread.new do
            Thread.current.report_on_exception = false
            Thread.current.abort_on_exception = true
            sleep
          ensure
            raise "from the ensure"
          end
          Thread.pass until thread.stop?
          :done
        end
      end
    RUBY
    results = deliveries(definitions, "raise" => "RaiseInJob", "abort" => "AbortOnException")
    expect(results).to include("raise" => [":done", be < 1.6], "abort" => [":done", be < 1.6])
  end

  it "a thread that kills the one of the job while it stops gives an error on Ruby 4.1, and the other jobs deliver" do
    definitions = <<~RUBY
      module KillJob
        def self.call
          job = Thread.current
          leave_thread(0) { job.kill }
          :done
        end
      end
    RUBY
    text, time = deliveries(definitions, "kill" => "KillJob")["kill"]
    expect(text).to value_waits? ? match(/\ANotcurses::Error .*thread was killed/) : eq(":done")
    expect(time).to be < 1.6
  end

  it "a thread that kills the one of the job and then does not stop does not lose the result, on every version" do
    definitions = <<~RUBY
      module KillSlow
        def self.call
          job = Thread.current
          leave_thread { job.kill }
          :done
        end
      end
    RUBY
    expect(deliveries(definitions, "kill" => "KillSlow")).to include("kill" => [":done", be < 1.6])
  end

  it "a result that cannot be copied becomes an error on Ruby 4.1, and arrives as it is on the earlier versions" do
    definitions = <<~RUBY
      module ProcAndThread
        def self.call
          leave_thread
          proc { 42 }
        end
      end
    RUBY
    text, time = deliveries(definitions, "proc" => "ProcAndThread")["proc"]
    if value_waits?
      expect(text).to eq("Notcurses::Error background: a thread left by the job does not stop, and the result (Proc) " \
                         "cannot be copied to the loop (Ractor::Error): stop the threads of the job before it returns")
    else
      expect(text).to eq("Proc 42")
    end
    expect(time).to be < 1.6
  end

  # The copy is built in the delivery thread, and for a Hash in a cycle it calls the hash method of a key that has no
  # instance variables yet: the exception ended the thread, and no job of the process delivered any more.
  it "a copy that fails on arrival becomes an error of the job, and the other jobs keep delivering" do
    definitions = <<~RUBY
      class Node
        attr_reader :edges
        def initialize(name) = (@name, @edges = name, {})
        def hash = @name.downcase.hash
        def eql?(other) = hash == other.hash
        def inspect = "node"
      end
      module Cycle
        def self.call
          a, b = Node.new("a"), Node.new("b")
          a.edges[b] = 1
          b.edges[a] = 2
          leave_thread
          a
        end
      end
    RUBY
    text, time = deliveries(definitions, "cycle" => "Cycle")["cycle"]
    expect(text).to value_waits? ? start_with("NoMethodError") : eq("node")
    expect(time).to be < 1.6
  end

  # Timeout.timeout leaves its own thread in the Ractor of the job. Only on Ruby 4.1: in the Ractors of Ruby 3.4 it
  # raises Ractor::IsolationError.
  it "with a thread that stops at once the result is not copied, on every version" do
    definitions = <<~RUBY
      module ThreadProc
        def self.call
          thread = Thread.new { sleep }
          Thread.pass until thread.stop?
          proc { 42 }
        end
      end
      module TimeoutProc
        def self.call = Timeout.timeout(5) { proc { 42 } }
      end
    RUBY
    jobs = {"thread" => "ThreadProc"}
    jobs["timeout"] = "TimeoutProc" if value_waits?
    expect(deliveries(definitions, jobs).values_at(*jobs.keys)).to all(match(["Proc 42", be < 1.6]))
  end

  it "after cancel neither the block nor on_error: runs" do
    script = <<~RUBY
      require "notcurses"
      module Lingering
        def self.call
          thread = Thread.new do
            sleep
          ensure
            sleep 1
          end
          Thread.pass until thread.stop?
          :done
        end
      end
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      called = []
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(1.5) { ev.stop }
        ev.background(Lingering, on_error: ->(e) { called << e }) { |r| called << r }.cancel
        ev.run
      end
      $stdout.write(called.inspect)
      $stdout.flush
      exit!(0)
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("[]")
  end
end
