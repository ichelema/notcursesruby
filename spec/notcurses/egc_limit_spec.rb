# frozen_string_literal: true

require "tempfile"
require_relative "../support/nc_helpers"

# ICH-794: a piece of 16 MiB or more (with the final NUL, more than
# POOL_MAXIMUM_BYTES, egcpool.h:36 and 61-63) does not fit in the egcpool, and
# with the pool empty egcpool_stash reads pool->pool NULL (egcpool.c:50-66):
# SIGSEGV. The wrapper rejects it with ArgumentError before the C call.
RSpec.describe "limit of the egcpool (16 MiB)" do
  before(:all) { @nc = NcHelpers.open_context }
  after(:all) { @nc&.close }

  let(:nc) { @nc }

  def with_plane(rows: 4, cols: 20)
    plane = nc.stdplane.create_child(rows: rows, cols: cols, y: 1, x: 1)
    yield plane
  ensure
    plane.family_destroy if plane && !plane.closed?
  end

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

  # ICH-806: egcpool_grow doubles the pool until the added part alone contains the EGC (egcpool.h:55-60): from a pool of
  # 8 MiB an EGC of 8 MiB or more asked for 32 MiB, over the limit, even with the room for it.
  describe "with an EGC of 8 MiB or more (ICH-806)" do
    # The first such write also makes the pool of the frame grow: these examples count the loads after it.
    before(:all) { @nc.stdplane.create_child(rows: 1, cols: 1).tap { |p| p.putstr("b#{"\u{1D167}" * 2_250_000}") }.close }

    let(:six) { NcHelpers.big_egc("a") }
    let(:nine) { marked("b", 2_250_000) }

    def marked(base, marks) = "#{base}#{"\u{1D167}" * marks}"

    # [size, bytes used] of the egcpool of plane.
    def pool(plane) = plane.send(:internals, plane.to_ptr).then { |st| [st[:poolsize], st[:poolused]] }

    # The writes that keep a single copy of the EGC in the pool, in cell (0, 0) or in the base.
    def single_copy_writes(egc)
      {
        putstr: ->(p) { p.putstr(egc, y: 0, x: 0) },
        printf: ->(p) { p.printf("%s", egc, y: 0, x: 0) },
        puttext: ->(p) { p.puttext(egc, y: 0) },
        putegc: ->(p) { p.putegc(egc, y: 0, x: 0) },
        gradient: ->(p) { p.gradient(egc, 0, 0, 0, 0, y: 0, x: 0, rows: 1, cols: 1) },
        set_base: ->(p) { p.set_base(egc: egc) }
      }
    end

    it "is written next to an EGC of 6 MB (before: PlaneError, no room)", :aggregate_failures do
      single_copy_writes(nine).each do |name, write|
        with_plane do |p|
          p.putstr(six, y: 1, x: 0)
          write.call(p)
          written = (name == :set_base) ? p.base : p.at(y: 0, x: 0)
          expect(written.egc == nine).to be(true), name.to_s # without the EGCs in the message
          expect(p.at(y: 1, x: 0).egc == six).to be(true), name.to_s
          expect(pool(p)).to eq([1 << 24, six.bytesize + nine.bytesize + 2]), name.to_s
        end
      end
    end

    it "is written in a pool of 8 MiB that has become empty (before: PlaneError)", :aggregate_failures do
      with_plane do |p|
        p.putstr(six, y: 0, x: 0)
        p.putstr(" ", y: 0, x: 0)
        expect(pool(p)).to eq([1 << 23, 0])
        expect(p.putstr(nine, y: 1, x: 0)).to eq(1)
        expect(pool(p)).to eq([1 << 24, nine.bytesize + 1])
      end
    end

    # The wrapper reads the cells that the write changes: the copy of an EGC of 3 MB takes the pool from 4 to 8 MiB
    # after the start of the write.
    it "is written over an EGC of 3 MB, or next to it with gradient (before: PlaneError)", :aggregate_failures do
      three = marked("c", 750_000)
      {putstr: 0, putegc: 0, gradient: 1}.each do |name, x|
        with_plane do |p|
          p.putstr(three, y: 0, x: x)
          expect(pool(p)[0]).to eq(1 << 22), name.to_s
          single_copy_writes(nine).fetch(name).call(p)
          expect(p.at(y: 0, x: 0).egc == nine).to be(true), name.to_s
        end
      end
    end

    # With the NUL, 8 MiB is the longest EGC that the doubling from 8 to 16 MiB contains.
    it "starts from 8 MiB without the NUL: a shorter EGC needs no help", :aggregate_failures do
      [["a\u0301", 8_388_607, 0], ["é\u0301", 8_388_608, 2]].each do |base, bytes, loads|
        egc = marked(base, 2_097_151)
        with_plane do |p|
          p.putstr(six, y: 1, x: 0)
          count = 0
          allow(Notcurses::FFI).to receive(:nccell_load).and_wrap_original { |load, *args| load.call(*args).tap { count += 1 } }
          expect(p.putstr(egc, y: 0, x: 0)).to eq(1)
          expect([egc.bytesize, count]).to eq([bytes, loads])
        end
      end
    end

    it "loads nothing in a pool that is empty or already at 16 MiB, or for a short text", :aggregate_failures do
      with_plane do |p|
        expect(Notcurses::FFI).not_to receive(:nccell_load)
        expect(p.putstr(nine, y: 0, x: 0)).to eq(1)
        expect(p.putstr(marked("c", 2_250_000), y: 0, x: 0)).to eq(1)
        expect(p.putstr("e\u0301abc", y: 1, x: 0)).to eq(4)
      end
    end

    it "the growth of the pool changes neither the cells, the cursor and the base nor the bytes used", :aggregate_failures do
      [six, " "].each do |last|
        with_plane do |p|
          p.set_base(egc: "é\u0301\u0301", styles: :bold)
          p.putstr(six, y: 1, x: 0)
          p.putstr(last, y: 1, x: 0)
          before = [NcHelpers.plane_snapshot(p), p.base, pool(p)[1]]
          p.send(:grow_pool!, p.to_ptr, nine)
          expect(pool(p)[0]).to eq(1 << 24)
          expect([NcHelpers.plane_snapshot(p), p.base, pool(p)[1]] == before).to be(true)
        end
      end
    end

    it "without room in 16 MiB raises PlaneError, and the plane does not change", :aggregate_failures do
      with_plane(rows: 3, cols: 8) do |p|
        p.set_base(egc: ".", styles: :bold)
        NcHelpers.fill_egcpool(p, ys: [1, 2])
        NcHelpers.occupy_row(p, 0)
        before = [NcHelpers.plane_snapshot(p), p.base]
        writes = single_copy_writes(nine)
        writes[:wide] = ->(plane) { plane.putstr(marked("漢", 2_250_000), y: 0, x: 3) }
        writes.each do |name, write|
          expect { write.call(p) }.to raise_error(Notcurses::PlaneError, /egcpool of the plane \(16 MiB\) has no room for/), name.to_s
          expect([NcHelpers.plane_snapshot(p), p.base] == before).to be(true), name.to_s
        end
      end
    end

    # A write with a Cell keeps at least two copies of the EGC in the pool.
    it "with a Cell raises PlaneError even on an empty plane, and the message speaks of the copies", :aggregate_failures do
      cell = Notcurses::Cell.new(egc: nine)
      {
        putc: ->(p) { p.putc(cell, y: 0, x: 0) },
        hline: ->(p) { p.hline(cell, 1, y: 0, x: 0) },
        polyfill: ->(p) { p.polyfill(cell, y: 0, x: 0) },
        gradient: ->(p) { p.gradient(nine, 0, 0, 0, 0, rows: 1, cols: 2) }
      }.each do |name, write|
        [nil, six].each do |other|
          with_plane do |p|
            p.putstr(other, y: 1, x: 0) if other
            before = NcHelpers.plane_snapshot(p)
            expect { write.call(p) }.to raise_error(Notcurses::PlaneError, /egcpool .* has no room for every copy of "b/), name.to_s
            expect(NcHelpers.plane_snapshot(p) == before).to be(true), name.to_s
          end
        end
      end
    end

    it "without the private fields the write fails as before, and the plane does not change", :aggregate_failures do
      with_plane do |p|
        p.putstr(six, y: 1, x: 0)
        before = NcHelpers.plane_snapshot(p)
        allow(p).to receive(:internals).and_return(nil)
        expect { p.putstr(nine, y: 0, x: 0) }.to raise_error(Notcurses::PlaneError, /egcpool/)
        expect(NcHelpers.plane_snapshot(p) == before).to be(true)
      end
    end

    # The exception arrives when the C code returns, like that of a trap handler or of Timeout.
    it "an exception during the growth leaves no temporary EGC in the pool", :aggregate_failures do
      with_plane do |p|
        p.putstr(six, y: 1, x: 0)
        [1, 2].each do |at|
          count = 0
          allow(Notcurses::FFI).to receive(:nccell_load).and_wrap_original do |load, *args|
            load.call(*args).tap { raise "boom" if (count += 1) == at }
          end
          p.erase
          p.putstr(six, y: 1, x: 0) # again a pool of 8 MiB
          expect { p.putstr(nine, y: 0, x: 0) }.to raise_error(RuntimeError, "boom")
          expect(pool(p)).to eq([1 << 24, six.bytesize + 1])
        end
      end
    end

    # In a child process, with the timeout (rule 11): with a direct release of the temporary EGCs the process ends with
    # SIGABRT or SIGSEGV, because the handler has freed the pool.
    it "a trap handler that erases the plane during the growth does not end the process", :aggregate_failures do
      script = <<~'RUBY'
        require 'notcurses'
        Process.setrlimit(:CORE, 0)
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                drain_input: true) do |nc|
          mark = "\u{1D167}"
          $at = $calls = 0
          nc.stdplane.putstr("b#{mark * 2_250_000}", y: 0, x: 0) # the pool of the frame grows here
          Notcurses::FFI.singleton_class.prepend(Module.new do
            def nccell_load(*args)
              super.tap { Process.kill('USR1', Process.pid) if ($calls += 1) == $at }
            end
          end)
          [1, 2].each do |at|
            plane = nc.stdplane.create_child(rows: 2, cols: 4)
            plane.putstr("a#{mark * 1_500_000}", y: 1, x: 0)
            erased = 0
            trap('USR1') { erased += 1; plane.erase }
            $calls = 0
            $at = at
            plane.putstr("b#{mark * 2_250_000}", y: 0, x: 0)
            puts "#{at}: erased #{erased}, #{plane.at(y: 0, x: 0).egc.bytesize} bytes"
          end
        end
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 60, env: {"TERM" => "xterm-256color"})
      expect(timed_out).to be(false), out[0, 2000]
      expect([status.termsig, status.exitstatus]).to eq([nil, 0]), out[0, 2000]
      expect(out).to eq("1: erased 1, 9000001 bytes\n2: erased 1, 9000001 bytes\n")
    end
  end

  # With a small limit no piece reaches the egcpool beyond the real one: the specs cannot terminate the process. For the
  # pieces the limit is at least 15 bytes, the maximum length of the probe of Plane#piece_ends_at?.
  describe "with a simulated limit" do
    def limit(bytes) = stub_const("Notcurses::Util::MAX_EGC_BYTES", bytes)

    # U+0897 is a combining mark since Unicode 16: the C code joins the marks to the "a", and for Ruby 3.1-3.4 they are
    # short graphemes in the same segment.
    it "putstr and check_text! find the long piece after other pieces, and the plane does not change (ICH-794)", :aggregate_failures do
      limit(16)
      with_plane do |p|
        NcHelpers.occupy_row(p, 0, cursor: [0, 0])
        before = NcHelpers.plane_snapshot(p)
        ["漢字a#{"\u0897" * 8}", "漢字é#{"\u1100" * 6}"].each do |text|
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
        expect(p.putstr("漢字\u0600aaaaaaaaaaaaaaa", y: 3, x: 0)).to eq(19) # before ICH-795 it had a piece of 17 bytes
      end
    end

    it "puttext rejects the long piece of a line before it writes the other lines (ICH-794)" do
      limit(16)
      with_plane do |p|
        before = NcHelpers.plane_snapshot(p)
        expect { p.puttext("uno\n漢字a#{"\u0897" * 8}\ndue", y: 0) }.to raise_error(ArgumentError, /egcpool.*16 MiB/)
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

