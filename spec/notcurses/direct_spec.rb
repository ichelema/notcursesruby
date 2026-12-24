# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/direct.h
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

  describe "ciclo di vita" do
    it "open con un blocco restituisce il valore del blocco e chiude il contesto" do
      direct = nil
      result = open_direct do |d|
        direct = d
        expect(Notcurses.active_context).to equal(d)
        expect(d.pid).to eq(Process.pid)
        :fatto
      end
      expect(result).to eq(:fatto)
      expect(direct).to be_closed
      expect(Notcurses.active_context).to be_nil
    end

    it "open chiude il contesto anche se il blocco solleva" do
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

    it "close è idempotente, stop è un alias, e dopo la chiusura ogni metodo solleva ClosedError" do
      d = open_direct
      expect(d.close).to be_nil
      expect(d.stop).to be_nil
      expect(d).to be_closed
      expect(Notcurses.active_context).to be_nil
      expect(d.inspect).to include("chiuso")
      png = "mai-letta.png" # ClosedError comes before the read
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

    it "un Direct attivo impedisce un secondo Direct e un Context senza chiamare il C" do
      open_direct do |d|
        allow(ffi).to receive(:ncdirect_init).and_call_original
        allow(ffi).to receive(:ncdirect_core_init).and_call_original
        allow(ffi).to receive(:notcurses_init).and_call_original
        expect { open_direct }.to raise_error(Notcurses::InitError, /Direct è già attivo/)
        expect { open_direct(core: true) }.to raise_error(Notcurses::InitError, /già attivo/)
        expect { NcHelpers.open_context }.to raise_error(Notcurses::InitError, /Direct è già attivo/)
        expect(ffi).not_to have_received(:ncdirect_init)
        expect(ffi).not_to have_received(:ncdirect_core_init)
        expect(ffi).not_to have_received(:notcurses_init)
        expect(Notcurses.active_context).to equal(d)
      end
      expect(Notcurses.active_context).to be_nil
    end

    it "un Context attivo impedisce un Direct senza chiamare il C" do
      NcHelpers.open_context do |nc|
        allow(ffi).to receive(:ncdirect_init).and_call_original
        expect { open_direct }.to raise_error(Notcurses::InitError, /Context è già attivo/)
        expect(ffi).not_to have_received(:ncdirect_init)
        expect(Notcurses.active_context).to equal(nc)
      end
      open_direct { |d| expect(d).not_to be_closed }
    end

    it "con un termtype inesistente solleva InitError e ripristina TERM" do
      before = ENV.fetch("TERM", nil)
      expect { open_direct(termtype: "terminale-inesistente-xyz") }.to raise_error(Notcurses::InitError)
      expect(ENV.fetch("TERM", nil)).to eq(before)
      expect(Notcurses.active_context).to be_nil
      open_direct { |d| expect(d).not_to be_closed }
    end

    # ICH-226: the internal thread of the init had report_on_exception enabled, and an error of the C call also ended up
    # on stderr.
    it "un errore nel thread di init arriva al chiamante senza scrivere su stderr e libera il registro" do
      allow(ffi).to receive(:ncdirect_init).and_raise(RuntimeError, "boom")
      expect do
        expect { open_direct }.to raise_error(RuntimeError, "boom")
      end.not_to output.to_stderr
      expect(Notcurses.active_context).to be_nil
    end

    # Review of PR #30: an asynchronous exception on the return of open_output, before the assignment of the FILE*, left
    # the output file open.
    it "un Thread#raise al ritorno di open_output non lascia aperto il file dell'output" do
      Dir.mktmpdir do |dir|
        fds = NcHelpers.open_fd_count
        result, = NcHelpers.raise_at_c_return(:open_output, event: :return) do
          open_direct(output: File.join(dir, "out"))
        end
        expect([result, NcHelpers.open_fd_count, Notcurses.active_context]).to eq(["interrotto", fds, nil])
      end
    end

    # Review of PR #30: an error inside the rollback of the init thread (here after the real stop of the C code) must
    # leave neither the registry occupied nor the output file open. TERM too, which the C code has already changed with
    # termtype:, goes back to what it was. ICH-577: the error of the rollback replaced the exception of the caller
    # (Thread#join raised it again).
    [RuntimeError, Interrupt].each do |error|
      it "un errore nel rollback del thread di init lascia al chiamante il suo #{error}, libera il registro e " \
         "non scrive su stderr" do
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
            .to eq(["interrotto", fds, nil, "vt100"])
        end
      ensure
        ENV["TERM"] = term
      end
    end

    # ICH-577: with the NULL pointer the rollback stops nothing, but it closes the FILE* of the output; an error there
    # replaced the InitError.
    it "un errore nel rollback dopo un init NULL lascia al chiamante l'InitError e libera il registro" do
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

    it "valida le opzioni prima di avviare notcurses" do
      allow(ffi).to receive(:ncdirect_init).and_call_original
      expect { open_direct(output: 42) }.to raise_error(TypeError)
      expect { open_direct(output: ::FFI::Pointer::NULL) }.to raise_error(ArgumentError)
      expect { open_direct(termtype: 42) }.to raise_error(TypeError)
      expect { open_direct(core: "no") }.to raise_error(TypeError)
      expect { open_direct(drain_input: nil) }.to raise_error(TypeError)
      expect { open_direct(verbose: 1) }.to raise_error(TypeError)
      expect { open_direct(release_gvl: 1) }.to raise_error(TypeError)
      expect { open_direct(colori: true) }.to raise_error(ArgumentError)
      expect { open_direct(output: "/percorso/inesistente/out") }.to raise_error(Notcurses::InitError, /fopen/)
      expect(ffi).not_to have_received(:ncdirect_init)
      expect(Notcurses.active_context).to be_nil
    end

    # ICH-789: check_output! called output.class in the message and open_output called output.is_a?(FFI::Pointer) and
    # nil?: a user object could claim to be a FILE* and reach the C code (SIGSEGV in close).
    it "rifiuta un output dell'utente senza chiamarne i metodi" do
      hostile = NcHelpers::Hostile.new(is_a?: true)
      expect { open_direct(output: hostile) }
        .to raise_error(TypeError, "output deve essere nil, String o ::FFI::Pointer (FILE*), non NcHelpers::Hostile")
      expect(hostile.calls).to be_empty
      expect(Notcurses.active_context).to be_nil
    end

    # ICH-789: a user String that claims to be an FFI::Pointer with is_a? was passed to the C function as a FILE*. In a
    # child process: before the fix the init accepted the object and close caused a SIGSEGV.
    it "tratta una String dell'utente che si dichiara FFI::Pointer come percorso, senza chiamarne nil? o is_a?" do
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
    it "fopen mostra i byte originali dell'output senza chiamare il suo inspect" do
      path = NcHelpers::RecordingString.new("/percorso/inesistente/\u00e9/out".b)
      def path.inspect = raise("inspect dell'utente")
      expect { open_direct(output: path) }.to raise_error(Notcurses::InitError) do |error|
        expect(error.message).to include('fopen("/percorso/inesistente/\xC3\xA9/out", "w") fallita')
      end
      expect(path.calls).to be_empty
      expect(Notcurses.active_context).to be_nil
    end

    it "passa al C i flag NCDIRECT_OPTION_* delle opzioni" do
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

    it "core: true usa ncdirect_core_init" do
      allow(ffi).to receive(:ncdirect_core_init).and_call_original
      open_direct(core: true) { |d| expect(d.dims).to eq([24, 80]) }
      expect(ffi).to have_received(:ncdirect_core_init).once
    end

    it "accetta un FILE* del chiamante e non lo chiude" do
      fp = ffi.fopen("/dev/null", "w")
      open_direct(output: fp) { |d| d.putstr("x").flush }
      # if the wrapper had closed it, this would be a second fclose
      expect(ffi.fclose(fp)).to eq(0)
    end

    it "close riporta colori e stili ai default sull'output prima di ncdirect_stop" do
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
    it 'close con output: su un file non scrive niente sullo stdout del processo (prima: "\e[39;49m\e(B\e[m")' do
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
    it "close con output: su un file conserva il testo nel buffer dello stdout della libc (prima: perso)" do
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
      "$stdout chiuso" => ['$stdout = File.open(File::NULL, "w"); $stdout.close', 'STDOUT.write("after\\n")',
        "after\n", ""],
      # $stdout without flush: before, close raised NoMethodError
      "$stdout senza flush" => ["w = Object.new; def w.write(*) = 0; $stdout = w", 'STDOUT.write("after\\n")',
        "after\n", ""],
      # FD_CLOEXEC of fd 1: before, reopen removed it
      "close_on_exec" => ["STDOUT.close_on_exec = true", 'STDOUT.write("after " + STDOUT.close_on_exec?.to_s + "\\n")',
        "after true\n", ""],
      # fd 1 closed (with close of the libc: STDOUT.close does not close the fds from 0 to 2): fopen gives fd 1 to the
      # output, and before, the restore after fclose raised Errno::EBADF; after close fd 1 is closed again
      "fd 1 chiuso" => ["module C; extend FFI::Library; ffi_lib FFI::Library::LIBC; " \
                        "attach_function :close, [:int], :int; end; C.close(1)",
        'STDERR.write(begin; IO.for_fd(1, autoclose: false).stat; "aperto"; rescue Errno::EBADF; "chiuso"; end)',
        nil, "chiuso"]
    }.each do |name, (setup, check, out, err)|
      it "close con output: su un file e #{name} non scrive il reset sullo stdout e non solleva" do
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
    it "close con output: su un file e il fd 1 in sola lettura solleva DirectError senza crash (prima: SIGSEGV)" do
      Dir.mktmpdir do |dir|
        script = <<~RUBY
          require 'notcurses'
          require 'fcntl'
          d = Notcurses::Direct.new(output: #{File.join(dir, "out").dump}, termtype: 'xterm-256color', drain_input: true)
          begin
            d.close
            STDERR.write('nessun errore ')
          rescue Notcurses::DirectError
            STDERR.write('DirectError ')
          end
          mode = IO.for_fd(1, autoclose: false).fcntl(Fcntl::F_GETFL) & Fcntl::O_ACCMODE
          STDERR.write("\#{Notcurses.active_context.nil? ? 'libero' : 'occupato'} \#{mode == Fcntl::O_RDONLY ? 'rdonly' : mode}")
        RUBY
        err = File.join(dir, "stderr")
        readonly = File.open(File::NULL, "r")
        pid = spawn(RbConfig.ruby, "-I", DirectSpecHelpers::LIB_DIR, "-e", script, in: File::NULL, out: readonly, err: err)
        readonly.close
        _, status = Process.wait2(pid)
        expect([status.termsig, status.exitstatus, File.read(err).lines.last]).to eq([nil, 0, "DirectError libero rdonly"])
      end
    end

    # Review of PR #73: a -1 from dup2 becomes a SystemCallError. While fd 1 is moved the error stays ignored and the
    # stop happens with fd 1 in its place: the reset of the C code arrives on stdout. While fd 1 is restored the error
    # comes out of close, the outer ensure of release_native! puts fd 1 back and the registry is freed anyway (before,
    # it stayed occupied, and every later Direct.open raised InitError). dup2 fails only once, at call number FAIL, with
    # an fd that is not valid passed to the libc: the errno of the exception is the real one (EBADF), not an old one.
    {
      "nello spostamento del fd 1" => ["1", "nessun errore", "before\n\e[39;49m\e(B\e[mafter\n"],
      "nel ripristino del fd 1" => ["2", "Errno::EBADF dup2", "before\nafter\n"]
    }.each do |name, (fail_at, err, out)|
      it "con output: su un file un -1 di dup2 #{name} dà #{err}, libera il registro e lascia lo stdout al suo posto" do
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
              STDERR.write('nessun errore')
            rescue SystemCallError => e
              STDERR.write("\#{e.class} \#{e.message[/dup2/]}")
            end
            STDERR.write(Notcurses.active_context.nil? ? ' libero' : ' occupato')
            Notcurses::Direct.open(output: #{File.join(dir, "out2").dump}, termtype: 'xterm-256color', drain_input: true) { nil }
            STDERR.write(' riaperto')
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
          expect([status&.exitstatus, File.read(stderr)]).to eq([0, "#{err} libero riaperto"]), name
          expect(File.binread(stdout)).to eq(out), name
        end
      end
    end

    # Review of PR #29: a second close that does not do the stop (lost claim) put fd 1 back while the first one was
    # about to call ncdirect_stop, and the reset arrived on stdout.
    # Review of PR #29 (round 2): an asynchronous exception delivered between the restore of fd 1 and mark_closed! left
    # the registry occupied after the stop of the C code: every later Direct.open raised InitError.
    it "un Thread#raise durante il ripristino dello stdout non lascia occupato il registro" do
      Dir.mktmpdir do |dir|
        script = <<~RUBY
          require 'notcurses'
          d = Notcurses::Direct.new(output: #{File.join(dir, "out").dump}, termtype: 'xterm-256color', drain_input: true)
          paused = Queue.new
          resume = Queue.new
          tp = TracePoint.new(:c_return) do |t|
            next unless t.method_id == :dup2 && Thread.current[:pausa] && !Thread.current[:fatto]
            Thread.current[:fatto] = true if (Thread.current[:dup2] = Thread.current[:dup2].to_i + 1) == 2
            next unless Thread.current[:fatto] # the second dup2: the one of unmute_stdout!
            paused << true
            resume.pop
          end
          tp.enable
          a = Thread.new do
            Thread.current[:pausa] = true
            d.close
          rescue RuntimeError
            nil
          end
          paused.pop
          a.raise(RuntimeError, 'interrotto')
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
    it "un secondo Thread#raise durante il ripristino dello stdout nel rollback dell'init completa il rollback" do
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
            'nessuna'
          rescue Interrupt => e
            e.message
          end
          paused.pop # the caller is at the return of ready.pop
          a.raise(Interrupt, 'primo') # it leaves the wait of the TracePoint at once and enters the ensure of new
          paused.pop # the init thread is stopped halfway through the rollback, the caller waits in the join
          a.raise(Interrupt, 'secondo') # the caller leaves the wait
          result = a.value
          busy = Notcurses.active_context.class
          resume << true # the rollback resumes
          200.times { Notcurses.active_context.nil? ? break : sleep(0.01) }
          tp.disable
          same_fds = Dir.children(#{NcHelpers::FD_DIR.dump}).size == fds # FILE* of the output and copy of fd 1 closed
          STDERR.write([result, busy, Notcurses.active_context.inspect, ENV['TERM'], stdout_ino.call == fd1, same_fds].inspect)
          Notcurses::Direct.open(output: #{File.join(dir, "out2").dump}, termtype: 'xterm-256color', drain_input: true) { nil }
          STDERR.write(' riaperto')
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
        expect([status&.exitstatus, File.read(err)]).to eq([0, '["secondo", Notcurses::Direct, "nil", "vt100", true, true] riaperto'])
      end
    end

    it "un close concorrente che non fa lo stop non rimette lo stdout prima dello stop dell'altro" do
      Dir.mktmpdir do |dir|
        stdout = File.join(dir, "stdout")
        script = <<~RUBY
          require 'notcurses'
          d = Notcurses::Direct.new(output: #{File.join(dir, "out").dump}, termtype: 'xterm-256color', drain_input: true)
          paused = Queue.new
          resume = Queue.new
          tp = TracePoint.new(:return) do |t|
            next unless t.method_id == :mute_stdout! && Thread.current[:pausa]
            paused << true
            resume.pop
          end
          tp.enable
          a = Thread.new { Thread.current[:pausa] = true; d.close }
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

    it "un Direct rimasto aperto viene chiuso all'uscita del processo (at_exit)" do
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

  describe "con un contesto su file" do
    before(:all) do
      @dir = Dir.mktmpdir
      @path = File.join(@dir, "out")
      @gif = write_two_frame_gif(File.join(@dir, "due.gif"))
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
    describe "oggetti dell'utente (ICH-780)" do
      let(:liar) { NcHelpers::Hostile.new(nil?: true, is_a?: true) }

      it "print_aligned e move_cursor rifiutano coordinate che si dichiarano nil senza chiamarne i metodi" do
        expect { d.print_aligned("a", y: liar) }.to raise_error(TypeError, /y deve essere Integer/)
        expect { d.move_cursor(y: liar) }.to raise_error(TypeError, /y deve essere Integer/)
        expect { d.move_cursor(x: liar) }.to raise_error(TypeError, /x deve essere Integer/)
        expect(liar.calls).to be_empty
      end

      # by contract float! calls is_a?, real? and to_f of the argument (ICH-773): with no pointers in hand
      it "get valida un timeout che si dichiara nil" do
        expect { d.get(timeout: liar) }.to raise_error(TypeError, /timeout deve essere un numero reale/)
        expect(liar.calls).not_to include(:nil?)
      end

      it "putstr usa il valore di una sottoclasse di Channels senza chiamarne value" do
        value = Notcurses::Channels.rgb(1, 2, 3, 4, 5, 6).value
        sub = Class.new(Notcurses::Channels) { def value = raise("value dell'utente") }.new(value: value)
        expected = written { d.putstr("x", channels: Notcurses::Channels.new(value: value)) }
        d.putstr("", channels: 0)
        expect(written { d.putstr("x", channels: sub) }).to eq(expected)
      end
    end

    # ICH-789: styles= and on_styles copy the list with Array.new before reduce; box copies hide with Util.array! and
    # rejects to_ary; the messages use Util.shown. Before, methods of the argument ran after to_ptr and with reduce or |
    # a user object reached the C code as a mask.
    describe "oggetti dell'utente (ICH-789)" do
      it "styles= e on_styles copiano la lista senza chiamare reduce della sottoclasse" do
        list = Class.new(Array) do
          attr_reader :calls

          def initialize(items)
            super
            @calls = []
          end

          def reduce(...)
            @calls << :reduce
            raise "reduce dell'utente"
          end
        end.new([:bold])
        expect(written { d.styles = list }).to eq("\e[1m")
        expect(d.on_styles(list)).to equal(d)
        expect(list.calls).to be_empty
      end

      it "box copia hide dal core senza chiamare reduce né | e passa al C una maschera Integer" do
        mask = Class.new do
          def |(_other) = raise("| dell'utente")
          def to_int = raise("to_int dell'utente")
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

      it "box rifiuta un oggetto con to_ary per hide senza chiamarlo" do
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

      it "box e box_chars mostrano i byte originali di set e non chiamano il suo inspect" do
        set = NcHelpers::RecordingString.new("\u00e9\u00e9\u00e9".b)
        def set.inspect = raise("inspect dell'utente")
        expect { d.box(2, 4, set: set) }
          .to raise_error(ArgumentError, /set = "\\xC3\\xA9\\xC3\\xA9\\xC3\\xA9"/)
        expect(set.calls).to be_empty

        hostile = NcHelpers::Hostile.new
        expect { d.box(2, 4, set: hostile) }.to raise_error(ArgumentError, /set = #<NcHelpers::Hostile>/)
        expect(hostile.calls).to be_empty
      end
    end

    describe "colori" do
      it "set_fg_rgb, set_bg_rgb, set_fg_rgb24 e set_bg_rgb24 scrivono colori RGB e restituiscono self" do
        expect(written { expect(d.set_fg_rgb(1, 2, 3)).to equal(d) }).to eq("\e[38;2;1;2;3m")
        expect(written { expect(d.set_bg_rgb(4, 5, 6)).to equal(d) }).to eq("\e[48;2;4;5;6m")
        expect(written { expect(d.set_fg_rgb24(0x102030)).to equal(d) }).to eq("\e[38;2;16;32;48m")
        expect(written { expect(d.set_bg_rgb24(0x405060)).to equal(d) }).to eq("\e[48;2;64;80;96m")
      end

      it "set_fg_palindex e set_bg_palindex usano la palette" do
        expect(written { d.set_fg_palindex(5).set_bg_palindex(7) }).to eq("\e[35m\e[47m")
        expect(written { d.set_fg_palindex(200).set_bg_palindex(200) }).to eq("\e[38;5;200m\e[48;5;200m")
      end

      it "set_fg_default e set_bg_default tornano ai colori del terminale" do
        d.set_fg_rgb(9, 9, 9).set_bg_rgb(8, 8, 8)
        expect(written { expect(d.set_fg_default.set_bg_default).to equal(d) }).to eq("\e[39m\e[49m")
        expect(written { d.set_fg_default }).to eq("")
      end

      it "rifiuta componenti, valori e indici fuori intervallo" do
        expect { d.set_fg_rgb(256, 0, 0) }.to raise_error(ArgumentError)
        expect { d.set_bg_rgb(0, -1, 0) }.to raise_error(ArgumentError)
        expect { d.set_fg_rgb("1", 0, 0) }.to raise_error(TypeError)
        expect { d.set_fg_rgb24(0x1000000) }.to raise_error(ArgumentError)
        expect { d.set_bg_rgb24(nil) }.to raise_error(TypeError)
        expect { d.set_fg_palindex(256) }.to raise_error(ArgumentError)
        expect { d.set_bg_palindex(-1) }.to raise_error(ArgumentError)
      end

      it "palette_size restituisce i colori del terminale" do
        expect(d.palette_size).to eq(256)
      end
    end

    describe "stili" do
      it "supported_styles elenca gli stili di xterm-256color" do
        expect(d.supported_styles).to contain_exactly(:italic, :underline, :bold, :struck)
      end

      it "styles=, on_styles e off_styles cambiano gli stili attivi letti da styles, come in Plane" do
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

      it "rifiuta gli stili non supportati prima della chiamata C" do
        allow(ffi).to receive(:ncdirect_set_styles).and_call_original
        expect { d.styles = :undercurl }.to raise_error(ArgumentError, /undercurl/)
        expect { d.on_styles(0x8000) }.to raise_error(ArgumentError, /0x8000/)
        expect { d.on_styles(:bold, :undercurl) }.to raise_error(ArgumentError, /undercurl/)
        expect { d.styles = :lampeggiante }.to raise_error(ArgumentError)
        expect { d.styles = "bold" }.to raise_error(TypeError)
        expect(ffi).not_to have_received(:ncdirect_set_styles)
        expect(d.off_styles(:undercurl)).to equal(d)
      end
    end

    describe "output" do
      it "putstr scrive il testo con i colori di channels e restituisce self" do
        d.set_fg_rgb(1, 1, 1)
        expect(written { expect(d.putstr("ciao")).to equal(d) }).to eq("\e[39mciao")
        expect(written { d.putstr("rosso", channels: red) }).to eq("\e[38;2;255;0;0mrosso")
        expect(written { d.putstr("ancora", channels: red.value) }).to eq("ancora")
      end

      it "putstr valida testo e canali" do
        expect { d.putstr(nil) }.to raise_error(TypeError)
        expect { d.putstr("a\0b") }.to raise_error(ArgumentError)
        expect { d.putstr("x", channels: "rosso") }.to raise_error(TypeError)
        expect { d.putstr("x", channels: -1) }.to raise_error(ArgumentError)
      end

      it "putegc scrive solo il primo EGC e ne restituisce colonne e byte" do
        expect(written { expect(d.putegc("中x")).to eq([2, 3]) }).to eq("中")
        expect(d.putegc("e\u0301x")).to eq([1, 3]) # e + combining accent: an EGC of 3 bytes
        expect(d.putegc("")).to eq([0, 0])
        expect { d.putegc("\x01") }.to raise_error(ArgumentError, /controllo/)
        expect { d.putegc(nil) }.to raise_error(TypeError)
      end

      it "putegc con una sequenza ZWJ scrive solo il primo EGC" do
        family = [0x1F468, 0x200D, 0x1F469, 0x200D, 0x1F467].pack("U*") # one grapheme: 2 columns, 18 bytes
        expect(written { expect(d.putegc("#{family}xyz")).to eq([2, 18]) }).to eq(family)
        expect(written { expect(d.putegc("x#{family}")).to eq([1, 1]) }).to eq("x")
        expect(written { d.putegc("#{family}\x01x") }).to eq(family)
      end

      it "print_aligned allinea il testo sulla riga y e restituisce le colonne (sull'output, non su stdout)" do
        expect(written { expect(d.print_aligned("ciao", y: 2, align: :right)).to eq(4) }).to eq("\e[3;77Hciao")
        expect(written { d.print_aligned("ciao", y: 2, align: :center) }).to eq("\e[3;39Hciao")
        expect(written { d.print_aligned("ciao") }).to eq("\e[1Gciao")
        expect(written { d.print_aligned("x" * 100, y: 1, align: :right) }).to eq("\e[2;1H#{"x" * 100}")
        expect(written { d.print_aligned("中", y: 0, align: :right, channels: red) })
          .to eq("\e[1;79H\e[38;2;255;0;0m中")
      end

      it "print_aligned misura le sequenze ZWJ con il testo che le segue" do
        family = [0x1F468, 0x200D, 0x1F469, 0x200D, 0x1F467].pack("U*")
        dev = [0x1F469, 0x200D, 0x1F4BB].pack("U*")
        expect(written { expect(d.print_aligned("#{family} abc", y: 0, align: :right)).to eq(6) })
          .to eq("\e[1;75H#{family} abc")
        expect(written { d.print_aligned("#{family} abc", y: 0, align: :center) }).to eq("\e[1;38H#{family} abc")
        expect(written { expect(d.print_aligned("abc #{dev}", y: 0, align: :right)).to eq(6) })
          .to eq("\e[1;75Habc #{dev}")
        expect { d.print_aligned("#{family}\x01x") }.to raise_error(ArgumentError, /controllo/)
      end

      it "print_aligned valida gli argomenti" do
        expect { d.print_aligned("x", align: :unaligned) }.to raise_error(ArgumentError)
        expect { d.print_aligned("x", align: :top) }.to raise_error(ArgumentError)
        expect { d.print_aligned("a\x01") }.to raise_error(ArgumentError, /controllo/)
        expect { d.print_aligned("x", y: -1) }.to raise_error(ArgumentError)
        expect { d.print_aligned(:x) }.to raise_error(TypeError)
      end

      it "flush svuota il buffer e restituisce self" do
        d.putstr("buffer")
        expect(d.flush).to equal(d)
        expect(File.binread(@path)).to end_with("buffer")
      end

      # ICH-612: over LONG_WRITE bytes, with the gate free, the text goes to the fd of the output from Ruby, without the
      # GVL, and only "" for the colors reaches the C function. Plane.computing_elsewhere? is pinned: in the rspec
      # process another thread can be in the "run" state. The examples with the slow terminal are in
      # spec/integration/gvl_spec.rb.
      describe "scrittura lunga senza GVL" do
        let(:long) { "L" * (described_class::LONG_WRITE + 1) }

        before do
          allow(Notcurses::Plane).to receive(:computing_elsewhere?).and_return(false)
          allow(ffi).to receive(:ncdirect_putstr).and_call_original
        end

        it "putstr svuota il buffer, poi scrive i colori e il testo sul descrittore, senza flush" do
          d.flush
          start = File.size(@path)
          d.putstr("prima")
          expect(d.putstr(long, channels: red)).to equal(d)
          expect(File.binread(@path, nil, start)).to eq("prima\e[38;2;255;0;0m#{long}")
          expect(written { d.putstr("dopo", channels: red) }).to eq("dopo")
          expect(ffi).to have_received(:ncdirect_putstr).with(anything, red.value, "")
          expect(ffi).not_to have_received(:ncdirect_putstr).with(anything, anything, long)
        end

        it "print_aligned scrive il testo lungo sul descrittore dopo lo spostamento del cursore" do
          expect(written { expect(d.print_aligned(long, y: 1)).to eq(long.size) }).to eq("\e[2;1H#{long}")
          expect(ffi).not_to have_received(:ncdirect_putstr).with(anything, anything, long)
        end

        it "tiene il GVL, con fputs, fino a LONG_WRITE byte, con un thread che calcola e con la porta occupata" do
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

        it "un errore della scrittura sul descrittore diventa DirectError, e la scrittura dopo riesce" do
          out = d.instance_variable_get(:@out)
          allow(out).to receive(:write).and_raise(Errno::EPIPE)
          expect { d.putstr(long) }.to raise_error(Notcurses::DirectError, /output fallita \(Errno::EPIPE/)
          allow(out).to receive(:write).and_call_original
          expect(written { d.putstr(long) }).to eq(long)
        end

        # Minimal scheduler that counts the calls to the wait and write hooks. In a non-blocking Fiber IO#wait_readable
        # and IO#write go through the hooks (the positive test, before the putstr); the gate of Guard runs in
        # Util.blocking, and the wait and the write of the long path do not go through them. tty? is pinned to true: the
        # output of these specs is a file, and the wait applies only to a terminal.
        it "sotto un Fiber scheduler non passa dagli hook io_wait e io_write" do
          scheduler = Class.new do
            attr_reader :calls

            def initialize = @calls = {io_wait: 0, io_write: 0}

            def io_write(io, buffer, _length, offset = 0)
              @calls[:io_write] += 1
              io.write_nonblock(buffer.get_string(offset))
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

    describe "schermo e cursore" do
      it "dims restituisce 24x80 senza un terminale" do
        expect(d.dims).to eq([24, 80])
      end

      it "clear pulisce lo schermo" do
        expect(written { expect(d.clear).to equal(d) }).to eq("\e[H\e[2J")
      end

      it "move_cursor sposta il cursore su uno o due assi; senza argomenti non fa nulla" do
        expect(written { expect(d.move_cursor(y: 3, x: 4)).to equal(d) }).to eq("\e[4;5H")
        expect(written { d.move_cursor(x: 7) }).to eq("\e[8G")
        allow(ffi).to receive(:ncdirect_cursor_move_yx).and_call_original
        expect(written { expect(d.move_cursor).to equal(d) }).to eq("")
        expect(ffi).not_to have_received(:ncdirect_cursor_move_yx)
      end

      it "move_cursor(y:) senza un terminale che riporti il cursore solleva invece di perdere la colonna" do
        expect { d.move_cursor(y: 5) }.to raise_error(Notcurses::DirectError, /colonna/)
        expect { d.move_cursor(y: -1, x: 0) }.to raise_error(ArgumentError)
        expect { d.move_cursor(x: 2**31) }.to raise_error(ArgumentError)
        expect { d.move_cursor(x: "a") }.to raise_error(TypeError)
      end

      it "cursor_up, cursor_down, cursor_left e cursor_right spostano di count (default 1)" do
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

      it "cursor_enable, cursor_disable, cursor_push e cursor_pop" do
        expect(written { expect(d.cursor_enable).to equal(d) }).to eq("\e[?12l\e[?25h")
        expect(written { expect(d.cursor_disable).to equal(d) }).to eq("\e[?25l")
        expect(written { expect(d.cursor_push.cursor_pop).to equal(d) }).to eq("\e7\e8")
      end

      it "cursor_yx senza un terminale solleva DirectError senza chiamare il C" do
        allow(ffi).to receive(:ncdirect_cursor_yx).and_call_original
        expect(d.can_get_cursor?).to be(false)
        expect { d.cursor_yx }.to raise_error(Notcurses::DirectError, /cursore/)
        expect(ffi).not_to have_received(:ncdirect_cursor_yx)
      end
    end

    describe "linee e box" do
      it "hline interpola i colori da channels a to" do
        out = written { expect(d.hline("-", 5, channels: red, to: blue)).to equal(d) }
        expect(out).to eq("\e[38;2;255;0;0m-\e[38;2;204;0;51m-\e[38;2;153;0;102m-\e[38;2;102;0;153m-" \
                          "\e[38;2;51;0;204m-")
        expect(written { d.hline("=", 3) }).to eq("\e[39m===")
      end

      it "vline scende di una riga per carattere" do
        expect(written { expect(d.vline("|", 3)).to equal(d) }).to eq("|\v\e[1D|\v\e[1D|")
      end

      it "hline e vline rifiutano EGC larghi, lunghezze pericolose e canali a palette" do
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

      it "box disegna gli stili predefiniti" do
        {light: "┌──┐", heavy: "┏━━┓", rounded: "╭──╮", double: "╔══╗", ascii: "/--\\"}.each do |set, top|
          out = written { expect(d.box(3, 4, set: set)).to equal(d) }
          expect(out).to start_with(top), set.to_s
        end
        expect(written { d.box(3, 4) }).to eq("┌──┐\e[4D\v│\e[2C│\e[4D\v└──┘")
      end

      it "box accetta 6 caratteri, colori degli angoli, lati omessi e soglia degli angoli" do
        expect(written { d.box(3, 4, set: "abcdef") }).to eq("aeeb\e[4D\vf\e[2Cf\e[4D\vceed")
        expect(written { d.box(2, 2, ul: red, lr: blue) }).to eq("\e[38;2;255;0;0m┌┐\e[2D\v└\e[38;2;0;0;255m┘")
        out = written { d.box(3, 4, hide: :top, corners: 2) }
        expect(out).not_to include("┌", "┐", "──┐")
        expect(out).to end_with("└──┘")
        expect(written { d.box(3, 4, corners: 3) }).not_to match(/[┌┐└┘]/)
        expect(written { d.box(3, 4, hide: %i[left right]) }).not_to include("│")
      end

      it "box valida gli argomenti" do
        expect { d.box(1, 4) }.to raise_error(ArgumentError)
        expect { d.box(3, Notcurses::Direct::MAX_LINE + 1) }.to raise_error(ArgumentError)
        expect { d.box(3, 4, set: :tratteggiato) }.to raise_error(ArgumentError, /set/)
        expect { d.box(3, 4, set: "abc") }.to raise_error(ArgumentError)
        expect { d.box(3, 4, set: "ab中def") }.to raise_error(ArgumentError)
        expect { d.box(3, 4, set: "abcde\n") }.to raise_error(ArgumentError)
        expect { d.box(3, 4, hide: [:centro]) }.to raise_error(ArgumentError)
        expect { d.box(3, 4, corners: 4) }.to raise_error(ArgumentError)
        expect { d.box(3, 4, ul: Notcurses::Channels.new.with_fg_palindex(1)) }.to raise_error(ArgumentError)
        expect { d.box(3, 4, lr: "blu") }.to raise_error(TypeError)
      end
    end

    describe "capacità" do
      it "capabilities è una copia congelata, detected_terminal il nome del terminale" do
        caps = d.capabilities
        expect(caps).to be_a(Notcurses::Capabilities).and be_frozen
        expect(caps.colors).to eq(256)
        expect(caps.rgb?).to be(true)
        expect(d.detected_terminal).to eq("xterm-256color")
      end

      it "le predicate can_*? restituiscono booleani" do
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

    describe "input con drain_input" do
      it "get e readline sollevano InputError; inputready_fd è un descrittore" do
        expect { d.get(timeout: 0) }.to raise_error(Notcurses::InputError, /drain_input/)
        expect { d.get }.to raise_error(Notcurses::InputError)
        expect { d.readline(prompt: "> ") }.to raise_error(Notcurses::InputError)
        expect(d.inputready_fd).to be >= 0
      end
    end

    describe "immagini" do
      it "render_image disegna un'immagine e restituisce self" do
        out = written { expect(d.render_image(data_file("onedot.png"), align: :center, blitter: :half)).to equal(d) }
        expect(out).not_to be_empty
        expect(d.render_image(data_file("onedot.png"), scale: :stretch, blitter: ffi::NCBLIT_1x1)).to equal(d)
      end

      it "render_image segnala i file mancanti e valida align, blitter e scale" do
        expect { d.render_image(File.join(@dir, "manca.png")) }.to raise_error(Notcurses::DirectError)
        png = data_file("onedot.png")
        expect { d.render_image(png, align: :unaligned) }.to raise_error(ArgumentError)
        expect { d.render_image(png, blitter: :four_by_one) }.to raise_error(ArgumentError)
        expect { d.render_image(png, blitter: 99) }.to raise_error(ArgumentError)
        expect { d.render_image(png, scale: :zoom) }.to raise_error(ArgumentError)
        expect { d.render_image(nil) }.to raise_error(TypeError)
      end

      it "render_frame restituisce un Frame che raster disegna una sola volta" do
        frame = d.render_frame(data_file("worldmap.png"), max_rows: 10, max_cols: 20)
        expect(frame).to be_a(Notcurses::Direct::Frame)
        expect(frame.dims).to eq([5, 20])
        out = written { expect(frame.raster(align: :center)).to be_nil }
        expect(out.count("\n")).to eq(5)
        expect(frame).to be_closed
        expect { frame.raster }.to raise_error(Notcurses::ClosedError)
        expect { frame.dims }.to raise_error(Notcurses::ClosedError)
      end

      it "raster con un align non valido non consuma il frame" do
        frame = d.render_frame(data_file("worldmap.png"), blitter: :ascii, max_rows: 4, max_cols: 8)
        expect { frame.raster(align: :bottom) }.to raise_error(ArgumentError)
        expect(frame).not_to be_closed
        frame.raster(align: :right)
        expect(frame).to be_closed
      end

      it "render_frame segnala gli errori e valida gli argomenti" do
        expect { d.render_frame(File.join(@dir, "manca.png")) }.to raise_error(Notcurses::DirectError)
        expect { d.render_frame(data_file("onedot.png"), scale: :none) }.to raise_error(Notcurses::DirectError)
        expect { d.render_frame(data_file("worldmap.png"), max_rows: -1) }.to raise_error(ArgumentError)
        expect { d.render_frame(data_file("worldmap.png"), blitter: :eight_by_one) }.to raise_error(ArgumentError)
      end

      it "Frame#close abbandona il frame ed è idempotente" do
        frame = d.render_frame(data_file("onedot.png"))
        expect(frame.close).to be_nil
        expect(frame.close).to be_nil
        expect(frame).to be_closed
        expect { frame.raster }.to raise_error(Notcurses::ClosedError)
      end

      it "load_image carica un'immagine riusabile con render e geometry" do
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

      it "load_image con un blocco chiude l'immagine; Image.open fa lo stesso" do
        kept = d.load_image(data_file("onedot.png")) { |image| image }
        expect(kept).to be_closed
        result = Notcurses::Direct::Image.open(d, data_file("onedot.png")) { |image| image.geometry(d).pixx }
        expect(result).to eq(1)
      end

      # ICH-474: an asynchronous exception on the return of ncdirectf_from_file arrived before the wrapper encapsulated
      # the pointer: the image stayed allocated, with the file open.
      it "un Thread#raise al ritorno di ncdirectf_from_file libera l'immagine creata dal C" do
        freed = []
        allow(ffi).to receive(:ncdirectf_free).and_wrap_original do |m, ptr|
          freed << ptr.address
          m.call(ptr)
        end
        result, created = NcHelpers.raise_at_c_return(:ncdirectf_from_file) do
          d.load_image(data_file("onedot.png")) { :blocco }
        end
        expect([result, freed]).to eq(["interrotto", created])
        expect(created.first).not_to eq(0)
      end

      # Review of PR #30: render_frame had no spec under an asynchronous exception. The frame cannot be freed (3.0.18
      # has no safe free): render_frame abandons it like Frame#close.
      it "un Thread#raise al ritorno di ncdirect_render_frame abbandona il frame creato dal C" do
        frames = []
        allow(Notcurses::Direct::Frame).to receive(:new).and_wrap_original { |m, *args| m.call(*args).tap { |f| frames << f } }
        png = File.expand_path("../fixtures/visual/rgbw.png", __dir__)
        result, created = NcHelpers.raise_at_c_return(:ncdirect_render_frame) { d.render_frame(png, blitter: :half) }
        expect([result, frames.map { |f| [f.instance_variable_get(:@ptr).address, f.closed?] }]).to eq(["interrotto", [[created.first, true]]])
        expect(created.first).not_to eq(0)
      end

      it "Image segnala gli errori e valida gli argomenti" do
        expect { d.load_image(File.join(@dir, "manca.png")) }.to raise_error(Notcurses::DirectError)
        expect { Notcurses::Direct::Image.new(:direct, data_file("onedot.png")) }.to raise_error(TypeError)
        d.load_image(data_file("onedot.png")) do |image|
          expect { image.render(d, scale: :none) }.to raise_error(Notcurses::DirectError)
          expect { image.render(nil) }.to raise_error(TypeError)
          expect { image.geometry(d, blitter: :quadrato) }.to raise_error(ArgumentError)
        end
      end

      it "stream disegna tutti i frame e passa al blocco il loro indice" do
        seen = []
        out = written { expect(d.stream(@gif, align: :center) { |i| seen << i }).to equal(d) }
        expect(seen).to eq([0, 1])
        expect(out).not_to be_empty
        expect(d.stream(data_file("onedot.png"), blitter: :ascii)).to equal(d)
      end

      it "stream disegna ogni frame sopra il precedente: sale di tutta l'altezza, senza CUB" do
        tall = write_tall_two_frame_gif(File.join(@dir, "alta.gif"))
        no_sgr = ->(s) { s.gsub(/\e\[[0-9;]*m/, "") }
        expect(no_sgr.call(written { d.stream(tall, blitter: :ascii, scale: :none) })).to eq(" \n \n \n\e[3A \n \n \n")
        expect(no_sgr.call(written { d.stream(@gif, blitter: :ascii, scale: :none) })).to eq(" \n\e[1A \n")
        centered = written { d.stream(tall, align: :center, blitter: :ascii, scale: :none) }
        expect(no_sgr.call(centered)).to include("\e[3A\e[40G")
      end

      it "stream di un frame largo come il terminale sale di tutta l'altezza del frame" do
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
      it "stream con blitter: :pixel senza grafica a pixel sale come con le celle, senza fare posto" do
        expect(d.can_pixel?).to be(false)
        out = written { d.stream(write_tall_two_frame_gif(File.join(@dir, "alta.gif")), blitter: :pixel, scale: :none) }
        expect(out.scan(/\e\[\d+A/).size).to eq(1)
        expect(out).not_to include("\v")
      end

      # Review of PR #29: before, the return values of the moves that make room below the cursor were ignored, and the
      # stream continued with the frames on different rows.
      it "stream con :pixel solleva DirectError se il cursore non si sposta per fare posto" do
        tall = write_tall_two_frame_gif(File.join(@dir, "alta.gif")) # 3 rows: fewer than the screen
        allow(ffi).to receive(:ncdirect_check_pixel_support).and_return(1)
        %i[ncdirect_cursor_down ncdirect_cursor_up].each do |move|
          allow(ffi).to receive(move).and_return(-1)
          expect { d.stream(tall, blitter: :pixel, scale: :none) }.to raise_error(Notcurses::DirectError, /#{move}/)
          allow(ffi).to receive(move).and_call_original
        end
      end

      # Review of PR #29 (round 2): the move up between a bitmap frame and the next one ignored the return value of the
      # C function.
      it "stream con :pixel solleva DirectError se il cursore non risale sul frame precedente" do
        tall = write_tall_two_frame_gif(File.join(@dir, "alta.gif"))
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

      it "stream si ferma con break e chiude l'immagine" do
        allow(ffi).to receive(:ncdirect_raster_frame).and_call_original
        allow(ffi).to receive(:ncdirectf_free).and_call_original
        seen = []
        result = d.stream(@gif) do |i|
          seen << i
          break :basta
        end
        expect(result).to eq(:basta)
        expect(seen).to eq([0])
        expect(ffi).to have_received(:ncdirect_raster_frame).once
        expect(ffi).to have_received(:ncdirectf_free).once
      end

      it "stream propaga le eccezioni del blocco e segnala i file mancanti" do
        expect { d.stream(@gif) { raise "basta" } }.to raise_error(RuntimeError, "basta")
        expect { d.stream(File.join(@dir, "manca.gif")) }.to raise_error(Notcurses::DirectError)
        expect { d.stream(@gif, align: :unaligned) }.to raise_error(ArgumentError)
        expect { d.stream(@gif, scale: :zoom) }.to raise_error(ArgumentError)
      end
    end
  end

  describe "input da stdin chiuso" do
    before(:all) { @d = open_direct(drain_input: false) }
    after(:all) { @d&.close }

    it "readline senza un terminale solleva; get restituisce EOF, poi sempre lo stesso EOF" do
      expect { @d.readline }.to raise_error(Notcurses::DirectError, /cursore/)
      expect { @d.get(timeout: -1) }.to raise_error(ArgumentError)
      expect { @d.get(timeout: "presto") }.to raise_error(TypeError)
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
  describe "input da una pipe con un carattere UTF-8 spezzato fra due letture" do
    it "get restituisce tutti i caratteri e close ritorna" do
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

  describe "Image e Frame dopo la chiusura del contesto" do
    it "l'immagine resta valida e si chiude; i frame non disegnati diventano chiusi" do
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
  describe "Image con un Direct dell'utente (ICH-789)" do
    it "Image, render, geometry e raster usano il puntatore del Direct senza un to_ptr ridefinito" do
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
  describe "stdout che condivide il file aperto di stdin (ICH-610)" do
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
      it "restituisce il percorso che riapre lo stesso terminale" do
        path = Notcurses::Util.tty_reopen_path(slave.fileno)
        expect(path).to eq("/proc/self/fd/#{slave.fileno}")
        expect(File.readlink(path)).to eq(slave.path)
      end

      it "restituisce nil per un fd che non è un terminale, chiuso, in sola lettura o master di un pty" do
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
      it "spegne O_NONBLOCK solo se era spento prima" do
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

      it "non fa niente con un fd chiuso" do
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

      it "non sposta lo stdout quando è l'output, e lo sposta con un output scelto dal chiamante" do
        expect(mute_stop?(::FFI::Pointer::NULL, true)).to be(false)
        expect(mute_stop?(fp, false)).to be(true)
      end

      it "con il terminale riaperto sposta lo stdout solo se il fd 1 non è più un terminale" do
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

    it "apre il fd del FILE* in scrittura binaria, senza chiuderlo; con un FILE* NULL il fd 1" do
      fp = ffi.fopen(File::NULL, "w")
      io = direct.send(:output_io, fp)
      expect([io.fileno, io.sync, io.autoclose?, io.binmode?]).to eq([ffi.fileno(fp), true, false, true])
      expect(direct.send(:output_io, ::FFI::Pointer::NULL).fileno).to eq(1)
    ensure
      ffi.fclose(fp)
    end

    it "restituisce nil se il fd non si trova o non è aperto in scrittura: le scritture restano su fputs" do
      fp = ffi.fopen(File::NULL, "r")
      expect(direct.send(:output_io, fp)).to be_nil
      allow(ffi).to receive(:fileno).and_return(-1)
      expect(direct.send(:output_io, fp)).to be_nil
    ensure
      ffi.fclose(fp)
    end
  end
end
