# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "tmpdir"
require_relative "support/nc_helpers"

# ICH-805: plane_snapshot reads the cells with the EGC in the egcpool from the framebuffer and not with Plane#at. The
# "plane unchanged" specs rely on it: it must see every difference that it saw with Plane#at.
RSpec.describe NcHelpers, ".plane_snapshot" do
  include_context "con un contesto notcurses"

  let(:long) { "a#{"\u{1D167}" * 20}" }
  let(:wide) { "漢#{"\u{1D167}" * 20}" }

  # Snapshot of a new 2x6 plane, after the block.
  def snapshot_of
    nc.stdplane.create_child(rows: 2, cols: 6) do |p|
      yield p
      described_class.plane_snapshot(p)
    end
  end

  # Zeroes the width of the cell (0, x) in the framebuffer, as a defect of the C code or of the wrapper would do.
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
      expect(cells[3]).to eq(cells[2]) # the right half gives the glyph, like Plane#at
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

  # Plane#at copies into the egcpool the EGC of the cell that it reads, also from the right half of a wide glyph.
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

# ICH-833: the images come from the local clone of notcurses or, where it is missing (CI, worktree), from the installed
# package. The branch of the clone does not run in the CI: these fake folders test it.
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

  # On Debian the images are not in the package of the library: the remedy names the package that contains them.
  it "solleva un errore con il nome dell'immagine, le cartelle e i pacchetti se manca ovunque" do
    expect { image_path }.to raise_error(RuntimeError,
      /a\.png.*#{Regexp.escape(@clone)}.*#{Regexp.escape(@package)}: .*notcurses su Arch, notcurses-data su Debian/)
  end
end
