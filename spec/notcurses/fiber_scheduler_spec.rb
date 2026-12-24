# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# ICH-604: under a Fiber scheduler the callbacks called by notcurses run in a
# blocking context, so they are not suspended in the middle of the C call.
RSpec.describe "Callbacks of notcurses under a Fiber scheduler" do
  include_context "with a notcurses context"

  # Minimal scheduler: it counts the calls to kernel_sleep and never suspends,
  # so Fiber.schedule runs the block to the end.
  let(:scheduler_class) do
    Class.new do
      attr_reader :sleeps

      def initialize
        @sleeps = 0
      end

      def kernel_sleep(*)
        @sleeps += 1
        true
      end

      def io_wait(_io, events, _timeout) = events

      def block(*) = true

      def unblock(*) = nil

      def fiber_interrupt(*) = nil

      def close = nil

      def fiber(&)
        Fiber.new(blocking: false, &).tap(&:resume)
      end
    end
  end

  # Fiber#blocking? is false in a non-blocking Fiber; Fiber.blocking exists since Ruby 3.2.
  let(:fiber_blocking_api) { Fiber.respond_to?(:blocking) }

  # Runs the block in a non-blocking Fiber under the test scheduler.
  # @return the scheduler, with the calls to kernel_sleep counted
  def under_scheduler(&)
    scheduler = scheduler_class.new
    Fiber.set_scheduler(scheduler)
    Fiber.schedule(&)
    scheduler
  ensure
    Fiber.set_scheduler(nil)
  end

  # Child of the stdplane; at the end it destroys the whole family.
  def with_parent
    parent = nc.stdplane.create_child(rows: 10, cols: 20)
    yield parent
  ensure
    parent.family_destroy if parent && !parent.closed?
  end

  it "the test scheduler receives sleep from a non-blocking Fiber" do
    blocking = nil
    scheduler = under_scheduler do
      blocking = Fiber.current.blocking?
      sleep 0
    end
    expect(blocking).to be(false)
    expect(scheduler.sleeps).to eq(1)
  end

  it "a resize callback that calls sleep does not go through the scheduler" do
    with_parent do |p|
      p.create_child(rows: 2, cols: 2, resize: ->(_) { sleep 0 })
      scheduler = under_scheduler { p.resize(11, 21) }
      expect(scheduler.sleeps).to eq(0)
    end
  end

  it "the drawing block of Tree that calls sleep does not go through the scheduler" do
    calls = 0
    tree = nil
    scheduler = under_scheduler do
      tree = Notcurses::Tree.new(nc.stdplane.create_child(rows: 6, cols: 20), items: %w[a b]) do |_p, _v, _d|
        calls += 1
        sleep 0
        1
      end
    end
    expect(calls).to be_positive
    expect(scheduler.sleeps).to eq(0)
  ensure
    tree&.close
  end

  it "the block of a tab of Tabbed that calls sleep does not go through the scheduler" do
    calls = 0
    tabbed = Notcurses::Tabbed.new(nc.stdplane.create_child(rows: 4, cols: 20))
    tabbed.add("X") do |_tab, _content|
      calls += 1
      sleep 0
    end
    calls = 0
    scheduler = under_scheduler { tabbed.redraw }
    expect(calls).to be_positive
    expect(scheduler.sleeps).to eq(0)
  ensure
    tabbed&.close
  end

  it "the block of Visual#stream that calls sleep does not go through the scheduler" do
    calls = 0
    mkv = File.expand_path("../fixtures/visual/frames.mkv", __dir__)
    scheduler = Notcurses::Visual.open(mkv) do |v|
      under_scheduler do
        v.stream(blitter: :ascii) do
          calls += 1
          sleep 0
          nil
        end
      end
    end
    expect(calls).to eq(4)
    expect(scheduler.sleeps).to eq(0)
  end

  it "Util.guard runs the block in a blocking context" do
    blocking = nil
    scheduler = under_scheduler do
      Notcurses::Util.guard([], nil) do
        blocking = Fiber.current.blocking?
        sleep 0
      end
    end
    expect(blocking).to be_truthy
    expect(scheduler.sleeps).to eq(0)
  end

  it "throw in the callback stays an error of the callback: LocalJumpError, UncaughtThrowError on Ruby 3.1" do
    error = nil
    with_parent do |p|
      p.create_child(rows: 2, cols: 2, resize: ->(_) { throw :fuori })
      under_scheduler do
        catch(:fuori) { p.resize(11, 21) }
      rescue => e
        error = e
      end
    end
    expect(error).to be_a(fiber_blocking_api ? LocalJumpError : UncaughtThrowError)
    expect(nc.callback_errors).to be_empty
  end

  it "the callback sees Fiber.current and the Fiber-local values of the caller, but not on Ruby 3.1" do
    seen = []
    outer = nil
    with_parent do |p|
      p.create_child(rows: 2, cols: 2, resize: ->(_) { seen.push(Fiber.current, Thread.current[:ich604]) })
      under_scheduler do
        outer = Fiber.current
        Thread.current[:ich604] = :chiamante
        p.resize(11, 21)
      end
    end
    if fiber_blocking_api
      expect(seen).to eq([outer, :chiamante])
    else
      expect(seen.first).not_to equal(outer)
      expect(seen.last).to be_nil
    end
  end

  it "without a scheduler the callback runs in the Fiber of the caller, as before" do
    seen = []
    with_parent do |p|
      Thread.current[:ich604] = :chiamante
      p.create_child(rows: 2, cols: 2, resize: ->(_) { seen.push(Fiber.current, Thread.current[:ich604]) })
      p.resize(11, 21)
    ensure
      Thread.current[:ich604] = nil
    end
    expect(seen).to eq([Fiber.current, :chiamante])
  end

  it "in a non-blocking Fiber without a scheduler the callback runs in the Fiber of the caller, also on Ruby 3.1" do
    seen = []
    outer = nil
    error = nil
    with_parent do |p|
      p.create_child(rows: 2, cols: 2, resize: ->(_) { seen.push(Fiber.current, Thread.current[:ich604]) })
      p.create_child(rows: 2, cols: 2, resize: ->(_) { throw :fuori })
      Fiber.new do
        outer = Fiber.current
        Thread.current[:ich604] = :chiamante
        catch(:fuori) { p.resize(11, 21) }
      rescue => e
        error = e
      end.resume
    end
    expect(seen).to eq([outer, :chiamante])
    expect(error).to be_a(LocalJumpError)
  end
end
