# frozen_string_literal: true

require "io/console"
require "pty"
require_relative "../support/nc_helpers"

RSpec.describe Notcurses::Context do
  describe "lifecycle" do
    it "open with a block returns the value of the block and closes the context" do
      ctx = nil
      result = NcHelpers.open_context do |nc|
        ctx = nc
        expect(Notcurses.active_context).to equal(nc)
        :done
      end
      expect(result).to eq(:done)
      expect(ctx).to be_closed
      expect(Notcurses.active_context).to be_nil
    end

    it "open closes the context even if the block raises" do
      ctx = nil
      expect do
        NcHelpers.open_context do |nc|
          ctx = nc
          raise "boom"
        end
      end.to raise_error(RuntimeError, "boom")
      expect(ctx).to be_closed
    end

    it "rejects a second context and accepts a new one after the close" do
      first = NcHelpers.open_context
      expect { NcHelpers.open_context }.to raise_error(Notcurses::InitError, /already active/)
      first.close
      NcHelpers.open_context { |nc| expect(nc).not_to be_closed }
    end

    it "a rejected second context does not leave the output file open" do
      NcHelpers.open_context do
        fds = NcHelpers.open_fd_count
        expect { NcHelpers.open_context(output: "/dev/null") }.to raise_error(Notcurses::InitError, /already active/)
        expect(NcHelpers.open_fd_count).to eq(fds)
      end
    end

    it "close is idempotent, stop is an alias, and after the close the methods raise ClosedError" do
      nc = NcHelpers.open_context
      plane = nc.stdplane
      expect(nc.close).to be_nil
      expect(nc.stop).to be_nil
      expect(nc).to be_closed
      expect(plane).to be_closed
      expect { nc.render }.to raise_error(Notcurses::ClosedError)
      expect { nc.stdplane }.to raise_error(Notcurses::ClosedError)
      expect { plane.dims }.to raise_error(Notcurses::ClosedError)
      expect(nc.inspect).to include("closed")
    end

    it "with a termtype that does not exist raises InitError and restores TERM" do
      before = ENV.fetch("TERM", nil)
      expect { NcHelpers.open_context(termtype: "no-such-terminal-xyz") }.to raise_error(Notcurses::InitError)
      expect(ENV.fetch("TERM", nil)).to eq(before)
      expect(Notcurses.active_context).to be_nil
      NcHelpers.open_context { |nc| expect(nc).not_to be_closed }
    end

    # ICH-226: the internal thread of the init had report_on_exception on, and an error of the C call also ended up on
    # stderr.
    it "an error in the init thread reaches the caller without writing to stderr and frees the registry" do
      allow(Notcurses::FFI).to receive(:notcurses_init).and_raise(RuntimeError, "boom")
      expect do
        expect { NcHelpers.open_context }.to raise_error(RuntimeError, "boom")
      end.not_to output.to_stderr
      expect(Notcurses.active_context).to be_nil
    end

    # Review of PR #30: an asynchronous exception on return from open_output, before the assignment of the FILE*, left
    # the output file open.
    it "a Thread#raise on the return of open_output does not leave the output file open" do
      Dir.mktmpdir do |dir|
        fds = NcHelpers.open_fd_count
        result, = NcHelpers.raise_at_c_return(:open_output, event: :return) do
          NcHelpers.open_context(output: File.join(dir, "out"))
        end
        expect([result, NcHelpers.open_fd_count, Notcurses.active_context]).to eq(["interrupted", fds, nil])
      end
    end

    # Review of PR #30: an error inside the rollback of the init thread (here after the real stop of the C code) skipped
    # release_context and fclose: the registry stayed busy. TERM too, which notcurses has already changed with
    # termtype:, goes back to its previous value. ICH-577: the error of the rollback replaced the exception of the
    # caller (Thread#join raised it again).
    [RuntimeError, Interrupt].each do |error|
      it "an error in the rollback of the init thread leaves its #{error} to the caller, frees the registry and " \
         "does not write to stderr" do
        allow(Notcurses::FFI).to receive(:notcurses_stop).and_wrap_original do |m, ptr|
          m.call(ptr)
          raise "stop"
        end
        # the caller gives up the context on return from ready.pop (a C method up to Ruby 3.x, a Ruby method since 4.0)
        pop = Thread::Queue.instance_method(:pop).source_location ? :return : :c_return
        term = ENV.fetch("TERM", nil)
        ENV["TERM"] = "vt100" # different from the termtype: of open_context
        Dir.mktmpdir do |dir|
          fds = NcHelpers.open_fd_count
          result = nil
          expect do
            result, = NcHelpers.raise_at_c_return(:pop, event: pop, error: error) do
              NcHelpers.open_context(output: File.join(dir, "out"))
            end
          end.not_to output.to_stderr
          expect([result, NcHelpers.open_fd_count, Notcurses.active_context, ENV["TERM"]])
            .to eq(["interrupted", fds, nil, "vt100"])
        end
      ensure
        ENV["TERM"] = term
      end
    end

    # ICH-577: with the NULL pointer the rollback does not stop anything, but it closes the FILE* of the output; an
    # error there replaced the InitError.
    it "an error in the rollback after a NULL init leaves the InitError to the caller and frees the registry" do
      allow(Notcurses::FFI).to receive(:notcurses_init).and_return(::FFI::Pointer::NULL)
      allow(Notcurses::FFI).to receive(:fclose).and_wrap_original do |m, fp|
        m.call(fp)
        raise "fclose"
      end
      Dir.mktmpdir do |dir|
        fds = NcHelpers.open_fd_count
        expect do
          expect { NcHelpers.open_context(output: File.join(dir, "out")) }
            .to raise_error(Notcurses::InitError, /NULL/)
        end.not_to output.to_stderr
        expect([NcHelpers.open_fd_count, Notcurses.active_context]).to eq([fds, nil])
      end
    end

    it "validates the options before it starts notcurses" do
      expect { NcHelpers.open_context(output: 42) }.to raise_error(TypeError)
      expect { NcHelpers.open_context(output: ::FFI::Pointer::NULL) }
        .to raise_error(ArgumentError, /use nil for stdout/)
      expect { NcHelpers.open_context(output: "/no/such/path/out") }.to raise_error(Notcurses::InitError)
      expect { NcHelpers.open_context(loglevel: :noisy) }.to raise_error(ArgumentError)
      expect { NcHelpers.open_context(scrolling: "yes") }.to raise_error(TypeError)
      expect { NcHelpers.open_context(margins: "1,2") }.to raise_error(ArgumentError)
      expect { NcHelpers.open_context(margins: "1", margin_t: 1) }.to raise_error(ArgumentError)
      expect { NcHelpers.open_context(margin_t: -1) }.to raise_error(ArgumentError)
      expect(Notcurses.active_context).to be_nil
    end

    # ICH-789: open_output called output.class in the message and output.inspect in the fopen message.
    it "rejects a user output without calling its methods and shows the original bytes if fopen fails" do
      hostile = NcHelpers::Hostile.new(is_a?: true)
      expect { NcHelpers.open_context(output: hostile) }
        .to raise_error(TypeError, "output must be nil, String or ::FFI::Pointer (FILE*), not NcHelpers::Hostile")
      expect(hostile.calls).to be_empty

      path = NcHelpers::RecordingString.new("/no/such/path/\u00e9/out".b)
      def path.inspect = raise("user inspect")
      expect { NcHelpers.open_context(output: path) }.to raise_error(Notcurses::InitError) do |error|
        expect(error.message).to include('fopen("/no/such/path/\xC3\xA9/out", "w") failed')
      end
      expect(path.calls).to be_empty
      expect(Notcurses.active_context).to be_nil
    end

    # ICH-789: set_margins asked the argument margins.nil? (a Hostile with nil?: true was accepted as the default) and
    # read size and [] of a subclass of Array; the message of lex_margins called margins.inspect.
    it "margins rejects an object that claims to be nil, copies an Array and shows the original bytes" do
      hostile = NcHelpers::Hostile.new(nil?: true)
      opened = nil
      begin
        expect { opened = NcHelpers.open_context(margins: hostile) }
          .to raise_error(TypeError, "margins must be [top, right, bottom, left] or String, not NcHelpers::Hostile")
        expect(hostile.calls).to be_empty
        expect(Notcurses.active_context).to be_nil
      ensure
        opened&.close
      end

      list = Class.new(Array) do
        attr_reader :calls

        def initialize(items)
          super
          @calls = []
        end

        def size = (@calls << :size) && super
        def [](i) = (@calls << :[]) && super
      end.new([1, 2, 3, 4])
      NcHelpers.open_context(margins: list) { |nc| expect(nc.stddim).to eq([20, 74]) }
      expect(list.calls).to be_empty

      margins = NcHelpers::RecordingString.new("x\u00e9".b)
      def margins.inspect = raise("user inspect")
      expect { NcHelpers.open_context(margins: margins) }.to raise_error(ArgumentError) do |error|
        expect(error.message).to include('margins = "x\xC3\xA9" is not valid')
      end
      expect(margins.calls).to be_empty
      expect(Notcurses.active_context).to be_nil
    end

    it "accepts a FILE* of the caller and does not close it" do
      fp = Notcurses::FFI.fopen("/dev/null", "w")
      NcHelpers.open_context(output: fp, &:render)
      # if the wrapper had closed it, this would be a second fclose
      expect(Notcurses::FFI.fclose(fp)).to eq(0)
    end

    it "applies the margins to the stdplane" do
      NcHelpers.open_context(margins: "1,2,3,4") do |nc|
        expect(nc.stddim).to eq([24 - 1 - 3, 80 - 2 - 4])
        expect(nc.dims).to eq(nc.stddim)
        # refresh and create_pile work on the rendering area, not on the terminal
        expect(nc.refresh).to eq(nc.dims)
        root = nc.create_pile(margins: [1, 1, 1, 1])
        expect(root.dims).to eq([18, 72])
        root.close
      end
      # like create_child and create_pile: [top, right, bottom, left]
      NcHelpers.open_context(margins: [1, 2, 3, 4]) { |nc| expect(nc.stddim).to eq([24 - 1 - 3, 80 - 2 - 4]) }
      expect { NcHelpers.open_context(margins: [1, 2, 3]) }.to raise_error(TypeError, /top, right/)
      expect { NcHelpers.open_context(margins: [1, 2, 3, -4]) }.to raise_error(ArgumentError)
      expect { NcHelpers.open_context(margins: [1, 2, 3, 4], margin_l: 1) }.to raise_error(ArgumentError)
      expect { NcHelpers.open_context(margins: 1) }.to raise_error(TypeError)
      expect(Notcurses.active_context).to be_nil
      NcHelpers.open_context(margin_t: 2, margin_l: 5) do |nc|
        expect(nc.stdplane.dims).to eq([22, 75])
      end
    end

    # ICH-757: create_pile no longer reads the dimensions (dims) before build_options, which with margins: leaves the
    # computation to the C code; the read of the pointer stays before the options, after the check of the symbols
    it "create_pile on a closed context gives ClosedError before the errors about the options" do
      closed = NcHelpers.open_context { |nc| nc }
      expect { closed.create_pile(margins: [1, 2, 3]) }.to raise_error(Notcurses::ClosedError, /Context/)
      expect { closed.create_pile(rows: 0, cols: 1) }.to raise_error(Notcurses::ClosedError, /Context/)
      expect { closed.create_pile(rows: 1, cols: 1, x: :center) }.to raise_error(ArgumentError, /Integer/)
    end

    # ICH-759: like a close from a trap handler, deferred to the end of create_pile (Guard). Before, a closed Plane was
    # returned.
    it "create_pile with margins: gives ClosedError if the context is closed after the creation of the C plane" do
      NcHelpers.open_context do |nc|
        allow(Notcurses::FFI).to receive(:ncpile_create).and_wrap_original do |original, *args|
          original.call(*args).tap { nc.close }
        end
        expect(Notcurses::FFI).to receive(:ncplane_destroy).once.and_call_original
        expect { nc.create_pile(margins: [1, 2, 3, 4]) }.to raise_error(Notcurses::ClosedError, /Context/)
        expect(nc).to be_closed
      end
      expect(Notcurses.active_context).to be_nil
    end

    # ICH-758: why resize_marginalized stays in Ruby. For a root the C function of 3.0.18 uses the dimensions of the
    # pile, which start from those of the whole terminal (notcurses.c:525-526) and subtract the margins of the context
    # only at the first render (render.c:84-103)
    it "ncplane_resize_marginalized of 3.0.18 on a root ignores the margins of the context before the first render" do
      NcHelpers.open_context(margins: [1, 2, 3, 4]) do |nc|
        root = nc.create_pile(margins: [1, 2, 3, 4])
        expect(root.dims).to eq([16, 68])
        expect(Notcurses::FFI.ncplane_resize_marginalized(root.to_ptr)).to eq(0)
        expect(root.dims).to eq([20, 74])
        expect(root.resize_marginalized.dims).to eq([16, 68])
        root.close
      end
    end

    it "core: true starts notcurses without multimedia" do
      NcHelpers.open_context(core: true) { |nc| expect(nc.stdplane.dims).to eq([24, 80]) }
    end

    it "drain_input? and no_winch_sighandler? report the options of the context" do
      NcHelpers.open_context do |nc|
        expect(nc.drain_input?).to be(true)
        expect(nc.no_winch_sighandler?).to be(true) # default of the wrapper
      end
      NcHelpers.open_context(drain_input: false, no_winch_sighandler: false) do |nc|
        expect(nc.drain_input?).to be(false)
        expect(nc.no_winch_sighandler?).to be(false)
        nc.close
        expect { nc.drain_input? }.to raise_error(Notcurses::ClosedError)
        expect { nc.no_winch_sighandler? }.to raise_error(Notcurses::ClosedError)
      end
    end

    # With the context open the two methods would touch the terminal of whoever
    # runs the suite: spec/integration/ui_pty_spec.rb tests them on a pty.
    it "flow_control_disable, flow_control_enable, linesigs?, isig_enable and isig_disable raise ClosedError with the context closed" do
      NcHelpers.open_context do |nc|
        nc.close
        expect { nc.flow_control_disable }.to raise_error(Notcurses::ClosedError)
        expect { nc.flow_control_enable }.to raise_error(Notcurses::ClosedError)
        expect { nc.linesigs? }.to raise_error(Notcurses::ClosedError)
        expect { nc.isig_enable }.to raise_error(Notcurses::ClosedError)
        expect { nc.isig_disable }.to raise_error(Notcurses::ClosedError)
        expect { nc.linesigs_flag? }.to raise_error(Notcurses::ClosedError)
        expect { nc.held_signal_keys }.to raise_error(Notcurses::ClosedError)
        expect { nc.input_reader_start({}) { false } }.to raise_error(Notcurses::ClosedError)
        expect(nc.input_reader_stop(-> {})).to be_nil # also when closed: run calls it in its ensure
      end
    end
  end

  describe "with an open context" do
    include_context "with a notcurses context"

    it "stdplane is always the same object, not owned" do
      expect(nc.stdplane).to equal(nc.stdplane)
      expect(nc.stdplane).to be_stdplane
      expect(nc.stdplane).not_to be_owned
      expect(nc.stdplane.close).to be_nil
      expect(nc.stdplane).not_to be_closed
    end

    it "top and bottom navigate the pile of the stdplane" do
      expect(nc.top).to eq(nc.stdplane)
      expect(nc.bottom).to eq(nc.stdplane)
      nc.stdplane.create_child(rows: 1, cols: 1) do |child|
        expect(nc.top).to equal(child)
        expect(nc.bottom).to eq(nc.stdplane)
      end
    end

    it "dims and stddim give the dimensions of the rendering area" do
      expect(nc.dims).to eq([24, 80])
      expect(nc.stddim).to eq([24, 80])
    end

    it "render returns self, refresh returns the dimensions" do
      expect(nc.render).to equal(nc)
      expect(nc.refresh).to eq([24, 80])
    end

    it "at reads the last frame written, nil outside the frame" do
      Notcurses::FFI.ncplane_putstr_yx(nc.stdplane.to_ptr, 0, 0, "Ab")
      nc.render
      cell = nc.at(0, 1)
      expect(cell).to be_a(Notcurses::Cell)
      expect(cell.egc).to eq("b")
      expect(cell.egc.encoding).to eq(Encoding::UTF_8)
      expect(nc.at(500, 0)).to be_nil
      expect { nc.at(-1, 0) }.to raise_error(ArgumentError)
      Notcurses::FFI.ncplane_erase(nc.stdplane.to_ptr)
    end

    it "cursor_enable checks the limits; cursor_disable is idempotent" do
      expect(nc.cursor_disable).to equal(nc)
      expect { nc.cursor_enable(y: 24, x: 0) }.to raise_error(ArgumentError)
      expect { nc.cursor_enable(y: 0, x: 80) }.to raise_error(ArgumentError)
      expect(nc.cursor_enable(y: 1, x: 2)).to equal(nc)
      # without a tty the C code cannot hide the cursor
      expect { nc.cursor_disable }.to raise_error(Notcurses::ContextError)
    end

    it "cursor_yx returns the position of the rasterizer" do
      nc.render
      pos = nc.cursor_yx
      expect(pos).to be_nil.or(match([an_instance_of(Integer), an_instance_of(Integer)]))
    end

    it "without a tty the alternate screen and the mouse are not available" do
      expect { nc.enter_alternate_screen }.to raise_error(Notcurses::ContextError)
      expect { nc.leave_alternate_screen }.to raise_error(Notcurses::ContextError)
      expect { nc.mice_enable }.to raise_error(Notcurses::ContextError)
      expect { nc.mice_enable(events: :click) }.to raise_error(ArgumentError)
      expect(nc.mice_disable).to equal(nc)
    end

    # ICH-789: Array(events) called respond_to? and to_ary of the argument after to_ptr, and a subclass of Array ran its
    # own reduce; now the wrapper makes a core copy of an Array, and rejects an object with to_ary.
    it "mice_enable does not call respond_to?, to_ary or reduce of events" do
      hostile = NcHelpers::Hostile.new({respond_to?: true, to_ary: [:all]})
      expect { nc.mice_enable(events: hostile) }
        .to raise_error(ArgumentError, /events = #<NcHelpers::Hostile> is not valid/)
      expect(hostile.calls).to be_empty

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
      end.new([:all])
      expect { nc.mice_enable(events: list) }.to raise_error(Notcurses::ContextError)
      expect(list.calls).to be_empty
      expect(nc).not_to be_closed
    end

    it "linesigs_disable and linesigs_enable return self" do
      expect(nc.linesigs_disable).to equal(nc)
      expect(nc.linesigs_enable).to equal(nc)
    end

    it "isig_enable returns self; if ISIG is not known it raises ContextError" do
      expect(nc.isig_enable).to equal(nc)
      stub_const("Notcurses::FFI::ISIG", nil)
      expect { nc.isig_enable }.to raise_error(Notcurses::ContextError, /ISIG is not known/)
    end

    it "isig_disable returns self; if ISIG is not known it raises ContextError" do
      allow(nc).to receive(:input_tty).and_return(false) # no terminal: the one of whoever runs the tests stays as it is
      expect(nc.isig_disable).to equal(nc)
      stub_const("Notcurses::FFI::ISIG", nil)
      expect { nc.isig_disable }.to raise_error(Notcurses::ContextError, /ISIG is not known/)
    end

    # With stdin on /dev/null it reads ISIG from /dev/tty; without a controlling
    # terminal (CI, shell without a tty) it returns false instead of raising.
    it "linesigs? without a tty on stdin returns a Boolean" do
      expect([true, false]).to include(nc.linesigs?)
    end

    it "linesigs? with STDIN closed does not raise IOError: it reads /dev/tty, if there is one" do
      allow(STDIN).to receive(:closed?).and_return(true)
      allow(STDIN).to receive(:tty?).and_raise(IOError, "closed stream")
      expect([true, false]).to include(nc.linesigs?)
    end

    it "with drain_input the input raises InputError" do
      expect { nc.get(timeout: 0) }.to raise_error(Notcurses::InputError)
      expect { nc.getvec(2, timeout: 0) }.to raise_error(Notcurses::InputError)
      expect { nc.getvec(0) }.to raise_error(ArgumentError)
      expect { nc.get(timeout: -1) }.to raise_error(ArgumentError)
      # beyond the maximum: ArgumentError before any wait (IO#wait_readable would raise RangeError)
      expect { nc.get(timeout: 1e19) }.to raise_error(ArgumentError, /0\.0\.\.2147483647\.0/)
      expect { nc.get(timeout: Float::MAX) }.to raise_error(ArgumentError)
      expect { nc.getvec(2, timeout: 1e19) }.to raise_error(ArgumentError)
      expect(nc.inputready_fd).to be >= 0
    end

    # ICH-780: wait_input asked the argument timeout.nil?, and with a nil? that lies it skipped the validation. By
    # contract float! calls is_a?, real? and to_f of the argument (ICH-773).
    it "get and getvec validate a timeout that claims to be nil" do
      liar = NcHelpers::Hostile.new(nil?: true)
      expect { nc.get(timeout: liar) }.to raise_error(TypeError, /timeout must be a real number/)
      expect { nc.getvec(2, timeout: liar) }.to raise_error(TypeError, /timeout must be a real number/)
      expect(liar.calls).not_to include(:nil?)
    end

    it "getvec reads several blocks of 8192 slots until a block is not full or count is reached" do
      counts = []
      allow(Notcurses::FFI).to receive(:notcurses_getvec) do |_nc, _deadline, _buf, count|
        counts << count
        (counts.size == 1) ? count : 5 # the first block comes back full, the second does not: empty queue
      end
      expect(nc.getvec(10_000, timeout: 0).size).to eq(8197)
      expect(counts).to eq([8192, 1808])
      counts.clear
      expect(nc.getvec(8192, timeout: 0).size).to eq(8192) # count reached: no other block
      expect(counts).to eq([8192])
    end

    it "getvec does not call the C function on a context closed between two blocks (close from a trap handler)" do
      counts = []
      allow(Notcurses::FFI).to receive(:notcurses_getvec) do |_nc, _deadline, _buf, count|
        counts << count
        count # full block: getvec asks for another one
      end
      reads = 0
      allow(nc).to receive(:to_ptr).and_wrap_original do |original|
        raise Notcurses::ClosedError, "context closed" if (reads += 1) > 1

        original.call
      end
      expect { nc.getvec(10_000, timeout: 0) }.to raise_error(Notcurses::ClosedError)
      expect(counts).to eq([8192])
    end

    it "exposes the capabilities of the terminal" do
      %i[can_truecolor? can_change_color? can_fade? can_utf8? can_halfblock? can_quadrant? can_sextant?
        can_octant? can_braille? can_pixel? can_open_images? can_open_videos?].each do |m|
        expect(nc.public_send(m)).to be(true).or be(false)
      end
      expect(nc.can_truecolor?).to be(true)
      expect(nc.supported_styles).to include(:bold, :italic)
      expect(nc.palette_size).to eq(256)
      expect(nc.detected_terminal).to be_a(String)
      expect(nc.pixel_support).to eq(:none)
      expect(nc.default_foreground).to be_nil
      expect(nc.default_background).to be_nil
    end

    it "capabilities is a frozen value object" do
      caps = nc.capabilities
      expect(caps).to be_frozen
      expect(caps.colors).to eq(256)
      expect(caps.rgb?).to be(true)
      %i[utf8? can_change_colors? can_change_color? halfblocks? quadrants? sextants? octants? braille?].each do |m|
        expect(caps.public_send(m)).to be(true).or be(false)
      end
    end

    it "palette, stats, reset_stats and debug" do
      pal = nc.palette
      expect(pal).to be_a(Notcurses::Palette)
      pal.close
      nc.render
      stats = nc.stats
      expect(stats).to be_a(Notcurses::Stats)
      expect(stats.renders).to be >= 1
      before = nc.reset_stats
      expect(before.renders).to eq(stats.renders)
      expect(nc.stats.renders).to eq(0)
      expect(nc.stats.render_min_ns).to be_nil
      expect(nc.debug).to include("std")
    end

    it "create_pile creates the root of a new pile" do
      nc.create_pile(rows: 2, cols: 3, y: 1, x: 1, name: "pila") do |root|
        expect(root).to be_root
        expect(root.dims).to eq([2, 3])
        expect(root.name).to eq("pila")
        expect(root.pile_top).to equal(root)
        expect(nc.top).not_to eq(root)
      end
      expect { nc.create_pile(rows: 1, cols: 1, x: :center) }.to raise_error(ArgumentError)
      expect { nc.create_pile(rows: 0, cols: 1) }.to raise_error(ArgumentError)
      root = nc.create_pile(margins: [1, 2, 3, 4])
      expect(root.dims).to eq([20, 74])
      expect(root.yx).to eq([1, 4])
      root.close
    end

    # ICH-759: the C code computes the margins from the stdplane (notcurses.c:595-605), which can be out of date after
    # the render of another pile. Here the terminal does not change: area_dims is simulated;
    # spec/integration/pty_spec.rb tests it with a real terminal.
    describe "create_pile with margins: and an area different from that of the stdplane" do
      let(:ffi) { Notcurses::FFI }

      it "brings the root to the size of the area, without calling its resize callback" do
        allow(nc).to receive(:area_dims).and_return([30, 100])
        calls = []
        nc.create_pile(margins: [1, 2, 3, 4], resize: ->(plane) { calls << plane }) do |root|
          expect([root.dims, root.yx]).to eq([[26, 94], [1, 4]])
        end
        nc.create_pile(rows: 2, cols: 3) { |root| expect(root.dims).to eq([2, 3]) }
        expect(calls).to be_empty
      end

      it "with the area of the stdplane it keeps the size computed by the C code" do
        expect(ffi).not_to receive(:ncplane_resize_simple)
        nc.create_pile(margins: [1, 2, 3, 4]) { |root| expect(root.dims).to eq([20, 74]) }
      end

      it "raises PlaneError and destroys the plane if the resize fails" do
        allow(nc).to receive(:area_dims).and_return([30, 100])
        allow(ffi).to receive(:ncplane_resize_simple).and_return(-1)
        before = nc.stats.planes
        generation = nc.generation
        expect { nc.create_pile(margins: [1, 2, 3, 4]) }.to raise_error(Notcurses::PlaneError, /ncplane_resize_simple/)
        expect([nc.stats.planes, nc.generation]).to eq([before, generation + 1])
      end

      it "an exception on return from the resize destroys the plane" do
        error = Class.new(StandardError)
        allow(nc).to receive(:area_dims).and_return([30, 100])
        allow(ffi).to receive(:ncplane_resize_simple).and_wrap_original { |original, *args| original.call(*args).tap { raise error } }
        before = nc.stats.planes
        expect { nc.create_pile(margins: [1, 2, 3, 4]) }.to raise_error(error)
        expect(nc.stats.planes).to eq(before)
      end
    end

    it "drop_planes destroys all the planes except the stdplane, also the piles of several planes" do
      child = nc.stdplane.create_child(rows: 1, cols: 1)
      root = nc.create_pile(rows: 3, cols: 3)
      grandchild = root.create_child(rows: 1, cols: 1)
      borrowed = nc.top
      expect(nc.drop_planes).to equal(nc)
      expect([child, root, grandchild, borrowed]).to all(be_closed)
      expect(nc.stdplane).not_to be_closed
      expect(nc.top).to eq(nc.stdplane)
      # a second call and the stop must not do a double free (3.0.18 bug)
      nc.drop_planes
      nc.render
    end

    # the components of the app draw on planes that drop_planes destroys
    # (ICH-726)
    it "drop_planes closes a Notcurses::UI::App" do
      app = Notcurses::UI::App.new(nc)
      nc.drop_planes
      expect(app).to be_closed
    end

    # a close in the callback is instead deferred to the end of the operation (spec/integration/close_guard_spec.rb)
    it "a resize callback cannot destroy planes" do
      parent = nc.stdplane.create_child(rows: 4, cols: 4)
      victim = parent.create_child(rows: 1, cols: 1)
      parent.create_child(rows: 1, cols: 1, resize: ->(_p) { nc.drop_planes })
      expect { parent.resize(6, 6) }.to raise_error(Notcurses::ContextError, /callback/)
      expect(victim).not_to be_closed
      parent.family_destroy
    end
  end

  describe "input from a closed stdin" do
    before(:all) { @nc = NcHelpers.open_context(drain_input: false) }
    after(:all) { @nc&.close }

    it "get returns an EOF event and getvec stops at the first EOF" do
      ev = @nc.get(timeout: 2)
      expect(ev).to be_a(Notcurses::Input)
      expect(ev.id).to eq(Notcurses::Key::EOF)
      evs = @nc.getvec(5, timeout: 2)
      expect(evs.size).to eq(1)
      expect(evs.first.id).to eq(Notcurses::Key::EOF)
      expect(@nc.get(timeout: (2**31) - 1).id).to eq(Notcurses::Key::EOF) # the maximum timeout is valid
    end

    # ICH-780: wait_input discarded the Float of float! and computed the deadline with the original timeout: the + of
    # Float called the coerce of the argument, and the wait came from that coerce.
    it "get and getvec use the validated Float, without calling coerce or zero? of the timeout" do
      timeout = Class.new(Numeric) do
        attr_reader :seen

        def initialize
          super
          @seen = []
        end

        def to_f = (@seen << :to_f) && 2.0
        def coerce(other) = (@seen << :coerce) && super
        def zero? = (@seen << :zero?) && super
        def +(other) = (@seen << :+) && super
        def -(other) = (@seen << :-) && super
      end.new
      expect(@nc.get(timeout: timeout).id).to eq(Notcurses::Key::EOF)
      expect(@nc.getvec(2, timeout: timeout).map(&:id)).to eq([Notcurses::Key::EOF])
      expect(timeout.seen).to eq(%i[to_f to_f])
    end

    it "getvec passes to the C function at most 8192 slots, the size of the notcurses queue" do
      # The input thread of notcurses puts the EOF in the queue. If the example is the first one of the group, the queue
      # can still be empty: the first notcurses_getvec returns 0 and the wrapper repeats the call.
      expect(@nc.get(timeout: 2).id).to eq(Notcurses::Key::EOF)
      allow(Notcurses::FFI).to receive(:notcurses_getvec).and_call_original
      expect(@nc.getvec(1_000_000, timeout: 1).map(&:id)).to eq([Notcurses::Key::EOF])
      expect(Notcurses::FFI).to have_received(:notcurses_getvec).with(anything, anything, anything, 8192)
      expect(@nc.getvec(5, timeout: 1).size).to eq(1)
      expect(Notcurses::FFI).to have_received(:notcurses_getvec).with(anything, anything, anything, 5)
      # without the limit the buffer would take 104 GiB (NoMemoryError)
      expect(@nc.getvec((2**31) - 1, timeout: 1).map(&:id)).to eq([Notcurses::Key::EOF])
      expect(Notcurses::FFI).not_to have_received(:notcurses_getvec).with(anything, anything, anything, be > 8192)
    end
  end

  # ICH-463: with notcurses 3.0.17 a UTF-8 character split by the read of 8192 bytes (BUFSIZ) blocked the input thread
  # in process_melange (in.c:2427, `consumed < 0`): get stopped at 2730 characters and close did not return (exit 137 in
  # the repro of the issue). Version 3.0.18 fixes it (`consumed <= 0`). The child leaves the session of the terminal, so
  # notcurses does not open /dev/tty and reads stdin with process_melange, and writes all the bytes before the init.
  describe "input from a pipe with a UTF-8 character split between two reads" do
    it "get returns all the characters and close returns" do
      script = <<~RUBY
        require "notcurses"
        Process.setsid
        r, w = IO.pipe
        w.write("日" * 2731) # 8193 bytes: the first read of 8192 splits the last character
        STDIN.reopen(r)
        opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: false }
        nc = Notcurses::Context.open(**opts)
        got = []
        # up to 2731 events within 15 s in all: a slow get under load does not end the loop early
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 15
        while got.size < 2731 && (left = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)) > 0
          ev = nc.get(timeout: left) or break
          got << ev.utf8
        end
        nc.close
        puts "\#{got.size} \#{got.uniq.join}"
      RUBY
      output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
      expect(timed_out).to be(false), output
      expect(status).to be_success, output
      expect(output).to eq("2731 日\n")
    end
  end

  # ICH-737, review of PR #97: the libraries are pinned with RTLD_NODELETE only where ffi calls dlclose at the exit (not
  # on Apple, DynamicLibrary.c library_free) and where the backend has the constants (not JRuby). On macOS a dlopen
  # without RTLD_LOCAL makes the symbols global. The child counts the dlopen calls with RTLD_NOLOAD and RTLD_NODELETE:
  # without RTLD_NODELETE the pin does not pin anything, and only the pty specs (subject to a race) would notice it.
  describe "pin of the libraries at load time (ICH-737)" do
    def pin_script(prelude) = <<~RUBY
      require "ffi"
      $pins = 0
      FFI::DynamicLibrary.singleton_class.prepend(Module.new do
        def open(name, flags)
          $pins += 1 if %i[RTLD_NOLOAD RTLD_NODELETE].all? do |flag|
            FFI::DynamicLibrary.const_defined?(flag) && flags.anybits?(FFI::DynamicLibrary.const_get(flag))
          end
          super
        end
      end)
      #{prelude}
      require "notcurses"
      puts "pin \#{$pins}"
    RUBY

    it "pins them on Linux, not on macOS" do
      # the first child runs on the platform of the host: on a real macOS the pin does not happen
      host, status, timed_out = NcHelpers.run_child(pin_script(""), timeout: 20)
      expect(timed_out).to be(false), host
      expect(status).to be_success, host
      expect(host).to eq("pin #{FFI::Platform.mac? ? 0 : Notcurses::FFI.ffi_libraries.size}\n")
      mac, status, timed_out = NcHelpers.run_child(pin_script("module FFI::Platform; def self.mac? = true; end"), timeout: 20)
      expect(timed_out).to be(false), mac
      expect(status).to be_success, mac
      expect(mac).to eq("pin 0\n")
    end

    it "an ffi backend without RTLD_NOLOAD and RTLD_NODELETE loads the gem without a pin" do
      prelude = "FFI::DynamicLibrary.send(:remove_const, :RTLD_NOLOAD)\n" \
                "FFI::DynamicLibrary.send(:remove_const, :RTLD_NODELETE)"
      output, status, timed_out = NcHelpers.run_child(pin_script(prelude), timeout: 20)
      expect(timed_out).to be(false), output
      expect(status).to be_success, output
      expect(output).to eq("pin 0\n")
    end
  end

  describe ".align" do
    it "computes the alignment offset" do
      expect(Notcurses.align(10, :left, 4)).to eq(0)
      expect(Notcurses.align(10, :center, 4)).to eq(3)
      expect(Notcurses.align(10, :right, 4)).to eq(6)
      expect(Notcurses.align(10, :bottom, 4)).to eq(6)
      expect(Notcurses.align(4, :right, 10)).to eq(-6)
      expect { Notcurses.align(10, :unaligned, 4) }.to raise_error(ArgumentError)
      expect { Notcurses.align(10, :middle, 4) }.to raise_error(ArgumentError)
      expect { Notcurses.align(2**31, :left, 4) }.to raise_error(ArgumentError)
    end
  end

  # The real cases, with the C code that reads the terminal, are in spec/integration/pty_spec.rb: here the terminal of
  # the check is a pty, and the C code draws on /dev/null.
  describe "check_margins! and the renders that fail because of the margins (ICH-816)" do
    let(:ffi) { Notcurses::FFI }
    let(:pty) { PTY.open }
    let(:tty) { pty.last }
    let(:nc) do
      NcHelpers.open_context(margins: [1, 2, 3, 4]).tap do |ctx|
        ctx.instance_variable_get(:@tty)&.close
        ctx.instance_variable_set(:@tty, tty)
      end
    end

    before { tty.winsize = [24, 80] }

    after do
      nc.close
      pty.each(&:close)
    end

    it "raises if a size is below the margins; does not raise with the right size, with a size of 0 or with one that cannot be read" do
      [[24, 80], [4, 6], [0, 80], [24, 0]].each do |size|
        tty.winsize = size
        expect(nc.check_margins!).to be_nil
      end
      [[3, 80], [24, 5], [3, 5]].each do |size|
        tty.winsize = size
        expect { nc.render }.to raise_error(Notcurses::TerminalTooSmallError,
          "the terminal is #{size.join("x")}, but the margins of the context need at least 4x6 (rows x columns)")
      end
      pty.first.close # the other side of the terminal: the ioctl fails with EIO
      expect(nc.check_margins!).to be_nil
    end

    it "a C render that fails after the check means a terminal that became smaller than the margins, in the context and in the pile" do
      allow(ffi).to receive(:ncpile_render).and_return(-1)
      message = "%s: the terminal became smaller than the margins of the context during the call, " \
                "at least 4x6 is required (rows x columns)"
      expect { nc.render }.to raise_error(Notcurses::TerminalTooSmallError, format(message, "notcurses_render"))
      expect { nc.stdplane.render_pile }.to raise_error(Notcurses::TerminalTooSmallError, format(message, "ncpile_render"))
    end

    it "a refresh with a size that no terminal can have raises, even if the C function returns an error" do
      [0, -1].each do |rc|
        allow(ffi).to receive(:notcurses_refresh_nogvl) do |_, rows, cols|
          rows.write_uint((2**32) - 1)
          cols.write_uint(74)
          rc
        end
        expect { nc.refresh }.to raise_error(Notcurses::TerminalTooSmallError, /\Anotcurses_refresh: the terminal became smaller/)
      end
    end

    it "without an fd of the output the terminal is /dev/tty, if there is one" do
      allow(ffi).to receive(:fileno).and_return(-1)
      found = nc.send(:size_tty, ::FFI::Pointer.new(1))
      expect(found.nil? || found.tty?).to be(true)
      found&.close
    end
  end

  # The real cases are in spec/integration/pty_spec.rb: here the terminal is a pty that the C code does not read.
  describe "the size of the terminal before the init (ICH-821)" do
    let(:pty) { PTY.open }
    let(:tty) { pty.last }

    before { allow_any_instance_of(described_class).to receive(:size_tty).and_return(tty) }

    after { pty.each(&:close) }

    it "a sum of margins that wraps around in the C code is refused" do
      tty.winsize = [24, 80]
      expect { NcHelpers.open_context(margin_t: (2**32) - 1, margin_b: 2, &:dims) }.to raise_error(Notcurses::InitError,
        "the terminal is 24x80, but the context needs at least 4294967298x1 (rows x columns, margins included)")
      expect(tty).to be_closed
      expect(Notcurses.active_context).to be_nil
    end

    it "keeps the terminal open only with margins" do
      tty.winsize = [24, 80]
      NcHelpers.open_context(margins: [1, 2, 3, 4]) { expect(tty).not_to be_closed }
      expect(tty).to be_closed
    end

    it "without margins closes the terminal before the end of new, even if its size cannot be read" do
      pty.first.close # the other side of the terminal: the ioctl fails with EIO
      NcHelpers.open_context do |nc|
        expect(tty).to be_closed
        expect(nc.instance_variable_get(:@tty)).to be_nil
      end
    end
  end
end
