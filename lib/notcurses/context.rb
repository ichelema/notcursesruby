# frozen_string_literal: true

require "io/console"
# IO#wait_readable has been in the core since Ruby 3.2: on 4.0 require 'io/wait' prints a warning.
require "io/wait" unless IO.method_defined?(:wait_readable)
require "tempfile"

module Notcurses
  @active_context = nil
  @context_lock = Mutex.new

  class << self
    # Active context of the process (notcurses allows only one, of any type: a
    # second +notcurses_init+ or +ncdirect_init+ fails).
    #
    # @return [Context, Direct, nil]
    attr_reader :active_context

    # Registers ctx as the active context.
    #
    # @api private
    # @raise [InitError] if another context is already active
    def acquire_context(ctx)
      @context_lock.synchronize do
        if @active_context
          raise InitError, "a #{@active_context.class.name} is already active: notcurses allows only one " \
                           "context per process (close the active one before you open another)"
        end

        @active_context = ctx
      end
    end

    # Removes ctx from the registry (no-op if ctx is not the active context). It
    # also works inside a +trap+ handler.
    #
    # @api private
    def release_context(ctx)
      @context_lock.synchronize { @active_context = nil if @active_context.equal?(ctx) }
    rescue ThreadError
      # in a trap handler Ruby forbids Mutex#lock: the handler runs in the main thread with the GVL, and only the owner
      # removes its own entry
      @active_context = nil if @active_context.equal?(ctx)
    end

    # Alignment of an object of width u in a space of width avail
    # (+notcurses_align+).
    #
    # @param avail [Integer] available space (columns or rows), a C int
    # @param align [Symbol] :left, :center, :right (:top and :bottom are
    #   synonyms of :left and :right)
    # @param u [Integer] size of the object, a C int
    # @return [Integer] offset of the object (negative if u > avail)
    # @raise [TypeError, ArgumentError] if an argument is not valid (including
    #   :unaligned, for which the C function returns -INT_MAX)
    def align(avail, align, u)
      Util.int!(avail, "avail")
      Util.int!(u, "u")
      FFI.notcurses_align(avail, Util.placement_align_value(align), u)
    end
  end

  # Closes at exit the context that is still open, to leave the terminal in a
  # clean state. Only in the process that created it: a child created with fork
  # must not restore the terminal of the parent. With an init still stuck in the
  # C code (a terminal that does not answer the queries) it starts the watchdog
  # thread of {Util.watch_init}, which ends the process (ICH-576).
  at_exit do
    ctx = Notcurses.active_context
    next unless ctx && ctx.pid == Process.pid

    Util.watch_init(ctx.pending_init, $!)
    # also a context already closed for new calls: close runs the stop that is still pending, if no operation is in
    # progress
    begin
      ctx.close
    ensure
      # with the stop still pending, the exit would wait for the thread (InitRelay#wake); with the init in progress the
      # relay is still needed
      ctx.init_relay&.close unless ctx.pending_init
    end
  rescue => e
    warn "notcurses: closing the context at exit failed: #{e.message}"
  end

  # The libraries stay loaded until the end of the process (ICH-737). With the
  # stop still pending at exit (a Fiber suspended in a callback called by the C
  # code, ICH-541) the input thread of notcurses stays in ppoll (in.c:2562,
  # input_thread in.c:2621-2635): the final cleanup of Ruby frees the handles of
  # ffi, which calls dlclose, and then closes the IOs; the hangup of the pty
  # woke the thread up in unmapped code (SIGSEGV). ffi keeps the handles for the
  # whole life of the process anyway: RTLD_NODELETE changes only that cleanup,
  # also for a stop deferred by an at_exit hook that runs after this one. Not on
  # Apple, where ffi does not call dlclose and a dlopen without RTLD_LOCAL would
  # make the symbols global, nor with an ffi backend without RTLD_NOLOAD and
  # RTLD_NODELETE (JRuby).
  if !::FFI::Platform.mac? && ::FFI::DynamicLibrary.const_defined?(:RTLD_NOLOAD) &&
      ::FFI::DynamicLibrary.const_defined?(:RTLD_NODELETE)
    FFI.ffi_libraries.each do |lib|
      ::FFI::DynamicLibrary.open(lib.name, ::FFI::DynamicLibrary::RTLD_NOW | ::FFI::DynamicLibrary::RTLD_NOLOAD |
        ::FFI::DynamicLibrary::RTLD_NODELETE)
    end
  end

  # Process.daemon forks without Process._fork, and the process that created the
  # context exits with _exit inside daemon(3), without the stop: the terminal
  # would stay in the mode set by the init (no echo, non-canonical mode). With a
  # context open in this process, daemon raises an error before the fork. In a
  # child created with fork the context belongs to the parent: daemon does not
  # change.
  # @api private
  module DaemonGuard
    # @raise [ContextError, DirectError] if a {Context} or a {Direct} created by
    #   this process is still registered (also with the stop pending)
    def daemon(...)
      ctx = Notcurses.active_context
      if ctx&.pid == Process.pid
        raise ctx.is_a?(Direct) ? DirectError : ContextError,
          "Process.daemon with an open #{ctx.class.name}: the process that created it would exit without " \
          "restoring the terminal (close the context before Process.daemon)"
      end

      super
    end
  end
  private_constant :DaemonGuard
  Process.singleton_class.prepend(DaemonGuard)

  # Capabilities of the terminal (+nccapabilities+), copied when they are read.
  class Capabilities
    # @return [Integer] number of colors in the palette
    attr_reader :colors

    # @param caps [FFI::NcCapabilities]
    # @api private
    def initialize(caps)
      @colors = caps[:colors]
      @utf8 = caps[:utf8]
      @rgb = caps[:rgb]
      @can_change_colors = caps[:can_change_colors]
      @halfblocks = caps[:halfblocks]
      @quadrants = caps[:quadrants]
      @sextants = caps[:sextants]
      @octants = caps[:octants]
      @braille = caps[:braille]
      @change_color = FFI.nccapability_canchangecolor(caps)
      freeze
    end

    # @return [Boolean] the terminal accepts UTF-8
    def utf8? = @utf8

    # @return [Boolean] the terminal accepts 24-bit RGB colors
    def rgb? = @rgb

    # @return [Boolean] the terminal reports that it can change the palette
    def can_change_colors? = @can_change_colors

    # @return [Boolean] the palette can really be changed: can_change_colors and
    #   at least 256 colors (+nccapability_canchangecolor+)
    def can_change_color? = @change_color

    # @return [Boolean] half blocks (2x1 blitter) available
    def halfblocks? = @halfblocks

    # @return [Boolean] quadrants (2x2 blitter) available
    def quadrants? = @quadrants

    # @return [Boolean] sextants (3x2 blitter) available
    def sextants? = @sextants

    # @return [Boolean] octants (4x2 blitter) available
    def octants? = @octants

    # @return [Boolean] Braille available
    def braille? = @braille
  end

  # A notcurses context (+struct notcurses*+): the terminal in "rendered" mode,
  # with piles of planes, rendering and input.
  #
  # Only one context (Context or {Direct}) can be active in the process. Always
  # close the context: {.open} with a block does it by itself, also after an
  # exception. When the process exits, an +at_exit+ hook closes a context that
  # is still open, only in the process that created it. In a child created with
  # +fork+ the copied context still belongs to the parent: {#close} marks it
  # closed without calling notcurses and without touching the terminal.
  # +Process.daemon+ with the context open raises ContextError before the fork,
  # and the context stays open: close it before +Process.daemon+ (the process
  # that created it exits inside daemon without the stop).
  #
  # Lifecycle of the related objects: the planes ({Plane}), the widgets and the
  # other objects created by the context become unusable (ClosedError) when the
  # context closes; {#close} first destroys the widgets that are still open,
  # then calls +notcurses_stop+, which frees all the planes.
  #
  # Threads: notcurses is not thread-safe. Use the context and its objects from
  # one thread at a time; the wrapper adds no locks.
  #
  # Effects on the process while the context is active: a notcurses thread reads
  # stdin (fd 0, set to O_NONBLOCK; do not read STDIN from Ruby), the terminal
  # is in cbreak mode, and {#close} discards the unread input. termtype: changes
  # +ENV['TERM']+ permanently (the wrapper restores it only if the init fails).
  #
  # Split sequences: notcurses needs each escape sequence in a single read.
  # During the init the wrapper takes care of this (reassemble_replies: of
  # {#initialize}); afterwards, an arrow key or a mouse report that arrives in
  # two pieces (for example over a slow network) becomes the keys Esc, +[+ and
  # the characters that follow, and the next sequence, if it is shorter, can
  # fail an assert of notcurses 3.0.18 (in.c:2229), which stops the process.
  # With the mouse on ({#mice_enable}) there are more sequences, and therefore
  # more risk.
  #
  # Terminal resize: with the default no_winch_sighandler: true notcurses does
  # not install a SIGWINCH handler; {#render} and {#refresh} read the new size
  # anyway. To react at once use +trap('WINCH')+ and then {#refresh}. With the
  # handler of notcurses the {Key::RESIZE} event arrives only together with the
  # next input (notcurses blocks SIGWINCH and SIGCONT in the internal thread
  # that runs the init, not in the threads of the caller).
  #
  # The same flag also removes the SIGCONT handler of notcurses: after Ctrl+Z
  # and fg the render does not redraw the whole screen (the text written by the
  # shell stays) and {Key::SIGNAL} does not arrive. The remedy is a
  # +trap('CONT')+ that only sets a flag, then {#refresh} from the main loop,
  # never inside the trap: notcurses is not reentrant. {UI::EventLoop#run}
  # already does this. While the process is stopped the terminal stays in the
  # mode set by notcurses (alternate screen, mouse tracking).
  #
  # @example
  #   Notcurses::Context.open do |nc|
  #     plane = nc.stdplane
  #     plane.set_fg_rgb(255, 200, 0).putstr('hello', y: 1, x: 2)
  #     nc.render
  #     nc.get(timeout: 2)
  #   end
  class Context
    include Resource
    extend Resource::ClassMethods

    # Mouse events for {#mice_enable}.
    MICE_EVENTS = {
      none: FFI::NCMICE_NO_EVENTS,
      move: FFI::NCMICE_MOVE_EVENT,
      button: FFI::NCMICE_BUTTON_EVENT,
      drag: FFI::NCMICE_DRAG_EVENT,
      all: FFI::NCMICE_ALL_EVENTS
    }.freeze

    # Slots of one read chunk of {#getvec}: the input queue of notcurses holds
    # at most BUFSIZ events (8192 with glibc, in.c:1961).
    GETVEC_MAX = 8192
    private_constant :GETVEC_MAX
    # Seconds that a terminal with 0 rows or 0 columns has to get its size,
    # before the init.
    SIZE_WAIT = 0.5
    private_constant :SIZE_WAIT

    # Private fields of +struct notcurses+ up to lfdimy (notcurses 3.0.18,
    # src/lib/internal.h:332-351): the public API does not give the area of the
    # last frame, its cells and its egcpool. Only {#area_dims}, {#frame_pool}
    # and {#complete_frame!}, which check the version of the library, read them.
    # rasterstate and egcpool are nested structs: FFI computes their trailing
    # padding.
    #
    # @api private
    class Internals < ::FFI::Struct
      # +rasterstate+ (internal.h:129-165), with the fields of +fbuf+
      # (fbuf.h:25-29)
      class RasterState < ::FFI::Struct
        layout :size, :uint64, :used, :uint64, :buf, :pointer, :y, :int, :x, :int, :lastsrcp, :pointer,
          :lastr, :uint, :lastg, :uint, :lastb, :uint, :lastbr, :uint, :lastbg, :uint, :lastbb, :uint,
          :logendy, :int, :logendx, :int, :curattr, :uint16, :fgelidable, :bool, :bgelidable, :bool,
          :fgpalelidable, :bool, :bgpalelidable, :bool, :fgdefelidable, :bool, :bgdefelidable, :bool
      end

      # +egcpool+ (egcpool.h:28-33)
      class EgcPool < ::FFI::Struct
        layout :pool, :pointer, :poolsize, :int, :poolused, :int, :poolwrite, :int
      end

      layout :stdplane, :pointer, :rstate, RasterState, :lastframe, :pointer, :last_pile, :pointer,
        :pool, EgcPool, :lfdimx, :uint, :lfdimy, :uint
    end
    private_constant :Internals

    # @return [Integer] pid of the process that created the context
    # @api private
    attr_reader :pid

    # Counter of the destructions of planes: it invalidates the "borrowed"
    # planes (see {Plane}).
    # @return [Integer]
    # @api private
    attr_reader :generation

    # Exceptions raised by callbacks that the C code calls later (resize, ...).
    # @return [Array<Exception>]
    # @api private
    attr_reader :callback_errors

    # Restores of the base cell in progress (Plane#keeping_base_cell), resets of
    # logrow to zero (Plane#rewriting_rows) and restores of the cursor of the
    # stdplane past the end of its row (Plane#keeping_row_end), to run before
    # each Ruby resize callback, with the address of the plane that the C code
    # has resized, or nil for the callback of a root plane.
    # @return [Array<Proc>]
    # @api private
    attr_reader :base_restores

    # Resize callbacks that the wrapper has not set and that
    # {#foreign_resize_function} replaces during a C resize, by address of their
    # plane (Plane#before_foreign_callback). They are here, and not in a local
    # variable, so that the function finds them even if an exception leaves it
    # on the plane.
    # @return [Hash{Integer => ::FFI::Pointer}]
    # @api private
    attr_reader :replaced_callbacks

    # The function of {Plane.foreign_resize_function}: a single one, alive as
    # long as the context, so that a plane never keeps a freed function.
    # @return [::FFI::Function]
    # @api private
    attr_reader :foreign_resize_function

    # Vetoes of {Guard.exclusive}. resize_veto is true when the context has a
    # user Ruby resize callback, which notcurses calls inside
    # +notcurses_refresh+ and +ncplane_scrollup+ of the stdplane; raster_veto is
    # true when, in addition, +ncpile_rasterize+ can call it: with the SIGWINCH
    # handler of notcurses it does a +notcurses_refresh+ after a resize
    # (render.c:1538-1541, in.c:31-39).
    # @return [Proc]
    # @api private
    attr_reader :resize_veto, :raster_veto

    # Records that the context has a user resize callback. The flag is never
    # cleared: there is no need to follow close, dup and the changes of
    # callback, because the veto only makes the call hold the GVL.
    # @return [true]
    # @api private
    def user_resize! = (@user_resize = true)

    # Starts notcurses (+notcurses_init+, or +notcurses_core_init+ with core:
    # true).
    #
    # @param termtype [String, nil] terminfo entry of the terminal; nil = the
    #   TERM variable. notcurses writes it to +ENV['TERM']+
    # @param output [String, ::FFI::Pointer, nil] where to write the frames: nil =
    #   the stdout of the libc (fd 1); String = a path opened with fopen("w")
    #   and closed by {#close}; ::FFI::Pointer = a FILE* opened by the caller,
    #   which still owns it and must close it after {#close}. The FILE* must
    #   have a real fd. Queries, cursor and mouse go to the terminal anyway (fd
    #   1 if it is a tty, otherwise /dev/tty)
    # @param core [Boolean] true = +notcurses_core_init+ (no multimedia)
    # @param loglevel [Symbol] :silent, :panic (the C default), :fatal, :error,
    #   :warning, :info, :verbose, :debug, :trace
    # @param margins [Array(Integer, Integer, Integer, Integer), String, nil] margins
    #   [top, right, bottom, left] (as in {Plane#create_child}), or a String in
    #   the format of +notcurses_lex_margins+ ("1" or "top,right,bottom,left");
    #   alternative to margin_*. With margins, if the terminal becomes smaller
    #   than their sum, the operations that draw raise {TerminalTooSmallError}.
    #   The init needs at least one row and one column more than their sum. With
    #   a top or bottom margin a scroll of the stdplane never scrolls the
    #   terminal: with cli_mode: the rows do not enter the scrollback (see
    #   {Plane#scrolling=})
    # @param margin_t [Integer] top margin (rows), >= 0
    # @param margin_r [Integer] right margin (columns), >= 0
    # @param margin_b [Integer] bottom margin (rows), >= 0
    # @param margin_l [Integer] left margin (columns), >= 0
    # @param inhibit_setlocale [Boolean] NCOPTION_INHIBIT_SETLOCALE
    # @param no_clear_bitmaps [Boolean] NCOPTION_NO_CLEAR_BITMAPS
    # @param no_winch_sighandler [Boolean] NCOPTION_NO_WINCH_SIGHANDLER. Default
    #   true (different from C). Removes the SIGWINCH handler and also the
    #   SIGCONT one: no full redraw after Ctrl+Z and fg, no {Key::SIGNAL}.
    #   Remedy: a +trap('CONT')+ that only sets a flag, then {#refresh} from the
    #   main loop, never inside the trap ({UI::EventLoop#run} already does
    #   this). See "Terminal resize" in the description of the class
    # @param no_quit_sighandlers [Boolean] NCOPTION_NO_QUIT_SIGHANDLERS. Default
    #   true (different from C). With false the handlers of notcurses for
    #   SIGINT, SIGTERM, SIGSEGV, ... terminate the process at once (no
    #   Interrupt, ensure or at_exit), and {#close} removes the alternate signal
    #   stack from the main thread of Ruby
    # @param preserve_cursor [Boolean] NCOPTION_PRESERVE_CURSOR
    # @param suppress_banners [Boolean] NCOPTION_SUPPRESS_BANNERS
    # @param no_alternate_screen [Boolean] NCOPTION_NO_ALTERNATE_SCREEN
    # @param no_font_changes [Boolean] NCOPTION_NO_FONT_CHANGES
    # @param drain_input [Boolean] NCOPTION_DRAIN_INPUT (the input is discarded:
    #   {#get} raises InputError)
    # @param scrolling [Boolean] NCOPTION_SCROLLING (scrolling stdplane)
    # @param cli_mode [Boolean] NCOPTION_CLI_MODE (no_alternate_screen,
    #   no_clear_bitmaps, preserve_cursor and scrolling together). The rows that
    #   the stdplane scrolls out enter the scrollback of the terminal, without a
    #   top or bottom margin (see {Plane#scrolling=})
    # @param release_gvl [Boolean] true (default) = the write of the frame
    #   ({#render}, {#refresh}, {Plane#render_pile}, and {Plane#scrollup} and
    #   {Plane#scrollup_child} on the stdplane) releases the GVL while it waits
    #   for the terminal, if no other thread is inside a wrapper operation: the
    #   other Ruby threads run, and their calls to the wrapper wait at the entry
    #   for the end of the write. With a Ruby thread that computes, the write
    #   returns only at its turn of the GVL (up to about 100 ms per thread). A
    #   user resize callback (resize: of {Plane#create_child},
    #   {Plane#set_resize_callback}) never runs during the write without the
    #   GVL, because it could wait for another thread that uses the wrapper:
    #   after the first registered callback {#refresh}, {Plane#scrollup} and
    #   {Plane#scrollup_child} hold the GVL. A +trap+ handler that runs during
    #   the write and waits for another thread that uses the wrapper (join,
    #   Queue#pop) stays stopped forever, with every version of Ruby: with
    #   release_gvl: false it does not. The newline of a write on the scrolling
    #   stdplane ({Plane#putstr}, {Plane#printf}, {Plane#puttext},
    #   {Plane#putegc}, {Plane#putc}, {Plane#hline}) also writes a frame: it
    #   releases the GVL under the same conditions, and only if at that moment
    #   no other Ruby thread is computing (no other thread of Thread.list in the
    #   "run" state). A thread that sleeps, waits for an IO or is inside a C
    #   call without the GVL does not count; a thread just created, or just
    #   woken up by Queue#push, ConditionVariable#signal or Thread#wakeup,
    #   counts until it has had its turn. With a thread that computes, the write
    #   of the row holds the GVL: a call without the GVL would resume only at
    #   its turn of the GVL, once per row (50 rows: from 15 ms to 5 s). An
    #   asynchronous exception during the render of a newline arrives right
    #   after the EGC that wraps: see {Plane#putstr}. false = the write holds
    #   the GVL: the other Ruby threads stay stopped until its end
    # @param reassemble_replies [Boolean] true (default) = during the init the
    #   wrapper reassembles the replies of the terminal that are split between
    #   two reads (ICH-820). notcurses 3.0.18 takes them for keys that were
    #   never pressed (an Esc and +]4;…;rgb:…+), or one of its asserts stops the
    #   process; if the reply to DA1 is split, new never returns. Until the end
    #   of the init fd 0 is an internal pty, then it is the terminal again; an
    #   internal thread keeps waiting for the first data from the terminal, or
    #   for {#close}. Only on Linux with MRI and with stdin on a terminal:
    #   elsewhere, or if the pty cannot be opened, the init reads the terminal
    #   as with false. With a terminal that answers at once, the time to open
    #   the context goes from 1.7 to 2.2 ms (medians); with other Ruby threads
    #   that compute it grows more, because each wait hands the GVL over: with
    #   one thread from 0.3 to 0.8 seconds, with three from 0.9 to 2.4. Limits:
    #   an Esc and another key typed during the init within 50 ms become
    #   Alt+key; a reply cut after the first or the second byte, with the rest
    #   more than 50 ms later, reaches notcurses in two pieces, with the effects
    #   described above; a child process started during the init inherits the
    #   pty as stdin; with a failed init, or if notcurses stays stuck for more
    #   than 5 seconds at the end of the init, the keys typed in the meantime
    #   can be lost; the raw functions that wait for the terminal and hold the
    #   GVL (for example +notcurses_get_blocking+ and +ncdirect_get_blocking+),
    #   called before the first key, do not return ({#get} does). false = the
    #   init reads the terminal directly, as notcurses does. After the init the
    #   defect remains: see "Split sequences" in the description of the class
    # With a real terminal the init waits (without a timeout) for the reply of
    # the terminal to the initial queries, with the GVL released: the other Ruby
    # threads run, but they must not use ENV (with termtype: notcurses calls
    # setenv). The init runs in an internal thread, which also stops the context
    # when new does not succeed: an asynchronous exception during the wait
    # (Ctrl-C, Thread#raise, Timeout, even Thread#kill) arrives when the init
    # has completed and the context has been stopped, with the registry free. An
    # error of the rollback (for example of +notcurses_stop+) is discarded,
    # without writing to stderr: the caller receives the exception for which new
    # gave up, including the InitError of an init that returned NULL. After a
    # signal (SIGTERM, Ctrl-C) or an +exit+ (also from a +trap+ handler of the
    # signal) new waits for the reply of the terminal for 2 seconds at most,
    # then exits with the exception of the signal or the SystemExit; a second
    # Ctrl-C makes it exit at once. The internal thread stops the context when
    # the init returns, and until then the context stays registered (a new init
    # raises InitError). With the other exceptions new waits without a limit.
    # With a terminal that never answers, the init does not return (ICH-576): if
    # the process exits with the init still stuck, even after a +rescue+ of the
    # signal, the +at_exit+ hook ends the process when the 2 seconds are over
    # (up to one second more for the other +at_exit+ hooks), without waiting for
    # the other threads. The process dies from the signal, or exits with the
    # status of +exit+; finalizers and the +atexit+ functions of C do not run.
    # Before the exit the wrapper puts the terminal back as the init found it:
    # echo and canonical mode, the flags of fd 0 (O_NONBLOCK), the kitty
    # keyboard and the alternate screen. With a FILE* passed as output the
    # restored terminal is /dev/tty. One window remains: an exception that
    # arrives exactly on return from new, with the context already adopted,
    # leaves the context open and registered, but the caller does not receive
    # it; <tt>Notcurses.active_context.close</tt> or the +at_exit+ hook closes
    # it. During the init (also in the rollback after a second Ctrl-C) the
    # context is already registered: +Process.daemon+ from another thread raises
    # ContextError, as with an open context.
    #
    # The size of the terminal is checked before notcurses starts: after the
    # InitError of a terminal that is too small nothing stays behind, and new
    # can be called again when the terminal is larger. A terminal with 0 rows or
    # 0 columns has half a second to get its size (a container can set it after
    # the start of the program). A few errors come later, when the input thread
    # of notcurses 3.0.18 already runs, and notcurses does not stop it: during
    # the init the terminal stops being larger than the margins or, also without
    # margins, loses its size; a write to it fails; or there is no terminal and
    # the margins leave no space in LINES x COLUMNS (or in the size of
    # terminfo). After such an InitError the thread and its fds stay until the
    # end of the process, but the wrapper gives the thread the end of the input:
    # it no longer reads fd 0, and a new context opens. If the thread gets no
    # CPU the InitError comes later, by 10 seconds at most, and then the thread
    # can stay on fd 0. The wrapper cannot do this where it does not reassemble
    # the replies (see reassemble_replies:) or without a terminal for the
    # output. There the thread can take the keys typed afterwards, and the init
    # of a new context can wait forever: Timeout does not interrupt it. Where the
    # replies are not reassembled, fd 0 can also stay in O_NONBLOCK.
    #
    # @raise [InitError] if another context is active, if the output cannot be
    #   opened, if the terminal is not larger than the margins or has no size,
    #   or if +notcurses_init+ returns NULL (for example terminfo not found for
    #   TERM or termtype, a locale that is neither UTF-8 nor ASCII)
    # @raise [TypeError, ArgumentError] if an option is not valid
    def initialize(termtype: nil, output: nil, core: false, loglevel: :panic, margins: nil,
      margin_t: 0, margin_r: 0, margin_b: 0, margin_l: 0,
      inhibit_setlocale: false, no_clear_bitmaps: false, no_winch_sighandler: true,
      no_quit_sighandlers: true, preserve_cursor: false, suppress_banners: false,
      no_alternate_screen: false, no_font_changes: false, drain_input: false,
      scrolling: false, cli_mode: false, release_gvl: true, reassemble_replies: true)
      Util.bool!(core, "core")
      Util.bool!(reassemble_replies, "reassemble_replies")
      @release_gvl = Util.bool!(release_gvl, "release_gvl")
      opts = FFI::NotcursesOptions.new
      @termtype = Util.c_string(termtype, "termtype")
      opts[:termtype] = @termtype || ::FFI::Pointer::NULL
      opts[:loglevel] = Util.enum_value(Util::LOGLEVELS, loglevel, "loglevel")
      set_margins(opts, margins, margin_t, margin_r, margin_b, margin_l)
      margin_dims = [opts[:margin_t] + opts[:margin_b], opts[:margin_l] + opts[:margin_r]]
      @min_dims = margin_dims.map { |n| [n, 1].max }
      @rows_margin = margin_dims.first.positive?
      opts[:flags] = Util.flag(inhibit_setlocale, FFI::NCOPTION_INHIBIT_SETLOCALE, "inhibit_setlocale") |
        Util.flag(no_clear_bitmaps, FFI::NCOPTION_NO_CLEAR_BITMAPS, "no_clear_bitmaps") |
        Util.flag(no_winch_sighandler, FFI::NCOPTION_NO_WINCH_SIGHANDLER, "no_winch_sighandler") |
        Util.flag(no_quit_sighandlers, FFI::NCOPTION_NO_QUIT_SIGHANDLERS, "no_quit_sighandlers") |
        Util.flag(preserve_cursor, FFI::NCOPTION_PRESERVE_CURSOR, "preserve_cursor") |
        Util.flag(suppress_banners, FFI::NCOPTION_SUPPRESS_BANNERS, "suppress_banners") |
        Util.flag(no_alternate_screen, FFI::NCOPTION_NO_ALTERNATE_SCREEN, "no_alternate_screen") |
        Util.flag(no_font_changes, FFI::NCOPTION_NO_FONT_CHANGES, "no_font_changes") |
        Util.flag(drain_input, FFI::NCOPTION_DRAIN_INPUT, "drain_input") |
        Util.flag(scrolling, FFI::NCOPTION_SCROLLING, "scrolling") |
        Util.flag(cli_mode, FFI::NCOPTION_CLI_MODE, "cli_mode")
      @primary_screen = opts[:flags].anybits?(FFI::NCOPTION_NO_ALTERNATE_SCREEN)
      @closed = true # until the end of the init: close and at_exit ignore the object
      @rotating = {} # address => name of the method; see #rotate_plane! (ICH-637)
      @pid = Process.pid # already during the init: the guard of Process.daemon recognizes the context of this process
      old_term = fp = error = nil
      @own_fp = false
      @tty = nil
      go = Queue.new    # to the init thread: true to start, then true if the caller has adopted the context
      ready = Queue.new # from the init thread: the pointer, or the exception of the C call
      adopted = false
      start = lambda do
        old_term = ENV.fetch("TERM", nil)
        @init_relay = InitRelay.start if reassemble_replies
        InitRelay.around(@init_relay) { core ? FFI.notcurses_core_init(opts, fp) : FFI.notcurses_init(opts, fp) }
      end
      undo = lambda do |ptr| # in the init thread; ptr is nil if the init has not started
        stop_notcurses(ptr) if ptr && !ptr.null?
      ensure
        # even if the stop raises, as in Direct: the registry must be freed anyway
        # notcurses has already written termtype in TERM: a later init without termtype would fail
        ENV["TERM"] = old_term unless ptr.nil? || NilClass === termtype
        @init_relay&.close
        Notcurses.release_context(self)
        FFI.fclose(fp) if @own_fp
        @tty&.close
      end
      begin
        @pending_init = Util.init_thread(go, ready, start, undo)
        Notcurses.acquire_context(self)
        # after acquire_context: with another context active the FILE* would stay open. With the asynchronous exceptions
        # deferred: they arrive when the FILE* is already assigned, and undo closes it
        Thread.handle_interrupt(Object => :never) do
          fp, @own_fp = open_output(output)
          @tty = size_tty(fp)
        end
        check_init_size!(*margin_dims.map(&:succ))
        if @min_dims == [1, 1] # every terminal has at least this size: check_margins! has nothing to check
          @tty&.close
          @tty = nil
        end
        # copy made by the core: save_init_tty does not call nil? or is_a? of the user output (ICH-789)
        output = Util.string!(output, "output") if String === output
        # ICH-576: the terminal as it was before the init, in case the process exits with the init stuck in the C code.
        # The sequences undo those of the init: the kitty keyboard (not with drain_input) and the alternate screen
        # (termdesc.c:528-543)
        seq = "#{"\e[<u" unless drain_input}#{"\e[?1049l" if (opts[:flags] & FFI::NCOPTION_NO_ALTERNATE_SCREEN).zero?}"
        Thread.handle_interrupt(Object => :never) { @pending_init.tty = Util.save_init_tty(output, seq) }
        $stdout.flush if NilClass === output
        go << true
        ptr = ready.pop
        raise ptr if ptr.is_a?(Exception)
        if ptr.null?
          raise InitError, "notcurses_init returned NULL (terminfo not found for TERM or termtype? " \
                           "locale not UTF-8? margins too large?)"
        end

        @ptr = ptr
        @fp = fp
        @owner = nil
        @generation = 0
        @planes = {}
        @checked_egcs = {}
        @children = {}.compare_by_identity
        @callback_errors = []
        @base_restores = []
        @replaced_callbacks = {}
        @foreign_resize_function = Plane.foreign_resize_function(self)
        @callback_depth = 0
        @callback_threads = {}.compare_by_identity
        @callback_errors_seen = 0
        @claims = [] # requests for the physical close: only the first one runs it (release_native!)
        @closing = false
        @closer = nil
        @close_error = nil
        @cursor_enabled = false # known state of the C cursor: true, false or nil (unknown)
        @cursor_at = nil # state requested by the application: nil = hidden, [y, x] = shown there
        @mice_enabled = false
        @drain_input = drain_input
        @no_winch_sighandler = no_winch_sighandler
        @user_resize = false
        @resize_veto = -> { @user_resize }
        @raster_veto = -> { @user_resize && !@no_winch_sighandler }
        @linesigs_flag = initial_linesigs_flag
        @held_signal_keys = {}
        @input_reader = nil
        @stdplane = Plane.new(FFI.notcurses_stdplane(ptr), owned: false, context: self)
        @closed = false
        adopted = true
      rescue Exception => e # rubocop:disable Lint/RescueException -- only to know which one: Thread#kill is not rescued
        error = e
        raise
      ensure
        go << adopted # first, a single C call: neither a second Ctrl-C nor Thread#kill skips it
        # the rollback belongs to the init thread: a second Ctrl-C leaves the wait, and the rollback continues; after a
        # signal the wait has a limit (ICH-576)
        Util.await_init(@pending_init, error) unless adopted
        @pending_init = nil if adopted
      end
    end

    # The init in progress, until the caller adopts the context; nil after a
    # successful init. The +at_exit+ hook reads it (ICH-576).
    # @return [Util::PendingInit, nil]
    # @api private
    attr_reader :pending_init

    # The relay of the replies of the init (ICH-820), nil without it. The
    # +at_exit+ hook reads it.
    # @return [InitRelay, nil]
    # @api private
    attr_reader :init_relay

    # Stops notcurses and restores the terminal (+notcurses_stop+). It first
    # closes the widgets and the other child objects that are still open, in
    # reverse order of creation; after the call all the planes are invalid.
    # Idempotent.
    #
    # While a wrapper operation is in progress in another thread (for example
    # {Visual#stream} or a C call without the GVL), close marks the context
    # closed at once: new calls raise ClosedError, including those of the thread
    # of the operation. The stop happens at the end of the last operation in
    # progress, in its thread, which also receives the error of the stop; until
    # then the context stays registered as active (a new init raises InitError).
    # If the process exits before the operation returns, the terminal may be
    # left unrestored. {Visual.from_file}, {Visual#decode} and
    # {Visual#decode_loop} do not use the context in the C code and do not defer
    # the stop. The blocks that the wrapper calls from Ruby (for example that of
    # {Visual.from_plane}) run outside the operations, except those of the
    # tablets of {Reel}. A Fiber suspended in the block of a callback called by
    # the C code (for example an external Enumerator left halfway on the block
    # of {Visual#stream} or on a resize callback), or in the block of a tablet
    # of {Reel}, instead keeps the operation in progress: until the Fiber
    # resumes, the stop stays pending, also at the exit of the process: in that
    # case the terminal is left unrestored, and the process exits with its own
    # exit status (ICH-737). Resuming the Enumerator (+next+) lets the operation
    # finish, and at its end the stop happens (ICH-541; for {Visual#stream}
    # +next+ then raises ClosedError).
    #
    # An asynchronous exception (for example a second Ctrl-C) before the stop
    # propagates out of close and leaves the stop pending: a later close or the
    # +at_exit+ hook runs it.
    #
    # An exception that arrives during the C call (for example a Ctrl-C while
    # +notcurses_stop+ restores the terminal) is raised out of close, but leaves
    # the context closed, the planes invalid and the registry free: a later
    # close and the +at_exit+ hook do not call the stop again.
    #
    # On macOS +notcurses_stop+ runs without the GVL, because it waits for the
    # terminal to read the queued output: during the wait the other Ruby threads
    # run, and an asynchronous exception (Thread#raise, Timeout) for the thread
    # that closes arrives only after the stop.
    #
    # In a child process created with +fork+ the C state belongs to the parent:
    # close does not call notcurses (nor the close of the child objects), does
    # not write to the terminal and does not change its mode; it only marks the
    # context closed, invalidates the planes and frees the Ruby registry. In the
    # child, notcurses stays unusable even after close (the signals stay
    # registered for the context of the parent, and a new init raises
    # InitError): the child can only exit or call +exec+. +Process.daemon+ does
    # not create such a child: with the context open it raises ContextError
    # before the fork, and the context must be closed first.
    #
    # close can be called from a +trap+ handler (for example
    # <tt>trap('TERM') { nc.close; exit }</tt>), even if the handler then
    # returns to the interrupted code. If the signal has interrupted a wrapper
    # operation (or a callback called by the C code), the stop happens at the
    # end of the operation and the next call raises ClosedError; during the wait
    # of {#get} or {#getvec} the stop is immediate and the wait raises
    # ClosedError. With +exit+ the stop happens while the exception leaves the
    # operation; +exit!+ instead does not run the +ensure+ clauses, and the
    # deferred stop does not happen (terminal not restored). The registry
    # becomes free at the stop, and a new context can be opened afterwards.
    # During {UI::EventLoop#run} close first stops the input thread; a Ctrl+C
    # that arrives while close waits for that thread is raised after the stop.
    # Limit of Ruby 3.1, 3.2 and 3.3, where the Interrupt of a signal cannot be
    # deferred (ICH-539): a second signal delivered after the first one, before
    # the wait starts again, is raised out of close before the stop, with the
    # context open and the input thread stopping by itself shortly afterwards; a
    # later close (or the +at_exit+ hook) completes the stop.
    #
    # @return [nil]
    # @raise [ContextError] if +notcurses_stop+ returns an error (the context is
    #   closed anyway); with a deferred stop the error is raised out of the
    #   operation that runs it
    # @raise [Exception] the first exception raised by the close of a child
    #   object (for example that of the block of an {FdPlane}), after the stop
    def close
      return nil if @closed
      # no fclose: it would flush to the terminal of the parent the data left in the buffer of the FILE*
      return mark_closed!(fclose: false) unless @pid == Process.pid
      return settle_close if @closing # already closed: runs the stop that is still pending (at_exit hook)

      # the input thread of run must not call notcurses after the stop; a Ctrl+C that arrives while halt waits for it is
      # raised at the end
      interrupted = @input_reader&.halt
      # the children with a Ruby thread (FdPlane, Subprocess) stop with the context still open: their thread can be
      # inside an operation on the context
      first_error = close_children(FdPlane)
      if @closing # a trap handler or another thread has already closed the context
        raise interrupted if interrupted
        raise first_error if first_error

        return nil
      end

      @close_error = first_error
      @closing = true # before reading the counter of the operations in progress
      begin
        settle_close
      rescue Exception => e # rubocop:disable Lint/RescueException
        error = e
      end
      raise interrupted if interrupted
      raise error if error

      nil
    end
    alias_method :stop, :close

    # Physical close, with no wrapper operations in progress: closes the
    # children in reverse order of creation, then calls +notcurses_stop+.
    # {#close} runs it, or the last operation in progress runs it at its exit
    # (see {Guard}).
    #
    # @api private
    # @return [nil]
    # @raise [ContextError] if +notcurses_stop+ returns an error
    # @raise [Exception] the first exception of the close of a child object
    def release_native!
      return mark_closed!(fclose: false) unless @pid == Process.pid

      return nil if @closed

      claim = Object.new
      stopping = false
      begin
        # only one run, even if the context is in the queue more than once: the first request of the list runs it. The
        # list, not a local variable, tells the ensure whether the close belonged to this run: an asynchronous exception
        # can arrive on return from any C method
        @claims << claim
        return nil unless @claims.first.equal?(claim)

        @closer = Thread.current # for this thread the context stays open: the close of the children uses it
        first_error = @close_error
        children_error = close_children
        first_error ||= children_error
        # before the call: Ruby delivers a Ctrl-C on return from it, when the C code has already freed the context
        @closed = true
        @closer = nil
        stopping = true
        begin
          rc = stop_notcurses(@ptr)
        ensure
          mark_closed!(fclose: @own_fp)
        end
      ensure
        if !stopping && @claims.first.equal?(claim) # interrupted before the stop (asynchronous exception)
          # it stays pending: the state before the list, the list before the queue
          @closed = false
          @closer = nil
          @claims.clear
          Guard.defer(self)
        end
      end
      raise first_error if first_error
      # notcurses_stop returns the OR of several return values: any value other than 0 is an error
      raise ContextError, "notcurses_stop failed (#{rc})" unless rc.zero?

      nil
    end

    # true after {#close}. During the physical close the context stays open only
    # for the thread that runs the close (the close of the children uses the
    # context).
    #
    # @return [Boolean]
    def closed?
      return true if @closed

      @closing && !Thread.current.equal?(@closer)
    end

    # Standard plane (+notcurses_stdplane+): always present, as large as the
    # terminal (minus the margins), and it cannot be destroyed.
    #
    # @return [Plane]
    # @raise [ClosedError] if the context is closed
    def stdplane
      Guard.run do
        to_ptr
        @stdplane
      end
    end

    # Top plane of the pile of the stdplane (+notcurses_top+). During a rotation
    # it skips the temporary plane of notcurses (see {Plane#rotate_cw}).
    # @return [Plane]
    # @raise [ClosedError] if the context is closed
    def top = Guard.run { plane_in_pile(FFI.notcurses_top(to_ptr), :below) }

    # Bottom plane of the pile of the stdplane (+notcurses_bottom+). During a
    # rotation it skips the temporary plane, like {#top}.
    # @return [Plane]
    # @raise [ClosedError] if the context is closed
    def bottom = Guard.run { plane_in_pile(FFI.notcurses_bottom(to_ptr), :above) }

    # Size of the rendering area (+notcurses_term_dim_yx+): the terminal minus
    # the margins, like the stdplane. The value changes only with {#render} or
    # {#refresh}.
    #
    # @return [Array(Integer, Integer)] [rows, columns]
    # @raise [ClosedError] if the context is closed
    def dims
      Guard.run do
        rows = ::FFI::MemoryPointer.new(:uint)
        cols = ::FFI::MemoryPointer.new(:uint)
        FFI.notcurses_term_dim_yx(to_ptr, rows, cols)
        [rows.read_uint, cols.read_uint]
      end
    end

    # Rendering area at the last check of the terminal: the size of the terminal
    # minus the margins, read by the C code at the last render of any pile.
    # {#dims} is the size of the stdplane, which changes only with the render of
    # its pile: after a resize of the terminal and the {Plane#render_pile} of
    # another pile it is out of date (ICH-759). The size of the pile is not
    # enough: before the first render of the pile it is the whole terminal,
    # without subtracting the margins of the context (notcurses.c:525-526).
    #
    # Each render writes lfdimy and lfdimx (restripe_lastframe, render.c:52-53,
    # called at render.c:92-96) before it changes the size of the pile and of
    # the stdplane and calls the resize callbacks (render.c:101-115): the value
    # is right also inside a callback. Before the first render, or with a
    # library other than 3.0.18, the area is {#dims}.
    #
    # @api private
    # @return [Array(Integer, Integer)] [rows, columns]
    # @raise [ClosedError] if the context is closed
    def area_dims
      Guard.run do
        return dims unless Util.private_layouts?

        st = Internals.new(to_ptr)
        area = [st[:lfdimy], st[:lfdimx]]
        area.include?(0) ? dims : area
      end
    end

    # Egcpool of the last frame, where the render copies the EGCs of the cells
    # (postpaint, render.c:1525). The C code frees it only in notcurses_stop
    # (notcurses.c:1475).
    #
    # @api private
    # @return [Internals::EgcPool, nil] nil with a library other than 3.0.18
    # @raise [ClosedError] if the context is closed
    def frame_pool
      Guard.run { Internals.new(to_ptr)[:pool] if Util.private_layouts? }
    end

    # Calls the block, which draws the frame again, if the frame just drawn has
    # lost an EGC: without room in the egcpool of the frame, the render leaves
    # the cell empty and ignores the error (cell_duplicate_far,
    # internal.h:909-925, called at internal.h:1521). There are 16 MiB, but the
    # free room can be in pieces that are too short: the search starts from the
    # end of the last EGC written (egcpool.c:56-97), and the EGCs of the frame
    # before leave the pool one cell at a time.
    #
    # Before the second time it takes all the EGCs of the frame out of the pool,
    # with the C function, and the search starts again from the beginning: the
    # render puts them one after the other, and they fit if together they take
    # up to 16 MiB. If they take more, a cell stays empty: the next frames are
    # drawn twice only if the lost cells change or if fewer bytes are used than
    # after that attempt. Otherwise the search only goes back to the end of the
    # EGCs of that attempt, or the EGCs that change in each frame would divide
    # the free room, and a lost cell that gets a shorter EGC would not find it.
    #
    # The rows of the lost cells are drawn again as a whole. For a lost cell the
    # C code writes one space but counts the columns of the EGC (term_putc,
    # render.c:620 and 1237): after an EGC of 2 columns the rest of the row is
    # one column to the left on the terminal. For the same reason the frame is
    # drawn again when a cell lost in an earlier frame has found room.
    #
    # Only with the pool at 16 MiB: a smaller one grows when it is full, and
    # Plane#grow_pool! takes it there before an EGC that needs it (ICH-806).
    #
    # The frame is already on the terminal: if a trap handler has closed the
    # context since the draw, the method does nothing more, and the operation
    # returns as {#close} says.
    #
    # @api private
    # @return [nil]
    def complete_frame!
      last = @lost_cells
      cells, used, = lost = lost_cells
      if lost && last && cells == last[0] && used >= last[1]
        frame_pool[:poolwrite] = last[2]
      elsif lost || last
        release_frame_cells!([lost, last].compact.flat_map(&:first))
        yield
        @lost_cells = lost_cells
      end
      nil
    rescue ClosedError
      raise unless closed?
    end

    # Checks, right before a C call that draws, that the terminal contains the
    # margins of the context. notcurses_resize_internal subtracts them from
    # unsigned sizes and checks for zero only afterwards (render.c:84-91): a
    # size below the margins wraps around to about 2^32, and when both sizes do,
    # restripe_lastframe writes past the buffer (render.c:17-29). The cases in
    # which the C code does not reach the subtraction are let through: a failed
    # ioctl or a size of 0 (termdesc.c:1603-1613).
    #
    # @api private
    # @return [nil]
    # @raise [TerminalTooSmallError] if the terminal is smaller than the margins
    def check_margins!
      return unless @tty

      # the normal case first and without allocations: the C code reads the terminal again by itself, and whatever runs
      # after this read extends the time in which the terminal can shrink
      rows, cols = @tty.winsize
      min_rows, min_cols = @min_dims
      return if (rows >= min_rows && cols >= min_cols) || rows.zero? || cols.zero?

      raise TerminalTooSmallError, "the terminal is #{rows}x#{cols}, but the margins of the context need at least " \
                                   "#{min_rows}x#{min_cols} (rows x columns)"
    rescue SystemCallError
      nil
    end

    # Reports that the terminal dropped below the margins after
    # {#check_margins!}, before the C code read its size. With only one size
    # wrapped around, the C code cannot allocate the memory: this is the only
    # error of +ncpile_render+ (render.c:1550-1586), while +notcurses_refresh+
    # returns the wrapped size. Without margins it does nothing.
    #
    # @api private
    # @param name [String] the C function, for the message
    # @return [nil]
    # @raise [TerminalTooSmallError] in a context with margins
    def margins_crossed!(name)
      return unless @tty

      raise TerminalTooSmallError, "#{name}: the terminal became smaller than the margins of the context during the call, " \
                                   "at least #{@min_dims.join("x")} is required (rows x columns)"
    end

    # What the terminal does when the stdplane scrolls (ICH-603, ICH-823). The
    # C code alone writes the changed cells before it scrolls the terminal
    # (render.c:1290, 1303): they end up one row too high. With a top or bottom
    # margin it does not reach the last row of the terminal (render.c:1004), or
    # scrolls the margins too.
    # - :cells: the terminal does not scroll, the render writes the cells that
    #   change. On the alternate screen, which has no scrollback, and with a top
    #   or bottom margin;
    # - :terminal: the terminal scrolls before the new text is written, and the
    #   rows that leave the screen enter its scrollback. On the primary screen;
    # - nil: the C code alone. With a library other than 3.0.18, and on the Linux
    #   console with a framebuffer, where a render from a +trap+ handler in the
    #   middle of the call could scroll the framebuffer by a negative number of
    #   rows (fbcon_scroll, linux.c:203-215).
    #
    # {Plane} asks for it at every scroll.
    #
    # @api private
    # @return [Symbol, nil]
    # @raise [ClosedError] if the context is closed
    def scroll_mode
      Guard.run do
        next unless Util.private_layouts?
        next if FFI.notcurses_check_pixel_support(to_ptr) == FFI::NCPIXEL_LINUXFB

        (@primary_screen && !@rows_margin) ? :terminal : :cells
      end
    end

    # Size of the stdplane (+notcurses_stddim_yx+): the same as {#dims}.
    #
    # @return [Array(Integer, Integer)] [rows, columns]
    # @raise [ClosedError] if the context is closed
    def stddim
      Guard.run do
        rows = ::FFI::MemoryPointer.new(:uint)
        cols = ::FFI::MemoryPointer.new(:uint)
        FFI.notcurses_stddim_yx(to_ptr, rows, cols)
        [rows.read_uint, cols.read_uint]
      end
    end

    # true if the write of the frame releases the GVL (release_gvl: of
    # {#initialize}).
    #
    # @return [Boolean]
    def release_gvl? = @release_gvl

    # Draws the pile of the stdplane on the terminal (+notcurses_render+:
    # +ncpile_render+ plus +ncpile_rasterize+). With release_gvl: true the write
    # releases the GVL if no other thread is inside the wrapper (see
    # {#initialize}).
    #
    # After the first write of a character of 8 MiB or more, if a long character
    # has found no room in the 16 MiB that notcurses keeps for a frame, the
    # method draws the frame a second time, with the long characters in order
    # (only with notcurses 3.0.18). If the long characters on the screen take
    # more than 16 MiB together, the cells of some of them stay empty, without
    # an error.
    #
    # @return [self]
    # @raise [TerminalTooSmallError] if the terminal is smaller than the margins
    #   of the context
    # @raise [RenderError] if the render fails
    # @raise [Exception] the exception raised by a Ruby callback (resize) during
    #   the render
    # @raise [ClosedError] if the context is closed
    def render
      Guard.run do
        draw_stdplane!(to_ptr)
        complete_frame! { draw_stdplane!(to_ptr) }
        self
      end
    end

    # Redraws the whole terminal and updates the size (+notcurses_refresh+). It
    # releases the GVL like {#render}.
    #
    # @return [Array(Integer, Integer)] [rows, columns] of the rendering area
    #   (the terminal minus the margins), like {#dims}
    # @raise [TerminalTooSmallError] if the terminal is smaller than the margins
    #   of the context
    # @raise [RenderError] if the refresh fails
    # @raise [ClosedError] if the context is closed
    def refresh
      Guard.run do
        ptr = to_ptr
        rows = ::FFI::MemoryPointer.new(:uint)
        cols = ::FFI::MemoryPointer.new(:uint)
        rc = Guard.exclusive(@release_gvl, veto: @resize_veto) do |free|
          check_margins!
          r = @stdplane.keeping_row_end do
            free ? FFI.notcurses_refresh_nogvl(ptr, rows, cols) : FFI.notcurses_refresh(ptr, rows, cols)
          end
          raise_callback_errors!
          r
        end
        dims = [rows.read_uint, cols.read_uint]
        margins_crossed!("notcurses_refresh") if dims.max > 0xFFFF # the sizes in winsize are unsigned short
        Util.check!(rc, RenderError, "notcurses_refresh")
        dims
      end
    end

    # Content of the last frame written to the terminal at position (y, x)
    # (+notcurses_at_yx+), in coordinates of the rendering area (margins
    # excluded). The right half of a wide glyph is empty (""), like the "\n"
    # cell that notcurses 3.0.18 leaves after a newline (see {Plane#at}).
    #
    # @param y [Integer] row, >= 0
    # @param x [Integer] column, >= 0
    # @return [Cell, nil] EGC, styles and channels of the cell; nil before the
    #   first render or outside the frame
    # @raise [TypeError, ArgumentError] if y or x is not an integer >= 0
    # @raise [ClosedError] if the context is closed
    def at(y, x)
      Guard.run do
        Util.uint!(y, "y")
        Util.uint!(x, "x")
        styles = ::FFI::MemoryPointer.new(:uint16)
        channels = ::FFI::MemoryPointer.new(:uint64)
        egc = FFI.notcurses_at_yx(to_ptr, y, x, styles, channels)
        return nil if egc.null?

        Cell.from_c(Util.take_string(egc), styles.read_uint16, channels.read_uint64)
      end
    end

    # Destroys all the planes except the stdplane, in all the piles
    # (+notcurses_drop_planes+). The widgets and the {UI::App} that are still
    # open are closed first, because their planes would no longer exist (with an
    # open ncreader the C code would do a double free).
    #
    # Each {Visual} stays open and usable: a visual does not use planes
    # (visual-details.h:22-29). {#close} closes it, or {Visual#close} before
    # that. Like every method of the context, drop_planes must not be called
    # from another thread while a method of a visual draws on a plane other than
    # the stdplane (for example {Visual#blit}, or {Visual#stream} with +plane:+
    # between two frames): the visual stays open and the C code would draw on
    # the plane already destroyed. From the block of {Visual#stream} drop_planes
    # raises ContextError.
    #
    # 3.0.18 bug, worked around: +notcurses_drop_planes+ leaves a non-standard
    # pile with 2 or more planes linked to dangling pointers (double free at the
    # next call or at {#close}). The wrapper first destroys, plane by plane, the
    # piles that contain a known plane; the C function takes care of the rest.
    #
    # An exception that arrives during a C call (for example a Ctrl-C) is raised
    # out of drop_planes: the planes already destroyed are invalid, the others
    # stay usable, and a later drop_planes destroys the rest.
    #
    # From a +trap+ handler that has interrupted a wrapper operation,
    # drop_planes raises ContextError and does not destroy anything: the
    # interrupted operation can be using any of the planes, and a deferred
    # drop_planes would also destroy the planes created after the request. The
    # handler can record the request, and the main code can call drop_planes
    # later (ICH-540). The same applies to a Fiber created by the handler, and
    # to an idle handler while another thread is in a wrapper operation. Limit:
    # a thread created by the handler, as in
    # <tt>Thread.new { nc.drop_planes }.join</tt>, does not appear to be in a
    # handler, and destroys the planes while the interrupted operation uses them
    # (ICH-725).
    #
    # @return [self]
    # @raise [ContextError] inside a callback called by notcurses, or from a
    #   +trap+ handler (or from a Fiber created by the handler) with a wrapper
    #   operation in progress
    # @raise [ClosedError] if the context is closed
    # @raise [Exception] the first exception raised by the close of a child
    #   object, after the drop
    def drop_planes
      # before the guard: inside the operation of the guard even an idle handler would appear to interrupt one
      # only in the main thread: a thread that is not the main one waits at the entry of the operation, as before
      if Thread.current.equal?(Thread.main) && Guard.deferral
        raise ContextError, "drop_planes from a trap handler during a wrapper operation: the planes are in use " \
                            "(record the request in the handler and call drop_planes outside the handler)"
      end

      drop_planes_now
    end

    # New pile with a root plane (+ncpile_create+). The returned plane belongs
    # to the caller. The options have the same meaning as in
    # {Plane#create_child}, relative to the rendering area (the terminal minus
    # the margins of the context) instead of a parent. {#render} does not draw a
    # new pile: use {Plane#render_pile} on one of its planes.
    #
    # @param rows [Integer, nil] rows, >= 1 (omitted if margins: is given)
    # @param cols [Integer, nil] columns, >= 1 (omitted if margins: is given)
    # @param y [Integer] row (alignments are not allowed: a pile has no parent)
    # @param x [Integer] column
    # @param margins [Array(Integer, Integer, Integer, Integer), nil] [top,
    #   right, bottom, left] relative to the rendering area, not to the
    #   terminal: the area read at the last render of any pile, as in
    #   {Plane#resize_marginalized}
    # @param name [String, nil] name (for debugging)
    # @param fixed [Boolean] NCPLANE_OPTION_FIXED
    # @param autogrow [Boolean] NCPLANE_OPTION_AUTOGROW
    # @param vscroll [Boolean] NCPLANE_OPTION_VSCROLL
    # @param resize [Symbol, #call, nil] resize callback (see
    #   {Plane#create_child})
    # @return [Plane] root of the new pile; with a block, the value of the block
    #   (the plane is destroyed at the end)
    # @raise [PlaneError] if +ncpile_create+ fails, or if with margins: the
    #   resize to the size of the area fails
    # @raise [TypeError, ArgumentError] if an option is not valid, or with more
    #   than 2^31 - 1 cells, as in {Plane#create_child}
    # @raise [ClosedError] if the context is closed
    def create_pile(rows: nil, cols: nil, y: 0, x: 0, margins: nil, name: nil, fixed: false,
      autogrow: false, vscroll: false, resize: nil, &block)
      created = Guard.run do
        if Symbol === y || Symbol === x
          raise ArgumentError, "create_pile: y: and x: must be Integer (a pile has no parent to align to)"
        end

        to_ptr # a closed context raises ClosedError before the errors about the options
        opts, keep = Plane.build_options(context: self, rows: rows, cols: cols, y: y, x: x,
          margins: margins, name: name, fixed: fixed, autogrow: autogrow,
          vscroll: vscroll, resize: resize)
        # read again: during build_options a trap or user code (resize.respond_to?) can close the context
        ptr = FFI.ncpile_create(to_ptr, opts)
        Util.check_ptr!(ptr, PlaneError, "ncpile_create")
        begin
          fitted = Plane.fit_new_root(self, ptr, keep[:margins])
        ensure
          unless fitted
            FFI.ncplane_destroy(ptr)
            planes_destroyed!
          end
        end
        raise PlaneError, "ncplane_resize_simple failed: the root does not have the size set by the margins" unless fitted

        plane = Plane.new(ptr, owned: true, context: self)
        plane.adopt_options!(keep)
        plane
      end
      Util.with_resource(created, &block)
    end

    # --- cursor ---

    # Shows the terminal cursor at position (y, x) of the rendering area
    # (+notcurses_cursor_enable+). The C function does not check the limits: the
    # wrapper does.
    #
    # @param y [Integer] row, 0...rows of the stdplane
    # @param x [Integer] column, 0...columns of the stdplane
    # @return [self]
    # @raise [ContextError] if the terminal cannot show the cursor
    # @raise [TypeError, ArgumentError] if y or x is not an integer inside the
    #   area
    # @raise [ClosedError] if the context is closed
    def cursor_enable(y: 0, x: 0)
      Guard.run do
        rows, cols = stddim
        Util.integer!(y, "y", 0...rows)
        Util.integer!(x, "x", 0...cols)
        Util.check!(FFI.notcurses_cursor_enable(to_ptr, y, x), ContextError, "notcurses_cursor_enable")
        @cursor_enabled = true
        @cursor_at = [y, x]
        self
      end
    end

    # Hides the terminal cursor (+notcurses_cursor_disable+). Idempotent: with
    # the cursor already hidden it does not call the C function (which would
    # return an error). After an operation of a {Reader} with cursor: true,
    # which shows and hides the cursor by itself, it calls the C function and
    # tolerates a cursor that is already hidden. Each {Reader} with cursor:
    # false puts back, after each redraw, the state of the last call to
    # {#cursor_enable} or to this method.
    #
    # @return [self]
    # @raise [ContextError] if the terminal does not hide the cursor shown with
    #   {#cursor_enable} (always, without a tty)
    # @raise [ClosedError] if the context is closed
    def cursor_disable
      Guard.run do
        ptr = to_ptr
        return self if @cursor_enabled == false

        rc = FFI.notcurses_cursor_disable(ptr)
        Util.check!(rc, ContextError, "notcurses_cursor_disable") if @cursor_enabled
        @cursor_enabled = false
        @cursor_at = nil
        self
      end
    end

    # Marks as unknown the known state of the terminal cursor, the one that
    # {#cursor_disable} uses to be idempotent. The {Reader} with cursor: true
    # calls it: its redraw shows the cursor and its close hides it, without
    # going through {#cursor_enable} and {#cursor_disable}. It does not touch
    # the state requested by the application, which {#restore_cursor!} puts
    # back.
    # @return [void]
    # @api private
    def cursor_state_unknown!
      @cursor_enabled = nil
    end

    # Puts the terminal cursor back as the last call to {#cursor_enable} (with
    # the position) or {#cursor_disable} requested it, or hidden if there was no
    # such call, also after a {Reader} with cursor: true that made the known
    # state of the cursor unknown. It updates the known state. The {Reader} with
    # cursor: false calls it after each redraw by the C code, which shows and
    # moves the cursor. The result of the C function does not matter, as in the
    # redraw: without a tty the C code does not hide the cursor.
    # @return [void]
    # @api private
    def restore_cursor!
      Guard.run do
        ptr = to_ptr
        if @cursor_at
          FFI.notcurses_cursor_enable(ptr, *@cursor_at)
          @cursor_enabled = true
        else
          FFI.notcurses_cursor_disable(ptr)
          @cursor_enabled = false
        end
      end
    end

    # Write position of the terminal after the last frame
    # (+notcurses_cursor_yx+), in absolute coordinates of the terminal (margins
    # included). It is not the position requested with {#cursor_enable}.
    #
    # @return [Array(Integer, Integer), nil] [y, x], or nil if notcurses has not
    #   written anything yet
    # @raise [ClosedError] if the context is closed
    def cursor_yx
      Guard.run do
        y = ::FFI::MemoryPointer.new(:int)
        x = ::FFI::MemoryPointer.new(:int)
        FFI.notcurses_cursor_yx(to_ptr, y, x)
        pos = [y.read_int, x.read_int]
        pos.include?(-1) ? nil : pos
      end
    end

    # --- screen ---

    # Switches to the alternate screen (+notcurses_enter_alternate_screen+). It
    # turns off the scrolling of the stdplane. If it is turned on again, the rows
    # that scroll out do not enter the scrollback (see {Plane#scrolling=}).
    #
    # @return [self]
    # @raise [ContextError] without a tty, if the terminal has no alternate
    #   screen or if the context was created with no_alternate_screen: true
    # @raise [ClosedError] if the context is closed
    def enter_alternate_screen
      Guard.run do
        Util.check!(FFI.notcurses_enter_alternate_screen(to_ptr), ContextError, "notcurses_enter_alternate_screen")
        @primary_screen = false
        self
      end
    end

    # Leaves the alternate screen (+notcurses_leave_alternate_screen+). From then
    # on the rows that the stdplane scrolls out enter the scrollback of the
    # terminal (see {Plane#scrolling=}).
    #
    # @return [self]
    # @raise [ContextError] without a tty or if leaving the screen fails
    # @raise [ClosedError] if the context is closed
    def leave_alternate_screen
      Guard.run do
        Util.check!(FFI.notcurses_leave_alternate_screen(to_ptr), ContextError, "notcurses_leave_alternate_screen")
        @primary_screen = true
        self
      end
    end

    # --- input ---

    # Reads an input event (+notcurses_get_nblock+).
    #
    # The wait does not happen inside the C code: the wrapper waits on the
    # descriptor of +notcurses_inputready_fd+ with +IO#wait_readable+, which
    # releases the GVL, so the other Ruby threads and the signals (Ctrl-C →
    # Interrupt) are still served.
    #
    # During {UI::EventLoop#run} an input thread of the context reads the keys,
    # raises the signals of Ctrl+C, Ctrl+Z and Ctrl+\ and discards those keys:
    # get (for example in a handler) returns the events that the thread has
    # already read, and waits on its pipe. The events that the thread has read
    # and run has not delivered go to the next get calls, before the queue of
    # notcurses.
    #
    # @param timeout [Numeric, nil] maximum wait in seconds, 0..2147483647 (2^31 -
    #   1, about 68 years); nil = waits without a limit; 0 = does not wait
    # @return [Input, nil] the event, or nil if the timeout expires. With stdin
    #   closed it returns an event with id {Key::EOF}
    # @raise [InputError] if notcurses reports an input error, or if the context
    #   discards the input (drain_input: true)
    # @raise [TypeError, ArgumentError] if timeout is not a number in
    #   0..2147483647
    # @raise [ClosedError] if the context is closed, also during the wait
    def get(timeout: nil)
      wait_input(timeout) { next_input }
    end

    # Reads up to count events that are already available (+notcurses_getvec+).
    # It waits like {#get} until there is at least one; during
    # {UI::EventLoop#run} it reads, like {#get}, the events of the input thread.
    # The result stops at the first {Key::EOF} event (the C function would fill
    # the whole vector with EOF). It reads in chunks of 8192 events, the size of
    # the input queue of notcurses, until the queue is empty or count is
    # reached: the memory depends on the events read, not on count.
    #
    # @param count [Integer] maximum number of events, 1..INT_MAX
    # @param timeout [Numeric, nil] as in {#get}: 0..2147483647, or nil
    # @return [Array<Input>] from 1 to count events; empty if the timeout
    #   expires
    # @raise [InputError] if notcurses reports an input error
    # @raise [TypeError, ArgumentError] if an argument is not valid (count
    #   outside 1..INT_MAX, timeout outside 0..2147483647)
    # @raise [ClosedError] if the context is closed, also during the wait
    def getvec(count, timeout: nil)
      Util.integer!(count, "count", 1..Util::INT32.max)
      result = wait_input(timeout) { queued_inputs(count) }
      return [] if result.nil?

      eof = result.index { |ev| ev.id == Key::EOF }
      eof ? result[0..eof] : result
    end

    # @return [Boolean] true if the context discards the input (drain_input:
    #   true): {#get} and {#getvec} raise InputError
    # @raise [ClosedError] if the context is closed
    def drain_input?
      Guard.run do
        to_ptr
        @drain_input
      end
    end

    # @return [Boolean] true if notcurses has not installed its own handler of
    #   SIGWINCH and SIGCONT (no_winch_sighandler: true, the default of the
    #   wrapper): to react to a resize at once you need +trap('WINCH')+, and to
    #   redraw after Ctrl+Z and fg you need +trap('CONT')+ and then {#refresh}
    #   outside the trap (see "Terminal resize" in the description of the class)
    # @raise [ClosedError] if the context is closed
    def no_winch_sighandler?
      Guard.run do
        to_ptr
        @no_winch_sighandler
      end
    end

    # Descriptor that becomes readable when there is input
    # (+notcurses_inputready_fd+). Do not close it. During {UI::EventLoop#run}
    # the descriptor belongs to the input thread, which empties the queue of
    # notcurses: to wait for a key use {#get} with a timeout. After run the
    # thread may have left events in its buffer, and the descriptor does not
    # signal them: before you wait on it, call {#get}(timeout: 0) until it
    # returns nil.
    #
    # @return [Integer]
    # @raise [InputError] if the descriptor is not available
    # @raise [ClosedError] if the context is closed
    def inputready_fd
      Guard.run do
        Util.check!(FFI.notcurses_inputready_fd(to_ptr), InputError, "notcurses_inputready_fd")
      end
    end

    # Enables the mouse events (+notcurses_mice_enable+). The terminal has a
    # single mode: :move includes :drag, which includes :button.
    #
    # @param events [Symbol, Array<Symbol>] :all, :move, :button, :drag, :none
    # @return [self]
    # @raise [ContextError] without a tty or if the terminal refuses
    # @raise [ArgumentError] if events is not valid
    # @raise [ClosedError] if the context is closed
    def mice_enable(events: :all)
      Guard.run do
        ptr = to_ptr
        # copy made by the core: Array(events) would call respond_to?, to_ary or to_a of a user object (ICH-789)
        mask = Util.list(events).reduce(0) { |m, ev| m | Util.enum_value(MICE_EVENTS, ev, "events") }
        Util.check!(FFI.notcurses_mice_enable(ptr, mask), ContextError, "notcurses_mice_enable")
        @mice_enabled = !mask.zero?
        self
      end
    end

    # Disables the mouse events (+notcurses_mice_disable+). Idempotent: with the
    # mouse already off it does not call the C function (which would return an
    # error without a tty). The events already in the queue stay there.
    #
    # @return [self]
    # @raise [ContextError] if the terminal refuses
    # @raise [ClosedError] if the context is closed
    def mice_disable
      Guard.run do
        ptr = to_ptr
        return self unless @mice_enabled

        Util.check!(FFI.notcurses_mice_disable(ptr), ContextError, "notcurses_mice_disable")
        @mice_enabled = false
        self
      end
    end

    # Disables the signals generated by the keyboard (Ctrl-C, Ctrl-Z, ...)
    # (+notcurses_linesigs_disable+).
    #
    # @return [self]
    # @raise [ContextError] if the change to the terminal fails
    # @raise [ClosedError] if the context is closed
    def linesigs_disable
      Guard.run do
        Util.check!(FFI.notcurses_linesigs_disable(to_ptr), ContextError, "notcurses_linesigs_disable")
        @linesigs_flag = false
        self
      end
    end

    # Re-enables the signals generated by the keyboard
    # (+notcurses_linesigs_enable+).
    #
    # @return [self]
    # @raise [ContextError] if the change to the terminal fails
    # @raise [ClosedError] if the context is closed
    def linesigs_enable
      Guard.run do
        Util.check!(FFI.notcurses_linesigs_enable(to_ptr), ContextError, "notcurses_linesigs_enable")
        @linesigs_flag = true
        self
      end
    end

    # State of the private flag with which notcurses raises SIGINT, SIGSTOP and
    # SIGQUIT for the Ctrl+C, Ctrl+Z and Ctrl+\ of kitty and xterm
    # (in.c:506-516). The C code gives no way to read it: the wrapper keeps its
    # state. At the init the flag follows ISIG of the terminal, and it is on
    # without a terminal (termdesc.c:1400-1404); only {#linesigs_disable} and
    # {#linesigs_enable} change it. {UI::EventLoop#run} uses it, in order not to
    # call linesigs_disable with the flag already off (notcurses would write a
    # warning).
    #
    # @return [Boolean] true if the flag is on
    # @raise [ClosedError] if the context is closed
    # @api private
    def linesigs_flag?
      Guard.run do
        to_ptr
        @linesigs_flag
      end
    end

    # Signal keys (Ctrl+C, Ctrl+Z, Ctrl+\) for which {UI::EventLoop#run} has
    # raised the signal and whose release has not arrived yet: their repeats and
    # their release do not reach any loop. The Hash is in the context, like the
    # queue of the keys. It has one entry per key, removed by the release of the
    # key or by a new press of the same key.
    #
    # @return [Hash{Integer => true}] id of the key (for example 'C'.ord); it
    #   can be modified, only by {UI::EventLoop}
    # @raise [ClosedError] if the context is closed
    # @api private
    def held_signal_keys
      Guard.run do
        to_ptr
        @held_signal_keys
      end
    end

    # Starts the input thread of {UI::EventLoop#run} (+InputReader+), or adds
    # the filter of a nested run of another loop on the same context: the filter
    # of the innermost run applies. While the thread runs, {#get} and {#getvec}
    # read only the events that the thread has not discarded.
    #
    # @param ids [#key?] ids of the events to pass to the filter (the others go
    #   into the buffer without the filter): a Hash, or an object with key?,
    #   which the input thread calls for each event
    # @yieldparam input [Input] event read with an id in ids, in the input
    #   thread
    # @yieldreturn [Boolean] true to discard it
    # @return [IO] pipe that becomes readable when events arrive; then call
    #   {#get}(timeout: 0) until it returns nil
    # @raise [InputError] if the input descriptor is not available
    # @raise [ClosedError] if the context is closed
    # @api private
    def input_reader_start(ids, &filter)
      Guard.run do
        to_ptr
        @input_reader ||= InputReader.new(-> { inputready_fd }, ->(buf, slots) { getvec_into(buf, slots) })
        @input_reader.start(filter, ids)
      end
    end

    # Removes the filter of a run, if {#input_reader_start} has registered it;
    # with no other runs it stops the input thread. It also works with the
    # context closed ({#close} has already stopped the thread).
    #
    # @param filter [Proc] the block passed to {#input_reader_start}
    # @return [Exception, nil] the asynchronous exception (another Ctrl+C) that
    #   arrived during the wait for the thread, to raise after the cleanup of
    #   the caller
    # @api private
    def input_reader_stop(filter)
      @input_reader&.stop(filter)
    end

    # Turns off the flow control (IXON), which notcurses leaves on: Ctrl+S and
    # Ctrl+Q arrive as input instead of stopping and resuming the output. It
    # acts on the terminal from which notcurses reads the keys (stdin if it is a
    # tty, otherwise /dev/tty); without a terminal it does nothing.
    # {UI::EventLoop#run} uses it.
    #
    # @return [Boolean] true if IXON was on (to turn back on with
    #   {#flow_control_enable})
    # @raise [ContextError] if tcgetattr or tcsetattr fails, or if IXON is not
    #   known on this system
    # @raise [ClosedError] if the context is closed
    # @api private
    def flow_control_disable
      Guard.run do
        to_ptr
        input_tty { |fd| ixon!(fd, false) }
      end
    end

    # Turns the flow control (IXON) back on, on the terminal of
    # {#flow_control_disable}.
    #
    # @return [self]
    # @raise [ContextError] if tcgetattr or tcsetattr fails, or if IXON is not
    #   known on this system
    # @raise [ClosedError] if the context is closed
    # @api private
    def flow_control_enable
      Guard.run do
        to_ptr
        input_tty { |fd| ixon!(fd, true) }
        self
      end
    end

    # Reads ISIG on the terminal of {#flow_control_disable}: false if
    # {#linesigs_disable} or +stty -isig+ has already removed the signals.
    # {UI::EventLoop#run} uses it.
    #
    # @return [Boolean] true if ISIG is on; false also without a terminal
    # @raise [ContextError] if tcgetattr fails, or if ISIG is not known on this
    #   system
    # @raise [ClosedError] if the context is closed
    # @api private
    def linesigs?
      Guard.run do
        to_ptr
        raise ContextError, "keyboard signals: ISIG is not known on #{RUBY_PLATFORM}" unless FFI::ISIG

        input_tty { |fd| termios(fd)[:c_lflag].anybits?(FFI::ISIG) }
      end
    end

    # Turns ISIG back on, on the terminal of {#flow_control_disable}, without
    # turning back on the signals that notcurses raises for the kitty and xterm
    # keys ({#linesigs_enable} turns both back on). {UI::EventLoop#run}, which
    # raises those signals by itself, uses it.
    #
    # @return [self]
    # @raise [ContextError] if tcgetattr or tcsetattr fails, or if ISIG is not
    #   known on this system
    # @raise [ClosedError] if the context is closed
    # @api private
    def isig_enable
      Guard.run do
        to_ptr
        raise ContextError, "keyboard signals: ISIG is not known on #{RUBY_PLATFORM}" unless FFI::ISIG

        input_tty { |fd| tty_flag!(fd, :c_lflag, FFI::ISIG, true) }
        self
      end
    end

    # Turns off ISIG on the terminal of {#flow_control_disable}, without
    # touching the signal flag of notcurses ({#linesigs_flag?}).
    # {UI::EventLoop#run}(no_linesigs: true) uses it when the flag is already
    # off.
    #
    # @return [self]
    # @raise [ContextError] if tcgetattr or tcsetattr fails, or if ISIG is not
    #   known on this system
    # @raise [ClosedError] if the context is closed
    # @api private
    def isig_disable
      Guard.run do
        to_ptr
        raise ContextError, "keyboard signals: ISIG is not known on #{RUBY_PLATFORM}" unless FFI::ISIG

        input_tty { |fd| tty_flag!(fd, :c_lflag, FFI::ISIG, false) }
        self
      end
    end

    # --- capabilities ---

    # @return [Boolean] 24-bit RGB colors (+notcurses_cantruecolor+)
    # @raise [ClosedError] if the context is closed
    def can_truecolor? = Guard.run { FFI.notcurses_cantruecolor(to_ptr) }

    # @return [Boolean] the palette can be changed (+notcurses_canchangecolor+)
    # @raise [ClosedError] if the context is closed
    def can_change_color? = Guard.run { FFI.notcurses_canchangecolor(to_ptr) }

    # @return [Boolean] fades are possible (+notcurses_canfade+)
    # @raise [ClosedError] if the context is closed
    def can_fade? = Guard.run { FFI.notcurses_canfade(to_ptr) }

    # @return [Boolean] UTF-8 available (+notcurses_canutf8+)
    # @raise [ClosedError] if the context is closed
    def can_utf8? = Guard.run { FFI.notcurses_canutf8(to_ptr) }

    # @return [Boolean] half blocks available (+notcurses_canhalfblock+)
    # @raise [ClosedError] if the context is closed
    def can_halfblock? = Guard.run { FFI.notcurses_canhalfblock(to_ptr) }

    # @return [Boolean] quadrants available (+notcurses_canquadrant+)
    # @raise [ClosedError] if the context is closed
    def can_quadrant? = Guard.run { FFI.notcurses_canquadrant(to_ptr) }

    # @return [Boolean] sextants available (+notcurses_cansextant+)
    # @raise [ClosedError] if the context is closed
    def can_sextant? = Guard.run { FFI.notcurses_cansextant(to_ptr) }

    # @return [Boolean] octants available (+notcurses_canoctant+)
    # @raise [ClosedError] if the context is closed
    def can_octant? = Guard.run { FFI.notcurses_canoctant(to_ptr) }

    # @return [Boolean] Braille available (+notcurses_canbraille+)
    # @raise [ClosedError] if the context is closed
    def can_braille? = Guard.run { FFI.notcurses_canbraille(to_ptr) }

    # @return [Boolean] pixel graphics available (+notcurses_canpixel+)
    # @raise [ClosedError] if the context is closed
    def can_pixel? = Guard.run { FFI.notcurses_canpixel(to_ptr) }

    # @return [Boolean] image loading available (+notcurses_canopen_images+)
    # @raise [ClosedError] if the context is closed
    def can_open_images? = Guard.run { FFI.notcurses_canopen_images(to_ptr) }

    # @return [Boolean] video loading available (+notcurses_canopen_videos+)
    # @raise [ClosedError] if the context is closed
    def can_open_videos? = Guard.run { FFI.notcurses_canopen_videos(to_ptr) }

    # @return [Array<Symbol>] styles that the terminal can show (+notcurses_supported_styles+)
    # @raise [ClosedError] if the context is closed
    def supported_styles = Guard.run { Util.styles_symbols(FFI.notcurses_supported_styles(to_ptr)) }

    # @return [Integer] colors in the palette (+notcurses_palette_size+)
    # @raise [ClosedError] if the context is closed
    def palette_size = Guard.run { FFI.notcurses_palette_size(to_ptr) }

    # Name of the detected terminal (+notcurses_detected_terminal+).
    # @return [String, nil] the bytes that are not valid UTF-8 (for example in
    #   the version sent by the terminal) become U+FFFD
    # @raise [ClosedError] if the context is closed
    def detected_terminal = Guard.run { Util.take_string(FFI.notcurses_detected_terminal(to_ptr)) }

    # Capabilities of the terminal (+notcurses_capabilities+), copied.
    # @return [Capabilities]
    # @raise [ClosedError] if the context is closed
    def capabilities = Guard.run { Capabilities.new(FFI.notcurses_capabilities(to_ptr)) }

    # Implementation of the pixel graphics (+notcurses_check_pixel_support+).
    # @return [Symbol] :none, :sixel, :linuxfb, :iterm2, :kitty_static,
    #   :kitty_animated or :kitty_selfref
    # @raise [ClosedError] if the context is closed
    def pixel_support = Guard.run { Util.enum_symbol(Util::PIXEL_IMPLS, FFI.notcurses_check_pixel_support(to_ptr)) }

    # Default foreground color of the terminal (+notcurses_default_foreground+).
    # @return [Integer, nil] 0xRRGGBB, or nil if the terminal does not report it
    # @raise [ClosedError] if the context is closed
    def default_foreground
      Guard.run do
        out = ::FFI::MemoryPointer.new(:uint32)
        FFI.notcurses_default_foreground(to_ptr, out).negative? ? nil : out.read_uint32
      end
    end

    # Default background color of the terminal (+notcurses_default_background+).
    # @return [Integer, nil] 0xRRGGBB, or nil if the terminal does not report it
    # @raise [ClosedError] if the context is closed
    def default_background
      Guard.run do
        out = ::FFI::MemoryPointer.new(:uint32)
        FFI.notcurses_default_background(to_ptr, out).negative? ? nil : out.read_uint32
      end
    end

    # --- palette and statistics ---

    # Copy of the current palette (+ncpalette_new+).
    # @return [Palette]
    # @raise [ContextError] if the allocation fails
    # @raise [ClosedError] if the context is closed
    def palette = Palette.new(self)

    # Current statistics (+notcurses_stats+).
    # @return [Stats]
    # @raise [ClosedError] if the context is closed
    def stats = Stats.collect(self, reset: false)

    # Returns the current statistics, then resets the cumulative counters
    # (+notcurses_stats_reset+).
    # @return [Stats] the values before the reset
    # @raise [ClosedError] if the context is closed
    def reset_stats = Stats.collect(self, reset: true)

    # Internal state of the piles, as text (+notcurses_debug+).
    # @return [String]
    # @raise [ContextError] if the temporary file cannot be opened
    # @raise [ClosedError] if the context is closed
    def debug
      Guard.run do
        ptr = to_ptr
        Tempfile.create("notcurses-debug") do |tmp|
          fp = FFI.fopen(tmp.path, "w")
          raise ContextError, "fopen(#{tmp.path}) failed" if fp.null?

          begin
            FFI.notcurses_debug(ptr, fp)
          ensure
            FFI.fclose(fp)
          end
          File.read(tmp.path, mode: "rb").force_encoding(Encoding::UTF_8)
        end
      end
    end

    # --- internal registry (used by Plane and by the widgets) ---

    # @api private
    def track_plane(plane)
      addr = plane.address
      stale = @planes[addr]
      stale.invalidate! if stale && !stale.equal?(plane)
      @planes[addr] = plane
    end

    # @api private
    def untrack_plane(plane)
      @planes.delete(plane.address) if @planes[plane.address].equal?(plane)
    end

    # Known plane with this pointer, or a "borrowed" plane.
    # @api private
    # @return [Plane, nil] nil if ptr is NULL
    def plane_for(ptr)
      return nil if ptr.nil? || ptr.null?

      tracked_plane(ptr.address) || Plane.new(ptr, owned: false, context: self, tracked: false)
    end

    # Like {#plane_for}, for a pointer read from the z-order: it skips the
    # temporary planes of the rotations in progress (ICH-734). In the resize
    # callback of a child the temporary plane is in the pile; rotate_merge then
    # reads its framebuffer with the previous size (fill.c:445-451) and the C
    # code destroys it (fill.c:512, 540): a resize would make the C code read
    # past the buffer, and a saved Plane would use freed memory.
    # @api private
    # @param ptr [::FFI::Pointer] ncplane* or NULL
    # @param toward [Symbol] :below or :above, the direction in which to look
    #   for the next plane
    # @return [Plane, nil] nil if there are no other planes in that direction
    def plane_in_pile(ptr, toward)
      while rotation_copy?(ptr)
        ptr = (toward == :below) ? FFI.ncplane_below(ptr) : FFI.ncplane_above(ptr)
      end
      plane_for(ptr)
    end

    # Raises if the plane is being rotated: a resize or a second rotation of the
    # same plane would corrupt the framebuffer. The resize calls the callbacks
    # of the children (notcurses.c:807-815, 1009) and rotate_merge copies with
    # the size of the temporary plane (fill.c:446-451).
    # @api private
    # @param what [String] method that asks for the operation
    # @param address [Integer] address of the plane
    # @raise [PlaneError] if the plane is being rotated
    def check_not_rotating!(what, address)
      running = @rotating[address]
      return unless running

      raise PlaneError, "#{what} during #{running} of the same plane (from a callback or from a trap handler): " \
                        "the framebuffer is in use; try again after the rotation"
    end

    # Runs the block with the plane marked as being rotated. The state is per
    # address, not per object: an untracked wrapper of the same pointer sees the
    # rotation.
    # @api private
    # @param address [Integer] address of the plane
    # @param name [String] method that started the rotation
    # @raise [PlaneError] if the same plane is already being rotated
    # @return [Object] the value of the block
    def rotate_plane!(address, name)
      check_not_rotating!(name, address)
      @rotating[address] = name
      begin
        yield
      ensure
        @rotating.delete(address)
      end
    end

    # EGCs already checked by {Plane#putegc}, with their columns: single EGCs of
    # at most 4 bytes, which do not go through the egcpool. The check depends
    # only on the text and on the locale, which notcurses fixes at startup, so
    # the stored results are valid as long as the context is open (ICH-594). The
    # Hash is emptied at 4096 entries.
    # @api private
    # @return [Hash{String => Integer}] UTF-8 text and columns
    attr_reader :checked_egcs

    # @api private
    # @return [Plane, nil] the tracked and open plane with this address
    def tracked_plane(addr)
      plane = @planes[addr]
      # closed? of the wrapper, bound: a closed? redefined on a user plane does not run (ICH-789)
      plane if plane && !Plane.instance_method(:closed?).bind_call(plane)
    end

    # @api private
    # @return [Array<Plane>] known planes that are still open
    def tracked_planes
      closed = Plane.instance_method(:closed?) # bound, as in tracked_plane (ICH-789)
      @planes.values.reject { |plane| closed.bind_call(plane) }
    end

    # Records a destruction of planes: the borrowed planes become invalid.
    # @api private
    def planes_destroyed!
      @generation += 1
    end

    # Registers a child object (widget, ...) to close before notcurses_stop.
    # @api private
    def adopt(child)
      @children[child] = true
    end

    # @api private
    def disown(child)
      @children.delete(child)
    end

    # Raises again the exception saved by a callback. Inside a callback, only
    # the one saved after its entry: the outer call raises again the exception
    # of a sibling callback, without interrupting this callback halfway.
    # @api private
    def raise_callback_errors!
      Util.reraise!(@callback_errors) if @callback_errors.size > @callback_errors_seen
    end

    # Runs the block as a callback called by the C code. During the block the C
    # code is still walking its lists of planes: destroying or moving planes
    # would be a use-after-free, and {#check_not_in_callback!} prevents it.
    # @api private
    def callback_scope
      me = Thread.current
      @callback_depth += 1
      @callback_threads[me] = @callback_threads.fetch(me, 0) + 1
      seen = @callback_errors_seen
      @callback_errors_seen = @callback_errors.size
      yield
    ensure
      @callback_errors_seen = seen
      @callback_depth -= 1
      depth = @callback_threads[me].to_i
      if depth > 1
        @callback_threads[me] = depth - 1
      else
        @callback_threads.delete(me)
      end
    end

    # true if the current thread is inside a callback called by the C code.
    # @api private
    # @return [Boolean]
    def in_callback? = @callback_threads.key?(Thread.current)

    # How many callbacks called by the C code are open in the current thread,
    # one inside the other.
    # @api private
    # @return [Integer]
    def thread_callback_depth = @callback_threads.fetch(Thread.current, 0)

    # @api private
    # @raise [Error] (of the class error) if a callback called by the C code is
    #   in progress
    def check_not_in_callback!(what, error)
      raise error, "#{what} is not allowed inside a callback called by notcurses" if @callback_depth.positive?
    end

    private

    # The two halves of notcurses_render (inline_reimpl.rb). ncpile_render calls
    # the resize callbacks, including the user ones, and runs outside the gate,
    # as before ICH-609; only the write of the frame goes through the gate. The
    # caller is inside the only Guard.run: with a nested one the write would hold
    # the GVL (Guard.exclusive).
    def draw_stdplane!(ptr)
      stdn = FFI.notcurses_stdplane(ptr)
      check_margins!
      rendered = false
      rc = @stdplane.keeping_row_end do
        rendered = FFI.ncpile_render(stdn).zero?
        next -1 unless rendered

        Guard.exclusive(@release_gvl, veto: @raster_veto) do |free|
          free ? FFI.ncpile_rasterize_nogvl(stdn) : FFI.ncpile_rasterize(stdn)
        end
      end
      raise_callback_errors!
      margins_crossed!("notcurses_render") unless rendered
      Util.check!(rc, RenderError, "notcurses_render")
    end

    # First 8 bytes of each cell of the last frame, gcluster in the low 32 bits
    # and width in bits 40-47 (FFI::NcCell), and the columns of the frame.
    def frame_words
      Guard.run do
        st = Internals.new(to_ptr)
        cols = st[:lfdimx]
        words = st[:lastframe].get_bytes(0, st[:lfdimy] * cols * FFI::NcCell.size).unpack("Q*")
        [Array.new(words.size / 2) { |i| words[2 * i] }, cols]
      end
    end

    # Cells of the last frame whose EGC found no room, with the bytes used in the
    # pool and the position of the search; nil if there are none. Such a cell has
    # a width and no EGC (cell_duplicate_far, internal.h:909-925), and so has the
    # cell after a wide glyph, if it is not a right half: postpaint_cell empties
    # it and leaves its width (render.c:471-485), and it is not a loss. The other
    # cells without an EGC have width 0 (paint, render.c:366-396).
    def lost_cells
      pool = frame_pool
      return if pool.nil? || pool[:poolsize] < Util::POOL_BYTES

      words, cols = frame_words
      lost = words.each_index.select do |i|
        next unless words[i] & 0xFFFF_FFFF == 0 && words[i] & 0xFF00_0000_0000 != 0

        left = (i % cols).zero? ? 0 : words[i - 1]
        left & 0xFFFF_FFFF == 0 || left & 0xFF00_0000_0000 < 0x0200_0000_0000
      end
      [lost, pool[:poolused], pool[:poolwrite]] if lost.any?
    end

    # Takes the EGCs of the last frame out of its pool and brings the search
    # back to the start. The next render finds those cells empty and writes them
    # again. It also writes again every cell in the rows of the lost ones, even a
    # blank one: their styles, inverted, are different from those of any cell,
    # and the render replaces them (cellcmp_and_dupfar, internal.h:1510-1523). A
    # trap handler can render, or close the context, between two cells: each one
    # reads the frame again, and nccell_release does nothing on a cell without an
    # EGC in the pool (internal.h:893-899).
    #
    # @param lost [Array<Integer>] indexes of the lost cells
    def release_frame_cells!(lost)
      Guard.run do
        words, cols = frame_words
        rows = lost.map { |i| i / cols }.uniq
        words.each_with_index do |word, i|
          long = (word & 0xFF00_0000) == 0x0100_0000
          again = rows.include?(i / cols)
          next unless long || again

          st = Internals.new(to_ptr)
          next if i >= st[:lfdimy] * st[:lfdimx]

          cell = FFI::NcCell.new(st[:lastframe] + (i * FFI::NcCell.size))
          FFI.nccell_release(Plane.pointer_for_pool(st[:pool]), cell) if long
          cell[:stylemask] ^= 0xFFFF if again
        end
        frame_pool[:poolwrite] = 0
      end
    end

    # true for the temporary plane of a rotation in progress: rotate_plane
    # creates it as a child of the plane being rotated, with the name "copy"
    # (fill.c:473-481). A tracked plane belongs to the user, even with that
    # name.
    def rotation_copy?(ptr)
      return false if @rotating.empty? || ptr.null? || tracked_plane(ptr.address)

      @rotating.key?(FFI.ncplane_parent(ptr).address) && Util.take_string(FFI.ncplane_name(ptr)) == "copy"
    end

    # {#drop_planes}, run at once.
    def drop_planes_now
      Guard.run do
        ptr = to_ptr
        check_not_in_callback!("drop_planes", ContextError)
        first_error = close_children(except: Visual)
        std = @stdplane.address
        tops = {}
        tracked_planes.each do |plane|
          top = FFI.ncpile_top(plane.address_ptr)
          tops[top.address] = top
        end
        victims = []
        tops.each_value do |top|
          plane = top
          until plane.null?
            victims << plane unless plane.address == std
            plane = FFI.ncplane_below(plane)
          end
        end
        # each wrapper becomes invalid before the destruction of its plane: Ruby delivers a Ctrl-C on return from the C
        # call, and a wrapper still open on a freed plane would cause a double free
        begin
          victims.each do |plane|
            @planes[plane.address]&.invalidate!
            FFI.ncplane_destroy(plane)
          end
          @planes.each_value { |plane| plane.invalidate! unless plane.equal?(@stdplane) }
          @planes.select! { |_addr, plane| plane.equal?(@stdplane) }
          FFI.notcurses_drop_planes(ptr)
        ensure
          planes_destroyed!
        end
        raise first_error if first_error

        self
      end
    end

    # Closes the adopted objects in reverse order of creation, even if a close
    # raises: a reader left open would cause a double free in the stop or in the
    # drop. This also covers SystemExit and Interrupt, which the block of an
    # FdPlane may have saved. With kind, only the children of that class:
    # {#close} first closes the children with a Ruby thread ({FdPlane},
    # {Subprocess}), because their close waits for the thread, which can use the
    # context. With except, the children of that class stay open: {#drop_planes}
    # does not close the {Visual} objects, which do not use planes.
    # @param kind [Module] class of the children to close
    # @param except [Module, nil] class of the children to leave open
    # @return [Exception, nil] the first exception
    def close_children(kind = Object, except: nil)
      first_error = nil
      @children.keys.reverse_each do |child|
        next unless child.is_a?(kind)
        next if except && child.is_a?(except)

        # at once, also in a trap handler (Widget#close_now): drop_planes then destroys the planes of the widgets
        child.respond_to?(:close_now) ? child.close_now : child.close
      rescue Exception => e # rubocop:disable Lint/RescueException
        first_error ||= e
      end
      first_error
    end

    # Queues the stop and runs the queue if no operation is in progress. This
    # can happen more than once: a repeated close (or the at_exit hook) queues
    # again a stop that an asynchronous exception has removed from the queue,
    # and {#release_native!} runs it only once.
    # @return [nil]
    def settle_close
      Guard.defer(self)
      Guard.settle_if_idle
    end

    # Calls +notcurses_stop+. On macOS the call releases the GVL (functions.rb):
    # an asynchronous exception for the calling thread would unblock it,
    # tcsetattr would exit with EINTR and the terminal would stay in the mode
    # set by notcurses. So the stop runs in another thread, and the caller waits
    # for it with the interrupts deferred.
    # @return [Integer] the return value of +notcurses_stop+
    def stop_notcurses(ptr)
      return FFI.notcurses_stop(ptr) unless ::FFI::Platform.mac?

      Thread.handle_interrupt(Object => :never) { Thread.new { FFI.notcurses_stop(ptr) }.value }
    end

    # Ruby state of a closed context: planes invalid, FILE* closed (if fclose),
    # registry free, copy of the terminal closed.
    # @return [nil]
    def mark_closed!(fclose:)
      @closed = true
      @input_io = nil # the fd belongs to notcurses, which has closed it
      @planes.each_value(&:invalidate!)
      @planes.clear
      @children.clear
      FFI.fclose(@fp) if fclose
      @init_relay&.stop # before the registry: with an asynchronous exception here the at_exit hook finds the context
      Notcurses.release_context(self)
      @init_relay&.close # waits for the thread: after the registry, which a Ctrl-C during the wait would leave busy
      @tty&.close # last: it raises if something has already closed the fd
      nil
    end

    # Value of the signal flag of notcurses right after the init: ISIG of the
    # terminal, on without a terminal or when ISIG cannot be read.
    # @return [Boolean]
    def initial_linesigs_flag
      return true unless FFI::ISIG

      input_tty { |fd| termios(fd)[:c_lflag].anybits?(FFI::ISIG) ? :on : :off } != :off
    rescue ContextError
      true
    end

    # The terminal from which notcurses reads the keys (init_inputlayer, in.c):
    # stdin if it is a tty, otherwise /dev/tty.
    # @return the value of the block, false without a terminal
    def input_tty
      return yield(STDIN.fileno) if !STDIN.closed? && STDIN.tty? # tty? raises IOError with STDIN closed

      begin
        tty = File.open("/dev/tty", "r+")
      rescue SystemCallError
        return false # no controlling terminal, like notcurses without ttyfd
      end
      begin
        yield(tty.fileno)
      ensure
        tty.close
      end
    end

    # Sets IXON to the value of on, on the terminal fd.
    # @return [Boolean] the previous value
    def ixon!(fd, on)
      raise ContextError, "flow control: IXON is not known on #{RUBY_PLATFORM}" unless FFI::IXON

      tty_flag!(fd, :c_iflag, FFI::IXON, on)
    end

    # Sets the bit given by flag, in the termios field given by field, to the
    # value of on, on the terminal fd.
    # @return [Boolean] the previous value
    def tty_flag!(fd, field, flag, on)
      tios = termios(fd)
      was = tios[field].anybits?(flag)
      return was if was == on

      tios[field] ^= flag
      termios_check!(FFI.tcsetattr(fd, FFI::TCSANOW, tios), "tcsetattr")
      was
    end

    # @return [FFI::Termios] the state of the terminal fd
    def termios(fd)
      tios = FFI::Termios.new
      termios_check!(FFI.tcgetattr(fd, tios), "tcgetattr")
      tios
    end

    def termios_check!(rc, what)
      raise ContextError, "#{what} failed (#{SystemCallError.new(nil, ::FFI.errno).message})" if rc.negative?
    end

    def open_output(output)
      case output
      when NilClass then [::FFI::Pointer::NULL, false]
      when ::FFI::Pointer
        raise ArgumentError, "output is a NULL pointer: use nil for stdout" if output.null?

        [output, false]
      when String
        fp = FFI.fopen(Util.string!(output, "output"), "w")
        raise InitError, "fopen(#{Util.shown(output)}, \"w\") failed" if fp.null?

        [fp, true]
      else raise TypeError, "output must be nil, String or ::FFI::Pointer (FILE*), not #{Util.class_name(output)}"
      end
    end

    # Checks, before the init, that the terminal leaves at least one cell inside
    # the margins. notcurses_core_init finds it out in create_initial_ncplane,
    # when its input thread already runs, and its error path does not stop the
    # thread (notcurses.c:1328-1411). A size of 0 is an error for the C code too
    # (termdesc.c:1609), but it reads the size only after the replies of the
    # terminal: a size that arrives late has {SIZE_WAIT} seconds. Without a
    # terminal, or if its size cannot be read, the C code decides.
    # @param min_rows [Integer] the margins and one row
    # @param min_cols [Integer] the margins and one column
    # @return [nil]
    # @raise [InitError] if the terminal is too small
    def check_init_size!(min_rows, min_cols)
      return unless @tty

      limit = Util.monotonic + SIZE_WAIT
      sleep 0.01 while (size = @tty.winsize).include?(0) && Util.monotonic < limit
      rows, cols = size
      return if rows >= min_rows && cols >= min_cols

      raise InitError, "the terminal is #{rows}x#{cols}, but the context needs at least #{min_rows}x#{min_cols} " \
                       "(rows x columns, margins included)"
    rescue SystemCallError
      nil
    end

    # The terminal from which the C code reads the size (+get_tty_fd+,
    # fd.c:455-485): the output if it is a tty, otherwise /dev/tty. It is a dup,
    # as in the C code: stdout can change after the init. nil without a
    # terminal: in that case the size in the C code stays that of the init
    # (notcurses.c:324-333).
    # @param fp [::FFI::Pointer] the FILE* of the output, NULL for stdout
    # @return [IO, nil]
    def size_tty(fp)
      begin
        io = IO.for_fd(fp.null? ? 1 : FFI.fileno(fp), autoclose: false)
        return io.dup if io.tty?
      rescue SystemCallError
        nil # stdout closed, or a FILE* without an fd
      end
      File.open("/dev/tty", File::RDWR | File::NOCTTY)
    rescue SystemCallError
      nil
    end

    def set_margins(opts, margins, top, right, bottom, left)
      sides = {margin_t: top, margin_r: right, margin_b: bottom, margin_l: left}
      sides.each { |name, v| opts[name] = Util.uint!(v, name.to_s) }
      return if NilClass === margins

      raise ArgumentError, "use margins: or margin_t/r/b/l:, not both" unless sides.values.all?(&:zero?)

      case margins
      when String
        rc = FFI.notcurses_lex_margins(Util.string!(margins, "margins"), opts)
        raise ArgumentError, "margins = #{Util.shown(margins)} is not valid (notcurses_lex_margins)" if rc.negative?
      when Array
        # copy made by the core: size and [] of an Array subclass are user code (ICH-789)
        list = Util.array!(margins, "margins")
        raise TypeError, "margins must be [top, right, bottom, left]" unless list.size == 4

        sides.each_key.with_index { |name, i| opts[name] = Util.uint!(list[i], "margins") }
      else raise TypeError, "margins must be [top, right, bottom, left] or String, not #{Util.class_name(margins)}"
      end
    end

    # Next event, without waiting: during run only from the buffer of the input
    # thread; outside run first what is left in the buffer, then the queue of
    # notcurses.
    # @return [Input, nil]
    def next_input
      Guard.run do
        reader = @input_reader
        return pull_input unless reader&.active? || reader&.pending?

        to_ptr # the buffer does not call the C code, which checks by itself for a closed context
        return reader.take if reader.active?

        reader.take || pull_input
      end
    end

    # One event from the queue of notcurses, without waiting
    # (+notcurses_get_nblock+).
    # @return [Input, nil]
    def pull_input
      Guard.run do
        ni = FFI::NcInput.new
        id = FFI.notcurses_get_nblock(to_ptr, ni)
        raise InputError, "notcurses_get: input error (or input discarded with drain_input)" if id == 0xffff_ffff

        Input.new(ni) unless id.zero?
      end
    end

    # Events already available, at most count: like {#next_input}, first the
    # buffer of the input thread, then (outside run) the queue of notcurses.
    # @return [Array<Input>, nil] nil without events
    def queued_inputs(count)
      Guard.run do
        reader = @input_reader
        events = []
        if reader&.active? || reader&.pending?
          to_ptr # the buffer does not call the C code, which checks by itself for a closed context
          events = reader.take_many(count)
          # something is left in the buffer only with count reached or with an error to raise at the next iteration
          done = reader.active? || reader.pending?
        end
        events.concat(pull_inputs(count - events.size)) unless done || events.size == count
        events.empty? ? nil : events
      end
    end

    # Events of the queue of notcurses, at most count, read in chunks of
    # GETVEC_MAX slots. The C calls are consecutive and the Input objects are
    # created afterwards: during a burst the queue is emptied before notcurses
    # discards other events.
    # @return [Array<Input>] can be empty
    def pull_inputs(count)
      size = FFI::NcInput.size
      blocks = []
      taken = 0
      loop do
        slots = [count - taken, GETVEC_MAX].min
        buf = ::FFI::MemoryPointer.new(FFI::NcInput, slots)
        n = getvec_into(buf, slots)
        blocks << [buf, n] if n.positive?
        taken += n
        # chunk not full: the queue is empty. At the end of the input the C function fills each chunk with EOF
        break if n < slots || taken == count || FFI::NcInput.new(buf + ((n - 1) * size))[:id] == Key::EOF
      end
      blocks.flat_map { |buf, n| Array.new(n) { |i| Input.new(FFI::NcInput.new(buf + (i * size))) } }
    end

    # Writes in buf up to slots events that are already in the queue
    # (+notcurses_getvec+), without waiting: absolute deadline {0, 0}, already
    # expired. to_ptr at each call: a trap handler can close the context between
    # two calls. The input thread uses it too.
    # @return [Integer] events written
    def getvec_into(buf, slots)
      Guard.run do
        n = FFI.notcurses_getvec(to_ptr, FFI::Timespec.new, buf, slots)
        raise InputError, "notcurses_getvec: input error" if n.negative?

        n
      end
    end

    # Repeats the block until it returns a value, waiting for the input outside
    # the C code between one attempt and the next.
    def wait_input(timeout)
      # NilClass === and the Float of float!: nil? and coerce of the original timeout would be user code (ICH-780)
      unless NilClass === timeout
        timeout = Util.float!(timeout, "timeout", Util::TIMEOUT)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      end
      loop do
        result = yield
        return result unless result.nil?
        return nil if timeout&.zero?

        remaining = deadline && (deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC))
        return nil if remaining && remaining <= 0

        # during run the pipe of the input thread; outside run the descriptor of notcurses (autoclose false:
        # notcurses_stop closes it)
        io = @input_reader&.active? && @input_reader.ready_io
        io ||= (@input_io ||= IO.for_fd(inputready_fd, autoclose: false))
        io.wait_readable(remaining)
      end
    rescue SystemCallError, IOError
      to_ptr # a close during the wait (trap handler) has closed the descriptor: ClosedError
      raise
    end
  end
end
