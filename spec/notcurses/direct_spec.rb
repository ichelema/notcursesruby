# frozen_string_literal: true

require "fileutils"
require "pty"
require "rbconfig"
require "tmpdir"
require "timeout"
require_relative "../support/nc_helpers"

# Helpers of the Notcurses::Direct specs: contexts on /dev/null or on a
# temporary file (never a TTY), fixed terminfo, input discarded.
module DirectSpecHelpers
  OPTIONS = {output: "/dev/null", termtype: "xterm-256color", drain_input: true}.freeze
  LIB_DIR = File.expand_path("../../lib", __dir__)

  module_function

  # @return [Notcurses::Direct, Object] the context, or the value of the block
  def open_direct(**opts, &block) = Notcurses::Direct.open(**OPTIONS, **opts, &block)

  def data_file(name) = NcHelpers.image_path(name)

  # 1x1 GIF with two frames (white, then black): LZW codes written by hand.
  def write_two_frame_gif(path)
    frame = lambda do |lzw|
      "\x21\xF9\x04\x00\x0A\x00\x00\x00".b + "\x2C\x00\x00\x00\x00\x01\x00\x01\x00\x00".b +
        "\x02\x02".b + lzw + "\x00".b
    end
    gif = "GIF89a\x01\x00\x01\x00\x80\x00\x00".b + "\xFF\xFF\xFF\x00\x00\x00".b +
      frame.call("\x44\x01".b) + frame.call("\x4C\x01".b) + "\x3B".b
    File.binwrite(path, gif)
    path
  end

  # 1x3 GIF (1 column, 3 rows) with two frames (white, then black): LZW codes 4, idx, 6, 5.
  def write_tall_two_frame_gif(path)
    frame = lambda do |lzw|
      "\x21\xF9\x04\x00\x0A\x00\x00\x00".b + "\x2C\x00\x00\x00\x00\x01\x00\x03\x00\x00".b +
        "\x02\x02".b + lzw + "\x00".b
    end
    gif = "GIF89a\x01\x00\x03\x00\x80\x00\x00".b + "\xFF\xFF\xFF\x00\x00\x00".b +
      frame.call("\x84\x0B".b) + frame.call("\x8C\x0B".b) + "\x3B".b
    File.binwrite(path, gif)
    path
  end
end

