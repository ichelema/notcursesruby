# frozen_string_literal: true

require_relative "../support/nc_helpers"

# ICH-603, ICH-823: how the wrapper runs the C calls that scroll the stdplane.
# What the terminal shows is in spec/integration/scroll_screen_spec.rb. One
# context per example: the options of the context choose the scroll mode.
RSpec.describe "Scroll of the stdplane" do
  let(:ffi) { Notcurses::FFI }

  # A stdplane 20 columns wide: the snapshots read every cell.
  def open_scrolling(**opts, &)
    NcHelpers.open_context(margin_r: 60, scrolling: true, **opts, &)
  end

  def pile(nc) = nc.stdplane.send(:pile_internals, nc.stdplane.to_ptr)

  describe "Context#scroll_mode" do
    it "is :cells on the alternate screen, :terminal on the primary one without a top or bottom margin" do
      {
        {} => :cells, {margin_t: 1} => :cells, {cli_mode: true} => :terminal, {no_alternate_screen: true} => :terminal,
        {cli_mode: true, margins: [0, 2, 0, 3]} => :terminal, {cli_mode: true, margin_t: 1} => :cells,
        {cli_mode: true, margin_b: 1} => :cells
      }.each { |opts, mode| NcHelpers.open_context(**opts) { |nc| expect(nc.scroll_mode).to eq(mode), opts.inspect } }
    end

    it "follows leave_alternate_screen and enter_alternate_screen, but not when they fail" do
      NcHelpers.open_context do |nc|
        allow(ffi).to receive_messages(notcurses_leave_alternate_screen: 0, notcurses_enter_alternate_screen: 0)
        expect(nc.leave_alternate_screen.scroll_mode).to eq(:terminal)
        allow(ffi).to receive(:notcurses_enter_alternate_screen).and_return(-1)
        expect { nc.enter_alternate_screen }.to raise_error(Notcurses::ContextError)
        expect(nc.scroll_mode).to eq(:terminal)
        allow(ffi).to receive(:notcurses_enter_alternate_screen).and_return(0)
        expect(nc.enter_alternate_screen.scroll_mode).to eq(:cells)
        allow(ffi).to receive(:notcurses_leave_alternate_screen).and_return(-1)
        expect { nc.leave_alternate_screen }.to raise_error(Notcurses::ContextError)
        expect(nc.scroll_mode).to eq(:cells)
      end
    end

    it "is nil with another library and on the Linux console with a framebuffer: the C code runs alone" do
      [{}, {cli_mode: true}].each do |opts|
        allow(Notcurses::Util).to receive(:private_layouts?).and_call_original
        open_scrolling(**opts) do |nc|
          private_pile = pile(nc)
          allow(ffi).to receive(:notcurses_check_pixel_support).and_return(ffi::NCPIXEL_LINUXFB)
          expect(nc.scroll_mode).to be_nil
          expect(scrolls_seen(nc, private_pile) { write_all(nc) }).to all(eq(0))
          allow(ffi).to receive(:notcurses_check_pixel_support).and_call_original
          allow(Notcurses::Util).to receive(:private_layouts?).and_return(false)
          expect(nc.scroll_mode).to be_nil
          expect(scrolls_seen(nc, private_pile) { write_all(nc) }).to all(eq(0))
        end
      end
    end
  end

  # The C functions of the wrapper that can scroll the stdplane.
  def scrolling_calls = %i[ncplane_putegc_yx ncplane_putc_yx ncplane_hline_interp ncplane_scrollup ncplane_scrollup_child]

  # Runs the block and records the calls to the functions names, or to their
  # twins without the GVL.
  # @return [Array<Array(Symbol, Integer)>] name and scrolls of the pile at each
  #   call
  def calls_seen(nc, names, fields = pile(nc))
    seen = []
    names.product(["", "_nogvl"]) do |name, suffix|
      next unless ffi.respond_to?(:"#{name}#{suffix}")

      allow(ffi).to receive(:"#{name}#{suffix}").and_wrap_original do |original, *args|
        seen << [name, fields[:scrolls]]
        original.call(*args)
      end
    end
    yield
    seen
  end

  # The scrolls of the pile at each call of {scrolling_calls}.
  def scrolls_seen(nc, fields = pile(nc), &) = calls_seen(nc, scrolling_calls, fields, &).map(&:last)

  # One scroll from each method.
  def write_all(nc)
    std = nc.stdplane
    rows, cols = std.dims
    child = std.create_child(rows: 2, cols: 4, y: rows - 1)
    std.move_cursor(rows - 1, 0)
    std.putstr("a\n")
    std.putstr("b" * cols)
    std.putegc("c")
    std.putstr("b" * cols, x: 0)
    std.putc(Notcurses::Cell.new(egc: "d"))
    std.puttext("e\nf")
    std.hline("-", cols + 1, y: rows - 1, x: 0)
    std.scrollup(lines: 3)
    std.scrollup_child(child.move(rows - 1, 0))
  ensure
    child&.close
  end

  describe "the scrolls of the pile" do
    # Rows of each C call that scrolls: the counter goes from -rows to 0 inside the call, so the render in it does not
    # scroll the terminal.
    it "are minus the rows of the call before it, and 0 after it" do
      open_scrolling do |nc|
        std = nc.stdplane
        rows, cols = std.dims
        fields = pile(nc)
        child = std.create_child(rows: 3, cols: 4, y: rows - 1)
        {
          [-1] => -> { std.putstr("\n", y: rows - 1, x: 0) },
          [0, -1] => -> { std.putstr("\n\n", y: rows - 2, x: 0) },
          [-4] => -> { std.scrollup(lines: 4) },
          [-2] => -> { std.scrollup_child(child.move(rows - 1, 0)) },
          # scrollup first, then the line without scrolls: the cells of the row, and the one that wraps
          [-1, 0, 0] => -> { std.hline("-", cols + 1, y: rows - 1, x: 0) },
          [0, 0] => -> { std.hline("-", cols + 1, y: 0, x: 0) }
        }.each do |expected, call|
          expect(scrolls_seen(nc, fields, &call)).to eq(expected)
          expect(fields[:scrolls]).to eq(0)
        end
      end
    end

    # The row of an automatic wrap is that of the cursor, before the move to y: (notcurses.c:1876-1908).
    it "count an automatic wrap from the row of the cursor, a newline from y:" do
      open_scrolling do |nc|
        std = nc.stdplane
        rows, cols = std.dims
        fields = pile(nc)
        cell = Notcurses::Cell.new(egc: "z")
        [[rows - 1, 0, -1], [0, rows - 1, 0]].each do |cursor, y, scrolls|
          [-> { std.putegc("z", y: y) }, -> { std.putc(cell, y: y) }].each do |write|
            std.putstr("a" * cols, y: cursor, x: 0)
            expect(scrolls_seen(nc, fields, &write)).to eq([scrolls])
          end
        end
        std.move_cursor(rows - 1, 0)
        expect(scrolls_seen(nc, fields) { std.putstr("\n", y: 0) }).to eq([0])
        std.move_cursor(0, 0)
        expect(scrolls_seen(nc, fields) { std.putstr("\n", y: rows - 1) }).to eq([-1])
        # a wide character in the last column wraps, a narrow one does not
        std.move_cursor(rows - 1, cols - 1)
        expect(scrolls_seen(nc, fields) { std.putegc("漢") }).to eq([-1])
      end
    end

    it "are 0 again after an exception in the C call or in a callback" do
      [{}, {cli_mode: true}].each do |opts|
        open_scrolling(**opts, release_gvl: false) do |nc|
          std = nc.stdplane
          fields = pile(nc)
          std.move_cursor(std.dim_y - 1, 0)
          allow(ffi).to receive(:ncplane_putegc_yx).and_raise(Interrupt)
          expect { std.putstr("\n") }.to raise_error(Interrupt)
          expect(fields[:scrolls]).to eq(0)
          allow(ffi).to receive(:ncplane_putegc_yx).and_wrap_original do |original, *args|
            nc.callback_errors << RuntimeError.new("callback")
            original.call(*args)
          end
          expect { std.putstr("\n") }.to raise_error(RuntimeError, "callback")
          expect(fields[:scrolls]).to eq(0)
        end
      end
    end
  end

  describe "on the primary screen" do
    # The first render and rasterize write what is pending, the rasterize with 1 scrolls the terminal, the render with 1
    # moves up the last frame; the C call renders and rasterizes by itself.
    let(:drawing_calls) { scrolling_calls + %i[ncpile_render ncpile_rasterize] }
    let(:step) { [[:ncpile_render, 0], [:ncpile_rasterize, 0], [:ncpile_rasterize, 1], [:ncpile_render, 1]] }

    it "the terminal scrolls by one row before each row of the plane, for at most the height of the plane" do
      open_scrolling(cli_mode: true) do |nc|
        std = nc.stdplane
        rows = std.dim_y
        child = std.create_child(rows: 3, cols: 4, y: rows - 1)
        scrolled = step + [[:ncplane_scrollup, -1]]
        expect(calls_seen(nc, drawing_calls) { std.scrollup }).to eq(scrolled)
        expect(calls_seen(nc, drawing_calls) { std.scrollup_child(child.move(rows - 1, 0)) }).to eq(scrolled * 2)
        expect(calls_seen(nc, drawing_calls) { std.scrollup(lines: rows) }).to eq(scrolled * rows)
        expect(calls_seen(nc, drawing_calls) { std.scrollup(lines: rows + 5) }).to eq((scrolled * rows) + [[:ncplane_scrollup, -5]])
        std.move_cursor(rows - 1, 0)
        # the render before is that of sync_scrolling_stdplane!
        expect(calls_seen(nc, drawing_calls) { std.putstr("\n") }).to eq([[:ncpile_render, 0], *step, [:ncplane_putegc_yx, -1]])
        std.move_cursor(0, 0)
        expect(calls_seen(nc, drawing_calls) { std.putstr("\n") }).to eq([[:ncpile_render, 0], [:ncplane_putegc_yx, 0]])
      end
    end

    it "a failed render before the scroll raises RenderError and does not change the plane" do
      open_scrolling(cli_mode: true) do |nc|
        std = nc.stdplane
        std.putstr("a" * std.dim_x, y: std.dim_y - 1, x: 0)
        before = NcHelpers.plane_snapshot(std)
        fields = pile(nc)
        allow(ffi).to receive(:ncpile_render).and_return(-1)
        expect { std.putegc("z") }.to raise_error(Notcurses::RenderError, /ncpile_render/)
        expect(NcHelpers.plane_snapshot(std)).to eq(before)
        expect(fields[:scrolls]).to eq(0)
      end
    end

    # The scroll of the terminal and that of the last frame go together, or the next render would write the rows one row
    # away from their place.
    it "an asynchronous exception between the scroll of the terminal and that of the frame arrives after both" do
      open_scrolling(cli_mode: true, release_gvl: false) do |nc|
        std = nc.stdplane
        fields = pile(nc)
        seen = calls_seen(nc, drawing_calls) do
          allow(ffi).to receive(:ncpile_rasterize).and_wrap_original do |original, *args|
            Thread.current.raise(Interrupt) if fields[:scrolls] == 1
            original.call(*args)
          end
          expect { std.scrollup }.to raise_error(Interrupt)
        end
        expect(seen).to eq([[:ncpile_render, 0], [:ncpile_render, 1]])
        expect(fields[:scrolls]).to eq(0)
      end
    end
  end

  # The C function alone scrolls and draws in a single call, which nothing interrupts.
  it "an asynchronous exception during the scroll of a line arrives after the line" do
    [{}, {cli_mode: true}].product([true, false]) do |opts, release|
      open_scrolling(**opts, release_gvl: release) do |nc|
        std = nc.stdplane
        rows, cols = std.dims
        %i[ncplane_scrollup ncplane_scrollup_nogvl].each do |name|
          allow(ffi).to receive(name).and_wrap_original do |original, *args|
            Thread.current.raise(Interrupt)
            original.call(*args)
          end
        end
        expect { std.hline("-", cols + 1, y: rows - 1, x: 0) }.to raise_error(Interrupt)
        expect([std.contents(y: rows - 2, rows: 1), std.contents(y: rows - 1, rows: 1)]).to eq(["-" * cols, "-"]), "#{opts} #{release}"
      end
    end
  end

  # The workaround changes what the terminal shows, not the plane: content, cursor, children, values and errors are those
  # of the C functions alone (scroll_mode nil).
  describe "the plane" do
    def outcome(opts, alone:, &)
      open_scrolling(**opts) do |nc|
        allow(nc).to receive(:scroll_mode).and_return(nil) if alone
        std = nc.stdplane
        rows, cols = std.dims
        children = [std.create_child(rows: 2, cols: 4, y: rows - 1, x: 3), std.create_child(rows: 1, cols: 4, y: 2, fixed: true)]
        rows.times { |y| std.putstr("#{y} 漢字", y: y, x: y % (cols - 6)) }
        value = begin
          yield(std, rows, cols, children)
        rescue Notcurses::Error => e
          [e.class, e.message]
        end
        value = :self if value.equal?(std)
        [value, NcHelpers.plane_snapshot(std), children.map(&:yx)]
      end
    end

    {
      "putstr with newlines" => ->(std, rows, _, _) { std.putstr("one\ntwo\n\nthree", y: rows - 2, x: 5) },
      "putstr longer than two rows" => ->(std, rows, cols, _) { std.putstr("漢b" * cols, y: rows - 1, x: 3) },
      "putegc after a full row" => ->(std, rows, cols, _) { std.putstr("a" * cols, y: rows - 1, x: 0) + std.putegc("漢", y: 1) },
      "putc after a full row" => ->(std, rows, cols, _) { std.putstr("a" * cols, y: rows - 1, x: 0) + std.putc(Notcurses::Cell.new(egc: "z")) },
      "puttext" => ->(std, rows, _, _) { std.puttext("one two three four five six seven", y: rows - 2, align: :right) },
      "a line of three rows" => ->(std, rows, cols, _) { std.hline("=", cols * 3, y: rows - 2, x: 4) },
      "a gradient of three rows" => lambda { |std, rows, cols, _|
        std.hline("=", cols * 3, y: rows - 2, x: 4, from: Notcurses::Channels.rgb(0, 0, 0, 9, 9, 9), to: Notcurses::Channels.rgb(255, 0, 0, 0, 0, 255))
      },
      "a line longer than the plane from its row" => ->(std, rows, cols, _) { std.hline("=", rows * cols, y: 1, x: 7) },
      "scrollup" => ->(std, _, _, _) { std.scrollup },
      "scrollup of more rows than the plane" => ->(std, rows, _, _) { std.scrollup(lines: rows + 3) },
      "scrollup_child" => ->(std, _, _, children) { std.scrollup_child(children.first) },
      "scrollup_child of a fixed child" => ->(std, _, _, children) { std.scrollup_child(children.last) },
      "scrollup_child of a plane that is not a child" => ->(std, _, _, _) { std.scrollup_child(std.context.create_pile(rows: 2, cols: 2, y: 30)) }
    }.each do |name, call|
      it "after #{name} is the same as with the C functions alone" do
        expect(outcome({}, alone: false, &call)).to eq(outcome({}, alone: true, &call))
        primary = {cli_mode: true}
        expect(outcome(primary, alone: false, &call)).to eq(outcome(primary, alone: true, &call))
      end
    end
  end
end
