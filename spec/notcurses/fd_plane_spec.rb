# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "json"
require "tempfile"
require "timeout"
require_relative "../support/nc_helpers"

RSpec.describe Notcurses::FdPlane do
  # ogni esempio usa thread: un blocco del wrapper non deve fermare la suite
  around { |example| Timeout.timeout(20) { example.run } }

  def open_fds = NcHelpers.open_fd_count

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Queue#pop con un limite (Queue#pop(timeout:) richiede Ruby 3.2).
  def pop(queue, seconds = 5) = Timeout.timeout(seconds) { queue.pop }

  # Attende che il blocco restituisca un valore vero.
  def wait_until(seconds = 5)
    deadline = now + seconds
    until yield
      raise "condizione non raggiunta in tempo" if now > deadline

      sleep 0.01
    end
  end

  describe "con un contesto condiviso" do
    include_context "con un contesto notcurses"

    let(:plane) { nc.stdplane.create_child(rows: 5, cols: 40) }

    after { plane.close }

    it "passa i byte al blocco nel thread di lettura e chiama on_done: a fine file" do
      reader, writer = IO.pipe
      events = Queue.new
      done = ->(f, error) { events << [:done, f, error] }
      fdp = described_class.new(plane, reader, on_done: done) do |f, bytes|
        events << [:data, f, bytes, Thread.current == Thread.main]
        f.plane.putstr(bytes)
      end
      expect(plane).to be_scrolling
      expect(fdp.plane).to equal(plane)
      expect(fdp.context).to equal(nc)
      expect(fdp.to_ptr.address).to eq(plane.address)
      writer.write("abc")
      kind, obj, bytes, main = pop(events)
      expect([kind, obj, bytes, bytes.encoding, main]).to eq([:data, fdp, "abc", Encoding::BINARY, false])
      writer.write("def\n")
      expect(pop(events)[2]).to eq("def\n")
      expect(fdp).not_to be_done
      writer.close
      expect(pop(events)).to eq([:done, fdp, nil])
      wait_until { fdp.done? }
      expect(plane.contents(rows: 1)).to start_with("abcdef")
      expect(fdp.close).to be_nil
      expect(reader).to be_closed # l'IO passa all'FdPlane, come il fd in ncfdplane_destroy
    end

    it "accetta on_data: al posto del blocco e lo usa con open" do
      reader, writer = IO.pipe
      seen = Queue.new
      kept = nil
      result = described_class.open(plane, reader, on_data: ->(_f, bytes) { seen << bytes }) do |fdp|
        kept = fdp
        writer.write("x")
        pop(seen)
      end
      expect(result).to eq("x")
      expect(kept).to be_closed
      expect(reader).to be_closed
      writer.close
    end

    it "valida gli argomenti prima di avviare il thread" do
      reader, writer = IO.pipe
      noop = ->(*) {}
      expect { described_class.new(plane, reader) }.to raise_error(ArgumentError, /blocco/)
      expect { described_class.new(plane, reader, on_data: noop) { nil } }.to raise_error(ArgumentError, /non entrambi/)
      expect { described_class.new(plane, reader, on_data: 42) }.to raise_error(TypeError)
      expect { described_class.new(plane, reader, on_done: "fine") { nil } }.to raise_error(TypeError)
      expect { described_class.new(plane, 0) { nil } }.to raise_error(TypeError)
      expect { described_class.new(plane, reader, follow: "sì") { nil } }.to raise_error(TypeError)
      expect { described_class.new(:piano, reader) { nil } }.to raise_error(TypeError)
      closed = plane.create_child(rows: 1, cols: 1)
      closed.close
      expect { described_class.new(closed, reader) { nil } }.to raise_error(Notcurses::ClosedError)
      writer.close
      reader.close
      expect { described_class.new(plane, reader) { nil } }.to raise_error(ArgumentError, /chiuso/)
    end

    # ICH-789: io.is_a?(IO), plane.is_a?(Plane), data.nil?/on_done.nil? e class nei messaggi sono codice
    # dell'argomento; il puntatore del piano si legge con Util.ptr_of.
    it "rifiuta io e plane che si dichiarano IO o Plane senza chiamarne i metodi" do
      liar = NcHelpers::Hostile.new(is_a?: true)
      expect { described_class.new(plane, liar) { nil } }
        .to raise_error(TypeError, "io deve essere un IO, non NcHelpers::Hostile")
      expect(liar.calls).to be_empty
      reader, writer = IO.pipe
      expect { described_class.new(liar, reader) { nil } }
        .to raise_error(TypeError, "plane deve essere Notcurses::Plane, non NcHelpers::Hostile")
      expect(liar.calls).to be_empty
    ensure
      writer&.close
      reader&.close
    end

    it "callbacks non chiama nil? di on_data: e on_done: prima di respond_to?(:call)" do
      data = NcHelpers::Hostile.new(nil?: true, respond_to?: false)
      expect { described_class.new(plane, :io, on_data: data) }
        .to raise_error(TypeError, "on_data: deve rispondere a call, non NcHelpers::Hostile")
      expect(data.calls).to eq([:respond_to?])
      done = NcHelpers::Hostile.new(nil?: true, respond_to?: false)
      expect { described_class.new(plane, :io, on_done: done) { nil } }
        .to raise_error(TypeError, "on_done: deve rispondere a call, non NcHelpers::Hostile")
      expect(done.calls).to eq([:respond_to?])
    end

    # ICH-789: start! attivava lo scrolling con plane.scrolling = true, che chiamava to_ptr del piano ricevuto (e
    # closed? via Resource#to_ptr): un to_ptr ridefinito girava e poteva chiudere il piano prima della chiamata C.
    # Ora la chiamata C usa il puntatore di Util.ptr_of.
    it "new non chiama to_ptr né closed? ridefiniti sul piano" do
      reader, writer = IO.pipe
      calls = []
      plane.instance_variable_set(:@user_calls, calls)
      plane.singleton_class.module_eval(<<~RUBY, __FILE__, __LINE__ + 1)
        def to_ptr(...)
          @user_calls << :to_ptr
          super
        end

        def closed?(...)
          @user_calls << :closed?
          super
        end
      RUBY
      fdp = described_class.new(plane, reader) { nil }
      begin
        expect(calls).to be_empty
      ensure
        fdp.close
      end
    ensure
      writer&.close
      reader&.close unless reader&.closed?
    end

    it "con follow: rilegge dopo la fine del file senza consumare CPU" do
      file = Tempfile.new("fdplane")
      file.write("a")
      file.flush
      seen = Queue.new
      dones = Queue.new
      on_done = ->(*) { dones << :done }
      source = File.open(file.path)
      fdp = described_class.new(plane, source, follow: true, on_done: on_done) { |_f, bytes| seen << bytes }
      expect(pop(seen)).to eq("a")
      cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
      sleep 0.5
      expect(Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu).to be < 0.2 # il C: 100% di CPU
      file.write("b")
      file.flush
      expect(pop(seen)).to eq("b")
      expect(dones).to be_empty
      expect(fdp).not_to be_done
      started = now
      fdp.close
      expect(now - started).to be < 1
    ensure
      file&.close!
    end

    it "un errore di lettura arriva a on_done: e termina la lettura" do
      reader, writer = IO.pipe
      done = Queue.new
      fdp = described_class.new(plane, writer, on_done: ->(_f, error) { done << error }) { nil } # IO solo in scrittura
      expect(pop(done)).to be_a(IOError)
      wait_until { fdp.done? }
      fdp.close
      expect(writer).to be_closed
      reader.close
    end

    it "close ferma subito un thread che aspetta dati e chiude tutti i fd" do
      before = open_fds
      reader, writer = IO.pipe
      fdp = described_class.new(plane, reader) { nil }
      sleep 0.1
      started = now
      expect(fdp.close).to be_nil
      expect(now - started).to be < 1
      writer.close
      expect(open_fds).to eq(before)
    end

    it "close interrompe un blocco che aspetta" do
      reader, writer = IO.pipe
      inside = Queue.new
      fdp = described_class.new(plane, reader) do |_f, _bytes|
        inside << true
        sleep 30
      end
      writer.write("x")
      pop(inside)
      started = now
      fdp.close
      expect(now - started).to be < 1
      writer.close
    end

    it "close non interrompe il blocco a metà di un calcolo (solo alle sue attese)" do
      reader, writer = IO.pipe
      inside = Queue.new
      finished = Queue.new
      fdp = described_class.new(plane, reader) do |_f, _bytes|
        inside << true
        t = now
        nil while now - t < 0.3 # come una sequenza di chiamate del wrapper: niente attese
        finished << true
      end
      writer.write("x")
      pop(inside)
      fdp.close
      expect(finished.size).to eq(1)
      writer.close
    end

    it "close aspetta il blocco in corso, che può ancora usare l'FdPlane" do
      reader, writer = IO.pipe
      inside = Queue.new
      seen = []
      fdp = described_class.new(plane, reader) do |f, _bytes|
        inside << true
        deadline = now + 5
        # il kill di close resta in attesa fino alla prima attesa del blocco: Thread.pass non lo consegna
        # (lo consegnano anche i controlli del testo di Plane#putstr e #puttext: vedi le spec di ICH-227)
        Thread.pass until Thread.pending_interrupt? || now > deadline
        seen << f.plane
      end
      writer.write("x")
      pop(inside)
      expect { fdp.close }.not_to raise_error
      expect(seen).to eq([plane])
      expect(fdp).to be_closed
    ensure
      writer&.close
    end

    it "close dal blocco non aspetta se stesso e lascia chiuso l'oggetto" do
      reader, writer = IO.pipe
      events = Queue.new
      fdp = described_class.new(plane, reader) do |f, _bytes|
        events << f.close
        events << (begin; f.plane; rescue Notcurses::ClosedError => e; e; end)
      end
      writer.write("x")
      expect(pop(events)).to be_nil
      expect(pop(events)).to be_a(Notcurses::ClosedError)
      expect(fdp).to be_closed
      expect(reader).to be_closed
      writer.close
    end

    it "un'eccezione nel blocco ferma la lettura e viene rilanciata da close, una volta" do
      reader, writer = IO.pipe
      dones = Queue.new
      fdp = described_class.new(plane, reader, on_done: ->(*) { dones << :done }) do |_f, bytes|
        raise ArgumentError, "boom #{bytes}"
      end
      writer.write("z")
      wait_until { fdp.done? }
      writer.close
      expect { fdp.close }.to raise_error(ArgumentError, "boom z")
      expect(fdp).to be_closed
      expect(fdp.close).to be_nil
      expect(dones).to be_empty
      expect(reader).to be_closed
    end

    it "il blocco gira sempre nel Fiber bloccante del thread di lettura: Util.guard non crea Fiber (ICH-604)" do
      reader, writer = IO.pipe
      fibers = Queue.new
      fdp = described_class.new(plane, reader) { |_f, _bytes| fibers << [Fiber.current, Fiber.current.blocking?] }
      writer.write("a")
      first = pop(fibers)
      writer.write("b")
      second = pop(fibers)
      expect(second.first).to equal(first.first)
      expect(first.last).to be_truthy
      writer.close
      fdp.close
    end

    it "un'eccezione in on_done: viene rilanciata da close" do
      reader, writer = IO.pipe
      fdp = described_class.new(plane, reader, on_done: ->(*) { raise "fine rotta" }) { nil }
      writer.close
      wait_until { fdp.done? }
      expect { fdp.close }.to raise_error(RuntimeError, "fine rotta")
    end

    it "un piano chiuso mentre il thread gira dà ClosedError al blocco, senza use-after-free" do
      own = nc.stdplane.create_child(rows: 3, cols: 10)
      reader, writer = IO.pipe
      fdp = described_class.new(own, reader) { |f, bytes| f.plane.putstr(bytes) }
      own.close
      writer.write("x")
      wait_until { fdp.done? }
      writer.close
      expect { fdp.close }.to raise_error(Notcurses::ClosedError)
    end

    it "close è idempotente, destroy è un alias, e dopo la chiusura i metodi sollevano ClosedError" do
      reader, writer = IO.pipe
      fdp = described_class.new(plane, reader) { nil }
      expect(fdp.destroy).to be_nil
      expect(fdp.close).to be_nil
      expect(fdp).to be_closed
      expect(fdp.inspect).to include("chiuso")
      expect { fdp.plane }.to raise_error(Notcurses::ClosedError)
      expect { fdp.done? }.to raise_error(Notcurses::ClosedError)
      expect { fdp.to_ptr }.to raise_error(Notcurses::ClosedError)
      expect(plane).not_to be_closed # il piano non è dell'FdPlane
      writer.close
    end

    it "drop_planes lo chiude prima di distruggere i piani, senza blocchi" do
      reader, writer = IO.pipe
      fdp = described_class.new(plane, reader) { nil }
      sleep 0.05
      started = now
      nc.drop_planes
      expect(now - started).to be < 1
      expect(fdp).to be_closed
      expect(reader).to be_closed
      writer.close
    end

    # ICH-227. Per Ruby sono attese anche la ricerca con una regex su un testo lungo (da Ruby 3.2, da 127
    # caratteri) e la divisione in grapheme cluster (su Ruby 3.1 sempre): lì il kill di close arriva anche sotto
    # Thread.handle_interrupt(Object => :on_blocking). putstr e puttext le fanno tutte prima della prima scrittura
    # C: close li ferma prima che scrivano, mai a metà testo.
    describe "close durante un metodo di testo (ICH-227)" do
      texts = {
        "ASCII" => "parola " * 60,
        "lettere accentate" => "pàrola " * 60,
        "segni combinanti" => "cafe\u{301} " * 60,
        "bandiere ed emoji ZWJ" => "\u{1F1EE}\u{1F1F9} \u{1F468}\u{200D}\u{1F469} " * 20
      }.freeze
      # testi che putstr scrive in più pezzi, cioè con più chiamate C: righe, EGC lunghi, sequenze ZWJ
      pieces = {
        "righe con lettere accentate" => "riga é\n" * 20,
        "righe con segni combinanti" => "cafe\u{301}\n" * 20,
        "bandiere ed emoji ZWJ" => texts["bandiere ed emoji ZWJ"]
      }.freeze

      # Un piano come quello di un FdPlane (lo scrolling è acceso), chiuso alla fine del blocco. Con page: il blocco
      # riceve quel piano, che resta di chi lo ha creato.
      def with_page(rows, page: nil)
        own = nc.stdplane.create_child(rows: rows, cols: 100) unless page
        own&.scrolling = true
        yield(page || own)
      ensure
        own&.close
      end

      # Il contenuto del piano dopo la scrittura intera, fatta dal thread della spec.
      def whole(rows = 30)
        with_page(rows) do |page|
          yield page
          page.contents
        end
      end

      # Nel thread di lettura: aspetta che close mandi il kill. Thread.pass non lo consegna.
      # @return [Boolean] true se il kill è in attesa
      def await_kill
        deadline = now + 5
        Thread.pass until Thread.pending_interrupt? || now > deadline
        Thread.pending_interrupt?
      end

      # Esegue il blocco nel thread di lettura di un FdPlane, su un piano nuovo o su page, e chiama close quando
      # ready riceve un valore.
      # @return [String] il contenuto del piano dopo close
      def contents_after_close(rows, ready, page: nil)
        with_page(rows, page: page) do |target|
          reader, writer = IO.pipe
          fdp = described_class.new(target, reader) { |f, _bytes| yield f.plane }
          begin
            writer.write("x")
            pop(ready)
          ensure
            # anche se l'attesa di ready scade: il lettore si ferma prima che with_page chiuda il piano
            fdp.close
          end
          target.contents
        ensure
          writer&.close
        end
      end

      # Esegue il blocco nel thread di lettura di un FdPlane, con il kill di close già in attesa.
      # @return [Array(String, Boolean)] il contenuto del piano dopo close; true se il kill era in attesa
      def close_before(rows = 30)
        inside = Queue.new
        pending = nil
        contents = contents_after_close(rows, inside) do |plane|
          inside << true
          pending = await_kill
          yield plane
        end
        [contents, pending]
      end

      # Come close_before, ma il kill arriva dopo la prima scrittura C del blocco: lo stub ferma il thread di
      # lettura subito dopo la prima ncplane_putegc_yx riuscita sul piano, cioè dopo il primo EGC del testo, finché
      # close non ha mandato il kill. Il resto del primo pezzo lo scrive il ciclo Ruby di FFI.ncplane_putstr_yx
      # (inline_reimpl.rb), una ncplane_putegc_yx per EGC, con il kill già in attesa.
      def close_after_first_write(rows = 30, page: nil)
        first_write = Queue.new
        target = pending = nil
        allow(Notcurses::FFI).to receive(:ncplane_putegc_yx).and_wrap_original do |original, *args|
          rc = original.call(*args)
          if pending.nil? && !rc.negative? && args.first.address == target
            first_write << true
            pending = await_kill
          end
          rc
        end
        contents = contents_after_close(rows, first_write, page: page) do |plane|
          target = plane.to_ptr.address
          yield plane
        end
        [contents, pending]
      end

      %i[putstr puttext].each do |method|
        it "#{method} con il kill di close già in attesa scrive tutto il testo oppure niente" do
          texts.each do |name, text|
            write = ->(p) { p.public_send(method, text) }
            contents, pending = close_before(&write)
            expect(pending).to be(true), name
            expect(["", whole(&write)]).to include(contents), name
          end
        end

        it "#{method} dentro Thread.handle_interrupt(Object => :never) scrive tutto il testo anche con il kill in attesa" do
          texts.each do |name, text|
            write = ->(p) { p.public_send(method, text) }
            contents, pending = close_before { |p| Thread.handle_interrupt(Object => :never) { write.call(p) } }
            expect(pending).to be(true), name
            expect(contents).to eq(whole(&write)), name
          end
        end
      end

      # con 3 righe il piano scorre: fra una riga e l'altra c'è anche lo scroll
      texts.to_a.product([30, 3]).each do |(name, text), rows|
        it "puttext scrive tutto il testo se il kill arriva dopo la prima scrittura C: #{name}, piano di #{rows} righe" do
          write = ->(p) { p.puttext(text) }
          contents, pending = close_after_first_write(rows, &write)
          expect(pending).to be(true)
          expect(contents).to eq(whole(rows, &write))
        end
      end

      pieces.each do |name, text|
        it "putstr scrive tutto il testo se il kill arriva dopo la prima scrittura C: #{name}" do
          write = ->(p) { p.putstr(text) }
          contents, pending = close_after_first_write(&write)
          expect(pending).to be(true)
          expect(contents).to eq(whole(&write))
        end
      end

      # Review mirata della PR #60, finding N1. Un callback di resize può portare a 1 colonna anche un piano con
      # l'autogrow, non solo lo stdplane che scorre. write_text! controlla allora di nuovo i caratteri larghi, a
      # metà testo: non deve dividere di nuovo il testo in grapheme, che per Ruby 3.1 è un'attesa.
      it "puttext scrive tutto il testo se un callback di resize porta il piano a 1 colonna dopo la prima scrittura C" do
        page = nc.stdplane.create_child(rows: 1, cols: 6, autogrow: true)
        shrunk = false
        child = page.create_child(rows: 1, cols: 1, resize: lambda { |_plane|
          next if shrunk

          shrunk = true
          page.resize(2, 1)
        })
        contents, pending = close_after_first_write(page: page) { |p| p.puttext("a\nb") }
        expect([pending, shrunk]).to eq([true, true])
        expect([contents, page.dims]).to eq(["ab", [2, 1]])
      ensure
        child&.close
        page&.close
      end

      # Review della PR #60, finding 1: limite documentato (scelta dell'utente del 2026-12-05). Su un piano con
      # l'autogrow il C chiama i callback di resize dei figli dentro la scrittura, a ogni crescita (scroll_down,
      # notcurses.c:1769-1770; ncplane_resize_internal, notcurses.c:1009; resize_callbacks_children,
      # notcurses.c:807-815). Un callback Ruby che aspetta è un'attesa del blocco: lì arriva il kill di close, che
      # salta il resto di scroll_down (il cursore resta sulla riga vecchia, notcurses.c:1766 e 1771).
      describe "su un piano con l'autogrow, mentre il callback di resize di un figlio aspetta" do
        # Il caso gira in un processo figlio con una scadenza (regola 11): close aspetta un thread fermo in un
        # callback, e una regressione che la blocca non deve fermare la suite né toccare gli esempi dopo. Nel
        # figlio il blocco di un FdPlane scrive su un piano con l'autogrow, e il callback di resize di un figlio
        # del piano aspetta gate. NC_MODE sceglie il caso: limite (close mentre il callback aspetta), maschera (la
        # scrittura dentro Thread.handle_interrupt(Object => :never)), orizzontale (come limite, ma il blocco
        # spegne lo scrolling). Il figlio stampa una riga JSON con lo stato del piano dopo close.
        def callback_script = <<~'RUBY'
          require 'json'
          require 'notcurses'

          method = ENV.fetch('NC_METHOD').to_sym
          mode = ENV.fetch('NC_MODE')
          wide = mode == 'orizzontale'
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            page = nc.stdplane.create_child(rows: wide ? 2 : 1, cols: wide ? 3 : 8, autogrow: true)
            ready = Queue.new
            gate = Queue.new
            reader_thread = nil
            page.create_child(rows: 1, cols: 1, resize: lambda { |_plane|
              reader_thread = Thread.current
              ready << true
              gate.pop
            })
            reader, writer = IO.pipe
            fdp = Notcurses::FdPlane.new(page, reader) do |f, _bytes|
              f.plane.scrolling = false if wide
              write = -> { f.plane.public_send(method, wide ? 'abcdef' : "abc\ndef") }
              mode == 'maschera' ? Thread.handle_interrupt(Object => :never) { write.call } : write.call
            end
            writer.write('x')
            ready.pop
            state = {}
            if mode == 'maschera'
              closer = Thread.new { fdp.close }
              # gate si apre solo quando close ha mandato il kill: il thread di lettura lo ha in attesa
              sleep 0.01 until reader_thread.pending_interrupt? || !closer.alive?
              state[:waiting] = closer.join(0.3).nil?
              gate.close
              state[:returned] = !closer.join(5).nil?
            else
              started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
              fdp.close
              state[:close_ms] = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
              gate.close
            end
            state.merge!(contents: page.contents, dims: page.dims, cursor: page.cursor)
            unless mode == 'maschera'
              # una scrittura senza coordinate parte dal cursore lasciato dall'interruzione
              page.putstr('Z')
              state[:after] = page.contents
            end
            puts JSON.generate(state)
          end
        RUBY

        # @return [Hash] lo stato stampato dal figlio
        def callback_case(method, mode)
          env = {"TERM" => "xterm-256color", "NC_METHOD" => method.to_s, "NC_MODE" => mode}
          out, status, timed_out = NcHelpers.run_child(callback_script, timeout: 10, env: env)
          expect([timed_out, status.exitstatus]).to eq([false, 0]), out
          JSON.parse(out.force_encoding("UTF-8").lines.last)
        end

        %i[putstr puttext].each do |method|
          it "close ferma #{method} all'attesa del callback: il testo resta scritto fino a lì" do
            state = callback_case(method, "limite")
            expect(state["close_ms"]).to be < 1000
            # il piano è già cresciuto e il cursore è all'inizio della riga scritta: la scrittura dopo la copre
            expect(state.values_at("contents", "dims", "cursor", "after")).to eq(["abc", [2, 8], [0, 0], "Zbc"])
          end

          # il consiglio dello YARD (regola 22), con la sua avvertenza: close aspetta anche il callback
          it "#{method} dentro Thread.handle_interrupt(Object => :never) scrive tutto, e close aspetta il callback" do
            state = callback_case(method, "maschera")
            expect(state.values_at("waiting", "returned", "contents", "dims")).to eq([true, true, "abcdef", [2, 8]])
          end
        end

        # Review mirata, finding N3: senza scrolling l'autogrow allarga il piano (ncplane_put, notcurses.c:1895-1896)
        # e non riporta il cursore a inizio riga.
        it "con lo scrolling spento dal blocco il piano cresce in larghezza e il cursore resta dopo il testo" do
          state = callback_case(:putstr, "orizzontale")
          expect(state.values_at("contents", "dims", "cursor", "after")).to eq(["abc", [2, 4], [0, 3], "abcZ"])
        end
      end
    end
  end

  describe "chiusura del contesto" do
    it "Context#close chiude un FdPlane in lettura prima di notcurses_stop" do
      reader, writer = IO.pipe
      fdp = nil
      started = nil
      NcHelpers.open_context do |ctx|
        pl = ctx.stdplane.create_child(rows: 3, cols: 10)
        fdp = described_class.new(pl, reader) { |f, bytes| f.plane.putstr(bytes) }
        writer.write("x")
        started = now
      end
      expect(now - started).to be < 1
      expect(fdp).to be_closed
      expect(reader).to be_closed
      writer.close
    end

    it "Context#close rilancia l'eccezione del blocco dopo notcurses_stop" do
      reader, writer = IO.pipe
      ctx = NcHelpers.open_context
      fdp = described_class.new(ctx.stdplane, reader) { raise IndexError, "nel blocco" }
      writer.write("x")
      wait_until { fdp.done? }
      expect { ctx.close }.to raise_error(IndexError, "nel blocco")
      expect(ctx).to be_closed
      expect(Notcurses.active_context).to be_nil
      writer.close
    end
  end
end
