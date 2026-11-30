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

  # Esegue il blocco mentre un altro thread è dentro un'operazione del wrapper.
  def with_other_thread_inside
    entered = Queue.new
    release = Queue.new
    thread = Thread.new do # rubocop:disable ThreadSafety/NewThread -- l'altro thread dentro il wrapper
      Notcurses::Guard.run do
        entered << true
        release.pop
      end
    end
    entered.pop
    yield
  ensure
    release << true
    thread&.join(5)
  end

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
      with_other_thread_inside { nc.render }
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
      with_other_thread_inside { nc.refresh }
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
      with_other_thread_inside { nc.stdplane.render_pile }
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
      with_other_thread_inside { plane.scrollup_child(child) }
    ensure
      child&.close
      plane&.scrolling = false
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
      expect(Notcurses::Guard).to receive(:exclusive).at_least(:once).with(false).and_call_original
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
