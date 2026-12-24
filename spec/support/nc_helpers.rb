# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "notcurses"
require "open3"
require_relative "guard_audit"

# Helpers of the wrapper specs: contexts on /dev/null, never on a TTY. The specs
# must be run with stdin on /dev/null (the input thread of notcurses reads fd
# 0).
#
# Only one context (Context or Direct) per process: each group opens its own in
# before(:all) and closes it in after(:all), or uses the block of open_context.
module NcHelpers
  # Options of a test Context: output on /dev/null, fixed terminfo (with TERM
  # missing or "dumb" the init would fail), no banners, input discarded.
  CONTEXT_OPTIONS = {
    output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true
  }.freeze

  # Folder of the open descriptors of the process: /proc/self/fd on Linux,
  # /dev/fd on macOS, which does not have /proc.
  FD_DIR = File.directory?("/proc/self/fd") ? "/proc/self/fd" : "/dev/fd"

  # The timeout command of coreutils for the child processes: "timeout",
  # otherwise "gtimeout", the name with the g prefix of the Homebrew coreutils
  # (brew install coreutils; version 9.12 also installs "timeout", which macOS
  # does not have). Without either of them "timeout" stays, and the spec fails
  # with Errno::ENOENT.
  TIMEOUT = %w[timeout gtimeout].find do |cmd|
    ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? { |dir| File.executable?(File.join(dir, cmd)) }
  end || "timeout"

  # Debug allocator of glibc: with MALLOC_CHECK_=3 it terminates the process at
  # the first wrong free or on a corrupted heap.
  MALLOC_DEBUG = "/usr/lib/libc_malloc_debug.so.0"

  # Folders of the notcurses images, in order: the local clone of the sources,
  # which git ignores and which is missing in the CI and in the worktrees, then
  # the installed package (Linux, /usr/local, Homebrew).
  IMAGE_DIRS = [File.expand_path("../../notcurses/data", __dir__), "/usr/share/notcurses",
    "/usr/local/share/notcurses", "/opt/homebrew/share/notcurses"].freeze

  # Fake user integer (ICH-773): it claims to be an Integer with is_a? and
  # kind_of? and writes in calls each method that it receives, is_a? included.
  # The wrapper rejects it without calling any of them: ruby-ffi would call its
  # to_int in the conversion of the arguments, after the pointers have been
  # read.
  class FakeInteger
    # @return [Array<Symbol, Array(Symbol, Module)>] methods received, in order;
    #   is_a? with the class asked for
    attr_reader :calls

    def initialize(value = 1)
      @value = value
      @calls = []
    end

    def is_a?(klass) = seen([:is_a?, klass]) { klass == Integer || super }
    alias_method :kind_of?, :is_a?

    def to_int = seen(:to_int) { @value }
    def to_i = seen(:to_i) { @value }
    def coerce(other) = seen(:coerce) { [other, @value] }
    def <=>(other) = seen(:<=>) { @value <=> other }
    def ==(other) = seen(:==) { @value == other }
    def eql?(other) = seen(:eql?) { @value.eql?(other) }
    def hash = seen(:hash) { @value.hash }
    def >=(other) = seen(:>=) { @value >= other }
    def <(other) = seen(:<) { @value < other }
    def *(other) = seen(:*) { @value * other }
    def remainder(other) = seen(:remainder) { @value.remainder(other) }
    def zero? = seen(:zero?) { @value.zero? }
    def chr(encoding) = seen(:chr) { @value.chr(encoding) }

    private

    def seen(name)
      @calls << name
      yield
    end
  end

  # Hostile user object (ICH-780): it derives from BasicObject, writes in calls
  # each method of PROTOCOL that it receives and responds with answers (for
  # example nil?: true or is_a?: true); a method without an answer, or outside
  # PROTOCOL, gives NoMethodError. The block runs at each call, before the
  # answer: for example it closes the plane. The wrapper rejects the object
  # without calling any of its methods.
  class Hostile < BasicObject
    # Methods that the wrapper could ask of an argument: checks, conversions,
    # comparisons and the methods of Integer, String and Channels.
    PROTOCOL = %i[nil? is_a? kind_of? instance_of? respond_to? class inspect to_s to_str to_int to_i to_f to_ary
      to_sym coerce hash eql? <=> < <= > >= between? clamp zero? real? + - * & | value encoding bytesize].freeze

    # @return [Array<Symbol>] methods received, in order
    attr_reader :calls

    def initialize(answers = {}, &on_call)
      @answers = answers
      @on_call = on_call
      @calls = []
    end

    # one method per name, written as text: rule 8 forbids define_method and method_missing
    module_eval(PROTOCOL.map { |name| "def #{name}(*) = seen(#{name.inspect})\n" }.join)

    private

    def seen(name)
      @calls << name
      @on_call&.call(name)
      # with the receiver, as for a method that is really missing: Util.float! tells them apart this way (missing_on?)
      @answers.fetch(name) { ::Kernel.raise ::NoMethodError.new("Hostile non risponde a #{name}", name, receiver: self) }
    end
  end

  # User String (ICH-780): each public method of String writes its name in calls
  # before it runs. The wrapper uses a core copy of it without calling any of
  # its methods.
  class RecordingString < String
    # one method per name, written as text: rule 8 forbids define_method
    module_eval(String.public_instance_methods(false).map do |name|
      "def #{name}(...)\n  @calls << #{name.inspect}\n  super\nend\n"
    end.join)

    # @return [Array<Symbol>] methods received, in order
    attr_reader :calls

    def initialize(...)
      super
      @calls = []
    end
  end

  module_function

  # @param name [String] file name, for example "onedot.png"
  # @param dirs [Array<String>] folders in which to look for it, in order
  # @return [String] path of the image in the first folder that contains it
  # @raise [RuntimeError] if it is missing in all of them: with the path of a
  #   missing file, a spec that expects a DirectError for another reason would
  #   pass too
  def image_path(name, dirs: IMAGE_DIRS)
    dirs.map { |dir| File.join(dir, name) }.find { |path| File.file?(path) } ||
      raise("immagine #{name} assente in #{dirs.join(", ")}: installa le immagini di notcurses " \
        "(pacchetto notcurses su Arch, notcurses-data su Debian)")
  end

  # Runs script in a child Ruby process under {MALLOC_DEBUG}, with lib/ in the
  # load path and an empty stdin. The caller skips the example if {MALLOC_DEBUG}
  # is missing.
  #
  # @return [Array(Integer, String)] exit status and output (stdout and stderr)
  def heap_check(script, timeout: 30)
    env = {"TERM" => "xterm-256color", "LD_PRELOAD" => MALLOC_DEBUG, "MALLOC_CHECK_" => "3"}
    lib = File.expand_path("../../lib", __dir__)
    out, status = Open3.capture2e(env, TIMEOUT, "-k", "5", "-s", "KILL", timeout.to_s, RbConfig.ruby, "-I", lib, "-e",
      script, stdin_data: "")
    [status.exitstatus, out]
  end

  # Runs script in a child Ruby process, with lib/ in the load path and an empty
  # stdin, and kills it after timeout seconds: a crash or a hang does not stop
  # the suite. A descendant of the child (for example a grandchild created with
  # spawn) inherits the output pipe and holds it open as long as it lives
  # (ICH-593): at the timeout it dies with the child, and after the exit of the
  # child the output is awaited for at most grace seconds; then whoever still
  # holds the pipe dies (Linux only, see {pipe_holders}). The descendants are
  # found with ps and not with a process group: with spawn(pgroup: true)
  # Process.setsid fails with EPERM in the scripts that make a pty their
  # controlling terminal (ui_pty_spec.rb).
  #
  # @param env [Hash] environment variables of the child
  # @param grace [Numeric] seconds to wait for the output after the exit of the
  #   child
  # @return [Array(String, Process::Status, Boolean)] output, status, true if
  #   the child has timed out or if a descendant still holds the output open
  def run_child(script, timeout:, env: {}, grace: 5)
    lib = File.expand_path("../../lib", __dir__)
    reader, writer = IO.pipe
    pid = spawn(env, RbConfig.ruby, "-I", lib, "-e", script, in: File::NULL, out: writer, err: writer)
    writer.close
    output = "".b
    collector = Thread.new do # rubocop:disable ThreadSafety/NewThread -- reads the output of the child
      loop { output << reader.readpartial(65_536) }
    rescue IOError # also EOFError
      nil
    end
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    sleep 0.05 until (done = Process.wait2(pid, Process::WNOHANG)) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    timed_out = done.nil?
    if timed_out
      kill_tree(pid)
      done = Process.wait2(pid)
    end
    unless collector.join(grace)
      pipe_holders(reader).each do |holder|
        Process.kill(:KILL, holder)
      rescue Errno::ESRCH
        nil
      end
      collector.join(1) || collector.kill.join
      output << "\n[run_child: dopo #{grace} s un processo discendente tiene aperto l'output]\n"
      timed_out = true
    end
    [output.force_encoding(reader.external_encoding), done.last, timed_out]
  ensure
    reader&.close
  end

  # Pids of the other processes that hold the pipe of io open. An orphaned
  # descendant can no longer be found from its ppid, but it still holds the
  # pipe. Linux only (/proc); on macOS it returns [] and the orphan stays alive.
  def pipe_holders(io)
    pipe = File.readlink("/proc/self/fd/#{io.fileno}")
    holders = Dir.glob("/proc/[0-9]*/fd/*").filter_map do |fd|
      fd.split("/")[2].to_i if File.readlink(fd) == pipe
    rescue SystemCallError # process that has exited or of another user
      nil
    end
    holders.uniq - [Process.pid]
  rescue SystemCallError
    []
  end

  # Kills pid and all its descendants with SIGKILL, found with ps before the
  # first kill: after the death of its parent a child passes to init and can no
  # longer be found from its ppid.
  def kill_tree(pid)
    pairs = IO.popen(%w[ps -A -o pid= -o ppid=], &:read).lines.map { |line| line.split.map(&:to_i) }
    children = pairs.group_by(&:last).transform_values { |list| list.map(&:first) }
    tree = [pid]
    tree.each { |p| tree.concat(children.fetch(p, [])) }
    tree.each do |p|
      Process.kill(:KILL, p)
    rescue Errno::ESRCH
      nil
    end
  end

  # Number of open descriptors of the process, including the one with which Dir
  # reads {FD_DIR}.
  #
  # @return [Integer]
  def open_fd_count
    Dir.children(FD_DIR).size
  end

  # Opens a test Context. The options replace those of {CONTEXT_OPTIONS} (for
  # example drain_input: false to read the input, which from /dev/null is EOF at
  # once).
  #
  # @return [Notcurses::Context] without a block; with a block, the value of the
  #   block (the context is closed at the end)
  def open_context(**opts, &block)
    Notcurses::Context.open(**CONTEXT_OPTIONS, **opts, &block)
  end

  # --- difficult states for the "plane unchanged" specs (lesson of batch 8b) ---

  # An EGC of about 6 MB (base and 1.5 million U+1D167): three do not fit in the
  # 16 MiB of the egcpool of a plane (egcpool.h:36). The cost of a write grows
  # with the characters: a combining mark of 4 bytes fills the pool with half
  # the characters of U+0301 (ICH-805).
  #
  # @param base [String] base character, different for each EGC to compare
  # @return [String]
  def big_egc(base = "a") = "#{base}#{"\u{1D167}" * 1_500_000}"

  # Unfrozen copy of a Cell, with the same ivars: only allocate gives it,
  # because dup and clone freeze it.
  #
  # @param cell [Notcurses::Cell]
  # @return [Notcurses::Cell]
  def unfrozen_cell(cell)
    copy = Notcurses::Cell.allocate
    cell.instance_variables.each { |ivar| copy.instance_variable_set(ivar, cell.instance_variable_get(ivar)) }
    copy
  end

  # Fills the egcpool of plane with two EGCs of 6 MB, in column 0 of the rows
  # ys: after that, another EGC of 6 MB does not fit, unless it overwrites one
  # of these.
  #
  # @param plane [Notcurses::Plane] plane at least 1 column wide, with the rows
  #   ys
  # @param ys [Array<Integer>] rows to use
  # @return [void]
  def fill_egcpool(plane, ys: [0, 1])
    ys.each_with_index { |y, i| plane.putstr(big_egc((97 + i).chr), y: y, x: 0) }
  end

  # Puts row y in an "occupied" state: "X" in column 0, the wide glyph "漢" in
  # columns 2-3, styles and colors of the plane that are not the default ones
  # and the cursor at cursor. A write that fails on that row must leave it like
  # this: an empty row with the default colors hides the cells that the C code
  # clears or recolors before it fails (notcurses.c:1914-1953).
  #
  # @param plane [Notcurses::Plane] plane at least 4 columns wide
  # @param y [Integer] row
  # @param cursor [Array(Integer, Integer)] final position of the cursor
  # @return [void]
  def occupy_row(plane, y, cursor: [0, 1])
    plane.putstr("X", y: y, x: 0)
    plane.putstr("漢", y: y, x: 2)
    plane.channels = Notcurses::Channels.rgb(255, 0, 0, 0, 0, 0)
    plane.styles = :bold
    plane.move_cursor(*cursor)
  end

  # Like occupy_row, for a plane narrower than 4 columns: "X" in cell (0, 0),
  # styles and colors of the plane that are not the default ones and the cursor
  # on that cell, which a write from row 0 reaches first.
  #
  # @param plane [Notcurses::Plane]
  # @return [void]
  def occupy_cell(plane)
    plane.putstr("X", y: 0, x: 0)
    plane.channels = Notcurses::Channels.rgb(255, 0, 0, 0, 0, 0)
    plane.styles = :bold
    plane.move_cursor(0, 0)
  end

  # Snapshot of plane to compare before and after a write that must fail without
  # changing it: for each cell the EGC, styles, colors and width (Plane#at reads
  # also with the egcpool full), then the cursor, styles and colors of the
  # plane. A long EGC becomes start, bytes and hash, so a failure does not print
  # megabytes. The cells with the EGC in the egcpool are read with
  # {pooled_cell}: Plane#at on an EGC of 6 MB costs 150 ms (ICH-805).
  #
  # @param plane [Notcurses::Plane]
  # @return [Array]
  def plane_snapshot(plane)
    rows, cols = plane.dims
    cells = Array.new(rows) do |y|
      Array.new(cols) do |x|
        pooled_cell(plane, y, x) || begin
          cell = plane.at(y: y, x: x)
          [snapshot_egc(cell.egc), cell.styles, cell.channels.value, cell.width]
        end
      end
    end
    [cells, plane.cursor, plane.styles, plane.channels.value]
  end

  # @param egc [String]
  # @return [String] egc, or start, bytes and hash if it exceeds 32 bytes
  def snapshot_egc(egc)
    (egc.bytesize > 32) ? "#{egc[0, 3].inspect}... (#{egc.bytesize} byte, #{egc.hash})" : egc
  end

  # The cell (y, x) of {plane_snapshot} if its EGC is in the egcpool, read from
  # the framebuffer with the private fields. Plane#at copies that EGC into the
  # pool (half_at, ncplane_at_yx_cell) and changes the state from which the
  # tested write starts. The right half of a wide glyph gives the cell on its
  # left, like Plane#at. nil for every other cell, which Plane#at reads: EGC up
  # to 4 bytes, empty, orphaned right half in column 0 (ncplane_at_yx calls
  # itself again with x -1, the cursor, notcurses.c:247-249), plane with a
  # bitmap, private fields that cannot be read.
  #
  # @return [Array, nil]
  def pooled_cell(plane, y, x)
    ptr = plane.to_ptr
    st = plane.send(:internals, ptr)
    return if st.nil? || !st[:sprite].null?

    size = Notcurses::FFI::NcCell.size
    index = (((y + st[:logrow]) % st[:leny]) * st[:lenx]) + x # logical_to_virtual, internal.h:485-489
    cell = Notcurses::FFI::NcCell.new(st[:fb] + (index * size))
    return pooled_cell(plane, y, x - 1) if x.positive? && Notcurses::FFI.nccell_wide_right_p(cell)
    return unless cell[:gcluster] >> 24 == 1 # cell_extended_p, egcpool.h

    egc = Notcurses::FFI.nccell_extended_gcluster(ptr, cell).force_encoding(Encoding::UTF_8)
    [snapshot_egc(egc), Notcurses::Util.styles_symbols(cell[:stylemask]), cell[:channels], cell[:width]]
  end

  # Script for {heap_check}: opens a context, runs setup (Ruby code with nc and
  # the plane pl, 1x4) and then call, and raises Interrupt on return from the
  # first FFI::NcCell.new created inside the method target, that is, before the
  # method assigns it (ICH-745). The event is the c_return of initialize: on
  # Ruby 4.0 Class#new gives neither c_call nor c_return. Prints "interrupted"
  # if the exception reaches the caller, "not interrupted" if the cell is not
  # created in target.
  # @param target [String] name of the method, for example "half_at"
  # @return [String]
  def cell_interrupt_script(target, call, setup: "")
    <<~RUBY
      require 'notcurses'
      Process.setrlimit(:CORE, 0)
      Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                              drain_input: true) do |nc|
        pl = nc.stdplane.create_child(rows: 1, cols: 4)
        #{setup}
        fired = false
        trace = TracePoint.new(:c_return) do |tp|
          next if fired || tp.method_id != :initialize || !(Notcurses::FFI::NcCell === tp.self)
          next unless caller_locations.any? { |l| l.label == #{target.inspect} || l.label.end_with?(#{"##{target}".inspect}) }

          fired = true
          raise Interrupt
        end
        begin
          trace.enable { #{call} }
          puts 'non interrotto'
        rescue Interrupt
          puts 'interrotto'
        end
      end
    RUBY
  end

  # Runs the block in a new thread, stops it at the first return of the method
  # method_id (where Ruby delivers the asynchronous exceptions) and sends it
  # Thread#raise(error, 'interrupted'), then lets it go on.
  #
  # @param method_id [Symbol] method, for example :ncvisual_from_file
  # @param event [Symbol] :c_return for a C method, :return for a Ruby method
  # @param error [Class] class of the exception, for example Interrupt
  # @param filter [Proc, nil] receives the TracePoint of each return of
  #   method_id; the thread stops at the first one for which it returns a true
  #   value
  # @return [Array(Object, Array)] the value of the block (the message of the
  #   exception of class error, if the block raises it) and the value returned
  #   by the method (the address, for a ::FFI::Pointer)
  def raise_at_c_return(method_id, event: :c_return, error: RuntimeError, filter: nil)
    returned = []
    paused = Queue.new
    resume = Queue.new
    trace = TracePoint.new(event) do |tp|
      next unless tp.method_id == method_id && Thread.current[:raise_at_c_return] && returned.empty?
      next if filter && !filter.call(tp)

      value = tp.return_value
      returned << (value.is_a?(::FFI::Pointer) ? value.address : value)
      paused << true
      resume.pop
    end
    trace.enable
    # rubocop:disable ThreadSafety/NewThread -- the thread to interrupt
    thread = Thread.new do
      Thread.current[:raise_at_c_return] = true
      yield
    rescue error => e
      e.message
    ensure
      paused << false # the block has finished without going through the method: no infinite wait
    end
    # rubocop:enable ThreadSafety/NewThread
    if paused.pop
      thread.raise(error, "interrotto")
      resume << true
    end
    [thread.value, returned]
  ensure
    trace&.disable
  end

  # Runs the block while another thread is inside a wrapper operation
  # (Notcurses::Guard.run): the gate of the write without the GVL stays closed
  # (ICH-609).
  #
  # @return [Object] the value of the block
  def with_other_thread_inside
    entered = Queue.new
    release = Queue.new
    thread = Thread.new do # rubocop:disable ThreadSafety/NewThread -- the other thread inside the wrapper
      Notcurses::Guard.run do
        entered << true
        release.pop
      end
    end
    entered.pop
    yield
  ensure
    release << true
    thread&.join(5)
  end
end

# Group with a shared Context: @nc in before(:all), closed in after(:all). The
# examples must not close the context or leave open planes that other examples
# need.
RSpec.shared_context "con un contesto notcurses" do
  before(:all) { @nc = NcHelpers.open_context }
  after(:all) { @nc&.close }

  let(:nc) { @nc }
end
