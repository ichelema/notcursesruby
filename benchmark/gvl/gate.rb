# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/render.c
# frozen_string_literal: true

# Counters of the "exclusive gate" of Notcurses::Guard, for
# benchmark/gvl/facts.rb (fact 14). The prototype of the study ICH-602, which
# was here, has become lib/notcurses/guard.rb (ICH-609): this file does not
# change the protocol, it only measures. A prepend on the singleton class of
# Guard wraps Guard.exclusive, leave_gate and wait_gate of lib/ and always calls
# super.
#
#   require "notcurses"
#   require_relative "gate" # before opening the context
#
# The measurements apply to the calls with enabled true (Context.new with
# release_gvl: true): with false Guard.exclusive does not go through the gate.

require "notcurses"

module GvlGate
  # The file of Guard.run: others_inside looks for its frames in the stack.
  GUARD_FILE = Notcurses::Guard.method(:run).source_location.first
  # Variable of the thread (not of the Fiber: on Ruby 3.1 Util.blocking can run
  # the block in a new Fiber): true if leave_gate has been called after the last
  # entry into exclusive.
  LEFT = :gvl_gate_left

  # Measurements for facts.rb, one line per decision and per wait (a single <<):
  # CALLS has :free (without the GVL), :busy (busy gate or nested call) and :ops
  # (another thread inside a Guard.run); WAITS has [thread, seconds]; INSIDE
  # has, for each :ops, the operations of the other threads at that moment
  # ("file#method (state of the thread)").
  CALLS = []
  WAITS = []
  INSIDE = []

  def self.clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def self.thread_name(thread)
    return "main" if thread.equal?(Thread.main)

    thread.name || "thread"
  end

  def self.reset!
    CALLS.clear
    WAITS.clear
    INSIDE.clear
  end

  # The wrapper operations of the other threads: the method that called the
  # outermost Guard.run in the stack, and the state of the thread (run = ready,
  # waits for the GVL; sleep = stopped inside the operation; at the gate =
  # stopped at the entry of a Guard.run, even one nested in an operation in
  # progress).
  def self.others_inside
    Thread.list.filter_map do |thread|
      next if thread.equal?(Thread.current)

      trace = thread.backtrace_locations || []
      index = trace.rindex { |l| l.path == GUARD_FILE && l.base_label == "run" }
      from = index && trace[index + 1]
      next unless from

      waiting = trace.any? { |l| l.path == GUARD_FILE && l.base_label == "wait_gate" }
      "#{File.basename(from.path, ".rb")}##{from.base_label} (#{waiting ? "at the gate" : thread.status})"
    end
  end

  # @return [Hash] calls without the GVL and with the GVL, and waits at the entry per thread
  def self.report
    calls = CALLS.dup
    waits = WAITS.dup.group_by(&:first).transform_values do |list|
      {count: list.size, max_ms: (list.map(&:last).max * 1000).round(2)}
    end
    {free: calls.count(:free), held_busy: calls.count(:busy), held_ops: calls.count(:ops), waits: waits,
     inside: INSIDE.dup.flatten.tally}
  end

  # On top of the methods of Notcurses::Guard (prepend on its singleton class).
  module Measure
    # @return [Thread, nil] the thread inside a call without the GVL
    def gate_owner = @exclusive

    # The decision of lib/ is read at the entry of the block: free true is
    # :free; otherwise leave_gate called before the block means that the gate
    # had been taken but another thread was inside (:ops), and the rest is a
    # busy gate or a nested call (:busy). With the veto (a user resize callback)
    # the call does not go through the gate and is not counted, as with enabled
    # false.
    def exclusive(enabled, veto: nil)
      return super unless enabled && !veto&.call

      Thread.current.thread_variable_set(LEFT, false)
      super do |free|
        why = if free
          :free
        else
          Thread.current.thread_variable_get(LEFT) ? :ops : :busy
        end
        INSIDE << GvlGate.others_inside if why == :ops
        CALLS << why
        yield free
      end
    end

    private

    def leave_gate
      Thread.current.thread_variable_set(LEFT, true)
      super
    end

    def wait_gate
      t0 = GvlGate.clock
      begin
        super
      ensure
        WAITS << [GvlGate.thread_name(Thread.current), GvlGate.clock - t0]
      end
    end
  end
end

Notcurses::Guard.singleton_class.prepend(GvlGate::Measure)
