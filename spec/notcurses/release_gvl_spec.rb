# Generated from notcurses 3.0.17
# Source: notcurses/src/lib/render.c
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# ICH-609: quale funzione C scrive il frame. Con release_gvl: true (default) e
# nessun altro thread dentro il wrapper, la gemella _nogvl (blocking: true);
# altrimenti la funzione di prima, che tiene il GVL. La misura su un
# terminale lento è in spec/integration/gvl_spec.rb.
RSpec.describe "Rilascio del GVL nella scrittura del frame" do
  let(:ffi) { Notcurses::FFI }

  def scrolling_stdplane(nc)
    plane = nc.stdplane
    plane.scrolling = true
    plane
  end

  it "release_gvl accetta solo true o false" do
    expect { Notcurses::Context.new(release_gvl: 1) }.to raise_error(TypeError, /release_gvl/)
    expect(Notcurses.active_context).to be_nil
  end

  context "con release_gvl: true (default)" do
    include_context "con un contesto notcurses"

    it "release_gvl? è true" do
      expect(nc.release_gvl?).to be(true)
    end

    it "render scrive con ncpile_rasterize_nogvl" do
      expect(ffi).to receive(:ncpile_rasterize_nogvl).and_call_original
      expect(ffi).not_to receive(:ncpile_rasterize)
      expect(nc.render).to equal(nc)
    end

    it "render con un altro thread dentro il wrapper tiene il GVL" do
      expect(ffi).to receive(:ncpile_rasterize).and_call_original
      expect(ffi).not_to receive(:ncpile_rasterize_nogvl)
      NcHelpers.with_other_thread_inside { nc.render }
    end

    it "render non scrive il frame se ncpile_render fallisce" do
      allow(ffi).to receive(:ncpile_render).and_return(-1)
      expect(ffi).not_to receive(:ncpile_rasterize_nogvl)
      expect { nc.render }.to raise_error(Notcurses::RenderError, /notcurses_render/)
    end

    it "refresh scrive con notcurses_refresh_nogvl, o con notcurses_refresh se un altro thread è dentro" do
      expect(ffi).to receive(:notcurses_refresh_nogvl).once.and_call_original
      expect(ffi).to receive(:notcurses_refresh).once.and_call_original
      expect(nc.refresh).to eq(nc.stdplane.dims)
      NcHelpers.with_other_thread_inside { nc.refresh }
    end

    it "render_pile scrive con ncpile_rasterize_nogvl; con rasterize: false non scrive" do
      expect(ffi).to receive(:ncpile_rasterize_nogvl).once.and_call_original
      expect(ffi).not_to receive(:ncpile_rasterize)
      plane = nc.stdplane
      expect(plane.render_pile).to equal(plane)
      expect(plane.render_pile(rasterize: false)).to equal(plane)
    end

    it "render_pile con un altro thread dentro il wrapper tiene il GVL" do
      expect(ffi).to receive(:ncpile_rasterize).and_call_original
      expect(ffi).not_to receive(:ncpile_rasterize_nogvl)
      NcHelpers.with_other_thread_inside { nc.stdplane.render_pile }
    end

    it "scrollup sullo stdplane scrive con ncplane_scrollup_nogvl" do
      plane = scrolling_stdplane(nc)
      expect(ffi).to receive(:ncplane_scrollup_nogvl).and_call_original
      expect(ffi).not_to receive(:ncplane_scrollup)
      expect(plane.scrollup(lines: 2)).to equal(plane)
    ensure
      plane&.scrolling = false
    end

    it "scrollup su un piano che non è lo stdplane tiene il GVL (il C non fa il render)" do
      child = nc.stdplane.create_child(rows: 3, cols: 5)
      child.scrolling = true
      expect(ffi).to receive(:ncplane_scrollup).and_call_original
      expect(ffi).not_to receive(:ncplane_scrollup_nogvl)
      child.scrollup
    ensure
      child&.close
    end

    it "scrollup_child sullo stdplane scrive con ncplane_scrollup_child_nogvl" do
      plane = scrolling_stdplane(nc)
      child = plane.create_child(rows: 2, cols: 4, y: plane.dims[0] - 1)
      expect(ffi).to receive(:ncplane_scrollup_child_nogvl).and_call_original
      expect(ffi).not_to receive(:ncplane_scrollup_child)
      expect(plane.scrollup_child(child)).to equal(plane)
    ensure
      child&.close
      plane&.scrolling = false
    end

    it "scrollup_child con un altro thread dentro il wrapper tiene il GVL" do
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

  # Review della PR #50: un callback di resize dell'utente può aspettare un
  # altro thread, quindi non gira mai a porta chiusa. Un contesto per esempio:
  # il flag non torna indietro.
  context "con un callback di resize dell'utente (veto)" do
    around do |example|
      NcHelpers.open_context do |ctx|
        @nc = ctx
        example.run
      end
    end

    it "i simboli di resize non accendono il veto: refresh scrive ancora con la gemella" do
      nc = @nc
      %i[maximize realign placewithin].each { |sym| nc.stdplane.create_child(rows: 2, cols: 4, resize: sym) }
      nc.stdplane.create_child(margins: [1, 1, 1, 1], resize: :marginalized)
      expect(nc.resize_veto.call).to be(false)
      expect(ffi).to receive(:notcurses_refresh_nogvl).and_call_original
      nc.refresh
    end

    it "un callable in create_child accende il veto: refresh e scrollup tengono il GVL, render no" do
      nc = @nc
      plane = scrolling_stdplane(nc)
      child = plane.create_child(rows: 2, cols: 4, resize: ->(_p) { 0 })
      child.close
      expect(nc.resize_veto.call).to be(true) # anche dopo la chiusura del piano
      expect(nc.raster_veto.call).to be(false) # no_winch_sighandler: true, il default
      %i[notcurses_refresh_nogvl ncplane_scrollup_nogvl].each { |name| expect(ffi).not_to receive(name) }
      expect(ffi).to receive(:ncpile_rasterize_nogvl).and_call_original
      nc.refresh
      plane.scrollup
      nc.render
    ensure
      plane&.scrolling = false
    end

    it "un callable in set_resize_callback accende il veto" do
      nc = @nc
      child = nc.stdplane.create_child(rows: 2, cols: 4)
      expect(nc.resize_veto.call).to be(false)
      child.set_resize_callback { |_p| 0 }
      expect(nc.resize_veto.call).to be(true)
    end
  end

  context "con release_gvl: false" do
    around do |example|
      NcHelpers.open_context(release_gvl: false) do |ctx|
        @nc = ctx
        example.run
      end
    end

    it "release_gvl? è false e nessuna scrittura usa le gemelle _nogvl" do
      nc = @nc
      expect(nc.release_gvl?).to be(false)
      twins = %i[ncpile_rasterize_nogvl notcurses_refresh_nogvl ncplane_scrollup_nogvl ncplane_scrollup_child_nogvl]
      twins.each { |name| expect(ffi).not_to receive(name) }
      expect(Notcurses::Guard).to receive(:exclusive).at_least(:once).with(false, veto: anything).and_call_original
      plane = scrolling_stdplane(nc)
      child = plane.create_child(rows: 2, cols: 4, y: plane.dims[0] - 1)
      nc.render
      nc.refresh
      plane.render_pile
      plane.scrollup
      plane.scrollup_child(child)
    end
  end
end
