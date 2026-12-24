# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/notcurses.c
# frozen_string_literal: true

# Study ICH-600: does the hook Fiber::Scheduler#blocking_operation_wait (Ruby
# 3.4+) move the FFI calls with blocking: true out of the loop of the Fibers?
#
# Usage, from the root of the repository (only the ffi gem is needed, not
# notcurses):
#
#   ruby benchmark/fiber/hook.rb
#
# A Fiber counts a tick every TICK_MS ms; another Fiber does an operation that
# lasts about 100 ms. If the scheduler receives the operation from the hook, it
# runs it in a thread and the Fiber that counts goes on (about 100 / TICK_MS
# ticks); otherwise the operation stops the thread of the loop and the ticks are 0.
# The operations: usleep of the libc with and without blocking: true (declared
# here, not in the FFI layer of the project) and, as a control, Ruby operations
# that release the GVL.

require "ffi"
require "zlib"
require_relative "scheduler"

TICK_MS = 5

# usleep of the libc, with and without the release of the GVL.
module LibC
  extend FFI::Library

  ffi_lib FFI::Library::LIBC
  attach_function :usleep_blocking, :usleep, [:uint], :int, blocking: true
  attach_function :usleep_plain, :usleep, [:uint], :int
end

# ProtoScheduler with the hook: counts the operations that it receives and runs
# them in a thread, with the calling Fiber suspended.
class HookScheduler < ProtoScheduler
  attr_reader :offloaded

  def initialize(...)
    super
    @offloaded = 0
  end

  def blocking_operation_wait(work)
    @offloaded += 1
    fiber = Fiber.current
    thread = Thread.new do # rubocop:disable ThreadSafety/NewThread -- the worker of the operation
      work.call
    ensure
      unblock(nil, fiber)
    end
    block(nil)
    thread.value
  end
end

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

def probe(name)
  scheduler = HookScheduler.new
  Fiber.set_scheduler(scheduler)
  ticks = 0
  done = false
  elapsed = nil
  Fiber.schedule do
    until done
      sleep TICK_MS / 1000.0
      ticks += 1
    end
  end
  Fiber.schedule do
    sleep 0.02 # the counter starts first
    ticks = 0
    t0 = now
    yield
    elapsed = now - t0
    done = true
  end
  scheduler.run { done }
  Fiber.set_scheduler(nil)
  format("| %s | %d | %d | %.0f |", name, scheduler.offloaded, ticks, elapsed * 1000)
end

big = Random.new(1).bytes(64 * 1_048_576)
probes = {
  "usleep FFI blocking: true" => -> { LibC.usleep_blocking(100_000) },
  "usleep FFI without blocking" => -> { LibC.usleep_plain(100_000) },
  "Zlib.deflate of 64 MB" => -> { Zlib.deflate(big) },
  "IO::Buffer#copy of 64 MB" => lambda {
    Warning[:experimental] = false
    dst = IO::Buffer.new(big.bytesize)
    dst.copy(IO::Buffer.for(big))
  }
}

puts "Ruby #{RUBY_VERSION}, ffi #{FFI::VERSION}", ""
puts "| Operation | Calls to the hook | Ticks during the operation | ms |"
puts "| --- | --- | --- | --- |"
probes.each { |name, op| puts probe(name, &op) }