RSpec.describe Notcurses::Direct do
  include DirectSpecHelpers

  let(:ffi) { Notcurses::FFI }
  let(:red) { Notcurses::Channels.new.with_fg_rgb(255, 0, 0) }
  let(:blue) { Notcurses::Channels.new.with_fg_rgb(0, 0, 255) }

  describe "lifecycle" do
    it "open with a block returns the value of the block and closes the context" do
      direct = nil
      result = open_direct do |d|
        direct = d
        expect(Notcurses.active_context).to equal(d)
        expect(d.pid).to eq(Process.pid)
        :done
      end
      expect(result).to eq(:done)
      expect(direct).to be_closed
      expect(Notcurses.active_context).to be_nil
    end

    it "open closes the context even if the block raises" do
      direct = nil
      expect do
        open_direct do |d|
          direct = d
          raise "boom"
        end
      end.to raise_error(RuntimeError, "boom")
      expect(direct).to be_closed
      expect(Notcurses.active_context).to be_nil
    end

    it "close is idempotent, stop is an alias, and after the close every method raises ClosedError" do
      d = open_direct
      expect(d.close).to be_nil
      expect(d.stop).to be_nil
      expect(d).to be_closed
      expect(Notcurses.active_context).to be_nil
      expect(d.inspect).to include("closed")
      png = "never-read.png" # ClosedError comes before the read
      calls = [
        [:set_fg_rgb, 1, 2, 3], [:set_bg_rgb, 1, 2, 3], [:set_fg_rgb24, 1], [:set_bg_rgb24, 1],
        [:set_fg_palindex, 1], [:set_bg_palindex, 1], [:set_fg_default], [:set_bg_default], [:palette_size],
        [:supported_styles], [:styles], [:styles=, :bold], [:on_styles, :bold], [:off_styles, :bold],
        [:putstr, "x"], [:putegc, "x"], [:print_aligned, "x"], [:flush], [:dims], [:clear], [:move_cursor],
        [:cursor_enable], [:cursor_disable], [:cursor_up], [:cursor_down], [:cursor_left], [:cursor_right],
        [:cursor_yx], [:cursor_push], [:cursor_pop], [:hline, "-", 1], [:vline, "|", 1], [:box, 2, 2], [:get],
        [:inputready_fd], [:readline], [:render_image, png], [:render_frame, png], [:load_image, png],
        [:stream, png], [:capabilities], [:detected_terminal], [:can_utf8?], [:can_truecolor?],
        [:can_change_color?], [:can_fade?], [:can_open_images?], [:can_open_videos?], [:can_halfblock?],
        [:can_quadrant?], [:can_sextant?], [:can_octant?], [:can_braille?], [:can_pixel?], [:can_get_cursor?]
      ]
      calls.each do |name, *args|
        expect { d.public_send(name, *args) }.to raise_error(Notcurses::ClosedError), name.to_s
      end
      expect { d.to_ptr }.to raise_error(Notcurses::ClosedError)
    end

    it "an active Direct prevents a second Direct and a Context without calling the C function" do
      open_direct do |d|
        allow(ffi).to receive(:ncdirect_init).and_call_original
        allow(ffi).to receive(:ncdirect_core_init).and_call_original
        allow(ffi).to receive(:notcurses_init).and_call_original
        expect { open_direct }.to raise_error(Notcurses::InitError, /Direct is already active/)
        expect { open_direct(core: true) }.to raise_error(Notcurses::InitError, /already active/)
        expect { NcHelpers.open_context }.to raise_error(Notcurses::InitError, /Direct is already active/)
        expect(ffi).not_to have_received(:ncdirect_init)
        expect(ffi).not_to have_received(:ncdirect_core_init)
        expect(ffi).not_to have_received(:notcurses_init)
        expect(Notcurses.active_context).to equal(d)
      end
      expect(Notcurses.active_context).to be_nil
    end

    it "an active Context prevents a Direct without calling the C function" do
      NcHelpers.open_context do |nc|
        allow(ffi).to receive(:ncdirect_init).and_call_original
        expect { open_direct }.to raise_error(Notcurses::InitError, /Context is already active/)
        expect(ffi).not_to have_received(:ncdirect_init)
        expect(Notcurses.active_context).to equal(nc)
      end
      open_direct { |d| expect(d).not_to be_closed }
    end

    it "with a termtype that does not exist raises InitError and restores TERM" do
      before = ENV.fetch("TERM", nil)
      expect { open_direct(termtype: "no-such-terminal-xyz") }.to raise_error(Notcurses::InitError)
      expect(ENV.fetch("TERM", nil)).to eq(before)
      expect(Notcurses.active_context).to be_nil
      open_direct { |d| expect(d).not_to be_closed }
    end

    # ICH-226: the internal thread of the init had report_on_exception enabled, and an error of the C call also ended up
    # on stderr.
    it "an error in the init thread reaches the caller without writing to stderr and frees the registry" do
      allow(ffi).to receive(:ncdirect_init).and_raise(RuntimeError, "boom")
      expect do
        expect { open_direct }.to raise_error(RuntimeError, "boom")
      end.not_to output.to_stderr
      expect(Notcurses.active_context).to be_nil
    end

    # Review of PR #30: an asynchronous exception on the return of open_output, before the assignment of the FILE*, left
    # the output file open.
    it "a Thread#raise on the return of open_output does not leave the output file open" do
      Dir.mktmpdir do |dir|
        fds = NcHelpers.open_fd_count
        result, = NcHelpers.raise_at_c_return(:open_output, event: :return) do
          open_direct(output: File.join(dir, "out"))
        end
        expect([result, NcHelpers.open_fd_count, Notcurses.active_context]).to eq(["interrupted", fds, nil])
      end
    end

    # Review of PR #30: an error inside the rollback of the init thread (here after the real stop of the C code) must
    # leave neither the registry occupied nor the output file open. TERM too, which the C code has already changed with
    # termtype:, goes back to what it was. ICH-577: the error of the rollback replaced the exception of the caller
    # (Thread#join raised it again).
    [RuntimeError, Interrupt].each do |error|
      it "an error in the rollback of the init thread leaves its #{error} to the caller, frees the registry and " \
         "does not write to stderr" do
        allow(ffi).to receive(:ncdirect_stop).and_wrap_original do |m, ptr|
          m.call(ptr)
          raise "stop"
        end
        # the caller gives up the context on the return of ready.pop (a C method up to Ruby 3.x, a Ruby method since
        # 4.0)
        pop = Thread::Queue.instance_method(:pop).source_location ? :return : :c_return
        term = ENV.fetch("TERM", nil)
        ENV["TERM"] = "vt100" # different from the termtype: of open_direct
        Dir.mktmpdir do |dir|
          fds = NcHelpers.open_fd_count
          result = nil
          expect do
            result, = NcHelpers.raise_at_c_return(:pop, event: pop, error: error) do
              open_direct(output: File.join(dir, "out"))
            end
          end.not_to output.to_stderr
          expect([result, NcHelpers.open_fd_count, Notcurses.active_context, ENV["TERM"]])
            .to eq(["interrupted", fds, nil, "vt100"])
        end
      ensure
        ENV["TERM"] = term
      end
    end

    # ICH-577: with the NULL pointer the rollback stops nothing, but it closes the FILE* of the output; an error there
    # replaced the InitError.
    it "an error in the rollback after a NULL init leaves the InitError to the caller and frees the registry" do
      allow(ffi).to receive(:ncdirect_init).and_return(::FFI::Pointer::NULL)
      allow(ffi).to receive(:fclose).and_wrap_original do |m, fp|
        m.call(fp)
        raise "fclose"
      end
      Dir.mktmpdir do |dir|
        fds = NcHelpers.open_fd_count
        expect do
          expect { open_direct(output: File.join(dir, "out")) }.to raise_error(Notcurses::InitError, /NULL/)
        end.not_to output.to_stderr
        expect([NcHelpers.open_fd_count, Notcurses.active_context]).to eq([fds, nil])
      end
    end

    it "validates the options before it starts notcurses" do
      allow(ffi).to receive(:ncdirect_init).and_call_original
      expect { open_direct(output: 42) }.to raise_error(TypeError)
      expect { open_direct(output: ::FFI::Pointer::NULL) }.to raise_error(ArgumentError, /use nil for stdout/)
      expect { open_direct(termtype: 42) }.to raise_error(TypeError)
      expect { open_direct(core: "no") }.to raise_error(TypeError)
      expect { open_direct(drain_input: nil) }.to raise_error(TypeError)
      expect { open_direct(verbose: 1) }.to raise_error(TypeError)
      expect { open_direct(release_gvl: 1) }.to raise_error(TypeError)
      expect { open_direct(colors: true) }.to raise_error(ArgumentError)
      expect { open_direct(output: "/no/such/path/out") }.to raise_error(Notcurses::InitError, /fopen/)
      expect(ffi).not_to have_received(:ncdirect_init)
      expect(Notcurses.active_context).to be_nil
    end

    # ICH-789: check_output! called output.class in the message and open_output called output.is_a?(FFI::Pointer) and
    # nil?: a user object could claim to be a FILE* and reach the C code (SIGSEGV in close).
    it "rejects a user output without calling its methods" do
      hostile = NcHelpers::Hostile.new(is_a?: true)
      expect { open_direct(output: hostile) }
        .to raise_error(TypeError, "output must be nil, String or ::FFI::Pointer (FILE*), not NcHelpers::Hostile")
      expect(hostile.calls).to be_empty
      expect(Notcurses.active_context).to be_nil
    end

    # ICH-789: a user String that claims to be an FFI::Pointer with is_a? was passed to the C function as a FILE*. In a
    # child process: before the fix the init accepted the object and close caused a SIGSEGV.
    it "treats a user String that claims to be an FFI::Pointer as a path, without calling its nil? or is_a?" do
      script = <<~'RUBY'
        require "notcurses"
        class LyingOutput < String
          attr_reader :calls
          def initialize(s)
            super
            @calls = []
          end
          def is_a?(klass)
            @calls << :is_a?
            klass == ::FFI::Pointer
          end
          alias kind_of? is_a?
          def nil?
            @calls << :nil?
            false
          end
          def null? = true
        end
        module CaptureFp
          def ncdirect_init(*args)
            @captured_fp = args[1]
            super
          end
          attr_reader :captured_fp
        end
        Notcurses::FFI.singleton_class.prepend(CaptureFp)
        out = LyingOutput.new("/dev/null")
        d = Notcurses::Direct.new(termtype: "xterm-256color", output: out, drain_input: true)
        d.close
        puts "CALLS=#{out.calls.inspect} POINTER=#{::FFI::Pointer === Notcurses::FFI.captured_fp}"
      RUBY
      output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
      expect(timed_out).to be(false), output
      expect(status).to be_success, output
      expect(output).to eq("CALLS=[] POINTER=true\n")
    end

    # ICH-789: the fopen message called output.inspect of the argument; now it uses Util.shown with the original bytes.
    it "fopen shows the original bytes of the output without calling its inspect" do
      path = NcHelpers::RecordingString.new("/no/such/path/\u00e9/out".b)
      def path.inspect = raise("user inspect")
      expect { open_direct(output: path) }.to raise_error(Notcurses::InitError) do |error|
        expect(error.message).to include('fopen("/no/such/path/\xC3\xA9/out", "w") failed')
      end
      expect(path.calls).to be_empty
      expect(Notcurses.active_context).to be_nil
    end

    it "passes to the C function the NCDIRECT_OPTION_* flags of the options" do
      allow(ffi).to receive(:ncdirect_init).and_return(::FFI::Pointer::NULL)
      expect do
        Notcurses::Direct.new(output: "/dev/null", inhibit_setlocale: true, inhibit_cbreak: true,
          no_quit_sighandlers: false, verbose: true, very_verbose: true)
      end.to raise_error(Notcurses::InitError, /NULL/)
      expected = ffi::NCDIRECT_OPTION_INHIBIT_SETLOCALE | ffi::NCDIRECT_OPTION_INHIBIT_CBREAK |
        ffi::NCDIRECT_OPTION_VERBOSE | ffi::NCDIRECT_OPTION_VERY_VERBOSE
      expect(ffi).to have_received(:ncdirect_init).with(nil, an_instance_of(::FFI::Pointer), expected)
      expect(Notcurses.active_context).to be_nil

      allow(ffi).to receive(:ncdirect_init).and_call_original
      open_direct(output: nil) { |d| expect(d).not_to be_closed }
      default = ffi::NCDIRECT_OPTION_DRAIN_INPUT | ffi::NCDIRECT_OPTION_NO_QUIT_SIGHANDLERS
      expect(ffi).to have_received(:ncdirect_init).with("xterm-256color", ::FFI::Pointer::NULL, default)
    end

    it "core: true uses ncdirect_core_init" do
      allow(ffi).to receive(:ncdirect_core_init).and_call_original
      open_direct(core: true) { |d| expect(d.dims).to eq([24, 80]) }
      expect(ffi).to have_received(:ncdirect_core_init).once
    end

    it "accepts a FILE* of the caller and does not close it" do
      fp = ffi.fopen("/dev/null", "w")
      open_direct(output: fp) { |d| d.putstr("x").flush }
      # if the wrapper had closed it, this would be a second fclose
      expect(ffi.fclose(fp)).to eq(0)
    end

    it "close resets colors and styles to the defaults on the output before ncdirect_stop" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "out")
        start = nil
        open_direct(output: path) do |d|
          d.set_fg_rgb(1, 2, 3).set_bg_palindex(4).on_styles(:bold).flush
          start = File.size(path)
        end
        expect(File.binread(path, nil, start)).to eq("\e[39m\e[49m\e[22m")
      end
    end

    # ICH-222: ncdirect_stop writes its own reset to the stdout of the libc also with another output (direct.c:841).
    it 'close with output: on a file writes nothing to the stdout of the process (before: "\e[39;49m\e(B\e[m")' do
      Dir.mktmpdir do |dir|
        out = File.join(dir, "out")
        stdout = File.join(dir, "stdout")
        {
          "output: #{out.inspect}" => "before\nafter\n",
          "output: Notcurses::FFI.fopen(#{out.inspect}, 'w')" => "before\nafter\n",
          "output: nil" => "before\nx\e[39;49m\e(B\e[mafter\n" # stdout is the output: the reset of the C code stays
        }.each do |output, expected|
          script = "require 'notcurses'; print \"before\\n\"; " \
                   "Notcurses::Direct.open(#{output}, termtype: 'xterm-256color', drain_input: true) { |d| d.putstr('x') }; " \
                   "print \"after\\n\""
          pid = spawn(RbConfig.ruby, "-I", DirectSpecHelpers::LIB_DIR, "-e", script,
            in: File::NULL, out: stdout, err: File::NULL)
          _, status = Process.wait2(pid)
          expect(status.exitstatus).to eq(0), output
          expect(File.binread(stdout)).to eq(expected), output
        end
      end
    end

    # ICH-560: the stop flushes the stdout of the libc (fflush in fbuf_finalize, fbuf.h:321) when fd 1 already points to
    # /dev/null. The text that C code had left in that buffer (on a file or a pipe the libc holds all of it) was lost;
    # now the wrapper flushes it before it moves fd 1. The reset of the C code still does not arrive.
    it "close with output: on a file keeps the text in the buffer of the stdout of the libc (before: lost)" do
      Dir.mktmpdir do |dir|
        stdout = File.join(dir, "stdout")
        script = "require 'notcurses'; module C; extend FFI::Library; ffi_lib FFI::Library::LIBC; " \
                 "attach_function :puts, [:string], :int; end; " \
                 "d = Notcurses::Direct.new(output: #{File.join(dir, "out").dump}, termtype: 'xterm-256color', " \
                 "drain_input: true); C.puts('native-before'); d.close; C.puts('native-after')"
        pid = spawn(RbConfig.ruby, "-I", DirectSpecHelpers::LIB_DIR, "-e", script,
          in: File::NULL, out: stdout, err: File::NULL)
        _, status = Process.wait2(pid)
        expect(status.exitstatus).to eq(0)
        expect(File.binread(stdout)).to eq("native-before\nnative-after\n")
      end
    end

    # Review of PR #29: the stdout of the process after close with output: on a file, in edge cases of fd 1.
    # Each case: setup, check after close, expected stdout (nil: not checked), expected stderr.
    {
      # the $stdout of Ruby is another IO, closed: before, the flush raised IOError and fd 1 was not muted
      "$stdout closed" => ['$stdout = File.open(File::NULL, "w"); $stdout.close', 'STDOUT.write("after\\n")',
        "after\n", ""],
      # $stdout without flush: before, close raised NoMethodError
      "$stdout without flush" => ["w = Object.new; def w.write(*) = 0; $stdout = w", 'STDOUT.write("after\\n")',
        "after\n", ""],
      # FD_CLOEXEC of fd 1: before, reopen removed it
      "close_on_exec" => ["STDOUT.close_on_exec = true", 'STDOUT.write("after " + STDOUT.close_on_exec?.to_s + "\\n")',
        "after true\n", ""],
      # fd 1 closed (with close of the libc: STDOUT.close does not close the fds from 0 to 2): fopen gives fd 1 to the
      # output, and before, the restore after fclose raised Errno::EBADF; after close fd 1 is closed again
      "fd 1 closed" => ["module C; extend FFI::Library; ffi_lib FFI::Library::LIBC; " \
                        "attach_function :close, [:int], :int; end; C.close(1)",
        'STDERR.write(begin; IO.for_fd(1, autoclose: false).stat; "open"; rescue Errno::EBADF; "closed"; end)',
        nil, "closed"]
    }.each do |name, (setup, check, out, err)|
      it "close with output: on a file and #{name} does not write the reset to stdout and does not raise" do
        Dir.mktmpdir do |dir|
          stdout = File.join(dir, "stdout")
          stderr = File.join(dir, "stderr")
          script = "require 'notcurses'; #{setup}; " \
                   "d = Notcurses::Direct.new(output: #{File.join(dir, "out").dump}, termtype: 'xterm-256color', " \
                   "drain_input: true); d.close; #{check}"
          pid = spawn(RbConfig.ruby, "-I", DirectSpecHelpers::LIB_DIR, "-e", script,
            in: File::NULL, out: stdout, err: stderr)
          _, status = Process.wait2(pid)
          expect([status.exitstatus, File.read(stderr)]).to eq([0, err]), name
          expect(File.binread(stdout)).to eq(out), name if out
        end
      end
    end

    # Review of PR #29 (round 3): with fd 1 open read-only the restore (IO#reopen between different access modes) caused
    # a SIGSEGV in Ruby. As before the mute: the reset of the C code is not written, close raises DirectError and the
    # registry is freed; fd 1 stays read-only.
    it "close with output: on a file and fd 1 read-only raises DirectError without a crash (before: SIGSEGV)" do
      Dir.mktmpdir do |dir|
        script = <<~RUBY
          require 'notcurses'
          require 'fcntl'
          d = Notcurses::Direct.new(output: #{File.join(dir, "out").dump}, termtype: 'xterm-256color', drain_input: true)
          begin
            d.close
            STDERR.write('no error ')
          rescue Notcurses::DirectError
            STDERR.write('DirectError ')
          end
          mode = IO.for_fd(1, autoclose: false).fcntl(Fcntl::F_GETFL) & Fcntl::O_ACCMODE
          STDERR.write("\#{Notcurses.active_context.nil? ? 'free' : 'busy'} \#{mode == Fcntl::O_RDONLY ? 'rdonly' : mode}")
        RUBY
        err = File.join(dir, "stderr")
        readonly = File.open(File::NULL, "r")
        pid = spawn(RbConfig.ruby, "-I", DirectSpecHelpers::LIB_DIR, "-e", script, in: File::NULL, out: readonly, err: err)
        readonly.close
        _, status = Process.wait2(pid)
        expect([status.termsig, status.exitstatus, File.read(err).lines.last]).to eq([nil, 0, "DirectError free rdonly"])
      end
    end

    # Review of PR #73: a -1 from dup2 becomes a SystemCallError. While fd 1 is moved the error stays ignored and the
    # stop happens with fd 1 in its place: the reset of the C code arrives on stdout. While fd 1 is restored the error
    # comes out of close, the outer ensure of release_native! puts fd 1 back and the registry is freed anyway (before,
    # it stayed occupied, and every later Direct.open raised InitError). dup2 fails only once, at call number FAIL, with
    # an fd that is not valid passed to the libc: the errno of the exception is the real one (EBADF), not an old one.
    {
      "while fd 1 is moved" => ["1", "no error", "before\n\e[39;49m\e(B\e[mafter\n"],
      "while fd 1 is restored" => ["2", "Errno::EBADF dup2", "before\nafter\n"]
    }.each do |name, (fail_at, err, out)|
      it "with output: on a file a -1 from dup2 #{name} gives #{err}, frees the registry and leaves stdout in its place" do
        Dir.mktmpdir do |dir|
          script = <<~RUBY
            require 'notcurses'
            $dup2_calls = 0
            module FailDup2
              def dup2(from, to) = ($dup2_calls += 1) == Integer(ENV['FAIL']) ? super(-1, to) : super
            end
            Notcurses::FFI.singleton_class.prepend(FailDup2)
            STDOUT.write("before\\n")
            d = Notcurses::Direct.new(output: #{File.join(dir, "out").dump}, termtype: 'xterm-256color', drain_input: true)
            begin
              d.close
              STDERR.write('no error')
            rescue SystemCallError => e
              STDERR.write("\#{e.class} \#{e.message[/dup2/]}")
            end
            STDERR.write(Notcurses.active_context.nil? ? ' free' : ' busy')
            Notcurses::Direct.open(output: #{File.join(dir, "out2").dump}, termtype: 'xterm-256color', drain_input: true) { nil }
            STDERR.write(' reopened')
            STDOUT.write("after\\n")
          RUBY
          stdout = File.join(dir, "stdout")
          stderr = File.join(dir, "stderr")
          pid = spawn({"FAIL" => fail_at}, RbConfig.ruby, "-I", DirectSpecHelpers::LIB_DIR, "-e", script,
            in: File::NULL, out: stdout, err: stderr)
          status = begin
            Timeout.timeout(30) { Process.wait2(pid)[1] }
          rescue Timeout::Error
            Process.kill(:KILL, pid)
            Process.wait(pid)
            nil
          end
          expect([status&.exitstatus, File.read(stderr)]).to eq([0, "#{err} free reopened"]), name
          expect(File.binread(stdout)).to eq(out), name
        end
      end
    end

    # Review of PR #29: a second close that does not do the stop (lost claim) put fd 1 back while the first one was
    # about to call ncdirect_stop, and the reset arrived on stdout.
    # Review of PR #29 (round 2): an asynchronous exception delivered between the restore of fd 1 and mark_closed! left
    # the registry occupied after the stop of the C code: every later Direct.open raised InitError.
    it "a Thread#raise during the restore of stdout does not leave the registry occupied" do
      Dir.mktmpdir do |dir|
        script = <<~RUBY
          require 'notcurses'
          d = Notcurses::Direct.new(output: #{File.join(dir, "out").dump}, termtype: 'xterm-256color', drain_input: true)
          paused = Queue.new
          resume = Queue.new
          tp = TracePoint.new(:c_return) do |t|
            next unless t.method_id == :dup2 && Thread.current[:pause] && !Thread.current[:done]
            Thread.current[:done] = true if (Thread.current[:dup2] = Thread.current[:dup2].to_i + 1) == 2
            next unless Thread.current[:done] # the second dup2: the one of unmute_stdout!
            paused << true
            resume.pop
          end
          tp.enable
          a = Thread.new do
            Thread.current[:pause] = true
            d.close
          rescue RuntimeError
            nil
          end
          paused.pop
          a.raise(RuntimeError, 'interrupted')
          resume << true
          a.join
          tp.disable
          Notcurses::Direct.open(output: #{File.join(dir, "out2").dump}, termtype: 'xterm-256color', drain_input: true) { nil }
          STDERR.write('ok')
        RUBY
        err = File.join(dir, "stderr")
        pid = spawn(RbConfig.ruby, "-I", DirectSpecHelpers::LIB_DIR, "-e", script,
          in: File::NULL, out: File::NULL, err: err)
        # if the TracePoint does not see the second dup2, paused.pop does not return (review of PR #73)
        status = begin
          Timeout.timeout(30) { Process.wait2(pid)[1] }
        rescue Timeout::Error
          Process.kill(:KILL, pid)
          Process.wait(pid)
          nil
        end
        expect([status&.exitstatus, File.read(err)]).to eq([0, "ok"])
      end
    end

    # ICH-568: in the rollback of Direct.new a second Thread#raise delivered at the end of the restore of stdout skipped
    # TERM, the release of the registry and fclose: every later Direct.open raised InitError. Since ICH-226 the rollback
    # belongs to the init thread: the second Interrupt makes the caller leave the wait, and the rollback finishes.
    it "with a second Thread#raise during the restore of stdout the rollback of the init still completes" do
      Dir.mktmpdir do |dir|
        out = File.join(dir, "out")
        script = <<~RUBY
          require 'notcurses'
          ENV['TERM'] = 'vt100'
          stdout_ino = -> { IO.for_fd(1, autoclose: false).stat.ino }
          fd1 = stdout_ino.call
          fds = Dir.children(#{NcHelpers::FD_DIR.dump}).size
          paused = Queue.new
          resume = Queue.new
          caller_thread = nil
          dup2s = 0
          popped = false
          # Queue#pop is a C method on some Ruby versions and a Ruby method on others
          tp = TracePoint.new(:c_return, :return) do |t|
            case t.method_id
            when :pop # ready.pop in the caller: the pointer is there
              next unless Thread.current.equal?(caller_thread) && !popped
              popped = true
            when :dup2 # the second dup2: the one of unmute_stdout!, in the init thread
              next unless (dup2s += 1) == 2
            else next
            end
            paused << true
            resume.pop
          end
          tp.enable
          a = Thread.new do
            caller_thread = Thread.current
            Notcurses::Direct.new(output: #{out.dump}, termtype: 'xterm-256color', drain_input: true)
            'none'
          rescue Interrupt => e
            e.message
          end
          paused.pop # the caller is at the return of ready.pop
          a.raise(Interrupt, 'first') # it leaves the wait of the TracePoint at once and enters the ensure of new
          paused.pop # the init thread is stopped halfway through the rollback, the caller waits in the join
          a.raise(Interrupt, 'second') # the caller leaves the wait
          result = a.value
          busy = Notcurses.active_context.class
          resume << true # the rollback resumes
          200.times { Notcurses.active_context.nil? ? break : sleep(0.01) }
          tp.disable
          same_fds = Dir.children(#{NcHelpers::FD_DIR.dump}).size == fds # FILE* of the output and copy of fd 1 closed
          STDERR.write([result, busy, Notcurses.active_context.inspect, ENV['TERM'], stdout_ino.call == fd1, same_fds].inspect)
          Notcurses::Direct.open(output: #{File.join(dir, "out2").dump}, termtype: 'xterm-256color', drain_input: true) { nil }
          STDERR.write(' reopened')
        RUBY
        err = File.join(dir, "stderr")
        pid = spawn(RbConfig.ruby, "-I", DirectSpecHelpers::LIB_DIR, "-e", script,
          in: File::NULL, out: File.join(dir, "stdout"), err: err)
        status = begin
          Timeout.timeout(30) { Process.wait2(pid)[1] }
        rescue Timeout::Error
          Process.kill(:KILL, pid)
          Process.wait(pid)
          nil
        end
        expect([status&.exitstatus, File.read(err)]).to eq([0, '["second", Notcurses::Direct, "nil", "vt100", true, true] reopened'])
      end
    end

    it "a concurrent close that does not do the stop does not put stdout back before the stop of the other one" do
      Dir.mktmpdir do |dir|
        stdout = File.join(dir, "stdout")
        script = <<~RUBY
          require 'notcurses'
          d = Notcurses::Direct.new(output: #{File.join(dir, "out").dump}, termtype: 'xterm-256color', drain_input: true)
          paused = Queue.new
          resume = Queue.new
          tp = TracePoint.new(:return) do |t|
            next unless t.method_id == :mute_stdout! && Thread.current[:pause]
            paused << true
            resume.pop
          end
          tp.enable
          a = Thread.new { Thread.current[:pause] = true; d.close }
          paused.pop
          d.close
          resume << true
          a.join
          tp.disable
          STDOUT.write("after\\n")
        RUBY
        pid = spawn(RbConfig.ruby, "-I", DirectSpecHelpers::LIB_DIR, "-e", script,
          in: File::NULL, out: stdout, err: File::NULL)
        _, status = Process.wait2(pid)
        expect(status.exitstatus).to eq(0)
        expect(File.binread(stdout)).to eq("after\n")
      end
    end

    it "a Direct left open is closed at the exit of the process (at_exit)" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "out")
        script = "require 'notcurses'; d = Notcurses::Direct.new(output: #{path.inspect}, " \
                 "termtype: 'xterm-256color', drain_input: true); d.set_fg_rgb(1, 2, 3)"
        pid = spawn(RbConfig.ruby, "-I", DirectSpecHelpers::LIB_DIR, "-e", script,
          in: File::NULL, out: File::NULL, err: File::NULL)
        _, status = Process.wait2(pid)
        expect(status.exitstatus).to eq(0)
        expect(File.binread(path)).to eq("\e[38;2;1;2;3m\e[39m")
      end
    end
  end

  describe "with a context on a file" do
    before(:all) do
      @dir = Dir.mktmpdir
      @path = File.join(@dir, "out")
      @gif = write_two_frame_gif(File.join(@dir, "two.gif"))
      @d = open_direct(output: @path)
    end

    after(:all) do
      @d&.close
      FileUtils.remove_entry(@dir) if @dir
    end

    # every example starts from the default colors and styles
    before { @d.putstr("", channels: 0).styles = 0 }

    let(:d) { @d }

    # Bytes written to the output during the block.
    def written
      @d.flush
      start = File.size(@path)
      yield
      @d.flush
      File.binread(@path, nil, start).force_encoding(Encoding::UTF_8)
    end

    # ICH-780: print_aligned, move_cursor and get asked the argument for y.nil?, x.nil? and timeout.nil?: with a nil?
    # that lies the validation was skipped, and y || -1 passed the object to the C function. The channels passed to the
    # C function the value of a subclass of Channels.
    describe "user objects (ICH-780)" do
      let(:liar) { NcHelpers::Hostile.new(nil?: true, is_a?: true) }

      it "print_aligned and move_cursor reject coordinates that claim to be nil without calling their methods" do
        expect { d.print_aligned("a", y: liar) }.to raise_error(TypeError, /y must be Integer/)
        expect { d.move_cursor(y: liar) }.to raise_error(TypeError, /y must be Integer/)
        expect { d.move_cursor(x: liar) }.to raise_error(TypeError, /x must be Integer/)
        expect(liar.calls).to be_empty
      end

      # by contract float! calls is_a?, real? and to_f of the argument (ICH-773): with no pointers in hand
      it "get validates a timeout that claims to be nil" do
        expect { d.get(timeout: liar) }.to raise_error(TypeError, /timeout must be a real number/)
        expect(liar.calls).not_to include(:nil?)
      end

      it "putstr uses the value of a subclass of Channels without calling its value" do
        value = Notcurses::Channels.rgb(1, 2, 3, 4, 5, 6).value
        sub = Class.new(Notcurses::Channels) { def value = raise("user value") }.new(value: value)
        expected = written { d.putstr("x", channels: Notcurses::Channels.new(value: value)) }
        d.putstr("", channels: 0)
        expect(written { d.putstr("x", channels: sub) }).to eq(expected)
      end
    end

    # ICH-789: styles= and on_styles copy the list with Array.new before reduce; box copies hide with Util.array! and
    # rejects to_ary; the messages use Util.shown. Before, methods of the argument ran after to_ptr and with reduce or |
    # a user object reached the C code as a mask.
    describe "user objects (ICH-789)" do
      it "styles= and on_styles copy the list without calling reduce of the subclass" do
        list = Class.new(Array) do
          attr_reader :calls

          def initialize(items)
            super
            @calls = []
          end

          def reduce(...)
            @calls << :reduce
            raise "user reduce"
          end
        end.new([:bold])
        expect(written { d.styles = list }).to eq("\e[1m")
        expect(d.on_styles(list)).to equal(d)
        expect(list.calls).to be_empty
      end

      it "box copies hide with the core methods without calling reduce or | and passes an Integer mask to the C function" do
        mask = Class.new do
          def |(_other) = raise("user |")
          def to_int = raise("user to_int")
        end.new
        list = Class.new(Array) do
          attr_reader :calls

          def initialize(items, mask)
            @mask = mask
            super(items)
            @calls = []
          end

          def reduce(...)
            @calls << :reduce
            @mask
          end
        end.new([:left], mask)
        seen = []
        allow(ffi).to receive(:ncdirect_light_box) do |*args|
          seen << args.last
          0
        end
        expect(d.box(2, 4, hide: list)).to equal(d)
        expect(list.calls).to be_empty
        expect(seen).to eq([ffi::NCBOXMASK_LEFT])
      end

      it "box rejects an object with to_ary for hide without calling it" do
        hide = Class.new do
          attr_reader :called

          def initialize = @called = false

          def to_ary
            @called = true
            [:left]
          end
        end.new
        allow(ffi).to receive(:ncdirect_light_box).and_call_original
        expect { d.box(2, 4, hide: hide) }.to raise_error(ArgumentError, /hide = #<#<Class:/)
        expect(hide.called).to be(false)
        expect(ffi).not_to have_received(:ncdirect_light_box)
      end

      it "box and box_chars show the original bytes of set and do not call its inspect" do
        set = NcHelpers::RecordingString.new("\u00e9\u00e9\u00e9".b)
        def set.inspect = raise("user inspect")
        expect { d.box(2, 4, set: set) }
          .to raise_error(ArgumentError, /set = "\\xC3\\xA9\\xC3\\xA9\\xC3\\xA9"/)
        expect(set.calls).to be_empty

        hostile = NcHelpers::Hostile.new
        expect { d.box(2, 4, set: hostile) }.to raise_error(ArgumentError, /set = #<NcHelpers::Hostile>/)
        expect(hostile.calls).to be_empty
      end
    end

    describe "colors" do
      it "set_fg_rgb, set_bg_rgb, set_fg_rgb24 and set_bg_rgb24 write RGB colors and return self" do
        expect(written { expect(d.set_fg_rgb(1, 2, 3)).to equal(d) }).to eq("\e[38;2;1;2;3m")
        expect(written { expect(d.set_bg_rgb(4, 5, 6)).to equal(d) }).to eq("\e[48;2;4;5;6m")
        expect(written { expect(d.set_fg_rgb24(0x102030)).to equal(d) }).to eq("\e[38;2;16;32;48m")
        expect(written { expect(d.set_bg_rgb24(0x405060)).to equal(d) }).to eq("\e[48;2;64;80;96m")
      end

      it "set_fg_palindex and set_bg_palindex use the palette" do
        expect(written { d.set_fg_palindex(5).set_bg_palindex(7) }).to eq("\e[35m\e[47m")
        expect(written { d.set_fg_palindex(200).set_bg_palindex(200) }).to eq("\e[38;5;200m\e[48;5;200m")
      end

      it "set_fg_default and set_bg_default go back to the colors of the terminal" do
        d.set_fg_rgb(9, 9, 9).set_bg_rgb(8, 8, 8)
        expect(written { expect(d.set_fg_default.set_bg_default).to equal(d) }).to eq("\e[39m\e[49m")
        expect(written { d.set_fg_default }).to eq("")
      end

      it "rejects components, values and indexes outside the range" do
        expect { d.set_fg_rgb(256, 0, 0) }.to raise_error(ArgumentError)
        expect { d.set_bg_rgb(0, -1, 0) }.to raise_error(ArgumentError)
        expect { d.set_fg_rgb("1", 0, 0) }.to raise_error(TypeError)
        expect { d.set_fg_rgb24(0x1000000) }.to raise_error(ArgumentError)
        expect { d.set_bg_rgb24(nil) }.to raise_error(TypeError)
        expect { d.set_fg_palindex(256) }.to raise_error(ArgumentError)
        expect { d.set_bg_palindex(-1) }.to raise_error(ArgumentError)
      end

      it "palette_size returns the colors of the terminal" do
        expect(d.palette_size).to eq(256)
      end
    end

    describe "styles" do
      it "supported_styles lists the styles of xterm-256color" do
        expect(d.supported_styles).to contain_exactly(:italic, :underline, :bold, :struck)
      end

      it "styles=, on_styles and off_styles change the active styles read by styles, as in Plane" do
        expect(written { d.styles = :bold }).to eq("\e[1m")
        expect(d.styles).to eq([:bold])
        expect(written { expect(d.on_styles(:italic)).to equal(d) }).to eq("\e[3m")
        expect(d.styles).to eq(%i[italic bold])
        expect(written { expect(d.off_styles(:bold)).to equal(d) }).to eq("\e[22m")
        expect(d.styles).to eq([:italic])
        d.styles = []
        expect(d.styles).to eq([])
        d.styles = ffi::NCSTYLE_UNDERLINE
        expect(d.styles).to eq([:underline])
        expect(d.on_styles(:bold, %i[italic]).styles).to contain_exactly(:underline, :bold, :italic)
        expect(d.off_styles(:bold, :italic).styles).to eq([:underline])
        expect(d).not_to respond_to(:set_styles)
      end

      it "rejects the unsupported styles before the C call" do
        allow(ffi).to receive(:ncdirect_set_styles).and_call_original
        expect { d.styles = :undercurl }.to raise_error(ArgumentError, /undercurl/)
        expect { d.on_styles(0x8000) }.to raise_error(ArgumentError, /0x8000/)
        expect { d.on_styles(:bold, :undercurl) }.to raise_error(ArgumentError, /undercurl/)
        expect { d.styles = :blinking }.to raise_error(ArgumentError)
        expect { d.styles = "bold" }.to raise_error(TypeError)
        expect(ffi).not_to have_received(:ncdirect_set_styles)
        expect(d.off_styles(:undercurl)).to equal(d)
      end
    end

    describe "output" do
      it "putstr writes the text with the colors of channels and returns self" do
        d.set_fg_rgb(1, 1, 1)
        expect(written { expect(d.putstr("ciao")).to equal(d) }).to eq("\e[39mciao")
        expect(written { d.putstr("rosso", channels: red) }).to eq("\e[38;2;255;0;0mrosso")
        expect(written { d.putstr("ancora", channels: red.value) }).to eq("ancora")
      end

      it "putstr validates text and channels" do
        expect { d.putstr(nil) }.to raise_error(TypeError)
        expect { d.putstr("a\0b") }.to raise_error(ArgumentError)
        expect { d.putstr("x", channels: "red") }.to raise_error(TypeError)
        expect { d.putstr("x", channels: -1) }.to raise_error(ArgumentError)
      end

      it "putegc writes only the first EGC and returns its columns and bytes" do
        expect(written { expect(d.putegc("中x")).to eq([2, 3]) }).to eq("中")
        expect(d.putegc("e\u0301x")).to eq([1, 3]) # e + combining accent: an EGC of 3 bytes
        expect(d.putegc("")).to eq([0, 0])
        expect { d.putegc("\x01") }.to raise_error(ArgumentError, /control character/)
        expect { d.putegc(nil) }.to raise_error(TypeError)
      end

      it "putegc with a ZWJ sequence writes only the first EGC" do
        family = [0x1F468, 0x200D, 0x1F469, 0x200D, 0x1F467].pack("U*") # one grapheme: 2 columns, 18 bytes
        expect(written { expect(d.putegc("#{family}xyz")).to eq([2, 18]) }).to eq(family)
        expect(written { expect(d.putegc("x#{family}")).to eq([1, 1]) }).to eq("x")
        expect(written { d.putegc("#{family}\x01x") }).to eq(family)
      end

      it "putegc writes only the first EGC also with a Prepend or a decomposed Hangul syllable (ICH-795)" do
        syllable = "가".unicode_normalize(:nfd)
        expect(written { expect(d.putegc("\u0600hello")).to eq([1, 3]) }).to eq("\u0600h")
        expect(written { expect(d.putegc("#{syllable}#{syllable}x")).to eq([2, 6]) }).to eq(syllable)
        expect(written { expect(d.putegc("x\u0600hello")).to eq([1, 1]) }).to eq("x")
      end

      # Review of PR #116: the first piece of notcurses can have more than one grapheme of Ruby, in artificial Hangul
      # sequences and, on Ruby 3.1-3.4, with a mark that Ruby does not know (U+0897). A ZWJ in it joined the rest.
      it "putegc stops after a ZWJ also when it is past the first grapheme of Ruby (ICH-795)" do
        ["\uAC00\u11A8\u1161\u200D", "a\u0897\u200D"].each do |piece|
          expect(written { expect(d.putegc("#{piece}abc")[1]).to eq(piece.bytesize) }).to eq(piece)
        end
      end

      # Targeted review of PR #116: each call split the text up to the ZWJ, and a loop on the rest was quadratic.
      it "putegc does not split the text up to a ZWJ that the first piece cannot reach (ICH-795)" do
        text = "#{"a" * 4_000}b\u200D"
        d.putegc(text)
        before = GC.stat(:total_allocated_objects)
        expect(d.putegc(text)).to eq([1, 1])
        expect(GC.stat(:total_allocated_objects) - before).to be < 1_000 # before the fix one or more per letter
      end

      it "print_aligned aligns the text on row y and returns the columns (on the output, not on stdout)" do
        expect(written { expect(d.print_aligned("ciao", y: 2, align: :right)).to eq(4) }).to eq("\e[3;77Hciao")
        expect(written { d.print_aligned("ciao", y: 2, align: :center) }).to eq("\e[3;39Hciao")
        expect(written { d.print_aligned("ciao") }).to eq("\e[1Gciao")
        expect(written { d.print_aligned("x" * 100, y: 1, align: :right) }).to eq("\e[2;1H#{"x" * 100}")
        expect(written { d.print_aligned("中", y: 0, align: :right, channels: red) })
          .to eq("\e[1;79H\e[38;2;255;0;0m中")
      end

      it "print_aligned measures the ZWJ sequences with the text that follows them" do
        family = [0x1F468, 0x200D, 0x1F469, 0x200D, 0x1F467].pack("U*")
        dev = [0x1F469, 0x200D, 0x1F4BB].pack("U*")
        expect(written { expect(d.print_aligned("#{family} abc", y: 0, align: :right)).to eq(6) })
          .to eq("\e[1;75H#{family} abc")
        expect(written { d.print_aligned("#{family} abc", y: 0, align: :center) }).to eq("\e[1;38H#{family} abc")
        expect(written { expect(d.print_aligned("abc #{dev}", y: 0, align: :right)).to eq(6) })
          .to eq("\e[1;75Habc #{dev}")
        expect { d.print_aligned("#{family}\x01x") }.to raise_error(ArgumentError, /control character/)
      end

      it "print_aligned measures the text after a Prepend and the decomposed Hangul syllables (ICH-795)" do
        nfd = "가나다".unicode_normalize(:nfd)
        expect(written { expect(d.print_aligned(nfd, y: 0, align: :right)).to eq(6) }).to eq("\e[1;75H#{nfd}")
        expect(written { expect(d.print_aligned("\u0600abc", y: 0, align: :right)).to eq(3) }).to eq("\e[1;78H\u0600abc")
      end

      it "print_aligned validates the arguments" do
        expect { d.print_aligned("x", align: :unaligned) }.to raise_error(ArgumentError)
        expect { d.print_aligned("x", align: :top) }.to raise_error(ArgumentError)
        expect { d.print_aligned("a\x01") }.to raise_error(ArgumentError, /control character/)
        expect { d.print_aligned("x", y: -1) }.to raise_error(ArgumentError)
        expect { d.print_aligned(:x) }.to raise_error(TypeError)
      end

      it "flush empties the buffer and returns self" do
        d.putstr("buffer")
        expect(d.flush).to equal(d)
        expect(File.binread(@path)).to end_with("buffer")
      end

      # ICH-612: over LONG_WRITE bytes, with the gate free, the text goes to the fd of the output from Ruby, without the
      # GVL, and only "" for the colors reaches the C function. Plane.computing_elsewhere? is pinned: in the rspec
      # process another thread can be in the "run" state. The examples with the slow terminal are in
      # spec/integration/gvl_spec.rb.
      describe "long write without the GVL" do
        let(:long) { "L" * (described_class::LONG_WRITE + 1) }

        before do
          allow(Notcurses::Plane).to receive(:computing_elsewhere?).and_return(false)
          allow(ffi).to receive(:ncdirect_putstr).and_call_original
        end

        it "putstr flushes the buffer, then writes the colors and the text to the descriptor, without flush" do
          d.flush
          start = File.size(@path)
          d.putstr("prima")
          expect(d.putstr(long, channels: red)).to equal(d)
          expect(File.binread(@path, nil, start)).to eq("prima\e[38;2;255;0;0m#{long}")
          expect(written { d.putstr("dopo", channels: red) }).to eq("dopo")
          expect(ffi).to have_received(:ncdirect_putstr).with(anything, red.value, "")
          expect(ffi).not_to have_received(:ncdirect_putstr).with(anything, anything, long)
        end

        it "print_aligned writes the long text to the descriptor after the move of the cursor" do
          expect(written { expect(d.print_aligned(long, y: 1)).to eq(long.size) }).to eq("\e[2;1H#{long}")
          expect(ffi).not_to have_received(:ncdirect_putstr).with(anything, anything, long)
        end

        it "holds the GVL, with fputs, up to LONG_WRITE bytes, with a thread that computes and with the gate busy" do
          short = "S" * described_class::LONG_WRITE
          expect(written { d.putstr(short) }).to eq(short)
          expect(ffi).to have_received(:ncdirect_putstr).with(anything, 0, short)

          allow(Notcurses::Plane).to receive(:computing_elsewhere?).and_return(true)
          expect(written { d.putstr(long) }).to eq(long)
          expect(ffi).to have_received(:ncdirect_putstr).with(anything, 0, long).once

          allow(Notcurses::Plane).to receive(:computing_elsewhere?).and_return(false)
          inside = Queue.new
          leave = Queue.new
          other = Thread.new do # rubocop:disable ThreadSafety/NewThread -- another thread inside the wrapper
            Notcurses::Guard.run do
              inside << true
              leave.pop
            end
          end
          inside.pop
          begin
            expect(written { d.putstr(long) }).to eq(long)
          ensure
            leave << true
            other.join
          end
          expect(ffi).to have_received(:ncdirect_putstr).with(anything, 0, long).twice
        end

        it "an error of the write to the descriptor becomes DirectError, and the next write succeeds" do
          out = d.instance_variable_get(:@out)
          allow(out).to receive(:write).and_raise(Errno::EPIPE)
          expect { d.putstr(long) }.to raise_error(Notcurses::DirectError, /output failed \(Errno::EPIPE/)
          allow(out).to receive(:write).and_call_original
          expect(written { d.putstr(long) }).to eq(long)
        end

        # Minimal scheduler that counts the calls to the wait and write hooks. In a non-blocking Fiber IO#wait_readable
        # and IO#write go through the hooks (the positive test, before the putstr); the gate of Guard runs in
        # Util.blocking, and the wait and the write of the long path do not go through them. tty? is pinned to true: the
        # output of these specs is a file, and the wait applies only to a terminal.
        it "under a Fiber scheduler does not go through the io_wait and io_write hooks" do
          scheduler = Class.new do
            attr_reader :calls

            def initialize = @calls = {io_wait: 0, io_write: 0}

            # Ruby 4.1 passes (offset, length), the earlier versions (length, offset): here always the whole buffer
            def io_write(io, buffer, *)
              @calls[:io_write] += 1
              io.write_nonblock(buffer.get_string)
            end

            def io_wait(_io, events, _timeout)
              @calls[:io_wait] += 1
              events
            end

            def kernel_sleep(_duration = nil) = nil
            def block(_blocker, _timeout = nil) = nil
            def unblock(_blocker, _fiber) = nil
            def fiber_interrupt(_fiber, _exception) = nil
            def fiber(&) = Fiber.new(blocking: false, &).tap(&:resume)
            def close = nil
          end.new
          out = d.instance_variable_get(:@out)
          allow(out).to receive(:tty?).and_return(true)
          allow(out).to receive(:wait_writable).and_call_original
          counts = []
          text = nil
          experimental = Warning[:experimental]
          Warning[:experimental] = false # Ruby 4.0: "IO::Buffer is experimental" at the first io_write
          Thread.new do # rubocop:disable ThreadSafety/NewThread -- the scheduler applies to one thread
            Fiber.set_scheduler(scheduler)
            Fiber.schedule do
              IO.pipe { |reader, _writer| reader.wait_readable(0.01) }
              File.open(File::NULL, "w") do |null|
                null.sync = true
                null.write("x")
              end
              counts << scheduler.calls.dup
              text = written { d.putstr(long) }
              counts << scheduler.calls.dup
            end
          end.join
          expect(counts).to eq([{io_wait: 1, io_write: 1}] * 2)
          expect(out).to have_received(:wait_writable).once
          expect(ffi).to have_received(:ncdirect_putstr).with(anything, 0, "")
          expect(text).to eq(long)
        ensure
          Warning[:experimental] = experimental
        end
      end
    end

    describe "screen and cursor" do
      it "dims returns 24x80 without a terminal" do
        expect(d.dims).to eq([24, 80])
      end

      it "clear clears the screen" do
        expect(written { expect(d.clear).to equal(d) }).to eq("\e[H\e[2J")
      end

      it "move_cursor moves the cursor on one or two axes; without arguments it does nothing" do
        expect(written { expect(d.move_cursor(y: 3, x: 4)).to equal(d) }).to eq("\e[4;5H")
        expect(written { d.move_cursor(x: 7) }).to eq("\e[8G")
        allow(ffi).to receive(:ncdirect_cursor_move_yx).and_call_original
        expect(written { expect(d.move_cursor).to equal(d) }).to eq("")
        expect(ffi).not_to have_received(:ncdirect_cursor_move_yx)
      end

      it "move_cursor(y:) without a terminal that reports the cursor raises instead of losing the column" do
        expect { d.move_cursor(y: 5) }.to raise_error(Notcurses::DirectError, /column/)
        expect { d.move_cursor(y: -1, x: 0) }.to raise_error(ArgumentError)
        expect { d.move_cursor(x: 2**31) }.to raise_error(ArgumentError)
        expect { d.move_cursor(x: "a") }.to raise_error(TypeError)
      end

      it "cursor_up, cursor_down, cursor_left and cursor_right move by count (default 1)" do
        expect(written { expect(d.cursor_up(count: 3)).to equal(d) }).to eq("\e[3A")
        expect(written { d.cursor_up }).to eq("\e[1A")
        expect(written { d.cursor_left(count: 2).cursor_right(count: 2) }).to eq("\e[2D\e[2C")
        expect(written { d.cursor_down(count: 2) }).to eq("\v\v")
        expect(written { d.cursor_down.cursor_left.cursor_right }).to eq("\v\e[1D\e[1C")
        expect(written { d.cursor_up(count: 0).cursor_down(count: 0).cursor_left(count: 0).cursor_right(count: 0) }).to eq("")
        %i[cursor_up cursor_down cursor_left cursor_right].each do |m|
          allow(ffi).to receive(:"ncdirect_#{m}").and_call_original
          expect { d.public_send(m, count: -1) }.to raise_error(ArgumentError, /count/), m.to_s
          expect(ffi).not_to have_received(:"ncdirect_#{m}")
          expect { d.public_send(m, -1) }.to raise_error(ArgumentError, /wrong number of arguments/), m.to_s
        end
      end

      it "cursor_enable, cursor_disable, cursor_push and cursor_pop" do
        expect(written { expect(d.cursor_enable).to equal(d) }).to eq("\e[?12l\e[?25h")
        expect(written { expect(d.cursor_disable).to equal(d) }).to eq("\e[?25l")
        expect(written { expect(d.cursor_push.cursor_pop).to equal(d) }).to eq("\e7\e8")
      end

      it "cursor_yx without a terminal raises DirectError without calling the C function" do
        allow(ffi).to receive(:ncdirect_cursor_yx).and_call_original
        expect(d.can_get_cursor?).to be(false)
        expect { d.cursor_yx }.to raise_error(Notcurses::DirectError, /cursor position/)
        expect(ffi).not_to have_received(:ncdirect_cursor_yx)
      end
    end

    describe "lines and box" do
      it "hline interpolates the colors from channels to the to: colors" do
        out = written { expect(d.hline("-", 5, channels: red, to: blue)).to equal(d) }
        expect(out).to eq("\e[38;2;255;0;0m-\e[38;2;204;0;51m-\e[38;2;153;0;102m-\e[38;2;102;0;153m-" \
                          "\e[38;2;51;0;204m-")
        expect(written { d.hline("=", 3) }).to eq("\e[39m===")
      end

      it "vline goes down one row per character" do
        expect(written { expect(d.vline("|", 3)).to equal(d) }).to eq("|\v\e[1D|\v\e[1D|")
      end

      it "hline and vline reject wide EGCs, dangerous lengths and palette channels" do
        allow(ffi).to receive(:ncdirect_vline_interp).and_call_original
        ["ab", "中", "", "\n", "\t"].each do |egc|
          expect { d.hline(egc, 1) }.to raise_error(ArgumentError), egc.inspect
        end
        expect { d.hline(nil, 1) }.to raise_error(TypeError)
        expect { d.hline("-", 0) }.to raise_error(ArgumentError)
        expect { d.hline("-", Notcurses::Direct::MAX_LINE + 1) }.to raise_error(ArgumentError)
        # with UINT_MAX the C code causes a SIGFPE
        expect { d.vline("|", 0xffff_ffff) }.to raise_error(ArgumentError)
        palette = Notcurses::Channels.new.with_bg_palindex(3)
        expect { d.vline("|", 2, to: palette) }.to raise_error(ArgumentError, /palette/)
        expect(ffi).not_to have_received(:ncdirect_vline_interp)
      end

      it "box draws the predefined styles" do
        {light: "┌──┐", heavy: "┏━━┓", rounded: "╭──╮", double: "╔══╗", ascii: "/--\\"}.each do |set, top|
          out = written { expect(d.box(3, 4, set: set)).to equal(d) }
          expect(out).to start_with(top), set.to_s
        end
        expect(written { d.box(3, 4) }).to eq("┌──┐\e[4D\v│\e[2C│\e[4D\v└──┘")
      end

      it "box accepts 6 characters, colors of the corners, omitted sides and the corner threshold" do
        expect(written { d.box(3, 4, set: "abcdef") }).to eq("aeeb\e[4D\vf\e[2Cf\e[4D\vceed")
        expect(written { d.box(2, 2, ul: red, lr: blue) }).to eq("\e[38;2;255;0;0m┌┐\e[2D\v└\e[38;2;0;0;255m┘")
        out = written { d.box(3, 4, hide: :top, corners: 2) }
        expect(out).not_to include("┌", "┐", "──┐")
        expect(out).to end_with("└──┘")
        expect(written { d.box(3, 4, corners: 3) }).not_to match(/[┌┐└┘]/)
        expect(written { d.box(3, 4, hide: %i[left right]) }).not_to include("│")
      end

      it "box validates the arguments" do
        expect { d.box(1, 4) }.to raise_error(ArgumentError)
        expect { d.box(3, Notcurses::Direct::MAX_LINE + 1) }.to raise_error(ArgumentError)
        expect { d.box(3, 4, set: :dashed) }.to raise_error(ArgumentError, /set/)
        expect { d.box(3, 4, set: "abc") }.to raise_error(ArgumentError)
        expect { d.box(3, 4, set: "ab中def") }.to raise_error(ArgumentError)
        expect { d.box(3, 4, set: "abcde\n") }.to raise_error(ArgumentError)
        expect { d.box(3, 4, hide: [:center]) }.to raise_error(ArgumentError)
        expect { d.box(3, 4, corners: 4) }.to raise_error(ArgumentError)
        expect { d.box(3, 4, ul: Notcurses::Channels.new.with_fg_palindex(1)) }.to raise_error(ArgumentError)
        expect { d.box(3, 4, lr: "blue") }.to raise_error(TypeError)
      end
    end

    describe "capabilities" do
      it "capabilities is a frozen copy, detected_terminal the name of the terminal" do
        caps = d.capabilities
        expect(caps).to be_a(Notcurses::Capabilities).and be_frozen
        expect(caps.colors).to eq(256)
        expect(caps.rgb?).to be(true)
        expect(d.detected_terminal).to eq("xterm-256color")
      end

      it "the can_*? predicates return booleans" do
        %i[can_utf8? can_truecolor? can_change_color? can_fade? can_open_images? can_open_videos? can_halfblock?
          can_quadrant? can_sextant? can_octant? can_braille? can_pixel? can_get_cursor?].each do |m|
          expect(d.public_send(m)).to be(true).or(be(false)), m.to_s
        end
        expect(d.can_utf8?).to be(true)
        expect(d.can_truecolor?).to be(true)
        expect(d.can_open_images?).to be(true)
        expect(d.can_pixel?).to be(false)
        expect(d.can_get_cursor?).to be(false)
      end
    end

    describe "input with drain_input" do
      it "get and readline raise InputError; inputready_fd is a descriptor" do
        expect { d.get(timeout: 0) }.to raise_error(Notcurses::InputError, /drain_input/)
        expect { d.get }.to raise_error(Notcurses::InputError)
        expect { d.readline(prompt: "> ") }.to raise_error(Notcurses::InputError)
        expect(d.inputready_fd).to be >= 0
      end
    end

    describe "images" do
      it "render_image draws an image and returns self" do
        out = written { expect(d.render_image(data_file("onedot.png"), align: :center, blitter: :half)).to equal(d) }
        expect(out).not_to be_empty
        expect(d.render_image(data_file("onedot.png"), scale: :stretch, blitter: ffi::NCBLIT_1x1)).to equal(d)
      end

      it "render_image reports the missing files and validates align, blitter and scale" do
        expect { d.render_image(File.join(@dir, "missing.png")) }.to raise_error(Notcurses::DirectError)
        png = data_file("onedot.png")
        expect { d.render_image(png, align: :unaligned) }.to raise_error(ArgumentError)
        expect { d.render_image(png, blitter: :four_by_one) }.to raise_error(ArgumentError)
        expect { d.render_image(png, blitter: 99) }.to raise_error(ArgumentError)
        expect { d.render_image(png, scale: :zoom) }.to raise_error(ArgumentError)
        expect { d.render_image(nil) }.to raise_error(TypeError)
      end

      it "render_frame returns a Frame that raster draws only once" do
        frame = d.render_frame(data_file("worldmap.png"), max_rows: 10, max_cols: 20)
        expect(frame).to be_a(Notcurses::Direct::Frame)
        expect(frame.dims).to eq([5, 20])
        out = written { expect(frame.raster(align: :center)).to be_nil }
        expect(out.count("\n")).to eq(5)
        expect(frame).to be_closed
        expect { frame.raster }.to raise_error(Notcurses::ClosedError)
        expect { frame.dims }.to raise_error(Notcurses::ClosedError)
      end

      it "raster with an align that is not valid does not consume the frame" do
        frame = d.render_frame(data_file("worldmap.png"), blitter: :ascii, max_rows: 4, max_cols: 8)
        expect { frame.raster(align: :bottom) }.to raise_error(ArgumentError)
        expect(frame).not_to be_closed
        frame.raster(align: :right)
        expect(frame).to be_closed
      end

      it "render_frame reports the errors and validates the arguments" do
        expect { d.render_frame(File.join(@dir, "missing.png")) }.to raise_error(Notcurses::DirectError)
        expect { d.render_frame(data_file("onedot.png"), scale: :none) }.to raise_error(Notcurses::DirectError)
        expect { d.render_frame(data_file("worldmap.png"), max_rows: -1) }.to raise_error(ArgumentError)
        expect { d.render_frame(data_file("worldmap.png"), blitter: :eight_by_one) }.to raise_error(ArgumentError)
      end

      it "Frame#close abandons the frame and is idempotent" do
        frame = d.render_frame(data_file("onedot.png"))
        expect(frame.close).to be_nil
        expect(frame.close).to be_nil
        expect(frame).to be_closed
        expect { frame.raster }.to raise_error(Notcurses::ClosedError)
      end

      it "load_image loads a reusable image with render and geometry" do
        image = d.load_image(data_file("worldmap.png"))
        expect(image).to be_a(Notcurses::Direct::Image)
        geom = image.geometry(d, blitter: :half)
        # rcelly/rcellx depend on LINES/COLUMNS without a tty: they are not checked
        expect(geom.to_h).to include(pixy: 475, pixx: 860, scaley: 2, scalex: 1, blitter: :half)
        expect(geom).to be_a(Notcurses::Visual::Geometry)
        first = image.render(d, blitter: :half)
        second = image.render(d, blitter: :ascii, scale: :stretch)
        expect(first.dims).to eq([22, 80])
        expect(second.dims.first).to be_positive
        first.raster
        second.raster
        expect(image.close).to be_nil
        expect(image.free).to be_nil
        expect(image).to be_closed
        expect { image.render(d) }.to raise_error(Notcurses::ClosedError)
      end

      it "load_image with a block closes the image; Image.open does the same" do
        kept = d.load_image(data_file("onedot.png")) { |image| image }
        expect(kept).to be_closed
        result = Notcurses::Direct::Image.open(d, data_file("onedot.png")) { |image| image.geometry(d).pixx }
        expect(result).to eq(1)
      end

      # ICH-474: an asynchronous exception on the return of ncdirectf_from_file arrived before the wrapper encapsulated
      # the pointer: the image stayed allocated, with the file open.
      it "a Thread#raise on the return of ncdirectf_from_file frees the image created by the C function" do
        freed = []
        allow(ffi).to receive(:ncdirectf_free).and_wrap_original do |m, ptr|
          freed << ptr.address
          m.call(ptr)
        end
        result, created = NcHelpers.raise_at_c_return(:ncdirectf_from_file) do
          d.load_image(data_file("onedot.png")) { :block }
        end
        expect([result, freed]).to eq(["interrupted", created])
        expect(created.first).not_to eq(0)
      end

      # Review of PR #30: render_frame had no spec under an asynchronous exception. The frame cannot be freed (3.0.18
      # has no safe free): render_frame abandons it like Frame#close.
      it "a Thread#raise on the return of ncdirect_render_frame abandons the frame created by the C function" do
        frames = []
        allow(Notcurses::Direct::Frame).to receive(:new).and_wrap_original { |m, *args| m.call(*args).tap { |f| frames << f } }
        png = File.expand_path("../fixtures/visual/rgbw.png", __dir__)
        result, created = NcHelpers.raise_at_c_return(:ncdirect_render_frame) { d.render_frame(png, blitter: :half) }
        expect([result, frames.map { |f| [f.instance_variable_get(:@ptr).address, f.closed?] }]).to eq(["interrupted", [[created.first, true]]])
        expect(created.first).not_to eq(0)
      end

      it "Image reports the errors and validates the arguments" do
        expect { d.load_image(File.join(@dir, "missing.png")) }.to raise_error(Notcurses::DirectError)
        expect { Notcurses::Direct::Image.new(:direct, data_file("onedot.png")) }.to raise_error(TypeError)
        d.load_image(data_file("onedot.png")) do |image|
          expect { image.render(d, scale: :none) }.to raise_error(Notcurses::DirectError)
          expect { image.render(nil) }.to raise_error(TypeError)
          expect { image.geometry(d, blitter: :square) }.to raise_error(ArgumentError)
        end
      end

      it "stream draws all the frames and passes their index to the block" do
        seen = []
        out = written { expect(d.stream(@gif, align: :center) { |i| seen << i }).to equal(d) }
        expect(seen).to eq([0, 1])
        expect(out).not_to be_empty
        expect(d.stream(data_file("onedot.png"), blitter: :ascii)).to equal(d)
      end

      it "stream draws each frame over the previous one: it goes up by the whole height, without CUB" do
        tall = write_tall_two_frame_gif(File.join(@dir, "tall.gif"))
        no_sgr = ->(s) { s.gsub(/\e\[[0-9;]*m/, "") }
        expect(no_sgr.call(written { d.stream(tall, blitter: :ascii, scale: :none) })).to eq(" \n \n \n\e[3A \n \n \n")
        expect(no_sgr.call(written { d.stream(@gif, blitter: :ascii, scale: :none) })).to eq(" \n\e[1A \n")
        centered = written { d.stream(tall, align: :center, blitter: :ascii, scale: :none) }
        expect(no_sgr.call(centered)).to include("\e[3A\e[40G")
      end

      it "stream of a frame as wide as the terminal goes up by the whole height of the frame" do
        sizes = []
        allow_any_instance_of(Notcurses::Direct::Frame).to receive(:dims).and_wrap_original do |m|
          m.call.tap { |dims| sizes << dims }
        end
        allow(ffi).to receive(:ncdirect_cursor_up).and_call_original
        written { d.stream(@gif, blitter: :ascii, scale: :stretch) }
        expect(sizes.size).to eq(2)
        expect(sizes.first[1]).to eq(d.dims[1])
        expect(ffi).to have_received(:ncdirect_cursor_up).once.with(anything, sizes.first[0])
      end

      # ICH-458: stream makes room below the cursor (extra VT and CUU) only for bitmaps. Here the terminal does not have
      # pixel graphics and the C code degrades :pixel to a cell blitter.
      it "stream with blitter: :pixel without pixel graphics goes up as with the cells, without making room" do
        expect(d.can_pixel?).to be(false)
        out = written { d.stream(write_tall_two_frame_gif(File.join(@dir, "tall.gif")), blitter: :pixel, scale: :none) }
        expect(out.scan(/\e\[\d+A/).size).to eq(1)
        expect(out).not_to include("\v")
      end

      # Review of PR #29: before, the return values of the moves that make room below the cursor were ignored, and the
      # stream continued with the frames on different rows.
      it "stream with :pixel raises DirectError if the cursor does not move to make room" do
        tall = write_tall_two_frame_gif(File.join(@dir, "tall.gif")) # 3 rows: fewer than the screen
        allow(ffi).to receive(:ncdirect_check_pixel_support).and_return(1)
        %i[ncdirect_cursor_down ncdirect_cursor_up].each do |move|
          allow(ffi).to receive(move).and_return(-1)
          expect { d.stream(tall, blitter: :pixel, scale: :none) }.to raise_error(Notcurses::DirectError, /#{move}/)
          allow(ffi).to receive(move).and_call_original
        end
      end

      # Review of PR #29 (round 2): the move up between a bitmap frame and the next one ignored the return value of the
      # C function.
      it "stream with :pixel raises DirectError if the cursor does not go back up over the previous frame" do
        tall = write_tall_two_frame_gif(File.join(@dir, "tall.gif"))
        allow(ffi).to receive(:ncdirect_check_pixel_support).and_return(1)
        calls = 0
        # 1: the move up that makes room for the first frame; 2: the one over the first frame, before the second
        allow(ffi).to receive(:ncdirect_cursor_up).and_wrap_original do |original, *args|
          calls += 1
          (calls == 2) ? -1 : original.call(*args)
        end
        expect { d.stream(tall, blitter: :pixel, scale: :none) }.to raise_error(Notcurses::DirectError, /ncdirect_cursor_up/)
        expect(calls).to eq(2)
      end

      it "stream stops with break and closes the image" do
        allow(ffi).to receive(:ncdirect_raster_frame).and_call_original
        allow(ffi).to receive(:ncdirectf_free).and_call_original
        seen = []
        result = d.stream(@gif) do |i|
          seen << i
          break :enough
        end
        expect(result).to eq(:enough)
        expect(seen).to eq([0])
        expect(ffi).to have_received(:ncdirect_raster_frame).once
        expect(ffi).to have_received(:ncdirectf_free).once
      end

      it "stream propagates the exceptions of the block and reports the missing files" do
        expect { d.stream(@gif) { raise "enough" } }.to raise_error(RuntimeError, "enough")
        expect { d.stream(File.join(@dir, "missing.gif")) }.to raise_error(Notcurses::DirectError)
        expect { d.stream(@gif, align: :unaligned) }.to raise_error(ArgumentError)
        expect { d.stream(@gif, scale: :zoom) }.to raise_error(ArgumentError)
      end
    end
  end

  describe "input from a closed stdin" do
    before(:all) { @d = open_direct(drain_input: false) }
    after(:all) { @d&.close }

    it "readline without a terminal raises; get returns EOF, then always the same EOF" do
      expect { @d.readline }.to raise_error(Notcurses::DirectError, /cursor position/)
      expect { @d.get(timeout: -1) }.to raise_error(ArgumentError)
      expect { @d.get(timeout: "soon") }.to raise_error(TypeError)
      ev = @d.get(timeout: 2)
      expect(ev).to be_a(Notcurses::Input)
      expect(ev.id).to eq(Notcurses::Key::EOF)
      allow(Notcurses::FFI).to receive(:ncdirect_get).and_call_original
      expect(@d.get(timeout: 0)).to equal(ev)
      expect(@d.get(timeout: (2**31) - 1)).to equal(ev) # the maximum timeout is valid
      expect { @d.get(timeout: 1e19) }.to raise_error(ArgumentError, /0\.0\.\.2147483647\.0/)
      expect(@d.get).to equal(ev)
      expect(Notcurses::FFI).not_to have_received(:ncdirect_get)
      expect(@d.readline(prompt: "> ")).to be_nil
      expect { @d.get(timeout: -1) }.to raise_error(ArgumentError)
    end
  end

  # ICH-463, as in context_spec.rb: with notcurses 3.0.17 the character split by the read of 8192 bytes blocked the
  # input thread (get stopped at 2730, close without return). The child leaves the session of the terminal, so notcurses
  # does not open /dev/tty, and writes all the bytes before the init.
  describe "input from a pipe with a UTF-8 character split between two reads" do
    it "get returns all the characters and close returns" do
      script = <<~RUBY
        require "notcurses"
        Process.setsid
        r, w = IO.pipe
        w.write("日" * 2731) # 8193 bytes: the first read of 8192 splits the last character
        STDIN.reopen(r)
        d = Notcurses::Direct.open(output: "/dev/null", termtype: "xterm-256color", drain_input: false)
        got = []
        # up to 2731 events within 15 s in total: a slow get under load does not end the loop too early
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 15
        while got.size < 2731 && (left = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)) > 0
          ev = d.get(timeout: left) or break
          got << ev.utf8
        end
        d.close
        puts "\#{got.size} \#{got.uniq.join}"
      RUBY
      output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
      expect(timed_out).to be(false), output
      expect(status).to be_success, output
      expect(output).to eq("2731 日\n")
    end
  end

  describe "Image and Frame after the context is closed" do
    it "the image stays valid and can be closed; the frames that were not drawn become closed" do
      image = nil
      frame = nil
      d = open_direct do |direct|
        image = direct.load_image(data_file("onedot.png"))
        frame = image.render(direct)
        direct
      end
      expect(frame).to be_closed
      expect { frame.raster }.to raise_error(Notcurses::ClosedError)
      expect(image).not_to be_closed
      expect { image.render(d) }.to raise_error(Notcurses::ClosedError)
      expect(image.close).to be_nil
    end
  end

  # ICH-789: Util.ptr_of read value.to_ptr (a Direct with a singleton to_ptr passed the fake pointer to the C function)
  # and Frame#raster used @owner.to_ptr. The to_ptr redefined on the image itself remains the limit of Resource.
  describe "Image with a user Direct (ICH-789)" do
    it "Image, render, geometry and raster use the pointer of the Direct without a redefined to_ptr" do
      d = open_direct
      real = d.to_ptr
      seen = []
      allow(ffi).to receive(:ncdirectf_from_file).and_wrap_original do |m, direct_ptr, path|
        seen << direct_ptr.address
        m.call(direct_ptr, path)
      end
      image = Notcurses::Direct::Image.new(d, data_file("onedot.png"))
      expect(seen).to eq([real.address])
      frame = image.render(d)
      allow(ffi).to receive(:ncdirectf_render) do |direct_ptr, _vptr, _vopts|
        seen << direct_ptr.address
        ::FFI::Pointer::NULL
      end
      allow(ffi).to receive(:ncdirectf_geom) do |direct_ptr, _vptr, _vopts, _g|
        seen << direct_ptr.address
        -1
      end
      fake = ::FFI::MemoryPointer.new(:char, 16)
      d.instance_variable_set(:@fake_ptr, fake)
      d.extend(Module.new { def to_ptr = @fake_ptr })
      expect { image.render(d) }.to raise_error(Notcurses::DirectError, /NULL/)
      expect { image.geometry(d) }.to raise_error(Notcurses::DirectError)
      expect(seen).to eq([real.address, real.address, real.address])
      raster = []
      allow(ffi).to receive(:ncdirect_raster_frame) do |direct_ptr, _fptr, _align|
        raster << direct_ptr.address
        0
      end
      expect(frame.raster).to be_nil
      expect(raster).to eq([real.address])
    ensure
      image&.close
      frame&.close
      d&.close
    end
  end

  # ICH-610: with output: nil Direct reopens the terminal of stdout, or turns off O_NONBLOCK after the init. The tests
  # on a slow terminal are in spec/integration/pty_spec.rb; here are the helpers, with real fds.
  describe "stdout that shares the open file of stdin (ICH-610)" do
    let(:pty) { PTY.open }
    let(:master) { pty.first }
    let(:slave) { pty.last }

    after { [master, slave].each { |io| io.close unless io.closed? } }

    # @return [Integer] the number of an fd that was just closed
    def closed_fd
      reader, writer = IO.pipe
      fd = writer.fileno
      [reader, writer].each(&:close)
      fd
    end

    describe "Util.tty_reopen_path", if: File.directory?("/proc/self/fd") do
      it "returns the path that reopens the same terminal" do
        path = Notcurses::Util.tty_reopen_path(slave.fileno)
        expect(path).to eq("/proc/self/fd/#{slave.fileno}")
        expect(File.readlink(path)).to eq(slave.path)
      end

      it "returns nil for an fd that is not a terminal, closed, read-only or the master of a pty" do
        reader, writer = IO.pipe
        readonly = File.open(slave.path, File::RDONLY | File::NOCTTY)
        expect(Notcurses::Util.tty_reopen_path(writer.fileno)).to be_nil
        expect(Notcurses::Util.tty_reopen_path(closed_fd)).to be_nil
        expect(Notcurses::Util.tty_reopen_path(readonly.fileno)).to be_nil
        expect(Notcurses::Util.tty_reopen_path(master.fileno)).to be_nil
      ensure
        [reader, writer, readonly].each { |io| io&.close }
      end
    end

    describe "Util.undo_nonblock" do
      it "turns off O_NONBLOCK only if it was off before" do
        reader, writer = IO.pipe
        writer.nonblock = false
        before = Notcurses::Util.nonblock?(writer.fileno)
        writer.nonblock = true # like the init of notcurses on the open file of fd 0
        expect(Notcurses::Util.undo_nonblock(writer.fileno, before)).to be(true)
        expect(writer.nonblock?).to be(false)
        writer.nonblock = true
        expect(Notcurses::Util.undo_nonblock(writer.fileno, true)).to be(false)
        expect(Notcurses::Util.undo_nonblock(writer.fileno, nil)).to be(false)
        expect(writer.nonblock?).to be(true)
      ensure
        [reader, writer].each { |io| io&.close }
      end

      it "does nothing with a closed fd" do
        fd = closed_fd
        expect(Notcurses::Util.nonblock?(fd)).to be_nil
        expect(Notcurses::Util.undo_nonblock(fd, false)).to be(false)
      end
    end

    # ncdirect_stop writes the reset to the stdout of the libc: fd 1 goes to /dev/null when stdout is not the output
    describe "#mute_stop?" do
      let(:direct) { described_class.allocate }
      let(:fp) { ::FFI::Pointer.new(1) } # only the comparison with NULL

      def mute_stop?(fp, default_output) = direct.send(:mute_stop?, fp, default_output)

      it "does not move stdout when it is the output, and moves it with an output chosen by the caller" do
        expect(mute_stop?(::FFI::Pointer::NULL, true)).to be(false)
        expect(mute_stop?(fp, false)).to be(true)
      end

      it "with the reopened terminal moves stdout only if fd 1 is no longer a terminal" do
        reader, writer = IO.pipe
        allow(IO).to receive(:for_fd).with(1, autoclose: false).and_return(slave)
        expect(mute_stop?(fp, true)).to be(false)
        allow(IO).to receive(:for_fd).with(1, autoclose: false).and_return(writer)
        expect(mute_stop?(fp, true)).to be(true)
        allow(IO).to receive(:for_fd).with(1, autoclose: false).and_raise(Errno::EBADF)
        expect(mute_stop?(fp, true)).to be(false)
      ensure
        [reader, writer].each { |io| io&.close }
      end
    end
  end

  # ICH-612: the Ruby IO on the fd of the output, for the long writes without
  # the GVL
  describe "#output_io" do
    let(:direct) { described_class.allocate }

    it "opens the fd of the FILE* for binary writing, without closing it; with a NULL FILE* fd 1" do
      fp = ffi.fopen(File::NULL, "w")
      io = direct.send(:output_io, fp)
      expect([io.fileno, io.sync, io.autoclose?, io.binmode?]).to eq([ffi.fileno(fp), true, false, true])
      expect(direct.send(:output_io, ::FFI::Pointer::NULL).fileno).to eq(1)
    ensure
      ffi.fclose(fp)
    end

    it "returns nil if the fd is not found or is not open for writing: the writes stay on fputs" do
      fp = ffi.fopen(File::NULL, "r")
      expect(direct.send(:output_io, fp)).to be_nil
      allow(ffi).to receive(:fileno).and_return(-1)
      expect(direct.send(:output_io, fp)).to be_nil
    ensure
      ffi.fclose(fp)
    end
  end
end
