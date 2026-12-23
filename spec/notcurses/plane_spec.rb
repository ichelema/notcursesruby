# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "open3"
require "rbconfig"
require_relative "../support/nc_helpers"

RSpec.describe Notcurses::Plane do
  include_context "con un contesto notcurses"

  let(:std) { nc.stdplane }

  # Figlio dello stdplane distrutto alla fine dell'esempio.
  # Figlio dello stdplane per un esempio. Alla fine distrugge l'intera famiglia:
  # close riaggancerebbe allo stdplane i figli creati nell'esempio, e un piano
  # rimasto (per esempio in fondo allo z-order) cambierebbe gli esempi successivi.
  def with_parent(rows: 10, cols: 20, y: 3, x: 4, **opts)
    parent = std.create_child(rows: rows, cols: cols, y: y, x: x, **opts)
    yield parent
  ensure
    parent.family_destroy if parent && !parent.closed?
  end

  # Piani della pila dello stdplane, dall'alto in basso.
  def z_order
    planes = []
    plane = nc.top
    while plane
      planes << plane
      plane = plane.below
    end
    planes
  end

  # Testo della riga y letto con le funzioni raw (l'output di Plane è provato altrove).
  def raw_put(plane, y, x, text) = Notcurses::FFI.ncplane_putstr_yx(plane.to_ptr, y, x, text)

  describe "creazione e distruzione" do
    it "create_child crea un figlio posseduto, chiuso dal blocco" do
      kept = nil
      result = std.create_child(rows: 10, cols: 20, y: 3, x: 4) do |parent|
        child = parent.create_child(rows: 2, cols: 3, y: 1, x: 2, name: "figlio")
        kept = child
        expect(child).to be_owned
        expect(child.dims).to eq([2, 3])
        expect(child.yx).to eq([1, 2])
        expect(child.abs_yx).to eq([4, 6])
        expect(child.name).to eq("figlio")
        expect(child.parent).to equal(parent)
        expect(child.context).to equal(nc)
        :ok
      end
      expect(result).to eq(:ok)
      expect(kept).not_to be_closed # il blocco chiude solo il genitore: il figlio passa allo stdplane
      expect(kept.parent).to eq(std)
      kept.close
    end

    it "accetta gli allineamenti come simboli" do
      with_parent do |parent|
        c = parent.create_child(rows: 2, cols: 4, y: :bottom, x: :center)
        expect(c.yx).to eq([8, 8])
        parent.resize(12, 30)
        c.resize_realign
        expect(c.yx).to eq([10, 13])
        expect { parent.create_child(rows: 1, cols: 1, x: :top) }.to raise_error(ArgumentError)
        expect { parent.create_child(rows: 1, cols: 1, y: :middle) }.to raise_error(ArgumentError)
      end
    end

    # ICH-757: senza il flag il C lascia margin_b e margin_r non inizializzati (ncplane_resize_marginalized li legge)
    it "margins: passa NCPLANE_OPTION_MARGINALIZED: il C calcola dimensioni e posizione e ricorda basso e destra" do
      with_parent do |parent|
        sent = nil
        allow(Notcurses::FFI).to receive(:ncplane_create).and_wrap_original do |m, ptr, opts|
          sent = %i[y x rows cols margin_b margin_r].map { |k| opts[k] } << (opts[:flags] & Notcurses::FFI::NCPLANE_OPTION_MARGINALIZED)
          m.call(ptr, opts)
        end
        m = parent.create_child(margins: [1, 2, 3, 4])
        # la struct, non solo il piano: un piano C nuovo può avere 3 e 2 lasciati da un piano liberato
        expect(sent).to eq([1, 4, 0, 0, 3, 2, Notcurses::FFI::NCPLANE_OPTION_MARGINALIZED])
        fields = m.send(:internals, m.to_ptr)
        expect([m.dims, m.yx, fields[:margin_b], fields[:margin_r]]).to eq([[6, 14], [1, 4], 3, 2])
        tiny = parent.create_child(margins: [9, 19, 9, 19])
        expect(tiny.dims).to eq([1, 1])
        expect { parent.create_child(margins: [1, 2, 3]) }.to raise_error(TypeError)
        expect { parent.create_child(margins: [1, 2, 3, -4]) }.to raise_error(ArgumentError)
        expect { parent.create_child(margins: [0, 0, 0, 0], rows: 2) }.to raise_error(ArgumentError)
      end
    end

    # ICH-757: con il flag il C fa il calcolo che il wrapper faceva in Ruby (Plane.marginalized_dims), anche per
    # una radice di pila (notcurses_term_dim_yx, come Context#dims) e per Visual#create_plane
    it "margins: dà le dimensioni e la posizione di Plane.marginalized_dims (figlio, radice di pila, visual)" do
      big = 0x7fff_ffff
      all = [[0, 0, 0, 0], [1, 2, 3, 4], [4, 3, 2, 1], [5, 10, 5, 10], [9, 19, 9, 19], [10, 20, 10, 20],
        [20, 30, 40, 50], [big, 0, 0, 0], [0, big, 0, 0], [0, 0, big, 0], [0, 0, 0, big], [big, big, big, big]]
      geometry = ->(plane) { [plane.dims, plane.yx] }
      visual = Notcurses::Visual.from_rgba("\xff".b * 16, rows: 2, cols: 2)
      with_parent do |parent|
        all.each do |m|
          inside = [Notcurses::Plane.marginalized_dims(parent.dims, m), [m[0], m[3]]]
          alone = [Notcurses::Plane.marginalized_dims(nc.dims, m), [m[0], m[3]]]
          expect(geometry.call(parent.create_child(margins: m))).to eq(inside), m.inspect
          expect(visual.create_plane(margins: m, parent: parent, blitter: :ascii, &geometry)).to eq(inside), m.inspect
          expect(nc.create_pile(margins: m, &geometry)).to eq(alone), m.inspect
          expect(visual.create_plane(margins: m, blitter: :ascii, &geometry)).to eq(alone), m.inspect
        end
      end
    ensure
      visual&.close
    end

    it "margins: su un piano chiuso dà ClosedError prima degli errori sulle opzioni" do
      closed = std.create_child(rows: 2, cols: 2)
      closed.close
      expect { closed.create_child(margins: [1, 2, 3]) }.to raise_error(Notcurses::ClosedError, /Plane/)
      expect { closed.create_child(margins: [1, 2, 3, 4], rows: 1) }.to raise_error(Notcurses::ClosedError, /Plane/)
    end

    # ICH-757: ncplane_dup crea la copia senza NCPLANE_OPTION_MARGINALIZED (notcurses.c:766-781), quindi senza
    # i margini nel C: resize_marginalized della copia usa i margini Ruby (i margini C della copia non si leggono)
    it "la copia di duplicate di un piano con margins: torna ai margini con resize_marginalized" do
      with_parent do |parent|
        copy = parent.create_child(margins: [1, 2, 3, 4]).duplicate
        parent.resize(12, 30)
        copy.resize_marginalized
        expect([copy.dims, copy.yx]).to eq([[8, 24], [1, 4]])
        copy.move(5, 5)
        copy.resize_marginalized
        expect([copy.dims, copy.yx]).to eq([[8, 24], [1, 4]])
      end
    end

    it "valida le opzioni" do
      with_parent do |parent|
        expect { parent.create_child(rows: 0, cols: 1) }.to raise_error(ArgumentError)
        expect { parent.create_child(rows: 1, cols: nil) }.to raise_error(TypeError)
        expect { parent.create_child(rows: 1, cols: 1, y: 2**31) }.to raise_error(ArgumentError)
        expect { parent.create_child(rows: 1, cols: 1, fixed: "no") }.to raise_error(TypeError)
        expect { parent.create_child(rows: 1, cols: 1, name: "a\0b") }.to raise_error(ArgumentError)
        expect { parent.create_child(rows: 1, cols: 1, resize: :enorme) }.to raise_error(ArgumentError)
        expect { parent.create_child(rows: 1, cols: 1, resize: 42) }.to raise_error(TypeError)
        expect { parent.create_child(rows: 1, cols: 1, resize: :marginalized) }.to raise_error(ArgumentError)
      end
    end

    it "close distrugge solo il piano: i figli passano al genitore" do
      with_parent do |parent|
        mid = parent.create_child(rows: 4, cols: 4, y: 1, x: 1)
        leaf = mid.create_child(rows: 1, cols: 1, y: 1, x: 1)
        expect(mid.close).to be_nil
        expect(mid).to be_closed
        expect(mid.destroy).to be_nil
        expect(leaf).not_to be_closed
        expect(leaf.parent).to equal(parent)
        expect(leaf.abs_yx).to eq([5, 6])
        expect { mid.dims }.to raise_error(Notcurses::ClosedError)
      end
    end

    it "la distruzione di una radice fa dei figli le radici di nuove pile" do
      root = nc.create_pile(rows: 4, cols: 4)
      a = root.create_child(rows: 1, cols: 1)
      root.close
      expect(a).to be_root
      a.close
    end

    it "family_destroy distrugge i discendenti e solo quelli" do
      with_parent do |parent|
        a = parent.create_child(rows: 2, cols: 2)
        b = a.create_child(rows: 1, cols: 1)
        sibling = parent.create_child(rows: 1, cols: 1)
        expect(a.family_destroy).to be_nil
        expect([a, b]).to all(be_closed)
        expect(sibling).not_to be_closed
        expect(parent).not_to be_closed
      end
      expect { std.family_destroy }.to raise_error(Notcurses::PlaneError)
    end

    it "duplicate copia contenuto e posizione (bug di posizione e z-order di 3.0.18 aggirati)" do
      with_parent do |parent|
        c = parent.create_child(rows: 2, cols: 3, y: 2, x: 1, vscroll: true, name: "orig")
        raw_put(c, 0, 0, "abc")
        c.duplicate do |d|
          expect(d).to be_owned
          expect(d.yx).to eq(c.yx)
          expect(d.abs_yx).to eq(c.abs_yx)
          expect(d.parent).to equal(parent)
          expect(c.above).to equal(d)
          expect(d.scrolling?).to be(true)
          expect(d.name).to eq("orig")
          egc = Notcurses::FFI.ncplane_at_yx(d.to_ptr, 0, 1, nil, nil)
          expect(Notcurses::Util.take_string(egc)).to eq("b")
        end
        root = nc.create_pile(rows: 2, cols: 2, y: 5, x: 6)
        copy = root.duplicate
        expect(copy.abs_yx).to eq([5, 6])
        expect(copy.parent).to equal(root)
        root.family_destroy
        expect(copy).to be_closed
      end
    end

    # ncplane_dup di 3.0.18 crea la copia con flags = 0 e copia solo halign (notcurses.c:779, 791-796) (ICH-216).
    it "duplicate copia il flag fixed e l'allineamento verticale (prima: la copia scorreva e non si riallineava)" do
      with_parent(rows: 4, cols: 4, vscroll: true) do |p|
        fixed = p.create_child(rows: 1, cols: 1, y: 3, fixed: true)
        loose = p.create_child(rows: 1, cols: 1, y: 3)
        fixed.duplicate do |d|
          p.putstr("\n\n", y: 3, x: 0) # due scroll di p: i figli non fissi salgono di una riga per scroll
          expect(loose.y).to eq(1)
          expect(d.yx).to eq(fixed.yx) # prima: [1, 0]
        end
      end
      with_parent do |parent|
        c = parent.create_child(rows: 2, cols: 4, y: :bottom, x: :center)
        c.duplicate do |d|
          parent.resize(12, 30)
          c.resize_realign
          d.resize_realign
          expect(d.yx).to eq([10, 13]) # prima: [8, 13]
        end
      end
    end
  end

  describe "resize" do
    it "resize tiene l'origine e il contenuto" do
      with_parent do |parent|
        raw_put(parent, 0, 0, "xy")
        expect(parent.resize(2, 5)).to equal(parent)
        expect(parent.dims).to eq([2, 5])
        expect(parent.yx).to eq([3, 4])
        expect { std.resize(10, 10) }.to raise_error(Notcurses::PlaneError)
        expect { parent.resize(0, 1) }.to raise_error(ArgumentError)
      end
    end

    it "resize_region conserva una regione e rifiuta i casi rotti di 3.0.18" do
      with_parent(rows: 3, cols: 4) do |p|
        raw_put(p, 0, 0, "abcd")
        p.resize_region(rows: 4, cols: 6, keep_y: 0, keep_x: 1, keep_rows: 1, keep_cols: 2, y_off: -1, x_off: -1)
        expect(p.dims).to eq([4, 6])
        expect(p.yx).to eq([2, 4])
        egc = Notcurses::FFI.ncplane_at_yx(p.to_ptr, 1, 1, nil, nil)
        expect(Notcurses::Util.take_string(egc)).to eq("b")
        expect { p.resize_region(rows: 4, cols: 6, keep_rows: 2, keep_cols: 3, x_off: -4) }.to raise_error(ArgumentError)
        expect { p.resize_region(rows: 4, cols: 6, y_off: 1) }.to raise_error(ArgumentError)
        expect { p.resize_region(rows: 4, cols: 6, keep_rows: 1) }.to raise_error(ArgumentError)
        expect { p.resize_region(rows: 4, cols: 6, keep_rows: 1, keep_cols: 1) }.to raise_error(ArgumentError)
        expect { p.resize_region(rows: 6, cols: 6, keep_rows: 4, keep_cols: 6, y_off: -1) }.to raise_error(ArgumentError)
        expect { p.resize_region(rows: 4, cols: 6, keep_y: 4, keep_rows: 1, keep_cols: 1) }.to raise_error(Notcurses::PlaneError)
      end
    end

    # il motivo del limite è nel commento di Plane.area!
    describe "area oltre 2^31 - 1 celle (ICH-792)" do
      # prima del fix: SIGABRT o SIGSEGV nel processo figlio
      ["p.resize(65_536, 65_536)", "p.resize_region(rows: 65_536, cols: 65_536)",
        "p.resize_region(rows: 65_536, cols: 65_536, keep_rows: 2, keep_cols: 2)"].each do |call|
        it "#{call} solleva ArgumentError e il processo continua" do
          script = <<~RUBY
            require 'notcurses'
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true, drain_input: true) do |nc|
              p = nc.stdplane.create_child(rows: 5, cols: 10)
              begin
                #{call}
              rescue ArgumentError => e
                puts e.message
              end
              puts "scritte \#{p.putstr("ciao", y: 4, x: 0)} colonne su \#{p.dims}"
            end
          RUBY
          out, status, timed_out = NcHelpers.run_child(script, timeout: 30)
          expect(timed_out).to be(false), out
          expect(status.exitstatus).to eq(0), out
          expect(out).to include("65536x65536 celle: troppe", "al massimo 2147483647", "scritte 4 colonne su [5, 10]")
        end
      end

      # il confine si prova qui: attraverso il C un piano da 2^31 - 1 celle chiede 32 GiB
      it "il limite è esatto" do
        [[1, (2**31) - 1], [(2**31) - 1, 1], [46_340, 46_341]].each do |rows, cols|
          expect { described_class.area!(rows, cols) }.not_to raise_error
        end
        [[1, 2**31], [2, 2**30], [46_341, 46_341]].each do |rows, cols|
          expect { described_class.area!(rows, cols) }.to raise_error(ArgumentError, /\A#{rows}x#{cols} celle: troppe/)
        end
      end

      # piano che ha fatto scroll, con l'egcpool pieno, un glifo largo e colori non di default, e un figlio con un
      # callback di resize; il secondo argomento del blocco legge tutto quello che un rifiuto lascia com'era
      def with_busy_plane
        with_parent(rows: 4, cols: 8, vscroll: true) do |p|
          p.putstr("via", y: 0, x: 0)
          p.scrollup(lines: 1)
          NcHelpers.fill_egcpool(p)
          NcHelpers.occupy_row(p, 3)
          resized = 0
          p.create_child(rows: 1, cols: 1).set_resize_callback { resized += 1 }
          yield p, -> { [NcHelpers.plane_snapshot(p), p.yx, resized] }
        end
      end

      it "un piano occupato che ha fatto scroll resta com'era, e i callback dei figli non partono" do
        with_busy_plane do |p, state|
          before = state.call
          expect { p.resize(46_341, 46_341) }.to raise_error(ArgumentError, /troppe/)
          expect { p.resize_region(rows: 46_341, cols: 46_341, keep_rows: 1, keep_cols: 1) }.to raise_error(ArgumentError, /troppe/)
          expect(state.call).to eq(before)
        end
      end

      it "conta righe per colonne in ogni metodo che ridimensiona o crea un piano" do
        with_parent do |p|
          Notcurses::Visual.from_rgba("\xff" * 16, rows: 2, cols: 2) do |visual|
            calls = {
              resize: ->(rows, cols) { p.resize(rows, cols) },
              resize_region: ->(rows, cols) { p.resize_region(rows: rows, cols: cols) },
              create_child: ->(rows, cols) { p.create_child(rows: rows, cols: cols) },
              create_pile: ->(rows, cols) { nc.create_pile(rows: rows, cols: cols) },
              create_plane: ->(rows, cols) { visual.create_plane(rows: rows, cols: cols) }
            }
            [[2, 2**30], [2**30, 2]].each do |rows, cols|
              calls.each do |name, call|
                expect { call.call(rows, cols) }.to raise_error(ArgumentError, /\A#{rows}x#{cols} celle: troppe/), name.to_s
              end
            end
          end
        end
      end

      it "su un piano chiuso l'area dà ArgumentError, come ogni misura non valida" do
        p = std.create_child(rows: 1, cols: 1)
        p.close
        expect { p.resize(65_536, 65_536) }.to raise_error(ArgumentError, /troppe/)
        expect { p.resize(2, 2) }.to raise_error(Notcurses::ClosedError)
      end

      # 113025455x19 sta nel limite, ma il primo passo ha 113025456 righe in più: 2^32 + 13 celle. Serve un piano da
      # 32 GiB, quindi le misure di partenza sono finte: senza il controllo il C rifiuta la regione (PlaneError).
      it "resize_region controlla il piano intermedio del resize in due passi prima di toccare il piano" do
        with_busy_plane do |p, state|
          before = state.call
          region = {keep_x: (2**31) - 2, keep_rows: 1, keep_cols: 1}
          expect { p.resize_region(rows: 113_025_455, cols: 19, **region) }.to raise_error(Notcurses::PlaneError)
          allow(p).to receive(:dims).and_return([1, (2**31) - 1])
          expect { p.resize_region(rows: 113_025_455, cols: 19, **region) }
            .to raise_error(ArgumentError, /226050911x19 celle: troppe/)
          allow(p).to receive(:dims).and_call_original
          expect(state.call).to eq(before)
        end
      end
    end

    # Con keep_x > 0 il C di 3.0.18 rilascia dall'egcpool gli EGC di una parte della regione conservata
    # (notcurses.c:998-1000): prima del fix quelle celle restavano vuote (ICH-215).
    context "resize_region con keep_x > 0 e EGC di più di 4 byte nella regione conservata" do
      # Riga di 8 celle strette, ognuna con un EGC di 5 byte: una lettera da first in poi e due segni combinanti.
      def marked(first) = Array.new(8) { |i| "#{(first.ord + i).chr}\u0301\u0302" }

      it "conserva emoji con ZWJ e con modificatore e lettere con segni combinanti (prima: celle vuote nella riga 0)" do
        with_parent(rows: 2, cols: 8) do |p|
          p.putstr("ab👍🏽cd", y: 0, x: 0)
          p.putegc("👨\u200D🚀", y: 0, x: 6)
          p.putstr(marked("a").join, y: 1, x: 0)
          p.move_cursor(1, 7)
          p.resize_region(rows: 2, cols: 6, keep_x: 2, keep_rows: 2, keep_cols: 6)
          expect([p.dims, p.yx, p.cursor]).to eq([[2, 6], [3, 6], [1, 5]])
          expect(p.contents(y: 0, rows: 1)).to eq("👍🏽cd👨\u200D🚀") # prima: "👍🏽cd"
          expect([p.at(y: 0, x: 0).egc, p.at(y: 0, x: 4).egc, p.at(y: 0, x: 5).egc]).to eq(%W[👍🏽 👨\u200D🚀 👨\u200D🚀])
          expect(Array.new(6) { |x| p.at(y: 1, x: x).egc }).to eq(marked("c").first(6))
        end
      end

      it "conserva gli EGC anche quando keep_x supera le nuove colonne (prima: vuote le righe 0 e 1)" do
        with_parent(rows: 3, cols: 8) do |p|
          3.times { |y| p.putstr(marked("a".ord + (8 * y)).join, y: y, x: 0) }
          p.resize_region(rows: 3, cols: 3, keep_x: 5, keep_rows: 3, keep_cols: 3)
          expect(p.dims).to eq([3, 3])
          3.times do |y|
            expect(Array.new(3) { |x| p.at(y: y, x: x).egc }).to eq(marked("a".ord + (8 * y))[5, 3])
          end
          p.putstr(marked("A").first(3).join, y: 0, x: 0) # una cella corrotta mostrerebbe l'EGC di un'altra
          expect(Array.new(3) { |x| p.at(y: 1, x: x).egc }).to eq(marked("i")[5, 3])
        end
      end

      it "conserva ogni riga di un piano che ha già fatto scroll (prima del fix: una riga persa)" do
        with_parent(rows: 3, cols: 8, vscroll: true) do |p|
          3.times { |y| p.putstr(marked("a".ord + (8 * y)).join, y: y, x: 0) }
          p.putstr("\n#{marked("A").join}") # scroll di una riga: logrow diventa 1
          p.resize_region(rows: 3, cols: 6, keep_x: 2, keep_rows: 3, keep_cols: 6)
          rows = Array.new(3) { |y| Array.new(6) { |x| p.at(y: y, x: x).egc } }
          expect(rows).to eq([marked("i")[2, 6], marked("q")[2, 6], marked("A")[2, 6]])
        end
      end

      # con la malloc fallita (notcurses.c:921) il primo passo non tocca il piano
      it "lascia com'era un piano che ha già fatto scroll quando il primo passo fallisce (prima: righe permutate)" do
        skip "manca #{NcHelpers::MALLOC_DEBUG}" unless File.exist?(NcHelpers::MALLOC_DEBUG)
        script = <<~RUBY
          require 'notcurses'
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            pl = nc.stdplane.create_child(rows: 3, cols: 4, vscroll: true)
            %w[aaaa bbbb cccc].each_with_index { |s, y| pl.putstr(s, y: y, x: 0) }
            pl.putstr("\\ndddd")
            Process.setrlimit(:AS, 1_500_000_000)
            begin
              pl.resize_region(rows: 50_000_000, cols: 4, keep_x: 1, keep_rows: 3, keep_cols: 3)
            rescue Notcurses::PlaneError
              nil
            end
            p [pl.dims, Array.new(3) { |y| pl.contents(y: y, rows: 1) }]
          end
        RUBY
        expect(NcHelpers.heap_check(script)).to eq([0, %([[3, 4], ["bbbb", "cccc", "dddd"]]\n)])
      end

      it "chiama due volte i callback di resize dei figli (il resize è in due passi), una sola senza keep_x" do
        with_parent(rows: 2, cols: 8) do |p|
          seen = []
          p.create_child(rows: 1, cols: 1, resize: ->(_) { seen << p.dims })
          p.resize_region(rows: 2, cols: 6, keep_x: 2, keep_rows: 2, keep_cols: 6)
          expect(seen).to eq([[3, 6], [2, 6]])
          p.resize_region(rows: 2, cols: 4, keep_rows: 2, keep_cols: 4)
          expect(seen.size).to eq(3)
        end
      end

      it "arriva alle dimensioni chieste anche se il callback di un figlio solleva; una regione fuori dal piano non lo cambia" do
        with_parent(rows: 2, cols: 8) do |p|
          expect { p.resize_region(rows: 2, cols: 6, keep_y: 2, keep_x: 2, keep_rows: 1, keep_cols: 6) }
            .to raise_error(Notcurses::PlaneError)
          expect([p.dims, p.yx]).to eq([[2, 8], [3, 4]])
          p.create_child(rows: 1, cols: 1, resize: ->(_) { raise ArgumentError, "dal callback" })
          expect { p.resize_region(rows: 2, cols: 6, keep_x: 2, keep_rows: 2, keep_cols: 6) }
            .to raise_error(ArgumentError, "dal callback")
          expect([p.dims, p.yx]).to eq([[2, 6], [3, 6]])
        end
      end

      # Con le righe in più del primo passo il ciclo di rilascio del C (notcurses.c:998-1000) parte oltre la fine
      # della riga e non rilascia nemmeno gli EGC delle celle scartate: restavano nel pool (review del round 2).
      it "rilascia gli EGC delle celle scartate: ritagli ripetuti non riempiono l'egcpool (prima: ArgumentError al terzo)" do
        with_parent(rows: 1, cols: 4) do |p|
          big = NcHelpers.big_egc("a") # 6 MB: tre copie superano i 16 MiB del pool
          4.times do
            p.putstr("K", y: 0, x: 1)
            p.putstr(big, y: 0, x: 2)
            p.resize_region(rows: 1, cols: 3, keep_x: 1, keep_rows: 1, keep_cols: 1)
            expect(p.contents).to eq("K")
            p.resize(1, 4)
          end
        end
      end

      # I callback di resize dei figli girano fra i due passi e possono svuotare il pool del piano: il rilascio degli
      # EGC scartati non deve leggere un pool vuoto né rilasciare la cella base o gli EGC scritti dal callback
      # (review del round 3).
      it "un callback che svuota il piano non rompe il rilascio degli EGC scartati (prima: NullPointerError, cella base persa)" do
        marked = "a\u0301\u0302" # 5 byte, nel pool
        with_parent(rows: 1, cols: 4) do |p|
          p.putstr(marked, y: 0, x: 2)
          p.create_child(rows: 1, cols: 1, resize: ->(_) { p.erase })
          expect { p.resize_region(rows: 1, cols: 3, keep_x: 1, keep_rows: 1, keep_cols: 1) }.not_to raise_error
        end
        with_parent(rows: 1, cols: 4) do |p|
          p.putstr(marked, y: 0, x: 2)
          p.create_child(rows: 1, cols: 1, resize: lambda { |_|
            p.erase
            p.set_base(egc: "B\u0301\u0302")
          })
          p.resize_region(rows: 1, cols: 3, keep_x: 1, keep_rows: 1, keep_cols: 1)
          expect(p.base.egc).to eq("B\u0301\u0302")
        end
      end

      it "un callback che svuota e riscrive il piano non fa rilasciare offset fuori dal pool nuovo (prima: abort)" do
        skip "serve libc_malloc_debug di glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
        script = <<~RUBY
          require 'notcurses'
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true, drain_input: true) do |nc|
            pl = nc.stdplane.create_child(rows: 60, cols: 200)
            60.times { |y| pl.putstr('👍🏽' * 100, y: y, x: 0) }
            pl.create_child(rows: 1, cols: 1, resize: ->(_) { pl.erase; pl.putstr('👍🏽 title', y: 0, x: 0) })
            pl.resize_region(rows: 60, cols: 190, keep_x: 10, keep_rows: 60, keep_cols: 190)
            puts pl.contents(y: 0, rows: 1)
          end
        RUBY
        status, out = NcHelpers.heap_check(script)
        expect(status).to eq(0), out
        expect(out).to include("👍🏽 title")
      end

      it "completa il secondo passo anche se il callback di un figlio rimette il piano nella colonna di prima " \
         "(prima: alto 3, con una riga vuota in cima)" do
        with_parent(rows: 2, cols: 8, y: 3, x: 4) do |p|
          p.putstr("abcdefgh", y: 0, x: 0)
          p.create_child(rows: 1, cols: 1, resize: ->(_) { p.move(p.y, 4) })
          p.resize_region(rows: 2, cols: 6, keep_x: 2, keep_rows: 2, keep_cols: 6)
          expect([p.dims, p.yx, p.contents(y: 0, rows: 1)]).to eq([[2, 6], [3, 4], "cdefgh"])
        end
      end
    end

    it "resize_maximize usa le dimensioni della pila" do
      with_parent do |p|
        c = p.create_child(rows: 1, cols: 1)
        expect(c.resize_maximize).to equal(c)
        expect(c.dims).to eq([24, 80])
      end
    end

    it "resize: :marginalized riposiziona il figlio quando il genitore cambia dimensione" do
      with_parent do |p|
        m = p.create_child(margins: [1, 2, 3, 4], resize: :marginalized)
        expect(m.resize_callback).to eq(:marginalized)
        p.resize(12, 30)
        expect(m.dims).to eq([8, 24])
        expect(m.yx).to eq([1, 4])
        m.move(5, 5)
        expect(m.resize_marginalized).to equal(m)
        expect(m.yx).to eq([1, 4])
        other = p.create_child(rows: 1, cols: 1)
        expect { other.resize_marginalized }.to raise_error(Notcurses::PlaneError)
        expect { other.set_resize_callback(callback: :marginalized) }.to raise_error(Notcurses::PlaneError)
      end
    end

    # ICH-758: perché resize_marginalized resta in Ruby. La funzione C di 3.0.18 usa la posizione corrente come
    # margine alto e sinistro (notcurses.c:2742-2743): su un piano spostato non torna ai margini di creazione.
    it "ncplane_resize_marginalized di 3.0.18 lascia il piano spostato dov'è (resize_marginalized lo riporta ai margini)" do
      with_parent do |p|
        m = p.create_child(margins: [1, 2, 3, 4])
        p.resize(12, 30)
        m.move(5, 5)
        expect(Notcurses::FFI.ncplane_resize_marginalized(m.to_ptr)).to eq(0)
        expect([m.dims, m.yx]).to eq([[4, 23], [5, 5]])
        m.resize_marginalized
        expect([m.dims, m.yx]).to eq([[8, 24], [1, 4]])
      end
    end

    # ICH-758: su un piano senza NCPLANE_OPTION_MARGINALIZED (creato senza margins:, o copia di duplicate:
    # ncplane_dup la crea con flags = 0, notcurses.c:766-781) la funzione C legge margin_b e margin_r non
    # inizializzati, e il risultato cambia con la memoria. Si fissa solo quello che non dipende da quei valori:
    # niente crash, e dimensioni fra 1 e quelle del genitore meno la posizione (notcurses.c:551-554).
    it "ncplane_resize_marginalized di 3.0.18 su un piano senza il flag non va in crash e resta nel genitore" do
      skip "manca #{NcHelpers::MALLOC_DEBUG}" unless File.exist?(NcHelpers::MALLOC_DEBUG)
      script = <<~'RUBY'
        require 'notcurses'
        Process.setrlimit(:CORE, 0)
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                drain_input: true) do |nc|
          parent = nc.stdplane.create_child(rows: 10, cols: 20)
          plain = parent.create_child(rows: 6, cols: 14, y: 1, x: 4)
          copy = parent.create_child(margins: [1, 2, 3, 4]).duplicate
          [plain, copy].each do |pl|
            rc = Notcurses::FFI.ncplane_resize_marginalized(pl.to_ptr)
            rows, cols = pl.dims
            abort "rc=#{rc} dims=#{pl.dims.inspect}" unless rc.zero? && (1..9).cover?(rows) && (1..16).cover?(cols)
          end
        end
        puts 'ok'
      RUBY
      expect(NcHelpers.heap_check(script, timeout: 15)).to eq([0, "ok\n"])
    end

    it "resize: :placewithin tiene il figlio dentro il genitore (relativo, non assoluto)" do
      with_parent do |p|
        c = p.create_child(rows: 3, cols: 5, y: 8, x: 26, resize: :placewithin)
        # con le stesse dimensioni il C non fa nulla e non chiama i callback
        p.resize(10, 21)
        expect(c.yx).to eq([7, 16])
        inside = p.create_child(rows: 2, cols: 2, y: 1, x: 1)
        expect(inside.resize_placewithin.yx).to eq([1, 1])
        expect(nc.create_pile(rows: 1, cols: 1) { |r| r.resize_placewithin.yx }).to eq([0, 0])
      end
    end

    it "resize_realign richiede un piano allineato con un genitore" do
      with_parent do |p|
        plain = p.create_child(rows: 1, cols: 1)
        expect { plain.resize_realign }.to raise_error(Notcurses::PlaneError)
        nc.create_pile(rows: 1, cols: 1) { |r| expect { r.resize_realign }.to raise_error(Notcurses::PlaneError) }
      end
    end

    it "set_resize_callback accetta simboli, callable, blocchi e nil" do
      with_parent do |p|
        seen = []
        c = p.create_child(rows: 1, cols: 1)
        cb = ->(plane) { seen << plane }
        expect(c.set_resize_callback(callback: cb)).to equal(c)
        expect(c.resize_callback).to equal(cb)
        p.resize(11, 21)
        expect(seen).to eq([c])
        c.set_resize_callback { |plane| seen << plane.dims }
        p.resize(10, 20)
        expect(seen.last).to eq([1, 1])
        c.set_resize_callback(callback: :maximize)
        expect(c.resize_callback).to eq(:maximize)
        c.set_resize_callback(callback: nil)
        expect(c.resize_callback).to be_nil
        expect { c.set_resize_callback(callback: cb) { nil } }.to raise_error(ArgumentError)
        expect { std.set_resize_callback(callback: :maximize) }.to raise_error(Notcurses::PlaneError)
      end
    end

    it "un'eccezione nel callback esce dal metodo che ha causato il resize" do
      with_parent do |p|
        p.create_child(rows: 1, cols: 1, resize: ->(_) { raise ArgumentError, "dal callback" })
        expect { p.resize(11, 21) }.to raise_error(ArgumentError, "dal callback")
        expect(p.dims).to eq([11, 21])
      end
    end

    it "l'eccezione di un callback non interrompe a metà il callback di un fratello" do
      with_parent(rows: 10, cols: 20) do |p|
        b = p.create_child(margins: [1, 1, 1, 1], resize: :marginalized) # creato prima: nella lista viene dopo
        b.move(5, 5)
        p.create_child(rows: 1, cols: 1, resize: ->(_) { raise "A fallisce" })
        expect { p.resize(12, 30) }.to raise_error(RuntimeError, "A fallisce")
        expect(b.dims).to eq([10, 28])
        expect(b.yx).to eq([1, 1])
        expect(nc.callback_errors).to be_empty
      end
    end

    # Plane#resize rilancia l'eccezione del callback di un figlio dopo il resize del C: prima del fix il piano restava
    # con le misure nuove nella posizione vecchia.
    describe "resize_marginalized con un resize che solleva (ICH-760)" do
      # genitore 10x20, piano con margini 6x14 portato in (5, 5) e il figlio che riceve il callback
      def with_marginalized(resize: :marginalized)
        with_parent do |p|
          m = p.create_child(margins: [1, 2, 3, 4], resize: resize)
          yield p, m.move(5, 5), m.create_child(rows: 1, cols: 1)
        end
      end

      it "il piano torna ai margini e l'eccezione esce dal metodo che ha causato il resize" do
        with_marginalized do |p, m, child|
          child.set_resize_callback { raise "dal figlio" }
          expect { p.resize(12, 30) }.to raise_error(RuntimeError, "dal figlio")
          expect([m.dims, m.yx, nc.callback_errors]).to eq([[8, 24], [1, 4], []])
        end
        with_marginalized(resize: nil) do |p, m, child|
          child.set_resize_callback { raise "dal figlio" }
          p.resize(12, 30)
          expect { m.resize_marginalized }.to raise_error(RuntimeError, "dal figlio")
          expect([m.dims, m.yx, nc.callback_errors]).to eq([[8, 24], [1, 4], []])
        end
      end

      it "i margini vincono sul move del callback di un figlio, che vede la posizione di prima, con e senza eccezione" do
        [nil, "dal figlio"].each do |message|
          with_marginalized do |p, m, child|
            seen = []
            child.set_resize_callback do
              seen << [m.dims, m.yx]
              m.move(7, 7)
              raise message if message
            end
            message ? expect { p.resize(12, 30) }.to(raise_error(message)) : p.resize(12, 30)
            expect(seen).to eq([[[8, 24], [5, 5]]])
            expect([m.dims, m.yx]).to eq([[8, 24], [1, 4]])
          end
        end
      end

      it "se il C rifiuta il resize il piano torna ai margini con la misura di prima, e una seconda chiamata la completa" do
        with_marginalized(resize: nil) do |p, m, _child|
          p.resize(12, 30)
          results = [-1]
          allow(Notcurses::FFI).to receive(:ncplane_resize_simple).and_wrap_original do |original, *args|
            results.shift || original.call(*args)
          end
          expect { m.resize_marginalized }.to raise_error(Notcurses::PlaneError, /ncplane_resize_simple/)
          expect([m.dims, m.yx]).to eq([[6, 14], [1, 4]])
          expect(m.resize_marginalized).to equal(m)
          expect([m.dims, m.yx]).to eq([[8, 24], [1, 4]])
        end
      end

      it "un Interrupt al ritorno del resize non lascia il piano fuori dai margini" do
        with_marginalized(resize: nil) do |p, m, _child|
          p.resize(12, 30)
          allow(Notcurses::FFI).to receive(:ncplane_resize_simple).and_wrap_original do |original, *args|
            original.call(*args)
            raise Interrupt
          end
          expect { m.resize_marginalized }.to raise_error(Interrupt)
          expect([m.dims, m.yx]).to eq([[8, 24], [1, 4]])
        end
      end

      it "con il piano in rotazione il resize è rifiutato e il piano torna ai margini" do
        with_marginalized do |p, m, child|
          resized = false
          child.set_resize_callback do
            p.resize(12, 30) unless resized
            resized = true
          end
          expect { m.rotate_cw }.to raise_error(Notcurses::PlaneError, /Plane#resize durante Plane#rotate_cw/)
          expect([m.dims, m.yx]).to eq([[7, 12], [1, 4]])
          expect([m.resize_marginalized.dims, m.yx]).to eq([[8, 24], [1, 4]])
        end
      end
    end

    it "throw e return nel callback non attraversano il C: LocalJumpError dal metodo che ha causato il resize" do
      with_parent do |p|
        calls = []
        p.create_child(rows: 2, cols: 2, resize: ->(_) {
          calls << :a
          throw :fuori
        })
        p.create_child(rows: 2, cols: 2, resize: ->(_) { calls << :b })
        expect { catch(:fuori) { p.resize(11, 21) } }.to raise_error(LocalJumpError, /callback/)
        expect(calls).to eq(%i[b a])
        expect(nc.callback_errors).to be_empty
      end
      runner = Object.new
      def runner.go(parent)
        parent.create_child(rows: 1, cols: 1, resize: proc { |_| return :dal_callback })
        parent.resize(12, 22)
        :normale
      end
      with_parent { |p| expect { runner.go(p) }.to raise_error(LocalJumpError) }
    end

    it "dentro un callback non si possono distruggere o riparentare piani" do
      with_parent do |p|
        victim = p.create_child(rows: 1, cols: 1)
        p.create_child(rows: 1, cols: 1, resize: ->(_) { victim.close })
        expect { p.resize(11, 21) }.to raise_error(Notcurses::PlaneError, /callback/)
        expect(victim).not_to be_closed
        victim.set_resize_callback { |me| me.reparent(std) }
        expect { p.resize(10, 20) }.to raise_error(Notcurses::PlaneError, /callback/)
        expect(victim.parent).to equal(p)
      end
    end

    it "un piano preso in prestito non accetta callback scritti in Ruby" do
      with_parent do |p|
        c = p.create_child(rows: 1, cols: 1)
        borrowed = described_class.new(c.address_ptr, owned: false, context: nc, tracked: false)
        expect { borrowed.set_resize_callback(callback: ->(_) {}) }.to raise_error(Notcurses::PlaneError)
        expect { borrowed.set_resize_callback(callback: :placewithin) }.to raise_error(Notcurses::PlaneError)
        borrowed.set_resize_callback(callback: :realign)
        expect(c.resize_callback).to eq(:realign)
      end
    end

    # ICH-639. Un resize che perde celle non rilascia dall'egcpool gli EGC di più di 4 byte di quelle celle: il ciclo
    # di notcurses.c:998-1000 usa un indice del framebuffer nuovo come colonna di quello vecchio (rilascia solo nella
    # riga 0) e non visita le righe vecchie non copiate. Gli esempi mettono EGC da 6 MB in celle che il resize perde:
    # dopo il resize due altre scritture da 6 MB devono entrare nei 16 MiB del pool (con un EGC rimasto ne entra una).
    context "con EGC di più di 4 byte nelle celle perse (ICH-639)" do
      def big(char) = NcHelpers.big_egc(char)

      # Preparazione con la FFI: un EGC da 6 MB per cella.
      def fill_lost(plane, cells)
        cells.each_with_index { |(y, x), i| expect(raw_put(plane, y, x, big((97 + i).chr))).to eq(1) }
      end

      # Due scritture da 6 MB (con la FFI, per il costo): entrano solo se il pool non tiene altri EGC da 6 MB.
      def expect_pool_free(plane, cells)
        cells.each_with_index { |(y, x), i| expect(raw_put(plane, y, x, big((65 + i).chr))).to eq(1), "cella #{[y, x]}" }
      end

      it "resize che toglie colonne rilascia gli EGC tagliati nelle righe dopo la 0 (prima: la scrittura da 6 MB falliva)" do
        with_parent(rows: 4, cols: 7) do |p|
          fill_lost(p, [[1, 6], [2, 6]])
          p.resize(4, 5)
          expect { p.putstr(big("z"), y: 3, x: 0) }.not_to raise_error
          expect(raw_put(p, 3, 1, big("y"))).to eq(1)
        end
      end

      it "resize_region che toglie colonne rilascia gli EGC tagliati nelle righe dopo la 0 (prima: pool pieno)" do
        with_parent(rows: 4, cols: 7) do |p|
          fill_lost(p, [[1, 6], [2, 6]])
          p.resize_region(rows: 4, cols: 5, keep_rows: 4, keep_cols: 5)
          expect_pool_free(p, [[3, 0], [3, 1]])
        end
      end

      it "resize che toglie righe e cambia le colonne rilascia gli EGC delle righe tolte (prima: pool pieno)" do
        with_parent(rows: 4, cols: 7) do |p|
          fill_lost(p, [[2, 0], [3, 0]])
          p.resize(2, 8)
          expect_pool_free(p, [[0, 0], [1, 0]])
        end
      end

      it "resize_region con keep_y rilascia gli EGC delle righe sopra la regione (prima: pool pieno)" do
        with_parent(rows: 4, cols: 7) do |p|
          fill_lost(p, [[0, 0], [1, 0]])
          p.resize_region(rows: 2, cols: 7, keep_y: 2, keep_rows: 2, keep_cols: 7)
          expect_pool_free(p, [[0, 0], [1, 0]])
        end
      end

      it "resize_maximize di un piano più largo della pila rilascia gli EGC tagliati (prima: pool pieno)" do
        cols = nc.dims[1]
        with_parent(rows: 4, cols: cols + 3, y: 0, x: 0) do |p|
          fill_lost(p, [[1, cols + 1], [2, cols + 1]])
          p.resize_maximize
          expect(p.dims[1]).to eq(cols)
          expect_pool_free(p, [[3, 0], [3, 1]])
        end
      end

      it "il resize :maximize di un figlio più largo della pila rilascia gli EGC tagliati (prima: pool pieno)" do
        cols = nc.dims[1]
        with_parent do |p|
          child = p.create_child(rows: 4, cols: cols + 3, resize: :maximize)
          fill_lost(child, [[1, cols + 1], [2, cols + 1]])
          p.resize(10, 21)
          expect(child.dims[1]).to eq(cols)
          expect_pool_free(child, [[3, 0], [3, 1]])
        end
      end

      # Nel resize in due passi di resize_region (ICH-215) il primo passo aggiunge una riga vuota in alto e il secondo
      # la toglie: un EGC che il callback di un figlio scrive lì fra i due passi va rilasciato.
      it "resize_region in due passi rilascia l'EGC che un callback scrive nella riga temporanea (prima: pool pieno)" do
        with_parent(rows: 4, cols: 8) do |p|
          fill_lost(p, [[1, 0]])
          seen = []
          p.create_child(rows: 1, cols: 1, resize: lambda do |_|
            seen << p.dims
            expect(raw_put(p, 0, 0, big("b"))).to eq(1) if seen.size == 1
          end)
          p.resize_region(rows: 4, cols: 6, keep_x: 2, keep_rows: 4, keep_cols: 6)
          expect(seen).to eq([[5, 6], [4, 6]])
          expect_pool_free(p, [[3, 0], [3, 1]])
        end
      end

      it "rilascia gli EGC delle celle perse anche se il callback di un figlio solleva (prima: pool pieno)" do
        with_parent(rows: 4, cols: 7) do |p|
          fill_lost(p, [[1, 6], [2, 6]])
          p.create_child(rows: 1, cols: 1, resize: ->(_) { raise ArgumentError, "dal callback" })
          expect { p.resize(4, 5) }.to raise_error(ArgumentError, "dal callback")
          expect(p.dims).to eq([4, 5])
          expect_pool_free(p, [[3, 0], [3, 1]])
        end
      end

      it "conserva le celle rimaste, con EGC di più di 4 byte e glifi larghi, e svuota il glifo largo tagliato" do
        with_parent(rows: 4, cols: 7) do |p|
          marked = Array.new(5) { |i| "#{(97 + i).chr}\u0301\u0302" }
          p.putstr(marked.join, y: 0, x: 0)
          p.putstr("漢", y: 2, x: 0)
          expect(raw_put(p, 1, 4, big("漢"))).to eq(2) # colonne 4-5: il resize taglia fra le due
          fill_lost(p, [[3, 6]])
          p.resize(4, 5)
          expect(Array.new(5) { |x| p.at(y: 0, x: x).egc }).to eq(marked)
          expect([p.at(y: 2, x: 0).egc, p.at(y: 2, x: 0).width]).to eq(["漢", 2])
          expect(p.at(y: 1, x: 4).egc).to eq("")
          expect_pool_free(p, [[3, 0], [3, 1]])
        end
      end

      it "un resize che il C rifiuta lascia il piano com'era, anche lo stdplane" do
        with_parent(rows: 4, cols: 7) do |p|
          fill_lost(p, [[1, 6], [2, 6]])
          before = NcHelpers.plane_snapshot(p)
          expect { p.resize_region(rows: 4, cols: 5, keep_y: 3, keep_rows: 2, keep_cols: 5) }
            .to raise_error(Notcurses::PlaneError)
          expect(NcHelpers.plane_snapshot(p)).to eq(before)
        end
        before = NcHelpers.plane_snapshot(std)
        expect { std.resize(std.dims[0], std.dims[1] - 1) }.to raise_error(Notcurses::PlaneError)
        expect(NcHelpers.plane_snapshot(std)).to eq(before)
      end

      # Il C rilascia l'EGC tagliato nella riga 0, e il callback di un figlio può riusarne l'offset nel pool per una
      # cella rimasta o per la cella base: il wrapper non deve rilasciarli.
      it "non rilascia un EGC che il callback di un figlio scrive in una cella rimasta o nella base" do
        with_parent(rows: 2, cols: 7) do |p|
          fill_lost(p, [[0, 6], [1, 6]])
          callback = ->(_) { expect(raw_put(p, 0, 0, big("c"))).to eq(1) }
          child = p.create_child(rows: 1, cols: 1, resize: callback)
          p.resize(2, 5)
          expect(Notcurses::Util.take_string(Notcurses::FFI.ncplane_at_yx(p.to_ptr, 0, 0, nil, nil))).to eq(big("c"))
          expect(raw_put(p, 1, 0, big("y"))).to eq(1)

          p.erase
          fill_lost(p, [[0, 4], [1, 4]])
          child.set_resize_callback(callback: ->(_) { p.set_base(egc: big("d")) })
          p.resize(2, 3)
          expect(p.base.egc).to eq(big("d"))
          expect(raw_put(p, 1, 0, big("y"))).to eq(1)
        end
      end

      # Un gestore trap che ridimensiona il piano mentre resize_region legge il framebuffer (qui un TracePoint al
      # ritorno della prima read_bytes): il C rifiuta il primo passo, e l'indirizzo del framebuffer letto prima del
      # gestore faceva credere al wrapper che il primo passo fosse riuscito. Il secondo passo toglieva la riga 0.
      it "resize_region in due passi non fa il secondo passo se un gestore ridimensiona il piano durante la lettura" do
        with_parent(rows: 4, cols: 6) do |p|
          4.times { |y| raw_put(p, y, 0, "r#{y}") }
          raw_put(p, 0, 4, "e\u0301\u0302") # un EGC nel pool: il wrapper legge il framebuffer
          armed = true
          trace = TracePoint.new(:c_return) do |tp|
            next unless armed && tp.method_id == :read_bytes

            armed = false
            p.resize(6, 5)
          end
          expect { trace.enable { p.resize_region(rows: 4, cols: 5, keep_x: 1, keep_rows: 4, keep_cols: 5) } }
            .to raise_error(Notcurses::PlaneError)
          expect(armed).to be(false)
          expect(p.dims).to eq([6, 5])
          expect(Array.new(4) { |y| p.contents(y: y, rows: 1)[0, 2] }).to eq(%w[r0 r1 r2 r3])
        end
      end

      # Il trampolino :maximize non raddrizza le righe dopo uno scroll, e a colonne invariate il C prende il ramo
      # realloc (notcurses.c:902-917), che rilascia le righe logiche da keepleny in giù ma tronca le righe fisiche in
      # fondo: con logrow diverso da 0 sono righe diverse, e gli EGC delle righe fisiche troncate restavano nel pool.
      it "il resize :maximize di un figlio che ha fatto scroll rilascia gli EGC delle righe troncate (prima: pool pieno)" do
        rows, cols = nc.dims
        with_parent do |p|
          child = p.create_child(rows: rows + 3, cols: cols, vscroll: true, resize: :maximize)
          child.move_cursor(rows + 2, 0)
          child.putstr("\n\n\n") # logrow 3: le righe logiche rows - 3 e rows - 2 stanno nelle fisiche rows e rows + 1
          fill_lost(child, [[rows - 3, 0], [rows - 2, 0]])
          p.resize(10, 21)
          expect(child.dims).to eq([rows, cols])
          expect_pool_free(child, [[0, 1], [0, 2]])
        end
      end
    end

    # Un resize che taglia un glifo largo lascia una metà orfana sul bordo: la
    # metà sinistra, larga 2, nell'ultima colonna, o la metà destra in colonna
    # 0. Prima del fix la scrittura successiva su quella cella cancellava una
    # cella della riga vicina o scriveva fuori dal framebuffer.
    context "con un glifo largo tagliato dal nuovo bordo" do
      {
        "putstr('x', y: 0, x: 2)" => ->(p) { p.putstr("x", y: 0, x: 2) },
        "putstr('xyz', y: 0, x: 0)" => ->(p) { p.putstr("xyz", y: 0, x: 0) },
        "putstr('中', y: 0, x: 1)" => ->(p) { p.putstr("中", y: 0, x: 1) },
        "putegc('x', y: 0, x: 2)" => ->(p) { p.putegc("x", y: 0, x: 2) },
        "putc in (0, 2)" => ->(p) { p.putc(Notcurses::Cell.new(egc: "q"), y: 0, x: 2) },
        "hline('-', 3, y: 0, x: 0)" => ->(p) { p.hline("-", 3, y: 0, x: 0) },
        "vline('|', 1, y: 0, x: 2)" => ->(p) { p.vline("|", 1, y: 0, x: 2) },
        "putstr('x') dal cursore in (0, 2)" => ->(p) { p.move_cursor(0, 2).putstr("x") }
      }.each do |name, write|
        it "#{name} dopo resize(2, 3) lascia intatta la riga sotto (prima: \"XY\")" do
          with_parent(rows: 2, cols: 4) do |p|
            p.putstr("ab漢", y: 0, x: 0)
            p.putstr("WXYZ", y: 1, x: 0)
            p.resize(2, 3)
            write.call(p)
            expect(p.contents(y: 1, rows: 1)).to eq("WXY")
          end
        end
      end

      it "resize_region(keep_x: 1) con la metà destra in colonna 0: la scrittura lascia intatta la riga sopra" do
        with_parent(rows: 2, cols: 4) do |p|
          p.putstr("ZZZZ", y: 0, x: 0)
          p.putstr("漢ab", y: 1, x: 0)
          p.resize_region(rows: 2, cols: 3, keep_x: 1, keep_rows: 2, keep_cols: 3)
          p.putstr("x", y: 1, x: 0)
          expect(p.contents(y: 0, rows: 1)).to eq("ZZZ")
        end
      end

      {
        "resize_region(x_off: -1)" => ->(p) { p.resize_region(rows: 2, cols: 2, keep_x: 1, keep_rows: 2, keep_cols: 1, x_off: -1) },
        "resize_region(x_off: -1) e poi resize" => lambda { |p|
          p.resize_region(rows: 2, cols: 4, keep_x: 1, keep_rows: 2, keep_cols: 3, x_off: -1) # metà destra in (0, 1)
          p.resize(2, 2) # la metà destra finisce nell'ultima colonna
        }
      }.each do |name, cut|
        it "#{name} con la metà destra nell'ultima colonna: una scrittura larga lascia intatta la riga sotto" do
          with_parent(rows: 2, cols: 4) do |p|
            p.putstr("漢ab", y: 0, x: 0)
            cut.call(p)
            p.putstr("W", y: 1, x: 0)
            p.putstr("中", y: 0, x: 0) # il C cancellava la cella oltre la metà destra in (0, 1): la (1, 0)
            expect(p.contents(y: 1, rows: 1)).to eq("W")
          end
        end
      end

      it "un glifo largo intero nelle ultime due colonne resta dopo i controlli dei bordi" do
        with_parent(rows: 1, cols: 4) do |p|
          p.putstr("ab漢", y: 0, x: 0)
          p.resize(1, 4) # controllo forzato, nessun taglio
          expect(p.contents).to eq("ab漢")
        end
        with_parent(rows: 1, cols: 5) do |p|
          p.putstr("xa漢b", y: 0, x: 0)
          p.resize_region(rows: 1, cols: 4, keep_x: 1, keep_rows: 1, keep_cols: 3, x_off: -1) # 漢 nelle colonne 2-3
          expect(p.contents).to eq("a漢")
          expect(p.at(y: 0, x: 2).egc).to eq("漢")
        end
      end

      {
        "resize(1, 1)" => ->(p) { p.resize(1, 1) },
        "resize_region(cols: 1, keep_x: 1)" => ->(p) { p.resize_region(rows: 1, cols: 1, keep_x: 1, keep_rows: 1, keep_cols: 1) }
      }.each do |name, cut|
        it "#{name} su un glifo largo lascia un piano largo 1 in cui si scrive" do
          with_parent(rows: 1, cols: 2) do |p|
            p.putstr("漢", y: 0, x: 0)
            cut.call(p)
            p.putstr("x", y: 0, x: 0)
            expect(p.contents).to eq("x")
          end
        end
      end

      it "su un piano che scorre e cresce (autogrow) gli a capo non fanno rileggere i bordi a ogni scrittura" do
        with_parent(rows: 1, cols: 20, autogrow: true) do |p|
          p.scrolling = true
          allow(Notcurses::FFI).to receive(:ncplane_at_yx_cell).and_call_original
          50.times { p.putstr("x" * 20) } # ogni riga piena fa crescere il piano di una riga
          expect(p.dim_y).to be > 40
          expect(Notcurses::FFI).to have_received(:ncplane_at_yx_cell).at_most(2).times # solo il primo controllo
        end
      end

      it "un figlio resize: :maximize ristretto dalla cascata del genitore: la scrittura lascia intatta la riga sotto" do
        cols = std.dim_x
        with_parent(rows: 2, cols: 4, x: 0) do |p|
          c = p.create_child(rows: 2, cols: cols + 1, x: 0, resize: :maximize)
          c.putstr("漢", y: 0, x: cols - 1)
          c.putstr("WXYZ", y: 1, x: 0)
          p.resize(2, 5)
          expect(c.dim_x).to eq(cols)
          c.putstr("x", y: 0, x: c.dim_x - 1)
          expect(c.contents(y: 1, rows: 1)).to eq("WXYZ")
        end
      end

      it "merge_down seguito da resize che riportano le dimensioni controllate: la scrittura lascia intatta la riga sotto" do
        with_parent(rows: 2, cols: 4) do |p|
          p.putstr("WXYZ", y: 1, x: 0) # prima scrittura: bordi controllati con il piano 2x4
          Notcurses::FFI.ncplane_resize_simple(p.to_ptr, 2, 5) # resize fatto dal C, come lo stdplane nel render
          src = std.create_child(rows: 1, cols: 5, y: p.yx[0], x: p.yx[1])
          src.putstr("漢", y: 0, x: 3)
          src.merge_down(p) # il glifo arriva nelle colonne 3-4 senza passare dalle scritture
          src.close
          Notcurses::FFI.ncplane_resize_simple(p.to_ptr, 2, 4) # di nuovo 2x4: metà sinistra orfana in (0, 3)
          p.putstr("x", y: 0, x: 3)
          expect(p.contents(y: 1, rows: 1)).to eq("WXYZ")
        end
      end

      # ICH-561, review della PR #56: un taglio fatto dal C seguito da un resize Ruby che allarga il piano, come nel
      # callback di resize di un figlio dopo un blit :pixel (visual.c:1127). Il bordo tagliato finisce dentro il
      # piano, dove il controllo dopo il resize non guarda: i metodi di resize lo svuotano prima.
      {
        "resize" => ->(p) { p.resize(2, 5) },
        "resize_region" => ->(p) { p.resize_region(rows: 2, cols: 5, keep_rows: 2, keep_cols: 3) },
        "resize_maximize" => lambda(&:resize_maximize)
      }.each do |name, widen|
        it "#{name} che allarga il piano dopo un taglio fatto dal C svuota la metà sinistra rimasta (prima: \"字\")" do
          with_parent(rows: 2, cols: 6) do |p|
            p.putstr("漢字ab", y: 0, x: 0) # prima scrittura: bordi controllati con il piano largo 6
            Notcurses::FFI.ncplane_resize_simple(p.to_ptr, 2, 3) # il C taglia "字": metà sinistra in (0, 2)
            widen.call(p)
            expect(p.at(y: 0, x: 2).egc).to eq("")
            expect(p.contents(y: 0, rows: 1)).to eq("漢")
          end
        end
      end

      # ncplane_at_yx_cell duplica l'EGC nell'egcpool: con due EGC da 6 MB nel piano la copia non ci sta (limite
      # di 16 MiB) e la lettura fallisce. Prima del fix il wrapper non riconosceva la metà tagliata (ICH-487).
      context "con un glifo che notcurses non riesce a leggere (egcpool pieno)" do
        it 'la metà sinistra tagliata dal resize diventa una cella vuota: la scrittura lascia intatta la riga sotto (prima: "XY")' do
          big = NcHelpers.big_egc("漢")
          with_parent(rows: 3, cols: 4) do |p|
            p.putstr(big, y: 0, x: 0)
            p.putstr(big, y: 1, x: 2)
            p.putstr("WXYZ", y: 2, x: 0)
            p.resize(3, 3)
            expect(p.at(y: 1, x: 2).egc.bytesize).to eq(0) # prima: i 6 MB del glifo
            p.putstr("x", y: 1, x: 2)
            expect(p.contents(y: 2, rows: 1)).to eq("WXY")
          end
        end

        it "un glifo stretto nell'ultima colonna e un glifo largo intero nelle ultime due restano dove sono" do
          narrow = NcHelpers.big_egc("a")
          wide = NcHelpers.big_egc("漢")
          with_parent(rows: 2, cols: 4) do |p|
            p.putstr(narrow, y: 0, x: 2)
            p.putstr(wide, y: 1, x: 1)
            p.resize(2, 3)
            expect(p.at(y: 0, x: 2).egc.bytesize).to eq(narrow.bytesize)
            expect(p.at(y: 1, x: 2).egc.bytesize).to eq(wide.bytesize) # prima: "", la metà destra cancellata
          end
        end

        it "la scrittura sulla metà tagliata nell'ultima riga non corrompe l'heap (prima: abort di glibc)" do
          skip "serve libc_malloc_debug di glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
          script = <<~'RUBY'
            require 'notcurses'
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                    drain_input: true) do |nc|
              big = "漢#{"\u{1D167}" * 1_500_000}"
              pl = nc.stdplane.create_child(rows: 3, cols: 4)
              pl.putstr(big, y: 0, x: 0)
              pl.putstr('WXYZ', y: 1, x: 0)
              pl.putstr(big, y: 2, x: 2)
              pl.resize(3, 3)
              pl.putstr('x', y: 2, x: 2) # prima: scriveva oltre il framebuffer, e la free del piano abortiva
              pl.close
            end
            puts 'ok'
          RUBY
          expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
        end
      end

      it "le scritture sulla metà orfana non corrompono l'heap (prima: abort di glibc)" do
        skip "serve libc_malloc_debug di glibc" unless File.exist?("/usr/lib/libc_malloc_debug.so.0")
        script = <<~RUBY
          require 'notcurses'
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            std = nc.stdplane
            planes = Array.new(20) { std.create_child(rows: 1, cols: 4).tap { |q| q.putstr('ab漢', y: 0, x: 0) } }
            planes.each { |q| q.resize(1, 3) }
            planes.each { |q| q.putstr('x', y: 0, x: 2) }
            planes.each(&:close)
            planes = Array.new(20) { std.create_child(rows: 1, cols: 4).tap { |q| q.putstr('漢ab', y: 0, x: 0) } }
            planes.each { |q| q.resize_region(rows: 1, cols: 3, keep_x: 1, keep_rows: 1, keep_cols: 3) }
            planes.each { |q| q.putstr('x', y: 0, x: 0) }
            planes.each(&:close)
            planes = Array.new(20) { std.create_child(rows: 1, cols: 4).tap { |q| q.putstr('漢ab', y: 0, x: 0) } }
            planes.each { |q| q.resize_region(rows: 1, cols: 2, keep_x: 1, keep_rows: 1, keep_cols: 1, x_off: -1) }
            planes.each { |q| q.putstr('中', y: 0, x: 0) }
            planes.each(&:close)
            box = std.create_child(rows: 3, cols: 5)
            box.putstr('漢', y: 2, x: 3)
            box.resize(3, 4)
            box.perimeter
            box.close
          end
          puts 'ok'
        RUBY
        env = {"TERM" => "xterm-256color", "LD_PRELOAD" => "/usr/lib/libc_malloc_debug.so.0", "MALLOC_CHECK_" => "3"}
        lib = File.expand_path("../../lib", __dir__)
        out, status = Open3.capture2e(env, NcHelpers::TIMEOUT, "-k", "5", "-s", "KILL", "30", RbConfig.ruby, "-I", lib, "-e",
          script, stdin_data: "")
        expect([status.exitstatus, out]).to eq([0, "ok\n"])
      end
    end

    # ICH-489: ncplane_resize_internal svuota l'egcpool quando non conserva niente (notcurses.c:956-960), ma la
    # cella base teneva il suo offset: con un EGC di più di 4 byte Plane#base andava in SIGSEGV.
    context "con un resize che non conserva niente e una cella base con un EGC lungo" do
      before { skip "manca #{NcHelpers::MALLOC_DEBUG}" unless File.exist?(NcHelpers::MALLOC_DEBUG) }

      calls = {
        "resize_region senza regione" => "pl.resize_region(rows: 3, cols: 5)",
        "rotate_cw" => "pl.rotate_cw",
        "rotate_ccw" => "pl.rotate_ccw"
      }

      calls.each do |name, call|
        it "#{name} conserva la cella base (prima: SIGSEGV in Plane#base)" do
          script = <<~RUBY
            require 'notcurses'
            Process.setrlimit(:CORE, 0)
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                    drain_input: true) do |nc|
              pl = nc.stdplane.create_child(rows: 3, cols: 8)
              red = Notcurses::Channels.rgb(255, 0, 0, 0, 0, 0)
              pl.set_base(egc: '👍🏽', styles: :bold, channels: red)
              want = pl.base
              #{call}
              abort "base: \#{pl.base.inspect}" unless pl.base == want
              pl.putstr('ab', y: 0, x: 0)
              nc.render
              abort 'base dopo la scrittura' unless pl.base == want
              pl.close
            end
            puts 'ok'
          RUBY
          expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
        end

        # review: la base provvisoria (uno spazio) non deve cancellare quella che un callback di resize imposta
        it "#{name}: la base impostata da un callback di resize resta (prima: la base vecchia la sovrascriveva)" do
          script = <<~RUBY
            require 'notcurses'
            Process.setrlimit(:CORE, 0)
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                    drain_input: true) do |nc|
              pl = nc.stdplane.create_child(rows: 3, cols: 8)
              pl.set_base(egc: '👍🏽', styles: :bold)
              child = pl.create_child(rows: 1, cols: 1)
              child.set_resize_callback do
                pl.set_base(egc: 'X', styles: :italic)
                0
              end
              #{call}
              abort "base: \#{pl.base.inspect}" unless pl.base == Notcurses::Cell.new(egc: 'X', styles: :italic)
              pl.close
            end
            puts 'ok'
          RUBY
          expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
        end

        # review di ICH-531: il wrapper riconosceva la base provvisoria solo dai byte, e rimetteva la base vecchia
        # sopra quella di un callback uguale allo spazio provvisorio (stessi stili e canali)
        it "#{name}: la base uguale allo spazio provvisorio impostata da un callback resta (prima: la base vecchia)" do
          script = <<~RUBY
            require 'notcurses'
            Process.setrlimit(:CORE, 0)
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                    drain_input: true) do |nc|
              pl = nc.stdplane.create_child(rows: 3, cols: 8)
              pl.set_base(egc: '👍🏽', styles: :bold)
              child = pl.create_child(rows: 1, cols: 1)
              child.set_resize_callback do
                pl.set_base(egc: ' ', styles: :bold)
                0
              end
              #{call}
              abort "base: \#{pl.base.inspect}" unless pl.base == Notcurses::Cell.new(egc: ' ', styles: :bold)
              pl.close
            end
            puts 'ok'
          RUBY
          expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
        end
      end

      # review: ncplane_base copia l'EGC nel pool, e con il pool senza spazio per la copia falliva prima del resize
      it "resize_region con il pool senza spazio per una copia della base conserva la base (prima: PlaneError)" do
        script = <<~RUBY
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            big = "漢\#{"\u{1D167}" * 1_500_000}"
            pl = nc.stdplane.create_child(rows: 3, cols: 8)
            pl.set_base(egc: big)
            pl.putstr(big, y: 0, x: 0)
            pl.resize_region(rows: 3, cols: 5)
            abort "dims: \#{pl.dims.inspect}" unless pl.dims == [3, 5]
            abort 'base' unless pl.base.egc == big
            pl.close
          end
          puts 'ok'
        RUBY
        expect(NcHelpers.heap_check(script, timeout: 60)).to eq([0, "ok\n"])
      end

      # review: un'eccezione asincrona subito dopo la base provvisoria lasciava la base a uno spazio
      it "un Interrupt dopo la base provvisoria lascia la base com'era (prima: uno spazio)" do
        script = <<~RUBY
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            pl = nc.stdplane.create_child(rows: 3, cols: 8)
            pl.set_base(egc: '👍🏽', styles: :bold)
            want = pl.base
            # la base provvisoria è una scrittura grezza della cella (ICH-531): il primo write_bytes
            fired = false
            trace = TracePoint.new(:c_return) do |tp|
              next if fired || tp.method_id != :write_bytes

              fired = true
              Process.kill('INT', Process.pid)
            end
            begin
              trace.enable { pl.resize_region(rows: 3, cols: 5) }
            rescue Interrupt
              nil
            end
            abort "base: \#{pl.base.inspect}" unless pl.base == want
            pl.close
          end
          puts 'ok'
        RUBY
        expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
      end

      # ICH-531: la base provvisoria rilasciava l'EGC della base dal pool prima della chiamata C, che poteva usare
      # quello spazio; dopo la chiamata set_base non trovava posto (limite di 16 MiB) e la base andava persa.
      %w[rotate_cw rotate_ccw].each do |name|
        it "#{name} rifiutato con il pool pieno lascia la base e solleva l'errore del C (prima: ncplane_set_base)" do
          script = <<~RUBY
            require 'notcurses'
            Process.setrlimit(:CORE, 0)
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                    drain_input: true) do |nc|
              big = "漢\#{"\\u{1D167}" * 1_500_000}"
              pl = nc.stdplane.create_child(rows: 3, cols: 8)
              pl.set_base(egc: big, styles: :bold, channels: Notcurses::Channels.rgb(255, 0, 0, 0, 0, 0))
              want = pl.base
              pl.putstr(big, y: 0, x: 0)
              begin
                pl.#{name}
                abort 'nessun errore'
              rescue Notcurses::PlaneError => e
                abort "errore: \#{e.message}" unless e.message.include?('ncplane_#{name}')
              end
              abort "dims: \#{pl.dims.inspect}" unless pl.dims == [3, 8]
              abort 'base vuota' unless pl.at(y: 2, x: 7).egc == big
              pl.erase_region(0, 0, 1, 2) # ncplane_base copia la base nel pool: serve spazio per la copia
              abort 'base' unless pl.base == want
              pl.close
            end
            puts 'ok'
          RUBY
          expect(NcHelpers.heap_check(script, timeout: 60)).to eq([0, "ok\n"])
        end
      end

      it "resize_region con un callback di un figlio che riempie il pool conserva la base (prima: la perdeva)" do
        script = <<~RUBY
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            big = "漢\#{"\\u{1D167}" * 1_500_000}"
            pl = nc.stdplane.create_child(rows: 3, cols: 8)
            pl.set_base(egc: big, styles: :bold, channels: Notcurses::Channels.rgb(255, 0, 0, 0, 0, 0))
            want = pl.base
            errors = []
            child = pl.create_child(rows: 1, cols: 1)
            child.set_resize_callback do
              %w[a b].each_with_index do |c, y|
                pl.putstr("\#{c}\#{"\\u{1D167}" * 1_500_000}", y: y, x: 0)
              rescue Notcurses::PlaneError => e # egcpool pieno (prima di ICH-533: ArgumentError)
                errors << e.message
              end
              0
            end
            pl.resize_region(rows: 3, cols: 5)
            abort "dims: \#{pl.dims.inspect}" unless pl.dims == [3, 5]
            # il pool (16 MiB) ha posto per la base e per uno solo dei due EGC del callback
            abort "errori del callback: \#{errors.inspect}" unless errors.size == 1
            abort 'base vuota' unless pl.at(y: 2, x: 4).egc == big
            pl.erase
            abort 'base' unless pl.base == want
            pl.close
          end
          puts 'ok'
        RUBY
        expect(NcHelpers.heap_check(script, timeout: 60)).to eq([0, "ok\n"])
      end
    end
  end

  describe "nome, genitore e pile" do
    it "name e name=" do
      with_parent do |p|
        expect(p.name).to eq("")
        p.name = "àèì"
        expect(p.name).to eq("àèì")
        expect(p.name.encoding).to eq(Encoding::UTF_8)
        p.name = nil
        expect(p.name).to be_nil
        expect { p.name = 3 }.to raise_error(TypeError)
      end
    end

    it "parent è nil per le radici" do
      expect(std.parent).to be_nil
      expect(std).to be_root
      with_parent { |p| expect(p).not_to be_root }
    end

    it "reparent e reparent_family" do
      with_parent do |p|
        a = p.create_child(rows: 2, cols: 2)
        b = a.create_child(rows: 1, cols: 1)
        other = std.create_child(rows: 3, cols: 3)
        expect(a.reparent(other)).to equal(a)
        expect(a.parent).to equal(other)
        expect(b.parent).to equal(p)
        expect(b.reparent_family(a)).to equal(b)
        expect(a.reparent_family(p).parent).to equal(p)
        expect(b.parent).to equal(a)
        expect { p.reparent_family(b) }.to raise_error(Notcurses::PlaneError)
        expect { std.reparent(p) }.to raise_error(Notcurses::PlaneError)
        expect { a.reparent(nil) }.to raise_error(TypeError)
        a.reparent(a)
        expect(a).to be_root
        expect(a.pile_top).not_to eq(std.pile_top)
        other.close
        a.close
      end
    end

    it "descendant_of?, pile_top, pile_bottom, above, below" do
      with_parent do |p|
        c = p.create_child(rows: 1, cols: 1)
        expect(c.descendant_of?(p)).to be(true)
        expect(c.descendant_of?(std)).to be(true)
        expect(p.descendant_of?(c)).to be(false)
        expect(c.pile_top).to equal(c)
        expect(c.pile_bottom).to equal(std)
        expect(c.below).to equal(p)
        expect(p.above).to equal(c)
        expect(c.above).to be_nil
      end
    end

    it "render_pile disegna una pila separata" do
      nc.create_pile(rows: 2, cols: 2) do |root|
        raw_put(root, 0, 0, "z")
        expect(root.render_pile(rasterize: false)).to equal(root)
        expect(root.render_pile).to equal(root)
        expect { root.render_pile(rasterize: 1) }.to raise_error(TypeError)
      end
    end
  end

  describe "geometria" do
    it "dimensioni e coordinate" do
      with_parent(rows: 5, cols: 10, y: 2, x: 3) do |p|
        expect([p.dim_y, p.dim_x, p.dims]).to eq([5, 10, [5, 10]])
        expect([p.y, p.x, p.yx]).to eq([2, 3, [2, 3]])
        expect([p.abs_y, p.abs_x, p.abs_yx]).to eq([2, 3, [2, 3]])
        expect(p.center_abs).to eq([4, 7])
        expect(p.translate(1, 1)).to eq([3, 4])
        expect(p.translate(0, 0, dst: p)).to eq([0, 0])
        expect(p.translate_abs(3, 4)).to eq([1, 1, true])
        expect(p.translate_abs(0, 0)).to eq([-2, -3, false])
        expect(p.halign(:center, 4)).to eq(3)
        expect(p.valign(:bottom, 2)).to eq(3)
        expect { p.halign(:unaligned, 4) }.to raise_error(ArgumentError)
        expect { p.halign(:center, -1) }.to raise_error(ArgumentError)
        geom = p.pixel_geom
        expect(geom).to be_frozen
        expect(geom.keys).to eq(%i[pixel_y pixel_x cell_pixel_y cell_pixel_x max_bitmap_y max_bitmap_x])
      end
    end
  end

  describe "posizione e z-order" do
    it "move e move_rel" do
      with_parent do |p|
        expect(p.move(5, 6).yx).to eq([5, 6])
        expect(p.move_rel(-1, 2).yx).to eq([4, 8])
        expect { std.move(1, 1) }.to raise_error(Notcurses::PlaneError)
        expect { p.move(2**31, 0) }.to raise_error(ArgumentError)
      end
    end

    it "move_top, move_bottom e le varianti family (ordine esatto di 3.0.18)" do
      with_parent do |p|
        a = p.create_child(rows: 1, cols: 1)
        b = p.create_child(rows: 1, cols: 1)
        expect(a.move_top).to equal(a)
        expect(nc.top).to equal(a)
        expect(a.move_bottom).to equal(a)
        expect(nc.bottom).to equal(a)
        expect(z_order).to eq([b, p, std, a])
        expect(p.move_family_top).to equal(p)
        expect(z_order).to eq([b, p, a, std])
        expect(p.move_family_bottom).to equal(p)
        expect(z_order).to eq([std, b, p, a])
      end
    end

    it "move_above e move_below" do
      with_parent do |p|
        a = p.create_child(rows: 1, cols: 1)
        b = p.create_child(rows: 1, cols: 1)
        expect(a.move_above(b)).to equal(a)
        expect(b.above).to equal(a)
        expect(a.move_below(b)).to equal(a)
        expect(b.below).to equal(a)
        expect(a.move_above(nil)).to equal(a)
        expect(nc.bottom).to equal(a)
        expect(a.move_below(nil)).to equal(a)
        expect(nc.top).to equal(a)
        expect(p.move_family_above(b)).to equal(p)
        expect(p.move_family_below(nil)).to equal(p)
        expect { a.move_above(a) }.to raise_error(Notcurses::PlaneError)
        nc.create_pile(rows: 1, cols: 1) { |r| expect { a.move_below(r) }.to raise_error(Notcurses::PlaneError) }
        expect { a.move_above(:b) }.to raise_error(TypeError)
      end
    end
  end

  describe "scrolling" do
    it "scrolling e autogrow" do
      with_parent do |p|
        expect(p.scrolling?).to be(false)
        p.scrolling = true
        expect(p.scrolling?).to be(true)
        p.autogrow = true
        expect(p.autogrow?).to be(true)
        p.autogrow = false
        expect { p.scrolling = 1 }.to raise_error(TypeError)
        expect { std.autogrow = true }.to raise_error(Notcurses::PlaneError)
      end
    end

    it "scrollup fa scorrere il contenuto anche con il cursore in alto" do
      with_parent(rows: 3, cols: 4, vscroll: true) do |p|
        raw_put(p, 2, 0, "end")
        p.home
        expect(p.scrollup(lines: 1)).to equal(p)
        egc = Notcurses::FFI.ncplane_at_yx(p.to_ptr, 1, 0, nil, nil)
        expect(Notcurses::Util.take_string(egc)).to eq("e")
        expect(p.cursor).to eq([2, 0])
        expect { p.scrollup(lines: 0) }.to raise_error(ArgumentError)
        p.scrolling = false
        expect { p.scrollup }.to raise_error(Notcurses::PlaneError)
      end
    end

    it "scrollup_child" do
      with_parent(rows: 4, cols: 4, vscroll: true) do |p|
        c = p.create_child(rows: 2, cols: 2, y: 3)
        expect(p.scrollup_child(c)).to equal(p)
        expect(c.y).to eq(2)
        fixed = p.create_child(rows: 1, cols: 1, y: 5, fixed: true)
        expect { p.scrollup_child(fixed) }.to raise_error(Notcurses::PlaneError)
        expect { c.scrollup_child(p) }.to raise_error(Notcurses::PlaneError)
      end
    end

    it "rotate_cw e rotate_ccw" do
      with_parent(rows: 2, cols: 4) do |p|
        expect(p.rotate_cw).to equal(p)
        expect(p.dims).to eq([2, 4])
        expect(p.rotate_ccw).to equal(p)
        odd = p.create_child(rows: 1, cols: 3)
        expect { odd.rotate_cw }.to raise_error(Notcurses::PlaneError)
      end
    end

    # ICH-637: rotate_merge ridimensiona il piano (fill.c:446), il resize invoca i callback dei figli
    # (notcurses.c:807-815, 1009) e poi copia le celle con le dimensioni del piano temporaneo (fill.c:448-451).
    # Un callback di resize che restringe il genitore faceva scrivere il C oltre il framebuffer. Il resize del
    # piano in rotazione ora solleva PlaneError: il C riceve -1 e salta la copia.
    context "con un callback di resize che tocca il piano in rotazione (ICH-637)" do
      before { skip "manca #{NcHelpers::MALLOC_DEBUG}" unless File.exist?(NcHelpers::MALLOC_DEBUG) }

      def expect_clean_exit(script, timeout: 15)
        expect(NcHelpers.heap_check(script, timeout: timeout)).to eq([0, "ok\n"])
      end

      %w[rotate_cw rotate_ccw].each do |call|
        it "#{call} rifiuta il resize del piano in rotazione e non corrompe l'heap (prima: SIGSEGV)" do
          script = <<~RUBY
            require 'notcurses'
            Process.setrlimit(:CORE, 0)
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                    drain_input: true) do |nc|
              pl = nc.stdplane.create_child(rows: 10, cols: 40)
              10.times { |y| pl.putstr('█' * 40, y: y, x: 0) }
              child = pl.create_child(rows: 1, cols: 1)
              child.set_resize_callback { child.parent.resize(1, 2) }
              begin
                pl.#{call}
              rescue Notcurses::PlaneError => e
                abort "messaggio: \#{e.message}" unless e.message.include?("Plane#resize") &&
                                                        e.message.include?("Plane##{call}") &&
                                                        e.message.include?("riprova dopo la rotazione")
              else
                abort 'nessun errore'
              end
              abort "dims: \#{pl.dims.inspect}" unless pl.dims == [20, 20]
              child.set_resize_callback(callback: nil)
              pl.resize(2, 2) # a rotazione finita la guardia è spenta: il consiglio del messaggio è vero
              abort "dopo la rotazione: \#{pl.dims.inspect}" unless pl.dims == [2, 2]
              GC.start
              pl.close
            end
            puts 'ok'
          RUBY
          expect_clean_exit(script)
        end
      end

      it "un callback che cattura il PlaneError lascia completare la rotazione" do
        script = <<~'RUBY'
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            pl = nc.stdplane.create_child(rows: 10, cols: 40)
            10.times { |y| pl.putstr('█' * 40, y: y, x: 0) }
            child = pl.create_child(rows: 1, cols: 1)
            rescued = false
            child.set_resize_callback do
              child.parent.resize(1, 2)
            rescue Notcurses::PlaneError
              rescued = true
            end
            pl.rotate_cw
            abort 'resize non rifiutato' unless rescued
            abort "dims: #{pl.dims.inspect}" unless pl.dims == [20, 20]
            GC.start
            pl.close
          end
          puts 'ok'
        RUBY
        expect_clean_exit(script)
      end

      it "un callback che ridimensiona un altro piano completa la rotazione e applica il resize" do
        script = <<~'RUBY'
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            pl = nc.stdplane.create_child(rows: 10, cols: 40)
            10.times { |y| pl.putstr('█' * 40, y: y, x: 0) }
            other = nc.stdplane.create_child(rows: 2, cols: 2)
            child = pl.create_child(rows: 1, cols: 1)
            child.set_resize_callback { other.resize(1, 2) }
            pl.rotate_cw
            abort "other: #{other.dims.inspect}" unless other.dims == [1, 2]
            abort "dims: #{pl.dims.inspect}" unless pl.dims == [20, 20]
            GC.start
            pl.close
          end
          puts 'ok'
        RUBY
        expect_clean_exit(script)
      end

      it "una rotazione annidata da un altro piano non nasconde il piano in rotazione" do
        script = <<~'RUBY'
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            pl = nc.stdplane.create_child(rows: 10, cols: 40)
            10.times { |y| pl.putstr('█' * 40, y: y, x: 0) }
            q = nc.stdplane.create_child(rows: 4, cols: 4)
            qc = q.create_child(rows: 1, cols: 1)
            qc.set_resize_callback { pl.resize(1, 2) }
            child = pl.create_child(rows: 1, cols: 1)
            child.set_resize_callback { q.rotate_cw }
            begin
              pl.rotate_cw
            rescue Notcurses::PlaneError => e
              abort "messaggio: #{e.message}" unless e.message.include?("Plane#resize") &&
                                                      e.message.include?("Plane#rotate_cw")
            else
              abort 'nessun errore'
            end
            abort "dims: #{pl.dims.inspect}" unless pl.dims == [20, 20]
            GC.start
            pl.close
          end
          puts 'ok'
        RUBY
        expect_clean_exit(script)
      end

      it "rifiuta il rientro di rotate_cw sullo stesso piano (prima: ricorsione infinita)" do
        script = <<~'RUBY'
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            pl = nc.stdplane.create_child(rows: 10, cols: 40)
            10.times { |y| pl.putstr('█' * 40, y: y, x: 0) }
            child = pl.create_child(rows: 1, cols: 1)
            child.set_resize_callback { child.parent.rotate_cw }
            begin
              pl.rotate_cw
            rescue Notcurses::PlaneError => e
              abort "messaggio: #{e.message}" unless e.message.include?("Plane#rotate_cw") &&
                                                      e.message.include?("framebuffer è in uso")
            else
              abort 'nessun errore'
            end
            abort "dims: #{pl.dims.inspect}" unless pl.dims == [20, 20]
            GC.start
            pl.close
          end
          puts 'ok'
        RUBY
        expect_clean_exit(script)
      end

      it "il resizecb nativo :maximize non ridimensiona il piano in rotazione (prima: heap corrotto)" do
        script = <<~'RUBY'
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            p = nc.stdplane.create_child(rows: 60, cols: 60)
            c = p.create_child(rows: 50, cols: 50, resize: :maximize)
            10.times { |y| c.putstr('█' * 50, y: y, x: 0) }
            x = c.create_child(rows: 1, cols: 1)
            done = false
            x.set_resize_callback do
              unless done
                done = true
                p.resize(3, 3)
              end
            end
            begin
              c.rotate_cw
            rescue Notcurses::PlaneError => e
              abort "messaggio: #{e.message}" unless e.message.include?("Plane#resize_maximize") &&
                                                      e.message.include?("Plane#rotate_cw")
            else
              abort 'nessun errore'
            end
            abort "dims: #{c.dims.inspect}" unless c.dims == [25, 100]
            GC.start
            c.close
          end
          puts 'ok'
        RUBY
        expect_clean_exit(script)
      end

      # ICH-758: :marginalized resta un trampolino Ruby; il C nativo qui va in SIGSEGV (misurato il 2026-12-15)
      it "il callback :marginalized non ridimensiona il piano in rotazione" do
        script = <<~'RUBY'
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            p = nc.stdplane.create_child(rows: 60, cols: 60)
            c = p.create_child(margins: [5, 5, 5, 5], resize: :marginalized)
            10.times { |y| c.putstr('█' * 50, y: y, x: 0) }
            x = c.create_child(rows: 1, cols: 1)
            done = false
            x.set_resize_callback do
              unless done
                done = true
                p.resize(3, 3)
              end
            end
            begin
              c.rotate_cw
            rescue Notcurses::PlaneError => e
              abort "messaggio: #{e.message}" unless e.message.include?("Plane#resize ") &&
                                                      e.message.include?("Plane#rotate_cw")
            else
              abort 'nessun errore'
            end
            abort "dims: #{c.dims.inspect}" unless c.dims == [25, 100]
            GC.start
            c.close
          end
          puts 'ok'
        RUBY
        expect_clean_exit(script)
      end
    end

    # ICH-734: durante la rotazione il piano temporaneo "copy" è in cima alla pila (fill.c:473-481, notcurses.c:667-675)
    # e rotate_merge ne legge il framebuffer con le dimensioni di prima dei callback (fill.c:445-451). Un callback di
    # resize lo raggiungeva dallo z-order. Il SIGSEGV non è deterministico e MALLOC_CHECK_ non vede una lettura: le
    # spec controllano quindi quali piani vede il callback e su quale cade il resize.
    context "con il piano temporaneo della rotazione nella pila (ICH-734)" do
      before { skip "manca #{NcHelpers::MALLOC_DEBUG}" unless File.exist?(NcHelpers::MALLOC_DEBUG) }

      # setup vede std, pl (10x40), child (figlio di pl) e sentinel (in cima alla pila) e mette in seen, dal callback di
      # child, checks confronti che devono essere veri; poi pl ruota
      def expect_rotation_ok(setup, checks:, call: "rotate_cw")
        script = <<~RUBY
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            std = nc.stdplane
            pl = std.create_child(rows: 10, cols: 40)
            pl.set_fg_rgb24(0xff0000) # con il colore di default la rotazione dà celle vuote
            10.times { |y| pl.putstr('█' * 40, y: y, x: 0) }
            child = pl.create_child(rows: 1, cols: 1)
            sentinel = std.create_child(rows: 5, cols: 5)
            seen = []
            #{setup}
            pl.#{call}
            abort "callback: \#{seen.inspect}" unless seen == [true] * #{checks}
            abort "dims: \#{pl.dims.inspect}" unless pl.dims == [20, 20]
            abort 'celle' unless 20.times.all? { |y| pl.contents(y: y, x: 0, rows: 1, cols: 20) == '█' * 20 }
            GC.start
            pl.close
          end
          puts 'ok'
        RUBY
        expect(NcHelpers.heap_check(script, timeout: 15)).to eq([0, "ok\n"])
      end

      %w[rotate_cw rotate_ccw].each do |call|
        it "in #{call} il callback vede e ridimensiona il piano sotto quello temporaneo (prima: SIGSEGV)" do
          expect_rotation_ok(<<~RUBY, checks: 4, call: call)
            child.set_resize_callback do
              seen << nc.top.equal?(sentinel) << pl.pile_top.equal?(sentinel) << sentinel.above.nil?
              nc.top.resize(1, 2)
              seen << (sentinel.dims == [1, 2])
            end
          RUBY
        end
      end

      it "lo salta anche in mezzo e in fondo alla pila, nelle due direzioni" do
        expect_rotation_ok(<<~RUBY, checks: 5)
          child.set_resize_callback do
            fresh = std.create_child(rows: 1, cols: 1) # sopra il piano temporaneo
            seen << fresh.below.equal?(sentinel) << sentinel.above.equal?(fresh)
            [std, sentinel, pl, child, fresh].each(&:move_top) # il piano temporaneo resta in fondo
            seen << nc.bottom.equal?(std) << pl.pile_bottom.equal?(std) << std.below.nil?
          end
        RUBY
      end

      it "in due rotazioni annidate salta tutti e due i piani temporanei" do
        expect_rotation_ok(<<~RUBY, checks: 2)
          q = std.create_child(rows: 4, cols: 12) # non R x 2R: il callback di qchild deve partire (notcurses.c:870-873)
          qchild = q.create_child(rows: 1, cols: 1)
          qchild.set_resize_callback { seen << nc.top.equal?(qchild) << qchild.above.nil? }
          child.set_resize_callback { q.rotate_cw }
        RUBY
      end

      it "un figlio dell'utente di nome copy resta visibile" do
        expect_rotation_ok(<<~RUBY, checks: 2)
          mine = pl.create_child(rows: 1, cols: 1, name: 'copy')
          child.set_resize_callback { seen << nc.top.equal?(mine) << sentinel.above.equal?(mine) }
        RUBY
      end

      it "dei piani creati con la FFI salta solo quello non tracciato, di nome copy e legato al piano in rotazione" do
        expect_rotation_ok(<<~RUBY, checks: 5)
          raw = lambda do |parent, name|
            title = FFI::MemoryPointer.from_string(name)
            opts = Notcurses::FFI::NcPlaneOptions.new
            opts[:rows] = opts[:cols] = 1
            opts[:name] = title
            Notcurses::FFI.ncplane_create(parent.to_ptr, opts)
          end
          other_name = raw.call(pl, 'altro')
          other_parent = raw.call(sentinel, 'copy')
          skipped = raw.call(pl, 'copy')
          tracked = Notcurses::Plane.new(raw.call(pl, 'copy'))
          seen << (tracked.below.to_ptr == skipped) # fuori dalla rotazione resta visibile
          child.set_resize_callback do
            seen << nc.top.equal?(tracked) << sentinel.above.above.above.equal?(tracked)
            seen << (tracked.below.to_ptr == other_parent) << (tracked.below.below.to_ptr == other_name)
          end
        RUBY
      end

      # una radice è genitore di sé stessa (notcurses.c:631)
      it "salta anche una radice non tracciata di nome copy mentre ruota" do
        expect_rotation_ok(<<~RUBY, checks: 2)
          title = FFI::MemoryPointer.from_string('copy')
          opts = Notcurses::FFI::NcPlaneOptions.new
          opts[:rows] = 10
          opts[:cols] = 40
          opts[:name] = title
          root = Notcurses::Plane.new(Notcurses::FFI.ncpile_create(nc.to_ptr, opts), owned: false, tracked: false)
          kid = root.create_child(rows: 1, cols: 1)
          seen << (kid.below.to_ptr == root.to_ptr)
          kid.set_resize_callback { seen << kid.below.nil? }
          root.rotate_cw
        RUBY
      end
    end

    # ICH-214. Dopo uno scroll logrow non è 0 (notcurses.c:1780), e il C di 3.0.18 sbaglia l'ordine delle righe:
    # ncplane_dup copia il framebuffer in ordine fisico (notcurses.c:791), il resize a colonne invariate lo
    # riusa in ordine fisico (notcurses.c:902-917), quello che cambia le colonne, la rotazione e la fusione lo
    # riscrivono dalla riga 0 senza azzerare logrow (notcurses.c:975-1005, fill.c:448-451, render.c:602-603).
    describe "ordine delle righe dopo uno scroll (ICH-214)" do
      let(:texts) { %w[aaaaaa bbbbbb cccccc dddddd eeeeee] }
      let(:visible) { texts.last(4) }

      def rows_of(plane)
        rows, cols = plane.dims
        Array.new(rows) { |y| Array.new(cols) { |x| (egc = plane.at(y: y, x: x).egc).empty? ? "." : egc }.join }
      end

      # Piano 4x6 che ha fatto uno scroll: mostra lines[1..4]. paint gira prima di ogni riga.
      def scrolled(lines = texts, paint: nil)
        with_parent(rows: 4, cols: 6, y: 0, x: 0, vscroll: true) do |p|
          lines.first(4).each_with_index do |line, y|
            paint&.call(p)
            p.putstr(line, y: y, x: 0)
          end
          p.putstr("\n#{lines[4]}")
          yield p
        end
      end

      it "duplicate copia le righe nel loro ordine, e la copia scorre come il piano (prima: ultima riga in cima)" do
        scrolled do |p|
          p.duplicate do |copy|
            expect(rows_of(copy)).to eq(visible)
            expect(copy.contents).to eq(p.contents)
            copy.putstr("\nffffff")
            expect(rows_of(copy)).to eq(%w[cccccc dddddd eeeeee ffffff])
          end
          expect(rows_of(p)).to eq(visible)
        end
      end

      {
        "con più righe (prima: righe vuote in mezzo)" => [[6, 6], %w[bbbbbb cccccc dddddd eeeeee ...... ......]],
        "con meno righe (prima: una riga persa)" => [[3, 6], %w[bbbbbb cccccc dddddd]],
        "con più colonne (prima: righe ruotate)" => [[4, 8], %w[bbbbbb.. cccccc.. dddddd.. eeeeee..]],
        "con meno colonne (prima: righe ruotate)" => [[4, 4], %w[bbbb cccc dddd eeee]],
        "con meno righe e più colonne" => [[2, 7], %w[bbbbbb. cccccc.]]
      }.each do |name, (size, want)|
        it "resize #{name} tiene le righe nel loro ordine" do
          scrolled do |p|
            expect(p.resize(*size)).to equal(p)
            expect(rows_of(p)).to eq(want)
            first = want.first.delete(".")
            expect(p.contents(y: 0, rows: 1, cols: first.size)).to eq(first)
          end
        end
      end

      it "dopo il resize il piano continua a scorrere nel suo ordine" do
        scrolled do |p|
          p.resize(4, 8)
          p.putstr("\nffffffff", y: 3, x: 0)
          expect(rows_of(p)).to eq(%w[cccccc.. dddddd.. eeeeee.. ffffffff])
        end
      end

      it "resize_region a colonne invariate e resize_maximize tengono le righe nel loro ordine" do
        scrolled do |p|
          p.resize_region(rows: 5, cols: 6, keep_rows: 4, keep_cols: 6)
          expect(rows_of(p)).to eq(visible + ["......"])
        end
        scrolled do |p|
          p.resize_maximize
          expect(p.dims).to eq(nc.dims)
          expect(Array.new(4) { |y| p.contents(y: y, rows: 1, cols: 6) }).to eq(visible)
        end
      end

      # review della PR #57: i due resize, con i callback dei figli, giravano prima del rifiuto del C
      it "resize_region rifiuta una regione fuori dal piano senza toccarlo e senza callback" do
        scrolled do |p|
          calls = 0
          p.create_child(rows: 1, cols: 1, resize: lambda { |child|
            calls += 1
            child.parent.move(2, 3)
          })
          state = -> { [p.yx, p.dims, p.cursor, rows_of(p)] }
          before = state.call
          expect { p.resize_region(rows: 3, cols: 6, keep_y: 99, keep_rows: 1, keep_cols: 6) }
            .to raise_error(Notcurses::PlaneError, /ncplane_resize fallita/)
          expect(calls).to eq(0)
          expect(state.call).to eq(before)
        end
      end

      it "resize_marginalized tiene le righe nel loro ordine" do
        with_parent(rows: 6, cols: 8, y: 0, x: 0) do |parent|
          m = parent.create_child(margins: [1, 1, 1, 1], vscroll: true)
          texts.first(4).each_with_index { |line, y| m.putstr(line, y: y, x: 0) }
          m.putstr("\n#{texts[4]}")
          parent.resize(7, 8)
          expect(rows_of(m.resize_marginalized)).to eq(visible + ["......"])
        end
      end

      it "autogrow = true raddrizza le righe: la crescita non ne perde (prima: una riga persa)" do
        scrolled do |p|
          p.autogrow = true
          p.putstr("\nffffff")
          expect(rows_of(p)).to eq(visible + ["ffffff"])
          expect(p.autogrow?).to be(true)
        end
      end

      # review della PR #57: il secondo dei due resize porta il cursore da x == colonne all'ultima colonna
      # (notcurses.c:942-944), e la scrittura dopo copriva l'ultimo carattere
      it "i due resize lasciano il cursore a fine riga: la scrittura dopo non copre l'ultimo carattere" do
        scrolled do |p|
          expect(p.cursor).to eq([3, 6])
          p.autogrow = true
          expect(p.cursor).to eq([3, 6])
          p.putstr("Z")
          expect(rows_of(p)).to eq(visible + ["Z....."])
        end
        scrolled do |p|
          p.resize(4, 8)
          p.putstr("Z")
          expect(rows_of(p).last).to eq("eeeeeeZ.")
        end
      end

      it "rotate_cw e rotate_ccw ruotano le righe visibili (prima: risultato ruotato di una riga)" do
        blocks = Array.new(5) { |i| ("█" * (i + 1)) + (" " * (5 - i)) }
        paint = lambda do |p|
          p.set_fg_rgb(255, 255, 255)
          p.set_bg_rgb(0, 0, 80)
        end
        scrolled(blocks, paint: paint) do |p|
          expect(rows_of(p.rotate_cw)).to eq(%w[████████ ████▀▀██ ▀▀██████])
        end
        scrolled(blocks, paint: paint) do |p|
          expect(rows_of(p.rotate_ccw)).to eq(%w[██████▀▀ ██▀▀████ ████████])
        end
      end

      it "una rotazione rifiutata lascia le righe nel loro ordine" do
        scrolled do |p|
          expect { p.rotate_cw }.to raise_error(Notcurses::PlaneError)
          expect(rows_of(p)).to eq(visible)
        end
      end

      it "merge_down su una destinazione che ha fatto scroll tiene le righe nel loro ordine (prima: ruotate)" do
        scrolled do |dst|
          std.create_child(rows: 4, cols: 6, y: 0, x: 0) do |src|
            src.putstr("X", y: 0, x: 0)
            expect(src.merge_down(dst)).to equal(src)
          end
          expect(rows_of(dst)).to eq(%w[Xbbbbb cccccc dddddd eeeeee])
          dst.putstr("\nffffff")
          expect(rows_of(dst)).to eq(%w[cccccc dddddd eeeeee ffffff])
        end
      end

      it "una fusione annullata lascia la destinazione nel suo ordine" do
        with_parent(rows: 2, cols: 4, y: 0, x: 0, vscroll: true) do |dst|
          dst.set_base(egc: "d#{"\u{1D167}" * 3_000_000}")
          dst.putstr("abcd", y: 0, x: 0)
          dst.putstr("WXYZ", y: 1, x: 0)
          dst.putstr("\nlast")
          std.create_child(rows: 1, cols: 4, y: 1, x: 0) do |src|
            src.putstr("B#{"\u{1D167}" * 1_250_000}", y: 0, x: 0) # 5 MB: con la base e la copia non entra nei 16 MiB
            expect { src.merge_down(dst) }.to raise_error(Notcurses::PlaneError, /dst non è cambiato/)
          end
          expect([dst.contents(y: 0, rows: 1), dst.contents(y: 1, rows: 1)]).to eq(%w[WXYZ last])
        end
      end

      it "il resize conserva gli EGC lunghi di ogni riga" do
        lines = %w[a b c d e].map { |base| "#{base}\u0301\u0302" * 6 } # 6 EGC di 5 byte: stanno nell'egcpool
        scrolled(lines) do |p|
          p.resize(5, 6)
          expect(rows_of(p)).to eq(lines.last(4) + ["......"])
          p.duplicate { |copy| expect(rows_of(copy)).to eq(rows_of(p)) }
        end
      end

      it "i callback di resize dei figli vedono anche la larghezza intermedia, una colonna in più" do
        scrolled do |p|
          seen = []
          p.create_child(rows: 1, cols: 1, resize: ->(child) { seen << child.parent.dims })
          p.resize(5, 6)
          expect(seen).to eq([[4, 7], [4, 6], [5, 6]])
          seen.clear
          p.resize(6, 6) # il piano non ha più fatto scroll: un solo giro
          expect(seen).to eq([[6, 6]])
        end
      end

      # review della PR #57: il wrapper azzerava logrow dopo i callback dei figli, che vedevano le righe ruotate
      it "un callback che ridimensiona il genitore durante i due resize vede le righe dritte e non li ripete" do
        scrolled do |p|
          seen = []
          p.create_child(rows: 1, cols: 1, resize: lambda { |child|
            parent = child.parent
            seen << [parent.dims, parent.contents(y: 0, rows: 1, cols: 6)]
            raise "troppi giri" if seen.size > 20

            parent.resize(*parent.dims)
          })
          p.resize(5, 6)
          expect(seen).to eq([[[4, 7], "bbbbbb"], [[4, 6], "bbbbbb"], [[5, 6], "bbbbbb"]])
          expect(rows_of(p)).to eq(visible + ["......"])
        end
        scrolled do |p|
          sizes = []
          p.create_child(rows: 1, cols: 1, resize: lambda { |child|
            sizes << child.parent.dims
            raise "troppi giri" if sizes.size > 20

            child.parent.resize(4, 6) # misura fissa: il secondo resize non serve
          })
          p.autogrow = true
          expect(sizes).to eq([[4, 7], [4, 6]])
          expect(rows_of(p)).to eq(visible)
        end
      end

      {"primo" => [4, 7], "secondo" => [4, 6]}.each do |pass, size|
        it "uno scroll del piano da un callback nel #{pass} dei due resize non fa perdere righe" do
          scrolled do |p|
            done = false
            p.create_child(rows: 1, cols: 1, resize: lambda { |child|
              next if done || child.parent.dims != size

              done = true
              child.parent.scrollup
            })
            p.resize(3, 6)
            expect(rows_of(p)).to eq(%w[cccccc dddddd eeeeee])
          end
        end
      end

      it "un callback che riallarga il piano dopo il secondo resize non passa per un resize fallito" do
        scrolled do |p|
          p.create_child(rows: 1, cols: 1, resize: lambda { |child|
            rows, cols = child.parent.dims
            child.parent.resize(rows, 7) if cols < 7
          })
          expect(p.resize(5, 8).dims).to eq([5, 8])
          expect(rows_of(p)).to eq(visible.map { |row| "#{row}.." } + ["........"])
        end
      end

      it "un glifo largo scritto da un callback sulla colonna in più non resta tagliato sul bordo" do
        scrolled do |p|
          writer = lambda do |child|
            parent = child.parent
            4.times { |y| parent.putstr("界", y: y, x: 5) } if parent.dims == [4, 7]
          end
          p.create_child(rows: 1, cols: 1, resize: writer)
          p.resize(5, 6)
          expect(Array.new(5) { |y| p.at(y: y, x: 5).width }).to all(be < 2)
          expect(p.putstr("zz", y: 0, x: 4)).to eq(2)
          expect(rows_of(p)[1]).to start_with("ccccc")
        end
      end

      # review della PR #57: il resize che toglie la colonna in più rilascia gli EGC della sola riga 0
      # (notcurses.c:998-1000), e quelli delle altre righe restavano nell'egcpool (16 MiB)
      it "gli EGC lunghi scritti da un callback sulla colonna in più non restano nell'egcpool" do
        scrolled do |p|
          big = NcHelpers.method(:big_egc) # 6 MB
          p.create_child(rows: 1, cols: 1, resize: lambda { |child|
            parent = child.parent
            [1, 2].each { |y| parent.putstr(big.call("x"), y: y, x: 6) } if parent.dims == [4, 7]
          })
          p.autogrow = true
          expect(p.putstr(big.call("y"), y: 0, x: 0)).to eq(1)
          expect(p.at(y: 0, x: 0).egc.bytesize).to eq(6_000_001)
          expect(rows_of(p).last(3)).to eq(visible.last(3))
        end
      end

      it "se il primo dei due resize fallisce il piano non cambia" do
        scrolled do |p|
          allow(Notcurses::FFI).to receive(:ncplane_resize).and_return(-1)
          expect { p.resize(5, 6) }.to raise_error(Notcurses::PlaneError, /ncplane_resize fallita/)
          expect([p.dims, rows_of(p)]).to eq([[4, 6], visible])
        end
      end

      it "se il secondo dei due resize fallisce il piano resta con una colonna in più, e il metodo lo dice" do
        scrolled do |p|
          calls = 0
          allow(Notcurses::FFI).to receive(:ncplane_resize).and_wrap_original do |original, *args|
            ((calls += 1) == 2) ? -1 : original.call(*args)
          end
          expect { p.resize(5, 6) }.to raise_error(Notcurses::PlaneError, /una colonna in più/)
          expect([p.dims, rows_of(p)]).to eq([[4, 7], %w[bbbbbb. cccccc. dddddd. eeeeee.]])
        end
      end

      it "senza i campi privati (libreria diversa dalla 3.0.18) non corregge e non solleva" do
        scrolled do |p|
          allow(Notcurses).to receive(:lib_version_components).and_return([3, 0, 16, 0])
          expect(p.duplicate(&:dims)).to eq([4, 6])
          expect { p.rotate_cw }.to raise_error(Notcurses::PlaneError)
          p.autogrow = true
          expect(p.resize(4, 8).dims).to eq([4, 8])
          expect(p.fade_context(&:iterations)).to be_between(1, 255) if nc.can_fade?
        end
      end

      # regola 23: un callback di resize che cambia il piano durante i due resize
      it "un callback che fa scorrere, svuota o ridimensiona il piano durante i due resize non corrompe la memoria" do
        skip "manca #{NcHelpers::MALLOC_DEBUG}" unless File.exist?(NcHelpers::MALLOC_DEBUG)
        script = <<~'RUBY'
          require 'notcurses'
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            actions = [->(pl) { pl.putstr("\nzzzzzz") }, ->(pl) { pl.erase }, ->(pl) { pl.resize(2, 3) },
                       ->(pl) { pl.resize(6, 9) }, ->(pl) { pl.putstr('界界界界', y: 0, x: 0) }]
            actions.each do |action|
              pl = nc.stdplane.create_child(rows: 4, cols: 6, vscroll: true)
              ["a\u0301\u0302aaaaa", 'bbbbbb', 'cccccc', 'dddddd'].each_with_index { |s, y| pl.putstr(s, y: y, x: 0) }
              pl.putstr("\neeeeee")
              busy = false
              pl.create_child(rows: 1, cols: 1, resize: lambda { |child|
                next if busy

                busy = true
                begin
                  action.call(child.parent)
                ensure
                  busy = false
                end
              })
              [-> { pl.resize(5, 6) }, -> { pl.duplicate(&:contents) }, -> { pl.putstr("\nffffff") },
               -> { pl.autogrow = true }, -> { pl.putstr("\ngggggg") }, -> { pl.contents }].each do |step|
                step.call
              rescue Notcurses::Error => e
                puts e.class
              end
              pl.family_destroy
            end
            puts 'fine'
          end
        RUBY
        status, out = NcHelpers.heap_check(script)
        expect(status).to eq(0), out
        expect(out).to include("fine")
      end

      # lo stdplane che scorre resta così per tutto il contesto: in un processo figlio
      it "sullo stdplane che ha fatto scroll duplicate, merge_down e le dissolvenze seguono le righe visibili" do
        script = <<~'RUBY'
          require 'notcurses'
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            std = nc.stdplane
            rows, = std.dims
            std.scrolling = true
            rows.times do |y|
              std.set_fg_rgb(2 * (y + 1), 0, 0)
              std.putstr("r#{y}", y: y, x: 0)
            end
            std.set_fg_rgb(200, 0, 0)
            std.putstr("\nlast")
            ends = ->(pl) { [0, rows - 1].map { |y| pl.contents(y: y, rows: 1, cols: 4).strip } }
            std.duplicate { |copy| puts "dup #{ends.call(copy).join(' ')}" }
            # la dissolvenza prima della fusione, che azzera logrow; xterm-256color con COLORTERM sa sfumare
            puts "can_fade #{nc.can_fade?}"
            std.fade_context { |fc| fc.fadeout(fc.iterations / 2) }
            puts "fade #{[0, rows - 1].map { |y| std.at(y: y, x: 0).channels.fg_rgb.first }.join(' ')}"
            std.create_child(rows: 1, cols: 1, y: 0, x: 0) { |src| src.merge_down(std) }
            puts "merge #{ends.call(std).join(' ')}"
          end
        RUBY
        out, status, timed_out = NcHelpers.run_child(script, timeout: 30, env: {"TERM" => "xterm-256color", "COLORTERM" => "truecolor"})
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out.force_encoding("UTF-8")).to include("dup r1 last", "can_fade true", "fade 2 100", "merge r1 last")
      end
    end
  end

  describe "cursore" do
    it "move_cursor, move_cursor_rel, home, cursor" do
      with_parent(rows: 3, cols: 4) do |p|
        expect(p.move_cursor(1, 2)).to equal(p)
        expect([p.cursor, p.cursor_yx, p.cursor_y, p.cursor_x]).to eq([[1, 2], [1, 2], 1, 2])
        expect(p.move_cursor(nil, 3).cursor).to eq([1, 3])
        expect(p.move_cursor(2, nil).cursor).to eq([2, 3])
        expect(p.move_cursor(nil, nil).cursor).to eq([2, 3])
        expect(p.move_cursor(1, 3).cursor).to eq([1, 3])
        expect(p.move_cursor_rel(1, -3).cursor).to eq([2, 0])
        expect(p.home.cursor).to eq([0, 0])
      end
    end

    it "rifiuta posizioni fuori dal piano senza cambiare il cursore" do
      with_parent(rows: 3, cols: 4) do |p|
        p.move_cursor(1, 2)
        expect { p.move_cursor(3, 0) }.to raise_error(Notcurses::PlaneError)
        expect { p.move_cursor(0, 4) }.to raise_error(Notcurses::PlaneError)
        expect { p.move_cursor(-2, 0) }.to raise_error(Notcurses::PlaneError)
        expect { p.move_cursor(-1, 0) }.to raise_error(Notcurses::PlaneError) # -1 non vuol dire «resta»: usa nil
        expect { p.move_cursor_rel(-2, 0) }.to raise_error(Notcurses::PlaneError)
        expect(p.cursor).to eq([1, 2])
        expect { p.move_cursor("1", 0) }.to raise_error(TypeError)
      end
    end
  end

  describe "identità e piani presi in prestito" do
    it "due wrapper dello stesso piano sono ==" do
      with_parent do |p|
        other = described_class.new(p.address_ptr, owned: false, context: nc, tracked: false)
        expect(other).to eq(p)
        expect(other.hash).to eq(p.hash)
        expect(other).not_to be_owned
      end
    end

    it "un piano preso in prestito diventa chiuso alla prossima distruzione di piani" do
      with_parent do |p|
        borrowed = described_class.new(p.address_ptr, owned: false, context: nc, tracked: false)
        expect(borrowed).not_to be_closed
        p.create_child(rows: 1, cols: 1).close
        expect(borrowed).to be_closed
        expect { borrowed.dims }.to raise_error(Notcurses::ClosedError)
        expect(p).not_to be_closed
      end
    end

    it "rifiuta un puntatore NULL" do
      expect { described_class.new(::FFI::Pointer::NULL, context: nc) }.to raise_error(Notcurses::PlaneError)
    end

    it "un piano chiuso non è == al piano nuovo che riusa il suo indirizzo" do
      with_parent do |p|
        old = p.create_child(rows: 1, cols: 1)
        addr = old.address
        old.close
        # glibc riusa subito il blocco liberato della stessa dimensione
        fresh = Array.new(50) { p.create_child(rows: 1, cols: 1) }.find { |pl| pl.address == addr }
        skip "malloc non ha riusato l'indirizzo" unless fresh
        expect(old).to eq(old)
        expect(old).not_to eq(fresh)
        expect(old.eql?(fresh)).to be(false)
        expect({old => :vecchio}[fresh]).to be_nil
      end
    end

    it "rifiuta un secondo wrapper tracciato o posseduto di un piano che ha già un wrapper aperto" do
      with_parent do |p|
        c = p.create_child(rows: 1, cols: 1, resize: ->(_) {})
        # tracciato sfratterebbe c e il suo trampolino di resize; posseduto distruggerebbe il piano sotto c
        expect { described_class.new(c.to_ptr, owned: false, context: nc) }.to raise_error(ArgumentError, /già/)
        expect { described_class.new(c.to_ptr, context: nc, tracked: false) }.to raise_error(ArgumentError, /già/)
        expect(c).not_to be_closed
        expect(c.resize_callback).to be_a(Proc)
      end
    end
  end

  describe "testo" do
    let(:red) { Notcurses::Channels.rgb(255, 0, 0, 0, 0, 0) }

    it "putstr scrive dal cursore o da (y, x) e restituisce le colonne" do
      with_parent(rows: 3, cols: 10) do |p|
        expect(p.putstr("ciao", y: 1, x: 2)).to eq(4)
        expect(p.cursor).to eq([1, 6])
        expect(p.putstr("!")).to eq(1)
        expect(p.contents(y: 1, rows: 1)).to eq("ciao!")
        expect(p.putstr("")).to eq(0)
        expect(p.putstr("漢", y: 0, x: 0)).to eq(2)
      end
    end

    it "putstr con align: allinea nella riga" do
      with_parent(rows: 3, cols: 10) do |p|
        p.putstr("ab", y: 0, align: :right)
        p.putstr("ab", y: 1, align: :center)
        expect(p.at(y: 0, x: 9).egc).to eq("b")
        expect(p.at(y: 1, x: 4).egc).to eq("a")
        expect { p.putstr("a", x: 0, align: :left) }.to raise_error(ArgumentError)
        expect { p.putstr("a", align: :top) }.to raise_error(ArgumentError)
        expect { p.putstr("x" * 11, align: :left) }.to raise_error(Notcurses::PlaneError)
      end
    end

    # ICH-773: il percorso rapido del controllo di y: e x: (coord!) usava is_a?(Integer) e restituiva l'intero finto,
    # dopo la lettura del puntatore: ruby-ffi ne chiamava to_int nella conversione, prima di ncplane_putstr_yx.
    it "putstr rifiuta y: e x: finti senza chiamarne i metodi e senza scrivere" do
      with_parent(rows: 3, cols: 10) do |p|
        %i[y x].each do |axis|
          fake = NcHelpers::FakeInteger.new(1)
          expect { p.putstr("ab", axis => fake) }.to raise_error(TypeError, /#{axis} deve essere Integer/)
          expect(fake.calls).to be_empty
        end
        expect(p.contents).to eq("")
      end
    end

    # ICH-773, review della PR #93: sullo stdplane che scorre il controllo dell'a capo di write_text! chiedeva
    # x.is_a?(Integer) e calcolava cols - x, dopo la lettura del puntatore e prima di coord!. Lo stdplane che scorre
    # resta così per tutto il contesto: in un processo figlio.
    it "putstr sullo stdplane che scorre rifiuta x: finto senza chiamarne i metodi e senza scrivere" do
      script = <<~'RUBY'
        require 'notcurses'
        class Fake
          attr_reader :calls
          def initialize = @calls = []
          def is_a?(klass) = (@calls << :is_a?; klass == Integer || super)
          def coerce(other) = (@calls << :coerce; [other, 1])
          def to_int = (@calls << :to_int; 1)
          def >=(other) = (@calls << :>=; true)
          def <(other) = (@calls << :<; true)
        end
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                drain_input: true) do |nc|
          std = nc.stdplane
          std.scrolling = true
          fake = Fake.new
          begin
            std.putstr("ab", x: fake)
            puts "nessun errore"
          rescue TypeError => e
            puts "errore #{e.message}"
          end
          puts "chiamate #{fake.calls.inspect}"
          puts "contenuto #{std.contents.strip.inspect}"
        end
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("errore x deve essere Integer", "chiamate []", 'contenuto ""')
    end

    # ICH-773, review mirata della PR #93: la previsione dell'a capo trattava uno x: non Integer come «usa il
    # cursore», e con il cursore sull'ultima colonna lo stdplane faceva un render (ncpile_render) prima del TypeError
    # di coord!. In un processo figlio, come la spec sopra.
    it "putstr sullo stdplane che scorre rifiuta x: non Integer prima del render dell'a capo" do
      script = <<~'RUBY'
        require 'notcurses'
        $renders = 0
        Notcurses::FFI.singleton_class.prepend(Module.new { def ncpile_render(*) = ($renders += 1) && super })
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                drain_input: true) do |nc|
          std = nc.stdplane
          std.scrolling = true
          std.move_cursor(0, std.dims[1] - 1)
          before = $renders
          begin
            std.putstr("ab", x: "1")
            puts "nessun errore"
          rescue TypeError => e
            puts "errore #{e.message}"
          end
          puts "render #{$renders - before}"
          puts "contenuto #{std.contents.strip.inspect}"
        end
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("errore x deve essere Integer, non String", "render 0", 'contenuto ""')
    end

    # La previsione dell'a capo partiva dalla colonna del cursore anche con align:, che parte da una colonna sua: ogni
    # riga di puttext dopo la prima poteva fare un ncpile_render inutile (ICH-622). Più righe ne fanno uno in tutto,
    # prima della prima: la finestra può essere cambiata, e il testo la farebbe ridimensionare dal C a metà. In un
    # processo figlio, come sopra.
    it "sullo stdplane che scorre una riga allineata che entra non fa il render prima, un testo con un a capo uno solo" do
      script = <<~'RUBY'
        require 'notcurses'
        $renders = 0
        Notcurses::FFI.singleton_class.prepend(Module.new { def ncpile_render(*) = ($renders += 1) && super })
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                drain_input: true) do |nc|
          std = nc.stdplane
          std.scrolling = true
          { puttext: -> { std.puttext("riga uno\nriga due\nriga tre", y: 1) }, una_riga: -> { std.puttext('riga', y: 1) },
            left: -> { std.putstr('ab', y: 4, align: :left) }, center: -> { std.putstr('ab', y: 5, align: :center) },
            right: -> { std.putstr('ab', y: 6, align: :right) },
            stained: -> { std.putstr('ab', y: 7, align: :right, stained: true) },
            largo: -> { std.putstr('x' * 80, y: 8, align: :center) },
            a_capo: -> { std.putstr('ab') }, newline: -> { std.putstr("a\nb", y: 9, x: 0) } }.each do |name, call|
            std.move_cursor(0, std.dims[1] - 1)
            before = $renders
            call.call
            puts "#{name} #{$renders - before}"
          end
        end
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 30)
      expect(timed_out).to be(false), out
      expect(out.lines(chomp: true)).to eq(["puttext 1", "una_riga 0", "left 0", "center 0", "right 0", "stained 0", "largo 0",
        "a_capo 1", "newline 1"])
      expect(status.exitstatus).to eq(0), out
    end

    # ICH-773, review della PR #93: Cell.egc_with_graphemes! chiedeva egc.is_a?(Integer) e chiamava egc.chr dopo
    # la lettura del puntatore di putegc. Dal lotto 60 (ICH-780) anche egc_to_write! e Util.string! non chiedono più
    # is_a?(String).
    it "putegc rifiuta un intero finto senza chiamarne chr né to_int e senza scrivere" do
      with_parent(rows: 2, cols: 5) do |p|
        fake = NcHelpers::FakeInteger.new(97)
        expect { p.putegc(fake, y: 0, x: 0) }.to raise_error(TypeError, /egc deve essere String/)
        expect(fake.calls).to be_empty
        expect(p.contents).to eq("")
      end
    end

    # ICH-780: questi metodi leggono il puntatore e poi chiedevano nil?, is_a? o i metodi della String all'argomento.
    # Un oggetto dell'utente può chiudere il piano mentre risponde, e il C riceve il puntatore liberato; con nil?
    # che mente, il controllo dell'argomento salta. Le spec controllano che nessun metodo dell'argomento venga
    # chiamato: senza chiamate, l'oggetto non può chiudere il piano.
    describe "oggetti dell'utente dopo la lettura del puntatore (ICH-780)" do
      let(:liar) { NcHelpers::Hostile.new(nil?: true, is_a?: true) }

      it "putstr, puttext e move_cursor rifiutano coordinate che si dichiarano nil senza chiamarne i metodi" do
        with_parent(rows: 2, cols: 5) do |p|
          expect { p.putstr("a", y: liar) }.to raise_error(TypeError, /y deve essere Integer/)
          expect { p.putstr("a", x: liar) }.to raise_error(TypeError, /x deve essere Integer/)
          expect { p.puttext("a", y: liar) }.to raise_error(TypeError, /y deve essere Integer/)
          expect { p.move_cursor(liar, 0) }.to raise_error(TypeError, /y deve essere Integer/)
          expect { p.move_cursor(0, liar) }.to raise_error(TypeError, /x deve essere Integer/)
          expect(liar.calls).to be_empty
          expect(p.contents).to eq("")
        end
      end

      it "putstr e putegc scrivono una sottoclasse di String senza chiamarne i metodi" do
        with_parent(rows: 2, cols: 5) do |p|
          text = NcHelpers::RecordingString.new("àb")
          egc = NcHelpers::RecordingString.new("é")
          expect(p.putstr(text, y: 0, x: 0)).to eq(2)
          expect(p.putegc(egc, y: 1, x: 0)).to eq(1)
          # la seconda volta l'EGC viene dalla cache dei controlli del contesto
          expect(p.putegc(egc, y: 1, x: 1)).to eq(1)
          expect([text.calls, egc.calls]).to eq([[], []])
          expect(p.contents).to eq("àbéé")
        end
      end

      # Review mirata della PR #96, finding 3: i messaggi d'errore di Cell.egc_with_graphemes! chiamavano inspect
      # dell'argomento originale, dopo la lettura del puntatore di putegc.
      it "putegc rifiuta una sottoclasse di String senza chiamarne inspect" do
        with_parent(rows: 1, cols: 5) do |p|
          two = NcHelpers::RecordingString.new("ab")
          tab = NcHelpers::RecordingString.new("\t")
          expect { p.putegc(two, y: 0, x: 0) }.to raise_error(ArgumentError, 'egc = "ab" contiene più di un grapheme cluster')
          expect { p.putegc(tab, y: 0, x: 0) }.to raise_error(ArgumentError, 'egc = "\t" contiene un carattere di controllo')
          expect([two.calls, tab.calls]).to eq([[], []])
          expect(p.contents).to eq("")
        end
      end

      # Review della PR #96, finding 2: putegc copiava la String per cercarla nella cache dei controlli anche per un
      # carattere ASCII stampabile, che nella cache non entra mai, e Util.string! la copiava di nuovo. Come in
      # line_cell!, un solo byte ASCII stampabile si scrive dalla copia senza altri controlli.
      it "putegc scrive un carattere ASCII stampabile senza i controlli del grapheme" do
        with_parent(rows: 1, cols: 5) do |p|
          expect(Notcurses::Cell).not_to receive(:egc_with_graphemes!)
          text = NcHelpers::RecordingString.new("x")
          expect(p.putegc(text, y: 0, x: 0)).to eq(1)
          expect(p.putegc("y".b, y: 0, x: 1)).to eq(1)
          expect(p.putegc("z", y: 0, x: 2, stained: true)).to eq(1)
          expect { p.putegc("w", stained: nil) }.to raise_error(TypeError, /stained/)
          expect(text.calls).to be_empty
          expect(p.contents).to eq("xyz")
        end
      end

      it "hline rifiuta len, cella, coordinate e colori dell'utente senza chiamarne i metodi" do
        with_parent(rows: 2, cols: 5) do |p|
          expect { p.hline("-", liar, y: 0, x: 0) }.to raise_error(TypeError, /len deve essere Integer/)
          expect { p.hline(liar, 1, y: 0, x: 0) }.to raise_error(TypeError, /cell deve essere Notcurses::Cell o String/)
          expect { p.hline("-", 1, y: liar, x: 0) }.to raise_error(TypeError, /y deve essere Integer/)
          expect { p.hline("-", 1, y: 0, x: 0, from: liar, to: liar) }.to raise_error(TypeError, /from deve essere/)
          expect(liar.calls).to be_empty
          expect(p.contents).to eq("")
        end
      end

      it "hline, vline e box disegnano con una sottoclasse di String senza chiamarne i metodi" do
        with_parent(rows: 3, cols: 5) do |p|
          dash = NcHelpers::RecordingString.new("-")
          wide = NcHelpers::RecordingString.new("é")
          p.hline(dash, 2, y: 0, x: 0)
          p.vline(wide, 2, y: 1, x: 0)
          expect([dash.calls, wide.calls]).to eq([[], []])
          expect(p.contents).to eq("--éé")
        end
      end

      it "putc rifiuta un oggetto che si dichiara Cell senza chiamarne i metodi" do
        with_parent(rows: 2, cols: 5) do |p|
          expect { p.putc(liar, y: 0, x: 0) }.to raise_error(TypeError, "cell deve essere Notcurses::Cell, non NcHelpers::Hostile")
          expect(liar.calls).to be_empty
        end
      end

      it "as_rgba rifiuta coordinate che si dichiarano nil senza chiamarne i metodi" do
        with_parent(rows: 2, cols: 5) do |p|
          expect { p.as_rgba(:half, y: liar) }.to raise_error(TypeError, /y deve essere Integer/)
          expect(liar.calls).to be_empty
        end
      end

      it "fchannel= passa al C il valore di una sottoclasse di Channel senza chiamarne value" do
        with_parent(rows: 2, cols: 5) do |p|
          channel = Class.new(Notcurses::Channel) { def value = raise("value dell'utente") }.new(value: 0xffff_ffff)
          expect(Notcurses::FFI).to receive(:ncplane_set_fchannel).and_wrap_original do |c_call, ptr, value|
            expect(value).to eql(0xffff_ffff & Notcurses::Util::CHANNEL_MASK)
            c_call.call(ptr, value)
          end
          p.fchannel = channel
          expect(p.fchannel.value).to eq(0xffff_ffff & Notcurses::Util::CHANNEL_MASK)
        end
      end
    end

    it "putstr su un piano che non scorre rifiuta, senza scrivere, il testo che non entra nella riga" do
      with_parent(rows: 2, cols: 5) do |p|
        expect { p.putstr("123456", y: 0, x: 0) }.to raise_error(Notcurses::PlaneError, /non entra/)
        expect { p.putstr("a\nb", y: 0, x: 0) }.to raise_error(Notcurses::PlaneError, /scorre/)
        expect(p.contents).to eq("")
        p.putstr("12345", y: 1, x: 0)
        expect(p.cursor).to eq([1, 5])
        expect { p.putstr("a") }.to raise_error(Notcurses::PlaneError)
      end
    end

    it "putstr su un piano che scorre va a capo e scorre" do
      with_parent(rows: 2, cols: 5) do |p|
        p.scrolling = true
        expect(p.putstr("ab\ncd\nef", y: 0, x: 0)).to eq(8)
        expect(p.contents).to eq("cdef")
        expect(p.putstr("123456")).to eq(6)
        expect(p.cursor).to eq([1, 3])
        expect(p.contents).to eq("ef123456")
      end
    end

    it 'putstr: "\n" dopo una riga piena va a capo una volta sola' do
      with_parent(rows: 5, cols: 4) do |p|
        p.scrolling = true
        lines = ->(n) { (0...n).map { |y| p.contents(y: y, rows: 1) } }
        expect(p.putstr("abcd\nefgh", y: 0, x: 0)).to eq(9)
        expect(p.cursor).to eq([1, 4])
        expect(p.putstr("\n")).to eq(1)
        expect(p.cursor).to eq([2, 0])
        expect(p.putstr("ab字\nx")).to eq(6)
        expect(p.cursor).to eq([3, 1])
        expect(p.putstr("wxyz\nq", y: 4, x: 0)).to eq(6) # sull'ultima riga: un solo scroll
        expect(p.cursor).to eq([4, 1])
        expect(lines.call(5)).to eq(%w[efgh ab字 x wxyz q])
        p.putstr("1234", y: 4, x: 0)
        expect(p.putstr("\n", y: 4)).to eq(1) # con y: e il cursore a fine riga
        expect(p.cursor).to eq([4, 0])
        expect(lines.call(4)).to eq(%w[ab字 x wxyz 1234])
      end
    end

    it 'contents e at non espongono la cella "\n" che notcurses lascia dopo una riga vuota' do
      with_parent(rows: 3, cols: 5) do |p|
        p.scrolling = true
        expect(p.putstr("a\n\nb", y: 0, x: 0)).to eq(4)
        expect(p.contents).to eq("ab")
        expect(p.at(y: 1, x: 0)).to be_empty
        expect(p.at(y: 1, x: 0)).to eq(Notcurses::Cell.new(egc: ""))
        nc.render
        expect(nc.at(4, 4)).to be_empty # il C la disegna come uno spazio (render.c:619)
      end
    end

    # ICH-490: ncplane_at_yx_cell copia gli EGC di più di 4 byte nell'egcpool del piano e con il pool pieno (16 MiB)
    # fallisce; contents sollevava PlaneError anche se il contenuto era intatto e at lo leggeva.
    it "contents legge gli EGC lunghi con l'egcpool pieno, come at (prima: PlaneError)" do
      with_parent(rows: 2, cols: 4) do |p|
        big = NcHelpers.big_egc("漢") # 6 MB, due righe riempiono il pool
        2.times { |y| p.putstr(big, y: y, x: 0) }
        expect(p.contents).to eq(big * 2)
        expect(p.contents).to eq([0, 1].map { |y| p.at(y: y, x: 0).egc }.join)
        expect(p.contents(y: 1, rows: 1)).to eq(big)
      end
    end

    it "putstr con autogrow allarga il piano" do
      with_parent(rows: 1, cols: 3) do |p|
        p.autogrow = true
        p.putstr("abcdef", y: 0, x: 0)
        expect(p.dim_x).to be >= 6
        expect(p.contents).to eq("abcdef")
      end
    end

    it "putstr rifiuta TAB, caratteri di controllo, U+2028 e i caratteri di larghezza zero" do
      with_parent(rows: 2, cols: 10) do |p|
        expect { p.putstr("a\tb") }.to raise_error(ArgumentError, /TAB/)
        expect { p.putstr("a\rb") }.to raise_error(ArgumentError, /controllo/)
        expect { p.putstr("a\u2028b") }.to raise_error(ArgumentError, /U\+2028/)
        expect { p.putstr("a\u200Bb") }.to raise_error(ArgumentError, /larghezza zero/)
        expect { p.putstr("1\uFE0F\u20E3") }.to raise_error(ArgumentError, /larghezza zero/)
        expect { p.putstr("a\0b") }.to raise_error(ArgumentError)
        expect { p.putstr(:a) }.to raise_error(TypeError)
        expect(p.contents).to eq("")
        expect(p.putstr("e\u0301x", y: 0, x: 0)).to eq(2)
        expect(p.at(y: 0, x: 0).egc).to eq("e\u0301")
      end
    end

    # ICH-683: notcurses scrive U+3164 e U+FFA0 (larghezza zero per wcwidth, lettere Lo per Ruby) in una cella
    # propria non contata da ncstrwidth; oggi il controllo li sceglie con le categorie Unicode di Ruby e li accetta.
    it "putstr, puttext e check_text! rifiutano U+3164 e U+FFA0 con larghezza zero (ICH-683)" do
      with_parent(rows: 3, cols: 10) do |p|
        ["a\u3164b", "a\uFFA0b"].each do |text|
          NcHelpers.occupy_row(p, 1)
          before = NcHelpers.plane_snapshot(p)
          expect { p.putstr(text, y: 1, x: 0) }.to raise_error(ArgumentError, /larghezza zero/), text.inspect
          expect(NcHelpers.plane_snapshot(p)).to eq(before), text.inspect

          NcHelpers.occupy_row(p, 1)
          before = NcHelpers.plane_snapshot(p)
          expect { p.puttext(text, y: 1) }.to raise_error(ArgumentError, /larghezza zero/), text.inspect
          expect(NcHelpers.plane_snapshot(p)).to eq(before), text.inspect

          expect { p.check_text!(text, "text") }.to raise_error(ArgumentError, /larghezza zero/), text.inspect
        end
      end
      # a fine riga il C scrive il pezzo largo zero oltre il bordo: oggi putstr scrive "abcde" e solleva PlaneError
      with_parent(rows: 2, cols: 5) do |p|
        NcHelpers.occupy_row(p, 1)
        before = NcHelpers.plane_snapshot(p)
        expect { p.putstr("abcde\u3164", y: 1, x: 0) }.to raise_error(ArgumentError, /larghezza zero/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    # ICH-683: U+00AD (Cf) e U+0897 (Mn solo da Unicode 16) si misurano con wcwidth anche su Ruby 3.1-3.4, che non
    # conoscono il segno: per le loro categorie Unicode non è un segno combinante.
    it "putstr rifiuta U+00AD U+0897 con larghezza zero su ogni versione di Ruby (ICH-683)" do
      with_parent(rows: 2, cols: 10) do |p|
        expect { p.putstr("a\u00AD\u0897b", y: 0, x: 0) }.to raise_error(ArgumentError, /larghezza zero/)
      end
    end

    # ICH-683: il C unisce U+08CA alla a; Ruby 3.1 non conosce il segno e lo stacca dalla a, ma il testo resta
    # largo 2 colonne.
    it "putstr accetta U+08CA unito alla a e scrive 2 colonne su ogni versione di Ruby (ICH-683)" do
      with_parent(rows: 2, cols: 10) do |p|
        expect(p.putstr("a\u08CAb", y: 0, x: 0)).to eq(2)
        expect(p.cursor).to eq([0, 2])
      end
    end

    # ICH-683: puttext controlla ogni riga prima di scrivere la prima.
    # la seconda riga ("c\u3164d") ha il pezzo largo zero non in testa: si rifiuta prima di scrivere la prima ("abcd")
    it "puttext rifiuta U+3164 in una riga dopo l'a capo e lascia il piano invariato (ICH-683)" do
      with_parent(rows: 4, cols: 6) do |p|
        NcHelpers.occupy_row(p, 1)
        before = NcHelpers.plane_snapshot(p)
        expect { p.puttext("abcd c\u3164d", y: 1) }.to raise_error(ArgumentError, /larghezza zero/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    # R9: gli errori di align: e y: vengono prima, il pezzo largo zero prima di «il testo occupa N righe»
    it "puttext controlla align: e y: prima dei pezzi larghi zero, e questi prima del numero di righe (ICH-683)" do
      with_parent(rows: 2, cols: 6) do |p|
        NcHelpers.occupy_row(p, 0)
        before = NcHelpers.plane_snapshot(p)
        expect { p.puttext("a\u3164b", align: :bad) }.to raise_error(ArgumentError, /align/)
        expect { p.puttext("a\u3164b", y: 7) }.to raise_error(ArgumentError, /\by\b/)
        expect { p.puttext("abcd abcd abcd c\u3164d", y: 0) }.to raise_error(ArgumentError, /larghezza zero/)
        expect { p.puttext("abcd abcd abcd", y: 0) }.to raise_error(Notcurses::PlaneError, /occupa 3 righe/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    # un glifo più largo del piano in una riga dopo non nasconde il pezzo largo zero di quella prima
    it "puttext rifiuta il pezzo largo zero anche con un glifo più largo del piano in un'altra riga (ICH-683)" do
      with_parent(rows: 2, cols: 1) do |p|
        NcHelpers.occupy_cell(p)
        before = NcHelpers.plane_snapshot(p)
        ["\u3164\n漢", "\u200B\n漢"].each do |text|
          expect { p.puttext(text, y: 0) }.to raise_error(ArgumentError, /larghezza zero/), text.inspect
          expect(NcHelpers.plane_snapshot(p)).to eq(before), text.inspect
        end
        expect { p.puttext("漢", y: 0) }.to raise_error(Notcurses::PlaneError, /più largo del piano \(1 colonne\)/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    # ICH-683, review mirata della PR #102: la misura dei pezzi larghi zero passa a nccell_load un EGC da 16 MiB + 1
    # byte, che non entra nell'egcpool; con il pool vuoto egcpool_stash legge pool->pool NULL (egcpool.c:50-66) e il
    # processo termina con SIGSEGV. In un processo figlio, con il timeout (regola 11).
    it "la misura dei pezzi larghi zero rifiuta con ArgumentError un EGC che non entra nell'egcpool, senza crash (ICH-683)" do
      script = <<~'RUBY'
        require 'notcurses'
        Process.setrlimit(:CORE, 0) # un crash non lascia un core dump
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                drain_input: true) do |nc|
          p = nc.stdplane.create_child(rows: 2, cols: 1, y: 0, x: 0)
          # come NcHelpers.occupy_cell e NcHelpers.plane_snapshot, che il figlio non carica (usano RSpec)
          p.putstr("X", y: 0, x: 0)
          p.channels = Notcurses::Channels.rgb(255, 0, 0, 0, 0, 0)
          p.styles = :bold
          p.move_cursor(0, 0)
          snap = lambda do
            cells = (0..1).map { |y| p.at(y: y, x: 0).then { |c| [c.egc, c.styles, c.channels.value, c.width] } }
            [cells, p.cursor, p.styles, p.channels.value]
          end
          before = snap.call
          big = "a" + "\u0301" * 8_388_608 # 16 MiB + 1 byte, un solo EGC largo 1
          # 16 MiB con segni di 3 byte: il limite del C cade a metà di un carattere
          big3 = "e" + "\u20D0" * 5_592_405
          # review mirata: il C chiude da solo il primo pezzo al variation selector, proprio dove cade il taglio
          # (16.777.214 byte, poi "\u0E33"); e un pezzo di 16.777.215 byte a fine testo entra nell'egcpool
          natural = "a" + "\u0301" * 8_388_605 + "\uFE0F" + "\u0E33"
          border = "a" + "\u0301" * 8_388_607
          # il variation selector U+E0100 (4 byte) chiude un pezzo di 16.777.215 byte, esattamente la finestra,
          # seguito da un altro pezzo: la sonda lo ammette (prima di dd1e704 era rifiutato)
          exact = "a" + "\u0301" * 8_388_605 + "\u{E0100}" + "\u0E33"
          { "puttext" => -> { p.puttext("漢\n" + big, y: 0) },
            "puttext riga valida" => -> { p.puttext("Y\n" + big, y: 0) },
            "putstr" => -> { p.putstr(big3, y: 0, x: 0) },
            "check_text" => -> { p.check_text!(big, "t") },
            "confine naturale" => -> { p.check_text!(natural, "t") },
            "bordo" => -> { p.check_text!(border, "t") },
            "confine esatto" => -> { p.check_text!(exact, "t") } }.each do |name, call|
            begin
              call.call
              puts "#{name}: accettato"
            rescue ArgumentError => e
              puts "#{name}: ArgumentError #{e.message[/egcpool[^(]*/]}"
            end
            puts "#{name}: piano #{(snap.call == before) ? "invariato" : "cambiato"}"
          end
        end
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 120)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("puttext: ArgumentError egcpool", "puttext riga valida: ArgumentError egcpool")
      expect(out).to include("putstr: ArgumentError egcpool", "check_text: ArgumentError egcpool")
      expect(out).to include("confine naturale: accettato", "bordo: accettato", "confine esatto: accettato")
      expect(out.scan("piano invariato").size).to eq(7), out
    end

    # ICH-683, review mirata della PR #102: la finestra di nc_pieces con un limite piccolo, nello stesso processo
    # (la spec sopra gira in un processo figlio, che la coverage non conta). Il C vede al più MAX_EGC_BYTES byte, e
    # nessun pezzo arriva all'egcpool oltre quel limite: la spec non può terminare il processo.
    it "nc_pieces rifiuta solo i pezzi più lunghi della finestra, anche con il taglio a metà carattere (ICH-683)" do
      with_parent(rows: 2, cols: 4) do |p|
        stub_const("Notcurses::Util::MAX_EGC_BYTES", 8)
        # 11 byte in un solo pezzo; con U+20D0 (3 byte) il limite di 8 cade a metà di un carattere
        ["a" + "\u0301" * 5, "e" + "\u20D0" * 3].each do |text|
          expect { p.check_text!(text, "t") }.to raise_error(ArgumentError, /egcpool di notcurses \(16 MiB\)/)
        end
        # il C chiude da solo il pezzo al variation selector, a 8 byte: poi "\u0E33" è un pezzo nuovo
        expect(p.check_text!("a" + "\u0301" * 2 + "\uFE0F" + "\u0E33", "t")).to be_a(String)
        # dopo uno ZWJ il C unisce al pezzo ogni carattere (egcpool.h:130-132), anche le "b". La scrittura passa al C
        # lo ZWJ e le "b" in segmenti diversi, quindi la spec chiama nc_pieces: lo ZWJ arriva in mezzo a un pezzo
        # lungo solo se Ruby conosce un carattere che libunistring non conosce (per esempio U+0897 su Ruby 4.0)
        expect { p.send(:nc_pieces, p.to_ptr, "a\u200D\u0301\u0301" + "bb") { nil } }
          .to raise_error(ArgumentError, /egcpool/)
        # senza ZWJ il C confronta il carattere a cut con il primo del pezzo: "b" dopo "a" apre un pezzo nuovo
        pieces = []
        p.send(:nc_pieces, p.to_ptr, "a\u0301\u0301\u20D0" + "b") { |piece, _| pieces << piece.bytesize }
        expect(pieces).to eq([8, 1])
        # 8 byte a fine testo: il C li vede tutti
        expect(p.check_text!("a\u0301\u0302\u20D0", "t")).to be_a(String)
      end
    end

    # ICH-683, review mirata della PR #102: con l'egcpool del piano pieno il pezzo si carica sul piano temporaneo
    # (spare_plane), mentre la sonda di piece_ends_at? riparte dal piano originale: la segmentazione non dipende dal
    # pool. Una finestra di circa 6 MB (sotto il limite vero) obbliga il pezzo da 6 MB a passare dal piano temporaneo.
    it "nc_pieces giudica la fine di un pezzo caricato sul piano temporaneo, con il pool pieno (ICH-683)" do
      with_parent(rows: 2, cols: 4) do |p|
        NcHelpers.fill_egcpool(p)
        before = NcHelpers.plane_snapshot(p)
        text = "a" + "\u0301" * 3_000_000 + "\uFE0F" + "\u0E33" # primo pezzo C: 6.000.004 byte, chiuso da U+FE0F
        stub_const("Notcurses::Util::MAX_EGC_BYTES", 6_000_004)
        expect(p.check_text!(text, "t")).to be_a(String)
        # con un byte in meno il taglio arretra prima di U+FE0F, e il C unirebbe U+FE0F al pezzo
        stub_const("Notcurses::Util::MAX_EGC_BYTES", 6_000_003)
        expect { p.check_text!(text, "t") }.to raise_error(ArgumentError, /egcpool/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    # ICH-683: il candidato largo zero in coda a un segmento lungo si misura sul segmento intero.
    it "putstr rifiuta U+3164 in coda a 50 caratteri con larghezza zero e lascia il piano invariato (ICH-683)" do
      with_parent(rows: 1, cols: 80) do |p|
        NcHelpers.occupy_row(p, 0, cursor: [0, 0])
        before = NcHelpers.plane_snapshot(p)
        expect { p.putstr("a" * 50 + "\u3164") }.to raise_error(ArgumentError, /larghezza zero/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    # ICH-683: un EGC largo zero solleva ArgumentError, non il PlaneError del rifiuto di ncplane_putegc_yx.
    it "putegc rifiuta U+3164 con larghezza zero e lascia il piano invariato (ICH-683)" do
      with_parent(rows: 2, cols: 5) do |p|
        NcHelpers.occupy_row(p, 1)
        before = NcHelpers.plane_snapshot(p)
        expect { p.putegc("\u3164", y: 1, x: 0) }.to raise_error(ArgumentError, /larghezza zero/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    # ICH-683: nel locale C notcurses non accetta U+0301; check_text! lo rifiuta con ArgumentError.
    it "check_text! in locale C rifiuta un accento combinante con ArgumentError (ICH-683)" do
      script = <<~'RUBY'
        require 'notcurses'
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                drain_input: true) do |nc|
          begin
            nc.stdplane.check_text!("e\u0301", "t")
            puts "accettato"
          rescue ArgumentError
            puts "rifiutato"
          end
        end
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 30,
        env: {"TERM" => "xterm-256color", "LC_ALL" => "C", "LANG" => "C"})
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("rifiutato")
    end

    # ICH-533: il controllo dei caratteri di larghezza zero carica l'EGC nell'egcpool (nccell_load) e con il pool pieno
    # sollevava ArgumentError ("notcurses non accetta"), come per un testo non valido; senza segni combinanti il C
    # falliva con un messaggio che non nominava il pool (putegc: CellError "divide").
    it "putstr, putegc e puttext con un EGC che non entra nell'egcpool sollevano PlaneError (prima: ArgumentError)" do
      with_parent(rows: 3, cols: 8) do |p|
        NcHelpers.fill_egcpool(p) # 12 MB nel pool
        before = p.contents
        # 6 MB ciascuno: con segni combinanti (Mn) e con soli segni di spaziatura (Mc, nessun candidato)
        {combinanti: NcHelpers.big_egc("c"), spaziatura: "क#{"ि" * 2_000_000}"}.each do |kind, egc|
          {putstr: ->(t) { p.putstr(t, y: 2, x: 0) }, putegc: ->(t) { p.putegc(t, y: 2, x: 0) },
           puttext: ->(t) { p.puttext(t, y: 2) }}.each do |name, write|
            error = begin
              write.call(egc)
              nil
            rescue => e
              e
            end
            expect(error).to be_a(Notcurses::PlaneError), "#{name}, #{kind}: #{error.class} #{error&.message.to_s[0, 80]}"
            expect(error.message).to match(/egcpool/)
            expect(error.message.bytesize).to be < 200 # prima: tutto l'EGC nel messaggio
          end
        end
        expect(p.contents).to eq(before)
        expect { p.putstr("a\u200Bb", y: 2, x: 0) }.to raise_error(ArgumentError, /larghezza zero/)
        expect(p.putstr("ok\u0301", y: 2, x: 0)).to eq(2)
      end
    end

    # Review mirata di ICH-533: con l'egcpool pieno ncplane_put svuota il glifo di arrivo e gli dà i colori del piano
    # prima di fallire (notcurses.c:1914-1953); il wrapper lo rimette, con il cursore, così il piano non cambia.
    it "una scrittura che non entra nell'egcpool lascia com'erano il glifo di arrivo e il cursore, anche largo" do
      with_parent(rows: 3, cols: 8) do |p|
        NcHelpers.fill_egcpool(p)
        NcHelpers.occupy_row(p, 2)
        big = NcHelpers.big_egc("c")
        {putstr: -> { p.putstr(big, y: 2, x: 0) }, putegc: -> { p.putegc(big, y: 2, x: 0) },
         puttext: -> { p.puttext(big, y: 2) }, largo: -> { p.putstr(big, y: 2, x: 2) },
         meta_destra: -> { p.putstr(big, y: 2, x: 3) }, cursore: -> { p.putstr(big) }}
          .each do |name, write|
          p.move_cursor(*((name == :cursore) ? [2, 0] : [0, 1]))
          before = NcHelpers.plane_snapshot(p)
          expect { write.call }.to raise_error(Notcurses::PlaneError, /egcpool/), name.to_s
          expect(NcHelpers.plane_snapshot(p)).to eq(before), name.to_s
        end
      end
    end

    # ICH-591: il ripristino del glifo di arrivo caricava il glifo in una nccell e poi lo scriveva, due copie nel pool;
    # con il pool quasi pieno non entravano, e il glifo vecchio spariva.
    it "con l'egcpool quasi pieno una scrittura che non entra rimette il glifo di arrivo lungo (prima: lo perdeva)" do
      mid = ->(c) { "#{c}#{"\u{1D167}" * 750_000}" } # 3 MB: con due EGC da 6 MB il pool arriva a circa 15 MB
      {stretto: [mid.call("m"), 7], largo: [mid.call("漢"), 5]}.each do |kind, (glyph, x)|
        with_parent(rows: 3, cols: 8) do |p|
          p.channels = Notcurses::Channels.rgb(0, 255, 0, 0, 0, 255)
          p.styles = :italic
          p.putstr(glyph, y: 0, x: x)
          NcHelpers.occupy_row(p, 0)
          NcHelpers.fill_egcpool(p, ys: [1, 2])
          big = NcHelpers.big_egc("z")
          writes = {putstr: -> { p.putstr(big, y: 0, x: x) }, putegc: -> { p.putegc(big, y: 0, x: x) }}
          if kind == :stretto
            writes[:puttext] = -> { p.puttext(big, y: 0, align: :right) }
          else
            writes[:meta_destra] = -> { p.putstr(big, y: 0, x: x + 1) }
          end
          writes.each do |name, write|
            p.move_cursor(0, 1)
            before = NcHelpers.plane_snapshot(p)
            expect { write.call }.to raise_error(Notcurses::PlaneError, /egcpool/), "#{kind} #{name}"
            expect(NcHelpers.plane_snapshot(p)).to eq(before), "#{kind} #{name}"
          end
        end
      end
    end

    # Review di ICH-591: pool_blit_direct scrive la larghezza nella cella prima di egcpool_stash (internal.h:1459);
    # dopo una scrittura larga fallita la cella sembrava una metà destra, e il ripristino svuotava la cella a sinistra.
    it "una scrittura larga che non entra nell'egcpool lascia com'era la cella a sinistra (prima: la svuotava)" do
      with_parent(rows: 4, cols: 8) do |p|
        NcHelpers.fill_egcpool(p, ys: [2, 3])
        p.putstr(NcHelpers.big_egc("c")[0, 1 + 750_000], y: 3, x: 5) # 3 MB: il pool arriva a circa 15 MB
        p.putstr("AB", y: 0, x: 2)
        p.putstr("Z", y: 0, x: 7)
        p.putstr("k", y: 1, x: 0)
        wide = NcHelpers.big_egc("漢")
        {putstr: -> { p.putstr(wide, y: 0, x: 3) }, putegc: -> { p.putegc(wide, y: 0, x: 3) },
         colonna_0: -> { p.putstr(wide, y: 1, x: 0) }}.each do |name, write|
          p.move_cursor(0, 1)
          before = NcHelpers.plane_snapshot(p)
          expect { write.call }.to raise_error(Notcurses::PlaneError, /egcpool/), name.to_s
          expect(NcHelpers.plane_snapshot(p)).to eq(before), name.to_s
        end
      end
    end

    it "una scrittura larga che non entra nell'egcpool nella cella (0, 0) non scrive fuori dal piano (prima: abort)" do
      skip "serve libc_malloc_debug di glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
      script = <<~'RUBY'
        require 'notcurses'
        Process.setrlimit(:CORE, 0)
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true, drain_input: true) do |nc|
          pl = nc.stdplane.create_child(rows: 4, cols: 8)
          big = ->(c, n) { c + ([0x1D167].pack('U') * n) }
          pl.putstr(big.('a', 1_500_000), y: 2, x: 0)
          pl.putstr(big.('b', 1_500_000), y: 3, x: 0)
          pl.putstr(big.('c', 750_000), y: 3, x: 5)
          pl.putstr('k', y: 0, x: 0)
          begin
            pl.putstr(big.('漢', 1_500_000), y: 0, x: 0)
          rescue Notcurses::PlaneError
            nil
          end
          puts "#{pl.contents(y: 0, rows: 1)} #{pl.at(y: 2, x: 0).egc.bytesize}"
        end
      RUBY
      expect(NcHelpers.heap_check(script)).to eq([0, "k 6000001\n"])
    end

    # Review di ICH-591: ncplane_at_yx dà per una cella vuota l'EGC e gli stili della base (notcurses.c:255-264), e il
    # ripristino scriveva nella cella una copia della base.
    it "una scrittura che non entra nell'egcpool lascia vuota una cella vuota con una base (prima: una copia della base)" do
      with_parent(rows: 3, cols: 8) do |p|
        NcHelpers.fill_egcpool(p, ys: [1, 2])
        p.set_base(egc: ".", channels: Notcurses::Channels.rgb(0, 0, 255, 0, 0, 0))
        before = p.contents
        expect { p.putstr(NcHelpers.big_egc("z"), y: 0, x: 3) }.to raise_error(Notcurses::PlaneError, /egcpool/)
        expect(p.contents).to eq(before)
        p.set_base(egc: "#")
        expect(p.at(y: 0, x: 3).egc).to eq("#")
      end
    end

    # Review di ICH-533: il C rilascia l'EGC della cella che sovrascrive prima di copiare il nuovo, quindi un EGC lungo
    # su una cella con un EGC lungo entra anche con il pool pieno; il controllo prima della scrittura lo rifiutava.
    it "putstr, putegc e puttext su una cella con un EGC lungo scrivono anche con l'egcpool pieno (prima: PlaneError)" do
      {combinanti: NcHelpers.method(:big_egc), spaziatura: ->(c) { "#{c}#{"ि" * 2_000_000}" }}
        .each do |kind, big|
        with_parent(rows: 2, cols: 8) do |p|
          p.putstr(big.call("a"), y: 0, x: 0)
          p.putstr(big.call("b"), y: 1, x: 0)
          expect(p.putstr(big.call("c"), y: 0, x: 0)).to eq(1), kind.to_s
          expect(p.putegc(big.call("d"), y: 1, x: 0)).to eq(1), kind.to_s
          expect(p.puttext(big.call("e"), y: 0)).to eq(1), kind.to_s
          expect([p.at(y: 0, x: 0).egc, p.at(y: 1, x: 0).egc]).to eq([big.call("e"), big.call("d")]), kind.to_s
        end
      end
    end

    # Review di ICH-533: il controllo prova un EGC alla volta; con più EGC lunghi nello stesso testo il C si ferma al
    # primo che non entra, e il messaggio non nominava il pool.
    it "con più EGC lunghi che insieme non entrano nell'egcpool il messaggio nomina il pool e l'EGC" do
      big = NcHelpers.method(:big_egc)
      with_parent(rows: 2, cols: 8) do |p|
        label = Regexp.escape("#{"c\u{1D167}\u{1D167}".inspect}... (6000001 byte)")
        expect { p.putstr(%w[a b c].map(&big).join(" "), y: 0, x: 0) }
          .to raise_error(Notcurses::PlaneError, /scritto 4 colonne su 5: l'egcpool .*#{label}/)
        expect([0, 2].map { |x| p.at(y: 0, x: x).egc }).to eq([big.call("a"), big.call("b")]) # il C scrive quelli che entrano
        expect { p.puttext(big.call("d"), y: 1) }.to raise_error(Notcurses::PlaneError, /egcpool/)
      end
    end

    it "un EGC che notcurses rifiuta con spazio nel pool solleva ancora ArgumentError" do
      with_parent(rows: 1, cols: 4) do |p|
        allow(Notcurses::FFI).to receive(:nccell_load_ptr).and_return(-1)
        expect { p.putstr("e\u0301", y: 0, x: 0) }.to raise_error(ArgumentError, /non accetta/)
        expect(p.contents).to eq("")
      end
    end

    it "una String non convertibile in UTF-8 è ArgumentError, anche in una codifica senza convertitore" do
      with_parent(rows: 1, cols: 10) do |p|
        expect { p.putstr("\x80".dup.force_encoding(Encoding::Shift_JIS)) }.to raise_error(ArgumentError, /UTF-8/)
        expect { p.create_child(rows: 1, cols: 1, name: "abc".dup.force_encoding("UTF-7")) }
          .to raise_error(ArgumentError, /UTF-8/)
        expect(p.putstr("ü".encode(Encoding::ISO_8859_1), y: 0, x: 0)).to eq(1)
        expect(p.at(y: 0, x: 0).egc).to eq("ü")
      end
    end

    it "putstr non unisce il testo dopo una sequenza ZWJ (bug di 3.0.18)" do
      with_parent(rows: 1, cols: 10) do |p|
        astronaut = "\u{1F469}\u200D\u{1F680}"
        expect(p.putstr("x#{astronaut}z", y: 0, x: 0)).to eq(4)
        expect([p.at(y: 0, x: 0).egc, p.at(y: 0, x: 1).egc, p.at(y: 0, x: 3).egc]).to eq(["x", astronaut, "z"])
      end
    end

    it "putstr rifiuta un carattere largo che non entra" do
      with_parent(rows: 2, cols: 4) do |p|
        p.scrolling = true
        expect { p.putstr("漢", y: 0, x: 3) }.to raise_error(Notcurses::PlaneError)
      end
      with_parent(rows: 2, cols: 1) do |p|
        p.scrolling = true
        expect { p.putstr("a漢") }.to raise_error(Notcurses::PlaneError)
      end
    end

    # ICH-227: i pezzi e le larghezze del testo si calcolano prima della scrittura (text_plan), per le colonne di quel
    # momento. Lo stdplane che scorre può scendere a 1 colonna dopo, nel render di un a capo: la scrittura controlla
    # di nuovo.
    it "la scrittura rifiuta un carattere largo anche se il piano scende a 1 colonna dopo i controlli del testo" do
      with_parent(rows: 2, cols: 1) do |p|
        p.scrolling = true
        NcHelpers.occupy_cell(p)
        before = NcHelpers.plane_snapshot(p)
        plan = p.send(:text_plan, "a漢", nil, nil, 4)
        state = described_class.const_get(:WriteState).new(p.to_ptr)
        expect { p.send(:write_text!, p.to_ptr, "a漢", plan, state, y: nil, x: nil, align: nil, stained: false) }
          .to raise_error(Notcurses::PlaneError, /piano largo 1/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    it "putstr con stained: prende stile e colori delle celle sostituite" do
      with_parent(rows: 2, cols: 5) do |p|
        p.set_fg_rgb24(0x112233)
        p.putstr("abc", y: 0, x: 0)
        p.set_fg_rgb24(0x445566)
        expect(p.putstr("XY", y: 0, x: 0, stained: true)).to eq(2)
        expect(p.at(y: 0, x: 0).egc).to eq("X")
        expect(p.at(y: 0, x: 0).channels.fg_rgb24).to eq(0x112233)
        expect(p.fg_rgb24).to eq(0x445566)
        expect { p.putstr("123456", y: 1, x: 0, stained: true) }.to raise_error(Notcurses::PlaneError)
        p.scrolling = true
        expect { p.putstr("a\nb", y: 1, x: 0, stained: true) }.to raise_error(ArgumentError)
      end
    end

    it "printf formatta con Kernel#format" do
      with_parent(rows: 1, cols: 10) do |p|
        expect(p.printf("%03d|%s", 7, "z", y: 0, x: 0)).to eq(5)
        expect(p.contents).to eq("007|z")
        expect { p.printf("%d", "x") }.to raise_error(ArgumentError)
      end
    end

    it "putegc scrive un solo grapheme cluster" do
      with_parent(rows: 1, cols: 10) do |p|
        expect(p.putegc("漢", y: 0, x: 0)).to eq(2)
        expect(p.putegc(0x41)).to eq(1)
        expect(p.cursor).to eq([0, 3])
        expect(p.contents).to eq("漢A")
        expect { p.putegc("") }.to raise_error(ArgumentError)
        expect { p.putegc("ab") }.to raise_error(ArgumentError)
        expect { p.putegc("\u{1F1EE}\u{1F1F9}") }.to raise_error(Notcurses::CellError)
        expect { p.putegc("漢", y: 0, x: 9) }.to raise_error(Notcurses::PlaneError)
        expect { p.putegc(0xD800) }.to raise_error(RangeError)
      end
    end

    # ICH-586: notcurses conta un indicatore regionale da solo largo 1 colonna (wcwidth), Ghostty 1.4 e Kitty 0.51
    # lo disegnano largo 2: il testo dopo si sposta e le scritture successive lasciano residui sullo schermo. Una
    # bandiera (due indicatori) è larga 2 per notcurses e per i due terminali.
    it "le scritture rifiutano un indicatore regionale da solo e accettano la bandiera" do
      with_parent(rows: 2, cols: 10) do |p|
        lone = "\u{1F1EE}"
        flag = "\u{1F1EE}\u{1F1F9}"
        lone_error = [ArgumentError, /indicatore regionale da solo/]
        {
          putstr: -> { p.putstr("A#{lone}B", y: 0, x: 0) },
          putstr_dopo_bandiera: -> { p.putstr("#{flag}#{lone}", y: 0, x: 0) },
          putegc: -> { p.putegc(lone, y: 0, x: 0) },
          puttext: -> { p.puttext("A #{lone}", y: 0) },
          printf: -> { p.printf("%s", lone, y: 0, x: 0) },
          putc: -> { p.putc(Notcurses::Cell.new(egc: lone), y: 0, x: 0) },
          set_base: -> { p.set_base(egc: lone) },
          gradient: -> { p.gradient(lone, 0, 0, 0, 0, rows: 1, cols: 2) }
        }.each do |name, write|
          expect { write.call }.to raise_error(*lone_error), name.to_s
        end
        expect([p.contents, p.base.egc]).to eq(["", ""])
        expect(p.putstr("A#{flag}B", y: 0, x: 0)).to eq(4)
        expect(p.contents).to eq("A#{flag}B")
      end
    end

    it "putc scrive una Cell con il suo stile e i suoi colori" do
      with_parent(rows: 1, cols: 10) do |p|
        cell = Notcurses::Cell.new(egc: "★", styles: :bold, channels: red)
        expect(p.putc(cell, y: 0, x: 0)).to eq(1)
        expect(p.at(y: 0, x: 0)).to eq(cell)
        expect(p.putc(Notcurses::Cell.new(egc: ""))).to eq(1)
        expect { p.putc("a") }.to raise_error(TypeError)
      end
    end

    it "puttext va a capo sulle parole e allinea le righe" do
      with_parent(rows: 4, cols: 10) do |p|
        expect(p.puttext("uno due tre quattro cinque", y: 0)).to eq(23)
        expect((0..3).map { |y| p.contents(y: y, rows: 1) }).to eq(["uno due", "tre", "quattro", "cinque"])
        p.erase
        p.puttext("ab\n\ncd", y: 0, align: :right)
        expect([p.at(y: 0, x: 9).egc, p.at(y: 2, x: 9).egc]).to eq(%w[b d])
        expect(p.contents(y: 1, rows: 1)).to eq("")
      end
    end

    it "puttext spezza le parole più larghe del piano" do
      with_parent(rows: 3, cols: 4) do |p|
        expect(p.puttext("abcdefghij")).to eq(10)
        expect((0..2).map { |y| p.contents(y: y, rows: 1) }).to eq(%w[abcd efgh ij])
      end
    end

    it "puttext misura le sequenze ZWJ come putstr: le parole lunghe vanno a capo" do
      astro = [0x1F469, 0x200D, 0x1F680].pack("U*") # astronauta: un grapheme, 2 colonne
      rows = ->(p) { (0...p.dim_y).map { |y| p.contents(y: y, rows: 1) } }
      with_parent(rows: 3, cols: 4) do |p|
        expect(p.puttext("#{astro}abc", y: 0)).to eq(5)
        expect(rows.call(p)).to eq(["#{astro}ab", "c", ""])
      end
      with_parent(rows: 3, cols: 6) do |p|
        p.puttext("#{astro}ab cd", y: 0)
        expect(rows.call(p)).to eq(["#{astro}ab", "cd", ""])
      end
      with_parent(rows: 3, cols: 4) do |p|
        expect(p.puttext("abcd #{astro}abc", y: 0)).to eq(9)
        expect(rows.call(p)).to eq(["abcd", "#{astro}ab", "c"])
      end
      with_parent(rows: 2, cols: 4) do |p|
        expect { p.puttext("abcd #{astro}abc", y: 0) }.to raise_error(Notcurses::PlaneError)
        expect(rows.call(p)).to eq(["", ""])
      end
    end

    it "puttext rifiuta, senza scrivere, un testo che non entra; sui piani che scorrono scorre" do
      with_parent(rows: 2, cols: 5) do |p|
        expect { p.puttext("uno due tre quattro") }.to raise_error(Notcurses::PlaneError)
        expect(p.contents).to eq("")
        p.scrolling = true
        expect(p.puttext("uno due tre quattro", y: 0)).to eq(16)
        expect(p.contents).to eq("quattro")
        expect { p.puttext("a", align: :top) }.to raise_error(ArgumentError)
      end
    end

    # Review di ICH-594: wrap_lines toglie lo spazio dove va a capo, e un segno combinante o uno ZWJ che nel testo
    # si legava a quello spazio apre la riga da solo.
    it "puttext rifiuta un carattere di larghezza zero che il ritorno a capo stacca dallo spazio" do
      scrolls = [false, true]
      {"a \u0301b" => 2, "abc \u200Dx" => 3, "ab \u0301\u0301c" => 2}.each do |text, cols|
        scrolls.each do |scroll|
          with_parent(rows: 4, cols: cols) do |p|
            p.scrolling = scroll
            NcHelpers.occupy_cell(p)
            before = NcHelpers.plane_snapshot(p)
            expect { p.puttext(text, y: 0) }.to raise_error(ArgumentError, /larghezza zero/), "#{text.dump}, scrolling #{scroll}"
            # i controlli di ogni riga girano prima della prima scrittura (ICH-227): neanche la riga 0 cambia
            expect(NcHelpers.plane_snapshot(p)).to eq(before), "#{text.dump}, scrolling #{scroll}"
          end
        end
      end
    end

    # Review della PR #60, finding 2. wrap_lines misura la parola intera e la scrittura i suoi pezzi (text_plan):
    # per pochi testi Unicode le due misure non coincidono. Qui la seconda riga misura 5 colonne per wrap_lines e 7
    # per la scrittura, su un piano di 6: il rifiuto arriva prima della riga 0, non dopo.
    it "puttext rifiuta, senza scrivere, una riga che per la scrittura è più larga del piano" do
      text = "Q\n\u{1F3FD}\u{600}\u{1F1EE}\u{1F1F9}\u{1100}\u{2000}\u{A0}"
      [false, true].each do |scroll|
        with_parent(rows: 4, cols: 6) do |p|
          p.scrolling = scroll
          NcHelpers.occupy_row(p, 0, cursor: [0, 0])
          before = NcHelpers.plane_snapshot(p)
          expect { p.puttext(text, y: 0) }.to raise_error(Notcurses::PlaneError, /più largo del piano/), "scrolling #{scroll}"
          expect(NcHelpers.plane_snapshot(p)).to eq(before), "scrolling #{scroll}"
        end
      end
    end

    # Review mirata della PR #60, finding N2 (scelta dell'utente del 2026-12-05): la larghezza che il piano ha alla
    # chiamata è il vincolo. puttext manda a capo il testo per quella larghezza e rifiuta la riga più larga anche se
    # un callback di resize allargherebbe il piano durante la scrittura: il callback non parte. Su master il
    # callback portava il piano a 8 colonne e la riga entrava.
    it "puttext rifiuta la riga più larga del piano anche se un callback di resize lo allargherebbe" do
      text = "Q\n\u{1F3FD}\u{600}\u{1F1EE}\u{1F1F9}\u{1100}\u{2000}\u{A0}"
      with_parent(rows: 1, cols: 6) do |p|
        p.scrolling = true
        p.autogrow = true
        calls = 0
        widen = lambda { |_plane|
          calls += 1
          p.resize(2, 8) if calls == 1
        }
        p.create_child(rows: 1, cols: 1, resize: widen) do
          NcHelpers.occupy_row(p, 0, cursor: [0, 0])
          before = NcHelpers.plane_snapshot(p)
          expect { p.puttext(text, y: 0) }.to raise_error(Notcurses::PlaneError, /più largo del piano \(6\)/)
          expect([NcHelpers.plane_snapshot(p), calls]).to eq([before, 0])
        end
      end
    end
  end

  describe "stile e colori" do
    it "styles, styles=, on_styles e off_styles" do
      with_parent do |p|
        p.styles = %i[bold italic]
        expect(p.styles).to contain_exactly(:bold, :italic)
        expect(p.off_styles(:bold).on_styles(:underline, :struck)).to equal(p)
        expect(p.styles).to contain_exactly(:italic, :underline, :struck)
        p.styles = 0
        expect(p.styles).to eq([])
        expect { p.styles = :blink }.to raise_error(ArgumentError)
      end
    end

    it "channels, fchannel e bchannel, con i bit di servizio azzerati" do
      with_parent do |p|
        chans = Notcurses::Channels.rgb(1, 2, 3, 4, 5, 6)
        p.channels = chans
        expect(p.channels).to eq(chans)
        p.fchannel = Notcurses::Channel.rgb(9, 9, 9)
        expect(p.fchannel).to eq(Notcurses::Channel.rgb(9, 9, 9))
        p.bchannel = 0xC7123456
        expect(p.bchannel.value).to eq(0x40123456)
        expect { p.bchannel = Notcurses::Channel.rgb(1, 1, 1).with_alpha(:highcontrast) }.to raise_error(ArgumentError)
        expect { p.channels = Notcurses::Channels.new.with_bg_alpha(:transparent).value | 0x3000_0000 }
          .to raise_error(ArgumentError)
      end
    end

    it "setter RGB, palette, alpha e default restituiscono self" do
      with_parent do |p|
        expect(p.set_fg_rgb(1, 2, 3).set_bg_rgb24(0x0a0b0c)).to equal(p)
        expect(p.fg_rgb).to eq([1, 2, 3])
        expect(p.bg_rgb24).to eq(0x0a0b0c)
        expect(p.bg_rgb).to eq([10, 11, 12])
        expect(p.set_fg_rgb_clipped(-5, 300, 128).fg_rgb).to eq([0, 255, 128])
        expect(p.set_bg_rgb_clipped(1, 1, 1).bg_rgb).to eq([1, 1, 1])
        expect(p.set_bg_rgb(2, 2, 2).bg_rgb).to eq([2, 2, 2])
        expect(p.set_fg_rgb24(0x123456).fg_rgb24).to eq(0x123456)
        expect { p.set_fg_rgb(256, 0, 0) }.to raise_error(ArgumentError)
        expect { p.set_fg_rgb_clipped(2**31, 0, 0) }.to raise_error(ArgumentError)
        expect { p.set_bg_rgb24(0x1000000) }.to raise_error(ArgumentError)
        p.set_fg_palindex(200).set_bg_palindex(3)
        expect([p.fchannel.palindex?, p.fchannel.palindex, p.bchannel.palindex]).to eq([true, 200, 3])
        expect { p.set_fg_palindex(256) }.to raise_error(ArgumentError)
        expect(p.set_fg_alpha(:blend).fg_alpha).to eq(:blend)
        expect(p.set_bg_alpha(:transparent).bg_alpha).to eq(:transparent)
        expect { p.set_bg_alpha(:highcontrast) }.to raise_error(ArgumentError)
        expect(p.set_fg_alpha(:highcontrast).fg_alpha).to eq(:highcontrast)
        expect(p.set_fg_default.set_bg_default).to equal(p)
        expect([p.fg_default?, p.bg_default?]).to eq([true, true])
      end
    end
  end

  describe "linee, box e riempimenti" do
    let(:black) { Notcurses::Channels.rgb(0, 0, 0, 0, 0, 0) }
    let(:red) { Notcurses::Channels.rgb(250, 0, 0, 0, 0, 0) }

    it "hline disegna una linea e sposta il cursore" do
      with_parent(rows: 3, cols: 10) do |p|
        expect(p.hline("-", 10, y: 0, x: 0)).to equal(p)
        expect(p.cursor).to eq([0, 10])
        expect(p.contents(y: 0, rows: 1)).to eq("-" * 10)
        expect { p.hline("-", 11, y: 1, x: 0) }.to raise_error(ArgumentError)
        expect { p.hline("-", 0, y: 1, x: 0) }.to raise_error(ArgumentError)
        expect { p.hline("漢", 2, y: 1, x: 0) }.to raise_error(ArgumentError)
        expect { p.hline("-", 2, y: 1, x: 0, from: black) }.to raise_error(ArgumentError)
        expect { p.hline("-", 1) }.to raise_error(Notcurses::PlaneError) # cursore oltre il bordo
      end
    end

    it "hline con from: e to: sfuma i colori senza raggiungere to" do
      with_parent(rows: 1, cols: 10) do |p|
        p.hline(Notcurses::Cell.new(egc: "="), 5, y: 0, x: 0, from: black, to: red)
        expect((0..4).map { |x| p.at(y: 0, x: x).channels.fg_rgb.first }).to eq([0, 50, 100, 150, 200])
      end
    end

    it "vline disegna verso il basso e non scorre" do
      with_parent(rows: 4, cols: 3) do |p|
        p.scrolling = true
        expect(p.vline("|", 4, y: 0, x: 1).cursor).to eq([3, 2])
        expect((0..3).map { |y| p.at(y: y, x: 1).egc }).to eq(%w[| | | |])
        expect { p.vline("|", 2, y: 3, x: 0) }.to raise_error(ArgumentError)
        p.vline("!", 3, y: 0, x: 0, from: black, to: red)
        expect(p.at(y: 2, x: 0).channels.fg_rgb.first).to be > p.at(y: 0, x: 0).channels.fg_rgb.first
      end
    end

    it "box disegna un box con i set con nome, una String o 6 Cell" do
      with_parent(rows: 4, cols: 10) do |p|
        expect(p.box(3, 5, y: 0, x: 0, set: :rounded)).to equal(p)
        expect(p.contents(rows: 3, cols: 5)).to eq("╭───╮││╰───╯")
        expect(p.cursor).to eq([2, 5])
        p.erase
        p.box(2, 3, y: 0, x: 0, set: "+-+-=!")
        expect(p.contents(rows: 2, cols: 3)).to eq("+=-+=-")
        p.erase
        cells = %w[a b c d e f].map { |g| Notcurses::Cell.new(egc: g) }
        p.box(3, 3, y: 0, x: 0, set: cells, hide: :left)
        expect(p.contents(rows: 3, cols: 3)).to eq("aebfced")
      end
    end

    it "box nasconde i lati e rifiuta i box che escono o i glifi larghi" do
      with_parent(rows: 4, cols: 10) do |p|
        p.box(3, 4, y: 0, x: 0, set: :ascii, hide: %i[top])
        expect(p.contents(y: 0, rows: 1)).to eq("/\\")
        expect { p.box(5, 3, y: 0, x: 0) }.to raise_error(ArgumentError)
        expect { p.box(2, 3, y: 3, x: 0) }.to raise_error(ArgumentError)
        expect { p.box(2, 2, y: 0, x: 0, set: "漢漢漢漢漢漢") }.to raise_error(ArgumentError)
        expect { p.box(2, 2, y: 0, x: 0, set: :fancy) }.to raise_error(ArgumentError)
        expect { p.box(2, 2, y: 0, x: 0, hide: :up) }.to raise_error(ArgumentError)
        expect { p.box(2, 2, y: 0, x: 0, corners: 4) }.to raise_error(ArgumentError)
        cells = Array.new(6) { Notcurses::Cell.new(egc: "#") }
        expect { p.box(2, 2, y: 0, x: 0, set: cells, styles: :bold) }.to raise_error(ArgumentError)
      end
    end

    it "box con set: :heavy e TypeError per un set che non è Symbol, String o Array" do
      with_parent(rows: 4, cols: 10) do |p|
        p.box(3, 5, y: 0, x: 0, set: :heavy)
        expect(p.contents(rows: 3, cols: 5)).to eq("┏━━━┓┃┃┗━━━┛")
        expect { p.box(2, 2, y: 0, x: 0, set: 42) }.to raise_error(TypeError, /set deve essere/)
      end
    end

    it "perimeter disegna il bordo del piano" do
      with_parent(rows: 3, cols: 4) do |p|
        expect(p.perimeter(set: :double)).to equal(p)
        expect(p.contents).to eq("╔══╗║║╚══╝")
      end
      with_parent(rows: 1, cols: 4) do |p|
        expect { p.perimeter }.to raise_error(ArgumentError)
      end
    end

    it "polyfill riempie la regione con lo stesso EGC" do
      with_parent(rows: 4, cols: 10) do |p|
        p.box(4, 10, y: 0, x: 0)
        expect(p.polyfill("#", y: 1, x: 1)).to eq(16)
        expect(p.contents(y: 1, rows: 1)).to eq("│########│")
        expect(p.polyfill("#", y: 1, x: 1)).to eq(0)
      end
    end

    it "gradient sfuma tra gli angoli e controlla i vincoli prima di scrivere" do
      with_parent(rows: 4, cols: 10) do |p|
        blue = Notcurses::Channels.rgb(0, 0, 255, 0, 0, 0)
        expect(p.gradient("x", red, blue, red, blue)).to eq(40)
        expect(p.at(y: 0, x: 0).channels.fg_rgb).to eq([250, 0, 0])
        expect(p.at(y: 3, x: 9).channels.fg_rgb).to eq([0, 0, 255])
        p.erase
        expect { p.gradient("x", 0, red, 0, 0) }.to raise_error(ArgumentError, /default/)
        expect { p.gradient("x", red, blue, blue, red, rows: 1) }.to raise_error(ArgumentError)
        expect { p.gradient("x", red, blue, red, blue, cols: 1) }.to raise_error(ArgumentError)
        expect(p.gradient("x", red, red, blue, blue, cols: 1)).to eq(4)
        p.erase
        expect { p.gradient("x", red, blue, red, blue, rows: 1, cols: 1) }.to raise_error(ArgumentError)
        expect { p.gradient("漢", red, red, red, red) }.to raise_error(ArgumentError)
        palette = Notcurses::Channels.new.with_fg_palindex(3)
        expect { p.gradient("x", palette, palette, palette, palette) }.to raise_error(ArgumentError, /palette/)
        expect(p.contents).to eq("")
        expect(p.gradient("", red, red, red, red, y: 1, x: 2, rows: 2, cols: 3)).to eq(6)
      end
    end

    it "gradient2x1 disegna mezzi blocchi" do
      with_parent(rows: 2, cols: 4) do |p|
        a = Notcurses::Channel.rgb(255, 0, 0)
        b = Notcurses::Channel.rgb(0, 0, 255)
        expect(p.gradient2x1(a, b, a, b)).to eq(8)
        expect(p.at(y: 0, x: 0).egc).to eq("▀")
        expect { p.gradient2x1(a, b, a, b, cols: 1) }.to raise_error(ArgumentError)
      end
    end

    it "stain cambia solo i colori delle celle non vuote" do
      with_parent(rows: 2, cols: 4) do |p|
        p.putstr("ab", y: 0, x: 0)
        grey = Notcurses::Channels.rgb(9, 9, 9, 0, 0, 0)
        expect(p.stain(grey, grey, grey, grey)).to eq(8)
        expect(p.at(y: 0, x: 0).channels.fg_rgb).to eq([9, 9, 9])
        expect(p.at(y: 0, x: 0).egc).to eq("a")
        expect { p.stain(grey, grey, grey, grey, y: 2) }.to raise_error(ArgumentError)
      end
    end

    it "restyle imposta gli stili di un rettangolo" do
      with_parent(rows: 2, cols: 4) do |p|
        p.putstr("abcd", y: 0, x: 0)
        expect(p.restyle(:bold, rows: 1, cols: 2)).to eq(2)
        expect(p.at(y: 0, x: 0).styles).to eq([:bold])
        expect(p.at(y: 0, x: 2).styles).to eq([])
        expect { p.restyle(:bold, cols: 5) }.to raise_error(ArgumentError)
      end
    end

    it "merge_down fonde nel piano di destinazione; se stesso e un'altra pila sono PlaneError, come i -1 del C" do
      with_parent(rows: 4, cols: 8) do |p|
        c = p.create_child(rows: 2, cols: 4, y: 1, x: 1)
        c.putstr("ab", y: 0, x: 0)
        expect(c.merge_down(p)).to equal(c)
        expect(p.contents(y: 1, x: 1, rows: 1, cols: 4)).to eq("ab")
        expect(c.contents).to eq("ab")
        expect { c.merge_down(c) }.to raise_error(Notcurses::PlaneError, /stesso/)
        nc.create_pile(rows: 2, cols: 2) do |pile|
          expect { c.merge_down(pile) }.to raise_error(Notcurses::PlaneError, /pila/)
        end
        expect { c.merge_down(:std) }.to raise_error(TypeError)
      end
    end

    # ncplane_mergedown di 3.0.18 copia ogni EGC di più di 4 byte nell'egcpool di dst e libera il framebuffer
    # vecchio senza rilasciarli (render.c:602-603): il pool cresceva a ogni merge fino al limite di 16 MiB,
    # poi le celle restavano vuote senza errore (ICH-482).
    it "merge_down ripetuto lascia invariato dst con EGC lunghi (prima: vuoto dopo una quindicina di merge da 1 MB)" do
      with_parent(rows: 1, cols: 4) do |dst|
        src = dst.create_child(rows: 1, cols: 4)
        dst.putstr("a#{"\u{1D167}" * 250_000}b", y: 0, x: 0) # un EGC di 1 MB e una "b"
        want = dst.contents
        40.times { src.merge_down(dst) }
        got = dst.contents
        expect(got.bytesize).to eq(want.bytesize) # prima: 1 ("b")
        expect(got).to eq(want)
      end
    end

    # Durante la fusione il C tiene nel pool le copie vecchie e quelle nuove: con più di metà dei 16 MiB già usati
    # le copie nuove non entrano, le celle restano vuote e ncplane_mergedown_simple restituisce 0 (ICH-482, review).
    it "merge_down con un egcpool di dst senza spazio per le copie solleva PlaneError e lascia dst com'era (prima: EGC persi)" do
      with_parent(rows: 2, cols: 4) do |dst|
        src = dst.create_child(rows: 2, cols: 4)
        big = NcHelpers.big_egc("a") # 6 MB
        2.times { |y| dst.putstr(big, y: y, x: 0) }
        expect { src.merge_down(dst) }.to raise_error(Notcurses::PlaneError, /egcpool/)
        expect(Array.new(2) { |y| dst.at(y: y, x: 0).egc.bytesize }).to eq([big.bytesize] * 2) # prima: [0, 0]
        dst.putstr("xy", y: 0, x: 1)
        expect(dst.at(y: 0, x: 0).egc.bytesize).to eq(big.bytesize)
      end
    end

    # postpaint_cell (render.c:471-485) azzera il gcluster della cella dopo una metà sinistra e lascia la sua
    # larghezza: dopo una metà sinistra orfana seguita da un glifo quella cella sembrava un EGC perso (review).
    it "merge_down con una metà sinistra orfana seguita da un glifo non solleva PlaneError (prima: errore e ICH-481)" do
      [["WXYZ", "WXYZ"], ["👍🏽zz", "👍🏽zz"]].each do |text, want|
        with_parent(rows: 3, cols: 4) do |dst|
          dst.putstr(text, y: 1, x: 0)
          src = dst.create_child(rows: 3, cols: 4)
          src.set_fg_rgb24(0xff0000)
          src.putstr("a中c", y: 2, x: 0)
          src.resize_region(rows: 3, cols: 3, keep_rows: 3, keep_cols: 2) # metà sinistra di 中 in colonna 1
          src.resize(3, 4)
          src.putstr("X", y: 2, x: 2)
          src.putstr("a中", y: 0, x: 0)
          src.merge_down(dst)
          dst.putstr("中", y: 0, x: 2)
          dst.putstr("x", y: 0, x: 1) # senza la metà destra di 中 cancellerebbe la prima cella della riga 1
          dst.putstr("中", y: 0, x: 2)
          expect(dst.contents(y: 1, rows: 1)).to eq(want)
        end
      end
    end

    # ICH-530: la cella dopo la metà sinistra orfana restava in dst con gcluster 0 e la larghezza di quella di
    # src (1): la riscrittura delle metà destre cercava solo quelle di larghezza 0, e la sequenza di scritture su
    # quella riga di dst corrompeva l'heap (free(): invalid pointer in Plane#close).
    context "con una metà sinistra orfana sull'ultima riga di src" do
      before { skip "manca #{NcHelpers::MALLOC_DEBUG}" unless File.exist?(NcHelpers::MALLOC_DEBUG) }

      it "dst resta valido dopo una sequenza di scritture (prima: free(): invalid pointer)" do
        script = <<~RUBY
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            30.times do
              dst = nc.stdplane.create_child(rows: 2, cols: 4)
              dst.putstr('WXYZ', y: 1, x: 0)
              src = nc.stdplane.create_child(rows: 2, cols: 4)
              src.set_fg_rgb24(0xff0000)
              src.putstr('a中c', y: 1, x: 0)
              src.resize_region(rows: 2, cols: 3, keep_rows: 2, keep_cols: 2)
              src.resize(2, 4)
              src.putstr('X', y: 1, x: 2)
              src.merge_down(dst)
              src.close
              dst.putstr('中', y: 1, x: 2)
              dst.putstr('x', y: 1, x: 1)
              dst.putstr('中', y: 1, x: 2)
              dst.close
            end
          end
          puts 'ok'
        RUBY
        expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
      end
    end

    # ICH-532 (scelta dell'utente su ICH-530): dst mostra quello che mostra src, cioè uno spazio al posto della
    # metà orfana e, nella cella dopo, il glifo di src con il suo stile e i suoi colori. Prima il wrapper
    # riscriveva il glifo largo intero, che copriva quel glifo.
    it "dopo una metà sinistra orfana dst ha uno spazio e il glifo di src, su ogni riga (prima: il glifo largo)" do
      # "X\u0301\u0301": 5 byte, nell'egcpool; 好: largo, copre Z (prima: spariva anche lui)
      [[0, "X", "a XZ"], [1, "X", "a XZ"], [1, "X\u0301\u0301", "a X\u0301\u0301Z"], [1, "好", "a 好"]].each do |row, glyph, line|
        dst = std.create_child(rows: 2, cols: 4)
        src = std.create_child(rows: 2, cols: 4)
        dst.putstr("WXYZ", y: row, x: 0)
        src.set_fg_rgb24(0xff0000)
        src.styles = :bold
        src.putstr("a中c", y: row, x: 0)
        src.resize_region(rows: 2, cols: 3, keep_rows: 2, keep_cols: 2)
        src.resize(2, 4)
        src.set_fg_rgb24(0x00ff00)
        src.styles = :italic
        src.putstr(glyph, y: row, x: 2)
        src.merge_down(dst)
        cells = (1..2).map { |x| dst.at(y: row, x: x) }.map { |c| [c.egc, c.styles, c.channels.fg_rgb24] }
        expect(cells).to eq([[" ", [:bold], 0xff0000], [glyph, [:italic], 0x00ff00]]) # prima: 中 nelle due celle
        expect([dst.contents(y: row, rows: 1), dst.cursor, src.at(y: row, x: 1).egc]).to eq([line, [row, 4], "中"])
      ensure
        [src, dst].each { |pl| pl&.close }
      end
    end

    # review di ICH-532: il glifo dopo la metà orfana prendeva i colori di src, non quelli composti con dst
    it "il glifo dopo una metà sinistra orfana ha i colori composti come le altre celle (prima: quelli di src)" do
      [%i[blend blend], %i[transparent transparent], %i[highcontrast opaque]].each do |fg, bg|
        dst = std.create_child(rows: 2, cols: 4)
        dst.set_fg_rgb24(0x0000ff)
        dst.set_bg_rgb24(0x0000ff)
        2.times { |y| dst.putstr("WXYZ", y: y, x: 0) }
        src = std.create_child(rows: 2, cols: 4)
        src.putstr("a中c", y: 0, x: 0)
        src.resize_region(rows: 2, cols: 3, keep_rows: 2, keep_cols: 2)
        src.resize(2, 4)
        src.set_fg_rgb24(0x00ff00)
        src.set_bg_rgb24(0x00ff00)
        src.set_fg_alpha(fg)
        src.set_bg_alpha(bg)
        2.times { |y| src.putstr("B", y: y, x: 2) } # riga 1: controllo, senza metà orfana prima
        src.merge_down(dst)
        orphan, control = Array.new(2) { |y| dst.at(y: y, x: 2) }
        expect([orphan.egc, orphan.channels]).to eq(["B", control.channels])
      ensure
        [src, dst].each { |pl| pl&.close }
      end
    end

    # review di ICH-532: il wrapper riscriveva il glifo dopo la metà orfana tenendo nel pool di dst una copia
    # della metà sinistra, e senza spazio per la scrittura svuotava la cella senza errore
    context "con l'egcpool di dst quasi pieno (base da 12 MB)" do
      # dst 1x4 con "WXYZ"; src 1x4 con "a", la metà sinistra orfana di left e glyph in colonna 2
      def merge_orphan(left, glyph)
        dst = std.create_child(rows: 1, cols: 4)
        dst.set_base(egc: "d#{"\u{1D167}" * 3_000_000}")
        dst.putstr("WXYZ", y: 0, x: 0)
        src = std.create_child(rows: 1, cols: 4)
        src.putstr("a#{left}c", y: 0, x: 0)
        src.resize_region(rows: 1, cols: 3, keep_rows: 1, keep_cols: 2)
        src.resize(1, 4)
        src.putstr(glyph, y: 0, x: 2)
        yield src, dst
      ensure
        [src, dst].each { |pl| pl&.close }
      end

      it "dst ha lo spazio e il glifo di src quando il risultato entra nel pool (prima: il glifo spariva)" do
        left = "中#{"\u{1D167}" * 500_000}" # 2 MB
        glyph = "B#{"\u{1D167}" * 750_000}" # 3 MB: con la base fanno 15 MB
        merge_orphan(left, glyph) do |src, dst|
          src.merge_down(dst)
          expect([dst.at(y: 0, x: 1).egc, dst.at(y: 0, x: 2).egc == glyph, dst.cursor]).to eq([" ", true, [0, 4]])
          expect(src.at(y: 0, x: 1).egc == left).to be(true)
        end
      end

      it "se il glifo di src non entra nel pool la fusione fallisce e dst non cambia (prima: il glifo spariva)" do
        glyph = "B#{"\u{1D167}" * 1_250_000}" # 5 MB: con la base fanno più di 16 MiB
        merge_orphan("中", glyph) do |src, dst|
          expect { src.merge_down(dst) }.to raise_error(Notcurses::PlaneError, /dst non è cambiato/)
          expect([dst.contents, src.at(y: 0, x: 1).egc, src.at(y: 0, x: 2).egc == glyph]).to eq(["WXYZ", "中", true])
        end
      end
    end

    # Il rilascio delle copie vecchie e il ripristino leggono il framebuffer e il pool di dst dopo chiamate Ruby,
    # dove gira un gestore trap. Prima un trap che cambiava dst in quella finestra portava a SIGSEGV
    # (nccell_release su un pool svuotato) o a un heap corrotto (ripristino con le dimensioni vecchie).
    context "con un gestore trap che cambia dst durante la fusione" do
      # Script per un processo figlio: quando src chiama per la volta at il metodo privato hook, un trap esegue
      # action su dst; big righe di dst hanno un EGC da 6 MB (con 2 il pool è pieno e la fusione va annullata;
      # con 1 il pool è abbastanza grande da stare in una mappatura sua, e una lettura dopo la free va in SIGSEGV).
      def trap_merge_script(action, hook:, at: 1, big: 0)
        fill = big.zero? ? "dst.putstr('👍🏽x👍🏽', y: 0, x: 0)" : "#{big}.times { |y| dst.putstr(\"a\#{\"\\u{1D167}\" * 1_500_000}\", y: y, x: 0) }"
        <<~RUBY
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            dst = nc.stdplane.create_child(rows: 3, cols: 6)
            src = nc.stdplane.create_child(rows: 1, cols: 1)
            #{fill}
            trap('USR1') { dst.#{action} }
            $calls = 0
            src.singleton_class.prepend(Module.new do
              def #{hook}(*args)
                super.tap { Process.kill('USR1', Process.pid) if ($calls += 1) == #{at} }
              end
            end)
            begin
              src.merge_down(dst)
            rescue Notcurses::PlaneError
              nil
            end
            dst.putstr('ab', y: 0, x: 0)
            dst.contents
            dst.close
          end
          puts 'ok'
        RUBY
      end

      before { skip "manca #{NcHelpers::MALLOC_DEBUG}" unless File.exist?(NcHelpers::MALLOC_DEBUG) }

      it "un erase prima del rilascio delle copie vecchie (prima: SIGSEGV)" do
        expect(NcHelpers.heap_check(trap_merge_script("erase", hook: :lost_egc?))).to eq([0, "ok\n"])
      end

      it "un erase fra la lettura del framebuffer e la fusione (prima: SIGSEGV)" do
        expect(NcHelpers.heap_check(trap_merge_script("erase", hook: :fb_bytes))).to eq([0, "ok\n"])
      end

      it "un resize prima del ripristino con il pool pieno (prima: heap corrotto)" do
        script = trap_merge_script("resize(1, 4)", hook: :lost_egc?, big: 2)
        expect(NcHelpers.heap_check(script, timeout: 60)).to eq([0, "ok\n"])
      end

      # Numeric#nonzero? chiama zero? con la guardia di ricorsione di Ruby: un trap che gira lì dentro e chiama
      # nonzero? sullo stesso intero riceve NameError (per esempio un trap che fonde altri piani con 👍🏽, primo
      # byte 0xF0 nei due pool). TracePoint rinvia il trap fuori dalla guardia: la spec controlla la causa.
      it "non chiama Numeric#nonzero? nei filtri di merge_down (prima: NameError con un trap che fonde altri piani)" do
        dst = std.create_child(rows: 1, cols: 4)
        src = std.create_child(rows: 1, cols: 1)
        dst.putstr("👍🏽", y: 0, x: 0)
        calls = []
        trace = TracePoint.new(:c_call) do |tp|
          calls << tp.lineno if tp.method_id == :nonzero? && tp.path.end_with?("/plane.rb")
        end
        trace.enable { src.merge_down(dst) }
        expect(calls).to eq([])
      ensure
        [src, dst].each { |pl| pl&.close }
      end

      # la seconda chiamata di pooled è quella dentro release_unused!, prima del filtro che legge il pool
      it "un erase mentre il wrapper sceglie le copie vecchie da rilasciare (prima: SIGSEGV)" do
        script = trap_merge_script("erase", hook: :pooled, at: 2, big: 1)
        expect(NcHelpers.heap_check(script, timeout: 60)).to eq([0, "ok\n"])
      end

      # ICH-529: un trap che ridimensiona dst dopo il controllo di undo_merge! e prima di write_bytes faceva
      # scrivere il framebuffer vecchio (288 byte) in uno nuovo da 64. Un TracePoint manda il segnale a ogni
      # ritorno di blocco di undo_merge! dopo release_gclusters!, cioè ai punti in cui prima il controllo (un
      # lambda con all?) restava aperto; ora fra il controllo e la scrittura non ci sono blocchi.
      it "un resize dopo il rilascio delle copie nuove non fa scrivere il framebuffer vecchio (prima: heap corrotto)" do
        script = <<~RUBY
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            dst = nc.stdplane.create_child(rows: 3, cols: 6)
            src = nc.stdplane.create_child(rows: 1, cols: 1)
            2.times { |y| dst.putstr("a\#{"\\u{1D167}" * 1_500_000}", y: y, x: 0) }
            trap('USR1') { dst.resize(1, 4) }
            armed = false
            trace = TracePoint.new(:call, :b_return) do |tp|
              if tp.event == :call
                armed = true if tp.method_id == :release_gclusters!
              elsif armed && tp.method_id == :undo_merge!
                Process.kill('USR1', Process.pid)
              end
            end
            begin
              trace.enable { src.merge_down(dst) }
            rescue Notcurses::PlaneError
              nil
            end
            dst.close
            src.close
          end
          puts 'ok'
        RUBY
        expect(NcHelpers.heap_check(script, timeout: 60)).to eq([0, "ok\n"])
      end

      # ICH-529 (review): la spec precedente manda il segnale solo ai ritorni di blocco, che il codice nuovo non ha
      # più. Qui il resize arriva al ritorno di release_gclusters!, prima del controllo: dst deve restare 1x4 e il
      # framebuffer vecchio non va scritto. Senza il secondo controllo di undo_merge! l'heap si corrompe.
      it "un resize al ritorno di release_gclusters! lascia dst 1x4 senza scrivere il framebuffer vecchio" do
        script = <<~RUBY
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            dst = nc.stdplane.create_child(rows: 3, cols: 6)
            src = nc.stdplane.create_child(rows: 1, cols: 1)
            2.times { |y| dst.putstr("a\#{"\\u{1D167}" * 1_500_000}", y: y, x: 0) }
            fired = 0
            trap('USR1') { fired += 1; dst.resize(1, 4) }
            trace = TracePoint.new(:return) do |tp|
              Process.kill('USR1', Process.pid) if tp.method_id == :release_gclusters!
            end
            begin
              trace.enable { src.merge_down(dst) }
            rescue Notcurses::PlaneError
              nil
            end
            abort "trap: \#{fired}, dst: \#{dst.dims.inspect}" unless fired == 1 && dst.dims == [1, 4]
            dst.close
            src.close
          end
          puts 'ok'
        RUBY
        expect(NcHelpers.heap_check(script, timeout: 60)).to eq([0, "ok\n"])
      end
    end

    context "con glifi larghi" do
      def merged(text, rows: 1, cols: 6)
        dst = std.create_child(rows: rows, cols: cols)
        src = std.create_child(rows: 1, cols: cols)
        src.putstr(text, y: 0, x: 0)
        src.merge_down(dst)
        src.close
        dst
      end

      it 'le metà destre restano metà destre: at restituisce il glifo come sul piano sorgente (prima: "")' do
        dst = merged("漢漢漢")
        expect([dst.at(y: 0, x: 1).egc, dst.at(y: 0, x: 5).egc]).to eq(%w[漢 漢])
        expect(dst.contents).to eq("漢漢漢")
      ensure
        dst&.close
      end

      it "il cursore di dst non cambia, anche dopo una scrittura che riempie la riga (prima del fix di review: spostato)" do
        dst = merged("", rows: 2, cols: 4)
        dst.putstr("漢xy", y: 0, x: 0)
        dst.putstr("ab", y: 1, x: 0)
        src = std.create_child(rows: 1, cols: 4)
        src.putstr("中", y: 0, x: 0) # porta un glifo largo, che il wrapper riscrive
        src.merge_down(dst)
        expect(dst.cursor).to eq([1, 2])
        dst.putstr("cd", y: 1, x: 2)
        src.merge_down(dst)
        src.close
        expect(dst.cursor).to eq([1, 4])
        expect { dst.putstr("Z") }.to raise_error(Notcurses::PlaneError, /non entra/) # prima: "Z" in (0, 2)
        expect(dst.contents(y: 0, rows: 1)).to eq("中xy")
      ensure
        dst&.close
      end

      it "su un dst che scorre la scrittura dopo merge_down va a capo dalla fine della riga, come prima" do
        dst = merged("", rows: 3, cols: 4)
        dst.scrolling = true
        dst.putstr("漢xy", y: 0, x: 0)
        dst.putstr("abcd", y: 1, x: 0)
        src = std.create_child(rows: 1, cols: 4)
        src.merge_down(dst)
        src.close
        dst.putstr("Z")
        expect([dst.contents(y: 0, rows: 1), dst.contents(y: 2, rows: 1)]).to eq(%w[漢xy Z])
      ensure
        dst&.close
      end

      it 'una scrittura stretta e poi una larga sulla stessa colonna lasciano intatta la riga sotto (prima: "XYZ")' do
        dst = merged("a漢", rows: 2, cols: 4)
        dst.putstr("WXYZ", y: 1, x: 0)
        dst.putstr("中", y: 0, x: 2)
        dst.putstr("x", y: 0, x: 1)
        dst.putstr("中", y: 0, x: 2)
        expect([dst.contents(y: 0, rows: 1), dst.contents(y: 1, rows: 1)]).to eq(%w[ax中 WXYZ])
      ensure
        dst&.close
      end

      it "le scritture dopo merge_down sull'ultima riga non corrompono l'heap (prima: abort di glibc)" do
        skip "serve libc_malloc_debug di glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
        script = <<~RUBY
          require 'notcurses'
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            40.times do
              dst = nc.stdplane.create_child(rows: 1, cols: 4)
              src = nc.stdplane.create_child(rows: 1, cols: 4)
              src.putstr('a漢', y: 0, x: 0)
              src.merge_down(dst)
              src.close
              dst.putstr('中', y: 0, x: 2)
              dst.putstr('x', y: 0, x: 1)
              dst.putstr('中', y: 0, x: 2)
              dst.close
            end
          end
          puts 'ok'
        RUBY
        expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
      end

      # Per riscrivere un glifo il wrapper lo legge con ncplane_at_yx_cell, che duplica l'EGC nell'egcpool di
      # dst: con due EGC da 6 MB la copia non ci sta (limite di 16 MiB) e la lettura fallisce. Prima del fix
      # quei glifi restavano con la metà destra larga 0 (ICH-485).
      context "che notcurses non riesce a leggere (egcpool pieno)" do
        let(:big) { NcHelpers.big_egc("漢") }

        # dst 3x4 dopo la fusione di un piano con due glifi da 6 MB: "a" e il glifo nella riga 0, "WXYZ"
        # nella riga 1, il glifo nella riga 2. Il blocco gira subito prima della fusione.
        def merged_big(dst)
          src = std.create_child(rows: 3, cols: 4, y: dst.y, x: dst.x)
          src.set_fg_rgb24(0xff0000)
          src.styles = :bold
          src.putstr("a#{big}", y: 0, x: 0)
          src.putstr("WXYZ", y: 1, x: 0)
          src.putstr(big, y: 2, x: 0)
          yield if block_given?
          src.merge_down(dst)
          src.close
        end

        it 'la metà destra torna una metà destra: le scritture lasciano intatta la riga sotto (prima: "XYZ")' do
          with_parent(rows: 3, cols: 4) do |dst|
            dst.set_fg_rgb24(0x00ff00)
            dst.styles = :italic
            dst.move_cursor(1, 2)
            merged_big(dst)
            expect(dst.at(y: 0, x: 2).egc.bytesize).to eq(big.bytesize) # prima: 0, la cella base
            glyph = dst.at(y: 0, x: 1)
            expect([glyph.styles, glyph.channels.fg_rgb24]).to eq([[:bold], 0xff0000])
            expect([dst.cursor, dst.styles, dst.fg_rgb24]).to eq([[1, 2], [:italic], 0x00ff00])
            dst.putstr("中", y: 0, x: 2)
            dst.putstr("x", y: 0, x: 1)
            dst.putstr("中", y: 0, x: 2)
            expect([dst.contents(y: 0, rows: 1), dst.contents(y: 1, rows: 1)]).to eq(%w[ax中 WXYZ])
          end
        end

        it "il cursore di dst resta oltre l'ultima colonna, dopo un glifo che notcurses non riesce a leggere" do
          with_parent(rows: 3, cols: 4) do |dst|
            dst.putstr("abcd", y: 0, x: 0) # cursore in (0, 4)
            src = std.create_child(rows: 3, cols: 4, y: dst.y, x: dst.x)
            src.putstr(big, y: 0, x: 2)
            src.putstr(big, y: 2, x: 0)
            src.merge_down(dst)
            src.close
            expect(dst.cursor).to eq([0, 4])
            expect { dst.putstr("Z") }.to raise_error(Notcurses::PlaneError, /non entra/)
            expect(dst.at(y: 2, x: 1).egc.bytesize).to eq(big.bytesize)
          end
        end

        it "se nemmeno la riscrittura riesce le due metà del glifo diventano celle vuote" do
          with_parent(rows: 3, cols: 4) do |dst|
            merged_big(dst) { allow(Notcurses::FFI).to receive(:ncplane_putegc_yx).and_return(-1) }
            expect([dst.at(y: 0, x: 1).egc, dst.at(y: 0, x: 2).egc]).to eq(["", ""])
            expect([dst.contents(y: 0, rows: 1), dst.contents(y: 1, rows: 1)]).to eq(%w[a WXYZ])
            # svuotato il primo glifo nel pool c'è posto: il secondo si legge e torna intero
            expect(dst.at(y: 2, x: 1).egc.bytesize).to eq(big.bytesize)
          end
        end

        it "le scritture sull'ultima riga non corrompono l'heap (prima: abort di glibc)" do
          skip "serve libc_malloc_debug di glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
          script = <<~'RUBY'
            require 'notcurses'
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                    drain_input: true) do |nc|
              big = "漢#{"\u{1D167}" * 1_500_000}"
              dst = nc.stdplane.create_child(rows: 3, cols: 4)
              src = nc.stdplane.create_child(rows: 3, cols: 4)
              src.putstr(big, y: 0, x: 0)
              src.putstr('WXYZ', y: 1, x: 0)
              src.putstr("a#{big}", y: 2, x: 0)
              src.merge_down(dst)
              src.close
              dst.putstr('中', y: 2, x: 2)
              dst.putstr('x', y: 2, x: 1)
              dst.putstr('中', y: 2, x: 2) # prima: scriveva oltre il framebuffer, e la free del piano abortiva
              dst.close
            end
            puts 'ok'
          RUBY
          expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
        end
      end
    end

    it "le stringhe e i buffer del C si liberano con l'allocatore di notcurses (prima: abort sotto LD_PRELOAD)" do
      skip "serve libc_malloc_debug di glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
      script = <<~RUBY
        require 'notcurses'
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                drain_input: true) do |nc|
          std = nc.stdplane
          200.times do # lo script di ICH-449
            dst = std.create_child(rows: 1, cols: 4, y: 0, x: 2)
            src = std.create_child(rows: 1, cols: 8, y: 0, x: 1)
            src.putstr('漢漢漢漢')
            src.merge_down(dst)
            dst.at(y: 0, x: 0)
            dst.at(y: 0, x: 3)
            dst.putstr('x', y: 0, x: 0)
            dst.putstr('y', y: 0, x: 3)
            src.close
            dst.close
          end
          named = std.create_child(rows: 1, cols: 2, name: 'n')
          named.putstr('  ', y: 0, x: 0)
          200.times { [named.name, nc.stats, named.as_rgba(:half, y: 0, x: 0)] }
          named.close
        end
        puts 'ok'
      RUBY
      expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
    end

    it "erase_region cancella la regione, la taglia al bordo e non muove il cursore" do
      with_parent(rows: 2, cols: 4) do |c|
        c.putstr("ab", y: 0, x: 0)
        c.putstr("cd", y: 1, x: 0)
        expect(c.erase_region(0, 0, 1, 1)).to equal(c)
        expect(c.contents).to eq("bcd")
        expect(c.cursor).to eq([1, 2])
        expect(c.erase_region(1, 1, 5, 5).contents).to eq("bc")
        expect { c.erase_region(2, 0, 1, 1) }.to raise_error(ArgumentError)
        expect { c.erase_region(0, 0, 0, 1) }.to raise_error(ArgumentError)
      end
    end

    context "su metà di un glifo largo" do
      red = Notcurses::Channel.rgb(255, 0, 0)
      {
        "polyfill dalla metà sinistra" => ["ab漢", ->(p) { p.polyfill("x", y: 0, x: 2) }, "abx"],
        "polyfill da una cella vuota fino a una metà destra" => ["漢", ->(p) { p.polyfill("x", y: 0, x: 3) }, "xxx"],
        "erase_region sulla metà sinistra" => ["ab漢", ->(p) { p.erase_region(0, 2, 1, 1) }, "ab"],
        "erase_region sulla metà destra" => ["ab漢", ->(p) { p.erase_region(0, 3, 1, 1) }, "ab"],
        "gradient fino alla metà sinistra" => ["ab漢", ->(p) { p.gradient("g", 0, 0, 0, 0, rows: 1, cols: 3) }, "ggg"],
        "gradient2x1 sulla metà destra" => ["ab漢", ->(p) { p.gradient2x1(red, red, red, red, x: 3, rows: 1, cols: 1) }, "ab▀"]
      }.each do |name, (text, fill, row0)|
        it "#{name}: l'altra metà diventa una cella vuota e una scrittura larga lascia intatta la riga sotto" do
          with_parent(rows: 2, cols: 4) do |p|
            p.putstr(text, y: 0, x: 0)
            p.putstr("WXYZ", y: 1, x: 0)
            fill.call(p)
            expect(p.contents(y: 0, rows: 1)).to eq(row0)
            p.putstr("中", y: 0, x: 2)
            expect(p.contents(y: 1, rows: 1)).to eq("WXYZ") # prima: "XYZ" quando restava la metà destra
          end
        end
      end

      # Il glifo largo arrivato da merge_down è intero e nessun controllo deve
      # cancellarlo (prima del fix di ICH-481 la sua metà destra aveva width 0).
      {
        "una scrittura" => ["日本語テ", ->(p) { p.putstr("*", y: 0, x: 9) }, "日本語テ*"],
        "un resize alle stesse dimensioni" => ["漢字ab", ->(p) { p.resize(1, 10) }, "漢字ab"],
        "erase_region prima del glifo" => ["ab漢cd", ->(p) { p.erase_region(0, 0, 1, 2) }, "漢cd"],
        "erase_region accanto al glifo" => ["ab漢cd", ->(p) { p.erase_region(0, 1, 1, 1) }, "a漢cd"],
        "gradient prima del glifo" => ["ab漢cd", ->(p) { p.gradient("g", 0, 0, 0, 0, rows: 1, cols: 2) }, "gg漢cd"],
        "polyfill accanto al glifo" => ["a漢b", ->(p) { p.polyfill("x", y: 0, x: 0) }, "x漢b"]
      }.each do |name, (text, op, row)|
        it "dopo merge_down #{name} lascia intero il glifo largo (prima del fix di review: glifo cancellato)" do
          with_parent(rows: 1, cols: 10) do |p|
            dst = p.create_child(rows: 1, cols: 10)
            src = p.create_child(rows: 1, cols: 10)
            src.putstr(text, y: 0, x: 0)
            src.merge_down(dst)
            src.close
            op.call(dst)
            expect(dst.contents).to eq(row)
          end
        end
      end

      it "un riempimento che fallisce a metà svuota lo stesso l'altra metà (prima: \"XYZ\" dopo il PlaneError)" do
        big = NcHelpers.big_egc("e") # le copie superano i 16 MiB dell'egcpool: il C si ferma a metà
        # [righe con "ab漢", riempimento, riga della scrittura larga]
        {gradient: [1, ->(p) { p.gradient(big, 0, 0, 0, 0, rows: 1, cols: 3) }, 0],
         polyfill: [2, ->(p) { p.polyfill(big, y: 1, x: 2) }, 1]}.each do |name, (glyph_rows, fill, y)|
          with_parent(rows: glyph_rows + 1, cols: 4) do |p|
            glyph_rows.times { |r| p.putstr("ab漢", y: r, x: 0) }
            p.putstr("WXYZ", y: glyph_rows, x: 0)
            expect { fill.call(p) }.to raise_error(Notcurses::PlaneError), name.to_s
            p.putstr("中", y: y, x: 2)
            expect(p.contents(y: glyph_rows, rows: 1)).to eq("WXYZ"), name.to_s
          end
        end
      end

      # ncplane_at_yx_cell duplica l'EGC nell'egcpool: con due EGC da 6 MB nel piano la copia del terzo non ci
      # sta, e la lettura delle celle fallisce. Prima del fix di review il glifo illeggibile non veniva tenuto intero.
      {
        erase_region: ->(q) { q.erase_region(0, 2, 1, 1) },
        gradient: ->(q) { q.gradient("x", 0, 0, 0, 0, x: 2, rows: 1, cols: 1) },
        gradient2x1: ->(q) { q.gradient2x1(0, 0, 0, 0, x: 2, rows: 1, cols: 1) },
        polyfill: ->(q) { q.polyfill("x", y: 0, x: 2) }
      }.each do |name, fill|
        it "#{name} su un glifo largo che notcurses non riesce a leggere (egcpool pieno) lascia intatta la riga sotto" do
          egc = NcHelpers.big_egc("漢")
          with_parent(rows: 2, cols: 4) do |p|
            p.putstr(egc, y: 0, x: 0)
            p.putstr(egc, y: 0, x: 2)
            p.putstr("WXYZ", y: 1, x: 0)
            fill.call(p)
            p.putstr("中", y: 0, x: 2)
            expect(p.contents(y: 1, rows: 1)).to eq("WXYZ") # prima: "XYZ"
          end
        end
      end

      it "con l'egcpool pieno dopo il riempimento la pulizia svuota lo stesso la metà orfana (prima: \"XYZ\")" do
        # [riempimento, solleva?]: 5,2 MB ci stanno tre volte e il C riesce; 6 MB non ci stanno quattro volte, e
        # da ICH-582 la prova su una copia del piano lo rifiuta prima di cambiare il piano
        [
          [->(p) { p.gradient("e" + ("\u{1D167}" * 1_300_000), 0, 0, 0, 0, rows: 1, cols: 3) }, false],
          [->(p) { p.gradient(NcHelpers.big_egc("e"), 0, 0, 0, 0, rows: 1, cols: 4) }, true]
        ].each do |fill, raises|
          with_parent(rows: 2, cols: 4) do |p|
            p.putstr("ab漢", y: 0, x: 0)
            p.putstr("WXYZ", y: 1, x: 0)
            if raises
              expect { fill.call(p) }.to raise_error(Notcurses::PlaneError, /egcpool/)
            else
              expect(fill.call(p)).to eq(3)
            end
            p.putstr("中", y: 0, x: 2)
            expect(p.contents(y: 1, rows: 1)).to eq("WXYZ")
          end
        end
      end

      it "senza glifi larghi i riempimenti non cambiano" do
        with_parent(rows: 1, cols: 4) do |p|
          p.putstr("abcd", y: 0, x: 0)
          p.erase_region(0, 1, 1, 2)
          expect(p.contents).to eq("ad")
          expect(p.polyfill("x", y: 0, x: 1)).to eq(2)
          expect(p.contents).to eq("axxd")
        end
      end

      it "la scrittura larga sull'ultima riga non corrompe l'heap (prima: abort di glibc)" do
        skip "serve libc_malloc_debug di glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
        script = <<~'RUBY'
          require 'notcurses'
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            fills = [->(q) { q.erase_region(0, 2, 1, 1) }, ->(q) { q.polyfill('x', y: 0, x: 2) },
                     ->(q) { q.gradient('g', 0, 0, 0, 0, rows: 1, cols: 3) }]
            fills.each do |fill|
              planes = Array.new(20) { nc.stdplane.create_child(rows: 1, cols: 4).tap { |q| q.putstr('ab漢', y: 0, x: 0) } }
              planes.each { |q| fill.call(q) }
              planes.each { |q| q.putstr('中', y: 0, x: 2) }
              planes.each(&:close)
            end
            big = 'e' + ("\u{1D167}" * 1_500_000) # gradient che fallisce a metà (egcpool pieno)
            planes = Array.new(3) { nc.stdplane.create_child(rows: 1, cols: 4).tap { |q| q.putstr('ab漢', y: 0, x: 0) } }
            planes.each do |q|
              q.gradient(big, 0, 0, 0, 0, rows: 1, cols: 3)
            rescue Notcurses::PlaneError
              nil
            end
            planes.each { |q| q.putstr('中', y: 0, x: 2) }
            planes.each(&:close)
          end
          puts 'ok'
        RUBY
        expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
      end
    end

    it "greyscale converte i colori delle celle, non quelli del piano" do
      with_parent(rows: 1, cols: 1) do |g|
        g.set_fg_rgb24(0xff0000)
        g.putstr("x", y: 0, x: 0)
        expect(g.greyscale).to equal(g)
        expect(g.at(y: 0, x: 0).channels.fg.rgb).to eq([0x4c, 0x4c, 0x4c])
        expect(g.fg_rgb24).to eq(0xff0000)
      end
    end

    it "as_rgba legge le celle come glifi del blitter" do
      with_parent(rows: 1, cols: 2) do |q|
        q.set_fg_rgb24(0xff0000)
        q.set_bg_rgb24(0x0000ff)
        q.putstr("  ", y: 0, x: 0)
        bytes, height, width = q.as_rgba(:half, y: 0, x: 0)
        expect([height, width, bytes.bytesize]).to eq([2, 2, 16])
        expect(bytes.unpack("C*")).to eq([0, 0, 0xff, 0xff] * 4)
        q.putstr("▀ ", y: 0, x: 0)
        expect(q.as_rgba(:half, y: 0, x: 0)[0].byteslice(0, 8).unpack("C*")).to eq([0xff, 0, 0, 0xff, 0, 0, 0xff, 0xff])
        expect(q.as_rgba(:half, y: 0, x: 0, rows: nil, cols: 1)[1, 2]).to eq([2, 1])
        q.move_cursor(0, 1)
        expect(q.as_rgba(:half)[1, 2]).to eq([2, 2]) # senza argomenti tutto il piano, anche con il cursore altrove
        expect(q.as_rgba(:half, y: nil, x: nil, rows: 1, cols: nil)[1, 2]).to eq([2, 1]) # y: e x: nil = cursore
        expect { q.as_rgba(:half, y: -1, x: 0) }.to raise_error(ArgumentError) # -1 non è il cursore: usa nil
        expect { q.as_rgba(:half, y: 0, x: 0, rows: 0) }.to raise_error(ArgumentError)
        q.putstr("▀ ", y: 0, x: 0)
        expect { q.as_rgba(:half, y: nil, x: nil) }.to raise_error(Notcurses::PlaneError) # cursore in (0, 2): oltre il bordo
        q.putstr("ab", y: 0, x: 0)
        expect { q.as_rgba(:half, y: 0, x: 0) }.to raise_error(Notcurses::PlaneError)
        expect { q.as_rgba(:pixel) }.to raise_error(ArgumentError)
        q.putstr("  ", y: 0, x: 0)
        expect { q.as_rgba(:four_by_one) }.to raise_error(ArgumentError, /blitter/) # blitter dei plot
        expect { q.as_rgba(:eight_by_one) }.to raise_error(ArgumentError, /blitter/)
      end
    end

    it "qrcode controlla gli argomenti prima del C" do
      with_parent(rows: 20, cols: 40) do |c|
        expect { c.qrcode("", rows: 20, cols: 40) }.to raise_error(ArgumentError)
        expect { c.qrcode(1, rows: 20, cols: 40) }.to raise_error(TypeError)
        expect { c.qrcode("ciao", rows: 0, cols: 40) }.to raise_error(ArgumentError)
        # senza qrcodegen (la build di Arch) lo stub del C fallisce sempre
        result = begin
          c.qrcode("ciao", rows: 20, cols: 40)
        rescue Notcurses::PlaneError
          :senza_qrcodegen
        end
        expect(result).to eq(:senza_qrcodegen).or match([Integer, Integer, Integer])
      end
    end

    # ICH-488: il QR (versione 1: 11 righe x 21 colonne con il blitter :half, dal cursore in (0, 0)) copre la
    # colonna 20, la metà sinistra di 漢 nelle ultime due colonne del piano. Il cursore resta in (0, 0): da
    # un'altra posizione ncplane_qrcode di 3.0.18 scrive fuori dal proprio buffer (fill.c:612-616).
    it "qrcode sulla metà sinistra di un glifo largo lascia vuota l'altra metà (prima: \"XYZ\" nella riga sotto)" do
      with_parent(rows: 12, cols: 22) do |c|
        # la prova chiama il C, non il wrapper: un errore del wrapper fa fallire la spec, non la salta
        stub = c.create_child(rows: 11, cols: 21) do |probe|
          ymax = ::FFI::MemoryPointer.new(:uint).tap { |m| m.write_uint(11) }
          xmax = ::FFI::MemoryPointer.new(:uint).tap { |m| m.write_uint(21) }
          Notcurses::FFI.ncplane_qrcode(probe.to_ptr, ymax, xmax, ::FFI::MemoryPointer.from_string("x"), 1).negative?
        end
        skip "notcurses compilato senza qrcodegen (ncplane_qrcode è lo stub)" if stub
        11.times { |y| c.putstr("ab漢", y: y, x: 18) }
        c.putstr("WXYZ", y: 11, x: 0)
        c.move_cursor(0, 0)
        expect(c.qrcode("x", rows: 11, cols: 21)).to eq([1, 10, 21])
        expect(c.at(y: 10, x: 21).egc).to eq("")
        c.putstr("中", y: 10, x: 20)
        expect(c.contents(y: 11, rows: 1)).to eq("WXYZ")
      end
    end

    # ICH-542: con il cursore fuori da (0, 0) ncplane_qrcode di 3.0.18 scrive oltre il proprio buffer di pixel
    # (fill.c:612-616) e corrompe la heap. Il wrapper rifiuta prima del C: le due spec valgono anche sulla build
    # con il solo stub di ncplane_qrcode.
    it "qrcode con il cursore fuori da (0, 0) solleva ArgumentError e lascia il piano invariato" do
      with_parent(rows: 20, cols: 40) do |c|
        # senza il controllo, su una build con libqrcodegen il C abortirebbe dentro il processo di rspec
        expect(Notcurses::FFI).not_to receive(:ncplane_qrcode)
        NcHelpers.fill_egcpool(c, ys: [2, 3])
        [[0, 3], [5, 0], [5, 7]].each do |cursor|
          NcHelpers.occupy_row(c, 1, cursor: cursor)
          before = NcHelpers.plane_snapshot(c)
          expect { c.qrcode("x", rows: 12, cols: 23) }
            .to raise_error(ArgumentError, /cursore in \(#{cursor[0]}, #{cursor[1]}\).*move_cursor\(0, 0\)/m)
          expect(NcHelpers.plane_snapshot(c)).to eq(before)
        end
      end
    end

    # ICH-789: il wrapper copia i dati in una String del core e non chiama i metodi di una sottoclasse di String.
    # String che esegue hook quando il wrapper ne prepara i byte.
    let(:hooked_string) do
      Class.new(String) do
        attr_accessor :hook

        def b
          hook.call
          super
        end
      end
    end

    it "qrcode copia i dati senza chiamare b di una sottoclasse di String, e controlla il cursore" do
      with_parent(rows: 20, cols: 40) do |c|
        calls = []
        data = hooked_string.new("x")
        data.hook = -> { calls << :b }
        c.move_cursor(0, 3)
        expect(Notcurses::FFI).not_to receive(:ncplane_qrcode)
        expect { c.qrcode(data, rows: 12, cols: 23) }.to raise_error(ArgumentError, /cursore in \(0, 3\)/)
        expect(calls).to be_empty
        expect(c).not_to be_closed
      end
    end

    it "qrcode non chiama b di una sottoclasse di String che chiuderebbe il piano" do
      with_parent(rows: 20, cols: 40) do |c|
        data = hooked_string.new("x")
        data.hook = -> { c.close }
        c.move_cursor(0, 3)
        expect(Notcurses::FFI).not_to receive(:ncplane_qrcode)
        expect { c.qrcode(data, rows: 12, cols: 23) }.to raise_error(ArgumentError, /cursore in \(0, 3\)/)
        expect(c).not_to be_closed
      end
    end

    it "qrcode con il cursore fuori da (0, 0) non corrompe la heap (prima: abort dentro ncplane_qrcode)" do
      skip "serve libc_malloc_debug di glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
      script = <<~RUBY
        require 'notcurses'
        refused = 0
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                drain_input: true) do |nc|
          [[0, 3], [5, 0], [5, 7]].each do |y, x|
            20.times do
              nc.stdplane.create_child(rows: 17, cols: 30) do |pl|
                pl.move_cursor(y, x)
                pl.qrcode('x', rows: 12, cols: 23)
              rescue ArgumentError
                refused += 1
              end
            end
          end
        end
        puts refused
      RUBY
      expect(NcHelpers.heap_check(script)).to eq([0, "60\n"])
    end

    # ICH-582: con l'egcpool pieno le scritture con una Cell sollevavano CellError (come se la cella non fosse
    # valida), con l'EGC intero nel messaggio; con il pool quasi pieno il C cambiava il piano prima di fallire.
    describe "con l'egcpool pieno (ICH-582)" do
      let(:grad) { Notcurses::Channels.rgb(10, 20, 30, 40, 50, 60) }
      let(:dash) { Notcurses::Cell.new(egc: "-", styles: :italic) }

      # Le scritture con l'EGC egc sulla riga 2 (occupata) e sulla riga 3 (vuota).
      def cell_writes(p, egc)
        cell = Notcurses::Cell.new(egc: egc, styles: :italic, channels: grad)
        {
          putc: -> { p.putc(cell, y: 2, x: 0) },
          putc_meta_destra: -> { p.putc(cell, y: 2, x: 3) },
          putc_cursore: -> { p.putc(cell) },
          hline: -> { p.hline(cell, 3, y: 2, x: 0) },
          hline_sfumata: -> { p.hline(cell, 3, y: 2, x: 0, from: grad, to: grad) },
          hline_stringa: -> { p.hline(egc, 3, y: 2, x: 0) },
          vline: -> { p.vline(cell, 2, y: 2, x: 0) },
          polyfill: -> { p.polyfill(cell, y: 2, x: 0) },
          polyfill_vuote: -> { p.polyfill(cell, y: 3, x: 0) },
          box_celle: -> { p.box(2, 3, y: 2, x: 0, set: [dash, dash, dash, dash, cell, dash]) },
          box_stringa: -> { p.box(2, 3, y: 2, x: 0, set: "abcd#{egc}f") },
          perimeter: -> { p.perimeter(set: [dash, dash, dash, dash, dash, cell]) },
          gradient: -> { p.gradient(egc, grad, grad, grad, grad, y: 2, x: 0, rows: 1, cols: 3) },
          gradient_vuote: -> { p.gradient(egc, grad, grad, grad, grad, y: 3, x: 0, rows: 1, cols: 3) },
          set_base: -> { p.set_base(egc: egc, styles: :italic, channels: grad) }
        }
      end

      def expect_unchanged_failures(p, egc, except: [])
        cell_writes(p, egc).except(*except).each do |name, write|
          p.move_cursor(*((name == :putc_cursore) ? [3, 0] : [0, 1]))
          before = NcHelpers.plane_snapshot(p)
          base = p.base
          error = begin
            write.call
            nil
          rescue => e
            e
          end
          expect(error).to be_a(Notcurses::PlaneError), "#{name}: #{error.class} #{error&.message.to_s[0, 100]}"
          expect(error.message).to match(/egcpool/), name.to_s
          expect(error.message.bytesize).to be < 200, name.to_s
          expect(NcHelpers.plane_snapshot(p)).to eq(before), name.to_s
          expect(p.base).to eq(base), name.to_s
        end
      end

      it "con due EGC da 6 MB nel piano, una scrittura con un terzo solleva PlaneError e il piano non cambia" do
        with_parent(rows: 4, cols: 8) do |p|
          p.set_base(egc: ".", styles: :bold, channels: grad)
          NcHelpers.fill_egcpool(p)
          NcHelpers.occupy_row(p, 2)
          expect_unchanged_failures(p, NcHelpers.big_egc("c"))
        end
      end

      it "con un EGC da 6 MB nel piano la nccell entra e la copia della scrittura no: PlaneError, piano invariato" do
        with_parent(rows: 4, cols: 8) do |p|
          p.set_base(egc: ".", styles: :bold, channels: grad)
          NcHelpers.fill_egcpool(p, ys: [0])
          NcHelpers.occupy_row(p, 2)
          # set_base non usa una nccell: 6 + 6 MB entrano
          expect_unchanged_failures(p, NcHelpers.big_egc("c"), except: [:set_base])
        end
      end

      it "una linea rifiutata non lascia nel pool la copia di lavoro del C (prima: 5 MB persi fino a erase)" do
        with_parent(rows: 4, cols: 8) do |p|
          NcHelpers.fill_egcpool(p, ys: [0])
          NcHelpers.occupy_row(p, 2)
          cell = Notcurses::Cell.new(egc: NcHelpers.big_egc("c")[0, 1 + 1_250_000]) # 5 MB: nccell e dupc entrano, la cella no
          {
            hline: -> { p.hline(cell, 3, y: 2, x: 0) },
            vline: -> { p.vline(cell, 2, y: 2, x: 0) },
            box: -> { p.box(2, 3, y: 2, x: 0, set: [dash, dash, dash, dash, cell, dash]) }
          }.each do |name, write|
            p.move_cursor(0, 1)
            before = NcHelpers.plane_snapshot(p)
            expect { write.call }.to raise_error(Notcurses::PlaneError, /egcpool/), name.to_s
            expect(NcHelpers.plane_snapshot(p)).to eq(before), name.to_s
          end
          # 6 + 6 MB entrano solo se le copie dupc (notcurses.c:2210-2212, 2271-2273) non sono rimaste nel pool
          expect(p.putstr(NcHelpers.big_egc("d"), y: 1, x: 0)).to eq(1)
        end
      end

      it "le scritture che entrano nel pool riescono come prima" do
        with_parent(rows: 4, cols: 8) do |p|
          NcHelpers.fill_egcpool(p)
          big = NcHelpers.big_egc("c")
          # gradient non usa una nccell: il C rilascia la cella di arrivo prima di copiare (fill.c:259-261)
          expect(p.gradient(big, grad, grad, grad, grad, y: 0, x: 0, rows: 2, cols: 1)).to eq(2)
          expect([p.at(y: 0, x: 0).egc, p.at(y: 1, x: 0).egc]).to eq([big, big])
        end
        with_parent(rows: 4, cols: 8) do |p|
          mid = NcHelpers.big_egc("c")[0, 1 + 750_000] # 3 MB
          cell = Notcurses::Cell.new(egc: mid)
          expect(p.putc(cell, y: 0, x: 0)).to eq(1)
          p.hline(cell, 2, y: 1, x: 0) # nccell + dupc + 2 celle + quella della riga 0 = 15 MB
          expect(p.at(y: 1, x: 1).egc).to eq(mid)
          expect { p.hline(cell, 3, y: 2, x: 0) }.to raise_error(Notcurses::PlaneError, /egcpool/)
          expect(p.at(y: 2, x: 0).egc).to eq("")
          p.set_base(egc: mid)
          expect(p.base.egc).to eq(mid)
        end
      end

      it "una cella che notcurses divide davvero solleva ancora CellError" do
        with_parent(rows: 4, cols: 8) do |p|
          NcHelpers.fill_egcpool(p)
          before = NcHelpers.plane_snapshot(p)
          flag = "\u{1F1EE}\u{1F1F9}"
          expect { p.putc(Notcurses::Cell.new(egc: flag), y: 2, x: 0) }.to raise_error(Notcurses::CellError, /divide/)
          expect { p.set_base(egc: flag) }.to raise_error(Notcurses::CellError, /divide/)
          cell_writes(p, "1\uFE0F\u20E3").each do |name, write|
            expect { write.call }.to raise_error(Notcurses::CellError, /divide/), name.to_s
          end
          # una bandiera con 1,5 milioni di segni combinanti: il secondo pezzo (6 MB) non entra nel pool, e prima
          # set_base teneva in silenzio il primo indicatore
          long_flag = NcHelpers.big_egc(flag)
          [-> { p.putc(Notcurses::Cell.new(egc: long_flag), y: 2, x: 0) }, -> { p.set_base(egc: long_flag) }].each do |write|
            expect { write.call }.to raise_error(Notcurses::CellError) { |e| expect(e.message.bytesize).to be < 300 }
          end
          expect(NcHelpers.plane_snapshot(p)).to eq(before)
          expect(p.base.egc).to eq("")
        end
      end

      it "dopo uno scroll la prova usa le stesse righe del piano (logrow)" do
        with_parent(rows: 3, cols: 8, vscroll: true) do |p|
          p.putstr("r1\nr2\nr3\nr4\nr5", y: 0, x: 0) # due scroll
          p.putstr(NcHelpers.big_egc("a"), y: 0, x: 0)
          p.putstr(NcHelpers.big_egc("b")[0, 1 + 250_000], y: 1, x: 0) # 6 + 1 MB
          cell = Notcurses::Cell.new(egc: NcHelpers.big_egc("c")[0, 1 + 1_250_000]) # 5 MB: entra solo sopra i 6 MB della riga 0
          p.move_cursor(2, 0)
          before = NcHelpers.plane_snapshot(p)
          expect { p.putc(cell, y: 2, x: 0) }.to raise_error(Notcurses::PlaneError, /egcpool/)
          expect(NcHelpers.plane_snapshot(p)).to eq(before)
          expect(p.putc(cell, y: 0, x: 0)).to eq(1)
          expect(p.at(y: 0, x: 0).egc).to eq(cell.egc)
        end
      end

      it "i messaggi non contengono un EGC di megabyte" do
        with_parent(rows: 4, cols: 8) do |p|
          wide = "漢#{"\u{1D167}" * 500_000}"
          short = ->(e) { expect(e.message.bytesize).to be < 200 }
          expect { p.hline(Notcurses::Cell.new(egc: wide), 2) }.to raise_error(ArgumentError, &short)
          expect { p.gradient(wide, grad, grad, grad, grad) }.to raise_error(ArgumentError, &short)
          expect { p.box(2, 2, set: ([dash] * 5) + [Notcurses::Cell.new(egc: wide)]) }.to raise_error(ArgumentError, &short)
        end
      end

      # ICH-592: ncplane_base copia l'EGC della base nel pool (notcurses.c:1575-1577): con il pool pieno la lettura
      # falliva, e la base era corretta.
      it "base legge una cella base lunga anche con l'egcpool pieno (prima: PlaneError)" do
        with_parent(rows: 2, cols: 4) do |p|
          big = NcHelpers.big_egc("b")
          red = Notcurses::Channels.rgb(255, 0, 0, 0, 0, 0)
          p.set_base(egc: big, styles: :bold, channels: red)
          NcHelpers.fill_egcpool(p, ys: [0])
          expect(p.base).to eq(Notcurses::Cell.new(egc: big, styles: :bold, channels: red))
        end
      end

      it "senza i campi privati base con il pool pieno solleva PlaneError che nomina l'egcpool (prima: senza motivo)" do
        with_parent(rows: 2, cols: 4) do |p|
          p.set_base(egc: NcHelpers.big_egc("b"))
          NcHelpers.fill_egcpool(p, ys: [0])
          allow(p).to receive(:internals).and_return(nil)
          expect { p.base }.to raise_error(Notcurses::PlaneError, /ncplane_base.*egcpool/)
        end
      end
    end
  end

  describe "dissolvenze" do
    def colored_plane(parent)
      parent.set_fg_rgb24(0xc86432).set_bg_rgb24(0x102030)
      parent.putstr("fade", y: 0, x: 0)
      parent
    end

    it "fadeout arriva al nero, anche con un blocco lento" do
      skip "il terminale non permette le dissolvenze" unless nc.can_fade?

      with_parent(rows: 1, cols: 5) do |p|
        colored_plane(p)
        steps = 0
        expect(p.fadeout(0.05) {
          steps += 1
          sleep 0.01
          nil
        }).to equal(p)
        expect(steps).to be_between(2, 10)
        expect(p.at(y: 0, x: 0).channels.fg_rgb24).to eq(0)
      end
    end

    it "fadein torna ai colori di partenza; :stop ferma" do
      skip "il terminale non permette le dissolvenze" unless nc.can_fade?

      with_parent(rows: 1, cols: 5) do |p|
        colored_plane(p)
        p.fadein(0.02)
        expect(p.at(y: 0, x: 0).channels.fg_rgb24).to eq(0xc86432)
        expect(p.at(y: 0, x: 0).channels.bg_rgb24).to eq(0x102030)
        calls = 0
        p.fadein(5) {
          calls += 1
          :stop
        }
        expect(calls).to eq(1)
      end
    end

    it "pulse richiede un blocco e si ferma con :stop; le eccezioni del blocco escono" do
      skip "il terminale non permette le dissolvenze" unless nc.can_fade?

      with_parent(rows: 1, cols: 5) do |p|
        colored_plane(p)
        expect { p.pulse(0.01) }.to raise_error(ArgumentError)
        calls = 0
        expect(p.pulse(0.005) {
          calls += 1
          :stop if calls > 5
        }).to equal(p)
        expect { p.fadeout(0.05) { raise "boom" } }.to raise_error(RuntimeError, "boom")
        expect { p.fadeout(0) }.to raise_error(ArgumentError)
        expect { p.fadeout("1") }.to raise_error(TypeError)
      end
    end
  end

  # ICH-745: un'eccezione asincrona al ritorno di FFI::NcCell.new lasciava cell a nil, e l'ensure passava NULL a
  # nccell_release (SIGSEGV). Il caso gira in un processo figlio (regola 11).
  describe "eccezione asincrona alla creazione della cella di lettura (ICH-745)" do
    before { skip "manca #{NcHelpers::MALLOC_DEBUG}" unless File.exist?(NcHelpers::MALLOC_DEBUG) }

    it "half_at lascia arrivare l'eccezione a chi chiama (prima: SIGSEGV)" do
      script = NcHelpers.cell_interrupt_script("half_at", "pl.send(:half_at, pl.to_ptr, 0, 1)",
        setup: "pl.putstr('漢', y: 0, x: 0)")
      expect(NcHelpers.heap_check(script)).to eq([0, "interrotto\n"])
    end

    it "stale_right_half? lascia arrivare l'eccezione a chi chiama (prima: SIGSEGV)" do
      script = NcHelpers.cell_interrupt_script("stale_right_half?", "pl.send(:stale_right_half?, pl.to_ptr, 0, 1)",
        setup: "pl.putstr('漢', y: 0, x: 0)")
      expect(NcHelpers.heap_check(script)).to eq([0, "interrotto\n"])
    end
  end
end
