# frozen_string_literal: true

require "fcntl"
# IO#wait_readable has been in the core since Ruby 3.2: on 4.0 require 'io/wait' prints a warning.
require "io/wait" unless IO.method_defined?(:wait_readable)

module Notcurses
  # The "direct" mode of notcurses (+struct ncdirect*+): colors, styles, cursor
  # movements, lines, boxes and images written to the terminal at once, without
  # planes or render. It is meant to color normal line-by-line output.
  #
  # Only one context ({Context} or Direct) can be active in the process: a
  # second one raises InitError before it calls the C code. {.open} with a block
  # closes the context also after an exception; a context left open is closed at
  # process exit by an +at_exit+ hook. +Process.daemon+ with the context open
  # raises DirectError before the fork, and the context stays open: close it
  # before +Process.daemon+ (the process that created it exits inside daemon
  # without the stop).
  #
  # Output: the text ({#putstr}, {#putegc}, lines, boxes, cursor movements) goes
  # through the stdio buffer of the FILE* and becomes visible with {#flush} or
  # with the next call that changes colors or styles (these write at once). The
  # exception is a long text of {#putstr} or {#print_aligned} written without
  # the GVL (release_gvl: of {#initialize}): it flushes the buffer and goes
  # straight to the descriptor of the output. With output: nil the FILE* is a
  # new open of the terminal of stdout, or the stdout of libc (see output: in
  # {#initialize}); in both cases it is distinct from the +$stdout+ of Ruby:
  # call {#flush} before you write from Ruby, and +$stdout.flush+ before you go
  # back to Direct.
  #
  # Colors: {#putstr}, {#putegc}, {#print_aligned}, {#hline}, {#vline} and
  # {#box} set the foreground and the background from the channels parameter (0 =
  # default colors of the terminal) and replace those chosen with
  # set_fg_*/set_bg_*; the latter apply to the text written from Ruby and to the
  # prompt of {#readline}.
  #
  # Input: it always comes from stdin (fd 0), read by a notcurses thread: do not
  # read STDIN from Ruby while the context is open. {#get} waits outside the C
  # code (the other threads and the signals are still served). The init,
  # {#readline}, {#cursor_yx}, {#move_cursor} with x: nil and, with the :pixel
  # blitter or with align :center/:right on a terminal without hpa,
  # {#render_image}, {Frame#raster} and {#stream} wait for the terminal inside
  # the C code, without a timeout but with the GVL released: the other Ruby
  # threads run, the signals are served on return from the call.
  # {#render_frame}, {#load_image}, {Direct::Image#initialize} and {#stream}
  # also open and read the file with ffmpeg without the GVL (a FIFO, a URL or a
  # slow file system has no time limit): the other threads run, but they must
  # not use the same context.
  #
  # Effects on the process while the context is active: fd 0 in O_NONBLOCK
  # (except for the fallback of output: nil in {#initialize}) and the terminal
  # in cbreak ({#close} restores both); termtype: changes +ENV['TERM']+
  # permanently (the wrapper restores it only if the init fails).
  #
  # Threads: notcurses is not thread-safe; use the context from one thread at a
  # time (the wrapper does not add locks).
  #
  # @example
  #   Notcurses::Direct.open do |d|
  #     red = Notcurses::Channels.new.with_fg_rgb(255, 0, 0)
  #     d.putstr("error\n", channels: red).flush
  #   end
  class Direct
    include Resource
    extend Resource::ClassMethods

    # Sides of the box for the hide: option of {#box} (+NCBOXMASK_*+).
    BOX_EDGES = {
      top: FFI::NCBOXMASK_TOP,
      right: FFI::NCBOXMASK_RIGHT,
      bottom: FFI::NCBOXMASK_BOTTOM,
      left: FFI::NCBOXMASK_LEFT
    }.freeze

    # Predefined box styles of {#box}.
    BOX_STYLES = %i[light heavy rounded double ascii].freeze

    # Maximum length of {#hline} and {#vline}: beyond INT_MAX the C code runs up
    # to 2^32 iterations with wrong colors, and vline_interp with UINT_MAX
    # causes a SIGFPE (direct.c:1351).
    MAX_LINE = Util::INT32.max - 1

    # Above this number of bytes, {#putstr} and {#print_aligned} can write the
    # text without the GVL (release_gvl: of {#initialize}). It is the stdio
    # buffer of a terminal with glibc: a longer text does not stay in it anyway.
    LONG_WRITE = 1024

    # A text with a ZWJ that the first piece of the C code can reach past the
    # first grapheme cluster of Ruby: between the two there are only characters
    # that the C code can join to the first one (egcpool.h:123), that is, marks,
    # Hangul vowels and final consonants, and codepoints that Ruby does not know
    # (libunistring can know them as marks). The search stops at the first other
    # character.
    REACHABLE_ZWJ = /\A\X (?> \p{Grapheme_Cluster_Break=Extend} | \p{Grapheme_Cluster_Break=SpacingMark}
                            | \p{Grapheme_Cluster_Break=V} | \p{Grapheme_Cluster_Break=T} | \p{Cn} )* \u200D/x
    private_constant :REACHABLE_ZWJ

    # Validation of the arguments shared by Direct, Image and Frame.
    # @api private
    module Args
      module_function

      # ncdirect_align accepts only these: with the other values it returns
      # INT_MAX and the C code writes a garbage sequence (direct.c:411-426).
      ALIGNS = Util::ALIGNS.slice(:left, :center, :right).freeze

      # Alignment allowed by ncdirect_align.
      # @param value [Symbol, Integer] :left, :center, :right or the C constant
      # @return [Integer] NCALIGN_* constant
      # @raise [ArgumentError] if value is not allowed
      def align(value) = Util.enum_value(ALIGNS, value, "align")

      # Blitter allowed by the direct mode render.
      # @param value [Symbol, Integer] symbol or NCBLIT_* constant
      # @return [Integer] NCBLIT_* constant
      # @raise [ArgumentError] if value is not allowed
      def blitter(value) = Util.image_blitter_value(value)

      # Path of an image file.
      # @param value [String] path of the file
      # @return [String] UTF-8 path
      # @raise [TypeError] if value is not a String
      # @raise [ArgumentError] if value contains NUL or is not valid UTF-8
      def path(value) = Util.string!(value, "path")

      # Options read by the direct mode render: only blitter and scaling
      # (direct.c:635-737).
      # @param blitter_arg [Symbol, Integer] blitter
      # @param scale_arg [Symbol, Integer] scaling
      # @return [FFI::NcVisualOptions] options with blitter and scaling
      # @raise [ArgumentError] if blitter or scaling is not valid
      def visual_options(blitter_arg, scale_arg)
        vopts = FFI::NcVisualOptions.new
        vopts[:blitter] = blitter(blitter_arg)
        vopts[:scaling] = Util.scale_value(scale_arg)
        vopts
      end

      # uint64_t value of a channels parameter.
      # @param value [Channels, Integer] channels
      # @param name [String] name used in the error message
      # @return [Integer] uint64_t value
      # @raise [TypeError] if value is neither Channels nor Integer
      # @raise [ArgumentError] if an Integer value is outside uint64_t
      def channels(value, name)
        case value
        when Channels then Util.uint64!(Util.own_value(Channels, value), name)
        when Integer then Util.uint64!(value, name)
        else raise TypeError, "#{name} must be Notcurses::Channels or Integer, not #{Util.class_name(value)}"
        end
      end

      # The lines interpolate the RGB bits of the palette channels too (the
      # index would end up in the blue component: direct.c:1285-1292).
      # @param value [Channels, Integer] channels
      # @param name [String] name used in the error message
      # @return [Integer] uint64_t value
      # @raise [TypeError] if value is neither Channels nor Integer
      # @raise [ArgumentError] if value is outside uint64_t or uses palette
      #   indexes
      def line_channels(value, name)
        v = channels(value, name)
        if FFI.ncchannels_fg_palindex_p(v) || FFI.ncchannels_bg_palindex_p(v)
          raise ArgumentError, "#{name}: lines and boxes use only RGB or default colors, not palette indexes"
        end

        v
      end

      # A single EGC, one column wide: vline goes back one column after each
      # character (direct.c:1389).
      # @param value [String] text to check
      # @return [String] the EGC
      # @raise [TypeError] if value is not a String
      # @raise [ArgumentError] if value is not a single EGC, one column wide
      def line_egc(value)
        egc = Util.string!(value, "egc")
        unless egc.grapheme_clusters.size == 1 && !egc.match?(/\p{Cc}/) && FFI.ncstrwidth(egc, nil, nil) == 1
          raise ArgumentError, "egc = #{egc.inspect}: it must be a single character (EGC), one column wide"
        end

        egc
      end
    end
    private_constant :Args

    # @return [Integer] pid of the process that created the context
    # @api private
    attr_reader :pid

    # Starts the direct mode (+ncdirect_init+, or +ncdirect_core_init+ with
    # core: true).
    #
    # With a real terminal the init queries the terminal and waits for its reply
    # (without a timeout); queries and cursor reports go to the controlling
    # terminal even when output is a file. During the init the GVL is released:
    # the other Ruby threads run, but they must not use ENV (with termtype:
    # notcurses calls setenv). The init runs in an internal thread, which also
    # stops the context when new does not succeed: an asynchronous exception
    # during the wait (Ctrl-C, Thread#raise, Timeout, even Thread#kill) arrives
    # when the init has completed and the context has been stopped, with the
    # registry free. An error of the rollback (for example of +ncdirect_stop+)
    # is discarded, without writing to stderr: the caller receives the exception
    # for which new gave up, including the InitError of an init that returned
    # NULL. After a signal (SIGTERM, Ctrl-C) or an +exit+ (also from a +trap+
    # handler of the signal) new waits for the reply of the terminal for 2
    # seconds at most, then exits with the exception of the signal or the
    # SystemExit; a second Ctrl-C makes it exit at once. The internal thread
    # stops the context when the init returns (with fd 1 on /dev/null during the
    # stop, as in {#close}), and until then the context stays registered (a new
    # init raises InitError). With the other exceptions new waits without a
    # limit. With a terminal that never answers, the init does not return
    # (ICH-576): if the process exits with the init still stuck, even after a
    # +rescue+ of the signal, the +at_exit+ hook ends the process when the 2
    # seconds are over (up to one second more for the other +at_exit+ hooks),
    # without waiting for the other threads. The process dies from the signal,
    # or exits with the status of +exit+; finalizers and the +atexit+ functions
    # of C do not run. Before the process exits the wrapper puts the terminal
    # back as the init found it: echo and canonical mode, the flags of fd 0
    # (O_NONBLOCK) and the kitty keyboard. With a FILE* passed as output the
    # restored terminal is /dev/tty. One window remains: an exception that
    # arrives exactly on return from new, with the context already adopted,
    # leaves the context open and registered, but the caller does not receive
    # it; <tt>Notcurses.active_context.close</tt> or the +at_exit+ hook closes
    # it. During the init (also in the rollback after a second Ctrl-C) the
    # context is already registered: +Process.daemon+ from another thread raises
    # DirectError, as with an open context.
    #
    # @param termtype [String, nil] terminfo entry of the terminal; nil = the
    #   TERM variable. notcurses writes it to +ENV['TERM']+
    # @param output [String, ::FFI::Pointer, nil] where to write: nil = the
    #   terminal of stdout (fd 1); String = a path opened with fopen("w") and
    #   closed by {#close}; ::FFI::Pointer = a FILE* opened by the caller, which
    #   still owns it and must close it after {#close}. The FILE* must have a
    #   real fd (no fmemopen). With nil, if fd 1 is a terminal, the wrapper
    #   reopens it with an open of its own (/proc/self/fd/1, only Linux) and
    #   closes it in {#close}: notcurses sets fd 0 to O_NONBLOCK, and in a
    #   terminal fd 1 comes from the same open and shares the flag, so a long
    #   write to a slow terminal used to fail (ICH-610). The text stays on the
    #   terminal even if fd 1 goes elsewhere after the init (for example
    #   +$stdout.reopen+ to a file). If the terminal cannot be reopened (an fd 1
    #   that is not a terminal, the tty of another user after su, a socket,
    #   macOS) the FILE* is the stdout of libc; if the init has turned on
    #   O_NONBLOCK on fd 1, the wrapper turns it off until {#close}, also on the
    #   fd 0 that shares it. On macOS this fallback has not been tested. Limit:
    #   a signal with a Ruby handler (+trap+) that arrives while a write with
    #   the GVL waits for the terminal interrupts the write (EINTR): the call
    #   raises DirectError and part of the text is lost, as with output: set to
    #   a path. The text of a long write without the GVL does not have this
    #   limit; the C calls that precede it still have it (see release_gvl:)
    # @param core [Boolean] true = +ncdirect_core_init+: no images, unless the
    #   process has already started a multimedia context
    # @param inhibit_setlocale [Boolean] NCDIRECT_OPTION_INHIBIT_SETLOCALE
    # @param inhibit_cbreak [Boolean] NCDIRECT_OPTION_INHIBIT_CBREAK
    # @param drain_input [Boolean] NCDIRECT_OPTION_DRAIN_INPUT: the input is
    #   discarded ({#get} and {#readline} raise InputError)
    # @param no_quit_sighandlers [Boolean] NCDIRECT_OPTION_NO_QUIT_SIGHANDLERS.
    #   Default true (different from C): with false the notcurses handlers for
    #   SIGINT, SIGTERM, SIGSEGV, ... terminate the process at once (no
    #   Interrupt, ensure or at_exit)
    # @param verbose [Boolean] NCDIRECT_OPTION_VERBOSE (log to stderr)
    # @param very_verbose [Boolean] NCDIRECT_OPTION_VERY_VERBOSE (full log to
    #   stderr)
    # @param release_gvl [Boolean] true (default) = {#putstr} and
    #   {#print_aligned} with a text longer than {LONG_WRITE} bytes release the
    #   GVL while they wait for the terminal, if no other thread is inside a
    #   wrapper operation and no other Ruby thread is computing (no other thread
    #   of Thread.list in the "run" state, as for the rows in
    #   {Context#initialize}): the other Ruby threads run, and their calls to
    #   the wrapper wait at the entry for the end of the write. The wrapper
    #   flushes the buffer of the output and writes the text to its descriptor:
    #   the text reaches the terminal without {#flush}. A Thread#raise or a
    #   Timeout arrives after the whole text. A SignalException interrupts the
    #   write at once, and the text is left half written: a Ctrl-C, and also a
    #   Thread#raise with Interrupt, which Ruby does not distinguish from a
    #   Ctrl-C. Ruby delivers the Ctrl-C to the main thread: a long write in
    #   another thread runs to the end. A +trap+ handler runs inside the write:
    #   if it writes with the same Direct, its text ends up in the middle of the
    #   long text; if it waits for another thread that uses the wrapper (join,
    #   Queue#pop) it stays stopped forever, with every version of Ruby. A
    #   signal with a +trap+ handler does not interrupt the write of the text;
    #   before the text the C code writes the colors and flushes the buffer, and
    #   there the limit of output: remains. On a terminal the wrapper first
    #   waits, without the GVL, until the terminal accepts data: the window of a
    #   terminal that stops right afterwards remains, and a SignalException that
    #   arrives during the wait leaves the text unwritten. On an output that is
    #   not a terminal (pipe, file), with a FILE* of the caller whose buffer is
    #   larger than what the output accepts, and in the cursor movement of
    #   {#print_aligned}, a signal can make the call fail with DirectError
    #   before the text. false = every write holds the GVL: the other Ruby
    #   threads stay stopped until it ends
    # @param reassemble_replies [Boolean] true (default) = during the init the
    #   wrapper reassembles the replies of the terminal that are split between
    #   two reads: costs, limits and the meaning of false are those of
    #   {Context#initialize}. After the init the defect remains: see
    #   {#cursor_yx}
    # @raise [InitError] if another context is active, if the output cannot be
    #   opened or if the init returns NULL (for example terminfo not found for
    #   TERM or termtype, stdin closed)
    # @raise [TypeError, ArgumentError] if an option is not valid
    def initialize(termtype: nil, output: nil, core: false, inhibit_setlocale: false, inhibit_cbreak: false,
      drain_input: false, no_quit_sighandlers: true, verbose: false, very_verbose: false,
      release_gvl: true, reassemble_replies: true)
      Util.bool!(core, "core")
      Util.bool!(release_gvl, "release_gvl")
      Util.bool!(reassemble_replies, "reassemble_replies")
      term = Util.string_or_nil!(termtype, "termtype")
      flags = Util.flag(inhibit_setlocale, FFI::NCDIRECT_OPTION_INHIBIT_SETLOCALE, "inhibit_setlocale") |
        Util.flag(inhibit_cbreak, FFI::NCDIRECT_OPTION_INHIBIT_CBREAK, "inhibit_cbreak") |
        Util.flag(drain_input, FFI::NCDIRECT_OPTION_DRAIN_INPUT, "drain_input") |
        Util.flag(no_quit_sighandlers, FFI::NCDIRECT_OPTION_NO_QUIT_SIGHANDLERS, "no_quit_sighandlers") |
        Util.flag(verbose, FFI::NCDIRECT_OPTION_VERBOSE, "verbose") |
        Util.flag(very_verbose, FFI::NCDIRECT_OPTION_VERY_VERBOSE, "very_verbose")
      check_output!(output)

      @closed = true # until the end of the init: close and at_exit ignore the object
      @pid = Process.pid # already during the init: the guard of Process.daemon recognizes the context of this process
      old_term = fp = error = nil
      own_fp = false
      go = Queue.new    # to the init thread: true to start, then true if the caller has adopted the context
      ready = Queue.new # from the init thread: the pointer, or the exception of the C call
      adopted = false
      start = lambda do
        old_term = ENV.fetch("TERM", nil)
        @init_relay = InitRelay.start if reassemble_replies
        InitRelay.around(@init_relay) { core ? FFI.ncdirect_core_init(term, fp, flags) : FFI.ncdirect_init(term, fp, flags) }
      end
      undo = lambda do |ptr| # in the init thread; ptr is nil if the init has not started
        if ptr && !ptr.null?
          mute_stdout! if fp && mute_stop?(fp, NilClass === output)
          FFI.ncdirect_stop(ptr)
        end
      ensure
        @init_relay&.close # before unmute_stdout!, which can raise
        unmute_stdout!
        # the C code has already written termtype to TERM: a later init without termtype would fail
        ENV["TERM"] = old_term unless ptr.nil? || term.nil?
        Notcurses.release_context(self)
        FFI.fclose(fp) if own_fp
      end
      begin
        @pending_init = Util.init_thread(go, ready, start, undo)
        Notcurses.acquire_context(self)
        # with the asynchronous exceptions deferred: they arrive when the FILE* is assigned, and undo closes it
        Thread.handle_interrupt(Object => :never) { fp, own_fp = open_output(output) }
        # copy made by the core: save_init_tty and the rollback do not call nil? or is_a? of the user output (ICH-789)
        output = Util.string!(output, "output") if String === output
        # ICH-610: without an open of its own for the terminal, the flag of fd 1 before the init, for the fallback
        # afterwards
        stdout_nonblock = Util.nonblock?(1) if fp.null?
        # ICH-576: the terminal as it was before the init, in case the process exits with the init stuck in the C code.
        # The sequence undoes the kitty keyboard of the init (not with drain_input, termdesc.c:538-543); Direct does not
        # open the alternate screen (direct.c:922)
        seq = drain_input ? "" : "\e[<u"
        Thread.handle_interrupt(Object => :never) { @pending_init.tty = Util.save_init_tty(output, seq) }
        $stdout.flush if NilClass === output
        go << true
        ptr = ready.pop
        raise ptr if ptr.is_a?(Exception)
        if ptr.null?
          raise InitError, "ncdirect_init returned NULL (terminfo not found for TERM or termtype? stdin closed?)"
        end

        Util.undo_nonblock(1, stdout_nonblock) # ICH-610: the fallback without the reopened terminal
        @ptr = ptr
        @fp = fp
        @own_fp = own_fp
        @release_gvl = release_gvl
        @out = output_io(fp)
        @default_output = NilClass === output
        @owner = nil
        @drain_input = drain_input
        @eof_input = nil
        @input_io = nil
        @claims = [] # requests for the physical close: only the first one runs it (release_native!)
        @closing = false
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

    # Restores the terminal and frees the context (+ncdirect_stop+). Idempotent.
    # Before the stop it writes to the output the return to the default colors
    # and to the normal styles; the {Frame} objects not yet drawn become
    # unusable (their C memory stays allocated). The {Image} objects stay valid.
    #
    # 3.0.18 bug, worked around (direct.c:841, ICH-222): +ncdirect_stop+ writes
    # its own reset (+\e[39;49m\e(B\e[m+) to the stdout of the process even when
    # output is a file. With output other than nil, and with output: nil when at
    # the close fd 1 is no longer the reopened terminal (for example after
    # +$stdout.reopen+ to a file), the wrapper, during the stop, points fd 1 to
    # /dev/null and then puts it back as it was (it flushes +$stdout+ first),
    # with +dup2+. Fd 1 belongs to the process: another thread that writes to
    # stdout during the stop loses that output, but does not receive errors,
    # also on Ruby 3.1-3.4 (ICH-630). With a FILE* passed as output that writes
    # to fd 1 the reset of the C code is lost, but the wrapper has already
    # written its own to the output. Before it moves fd 1 the wrapper also
    # flushes the output streams of libc (+fflush(NULL)+, ICH-560): the text
    # that C code has written to the stdout of libc without flushing it (for
    # example printf of a native extension) reaches stdout, before the stop;
    # without this step the stop would flush it with fd 1 already on /dev/null
    # (fbuf.h:321). Limits: if stdout refuses the write (a full non-blocking fd,
    # or a signal during the write) that text is lost; if stdout, or another
    # stream of libc, is stopped (for example a full pipe that nobody reads),
    # close waits, without releasing the GVL. +fflush(NULL)+ flushes every
    # output stream of libc, also those that Direct does not use (for example a
    # FILE* opened by a native extension): if one of them refuses the write,
    # libc can discard the text that it had in the buffer, and a later flush no
    # longer writes it (measured with glibc). A child process created by another
    # thread (spawn, fork) during the stop inherits fd 1 on /dev/null for its
    # whole life. If fd 1 cannot be moved (for example without free descriptors)
    # the stop happens anyway, and the reset reaches stdout as without the
    # wrapper. An fd 1 opened read-only is not moved: if the terminal has a
    # reset (for example xterm-256color) the C code cannot write it and close
    # raises DirectError, as without the wrapper; without a reset (for example
    # vt52) close succeeds.
    #
    # An exception raised during +ncdirect_stop+ (for example a Ctrl-C) leaves
    # close, but the context stays closed and the registry free: a later close
    # and the +at_exit+ hook do not call the stop again.
    #
    # In a child process created with +fork+ the C state belongs to the parent:
    # close does not call notcurses and does not write to the terminal; it only
    # marks the context closed and frees the Ruby registry. The text not yet
    # flushed is not duplicated: +fork+ (also +Process.fork+ and
    # <tt>IO.popen('-')</tt>) first flushes the output buffer of the open
    # Direct, if the fork starts from the thread that uses the Direct.
    # +Process.daemon+ with the Direct open raises DirectError before the fork,
    # and the Direct must be closed first. In the child, notcurses stays
    # unusable even after close (the signals stay registered for the context of
    # the parent, and a new init raises InitError): the child can only exit or
    # call +exec+.
    #
    # close can be called from a +trap+ handler (for example
    # <tt>trap('TERM') { d.close; exit }</tt>), even if the handler then returns
    # to the interrupted code. If the signal has interrupted a wrapper
    # operation, reset, flush and stop happen at the end of the operation and
    # the next call raises ClosedError; during the wait of {#get} the stop is
    # immediate and the wait raises ClosedError. +exit!+ does not run the
    # +ensure+ clauses: the deferred stop does not happen. The registry becomes
    # free at the stop, and a new context can be opened afterwards.
    #
    # During an operation in progress in another thread (for example
    # {#render_frame} or {#stream}) close marks the context closed at once: new
    # calls raise ClosedError, and {#stream} stops at the next frame. Reset,
    # flush and stop happen at the end of the operation, in its thread, which
    # also receives the error of the stop. If the process exits earlier, the
    # terminal may stay unrestored. The block of {#stream} runs outside the
    # operations: an external Enumerator left halfway on {#stream} does not keep
    # the stop waiting (ICH-541).
    #
    # An asynchronous exception (for example a second Ctrl-C) before the stop
    # propagates out of close and leaves the stop pending: a later close or the
    # +at_exit+ hook runs it.
    #
    # @return [nil]
    # @raise [DirectError] if +ncdirect_stop+ returns an error (the context is
    #   closed anyway); with a deferred stop the error comes out of the
    #   operation that runs it
    def close
      return nil if @closed
      # no fclose: it would close the FILE* copied from the parent (its buffer is empty: DirectForkFlush flushes it in
      # the parent before the fork)
      return mark_closed!(fclose: false) unless @pid == Process.pid

      # before reading the counter of the operations in progress. Also more than once: a repeated close (or the at_exit
      # hook) queues again a stop that an asynchronous exception has removed from the queue, and release_native! runs it
      # only once
      @closing = true
      Guard.defer(self)
      Guard.settle_if_idle
    end
    alias_method :stop, :close

    # Physical close, with no wrapper operations in progress: reset of colors
    # and styles, flush, +ncdirect_stop+. {#close} runs it, or the last
    # operation in progress runs it at its exit (see {Guard}).
    #
    # @api private
    # @return [nil]
    # @raise [DirectError] if +ncdirect_stop+ returns an error
    def release_native!
      return mark_closed!(fclose: false) unless @pid == Process.pid

      return nil if @closed

      claim = Object.new
      stopping = false
      owner = false
      begin
        # it runs only once, even if the context is in the queue more than once: as in Context#release_native!
        @claims << claim
        return nil unless @claims.first.equal?(claim)

        owner = true # only the code that runs the stop puts stdout back: a concurrent close does not touch fd 1

        # ncdirect_stop does not reset the FILE* (only stdout): the wrapper does it, before the stop, because the stop
        # still flushes the FILE*
        FFI.ncdirect_set_fg_default(@ptr)
        FFI.ncdirect_set_bg_default(@ptr)
        FFI.ncdirect_set_styles(@ptr, 0)
        FFI.ncdirect_flush(@ptr)
        mute_stdout! if mute_stop?(@fp, @default_output)
        # before the call: Ruby delivers a Ctrl-C on return from it, when the C code has already freed the context
        @closed = true
        stopping = true
        begin
          rc = FFI.ncdirect_stop(@ptr)
        ensure
          # before fclose: with fd 1 closed at startup, fopen has given fd 1 to the output. Without asynchronous
          # exceptions between the two: after the stop of the C code the registry must be freed in any case, even if the
          # restore of fd 1 raises (failed dup2; the outer ensure tries it again)
          Thread.handle_interrupt(Object => :never) do
            unmute_stdout!
          ensure
            mark_closed!(fclose: @own_fp)
          end
        end
      ensure
        unmute_stdout! if owner
        if !stopping && @claims.first.equal?(claim) # interrupted before the stop (asynchronous exception)
          # it stays pending: the state before the list, the list before the queue
          @closed = false
          @claims.clear
          Guard.defer(self)
        end
      end
      # ncdirect_stop returns the OR of several return values: any value other than 0 is an error
      raise DirectError, "ncdirect_stop failed (#{rc})" unless rc.zero?

      nil
    end

    # true after {#close}, also when the stop is still waiting for the end of an
    # operation in progress.
    #
    # @return [Boolean]
    def closed? = @closed || @closing

    # --- colors ---

    # RGB foreground color (+ncdirect_set_fg_rgb8+). Without RGB colors the
    # terminal receives the nearest color of the palette; without colors,
    # nothing.
    #
    # @param r [Integer] 0..255
    # @param g [Integer] 0..255
    # @param b [Integer] 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] if a component is not an Integer in
    #   0..255
    # @raise [DirectError] if the write fails
    # @raise [ClosedError] if the context is closed
    def set_fg_rgb(r, g, b)
      Guard.run do
        rgb8!(r, g, b)
        Util.check!(FFI.ncdirect_set_fg_rgb8(to_ptr, r, g, b), DirectError, "ncdirect_set_fg_rgb8")
        self
      end
    end

    # RGB background color (+ncdirect_set_bg_rgb8+).
    #
    # @param r [Integer] 0..255
    # @param g [Integer] 0..255
    # @param b [Integer] 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] if a component is not an Integer in
    #   0..255
    # @raise [DirectError] if the write fails
    # @raise [ClosedError] if the context is closed
    def set_bg_rgb(r, g, b)
      Guard.run do
        rgb8!(r, g, b)
        Util.check!(FFI.ncdirect_set_bg_rgb8(to_ptr, r, g, b), DirectError, "ncdirect_set_bg_rgb8")
        self
      end
    end

    # Foreground color from a 0xRRGGBB value (+ncdirect_set_fg_rgb+).
    #
    # @param rgb [Integer] 0..0xffffff
    # @return [self]
    # @raise [TypeError, ArgumentError] if rgb is not an Integer in 0..0xffffff
    # @raise [DirectError] if the write fails
    # @raise [ClosedError] if the context is closed
    def set_fg_rgb24(rgb)
      Guard.run do
        Util.integer!(rgb, "rgb", 0..0xffffff)
        Util.check!(FFI.ncdirect_set_fg_rgb(to_ptr, rgb), DirectError, "ncdirect_set_fg_rgb")
        self
      end
    end

    # Background color from a 0xRRGGBB value (+ncdirect_set_bg_rgb+).
    #
    # @param rgb [Integer] 0..0xffffff
    # @return [self]
    # @raise [TypeError, ArgumentError] if rgb is not an Integer in 0..0xffffff
    # @raise [DirectError] if the write fails
    # @raise [ClosedError] if the context is closed
    def set_bg_rgb24(rgb)
      Guard.run do
        Util.integer!(rgb, "rgb", 0..0xffffff)
        Util.check!(FFI.ncdirect_set_bg_rgb(to_ptr, rgb), DirectError, "ncdirect_set_bg_rgb")
        self
      end
    end

    # Foreground color from the palette (+ncdirect_set_fg_palindex+). The C
    # function does not compare index with {#palette_size}.
    #
    # @param index [Integer] 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] if index is not an Integer in 0..255
    # @raise [DirectError] if the terminal has no palette colors or the write
    #   fails
    # @raise [ClosedError] if the context is closed
    def set_fg_palindex(index)
      Guard.run do
        Util.integer!(index, "index", 0...FFI::NCPALETTESIZE)
        Util.check!(FFI.ncdirect_set_fg_palindex(to_ptr, index), DirectError, "ncdirect_set_fg_palindex")
        self
      end
    end

    # Background color from the palette (+ncdirect_set_bg_palindex+).
    #
    # @param index [Integer] 0..255
    # @return [self]
    # @raise [TypeError, ArgumentError] if index is not an Integer in 0..255
    # @raise [DirectError] if the terminal has no palette colors or the write
    #   fails
    # @raise [ClosedError] if the context is closed
    def set_bg_palindex(index)
      Guard.run do
        Util.integer!(index, "index", 0...FFI::NCPALETTESIZE)
        Util.check!(FFI.ncdirect_set_bg_palindex(to_ptr, index), DirectError, "ncdirect_set_bg_palindex")
        self
      end
    end

    # Foreground with the default color of the terminal
    # (+ncdirect_set_fg_default+).
    #
    # @return [self]
    # @raise [DirectError] if the write fails
    # @raise [ClosedError] if the context is closed
    def set_fg_default
      Guard.run do
        Util.check!(FFI.ncdirect_set_fg_default(to_ptr), DirectError, "ncdirect_set_fg_default")
        self
      end
    end

    # Background with the default color of the terminal
    # (+ncdirect_set_bg_default+).
    #
    # @return [self]
    # @raise [DirectError] if the write fails
    # @raise [ClosedError] if the context is closed
    def set_bg_default
      Guard.run do
        Util.check!(FFI.ncdirect_set_bg_default(to_ptr), DirectError, "ncdirect_set_bg_default")
        self
      end
    end

    # @return [Integer] palette colors declared by the terminal, 1 without
    #   colors (+ncdirect_palette_size+)
    # @raise [ClosedError] if the context is closed
    def palette_size = Guard.run { FFI.ncdirect_palette_size(to_ptr) }

    # --- styles ---

    # @return [Array<Symbol>] styles that the terminal can show together with
    #   the colors (+ncdirect_supported_styles+)
    # @raise [ClosedError] if the context is closed
    def supported_styles = Guard.run { Util.styles_symbols(FFI.ncdirect_supported_styles(to_ptr)) }

    # @return [Array<Symbol>] active styles set with {#styles=}, {#on_styles}
    #   and {#off_styles} (+ncdirect_styles+)
    # @raise [ClosedError] if the context is closed
    def styles = Guard.run { Util.styles_symbols(FFI.ncdirect_styles(to_ptr)) }

    # Sets exactly these styles (+ncdirect_set_styles+). The colors do not
    # change.
    #
    # @param styles [Symbol, Array<Symbol>, Integer] :bold, :italic, :underline,
    #   :undercurl, :struck, or an NCSTYLE_* mask; [] or 0 = none
    # @raise [ArgumentError] if a style is not valid or the terminal does not
    #   support it ({#supported_styles})
    # @raise [TypeError] if styles is not a Symbol, Array or Integer
    # @raise [DirectError] if the write fails
    # @raise [ClosedError] if the context is closed
    def styles=(styles)
      Guard.run do
        ptr = to_ptr
        mask = supported_styles!(ptr, styles)
        Util.check!(FFI.ncdirect_set_styles(ptr, mask), DirectError, "ncdirect_set_styles")
      end
    end

    # Adds styles to the active ones (+ncdirect_on_styles+).
    #
    # @param styles [Array<Symbol, Array<Symbol>, Integer>] as in {#styles=}
    # @return [self]
    # @raise [ArgumentError] if a style is not valid or the terminal does not
    #   support it
    # @raise [TypeError] if a style is not a Symbol, Array or Integer
    # @raise [DirectError] if the write fails
    # @raise [ClosedError] if the context is closed
    def on_styles(*styles)
      Guard.run do
        ptr = to_ptr
        mask = supported_styles!(ptr, Util.styles_mask(styles))
        Util.check!(FFI.ncdirect_on_styles(ptr, mask), DirectError, "ncdirect_on_styles")
        self
      end
    end

    # Removes styles from the active ones (+ncdirect_off_styles+). It also
    # accepts styles that the terminal does not support.
    #
    # @param styles [Array<Symbol, Array<Symbol>, Integer>] as in {#styles=}
    # @return [self]
    # @raise [ArgumentError] if a style is not valid
    # @raise [TypeError] if a style is not a Symbol, Array or Integer
    # @raise [DirectError] if the write fails
    # @raise [ClosedError] if the context is closed
    def off_styles(*styles)
      Guard.run do
        mask = Util.styles_mask(styles)
        Util.check!(FFI.ncdirect_off_styles(to_ptr, mask), DirectError, "ncdirect_off_styles")
        self
      end
    end

    # --- output ---

    # Writes text with the colors of channels (+ncdirect_putstr+). The text
    # stays in the buffer until you call {#flush}; a text longer than
    # {LONG_WRITE} bytes can reach the terminal at once, with the buffer flushed
    # first, without the GVL (release_gvl: of {#initialize}).
    #
    # @param text [String] UTF-8 text (also several lines)
    # @param channels [Channels, Integer] foreground and background; 0 = default
    #   colors. The alpha is ignored
    # @return [self]
    # @raise [TypeError, ArgumentError] if text or channels is not valid
    # @raise [DirectError] if the write fails
    # @raise [ClosedError] if the context is closed
    def putstr(text, channels: 0)
      Guard.run do
        ptr = to_ptr
        s = Util.string!(text, "text")
        write_text(ptr, Args.channels(channels, "channels"), s)
        self
      end
    end

    # Writes the first EGC (perceived character, also of several codepoints) of
    # text with the colors of channels (+ncdirect_putegc+); the rest of text is
    # ignored.
    #
    # 3.0.18 bug, worked around: after a ZWJ (U+200D), a Prepend character (such
    # as U+0600) or a leading Hangul jamo (U+1100-115F, U+A960-A97C) the C
    # function joins the rest of the text to the same EGC and writes it; if the
    # first grapheme cluster has one of these characters, the wrapper passes
    # only that cluster to the C function. The first EGC of the C function can
    # go past that cluster, and if it reaches a ZWJ the wrapper passes the text
    # up to the cluster with the ZWJ.
    #
    # @param text [String] UTF-8 text; "" writes nothing
    # @param channels [Channels, Integer] as in {#putstr}
    # @return [Array(Integer, Integer)] [columns, bytes] of the EGC written
    #   (newline and tab count as one column)
    # @raise [TypeError, ArgumentError] if text or channels is not valid, or if
    #   text starts with a control character
    # @raise [DirectError] if the write fails
    # @raise [ClosedError] if the context is closed
    def putegc(text, channels: 0)
      Guard.run do
        ptr = to_ptr
        s = Util.string!(text, "text")
        # not Util.joined_segments, which splits the whole text: a loop on the rest of a text would do it at each call
        first = s[/\A\X/]
        if first&.match?(Util::JOINS_REST)
          s = first
        elsif s.match?(REACHABLE_ZWJ)
          s = s.each_grapheme_cluster.slice_after { |g| g.include?("\u200D") }.first.join
        end
        chans = Args.channels(channels, "channels")
        sbytes = ::FFI::MemoryPointer.new(:int)
        sbytes.write_int(-1)
        cols = FFI.ncdirect_putegc(ptr, chans, s, sbytes)
        if cols.negative?
          # the C function writes sbytes only after it has recognized the EGC
          if sbytes.read_int.negative?
            raise ArgumentError, "text = #{s.inspect} starts with a control character (or one that is not valid in the locale)"
          end

          raise DirectError, "ncdirect_putegc failed (#{cols})"
        end
        [cols, sbytes.read_int]
      end
    end

    # Writes text on row y, aligned to the width of the terminal. It replaces
    # +ncdirect_printf_aligned+, which in 3.0.18 writes the text to stdout
    # instead of the output and adds a "\n" (direct.c:818): the wrapper computes
    # the column like +ncdirect_align+, moves the cursor and calls
    # +ncdirect_putstr+. It does not go to a new line. A text longer than
    # {LONG_WRITE} bytes can be written without the GVL, as in {#putstr}; the
    # cursor movement before it stays a C call, with the limit about signals
    # described in output: of {#initialize}.
    #
    # It measures text with {Notcurses.strwidth}, which works around the 3.0.18
    # bug with the ZWJ (U+200D) and the Prepend characters: +ncstrwidth+ would
    # count 0 columns for all the text after one of them.
    #
    # @param text [String] UTF-8 text without control characters (except newline
    #   and tab, counted as one column)
    # @param y [Integer, nil] row, 0..INT_MAX; nil = the row of the cursor
    # @param align [Symbol] :left, :center or :right
    # @param channels [Channels, Integer] as in {#putstr}
    # @return [Integer] columns taken by text ({Notcurses.strwidth})
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [DirectError] if the cursor movement or the write fails
    # @raise [ClosedError] if the context is closed
    def print_aligned(text, y: nil, align: :left, channels: 0)
      Guard.run do
        ptr = to_ptr
        s = Util.string!(text, "text")
        # NilClass === and not nil?: with a nil? that lies, y would reach the C code without a check (ICH-780)
        row = (NilClass === y) ? -1 : Util.nonneg_int!(y, "y")
        a = Args.align(align)
        chans = Args.channels(channels, "channels")
        width = begin
          Notcurses.strwidth(s)
        rescue ArgumentError
          raise ArgumentError, "text = #{s.inspect} contains control characters"
        end

        x = (a == FFI::NCALIGN_LEFT) ? 0 : aligned_x(a, width, dims[1])
        Util.check!(FFI.ncdirect_cursor_move_yx(ptr, row, x), DirectError, "ncdirect_cursor_move_yx")
        write_text(ptr, chans, s)
        width
      end
    end

    # Flushes the buffer of the output (+ncdirect_flush+).
    #
    # @return [self]
    # @raise [DirectError] if fflush fails: with glibc the text in the buffer is
    #   lost, and the text written later arrives when the output works again
    # @raise [ClosedError] if the context is closed
    def flush
      Guard.run do
        Util.check!(FFI.ncdirect_flush(to_ptr), DirectError, "ncdirect_flush")
        self
      end
    end

    # --- screen ---

    # Size of the terminal (+ncdirect_dim_y+, +ncdirect_dim_x+), read again at
    # each call. Without a controlling terminal it is always 24x80.
    #
    # @return [Array(Integer, Integer)] [rows, columns]
    # @raise [DirectError] if the C code cannot read the size
    # @raise [ClosedError] if the context is closed
    def dims
      Guard.run do
        ptr = to_ptr
        rows = FFI.ncdirect_dim_y(ptr)
        cols = FFI.ncdirect_dim_x(ptr)
        raise DirectError, "ncdirect_dim_y/ncdirect_dim_x failed (0)" if rows.zero? || cols.zero?

        [rows, cols]
      end
    end

    # Clears the screen and moves the cursor to the top left (+ncdirect_clear+).
    #
    # @return [self]
    # @raise [DirectError] if the terminal cannot clear the screen or the write
    #   fails
    # @raise [ClosedError] if the context is closed
    def clear
      Guard.run do
        Util.check!(FFI.ncdirect_clear(to_ptr), DirectError, "ncdirect_clear")
        self
      end
    end

    # --- cursor ---

    # Moves the cursor (+ncdirect_cursor_move_yx+). A nil axis stays where it
    # is; with both nil nothing happens.
    #
    # 3.0.18 bug (direct.c:233, inverted condition): to keep the column (x: nil)
    # the C code reads the position from the terminal, so {#can_get_cursor?} is
    # required (without it, the wrapper raises instead of going to column 0 like
    # the C code) and the call waits for the reply of the terminal (without a
    # timeout, with the GVL released). With y: nil on a terminal without +hpa+
    # and without a tty the C code goes to row 0.
    #
    # @param y [Integer, nil] row, 0..INT_MAX
    # @param x [Integer, nil] column, 0..INT_MAX
    # @return [self]
    # @raise [TypeError, ArgumentError] if y or x is not an integer >= 0
    # @raise [DirectError] if x is nil and the terminal does not report the
    #   cursor, or if the movement fails
    # @raise [ClosedError] if the context is closed
    def move_cursor(y: nil, x: nil)
      Guard.run do
        ptr = to_ptr
        # NilClass === and not nil?: with a nil? that lies, y or x would reach the C code without a check (ICH-780)
        row = (NilClass === y) ? -1 : Util.nonneg_int!(y, "y")
        col = (NilClass === x) ? -1 : Util.nonneg_int!(x, "x")
        return self if row == -1 && col == -1
        if col == -1 && !FFI.ncdirect_canget_cursor(ptr)
          raise DirectError, "move_cursor(x: nil): without a terminal that reports the cursor position the column cannot be kept"
        end

        Util.check!(FFI.ncdirect_cursor_move_yx(ptr, row, col), DirectError, "ncdirect_cursor_move_yx")
        self
      end
    end

    # Makes the cursor visible (+ncdirect_cursor_enable+). {#close} makes it
    # visible in any case.
    #
    # @return [self]
    # @raise [DirectError] if the terminal does not allow it
    # @raise [ClosedError] if the context is closed
    def cursor_enable
      Guard.run do
        Util.check!(FFI.ncdirect_cursor_enable(to_ptr), DirectError, "ncdirect_cursor_enable")
        self
      end
    end

    # Hides the cursor (+ncdirect_cursor_disable+).
    #
    # @return [self]
    # @raise [DirectError] if the terminal does not allow it
    # @raise [ClosedError] if the context is closed
    def cursor_disable
      Guard.run do
        Util.check!(FFI.ncdirect_cursor_disable(to_ptr), DirectError, "ncdirect_cursor_disable")
        self
      end
    end

    # Moves the cursor up, stopping at the edge (+ncdirect_cursor_up+).
    #
    # @param count [Integer] rows, 0..INT_MAX
    # @return [self]
    # @raise [TypeError, ArgumentError] if count is not an integer >= 0
    # @raise [DirectError] if the terminal does not allow it
    # @raise [ClosedError] if the context is closed
    def cursor_up(count: 1)
      Guard.run do
        Util.nonneg_int!(count, "count")
        Util.check!(FFI.ncdirect_cursor_up(to_ptr, count), DirectError, "ncdirect_cursor_up")
        self
      end
    end

    # Moves the cursor down (+ncdirect_cursor_down+): it emits count vertical
    # tabs, so on the last row the screen scrolls and the column stays.
    #
    # @param count [Integer] rows, 0..INT_MAX
    # @return [self]
    # @raise [TypeError, ArgumentError] if count is not an integer >= 0
    # @raise [DirectError] if the write fails
    # @raise [ClosedError] if the context is closed
    def cursor_down(count: 1)
      Guard.run do
        Util.nonneg_int!(count, "count")
        Util.check!(FFI.ncdirect_cursor_down(to_ptr, count), DirectError, "ncdirect_cursor_down")
        self
      end
    end

    # Moves the cursor left (+ncdirect_cursor_left+).
    #
    # @param count [Integer] columns, 0..INT_MAX
    # @return [self]
    # @raise [TypeError, ArgumentError] if count is not an integer >= 0
    # @raise [DirectError] if the terminal does not allow it
    # @raise [ClosedError] if the context is closed
    def cursor_left(count: 1)
      Guard.run do
        Util.nonneg_int!(count, "count")
        Util.check!(FFI.ncdirect_cursor_left(to_ptr, count), DirectError, "ncdirect_cursor_left")
        self
      end
    end

    # Moves the cursor right (+ncdirect_cursor_right+).
    #
    # @param count [Integer] columns, 0..INT_MAX
    # @return [self]
    # @raise [TypeError, ArgumentError] if count is not an integer >= 0
    # @raise [DirectError] if the terminal does not allow it
    # @raise [ClosedError] if the context is closed
    def cursor_right(count: 1)
      Guard.run do
        Util.nonneg_int!(count, "count")
        Util.check!(FFI.ncdirect_cursor_right(to_ptr, count), DirectError, "ncdirect_cursor_right")
        self
      end
    end

    # Position of the cursor, read from the terminal (+ncdirect_cursor_yx+).
    #
    # It waits for the reply of the terminal to the query without a timeout,
    # with the GVL released (the other Ruby threads run, but they must not use
    # the context); an input that looks like the reply can distort the result.
    # Limit of notcurses 3.0.18: if the reply arrives split between two reads
    # (for example from a slow network) the call never returns.
    #
    # @return [Array(Integer, Integer)] [y, x] starting from 0
    # @raise [DirectError] if the terminal does not report the cursor
    #   ({#can_get_cursor?} is false: the wrapper does not call the C code) or
    #   the read fails
    # @raise [ClosedError] if the context is closed
    def cursor_yx
      Guard.run do
        ptr = to_ptr
        unless FFI.ncdirect_canget_cursor(ptr)
          raise DirectError, "cursor_yx: the terminal does not report the cursor position"
        end

        y = ::FFI::MemoryPointer.new(:uint)
        x = ::FFI::MemoryPointer.new(:uint)
        Util.check!(FFI.ncdirect_cursor_yx(ptr, y, x), DirectError, "ncdirect_cursor_yx")
        [y.read_uint, x.read_uint]
      end
    end

    # Saves the position of the cursor in the terminal (+ncdirect_cursor_push+).
    # The depth of the stack depends on the terminal (xterm: a single slot).
    #
    # @return [self]
    # @raise [DirectError] if the terminal does not allow it
    # @raise [ClosedError] if the context is closed
    def cursor_push
      Guard.run do
        Util.check!(FFI.ncdirect_cursor_push(to_ptr), DirectError, "ncdirect_cursor_push")
        self
      end
    end

    # Restores the position saved with {#cursor_push} (+ncdirect_cursor_pop+).
    #
    # @return [self]
    # @raise [DirectError] if the terminal does not allow it
    # @raise [ClosedError] if the context is closed
    def cursor_pop
      Guard.run do
        Util.check!(FFI.ncdirect_cursor_pop(to_ptr), DirectError, "ncdirect_cursor_pop")
        self
      end
    end

    # --- lines and boxes ---

    # Horizontal line from the cursor, with the colors interpolated from the
    # value of channels to the value of to (+ncdirect_hline_interp+). The C
    # function does not check the edge of the screen: at the end of the row the
    # terminal wraps. The last character does not fully reach to; when one side
    # is default and the other is not, the default side counts as black.
    #
    # @param egc [String] a single character, one column wide
    # @param len [Integer] characters, 1..{MAX_LINE}
    # @param channels [Channels, Integer] colors of the first character (RGB or
    #   default, not palette)
    # @param to [Channels, Integer] colors to interpolate towards
    # @return [self]
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [DirectError] if the write fails
    # @raise [ClosedError] if the context is closed
    def hline(egc, len, channels: 0, to: channels)
      Guard.run do
        ptr = to_ptr
        s = Args.line_egc(egc)
        Util.integer!(len, "len", 1..MAX_LINE)
        c1 = Args.line_channels(channels, "channels")
        c2 = Args.line_channels(to, "to")
        Util.check!(FFI.ncdirect_hline_interp(ptr, s, len, c1, c2), DirectError, "ncdirect_hline_interp")
        self
      end
    end

    # Vertical line from the cursor downwards, with the colors interpolated from
    # the value of channels to the value of to (+ncdirect_vline_interp+). The
    # screen scrolls if needed. The interpolation uses integer steps: with small
    # differences or long lines the color does not change.
    #
    # @param egc [String] a single character, one column wide
    # @param len [Integer] characters, 1..{MAX_LINE}
    # @param channels [Channels, Integer] as in {#hline}
    # @param to [Channels, Integer] as in {#hline}
    # @return [self]
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [DirectError] if the write or a cursor movement fails
    # @raise [ClosedError] if the context is closed
    def vline(egc, len, channels: 0, to: channels)
      Guard.run do
        ptr = to_ptr
        s = Args.line_egc(egc)
        Util.integer!(len, "len", 1..MAX_LINE)
        c1 = Args.line_channels(channels, "channels")
        c2 = Args.line_channels(to, "to")
        Util.check!(FFI.ncdirect_vline_interp(ptr, s, len, c1, c2), DirectError, "ncdirect_vline_interp")
        self
      end
    end

    # Box of rows x cols cells with the top left corner on the cursor
    # (+ncdirect_light_box+, +ncdirect_heavy_box+, +ncdirect_rounded_box+,
    # +ncdirect_double_box+, +ncdirect_ascii_box+, +ncdirect_box+). At the end
    # the cursor is after the bottom right corner. The sides always interpolate
    # between the colors of the corners (the C code ignores NCBOXGRAD_*); the C
    # code does not check the edge of the screen.
    #
    # @param rows [Integer] rows, 2..{MAX_LINE}
    # @param cols [Integer] columns, 2..{MAX_LINE}
    # @param set [Symbol, String] :light, :heavy, :rounded, :double, :ascii, or
    #   6 characters, each one column wide: top left corner, top right corner,
    #   bottom left corner, bottom right corner, horizontal side, vertical side
    # @param ul [Channels, Integer] colors of the top left corner (RGB or
    #   default, not palette)
    # @param ur [Channels, Integer] top right corner
    # @param ll [Channels, Integer] bottom left corner
    # @param lr [Channels, Integer] bottom right corner
    # @param hide [Symbol, Array<Symbol>] sides that are not drawn: :top,
    #   :right, :bottom, :left
    # @param corners [Integer] number of drawn adjacent sides needed to draw a
    #   corner: 0 = always, 1, 2, 3 = never
    # @return [self]
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [DirectError] if the write fails (for example characters that
    #   cannot be represented in the locale); the output stays partial
    # @raise [ClosedError] if the context is closed
    def box(rows, cols, set: :light, ul: 0, ur: ul, ll: ul, lr: ul, hide: [], corners: 0)
      Guard.run do
        ptr = to_ptr
        Util.integer!(rows, "rows", 2..MAX_LINE)
        Util.integer!(cols, "cols", 2..MAX_LINE)
        corner = [ul, ur, ll, lr].zip(%w[ul ur ll lr]).map { |v, name| Args.line_channels(v, name) }
        # copy made by the core before reduce: Array(hide) would call to_ary/to_a of a user object (ICH-789)
        ctlword = Util.list(hide).reduce(0) { |m, edge| m | Util.enum_value(BOX_EDGES, edge, "hide") } |
          (Util.integer!(corners, "corners", 0..3) << FFI::NCBOXCORNER_SHIFT)
        rc = case set
        when :light then FFI.ncdirect_light_box(ptr, *corner, rows, cols, ctlword)
        when :heavy then FFI.ncdirect_heavy_box(ptr, *corner, rows, cols, ctlword)
        when :rounded then FFI.ncdirect_rounded_box(ptr, *corner, rows, cols, ctlword)
        when :double then FFI.ncdirect_double_box(ptr, *corner, rows, cols, ctlword)
        when :ascii then FFI.ncdirect_ascii_box(ptr, *corner, rows, cols, ctlword)
        when String then FFI.ncdirect_box(ptr, *corner, box_chars(set), rows, cols, ctlword)
        else
          raise ArgumentError, "set = #{Util.shown(set)} is not valid: use one of " \
                               "#{BOX_STYLES.map(&:inspect).join(", ")} or 6 characters"
        end
        Util.check!(rc, DirectError, "ncdirect_box")
        self
      end
    end

    # --- input ---

    # Reads an input event (+ncdirect_get_nblock+).
    #
    # The wait does not happen inside the C code: the wrapper waits with
    # +IO#wait_readable+, which releases the GVL, on the descriptor of
    # +ncdirect_inputready_fd+.
    #
    # @param timeout [Numeric, nil] maximum wait in seconds, 0..2147483647 (2^31 -
    #   1, about 68 years); nil = no limit; 0 = no wait
    # @return [Input, nil] the event, or nil if the timeout expires. At the end
    #   of the input (stdin closed, or Ctrl+D read by {#readline}) it returns an
    #   event with id {Key::EOF}, then the same event at each call
    # @raise [InputError] if the context discards the input (drain_input: true)
    # @raise [TypeError, ArgumentError] if timeout is not a number in
    #   0..2147483647
    # @raise [ClosedError] if the context is closed, also during the wait
    def get(timeout: nil)
      to_ptr
      timeout = Util.float!(timeout, "timeout", Util::TIMEOUT) unless NilClass === timeout
      raise InputError, "ncdirect_get: the input is discarded (drain_input: true)" if @drain_input
      return @eof_input if @eof_input

      # the guard covers the C read, not the wait: a close during the wait stops the context at once
      wait_input(timeout) do
        Guard.run do
          ni = FFI::NcInput.new
          id = FFI.ncdirect_get_nblock(to_ptr, ni)
          # (uint32_t)-1 without drain: EOF already consumed by the C code (by readline, or a second time)
          if id == 0xffff_ffff
            ni = FFI::NcInput.new
            ni[:id] = FFI::NCKEY_EOF
            id = FFI::NCKEY_EOF
          end
          next nil if id.zero?

          input = Input.new(ni)
          @eof_input = input if id == FFI::NCKEY_EOF
          input
        end
      end
    end

    # Descriptor that becomes readable when there is input
    # (+ncdirect_inputready_fd+). Do not close it: it belongs to notcurses, and
    # {#close} closes it.
    #
    # @return [Integer]
    # @raise [InputError] if the descriptor is not available
    # @raise [ClosedError] if the context is closed
    def inputready_fd
      Guard.run do
        Util.check!(FFI.ncdirect_inputready_fd(to_ptr), InputError, "ncdirect_inputready_fd")
      end
    end

    # Reads a line after it has written prompt, with minimal editing
    # (+ncdirect_readline+): Backspace deletes the last character, arrows,
    # Ctrl+A, Ctrl+E.
    #
    # It needs a terminal that reports the cursor ({#can_get_cursor?}). It waits
    # without a timeout until Enter or Ctrl+D, with the GVL released: the other
    # Ruby threads run (but they must not use the context), the signals are
    # served on return.
    #
    # @param prompt [String] text to write before the line
    # @return [String, nil] the line without the newline; nil at the end of the
    #   input (Ctrl+D or stdin closed without text) or if the read fails
    # @raise [InputError] if the context discards the input (drain_input: true)
    # @raise [DirectError] if the terminal does not report the cursor (the
    #   wrapper does not call the C code)
    # @raise [TypeError, ArgumentError] if prompt is not a valid String
    # @raise [ClosedError] if the context is closed
    def readline(prompt: "")
      Guard.run do
        ptr = to_ptr
        text = Util.string!(prompt, "prompt")
        raise InputError, "ncdirect_readline: the input is discarded (drain_input: true)" if @drain_input
        return nil if @eof_input
        unless FFI.ncdirect_canget_cursor(ptr)
          raise DirectError, "readline: the terminal does not report the cursor position"
        end

        Util.take_string(FFI.ncdirect_readline(ptr, text))
      end
    end

    # --- images ---

    # Loads, scales and draws an image from the position of the cursor
    # (+ncdirect_render_image+). The output scrolls if needed; each row ends
    # with a newline and the colors go back to the previous ones. With the
    # :pixel blitter, or with align :center/:right on a terminal without hpa,
    # the C code asks the terminal for the position of the cursor and waits for
    # it without the GVL.
    #
    # @param path [String] image file (any ffmpeg format)
    # @param align [Symbol] :left, :center or :right relative to the terminal
    # @param blitter [Symbol, Integer] :default, :ascii, :half, :quad, :sextant,
    #   :octant, :braille, :pixel (degrades if not available)
    # @param scale [Symbol, Integer] :scale, :stretch, :none, :scale_hires,
    #   :none_hires
    # @return [self]
    # @raise [DirectError] if the file cannot be opened or decoded, if the
    #   context has no multimedia (core: true), if the image is smaller than a
    #   cell or if the write fails
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if the context is closed
    def render_image(path, align: :left, blitter: :default, scale: :scale)
      Guard.run do
        ptr = to_ptr
        file = Args.path(path)
        rc = FFI.ncdirect_render_image(ptr, file, Args.align(align), Args.blitter(blitter), Util.scale_value(scale))
        Util.check!(rc, DirectError, "ncdirect_render_image(#{file.inspect})")
        self
      end
    end

    # Loads and scales an image without drawing it (+ncdirect_render_frame+):
    # {Frame#raster} draws it. The C call opens and reads the file without the
    # GVL: the other Ruby threads run, but they must not use the same context
    # until the call returns. A {#close} during the call (from another thread or
    # from the at_exit hook) defers the stop until the call returns: the
    # returned frame is already closed. An asynchronous exception (Ctrl-C,
    # Thread#raise, Timeout) wakes the C call and arrives on its return:
    # render_frame abandons the frame, if one was created, like {Frame#close}
    # (the C memory stays allocated: in 3.0.18 there is no safe free).
    #
    # @param path [String] image file
    # @param blitter [Symbol, Integer] as in {#render_image}
    # @param scale [Symbol, Integer] as in {#render_image}
    # @param max_rows [Integer] maximum rows, 0..INT_MAX; 0 = the terminal. The
    #   C code ignores it if it exceeds the height of the image in pixels of the
    #   blitter
    # @param max_cols [Integer] maximum columns (like max_rows)
    # @return [Frame]
    # @raise [DirectError] if the file cannot be opened or decoded, if the
    #   context has no multimedia or if the image is smaller than a cell
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if the context is closed
    def render_frame(path, blitter: :default, scale: :scale, max_rows: 0, max_cols: 0)
      Guard.run do
        ptr = to_ptr
        file = Args.path(path)
        b = Args.blitter(blitter)
        s = Util.scale_value(scale)
        Util.nonneg_int!(max_rows, "max_rows")
        Util.nonneg_int!(max_cols, "max_cols")
        Util.create_resource do
          v = FFI.ncdirect_render_frame(ptr, file, b, s, max_rows, max_cols)
          raise DirectError, "ncdirect_render_frame(#{file.inspect}) returned NULL" if v.null?

          Frame.new(v, self)
        end
      end
    end

    # Loads an image or a video to render more than once
    # (+ncdirectf_from_file+). The C call opens and reads the file without the
    # GVL: the other Ruby threads run, but they must not use the same context
    # until the call returns. An asynchronous exception (Ctrl-C, Thread#raise,
    # Timeout) wakes the C call (for example the opening of a FIFO without a
    # writer) and arrives on its return: before it raises the exception,
    # load_image frees the image, if one was created, which closes the file.
    # Limit: on Ruby 3.1, 3.2 and 3.3 the Interrupt of a signal (Ctrl-C) cannot
    # be deferred, and the image created by the C code can stay allocated, with
    # the file open, until the end of the process. On every version, an
    # exception that arrives exactly when load_image returns, after the image
    # has been handed over, leaves the image allocated in the same way.
    #
    # @param path [String] image or video file
    # @return [Image] without a block; with a block, the value of the block (the
    #   image is closed at the end)
    # @raise [DirectError] if the file cannot be opened or decoded, or if the
    #   process has no multimedia
    # @raise [TypeError, ArgumentError] if path is not valid
    # @raise [ClosedError] if the context is closed
    def load_image(path, &block) = Util.create_resource(block) { Image.new(self, path) }

    # Draws all the frames of a video (or of an animated GIF) one over the
    # other, at the speed of the decode: to slow it down, wait in the block. It
    # reimplements +ncdirect_stream+, which in 3.0.18 ignores the return value
    # of the callback (direct.c:1588) and cannot be stopped: here a +break+ in
    # the block is enough. Before each frame the cursor goes up by the whole
    # height of the previous frame: with frames narrower than the terminal
    # +ncdirect_stream+ goes up by one row less, and each frame moves down by
    # one row. With the :pixel blitter the previous frames are not removed from
    # the terminal (the C code uses an internal function) and each frame waits
    # for the position of the cursor, like {Frame#raster}.
    #
    # With the :pixel blitter, on a terminal with pixel graphics
    # ({#can_pixel?}), stream makes room under the cursor before each frame: the
    # cursor goes down by as many rows as the frame has (the screen scrolls if
    # needed) and goes back up. In this way the frame starts at the row of the
    # cursor and does not end on the last row of the screen: one free row
    # remains below it, where the C code leaves the cursor, and each frame takes
    # the rows of the first one. Without this step a frame that does not fit
    # under the cursor would end on the last row (direct.c:442-448), the C code
    # would send a CUP to the row below the screen (direct.c:607-613) and the
    # row of the next frame would depend on the terminal: some terminals scroll
    # the screen after a bitmap on the last row (termdesc.h:165-166), others do
    # not, and the position of the cursor is the same in both cases.
    # {#render_image} and {Frame#raster} do not make room: there a frame that
    # does not fit under the cursor ends on the last row. The cost is a few
    # bytes per frame (one VT character per row and one CUU), without other
    # queries to the terminal. A frame as tall as the screen does not leave a
    # free row: the C code moves it to row 0 (direct.c:444), and on the
    # terminals that scroll after a bitmap on the last row the screen scrolls by
    # one row at each frame. 3.0.18 bug, not worked around: if the cursor is on
    # row 2 (the third one) the frame as tall as the screen starts at row 1,
    # because the C code asks for a scroll of one row with a newline after it
    # has already moved the cursor to row 0 (direct.c:452-455,
    # internal.h:1853-1862). Start the stream with the cursor at the start of
    # the row: with align :left the first frame starts at the column of the
    # cursor, the next ones at column 0.
    #
    # Frames of different heights (ICH-567): after a frame as tall as the
    # screen, each following frame starts at row 0 of the screen, even if it is
    # shorter and if the first frame had started at another row. The tall frame
    # leaves the cursor on the last row, stream goes back up by its height and
    # the cursor stops at the top: from then on the start row is 0. There is no
    # guarantee that the short frames go back to the rows of the first one: the
    # tall frame may have made the screen scroll, by an amount that depends on
    # the terminal and on the start row (even zero), and stream cannot know it,
    # because after a bitmap on the last row the position of the cursor is the
    # same on the terminals that scroll and on those that do not.
    #
    # Threads: the opening of the file and the decode of each frame happen
    # without the GVL, as in {#load_image}: the other Ruby threads run, but they
    # must not use the same context until the method returns. The block runs
    # outside the wrapper operations (ICH-541): a {#close} during the block
    # (from the block, from a +trap+ handler or from another thread) stops
    # notcurses at once, and the stream raises ClosedError before the next
    # frame. A close during the drawing or the decode of a frame (from a +trap+
    # handler, from another thread or from the at_exit hook) stops the stream
    # with ClosedError; the stop happens at the end of that step. An external
    # Enumerator left halfway (+to_enum(:stream, path)+) does not keep the stop
    # waiting, but the image opened by stream stays allocated until the
    # Enumerator resumes.
    #
    # @param path [String] video or image file
    # @param align [Symbol] :left, :center or :right
    # @param blitter [Symbol, Integer] as in {#render_image}
    # @param scale [Symbol, Integer] as in {#render_image}
    # @yieldparam index [Integer] index of the frame just drawn, from 0
    # @return [self] (with +break+, the value of break)
    # @raise [DirectError] if the file cannot be opened, if a frame cannot be
    #   rendered or decoded, if the write fails, or if with :pixel the cursor
    #   does not move to make room for the frame or does not go back up over the
    #   previous frame (the frame already created is not freed: see {Frame})
    # @raise [TypeError, ArgumentError] if an argument is not valid
    # @raise [ClosedError] if the context is closed
    def stream(path, align: :left, blitter: :default, scale: :scale)
      # the block runs outside the operations (ICH-541): a Fiber suspended in the block (an external Enumerator) does
      # not keep an operation in progress, and no pointer of the context is held across the yield
      bitmap = stream_bitmap?(align, blitter, scale)
      load_image(path) do |image|
        rows = index = 0
        more = true
        while more # not loop: it would swallow a StopIteration of the block
          rows = stream_frame(image, rows, bitmap, align, blitter, scale)
          yield index if block_given?
          index += 1
          more = stream_decode(image)
        end
      end
      flush
    end

    # --- capabilities ---

    # Capabilities of the terminal (+ncdirect_capabilities+), copied.
    # @return [Capabilities]
    # @raise [ClosedError] if the context is closed
    def capabilities = Guard.run { Capabilities.new(FFI.ncdirect_capabilities(to_ptr)) }

    # Name (and version, if known) of the detected terminal
    # (+ncdirect_detected_terminal+).
    # @return [String, nil] the bytes that are not valid UTF-8 (for example in
    #   the version sent by the terminal) become U+FFFD
    # @raise [ClosedError] if the context is closed
    def detected_terminal = Guard.run { Util.take_string(FFI.ncdirect_detected_terminal(to_ptr)) }

    # @return [Boolean] UTF-8 available (+ncdirect_canutf8+)
    # @raise [ClosedError] if the context is closed
    def can_utf8? = Guard.run { FFI.ncdirect_canutf8(to_ptr) }

    # @return [Boolean] 24-bit RGB colors (+ncdirect_cantruecolor+)
    # @raise [ClosedError] if the context is closed
    def can_truecolor? = Guard.run { FFI.ncdirect_cantruecolor(to_ptr) }

    # @return [Boolean] palette that can be changed (+ncdirect_canchangecolor+);
    #   in direct mode there is no API to change it
    # @raise [ClosedError] if the context is closed
    def can_change_color? = Guard.run { FFI.ncdirect_canchangecolor(to_ptr) }

    # @return [Boolean] fades possible (+ncdirect_canfade+)
    # @raise [ClosedError] if the context is closed
    def can_fade? = Guard.run { FFI.ncdirect_canfade(to_ptr) }

    # @return [Boolean] loading of images available (+ncdirect_canopen_images+):
    #   it depends on the process, not on the context
    # @raise [ClosedError] if the context is closed
    def can_open_images? = Guard.run { FFI.ncdirect_canopen_images(to_ptr) }

    # @return [Boolean] loading of videos available (+ncdirect_canopen_videos+)
    # @raise [ClosedError] if the context is closed
    def can_open_videos? = Guard.run { FFI.ncdirect_canopen_videos(to_ptr) }

    # @return [Boolean] half blocks available (+ncdirect_canhalfblock+: in
    #   3.0.18 it is equivalent to {#can_utf8?})
    # @raise [ClosedError] if the context is closed
    def can_halfblock? = Guard.run { FFI.ncdirect_canhalfblock(to_ptr) }

    # @return [Boolean] quadrants available (+ncdirect_canquadrant+)
    # @raise [ClosedError] if the context is closed
    def can_quadrant? = Guard.run { FFI.ncdirect_canquadrant(to_ptr) }

    # @return [Boolean] sextants available (+ncdirect_cansextant+)
    # @raise [ClosedError] if the context is closed
    def can_sextant? = Guard.run { FFI.ncdirect_cansextant(to_ptr) }

    # @return [Boolean] octants available (+ncdirect_canoctant+)
    # @raise [ClosedError] if the context is closed
    def can_octant? = Guard.run { FFI.ncdirect_canoctant(to_ptr) }

    # @return [Boolean] Braille available (+ncdirect_canbraille+)
    # @raise [ClosedError] if the context is closed
    def can_braille? = Guard.run { FFI.ncdirect_canbraille(to_ptr) }

    # @return [Boolean] pixel graphics available (+ncdirect_check_pixel_support+); false without a tty
    # @raise [ClosedError] if the context is closed
    def can_pixel? = Guard.run { FFI.ncdirect_check_pixel_support(to_ptr).positive? }

    # @return [Boolean] the terminal can report the position of the cursor: it
    #   takes a tty with the u7 capability (+ncdirect_canget_cursor+). It does
    #   not guarantee that the terminal really answers
    # @raise [ClosedError] if the context is closed
    def can_get_cursor? = Guard.run { FFI.ncdirect_canget_cursor(to_ptr) }

    # Image or video loaded in memory (+ncdirectf*+, that is, an +ncvisual+), to
    # render more than once with {#render}. It does not depend on the context
    # with which it was loaded: it stays valid even after {Direct#close}. Close
    # it with {#close} (or use the block of {Direct#load_image}): the GC does
    # not free it.
    class Image
      include Resource
      extend Resource::ClassMethods

      # Loads the file (+ncdirectf_from_file+). Usually, use
      # {Direct#load_image}. The C call opens and reads the file without the
      # GVL: the other Ruby threads run, but they must not use the same context
      # until the call returns. An asynchronous exception (Ctrl-C, Thread#raise,
      # Timeout) wakes the C call and arrives on its return: before it raises
      # the exception, new frees the image, if one was created, which closes the
      # file. Limit: on Ruby 3.1, 3.2 and 3.3 the Interrupt of a signal (Ctrl-C)
      # cannot be deferred, and the image created by the C code can stay
      # allocated, with the file open, until the end of the process. On every
      # version, an exception that arrives exactly when new returns leaves the
      # image allocated in the same way.
      #
      # @param direct [Direct] open context
      # @param path [String] image or video file
      # @raise [DirectError] if the file cannot be opened or decoded, or if the
      #   process has no multimedia
      # @raise [TypeError, ArgumentError] if an argument is not valid
      # @raise [ClosedError] if direct is closed
      def initialize(direct, path)
        Guard.run do
          dptr = Util.ptr_of(direct, Direct, "direct")
          file = Args.path(path)
          Util.create_resource do
            ptr = FFI.ncdirectf_from_file(dptr, file)
            if ptr.null?
              raise DirectError, "ncdirectf_from_file(#{file.inspect}) returned NULL (missing file, or one that cannot " \
                                 "be decoded? context without multimedia?)"
            end

            @ptr = ptr
            @closed = false
            @owner = nil
            self
          end
        end
      end

      # Frees the image (+ncdirectf_free+). Idempotent; the {Frame} objects
      # already rendered stay valid.
      # @return [nil]
      def close
        Guard.run do
          return nil if @closed

          @closed = true
          FFI.ncdirectf_free(@ptr)
          nil
        end
      end
      alias_method :free, :close

      # Scales the image for the terminal without drawing it
      # (+ncdirectf_render+): {Frame#raster} draws it. The image can still be
      # reused.
      #
      # @param direct [Direct] open context
      # @param blitter [Symbol, Integer] as in {Direct#render_image}
      # @param scale [Symbol, Integer] as in {Direct#render_image}
      # @return [Frame]
      # @raise [DirectError] if the render fails (for example an image smaller
      #   than a cell with scale: :none)
      # @raise [TypeError, ArgumentError] if an argument is not valid
      # @raise [ClosedError] if the image or direct is closed
      def render(direct, blitter: :default, scale: :scale)
        Guard.run do
          dptr = Util.ptr_of(direct, Direct, "direct")
          vopts = Args.visual_options(blitter, scale)
          v = FFI.ncdirectf_render(dptr, to_ptr, vopts)
          raise DirectError, "ncdirectf_render returned NULL" if v.null?

          Frame.new(v, direct)
        end
      end

      # Geometry of a render (+ncdirectf_geom+). Without a tty it uses
      # LINES/COLUMNS while the render uses 24x80: the reliable size is that of
      # {Frame#dims}.
      #
      # @param direct [Direct] open context
      # @param blitter [Symbol, Integer] as in {Direct#render_image}
      # @param scale [Symbol, Integer] as in {Direct#render_image}
      # @return [Visual::Geometry] the fields of +ncvgeom+, like
      #   {Visual#geometry}: pixy/pixx = pixels of the image, rcelly/rcellx =
      #   cells of the render, scaley/scalex = pixels per cell, blitter = the
      #   chosen blitter, ...
      # @raise [DirectError] if the blitter is not available
      # @raise [TypeError, ArgumentError] if an argument is not valid
      # @raise [ClosedError] if the image or direct is closed
      def geometry(direct, blitter: :default, scale: :scale)
        Guard.run do
          dptr = Util.ptr_of(direct, Direct, "direct")
          vopts = Args.visual_options(blitter, scale)
          g = FFI::NcVgeom.new
          Util.check!(FFI.ncdirectf_geom(dptr, to_ptr, vopts, g), DirectError, "ncdirectf_geom")
          Visual::Geometry.new(g)
        end
      end
    end

    # Image already scaled, ready to be drawn only once (+ncdirectv*+: a plane
    # without a pile). {Direct#render_frame} or {Image#render} creates it.
    #
    # It is freed only by drawing it with {#raster}: {#close} abandons it
    # without freeing it, and the same happens to the frames not drawn when the
    # context closes (ICH-222, will not be fixed). In 3.0.18 there is no safe
    # free: +ncdirect_raster_frame+ frees it with +free_plane+, which the
    # library does not export; +ncplane_destroy+ reads the notcurses context of
    # the plane, which an ncdirectv does not have, and crashes; +ncdirectf_free+
    # frees another structure (the {Image}). Freeing the internal fields of the
    # plane by hand would depend on the layout of the struct. To avoid memory
    # leaks, draw every frame that you create.
    class Frame
      include Resource

      # @param ptr [::FFI::Pointer] ncdirectv* returned by the C function
      # @param direct [Direct] context that will draw it
      # @api private
      def initialize(ptr, direct)
        @ptr = ptr
        @closed = false
        @owner = direct
      end

      # @return [Array(Integer, Integer)] [rows, columns] of the frame
      #   (+ncplane_dim_yx+)
      # @raise [ClosedError] if the frame has already been drawn or abandoned,
      #   or if the context is closed
      def dims
        Guard.run do
          rows = ::FFI::MemoryPointer.new(:uint)
          cols = ::FFI::MemoryPointer.new(:uint)
          FFI.ncplane_dim_yx(to_ptr, rows, cols)
          [rows.read_uint, cols.read_uint]
        end
      end

      # Draws the frame from the row of the cursor and frees it
      # (+ncdirect_raster_frame+). Each row ends with a newline; with :center
      # and :right a frame wider than the terminal starts at column 0. After the
      # call the frame is closed, even if the call fails. With the :pixel
      # blitter, or with align :center/:right on a terminal without hpa, the C
      # code asks the terminal for the position of the cursor and waits for it
      # without the GVL.
      #
      # @param align [Symbol] :left, :center or :right
      # @return [nil]
      # @raise [DirectError] if the write fails
      # @raise [ArgumentError] if align is not valid (the frame stays usable)
      # @raise [ClosedError] if the frame has already been drawn or abandoned,
      #   or if the context is closed
      def raster(align: :left)
        Guard.run do
          ptr = to_ptr
          dptr = Util.ptr_of(@owner, Direct, "direct")
          a = Args.align(align)
          @closed = true # the C code frees the plane on all paths: a second raster would be a double free
          Util.check!(FFI.ncdirect_raster_frame(dptr, ptr, a), DirectError, "ncdirect_raster_frame")
          nil
        end
      end

      # Abandons the frame without drawing it. The C memory stays allocated: in
      # 3.0.18 there is no safe free (see the description of the class).
      # Idempotent.
      # @return [nil]
      def close
        @closed = true
        nil
      end
    end

    private

    # Checks of {#stream} and choice of the bitmap.
    # @return [Boolean] true if the frames are bitmaps
    def stream_bitmap?(align, blitter, scale)
      Guard.run do
        ptr = to_ptr
        Args.align(align)
        vopts = Args.visual_options(blitter, scale)
        # the C code draws a bitmap with these two conditions (lookup_blitset, blit.c:1320-1328); without pixel graphics
        # :pixel degrades to a cell blitter, and the stream stays the one for cells
        vopts[:blitter] == FFI::NCBLIT_PIXEL && FFI.ncdirect_check_pixel_support(ptr).positive?
      end
    end

    # One frame of {#stream}: move back up over the previous frame (rows is its
    # number of rows), render and raster.
    # @return [Integer] rows of the frame
    def stream_frame(image, rows, bitmap, align, blitter, scale)
      Guard.run do
        # at each frame: a close that arrived during the block or the previous frame stops the stream here (ClosedError)
        ptr = to_ptr
        # the raster leaves the cursor below the frame (direct.c:558), not on the last row as ncdirect_stream assumes
        # (direct.c:1550-1559). With the cells the return value is ignored, as in the C code; with a bitmap a failed
        # move back up raises DirectError, like the movements below
        if rows.positive?
          bitmap ? cursor_up(count: rows) : FFI.ncdirect_cursor_up(ptr, rows)
        end
        frame = image.render(self, blitter: blitter, scale: scale)
        rows, = frame.dims
        # after a bitmap that ends on the last row the C code sends a CUP below the screen (direct.c:607-613): the
        # screen scrolls or not depending on the terminal, and the cursor is at the same point in both cases. So the
        # bitmap must not end there: the cursor goes down by as many rows as the frame has (VT: the screen scrolls if
        # needed, the column stays) and goes back up, and one free row remains below the frame. A frame as tall as the
        # screen has no free row: the C code moves it to row 0 (direct.c:444) and leaves the cursor on the last row; the
        # move back up in the code above then stops at row 0, where the next frames start (ICH-567). A failed movement
        # raises DirectError: the frame would start at another row
        if bitmap && rows < FFI.ncdirect_dim_y(ptr)
          cursor_down(count: rows)
          cursor_up(count: rows)
        end
        frame.raster(align: align)
        rows
      end
    end

    # Decodes the next frame of {#stream}. The image does not use the context
    # (ncdirectf_from_file is ncvisual_from_file, direct.c:1596-1598;
    # ffmpeg_decode reads only the data of the visual, ffmpeg.c:309-330); the
    # decode is inside an operation so that a close from the block or from
    # another thread stops the stream here, with ClosedError.
    # @return [Boolean] true if there is another frame
    def stream_decode(image)
      Guard.run do
        to_ptr
        rc = FFI.ncvisual_decode(image.to_ptr)
        Util.check!(rc, DirectError, "ncvisual_decode")
        rc.zero?
      end
    end

    # +ncdirect_stop+ writes its own reset to the stdout of libc even with
    # another output (direct.c:841): until unmute_stdout! fd 1 points to
    # /dev/null. The saved fd is in @muted_stdout, not in a local variable: an
    # asynchronous exception that arrives halfway does not leave stdout on
    # /dev/null, because unmute_stdout! runs in the ensure. With fd 1 closed
    # there is nothing to protect. Fd 1 is moved with dup2, not with IO#reopen:
    # on Ruby 3.1-3.4 reopen notifies the other threads stopped on fd 1, and
    # their operation raises IOError (ICH-630). A read-only fd 1 stays as it is:
    # the C code cannot write the reset to it, and close raises DirectError as
    # without the wrapper.
    def mute_stdout!
      stdout = IO.for_fd(1, autoclose: false)
      return if (stdout.fcntl(Fcntl::F_GETFL) & Fcntl::O_ACCMODE) == Fcntl::O_RDONLY
      begin
        $stdout.flush # the Ruby text not yet written goes to the real stdout
      rescue
        nil # $stdout can be a closed IO or an object without flush: the stop happens anyway
      end
      # also the text that C code has left in the buffer of the stdout of libc: the stop would flush it with fd 1
      # already on /dev/null (fflush in fbuf_finalize, fbuf.h:321; ICH-560). NULL: all the output streams, without the
      # stdout symbol, which has another name on macOS. Return value ignored, as above: the stop happens anyway
      FFI.fflush(nil)
      @muted_cloexec = stdout.close_on_exec?
      @muted_stdout = stdout.dup
      File.open(File::NULL, "w") { |null| Util.dup2!(null.fileno, 1) }
    rescue SystemCallError, IOError
      nil
    end

    # Puts back the fd 1 saved by mute_stdout!, if there is one.
    def unmute_stdout!
      Thread.handle_interrupt(Object => :never) do
        saved = @muted_stdout
        return unless saved

        Util.dup2!(saved.fileno, 1)
        IO.for_fd(1, autoclose: false).close_on_exec = @muted_cloexec # dup2 removes FD_CLOEXEC
        @muted_stdout = nil
        saved.close
      end
    end

    # Ruby state of a closed context: FILE* closed (if fclose), registry free.
    # @return [nil]
    def mark_closed!(fclose:)
      @closed = true
      @input_io = nil # the fd belongs to notcurses: ncdirect_stop closes it
      @out = nil # the fd belongs to the FILE*: the IO is not closed (output_io)
      FFI.fclose(@fp) if fclose
      @init_relay&.stop # stop, registry and close in this order: see Context#mark_closed!
      Notcurses.release_context(self)
      @init_relay&.close
      nil
    end

    # A Ruby IO on the fd of the output, for the long writes without the GVL ({#write_text}); nil if the fd is not found
    # or cannot be opened for writing: the writes stay on fputs. With a NULL FILE* the output is the stdout of libc (fd
    # 1). "wb": the bytes as they are, even with Encoding.default_internal set. The fd belongs to the FILE*: the IO does
    # not close it (autoclose: false) and is never closed, because before Ruby 4.0 the close of an IO notifies the
    # threads stopped on the same fd number (ICH-628).
    # @param fp [::FFI::Pointer] the FILE* of the output
    # @return [IO, nil]
    def output_io(fp)
      fd = fp.null? ? 1 : FFI.fileno(fp)
      return nil if fd.negative?

      io = IO.for_fd(fd, "wb", autoclose: false)
      io.sync = true
      io
    rescue SystemCallError
      nil
    end

    # Writes text with the colors chans, for {#putstr} and {#print_aligned}. Usually with +ncdirect_putstr+, that is,
    # fputs on the FILE* (direct.c:42-47, termdesc.h:258-266), which waits for the terminal while it holds the GVL. A
    # text longer than LONG_WRITE bytes, with the gate free ({Guard.exclusive}) and without other threads that compute,
    # is written without the GVL (ICH-612): +ncdirect_putstr+ with "" for the colors only (activate_channels,
    # direct.c:15-39; fputs of "" does not write), +ncdirect_flush+ to flush stdio (termdesc.h:285-296), then IO#write
    # on the fd, as fbuf_finalize does for the images (fbuf.h:317-329). Not a _nogvl twin of +ncdirect_putstr+: Ruby
    # wakes a thread without the GVL with a signal (Thread#raise, trap), the write returns with EINTR and fputs does not
    # repeat it, so part of the text is lost and the call fails; IO#write repeats it. The gate defers the asynchronous
    # exceptions to the end of the text; a SignalException (Ctrl-C) passes at once, otherwise the wait on a stopped
    # terminal could not be interrupted.
    # @param ptr [::FFI::Pointer] the context
    # @param chans [Integer] the channels
    # @param text [String] valid UTF-8 text
    # @return [nil]
    # @raise [DirectError] if the write fails
    def write_text(ptr, chans, text)
      out = @out
      release = out && @release_gvl && text.bytesize > LONG_WRITE && !Plane.computing_elsewhere?
      Guard.exclusive(release) do |free|
        # the return value is that of fputs (1 with glibc): only the sign counts
        next Util.check!(FFI.ncdirect_putstr(ptr, chans, text), DirectError, "ncdirect_putstr") unless free

        begin
          # Colors and flush run in the C code with the GVL and do not repeat the write after EINTR: on a terminal the
          # thread first waits in Ruby, without the GVL, until the output accepts data, so with the terminal stopped a
          # signal with a trap handler does not make them fail (review of PR #54). The stdio buffer of a tty is 1024
          # bytes, and a tty that accepts data accepts more than that; the window of a terminal that stops between the
          # wait and the flush remains. Only on a terminal: a pipe with the last slot half full does not report POLLOUT
          # but accepts the write, and the wait would stop forever a write that succeeds. On the other outputs, and with
          # a FILE* of the caller that has a larger buffer, the flush keeps the EINTR limit.
          Thread.handle_interrupt(SignalException => :immediate) { out.wait_writable } if out.tty?
          Util.check!(FFI.ncdirect_putstr(ptr, chans, ""), DirectError, "ncdirect_putstr")
          Util.check!(FFI.ncdirect_flush(ptr), DirectError, "ncdirect_flush")
          Thread.handle_interrupt(SignalException => :immediate) { out.write(text) }
        rescue SystemCallError, IOError => e
          raise DirectError, "writing to the output failed (#{e.class}: #{e.message})"
        end
      end
      nil
    end

    def check_output!(output)
      case output
      when NilClass, String then nil
      when ::FFI::Pointer
        raise ArgumentError, "output is a NULL pointer: use nil for stdout" if output.null?
      else raise TypeError, "output must be nil, String or ::FFI::Pointer (FILE*), not #{Util.class_name(output)}"
      end
    end

    # With output: nil it reopens the terminal of stdout (ICH-610, {Util.tty_reopen_path}); if it cannot be reopened,
    # NULL: the C code uses the stdout of libc. "ae": no O_TRUNC if fd 1 changes in the meantime, and O_CLOEXEC.
    # @return [Array(::FFI::Pointer, Boolean)] FILE* and true if close must close it
    def open_output(output)
      return [output, false] if ::FFI::Pointer === output

      if NilClass === output
        path = Util.tty_reopen_path(1)
        fp = path ? FFI.fopen(path, "ae") : ::FFI::Pointer::NULL
        return [fp, !fp.null?]
      end

      fp = FFI.fopen(Util.string!(output, "output"), "w")
      raise InitError, "fopen(#{Util.shown(output)}, \"w\") failed" if fp.null?

      [fp, true]
    end

    # +ncdirect_stop+ writes the reset to the stdout of libc (direct.c:838-841): fd 1 goes to /dev/null during the stop
    # when stdout is not the output. With output: nil and without the reopened terminal the output is stdout; with the
    # reopened terminal the reset is fine as long as fd 1 is a terminal, and after a $stdout.reopen to a file it would
    # end up in the file.
    # @param fp [::FFI::Pointer] the FILE* of the output
    # @param default_output [Boolean] true with output: nil
    def mute_stop?(fp, default_output)
      return false if fp.null?
      return true unless default_output

      !IO.for_fd(1, autoclose: false).tty?
    rescue SystemCallError, IOError
      false
    end

    def rgb8!(r, g, b)
      Util.uint8!(r, "r")
      Util.uint8!(g, "g")
      Util.uint8!(b, "b")
    end

    # Mask of the styles; it rejects those that the C code does not accept.
    def supported_styles!(ptr, styles)
      mask = Util.styles_value(styles)
      extra = mask & ~FFI.ncdirect_supported_styles(ptr)
      return mask if extra.zero?

      names = Util.styles_symbols(extra)
      names = format("0x%04x", extra) if names.empty?
      raise ArgumentError, "styles not supported by the terminal: #{names.inspect}"
    end

    # Column of ncdirect_align (direct.c:411-426): 0 if the text does not fit.
    def aligned_x(align, width, cols)
      return 0 if width > cols

      (align == FFI::NCALIGN_CENTER) ? (cols - width) / 2 : cols - width
    end

    # Six characters of a box as a wchar_t array (UL, UR, LL, LR, HL, VL).
    def box_chars(set)
      chars = Util.string!(set, "set").chars
      unless chars.size == 6 && chars.all? { |c| FFI.wcwidth(c.ord) == 1 }
        raise ArgumentError, "set = #{Util.shown(set)}: it must be 6 characters, each one column wide"
      end

      ::FFI::MemoryPointer.new(:int32, 6).put_array_of_int32(0, chars.map(&:ord))
    end

    # Repeats the block until it returns a value, waiting for the input outside
    # the C code (like Context#wait_input): each get that consumes an event
    # empties the readiness pipe, so it always tries again before it waits.
    # @param timeout [Float, nil] already validated
    def wait_input(timeout)
      deadline = timeout && (Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout)
      loop do
        result = yield
        return result unless result.nil?
        return nil if timeout&.zero?

        remaining = deadline && (deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC))
        return nil if remaining && remaining <= 0

        # the descriptor belongs to notcurses: autoclose false, ncdirect_stop closes it
        @input_io ||= IO.for_fd(inputready_fd, autoclose: false)
        @input_io.wait_readable(remaining)
      end
    rescue SystemCallError, IOError
      to_ptr # a close during the wait (trap handler) has closed the descriptor: ClosedError
      raise
    end
  end

  # Flushes the stdio buffer of the open {Direct} before each fork
  # (Process._fork, Ruby >= 3.1, runs in the process that forks): otherwise the
  # child inherits a copy of it, and libc writes the copy when the child exits
  # (duplicated text on the terminal). This also applies to a Direct inherited
  # from a previous fork (nested forks): the buffer is that of the current
  # process. Process.daemon and spawn do not go through Process._fork.
  # @api private
  module DirectForkFlush
    # @return [Integer] the value of Process._fork (0 in the child, the pid of
    #   the child in the parent)
    def _fork
      ctx = Notcurses.active_context
      # only fflush of libc, no notcurses state; the return value does not count: a failed fflush must not prevent the
      # fork. Another thread that writes with the Direct between the flush and the fork leaves text in the copied
      # buffer: like all of notcurses, Direct must be used from a single thread, including the fork.
      Guard.run { FFI.ncdirect_flush(ctx.to_ptr) } if ctx.is_a?(Direct) && !ctx.closed?
      super
    end
  end
  private_constant :DirectForkFlush
  Process.singleton_class.prepend(DirectForkFlush)
end