# ICH-806, verify of PR #118: the render copies the EGCs of the frame into a pool of the context (render.c:1525), which
# grows in the same way: the write of 9 MB succeeded and the screen lost the character, without an error. A new context
# for each example: that pool lives as long as the context.
RSpec.describe "a frame with an EGC of 8 MiB or more (ICH-806)" do
  let(:six) { NcHelpers.big_egc("a") }
  let(:nine) { "b#{"\u{1D167}" * 2_250_000}" }

  let(:wide) { "漢#{"\u{1D167}" * 2_250_000}" }

  # The text that the last draw of wide has written after it in the output file, without the escape sequences.
  def after_wide(file)
    out = File.binread(file.path).force_encoding(Encoding::UTF_8)
    out.rpartition("漢").last.gsub(/\e\[[\d;:]*[A-Za-z]/, "").delete("\u{1D167}")
  end

  # [size, bytes used] of the egcpool of the last frame.
  def frame_pool(nc) = nc.frame_pool.then { |pool| [pool[:poolsize], pool[:poolused]] }

  # A lambda that returns the calls of ncpile_render since its last call.
  def count_renders
    renders = 0
    allow(Notcurses::FFI).to receive(:ncpile_render).and_wrap_original { |render, *args| render.call(*args).tap { renders += 1 } }
    -> { renders.tap { renders = 0 } }
  end

  # A plane of 2 rows at (1, 1) of a new context.
  def with_plane
    NcHelpers.open_context { |nc| yield nc, nc.stdplane.create_child(rows: 2, cols: 4, y: 1, x: 1) }
  end

  it "shows it below an EGC of 6 MB, in the same frame or in the next one (before: an empty cell)", :aggregate_failures do
    2.times do |renders|
      with_plane do |nc, p|
        p.putstr(six, y: 0, x: 0)
        renders.times { nc.render }
        p.putstr(nine, y: 1, x: 0)
        nc.render
        expect([nc.at(1, 1).egc == six, nc.at(2, 1).egc == nine]).to eq([true, true]), "#{renders} renders before"
      end
    end
  end

  it "shows it also if it was written first, or as the base of a plane (before: an empty cell)", :aggregate_failures do
    with_plane do |nc, p|
      p.putstr(nine, y: 1, x: 0)
      p.putstr(six, y: 0, x: 0)
      nc.render
      expect(nc.at(2, 1).egc == nine).to be(true)
      p.erase
      p.putstr(six, y: 0, x: 0)
      nc.stdplane.create_child(rows: 1, cols: 1, y: 2, x: 1).set_base(egc: nine)
      nc.render
      expect(nc.at(2, 1).egc == nine).to be(true)
    end
  end

  # The search for room starts from the end of the last EGC written (egcpool.c:56-97): the 6 MB went to the middle of the
  # pool, between two free pieces of less than 9 MB.
  it "shows it after a frame that has left the free room in two pieces (before: an empty cell)", :aggregate_failures do
    [500_000, 750_000, 1_250_000].each do |marks|
      with_plane do |nc, p|
        p.putstr(nine, y: 1, x: 0)
        p.erase
        p.putstr("c#{"\u{1D167}" * marks}", y: 0, x: 0)
        nc.render
        p.erase
        nc.render
        p.putstr(six, y: 0, x: 0)
        p.putstr(nine, y: 1, x: 0)
        nc.render
        expect([nc.at(1, 1).egc == six, nc.at(2, 1).egc == nine]).to eq([true, true]), "#{marks} marks before"
      end
    end
  end

  # The render copies the new EGC before it releases the old one, if the old one is in a row below or is another long EGC
  # of the frame.
  it "shows it if the frame before had another one, in Context#render and in Plane#render_pile", :aggregate_failures do
    with_plane do |nc, p|
      p.putstr(nine, y: 1, x: 0)
      nc.render
      p.move(0, 1)
      nc.render
      expect(nc.at(1, 1).egc == nine).to be(true)
      nc.create_pile(rows: 2, cols: 4) do |root|
        root.putstr("漢#{"\u{1D167}" * 2_250_000}", y: 0, x: 0)
        root.putstr("e\u0301\u0301", y: 1, x: 0)
        root.render_pile
        expect(nc.at(0, 0).egc == root.at(y: 0, x: 0).egc).to be(true)
        expect(nc.at(1, 0).egc).to eq("e\u0301\u0301")
      end
    end
  end

  it "draws a second time only if a cell is lost, and not again while the same cell finds no room", :aggregate_failures do
    with_plane do |nc, p|
      count = count_renders
      p.putstr(six, y: 0, x: 0)
      p.putstr(nine, y: 1, x: 0)
      p.putstr("漢", y: 0, x: 1)
      nc.render
      expect(count.call).to eq(1)
      third = nc.stdplane.create_child(rows: 1, cols: 1, y: 4, x: 0).putstr(six, y: 0, x: 0) # 21 MB on the screen
      expect(third).to eq(1)
      nc.render
      expect(count.call).to eq(2)
      2.times { nc.render }
      expect(count.call).to eq(2)
      expect([nc.at(1, 1).egc == six, nc.at(2, 1).egc == nine, nc.at(4, 0).egc]).to eq([true, true, ""])
      p.putstr(" ", y: 0, x: 0)
      nc.render
      expect([nc.at(2, 1).egc == nine, nc.at(4, 0).egc == six]).to eq([true, true])
    end
  end

  # Every EGC of more than 4 bytes changes the bytes used and moves the search for room (egcpool.c:20-22), and with that
  # the same loss looked like a new one: 15 MB written again for each frame of an animation.
  it "over 16 MiB does not draw twice a frame that changes another EGC, and still finds the room that comes back", :aggregate_failures do
    with_plane do |nc, p|
      count = count_renders
      p.putstr(six, y: 0, x: 0)
      p.putstr(nine, y: 1, x: 0)
      third, spin = [3, 5].map { |y| nc.stdplane.create_child(rows: 1, cols: 2, y: y, x: 0) }
      third.putstr(six, y: 0, x: 0) # 21 MB on the screen
      nc.render
      count.call
      8.times do |i|
        spin.putstr("#{(100 + i).chr}#{"\u{1D167}" * 25_000}", y: 0, x: 0) # 100 KB: 8 of them would divide the free room
        nc.render
      end
      spin.putstr("e\u0301\u0301", y: 0, x: 0)
      nc.render
      expect(count.call).to be <= 10 # 9 frames; the shorter EGC leaves more room: one more draw
      4.times do |i|
        spin.putstr(i.even? ? " " : "e\u0301\u0301", y: 0, x: 0)
        nc.render
      end
      expect(count.call).to be <= 5
      fits = "c#{"\u{1D167}" * 400_000}" # 1.6 MB: 16.6 MB together
      third.erase
      third.putstr(fits, y: 0, x: 0)
      nc.render
      expect([nc.at(1, 1).egc == six, nc.at(2, 1).egc == nine, nc.at(3, 0).egc == fits]).to eq([true, true, true])
    end
  end

  it "over 16 MiB tries again when room comes back in two pieces, with the same cell lost", :aggregate_failures do
    with_plane do |nc, p|
      p.putstr("c#{"\u{1D167}" * 750_000}", y: 0, x: 0) # 3 MB before the 9 MB, in the pool too
      p.putstr(nine, y: 1, x: 0)
      third = nc.stdplane.create_child(rows: 1, cols: 1, y: 3, x: 0)
      third.putstr(six, y: 0, x: 0)
      nc.render
      expect([nc.at(2, 1).egc == nine, nc.at(3, 0).egc]).to eq([true, ""])
      p.putstr(" ", y: 0, x: 0)
      nc.render
      expect([nc.at(2, 1).egc == nine, nc.at(3, 0).egc == six]).to eq([true, true])
    end
  end

  # postpaint_cell empties the cell after a wide glyph and leaves its width, also if it is not a right half
  # (render.c:471-485): with a wide base every other cell looked lost.
  it "does not take for a loss the cell after a wide glyph that is not its right half", :aggregate_failures do
    with_plane do |nc, p|
      p.putstr(nine, y: 0, x: 0)
      p.erase
      count = count_renders
      nc.stdplane.create_child(rows: 1, cols: 6, y: 4, x: 1).set_base(egc: "漢")
      3.times { nc.render }
      expect(count.call).to eq(3)
      expect(nc.at(4, 1).egc).to eq("漢")
    end
  end

  # For a lost cell the C code writes one space and counts the columns of the EGC (render.c:620, 1237): after an EGC of 2
  # columns the rest of the row was one column to the left, and the second draw wrote the EGC over the next letter.
  it "draws again the whole row of a lost EGC of 2 columns, with the blank cells", :aggregate_failures do
    Tempfile.create("frames") do |file|
      NcHelpers.open_context(output: file.path) do |nc|
        cols = nc.dims[1]
        p = nc.stdplane.create_child(rows: 1, cols: cols, y: 1, x: 0)
        q = nc.stdplane.create_child(rows: 1, cols: 1, y: 0, x: 0)
        p.putstr(wide, y: 0, x: 0)
        p.erase
        q.putstr("c#{"\u{1D167}" * 750_000}", y: 0, x: 0)
        nc.render
        q.erase
        nc.render
        p.set_bg_rgb24(0x203040)
        p.set_base(egc: "", channels: p.channels)
        q.putstr(six, y: 0, x: 0)
        p.putstr("#{wide}two", y: 0, x: 0)
        nc.render
        expect(nc.at(1, 0).egc == wide).to be(true)
        expect(after_wide(file)).to start_with("two#{" " * (cols - 5)}")

        # over 16 MiB the cell stays empty; the room that comes back later brings the EGC without a loss in that draw
        p.erase
        q.erase
        r = nc.stdplane.create_child(rows: 1, cols: 1, y: 0, x: 1)
        [q, r].each { |plane| plane.putstr(six, y: 0, x: 0) }
        p.putstr("#{wide}end", y: 0, x: 0)
        nc.render
        expect(nc.at(1, 0)&.egc == wide).to be(false)
        r.erase
        nc.render
        expect(nc.at(1, 0).egc == wide).to be(true)
        expect(after_wide(file)).to start_with("end#{" " * (cols - 5)}")
      end
    end
  end

  # Without a block the wrapper renders each frame of the stream: the first one lost the EGC, the next one found room for
  # it, and the render after the stream saw no loss.
  it "draws again the row of an EGC lost in a frame of Visual#stream without a block", :aggregate_failures do
    Tempfile.create("frames") do |file|
      NcHelpers.open_context(output: file.path) do |nc|
        p = nc.stdplane.create_child(rows: 1, cols: 8, y: 1, x: 0)
        p.putstr("#{wide}two", y: 0, x: 0)
        nc.render
        p.move(0, 0)
        frame = nc.stdplane.create_child(rows: 2, cols: 4, y: 3, x: 0)
        Notcurses::Visual.open(File.expand_path("../fixtures/visual/frames.mkv", __dir__)) do |v|
          expect(v.stream(plane: frame, blitter: :ascii, timescale: 0.01)).to be(true)
        end
        expect(nc.at(0, 0).egc == wide).to be(true)
        expect(after_wide(file)).to start_with("two")
      end
    end
  end

  it "the pool of the frame grows once, only for such an EGC, and keeps no temporary EGC", :aggregate_failures do
    with_plane do |nc, p|
      p.putstr(six, y: 0, x: 0)
      expect(frame_pool(nc)).to eq([0, 0])
      p.putstr(nine, y: 1, x: 0)
      expect(frame_pool(nc)).to eq([1 << 24, 0])
      expect(Notcurses::FFI).not_to receive(:nccell_load)
      p.putstr(nine, y: 1, x: 0)
    end
  end

  it "an exception during the growth leaves no temporary EGC in the pool of the frame", :aggregate_failures do
    with_plane do |nc, p|
      count = 0
      allow(Notcurses::FFI).to receive(:nccell_load).and_wrap_original do |load, *args|
        load.call(*args).tap { raise "boom" if (count += 1) == 1 }
      end
      expect { p.putstr(nine, y: 0, x: 0) }.to raise_error(RuntimeError, "boom")
      expect(frame_pool(nc)).to eq([1 << 23, 0])
      p.putstr(nine, y: 0, x: 0)
      expect(frame_pool(nc)).to eq([1 << 24, 0])
    end
  end
end
