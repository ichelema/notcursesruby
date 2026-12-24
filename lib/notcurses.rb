# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# Ruby binding for notcurses 3.0.18.
#
# - Notcurses::FFI (lib/notcurses/ffi): raw FFI layer, a 1:1 mapping of the C
#   API (Phase 1).
# - The rest of the module: idiomatic wrapper (Phase 2) with classes, blocks,
#   exceptions and memory management.
#
# Thread safety: notcurses is not thread-safe, and the wrapper does not
# serialize the methods: a context and all its objects must be used by one
# thread at a time, and the code that uses several threads synchronizes the
# sequences (for example a write plus the render). The wrapper only guarantees
# that releasing the GVL does not make two C calls overlap: the write of the
# frame ({Notcurses::Context#render}, {Notcurses::Context#refresh},
# {Notcurses::Plane#render_pile}, and {Notcurses::Plane#scrollup} and
# {Notcurses::Plane#scrollup_child} on the stdplane) releases the GVL only if no
# other thread is inside a wrapper operation, and meanwhile the operations of
# the other threads wait at the entry (release_gvl: of
# {Notcurses::Context#initialize} turns the release off). A user resize callback
# never runs during a write without the GVL. The newline of a write on the
# scrolling stdplane also writes a frame: it releases the GVL under the same
# conditions, if no other Ruby thread is computing. The other short writes hold
# the GVL. The only exception to the use from one thread: during
# {Notcurses::UI::EventLoop#run} an input thread of the context reads the keys
# with +notcurses_getvec+, which notcurses allows in parallel with the render
# (during a write without the GVL it waits at the entry like the others).
# Besides the gate of the write without the GVL, the only internal lock protects
# the registry of the active context (notcurses allows only one context per
# process).
#
# Fiber scheduler: the blocks that notcurses calls inside a C call (the resize
# of a plane, {Notcurses::Visual#stream}, {Notcurses::Tree},
# {Notcurses::Tabbed}) run in a blocking context. Inside these blocks sleep and
# I/O stop the thread and do not go through the scheduler, so no other Fiber
# re-enters notcurses in the middle of the call. Without a scheduler nothing
# changes. On Ruby 3.1, which has no Fiber.blocking, under a scheduler the block
# runs in a new blocking Fiber: Fiber.current is another Fiber, the Fiber-local
# values (Thread.current[:key]) of the caller are not visible, and a throw out
# of the block becomes UncaughtThrowError instead of LocalJumpError.
#
# @example
#   require 'notcurses'
#   Notcurses::Context.open do |nc|
#     nc.stdplane.putstr('hello', y: 0, x: 0)
#     nc.render
#   end
module Notcurses
end

require_relative "notcurses/ffi"
require_relative "notcurses/error"
require_relative "notcurses/util"
require_relative "notcurses/version"
require_relative "notcurses/format"
require_relative "notcurses/resource"
require_relative "notcurses/guard"
require_relative "notcurses/channel"
require_relative "notcurses/pixel"
require_relative "notcurses/input"
require_relative "notcurses/stats"
require_relative "notcurses/cell"
require_relative "notcurses/plane"
require_relative "notcurses/input_reader"
require_relative "notcurses/init_relay"
require_relative "notcurses/context"
require_relative "notcurses/palette"
require_relative "notcurses/direct"
require_relative "notcurses/visual"
require_relative "notcurses/widgets/widget"
require_relative "notcurses/widgets/selector"
require_relative "notcurses/widgets/multiselector"
require_relative "notcurses/widgets/menu"
require_relative "notcurses/widgets/reader"
require_relative "notcurses/widgets/reel"
require_relative "notcurses/widgets/tabbed"
require_relative "notcurses/widgets/tree"
require_relative "notcurses/widgets/plot"
require_relative "notcurses/widgets/progbar"
require_relative "notcurses/fd_plane"
require_relative "notcurses/subprocess"
require_relative "notcurses/ui"
