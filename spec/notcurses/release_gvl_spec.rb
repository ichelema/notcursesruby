# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/render.c
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# ICH-609: which C function writes the frame. With release_gvl: true (default)
# and no other thread inside the wrapper, the _nogvl twin (blocking: true);
# otherwise the same function as before, which holds the GVL. The measurement on
# a slow terminal is in spec/integration/gvl_spec.rb.
RSpec.describe "Release of the GVL in the write of the frame" do
  let(:ffi) { Notcurses::FFI }

  def scrolling_stdplane(nc)
    plane = nc.stdplane
    plane.scrolling = true
    plane
  end

  it "release_gvl accepts only true or false" do
    expect { Notcurses::Context.new(release_gvl: 1) }.to raise_error(TypeError, /release_gvl/)
    expect(Notcurses.active_context).to be_nil
  end

  context "with release_gvl: true (default)" do
    include_context "with a notcurses context"

    it "release_gvl? is true" do
      expect(nc.release_gvl?).to be(true)
    end

    it "render writes with ncpile_rasterize_nogvl" do
      expect(ffi).to receive(:ncpile_rasterize_nogvl).and_call_original
      expect(ffi).not_to receive(:ncpile_rasterize)
      expect(nc.render).to equal(nc)
    end

    it "render with another thread inside the wrapper holds the GVL" do
      expect(ffi).to receive(:ncpile_rasterize).and_call_original
      expect(ffi).not_to receive(:ncpile_rasterize_nogvl)
      NcHelpers.with_other_thread_inside { nc.render }
    end

    it "render does not write the frame if ncpile_render fails" do
      allow(ffi).to receive(:ncpile_render).and_return(-1)
      expect(ffi).not_to receive(:ncpile_rasterize_nogvl)
      expect { nc.render }.to raise_error(Notcurses::RenderError, /notcurses_render/)
    end

    it "refresh writes with notcurses_refresh_nogvl, or with notcurses_refresh if another thread is inside" do
      expect(ffi).to receive(:notcurses_refresh_nogvl).once.and_call_original
      expect(ffi).to receive(:notcurses_refresh).once.and_call_original
      expect(nc.refresh).to eq(nc.stdplane.dims)
      NcHelpers.with_other_thread_inside { nc.refresh }
    end

    it "render_pile writes with ncpile_rasterize_nogvl; with rasterize: false it does not write" do
      expect(ffi).to receive(:ncpile_rasterize_nogvl).once.and_call_original
      expect(ffi).not_to receive(:ncpile_rasterize)
      plane = nc.stdplane
      expect(plane.render_pile).to equal(plane)
      expect(plane.render_pile(rasterize: false)).to equal(plane)
    end

    it "render_pile with another thread inside the wrapper holds the GVL" do
      expect(ffi).to receive(:ncpile_rasterize).and_call_original
      expect(ffi).not_to receive(:ncpile_rasterize_nogvl)
      NcHelpers.with_other_thread_inside { nc.stdplane.render_pile }
    end

    it "scrollup on the stdplane writes with ncplane_scrollup_nogvl" do
      plane = scrolling_stdplane(nc)
      expect(ffi).to receive(:ncplane_scrollup_nogvl).and_call_original
      expect(ffi).not_to receive(:ncplane_scrollup)
      expect(plane.scrollup(lines: 2)).to equal(plane)
    ensure
      plane&.scrolling = false
    end

    it "scrollup on a plane that is not the stdplane holds the GVL (the C function does not render)" do
      child = nc.stdplane.create_child(rows: 3, cols: 5)
      child.scrolling = true
      expect(ffi).to receive(:ncplane_scrollup).and_call_original
      expect(ffi).not_to receive(:ncplane_scrollup_nogvl)
      child.scrollup
    ensure
      child&.close
    end

    it "scrollup_child on the stdplane writes with ncplane_scrollup_child_nogvl" do
      plane = scrolling_stdplane(nc)
      child = plane.create_child(rows: 2, cols: 4, y: plane.dims[0] - 1)
      expect(ffi).to receive(:ncplane_scrollup_child_nogvl).and_call_original
      expect(ffi).not_to receive(:ncplane_scrollup_child)
      expect(plane.scrollup_child(child)).to equal(plane)
    ensure
      child&.close
      plane&.scrolling = false
    end

    it "scrollup_child with another thread inside the wrapper holds the GVL" do
      plane = scrolling_stdplane(nc)
      child = plane.create_child(rows: 2, cols: 4, y: plane.dims[0] - 1)
      expect(ffi).to receive(:ncplane_scrollup_child).and_call_original
      expect(ffi).not_to receive(:ncplane_scrollup_child_nogvl)
      NcHelpers.with_other_thread_inside { plane.scrollup_child(child) }
    ensure
      child&.close
      plane&.scrolling = false
    end
  end

  # ICH-611: on a scrolling stdplane each newline does a notcurses_render inside
  # ncplane_put (notcurses.c:1981-1984). Only the C call of the EGC that wraps
  # uses the twin, and only if no other Ruby thread is computing. Here
  # Plane.computing_elsewhere? is a stub: the rspec process can have threads of
  # other specs in the "run" state. The rule has its own specs further below.
  context "lines that make the stdplane scroll (ICH-611)" do
    include_context "with a notcurses context"

    let(:plane) { nc.stdplane }
    let(:rows) { plane.dims[0] }
    let(:cols) { plane.dims[1] }
    let(:twins) { %i[ncplane_putegc_yx_nogvl ncplane_putc_yx_nogvl ncplane_hline_interp_nogvl ncplane_scrollup_nogvl] }

    before do
      allow(Notcurses::Plane).to receive(:computing_elsewhere?).and_return(false)
      plane.scrolling = true
      plane.move_cursor(rows - 1, 0)
    end

    # Calls to the twins and to ncplane_putegc_yx during the block, by name.
    def calls
      count = Hash.new(0)
      (twins + [:ncplane_putegc_yx]).each do |name|
        allow(ffi).to receive(name).and_wrap_original do |original, *args|
          count[name] += 1
          original.call(*args)
        end
      end
      yield
      count
    end

    it "putstr of two and a half rows wraps twice: two calls without the GVL, the other EGCs hold it" do
      text = "a" * ((cols * 2) + 7)
      got = calls { plane.putstr(text) }
      expect(got).to eq(ncplane_putegc_yx_nogvl: 2, ncplane_putegc_yx: text.size - 2)
    end

    it "putstr and printf: one call without the GVL for each \"\\n\"" do
      expect(calls { plane.putstr("ab\ncd\nef") }).to include(ncplane_putegc_yx_nogvl: 2)
      expect(calls { plane.printf("%s\n", "gh") }).to include(ncplane_putegc_yx_nogvl: 1)
    end

    it "in the last column a character 2 columns wide wraps, one 1 column wide does not" do
      plane.move_cursor(rows - 1, cols - 1)
      expect(calls { plane.putstr("é") }).not_to include(:ncplane_putegc_yx_nogvl)
      plane.move_cursor(rows - 1, cols - 1)
      expect(calls { plane.putstr("界") }).to include(ncplane_putegc_yx_nogvl: 1)
    end

    it "putegc, putc and hline that wrap use their twin" do
      plane.putstr("a" * cols, y: rows - 1, x: 0) # the cursor stays at x == cols
      expect(calls { plane.putegc("z") }).to include(ncplane_putegc_yx_nogvl: 1)
      plane.putstr("a" * cols, y: rows - 1, x: 0)
      expect(calls { plane.putc(Notcurses::Cell.new(egc: "z")) }).to include(ncplane_putc_yx_nogvl: 1)
      expect(calls { plane.hline("z", 5, y: rows - 1, x: cols - 2) }).to include(ncplane_hline_interp_nogvl: 1)
      expect(calls { plane.hline("z", 2, y: rows - 1, x: 0) }).not_to include(:ncplane_hline_interp_nogvl)
    end

    it "puttext scrolls the stdplane with ncplane_scrollup_nogvl" do
      expect(calls { plane.puttext("aa\nbb", y: rows - 1) }).to include(ncplane_scrollup_nogvl: 1)
    end

    it "with another thread that computes, or that is inside the wrapper, the lines hold the GVL" do
      allow(Notcurses::Plane).to receive(:computing_elsewhere?).and_return(true)
      expect(calls { plane.putstr("ab\ncd") }.keys & twins).to be_empty
      expect(calls { plane.puttext("aa\nbb", y: rows - 1) }.keys & twins).to be_empty
      allow(Notcurses::Plane).to receive(:computing_elsewhere?).and_return(false)
      expect(calls { NcHelpers.with_other_thread_inside { plane.putstr("ab\ncd") } }.keys & twins).to be_empty
    end

    it "a scrolling child plane and the stdplane without scrolling do not use the twins" do
      child = plane.create_child(rows: 3, cols: 5)
      child.scrolling = true
      expect(calls { child.putstr("ab\ncd\nef\ngh") }.keys & twins).to be_empty
      plane.scrolling = false
      expect(calls { plane.putstr("ab", y: 0, x: 0) }.keys & twins).to be_empty
    ensure
      child&.close
    end
  end

  # The rule of ICH-611: another thread in the "run" state is computing; one
  # that sleeps, waits for an IO or is inside a C call without the GVL is not.
  describe "Plane.computing_elsewhere?" do
    it "is true with another thread that computes, false with a thread that sleeps" do
      sleeper = Thread.new { sleep } # rubocop:disable ThreadSafety/NewThread -- the observed thread
      Thread.pass until sleeper.status == "sleep"
      allow(Thread).to receive(:list).and_return([Thread.current, sleeper])
      expect(Notcurses::Plane.computing_elsewhere?).to be(false)
      busy = Thread.new { loop { Thread.pass } } # rubocop:disable ThreadSafety/NewThread -- the observed thread
      Thread.pass until busy.status == "run"
      allow(Thread).to receive(:list).and_return([Thread.current, sleeper, busy])
      expect(Notcurses::Plane.computing_elsewhere?).to be(true)
    ensure
      [sleeper, busy].compact.each(&:kill).each(&:join)
    end
  end

  # Review of PR #50: a user resize callback can wait for another thread, so it
  # never runs with the gate closed. One context per example: the flag does not
  # go back.
  context "with a user resize callback (veto)" do
    around do |example|
      NcHelpers.open_context do |ctx|
        @nc = ctx
        example.run
      end
    end

    it "the resize symbols do not turn the veto on: refresh still writes with the twin" do
      nc = @nc
      %i[maximize realign placewithin].each { |sym| nc.stdplane.create_child(rows: 2, cols: 4, resize: sym) }
      nc.stdplane.create_child(margins: [1, 1, 1, 1], resize: :marginalized)
      expect(nc.resize_veto.call).to be(false)
      expect(ffi).to receive(:notcurses_refresh_nogvl).and_call_original
      nc.refresh
    end

    it "a callable in create_child turns the veto on: refresh and scrollup hold the GVL, render does not" do
      nc = @nc
      plane = scrolling_stdplane(nc)
      child = plane.create_child(rows: 2, cols: 4, resize: ->(_p) { 0 })
      child.close
      expect(nc.resize_veto.call).to be(true) # also after the close of the plane
      expect(nc.raster_veto.call).to be(false) # no_winch_sighandler: true, the default
      %i[notcurses_refresh_nogvl ncplane_scrollup_nogvl ncplane_putegc_yx_nogvl].each { |name| expect(ffi).not_to receive(name) }
      expect(ffi).to receive(:ncpile_rasterize_nogvl).and_call_original
      allow(Notcurses::Plane).to receive(:computing_elsewhere?).and_return(false)
      nc.refresh
      plane.scrollup
      plane.putstr("ab\ncd") # ICH-611: also the lines that scroll
      nc.render
    ensure
      plane&.scrolling = false
    end

    it "a callable in set_resize_callback turns the veto on" do
      nc = @nc
      child = nc.stdplane.create_child(rows: 2, cols: 4)
      expect(nc.resize_veto.call).to be(false)
      child.set_resize_callback { |_p| 0 }
      expect(nc.resize_veto.call).to be(true)
    end
  end

  context "with release_gvl: false" do
    around do |example|
      NcHelpers.open_context(release_gvl: false) do |ctx|
        @nc = ctx
        example.run
      end
    end

    it "release_gvl? is false and no write uses the _nogvl twins" do
      nc = @nc
      expect(nc.release_gvl?).to be(false)
      twins = %i[ncpile_rasterize_nogvl notcurses_refresh_nogvl ncplane_scrollup_nogvl ncplane_scrollup_child_nogvl
        ncplane_putegc_yx_nogvl ncplane_putc_yx_nogvl ncplane_hline_interp_nogvl]
      twins.each { |name| expect(ffi).not_to receive(name) }
      expect(Notcurses::Guard).to receive(:exclusive).at_least(:once).with(false, veto: anything).and_call_original
      allow(Notcurses::Plane).to receive(:computing_elsewhere?).and_return(false)
      plane = scrolling_stdplane(nc)
      child = plane.create_child(rows: 2, cols: 4, y: plane.dims[0] - 1)
      nc.render
      nc.refresh
      plane.render_pile
      plane.scrollup
      plane.scrollup_child(child)
      # ICH-611: the lines that make the stdplane scroll
      rows, cols = plane.dims
      plane.putstr("ab\ncd")
      plane.putstr("a" * cols, y: rows - 1, x: 0)
      plane.putegc("z")
      plane.putstr("a" * cols, y: rows - 1, x: 0)
      plane.putc(Notcurses::Cell.new(egc: "z"))
      plane.hline("z", 5, y: rows - 1, x: cols - 2)
      plane.puttext("aa\nbb", y: rows - 1)
    end
  end
end
