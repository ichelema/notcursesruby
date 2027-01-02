# frozen_string_literal: true

require "open3"
require "rbconfig"
require_relative "../support/nc_helpers"

RSpec.describe Notcurses::Plane do
  include_context "with a notcurses context"

  let(:std) { nc.stdplane }

  # Child of the stdplane for an example. At the end it destroys the whole
  # family: close would reattach to the stdplane the children created in the
  # example, and a plane left over (for example at the bottom of the z-order)
  # would change the examples that follow.
  def with_parent(rows: 10, cols: 20, y: 3, x: 4, **opts)
    parent = std.create_child(rows: rows, cols: cols, y: y, x: x, **opts)
    yield parent
  ensure
    parent.family_destroy if parent && !parent.closed?
  end

  # Planes of the pile of the stdplane, from top to bottom.
  def z_order
    planes = []
    plane = nc.top
    while plane
      planes << plane
      plane = plane.below
    end
    planes
  end

  # From now on the wrapper reads address as the address of a framebuffer, whatever address glibc has given.
  def fix_framebuffer_address(address)
    allow_any_instance_of(described_class.const_get(:Internals)).to receive(:[]).and_wrap_original do |original, field|
      original.call(field).tap { |value| allow(value).to receive(:address).and_return(address) if field == :fb }
    end
  end

  def framebuffer_address(plane) = plane.send(:internals, plane.to_ptr)[:fb].address

  # Writes text at (y, x) with the raw function (the output of Plane is tested elsewhere).
  def raw_put(plane, y, x, text) = Notcurses::FFI.ncplane_putstr_yx(plane.to_ptr, y, x, text)

  describe "creation and destruction" do
    it "create_child creates an owned child, closed by the block" do
      kept = nil
      result = std.create_child(rows: 10, cols: 20, y: 3, x: 4) do |parent|
        child = parent.create_child(rows: 2, cols: 3, y: 1, x: 2, name: "child")
        kept = child
        expect(child).to be_owned
        expect(child.dims).to eq([2, 3])
        expect(child.yx).to eq([1, 2])
        expect(child.abs_yx).to eq([4, 6])
        expect(child.name).to eq("child")
        expect(child.parent).to equal(parent)
        expect(child.context).to equal(nc)
        :ok
      end
      expect(result).to eq(:ok)
      expect(kept).not_to be_closed # the block closes only the parent: the child passes to the stdplane
      expect(kept.parent).to eq(std)
      kept.close
    end

    it "accepts the alignments as symbols" do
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

    # ICH-757: without the flag the C code leaves margin_b and margin_r uninitialized (ncplane_resize_marginalized reads
    # them)
    it "margins: passes NCPLANE_OPTION_MARGINALIZED: the C code computes the size and the position and remembers bottom and right" do
      with_parent do |parent|
        sent = nil
        allow(Notcurses::FFI).to receive(:ncplane_create).and_wrap_original do |m, ptr, opts|
          sent = %i[y x rows cols margin_b margin_r].map { |k| opts[k] } << (opts[:flags] & Notcurses::FFI::NCPLANE_OPTION_MARGINALIZED)
          m.call(ptr, opts)
        end
        m = parent.create_child(margins: [1, 2, 3, 4])
        # the struct, not only the plane: a new C plane can have 3 and 2 left over from a freed plane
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

    # ICH-757: with the flag the C code does the computation that the wrapper did in Ruby (Plane.marginalized_dims),
    # also for the root of a pile (notcurses_term_dim_yx, like Context#dims) and for Visual#create_plane
    it "margins: gives the size and the position of Plane.marginalized_dims (child, root of a pile, visual)" do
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

    it "margins: on a closed plane gives ClosedError before the errors about the options" do
      closed = std.create_child(rows: 2, cols: 2)
      closed.close
      expect { closed.create_child(margins: [1, 2, 3]) }.to raise_error(Notcurses::ClosedError, /Plane/)
      expect { closed.create_child(margins: [1, 2, 3, 4], rows: 1) }.to raise_error(Notcurses::ClosedError, /Plane/)
    end

    # ICH-757: ncplane_dup creates the copy without NCPLANE_OPTION_MARGINALIZED (notcurses.c:766-781), so without the
    # margins in the C code: resize_marginalized of the copy uses the Ruby margins (the C margins of the copy are not
    # read)
    it "the copy that duplicate makes of a plane with margins: goes back to the margins with resize_marginalized" do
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

    it "validates the options" do
      with_parent do |parent|
        expect { parent.create_child(rows: 0, cols: 1) }.to raise_error(ArgumentError)
        expect { parent.create_child(rows: 1, cols: nil) }.to raise_error(TypeError)
        expect { parent.create_child(rows: 1, cols: 1, y: 2**31) }.to raise_error(ArgumentError)
        expect { parent.create_child(rows: 1, cols: 1, fixed: "no") }.to raise_error(TypeError)
        expect { parent.create_child(rows: 1, cols: 1, name: "a\0b") }.to raise_error(ArgumentError)
        expect { parent.create_child(rows: 1, cols: 1, resize: :huge) }.to raise_error(ArgumentError)
        expect { parent.create_child(rows: 1, cols: 1, resize: 42) }.to raise_error(TypeError)
        expect { parent.create_child(rows: 1, cols: 1, resize: :marginalized) }.to raise_error(ArgumentError)
      end
    end

    it "close destroys only the plane: the children pass to the parent" do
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

    it "destroying a root makes its children the roots of new piles" do
      root = nc.create_pile(rows: 4, cols: 4)
      a = root.create_child(rows: 1, cols: 1)
      root.close
      expect(a).to be_root
      a.close
    end

    it "family_destroy destroys the descendants and only those" do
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

    it "duplicate copies content and position (3.0.18 position and z-order bugs, worked around)" do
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

    # ncplane_dup of 3.0.18 creates the copy with flags = 0 and copies only halign (notcurses.c:779, 791-796) (ICH-216).
    it "duplicate copies the fixed flag and the vertical alignment (before: the copy scrolled and did not realign)" do
      with_parent(rows: 4, cols: 4, vscroll: true) do |p|
        fixed = p.create_child(rows: 1, cols: 1, y: 3, fixed: true)
        loose = p.create_child(rows: 1, cols: 1, y: 3)
        fixed.duplicate do |d|
          p.putstr("\n\n", y: 3, x: 0) # two scrolls of p: the children that are not fixed move up one row per scroll
          expect(loose.y).to eq(1)
          expect(d.yx).to eq(fixed.yx) # before: [1, 0]
        end
      end
      with_parent do |parent|
        c = parent.create_child(rows: 2, cols: 4, y: :bottom, x: :center)
        c.duplicate do |d|
          parent.resize(12, 30)
          c.resize_realign
          d.resize_realign
          expect(d.yx).to eq([10, 13]) # before: [8, 13]
        end
      end
    end
  end

  describe "resize" do
    it "resize keeps the origin and the content" do
      with_parent do |parent|
        raw_put(parent, 0, 0, "xy")
        expect(parent.resize(2, 5)).to equal(parent)
        expect(parent.dims).to eq([2, 5])
        expect(parent.yx).to eq([3, 4])
        expect { std.resize(10, 10) }.to raise_error(Notcurses::PlaneError)
        expect { parent.resize(0, 1) }.to raise_error(ArgumentError)
      end
    end

    it "resize_region keeps a region and rejects the broken cases of 3.0.18" do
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

    # the reason for the limit is in the comment of Plane.area!
    describe "area over 2^31 - 1 cells (ICH-792)" do
      # before the fix: SIGABRT or SIGSEGV in the child process
      ["p.resize(65_536, 65_536)", "p.resize_region(rows: 65_536, cols: 65_536)",
        "p.resize_region(rows: 65_536, cols: 65_536, keep_rows: 2, keep_cols: 2)"].each do |call|
        it "#{call} raises ArgumentError and the process continues" do
          script = <<~RUBY
            require 'notcurses'
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true, drain_input: true) do |nc|
              p = nc.stdplane.create_child(rows: 5, cols: 10)
              begin
                #{call}
              rescue ArgumentError => e
                puts e.message
              end
              puts "wrote \#{p.putstr('ciao', y: 4, x: 0)} columns on \#{p.dims}"
            end
          RUBY
          out, status, timed_out = NcHelpers.run_child(script, timeout: 30)
          expect(timed_out).to be(false), out
          expect(status.exitstatus).to eq(0), out
          expect(out).to include("65536x65536 cells: too many", "at most 2147483647", "wrote 4 columns on [5, 10]")
        end
      end

      # the boundary is tested here: through the C code a plane of 2^31 - 1 cells asks for 32 GiB
      it "the limit is exact" do
        [[1, (2**31) - 1], [(2**31) - 1, 1], [46_340, 46_341]].each do |rows, cols|
          expect { described_class.area!(rows, cols) }.not_to raise_error
        end
        [[1, 2**31], [2, 2**30], [46_341, 46_341]].each do |rows, cols|
          expect { described_class.area!(rows, cols) }.to raise_error(ArgumentError, /\A#{rows}x#{cols} cells: too many/)
        end
      end

      # a plane that has scrolled, with the egcpool full, a wide glyph and colors other than the default, and a child
      # with a resize callback; the second argument of the block reads everything that a rejection leaves as it was
      def with_busy_plane
        with_parent(rows: 4, cols: 8, vscroll: true) do |p|
          p.putstr("off", y: 0, x: 0)
          p.scrollup(lines: 1)
          NcHelpers.fill_egcpool(p)
          NcHelpers.occupy_row(p, 3)
          resized = 0
          p.create_child(rows: 1, cols: 1).set_resize_callback { resized += 1 }
          yield p, -> { [NcHelpers.plane_snapshot(p), p.yx, resized] }
        end
      end

      it "a busy plane that has scrolled stays as it was, and the callbacks of the children do not run" do
        with_busy_plane do |p, state|
          before = state.call
          expect { p.resize(46_341, 46_341) }.to raise_error(ArgumentError, /too many/)
          expect { p.resize_region(rows: 46_341, cols: 46_341, keep_rows: 1, keep_cols: 1) }.to raise_error(ArgumentError, /too many/)
          expect(state.call).to eq(before)
        end
      end

      it "counts rows times columns in every method that resizes or creates a plane" do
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
                expect { call.call(rows, cols) }.to raise_error(ArgumentError, /\A#{rows}x#{cols} cells: too many/), name.to_s
              end
            end
          end
        end
      end

      it "on a closed plane the area gives ArgumentError, like any invalid size" do
        p = std.create_child(rows: 1, cols: 1)
        p.close
        expect { p.resize(65_536, 65_536) }.to raise_error(ArgumentError, /too many/)
        expect { p.resize(2, 2) }.to raise_error(Notcurses::ClosedError)
      end

      # 113025455x19 is within the limit, but the first step has 113025456 more rows: 2^32 + 13 cells. This needs a
      # plane of 32 GiB, so the starting size is fake: without the check the C code rejects the region (PlaneError).
      it "resize_region checks the intermediate plane of the two-step resize before it touches the plane" do
        with_busy_plane do |p, state|
          before = state.call
          region = {keep_x: (2**31) - 2, keep_rows: 1, keep_cols: 1}
          expect { p.resize_region(rows: 113_025_455, cols: 19, **region) }.to raise_error(Notcurses::PlaneError)
          allow(p).to receive(:dims).and_return([1, (2**31) - 1])
          expect { p.resize_region(rows: 113_025_455, cols: 19, **region) }
            .to raise_error(ArgumentError, /226050911x19 cells: too many/)
          allow(p).to receive(:dims).and_call_original
          expect(state.call).to eq(before)
        end
      end
    end

    # With keep_x > 0 the C code of 3.0.18 releases from the egcpool the EGCs of a part of the kept region
    # (notcurses.c:998-1000): before the fix those cells were left empty (ICH-215).
    context "resize_region with keep_x > 0 and EGCs of more than 4 bytes in the kept region" do
      # Row of 8 narrow cells, each with an EGC of 5 bytes: a letter from first onward and two combining marks.
      def marked(first) = Array.new(8) { |i| "#{(first.ord + i).chr}\u0301\u0302" }

      it "keeps emoji with ZWJ and with a modifier and letters with combining marks (before: empty cells in row 0)" do
        with_parent(rows: 2, cols: 8) do |p|
          p.putstr("ab👍🏽cd", y: 0, x: 0)
          p.putegc("👨\u200D🚀", y: 0, x: 6)
          p.putstr(marked("a").join, y: 1, x: 0)
          p.move_cursor(1, 7)
          p.resize_region(rows: 2, cols: 6, keep_x: 2, keep_rows: 2, keep_cols: 6)
          expect([p.dims, p.yx, p.cursor]).to eq([[2, 6], [3, 6], [1, 5]])
          expect(p.contents(y: 0, rows: 1)).to eq("👍🏽cd👨\u200D🚀") # before: "👍🏽cd"
          expect([p.at(y: 0, x: 0).egc, p.at(y: 0, x: 4).egc, p.at(y: 0, x: 5).egc]).to eq(%W[👍🏽 👨\u200D🚀 👨\u200D🚀])
          expect(Array.new(6) { |x| p.at(y: 1, x: x).egc }).to eq(marked("c").first(6))
        end
      end

      it "keeps the EGCs also when keep_x exceeds the new columns (before: rows 0 and 1 empty)" do
        with_parent(rows: 3, cols: 8) do |p|
          3.times { |y| p.putstr(marked("a".ord + (8 * y)).join, y: y, x: 0) }
          p.resize_region(rows: 3, cols: 3, keep_x: 5, keep_rows: 3, keep_cols: 3)
          expect(p.dims).to eq([3, 3])
          3.times do |y|
            expect(Array.new(3) { |x| p.at(y: y, x: x).egc }).to eq(marked("a".ord + (8 * y))[5, 3])
          end
          p.putstr(marked("A").first(3).join, y: 0, x: 0) # a corrupted cell would show the EGC of another one
          expect(Array.new(3) { |x| p.at(y: 1, x: x).egc }).to eq(marked("i")[5, 3])
        end
      end

      it "keeps every row of a plane that has already scrolled (before the fix: one row lost)" do
        with_parent(rows: 3, cols: 8, vscroll: true) do |p|
          3.times { |y| p.putstr(marked("a".ord + (8 * y)).join, y: y, x: 0) }
          p.putstr("\n#{marked("A").join}") # scroll of one row: logrow becomes 1
          p.resize_region(rows: 3, cols: 6, keep_x: 2, keep_rows: 3, keep_cols: 6)
          rows = Array.new(3) { |y| Array.new(6) { |x| p.at(y: y, x: x).egc } }
          expect(rows).to eq([marked("i")[2, 6], marked("q")[2, 6], marked("A")[2, 6]])
        end
      end

      # when the malloc fails (notcurses.c:921) the first step does not touch the plane
      it "leaves a plane that has already scrolled as it was when the first step fails (before: rows permuted)" do
        skip "#{NcHelpers::MALLOC_DEBUG} is missing" unless File.exist?(NcHelpers::MALLOC_DEBUG)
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

      it "calls the resize callbacks of the children twice (the resize has two steps), only once without keep_x" do
        with_parent(rows: 2, cols: 8) do |p|
          seen = []
          p.create_child(rows: 1, cols: 1, resize: ->(_) { seen << p.dims })
          p.resize_region(rows: 2, cols: 6, keep_x: 2, keep_rows: 2, keep_cols: 6)
          expect(seen).to eq([[3, 6], [2, 6]])
          p.resize_region(rows: 2, cols: 4, keep_rows: 2, keep_cols: 4)
          expect(seen.size).to eq(3)
        end
      end

      it "reaches the requested size even if the callback of a child raises; a region outside the plane does not change it" do
        with_parent(rows: 2, cols: 8) do |p|
          expect { p.resize_region(rows: 2, cols: 6, keep_y: 2, keep_x: 2, keep_rows: 1, keep_cols: 6) }
            .to raise_error(Notcurses::PlaneError)
          expect([p.dims, p.yx]).to eq([[2, 8], [3, 4]])
          p.create_child(rows: 1, cols: 1, resize: ->(_) { raise ArgumentError, "from the callback" })
          expect { p.resize_region(rows: 2, cols: 6, keep_x: 2, keep_rows: 2, keep_cols: 6) }
            .to raise_error(ArgumentError, "from the callback")
          expect([p.dims, p.yx]).to eq([[2, 6], [3, 6]])
        end
      end

      # With the extra rows of the first step the release loop of the C code (notcurses.c:998-1000) starts past the end
      # of the row and does not even release the EGCs of the discarded cells: they stayed in the pool (review of round
      # 2).
      it "releases the EGCs of the discarded cells: repeated crops do not fill the egcpool (before: ArgumentError at the third)" do
        with_parent(rows: 1, cols: 4) do |p|
          big = NcHelpers.big_egc("a") # 6 MB: three copies exceed the 16 MiB of the pool
          4.times do
            p.putstr("K", y: 0, x: 1)
            p.putstr(big, y: 0, x: 2)
            p.resize_region(rows: 1, cols: 3, keep_x: 1, keep_rows: 1, keep_cols: 1)
            expect(p.contents).to eq("K")
            p.resize(1, 4)
          end
        end
      end

      # The resize callbacks of the children run between the two steps and can empty the pool of the plane: the release
      # of the discarded EGCs must not read an empty pool, nor release the base cell or the EGCs written by the callback
      # (review of round 3).
      it "a callback that erases the plane does not break the release of the discarded EGCs (before: NullPointerError, base cell lost)" do
        marked = "a\u0301\u0302" # 5 bytes, in the pool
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

      it "a callback that erases and rewrites the plane does not cause the release of offsets outside the new pool (before: abort)" do
        skip "needs libc_malloc_debug from glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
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

      it "completes the second step even if the callback of a child puts the plane back in its previous column " \
         "(before: 3 rows high, with an empty row at the top)" do
        with_parent(rows: 2, cols: 8, y: 3, x: 4) do |p|
          p.putstr("abcdefgh", y: 0, x: 0)
          p.create_child(rows: 1, cols: 1, resize: ->(_) { p.move(p.y, 4) })
          p.resize_region(rows: 2, cols: 6, keep_x: 2, keep_rows: 2, keep_cols: 6)
          expect([p.dims, p.yx, p.contents(y: 0, rows: 1)]).to eq([[2, 6], [3, 4], "cdefgh"])
        end
      end
    end

    # The callback of a child runs between the two steps of resize_region and can change the plane. The wrapper took a
    # framebuffer at the same address as before for a failed first step: with the plane back to its previous size glibc can
    # give that address back, and the second step did not run (ICH-793).
    context "resize_region in two steps with a callback that changes the plane in the first step (ICH-793)" do
      # Crops the first two columns of a 3x8 plane, with action(plane) in the first step only, or in both with always.
      def cropped(action, always: false)
        with_parent(rows: 3, cols: 8, vscroll: true) do |p|
          %w[abcdefgh ijklmnop qrstuvwx].each_with_index { |row, y| p.putstr(row, y: y, x: 0) }
          sizes = []
          p.create_child(rows: 1, cols: 1, resize: lambda { |_|
            sizes << p.dims
            raise "too many iterations" if sizes.size > 20

            action.call(p) if always || sizes.size == 1
          })
          crop = -> { p.resize_region(rows: 3, cols: 6, keep_x: 2, keep_rows: 3, keep_cols: 6) }
          yield p, crop
          expect(sizes.first).to eq([4, 6]) # the callback has seen the intermediate plane
        end
      end

      def rows_of(plane) = Array.new(plane.dims[0]) { |y| plane.contents(y: y, rows: 1) }

      {
        "puts back the previous size" => [[3, 8], ["cdefgh", "klmnop", ""]],
        "widens the plane" => [[10, 12], %w[cdefgh klmnop stuvwx]],
        "removes columns" => [[4, 4], %w[cdef klmn stuv]],
        "leaves only the extra row" => [[1, 2], ["", "", ""]]
      }.each do |title, (size, rows)|
        it "a callback that #{title}: the plane has the requested size and position" do
          cropped(->(p) { p.resize(*size) }) do |p, crop|
            crop.call
            expect([p.dims, p.yx, rows_of(p)]).to eq([[3, 6], [3, 6], rows])
          end
        end
      end

      it "a callback that keeps the plane at a fixed size wins in the second step, as in a resize with one step" do
        cropped(->(p) { p.resize(3, 8) }, always: true) do |p, crop|
          crop.call
          expect([p.dims, p.yx, rows_of(p)]).to eq([[3, 8], [3, 6], ["cdefgh", "klmnop", ""]])
        end
      end

      it "a callback that puts back the previous size and raises: the resize is complete and the exception comes out" do
        action = lambda do |p|
          p.resize(3, 8)
          raise ArgumentError, "from the callback"
        end
        cropped(action) do |p, crop|
          expect { crop.call }.to raise_error(ArgumentError, "from the callback")
          expect([p.dims, p.yx, nc.callback_errors]).to eq([[3, 6], [3, 6], []])
        end
      end

      # before: with one row the text of the callback was lost, with two rows the newest one was at the top
      {1 => %w[klmnop stuvwx Z0], 2 => %w[stuvwx Z0 Z1]}.each do |lines, rows|
        it "a callback that scrolls the plane by #{lines} in the first step: the rows stay in the visible order" do
          scroll = ->(p) { lines.times { |i| p.putstr("\nZ#{i}", y: p.dims[0] - 1, x: 0) } }
          cropped(scroll) do |p, crop|
            crop.call
            expect([p.dims, rows_of(p)]).to eq([[3, 6], rows])
          end
        end
      end

      # keep_x 5 with 3 columns needs two extra rows, and the callback leaves one: the second step keeps nothing, and the
      # C code empties the pool (notcurses.c:956-960), where the EGC of the base cell is
      it "a callback that leaves fewer rows than the extra ones: position and base cell are right" do
        with_parent(rows: 3, cols: 8) do |p|
          p.set_base(egc: "B\u0301\u0302")
          sizes = []
          p.create_child(rows: 1, cols: 1, resize: lambda { |_|
            sizes << p.dims
            p.resize(1, 3) if sizes.size == 1
          })
          p.resize_region(rows: 3, cols: 3, keep_x: 5, keep_rows: 3, keep_cols: 3)
          expect(sizes).to eq([[5, 3], [1, 3], [3, 3]])
          expect([p.dims, p.yx, p.base.egc]).to eq([[3, 3], [3, 9], "B\u0301\u0302"])
        end
      end
    end

    it "resize_maximize uses the size of the pile" do
      with_parent do |p|
        c = p.create_child(rows: 1, cols: 1)
        expect(c.resize_maximize).to equal(c)
        expect(c.dims).to eq([24, 80])
      end
    end

    it "resize: :marginalized repositions the child when the parent changes size" do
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

    # ICH-758: why resize_marginalized stays in Ruby. The C function of 3.0.18 uses the current position as the top and
    # left margin (notcurses.c:2742-2743): on a moved plane it does not go back to the margins given at creation.
    it "ncplane_resize_marginalized of 3.0.18 leaves the moved plane where it is (resize_marginalized brings it back to the margins)" do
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

    # ICH-758: on a plane without NCPLANE_OPTION_MARGINALIZED (created without margins:, or a copy made by duplicate:
    # ncplane_dup creates it with flags = 0, notcurses.c:766-781) the C function reads margin_b and margin_r
    # uninitialized, and the result changes with the memory. The example pins only what does not depend on those values:
    # no crash, and a size between 1 and that of the parent minus the position (notcurses.c:551-554).
    it "ncplane_resize_marginalized of 3.0.18 on a plane without the flag does not crash and stays inside the parent" do
      skip "#{NcHelpers::MALLOC_DEBUG} is missing" unless File.exist?(NcHelpers::MALLOC_DEBUG)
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

    it "resize: :placewithin keeps the child inside the parent (relative, not absolute)" do
      with_parent do |p|
        c = p.create_child(rows: 3, cols: 5, y: 8, x: 26, resize: :placewithin)
        # with the same size the C code does nothing and does not call the callbacks
        p.resize(10, 21)
        expect(c.yx).to eq([7, 16])
        inside = p.create_child(rows: 2, cols: 2, y: 1, x: 1)
        expect(inside.resize_placewithin.yx).to eq([1, 1])
        expect(nc.create_pile(rows: 1, cols: 1) { |r| r.resize_placewithin.yx }).to eq([0, 0])
      end
    end

    it "resize_realign requires a plane aligned to a parent" do
      with_parent do |p|
        plain = p.create_child(rows: 1, cols: 1)
        expect { plain.resize_realign }.to raise_error(Notcurses::PlaneError)
        nc.create_pile(rows: 1, cols: 1) { |r| expect { r.resize_realign }.to raise_error(Notcurses::PlaneError) }
      end
    end

    it "set_resize_callback accepts symbols, callables, blocks and nil" do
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

    it "an exception in the callback is raised by the method that caused the resize" do
      with_parent do |p|
        p.create_child(rows: 1, cols: 1, resize: ->(_) { raise ArgumentError, "from the callback" })
        expect { p.resize(11, 21) }.to raise_error(ArgumentError, "from the callback")
        expect(p.dims).to eq([11, 21])
      end
    end

    it "the exception of a callback does not interrupt the callback of a sibling halfway" do
      with_parent(rows: 10, cols: 20) do |p|
        b = p.create_child(margins: [1, 1, 1, 1], resize: :marginalized) # created first: in the list it comes later
        b.move(5, 5)
        p.create_child(rows: 1, cols: 1, resize: ->(_) { raise "A fails" })
        expect { p.resize(12, 30) }.to raise_error(RuntimeError, "A fails")
        expect(b.dims).to eq([10, 28])
        expect(b.yx).to eq([1, 1])
        expect(nc.callback_errors).to be_empty
      end
    end

    # Plane#resize raises the exception of the callback of a child again after the C resize: before the fix the plane
    # stayed in the old position with the new size.
    describe "resize_marginalized with a resize that raises (ICH-760)" do
      # a 10x20 parent, a 6x14 plane with margins moved to (5, 5), and the child that receives the callback
      def with_marginalized(resize: :marginalized)
        with_parent do |p|
          m = p.create_child(margins: [1, 2, 3, 4], resize: resize)
          yield p, m.move(5, 5), m.create_child(rows: 1, cols: 1)
        end
      end

      it "the plane goes back to the margins and the exception is raised by the method that caused the resize" do
        with_marginalized do |p, m, child|
          child.set_resize_callback { raise "from the child" }
          expect { p.resize(12, 30) }.to raise_error(RuntimeError, "from the child")
          expect([m.dims, m.yx, nc.callback_errors]).to eq([[8, 24], [1, 4], []])
        end
        with_marginalized(resize: nil) do |p, m, child|
          child.set_resize_callback { raise "from the child" }
          p.resize(12, 30)
          expect { m.resize_marginalized }.to raise_error(RuntimeError, "from the child")
          expect([m.dims, m.yx, nc.callback_errors]).to eq([[8, 24], [1, 4], []])
        end
      end

      it "the margins win over the move of the callback of a child, which sees the previous position, with and without an exception" do
        [nil, "from the child"].each do |message|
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

      it "if the C code rejects the resize the plane goes back to the margins with the previous size, and a second call completes the resize" do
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

      it "an Interrupt on the return of the resize does not leave the plane outside the margins" do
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

      it "while the plane rotates the resize is rejected and the plane goes back to the margins" do
        with_marginalized do |p, m, child|
          resized = false
          child.set_resize_callback do
            p.resize(12, 30) unless resized
            resized = true
          end
          expect { m.rotate_cw }.to raise_error(Notcurses::PlaneError, /Plane#resize during Plane#rotate_cw/)
          expect([m.dims, m.yx]).to eq([[7, 12], [1, 4]])
          expect([m.resize_marginalized.dims, m.yx]).to eq([[8, 24], [1, 4]])
        end
      end
    end

    it "throw and return in the callback do not cross the C code: LocalJumpError from the method that caused the resize" do
      with_parent do |p|
        calls = []
        p.create_child(rows: 2, cols: 2, resize: ->(_) {
          calls << :a
          throw :outside
        })
        p.create_child(rows: 2, cols: 2, resize: ->(_) { calls << :b })
        expect { catch(:outside) { p.resize(11, 21) } }.to raise_error(LocalJumpError, /callback/)
        expect(calls).to eq(%i[b a])
        expect(nc.callback_errors).to be_empty
      end
      runner = Object.new
      def runner.go(parent)
        parent.create_child(rows: 1, cols: 1, resize: proc { |_| return :from_callback })
        parent.resize(12, 22)
        :normal
      end
      with_parent { |p| expect { runner.go(p) }.to raise_error(LocalJumpError) }
    end

    it "inside a callback planes cannot be destroyed or reparented" do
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

    it "a borrowed plane does not accept callbacks written in Ruby" do
      with_parent do |p|
        c = p.create_child(rows: 1, cols: 1)
        borrowed = described_class.new(c.address_ptr, owned: false, context: nc, tracked: false)
        expect { borrowed.set_resize_callback(callback: ->(_) {}) }.to raise_error(Notcurses::PlaneError)
        expect { borrowed.set_resize_callback(callback: :placewithin) }.to raise_error(Notcurses::PlaneError)
        borrowed.set_resize_callback(callback: :realign)
        expect(c.resize_callback).to eq(:realign)
      end
    end

    # ICH-639. A resize that loses cells does not release from the egcpool the EGCs of more than 4 bytes of those cells:
    # the loop of notcurses.c:998-1000 uses an index of the new framebuffer as a column of the old one (it releases only
    # in row 0) and does not visit the old rows that are not copied. The examples put EGCs of 6 MB in cells that the
    # resize loses: after the resize two more writes of 6 MB must fit in the 16 MiB of the pool (with one EGC left over
    # only one of them fits).
    context "with EGCs of more than 4 bytes in the lost cells (ICH-639)" do
      def big(char) = NcHelpers.big_egc(char)

      # Setup with the FFI: one EGC of 6 MB per cell.
      def fill_lost(plane, cells)
        cells.each_with_index { |(y, x), i| expect(raw_put(plane, y, x, big((97 + i).chr))).to eq(1) }
      end

      # Two writes of 6 MB (with the FFI, because of the cost): they fit only if the pool holds no other EGCs of 6 MB.
      def expect_pool_free(plane, cells)
        cells.each_with_index { |(y, x), i| expect(raw_put(plane, y, x, big((65 + i).chr))).to eq(1), "cell #{[y, x]}" }
      end

      it "a resize that removes columns releases the EGCs cut in the rows after row 0 (before: the write of 6 MB failed)" do
        with_parent(rows: 4, cols: 7) do |p|
          fill_lost(p, [[1, 6], [2, 6]])
          p.resize(4, 5)
          expect { p.putstr(big("z"), y: 3, x: 0) }.not_to raise_error
          expect(raw_put(p, 3, 1, big("y"))).to eq(1)
        end
      end

      it "a resize_region that removes columns releases the EGCs cut in the rows after row 0 (before: pool full)" do
        with_parent(rows: 4, cols: 7) do |p|
          fill_lost(p, [[1, 6], [2, 6]])
          p.resize_region(rows: 4, cols: 5, keep_rows: 4, keep_cols: 5)
          expect_pool_free(p, [[3, 0], [3, 1]])
        end
      end

      it "a resize that removes rows and changes the columns releases the EGCs of the removed rows (before: pool full)" do
        with_parent(rows: 4, cols: 7) do |p|
          fill_lost(p, [[2, 0], [3, 0]])
          p.resize(2, 8)
          expect_pool_free(p, [[0, 0], [1, 0]])
        end
      end

      it "resize_region with keep_y releases the EGCs of the rows above the region (before: pool full)" do
        with_parent(rows: 4, cols: 7) do |p|
          fill_lost(p, [[0, 0], [1, 0]])
          p.resize_region(rows: 2, cols: 7, keep_y: 2, keep_rows: 2, keep_cols: 7)
          expect_pool_free(p, [[0, 0], [1, 0]])
        end
      end

      it "resize_maximize of a plane wider than the pile releases the cut EGCs (before: pool full)" do
        cols = nc.dims[1]
        with_parent(rows: 4, cols: cols + 3, y: 0, x: 0) do |p|
          fill_lost(p, [[1, cols + 1], [2, cols + 1]])
          p.resize_maximize
          expect(p.dims[1]).to eq(cols)
          expect_pool_free(p, [[3, 0], [3, 1]])
        end
      end

      it "the :maximize resize of a child wider than the pile releases the cut EGCs (before: pool full)" do
        cols = nc.dims[1]
        with_parent do |p|
          child = p.create_child(rows: 4, cols: cols + 3, resize: :maximize)
          fill_lost(child, [[1, cols + 1], [2, cols + 1]])
          p.resize(10, 21)
          expect(child.dims[1]).to eq(cols)
          expect_pool_free(child, [[3, 0], [3, 1]])
        end
      end

      # In the two-step resize of resize_region (ICH-215) the first step adds an empty row at the top and the second one
      # removes it: an EGC that the callback of a child writes there between the two steps must be released.
      it "a two-step resize_region releases the EGC that a callback writes in the temporary row (before: pool full)" do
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

      # keep_x 5 with 3 columns adds two rows, and the callback leaves one: the second step keeps nothing. When it fails
      # the C code has not emptied the pool (notcurses.c:919-921, 956-960), and the EGCs lost in the first step are there.
      it "a two-step resize_region that fails in the second step releases the EGCs of the first one (before: pool full)" do
        with_parent(rows: 3, cols: 8) do |p|
          fill_lost(p, [[1, 0], [2, 0]])
          seen = []
          p.create_child(rows: 1, cols: 1, resize: lambda { |_|
            seen << p.dims
            p.resize(1, 3) if seen.size == 1
          })
          calls = 0
          allow(Notcurses::FFI).to receive(:ncplane_resize).and_wrap_original do |original, *args|
            ((calls += 1) == 3) ? -1 : original.call(*args)
          end
          expect { p.resize_region(rows: 3, cols: 3, keep_x: 5, keep_rows: 3, keep_cols: 3) }
            .to raise_error(Notcurses::PlaneError, /ncplane_resize failed/)
          expect([seen, p.dims]).to eq([[[5, 3], [1, 3]], [1, 3]])
          expect_pool_free(p, [[0, 0], [0, 1]])
        end
      end

      # When it succeeds the pool is new: the EGCs loaded there for the cells of the user can have the offsets of lost ones
      # (not the first: putstr leaves offset 0 free). The callback also puts back the size and the address that the
      # framebuffer had before the second step: they do not say that the pool has been emptied.
      it "a second step that keeps nothing does not release the EGCs that a callback loads in the emptied pool" do
        with_parent(rows: 3, cols: 8) do |p|
          3.times { |y| p.putstr("a\u0301\u0302" * 8, y: y, x: 0) }
          loaded = Array.new(3) { Notcurses::FFI::NcCell.new }
          address = nil
          seen = []
          p.create_child(rows: 1, cols: 1, resize: lambda { |_|
            seen << p.dims
            next unless [1, 3].include?(seen.size)

            first = seen.size == 1
            p.resize(1, 3)
            next address = framebuffer_address(p) if first

            fix_framebuffer_address(address)
            loaded.each { |cell| Notcurses::FFI.nccell_load(p.to_ptr, cell, "z\u0301\u0302") }
          })
          p.resize_region(rows: 3, cols: 3, keep_x: 5, keep_rows: 3, keep_cols: 3)
          expect(seen).to eq([[5, 3], [1, 3], [3, 3], [1, 3]])
          expect(loaded.map { |cell| Notcurses::FFI.nccell_extended_gcluster(p.to_ptr, cell) }).to eq(["z\u0301\u0302".b] * 3)
        end
      end

      it "releases the EGCs of the lost cells even if the callback of a child raises (before: pool full)" do
        with_parent(rows: 4, cols: 7) do |p|
          fill_lost(p, [[1, 6], [2, 6]])
          p.create_child(rows: 1, cols: 1, resize: ->(_) { raise ArgumentError, "from the callback" })
          expect { p.resize(4, 5) }.to raise_error(ArgumentError, "from the callback")
          expect(p.dims).to eq([4, 5])
          expect_pool_free(p, [[3, 0], [3, 1]])
        end
      end

      it "keeps the remaining cells, with EGCs of more than 4 bytes and wide glyphs, and clears the wide glyph that was cut" do
        with_parent(rows: 4, cols: 7) do |p|
          marked = Array.new(5) { |i| "#{(97 + i).chr}\u0301\u0302" }
          p.putstr(marked.join, y: 0, x: 0)
          p.putstr("漢", y: 2, x: 0)
          expect(raw_put(p, 1, 4, big("漢"))).to eq(2) # columns 4-5: the resize cuts between the two
          fill_lost(p, [[3, 6]])
          p.resize(4, 5)
          expect(Array.new(5) { |x| p.at(y: 0, x: x).egc }).to eq(marked)
          expect([p.at(y: 2, x: 0).egc, p.at(y: 2, x: 0).width]).to eq(["漢", 2])
          expect(p.at(y: 1, x: 4).egc).to eq("")
          expect_pool_free(p, [[3, 0], [3, 1]])
        end
      end

      it "a resize that the C code rejects leaves the plane as it was, the stdplane too" do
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

      # The C code releases the EGC cut in row 0, and the callback of a child can reuse its offset in the pool for a
      # remaining cell or for the base cell: the wrapper must not release them.
      it "does not release an EGC that the callback of a child writes in a remaining cell or in the base" do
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

      # A trap handler that resizes the plane while resize_region reads the framebuffer (here a TracePoint on the return
      # of the first read_bytes): the C code rejects the first step, and the address of the framebuffer read before the
      # handler made the wrapper believe that the first step had succeeded. The second step removed row 0.
      it "a two-step resize_region does not run the second step if a handler resizes the plane during the read" do
        with_parent(rows: 4, cols: 6) do |p|
          4.times { |y| raw_put(p, y, 0, "r#{y}") }
          raw_put(p, 0, 4, "e\u0301\u0302") # an EGC in the pool: the wrapper reads the framebuffer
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

      # The :maximize trampoline does not straighten the rows after a scroll, and with the columns unchanged the C code
      # takes the realloc branch (notcurses.c:902-917), which releases the logical rows from keepleny down but truncates
      # the physical rows at the bottom: with logrow other than 0 they are different rows, and the EGCs of the truncated
      # physical rows stayed in the pool.
      it "the :maximize resize of a child that has scrolled releases the EGCs of the truncated rows (before: pool full)" do
        rows, cols = nc.dims
        with_parent do |p|
          child = p.create_child(rows: rows + 3, cols: cols, vscroll: true, resize: :maximize)
          child.move_cursor(rows + 2, 0)
          child.putstr("\n\n\n") # logrow 3: logical rows (rows - 3, rows - 2) are the physical rows (rows, rows + 1)
          fill_lost(child, [[rows - 3, 0], [rows - 2, 0]])
          p.resize(10, 21)
          expect(child.dims).to eq([rows, cols])
          expect_pool_free(child, [[0, 1], [0, 2]])
        end
      end
    end

    # A resize that cuts a wide glyph leaves an orphaned half on the edge: the
    # left half, 2 columns wide, in the last column, or the right half in column 0.
    # Before the fix the next write on that cell cleared a cell of the adjacent
    # row or wrote outside the framebuffer.
    context "with a wide glyph cut by the new edge" do
      {
        "putstr('x', y: 0, x: 2)" => ->(p) { p.putstr("x", y: 0, x: 2) },
        "putstr('xyz', y: 0, x: 0)" => ->(p) { p.putstr("xyz", y: 0, x: 0) },
        "putstr('中', y: 0, x: 1)" => ->(p) { p.putstr("中", y: 0, x: 1) },
        "putegc('x', y: 0, x: 2)" => ->(p) { p.putegc("x", y: 0, x: 2) },
        "putc at (0, 2)" => ->(p) { p.putc(Notcurses::Cell.new(egc: "q"), y: 0, x: 2) },
        "hline('-', 3, y: 0, x: 0)" => ->(p) { p.hline("-", 3, y: 0, x: 0) },
        "vline('|', 1, y: 0, x: 2)" => ->(p) { p.vline("|", 1, y: 0, x: 2) },
        "putstr('x') from the cursor at (0, 2)" => ->(p) { p.move_cursor(0, 2).putstr("x") }
      }.each do |name, write|
        it "#{name} after resize(2, 3) leaves the row below intact (before: \"XY\")" do
          with_parent(rows: 2, cols: 4) do |p|
            p.putstr("ab漢", y: 0, x: 0)
            p.putstr("WXYZ", y: 1, x: 0)
            p.resize(2, 3)
            write.call(p)
            expect(p.contents(y: 1, rows: 1)).to eq("WXY")
          end
        end
      end

      it "resize_region(keep_x: 1) with the right half in column 0: the write leaves the row above intact" do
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
        "resize_region(x_off: -1) and then resize" => lambda { |p|
          p.resize_region(rows: 2, cols: 4, keep_x: 1, keep_rows: 2, keep_cols: 3, x_off: -1) # right half at (0, 1)
          p.resize(2, 2) # the right half ends up in the last column
        }
      }.each do |name, cut|
        it "#{name} with the right half in the last column: a wide write leaves the row below intact" do
          with_parent(rows: 2, cols: 4) do |p|
            p.putstr("漢ab", y: 0, x: 0)
            cut.call(p)
            p.putstr("W", y: 1, x: 0)
            p.putstr("中", y: 0, x: 0) # the C code cleared the cell past the right half at (0, 1): (1, 0)
            expect(p.contents(y: 1, rows: 1)).to eq("W")
          end
        end
      end

      it "a whole wide glyph in the last two columns stays after the checks of the edges" do
        with_parent(rows: 1, cols: 4) do |p|
          p.putstr("ab漢", y: 0, x: 0)
          p.resize(1, 4) # forced check, no cut
          expect(p.contents).to eq("ab漢")
        end
        with_parent(rows: 1, cols: 5) do |p|
          p.putstr("xa漢b", y: 0, x: 0)
          p.resize_region(rows: 1, cols: 4, keep_x: 1, keep_rows: 1, keep_cols: 3, x_off: -1) # 漢 in columns 2-3
          expect(p.contents).to eq("a漢")
          expect(p.at(y: 0, x: 2).egc).to eq("漢")
        end
      end

      {
        "resize(1, 1)" => ->(p) { p.resize(1, 1) },
        "resize_region(cols: 1, keep_x: 1)" => ->(p) { p.resize_region(rows: 1, cols: 1, keep_x: 1, keep_rows: 1, keep_cols: 1) }
      }.each do |name, cut|
        it "#{name} on a wide glyph leaves a plane 1 column wide that accepts writes" do
          with_parent(rows: 1, cols: 2) do |p|
            p.putstr("漢", y: 0, x: 0)
            cut.call(p)
            p.putstr("x", y: 0, x: 0)
            expect(p.contents).to eq("x")
          end
        end
      end

      it "on a plane that scrolls and grows (autogrow) the newlines do not make every write read the edges again" do
        with_parent(rows: 1, cols: 20, autogrow: true) do |p|
          p.scrolling = true
          allow(Notcurses::FFI).to receive(:ncplane_at_yx_cell).and_call_original
          50.times { p.putstr("x" * 20) } # each full row makes the plane grow by one row
          expect(p.dim_y).to be > 40
          expect(Notcurses::FFI).to have_received(:ncplane_at_yx_cell).at_most(2).times # only the first check
        end
      end

      it "a resize: :maximize child narrowed by the cascade of the parent: the write leaves the row below intact" do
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

      # Between the two steps the callback resizes the parent, and the C code narrows the plane to the size of the pile.
      # The second step widens it again: the cut edge ends up inside the plane, where the last check does not look.
      it "a glyph cut by a :maximize resize between the two steps of resize_region does not come back (ICH-793)" do
        rows, cols = std.dims
        with_parent(rows: 5, cols: 20, y: 0, x: 0) do |parent|
          p = parent.create_child(rows: 3, cols: cols + 10, y: 0, x: 0, resize: :maximize)
          p.putstr("a漢b", y: 1, x: cols) # with keep_x 2 the glyph goes to columns cols - 1 and cols
          seen = []
          p.create_child(rows: 1, cols: 1, resize: lambda { |_|
            seen << p.dims
            parent.resize(6, 21) if seen.size == 1
          })
          p.resize_region(rows: 3, cols: cols + 8, keep_x: 2, keep_rows: 3, keep_cols: cols + 8)
          expect(seen).to eq([[4, cols + 8], [rows, cols], [3, cols + 8]])
          expect([cols - 2, cols - 1, cols].map { |x| p.at(y: 1, x: x).egc }).to eq(["a", "", ""])
        end
      end

      it "merge_down followed by resizes that bring back the checked size: the write leaves the row below intact" do
        with_parent(rows: 2, cols: 4) do |p|
          p.putstr("WXYZ", y: 1, x: 0) # first write: edges checked with the 2x4 plane
          Notcurses::FFI.ncplane_resize_simple(p.to_ptr, 2, 5) # a resize done in C, like the stdplane in the render
          src = std.create_child(rows: 1, cols: 5, y: p.yx[0], x: p.yx[1])
          src.putstr("漢", y: 0, x: 3)
          src.merge_down(p) # the glyph arrives in columns 3-4 without going through the writes
          src.close
          Notcurses::FFI.ncplane_resize_simple(p.to_ptr, 2, 4) # 2x4 again: orphaned left half at (0, 3)
          p.putstr("x", y: 0, x: 3)
          expect(p.contents(y: 1, rows: 1)).to eq("WXYZ")
        end
      end

      # ICH-561, review of PR #56: a cut made by the C code followed by a Ruby resize that widens the plane, as in the
      # resize callback of a child after a :pixel blit (visual.c:1127). The cut edge ends up inside the plane, where the
      # check after the resize does not look: the resize methods clear it first.
      {
        "resize" => ->(p) { p.resize(2, 5) },
        "resize_region" => ->(p) { p.resize_region(rows: 2, cols: 5, keep_rows: 2, keep_cols: 3) },
        "resize_maximize" => lambda(&:resize_maximize)
      }.each do |name, widen|
        it "#{name} that widens the plane after a cut made by the C code clears the remaining left half (before: \"字\")" do
          with_parent(rows: 2, cols: 6) do |p|
            p.putstr("漢字ab", y: 0, x: 0) # first write: edges checked with the plane 6 columns wide
            Notcurses::FFI.ncplane_resize_simple(p.to_ptr, 2, 3) # the C code cuts "字": left half at (0, 2)
            widen.call(p)
            expect(p.at(y: 0, x: 2).egc).to eq("")
            expect(p.contents(y: 0, rows: 1)).to eq("漢")
          end
        end
      end

      # ncplane_at_yx_cell duplicates the EGC in the egcpool: with two EGCs of 6 MB in the plane the copy does not fit
      # (limit of 16 MiB) and the read fails. Before the fix the wrapper did not recognize the cut half (ICH-487).
      context "with a glyph that notcurses cannot read (egcpool full)" do
        it 'the left half cut by the resize becomes an empty cell: the write leaves the row below intact (before: "XY")' do
          big = NcHelpers.big_egc("漢")
          with_parent(rows: 3, cols: 4) do |p|
            p.putstr(big, y: 0, x: 0)
            p.putstr(big, y: 1, x: 2)
            p.putstr("WXYZ", y: 2, x: 0)
            p.resize(3, 3)
            expect(p.at(y: 1, x: 2).egc.bytesize).to eq(0) # before: the 6 MB of the glyph
            p.putstr("x", y: 1, x: 2)
            expect(p.contents(y: 2, rows: 1)).to eq("WXY")
          end
        end

        it "a narrow glyph in the last column and a whole wide glyph in the last two stay where they are" do
          narrow = NcHelpers.big_egc("a")
          wide = NcHelpers.big_egc("漢")
          with_parent(rows: 2, cols: 4) do |p|
            p.putstr(narrow, y: 0, x: 2)
            p.putstr(wide, y: 1, x: 1)
            p.resize(2, 3)
            expect(p.at(y: 0, x: 2).egc.bytesize).to eq(narrow.bytesize)
            expect(p.at(y: 1, x: 2).egc.bytesize).to eq(wide.bytesize) # before: "", the right half cleared
          end
        end

        it "the write on the cut half in the last row does not corrupt the heap (before: glibc abort)" do
          skip "needs libc_malloc_debug from glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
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
              pl.putstr('x', y: 2, x: 2) # before: it wrote past the framebuffer, and the free of the plane aborted
              pl.close
            end
            puts 'ok'
          RUBY
          expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
        end
      end

      it "the writes on the orphaned half do not corrupt the heap (before: glibc abort)" do
        skip "needs libc_malloc_debug from glibc" unless File.exist?("/usr/lib/libc_malloc_debug.so.0")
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

    # ICH-489: ncplane_resize_internal empties the egcpool when it keeps nothing (notcurses.c:956-960), but the base
    # cell kept its offset: with an EGC of more than 4 bytes Plane#base caused a SIGSEGV.
    context "with a resize that keeps nothing and a base cell with a long EGC" do
      before { skip "#{NcHelpers::MALLOC_DEBUG} is missing" unless File.exist?(NcHelpers::MALLOC_DEBUG) }

      calls = {
        "resize_region without a region" => "pl.resize_region(rows: 3, cols: 5)",
        "rotate_cw" => "pl.rotate_cw",
        "rotate_ccw" => "pl.rotate_ccw"
      }

      calls.each do |name, call|
        it "#{name} keeps the base cell (before: SIGSEGV in Plane#base)" do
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
              abort 'base after the write' unless pl.base == want
              pl.close
            end
            puts 'ok'
          RUBY
          expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
        end

        # review: the provisional base (a space) must not delete the one that a resize callback sets
        it "#{name}: the base set by a resize callback stays (before: the old base overwrote it)" do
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

        # review of ICH-531: the wrapper recognized the provisional base only from its bytes, and put the old base back
        # over that of a callback equal to the provisional space (same styles and channels)
        it "#{name}: a base equal to the provisional space, set by a callback, stays (before: the old base)" do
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

      # The wrapper does not see a callback set with the FFI layer. After it has put the plane back to its previous size
      # the framebuffer can have its previous address, but the pool has been emptied (ICH-793), and the callback can have
      # filled it again: also with a longer EGC that starts with the bytes of the base, at the offset of the base (9).
      # The script makes the wrapper read that address, whatever address the C library has given.
      {
        "leaves the pool empty" => [0, [], "SIGSEGV"],
        "leaves the pool empty in rotate_cw" => [0, [], "SIGSEGV", "rotate_cw"],
        "leaves the pool empty in rotate_ccw" => [0, [], "SIGSEGV", "rotate_ccw"],
        "fails" => [-1, [], "SIGSEGV"],
        "fills the pool" => [0, ["e\u0301\u0302"] * 8, "empty base"],
        "loads an EGC that starts like the base" => [0, ["👎🏽", "👍🏽\u0301"], "that EGC"]
      }.each do |title, (rc, egcs, before, call)|
        it "a callback set with Notcurses::FFI that puts the size back and #{title}: the base stays (before: #{before})" do
          script = <<~RUBY
            require 'notcurses'
            Process.setrlimit(:CORE, 0)
            ADDRESS = []
            Notcurses::Plane.const_get(:Internals).prepend(Module.new do
              def [](field)
                super.tap { |value| (def value.address = ADDRESS.first) if field == :fb && ADDRESS.any? }
              end
            end)
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                    drain_input: true) do |nc|
              pl = nc.stdplane.create_child(rows: 3, cols: 8)
              pl.set_base(egc: '👍🏽', styles: :bold)
              want = pl.base
              st = pl.send(:internals, pl.to_ptr)
              abort "offset: \#{st[:basecell][:gcluster] & 0xffffff}" unless st[:basecell][:gcluster] & 0xffffff == 9
              before = st[:fb].address
              callback = FFI::Function.new(:int, [:pointer]) do |_|
                next #{rc} if ADDRESS.any?

                Notcurses::FFI.ncplane_resize_simple(pl.to_ptr, 3, 8)
                #{egcs.inspect}.each { |egc| Notcurses::FFI.nccell_load(pl.to_ptr, Notcurses::FFI::NcCell.new, egc) }
                ADDRESS.replace([before])
                #{rc}
              end
              child = pl.create_child(rows: 1, cols: 1)
              Notcurses::FFI.ncplane_set_resizecb(child.to_ptr, callback)
              begin
                pl.#{call || "resize_region(rows: 5, cols: 9)"}
                abort 'no error' unless #{rc}.zero?
              rescue Notcurses::PlaneError
                abort 'error' if #{rc}.zero?
              end
              abort 'the callback has not run' if ADDRESS.empty?
              abort "base: \#{pl.base.inspect}" unless pl.base == want
              pl.close
            end
            puts 'ok'
          RUBY
          expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
        end
      end

      # review: ncplane_base copies the EGC into the pool, and when the pool had no room for the copy it failed before
      # the resize
      it "resize_region with no room in the pool for a copy of the base keeps the base (before: PlaneError)" do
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

      # review: an asynchronous exception right after the provisional base left the base set to a space
      it "an Interrupt after the provisional base leaves the base as it was (before: a space)" do
        script = <<~RUBY
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            pl = nc.stdplane.create_child(rows: 3, cols: 8)
            pl.set_base(egc: '👍🏽', styles: :bold)
            want = pl.base
            # the provisional base is a raw write of the cell (ICH-531): the first write_bytes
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

      # The C code calls the callback of the last child first. The address, made equal here to the previous one, does
      # not say that the plane has been resized, but the Ruby callback belongs to one of its children (ICH-793).
      it "a Ruby callback that runs after one set with Notcurses::FFI that puts the size back sees the base (not a space)" do
        script = <<~RUBY
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          ADDRESS = []
          Notcurses::Plane.const_get(:Internals).prepend(Module.new do
            def [](field)
              super.tap { |value| (def value.address = ADDRESS.first) if field == :fb && ADDRESS.any? }
            end
          end)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            pl = nc.stdplane.create_child(rows: 3, cols: 8)
            pl.set_base(egc: '👍🏽', styles: :bold)
            want = pl.base
            seen = []
            pl.create_child(rows: 1, cols: 1, resize: ->(_) { seen << (pl.base == want) })
            before = pl.send(:internals, pl.to_ptr)[:fb].address
            callback = FFI::Function.new(:int, [:pointer]) do |_|
              next 0 if ADDRESS.any?

              ADDRESS.replace([before])
              Notcurses::FFI.ncplane_resize_simple(pl.to_ptr, 3, 8)
              0
            end
            child = pl.create_child(rows: 1, cols: 1)
            Notcurses::FFI.ncplane_set_resizecb(child.to_ptr, callback)
            pl.resize_region(rows: 5, cols: 9)
            abort "seen: \#{seen}" unless seen == [true, true] # the resize done by the callback calls it too
            abort "base: \#{pl.base.inspect}" unless pl.base == want
            pl.close
          end
          puts 'ok'
        RUBY
        expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
      end

      # Before the C call the erase empties the pool, and the callback of the other plane runs the restores of the base
      # (ruby_resize_function): a base put back at that time goes into the pool that the C call empties (ICH-793).
      it "a trap handler that erases the plane and resizes another one before the C call: the base stays (no SIGSEGV)" do
        script = <<~RUBY
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            pl = nc.stdplane.create_child(rows: 3, cols: 8)
            pl.set_base(egc: '👍🏽', styles: :bold)
            want = pl.base
            other = nc.stdplane.create_child(rows: 2, cols: 2)
            called = 0
            other.create_child(rows: 1, cols: 1, resize: ->(_) { called += 1 })
            trap('USR1') do
              pl.erase
              other.resize(3, 3)
            end
            # the provisional base is the first write_bytes
            fired = false
            trace = TracePoint.new(:c_return) do |tp|
              next if fired || tp.method_id != :write_bytes

              fired = true
              Process.kill('USR1', Process.pid)
            end
            trace.enable { pl.resize_region(rows: 3, cols: 5) }
            abort "callback: \#{called}" unless called == 1
            abort "base: \#{pl.base.inspect}" unless pl.base == want
            pl.close
          end
          puts 'ok'
        RUBY
        expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
      end

      # The C code calls the callback of a root plane when the size of the pile changes, without a resize of the plane
      # (render.c:110-114). With margins the first render of a pile changes its size (ICH-793).
      ["resize_region(rows: 5, cols: 9)", "rotate_cw"].each do |call|
        it "a trap handler that renders the pile of a root plane before the C call of #{call}: the base stays (no SIGSEGV)" do
          script = <<~RUBY
            require 'notcurses'
            Process.setrlimit(:CORE, 0)
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                    drain_input: true, margins: [1, 1, 1, 1]) do |nc|
              called = 0
              root = nc.create_pile(rows: 3, cols: 8, resize: ->(_) { called += 1 })
              root.set_base(egc: '👍🏽', styles: :bold)
              want = root.base
              trap('USR1') { root.render_pile(rasterize: false) }
              # the provisional base is the first write_bytes
              fired = false
              trace = TracePoint.new(:c_return) do |tp|
                next if fired || tp.method_id != :write_bytes

                fired = true
                Process.kill('USR1', Process.pid)
              end
              trace.enable { root.#{call} }
              abort "callback: \#{called}" unless called == 1
              abort "base: \#{root.base.inspect}" unless root.base == want
              root.close
            end
            puts 'ok'
          RUBY
          expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
        end
      end

      # ICH-531: the provisional base released the EGC of the base from the pool before the C call, which could use that
      # space; after the call set_base found no room (limit of 16 MiB) and the base was lost.
      %w[rotate_cw rotate_ccw].each do |name|
        it "#{name} rejected with the pool full leaves the base and raises the error of the C function (before: ncplane_set_base)" do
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
                abort 'no error'
              rescue Notcurses::PlaneError => e
                abort "error: \#{e.message}" unless e.message.include?('ncplane_#{name}')
              end
              abort "dims: \#{pl.dims.inspect}" unless pl.dims == [3, 8]
              abort 'empty base' unless pl.at(y: 2, x: 7).egc == big
              pl.erase_region(0, 0, 1, 2) # ncplane_base copies the base into the pool: the copy needs room
              abort 'base' unless pl.base == want
              pl.close
            end
            puts 'ok'
          RUBY
          expect(NcHelpers.heap_check(script, timeout: 60)).to eq([0, "ok\n"])
        end
      end

      it "resize_region with a callback of a child that fills the pool keeps the base (before: it lost it)" do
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
              rescue Notcurses::PlaneError => e # egcpool full (before ICH-533: ArgumentError)
                errors << e.message
              end
              0
            end
            pl.resize_region(rows: 3, cols: 5)
            abort "dims: \#{pl.dims.inspect}" unless pl.dims == [3, 5]
            # the pool (16 MiB) has room for the base and for only one of the two EGCs of the callback
            abort "callback errors: \#{errors.inspect}" unless errors.size == 1
            abort 'empty base' unless pl.at(y: 2, x: 4).egc == big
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

  describe "name, parent and piles" do
    it "name and name=" do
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

    it "parent is nil for the roots" do
      expect(std.parent).to be_nil
      expect(std).to be_root
      with_parent { |p| expect(p).not_to be_root }
    end

    it "reparent and reparent_family" do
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

    it "render_pile draws a separate pile" do
      nc.create_pile(rows: 2, cols: 2) do |root|
        raw_put(root, 0, 0, "z")
        expect(root.render_pile(rasterize: false)).to equal(root)
        expect(root.render_pile).to equal(root)
        expect { root.render_pile(rasterize: 1) }.to raise_error(TypeError)
      end
    end
  end

  describe "geometry" do
    it "size and coordinates" do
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

  describe "position and z-order" do
    it "move and move_rel" do
      with_parent do |p|
        expect(p.move(5, 6).yx).to eq([5, 6])
        expect(p.move_rel(-1, 2).yx).to eq([4, 8])
        expect { std.move(1, 1) }.to raise_error(Notcurses::PlaneError)
        expect { p.move(2**31, 0) }.to raise_error(ArgumentError)
      end
    end

    it "move_top, move_bottom and the family variants (exact order of 3.0.18)" do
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

    it "move_above and move_below" do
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
    it "scrolling and autogrow" do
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

    it "scrollup scrolls the content also with the cursor at the top" do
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

    it "rotate_cw and rotate_ccw" do
      with_parent(rows: 2, cols: 4) do |p|
        expect(p.rotate_cw).to equal(p)
        expect(p.dims).to eq([2, 4])
        expect(p.rotate_ccw).to equal(p)
        odd = p.create_child(rows: 1, cols: 3)
        expect { odd.rotate_cw }.to raise_error(Notcurses::PlaneError)
      end
    end

    # ICH-637: rotate_merge resizes the plane (fill.c:446), the resize invokes the callbacks of the children
    # (notcurses.c:807-815, 1009) and then rotate_merge copies the cells with the size of the temporary plane
    # (fill.c:448-451). A resize callback that shrinks the parent made the C code write past the framebuffer. The resize
    # of the rotating plane now raises PlaneError: the C code receives -1 and skips the copy.
    context "with a resize callback that touches the rotating plane (ICH-637)" do
      before { skip "#{NcHelpers::MALLOC_DEBUG} is missing" unless File.exist?(NcHelpers::MALLOC_DEBUG) }

      def expect_clean_exit(script, timeout: 15)
        expect(NcHelpers.heap_check(script, timeout: timeout)).to eq([0, "ok\n"])
      end

      %w[rotate_cw rotate_ccw].each do |call|
        it "#{call} rejects the resize of the rotating plane and does not corrupt the heap (before: SIGSEGV)" do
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
                abort "message: \#{e.message}" unless e.message.include?("Plane#resize") &&
                                                        e.message.include?("Plane##{call}") &&
                                                        e.message.include?("try again after the rotation")
              else
                abort 'no error'
              end
              abort "dims: \#{pl.dims.inspect}" unless pl.dims == [20, 20]
              child.set_resize_callback(callback: nil)
              pl.resize(2, 2) # when the rotation is finished the guard is off: the advice of the message is true
              abort "after the rotation: \#{pl.dims.inspect}" unless pl.dims == [2, 2]
              GC.start
              pl.close
            end
            puts 'ok'
          RUBY
          expect_clean_exit(script)
        end
      end

      it "a callback that rescues the PlaneError lets the rotation complete" do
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
            abort 'resize not rejected' unless rescued
            abort "dims: #{pl.dims.inspect}" unless pl.dims == [20, 20]
            GC.start
            pl.close
          end
          puts 'ok'
        RUBY
        expect_clean_exit(script)
      end

      it "a callback that resizes another plane lets the rotation complete, and its resize is applied" do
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

      it "a nested rotation of another plane does not hide the rotating plane" do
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
              abort "message: #{e.message}" unless e.message.include?("Plane#resize") &&
                                                      e.message.include?("Plane#rotate_cw")
            else
              abort 'no error'
            end
            abort "dims: #{pl.dims.inspect}" unless pl.dims == [20, 20]
            GC.start
            pl.close
          end
          puts 'ok'
        RUBY
        expect_clean_exit(script)
      end

      it "rejects the re-entry of rotate_cw on the same plane (before: infinite recursion)" do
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
              abort "message: #{e.message}" unless e.message.include?("Plane#rotate_cw") &&
                                                      e.message.include?("framebuffer is in use")
            else
              abort 'no error'
            end
            abort "dims: #{pl.dims.inspect}" unless pl.dims == [20, 20]
            GC.start
            pl.close
          end
          puts 'ok'
        RUBY
        expect_clean_exit(script)
      end

      it "the native :maximize resizecb does not resize the rotating plane (before: corrupted heap)" do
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
              abort "message: #{e.message}" unless e.message.include?("Plane#resize_maximize") &&
                                                      e.message.include?("Plane#rotate_cw")
            else
              abort 'no error'
            end
            abort "dims: #{c.dims.inspect}" unless c.dims == [25, 100]
            GC.start
            c.close
          end
          puts 'ok'
        RUBY
        expect_clean_exit(script)
      end

      # ICH-758: :marginalized stays a Ruby trampoline; the native C one causes a SIGSEGV here (measured on 2026-12-15)
      it "the :marginalized callback does not resize the rotating plane" do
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
              abort "message: #{e.message}" unless e.message.include?("Plane#resize ") &&
                                                      e.message.include?("Plane#rotate_cw")
            else
              abort 'no error'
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

    # ICH-734: during the rotation the temporary plane "copy" is at the top of the pile (fill.c:473-481,
    # notcurses.c:667-675) and rotate_merge reads its framebuffer with the size from before the callbacks
    # (fill.c:445-451). A resize callback reached it through the z-order. The SIGSEGV is not deterministic and
    # MALLOC_CHECK_ does not see a read: the specs therefore check which planes the callback sees and which one the
    # resize hits.
    context "with the temporary plane of the rotation in the pile (ICH-734)" do
      before { skip "#{NcHelpers::MALLOC_DEBUG} is missing" unless File.exist?(NcHelpers::MALLOC_DEBUG) }

      # setup sees std, pl (10x40), child (child of pl) and sentinel (at the top of the pile) and puts in seen, from the
      # callback of child, a number (checks) of comparisons that must be true; then pl rotates
      def expect_rotation_ok(setup, checks:, call: "rotate_cw")
        script = <<~RUBY
          require 'notcurses'
          Process.setrlimit(:CORE, 0)
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            std = nc.stdplane
            pl = std.create_child(rows: 10, cols: 40)
            pl.set_fg_rgb24(0xff0000) # with the default color the rotation gives empty cells
            10.times { |y| pl.putstr('█' * 40, y: y, x: 0) }
            child = pl.create_child(rows: 1, cols: 1)
            sentinel = std.create_child(rows: 5, cols: 5)
            seen = []
            #{setup}
            pl.#{call}
            abort "callback: \#{seen.inspect}" unless seen == [true] * #{checks}
            abort "dims: \#{pl.dims.inspect}" unless pl.dims == [20, 20]
            abort 'cells' unless 20.times.all? { |y| pl.contents(y: y, x: 0, rows: 1, cols: 20) == '█' * 20 }
            GC.start
            pl.close
          end
          puts 'ok'
        RUBY
        expect(NcHelpers.heap_check(script, timeout: 15)).to eq([0, "ok\n"])
      end

      %w[rotate_cw rotate_ccw].each do |call|
        it "in #{call} the callback sees and resizes the plane below the temporary one (before: SIGSEGV)" do
          expect_rotation_ok(<<~RUBY, checks: 4, call: call)
            child.set_resize_callback do
              seen << nc.top.equal?(sentinel) << pl.pile_top.equal?(sentinel) << sentinel.above.nil?
              nc.top.resize(1, 2)
              seen << (sentinel.dims == [1, 2])
            end
          RUBY
        end
      end

      it "skips it also in the middle and at the bottom of the pile, in both directions" do
        expect_rotation_ok(<<~RUBY, checks: 5)
          child.set_resize_callback do
            fresh = std.create_child(rows: 1, cols: 1) # above the temporary plane
            seen << fresh.below.equal?(sentinel) << sentinel.above.equal?(fresh)
            [std, sentinel, pl, child, fresh].each(&:move_top) # the temporary plane stays at the bottom
            seen << nc.bottom.equal?(std) << pl.pile_bottom.equal?(std) << std.below.nil?
          end
        RUBY
      end

      it "in two nested rotations skips both temporary planes" do
        expect_rotation_ok(<<~RUBY, checks: 2)
          q = std.create_child(rows: 4, cols: 12) # not R x 2R: the callback of qchild must run (notcurses.c:870-873)
          qchild = q.create_child(rows: 1, cols: 1)
          qchild.set_resize_callback { seen << nc.top.equal?(qchild) << qchild.above.nil? }
          child.set_resize_callback { q.rotate_cw }
        RUBY
      end

      it "a user child named copy stays visible" do
        expect_rotation_ok(<<~RUBY, checks: 2)
          mine = pl.create_child(rows: 1, cols: 1, name: 'copy')
          child.set_resize_callback { seen << nc.top.equal?(mine) << sentinel.above.equal?(mine) }
        RUBY
      end

      it "among the planes created with the FFI skips only the one that is untracked, named copy and bound to the rotating plane" do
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
          seen << (tracked.below.to_ptr == skipped) # outside the rotation it stays visible
          child.set_resize_callback do
            seen << nc.top.equal?(tracked) << sentinel.above.above.above.equal?(tracked)
            seen << (tracked.below.to_ptr == other_parent) << (tracked.below.below.to_ptr == other_name)
          end
        RUBY
      end

      # a root is its own parent (notcurses.c:631)
      it "skips also an untracked root named copy while it rotates" do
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

    # ICH-214. After a scroll logrow is not 0 (notcurses.c:1780), and the C code of 3.0.18 gets the order of the rows
    # wrong: ncplane_dup copies the framebuffer in physical order (notcurses.c:791), the resize with the columns
    # unchanged reuses it in physical order (notcurses.c:902-917), and the resize that changes the columns, the rotation
    # and the merge rewrite it from row 0 without resetting logrow (notcurses.c:975-1005, fill.c:448-451,
    # render.c:602-603).
    describe "order of the rows after a scroll (ICH-214)" do
      let(:texts) { %w[aaaaaa bbbbbb cccccc dddddd eeeeee] }
      let(:visible) { texts.last(4) }

      def rows_of(plane)
        rows, cols = plane.dims
        Array.new(rows) { |y| Array.new(cols) { |x| (egc = plane.at(y: y, x: x).egc).empty? ? "." : egc }.join }
      end

      # 4x6 plane that has scrolled once: it shows lines[1..4]. paint runs before each row.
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

      # Like scrolled, but the plane has margins and the parent is already larger: resize_marginalized makes it 5x6.
      def scrolled_with_margins
        with_parent(rows: 6, cols: 8) do |parent|
          p = parent.create_child(margins: [1, 1, 1, 1], vscroll: true)
          texts.first(4).each_with_index { |line, y| p.putstr(line, y: y, x: 0) }
          p.putstr("\n#{texts[4]}")
          parent.resize(7, 8)
          yield p
        end
      end

      it "duplicate copies the rows in their order, and the copy scrolls like the plane (before: last row at the top)" do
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
        "with more rows (before: empty rows in the middle)" => [[6, 6], %w[bbbbbb cccccc dddddd eeeeee ...... ......]],
        "with fewer rows (before: one row lost)" => [[3, 6], %w[bbbbbb cccccc dddddd]],
        "with more columns (before: rotated rows)" => [[4, 8], %w[bbbbbb.. cccccc.. dddddd.. eeeeee..]],
        "with fewer columns (before: rotated rows)" => [[4, 4], %w[bbbb cccc dddd eeee]],
        "with fewer rows and more columns" => [[2, 7], %w[bbbbbb. cccccc.]]
      }.each do |name, (size, want)|
        it "resize #{name} keeps the rows in their order" do
          scrolled do |p|
            expect(p.resize(*size)).to equal(p)
            expect(rows_of(p)).to eq(want)
            first = want.first.delete(".")
            expect(p.contents(y: 0, rows: 1, cols: first.size)).to eq(first)
          end
        end
      end

      it "after the resize the plane keeps scrolling in its order" do
        scrolled do |p|
          p.resize(4, 8)
          p.putstr("\nffffffff", y: 3, x: 0)
          expect(rows_of(p)).to eq(%w[cccccc.. dddddd.. eeeeee.. ffffffff])
        end
      end

      it "resize_region with the columns unchanged and resize_maximize keep the rows in their order" do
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

      # review of PR #57: the two resizes, with the callbacks of the children, ran before the rejection by the C code
      it "resize_region rejects a region outside the plane without touching it and without callbacks" do
        scrolled do |p|
          calls = 0
          p.create_child(rows: 1, cols: 1, resize: lambda { |child|
            calls += 1
            child.parent.move(2, 3)
          })
          state = -> { [p.yx, p.dims, p.cursor, rows_of(p)] }
          before = state.call
          expect { p.resize_region(rows: 3, cols: 6, keep_y: 99, keep_rows: 1, keep_cols: 6) }
            .to raise_error(Notcurses::PlaneError, /ncplane_resize failed/)
          expect(calls).to eq(0)
          expect(state.call).to eq(before)
        end
      end

      it "resize_marginalized keeps the rows in their order" do
        with_parent(rows: 6, cols: 8, y: 0, x: 0) do |parent|
          m = parent.create_child(margins: [1, 1, 1, 1], vscroll: true)
          texts.first(4).each_with_index { |line, y| m.putstr(line, y: y, x: 0) }
          m.putstr("\n#{texts[4]}")
          parent.resize(7, 8)
          expect(rows_of(m.resize_marginalized)).to eq(visible + ["......"])
        end
      end

      it "autogrow = true straightens the rows: the growth loses none of them (before: one row lost)" do
        scrolled do |p|
          p.autogrow = true
          p.putstr("\nffffff")
          expect(rows_of(p)).to eq(visible + ["ffffff"])
          expect(p.autogrow?).to be(true)
        end
      end

      # review of PR #57: the second of the two resizes moves the cursor from x == columns to the last column
      # (notcurses.c:942-944), and the write that followed covered the last character
      it "the two resizes leave the cursor at the end of the row: the next write does not cover the last character" do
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

      it "rotate_cw and rotate_ccw rotate the visible rows (before: result rotated by one row)" do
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

      it "a rejected rotation leaves the rows in their order" do
        scrolled do |p|
          expect { p.rotate_cw }.to raise_error(Notcurses::PlaneError)
          expect(rows_of(p)).to eq(visible)
        end
      end

      it "merge_down onto a destination that has scrolled keeps the rows in their order (before: rotated)" do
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

      it "a cancelled merge leaves the destination in its order" do
        with_parent(rows: 2, cols: 4, y: 0, x: 0, vscroll: true) do |dst|
          dst.set_base(egc: "d#{"\u{1D167}" * 3_000_000}")
          dst.putstr("abcd", y: 0, x: 0)
          dst.putstr("WXYZ", y: 1, x: 0)
          dst.putstr("\nlast")
          std.create_child(rows: 1, cols: 4, y: 1, x: 0) do |src|
            src.putstr("B#{"\u{1D167}" * 1_250_000}", y: 0, x: 0) # 5 MB: with the base and the copy it exceeds 16 MiB
            expect { src.merge_down(dst) }.to raise_error(Notcurses::PlaneError, /dst has not changed/)
          end
          expect([dst.contents(y: 0, rows: 1), dst.contents(y: 1, rows: 1)]).to eq(%w[WXYZ last])
        end
      end

      it "the resize keeps the long EGCs of every row" do
        lines = %w[a b c d e].map { |base| "#{base}\u0301\u0302" * 6 } # 6 EGCs of 5 bytes: they fit in the egcpool
        scrolled(lines) do |p|
          p.resize(5, 6)
          expect(rows_of(p)).to eq(lines.last(4) + ["......"])
          p.duplicate { |copy| expect(rows_of(copy)).to eq(rows_of(p)) }
        end
      end

      it "the resize callbacks of the children also see the intermediate width, one column more" do
        scrolled do |p|
          seen = []
          p.create_child(rows: 1, cols: 1, resize: ->(child) { seen << child.parent.dims })
          p.resize(5, 6)
          expect(seen).to eq([[4, 7], [4, 6], [5, 6]])
          seen.clear
          p.resize(6, 6) # the plane is no longer scrolled: a single pass
          expect(seen).to eq([[6, 6]])
        end
      end

      # review of PR #57: the wrapper reset logrow after the callbacks of the children, which saw the rotated rows
      it "a callback that resizes the parent during the two resizes sees the rows straight and does not repeat the resizes" do
        scrolled do |p|
          seen = []
          p.create_child(rows: 1, cols: 1, resize: lambda { |child|
            parent = child.parent
            seen << [parent.dims, parent.contents(y: 0, rows: 1, cols: 6)]
            raise "too many iterations" if seen.size > 20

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
            raise "too many iterations" if sizes.size > 20

            child.parent.resize(4, 6) # fixed size: the second resize is not needed
          })
          p.autogrow = true
          expect(sizes).to eq([[4, 7], [4, 6]])
          expect(rows_of(p)).to eq(visible)
        end
      end

      {"first" => [4, 7], "second" => [4, 6]}.each do |pass, size|
        it "a scroll of the plane from a callback in the #{pass} of the two resizes loses no rows" do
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

      it "a callback that widens the plane again after the second resize does not go through a failed resize" do
        scrolled do |p|
          p.create_child(rows: 1, cols: 1, resize: lambda { |child|
            rows, cols = child.parent.dims
            child.parent.resize(rows, 7) if cols < 7
          })
          expect(p.resize(5, 8).dims).to eq([5, 8])
          expect(rows_of(p)).to eq(visible.map { |row| "#{row}.." } + ["........"])
        end
      end

      it "a wide glyph written by a callback on the extra column does not stay cut on the edge" do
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

      # review of PR #57: the resize that removes the extra column releases only the EGCs of row 0
      # (notcurses.c:998-1000), and those of the other rows stayed in the egcpool (16 MiB)
      it "the long EGCs written by a callback on the extra column do not stay in the egcpool" do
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

      it "if the first of the two resizes fails the plane does not change" do
        scrolled do |p|
          allow(Notcurses::FFI).to receive(:ncplane_resize).and_return(-1)
          expect { p.resize(5, 6) }.to raise_error(Notcurses::PlaneError, /ncplane_resize failed/)
          expect([p.dims, rows_of(p)]).to eq([[4, 6], visible])
        end
      end

      it "if the second of the two resizes fails the plane is left with one extra column, and the method says so" do
        scrolled do |p|
          calls = 0
          allow(Notcurses::FFI).to receive(:ncplane_resize).and_wrap_original do |original, *args|
            ((calls += 1) == 2) ? -1 : original.call(*args)
          end
          expect { p.resize(5, 6) }.to raise_error(Notcurses::PlaneError, /one extra column/)
          expect([p.dims, rows_of(p)]).to eq([[4, 7], %w[bbbbbb. cccccc. dddddd. eeeeee.]])
        end
      end

      it "without the private fields (a library other than 3.0.18) does not correct and does not raise" do
        scrolled do |p|
          allow(Notcurses).to receive(:lib_version_components).and_return([3, 0, 16, 0])
          expect(p.duplicate(&:dims)).to eq([4, 6])
          expect { p.rotate_cw }.to raise_error(Notcurses::PlaneError)
          p.autogrow = true
          expect(p.resize(4, 8).dims).to eq([4, 8])
          expect(p.fade_context(&:iterations)).to be_between(1, 255) if nc.can_fade?
        end
      end

      # The wrapper took a framebuffer at the same address as before the first resize for a failed malloc. The callback of
      # a child can put the plane back to its previous size, and then glibc can give the freed address back (ICH-793).
      context "when a callback puts the plane back to its previous size (ICH-793)" do
        # Callback that in resize number nth puts back the size that plane had before that resize, and raises. From then
        # on the wrapper reads the address that the framebuffer had before that resize.
        def put_back(plane, nth: 1)
          before = [framebuffer_address(plane), plane.dims]
          calls = 0
          lambda do |_|
            calls += 1
            before = [framebuffer_address(plane), plane.dims] if calls < nth
            next if calls != nth

            address, size = before
            plane.resize(*size)
            fix_framebuffer_address(address)
            raise ArgumentError, "from the callback"
          end
        end

        # size nil: the size of the pile
        {
          "resize" => [->(p) { p.resize(5, 6) }, [5, 6]],
          "resize_region" => [->(p) { p.resize_region(rows: 5, cols: 6, keep_rows: 4, keep_cols: 6) }, [5, 6]],
          "resize_maximize" => [->(p) { p.resize_maximize }, nil],
          "autogrow=" => [->(p) { p.autogrow = true }, [4, 6]]
        }.each do |name, (call, size)|
          it "#{name} does its work and raises the exception of the callback (before: a false PlaneError)" do
            scrolled do |p|
              p.create_child(rows: 1, cols: 1, resize: put_back(p))
              expect { call.call(p) }.to raise_error(ArgumentError, "from the callback")
              expect([p.dims, p.autogrow?]).to eq([size || nc.dims, name == "autogrow="])
              expect(Array.new(4) { |y| p.contents(y: y, rows: 1) }).to eq(visible)
              expect(nc.callback_errors).to eq([])
            end
          end
        end

        # not scrolled: the callback runs in the first of the two steps of resize_region, not in straighten_rows!
        it "resize_region in two steps does its work and raises the exception of the callback" do
          with_parent(rows: 3, cols: 8) do |p|
            %w[abcdefgh ijklmnop qrstuvwx].each_with_index { |line, y| p.putstr(line, y: y, x: 0) }
            p.create_child(rows: 1, cols: 1, resize: put_back(p))
            expect { p.resize_region(rows: 3, cols: 6, keep_x: 2, keep_rows: 3, keep_cols: 6) }
              .to raise_error(ArgumentError, "from the callback")
            expect([p.dims, p.yx, rows_of(p)]).to eq([[3, 6], [3, 6], %w[cdefgh klmnop ......]])
            expect(nc.callback_errors).to eq([])
          end
        end

        it "resize_marginalized does its work and raises the exception of the callback (before: a false PlaneError)" do
          scrolled_with_margins do |p|
            p.create_child(rows: 1, cols: 1, resize: put_back(p))
            expect { p.resize_marginalized }.to raise_error(ArgumentError, "from the callback")
            expect([p.dims, p.yx, rows_of(p)]).to eq([[5, 6], [1, 1], visible + ["......"]])
          end
        end

        # The callback set with the FFI layer runs first, the Ruby one of the other child after it.
        it "a callback set with Notcurses::FFI does it and a Ruby one raises: resize does its work and raises that exception" do
          scrolled do |p|
            p.create_child(rows: 1, cols: 1, resize: ->(_) { raise ArgumentError, "from the callback" })
            address = framebuffer_address(p)
            done = false
            callback = ::FFI::Function.new(:int, [:pointer]) do |_|
              next 0 if done

              done = true
              fix_framebuffer_address(address)
              Notcurses::FFI.ncplane_resize_simple(p.to_ptr, 4, 6)
              0
            end
            child = p.create_child(rows: 1, cols: 1)
            Notcurses::FFI.ncplane_set_resizecb(child.to_ptr, callback)
            expect { p.resize(5, 6) }.to raise_error(ArgumentError, "from the callback")
            expect([done, p.dims, nc.callback_errors]).to eq([true, [5, 6], []])
          end
        end

        # No child of the plane has a Ruby callback: before ICH-841 the wrapper took the applied resize for a failed one.
        it "a callback set with Notcurses::FFI does it and the one of a grandchild raises: resize does its work and raises it" do
          scrolled do |p|
            child = p.create_child(rows: 1, cols: 1)
            child.create_child(rows: 1, cols: 1, resize: ->(_) { raise ArgumentError, "from the callback" })
            address = framebuffer_address(p)
            done = false
            callback = ::FFI::Function.new(:int, [:pointer]) do |ptr|
              next 0 if done

              done = true
              fix_framebuffer_address(address)
              Notcurses::FFI.ncplane_resize_simple(p.to_ptr, 4, 6)
              Notcurses::FFI.ncplane_resize_simple(ptr, 2, 2)
            end
            Notcurses::FFI.ncplane_set_resizecb(child.to_ptr, callback)
            expect { p.resize(5, 6) }.to raise_error(ArgumentError, "from the callback")
            expect([done, p.dims, nc.callback_errors]).to eq([true, [5, 6], []])
          end
        end

        it "a callback that widens the plane again in the second resize and raises: the resize is applied (before: 4x7)" do
          scrolled do |p|
            sizes = []
            action = put_back(p, nth: 2)
            p.create_child(rows: 1, cols: 1, resize: lambda { |child|
              sizes << p.dims
              action.call(child)
            })
            expect { p.resize(5, 6) }.to raise_error(ArgumentError, "from the callback")
            expect(sizes.first(3)).to eq([[4, 7], [4, 6], [4, 7]])
            expect([p.dims, rows_of(p)]).to eq([[5, 6], visible + ["......"]])
          end
        end
      end

      # A callback set with the FFI layer does not go through the Ruby trampoline of the wrapper: it ran with the logrow of
      # before the resize, and a resize of the plane done by the callback put the rows out of order.
      context "when a child has a resize callback set with Notcurses::FFI (ICH-841)" do
        let(:raw_callbacks) { [] } # keeps them alive until the end of the example

        # Sets the block as the resize callback of child with the raw function.
        # @return [::FFI::Function]
        def raw_callback(child, &block)
          raw_callbacks << ::FFI::Function.new(:int, [:pointer], &block)
          Notcurses::FFI.ncplane_set_resizecb(child.to_ptr, raw_callbacks.last)
          raw_callbacks.last
        end

        # Raw callback on child that resizes plane only once, and returns rc.
        def resize_once(child, plane, size, rc: 0)
          done = false
          raw_callback(child) do |_|
            unless done
              done = true
              yield if block_given?
              Notcurses::FFI.ncplane_resize_simple(plane.to_ptr, *size)
            end
            rc
          end
        end

        def callback_of(child) = Notcurses::FFI.ncplane_resizecb(child.to_ptr)

        sizes = {"its previous size" => [4, 6], "another size" => [4, 9]}

        # want nil: the size of the pile for resize_maximize, the one that the callback has given for autogrow=
        {
          "resize" => [->(p) { p.resize(5, 6) }, [5, 6]],
          "resize_region" => [->(p) { p.resize_region(rows: 5, cols: 6, keep_rows: 4, keep_cols: 6) }, [5, 6]],
          "resize_maximize" => [->(p) { p.resize_maximize }, nil],
          "autogrow=" => [->(p) { p.autogrow = true }, nil]
        }.each do |name, (call, want)|
          sizes.each do |title, size|
            it "#{name} keeps the order of the rows if the callback gives the plane #{title} (before: last row first)" do
              scrolled do |p|
                child = p.create_child(rows: 1, cols: 1)
                callback = resize_once(child, p, size)
                call.call(p)
                expect(Array.new(4) { |y| p.contents(y: y, rows: 1) }).to eq(visible)
                expect(p.dims).to eq(want || ((name == "autogrow=") ? size : nc.dims))
                expect(callback_of(child)).to eq(callback)
              end
            end
          end
        end

        sizes.each do |title, size|
          it "resize_marginalized keeps the order of the rows if the callback gives the plane #{title}" do
            scrolled_with_margins do |p|
              resize_once(p.create_child(rows: 1, cols: 1), p, size)
              p.resize_marginalized
              expect([p.dims, p.yx, rows_of(p)]).to eq([[5, 6], [1, 1], visible + ["......"]])
            end
          end
        end

        it "the callback runs once for each C resize and sees the rows straight (before: rotated in the first one)" do
          scrolled do |p|
            seen = []
            raw_callback(p.create_child(rows: 1, cols: 1)) do |_|
              seen << [p.dims, p.contents(y: 0, rows: 1, cols: 6)]
              0
            end
            p.resize(5, 6)
            expect(seen).to eq([[[4, 7], "bbbbbb"], [[4, 6], "bbbbbb"], [[5, 6], "bbbbbb"]])
          end
        end

        {"first" => [4, 7], "second" => [4, 6]}.each do |pass, size|
          it "a scroll done by the callback in the #{pass} of the two resizes loses no rows" do
            scrolled do |p|
              done = false
              raw_callback(p.create_child(rows: 1, cols: 1)) do |_|
                if !done && p.dims == size
                  done = true
                  Notcurses::FFI.ncplane_scrollup(p.to_ptr, 1)
                end
                0
              end
              p.resize(3, 6)
              expect(rows_of(p)).to eq(%w[cccccc dddddd eeeeee])
            end
          end
        end

        # the wrapper took the applied resize for a failed one: same framebuffer address, and -1 from the C function
        it "a callback that gives back the previous size and returns -1: resize does its work and raises (before: 4x6)" do
          scrolled do |p|
            address = framebuffer_address(p)
            resize_once(p.create_child(rows: 1, cols: 1), p, [4, 6], rc: -1) { fix_framebuffer_address(address) }
            expect { p.resize(5, 6) }.to raise_error(Notcurses::PlaneError, /ncplane_resize_simple failed/)
            expect([p.dims, rows_of(p)]).to eq([[5, 6], visible + ["......"]])
          end
        end

        it "a callback that gives back the previous size and returns -1: resize_region does both steps and raises" do
          with_parent(rows: 3, cols: 8) do |p|
            %w[abcdefgh ijklmnop qrstuvwx].each_with_index { |line, y| p.putstr(line, y: y, x: 0) }
            address = framebuffer_address(p)
            resize_once(p.create_child(rows: 1, cols: 1), p, [3, 8], rc: -1) { fix_framebuffer_address(address) }
            expect { p.resize_region(rows: 3, cols: 6, keep_x: 2, keep_rows: 3, keep_cols: 6) }
              .to raise_error(Notcurses::PlaneError, /ncplane_resize failed/)
            expect([p.dims, p.yx, rows_of(p)]).to eq([[3, 6], [3, 6], %w[cdefgh klmnop ......]])
          end
        end

        it "after a failed C resize the child still has its callback" do
          scrolled do |p|
            child = p.create_child(rows: 1, cols: 1)
            callback = raw_callback(child) { |_| 0 }
            allow(Notcurses::FFI).to receive(:ncplane_resize).and_return(-1)
            expect { p.resize(5, 6) }.to raise_error(Notcurses::PlaneError, /ncplane_resize failed/)
            expect(callback_of(child)).to eq(callback)
            expect(nc.replaced_callbacks).to eq({})
          end
        end

        # The C code calls the children from the last one created.
        it "a child with :realign that runs first does not change the result" do
          scrolled do |p|
            resize_once(p.create_child(rows: 1, cols: 1), p, [4, 6])
            p.create_child(rows: 1, cols: 1, y: :bottom, resize: :realign)
            p.resize(5, 6)
            expect(rows_of(p)).to eq(visible + ["......"])
          end
        end

        it "a callback of a grandchild that runs because of a native :maximize keeps the order of the rows" do
          scrolled do |p|
            child = p.create_child(rows: 1, cols: 1)
            native = described_class.native_function("ncplane_resize_maximize")
            Notcurses::FFI.ncplane_set_resizecb(child.to_ptr, native)
            resize_once(child.create_child(rows: 1, cols: 1), p, [4, 6])
            p.resize(5, 6)
            expect(rows_of(p)).to eq(visible + ["......"])
          end
        end

        it "with a callback of the wrapper that runs first, the wrapper does not touch the callbacks of the children" do
          scrolled do |p|
            resize_once(p.create_child(rows: 1, cols: 1), p, [4, 6])
            runs = 0
            p.create_child(rows: 1, cols: 1, resize: ->(_) { runs += 1 })
            p.create_child(rows: 1, cols: 1, y: :bottom, resize: :realign)
            expect(Notcurses::FFI).not_to receive(:ncplane_set_resizecb)
            p.resize(5, 6)
            expect([runs, rows_of(p)]).to eq([3, visible + ["......"]])
          end
        end

        # A trap handler, here a TracePoint right before the C function called name. It runs once, and only after the
        # first C resize has started.
        def handler_before(name)
          started = done = false
          TracePoint.new(:c_call) do |tp|
            started ||= tp.method_id == :ncplane_resize
            next if done || !started || tp.method_id != name

            done = true
            yield
          end
        end

        it "an exception that arrives before the callback leaves the rows straight and the callback on the child" do
          scrolled do |p|
            child = p.create_child(rows: 1, cols: 1)
            callback = raw_callback(child) { |_| 0 }
            handler = handler_before(:ncplane_parent) { raise ArgumentError, "from the handler" }
            expect { handler.enable { p.resize(5, 6) } }.to raise_error(ArgumentError, "from the handler")
            expect([p.dims, rows_of(p)]).to eq([[5, 6], visible + ["......"]])
            expect([callback_of(child), nc.replaced_callbacks]).to eq([callback, {}])
          end
        end

        it "a handler that moves the child to another plane right before the C resize does not lose its callback" do
          scrolled do |p|
            other = p.create_child(rows: 2, cols: 2)
            child = p.create_child(rows: 1, cols: 1)
            calls = 0
            callback = raw_callback(child) { |_| (calls += 1) && 0 }
            handler_before(:ncplane_resize) { child.reparent(other) }.enable { p.resize(5, 6) }
            expect([calls, rows_of(p)]).to eq([0, visible + ["......"]])
            expect([callback_of(child), nc.replaced_callbacks]).to eq([callback, {}])
            other.resize(3, 3)
            expect(calls).to eq(1)
          end
        end

        # The wrapper cannot tell whether a plane that it does not know has moved or is gone: it does not touch it.
        it "a plane of Notcurses::FFI that a handler moves gets its callback back at the next resize" do
          scrolled do |p|
            other = p.create_child(rows: 2, cols: 2)
            opts = Notcurses::FFI::NcPlaneOptions.new
            opts[:rows] = opts[:cols] = 1
            child = Notcurses::FFI.ncplane_create(p.to_ptr, opts)
            calls = 0
            raw_callbacks << ::FFI::Function.new(:int, [:pointer]) { |_| (calls += 1) && 0 }
            Notcurses::FFI.ncplane_set_resizecb(child, raw_callbacks.last)
            handler_before(:ncplane_resize) { Notcurses::FFI.ncplane_reparent(child, other.to_ptr) }.enable { p.resize(5, 6) }
            expect([calls, rows_of(p)]).to eq([0, visible + ["......"]])
            other.resize(3, 3)
            expect([calls, nc.replaced_callbacks]).to eq([1, {}])
            expect(Notcurses::FFI.ncplane_resizecb(child)).to eq(raw_callbacks.last)
          end
        end

        it "a handler that removes the callback right after the wrapper has read it: the change of the handler stays" do
          scrolled do |p|
            child = p.create_child(rows: 1, cols: 1)
            calls = 0
            raw_callback(child) { |_| (calls += 1) && 0 }
            done = false
            handler = TracePoint.new(:c_return) do |tp|
              next if done || tp.method_id != :ncplane_resizecb

              done = true
              child.set_resize_callback(callback: nil)
            end
            handler.enable { p.resize(5, 6) }
            expect([done, calls, child.resize_callback, rows_of(p)]).to eq([true, 0, nil, visible + ["......"]])
          end
        end

        it "a handler that removes the callback inside the function of the wrapper: the callback does not run any more" do
          scrolled do |p|
            child = p.create_child(rows: 1, cols: 1)
            calls = 0
            raw_callback(child) { |_| (calls += 1) && 0 }
            handler_before(:ncplane_parent) { child.set_resize_callback(callback: nil) }.enable { p.resize(5, 6) }
            expect([calls, child.resize_callback, rows_of(p)]).to eq([0, nil, visible + ["......"]])
          end
        end

        # The wrapper read the callback twice, and called the NULL that the handler had left between the two reads.
        it "a handler that removes the callback at any point of the resize does not crash the process (before: SIGSEGV)" do
          script = <<~'RUBY'
            require 'notcurses'
            Process.setrlimit(:CORE, 0)
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                    drain_input: true) do |nc|
              callback = FFI::Function.new(:int, [:pointer]) { |_| 0 }
              point = 0
              fired = true
              while fired
                point += 1
                fired = false
                pl = nc.stdplane.create_child(rows: 4, cols: 6, vscroll: true)
                %w[aaaaaa bbbbbb cccccc dddddd].each_with_index { |line, y| pl.putstr(line, y: y, x: 0) }
                pl.putstr("\neeeeee")
                child = pl.create_child(rows: 1, cols: 1)
                Notcurses::FFI.ncplane_set_resizecb(child.to_ptr, callback)
                seen = 0
                trace = TracePoint.new(:c_return) do |tp|
                  next if fired || !tp.path.end_with?('notcurses/plane.rb') || (seen += 1) < point

                  fired = true
                  child.set_resize_callback(callback: nil)
                end
                trace.enable { pl.resize(5, 6) }
                rows = Array.new(4) { |y| pl.contents(y: y, rows: 1) }
                abort "point #{point}: #{rows}" unless rows == %w[bbbbbb cccccc dddddd eeeeee]
                pl.family_destroy
              end
              abort "only #{point} points" if point < 100
            end
            puts 'ok'
          RUBY
          expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
        end

        it "a handler cannot move a plane inside the function of the wrapper, as inside a Ruby callback" do
          scrolled do |p|
            other = p.create_child(rows: 2, cols: 2)
            child = p.create_child(rows: 1, cols: 1)
            callback = raw_callback(child) { |_| 0 }
            handler = handler_before(:ncplane_parent) { child.reparent(other) }
            expect { handler.enable { p.resize(5, 6) } }.to raise_error(Notcurses::PlaneError, /Plane#reparent is not allowed/)
            expect([child.parent, callback_of(child), rows_of(p)]).to eq([p, callback, visible + ["......"]])
          end
        end

        it "resize_region in two steps, after a scroll, keeps the order of the rows if the callback resizes the plane" do
          scrolled do |p|
            resize_once(p.create_child(rows: 1, cols: 1), p, [4, 6])
            p.resize_region(rows: 4, cols: 4, keep_x: 2, keep_rows: 4, keep_cols: 4)
            expect(rows_of(p)).to eq(%w[bbbb cccc dddd eeee])
          end
        end

        lines = %w[abcdefgh ijklmnop qrstuvwx]
        {"first" => 1, "second" => 2}.each do |step, number|
          it "a scroll done by the callback in the #{step} of the two steps of resize_region loses no rows" do
            with_parent(rows: 3, cols: 8, vscroll: true) do |p|
              lines.each_with_index { |line, y| p.putstr(line, y: y, x: 0) }
              calls = 0
              raw_callback(p.create_child(rows: 1, cols: 1)) do |_|
                if (calls += 1) == number
                  Notcurses::FFI.ncplane_cursor_move_yx(p.to_ptr, p.dims[0] - 1, 0)
                  Notcurses::FFI.ncplane_scrollup(p.to_ptr, 1)
                end
                0
              end
              p.resize_region(rows: 3, cols: 6, keep_x: 2, keep_rows: 3, keep_cols: 6)
              expect([calls, rows_of(p)]).to eq([2, %w[klmnop stuvwx ......]])
            end
          end
        end
      end

      # A trap handler (here a TracePoint right before the first C resize) that resizes another plane runs the resize
      # callback of a child of that plane: it says nothing about the resize that has not started yet.
      it "a handler that resizes another plane before the first resize does not change the order of the rows" do
        scrolled do |p|
          other = p.create_child(rows: 2, cols: 2)
          called = 0
          other.create_child(rows: 1, cols: 1, resize: ->(_) { called += 1 })
          armed = true
          trace = TracePoint.new(:c_call) do |tp|
            next unless armed && tp.method_id == :ncplane_resize

            armed = false
            other.resize(3, 3)
          end
          trace.enable { p.resize(5, 6) }
          expect([armed, called]).to eq([false, 1])
          expect([p.dims, rows_of(p)]).to eq([[5, 6], visible + ["......"]])
        end
      end

      # The C code calls the callback of a root plane without a resize of the plane (render.c:110-114, ICH-793).
      it "a handler that renders the pile of a root plane before the first resize does not change the order of the rows" do
        script = <<~'RUBY'
          require 'notcurses'
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true, margins: [1, 1, 1, 1]) do |nc|
            called = 0
            root = nc.create_pile(rows: 4, cols: 6, vscroll: true, resize: ->(_) { called += 1 })
            %w[aaaaaa bbbbbb cccccc dddddd].each_with_index { |line, y| root.putstr(line, y: y, x: 0) }
            root.putstr("\neeeeee")
            armed = true
            trace = TracePoint.new(:c_call) do |tp|
              next unless armed && tp.method_id == :ncplane_resize

              armed = false
              root.render_pile(rasterize: false)
            end
            trace.enable { root.resize(5, 6) }
            abort "callback: #{called}" unless called == 1
            rows = Array.new(4) { |y| root.contents(y: y, rows: 1) }
            abort "rows: #{rows}" unless rows == %w[bbbbbb cccccc dddddd eeeeee]
            root.close
          end
          puts 'ok'
        RUBY
        expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
      end

      # rule 23: a resize callback that changes the plane during the two resizes
      it "a callback that scrolls, erases or resizes the plane during the two resizes does not corrupt the memory" do
        skip "#{NcHelpers::MALLOC_DEBUG} is missing" unless File.exist?(NcHelpers::MALLOC_DEBUG)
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

      # the scrolling stdplane stays like that for the whole context: in a child process
      it "on the stdplane that has scrolled, duplicate, merge_down and the fades follow the visible rows" do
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
            # the fade before the merge, which resets logrow; xterm-256color with COLORTERM can fade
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

  describe "cursor" do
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

    it "rejects positions outside the plane without changing the cursor" do
      with_parent(rows: 3, cols: 4) do |p|
        p.move_cursor(1, 2)
        expect { p.move_cursor(3, 0) }.to raise_error(Notcurses::PlaneError)
        expect { p.move_cursor(0, 4) }.to raise_error(Notcurses::PlaneError)
        expect { p.move_cursor(-2, 0) }.to raise_error(Notcurses::PlaneError)
        expect { p.move_cursor(-1, 0) }.to raise_error(Notcurses::PlaneError) # -1 does not mean "stay": use nil
        expect { p.move_cursor_rel(-2, 0) }.to raise_error(Notcurses::PlaneError)
        expect(p.cursor).to eq([1, 2])
        expect { p.move_cursor("1", 0) }.to raise_error(TypeError)
      end
    end
  end

  describe "identity and borrowed planes" do
    it "two wrappers of the same plane are ==" do
      with_parent do |p|
        other = described_class.new(p.address_ptr, owned: false, context: nc, tracked: false)
        expect(other).to eq(p)
        expect(other.hash).to eq(p.hash)
        expect(other).not_to be_owned
      end
    end

    it "a borrowed plane becomes closed at the next destruction of planes" do
      with_parent do |p|
        borrowed = described_class.new(p.address_ptr, owned: false, context: nc, tracked: false)
        expect(borrowed).not_to be_closed
        p.create_child(rows: 1, cols: 1).close
        expect(borrowed).to be_closed
        expect { borrowed.dims }.to raise_error(Notcurses::ClosedError)
        expect(p).not_to be_closed
      end
    end

    it "rejects a NULL pointer" do
      expect { described_class.new(::FFI::Pointer::NULL, context: nc) }.to raise_error(Notcurses::PlaneError)
    end

    it "a closed plane is not == to the new plane that reuses its address" do
      with_parent do |p|
        old = p.create_child(rows: 1, cols: 1)
        addr = old.address
        old.close
        # glibc immediately reuses the freed block of the same size
        fresh = Array.new(50) { p.create_child(rows: 1, cols: 1) }.find { |pl| pl.address == addr }
        skip "malloc did not reuse the address" unless fresh
        expect(old).to eq(old)
        expect(old).not_to eq(fresh)
        expect(old.eql?(fresh)).to be(false)
        expect({old => :old}[fresh]).to be_nil
      end
    end

    it "rejects a second tracked or owned wrapper of a plane that already has an open wrapper" do
      with_parent do |p|
        c = p.create_child(rows: 1, cols: 1, resize: ->(_) {})
        # a tracked one would evict c and its resize trampoline; an owned one would destroy the plane under c
        expect { described_class.new(c.to_ptr, owned: false, context: nc) }.to raise_error(ArgumentError, /already/)
        expect { described_class.new(c.to_ptr, context: nc, tracked: false) }.to raise_error(ArgumentError, /already/)
        expect(c).not_to be_closed
        expect(c.resize_callback).to be_a(Proc)
      end
    end
  end

  describe "text" do
    let(:red) { Notcurses::Channels.rgb(255, 0, 0, 0, 0, 0) }

    it "putstr writes from the cursor or from (y, x) and returns the columns" do
      with_parent(rows: 3, cols: 10) do |p|
        expect(p.putstr("ciao", y: 1, x: 2)).to eq(4)
        expect(p.cursor).to eq([1, 6])
        expect(p.putstr("!")).to eq(1)
        expect(p.contents(y: 1, rows: 1)).to eq("ciao!")
        expect(p.putstr("")).to eq(0)
        expect(p.putstr("漢", y: 0, x: 0)).to eq(2)
      end
    end

    it "putstr with align: aligns in the row" do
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

    # ICH-773: the fast path of the check of y: and x: (coord!) used is_a?(Integer) and returned the fake integer, after
    # the read of the pointer: ruby-ffi called its to_int in the conversion, before ncplane_putstr_yx.
    it "putstr rejects a fake y: and x: without calling their methods and without writing" do
      with_parent(rows: 3, cols: 10) do |p|
        %i[y x].each do |axis|
          fake = NcHelpers::FakeInteger.new(1)
          expect { p.putstr("ab", axis => fake) }.to raise_error(TypeError, /#{axis} must be Integer/)
          expect(fake.calls).to be_empty
        end
        expect(p.contents).to eq("")
      end
    end

    # ICH-773, review of PR #93: on the scrolling stdplane the wrap check of write_text! asked x.is_a?(Integer) and
    # computed cols - x, after the read of the pointer and before coord!. The scrolling stdplane stays like that for the
    # whole context: in a child process.
    it "putstr on the scrolling stdplane rejects a fake x: without calling its methods and without writing" do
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
            puts "no error"
          rescue TypeError => e
            puts "error #{e.message}"
          end
          puts "calls #{fake.calls.inspect}"
          puts "content #{std.contents.strip.inspect}"
        end
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("error x must be Integer", "calls []", 'content ""')
    end

    # ICH-773, targeted review of PR #93: the prediction of the wrap treated an x: that is not an Integer as
    # "use the cursor", and with the cursor on the last column the stdplane did a render (ncpile_render) before the
    # TypeError of coord!. In a child process, like the spec above.
    it "putstr on the scrolling stdplane rejects an x: that is not an Integer before the render of the wrap" do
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
            puts "no error"
          rescue TypeError => e
            puts "error #{e.message}"
          end
          puts "render #{$renders - before}"
          puts "content #{std.contents.strip.inspect}"
        end
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("error x must be Integer, not String", "render 0", 'content ""')
    end

    # The prediction of the wrap started from the column of the cursor also with align:, which starts from a column of
    # its own: each line of puttext after the first one could do a useless ncpile_render (ICH-622). Several lines do
    # only one in total, before the first line: the window may have changed, and the text would make the C code resize
    # it halfway. In a child process, as above.
    it "on the scrolling stdplane an aligned line that fits does not do the render first, a text with a newline does only one" do
      script = <<~'RUBY'
        require 'notcurses'
        $renders = 0
        Notcurses::FFI.singleton_class.prepend(Module.new { def ncpile_render(*) = ($renders += 1) && super })
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                drain_input: true) do |nc|
          std = nc.stdplane
          std.scrolling = true
          { puttext: -> { std.puttext("riga uno\nriga due\nriga tre", y: 1) }, one_row: -> { std.puttext('riga', y: 1) },
            left: -> { std.putstr('ab', y: 4, align: :left) }, center: -> { std.putstr('ab', y: 5, align: :center) },
            right: -> { std.putstr('ab', y: 6, align: :right) },
            stained: -> { std.putstr('ab', y: 7, align: :right, stained: true) },
            wide: -> { std.putstr('x' * 80, y: 8, align: :center) },
            wrap: -> { std.putstr('ab') }, newline: -> { std.putstr("a\nb", y: 9, x: 0) } }.each do |name, call|
            std.move_cursor(0, std.dims[1] - 1)
            before = $renders
            call.call
            puts "#{name} #{$renders - before}"
          end
        end
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 30)
      expect(timed_out).to be(false), out
      expect(out.lines(chomp: true)).to eq(["puttext 1", "one_row 0", "left 0", "center 0", "right 0", "stained 0", "wide 0",
        "wrap 1", "newline 1"])
      expect(status.exitstatus).to eq(0), out
    end

    # ICH-773, review of PR #93: Cell.egc_with_graphemes! asked egc.is_a?(Integer) and called egc.chr after the read of
    # the pointer of putegc. Since batch 60 (ICH-780) egc_to_write! and Util.string! no longer ask is_a?(String) either.
    it "putegc rejects a fake integer without calling its chr or to_int and without writing" do
      with_parent(rows: 2, cols: 5) do |p|
        fake = NcHelpers::FakeInteger.new(97)
        expect { p.putegc(fake, y: 0, x: 0) }.to raise_error(TypeError, /egc must be String/)
        expect(fake.calls).to be_empty
        expect(p.contents).to eq("")
      end
    end

    # ICH-780: these methods read the pointer and then asked the argument for nil?, is_a? or the methods of String. A
    # user object can close the plane while it answers, and the C function receives the freed pointer; with a nil? that
    # lies, the check of the argument is skipped. The specs check that no method of the argument is called: without
    # calls, the object cannot close the plane.
    describe "user objects after the read of the pointer (ICH-780)" do
      let(:liar) { NcHelpers::Hostile.new(nil?: true, is_a?: true) }

      it "putstr, puttext and move_cursor reject coordinates that claim to be nil without calling their methods" do
        with_parent(rows: 2, cols: 5) do |p|
          expect { p.putstr("a", y: liar) }.to raise_error(TypeError, /y must be Integer/)
          expect { p.putstr("a", x: liar) }.to raise_error(TypeError, /x must be Integer/)
          expect { p.puttext("a", y: liar) }.to raise_error(TypeError, /y must be Integer/)
          expect { p.move_cursor(liar, 0) }.to raise_error(TypeError, /y must be Integer/)
          expect { p.move_cursor(0, liar) }.to raise_error(TypeError, /x must be Integer/)
          expect(liar.calls).to be_empty
          expect(p.contents).to eq("")
        end
      end

      it "putstr and putegc write a subclass of String without calling its methods" do
        with_parent(rows: 2, cols: 5) do |p|
          text = NcHelpers::RecordingString.new("àb")
          egc = NcHelpers::RecordingString.new("é")
          expect(p.putstr(text, y: 0, x: 0)).to eq(2)
          expect(p.putegc(egc, y: 1, x: 0)).to eq(1)
          # the second time the EGC comes from the cache of the checks of the context
          expect(p.putegc(egc, y: 1, x: 1)).to eq(1)
          expect([text.calls, egc.calls]).to eq([[], []])
          expect(p.contents).to eq("àbéé")
        end
      end

      # Targeted review of PR #96, finding 3: the error messages of Cell.egc_with_graphemes! called inspect of the
      # original argument, after the read of the pointer of putegc.
      it "putegc rejects a subclass of String without calling its inspect" do
        with_parent(rows: 1, cols: 5) do |p|
          two = NcHelpers::RecordingString.new("ab")
          tab = NcHelpers::RecordingString.new("\t")
          expect { p.putegc(two, y: 0, x: 0) }.to raise_error(ArgumentError, 'egc = "ab" contains more than one grapheme cluster')
          expect { p.putegc(tab, y: 0, x: 0) }.to raise_error(ArgumentError, 'egc = "\t" contains a control character')
          expect([two.calls, tab.calls]).to eq([[], []])
          expect(p.contents).to eq("")
        end
      end

      # Review of PR #96, finding 2: putegc copied the String to look it up in the cache of the checks also for a
      # printable ASCII character, which never enters the cache, and Util.string! copied it again. As in line_cell!, a
      # single printable ASCII byte is written from the copy without other checks.
      it "putegc writes a printable ASCII character without the grapheme checks" do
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

      it "hline rejects a user len, cell, coordinates and colors without calling their methods" do
        with_parent(rows: 2, cols: 5) do |p|
          expect { p.hline("-", liar, y: 0, x: 0) }.to raise_error(TypeError, /len must be Integer/)
          expect { p.hline(liar, 1, y: 0, x: 0) }.to raise_error(TypeError, /cell must be Notcurses::Cell or String/)
          expect { p.hline("-", 1, y: liar, x: 0) }.to raise_error(TypeError, /y must be Integer/)
          expect { p.hline("-", 1, y: 0, x: 0, from: liar, to: liar) }.to raise_error(TypeError, /from must be/)
          expect(liar.calls).to be_empty
          expect(p.contents).to eq("")
        end
      end

      it "hline and vline draw with a subclass of String without calling its methods" do
        with_parent(rows: 3, cols: 5) do |p|
          dash = NcHelpers::RecordingString.new("-")
          wide = NcHelpers::RecordingString.new("é")
          p.hline(dash, 2, y: 0, x: 0)
          p.vline(wide, 2, y: 1, x: 0)
          expect([dash.calls, wide.calls]).to eq([[], []])
          expect(p.contents).to eq("--éé")
        end
      end

      it "putc rejects an object that claims to be a Cell without calling its methods" do
        with_parent(rows: 2, cols: 5) do |p|
          expect { p.putc(liar, y: 0, x: 0) }.to raise_error(TypeError, "cell must be Notcurses::Cell, not NcHelpers::Hostile")
          expect(liar.calls).to be_empty
        end
      end

      it "as_rgba rejects coordinates that claim to be nil without calling their methods" do
        with_parent(rows: 2, cols: 5) do |p|
          expect { p.as_rgba(:half, y: liar) }.to raise_error(TypeError, /y must be Integer/)
          expect(liar.calls).to be_empty
        end
      end

      it "fchannel= passes to the C function the value of a subclass of Channel without calling its value" do
        with_parent(rows: 2, cols: 5) do |p|
          channel = Class.new(Notcurses::Channel) { def value = raise("user value") }.new(value: 0xffff_ffff)
          expect(Notcurses::FFI).to receive(:ncplane_set_fchannel).and_wrap_original do |c_call, ptr, value|
            expect(value).to eql(0xffff_ffff & Notcurses::Util::CHANNEL_MASK)
            c_call.call(ptr, value)
          end
          p.fchannel = channel
          expect(p.fchannel.value).to eq(0xffff_ffff & Notcurses::Util::CHANNEL_MASK)
        end
      end
    end

    it "putstr on a plane that does not scroll rejects, without writing, the text that does not fit in the row" do
      with_parent(rows: 2, cols: 5) do |p|
        expect { p.putstr("123456", y: 0, x: 0) }.to raise_error(Notcurses::PlaneError, /does not fit/)
        expect { p.putstr("a\nb", y: 0, x: 0) }.to raise_error(Notcurses::PlaneError, /scrolls/)
        expect(p.contents).to eq("")
        p.putstr("12345", y: 1, x: 0)
        expect(p.cursor).to eq([1, 5])
        expect { p.putstr("a") }.to raise_error(Notcurses::PlaneError)
      end
    end

    it "putstr on a plane that scrolls wraps and scrolls" do
      with_parent(rows: 2, cols: 5) do |p|
        p.scrolling = true
        expect(p.putstr("ab\ncd\nef", y: 0, x: 0)).to eq(8)
        expect(p.contents).to eq("cdef")
        expect(p.putstr("123456")).to eq(6)
        expect(p.cursor).to eq([1, 3])
        expect(p.contents).to eq("ef123456")
      end
    end

    it 'putstr: "\n" after a full row wraps only once' do
      with_parent(rows: 5, cols: 4) do |p|
        p.scrolling = true
        lines = ->(n) { (0...n).map { |y| p.contents(y: y, rows: 1) } }
        expect(p.putstr("abcd\nefgh", y: 0, x: 0)).to eq(9)
        expect(p.cursor).to eq([1, 4])
        expect(p.putstr("\n")).to eq(1)
        expect(p.cursor).to eq([2, 0])
        expect(p.putstr("ab字\nx")).to eq(6)
        expect(p.cursor).to eq([3, 1])
        expect(p.putstr("wxyz\nq", y: 4, x: 0)).to eq(6) # on the last row: a single scroll
        expect(p.cursor).to eq([4, 1])
        expect(lines.call(5)).to eq(%w[efgh ab字 x wxyz q])
        p.putstr("1234", y: 4, x: 0)
        expect(p.putstr("\n", y: 4)).to eq(1) # with y: and the cursor at the end of the row
        expect(p.cursor).to eq([4, 0])
        expect(lines.call(4)).to eq(%w[ab字 x wxyz 1234])
      end
    end

    it 'contents and at do not expose the "\n" cell that notcurses leaves after an empty row' do
      with_parent(rows: 3, cols: 5) do |p|
        p.scrolling = true
        expect(p.putstr("a\n\nb", y: 0, x: 0)).to eq(4)
        expect(p.contents).to eq("ab")
        expect(p.at(y: 1, x: 0)).to be_empty
        expect(p.at(y: 1, x: 0)).to eq(Notcurses::Cell.new(egc: ""))
        nc.render
        expect(nc.at(4, 4)).to be_empty # the C code draws it as a space (render.c:619)
      end
    end

    # ICH-490: ncplane_at_yx_cell copies the EGCs of more than 4 bytes into the egcpool of the plane and fails when the
    # pool is full (16 MiB); contents raised PlaneError even though the content was intact and at read it.
    it "contents reads the long EGCs with the egcpool full, like at (before: PlaneError)" do
      with_parent(rows: 2, cols: 4) do |p|
        big = NcHelpers.big_egc("漢") # 6 MB, two rows fill the pool
        2.times { |y| p.putstr(big, y: y, x: 0) }
        expect(p.contents).to eq(big * 2)
        expect(p.contents).to eq([0, 1].map { |y| p.at(y: y, x: 0).egc }.join)
        expect(p.contents(y: 1, rows: 1)).to eq(big)
      end
    end

    it "putstr with autogrow widens the plane" do
      with_parent(rows: 1, cols: 3) do |p|
        p.autogrow = true
        p.putstr("abcdef", y: 0, x: 0)
        expect(p.dim_x).to be >= 6
        expect(p.contents).to eq("abcdef")
      end
    end

    it "putstr rejects TAB, control characters, U+2028 and zero-width characters" do
      with_parent(rows: 2, cols: 10) do |p|
        expect { p.putstr("a\tb") }.to raise_error(ArgumentError, /TAB/)
        expect { p.putstr("a\rb") }.to raise_error(ArgumentError, /control/)
        expect { p.putstr("a\u2028b") }.to raise_error(ArgumentError, /U\+2028/)
        expect { p.putstr("a\u200Bb") }.to raise_error(ArgumentError, /zero-width/)
        expect { p.putstr("1\uFE0F\u20E3") }.to raise_error(ArgumentError, /zero-width/)
        expect { p.putstr("a\0b") }.to raise_error(ArgumentError)
        expect { p.putstr(:a) }.to raise_error(TypeError)
        expect(p.contents).to eq("")
        expect(p.putstr("e\u0301x", y: 0, x: 0)).to eq(2)
        expect(p.at(y: 0, x: 0).egc).to eq("e\u0301")
      end
    end

    # ICH-683: notcurses writes U+3164 and U+FFA0 (zero width for wcwidth, Lo letters for Ruby) in a cell of its own
    # that ncstrwidth does not count; today the check selects them with the Unicode categories of Ruby and accepts them.
    it "putstr, puttext and check_text! reject the zero-width U+3164 and U+FFA0 (ICH-683)" do
      with_parent(rows: 3, cols: 10) do |p|
        ["a\u3164b", "a\uFFA0b"].each do |text|
          NcHelpers.occupy_row(p, 1)
          before = NcHelpers.plane_snapshot(p)
          expect { p.putstr(text, y: 1, x: 0) }.to raise_error(ArgumentError, /zero-width/), text.inspect
          expect(NcHelpers.plane_snapshot(p)).to eq(before), text.inspect

          NcHelpers.occupy_row(p, 1)
          before = NcHelpers.plane_snapshot(p)
          expect { p.puttext(text, y: 1) }.to raise_error(ArgumentError, /zero-width/), text.inspect
          expect(NcHelpers.plane_snapshot(p)).to eq(before), text.inspect

          expect { p.check_text!(text, "text") }.to raise_error(ArgumentError, /zero-width/), text.inspect
        end
      end
      # at the end of the row the C code writes the zero-width piece past the edge: today putstr writes "abcde" and
      # raises PlaneError
      with_parent(rows: 2, cols: 5) do |p|
        NcHelpers.occupy_row(p, 1)
        before = NcHelpers.plane_snapshot(p)
        expect { p.putstr("abcde\u3164", y: 1, x: 0) }.to raise_error(ArgumentError, /zero-width/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    # ICH-683: U+00AD (Cf) and U+0897 (Mn only since Unicode 16) are measured with wcwidth also on Ruby 3.1-3.4, which
    # do not know the mark: by their Unicode categories it is not a combining mark.
    it "putstr rejects the zero-width U+00AD U+0897 on every Ruby version (ICH-683)" do
      with_parent(rows: 2, cols: 10) do |p|
        expect { p.putstr("a\u00AD\u0897b", y: 0, x: 0) }.to raise_error(ArgumentError, /zero-width/)
      end
    end

    # ICH-683: the C code joins U+08CA to the a; Ruby 3.1 does not know the mark and detaches it from the a, but the
    # text stays 2 columns wide.
    it "putstr accepts U+08CA joined to the a and writes 2 columns on every Ruby version (ICH-683)" do
      with_parent(rows: 2, cols: 10) do |p|
        expect(p.putstr("a\u08CAb", y: 0, x: 0)).to eq(2)
        expect(p.cursor).to eq([0, 2])
      end
    end

    # ICH-683: puttext checks every line before it writes the first one.
    # the second line ("c\u3164d") has a zero-width piece that is not at its start: it is rejected before the first one
    # ("abcd") is written
    it "puttext rejects U+3164 in a line after the wrap and leaves the plane unchanged (ICH-683)" do
      with_parent(rows: 4, cols: 6) do |p|
        NcHelpers.occupy_row(p, 1)
        before = NcHelpers.plane_snapshot(p)
        expect { p.puttext("abcd c\u3164d", y: 1) }.to raise_error(ArgumentError, /zero-width/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    # R9: the errors of align: and y: come first, the zero-width piece before "the text takes N rows"
    it "puttext checks align: and y: before the zero-width pieces, and these before the number of rows (ICH-683)" do
      with_parent(rows: 2, cols: 6) do |p|
        NcHelpers.occupy_row(p, 0)
        before = NcHelpers.plane_snapshot(p)
        expect { p.puttext("a\u3164b", align: :bad) }.to raise_error(ArgumentError, /align/)
        expect { p.puttext("a\u3164b", y: 7) }.to raise_error(ArgumentError, /\by\b/)
        expect { p.puttext("abcd abcd abcd c\u3164d", y: 0) }.to raise_error(ArgumentError, /zero-width/)
        expect { p.puttext("abcd abcd abcd", y: 0) }.to raise_error(Notcurses::PlaneError, /takes 3 rows/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    # a glyph wider than the plane in a later line does not hide the zero-width piece of the earlier one
    it "puttext rejects the zero-width piece also with a glyph wider than the plane in another line (ICH-683)" do
      with_parent(rows: 2, cols: 1) do |p|
        NcHelpers.occupy_cell(p)
        before = NcHelpers.plane_snapshot(p)
        ["\u3164\n漢", "\u200B\n漢"].each do |text|
          expect { p.puttext(text, y: 0) }.to raise_error(ArgumentError, /zero-width/), text.inspect
          expect(NcHelpers.plane_snapshot(p)).to eq(before), text.inspect
        end
        expect { p.puttext("漢", y: 0) }.to raise_error(Notcurses::PlaneError, /wider than the plane \(1 columns\)/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    # ICH-683, targeted review of PR #102: the measurement of the zero-width pieces passes to nccell_load an EGC of 16
    # MiB + 1 byte, which does not fit in the egcpool; with the pool empty egcpool_stash reads pool->pool NULL
    # (egcpool.c:50-66) and the process ends with SIGSEGV. In a child process, with the timeout (rule 11).
    it "the measurement of the zero-width pieces rejects with ArgumentError an EGC that does not fit in the egcpool, without a crash (ICH-683)" do
      script = <<~'RUBY'
        require 'notcurses'
        Process.setrlimit(:CORE, 0) # a crash leaves no core dump
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                drain_input: true) do |nc|
          p = nc.stdplane.create_child(rows: 2, cols: 1, y: 0, x: 0)
          # like NcHelpers.occupy_cell and NcHelpers.plane_snapshot, which the child does not load (they use RSpec)
          p.putstr("X", y: 0, x: 0)
          p.channels = Notcurses::Channels.rgb(255, 0, 0, 0, 0, 0)
          p.styles = :bold
          p.move_cursor(0, 0)
          snap = lambda do
            cells = (0..1).map { |y| p.at(y: y, x: 0).then { |c| [c.egc, c.styles, c.channels.value, c.width] } }
            [cells, p.cursor, p.styles, p.channels.value]
          end
          before = snap.call
          big = "a" + "\u0301" * 8_388_608 # 16 MiB + 1 byte, a single EGC 1 column wide
          # 16 MiB with marks of 3 bytes: the limit of the C code falls in the middle of a character
          big3 = "e" + "\u20D0" * 5_592_405
          # targeted review: the C code closes the first piece by itself at the variation selector, exactly where the
          # cut falls (16,777,214 bytes, then "\u0E33"); and a piece of 16,777,215 bytes at the end of the text fits in
          # the egcpool
          natural = "a" + "\u0301" * 8_388_605 + "\uFE0F" + "\u0E33"
          border = "a" + "\u0301" * 8_388_607
          # the variation selector U+E0100 (4 bytes) closes a piece of 16,777,215 bytes, exactly the window, followed by
          # another piece: the probe accepts it (before dd1e704 it was rejected)
          exact = "a" + "\u0301" * 8_388_605 + "\u{E0100}" + "\u0E33"
          { "puttext" => -> { p.puttext("漢\n" + big, y: 0) },
            "puttext valid line" => -> { p.puttext("Y\n" + big, y: 0) },
            "putstr" => -> { p.putstr(big3, y: 0, x: 0) },
            "check_text" => -> { p.check_text!(big, "t") },
            "natural boundary" => -> { p.check_text!(natural, "t") },
            "edge" => -> { p.check_text!(border, "t") },
            "exact boundary" => -> { p.check_text!(exact, "t") } }.each do |name, call|
            begin
              call.call
              puts "#{name}: accepted"
            rescue ArgumentError => e
              puts "#{name}: ArgumentError #{e.message[/egcpool[^(]*/]}"
            end
            puts "#{name}: plane #{(snap.call == before) ? "unchanged" : "changed"}"
          end
        end
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 120)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("puttext: ArgumentError egcpool", "puttext valid line: ArgumentError egcpool")
      expect(out).to include("putstr: ArgumentError egcpool", "check_text: ArgumentError egcpool")
      expect(out).to include("natural boundary: accepted", "edge: accepted", "exact boundary: accepted")
      expect(out.scan("plane unchanged").size).to eq(7), out
    end

    # ICH-683, targeted review of PR #102: the window of nc_pieces with a small limit, in the same process (the spec
    # above runs in a child process, which the coverage does not count). The C code sees at most MAX_EGC_BYTES bytes,
    # and no piece reaches the egcpool beyond that limit: the spec cannot terminate the process.
    it "nc_pieces rejects only the pieces longer than the window, also with the cut in the middle of a character (ICH-683)" do
      with_parent(rows: 2, cols: 4) do |p|
        stub_const("Notcurses::Util::MAX_EGC_BYTES", 8)
        # 11 bytes in a single piece; with U+20D0 (3 bytes) the limit of 8 falls in the middle of a character
        ["a" + "\u0301" * 5, "e" + "\u20D0" * 3].each do |text|
          expect { p.check_text!(text, "t") }.to raise_error(ArgumentError, /egcpool of notcurses \(16 MiB\)/)
        end
        # the C code closes the piece by itself at the variation selector, at 8 bytes: then "\u0E33" is a new piece
        expect(p.check_text!("a" + "\u0301" * 2 + "\uFE0F" + "\u0E33", "t")).to be_a(String)
        # after a ZWJ the C code joins every character to the piece (egcpool.h:130-132), the "b" characters too. The
        # write passes the ZWJ and the "b" characters to the C code in different segments, so the spec calls nc_pieces:
        # the ZWJ gets into the middle of a long piece only if Ruby knows a character that libunistring does not know
        # (for example U+0897 on Ruby 4.0)
        expect { p.send(:nc_pieces, p.to_ptr, "a\u200D\u0301\u0301" + "bb") { nil } }
          .to raise_error(ArgumentError, /egcpool/)
        # without a ZWJ the C code compares the character at cut with the first one of the piece: "b" after "a" opens a
        # new piece
        pieces = []
        p.send(:nc_pieces, p.to_ptr, "a\u0301\u0301\u20D0" + "b") { |piece, _| pieces << piece.bytesize }
        expect(pieces).to eq([8, 1])
        # 8 bytes at the end of the text: the C code sees them all
        expect(p.check_text!("a\u0301\u0302\u20D0", "t")).to be_a(String)
      end
    end

    # ICH-683, targeted review of PR #102: with the egcpool of the plane full the piece is loaded on the temporary plane
    # (spare_plane), while the probe of piece_ends_at? starts again from the original plane: the segmentation does not
    # depend on the pool. A window of about 6 MB (below the real limit) forces the piece of 6 MB to go through the
    # temporary plane.
    it "nc_pieces judges the end of a piece loaded on the temporary plane, with the pool full (ICH-683)" do
      with_parent(rows: 2, cols: 4) do |p|
        NcHelpers.fill_egcpool(p)
        before = NcHelpers.plane_snapshot(p)
        text = "a" + "\u0301" * 3_000_000 + "\uFE0F" + "\u0E33" # first C piece: 6,000,004 bytes, closed by U+FE0F
        stub_const("Notcurses::Util::MAX_EGC_BYTES", 6_000_004)
        expect(p.check_text!(text, "t")).to be_a(String)
        # with one byte less the cut moves back before U+FE0F, and the C code would join U+FE0F to the piece
        stub_const("Notcurses::Util::MAX_EGC_BYTES", 6_000_003)
        expect { p.check_text!(text, "t") }.to raise_error(ArgumentError, /egcpool/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    # ICH-683: the zero-width candidate at the end of a long segment is measured on the whole segment.
    it "putstr rejects the zero-width U+3164 after 50 characters and leaves the plane unchanged (ICH-683)" do
      with_parent(rows: 1, cols: 80) do |p|
        NcHelpers.occupy_row(p, 0, cursor: [0, 0])
        before = NcHelpers.plane_snapshot(p)
        expect { p.putstr("a" * 50 + "\u3164") }.to raise_error(ArgumentError, /zero-width/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    # ICH-683: a zero-width EGC raises ArgumentError, not the PlaneError of the rejection by ncplane_putegc_yx.
    it "putegc rejects the zero-width U+3164 and leaves the plane unchanged (ICH-683)" do
      with_parent(rows: 2, cols: 5) do |p|
        NcHelpers.occupy_row(p, 1)
        before = NcHelpers.plane_snapshot(p)
        expect { p.putegc("\u3164", y: 1, x: 0) }.to raise_error(ArgumentError, /zero-width/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    # ICH-683: in the C locale notcurses does not accept U+0301; check_text! rejects it with ArgumentError.
    it "check_text! in the C locale rejects a combining accent with ArgumentError (ICH-683)" do
      script = <<~'RUBY'
        require 'notcurses'
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                drain_input: true) do |nc|
          begin
            nc.stdplane.check_text!("e\u0301", "t")
            puts "accepted"
          rescue ArgumentError
            puts "rejected"
          end
        end
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 30,
        env: {"TERM" => "xterm-256color", "LC_ALL" => "C", "LANG" => "C"})
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("rejected")
    end

    # ICH-533: the check of the zero-width characters loads the EGC into the egcpool (nccell_load) and with the pool
    # full it raised ArgumentError ("notcurses does not accept"), as for a text that is not valid; without combining
    # marks the C code failed with a message that did not name the pool (putegc: CellError "splits").
    it "putstr, putegc and puttext with an EGC that does not fit in the egcpool raise PlaneError (before: ArgumentError)" do
      with_parent(rows: 3, cols: 8) do |p|
        NcHelpers.fill_egcpool(p) # 12 MB in the pool
        before = p.contents
        # 6 MB each: with combining marks (Mn) and with only spacing marks (Mc, no candidate)
        {combining: NcHelpers.big_egc("c"), spacing: "क#{"ि" * 2_000_000}"}.each do |kind, egc|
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
            expect(error.message.bytesize).to be < 200 # before: the whole EGC in the message
          end
        end
        expect(p.contents).to eq(before)
        expect { p.putstr("a\u200Bb", y: 2, x: 0) }.to raise_error(ArgumentError, /zero-width/)
        expect(p.putstr("ok\u0301", y: 2, x: 0)).to eq(2)
      end
    end

    # Targeted review of ICH-533: with the egcpool full ncplane_put clears the target glyph and gives it the colors of
    # the plane before it fails (notcurses.c:1914-1953); the wrapper puts it back, with the cursor, so the plane does
    # not change.
    it "a write that does not fit in the egcpool leaves the target glyph, also a wide one, and the cursor as they were" do
      with_parent(rows: 3, cols: 8) do |p|
        NcHelpers.fill_egcpool(p)
        NcHelpers.occupy_row(p, 2)
        big = NcHelpers.big_egc("c")
        {putstr: -> { p.putstr(big, y: 2, x: 0) }, putegc: -> { p.putegc(big, y: 2, x: 0) },
         puttext: -> { p.puttext(big, y: 2) }, wide: -> { p.putstr(big, y: 2, x: 2) },
         right_half: -> { p.putstr(big, y: 2, x: 3) }, cursor: -> { p.putstr(big) }}
          .each do |name, write|
          p.move_cursor(*((name == :cursor) ? [2, 0] : [0, 1]))
          before = NcHelpers.plane_snapshot(p)
          expect { write.call }.to raise_error(Notcurses::PlaneError, /egcpool/), name.to_s
          expect(NcHelpers.plane_snapshot(p)).to eq(before), name.to_s
        end
      end
    end

    # ICH-591: the restore of the target glyph loaded the glyph into an nccell and then wrote it, two copies in the
    # pool; with the pool almost full they did not fit, and the old glyph disappeared.
    it "with the egcpool almost full a write that does not fit puts back the long target glyph (before: it lost it)" do
      mid = ->(c) { "#{c}#{"\u{1D167}" * 750_000}" } # 3 MB: with two EGCs of 6 MB the pool reaches about 15 MB
      {narrow: [mid.call("m"), 7], wide: [mid.call("漢"), 5]}.each do |kind, (glyph, x)|
        with_parent(rows: 3, cols: 8) do |p|
          p.channels = Notcurses::Channels.rgb(0, 255, 0, 0, 0, 255)
          p.styles = :italic
          p.putstr(glyph, y: 0, x: x)
          NcHelpers.occupy_row(p, 0)
          NcHelpers.fill_egcpool(p, ys: [1, 2])
          big = NcHelpers.big_egc("z")
          writes = {putstr: -> { p.putstr(big, y: 0, x: x) }, putegc: -> { p.putegc(big, y: 0, x: x) }}
          if kind == :narrow
            writes[:puttext] = -> { p.puttext(big, y: 0, align: :right) }
          else
            writes[:right_half] = -> { p.putstr(big, y: 0, x: x + 1) }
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

    # Review of ICH-591: pool_blit_direct writes the width in the cell before egcpool_stash (internal.h:1459); after a
    # failed wide write the cell looked like a right half, and the restore cleared the cell to the left.
    it "a wide write that does not fit in the egcpool leaves the cell to the left as it was (before: it cleared it)" do
      with_parent(rows: 4, cols: 8) do |p|
        NcHelpers.fill_egcpool(p, ys: [2, 3])
        p.putstr(NcHelpers.big_egc("c")[0, 1 + 750_000], y: 3, x: 5) # 3 MB: the pool reaches about 15 MB
        p.putstr("AB", y: 0, x: 2)
        p.putstr("Z", y: 0, x: 7)
        p.putstr("k", y: 1, x: 0)
        wide = NcHelpers.big_egc("漢")
        {putstr: -> { p.putstr(wide, y: 0, x: 3) }, putegc: -> { p.putegc(wide, y: 0, x: 3) },
         column_0: -> { p.putstr(wide, y: 1, x: 0) }}.each do |name, write|
          p.move_cursor(0, 1)
          before = NcHelpers.plane_snapshot(p)
          expect { write.call }.to raise_error(Notcurses::PlaneError, /egcpool/), name.to_s
          expect(NcHelpers.plane_snapshot(p)).to eq(before), name.to_s
        end
      end
    end

    it "a wide write that does not fit in the egcpool in cell (0, 0) does not write outside the plane (before: abort)" do
      skip "needs libc_malloc_debug from glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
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

    # Review of ICH-591: for an empty cell ncplane_at_yx gives the EGC and the styles of the base (notcurses.c:255-264),
    # and the restore wrote a copy of the base in the cell.
    it "a write that does not fit in the egcpool leaves an empty cell empty with a base (before: a copy of the base)" do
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

    # Review of ICH-533: the C code releases the EGC of the cell that it overwrites before it copies the new one, so a
    # long EGC on a cell with a long EGC fits even with the pool full; the check before the write rejected it.
    it "putstr, putegc and puttext on a cell with a long EGC write even with the egcpool full (before: PlaneError)" do
      {combining: NcHelpers.method(:big_egc), spacing: ->(c) { "#{c}#{"ि" * 2_000_000}" }}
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

    # Review of ICH-533: the check tries one EGC at a time; with several long EGCs in the same text the C code stops at
    # the first one that does not fit, and the message did not name the pool.
    it "with several long EGCs that together do not fit in the egcpool the message names the pool and the EGC" do
      big = NcHelpers.method(:big_egc)
      with_parent(rows: 2, cols: 8) do |p|
        label = Regexp.escape("#{"c\u{1D167}\u{1D167}".inspect}... (6000001 bytes)")
        expect { p.putstr(%w[a b c].map(&big).join(" "), y: 0, x: 0) }
          .to raise_error(Notcurses::PlaneError, /wrote 4 of 5 columns: the egcpool .*#{label}/)
        expect([0, 2].map { |x| p.at(y: 0, x: x).egc }).to eq([big.call("a"), big.call("b")]) # C writes those that fit
        expect { p.puttext(big.call("d"), y: 1) }.to raise_error(Notcurses::PlaneError, /egcpool/)
      end
    end

    it "an EGC that notcurses rejects with room in the pool still raises ArgumentError" do
      with_parent(rows: 1, cols: 4) do |p|
        allow(Notcurses::FFI).to receive(:nccell_load_ptr).and_return(-1)
        expect { p.putstr("e\u0301", y: 0, x: 0) }.to raise_error(ArgumentError, /does not accept/)
        expect(p.contents).to eq("")
      end
    end

    it "a String that cannot be converted to UTF-8 is an ArgumentError, also in an encoding without a converter" do
      with_parent(rows: 1, cols: 10) do |p|
        expect { p.putstr("\x80".dup.force_encoding(Encoding::Shift_JIS)) }.to raise_error(ArgumentError, /UTF-8/)
        expect { p.create_child(rows: 1, cols: 1, name: "abc".dup.force_encoding("UTF-7")) }
          .to raise_error(ArgumentError, /UTF-8/)
        expect(p.putstr("ü".encode(Encoding::ISO_8859_1), y: 0, x: 0)).to eq(1)
        expect(p.at(y: 0, x: 0).egc).to eq("ü")
      end
    end

    it "putstr does not join the text after a ZWJ sequence (3.0.18 bug)" do
      with_parent(rows: 1, cols: 10) do |p|
        astronaut = "\u{1F469}\u200D\u{1F680}"
        expect(p.putstr("x#{astronaut}z", y: 0, x: 0)).to eq(4)
        expect([p.at(y: 0, x: 0).egc, p.at(y: 0, x: 1).egc, p.at(y: 0, x: 3).egc]).to eq(["x", astronaut, "z"])
      end
    end

    # ICH-795: notcurses compares each character with the first one of the piece (egcpool.h:123). After a Prepend
    # character, or after a leading Hangul jamo, it joined all the text that follows: putstr wrote it in one cell and
    # returned 1.
    describe "text after a character to which notcurses joins the rest (ICH-795)" do
      # Codepoints after which the C code loads following, two graphemes for Ruby, in the same piece.
      def joining_codepoints(ptr, following)
        cell = Notcurses::FFI::NcCell.new
        (0x80..0x1FFFF).select do |cp|
          next if (0xD800..0xDFFF).cover?(cp) || cp == 0x200D

          text = [cp].pack("U") + following
          len = Notcurses::FFI.nccell_load(ptr, cell, text)
          Notcurses::FFI.nccell_release(ptr, cell)
          len == text.bytesize
        end
      end

      it "putstr writes the text after a Prepend in cells of its own" do
        with_parent(rows: 2, cols: 14) do |p|
          expect(p.putstr("ab\u0600hello world", y: 0, x: 0)).to eq(13)
          expect(p.cursor).to eq([0, 13])
          expect((1..4).map { |x| p.at(y: 0, x: x).egc }).to eq(["b", "\u0600h", "e", "l"])
          expect(p.putstr("\u0600\u0661\u0662 \u0600\u0663", y: 1, align: :right)).to eq(4)
          expect((10..13).map { |x| p.at(y: 1, x: x).egc }).to eq(["\u0600\u0661", "\u0662", " ", "\u0600\u0663"])
        end
      end

      it "putstr with stained: true, a newline and the wrap of a plane that scrolls" do
        with_parent(rows: 3, cols: 4) do |p|
          expect(p.putstr("\u0600abc", y: 0, x: 0, stained: true)).to eq(3)
          expect { p.putstr("\u0600abcde", y: 0, x: 0, stained: true) }.to raise_error(Notcurses::PlaneError)
          p.scrolling = true
          expect(p.putstr("\u0600\n\u0600abcdef", y: 0, x: 0)).to eq(8)
          expect((0..2).map { |y| p.contents(y: y, rows: 1) }).to eq(["\u0600bc", "\u0600abcd", "ef"])
        end
      end

      # The list of the wrapper is written by hand: Ruby 3.1-3.4 do not know all the Prepend characters. A character
      # that a new libunistring joins, and that the list does not have, makes this example fail.
      it "the list has every character to which notcurses joins the rest, and putstr writes one cell per grapheme", :aggregate_failures do
        with_parent(rows: 1, cols: 12) do |p|
          prepend = joining_codepoints(p.to_ptr, "aa")
          expect(prepend).to include(0x600, 0x6DD, 0x890, 0x110BD)
          joining = joining_codepoints(p.to_ptr, "\uAC00\uAC00")
          expect(joining).to include(0x1100, 0x115F, 0xA960, 0xA97C, *prepend)
          joining.each do |cp|
            char = [cp].pack("U")
            label = format("U+%04X", cp)
            expect(char).to match(Notcurses::Util::JOINS_REST), label
            text = "#{char}hello"
            expect([p.putstr(text, y: 0, x: 0), p.cursor[1]]).to eq([Notcurses.strwidth(text)] * 2), label
            x = 0
            text.each_grapheme_cluster do |g|
              expect(p.at(y: 0, x: x).egc).to eq(g), label
              x += Notcurses.strwidth(g)
            end
          end
        end
      end

      # Review of PR #116: a long text is not searched as a whole, only its short graphemes are.
      it "putstr splits also a text of more than 8 KiB" do
        with_parent(rows: 1, cols: 9_000) do |p|
          expect(p.putstr("\u0600#{"a" * 9_000}", y: 0, x: 0)).to eq(9_000)
          expect([p.at(y: 0, x: 0).egc, p.at(y: 0, x: 8_999).egc]).to eq(["\u0600a", "a"])
        end
      end

      it "puttext wraps where the write needs it" do
        nfd = "가나다라마바사".unicode_normalize(:nfd) # 7 syllables, 14 columns
        with_parent(rows: 3, cols: 10) do |p|
          expect(p.puttext(nfd, y: 0)).to eq(14)
          expect((0..2).map { |y| p.contents(y: y, rows: 1).unicode_normalize(:nfc) }).to eq(["가나다라마", "바사", ""])
          p.erase
          expect(p.puttext("\u0600abcdefghijkl mn", y: 0)).to eq(15)
          expect((0..2).map { |y| p.contents(y: y, rows: 1) }).to eq(["\u0600abcdefghij", "kl mn", ""])
        end
      end

      # "a\u3164" was already rejected; before the fix the piece of the Prepend hid U+3164.
      it "a zero-width character after a Prepend is rejected and the plane does not change" do
        with_parent(rows: 2, cols: 10) do |p|
          NcHelpers.occupy_row(p, 0, cursor: [0, 0])
          before = NcHelpers.plane_snapshot(p)
          expect { p.putstr("\u0600ab\u3164", y: 0, x: 0) }.to raise_error(ArgumentError, /zero-width/)
          expect { p.puttext("x\n\u0600ab\u3164", y: 0) }.to raise_error(ArgumentError, /zero-width/)
          expect(NcHelpers.plane_snapshot(p)).to eq(before)
        end
      end

      # The final consonant is 0 columns wide on its own. The remedy of the YARD docs is the composed form (rule 22).
      it "a decomposed syllable with a final consonant is rejected, and its composed form is written" do
        nfd = "한글".unicode_normalize(:nfd)
        with_parent(rows: 1, cols: 10) do |p|
          expect { p.putstr(nfd, y: 0, x: 0) }.to raise_error(ArgumentError, /zero-width/)
          expect(p.putstr(nfd.unicode_normalize(:nfc), y: 0, x: 0)).to eq(4)
        end
      end
    end

    it "putstr rejects a wide character that does not fit" do
      with_parent(rows: 2, cols: 4) do |p|
        p.scrolling = true
        expect { p.putstr("漢", y: 0, x: 3) }.to raise_error(Notcurses::PlaneError)
      end
      with_parent(rows: 2, cols: 1) do |p|
        p.scrolling = true
        expect { p.putstr("a漢") }.to raise_error(Notcurses::PlaneError)
      end
    end

    # ICH-227: the pieces and the widths of the text are computed before the write (text_plan), for the columns of that
    # moment. The scrolling stdplane can drop to 1 column later, in the render of a newline: the write checks again.
    it "the write rejects a wide character even if the plane drops to 1 column after the checks of the text" do
      with_parent(rows: 2, cols: 1) do |p|
        p.scrolling = true
        NcHelpers.occupy_cell(p)
        before = NcHelpers.plane_snapshot(p)
        plan = p.send(:text_plan, "a漢", nil, nil, 4)
        state = described_class.const_get(:WriteState).new(p.to_ptr)
        expect { p.send(:write_text!, p.to_ptr, "a漢", plan, state, y: nil, x: nil, align: nil, stained: false) }
          .to raise_error(Notcurses::PlaneError, /plane of width 1/)
        expect(NcHelpers.plane_snapshot(p)).to eq(before)
      end
    end

    it "putstr with stained: takes the style and the colors of the replaced cells" do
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

    it "printf formats with Kernel#format" do
      with_parent(rows: 1, cols: 10) do |p|
        expect(p.printf("%03d|%s", 7, "z", y: 0, x: 0)).to eq(5)
        expect(p.contents).to eq("007|z")
        expect { p.printf("%d", "x") }.to raise_error(ArgumentError)
      end
    end

    it "putegc writes a single grapheme cluster" do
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

    # ICH-586: notcurses counts a lone regional indicator as 1 column wide (wcwidth), Ghostty 1.4 and Kitty 0.51 draw it
    # 2 columns wide: the text after it shifts and the later writes leave residue on the screen. A flag (two indicators)
    # is 2 columns wide for notcurses and for both terminals.
    it "the writes reject a lone regional indicator and accept the flag" do
      with_parent(rows: 2, cols: 10) do |p|
        lone = "\u{1F1EE}"
        flag = "\u{1F1EE}\u{1F1F9}"
        lone_error = [ArgumentError, /lone regional indicator/]
        {
          putstr: -> { p.putstr("A#{lone}B", y: 0, x: 0) },
          putstr_after_flag: -> { p.putstr("#{flag}#{lone}", y: 0, x: 0) },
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

    it "putc writes a Cell with its style and its colors" do
      with_parent(rows: 1, cols: 10) do |p|
        cell = Notcurses::Cell.new(egc: "★", styles: :bold, channels: red)
        expect(p.putc(cell, y: 0, x: 0)).to eq(1)
        expect(p.at(y: 0, x: 0)).to eq(cell)
        expect(p.putc(Notcurses::Cell.new(egc: ""))).to eq(1)
        expect { p.putc("a") }.to raise_error(TypeError)
      end
    end

    it "puttext wraps at the words and aligns the lines" do
      with_parent(rows: 4, cols: 10) do |p|
        expect(p.puttext("uno due tre quattro cinque", y: 0)).to eq(23)
        expect((0..3).map { |y| p.contents(y: y, rows: 1) }).to eq(["uno due", "tre", "quattro", "cinque"])
        p.erase
        p.puttext("ab\n\ncd", y: 0, align: :right)
        expect([p.at(y: 0, x: 9).egc, p.at(y: 2, x: 9).egc]).to eq(%w[b d])
        expect(p.contents(y: 1, rows: 1)).to eq("")
      end
    end

    it "puttext splits the words wider than the plane" do
      with_parent(rows: 3, cols: 4) do |p|
        expect(p.puttext("abcdefghij")).to eq(10)
        expect((0..2).map { |y| p.contents(y: y, rows: 1) }).to eq(%w[abcd efgh ij])
      end
    end

    it "puttext measures the ZWJ sequences like putstr: the long words wrap" do
      astro = [0x1F469, 0x200D, 0x1F680].pack("U*") # astronaut: one grapheme, 2 columns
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

    it "puttext rejects, without writing, a text that does not fit; on planes that scroll it scrolls" do
      with_parent(rows: 2, cols: 5) do |p|
        expect { p.puttext("uno due tre quattro") }.to raise_error(Notcurses::PlaneError)
        expect(p.contents).to eq("")
        p.scrolling = true
        expect(p.puttext("uno due tre quattro", y: 0)).to eq(16)
        expect(p.contents).to eq("quattro")
        expect { p.puttext("a", align: :top) }.to raise_error(ArgumentError)
      end
    end

    # Review of ICH-594: wrap_lines removes the space where it wraps, and a combining mark or a ZWJ that was attached to
    # that space in the text opens the line alone.
    it "puttext rejects a zero-width character that the wrap detaches from the space" do
      scrolls = [false, true]
      {"a \u0301b" => 2, "abc \u200Dx" => 3, "ab \u0301\u0301c" => 2}.each do |text, cols|
        scrolls.each do |scroll|
          with_parent(rows: 4, cols: cols) do |p|
            p.scrolling = scroll
            NcHelpers.occupy_cell(p)
            before = NcHelpers.plane_snapshot(p)
            expect { p.puttext(text, y: 0) }.to raise_error(ArgumentError, /zero-width/), "#{text.dump}, scrolling #{scroll}"
            # the checks of every line run before the first write (ICH-227): not even row 0 changes
            expect(NcHelpers.plane_snapshot(p)).to eq(before), "#{text.dump}, scrolling #{scroll}"
          end
        end
      end
    end

    # Review of PR #60, finding 2. wrap_lines measures the whole word and the write measures its pieces (text_plan): for
    # a few Unicode texts the two measurements do not match. Here the second line measures 5 columns for wrap_lines and
    # 7 for the write, on a plane of 6: the rejection comes before row 0, not after it.
    it "puttext rejects, without writing, a line that for the write is wider than the plane" do
      text = "Q\nabc\u{AC00}\u{34F}\u{1160}\u{1F3FD}\u{FE0F}"
      [false, true].each do |scroll|
        with_parent(rows: 4, cols: 6) do |p|
          p.scrolling = scroll
          NcHelpers.occupy_row(p, 0, cursor: [0, 0])
          before = NcHelpers.plane_snapshot(p)
          expect { p.puttext(text, y: 0) }.to raise_error(Notcurses::PlaneError, /wider than the plane/), "scrolling #{scroll}"
          expect(NcHelpers.plane_snapshot(p)).to eq(before), "scrolling #{scroll}"
        end
      end
    end

    # Targeted review of PR #60, finding N2 (user decision of 2026-12-05): the width that the plane has at the call is
    # the constraint. puttext wraps the text for that width and rejects the wider line even if a resize callback would
    # widen the plane during the write: the callback does not run. On master the callback brought the plane to 8 columns
    # and the line fit.
    it "puttext rejects the line wider than the plane even if a resize callback would widen the plane" do
      text = "Q\nabc\u{AC00}\u{34F}\u{1160}\u{1F3FD}\u{FE0F}"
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
          expect { p.puttext(text, y: 0) }.to raise_error(Notcurses::PlaneError, /wider than the plane \(6\)/)
          expect([NcHelpers.plane_snapshot(p), calls]).to eq([before, 0])
        end
      end
    end
  end

  describe "style and colors" do
    it "styles, styles=, on_styles and off_styles" do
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

    it "channels, fchannel and bchannel, with the service bits cleared" do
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

    it "the RGB, palette, alpha and default setters return self" do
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

  describe "lines, boxes and fills" do
    let(:black) { Notcurses::Channels.rgb(0, 0, 0, 0, 0, 0) }
    let(:red) { Notcurses::Channels.rgb(250, 0, 0, 0, 0, 0) }

    it "hline draws a line and moves the cursor" do
      with_parent(rows: 3, cols: 10) do |p|
        expect(p.hline("-", 10, y: 0, x: 0)).to equal(p)
        expect(p.cursor).to eq([0, 10])
        expect(p.contents(y: 0, rows: 1)).to eq("-" * 10)
        expect { p.hline("-", 11, y: 1, x: 0) }.to raise_error(ArgumentError)
        expect { p.hline("-", 0, y: 1, x: 0) }.to raise_error(ArgumentError)
        expect { p.hline("漢", 2, y: 1, x: 0) }.to raise_error(ArgumentError)
        expect { p.hline("-", 2, y: 1, x: 0, from: black) }.to raise_error(ArgumentError)
        expect { p.hline("-", 1) }.to raise_error(Notcurses::PlaneError) # cursor past the edge
      end
    end

    it "hline with from: and to: draws a color gradient without reaching to" do
      with_parent(rows: 1, cols: 10) do |p|
        p.hline(Notcurses::Cell.new(egc: "="), 5, y: 0, x: 0, from: black, to: red)
        expect((0..4).map { |x| p.at(y: 0, x: x).channels.fg_rgb.first }).to eq([0, 50, 100, 150, 200])
      end
    end

    # On the scrolling stdplane the wrapper draws a line that wraps in more than one C call, and computes the colors of the
    # gradient (ICH-875); on another plane that scrolls the C function draws it alone.
    it "hline that wraps on the scrolling stdplane gives the cells, the colors and the cursor of the C function" do
      rgb = Notcurses::Channels.rgb(200, 7, 0, 10, 255, 3)
      to = Notcurses::Channels.rgb(0, 131, 255, 250, 0, 90)
      default = Notcurses::Channels.new
      palette = Notcurses::Channels.new.with_fg_palindex(9).with_bg_palindex(200)
      cells = [Notcurses::Cell.new(egc: "=", styles: :bold, channels: rgb), Notcurses::Cell.new(egc: "e\u0301\u0302", channels: default)]
      gradients = [[nil, nil], [rgb, to], [to, rgb], [default, default], [default, to], [rgb, default], [palette, to], [rgb, rgb]]
      rows, cols = std.dims
      other = nc.create_pile(rows: rows, cols: cols)
      planes = [std, other].each { |p| p.scrolling = true }
      cells.product(gradients, [[(cols * 2) + 3, 1, 5], [cols + 1, rows - 2, 0], [cols, 0, 1]]) do |cell, (from, last), (len, y, x)|
        lines = planes.map do |p|
          p.erase
          p.hline(cell, len, y: y, x: x, from: from, to: last)
          [p.cursor, p.contents, (y...[y + 3, rows].min).map { |r| Array.new(cols) { |c| p.at(y: r, x: c) } }]
        end
        expect(lines[0] == lines[1]).to be(true), "#{cell.inspect} from #{from.inspect} to #{last.inspect}, #{len} cells from (#{y}, #{x})"
      end
    ensure
      other&.destroy
      std.scrolling = false
      std.erase
    end

    it "vline draws downward and does not scroll" do
      with_parent(rows: 4, cols: 3) do |p|
        p.scrolling = true
        expect(p.vline("|", 4, y: 0, x: 1).cursor).to eq([3, 2])
        expect((0..3).map { |y| p.at(y: y, x: 1).egc }).to eq(%w[| | | |])
        expect { p.vline("|", 2, y: 3, x: 0) }.to raise_error(ArgumentError)
        p.vline("!", 3, y: 0, x: 0, from: black, to: red)
        expect(p.at(y: 2, x: 0).channels.fg_rgb.first).to be > p.at(y: 0, x: 0).channels.fg_rgb.first
      end
    end

    it "box draws a box with the named sets, a String or 6 Cells" do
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

    it "box hides the sides and rejects the boxes that go outside or the wide glyphs" do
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

    it "box with set: :heavy, and TypeError for a set that is not Symbol, String or Array" do
      with_parent(rows: 4, cols: 10) do |p|
        p.box(3, 5, y: 0, x: 0, set: :heavy)
        expect(p.contents(rows: 3, cols: 5)).to eq("┏━━━┓┃┃┗━━━┛")
        expect { p.box(2, 2, y: 0, x: 0, set: 42) }.to raise_error(TypeError, /set must be/)
      end
    end

    it "perimeter draws the border of the plane" do
      with_parent(rows: 3, cols: 4) do |p|
        expect(p.perimeter(set: :double)).to equal(p)
        expect(p.contents).to eq("╔══╗║║╚══╝")
      end
      with_parent(rows: 1, cols: 4) do |p|
        expect { p.perimeter }.to raise_error(ArgumentError)
      end
    end

    it "polyfill fills the region with the same EGC" do
      with_parent(rows: 4, cols: 10) do |p|
        p.box(4, 10, y: 0, x: 0)
        expect(p.polyfill("#", y: 1, x: 1)).to eq(16)
        expect(p.contents(y: 1, rows: 1)).to eq("│########│")
        expect(p.polyfill("#", y: 1, x: 1)).to eq(0)
      end
    end

    it "gradient blends the colors between the corners and checks the constraints before it writes" do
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

    it "gradient2x1 draws half blocks" do
      with_parent(rows: 2, cols: 4) do |p|
        a = Notcurses::Channel.rgb(255, 0, 0)
        b = Notcurses::Channel.rgb(0, 0, 255)
        expect(p.gradient2x1(a, b, a, b)).to eq(8)
        expect(p.at(y: 0, x: 0).egc).to eq("▀")
        expect { p.gradient2x1(a, b, a, b, cols: 1) }.to raise_error(ArgumentError)
      end
    end

    it "stain changes only the colors of the cells that are not empty" do
      with_parent(rows: 2, cols: 4) do |p|
        p.putstr("ab", y: 0, x: 0)
        grey = Notcurses::Channels.rgb(9, 9, 9, 0, 0, 0)
        expect(p.stain(grey, grey, grey, grey)).to eq(8)
        expect(p.at(y: 0, x: 0).channels.fg_rgb).to eq([9, 9, 9])
        expect(p.at(y: 0, x: 0).egc).to eq("a")
        expect { p.stain(grey, grey, grey, grey, y: 2) }.to raise_error(ArgumentError)
      end
    end

    it "restyle sets the styles of a rectangle" do
      with_parent(rows: 2, cols: 4) do |p|
        p.putstr("abcd", y: 0, x: 0)
        expect(p.restyle(:bold, rows: 1, cols: 2)).to eq(2)
        expect(p.at(y: 0, x: 0).styles).to eq([:bold])
        expect(p.at(y: 0, x: 2).styles).to eq([])
        expect { p.restyle(:bold, cols: 5) }.to raise_error(ArgumentError)
      end
    end

    it "merge_down merges into the destination plane; the plane itself and another pile are PlaneError, like the -1 of the C function" do
      with_parent(rows: 4, cols: 8) do |p|
        c = p.create_child(rows: 2, cols: 4, y: 1, x: 1)
        c.putstr("ab", y: 0, x: 0)
        expect(c.merge_down(p)).to equal(c)
        expect(p.contents(y: 1, x: 1, rows: 1, cols: 4)).to eq("ab")
        expect(c.contents).to eq("ab")
        expect { c.merge_down(c) }.to raise_error(Notcurses::PlaneError, /itself/)
        nc.create_pile(rows: 2, cols: 2) do |pile|
          expect { c.merge_down(pile) }.to raise_error(Notcurses::PlaneError, /pile/)
        end
        expect { c.merge_down(:std) }.to raise_error(TypeError)
      end
    end

    # ncplane_mergedown of 3.0.18 copies every EGC of more than 4 bytes into the egcpool of dst and frees the old
    # framebuffer without releasing them (render.c:602-603): the pool grew at every merge up to the limit of 16 MiB,
    # then the cells were left empty without an error (ICH-482).
    it "a repeated merge_down leaves dst with long EGCs unchanged (before: empty after about fifteen merges of 1 MB)" do
      with_parent(rows: 1, cols: 4) do |dst|
        src = dst.create_child(rows: 1, cols: 4)
        dst.putstr("a#{"\u{1D167}" * 250_000}b", y: 0, x: 0) # an EGC of 1 MB and a "b"
        want = dst.contents
        40.times { src.merge_down(dst) }
        got = dst.contents
        expect(got.bytesize).to eq(want.bytesize) # before: 1 ("b")
        expect(got).to eq(want)
      end
    end

    # During the merge the C code keeps the old copies and the new ones in the pool: with more than half of the 16 MiB
    # already used the new copies do not fit, the cells are left empty and ncplane_mergedown_simple returns 0 (ICH-482,
    # review).
    it "merge_down with an egcpool of dst without room for the copies raises PlaneError and leaves dst as it was (before: EGCs lost)" do
      with_parent(rows: 2, cols: 4) do |dst|
        src = dst.create_child(rows: 2, cols: 4)
        big = NcHelpers.big_egc("a") # 6 MB
        2.times { |y| dst.putstr(big, y: y, x: 0) }
        expect { src.merge_down(dst) }.to raise_error(Notcurses::PlaneError, /egcpool/)
        expect(Array.new(2) { |y| dst.at(y: y, x: 0).egc.bytesize }).to eq([big.bytesize] * 2) # before: [0, 0]
        dst.putstr("xy", y: 0, x: 1)
        expect(dst.at(y: 0, x: 0).egc.bytesize).to eq(big.bytesize)
      end
    end

    # postpaint_cell (render.c:471-485) zeroes the gcluster of the cell after a left half and leaves its width: after an
    # orphaned left half followed by a glyph that cell looked like a lost EGC (review).
    it "merge_down with an orphaned left half followed by a glyph does not raise PlaneError (before: error and ICH-481)" do
      [["WXYZ", "WXYZ"], ["👍🏽zz", "👍🏽zz"]].each do |text, want|
        with_parent(rows: 3, cols: 4) do |dst|
          dst.putstr(text, y: 1, x: 0)
          src = dst.create_child(rows: 3, cols: 4)
          src.set_fg_rgb24(0xff0000)
          src.putstr("a中c", y: 2, x: 0)
          src.resize_region(rows: 3, cols: 3, keep_rows: 3, keep_cols: 2) # left half of 中 in column 1
          src.resize(3, 4)
          src.putstr("X", y: 2, x: 2)
          src.putstr("a中", y: 0, x: 0)
          src.merge_down(dst)
          dst.putstr("中", y: 0, x: 2)
          dst.putstr("x", y: 0, x: 1) # without the right half of 中 it would clear the first cell of row 1
          dst.putstr("中", y: 0, x: 2)
          expect(dst.contents(y: 1, rows: 1)).to eq(want)
        end
      end
    end

    # ICH-530: the cell after the orphaned left half stayed in dst with gcluster 0 and the width of the one of src (1):
    # the rewrite of the right halves looked only for those of width 0, and the sequence of writes on that row of dst
    # corrupted the heap (free(): invalid pointer in Plane#close).
    context "with an orphaned left half on the last row of src" do
      before { skip "#{NcHelpers::MALLOC_DEBUG} is missing" unless File.exist?(NcHelpers::MALLOC_DEBUG) }

      it "dst stays valid after a sequence of writes (before: free(): invalid pointer)" do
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

    # ICH-532 (user decision on ICH-530): dst shows what src shows, that is, a space in place of the orphaned half and,
    # in the cell after it, the glyph of src with its style and its colors. Before, the wrapper rewrote the whole wide
    # glyph, which covered that glyph.
    it "after an orphaned left half dst has a space and the glyph of src, on every row (before: the wide glyph)" do
      # "X\u0301\u0301": 5 bytes, in the egcpool; 好: wide, covers Z (before: it disappeared too)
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
        expect(cells).to eq([[" ", [:bold], 0xff0000], [glyph, [:italic], 0x00ff00]]) # before: 中 in both cells
        expect([dst.contents(y: row, rows: 1), dst.cursor, src.at(y: row, x: 1).egc]).to eq([line, [row, 4], "中"])
      ensure
        [src, dst].each { |pl| pl&.close }
      end
    end

    # review of ICH-532: the glyph after the orphaned half took the colors of src, not the ones composed with dst
    it "the glyph after an orphaned left half has colors composed like the other cells (before: those of src)" do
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
        2.times { |y| src.putstr("B", y: y, x: 2) } # row 1: control, without an orphaned half before it
        src.merge_down(dst)
        orphan, control = Array.new(2) { |y| dst.at(y: y, x: 2) }
        expect([orphan.egc, orphan.channels]).to eq(["B", control.channels])
      ensure
        [src, dst].each { |pl| pl&.close }
      end
    end

    # review of ICH-532: the wrapper rewrote the glyph after the orphaned half while it kept in the pool of dst a copy
    # of the left half, and without room for the write it cleared the cell without an error
    context "with the egcpool of dst almost full (base of 12 MB)" do
      # dst 1x4 with "WXYZ"; src 1x4 with "a", the orphaned left half of left and glyph in column 2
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

      it "dst has the space and the glyph of src when the result fits in the pool (before: the glyph disappeared)" do
        left = "中#{"\u{1D167}" * 500_000}" # 2 MB
        glyph = "B#{"\u{1D167}" * 750_000}" # 3 MB: with the base they make 15 MB
        merge_orphan(left, glyph) do |src, dst|
          src.merge_down(dst)
          expect([dst.at(y: 0, x: 1).egc, dst.at(y: 0, x: 2).egc == glyph, dst.cursor]).to eq([" ", true, [0, 4]])
          expect(src.at(y: 0, x: 1).egc == left).to be(true)
        end
      end

      it "if the glyph of src does not fit in the pool the merge fails and dst does not change (before: the glyph disappeared)" do
        glyph = "B#{"\u{1D167}" * 1_250_000}" # 5 MB: with the base they make more than 16 MiB
        merge_orphan("中", glyph) do |src, dst|
          expect { src.merge_down(dst) }.to raise_error(Notcurses::PlaneError, /dst has not changed/)
          expect([dst.contents, src.at(y: 0, x: 1).egc, src.at(y: 0, x: 2).egc == glyph]).to eq(["WXYZ", "中", true])
        end
      end
    end

    # The release of the old copies and the restore read the framebuffer and the pool of dst after Ruby calls, where a
    # trap handler runs. Before, a trap that changed dst in that window led to a SIGSEGV (nccell_release on an emptied
    # pool) or to a corrupted heap (restore with the old size).
    context "with a trap handler that changes dst during the merge" do
      # Script for a child process: when src calls the private method hook for the at-th time, a trap runs action on
      # dst; big rows of dst have an EGC of 6 MB (with 2 the pool is full and the merge must be cancelled; with 1 the
      # pool is large enough to be in a mapping of its own, and a read after the free causes a SIGSEGV).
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

      before { skip "#{NcHelpers::MALLOC_DEBUG} is missing" unless File.exist?(NcHelpers::MALLOC_DEBUG) }

      it "an erase before the release of the old copies (before: SIGSEGV)" do
        expect(NcHelpers.heap_check(trap_merge_script("erase", hook: :lost_egc?))).to eq([0, "ok\n"])
      end

      it "an erase between the read of the framebuffer and the merge (before: SIGSEGV)" do
        expect(NcHelpers.heap_check(trap_merge_script("erase", hook: :fb_bytes))).to eq([0, "ok\n"])
      end

      it "a resize before the restore with the pool full (before: corrupted heap)" do
        script = trap_merge_script("resize(1, 4)", hook: :lost_egc?, big: 2)
        expect(NcHelpers.heap_check(script, timeout: 60)).to eq([0, "ok\n"])
      end

      # Numeric#nonzero? calls zero? with the recursion guard of Ruby: a trap that runs in there and calls nonzero? on
      # the same integer gets a NameError (for example a trap that merges other planes with 👍🏽, first byte 0xF0 in both
      # pools). TracePoint defers the trap outside the guard: the spec checks the cause.
      it "does not call Numeric#nonzero? in the filters of merge_down (before: NameError with a trap that merges other planes)" do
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

      # the second call of pooled is the one inside release_unused!, before the filter that reads the pool
      it "an erase while the wrapper chooses the old copies to release (before: SIGSEGV)" do
        script = trap_merge_script("erase", hook: :pooled, at: 2, big: 1)
        expect(NcHelpers.heap_check(script, timeout: 60)).to eq([0, "ok\n"])
      end

      # ICH-529: a trap that resizes dst after the check of undo_merge! and before write_bytes made it write the old
      # framebuffer (288 bytes) into a new one of 64. A TracePoint sends the signal at every block return of undo_merge!
      # after release_gclusters!, that is, at the points where the check (a lambda with all?) used to stay open; now
      # there are no blocks between the check and the write.
      it "a resize after the release of the new copies does not make it write the old framebuffer (before: corrupted heap)" do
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

      # ICH-529 (review): the previous spec sends the signal only at the block returns, which the new code no longer
      # has. Here the resize arrives on the return of release_gclusters!, before the check: dst must stay 1x4 and the
      # old framebuffer must not be written. Without the second check of undo_merge! the heap gets corrupted.
      it "a resize on the return of release_gclusters! leaves dst 1x4 without writing the old framebuffer" do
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

    context "with wide glyphs" do
      def merged(text, rows: 1, cols: 6)
        dst = std.create_child(rows: rows, cols: cols)
        src = std.create_child(rows: 1, cols: cols)
        src.putstr(text, y: 0, x: 0)
        src.merge_down(dst)
        src.close
        dst
      end

      it 'the right halves stay right halves: at returns the glyph as on the source plane (before: "")' do
        dst = merged("漢漢漢")
        expect([dst.at(y: 0, x: 1).egc, dst.at(y: 0, x: 5).egc]).to eq(%w[漢 漢])
        expect(dst.contents).to eq("漢漢漢")
      ensure
        dst&.close
      end

      it "the cursor of dst does not change, also after a write that fills the row (before the review fix: moved)" do
        dst = merged("", rows: 2, cols: 4)
        dst.putstr("漢xy", y: 0, x: 0)
        dst.putstr("ab", y: 1, x: 0)
        src = std.create_child(rows: 1, cols: 4)
        src.putstr("中", y: 0, x: 0) # brings a wide glyph, which the wrapper rewrites
        src.merge_down(dst)
        expect(dst.cursor).to eq([1, 2])
        dst.putstr("cd", y: 1, x: 2)
        src.merge_down(dst)
        src.close
        expect(dst.cursor).to eq([1, 4])
        expect { dst.putstr("Z") }.to raise_error(Notcurses::PlaneError, /does not fit/) # before: "Z" at (0, 2)
        expect(dst.contents(y: 0, rows: 1)).to eq("中xy")
      ensure
        dst&.close
      end

      it "on a dst that scrolls the write after merge_down wraps from the end of the row, as before" do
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

      it 'a narrow write and then a wide one on the same column leave the row below intact (before: "XYZ")' do
        dst = merged("a漢", rows: 2, cols: 4)
        dst.putstr("WXYZ", y: 1, x: 0)
        dst.putstr("中", y: 0, x: 2)
        dst.putstr("x", y: 0, x: 1)
        dst.putstr("中", y: 0, x: 2)
        expect([dst.contents(y: 0, rows: 1), dst.contents(y: 1, rows: 1)]).to eq(%w[ax中 WXYZ])
      ensure
        dst&.close
      end

      it "the writes after merge_down on the last row do not corrupt the heap (before: glibc abort)" do
        skip "needs libc_malloc_debug from glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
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

      # To rewrite a glyph the wrapper reads it with ncplane_at_yx_cell, which duplicates the EGC in the egcpool of dst:
      # with two EGCs of 6 MB the copy does not fit (limit of 16 MiB) and the read fails. Before the fix those glyphs
      # were left with a right half of width 0 (ICH-485).
      context "that notcurses cannot read (egcpool full)" do
        let(:big) { NcHelpers.big_egc("漢") }

        # dst 3x4 after the merge of a plane with two glyphs of 6 MB: "a" and the glyph in row 0, "WXYZ" in row 1, the
        # glyph in row 2. The block runs right before the merge.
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

        it 'the right half becomes a right half again: the writes leave the row below intact (before: "XYZ")' do
          with_parent(rows: 3, cols: 4) do |dst|
            dst.set_fg_rgb24(0x00ff00)
            dst.styles = :italic
            dst.move_cursor(1, 2)
            merged_big(dst)
            expect(dst.at(y: 0, x: 2).egc.bytesize).to eq(big.bytesize) # before: 0, the base cell
            glyph = dst.at(y: 0, x: 1)
            expect([glyph.styles, glyph.channels.fg_rgb24]).to eq([[:bold], 0xff0000])
            expect([dst.cursor, dst.styles, dst.fg_rgb24]).to eq([[1, 2], [:italic], 0x00ff00])
            dst.putstr("中", y: 0, x: 2)
            dst.putstr("x", y: 0, x: 1)
            dst.putstr("中", y: 0, x: 2)
            expect([dst.contents(y: 0, rows: 1), dst.contents(y: 1, rows: 1)]).to eq(%w[ax中 WXYZ])
          end
        end

        it "the cursor of dst stays past the last column, after a glyph that notcurses cannot read" do
          with_parent(rows: 3, cols: 4) do |dst|
            dst.putstr("abcd", y: 0, x: 0) # cursor at (0, 4)
            src = std.create_child(rows: 3, cols: 4, y: dst.y, x: dst.x)
            src.putstr(big, y: 0, x: 2)
            src.putstr(big, y: 2, x: 0)
            src.merge_down(dst)
            src.close
            expect(dst.cursor).to eq([0, 4])
            expect { dst.putstr("Z") }.to raise_error(Notcurses::PlaneError, /does not fit/)
            expect(dst.at(y: 2, x: 1).egc.bytesize).to eq(big.bytesize)
          end
        end

        it "if the rewrite fails too the two halves of the glyph become empty cells" do
          with_parent(rows: 3, cols: 4) do |dst|
            merged_big(dst) { allow(Notcurses::FFI).to receive(:ncplane_putegc_yx).and_return(-1) }
            expect([dst.at(y: 0, x: 1).egc, dst.at(y: 0, x: 2).egc]).to eq(["", ""])
            expect([dst.contents(y: 0, rows: 1), dst.contents(y: 1, rows: 1)]).to eq(%w[a WXYZ])
            # with the first glyph cleared there is room in the pool: the second one can be read and is whole again
            expect(dst.at(y: 2, x: 1).egc.bytesize).to eq(big.bytesize)
          end
        end

        it "the writes on the last row do not corrupt the heap (before: glibc abort)" do
          skip "needs libc_malloc_debug from glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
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
              dst.putstr('中', y: 2, x: 2) # before: it wrote past the framebuffer, and the free of the plane aborted
              dst.close
            end
            puts 'ok'
          RUBY
          expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
        end
      end
    end

    it "the strings and the buffers of the C code are freed with the allocator of notcurses (before: abort under LD_PRELOAD)" do
      skip "needs libc_malloc_debug from glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
      script = <<~RUBY
        require 'notcurses'
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                drain_input: true) do |nc|
          std = nc.stdplane
          200.times do # the script of ICH-449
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

    it "erase_region clears the region, crops it at the edge and does not move the cursor" do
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

    context "on half of a wide glyph" do
      red = Notcurses::Channel.rgb(255, 0, 0)
      {
        "polyfill from the left half" => ["ab漢", ->(p) { p.polyfill("x", y: 0, x: 2) }, "abx"],
        "polyfill from an empty cell up to a right half" => ["漢", ->(p) { p.polyfill("x", y: 0, x: 3) }, "xxx"],
        "erase_region on the left half" => ["ab漢", ->(p) { p.erase_region(0, 2, 1, 1) }, "ab"],
        "erase_region on the right half" => ["ab漢", ->(p) { p.erase_region(0, 3, 1, 1) }, "ab"],
        "gradient up to the left half" => ["ab漢", ->(p) { p.gradient("g", 0, 0, 0, 0, rows: 1, cols: 3) }, "ggg"],
        "gradient2x1 on the right half" => ["ab漢", ->(p) { p.gradient2x1(red, red, red, red, x: 3, rows: 1, cols: 1) }, "ab▀"]
      }.each do |name, (text, fill, row0)|
        it "#{name}: the other half becomes an empty cell and a wide write leaves the row below intact" do
          with_parent(rows: 2, cols: 4) do |p|
            p.putstr(text, y: 0, x: 0)
            p.putstr("WXYZ", y: 1, x: 0)
            fill.call(p)
            expect(p.contents(y: 0, rows: 1)).to eq(row0)
            p.putstr("中", y: 0, x: 2)
            expect(p.contents(y: 1, rows: 1)).to eq("WXYZ") # before: "XYZ" when the right half was left
          end
        end
      end

      # The wide glyph that came from merge_down is whole and no check must
      # clear it (before the fix of ICH-481 its right half had width 0).
      {
        "a write" => ["日本語テ", ->(p) { p.putstr("*", y: 0, x: 9) }, "日本語テ*"],
        "a resize to the same size" => ["漢字ab", ->(p) { p.resize(1, 10) }, "漢字ab"],
        "erase_region before the glyph" => ["ab漢cd", ->(p) { p.erase_region(0, 0, 1, 2) }, "漢cd"],
        "erase_region next to the glyph" => ["ab漢cd", ->(p) { p.erase_region(0, 1, 1, 1) }, "a漢cd"],
        "gradient before the glyph" => ["ab漢cd", ->(p) { p.gradient("g", 0, 0, 0, 0, rows: 1, cols: 2) }, "gg漢cd"],
        "polyfill next to the glyph" => ["a漢b", ->(p) { p.polyfill("x", y: 0, x: 0) }, "x漢b"]
      }.each do |name, (text, op, row)|
        it "after merge_down #{name} leaves the wide glyph whole (before the review fix: glyph cleared)" do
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

      it "a fill that fails halfway still clears the other half (before: \"XYZ\" after the PlaneError)" do
        big = NcHelpers.big_egc("e") # the copies exceed the 16 MiB of the egcpool: C stops halfway
        # [rows with "ab漢", fill, row of the wide write]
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

      # ncplane_at_yx_cell duplicates the EGC in the egcpool: with two EGCs of 6 MB in the plane the copy of the third
      # one does not fit, and the read of the cells fails. Before the review fix the unreadable glyph was not kept
      # whole.
      {
        erase_region: ->(q) { q.erase_region(0, 2, 1, 1) },
        gradient: ->(q) { q.gradient("x", 0, 0, 0, 0, x: 2, rows: 1, cols: 1) },
        gradient2x1: ->(q) { q.gradient2x1(0, 0, 0, 0, x: 2, rows: 1, cols: 1) },
        polyfill: ->(q) { q.polyfill("x", y: 0, x: 2) }
      }.each do |name, fill|
        it "#{name} on a wide glyph that notcurses cannot read (egcpool full) leaves the row below intact" do
          egc = NcHelpers.big_egc("漢")
          with_parent(rows: 2, cols: 4) do |p|
            p.putstr(egc, y: 0, x: 0)
            p.putstr(egc, y: 0, x: 2)
            p.putstr("WXYZ", y: 1, x: 0)
            fill.call(p)
            p.putstr("中", y: 0, x: 2)
            expect(p.contents(y: 1, rows: 1)).to eq("WXYZ") # before: "XYZ"
          end
        end
      end

      it "with the egcpool full after the fill the cleanup still clears the orphaned half (before: \"XYZ\")" do
        # [fill, raises?]: 5.2 MB fit three times and the C function succeeds; 6 MB do not fit four times, and since
        # ICH-582 the rehearsal on a copy of the plane rejects the fill before it changes the plane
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

      it "without wide glyphs the fills do not change" do
        with_parent(rows: 1, cols: 4) do |p|
          p.putstr("abcd", y: 0, x: 0)
          p.erase_region(0, 1, 1, 2)
          expect(p.contents).to eq("ad")
          expect(p.polyfill("x", y: 0, x: 1)).to eq(2)
          expect(p.contents).to eq("axxd")
        end
      end

      it "the wide write on the last row does not corrupt the heap (before: glibc abort)" do
        skip "needs libc_malloc_debug from glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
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
            big = 'e' + ("\u{1D167}" * 1_500_000) # gradient that fails halfway (egcpool full)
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

    it "greyscale converts the colors of the cells, not those of the plane" do
      with_parent(rows: 1, cols: 1) do |g|
        g.set_fg_rgb24(0xff0000)
        g.putstr("x", y: 0, x: 0)
        expect(g.greyscale).to equal(g)
        expect(g.at(y: 0, x: 0).channels.fg.rgb).to eq([0x4c, 0x4c, 0x4c])
        expect(g.fg_rgb24).to eq(0xff0000)
      end
    end

    it "as_rgba reads the cells as glyphs of the blitter" do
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
        expect(q.as_rgba(:half)[1, 2]).to eq([2, 2]) # without arguments the whole plane, also with the cursor elsewhere
        expect(q.as_rgba(:half, y: nil, x: nil, rows: 1, cols: nil)[1, 2]).to eq([2, 1]) # y: and x: nil = cursor
        expect { q.as_rgba(:half, y: -1, x: 0) }.to raise_error(ArgumentError) # -1 is not the cursor: use nil
        expect { q.as_rgba(:half, y: 0, x: 0, rows: 0) }.to raise_error(ArgumentError)
        q.putstr("▀ ", y: 0, x: 0)
        expect { q.as_rgba(:half, y: nil, x: nil) }.to raise_error(Notcurses::PlaneError) # cursor at (0, 2): past the edge
        q.putstr("ab", y: 0, x: 0)
        expect { q.as_rgba(:half, y: 0, x: 0) }.to raise_error(Notcurses::PlaneError)
        expect { q.as_rgba(:pixel) }.to raise_error(ArgumentError)
        q.putstr("  ", y: 0, x: 0)
        expect { q.as_rgba(:four_by_one) }.to raise_error(ArgumentError, /blitter/) # plot blitter
        expect { q.as_rgba(:eight_by_one) }.to raise_error(ArgumentError, /blitter/)
      end
    end

    it "qrcode checks the arguments before the C call" do
      with_parent(rows: 20, cols: 40) do |c|
        expect { c.qrcode("", rows: 20, cols: 40) }.to raise_error(ArgumentError)
        expect { c.qrcode(1, rows: 20, cols: 40) }.to raise_error(TypeError)
        expect { c.qrcode("ciao", rows: 0, cols: 40) }.to raise_error(ArgumentError)
        # without qrcodegen (the Arch build) the stub of the C function always fails
        result = begin
          c.qrcode("ciao", rows: 20, cols: 40)
        rescue Notcurses::PlaneError
          :without_qrcodegen
        end
        expect(result).to eq(:without_qrcodegen).or match([Integer, Integer, Integer])
      end
    end

    # ICH-488: the QR code (version 1: 11 rows x 21 columns with the :half blitter, from the cursor at (0, 0)) covers
    # column 20, the left half of 漢 in the last two columns of the plane. The cursor stays at (0, 0): from another
    # position ncplane_qrcode of 3.0.18 writes outside its own buffer (fill.c:612-616).
    it "qrcode on the left half of a wide glyph leaves the other half empty (before: \"XYZ\" in the row below)" do
      with_parent(rows: 12, cols: 22) do |c|
        # the probe calls the C function, not the wrapper: an error of the wrapper makes the spec fail, it does not skip
        # it
        stub = c.create_child(rows: 11, cols: 21) do |probe|
          ymax = ::FFI::MemoryPointer.new(:uint).tap { |m| m.write_uint(11) }
          xmax = ::FFI::MemoryPointer.new(:uint).tap { |m| m.write_uint(21) }
          Notcurses::FFI.ncplane_qrcode(probe.to_ptr, ymax, xmax, ::FFI::MemoryPointer.from_string("x"), 1).negative?
        end
        skip "notcurses built without qrcodegen (ncplane_qrcode is the stub)" if stub
        11.times { |y| c.putstr("ab漢", y: y, x: 18) }
        c.putstr("WXYZ", y: 11, x: 0)
        c.move_cursor(0, 0)
        expect(c.qrcode("x", rows: 11, cols: 21)).to eq([1, 10, 21])
        expect(c.at(y: 10, x: 21).egc).to eq("")
        c.putstr("中", y: 10, x: 20)
        expect(c.contents(y: 11, rows: 1)).to eq("WXYZ")
      end
    end

    # ICH-542: with the cursor not at (0, 0) ncplane_qrcode of 3.0.18 writes past its own pixel buffer (fill.c:612-616)
    # and corrupts the heap. The wrapper rejects the call before the C function: the two specs are valid also on the
    # build with only the stub of ncplane_qrcode.
    it "qrcode with the cursor not at (0, 0) raises ArgumentError and leaves the plane unchanged" do
      with_parent(rows: 20, cols: 40) do |c|
        # without the check, on a build with libqrcodegen the C code would abort inside the rspec process
        expect(Notcurses::FFI).not_to receive(:ncplane_qrcode)
        NcHelpers.fill_egcpool(c, ys: [2, 3])
        [[0, 3], [5, 0], [5, 7]].each do |cursor|
          NcHelpers.occupy_row(c, 1, cursor: cursor)
          before = NcHelpers.plane_snapshot(c)
          expect { c.qrcode("x", rows: 12, cols: 23) }
            .to raise_error(ArgumentError, /cursor at \(#{cursor[0]}, #{cursor[1]}\).*move_cursor\(0, 0\)/m)
          expect(NcHelpers.plane_snapshot(c)).to eq(before)
        end
      end
    end

    # ICH-789: the wrapper copies the data into a core String and does not call the methods of a subclass of String.
    # String that runs hook when the wrapper prepares its bytes.
    let(:hooked_string) do
      Class.new(String) do
        attr_accessor :hook

        def b
          hook.call
          super
        end
      end
    end

    it "qrcode copies the data without calling b of a subclass of String, and checks the cursor" do
      with_parent(rows: 20, cols: 40) do |c|
        calls = []
        data = hooked_string.new("x")
        data.hook = -> { calls << :b }
        c.move_cursor(0, 3)
        expect(Notcurses::FFI).not_to receive(:ncplane_qrcode)
        expect { c.qrcode(data, rows: 12, cols: 23) }.to raise_error(ArgumentError, /cursor at \(0, 3\)/)
        expect(calls).to be_empty
        expect(c).not_to be_closed
      end
    end

    it "qrcode does not call b of a subclass of String that would close the plane" do
      with_parent(rows: 20, cols: 40) do |c|
        data = hooked_string.new("x")
        data.hook = -> { c.close }
        c.move_cursor(0, 3)
        expect(Notcurses::FFI).not_to receive(:ncplane_qrcode)
        expect { c.qrcode(data, rows: 12, cols: 23) }.to raise_error(ArgumentError, /cursor at \(0, 3\)/)
        expect(c).not_to be_closed
      end
    end

    it "qrcode with the cursor not at (0, 0) does not corrupt the heap (before: abort inside ncplane_qrcode)" do
      skip "needs libc_malloc_debug from glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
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

    # ICH-582: with the egcpool full the writes with a Cell raised CellError (as if the cell were not valid), with the
    # whole EGC in the message; with the pool almost full the C code changed the plane before it failed.
    describe "with the egcpool full (ICH-582)" do
      let(:grad) { Notcurses::Channels.rgb(10, 20, 30, 40, 50, 60) }
      let(:dash) { Notcurses::Cell.new(egc: "-", styles: :italic) }

      # The writes with the EGC egc on row 2 (occupied) and on row 3 (empty).
      def cell_writes(p, egc)
        cell = Notcurses::Cell.new(egc: egc, styles: :italic, channels: grad)
        {
          putc: -> { p.putc(cell, y: 2, x: 0) },
          putc_right_half: -> { p.putc(cell, y: 2, x: 3) },
          putc_cursor: -> { p.putc(cell) },
          hline: -> { p.hline(cell, 3, y: 2, x: 0) },
          hline_gradient: -> { p.hline(cell, 3, y: 2, x: 0, from: grad, to: grad) },
          hline_string: -> { p.hline(egc, 3, y: 2, x: 0) },
          vline: -> { p.vline(cell, 2, y: 2, x: 0) },
          polyfill: -> { p.polyfill(cell, y: 2, x: 0) },
          polyfill_empty: -> { p.polyfill(cell, y: 3, x: 0) },
          box_cells: -> { p.box(2, 3, y: 2, x: 0, set: [dash, dash, dash, dash, cell, dash]) },
          box_string: -> { p.box(2, 3, y: 2, x: 0, set: "abcd#{egc}f") },
          perimeter: -> { p.perimeter(set: [dash, dash, dash, dash, dash, cell]) },
          gradient: -> { p.gradient(egc, grad, grad, grad, grad, y: 2, x: 0, rows: 1, cols: 3) },
          gradient_empty: -> { p.gradient(egc, grad, grad, grad, grad, y: 3, x: 0, rows: 1, cols: 3) },
          set_base: -> { p.set_base(egc: egc, styles: :italic, channels: grad) }
        }
      end

      def expect_unchanged_failures(p, egc, except: [])
        cell_writes(p, egc).except(*except).each do |name, write|
          p.move_cursor(*((name == :putc_cursor) ? [3, 0] : [0, 1]))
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

      it "with two EGCs of 6 MB in the plane, a write with a third one raises PlaneError and the plane does not change" do
        with_parent(rows: 4, cols: 8) do |p|
          p.set_base(egc: ".", styles: :bold, channels: grad)
          NcHelpers.fill_egcpool(p)
          NcHelpers.occupy_row(p, 2)
          expect_unchanged_failures(p, NcHelpers.big_egc("c"))
        end
      end

      it "with one EGC of 6 MB in the plane the nccell fits and the copy of the write does not: PlaneError, plane unchanged" do
        with_parent(rows: 4, cols: 8) do |p|
          p.set_base(egc: ".", styles: :bold, channels: grad)
          NcHelpers.fill_egcpool(p, ys: [0])
          NcHelpers.occupy_row(p, 2)
          # set_base does not use an nccell: 6 + 6 MB fit
          expect_unchanged_failures(p, NcHelpers.big_egc("c"), except: [:set_base])
        end
      end

      it "a rejected line does not leave the working copy of the C code in the pool (before: 5 MB lost until erase)" do
        with_parent(rows: 4, cols: 8) do |p|
          NcHelpers.fill_egcpool(p, ys: [0])
          NcHelpers.occupy_row(p, 2)
          cell = Notcurses::Cell.new(egc: NcHelpers.big_egc("c")[0, 1 + 1_250_000]) # 5 MB: nccell and dupc fit, not the cell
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
          # 6 + 6 MB fit only if the dupc copies (notcurses.c:2210-2212, 2271-2273) have not stayed in the pool
          expect(p.putstr(NcHelpers.big_egc("d"), y: 1, x: 0)).to eq(1)
        end
      end

      it "the writes that fit in the pool succeed as before" do
        with_parent(rows: 4, cols: 8) do |p|
          NcHelpers.fill_egcpool(p)
          big = NcHelpers.big_egc("c")
          # gradient does not use an nccell: the C code releases the target cell before it copies (fill.c:259-261)
          expect(p.gradient(big, grad, grad, grad, grad, y: 0, x: 0, rows: 2, cols: 1)).to eq(2)
          expect([p.at(y: 0, x: 0).egc, p.at(y: 1, x: 0).egc]).to eq([big, big])
        end
        with_parent(rows: 4, cols: 8) do |p|
          mid = NcHelpers.big_egc("c")[0, 1 + 750_000] # 3 MB
          cell = Notcurses::Cell.new(egc: mid)
          expect(p.putc(cell, y: 0, x: 0)).to eq(1)
          p.hline(cell, 2, y: 1, x: 0) # nccell + dupc + 2 cells + the one of row 0 = 15 MB
          expect(p.at(y: 1, x: 1).egc).to eq(mid)
          expect { p.hline(cell, 3, y: 2, x: 0) }.to raise_error(Notcurses::PlaneError, /egcpool/)
          expect(p.at(y: 2, x: 0).egc).to eq("")
          p.set_base(egc: mid)
          expect(p.base.egc).to eq(mid)
        end
      end

      it "a cell that notcurses really splits still raises CellError" do
        with_parent(rows: 4, cols: 8) do |p|
          NcHelpers.fill_egcpool(p)
          before = NcHelpers.plane_snapshot(p)
          flag = "\u{1F1EE}\u{1F1F9}"
          expect { p.putc(Notcurses::Cell.new(egc: flag), y: 2, x: 0) }.to raise_error(Notcurses::CellError, /splits/)
          expect { p.set_base(egc: flag) }.to raise_error(Notcurses::CellError, /splits/)
          cell_writes(p, "1\uFE0F\u20E3").each do |name, write|
            expect { write.call }.to raise_error(Notcurses::CellError, /splits/), name.to_s
          end
          # a flag with 1.5 million combining marks: the second piece (6 MB) does not fit in the pool, and before,
          # set_base silently kept the first indicator
          long_flag = NcHelpers.big_egc(flag)
          [-> { p.putc(Notcurses::Cell.new(egc: long_flag), y: 2, x: 0) }, -> { p.set_base(egc: long_flag) }].each do |write|
            expect { write.call }.to raise_error(Notcurses::CellError) { |e| expect(e.message.bytesize).to be < 300 }
          end
          expect(NcHelpers.plane_snapshot(p)).to eq(before)
          expect(p.base.egc).to eq("")
        end
      end

      it "after a scroll the rehearsal uses the same rows as the plane (logrow)" do
        with_parent(rows: 3, cols: 8, vscroll: true) do |p|
          p.putstr("r1\nr2\nr3\nr4\nr5", y: 0, x: 0) # two scrolls
          p.putstr(NcHelpers.big_egc("a"), y: 0, x: 0)
          p.putstr(NcHelpers.big_egc("b")[0, 1 + 250_000], y: 1, x: 0) # 6 + 1 MB
          cell = Notcurses::Cell.new(egc: NcHelpers.big_egc("c")[0, 1 + 1_250_000]) # 5 MB: fits only over the 6 MB of row 0
          p.move_cursor(2, 0)
          before = NcHelpers.plane_snapshot(p)
          expect { p.putc(cell, y: 2, x: 0) }.to raise_error(Notcurses::PlaneError, /egcpool/)
          expect(NcHelpers.plane_snapshot(p)).to eq(before)
          expect(p.putc(cell, y: 0, x: 0)).to eq(1)
          expect(p.at(y: 0, x: 0).egc).to eq(cell.egc)
        end
      end

      it "the messages do not contain an EGC of megabytes" do
        with_parent(rows: 4, cols: 8) do |p|
          wide = "漢#{"\u{1D167}" * 500_000}"
          short = ->(e) { expect(e.message.bytesize).to be < 200 }
          expect { p.hline(Notcurses::Cell.new(egc: wide), 2) }.to raise_error(ArgumentError, &short)
          expect { p.gradient(wide, grad, grad, grad, grad) }.to raise_error(ArgumentError, &short)
          expect { p.box(2, 2, set: ([dash] * 5) + [Notcurses::Cell.new(egc: wide)]) }.to raise_error(ArgumentError, &short)
        end
      end

      # ICH-592: ncplane_base copies the EGC of the base into the pool (notcurses.c:1575-1577): with the pool full the
      # read failed, and the base was correct.
      it "base reads a long base cell even with the egcpool full (before: PlaneError)" do
        with_parent(rows: 2, cols: 4) do |p|
          big = NcHelpers.big_egc("b")
          red = Notcurses::Channels.rgb(255, 0, 0, 0, 0, 0)
          p.set_base(egc: big, styles: :bold, channels: red)
          NcHelpers.fill_egcpool(p, ys: [0])
          expect(p.base).to eq(Notcurses::Cell.new(egc: big, styles: :bold, channels: red))
        end
      end

      it "without the private fields base with the pool full raises a PlaneError that names the egcpool (before: without a reason)" do
        with_parent(rows: 2, cols: 4) do |p|
          p.set_base(egc: NcHelpers.big_egc("b"))
          NcHelpers.fill_egcpool(p, ys: [0])
          allow(p).to receive(:internals).and_return(nil)
          expect { p.base }.to raise_error(Notcurses::PlaneError, /ncplane_base.*egcpool/)
        end
      end
    end
  end

  describe "fades" do
    def colored_plane(parent)
      parent.set_fg_rgb24(0xc86432).set_bg_rgb24(0x102030)
      parent.putstr("fade", y: 0, x: 0)
      parent
    end

    it "fadeout reaches black, even with a slow block" do
      skip "the terminal does not allow fades" unless nc.can_fade?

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

    it "fadein goes back to the starting colors; :stop stops it" do
      skip "the terminal does not allow fades" unless nc.can_fade?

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

    it "pulse requires a block and stops with :stop; the exceptions of the block come out" do
      skip "the terminal does not allow fades" unless nc.can_fade?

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

  # ICH-745: an asynchronous exception on the return of FFI::NcCell.new left cell set to nil, and the ensure passed NULL
  # to nccell_release (SIGSEGV). The case runs in a child process (rule 11).
  describe "asynchronous exception at the creation of the read cell (ICH-745)" do
    before { skip "#{NcHelpers::MALLOC_DEBUG} is missing" unless File.exist?(NcHelpers::MALLOC_DEBUG) }

    it "half_at lets the exception reach the caller (before: SIGSEGV)" do
      script = NcHelpers.cell_interrupt_script("half_at", "pl.send(:half_at, pl.to_ptr, 0, 1)",
        setup: "pl.putstr('漢', y: 0, x: 0)")
      expect(NcHelpers.heap_check(script)).to eq([0, "interrupted\n"])
    end

    it "stale_right_half? lets the exception reach the caller (before: SIGSEGV)" do
      script = NcHelpers.cell_interrupt_script("stale_right_half?", "pl.send(:stale_right_half?, pl.to_ptr, 0, 1)",
        setup: "pl.putstr('漢', y: 0, x: 0)")
      expect(NcHelpers.heap_check(script)).to eq([0, "interrupted\n"])
    end
  end
end
