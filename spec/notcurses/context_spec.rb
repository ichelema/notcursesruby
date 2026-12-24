# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "io/console"
require "pty"
require_relative "../support/nc_helpers"

RSpec.describe Notcurses::Context do
  describe "ciclo di vita" do
    it "open con un blocco restituisce il valore del blocco e chiude il contesto" do
      ctx = nil
      result = NcHelpers.open_context do |nc|
        ctx = nc
        expect(Notcurses.active_context).to equal(nc)
        :fatto
      end
      expect(result).to eq(:fatto)
      expect(ctx).to be_closed
      expect(Notcurses.active_context).to be_nil
    end

    it "open chiude il contesto anche se il blocco solleva" do
      ctx = nil
      expect do
        NcHelpers.open_context do |nc|
          ctx = nc
          raise "boom"
        end
      end.to raise_error(RuntimeError, "boom")
      expect(ctx).to be_closed
    end

    it "rifiuta un secondo contesto e ne accetta uno nuovo dopo la chiusura" do
      first = NcHelpers.open_context
      expect { NcHelpers.open_context }.to raise_error(Notcurses::InitError, /già attivo/)
      first.close
      NcHelpers.open_context { |nc| expect(nc).not_to be_closed }
    end

    it "un secondo contesto rifiutato non lascia aperto il file di output" do
      NcHelpers.open_context do
        fds = NcHelpers.open_fd_count
        expect { NcHelpers.open_context(output: "/dev/null") }.to raise_error(Notcurses::InitError, /già attivo/)
        expect(NcHelpers.open_fd_count).to eq(fds)
      end
    end

    it "close è idempotente, stop è un alias, e dopo la chiusura i metodi sollevano ClosedError" do
      nc = NcHelpers.open_context
      plane = nc.stdplane
      expect(nc.close).to be_nil
      expect(nc.stop).to be_nil
      expect(nc).to be_closed
      expect(plane).to be_closed
      expect { nc.render }.to raise_error(Notcurses::ClosedError)
      expect { nc.stdplane }.to raise_error(Notcurses::ClosedError)
      expect { plane.dims }.to raise_error(Notcurses::ClosedError)
      expect(nc.inspect).to include("chiuso").or include("closed")
    end

    it "con un termtype inesistente solleva InitError e ripristina TERM" do
      before = ENV.fetch("TERM", nil)
      expect { NcHelpers.open_context(termtype: "terminale-inesistente-xyz") }.to raise_error(Notcurses::InitError)
      expect(ENV.fetch("TERM", nil)).to eq(before)
      expect(Notcurses.active_context).to be_nil
      NcHelpers.open_context { |nc| expect(nc).not_to be_closed }
    end

    # ICH-226: the internal thread of the init had report_on_exception on, and an error of the C call also ended up on
    # stderr.
    it "un errore nel thread di init arriva al chiamante senza scrivere su stderr e libera il registro" do
      allow(Notcurses::FFI).to receive(:notcurses_init).and_raise(RuntimeError, "boom")
      expect do
        expect { NcHelpers.open_context }.to raise_error(RuntimeError, "boom")
      end.not_to output.to_stderr
      expect(Notcurses.active_context).to be_nil
    end

    # Review of PR #30: an asynchronous exception on return from open_output, before the assignment of the FILE*, left
    # the output file open.
    it "un Thread#raise al ritorno di open_output non lascia aperto il file dell'output" do
      Dir.mktmpdir do |dir|
        fds = NcHelpers.open_fd_count
        result, = NcHelpers.raise_at_c_return(:open_output, event: :return) do
          NcHelpers.open_context(output: File.join(dir, "out"))
        end
        expect([result, NcHelpers.open_fd_count, Notcurses.active_context]).to eq(["interrotto", fds, nil])
      end
    end

    # Review of PR #30: an error inside the rollback of the init thread (here after the real stop of the C code) skipped
    # release_context and fclose: the registry stayed busy. TERM too, which notcurses has already changed with
    # termtype:, goes back to its previous value. ICH-577: the error of the rollback replaced the exception of the
    # caller (Thread#join raised it again).
    [RuntimeError, Interrupt].each do |error|
      it "un errore nel rollback del thread di init lascia al chiamante il suo #{error}, libera il registro e " \
         "non scrive su stderr" do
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
            .to eq(["interrotto", fds, nil, "vt100"])
        end
      ensure
        ENV["TERM"] = term
      end
    end

    # ICH-577: with the NULL pointer the rollback does not stop anything, but it closes the FILE* of the output; an
    # error there replaced the InitError.
    it "un errore nel rollback dopo un init NULL lascia al chiamante l'InitError e libera il registro" do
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

    it "valida le opzioni prima di avviare notcurses" do
      expect { NcHelpers.open_context(output: 42) }.to raise_error(TypeError)
      expect { NcHelpers.open_context(output: ::FFI::Pointer::NULL) }.to raise_error(ArgumentError)
      expect { NcHelpers.open_context(output: "/percorso/inesistente/out") }.to raise_error(Notcurses::InitError)
      expect { NcHelpers.open_context(loglevel: :rumoroso) }.to raise_error(ArgumentError)
      expect { NcHelpers.open_context(scrolling: "si") }.to raise_error(TypeError)
      expect { NcHelpers.open_context(margins: "1,2") }.to raise_error(ArgumentError)
      expect { NcHelpers.open_context(margins: "1", margin_t: 1) }.to raise_error(ArgumentError)
      expect { NcHelpers.open_context(margin_t: -1) }.to raise_error(ArgumentError)
      expect(Notcurses.active_context).to be_nil
    end

    # ICH-789: open_output called output.class in the message and output.inspect in the fopen message.
    it "rifiuta un output dell'utente senza chiamarne i metodi e mostra i byte originali se fopen fallisce" do
      hostile = NcHelpers::Hostile.new(is_a?: true)
      expect { NcHelpers.open_context(output: hostile) }
        .to raise_error(TypeError, "output deve essere nil, String o ::FFI::Pointer (FILE*), non NcHelpers::Hostile")
      expect(hostile.calls).to be_empty

      path = NcHelpers::RecordingString.new("/percorso/inesistente/\u00e9/out".b)
      def path.inspect = raise("inspect dell'utente")
      expect { NcHelpers.open_context(output: path) }.to raise_error(Notcurses::InitError) do |error|
        expect(error.message).to include('fopen("/percorso/inesistente/\xC3\xA9/out", "w") fallita')
      end
      expect(path.calls).to be_empty
      expect(Notcurses.active_context).to be_nil
    end

    # ICH-789: set_margins asked the argument margins.nil? (a Hostile with nil?: true was accepted as the default) and
    # read size and [] of a subclass of Array; the message of lex_margins called margins.inspect.
    it "margins rifiuta un oggetto che si dichiara nil, copia un Array e mostra i byte originali" do
      hostile = NcHelpers::Hostile.new(nil?: true)
      opened = nil
      begin
        expect { opened = NcHelpers.open_context(margins: hostile) }
          .to raise_error(TypeError, "margins deve essere [alto, destra, basso, sinistra] o String, non NcHelpers::Hostile")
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
      def margins.inspect = raise("inspect dell'utente")
      expect { NcHelpers.open_context(margins: margins) }.to raise_error(ArgumentError) do |error|
        expect(error.message).to include('margins = "x\xC3\xA9" non valido')
      end
      expect(margins.calls).to be_empty
      expect(Notcurses.active_context).to be_nil
    end

    it "accetta un FILE* del chiamante e non lo chiude" do
      fp = Notcurses::FFI.fopen("/dev/null", "w")
      NcHelpers.open_context(output: fp, &:render)
      # if the wrapper had closed it, this would be a second fclose
      expect(Notcurses::FFI.fclose(fp)).to eq(0)
    end

    it "applica i margini allo stdplane" do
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
      expect { NcHelpers.open_context(margins: [1, 2, 3]) }.to raise_error(TypeError, /alto, destra/)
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
    it "create_pile su un contesto chiuso dà ClosedError prima degli errori sulle opzioni" do
      closed = NcHelpers.open_context { |nc| nc }
      expect { closed.create_pile(margins: [1, 2, 3]) }.to raise_error(Notcurses::ClosedError, /Context/)
      expect { closed.create_pile(rows: 0, cols: 1) }.to raise_error(Notcurses::ClosedError, /Context/)
      expect { closed.create_pile(rows: 1, cols: 1, x: :center) }.to raise_error(ArgumentError, /Integer/)
    end

    # ICH-759: like a close from a trap handler, deferred to the end of create_pile (Guard). Before, a closed Plane was
    # returned.
    it "create_pile con margins: dà ClosedError se il contesto viene chiuso dopo la creazione del piano C" do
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
    it "ncplane_resize_marginalized di 3.0.18 su una radice ignora i margini del contesto prima del primo render" do
      NcHelpers.open_context(margins: [1, 2, 3, 4]) do |nc|
        root = nc.create_pile(margins: [1, 2, 3, 4])
        expect(root.dims).to eq([16, 68])
        expect(Notcurses::FFI.ncplane_resize_marginalized(root.to_ptr)).to eq(0)
        expect(root.dims).to eq([20, 74])
        expect(root.resize_marginalized.dims).to eq([16, 68])
        root.close
      end
    end

    it "core: true avvia notcurses senza multimedia" do
      NcHelpers.open_context(core: true) { |nc| expect(nc.stdplane.dims).to eq([24, 80]) }
    end

    it "drain_input? e no_winch_sighandler? riportano le opzioni del contesto" do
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
    it "flow_control_disable, flow_control_enable, linesigs?, isig_enable e isig_disable sollevano ClosedError con il contesto chiuso" do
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

  describe "con un contesto aperto" do
    include_context "con un contesto notcurses"

    it "stdplane è sempre lo stesso oggetto, non posseduto" do
      expect(nc.stdplane).to equal(nc.stdplane)
      expect(nc.stdplane).to be_stdplane
      expect(nc.stdplane).not_to be_owned
      expect(nc.stdplane.close).to be_nil
      expect(nc.stdplane).not_to be_closed
    end

    it "top e bottom navigano la pila dello stdplane" do
      expect(nc.top).to eq(nc.stdplane)
      expect(nc.bottom).to eq(nc.stdplane)
      nc.stdplane.create_child(rows: 1, cols: 1) do |child|
        expect(nc.top).to equal(child)
        expect(nc.bottom).to eq(nc.stdplane)
      end
    end

    it "dims e stddim danno le dimensioni dell'area di rendering" do
      expect(nc.dims).to eq([24, 80])
      expect(nc.stddim).to eq([24, 80])
    end

    it "render restituisce self, refresh le dimensioni" do
      expect(nc.render).to equal(nc)
      expect(nc.refresh).to eq([24, 80])
    end

    it "at legge l'ultimo frame scritto, nil fuori dal frame" do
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

    it "cursor_enable controlla i limiti; cursor_disable è idempotente" do
      expect(nc.cursor_disable).to equal(nc)
      expect { nc.cursor_enable(y: 24, x: 0) }.to raise_error(ArgumentError)
      expect { nc.cursor_enable(y: 0, x: 80) }.to raise_error(ArgumentError)
      expect(nc.cursor_enable(y: 1, x: 2)).to equal(nc)
      # without a tty the C code cannot hide the cursor
      expect { nc.cursor_disable }.to raise_error(Notcurses::ContextError)
    end

    it "cursor_yx restituisce la posizione del rasterizzatore" do
      nc.render
      pos = nc.cursor_yx
      expect(pos).to be_nil.or(match([an_instance_of(Integer), an_instance_of(Integer)]))
    end

    it "senza tty lo schermo alternativo e il mouse non sono disponibili" do
      expect { nc.enter_alternate_screen }.to raise_error(Notcurses::ContextError)
      expect { nc.leave_alternate_screen }.to raise_error(Notcurses::ContextError)
      expect { nc.mice_enable }.to raise_error(Notcurses::ContextError)
      expect { nc.mice_enable(events: :clic) }.to raise_error(ArgumentError)
      expect(nc.mice_disable).to equal(nc)
    end

    # ICH-789: Array(events) called respond_to? and to_ary of the argument after to_ptr, and a subclass of Array ran its
    # own reduce; now the wrapper makes a core copy of an Array, and rejects an object with to_ary.
    it "mice_enable non chiama respond_to?, to_ary o reduce di events" do
      hostile = NcHelpers::Hostile.new({respond_to?: true, to_ary: [:all]})
      expect { nc.mice_enable(events: hostile) }
        .to raise_error(ArgumentError, /events = #<NcHelpers::Hostile> non valido/)
      expect(hostile.calls).to be_empty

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
      end.new([:all])
      expect { nc.mice_enable(events: list) }.to raise_error(Notcurses::ContextError)
      expect(list.calls).to be_empty
      expect(nc).not_to be_closed
    end

    it "linesigs_disable e linesigs_enable restituiscono self" do
      expect(nc.linesigs_disable).to equal(nc)
      expect(nc.linesigs_enable).to equal(nc)
    end

    it "isig_enable restituisce self; senza ISIG noto solleva ContextError" do
      expect(nc.isig_enable).to equal(nc)
      stub_const("Notcurses::FFI::ISIG", nil)
      expect { nc.isig_enable }.to raise_error(Notcurses::ContextError, /ISIG non noto/)
    end

    it "isig_disable restituisce self; senza ISIG noto solleva ContextError" do
      allow(nc).to receive(:input_tty).and_return(false) # no terminal: the one of whoever runs the tests stays as it is
      expect(nc.isig_disable).to equal(nc)
      stub_const("Notcurses::FFI::ISIG", nil)
      expect { nc.isig_disable }.to raise_error(Notcurses::ContextError, /ISIG non noto/)
    end

    # With stdin on /dev/null it reads ISIG from /dev/tty; without a controlling
    # terminal (CI, shell without a tty) it returns false instead of raising.
    it "linesigs? senza tty su stdin restituisce un Boolean" do
      expect([true, false]).to include(nc.linesigs?)
    end

    it "linesigs? con STDIN chiuso non solleva IOError: legge /dev/tty, se c'è" do
      allow(STDIN).to receive(:closed?).and_return(true)
      allow(STDIN).to receive(:tty?).and_raise(IOError, "closed stream")
      expect([true, false]).to include(nc.linesigs?)
    end

    it "con drain_input l'input solleva InputError" do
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
    it "get e getvec validano un timeout che si dichiara nil" do
      liar = NcHelpers::Hostile.new(nil?: true)
      expect { nc.get(timeout: liar) }.to raise_error(TypeError, /timeout deve essere un numero reale/)
      expect { nc.getvec(2, timeout: liar) }.to raise_error(TypeError, /timeout deve essere un numero reale/)
      expect(liar.calls).not_to include(:nil?)
    end

    it "getvec legge più blocchi da 8192 slot finché un blocco non è pieno o count è raggiunto" do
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

    it "getvec non chiama il C su un contesto chiuso tra due blocchi (close da un gestore trap)" do
      counts = []
      allow(Notcurses::FFI).to receive(:notcurses_getvec) do |_nc, _deadline, _buf, count|
        counts << count
        count # full block: getvec asks for another one
      end
      reads = 0
      allow(nc).to receive(:to_ptr).and_wrap_original do |original|
        raise Notcurses::ClosedError, "contesto chiuso" if (reads += 1) > 1

        original.call
      end
      expect { nc.getvec(10_000, timeout: 0) }.to raise_error(Notcurses::ClosedError)
      expect(counts).to eq([8192])
    end

    it "espone le capacità del terminale" do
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

    it "capabilities è un value object congelato" do
      caps = nc.capabilities
      expect(caps).to be_frozen
      expect(caps.colors).to eq(256)
      expect(caps.rgb?).to be(true)
      %i[utf8? can_change_colors? can_change_color? halfblocks? quadrants? sextants? octants? braille?].each do |m|
        expect(caps.public_send(m)).to be(true).or be(false)
      end
    end

    it "palette, stats, reset_stats e debug" do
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

    it "create_pile crea la radice di una nuova pila" do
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
    describe "create_pile con margins: e un'area diversa da quella dello stdplane" do
      let(:ffi) { Notcurses::FFI }

      it "porta la radice alle misure dell'area, senza chiamare il suo callback di resize" do
        allow(nc).to receive(:area_dims).and_return([30, 100])
        calls = []
        nc.create_pile(margins: [1, 2, 3, 4], resize: ->(plane) { calls << plane }) do |root|
          expect([root.dims, root.yx]).to eq([[26, 94], [1, 4]])
        end
        nc.create_pile(rows: 2, cols: 3) { |root| expect(root.dims).to eq([2, 3]) }
        expect(calls).to be_empty
      end

      it "con l'area dello stdplane lascia la misura calcolata dal C" do
        expect(ffi).not_to receive(:ncplane_resize_simple)
        nc.create_pile(margins: [1, 2, 3, 4]) { |root| expect(root.dims).to eq([20, 74]) }
      end

      it "se il resize fallisce solleva PlaneError e distrugge il piano" do
        allow(nc).to receive(:area_dims).and_return([30, 100])
        allow(ffi).to receive(:ncplane_resize_simple).and_return(-1)
        before = nc.stats.planes
        generation = nc.generation
        expect { nc.create_pile(margins: [1, 2, 3, 4]) }.to raise_error(Notcurses::PlaneError, /ncplane_resize_simple/)
        expect([nc.stats.planes, nc.generation]).to eq([before, generation + 1])
      end

      it "un'eccezione al ritorno del resize distrugge il piano" do
        error = Class.new(StandardError)
        allow(nc).to receive(:area_dims).and_return([30, 100])
        allow(ffi).to receive(:ncplane_resize_simple).and_wrap_original { |original, *args| original.call(*args).tap { raise error } }
        before = nc.stats.planes
        expect { nc.create_pile(margins: [1, 2, 3, 4]) }.to raise_error(error)
        expect(nc.stats.planes).to eq(before)
      end
    end

    it "drop_planes distrugge tutti i piani tranne lo stdplane, anche le pile di più piani" do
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
    it "drop_planes chiude una Notcurses::UI::App" do
      app = Notcurses::UI::App.new(nc)
      nc.drop_planes
      expect(app).to be_closed
    end

    # a close in the callback is instead deferred to the end of the operation (spec/integration/close_guard_spec.rb)
    it "un callback di resize non può distruggere piani" do
      parent = nc.stdplane.create_child(rows: 4, cols: 4)
      victim = parent.create_child(rows: 1, cols: 1)
      parent.create_child(rows: 1, cols: 1, resize: ->(_p) { nc.drop_planes })
      expect { parent.resize(6, 6) }.to raise_error(Notcurses::ContextError, /callback/)
      expect(victim).not_to be_closed
      parent.family_destroy
    end
  end

  describe "input da stdin chiuso" do
    before(:all) { @nc = NcHelpers.open_context(drain_input: false) }
    after(:all) { @nc&.close }

    it "get restituisce un evento EOF e getvec si ferma al primo EOF" do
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
    it "get e getvec usano il Float validato, senza chiamare coerce o zero? del timeout" do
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

    it "getvec passa al C al massimo 8192 slot, la dimensione della coda di notcurses" do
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
  describe "input da una pipe con un carattere UTF-8 spezzato fra due letture" do
    it "get restituisce tutti i caratteri e close ritorna" do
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
  describe "pin delle librerie al caricamento (ICH-737)" do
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

    it "su Linux le fissa, su macOS no" do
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

    it "un backend ffi senza RTLD_NOLOAD e RTLD_NODELETE carica la gem senza pin" do
      prelude = "FFI::DynamicLibrary.send(:remove_const, :RTLD_NOLOAD)\n" \
                "FFI::DynamicLibrary.send(:remove_const, :RTLD_NODELETE)"
      output, status, timed_out = NcHelpers.run_child(pin_script(prelude), timeout: 20)
      expect(timed_out).to be(false), output
      expect(status).to be_success, output
      expect(output).to eq("pin 0\n")
    end
  end

  describe ".align" do
    it "calcola l'offset di allineamento" do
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
  describe "check_margins! e i render che falliscono per i margini (ICH-816)" do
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

    it "solleva se una misura è sotto i margini; con la misura giusta, a 0 o illeggibile non solleva" do
      [[24, 80], [4, 6], [0, 80], [24, 0]].each do |size|
        tty.winsize = size
        expect(nc.check_margins!).to be_nil
      end
      [[3, 80], [24, 5], [3, 5]].each do |size|
        tty.winsize = size
        expect { nc.render }.to raise_error(Notcurses::TerminalTooSmallError,
          "il terminale è #{size.join("x")}, ma i margini del contesto chiedono almeno 4x6 (righe x colonne)")
      end
      pty.first.close # the other side of the terminal: the ioctl fails with EIO
      expect(nc.check_margins!).to be_nil
    end

    it "un render del C fallito dopo il controllo è un terminale sceso sotto i margini, nel contesto e nella pila" do
      allow(ffi).to receive(:ncpile_render).and_return(-1)
      message = "%s: il terminale è sceso sotto i margini del contesto durante la chiamata, " \
                "servono almeno 4x6 (righe x colonne)"
      expect { nc.render }.to raise_error(Notcurses::TerminalTooSmallError, format(message, "notcurses_render"))
      expect { nc.stdplane.render_pile }.to raise_error(Notcurses::TerminalTooSmallError, format(message, "ncpile_render"))
    end

    it "un refresh con misure che nessun terminale può avere solleva, anche se il C dà un errore" do
      [0, -1].each do |rc|
        allow(ffi).to receive(:notcurses_refresh_nogvl) do |_, rows, cols|
          rows.write_uint((2**32) - 1)
          cols.write_uint(74)
          rc
        end
        expect { nc.refresh }.to raise_error(Notcurses::TerminalTooSmallError, /\Anotcurses_refresh: il terminale è sceso/)
      end
    end

    it "senza un fd dell'output il terminale è /dev/tty, se c'è" do
      allow(ffi).to receive(:fileno).and_return(-1)
      found = nc.send(:size_tty, ::FFI::Pointer.new(1))
      expect(found.nil? || found.tty?).to be(true)
      found&.close
    end
  end
end
