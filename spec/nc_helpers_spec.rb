# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "tmpdir"
require_relative "support/nc_helpers"

# ICH-805: plane_snapshot legge le celle con l'EGC nell'egcpool dal framebuffer e non con Plane#at. Le spec di «piano
# invariato» si fidano di lei: deve vedere ogni differenza che vedeva con Plane#at.
RSpec.describe NcHelpers, ".plane_snapshot" do
  include_context "con un contesto notcurses"

  let(:long) { "a#{"\u{1D167}" * 20}" }
  let(:wide) { "漢#{"\u{1D167}" * 20}" }

  # Istantanea di un piano 2x6 nuovo, dopo il blocco.
  def snapshot_of
    nc.stdplane.create_child(rows: 2, cols: 6) do |p|
      yield p
      described_class.plane_snapshot(p)
    end
  end

  # Azzera la larghezza della cella (0, x) nel framebuffer, come farebbe un difetto del C o del wrapper.
  def clear_width(plane, x)
    cell = Notcurses::FFI::NcCell
    plane.send(:internals, plane.to_ptr)[:fb].put_uint8((x * cell.size) + cell.offset_of(:width), 0)
  end

  it "di una cella lunga dà EGC, stili, colori e larghezza di Plane#at", :aggregate_failures do
    nc.stdplane.create_child(rows: 1, cols: 6) do |p|
      p.styles = :italic
      p.channels = Notcurses::Channels.rgb(1, 2, 3, 4, 5, 6)
      p.putstr(long, y: 0, x: 0)
      p.putstr(wide, y: 0, x: 2)
      cells = described_class.plane_snapshot(p).first.first
      [[0, long], [2, wide]].each do |x, egc|
        cell = p.at(y: 0, x: x)
        expect(cell.egc).to eq(egc)
        expect(cells[x]).to eq([described_class.snapshot_egc(cell.egc), cell.styles, cell.channels.value, cell.width])
      end
      expect(cells[3]).to eq(cells[2]) # la metà destra dà il glifo, come Plane#at
    end
  end

  it "distingue due celle lunghe che cambiano in un solo dettaglio", :aggregate_failures do
    before = snapshot_of { |p| p.putstr(long, y: 0, x: 0) }
    expect(snapshot_of { |p| p.putstr(long, y: 0, x: 0) }).to eq(before)

    {
      "ultimo carattere" => ->(p) { p.putstr("#{long.chop}\u{1D168}", y: 0, x: 0) },
      "un carattere in meno" => ->(p) { p.putstr(long.chop, y: 0, x: 0) },
      "stile" => lambda do |p|
        p.styles = :bold
        p.putstr(long, y: 0, x: 0)
        p.styles = []
      end,
      "colore" => lambda do |p|
        p.channels = Notcurses::Channels.rgb(1, 2, 3, 4, 5, 6)
        p.putstr(long, y: 0, x: 0)
        p.channels = 0
      end,
      "colonna" => ->(p) { p.putstr(long, y: 0, x: 1) && p.move_cursor(0, 1) }
    }.each { |name, write| expect(snapshot_of(&write)).not_to eq(before), name }
  end

  it "vede la larghezza che il C tiene nella cella lunga" do
    skip "servono i campi privati di notcurses 3.0.18" unless Notcurses::Util.private_layouts?

    before = snapshot_of { |p| p.putstr(long, y: 0, x: 0) }
    after = snapshot_of do |p|
      p.putstr(long, y: 0, x: 0)
      clear_width(p, 0)
    end
    expect(after).not_to eq(before)
  end

  it "vede la metà destra persa di un glifo lungo" do
    skip "servono i campi privati di notcurses 3.0.18" unless Notcurses::Util.private_layouts?

    before = snapshot_of { |p| p.putstr(wide, y: 0, x: 0) }
    after = snapshot_of do |p|
      p.putstr(wide, y: 0, x: 0)
      clear_width(p, 1)
    end
    expect(after).not_to eq(before)
  end

  it "trova le righe di un piano che ha fatto scroll" do
    rows = nc.stdplane.create_child(rows: 2, cols: 6, vscroll: true) do |p|
      p.putstr("x\ny\n#{long}", y: 0, x: 0)
      described_class.plane_snapshot(p).first
    end
    expect(rows.map { |row| row.first.first }).to eq(["y", described_class.snapshot_egc(long)])
  end

  # Plane#at copia nell'egcpool l'EGC della cella che legge, anche dalla metà destra di un glifo largo.
  it "non tocca l'egcpool del piano, che la scrittura provata deve trovare com'era", :aggregate_failures do
    skip "servono i campi privati di notcurses 3.0.18" unless Notcurses::Util.private_layouts?

    {"stretto" => long, "largo" => wide, "da 5 byte" => "a\u{301}\u{302}"}.each do |name, egc|
      nc.stdplane.create_child(rows: 1, cols: 4) do |p|
        p.putstr(egc, y: 0, x: 0)
        pool = -> { p.send(:internals, p.to_ptr).then { |st| [st[:poolsize], st[:poolused], st[:poolwrite]] } }
        before = pool.call
        described_class.plane_snapshot(p)
        expect(pool.call).to eq(before), name
      end
    end
  end

  it "senza i campi privati legge le celle lunghe con Plane#at" do
    nc.stdplane.create_child(rows: 1, cols: 4) do |p|
      p.putstr(long, y: 0, x: 0)
      allow(p).to receive(:internals).and_return(nil)
      expect(p).to receive(:at).with(y: 0, x: 0).and_call_original
      expect(p).to receive(:at).exactly(3).times.and_call_original
      expect(described_class.plane_snapshot(p).first.first.first.first).to eq(described_class.snapshot_egc(long))
    end
  end
end

# ICH-833: le immagini vengono dal clone locale di notcurses o, dove manca (CI, worktree), dal pacchetto installato. Il
# ramo del clone non gira nella CI: lo provano queste cartelle finte.
RSpec.describe NcHelpers, ".image_path" do
  around do |example|
    Dir.mktmpdir("image_path.") do |dir|
      @clone, @package = %w[clone package].map { |name| File.join(dir, name).tap { |path| Dir.mkdir(path) } }
      example.run
    end
  end

  def image_path = described_class.image_path("a.png", dirs: [@clone, @package])

  it "preferisce la prima cartella, il clone" do
    [@clone, @package].each { |dir| File.write(File.join(dir, "a.png"), "") }
    expect(image_path).to eq(File.join(@clone, "a.png"))
  end

  it "passa al pacchetto se il clone c'è ma non ha quel file" do
    File.write(File.join(@clone, "b.png"), "")
    File.write(File.join(@package, "a.png"), "")
    expect(image_path).to eq(File.join(@package, "a.png"))
  end

  # Su Debian le immagini non stanno nel pacchetto della libreria: il rimedio nomina il pacchetto che le contiene.
  it "solleva un errore con il nome dell'immagine, le cartelle e i pacchetti se manca ovunque" do
    expect { image_path }.to raise_error(RuntimeError,
      /a\.png.*#{Regexp.escape(@clone)}.*#{Regexp.escape(@package)}: .*notcurses su Arch, notcurses-data su Debian/)
  end
end
