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

  # ICH-611: su uno stdplane che scorre ogni a capo fa notcurses_render dentro
  # ncplane_put (notcurses.c:1978-1981). Solo la chiamata C dell'EGC che va a
  # capo usa la gemella, e solo se nessun altro thread Ruby calcola. Qui
  # Plane.computing_elsewhere? è uno stub: il processo di rspec può avere
  # thread di altre spec in stato "run". La regola ha le sue spec più sotto.
  context "righe che fanno scorrere lo stdplane (ICH-611)" do
    include_context "con un contesto notcurses"

    let(:plane) { nc.stdplane }
    let(:rows) { plane.dims[0] }
    let(:cols) { plane.dims[1] }
    let(:twins) { %i[ncplane_putegc_yx_nogvl ncplane_putc_yx_nogvl ncplane_hline_interp_nogvl ncplane_scrollup_nogvl] }

    before do
      allow(Notcurses::Plane).to receive(:computing_elsewhere?).and_return(false)
      plane.scrolling = true
      plane.move_cursor(rows - 1, 0)
    end

    # Chiamate durante il blocco alle gemelle e a ncplane_putegc_yx, per nome.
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

    it "putstr di due righe e mezza va a capo due volte: due chiamate senza GVL, gli altri EGC lo tengono" do
      text = "a" * ((cols * 2) + 7)
      got = calls { plane.putstr(text) }
      expect(got).to eq(ncplane_putegc_yx_nogvl: 2, ncplane_putegc_yx: text.size - 2)
    end

    it "putstr e printf: una chiamata senza GVL per ogni \"\\n\"" do
      expect(calls { plane.putstr("ab\ncd\nef") }).to include(ncplane_putegc_yx_nogvl: 2)
      expect(calls { plane.printf("%s\n", "gh") }).to include(ncplane_putegc_yx_nogvl: 1)
    end

    it "nell'ultima colonna va a capo un carattere largo 2, non uno largo 1" do
      plane.move_cursor(rows - 1, cols - 1)
      expect(calls { plane.putstr("é") }).not_to include(:ncplane_putegc_yx_nogvl)
      plane.move_cursor(rows - 1, cols - 1)
      expect(calls { plane.putstr("界") }).to include(ncplane_putegc_yx_nogvl: 1)
    end

    it "putegc, putc e hline che vanno a capo usano la loro gemella" do
      plane.putstr("a" * cols, y: rows - 1, x: 0) # il cursore resta a x == cols
      expect(calls { plane.putegc("z") }).to include(ncplane_putegc_yx_nogvl: 1)
      plane.putstr("a" * cols, y: rows - 1, x: 0)
      expect(calls { plane.putc(Notcurses::Cell.new(egc: "z")) }).to include(ncplane_putc_yx_nogvl: 1)
      expect(calls { plane.hline("z", 5, y: rows - 1, x: cols - 2) }).to include(ncplane_hline_interp_nogvl: 1)
      expect(calls { plane.hline("z", 2, y: rows - 1, x: 0) }).not_to include(:ncplane_hline_interp_nogvl)
    end

    it "puttext fa scorrere lo stdplane con ncplane_scrollup_nogvl" do
      expect(calls { plane.puttext("aa\nbb", y: rows - 1) }).to include(ncplane_scrollup_nogvl: 1)
    end

    it "con un altro thread che calcola, o dentro il wrapper, le righe tengono il GVL" do
      allow(Notcurses::Plane).to receive(:computing_elsewhere?).and_return(true)
      expect(calls { plane.putstr("ab\ncd") }.keys & twins).to be_empty
      expect(calls { plane.puttext("aa\nbb", y: rows - 1) }.keys & twins).to be_empty
      allow(Notcurses::Plane).to receive(:computing_elsewhere?).and_return(false)
      expect(calls { NcHelpers.with_other_thread_inside { plane.putstr("ab\ncd") } }.keys & twins).to be_empty
    end

    it "un piano figlio che scorre e lo stdplane senza scrolling non usano le gemelle" do
      child = plane.create_child(rows: 3, cols: 5)
      child.scrolling = true
      expect(calls { child.putstr("ab\ncd\nef\ngh") }.keys & twins).to be_empty
      plane.scrolling = false
      expect(calls { plane.putstr("ab", y: 0, x: 0) }.keys & twins).to be_empty
    ensure
      child&.close
    end
  end

  # La regola di ICH-611: un altro thread in stato "run" calcola; uno che
  # dorme, aspetta un IO o è dentro una chiamata C senza GVL no.
  describe "Plane.computing_elsewhere?" do
    it "è true con un altro thread che calcola, false con un thread che dorme" do
      sleeper = Thread.new { sleep } # rubocop:disable ThreadSafety/NewThread -- il thread osservato
      Thread.pass until sleeper.status == "sleep"
      allow(Thread).to receive(:list).and_return([Thread.current, sleeper])
      expect(Notcurses::Plane.computing_elsewhere?).to be(false)
      busy = Thread.new { loop { Thread.pass } } # rubocop:disable ThreadSafety/NewThread -- il thread osservato
      Thread.pass until busy.status == "run"
      allow(Thread).to receive(:list).and_return([Thread.current, sleeper, busy])
      expect(Notcurses::Plane.computing_elsewhere?).to be(true)
    ensure
      [sleeper, busy].compact.each(&:kill).each(&:join)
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
      %i[notcurses_refresh_nogvl ncplane_scrollup_nogvl ncplane_putegc_yx_nogvl].each { |name| expect(ffi).not_to receive(name) }
      expect(ffi).to receive(:ncpile_rasterize_nogvl).and_call_original
      allow(Notcurses::Plane).to receive(:computing_elsewhere?).and_return(false)
      nc.refresh
      plane.scrollup
      plane.putstr("ab\ncd") # ICH-611: anche le righe che scorrono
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
      # ICH-611: le righe che fanno scorrere lo stdplane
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
