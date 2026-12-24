# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/egcpool.h, notcurses/src/lib/egcpool.c
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# ICH-794: a piece of 16 MiB or more (with the final NUL, more than
# POOL_MAXIMUM_BYTES, egcpool.h:36 and 61-63) does not fit in the egcpool, and
# with the pool empty egcpool_stash reads pool->pool NULL (egcpool.c:50-66):
# SIGSEGV. The wrapper rejects it with ArgumentError before the C call.
RSpec.describe "limit of the egcpool (16 MiB)" do
  # In a child process, with the timeout (rule 11): before the fix the first case terminates the process.
  it "no text over the limit terminates the process: ArgumentError from every method (ICH-794)", :aggregate_failures do
    script = <<~'RUBY'
      require 'notcurses'
      Process.setrlimit(:CORE, 0) # a crash leaves no core dump
      $stdout.sync = true
      Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                              drain_input: true) do |nc|
        max = (1 << 24) - 1
        jamo = "\u1100" * 5_592_406     # max + 3 bytes, a piece of width 2, without characters of width 0
        marks = "\u00E9" + "\u0301" * 8_388_607 # max + 1 byte, a piece of width 1
        joined = "\u200D" + "a" * (max - 5)     # max - 2 bytes: with the spaces of " %s " the C code loads max bytes
        # Cells built without Cell.new and frozen: Cell.own! returns them, only Cell#load_into stops them
        forge = lambda do |egc|
          Notcurses::Cell.allocate.tap do |cell|
            model = Notcurses::Cell.new(egc: "x")
            model.instance_variables.each { |ivar| cell.instance_variable_set(ivar, model.instance_variable_get(ivar)) }
            cell.instance_variable_set(:@egc, egc)
          end.freeze
        end
        tampered = forge.call(marks)
        liar = forge.call(Class.new(String) { def bytesize = 1 }.new(marks)) # lies about its length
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
          "putstr at the limit" => -> { plane.call.putstr("\u1100" * 5_592_405) },
          "Selector at the limit" => -> { Notcurses::Selector.new(plane.call, items: ["a"], title: joined) } }.each do |name, call|
          begin
            call.call
            puts "#{name}: accepted"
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
    expect(out).to include("putstr at the limit: accepted", "Selector at the limit: accepted", "fine")
  end

  it "Cell.new accepts 16 MiB - 1 byte and rejects one more byte, without looking at the graphemes (ICH-794)" do
    expect(Notcurses::Cell.new(egc: "a" + "\u0301" * 8_388_607).egc.bytesize).to eq(16_777_215)
    expect { Notcurses::Cell.new(egc: "\u00E9" + "\u0301" * 8_388_607) }
      .to raise_error(ArgumentError, /16777216 byte.*egcpool.*16 MiB/)
    expect { Notcurses::Cell.new(egc: "a" * 16_777_216) }.to raise_error(ArgumentError, /egcpool/)
  end

  # With a small limit no piece reaches the egcpool beyond the real one: the specs cannot terminate the process. For the
  # pieces the limit is at least 15 bytes, the maximum length of the probe of Plane#piece_ends_at?.
  describe "with a simulated limit" do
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

    # utf8_egc_len compares each character with the first one of the piece (egcpool.h:123): after U+0600 (Prepend) the C
    # code joins all the letters into one piece, and for Ruby they are short graphemes in the same segment.
    it "putstr and check_text! find the long piece after other pieces, and the plane does not change (ICH-794)", :aggregate_failures do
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

    it "a text longer than the limit is written if each piece is within the limit (ICH-794)", :aggregate_failures do
      limit(16)
      with_plane do |p|
        expect(p.putstr("漢字漢字é#{"\u1100" * 5}", y: 0, x: 0)).to eq(11)
        expect(p.putstr("a" * 20, y: 1, x: 0)).to eq(20)
        expect(p.puttext("漢字漢字 漢字漢字é", y: 2)).to be_positive
      end
    end

    it "puttext rejects the long piece of a line before it writes the other lines (ICH-794)" do
      limit(16)
      with_plane do |p|
        before = NcHelpers.plane_snapshot(p)
        expect { p.puttext("uno\n漢字\u0600aaaaaaaaaaaaaaa\ndue", y: 0) }.to raise_error(ArgumentError, /egcpool.*16 MiB/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    it "Reader#write rejects the long piece before it writes the text that precedes it (ICH-794)", :aggregate_failures do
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

    # The checks split a long text on a temporary plane: the egcpool of the plane stays as it was.
    it "a rejected long text does not make the egcpool of the plane grow (ICH-794)", :aggregate_failures do
      limit(20_000)
      long = "\u1100" * 7_000              # 21,000 bytes: over the limit
      valid = "a" + "\u0301" * 5_000       # 10,001 bytes, a valid piece
      divided = "\u1100\u1161\u11A8" + "\u0301" * 5_000 # a grapheme that notcurses splits, with a piece of width 0
      poolsize = ->(p) { p.send(:internals, p.to_ptr)[:poolsize] }
      calls = {
        "check_text! limit" => ->(p) { p.check_text!(long, "t") },
        "putstr limit" => ->(p) { p.putstr(long, y: 0, x: 0) },
        "puttext limit after a valid line" => ->(p) { p.puttext("#{valid}\n#{long}", y: 0) },
        "check_text! 0 columns wide" => ->(p) { p.check_text!("#{valid}\u3164", "t") },
        "putstr 0 columns wide" => ->(p) { p.putstr("#{valid}\u3164", y: 0, x: 0) },
        "putegc split" => ->(p) { p.putegc(divided) },
        "set_base split" => ->(p) { p.set_base(egc: divided) },
        "Menu 0 columns wide" => ->(p) { Notcurses::Menu.new(p, sections: [{name: "#{valid}\u3164", items: ["x"]}]) }
      }
      calls.each do |name, call|
        with_plane do |p|
          expect { call.call(p) }.to raise_error(StandardError) { |e| expect([ArgumentError, Notcurses::CellError]).to include(e.class), name }
          expect(poolsize.call(p)).to eq(0), name
        end
      end
      # nccell_prime loads the first piece on the plane (the real write); the pieces of the message are not loaded there
      with_plane do |p|
        expect { p.putc(Notcurses::Cell.new(egc: divided)) }.to raise_error(Notcurses::CellError, /0 columns wide/)
        expect(poolsize.call(p)).to be <= 8192
      end
      # a long text of short segments is measured on the plane: at most the first block of the egcpool (egcpool.h:35)
      with_plane do |p|
        expect { p.putstr("a#{"\u0301" * 4_095}\u3164", y: 0, x: 0) }.to raise_error(ArgumentError, /zero-width/)
        expect(poolsize.call(p)).to be <= 8192
      end
      with_plane do |p|
        Notcurses::Reader.open(p) do |reader|
          expect { reader.write(long) }.to raise_error(ArgumentError, /egcpool/)
          expect(poolsize.call(p)).to eq(0)
        end
      end
    end

    # A Cell that is not frozen, with a String that lies about its length, skipped the rehearsal of Plane#rehearse!.
    it "a tampered Cell does not skip the write rehearsal: with the egcpool full the plane does not change (ICH-794)", :aggregate_failures do
      with_plane do |p|
        NcHelpers.fill_egcpool(p, ys: [0])
        NcHelpers.occupy_row(p, 2)
        # 5.5 MB: with the 6 MB of row 0 the temporary copy fits, the write does not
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

    # The NFC form of U+0344 (2 bytes) is U+0308 U+0301 (4 bytes): it can exceed the limit when the EGC fits.
    it "CellError suggests the composed form only if it is within the limit (ICH-794)", :aggregate_failures do
      cell = Notcurses::Cell.new(egc: "\u1100\u1161\u11A8" + "\u0344" * 4) # 17 bytes, 19 in NFC
      with_plane do |p|
        limit(19)
        expect { p.putc(cell) }.to raise_error(Notcurses::CellError, /use the composed form/)
        limit(18)
        expect { p.putc(cell) }.to raise_error(Notcurses::CellError) { |e| expect(e.message).not_to include("composed") }
      end
    end

    # The widgets count the whole text, with a margin of 2 bytes for the spaces that the C code adds (selector.c:103,
    # 718).
    describe "texts of the widgets: at most the limit - 2 bytes" do
      let(:fits) { "é" * 3 }       # 6 bytes
      let(:long) { "é" * 3 + "a" } # 7 bytes

      def rejected = raise_error(ArgumentError, /exceeds 6 bytes.*egcpool.*16 MiB/)

      before { limit(8) }

      it "Selector and MultiSelector (ICH-794)", :aggregate_failures do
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

      it "Menu and Plot (ICH-794)", :aggregate_failures do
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
