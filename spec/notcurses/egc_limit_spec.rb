# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/egcpool.h, notcurses/src/lib/egcpool.c
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# ICH-794: un pezzo di 16 MiB o più (con il NUL finale più di
# POOL_MAXIMUM_BYTES, egcpool.h:36 e 61-63) non entra nell'egcpool, e con il
# pool vuoto egcpool_stash legge pool->pool NULL (egcpool.c:50-66): SIGSEGV. Il
# wrapper lo rifiuta con ArgumentError prima del C.
RSpec.describe "limite dell'egcpool (16 MiB)" do
  # In un processo figlio, con il timeout (regola 11): prima del fix il primo caso termina il processo.
  it "nessun testo oltre il limite termina il processo: ArgumentError da ogni metodo (ICH-794)", :aggregate_failures do
    script = <<~'RUBY'
      require 'notcurses'
      Process.setrlimit(:CORE, 0) # un crash non lascia un core dump
      $stdout.sync = true
      Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                              drain_input: true) do |nc|
        max = (1 << 24) - 1
        jamo = "\u1100" * 5_592_406     # max + 3 byte, un pezzo largo 2, senza caratteri larghi 0
        marks = "\u00E9" + "\u0301" * 8_388_607 # max + 1 byte, un pezzo largo 1
        joined = "\u200D" + "a" * (max - 5)     # max - 2 byte: con gli spazi di " %s " il C carica max byte
        # Cell costruite senza Cell.new e congelate: Cell.own! le restituisce, le ferma solo Cell#load_into
        forge = lambda do |egc|
          Notcurses::Cell.allocate.tap do |cell|
            model = Notcurses::Cell.new(egc: "x")
            model.instance_variables.each { |ivar| cell.instance_variable_set(ivar, model.instance_variable_get(ivar)) }
            cell.instance_variable_set(:@egc, egc)
          end.freeze
        end
        tampered = forge.call(marks)
        liar = forge.call(Class.new(String) { def bytesize = 1 }.new(marks)) # mente sulla sua lunghezza
        plane = -> { nc.stdplane.create_child(rows: 6, cols: 20, y: 0, x: 0) }
        { "putstr" => -> { plane.call.putstr(jamo) },
          "puttext" => -> { plane.call.puttext("Y\n" + jamo, y: 0) },
          "check_text!" => -> { plane.call.check_text!(jamo, "t") },
          "putegc" => -> { plane.call.putegc(marks) },
          "Cell.new" => -> { Notcurses::Cell.new(egc: marks) },
          "set_base" => -> { plane.call.set_base(egc: marks) },
          "putc" => -> { plane.call.putc(tampered) },
          "bytesize" => -> { plane.call.putc(liar) },
          "hline" => -> { plane.call.hline(tampered, 2) },
          "polyfill" => -> { plane.call.polyfill(tampered, y: 0, x: 0) },
          "Reader" => -> { Notcurses::Reader.new(plane.call).write("ab" + jamo) },
          "Selector" => -> { Notcurses::Selector.new(plane.call, items: ["a"], title: joined + "a") },
          "MultiSelector" => -> { Notcurses::MultiSelector.new(plane.call, items: [[joined + "a", "b", false]]) },
          "Tabbed" => -> { Notcurses::Tabbed.new(plane.call).tap { |t| t.add(jamo) { nil } }.redraw },
          "Menu" => -> { Notcurses::Menu.new(nc.stdplane, sections: [{ name: "a", items: [jamo] }]).unroll(0) },
          "Plot" => -> { Notcurses::Plot.new(plane.call, title: jamo, label_ticks: true).add_sample(0, 1) },
          "putstr al limite" => -> { plane.call.putstr("\u1100" * 5_592_405) },
          "Selector al limite" => -> { Notcurses::Selector.new(plane.call, items: ["a"], title: joined) } }.each do |name, call|
          begin
            call.call
            puts "#{name}: accettato"
          rescue ArgumentError => e
            puts "#{name}: ArgumentError #{e.message[/egcpool.*16 MiB/]}"
          end
        end
      end
      puts "fine"
    RUBY
    out, status, timed_out = NcHelpers.run_child(script, timeout: 180, env: {"TERM" => "xterm-256color"})
    out = out.dup.force_encoding(Encoding::UTF_8)
    expect(timed_out).to be(false), out[0, 2000]
    expect([status.termsig, status.exitstatus]).to eq([nil, 0]), out[0, 2000]
    rejected = %w[putstr puttext check_text! putegc Cell.new set_base putc bytesize hline polyfill Reader Selector MultiSelector
      Tabbed Menu Plot]
    rejected.each { |name| expect(out).to match(/^#{Regexp.escape(name)}: ArgumentError egcpool.*16 MiB$/) }
    expect(out).to include("putstr al limite: accettato", "Selector al limite: accettato", "fine")
  end

  it "Cell.new accetta 16 MiB - 1 byte e rifiuta un byte in più, senza guardare i grapheme (ICH-794)" do
    expect(Notcurses::Cell.new(egc: "a" + "\u0301" * 8_388_607).egc.bytesize).to eq(16_777_215)
    expect { Notcurses::Cell.new(egc: "\u00E9" + "\u0301" * 8_388_607) }
      .to raise_error(ArgumentError, /16777216 byte.*egcpool.*16 MiB/)
    expect { Notcurses::Cell.new(egc: "a" * 16_777_216) }.to raise_error(ArgumentError, /egcpool/)
  end

  # Con un limite piccolo nessun pezzo arriva all'egcpool oltre quello vero: le spec non possono terminare il processo.
  # Per i pezzi il limite è almeno 15 byte, la lunghezza massima della sonda di Plane#piece_ends_at?.
  describe "con un limite simulato" do
    before(:all) { @nc = NcHelpers.open_context }
    after(:all) { @nc&.close }

    let(:nc) { @nc }

    def limit(bytes) = stub_const("Notcurses::Util::MAX_EGC_BYTES", bytes)

    def with_plane(rows: 4, cols: 20)
      plane = nc.stdplane.create_child(rows: rows, cols: cols, y: 1, x: 1)
      yield plane
    ensure
      plane.family_destroy if plane && !plane.closed?
    end

    # utf8_egc_len confronta ogni carattere con il primo del pezzo (egcpool.h:123): dopo U+0600 (Prepend) il C unisce
    # tutte le lettere in un pezzo, che per Ruby sono grapheme corti nello stesso segmento.
    it "putstr e check_text! trovano il pezzo lungo dopo altri pezzi, e il piano non cambia (ICH-794)", :aggregate_failures do
      limit(16)
      with_plane do |p|
        NcHelpers.occupy_row(p, 0, cursor: [0, 0])
        before = NcHelpers.plane_snapshot(p)
        ["漢字\u0600aaaaaaaaaaaaaaa", "漢字é#{"\u1100" * 6}"].each do |text|
          expect { p.putstr(text, y: 0, x: 0) }.to raise_error(ArgumentError, /egcpool.*16 MiB/)
          expect { p.check_text!(text, "t") }.to raise_error(ArgumentError, /egcpool/)
        end
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    it "un testo più lungo del limite si scrive se ogni pezzo sta nel limite (ICH-794)", :aggregate_failures do
      limit(16)
      with_plane do |p|
        expect(p.putstr("漢字漢字é#{"\u1100" * 5}", y: 0, x: 0)).to eq(11)
        expect(p.putstr("a" * 20, y: 1, x: 0)).to eq(20)
        expect(p.puttext("漢字漢字 漢字漢字é", y: 2)).to be_positive
      end
    end

    it "puttext rifiuta il pezzo lungo di una riga prima di scrivere le altre (ICH-794)" do
      limit(16)
      with_plane do |p|
        before = NcHelpers.plane_snapshot(p)
        expect { p.puttext("uno\n漢字\u0600aaaaaaaaaaaaaaa\ndue", y: 0) }.to raise_error(ArgumentError, /egcpool.*16 MiB/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    it "Reader#write rifiuta il pezzo lungo prima di scrivere il testo che lo precede (ICH-794)", :aggregate_failures do
      limit(16)
      with_plane do |p|
        Notcurses::Reader.open(p) do |reader|
          reader.write("x漢字漢字é")
          before = [reader.contents, NcHelpers.plane_snapshot(p)]
          expect { reader.write("ab#{"\u1100" * 6}") }.to raise_error(ArgumentError, /egcpool.*16 MiB/)
          expect([reader.contents, NcHelpers.plane_snapshot(p)]).to eq(before)
        end
      end
    end

    # I controlli dividono un testo lungo su un piano temporaneo: l'egcpool del piano resta com'era.
    it "un testo lungo rifiutato non fa crescere l'egcpool del piano (ICH-794)", :aggregate_failures do
      limit(20_000)
      long = "\u1100" * 7_000              # 21.000 byte: oltre il limite
      valid = "a" + "\u0301" * 5_000       # 10.001 byte, un pezzo valido
      divided = "\u1100\u1161\u11A8" + "\u0301" * 5_000 # un grapheme che notcurses divide, con un pezzo largo 0
      poolsize = ->(p) { p.send(:internals, p.to_ptr)[:poolsize] }
      calls = {
        "check_text! limite" => ->(p) { p.check_text!(long, "t") },
        "putstr limite" => ->(p) { p.putstr(long, y: 0, x: 0) },
        "puttext limite dopo una riga valida" => ->(p) { p.puttext("#{valid}\n#{long}", y: 0) },
        "check_text! largo 0" => ->(p) { p.check_text!("#{valid}\u3164", "t") },
        "putstr largo 0" => ->(p) { p.putstr("#{valid}\u3164", y: 0, x: 0) },
        "putegc diviso" => ->(p) { p.putegc(divided) },
        "set_base diviso" => ->(p) { p.set_base(egc: divided) },
        "Menu largo 0" => ->(p) { Notcurses::Menu.new(p, sections: [{name: "#{valid}\u3164", items: ["x"]}]) }
      }
      calls.each do |name, call|
        with_plane do |p|
          expect { call.call(p) }.to raise_error(StandardError) { |e| expect([ArgumentError, Notcurses::CellError]).to include(e.class), name }
          expect(poolsize.call(p)).to eq(0), name
        end
      end
      # nccell_prime carica sul piano il primo pezzo (la scrittura vera); i pezzi del messaggio no
      with_plane do |p|
        expect { p.putc(Notcurses::Cell.new(egc: divided)) }.to raise_error(Notcurses::CellError, /largo 0/)
        expect(poolsize.call(p)).to be <= 8192
      end
      # un testo lungo di segmenti corti si misura sul piano: al più il primo blocco dell'egcpool (egcpool.h:35)
      with_plane do |p|
        expect { p.putstr("a#{"\u0301" * 4_095}\u3164", y: 0, x: 0) }.to raise_error(ArgumentError, /larghezza zero/)
        expect(poolsize.call(p)).to be <= 8192
      end
      with_plane do |p|
        Notcurses::Reader.open(p) do |reader|
          expect { reader.write(long) }.to raise_error(ArgumentError, /egcpool/)
          expect(poolsize.call(p)).to eq(0)
        end
      end
    end

    # Una Cell non congelata con una String che mente sulla lunghezza saltava la prova di Plane#rehearse!.
    it "una Cell alterata non salta la prova di scrittura: con l'egcpool pieno il piano non cambia (ICH-794)", :aggregate_failures do
      with_plane do |p|
        NcHelpers.fill_egcpool(p, ys: [0])
        NcHelpers.occupy_row(p, 2)
        # 5,5 MB: con i 6 MB della riga 0 entra la copia temporanea, la scrittura no
        cell = NcHelpers.unfrozen_cell(Notcurses::Cell.new(egc: "x"))
        cell.instance_variable_set(:@egc, Class.new(String) { def bytesize = 1 }.new(NcHelpers.big_egc("c")[0, 1 + 1_375_000]))
        before = NcHelpers.plane_snapshot(p)
        {putc: -> { p.putc(cell, y: 2, x: 0) }, hline: -> { p.hline(cell, 2, y: 2, x: 0) },
         polyfill: -> { p.polyfill(cell, y: 3, x: 0) }}.each do |name, write|
          expect { write.call }.to raise_error(Notcurses::PlaneError) { |e|
            expect(e.message).to match(/egcpool/), name.to_s
            expect(e.message.bytesize).to be < 300, name.to_s
          }
          expect(NcHelpers.plane_snapshot(p)).to eq(before), name.to_s
        end
      end
    end

    # La forma NFC di U+0344 (2 byte) è U+0308 U+0301 (4 byte): può superare il limite quando l'EGC ci sta.
    it "CellError consiglia la forma composta solo se sta nel limite (ICH-794)", :aggregate_failures do
      cell = Notcurses::Cell.new(egc: "\u1100\u1161\u11A8" + "\u0344" * 4) # 17 byte, 19 in NFC
      with_plane do |p|
        limit(19)
        expect { p.putc(cell) }.to raise_error(Notcurses::CellError, /usa la forma composta/)
        limit(18)
        expect { p.putc(cell) }.to raise_error(Notcurses::CellError) { |e| expect(e.message).not_to include("composta") }
      end
    end

    # I widget contano il testo intero, con 2 byte di margine per gli spazi che il C aggiunge (selector.c:103, 718).
    describe "testi dei widget: al più il limite - 2 byte" do
      let(:fits) { "é" * 3 }       # 6 byte
      let(:long) { "é" * 3 + "a" } # 7 byte

      def rejected = raise_error(ArgumentError, /supera 6 byte.*egcpool.*16 MiB/)

      before { limit(8) }

      it "Selector e MultiSelector (ICH-794)", :aggregate_failures do
        with_plane do |p|
          %i[title secondary footer].each do |field|
            expect { Notcurses::Selector.new(p, items: ["a"], **{field => long}) }.to rejected
            expect { Notcurses::MultiSelector.new(p, items: ["a"], **{field => long}) }.to rejected
          end
          expect { Notcurses::Selector.new(p, items: [["a", long]]) }.to rejected
          expect { Notcurses::MultiSelector.new(p, items: [[long, "a", false]]) }.to rejected
          Notcurses::Selector.open(p, items: [[fits, fits]], title: fits, secondary: fits, footer: fits) do |sel|
            expect { sel.add_item(long) }.to rejected
            expect(sel.selected).to eq(fits)
          end
        end
      end

      it "Tabbed (ICH-794)", :aggregate_failures do
        with_plane do |p|
          expect { Notcurses::Tabbed.new(p, separator: long) }.to rejected
          Notcurses::Tabbed.open(p, separator: fits) do |tabbed|
            tab = tabbed.add(fits) { nil }
            expect { tabbed.add(long) { nil } }.to rejected
            expect { tabbed.separator = long }.to rejected
            expect { tab.name = long }.to rejected
            expect(tab.name).to eq(fits)
          end
        end
      end

      it "Menu e Plot (ICH-794)", :aggregate_failures do
        expect { Notcurses::Menu.new(nc.stdplane, sections: [{name: "a", items: [long]}]) }.to rejected
        Notcurses::Menu.open(nc.stdplane, sections: [{name: "a", items: [fits]}]) { |menu| expect(menu.unroll(0)).to be(true) }
        with_plane do |p|
          expect { Notcurses::Plot.new(p, title: long) }.to rejected
          Notcurses::Plot.open(p, title: fits, label_ticks: true) { |plot| expect { plot.add_sample(0, 1) }.not_to raise_error }
        end
      end
    end
  end
end
