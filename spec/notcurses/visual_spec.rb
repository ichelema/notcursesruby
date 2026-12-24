# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "open3"
require "pathname"
require_relative "../support/nc_helpers"

# Fixtures in spec/fixtures/visual/, created with ffmpeg n9.0.2 (not needed to run the specs):
#   rgbw.png: 2x4 opaque pixels, rows red, green, blue, white
#     ruby -e 'print [[255,0,0,255],[0,255,0,255],[0,0,255,255],[255,255,255,255]]
#       .flat_map { |c| c * 2 }.pack("C*")' > rgbw.rgba
#     ffmpeg -f rawvideo -pixel_format rgba -video_size 2x4 -i rgbw.rgba -frames:v 1 rgbw.png
#   frames.mkv: 8x8 pixels, 4 frames at 10 fps (red, green, blue, white), lossless FFV1
#     ruby -e 'print [[255,0,0,255],[0,255,0,255],[0,0,255,255],[255,255,255,255]]
#       .map { |c| (c * 64).pack("C*") }.join' > frames.rgba
#     ffmpeg -f rawvideo -pixel_format rgba -video_size 8x8 -framerate 10 -i frames.rgba -c:v ffv1 frames.mkv
#   raw_rgba.nut: the same 8x8 pixels and 4 frames in rawvideo rgba (ffmpeg decodes without a copy into RGBA, ICH-763)
#     ruby -e 'print [[255,0,0,255],[0,255,0,255],[0,0,255,255],[255,255,255,255]]
#       .map { |c| (c * 64).pack("C*") }.join' > frames.rgba
#     ffmpeg -f rawvideo -pixel_format rgba -video_size 8x8 -framerate 10 -i frames.rgba \
#       -c:v rawvideo -f nut raw_rgba.nut
RSpec.describe Notcurses::Visual do
  # 4 rows x 2 columns RGBA: red, green, blue, white
  rgbw = [[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255], [255, 255, 255, 255]].flat_map { |c| c * 2 }.pack("C*")
  fixtures = File.expand_path("../fixtures/visual", __dir__)

  let(:ffi) { Notcurses::FFI }
  let(:rgbw) { rgbw }
  let(:png) { File.join(fixtures, "rgbw.png") }
  let(:mkv) { File.join(fixtures, "frames.mkv") }
  let(:raw) { File.join(fixtures, "raw_rgba.nut") }

  # [foreground, background, alpha of the background] of the cell (y, x), read
  # with the C functions.
  def cell(plane, y, x)
    c = Notcurses::FFI::NcCell.new
    Notcurses::FFI.ncplane_at_yx_cell(plane.to_ptr, y, x, c)
    ch = c[:channels]
    Notcurses::FFI.nccell_release(plane.to_ptr, c)
    [(ch >> 32) & 0xffffff, ch & 0xffffff, Notcurses::FFI.ncchannels_bg_alpha(ch)]
  end

  def rgba(*pixels) = pixels.flatten.pack("C*")

  context "senza un contesto attivo" do
    it "i costruttori sollevano ClosedError (in 3.0.18 il visual andrebbe in crash alla distruzione)" do
      expect(Notcurses.active_context).to be_nil
      expect { described_class.from_rgba(rgbw, rows: 4, cols: 2) }.to raise_error(Notcurses::ClosedError, /Context/)
      expect { described_class.from_file(png) }.to raise_error(Notcurses::ClosedError)
      expect { described_class.from_sixel("#0~", rows: 6, cols: 1) }.to raise_error(Notcurses::ClosedError)
      expect { described_class.media_default_blitter }.to raise_error(Notcurses::ClosedError)
    end

    # ICH-736: blit_rgb_packed checked the context before the arguments; now it does the same as the other blit_*.
    it "blit_rgb_packed su un piano del contesto chiuso valida gli argomenti, poi solleva ClosedError" do
      plane = NcHelpers.open_context { |ctx| ctx.stdplane.create_child(rows: 1, cols: 1) }
      args = {plane: plane, rows: 1, cols: 1, blitter: :ascii}
      expect { described_class.blit_rgb_packed("\1\2\3", alpha: 300, **args) }.to raise_error(ArgumentError, /alpha/)
      expect { described_class.blit_rgb_packed("\1\2", **args) }.to raise_error(ArgumentError, /byte/)
      expect { described_class.blit_rgb_packed("\1\2\3", **args) }.to raise_error(Notcurses::ClosedError, /Plane/)
    end

    # ICH-757: create_plane no longer reads the size of the context before build_options, which with margins: passes the
    # computation to the C code; the read of the pointer of the context stays before the options
    it "create_plane senza parent: su un contesto chiuso dà ClosedError prima degli errori sulle opzioni" do
      visual = NcHelpers.open_context { described_class.from_rgba(rgbw, rows: 4, cols: 2) }
      expect { visual.create_plane(margins: [1, 2, 3]) }.to raise_error(Notcurses::ClosedError, /Context/)
      expect { visual.create_plane(rows: 0, cols: 1) }.to raise_error(Notcurses::ClosedError, /Context/)
      expect { visual.create_plane(rows: 1, cols: 1, name: 3) }.to raise_error(Notcurses::ClosedError, /Context/)
    end
  end

  context "con un contesto" do
    include_context "con un contesto notcurses"

    let(:visual) { described_class.from_rgba(rgbw, rows: 4, cols: 2) }

    after { visual.close }

    # The addresses of the ncvisual* that Notcurses::FFI.create returns, in the order of the calls.
    def spy_created(create)
      [].tap do |created|
        allow(ffi).to receive(create).and_wrap_original { |m, *args| m.call(*args).tap { |ptr| created << ptr.address } }
      end
    end

    # The addresses passed to ncvisual_destroy; NULL is 0, and there the C function does nothing (visual.c:1231-1232).
    def spy_destroyed
      [].tap do |destroyed|
        allow(ffi).to receive(:ncvisual_destroy).and_wrap_original do |m, ptr|
          destroyed << ptr.address
          m.call(ptr)
        end
      end
    end

    describe ".from_rgba" do
      it "copia i pixel R, G, B, A" do
        data = rgbw.dup
        v = described_class.from_rgba(data, rows: 4, cols: 2)
        data.replace("\0" * data.bytesize)
        expect(v.dims).to eq([4, 2])
        expect(v.at(0, 0)).to eq(Notcurses::Pixel.rgb(255, 0, 0))
        expect(v.at(3, 1)).to eq(Notcurses::Pixel.rgb(255, 255, 255))
        expect(v.context).to equal(nc)
        v.close
      end

      it "accetta righe con padding (rowstride)" do
        data = rgba([1, 2, 3, 4], [9, 9, 9, 9], [5, 6, 7, 8], [9, 9, 9, 9])
        described_class.from_rgba(data, rows: 2, cols: 1, rowstride: 8) do |v|
          expect(v.dims).to eq([2, 1])
          expect(v.at(1, 0).to_a).to eq([5, 6, 7, 8])
        end
      end

      it "con un blocco restituisce il valore del blocco e chiude il visual" do
        kept = nil
        result = described_class.from_rgba(rgbw, rows: 4, cols: 2) { |v| (kept = v).dims }
        expect(result).to eq([4, 2])
        expect(kept).to be_closed
      end

      it "rifiuta rowstride che il C accetterebbe lasciando memoria non inizializzata" do
        expect { described_class.from_rgba(rgbw, rows: 2, cols: 2, rowstride: 4) }.to raise_error(ArgumentError)
        expect { described_class.from_rgba(rgbw, rows: 2, cols: 1, rowstride: 6) }.to raise_error(ArgumentError, /multiplo/)
      end

      it "valida dati e dimensioni" do
        expect { described_class.from_rgba(rgbw, rows: 5, cols: 2) }.to raise_error(ArgumentError, /byte/)
        expect { described_class.from_rgba(rgbw, rows: 0, cols: 2) }.to raise_error(ArgumentError)
        expect { described_class.from_rgba(rgbw, rows: 4, cols: 2.0) }.to raise_error(TypeError)
        expect { described_class.from_rgba([1, 2], rows: 1, cols: 1) }.to raise_error(TypeError)
        expect { described_class.from_rgba(rgbw, rows: 40_000, cols: 40_000) }.to raise_error(ArgumentError, /troppi/)
      end
    end

    describe ".from_bgra" do
      it "converte B, G, R, A in RGBA" do
        described_class.from_bgra(rgba([1, 2, 3, 4]), rows: 1, cols: 1) do |v|
          expect(v.at(0, 0).to_a).to eq([3, 2, 1, 4])
        end
      end

      it "valida rowstride" do
        expect { described_class.from_bgra(rgbw, rows: 1, cols: 2, rowstride: 7) }.to raise_error(ArgumentError)
      end
    end

    describe ".from_rgb_packed" do
      it "legge 3 byte per pixel con l'alpha data" do
        described_class.from_rgb_packed(rgba([1, 2, 3], [4, 5, 6]), rows: 1, cols: 2, alpha: 128) do |v|
          expect(v.at(0, 0).to_a).to eq([1, 2, 3, 128])
          expect(v.at(0, 1).to_a).to eq([4, 5, 6, 128])
        end
      end

      it "valida alpha e rowstride" do
        expect { described_class.from_rgb_packed("\0" * 6, rows: 1, cols: 2, alpha: 300) }.to raise_error(ArgumentError)
        expect { described_class.from_rgb_packed("\0" * 8, rows: 1, cols: 2, rowstride: 8) }.to raise_error(ArgumentError, /multiplo di 3/)
      end
    end

    describe ".from_rgb_loose" do
      it "sostituisce il quarto byte con alpha" do
        described_class.from_rgb_loose(rgba([1, 2, 3, 0xee]), rows: 1, cols: 1, alpha: 7) do |v|
          expect(v.at(0, 0).to_a).to eq([1, 2, 3, 7])
        end
      end

      it "accetta un rowstride grande (in C copierebbe oltre il buffer)" do
        data = "\x41".b * 8192
        described_class.from_rgb_loose(data, rows: 2, cols: 1, rowstride: 4096) do |v|
          expect(v.dims).to eq([2, 1])
          expect(v.at(1, 0).to_a).to eq([0x41, 0x41, 0x41, 255])
        end
      end

      it "valida alpha" do
        expect { described_class.from_rgb_loose(rgbw, rows: 4, cols: 2, alpha: -1) }.to raise_error(ArgumentError)
      end
    end

    describe ".from_palidx" do
      let(:palette) { [Notcurses::Channel.default, Notcurses::Channel.rgb(1, 2, 3)] }

      # Before (3.0.18 bug, the C code ignored the palette): a default entry became the synthetic color [i, 220 - i / 2,
      # i, 255 - i] and any other entry a transparent pixel (0).
      # (the fourth entry is a default made transparent: for the C code it is no longer a default, but transparent
      # black)
      it "i pixel hanno i colori della palette: RGB, trasparente, default = bianco" do
        colors = [Notcurses::Channel.rgb(10, 20, 30), Notcurses::Channel.rgb(40, 50, 60).with_alpha(:transparent),
          Notcurses::Channel.default, Notcurses::Channel.default.with_alpha(:transparent),
          Notcurses::Channel.rgb(200, 100, 50).with_alpha(:blend)]
        described_class.from_palidx([0, 1, 2, 3, 4, 2].pack("C*"), rows: 2, cols: 3, palette: colors) do |v|
          expect(v.dims).to eq([2, 3])
          expect((0..1).map { |y| (0..2).map { |x| v.at(y, x).to_a } }).to eq(
            [[[10, 20, 30, 255], [40, 50, 60, 0], [255, 255, 255, 255]],
              [[0, 0, 0, 0], [200, 100, 50, 255], [255, 255, 255, 255]]]
          )
        end
      end

      it "legge solo il primo byte di ogni pixel con pstride > 1 e salta il resto della riga con rowstride" do
        described_class.from_palidx("\x01\x00\x00\x07".b, rows: 1, cols: 2, palette: palette, pstride: 2) do |v|
          expect(v.at(0, 0).to_a).to eq([1, 2, 3, 255])
          expect(v.at(0, 1).to_a).to eq([255, 255, 255, 255])
        end
        described_class.from_palidx("\x01\x00\x09\x09\x00\x01\x09\x09".b, rows: 2, cols: 2, palette: palette,
          rowstride: 4) do |v|
          expect(v.at(0, 0).to_a).to eq([1, 2, 3, 255])
          expect(v.at(0, 1).to_a).to eq([255, 255, 255, 255])
          expect(v.at(1, 0).to_a).to eq([255, 255, 255, 255])
          expect(v.at(1, 1).to_a).to eq([1, 2, 3, 255])
        end
      end

      it "un indice fuori dalla palette solleva VisualError" do
        expect { described_class.from_palidx("\x05".b, rows: 1, cols: 1, palette: palette) }
          .to raise_error(Notcurses::VisualError, /indice 5/)
        expect { described_class.from_palidx("\x00\x02".b, rows: 1, cols: 2, palette: palette) }
          .to raise_error(Notcurses::VisualError, /indice 2/)
      end

      it "valida la palette" do
        expect { described_class.from_palidx("\x00".b, rows: 1, cols: 1, palette: []) }.to raise_error(ArgumentError)
        expect do
          described_class.from_palidx("\x00".b, rows: 1, cols: 1, palette: [Notcurses::Channel.default] * 257)
        end.to raise_error(ArgumentError)
        expect { described_class.from_palidx("\x00".b, rows: 1, cols: 1, palette: [0]) }.to raise_error(TypeError)
        expect { described_class.from_palidx("\x00".b, rows: 1, cols: 1, palette: 0) }.to raise_error(TypeError)
        expect { described_class.from_palidx("\x00".b, rows: 1, cols: 1, palette: palette, pstride: 0) }.to raise_error(ArgumentError)
        # rows of cols * pstride bytes: beyond a C int in the computation of the addresses
        expect do
          described_class.from_palidx("\x00".b, rows: 1000, cols: 1000, palette: palette, pstride: 5000)
        end.to raise_error(ArgumentError, /troppi/)
      end

      # ICH-551: an entry with a palette index has no RGB color (before: index 5 became the blue of the pixel, [0, 0, 5,
      # 255]).
      it "una voce con un indice di palette solleva ArgumentError" do
        index = Notcurses::Channel.palindex(5)
        expect { described_class.from_palidx("\x00".b, rows: 1, cols: 1, palette: [index]) }
          .to raise_error(ArgumentError, /palette\[0\]/)
        expect do
          described_class.from_palidx("\x00".b, rows: 1, cols: 1, palette: [Notcurses::Channel.rgb(1, 2, 3), index])
        end.to raise_error(ArgumentError, /palette\[1\]/)
      end
    end

    describe ".from_plane" do
      it "converte le celle del piano in pixel" do
        nc.stdplane.create_child(rows: 2, cols: 3) do |plane|
          ffi.ncplane_set_bg_rgb(plane.to_ptr, 0x102030)
          2.times { |y| ffi.ncplane_putstr_yx(plane.to_ptr, y, 0, "   ") }
          described_class.from_plane(plane, blitter: :ascii) do |v|
            expect(v.dims).to eq([2, 3])
            expect(v.at(1, 2).to_a).to eq([0x10, 0x20, 0x30, 255])
          end
          described_class.from_plane(plane, blitter: :half, y: 1, x: 1, cols: 1) do |v|
            expect(v.dims).to eq([2, 1])
          end
        end
      end

      it "legge la regione con y:, x:, rows: e cols:, come Plane#as_rgba" do
        nc.stdplane.create_child(rows: 2, cols: 3) do |plane|
          ffi.ncplane_set_bg_rgb(plane.to_ptr, 0x102030)
          2.times { |y| ffi.ncplane_putstr_yx(plane.to_ptr, y, 0, "   ") }
          plane.move_cursor(1, 2)
          # without arguments the whole plane, also with the cursor elsewhere
          described_class.from_plane(plane, blitter: :ascii) { |v| expect(v.dims).to eq([2, 3]) }
          described_class.from_plane(plane, blitter: :ascii, x: 1, rows: 1) { |v| expect(v.dims).to eq([1, 2]) }
          # nil = cursor for y: and x:, up to the edge for rows: and cols:
          described_class.from_plane(plane, blitter: :ascii, y: nil, x: nil) { |v| expect(v.dims).to eq([1, 1]) }
          described_class.from_plane(plane, blitter: :ascii, y: 0, x: nil, rows: nil) { |v| expect(v.dims).to eq([2, 1]) }
          # -1 and 0, the special values of the C code, are rejected
          expect { described_class.from_plane(plane, blitter: :ascii, y: -1) }.to raise_error(ArgumentError)
          expect { described_class.from_plane(plane, blitter: :ascii, x: -1) }.to raise_error(ArgumentError)
          expect { described_class.from_plane(plane, blitter: :ascii, rows: 0) }.to raise_error(ArgumentError)
          expect { described_class.from_plane(plane, blitter: :ascii, cols: 0) }.to raise_error(ArgumentError)
          expect { described_class.from_plane(plane, blitter: :ascii, begy: 0) }.to raise_error(ArgumentError)
          expect { described_class.from_plane(plane, blitter: :ascii, rows: 3) }.to raise_error(Notcurses::VisualError)
        end
      end

      it "solleva VisualError se il C rifiuta il piano o il blitter" do
        nc.stdplane.create_child(rows: 1, cols: 2) do |plane|
          expect { described_class.from_plane(plane, blitter: :ascii) }.to raise_error(Notcurses::VisualError)
          ffi.ncplane_putstr_yx(plane.to_ptr, 0, 0, "ab")
          expect { described_class.from_plane(plane, blitter: :ascii) }.to raise_error(Notcurses::VisualError)
          expect { described_class.from_plane(plane, blitter: :default) }.to raise_error(Notcurses::VisualError)
        end
      end

      it "valida gli argomenti" do
        expect { described_class.from_plane(:plane, blitter: :ascii) }.to raise_error(TypeError)
        expect { described_class.from_plane(nc.stdplane, blitter: :nessuno) }.to raise_error(ArgumentError)
        expect { described_class.from_plane(nc.stdplane, blitter: :ascii, rows: -1) }.to raise_error(ArgumentError)
        expect { described_class.from_plane(nc.stdplane, blitter: :ascii, y: 0.5) }.to raise_error(TypeError)
      end
    end

    describe ".from_sixel" do
      let(:red_band) { "\ePq#0;2;100;0;0#0~~-\e\\" }

      it "decodifica una sequenza valida" do
        described_class.from_sixel(red_band, rows: 6, cols: 2) do |v|
          expect(v.dims).to eq([6, 2])
          expect(v.at(5, 1)).to eq(Notcurses::Pixel.rgb(255, 0, 0))
        end
      end

      it "con rows non multiplo di 6 decodifica la banda intera e ritaglia" do
        described_class.from_sixel(red_band, rows: 4, cols: 2) do |v|
          expect(v.dims).to eq([4, 2])
          expect(v.at(3, 0)).to eq(Notcurses::Pixel.rgb(255, 0, 0))
        end
      end

      it "rifiuta prima del C le sequenze che il decoder di 3.0.18 leggerebbe o scriverebbe fuori dai buffer" do
        ["\ePq#70000;2;100;0;0#0~\e\\", "\ePq#0;2;100;0;0#65535~\e\\", "\ePq#0~!\e\\", "\ePq#0;2;100;", "abc"].each do |seq|
          expect { described_class.from_sixel(seq, rows: 6, cols: 2) }.to raise_error(ArgumentError), seq.inspect
        end
      end

      it "rifiuta anche la sintassi che il wrapper non accetta (colori HLS, caratteri estranei)" do
        ["\ePq#0;1;100;0;0#0~\e\\", "\ePq#0~\n~\e\\"].each do |seq|
          expect { described_class.from_sixel(seq, rows: 6, cols: 2) }.to raise_error(ArgumentError), seq.inspect
        end
      end

      it "solleva VisualError se il decoder rifiuta i dati" do
        expect { described_class.from_sixel("\ePq#0!5~\e\\", rows: 6, cols: 2) }.to raise_error(Notcurses::VisualError)
        expect { described_class.from_sixel("\ePq#0~-~\e\\", rows: 6, cols: 2) }.to raise_error(Notcurses::VisualError)
      end

      it "valida le dimensioni" do
        expect { described_class.from_sixel(red_band, rows: 0, cols: 2) }.to raise_error(ArgumentError)
        expect { described_class.from_sixel(:sixel, rows: 6, cols: 2) }.to raise_error(TypeError)
      end
    end

    describe ".from_file e .open" do
      # ICH-474: an asynchronous exception on the return of ncvisual_from_file arrived before the wrapper encapsulated
      # the pointer: the visual stayed allocated, with the file open.
      it "un Thread#raise al ritorno di ncvisual_from_file distrugge il visual creato dal C" do
        destroyed = []
        allow(ffi).to receive(:ncvisual_destroy).and_wrap_original do |m, ptr|
          destroyed << ptr.address
          m.call(ptr)
        end
        result, created = NcHelpers.raise_at_c_return(:ncvisual_from_file) { described_class.from_file(png) { :blocco } }
        expect([result, destroyed]).to eq(["interrotto", created])
        expect(created.first).not_to eq(0)
      end

      it "carica un'immagine e ne decodifica il primo frame" do
        v = described_class.from_file(png)
        expect(v.dims).to eq([4, 2])
        expect(v.at(2, 1)).to eq(Notcurses::Pixel.rgb(0, 0, 255))
        v.close
      end

      it ".open con un blocco chiude il visual e accetta un Pathname" do
        kept = nil
        expect(described_class.open(Pathname.new(png)) { |v| (kept = v).at(1, 0).to_a }).to eq([0, 255, 0, 255])
        expect(kept).to be_closed
      end

      it "solleva VisualError per file inesistenti o non multimediali" do
        expect { described_class.from_file("/nonexistent.png") }.to raise_error(Notcurses::VisualError, /nonexistent/)
        expect { described_class.from_file(__FILE__) }.to raise_error(Notcurses::VisualError)
      end

      it "valida il percorso" do
        expect { described_class.from_file(42) }.to raise_error(TypeError)
        expect { described_class.open("") }.to raise_error(ArgumentError)
      end
    end

    describe ".media_default_blitter" do
      it "restituisce il blitter di default come simbolo" do
        expect(Notcurses::Util::BLITTERS.keys).to include(described_class.media_default_blitter)
        expect(described_class.media_default_blitter(scale: :stretch)).to be_a(Symbol)
        expect { described_class.media_default_blitter(scale: :enorme) }.to raise_error(ArgumentError)
      end
    end

    describe "#close" do
      # The calls of the instance methods that use the pointer of the visual v.
      def pointer_calls(v, plane)
        [-> { v.dims }, -> { v.geometry }, -> { v.decode }, -> { v.decode_loop }, -> { v.rotate(1.0) },
          -> { v.resize(2, 2) }, -> { v.resize_noninterpolative(2, 2) }, -> { v.polyfill(0, 0, 0) },
          -> { v.at(0, 0) }, -> { v.set(0, 0, 0) }, -> { v.blit(plane: plane) },
          -> { v.create_plane(rows: 1, cols: 1) }, -> { v.subtitle_plane(plane) }, -> { v.stream }]
      end

      it "è idempotente, ha l'alias destroy e rende il visual inutilizzabile" do
        v = described_class.from_rgba(rgbw, rows: 4, cols: 2)
        expect(v.close).to be_nil
        expect(v.destroy).to be_nil
        expect(v).to be_closed
        expect(v.inspect).to include("chiuso")
        [-> { v.to_ptr }, *pointer_calls(v, nc.stdplane)].each do |call|
          expect(&call).to raise_error(Notcurses::ClosedError)
        end
      end

      # Review of ICH-668 (finding 1): the exit of decode, decode_loop and stream on a visual that is already destroyed
      # does not queue another close in Guard, even inside a wrapper operation. Since ICH-682 every method occupies the
      # visual with visual_guard.
      it "ogni metodo su un visual già distrutto non lo mette in coda a Guard" do
        v = described_class.from_rgba(rgbw, rows: 4, cols: 2)
        v.close
        expect(Notcurses::Guard).not_to receive(:defer)
        Notcurses::Guard.run do
          pointer_calls(v, nc.stdplane).each { |call| expect(&call).to raise_error(Notcurses::ClosedError) }
        end
      end

      # ICH-682: every method that uses the pointer occupies the visual only once, also when it reads the size (point!,
      # rotate and with_region do not go through the public dims).
      it "ogni metodo che usa il puntatore occupa il visual una volta sola per chiamata" do
        pins = 0
        allow(visual).to receive(:visual_guard).and_wrap_original do |original, **kwargs, &block|
          pins += 1
          original.call(**kwargs, &block)
        end
        plane = nc.stdplane
        {
          dims: -> { visual.dims }, geometry: -> { visual.geometry }, at: -> { visual.at(0, 0) },
          set: -> { visual.set(0, 0, 0xff0000ff) }, polyfill: -> { visual.polyfill(0, 0, 0xff0000ff) },
          resize: -> { visual.resize(4, 2) }, resize_noninterpolative: -> { visual.resize_noninterpolative(4, 2) },
          rotate: -> { visual.rotate(0.0) }, blit: -> { visual.blit(plane: plane) },
          create_plane: -> { visual.create_plane(rows: 1, cols: 1).close },
          subtitle_plane: -> { visual.subtitle_plane(plane) }
        }.each do |name, call|
          pins = 0
          call.call
          expect(pins).to eq(1), "#{name}: #{pins} pin"
        end
      end
    end

    describe "#dims e #geometry" do
      it "dims restituisce [righe, colonne] in pixel" do
        expect(visual.dims).to eq([4, 2])
      end

      it "geometry descrive il blit senza disegnare" do
        g = visual.geometry(blitter: :ascii)
        expect(g).to be_a(described_class::Geometry)
        expect(g).to be_frozen
        expect(g.to_h).to include(pixy: 4, pixx: 2, rpixy: 4, rpixx: 2, rcelly: 4, rcellx: 2, scaley: 1, scalex: 1,
          begy: 0, begx: 0, leny: 4, lenx: 2, blitter: :ascii)
        expect(visual.geometry(blitter: :half).rcelly).to eq(2)
        expect(visual.geometry.blitter).to eq(described_class.media_default_blitter)
        expect(visual.geometry(blitter: :ascii)).to eq(g)
        expect(visual.geometry(blitter: :ascii).hash).to eq(g.hash)
        expect(g.inspect).to include("4x2")
      end

      it "con una regione usa la regione e conserva le dimensioni del visual" do
        g = visual.geometry(blitter: :ascii, begy: 1, begx: 1, leny: 2)
        expect(g.to_h).to include(pixy: 4, pixx: 2, begy: 1, begx: 1, leny: 2, lenx: 1, rcelly: 2, rcellx: 1)
      end

      it "solleva gli errori del C e valida le opzioni" do
        expect { visual.geometry(blitter: :pixel, no_degrade: true) }.to raise_error(Notcurses::VisualError)
        expect { visual.geometry(child: true) }.to raise_error(ArgumentError, /child/)
        expect { visual.geometry(begy: 4) }.to raise_error(ArgumentError, /fuori/)
        expect { visual.geometry(colore: 1) }.to raise_error(ArgumentError)
      end

      it "Geometry richiede una struct ncvgeom" do
        expect { described_class::Geometry.new({}) }.to raise_error(TypeError)
      end
    end

    describe "#decode e #decode_loop" do
      it "un'immagine ha un solo frame: decode restituisce false (1 dal C, non un errore)" do
        described_class.open(png) do |v|
          expect(v.decode).to be(false)
          expect(v.decode_loop).to be(false)
          expect(v.at(0, 0)).to eq(Notcurses::Pixel.rgb(255, 0, 0))
        end
      end

      it "un video avanza di un frame, decode_loop riparte dall'inizio" do
        described_class.open(mkv) do |v|
          expect(v.decode).to be(true)
          expect(v.at(0, 0)).to eq(Notcurses::Pixel.rgb(0, 255, 0))
          expect([v.decode_loop, v.decode_loop, v.decode_loop]).to eq([true, true, false])
          expect(v.at(0, 0)).to eq(Notcurses::Pixel.rgb(255, 0, 0))
        end
      end

      it "un visual che non viene da un file solleva VisualError" do
        expect { visual.decode }.to raise_error(Notcurses::VisualError)
        expect { visual.decode_loop }.to raise_error(Notcurses::VisualError)
        # ICH-748: the C code does not touch the frame (ffmpeg.c:310), and the blit after it does not copy it
        allow(ffi).to receive(:ncvisual_resize_noninterpolative).and_call_original
        visual.blit(plane: nc.stdplane, child: true, blitter: :ascii).close
        expect(ffi).not_to have_received(:ncvisual_resize_noninterpolative)
      end
    end

    # ICH-763: with rawvideo rgba the decoder fills the ffmpeg frame and the visual uses it without a copy (owndata
    # false): at the end of the media the C code frees that buffer. The fix copies the pixels with
    # ncvisual_resize_noninterpolative (owndata true) before every C call that decodes, and in stream_function after
    # every block that continues.
    describe "pixel del decoder (ICH-763)" do
      # Records :copia, :decode and :decode_loop in the order of the C calls.
      def record_pixel_events
        events = []
        allow(ffi).to receive(:ncvisual_resize_noninterpolative).and_wrap_original do |m, *args|
          events << :copia
          m.call(*args)
        end
        allow(ffi).to receive(:ncvisual_decode).and_wrap_original do |m, *args|
          events << :decode
          m.call(*args)
        end
        allow(ffi).to receive(:ncvisual_decode_loop).and_wrap_original do |m, *args|
          events << :decode_loop
          m.call(*args)
        end
        events
      end

      it "decode su rawvideo rgba copia i pixel prima di ogni ncvisual_decode, compreso quello di fine media" do
        events = record_pixel_events
        described_class.open(raw) do |v|
          expect([v.decode, v.decode, v.decode, v.decode]).to eq([true, true, true, false])
          expect(events).to eq([:copia, :decode] * 4)
          expect(v.at(0, 0)).to eq(Notcurses::Pixel.rgb(255, 255, 255))
          expect(v.at(7, 7)).to eq(Notcurses::Pixel.rgb(255, 255, 255))
        end
      end

      it "decode su frames.mkv (owndata vero) non copia i pixel" do
        events = record_pixel_events
        described_class.open(mkv) do |v|
          expect([v.decode, v.decode, v.decode, v.decode]).to eq([true, true, true, false])
          expect(events).to eq([:decode] * 4)
        end
      end

      it "decode_loop su rawvideo rgba copia i pixel prima di ogni ncvisual_decode_loop" do
        events = record_pixel_events
        described_class.open(raw) do |v|
          expect([v.decode_loop, v.decode_loop, v.decode_loop, v.decode_loop]).to eq([true, true, true, false])
          expect(events).to eq([:copia, :decode_loop] * 4)
          expect(v.at(0, 0)).to eq(Notcurses::Pixel.rgb(255, 0, 0))
        end
      end

      it "stream fermato dal blocco al primo frame non copia i pixel" do
        events = record_pixel_events
        nc.stdplane.create_child(rows: 8, cols: 8) do |plane|
          described_class.open(raw) do |v|
            calls = 0
            done = v.stream(plane: plane, blitter: :ascii) do
              calls += 1
              :stop
            end
            expect(done).to be(false)
            expect(calls).to eq(1)
            expect(events).to be_empty
          end
        end
      end

      # A visual just opened with from_file does not have the mark of ICH-748: refresh_frame! before the stream does not
      # copy. There are 4 frames (red, green, blue, white) and each of the 4 blocks continues.
      it "stream fino alla fine copia i pixel dopo ogni blocco che continua" do
        events = record_pixel_events
        nc.stdplane.create_child(rows: 8, cols: 8) do |plane|
          described_class.open(raw) do |v|
            calls = 0
            done = v.stream(plane: plane, blitter: :ascii, timescale: 0.01) do
              calls += 1
              nil
            end
            expect(done).to be(true)
            expect(calls).to eq(4)
            expect(events).to eq([:copia] * 4)
            expect(v.at(0, 0)).to eq(Notcurses::Pixel.rgb(255, 255, 255))
          end
        end
      end

      it "se la copia fallisce, decode solleva VisualError e non lascia il segno per il blit" do
        events = []
        calls = 0
        allow(ffi).to receive(:ncvisual_resize_noninterpolative).and_wrap_original do |m, *args|
          events << :copia
          calls += 1
          (calls == 1) ? -1 : m.call(*args)
        end
        allow(ffi).to receive(:ncvisual_decode).and_wrap_original do |m, *args|
          events << :decode
          m.call(*args)
        end
        described_class.open(raw) do |v|
          expect { v.decode }.to raise_error(Notcurses::VisualError)
          expect(events).to eq([:copia])
          plane = v.blit(plane: nc.stdplane, child: true, blitter: :ascii)
          expect(events).to eq([:copia])
          expect(cell(plane, 0, 0)[1]).to eq(0xff0000)
          plane.close
        end
      end

      it "con i campi privati non disponibili decode non copia i pixel" do
        allow(Notcurses::Util).to receive(:private_layouts?).and_return(false)
        events = record_pixel_events
        described_class.open(raw) do |v|
          expect([v.decode, v.decode, v.decode, v.decode]).to eq([true, true, true, false])
          expect(events).to eq([:decode] * 4)
        end
      end
    end

    describe "#rotate" do
      # Review of PR #29 (round 2): an asynchronous exception during the write of the pixels left the visual with the
      # new size and with part of the pixels old: now it is all rotated or all as it was. Since batch 30 (ICH-554) the
      # pixels are written in bulk after the resize: the exception arrives on the return of the resize.
      it "un Thread#raise durante la scrittura dei pixel non lascia un visual a metà" do
        pixels = [[1, 0, 0, 255], [2, 0, 0, 255], [3, 0, 0, 255], [4, 0, 0, 255], [5, 0, 0, 255], [6, 0, 0, 255]]
        reds = ->(v) { (0...v.dims[0]).map { |y| (0...v.dims[1]).map { |x| v.at(y, x).to_a[0] } } }
        whole = described_class.from_rgba(rgba(pixels), rows: 2, cols: 3) { |v| reds.call(v.rotate(Math::PI / 2)) }
        described_class.from_rgba(rgba(pixels), rows: 2, cols: 3) do |v|
          paused = Queue.new
          resume = Queue.new
          tp = TracePoint.new(:c_return) do |t|
            next unless t.method_id == :ncvisual_resize_noninterpolative && Thread.current[:pausa] && !Thread.current[:fatto]

            Thread.current[:fatto] = true
            paused << true
            resume.pop
          end
          tp.enable
          a = Thread.new do
            Thread.current[:pausa] = true
            v.rotate(Math::PI / 2)
          rescue RuntimeError
            nil
          end
          paused.pop
          a.raise(RuntimeError, "interrotto")
          resume << true
          a.join
          tp.disable
          expect(reds.call(v)).to eq(whole).or eq([[1, 2, 3], [4, 5, 6]])
        end
      end

      it "ruota di π/2 in senso antiorario e restituisce self" do
        expect(visual.rotate(Math::PI / 2)).to equal(visual)
        expect(visual.dims).to eq([2, 4])
      end

      it "un'immagine trasparente non si ruota" do
        described_class.from_rgba("\0" * 16, rows: 2, cols: 2) do |v|
          expect { v.rotate(Math::PI / 2) }.to raise_error(Notcurses::VisualError)
        end
      end

      # 16 opaque pixels, all different
      def distinct_visual(rows, cols)
        data = (0...rows).flat_map { |y| (0...cols).flat_map { |x| [10 + y, 20 + x, 30, 255] } }.pack("C*")
        described_class.from_rgba(data, rows: rows, cols: cols)
      end

      def pixels_of(visual)
        rows, cols = visual.dims
        (0...rows).map { |y| (0...cols).map { |x| visual.at(y, x).value } }
      end

      # Before (3.0.18 bug, visual.c:746): the rotation lost the first row and the first column of pixels.
      it "quattro rotazioni di π/2 riportano un 4x4 all'originale, pixel per pixel" do
        v = distinct_visual(4, 4)
        original = pixels_of(v)
        4.times do
          v.rotate(Math::PI / 2)
          expect(v.dims).to eq([4, 4])
        end
        expect(pixels_of(v)).to eq(original)
      ensure
        v&.close
      end

      it "una rotazione di π/2 in senso antiorario sposta la prima riga nella prima colonna senza perdere pixel" do
        v = distinct_visual(4, 4)
        before = pixels_of(v)
        v.rotate(Math::PI / 2)
        expect(v.dims).to eq([4, 4])
        expect((0..3).map { |y| (0..3).map { |x| before[x][3 - y] } }).to eq(pixels_of(v))
        expect((0..3).map { |y| v.at(y, 0).value }).to eq(before[0].reverse)
        expect(pixels_of(v).flatten.sort).to eq(before.flatten.sort)
      ensure
        v&.close
      end

      it "conserva la prima riga e la prima colonna anche a 0 radianti e con immagini di una riga o colonna" do
        v = distinct_visual(3, 5)
        before = pixels_of(v)
        v.rotate(0)
        expect(pixels_of(v)).to eq(before)
        v.close
        v = distinct_visual(1, 3)
        before = pixels_of(v)
        v.rotate(0)
        expect(pixels_of(v)).to eq(before)
        v.close
        v = distinct_visual(3, 1)
        before = pixels_of(v)
        v.rotate(0)
        expect(pixels_of(v)).to eq(before)
      ensure
        v&.close
      end

      it "-π/2 seguito da +π/2 riporta un'immagine non quadrata all'originale" do
        v = distinct_visual(3, 5)
        before = pixels_of(v)
        v.rotate(-Math::PI / 2)
        expect(v.dims).to eq([5, 3])
        v.rotate(Math::PI / 2)
        expect(v.dims).to eq([3, 5])
        expect(pixels_of(v)).to eq(before)
      ensure
        v&.close
      end

      it "taglia i bordi trasparenti: le dimensioni seguono i soli pixel opachi" do
        data = ([0] * 16) + ([0] * 4) + [1, 2, 3, 255] + [4, 5, 6, 255] + ([0] * 4) + ([0] * 16)
        described_class.from_rgba(data.pack("C*"), rows: 3, cols: 4) do |v|
          v.rotate(Math::PI / 2)
          expect(v.dims).to eq([2, 1])
          expect([v.at(0, 0).to_a, v.at(1, 0).to_a]).to eq([[4, 5, 6, 255], [1, 2, 3, 255]])
        end
      end

      # Before (3.0.18 bug, visual.c:658-705): the C code rotates the box of the opaque pixels around its center and the
      # pixels around the center of the image; with transparent borders that differ between the sides the pixels ended
      # up outside.
      it "con bordi trasparenti diversi sui lati ruota il blocco opaco senza perdere pixel (prima: 0 pixel su 4)" do
        data = (0...16).flat_map { |i| i.divmod(4).then { |y, x| (y >= 2 && x >= 2) ? [10 + y, 20 + x, 30, 255] : Array.new(4, 0) } }
        described_class.from_rgba(data.pack("C*"), rows: 4, cols: 4) do |v|
          block = pixels_of(v)[2..3].map { |row| row[2..3] }
          v.rotate(Math::PI / 2)
          expect(v.dims).to eq([2, 2])
          expect(pixels_of(v)).to eq([[block[0][1], block[1][1]], [block[0][0], block[1][0]]])
        end
      end

      it "quattro rotazioni di π/2 con la prima riga trasparente danno le righe opache dell'originale " \
         "(prima: nessun pixel dopo la terza, VisualError alla quarta)" do
        data = (0...16).flat_map { |i| i.divmod(4).then { |y, x| y.zero? ? Array.new(4, 0) : [10 + y, 20 + x, 30, 255] } }
        described_class.from_rgba(data.pack("C*"), rows: 4, cols: 4) do |v|
          opaque = pixels_of(v)[1..]
          4.times { v.rotate(Math::PI / 2) }
          expect(v.dims).to eq([3, 4])
          expect(pixels_of(v)).to eq(opaque)
        end
      end

      it "valida l'angolo" do
        expect { visual.rotate("1") }.to raise_error(TypeError)
        expect { visual.rotate(Float::NAN) }.to raise_error(ArgumentError)
      end

      # ICH-554: the algorithm of Visual#rotate before the speedup (batch 6, ICH-223), a pixel-by-pixel reference for
      # the new one.
      def reference_rotation(pixels, rows, cols, rads)
        rads = -rads
        s = Math.sin(rads)
        c = Math.cos(rads)
        real = pixels.each_index.reject { |i| pixels[i].zero? }
        ys = real.map { |i| i / cols }
        xs = real.map { |i| i % cols }
        centy = (rows - 1) / 2
        centx = (cols - 1) / 2
        turn = ->(y, x) { [(((x - centx) * s) + ((y - centy) * c)).round, (((x - centx) * c) - ((y - centy) * s)).round] }
        corners = [[ys.min, xs.min], [ys.min, xs.max], [ys.max, xs.max], [ys.max, xs.min]].map { |y, x| turn.call(y, x) }
        offy, offx = corners.map(&:first).min, corners.map(&:last).min
        out_rows = corners.map(&:first).max - offy + 1
        out_cols = corners.map(&:last).max - offx + 1
        data = Array.new(out_rows * out_cols, 0)
        real.each do |i|
          ty, tx = turn.call(i / cols, i % cols)
          data[((ty - offy) * out_cols) + tx - offx] = pixels[i]
        end
        data.each_slice(out_cols).to_a
      end

      # 256x256 distinct pixels, with transparent borders that differ between the sides (3 rows at the top, 5 columns on
      # the right)
      def big_visual
        pixels = Array.new(256 * 256) do |i|
          y, x = i.divmod(256)
          (y < 3 || x > 250 || (i % 7).zero?) ? 0 : 0xff000000 | (y << 8) | x
        end
        [described_class.from_rgba(pixels.pack("L<*"), rows: 256, cols: 256), pixels]
      end

      it "un 256x256 con pixel distinti ruotato è uguale, pixel per pixel, all'algoritmo di prima (ICH-554)" do
        [Math::PI / 2, -Math::PI / 2, Math::PI, 0.3, -2.0].each do |angle|
          v, pixels = big_visual
          v.rotate(angle)
          expect(pixels_of(v)).to eq(reference_rotation(pixels, 256, 256, angle)), "angolo #{angle}"
        ensure
          v&.close
        end
      end

      # ICH-554: with the private fields of struct ncvisual (library 3.0.18) the pixels are read and written in bulk,
      # not with one C call per pixel.
      it "legge e scrive i pixel in blocco, senza ncvisual_at_yx e ncvisual_set_yx (ICH-554)" do
        v, pixels = big_visual
        expect(ffi).not_to receive(:ncvisual_at_yx)
        expect(ffi).not_to receive(:ncvisual_set_yx)
        v.rotate(0.3)
        expect(v.dims).to eq(reference_rotation(pixels, 256, 256, 0.3).then { |r| [r.size, r.first.size] })
      ensure
        v&.close
      end

      # Review of ICH-554, round 3: the write covers the whole buffer of ncvisual_resize_noninterpolative, including the
      # padding of the last row (decision of the plan: one put_bytes of rows * rowstride bytes).
      it "scrive righe * rowstride byte, con le righe con padding (review di ICH-554)" do
        writes = []
        allow_any_instance_of(FFI::Pointer).to receive(:put_bytes).and_wrap_original do |original, *args|
          writes << [original.receiver.address, args[3] || args[1].bytesize - args[2].to_i]
          original.call(*args)
        end
        described_class.from_rgba("\xff\x00\x00\xff".b * 6, rows: 2, cols: 3) do |v|
          v.rotate(Math::PI / 2)
          st = described_class.const_get(:Internals).new(v.to_ptr)
          expect(st[:rowstride]).to be > v.dims[1] * 4
          expect(writes.select { |address, _| address == st[:data].address })
            .to eq([[st[:data].address, v.dims[0] * st[:rowstride]]])
        end
      end

      it "senza i campi privati (libreria diversa dalla 3.0.18) ruota pixel per pixel con lo stesso risultato" do
        allow(Notcurses).to receive(:lib_version_components).and_return([3, 0, 16, 0])
        allow(ffi).to receive(:ncvisual_set_yx).and_call_original
        v, pixels = big_visual
        v.rotate(Math::PI / 2)
        expect(ffi).to have_received(:ncvisual_set_yx).at_least(256 * 200).times
        expect(pixels_of(v)).to eq(reference_rotation(pixels, 256, 256, Math::PI / 2))
      ensure
        v&.close
      end

      # ICH-554: between the read of the private fields and the bulk write, a trap handler (or a callback) that
      # reallocates the buffer of the visual would make rotate write into freed memory: during the rotation the
      # operations that reallocate the buffer of the same visual raise VisualError.
      it "durante la rotazione rifiuta le operazioni che riallocano il buffer dello stesso visual (ICH-554)" do
        described_class.from_file(png) do |v|
          before = pixels_of(v)
          refused = []
          calls = {
            resize: -> { v.resize(1, 1) }, resize_noninterpolative: -> { v.resize_noninterpolative(1, 1) },
            rotate: -> { v.rotate(1.0) }, decode: -> { v.decode }, decode_loop: -> { v.decode_loop },
            stream: -> { v.stream(plane: nc.stdplane) }
          }
          tp = TracePoint.new(:c_return) do |t|
            next unless t.method_id == :ncvisual_resize_noninterpolative && refused.empty?

            calls.each do |name, call|
              call.call
              refused << [name, :eseguita]
            rescue Notcurses::VisualError => e
              refused << [name, e.message]
            end
          end
          tp.enable { v.rotate(Math::PI / 2) }
          expect(refused.map(&:first)).to eq(calls.keys)
          refused.each { |name, message| expect(message).to match(/Visual#rotate/), "#{name}: #{message}" }
          expect(v.dims).to eq([2, 4])
          expect(pixels_of(v)).to eq((0..1).map { |y| (0..3).map { |x| before[x][1 - y] } })
          expect { v.resize(1, 1) }.not_to raise_error # after the rotation the visual is free again
        end
      end

      # ICH-748: after the end of the media blit and create_plane make the frame valid again with a copy that
      # reallocates the buffer: during the rotation of the same visual they raise VisualError, like resize, instead of
      # copying.
      it "dopo la fine del media, durante la rotazione blit e create_plane sollevano VisualError (ICH-748)" do
        described_class.from_file(png) do |v|
          expect(v.decode).to be(false)
          refused = []
          calls = {
            blit: -> { v.blit(plane: nc.stdplane, child: true, blitter: :ascii) },
            create_plane: -> { v.create_plane(rows: 4, cols: 2, blitter: :ascii) }
          }
          tp = TracePoint.new(:c_return) do |t|
            next unless t.method_id == :ncvisual_resize_noninterpolative && refused.empty?

            calls.each do |name, call|
              call.call
              refused << [name, :eseguita]
            rescue Notcurses::VisualError => e
              refused << [name, e.message]
            end
          end
          planes = nc.stats.planes
          tp.enable { v.rotate(Math::PI / 2) }
          expect(nc.stats.planes).to eq(planes) # ICH-764: create_plane destroys the plane created before the rejection
          expect(refused.map(&:first)).to eq(calls.keys)
          refused.each { |name, message| expect(message).to match(/Visual#rotate/), "#{name}: #{message}" }
          plane = v.blit(plane: nc.stdplane, child: true, blitter: :ascii) # after the rotation the copy succeeds
          # rgbw rotated by π/2 (2x4): the first row is red, green, blue, white
          expect((0..3).map { |x| cell(plane, 0, x)[1] }).to eq([0xff0000, 0x00ff00, 0x0000ff, 0xffffff])
          plane.close
        end
      end

      # Review of ICH-554: with the visual closed during the rotation (close deferred by Guard) the rejected methods
      # raise ClosedError, as on master and like stream, and not VisualError. ICH-668: also decode, decode_loop and
      # stream, which on exit leave the destruction to the end of rotate (the order is tested by
      # spec/integration/close_guard_spec.rb, in a child process).
      it "durante la rotazione un visual chiuso solleva ClosedError nei metodi rifiutati (review di ICH-554)" do
        described_class.from_file(png) do |v|
          errors = []
          calls = {resize: -> { v.resize(1, 1) }, resize_noninterpolative: -> { v.resize_noninterpolative(1, 1) },
                   rotate: -> { v.rotate(1.0) }, decode: -> { v.decode }, decode_loop: -> { v.decode_loop },
                   stream: -> { v.stream(plane: nc.stdplane) }}
          tp = TracePoint.new(:c_return) do |t|
            next unless t.method_id == :ncvisual_resize_noninterpolative && errors.empty?

            v.close
            calls.each do |name, call|
              call.call
              errors << [name, :eseguita]
            rescue Notcurses::Error => e
              errors << [name, e.class]
            end
          end
          tp.enable { v.rotate(Math::PI / 2) }
          expect(errors).to eq(calls.keys.map { |name| [name, Notcurses::ClosedError] })
          expect(v).to be_closed
        end
      end
    end

    describe "#resize e #resize_noninterpolative" do
      it "cambiano le dimensioni e restituiscono self" do
        expect(visual.resize(8, 4)).to equal(visual)
        expect(visual.dims).to eq([8, 4])
        expect(visual.resize_noninterpolative(2, 1)).to equal(visual)
        expect(visual.dims).to eq([2, 1])
      end

      it "resize_noninterpolative non crea colori nuovi" do
        visual.resize_noninterpolative(8, 2)
        expect((0...8).map { |y| visual.at(y, 1).to_a }).to eq(rgbw.unpack("C*").each_slice(8).flat_map { |r| [r[0, 4]] * 2 })
      end

      it "rifiutano dimensioni nulle (il C ne accetta alcune producendo un visual vuoto)" do
        expect { visual.resize(0, 2) }.to raise_error(ArgumentError)
        expect { visual.resize_noninterpolative(3, 0) }.to raise_error(ArgumentError)
        expect { visual.resize_noninterpolative(3, nil) }.to raise_error(TypeError)
        expect(visual.dims).to eq([4, 2])
      end
    end

    describe "#at, #set e #polyfill" do
      it "at e set leggono e scrivono pixel; set accetta Pixel o Integer" do
        expect(visual.set(0, 1, Notcurses::Pixel.rgba(1, 2, 3, 4))).to equal(visual)
        expect(visual.at(0, 1).to_a).to eq([1, 2, 3, 4])
        visual.set(0, 1, 0xff00ff00)
        expect(visual.at(0, 1)).to eq(Notcurses::Pixel.rgb(0, 255, 0))
      end

      # ICH-780: pixel_value passed to the C function the value of a subclass of Pixel, without a check.
      it "set e polyfill usano il valore di una sottoclasse di Pixel senza chiamarne value" do
        pixel = Class.new(Notcurses::Pixel) { def value = raise("value dell'utente") }
        visual.set(0, 1, pixel.new(value: Notcurses::Pixel.rgba(1, 2, 3, 4).value))
        expect(visual.at(0, 1).to_a).to eq([1, 2, 3, 4])
        unchecked = Class.new(Notcurses::Pixel) { def initialize(value) = @value = value }.new(2**32)
        expect { visual.polyfill(0, 0, unchecked) }.to raise_error(ArgumentError, /pixel/)
      end

      it "polyfill riempie i pixel collegati con lo stesso valore" do
        expect(visual.polyfill(1, 0, Notcurses::Pixel.rgb(9, 9, 9))).to eq(2)
        expect(visual.at(1, 1)).to eq(Notcurses::Pixel.rgb(9, 9, 9))
        expect(visual.at(0, 0)).to eq(Notcurses::Pixel.rgb(255, 0, 0))
        expect(visual.polyfill(1, 0, Notcurses::Pixel.rgb(9, 9, 9))).to eq(0)
      end

      it "rifiutano coordinate fuori dal visual e pixel non validi" do
        expect { visual.at(4, 0) }.to raise_error(ArgumentError, /fuori/)
        expect { visual.set(0, 2, 0) }.to raise_error(ArgumentError)
        expect { visual.polyfill(-1, 0, 0) }.to raise_error(ArgumentError)
        expect { visual.set(0, 0, "rosso") }.to raise_error(TypeError)
        expect { visual.set(0, 0, 0x1_0000_0000) }.to raise_error(ArgumentError)
      end
    end

    describe "#blit" do
      it "disegna in un piano esistente e lo restituisce" do
        nc.stdplane.create_child(rows: 4, cols: 2) do |plane|
          expect(visual.blit(plane: plane, blitter: :ascii)).to equal(plane)
          expect((0..3).map { |y| cell(plane, y, 1)[1] }).to eq([0xff0000, 0x00ff00, 0x0000ff, 0xffffff])
        end
      end

      it "con child: true crea un figlio del piano, del chiamante" do
        child = visual.blit(plane: nc.stdplane, child: true, blitter: :half, y: 1, x: 3)
        expect(child).to be_owned
        expect(child.parent).to eq(nc.stdplane)
        expect(child.dims).to eq([2, 2])
        expect(child.yx).to eq([1, 3])
        child.close
        expect(child).to be_closed
      end

      it "senza plane: crea la radice di una nuova pila" do
        root = visual.blit(blitter: :ascii)
        expect(root).to be_root
        expect(root.dims).to eq([4, 2])
        root.close
      end

      it "y e x simbolici allineano l'immagine nel piano" do
        nc.stdplane.create_child(rows: 4, cols: 6) do |plane|
          visual.blit(plane: plane, blitter: :ascii, x: :center)
          expect(cell(plane, 0, 2)[1]).to eq(0xff0000)
          expect(cell(plane, 0, 1)[1]).not_to eq(0xff0000)
        end
      end

      it "una regione con begy > 0 disegna i pixel giusti (bug di 3.0.18 aggirato)" do
        nc.stdplane.create_child(rows: 2, cols: 1) do |plane|
          visual.blit(plane: plane, blitter: :ascii, begy: 2, leny: 2, begx: 1)
          expect([cell(plane, 0, 0)[1], cell(plane, 1, 0)[1]]).to eq([0x0000ff, 0xffffff])
          visual.blit(plane: plane, blitter: :ascii, begy: 1, leny: 2, scale: :stretch, no_interpolate: true)
          expect([cell(plane, 0, 0)[1], cell(plane, 1, 0)[1]]).to eq([0x00ff00, 0x0000ff])
        end
      end

      it "transcolor rende trasparente un colore" do
        nc.stdplane.create_child(rows: 4, cols: 2) do |plane|
          visual.blit(plane: plane, blitter: :ascii, transcolor: 0x00ff00)
          expect(cell(plane, 1, 0)[2]).to eq(ffi::NCALPHA_TRANSPARENT)
          expect(cell(plane, 0, 0)[2]).to eq(ffi::NCALPHA_OPAQUE)
        end
      end

      it "solleva VisualError quando il C restituisce NULL" do
        expect { visual.blit(plane: nc.stdplane, blitter: :pixel, no_degrade: true) }.to raise_error(Notcurses::VisualError)
        expect { visual.blit(plane: nc.stdplane, blitter: :ascii, pxoffy: 1) }.to raise_error(Notcurses::VisualError)
        expect { visual.blit(blitter: :pixel, no_degrade: true) }.to raise_error(Notcurses::VisualError)
      end

      it "valida le opzioni prima del C" do
        expect { visual.blit(child: true) }.to raise_error(ArgumentError, /child/)
        expect { visual.blit(x: :center) }.to raise_error(ArgumentError, /simbolici/)
        expect { visual.blit(plane: nc.stdplane, y: :left) }.to raise_error(ArgumentError)
        expect { visual.blit(plane: nc.stdplane, lenx: 3) }.to raise_error(ArgumentError, /fuori/)
        expect { visual.blit(plane: :std) }.to raise_error(TypeError)
        expect { visual.blit(plane: nc.stdplane, scale: :enorme) }.to raise_error(ArgumentError)
        expect { visual.blit(plane: nc.stdplane, blend: 1) }.to raise_error(TypeError)
        expect { visual.blit(plane: nc.stdplane, transcolor: 0x1000000) }.to raise_error(ArgumentError)
        expect { visual.blit(plane: nc.stdplane, colore: 1) }.to raise_error(ArgumentError)
      end
    end

    describe "#create_plane" do
      it "crea un figlio di parent con la geometria data e ci disegna il visual" do
        plane = visual.create_plane(rows: 4, cols: 3, parent: nc.stdplane, y: 2, x: 1, name: "img", blitter: :ascii)
        expect(plane.parent).to eq(nc.stdplane)
        expect([plane.dims, plane.yx, plane.name]).to eq([[4, 3], [2, 1], "img"])
        expect(cell(plane, 3, 1)[1]).to eq(0xffffff)
        plane.close
      end

      # Review of PR #85: Internal.options reads the pointer of parent; create_plane checks it again before the options
      # of the plane (up to batch 49 parent.dims did that). A parent closed in between does not reach the C code.
      it "con parent chiuso dopo le opzioni del visual dà ClosedError e non chiama il C" do
        parents = Array.new(2) { nc.stdplane.create_child(rows: 4, cols: 4) }
        allow(described_class.const_get(:Internal)).to receive(:options).and_wrap_original do |m, ctx, plane, **kw|
          m.call(ctx, plane, **kw).tap { plane.close }
        end
        %i[ncplane_create ncpile_create ncvisual_blit].each { |c| expect(Notcurses::FFI).not_to receive(c) }
        expect { visual.create_plane(parent: parents[0], margins: [1, 2, 3]) }
          .to raise_error(Notcurses::ClosedError, /Plane/)
        expect { visual.create_plane(parent: parents[1], rows: 1, cols: 1, blitter: :ascii) }
          .to raise_error(Notcurses::ClosedError, /Plane/)
      end

      # ICH-762: Plane.build_options runs user code (respond_to? of the resize: object) after the check of f90a4a8; the
      # pointer saved by Internal.options reached the C code already freed.
      it "con parent chiuso durante le opzioni del piano dà ClosedError e non chiama il C" do
        parent = nc.stdplane.create_child(rows: 4, cols: 4)
        resize = Object.new
        resize.define_singleton_method(:call) { |_plane| }
        resize.define_singleton_method(:respond_to?) do |name, *rest|
          parent.close if name == :call
          super(name, *rest)
        end
        %i[ncplane_create ncpile_create ncvisual_blit].each { |c| expect(Notcurses::FFI).not_to receive(c) }
        expect { visual.create_plane(parent: parent, rows: 1, cols: 1, blitter: :ascii, resize: resize) }
          .to raise_error(Notcurses::ClosedError, /Plane/)
      end

      # ICH-762: with a region the crop (Internal.crop) runs after build_options and before the C call.
      it "con parent chiuso durante il ritaglio della regione dà ClosedError, non chiama il C e distrugge la copia" do
        parent = nc.stdplane.create_child(rows: 4, cols: 4)
        copy = nil
        allow(described_class.const_get(:Internal)).to receive(:crop).and_wrap_original do |m, *args|
          (copy = m.call(*args)).tap { parent.close }
        end
        allow(Notcurses::FFI).to receive(:ncvisual_destroy).and_call_original
        %i[ncplane_create ncpile_create ncvisual_blit].each { |c| expect(Notcurses::FFI).not_to receive(c) }
        expect { visual.create_plane(parent: parent, rows: 1, cols: 1, blitter: :ascii, begy: 1) }
          .to raise_error(Notcurses::ClosedError, /Plane/)
        expect(Notcurses::FFI).to have_received(:ncvisual_destroy).with(copy)
      end

      it "senza parent crea una pila; con un blocco distrugge il piano alla fine" do
        kept = nil
        expect(visual.create_plane(rows: 2, cols: 2, blitter: :half) { |p| (kept = p).root? }).to be(true)
        expect(kept).to be_closed
      end

      it "solleva VisualError se il blit fallisce e valida le opzioni" do
        expect { visual.create_plane(rows: 2, cols: 2, blitter: :ascii, pxoffx: 1) }.to raise_error(Notcurses::VisualError)
        expect { visual.create_plane(rows: 2, cols: 2, x: :center) }.to raise_error(ArgumentError, /parent/)
        expect { visual.create_plane(rows: 0, cols: 2) }.to raise_error(ArgumentError)
        expect { visual.create_plane(rows: 2, cols: 2, parent: "std") }.to raise_error(TypeError)
      end

      # ICH-764: create_plane creates the plane, checks the :pixel geometry like blit (check_pixel_fit!, ICH-750) and
      # only then calls ncvisual_blit; every exit without a successful blit destroys the new plane. In the rspec process
      # there is no pixel terminal: a simulated ncvisual_geom resolves the blitter to :pixel with the given geometry. On
      # the fake terminal (sixel and Kitty) the test is in spec/integration/pty_spec.rb.
      context "con il controllo :pixel fra la creazione del piano e il blit (ICH-764)" do
        let(:error) { Class.new(StandardError) }

        # from_rgba calls ncvisual_geom without a context (the size in pixels): the visual is created before the stubs,
        # which affect only the calls with a context
        before { visual }

        def pixel_geom(**fields)
          allow(ffi).to receive(:ncvisual_geom).and_wrap_original do |original, *args|
            rc = original.call(*args)
            next rc if args.first.nil?

            {blitter: ffi::NCBLIT_PIXEL, cdimy: 16, cdimx: 8}.merge(fields).each { |field, value| args.last[field] = value }
            rc
          end
        end

        it "rifiuta una geometria :pixel degenere prima di ncvisual_blit e distrugge il piano, con e senza parent" do
          pixel_geom(rcelly: 0, rcellx: 10, rpixy: 0, rpixx: 80)
          expect(ffi).not_to receive(:ncvisual_blit)
          before = nc.stats.planes
          [{parent: nc.stdplane}, {}].each do |where|
            expect { visual.create_plane(rows: 4, cols: 10, blitter: :ascii, **where) }
              .to raise_error(Notcurses::VisualError, /bitmap :pixel degenere/)
          end
          expect(nc.stats.planes).to eq(before)
        end

        it "confronta il bitmap con le colonne del piano nuovo, non con quelle del genitore" do
          pixel_geom(rcelly: 4, rcellx: 11, rpixy: 64, rpixx: 88)
          expect(ffi).not_to receive(:ncvisual_blit)
          before = nc.stats.planes
          expect { visual.create_plane(rows: 4, cols: 10, parent: nc.stdplane, blitter: :ascii) }
            .to raise_error(Notcurses::VisualError, /il bitmap :pixel occupa 11 colonne, il piano ne ha 10/)
          expect(nc.stats.planes).to eq(before)
        end

        it "un'eccezione prima di ncvisual_blit distrugge il piano senza disegnarlo" do
          allow(ffi).to receive(:ncvisual_geom).and_wrap_original { |original, *args| original.call(*args).tap { raise error if args.first } }
          expect(ffi).not_to receive(:ncvisual_blit)
          before = nc.stats.planes
          expect { visual.create_plane(rows: 4, cols: 2, parent: nc.stdplane, blitter: :ascii) }.to raise_error(error)
          expect(nc.stats.planes).to eq(before)
        end

        it "un'eccezione al ritorno di un ncvisual_blit riuscito distrugge il piano disegnato" do
          allow(ffi).to receive(:ncvisual_blit).and_wrap_original { |original, *args| original.call(*args).tap { raise error } }
          before = nc.stats.planes
          expect { visual.create_plane(rows: 4, cols: 2, parent: nc.stdplane, blitter: :ascii) }.to raise_error(error)
          expect(nc.stats.planes).to eq(before)
        end

        # Review of PR #90: ncvisual_blit does the computation of ncvisual_geom again (visual.c:1155-1160) and repeats
        # its log; when the geometry has failed the blit does not start.
        it "con ncvisual_geom fallita non chiama ncvisual_blit, distrugge il piano e lo dice nel messaggio" do
          expect(ffi).not_to receive(:ncvisual_blit)
          before = nc.stats.planes
          expect { visual.create_plane(rows: 2, cols: 2, blitter: :ascii, pxoffx: 1) }
            .to raise_error(Notcurses::VisualError, /\Ancvisual_geom ha restituito un errore: il visual non si può disegnare/)
          expect(nc.stats.planes).to eq(before)
        end

        it "dà un messaggio per causa: piano non creato, ncvisual_blit fallito" do
          before = nc.stats.planes
          allow(ffi).to receive(:ncvisual_blit).and_return(::FFI::Pointer::NULL)
          expect { visual.create_plane(rows: 2, cols: 2, blitter: :ascii) }
            .to raise_error(Notcurses::VisualError, /\Ancvisual_blit ha restituito NULL\z/)
          expect(nc.stats.planes).to eq(before)
          allow(ffi).to receive_messages(ncplane_create: ::FFI::Pointer::NULL, ncpile_create: ::FFI::Pointer::NULL)
          expect { visual.create_plane(rows: 1, cols: 1, parent: nc.stdplane, blitter: :ascii) }
            .to raise_error(Notcurses::VisualError, /il piano non è stato creato \(ncplane_create ha restituito NULL\)/)
          expect { visual.create_plane(rows: 1, cols: 1, blitter: :ascii) }
            .to raise_error(Notcurses::VisualError, /il piano non è stato creato \(ncpile_create ha restituito NULL\)/)
        end
      end

      # ICH-759, like Context#create_pile: without parent: the C code computes the margins from the stdplane. area_dims
      # is simulated.
      context "con margins: e un'area diversa da quella dello stdplane" do
        before { allow(nc).to receive(:area_dims).and_return([30, 100]) }

        it "senza parent: porta il piano alle misure dell'area prima del blit" do
          drawn = nil
          allow(ffi).to receive(:ncvisual_blit).and_wrap_original do |original, *args|
            drawn = [ffi.ncplane_dim_y(args.last[:n]), ffi.ncplane_dim_x(args.last[:n])]
            original.call(*args)
          end
          visual.create_plane(margins: [1, 2, 3, 4], blitter: :ascii) do |plane|
            expect([drawn, plane.dims, plane.yx]).to eq([[26, 94], [26, 94], [1, 4]])
          end
        end

        it "con parent: lascia la misura calcolata dal genitore" do
          expect(ffi).not_to receive(:ncplane_resize_simple)
          visual.create_plane(margins: [1, 2, 3, 4], parent: nc.stdplane, blitter: :ascii) do |plane|
            expect(plane.dims).to eq([20, 74])
          end
        end

        it "se il resize fallisce solleva VisualError, non disegna e distrugge il piano" do
          allow(ffi).to receive(:ncplane_resize_simple).and_return(-1)
          expect(ffi).not_to receive(:ncvisual_blit)
          before = nc.stats.planes
          expect { visual.create_plane(margins: [1, 2, 3, 4], blitter: :ascii) }
            .to raise_error(Notcurses::VisualError, /ncplane_resize_simple/)
          expect(nc.stats.planes).to eq(before)
        end

        it "un'eccezione al ritorno del resize distrugge il piano una volta sola, senza disegnarlo" do
          error = Class.new(StandardError)
          allow(ffi).to receive(:ncplane_resize_simple).and_wrap_original { |original, *args| original.call(*args).tap { raise error } }
          expect(ffi).not_to receive(:ncvisual_blit)
          expect(ffi).to receive(:ncplane_destroy).once.and_call_original
          before = nc.stats.planes
          expect { visual.create_plane(margins: [1, 2, 3, 4], blitter: :ascii) }.to raise_error(error)
          expect(nc.stats.planes).to eq(before)
        end
      end
    end

    describe "#subtitle_plane" do
      it "restituisce nil senza sottotitoli" do
        expect(visual.subtitle_plane(nc.stdplane)).to be_nil
        described_class.open(mkv) { |v| expect(v.subtitle_plane(nc.stdplane)).to be_nil }
      end

      it "richiede un Plane" do
        expect { visual.subtitle_plane(nil) }.to raise_error(TypeError)
      end
    end

    describe "#stream" do
      it "chiama il blocco per ogni frame e restituisce true alla fine" do
        described_class.open(mkv) do |v|
          seen = []
          expect(v.stream(blitter: :ascii) { |plane, deadline| seen << [plane, deadline] }).to be(true)
          expect(seen.size).to eq(4)
          expect(seen.map(&:first)).to all(be_a(Notcurses::Plane))
          expect(seen.map(&:last)).to all(be_a(Float))
          expect(seen.first.first).to be_closed # plane created by notcurses, destroyed at the end
        end
      end

      it "il blocco ferma lo stream con :stop" do
        described_class.open(mkv) do |v|
          calls = 0
          expect(v.stream(blitter: :ascii) { ((calls += 1) == 2) ? :stop : nil }).to be(false)
          expect(calls).to eq(2)
        end
      end

      # ICH-775: for the first frame ncvisual_stream does ncvisual_geom again and ncvisual_blit does the same
      # computation again (ffmpeg.c:519-521, visual.c:1155-1160); without plane: the wrapper called the C function
      # anyway.
      it "senza plane: con la geometria rifiutata solleva prima del C e il visual resta usabile" do
        described_class.open(mkv) do |v|
          allow(ffi).to receive(:ncvisual_stream).and_call_original
          calls = 0
          expect { v.stream(blitter: :ascii, pxoffx: 1) { calls += 1 } }.to raise_error(
            Notcurses::VisualError, /\Ancvisual_geom fallita \(-1\): il primo frame non si può disegnare nel piano\z/
          )
          expect(ffi).not_to have_received(:ncvisual_stream)
          expect(calls).to eq(0)
          expect(v.stream(blitter: :ascii) { calls += 1 }).to be(true)
          expect(ffi).to have_received(:ncvisual_stream).once
          expect(calls).to eq(4)
        end
      end

      # The log of notcurses goes to stderr, which run_child merges into stdout: a single line, with and without plane:.
      it "con la geometria rifiutata il log di notcurses ha una sola riga, con e senza plane: (ICH-775)" do
        options = NcHelpers::CONTEXT_OPTIONS.merge(loglevel: :error)
        script = "OPTIONS = #{options.inspect}\nMKV = #{mkv.inspect}\n" + <<~'RUBY'
          require "notcurses"
          $stdout.sync = true
          Notcurses::Context.open(**OPTIONS) do |nc|
            plane = nc.stdplane.create_child(rows: 4, cols: 10)
            Notcurses::Visual.open(MKV) do |v|
              {"senza plane" => nil, "con plane" => plane}.each do |name, target|
                puts "=== #{name}"
                begin
                  v.stream(plane: target, blitter: :half, pxoffx: 1)
                rescue Notcurses::Error => e
                  puts "esito #{e.class.name[/\w+\z/]}: #{e.message}"
                end
              end
            end
            plane.close
          end
        RUBY
        out, status, timed_out = NcHelpers.run_child(script, timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        counts = out.scan(/^=== ([^\n]+)\n(.*?)(?=^=== |\z)/m).to_h do |name, body|
          [name, [body.scan("pixel offsets cannot be used with cell blitting").size,
            body.scan("error streaming media").size]]
        end
        expect(counts).to eq("senza plane" => [1, 0], "con plane" => [1, 0])
        expect(out.scan("esito VisualError: ncvisual_geom fallita (-1): il primo frame").size).to eq(2), out
      end

      # ICH-748: when the block stops it, the C code exits without decoding and the frame stays valid. The wrapper does
      # not copy it: the copy (ffmpeg_details_seed, ffmpeg.c:673-680) zeroes the duration of the frame, and the new
      # stream would show the first frame at once instead of after its 0.1 s (ffmpeg.c:531-535).
      # Review of PR #86: a blit of the same visual in the block before :stop, or an exception of the block, also leaves
      # the frame valid without a copy. At the second frame: the block of the first one, which continues, has already
      # set the end mark again (the decoding after a block that continues can reach the end of the media).
      it "dopo uno stream fermato dal blocco, uno stream nuovo ha gli stessi tempi (ICH-748)" do
        nc.stdplane.create_child(rows: 8, cols: 8) do |other|
          stops = {
            stop: ->(_v) { :stop },
            blit_e_stop: lambda do |v|
              v.blit(plane: other, blitter: :ascii)
              :stop
            end,
            eccezione: ->(_v) { raise IOError, "blocco" }
          }
          stops.each do |name, stop|
            described_class.open(mkv) do |v|
              calls = 0
              begin
                expect(v.stream(blitter: :ascii) { ((calls += 1) == 2) ? stop.call(v) : nil }).to be(false)
              rescue IOError
                expect(name).to eq(:eccezione)
              end
              expect(calls).to eq(2), name.to_s
              first = nil
              start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
              v.stream(blitter: :ascii) do |_, deadline|
                first = deadline
                :stop
              end
              expect(first - start).to be >= 0.09, name.to_s
            end
          end
        end
      end

      it "senza blocco usa lo streamer di notcurses" do
        nc.stdplane.create_child(rows: 8, cols: 8) do |plane|
          described_class.open(mkv) { |v| expect(v.stream(plane: plane, blitter: :ascii, timescale: 0.01)).to be(true) }
          expect(cell(plane, 0, 0)[1]).to eq(0xffffff)
        end
      end

      it "durante lo stream gli altri thread Ruby girano (il C rilascia il GVL)" do
        nc.stdplane.create_child(rows: 8, cols: 8) do |plane|
          described_class.open(mkv) do |v|
            ticks = 0
            ticker = Thread.new {
              loop {
                ticks += 1
                sleep 0.005
              }
            }
            sleep 0.01 until ticks.positive?
            before = ticks
            expect(v.stream(plane: plane, blitter: :ascii, timescale: 2)).to be(true) # 4 frames of 0.2 s
            during = ticks - before
            ticker.kill.join
            expect(during).to be >= 10
          end
        end
      end

      it "rifiuta i visual non da file, che in 3.0.18 manderebbero in crash il C" do
        expect { visual.stream }.to raise_error(Notcurses::VisualError, /file/)
      end

      it "valida le opzioni" do
        described_class.open(mkv) do |v|
          expect { v.stream(timescale: 0) }.to raise_error(ArgumentError)
          expect { v.stream(timescale: "x") }.to raise_error(TypeError)
          expect { v.stream(plane: nc.stdplane, child: true) }.to raise_error(ArgumentError)
          expect { v.stream(begy: 1) }.to raise_error(ArgumentError)
        end
      end
    end

    describe ".blit_rgba, .blit_bgrx, .blit_rgb_loose, .blit_rgb_packed" do
      # The C function that creates the temporary visual of each blit_*.
      temporaries = {blit_rgba: :ncvisual_from_rgba, blit_bgrx: :ncvisual_from_rgba,
                     blit_rgb_loose: :ncvisual_from_rgba, blit_rgb_packed: :ncvisual_from_rgb_packed}

      def one_pixel(blit) = (blit == :blit_rgb_packed) ? rgba([1, 2, 3]) : rgba([1, 2, 3, 255])

      it "disegnano pixel in memoria sul piano e lo restituiscono" do
        nc.stdplane.create_child(rows: 1, cols: 2) do |plane|
          colors = -> { [cell(plane, 0, 0)[1], cell(plane, 0, 1)[1]] }
          px = rgba([0x11, 0x22, 0x33, 0xff], [0x44, 0x55, 0x66, 0xff])
          expect(described_class.blit_rgba(px, plane: plane, rows: 1, cols: 2, blitter: :ascii)).to equal(plane)
          expect(colors.call).to eq([0x112233, 0x445566])
          described_class.blit_bgrx(px, plane: plane, rows: 1, cols: 2, blitter: :ascii)
          expect(colors.call).to eq([0x332211, 0x665544])
          described_class.blit_rgb_loose(px, plane: plane, rows: 1, cols: 2, alpha: 255, blitter: :ascii)
          expect(colors.call).to eq([0x112233, 0x445566])
          packed = rgba([0x11, 0x22, 0x33], [0x44, 0x55, 0x66])
          expect(described_class.blit_rgb_packed(packed, plane: plane, rows: 1, cols: 2, blitter: :ascii)).to equal(plane)
          expect(colors.call).to eq([0x112233, 0x445566]) # ncblit_rgb_packed would give 112233, 223344
        end
      end

      it "accettano rowstride con padding, come i metodi from_*" do
        nc.stdplane.create_child(rows: 2, cols: 1) do |plane|
          px = rgba([1, 2, 3, 255], [0, 0, 0, 0], [4, 5, 6, 255], [0, 0, 0, 0])
          described_class.blit_rgba(px, plane: plane, rows: 2, cols: 1, rowstride: 8, blitter: :ascii)
          expect(cell(plane, 1, 0)[1]).to eq(0x040506)
          described_class.blit_bgrx(px, plane: plane, rows: 2, cols: 1, rowstride: 8, blitter: :ascii)
          expect(cell(plane, 1, 0)[1]).to eq(0x060504)
          described_class.blit_rgb_loose(px, plane: plane, rows: 2, cols: 1, rowstride: 8, blitter: :ascii)
          expect(cell(plane, 1, 0)[1]).to eq(0x040506)
          packed = rgba([7, 8, 9], [0, 0, 0], [10, 11, 12], [0, 0, 0])
          described_class.blit_rgb_packed(packed, plane: plane, rows: 2, cols: 1, rowstride: 6, blitter: :ascii)
          expect(cell(plane, 1, 0)[1]).to eq(0x0a0b0c)
          expect do
            described_class.blit_rgba(px, plane: plane, rows: 2, cols: 1, linesize: 8, blitter: :ascii)
          end.to raise_error(ArgumentError, /linesize/)
        end
      end

      # ICH-562: the wrapper created an ncvisual for the rectangle of the wide glyph check, and ncblit_rgba created
      # another one with the same pixels (blit.c:1463). Now the wrapper draws its own with ncvisual_blit.
      it "blit_rgba crea un solo ncvisual (ICH-562)" do
        nc.stdplane.create_child(rows: 60, cols: 200) do |plane|
          allow(ffi).to receive(:ncvisual_from_rgba).and_call_original
          allow(ffi).to receive(:ncblit_rgba).and_call_original
          described_class.blit_rgba(rgba([1, 2, 3, 255]), plane: plane, rows: 1, cols: 1, blitter: :ascii, y: 0, x: 0)
          expect(ffi).to have_received(:ncvisual_from_rgba).once
          expect(ffi).not_to have_received(:ncblit_rgba)
          expect(cell(plane, 0, 0)[1]).to eq(0x010203)
        end
      end

      # ICH-569: an asynchronous exception on the return of ncvisual_from_rgba, before the ensure, left the temporary
      # visual of the geometry allocated.
      # ICH-736: blit_rgb_packed created the temporary visual with from_rgb_packed, outside handle_interrupt.
      it "un Thread#raise al ritorno della creazione distrugge una volta il visual temporaneo" do
        nc.stdplane.create_child(rows: 1, cols: 1) do |plane|
          temporaries.each do |blit, create|
            destroyed = spy_destroyed
            result, created = NcHelpers.raise_at_c_return(create) do
              described_class.public_send(blit, one_pixel(blit), plane: plane, rows: 1, cols: 1, blitter: :ascii)
              :finito
            end
            expect([blit, result, destroyed]).to eq([blit, "interrotto", created])
            expect(created.first).not_to eq(0)
          end
        end
      end

      # ICH-736: the ensure of blit_buffer called src.null? before ncvisual_destroy, and an asynchronous exception on
      # the return of null? skipped the destruction. The thread stops at the second null? on the pointer of the
      # temporary visual: without a null? in the ensure the block ends without interruptions.
      it "un Thread#raise nell'ensure prima della distruzione non lascia allocato il visual temporaneo (ICH-736)" do
        nc.stdplane.create_child(rows: 1, cols: 1) do |plane|
          temporaries.each do |blit, create|
            created = spy_created(create)
            destroyed = spy_destroyed
            checks = 0
            on_temporary = ->(tp) { tp.self.is_a?(::FFI::Pointer) && created.include?(tp.self.address) && (checks += 1) == 2 }
            NcHelpers.raise_at_c_return(:null?, filter: on_temporary) do
              described_class.public_send(blit, one_pixel(blit), plane: plane, rows: 1, cols: 1, blitter: :ascii)
            end
            expect([blit, created.size, destroyed]).to eq([blit, 1, created])
          end
        end
      end

      # ICH-736: from a callback blit_rgb_packed closed the temporary visual with Visual#close, which raises VisualError
      # there: it drew, raised and left the temporary visual allocated until the context was closed.
      it "blit_rgb_packed da un callback di resize disegna, restituisce il piano e distrugge il temporaneo (ICH-736)" do
        nc.stdplane.create_child(rows: 1, cols: 2) do |target|
          nc.stdplane.create_child(rows: 2, cols: 4, y: 2) do |parent|
            child = parent.create_child(rows: 1, cols: 1)
            created = spy_created(:ncvisual_from_rgb_packed)
            destroyed = spy_destroyed
            results = []
            child.set_resize_callback do
              results << described_class.blit_rgb_packed(rgba([0x11, 0x22, 0x33], [0x44, 0x55, 0x66]), plane: target,
                rows: 1, cols: 2, blitter: :ascii)
            rescue Notcurses::Error => e
              results << e
            end
            parent.resize(3, 5)
            expect(results.size).to eq(1)
            expect(results.first).to equal(target)
            expect([cell(target, 0, 0)[1], cell(target, 0, 1)[1]]).to eq([0x112233, 0x445566])
            expect(created.size).to eq(1)
            expect(destroyed).to eq(created)
          end
        end
      end

      it "distruggono il visual temporaneo anche se il blit fallisce o solleva" do
        nc.stdplane.create_child(rows: 1, cols: 1) do |plane|
          created = spy_created(:ncvisual_from_rgb_packed)
          destroyed = spy_destroyed
          blit = -> { described_class.blit_rgb_packed(rgba([1, 2, 3]), plane: plane, rows: 1, cols: 1, blitter: :ascii) }
          blit.call
          allow(ffi).to receive(:ncvisual_blit).and_return(::FFI::Pointer::NULL)
          expect { blit.call }.to raise_error(Notcurses::VisualError, /ncvisual_blit/)
          allow(ffi).to receive(:ncvisual_blit).and_raise(RuntimeError, "dal blit")
          expect { blit.call }.to raise_error(RuntimeError, "dal blit")
          expect(created.size).to eq(3)
          expect(destroyed).to eq(created)
        end
      end

      it "se il C non crea il visual temporaneo sollevano VisualError con il nome della funzione e non distruggono niente" do
        nc.stdplane.create_child(rows: 1, cols: 1) do |plane|
          destroyed = spy_destroyed
          allow(ffi).to receive(:ncvisual_from_rgba).and_return(::FFI::Pointer::NULL)
          allow(ffi).to receive(:ncvisual_from_rgb_packed).and_return(::FFI::Pointer::NULL)
          px = rgba([1, 2, 3, 255])
          {
            -> { described_class.blit_rgba(px, plane: plane, rows: 1, cols: 1) } => "ncvisual_blit: ncvisual_from_rgba",
            -> { described_class.blit_bgrx(px, plane: plane, rows: 1, cols: 1) } => "ncblit_bgrx: ncvisual_from_rgba",
            -> { described_class.blit_rgb_loose(px, plane: plane, rows: 1, cols: 1) } => "ncblit_rgb_loose: ncvisual_from_rgba",
            -> { described_class.blit_rgb_packed(px[0, 3], plane: plane, rows: 1, cols: 1) } =>
              "ncvisual_blit: ncvisual_from_rgb_packed"
          }.each do |blit, what|
            expect(&blit).to raise_error(Notcurses::VisualError, "#{what} ha restituito NULL")
          end
          expect(destroyed.uniq).to eq([0])
          allow(ffi).to receive(:ncvisual_from_rgba).and_call_original # the after of the group creates the let visual
        end
      end

      it "validano gli argomenti" do
        expect { described_class.blit_rgba(rgbw, plane: nil, rows: 4, cols: 2) }.to raise_error(TypeError)
        expect { described_class.blit_rgb_packed(rgbw, plane: nil, rows: 1, cols: 2) }.to raise_error(TypeError)
        expect { described_class.blit_bgrx(rgbw, plane: nc.stdplane, rows: 4, cols: 2, child: true) }.to raise_error(ArgumentError)
        expect { described_class.blit_rgb_loose(rgbw, plane: nc.stdplane, rows: 4, cols: 2, alpha: 256) }.to raise_error(ArgumentError)
        expect { described_class.blit_rgba(rgbw, plane: nc.stdplane, rows: 4, cols: 2, rowstride: 6) }.to raise_error(ArgumentError, /rowstride/)
      end

      it "sollevano VisualError se il C fallisce" do
        expect do
          described_class.blit_rgba(rgbw, plane: nc.stdplane, rows: 4, cols: 2, blitter: :pixel, no_degrade: true)
        end.to raise_error(Notcurses::VisualError)
      end
    end

    # ICH-769: ncvisual_blit, ncblit_bgrx and ncblit_rgb_loose do the computation of ncvisual_geom again
    # (visual.c:1155-1160) and repeated its log; when the geometry has failed the drawing block does not start and the
    # error is that of Visual#create_plane, before the C call. blit(child: true) and blit without a plane keep the NULL
    # message of ncvisual_blit.
    context "con la geometria fallita prima del disegno (ICH-769)" do
      let(:geom_error) do
        /\Ancvisual_geom ha restituito un errore: il visual non si può disegnare nel piano con queste opzioni\z/
      end

      # from_rgba calls ncvisual_geom without a context (the size in pixels): the visual is created before the spies
      before { visual }

      it "blit(plane:) con pxoffx e un blitter di celle: VisualError prima del C e piano invariato" do
        nc.stdplane.create_child(rows: 4, cols: 10) do |plane|
          NcHelpers.occupy_row(plane, 0)
          NcHelpers.occupy_row(plane, 2)
          before = NcHelpers.plane_snapshot(plane)
          expect(ffi).not_to receive(:ncvisual_blit)
          expect { visual.blit(plane: plane, blitter: :ascii, pxoffx: 1) }
            .to raise_error(Notcurses::VisualError, geom_error)
          expect(NcHelpers.plane_snapshot(plane)).to eq(before)
        end
      end

      it "blit(plane:) con una regione: lo stesso errore, la copia distrutta e il piano invariato" do
        nc.stdplane.create_child(rows: 4, cols: 10) do |plane|
          NcHelpers.occupy_row(plane, 1)
          before = NcHelpers.plane_snapshot(plane)
          created = spy_created(:ncvisual_from_rgba)
          destroyed = spy_destroyed
          expect(ffi).not_to receive(:ncvisual_blit)
          expect { visual.blit(plane: plane, blitter: :ascii, pxoffx: 1, begy: 1, begx: 1, leny: 2, lenx: 1) }
            .to raise_error(Notcurses::VisualError, geom_error)
          expect(created.size).to eq(1)
          expect(destroyed).to include(created.first)
          expect(NcHelpers.plane_snapshot(plane)).to eq(before)
        end
      end

      it "i quattro Visual.blit_* non chiamano il C, distruggono il temporaneo e lasciano il piano com'era" do
        rgb = rgbw.unpack("C*").each_slice(4).flat_map { |px| px.first(3) }.pack("C*")
        size = {rows: 4, cols: 2, blitter: :ascii, pxoffx: 1}
        calls = {
          blit_rgba: ->(p) { described_class.blit_rgba(rgbw, plane: p, **size) },
          blit_bgrx: ->(p) { described_class.blit_bgrx(rgbw, plane: p, **size) },
          blit_rgb_loose: ->(p) { described_class.blit_rgb_loose(rgbw, plane: p, **size) },
          blit_rgb_packed: ->(p) { described_class.blit_rgb_packed(rgb, plane: p, **size) }
        }
        created = %i[ncvisual_from_rgba ncvisual_from_rgb_packed].map { |c| spy_created(c) }
        destroyed = spy_destroyed
        %i[ncvisual_blit ncblit_bgrx ncblit_rgb_loose].each { |c| expect(ffi).not_to receive(c) }
        calls.each do |name, call|
          plane = nc.stdplane.create_child(rows: 4, cols: 10)
          NcHelpers.occupy_row(plane, 0)
          before = NcHelpers.plane_snapshot(plane)
          created.each(&:clear)
          destroyed.clear
          expect { call.call(plane) }.to raise_error(Notcurses::VisualError, geom_error), name.to_s
          temporaries = created.flatten
          expect(temporaries.size).to eq(1), name.to_s
          expect(temporaries - destroyed).to be_empty, name.to_s
          expect(NcHelpers.plane_snapshot(plane)).to eq(before), name.to_s
        ensure
          plane&.close
        end
      end

      it "blit senza plane e con child: true dà il messaggio NULL nuovo, senza stdplane" do
        calls = {
          "senza plane" => -> { visual.blit(blitter: :ascii, pxoffx: 1) },
          "child: true" => -> { visual.blit(plane: nc.stdplane, child: true, blitter: :ascii, pxoffx: 1) }
        }
        calls.each do |name, call|
          expect { call.call }.to raise_error(Notcurses::VisualError) do |error|
            expect(error.message).to start_with("ncvisual_blit ha restituito NULL ("), name
            expect(error.message).to include("pxoffy/pxoffx con un blitter di celle?",
              "con child: true, un bitmap :pixel senza scaling più grande del genitore?"), name
            expect(error.message).not_to include("stdplane"), name
          end
        end
      end

      # Review of PR #92: with plane: and without child: the geometry has already succeeded when ncvisual_blit returns
      # NULL (for example an image of 1000x1 pixels with scale: :scale, which the scaling reduces to 0 columns), and the
      # advice about the geometry does not apply.
      it "blit(plane:) con ncvisual_blit NULL dopo la geometria dà il messaggio senza consigli" do
        nc.stdplane.create_child(rows: 4, cols: 10) do |plane|
          allow(ffi).to receive(:ncvisual_blit).and_return(::FFI::Pointer::NULL)
          expect { visual.blit(plane: plane, blitter: :ascii) }
            .to raise_error(Notcurses::VisualError, /\Ancvisual_blit ha restituito NULL\z/)
        end
      end

      # The log of notcurses goes to stderr, which run_child merges into stdout: a single line per call after the fix.
      it "con la geometria fallita il log di notcurses ha una sola riga per ciascuno dei cinque blit" do
        options = NcHelpers::CONTEXT_OPTIONS.merge(loglevel: :error)
        script = "OPTIONS = #{options.inspect}\n" + <<~'RUBY'
          require "notcurses"
          $stdout.sync = true
          Notcurses::Context.open(**OPTIONS) do |nc|
            plane = nc.stdplane.create_child(rows: 4, cols: 10)
            rgba = ([255, 0, 0, 255] * 8).pack("C*")
            packed = ([255, 0, 0] * 8).pack("C*")
            size = {rows: 4, cols: 2, blitter: :half, pxoffx: 1}
            blit_opts = {blitter: :half, pxoffx: 1}
            Notcurses::Visual.from_rgba(rgba, rows: 4, cols: 2) do |v|
              calls = {
                "blit(plane: p)" => -> { v.blit(plane: plane, **blit_opts) },
                "blit_rgba" => -> { Notcurses::Visual.blit_rgba(rgba, plane: plane, **size) },
                "blit_bgrx" => -> { Notcurses::Visual.blit_bgrx(rgba, plane: plane, **size) },
                "blit_rgb_loose" => -> { Notcurses::Visual.blit_rgb_loose(rgba, plane: plane, **size) },
                "blit_rgb_packed" => -> { Notcurses::Visual.blit_rgb_packed(packed, plane: plane, **size) }
              }
              calls.each do |name, call|
                puts "=== #{name}"
                begin
                  call.call
                rescue Notcurses::Error => e
                  puts "esito #{e.class.name[/\w+\z/]}"
                end
              end
            end
            plane.close
          end
        RUBY
        out, status, timed_out = NcHelpers.run_child(script, timeout: 30)
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        counts = out.scan(/^=== ([^\n]+)\n(.*?)(?=^=== |\z)/m).map do |name, body|
          [name, body.scan("pixel offsets cannot be used with cell blitting").size]
        end.to_h
        expect(counts).to eq(
          "blit(plane: p)" => 1, "blit_rgba" => 1, "blit_bgrx" => 1, "blit_rgb_loose" => 1, "blit_rgb_packed" => 1
        )
      end
    end

    # ICH-765: Internal.options writes the address of the plane in vopts[:n], and the Ruby code that follows (the tail
    # of the options, the crop of the region, the wide glyph check after the geometry, the preparation of the stream)
    # can close the plane. The C calls that would receive the closed plane are intercepted: they raise instead of
    # reading freed memory, also on the code from before the fix, and the spec checks that they do not run.
    describe "piano chiuso dopo le opzioni del visual (ICH-765)" do
      let(:target) { nc.stdplane.create_child(rows: 4, cols: 4) }

      # The C calls that received plane after its close, in vopts[:n] or as the first argument (ncplane_*); it raises in
      # place of the call. The ncvisual_geom without options (the size of the visual, Internal.pixel_dims) goes through.
      def forbid_closed(plane)
        addr = plane.to_ptr.address
        [].tap do |reached|
          {ncvisual_geom: 2, ncvisual_blit: 2, ncvisual_stream: 4, ncblit_bgrx: 2, ncblit_rgb_loose: 2,
           ncplane_dim_x: 0, ncplane_valign: 0, ncplane_halign: 0}.each do |c, i|
            allow(ffi).to receive(c).and_wrap_original do |m, *args|
              ptr = args[i].is_a?(::FFI::Pointer) ? args[i] : args[i]&.[](:n)
              if plane.closed? && ptr&.address == addr
                reached << c
                raise "#{c} con il piano chiuso"
              end
              m.call(*args)
            end
          end
        end
      end

      def close_in_crop(plane)
        copies = []
        allow(described_class.const_get(:Internal)).to receive(:crop).and_wrap_original do |m, *args|
          copy = m.call(*args)
          copies << copy.address
          plane.close
          copy
        end
        copies
      end

      it "blit(plane:) e geometry(plane:) con il piano chiuso nel ritaglio della regione: ClosedError, copia distrutta",
        :aggregate_failures do
        [->(p) { visual.blit(plane: p, blitter: :ascii, begy: 1) },
          ->(p) { visual.blit(plane: p, child: true, blitter: :ascii, begy: 1) },
          ->(p) { visual.geometry(plane: p, blitter: :ascii, begy: 1) }].each do |call|
          plane = nc.stdplane.create_child(rows: 4, cols: 4)
          reached = forbid_closed(plane)
          copies = close_in_crop(plane)
          destroyed = spy_destroyed
          expect { call.call(plane) }.to raise_error(Notcurses::ClosedError, /Plane/)
          expect(reached).to be_empty
          expect(copies.size).to eq(1)
          expect(destroyed).to include(copies.first)
        end
      end

      # The four Visual.blit_* (Visual.blit_buffer) with the 4x2 image, on the given plane.
      def buffer_blits(**opts)
        rgb = rgbw.unpack("C*").each_slice(4).flat_map { |px| px.first(3) }.pack("C*")
        size = {rows: 4, cols: 2, blitter: :ascii, **opts}
        {
          blit_rgba: ->(p) { described_class.blit_rgba(rgbw, plane: p, **size) },
          blit_bgrx: ->(p) { described_class.blit_bgrx(rgbw, plane: p, **size) },
          blit_rgb_loose: ->(p) { described_class.blit_rgb_loose(rgbw, plane: p, **size) },
          blit_rgb_packed: ->(p) { described_class.blit_rgb_packed(rgb, plane: p, **size) }
        }
      end

      # Runs each call on a new plane; closer.call(plane) prepares the close of the plane during the call.
      # Expected: ClosedError, no C call on the closed plane and, for the Visual.blit_*, a single temporary visual,
      # destroyed.
      def expect_closed_without_c(calls, closer)
        visual # created first: the spy of the temporary visuals counts only those of the Visual.blit_*
        makers = %i[ncvisual_from_rgba ncvisual_from_rgb_packed] # the C functions of the temporary visuals
        calls.each do |name, call|
          plane = nc.stdplane.create_child(rows: 4, cols: 4)
          reached = forbid_closed(plane)
          created = makers.map { |c| spy_created(c) }
          destroyed = spy_destroyed
          closer.call(plane)
          expect { call.call(plane) }.to raise_error(Notcurses::ClosedError, /Plane/), name.to_s
          expect(reached).to be_empty, name.to_s
          temporaries = created.flatten # the temporary visuals of the Visual.blit_*
          expect(temporaries.size).to eq(name.start_with?("blit_") ? 1 : 0), name.to_s
          expect(temporaries - destroyed).to be_empty, name.to_s
        end
      end

      it "con il piano chiuso nella coda delle opzioni, senza regione: ClosedError e nessuna chiamata C sul piano",
        :aggregate_failures do
        calls = {
          blit: ->(p) { visual.blit(plane: p, blitter: :ascii) },
          geometry: ->(p) { visual.geometry(plane: p, blitter: :ascii) },
          stream: ->(p) { described_class.open(mkv) { |v| v.stream(plane: p, blitter: :ascii, timescale: 0.01) { :stop } } },
          **buffer_blits
        }
        expect_closed_without_c(calls, lambda do |plane|
          allow(Notcurses::Util).to receive(:scale_value).and_wrap_original do |m, *args|
            plane.close
            m.call(*args)
          end
        end)
      end

      # The wide glyph check (Plane#keeping_glyphs_whole) reads the size of the plane after the geometry; with y: past
      # the plane the blit does not touch cells of the plane and the drawing starts at once. With a rectangle on the
      # plane keep_glyphs_whole would first read the cells with the pointer read before dims: it is an accepted limit
      # (comment with the decisions on ICH-765), not covered by the re-read. Since batch 62 (ICH-789) the check reads
      # the size with the FFI and not with dims of the plane: the close is injected after that C read, at the same
      # point.
      it "blit(plane:) e i Visual.blit_* con il piano chiuso dopo la geometria: ClosedError, nessun disegno",
        :aggregate_failures do
        calls = {blit: ->(p) { visual.blit(plane: p, blitter: :ascii, y: 10) }, **buffer_blits(y: 10)}
        expect_closed_without_c(calls, lambda do |plane|
          allow(ffi).to receive(:ncplane_dim_yx).and_wrap_original do |m, *args|
            m.call(*args).tap do
              from_check = caller_locations.any? { |l| l.path.end_with?("/plane.rb") && l.base_label == "keeping_glyphs_whole" }
              plane.close if from_check && !plane.closed?
            end
          end
        end)
      end

      # Full review of PR #91, finding 1: in the block of Visual.blit_buffer, after the last re-read, the C function
      # received cols * 4 and alpha as user objects, and ruby-ffi calls their to_int in the conversion: a fake integer
      # could close the plane there. Since batch 57 (ICH-773) Util.integer! rejects the fake integers: the two methods
      # raise TypeError before any method of the fake and before the C call.
      it "blit_bgrx e blit_rgb_loose rifiutano gli interi finti dell'utente senza chiamarne i metodi né il C" do
        %i[ncblit_bgrx ncblit_rgb_loose].each { |c| expect(ffi).not_to receive(c) }
        fakes = [2, 2, 255].map { |v| NcHelpers::FakeInteger.new(v) }
        nc.stdplane.create_child(rows: 4, cols: 4) do |plane|
          expect { described_class.blit_bgrx(rgbw, plane: plane, rows: 4, cols: fakes[0], blitter: :ascii) }
            .to raise_error(TypeError, /cols deve essere Integer/)
          expect { described_class.blit_rgb_loose(rgbw, plane: plane, rows: 4, cols: fakes[1], blitter: :ascii) }
            .to raise_error(TypeError, /cols deve essere Integer/)
          expect { described_class.blit_rgb_loose(rgbw, plane: plane, rows: 4, cols: 2, alpha: fakes[2], blitter: :ascii) }
            .to raise_error(TypeError, /alpha deve essere Integer/)
        end
        expect(fakes.map(&:calls)).to eq([[], [], []])
      end

      # Full review of PR #91, findings 2 and 5: after ncvisual_geom the wrapper still used the saved address
      # (ncplane_dim_x for check_pixel_fit!, ncplane_valign and ncplane_halign for symbolic y: and x:). The stub closes
      # the plane on the return of ncvisual_geom, like a Fiber resumed in a trap handler; for the :pixel cases it
      # resolves the blitter to :pixel, like the specs of ICH-764, with a bitmap that fits in the plane.
      it "con il piano chiuso al ritorno di ncvisual_geom: ClosedError senza altre chiamate C sul piano",
        :aggregate_failures do
        visual # from_rgba calls ncvisual_geom without a context: the visual is created before the stub
        calls = {
          "geometry :pixel" => [true, ->(p) { visual.geometry(plane: p, blitter: :ascii) }],
          "blit :pixel" => [true, ->(p) { visual.blit(plane: p, blitter: :ascii) }],
          "stream :pixel" => [true, ->(p) { described_class.open(mkv) { |v| v.stream(plane: p, blitter: :ascii) { :stop } } }],
          "blit y: e x: simbolici" => [false, ->(p) { visual.blit(plane: p, blitter: :ascii, y: :center, x: :center) }],
          "blit_rgba x: simbolico" => [false, lambda do |p|
            described_class.blit_rgba(rgbw, plane: p, rows: 4, cols: 2, blitter: :ascii, x: :center)
          end]
        }
        calls.each do |name, (pixel, call)|
          plane = nc.stdplane.create_child(rows: 4, cols: 4)
          reached = forbid_closed(plane)
          allow(ffi).to receive(:ncvisual_geom).and_wrap_original do |m, *args|
            rc = m.call(*args)
            next rc if args.first.nil? || plane.closed?

            if pixel
              geom = {blitter: ffi::NCBLIT_PIXEL, cdimy: 16, cdimx: 8, rcelly: 1, rcellx: 1, rpixy: 16, rpixx: 8}
              geom.each { |field, value| args.last[field] = value }
            end
            plane.close
            rc
          end
          expect { call.call(plane) }.to raise_error(Notcurses::ClosedError, /Plane/), name
          expect(reached).to be_empty, name
        end
      end

      it "stream(plane:) con il piano chiuso dopo la geometria: ClosedError e nessuna ncvisual_stream" do
        reached = forbid_closed(target)
        described_class.open(mkv) do |v|
          allow(v).to receive(:stream_function).and_wrap_original { |m, *args| m.call(*args).tap { target.close } }
          expect { v.stream(plane: target, blitter: :ascii, timescale: 0.01) { :stop } }
            .to raise_error(Notcurses::ClosedError, /Plane/)
        end
        expect(reached).to be_empty
      end
    end

    # ICH-789: the wrapper reads the pointer, the closed state and the context of the received plane with the methods of
    # the wrapper (Util.ptr_of, Util.context_of), not with the methods of the object; the String, Array and Channel
    # arguments are copied or read in the core; Util.float! runs before the pointer used by the C function. The user
    # objects close the target or record the calls: without the fix the C code received freed memory or user methods.
    describe "oggetti dell'utente (ICH-789)" do
      let(:rgb) { rgbw.unpack("C*").each_slice(4).flat_map { |px| px.first(3) }.pack("C*") }
      let(:channel) { Notcurses::Channel.rgb(10, 20, 30) }

      def raw_visual
        buf = ::FFI::MemoryPointer.new(:uint8, rgbw.bytesize)
        buf.put_bytes(0, rgbw)
        ffi.ncvisual_from_rgba(buf, 4, 8, 2)
      end

      def pixel_blits(plane)
        {
          blit_rgba: -> { described_class.blit_rgba(rgbw, plane: plane, rows: 4, cols: 2, blitter: :ascii) },
          blit_bgrx: -> { described_class.blit_bgrx(rgbw, plane: plane, rows: 4, cols: 2, blitter: :ascii) },
          blit_rgb_loose: -> { described_class.blit_rgb_loose(rgbw, plane: plane, rows: 4, cols: 2, blitter: :ascii) },
          blit_rgb_packed: -> { described_class.blit_rgb_packed(rgb, plane: plane, rows: 4, cols: 2, blitter: :ascii) }
        }
      end

      def recording_class(superclass, names)
        Class.new(superclass) do
          attr_reader :calls

          def initialize(...)
            @calls = []
            super
          end

          module_eval(names.map do |name|
            "def #{name}(...)\n  @calls << #{name.inspect}\n  super\nend\n"
          end.join)
        end
      end

      # User plane with the given methods redefined as singletons that record themselves and delegate to the wrapper.
      def recording_plane(plane, *names)
        plane.instance_variable_set(:@user_calls, [])
        plane.singleton_class.module_eval(names.map do |name|
          "def #{name}(...)\n  @user_calls << #{name.inspect}\n  super\nend\n"
        end.join, __FILE__, __LINE__)
        plane
      end

      describe "Visual.new" do
        it "rifiuta un puntatore che non è FFI::Pointer senza chiamarne i metodi" do
          fake = NcHelpers::Hostile.new(nil?: false, null?: false)
          expect { described_class.new(fake, nc) }
            .to raise_error(TypeError, "ncvisual*: NcHelpers::Hostile non è ::FFI::Pointer")
          expect(fake.calls).to be_empty
          expect { described_class.new(::FFI::Pointer::NULL, nc) }
            .to raise_error(Notcurses::VisualError, "ncvisual* ha restituito NULL")
        end

        it "rifiuta un contesto che non è Context senza chiamarne i metodi" do
          ptr = raw_visual
          fake = NcHelpers::Hostile.new
          begin
            expect { described_class.new(ptr, fake) }
              .to raise_error(TypeError, "context deve essere Notcurses::Context, non NcHelpers::Hostile")
            expect(fake.calls).to be_empty
          ensure
            ffi.ncvisual_destroy(ptr)
          end
        end
      end

      describe ".from_plane" do
        it "rifiuta un oggetto che si dichiara Plane senza chiamarne i metodi né il C" do
          fake = NcHelpers::Hostile.new(is_a?: true)
          expect(ffi).not_to receive(:ncvisual_from_plane)
          expect { described_class.from_plane(fake, blitter: :half) }
            .to raise_error(TypeError, "plane deve essere Notcurses::Plane, non NcHelpers::Hostile")
          expect(fake.calls).to be_empty
        end

        it "legge puntatore e contesto con i metodi del wrapper, senza chiamare to_ptr né context" do
          nc.stdplane.create_child(rows: 4, cols: 4) do |plane|
            4.times { |y| plane.putstr("    ", y: y, x: 0) }
            saved = plane.to_ptr
            calls = []
            ctx = nc
            plane.define_singleton_method(:to_ptr) do
              calls << :to_ptr
              close
              saved
            end
            plane.define_singleton_method(:context) do
              calls << :context
              close
              ctx
            end
            allow(ffi).to receive(:ncvisual_from_plane).and_wrap_original do |m, *args|
              raise "ncvisual_from_plane con il piano chiuso" if plane.closed?
              m.call(*args)
            end
            described_class.from_plane(plane, blitter: :half) { |v| expect(v.context).to equal(ctx) }
            expect(calls).to be_empty
            expect(plane).not_to be_closed
          end
        end
      end

      # ICH-789: the wide glyph check of the blit runs on the received plane (Plane#keeping_glyphs_whole), and it read
      # to_ptr and dims with the methods of the plane: a singleton to_ptr that closes the plane caused a SIGSEGV.
      describe ".blit_rgba e #blit su un piano ricevuto" do
        it "non chiama un to_ptr singleton nel controllo dei glifi larghi" do
          nc.stdplane.create_child(rows: 4, cols: 4) do |plane|
            saved = plane.to_ptr
            hits = 0
            plane.define_singleton_method(:to_ptr) do
              hits += 1
              close
              saved
            end
            allow(ffi).to receive(:ncplane_dim_yx).and_wrap_original do |m, *args|
              raise "ncplane_dim_yx con il piano chiuso" if plane.closed?
              m.call(*args)
            end
            described_class.blit_rgba(rgba([1, 2, 3, 255]), plane: plane, rows: 1, cols: 1, blitter: :ascii, y: 0, x: 0)
            visual.blit(plane: plane, blitter: :ascii)
            expect(hits).to eq(0)
            expect(plane).not_to be_closed
          end
        end

        it "con il piano chiuso dà ClosedError e non chiama il C" do
          plane = nc.stdplane.create_child(rows: 4, cols: 4)
          plane.close
          expect(ffi).not_to receive(:ncvisual_from_plane)
          expect { described_class.from_plane(plane, blitter: :half) }.to raise_error(Notcurses::ClosedError, /Plane/)
        end
      end

      # ICH-789: in the :pixel branch of Internal.keeping_glyphs_whole the received plane is measured and moved with the
      # FFI on the pointer of Util.ptr_of, and the closed state is read with Plane#closed? bound to the plane: dims, yx,
      # move_rel, to_ptr and closed? redefined on the plane do not run (before, clear_cut_lefts! called to_ptr of the
      # plane).
      describe "blit :pixel su un piano ricevuto" do
        # :pixel geometry simulated as in the specs of ICH-764: ncvisual_geom resolves to :pixel and ncvisual_blit
        # leaves the plane as it is and returns its pointer.
        def pixel_blit_plane
          allow(ffi).to receive(:ncvisual_geom).and_wrap_original do |m, *args|
            rc = m.call(*args)
            args.last[:blitter] = ffi::NCBLIT_PIXEL
            args.last[:cdimy] = 16
            args.last[:cdimx] = 8
            rc
          end
          nc.stdplane.create_child(rows: 2, cols: 6) do |plane|
            saved = plane.to_ptr
            allow(ffi).to receive(:ncvisual_blit) { saved }
            yield plane
          end
        end

        it "con y: simbolico non chiama dims, yx, to_ptr né closed? ridefiniti sul piano" do
          pixel_blit_plane do |plane|
            recording_plane(plane, :to_ptr, :closed?, :dims, :yx)
            expect(visual.blit(plane: plane, blitter: :pixel, y: :center)).to equal(plane)
            expect(plane.instance_variable_get(:@user_calls)).to be_empty
          end
        end

        it "non chiama to_ptr né closed? ridefiniti sul piano nell'ensure (clear_cut_lefts!)" do
          pixel_blit_plane do |plane|
            recording_plane(plane, :to_ptr, :closed?)
            expect(visual.blit(plane: plane, blitter: :pixel)).to equal(plane)
            expect(plane.instance_variable_get(:@user_calls)).to be_empty
          end
        end

        # ICH-789: with a redefined to_ptr that returns NULL, clear_cut_lefts! in the ensure of the :pixel branch
        # received NULL (FFI::NullPointerError or a crash). The case that can crash runs in a child process.
        it "con un to_ptr singleton che restituisce NULL non lo chiama e il blit riesce" do
          script = <<~RUBY
            require "notcurses"
            Notcurses::Context.open(output: "/dev/null", termtype: "xterm-256color", suppress_banners: true,
                                    drain_input: true) do |nc|
              orig_geom = Notcurses::FFI.method(:ncvisual_geom)
              Notcurses::FFI.define_singleton_method(:ncvisual_geom) do |ctx, src, vopts, geom|
                rc = orig_geom.call(ctx, src, vopts, geom)
                geom[:blitter] = Notcurses::FFI::NCBLIT_PIXEL
                geom[:cdimy] = 16
                geom[:cdimx] = 8
                rc
              end
              nc.stdplane.create_child(rows: 2, cols: 6) do |plane|
                saved = plane.to_ptr
                Notcurses::FFI.define_singleton_method(:ncvisual_blit) { |*_args| saved }
                plane.define_singleton_method(:to_ptr) { ::FFI::Pointer::NULL }
                pixel = [255, 0, 0, 255].pack("C*")
                Notcurses::Visual.from_rgba(pixel, rows: 1, cols: 1) do |v|
                  v.blit(plane: plane, blitter: :pixel)
                end
                puts "ok"
              end
            end
          RUBY
          out, status, timed_out = NcHelpers.run_child(script, timeout: 30)
          expect(timed_out).to be(false), out
          expect(status.exitstatus).to eq(0), out
          expect(out).to include("ok")
        end
      end

      # ICH-789: moved_since, align_in! and stream_aligner read the size, the position and the closed state with the FFI
      # on the pointer of Util.ptr_of and with the bound Plane#closed?: dims, yx, move_rel, to_ptr and closed? redefined
      # on the plane do not run.
      it "moved_since, align_in! e stream_aligner non chiamano i metodi ridefiniti del piano" do
        internal = described_class.const_get(:Internal)
        nc.stdplane.create_child(rows: 30, cols: 40) do |parent|
          plane = recording_plane(parent.create_child(rows: 4, cols: 10, y: 2, x: 3),
            :to_ptr, :closed?, :dims, :yx, :move_rel)
          aligns = [Notcurses::FFI::NCALIGN_CENTER, Notcurses::FFI::NCALIGN_RIGHT]
          begin
            expect(internal.moved_since(plane, [1, 1], aligns)).to eq([1, 2])
            expect(internal.align_in!(plane, [10, 20], aligns, [0, 0])).to eq([3, 10])
            realign = visual.send(:stream_aligner, plane, internal.options(nc, plane, y: :bottom))
            realign.call(:frame)
            realign.call(:block_done)
            expect(plane.instance_variable_get(:@user_calls)).to be_empty
          ensure
            plane.close
          end
        end
      end

      # ICH-789: Internal.pixel_buffer used data.is_a?(String), data.bytesize and data.byteslice: an object that claims
      # to be a String went through and its methods ran.
      describe "pixel come String dell'utente" do
        it "i costruttori e i Visual.blit_* rifiutano un finto String senza chiamarne i metodi né il C" do
          visual # created before the spies: the after of the group closes it without calling ncvisual_from_rgba again
          fake = NcHelpers::Hostile.new(is_a?: true)
          %i[ncvisual_from_rgba ncvisual_from_rgb_packed ncvisual_from_rgb_loose ncvisual_from_bgra
            ncblit_bgrx ncblit_rgb_loose].each { |c| expect(ffi).not_to receive(c) }
          expect { described_class.from_rgba(fake, rows: 1, cols: 1) }
            .to raise_error(TypeError, "data deve essere String, non NcHelpers::Hostile")
          expect { described_class.from_rgb_packed(fake, rows: 1, cols: 1) }
            .to raise_error(TypeError, /data deve essere String/)
          expect { described_class.from_rgb_loose(fake, rows: 1, cols: 1) }
            .to raise_error(TypeError, /data deve essere String/)
          expect { described_class.from_bgra(fake, rows: 1, cols: 1) }
            .to raise_error(TypeError, /data deve essere String/)
          nc.stdplane.create_child(rows: 4, cols: 4) do |plane|
            expect { described_class.blit_rgba(fake, plane: plane, rows: 1, cols: 1) }
              .to raise_error(TypeError, /data deve essere String/)
            expect { described_class.blit_bgrx(fake, plane: plane, rows: 1, cols: 1) }
              .to raise_error(TypeError, /data deve essere String/)
            expect { described_class.blit_rgb_loose(fake, plane: plane, rows: 1, cols: 1) }
              .to raise_error(TypeError, /data deve essere String/)
            expect { described_class.blit_rgb_packed(fake, plane: plane, rows: 1, cols: 1) }
              .to raise_error(TypeError, /data deve essere String/)
          end
          expect(fake.calls).to be_empty
        end

        it "i costruttori e i Visual.blit_* accettano una sottoclasse di String senza chiamarne i metodi" do
          {
            from_rgba: [rgbw, ->(s) { described_class.from_rgba(s, rows: 4, cols: 2) { |v| expect(v.dims).to eq([4, 2]) } }],
            from_rgb_packed: [rgb, lambda do |s|
              described_class.from_rgb_packed(s, rows: 4, cols: 2) { |v| expect(v.dims).to eq([4, 2]) }
            end],
            from_rgb_loose: [rgbw, lambda do |s|
              described_class.from_rgb_loose(s, rows: 4, cols: 2) { |v| expect(v.dims).to eq([4, 2]) }
            end],
            from_bgra: [rgbw, ->(s) { described_class.from_bgra(s, rows: 4, cols: 2) { |v| expect(v.dims).to eq([4, 2]) } }]
          }.each do |name, (data, call)|
            str = NcHelpers::RecordingString.new(data)
            call.call(str)
            expect(str.calls).to be_empty, name.to_s
          end
          nc.stdplane.create_child(rows: 4, cols: 4) do |plane|
            {
              blit_rgba: [rgbw, ->(s) { described_class.blit_rgba(s, plane: plane, rows: 4, cols: 2, blitter: :ascii) }],
              blit_bgrx: [rgbw, ->(s) { described_class.blit_bgrx(s, plane: plane, rows: 4, cols: 2, blitter: :ascii) }],
              blit_rgb_loose: [rgbw, lambda do |s|
                described_class.blit_rgb_loose(s, plane: plane, rows: 4, cols: 2, blitter: :ascii)
              end],
              blit_rgb_packed: [rgb, lambda do |s|
                described_class.blit_rgb_packed(s, plane: plane, rows: 4, cols: 2, blitter: :ascii)
              end]
            }.each do |name, (data, call)|
              str = NcHelpers::RecordingString.new(data)
              call.call(str)
              expect(str.calls).to be_empty, name.to_s
            end
          end
        end
      end

      # ICH-789: from_palidx used palette.is_a?(Array), channel.is_a?(Channel) and the methods of the user channel.
      describe ".from_palidx" do
        it "rifiuta palette e canali che si dichiarano Array o Channel senza chiamarne i metodi" do
          palette = NcHelpers::Hostile.new(is_a?: true)
          expect { described_class.from_palidx("\x00".b, rows: 1, cols: 1, palette: palette) }
            .to raise_error(TypeError, "palette deve essere Array, non NcHelpers::Hostile")
          expect(palette.calls).to be_empty
          channel_fake = NcHelpers::Hostile.new(is_a?: true)
          expect { described_class.from_palidx("\x00".b, rows: 1, cols: 1, palette: [channel_fake]) }
            .to raise_error(TypeError, "palette[0] deve essere Notcurses::Channel, non NcHelpers::Hostile")
          expect(channel_fake.calls).to be_empty
        end

        it "copia una sottoclasse di Array senza chiamarne i metodi" do
          evil = recording_class(Array, %i[size each_with_index map []]).new([channel])
          described_class.from_palidx("\x00".b, rows: 1, cols: 1, palette: evil) do |v|
            expect(v.at(0, 0)).to eq(Notcurses::Pixel.rgb(10, 20, 30))
          end
          expect(evil.calls).to be_empty
        end

        it "usa una sottoclasse di Channel senza chiamarne value, palindex?, default?, rgb né alpha" do
          evil_class = recording_class(Notcurses::Channel, %i[value palindex? default? rgb alpha])
          channels = [evil_class.new(value: channel.value), evil_class.new(value: Notcurses::Channel.default.value)]
          described_class.from_palidx("\x00\x01".b, rows: 1, cols: 2, palette: channels) do |v|
            expect(v.at(0, 0)).to eq(Notcurses::Pixel.rgb(10, 20, 30))
            expect(v.at(0, 1)).to eq(Notcurses::Pixel.rgb(255, 255, 255))
          end
          expect(channels.map(&:calls)).to eq([[], []])
        end

        it "valida il valore di una sottoclasse di Channel senza chiamarne i metodi" do
          hostile = NcHelpers::Hostile.new
          bad = Class.new(Notcurses::Channel) do
            def initialize(value)
              @value = value
            end
          end.new(hostile)
          expect { described_class.from_palidx("\x00".b, rows: 1, cols: 1, palette: [bad]) }
            .to raise_error(TypeError, /value deve essere Integer/)
          expect(hostile.calls).to be_empty
        end
      end

      describe "Visual.blit_*" do
        it "rifiutano un oggetto che si dichiara Plane senza chiamarne i metodi né il C" do
          visual # created before the spies: the after of the group closes it without calling ncvisual_from_rgba again
          fake = NcHelpers::Hostile.new(nil?: false, is_a?: true)
          %i[ncvisual_from_rgba ncblit_bgrx ncblit_rgb_loose].each { |c| expect(ffi).not_to receive(c) }
          pixel_blits(fake).each do |name, call|
            expect { call.call }
              .to raise_error(TypeError, "plane deve essere Notcurses::Plane, non NcHelpers::Hostile"), name.to_s
          end
          expect(fake.calls).to be_empty
        end

        it "non chiamano context del piano: un singleton che chiude il piano non viene eseguito" do
          nc.stdplane.create_child(rows: 4, cols: 4) do |plane|
            calls = 0
            ctx = nc
            plane.define_singleton_method(:context) do
              calls += 1
              close
              ctx
            end
            allow(ffi).to receive(:ncvisual_blit).and_wrap_original do |m, *args|
              raise "ncvisual_blit con il piano chiuso" if plane.closed?
              m.call(*args)
            end
            %i[ncblit_bgrx ncblit_rgb_loose].each do |c|
              allow(ffi).to receive(c).and_wrap_original do |m, *args|
                raise "#{c} con il piano chiuso" if plane.closed?
                m.call(*args)
              end
            end
            pixel_blits(plane).each do |name, call|
              expect(call.call).to equal(plane), name.to_s
              expect(plane).not_to be_closed, name.to_s
            end
            expect(calls).to eq(0)
          end
        end
      end

      describe "#geometry" do
        it "rifiuta un oggetto che si dichiara Plane senza chiamarne i metodi né il C" do
          fake = NcHelpers::Hostile.new(nil?: false, is_a?: true)
          expect(ffi).not_to receive(:ncvisual_geom)
          expect { visual.geometry(plane: fake, blitter: :half) }
            .to raise_error(TypeError, "plane deve essere Notcurses::Plane, non NcHelpers::Hostile")
          expect(fake.calls).to be_empty
        end

        it "legge puntatore e contesto con i metodi del wrapper, senza chiamare to_ptr né context" do
          nc.stdplane.create_child(rows: 4, cols: 4) do |plane|
            saved = plane.to_ptr
            calls = []
            ctx = nc
            plane.define_singleton_method(:to_ptr) do
              calls << :to_ptr
              saved
            end
            plane.define_singleton_method(:context) do
              calls << :context
              ctx
            end
            expect(visual.geometry(plane: plane, blitter: :half).rcelly).to eq(2)
            expect(calls).to be_empty
          end
        end

        it "con un to_ptr singleton che chiude il piano: il piano resta aperto e il puntatore è quello vero" do
          nc.stdplane.create_child(rows: 4, cols: 4) do |plane|
            saved = plane.to_ptr
            hits = 0
            plane.define_singleton_method(:to_ptr) do
              hits += 1
              close if hits == 1
              saved
            end
            allow(ffi).to receive(:ncvisual_geom).and_wrap_original do |m, *args|
              raise "ncvisual_geom con il piano chiuso" if plane.closed?
              m.call(*args)
            end
            expect(visual.geometry(plane: plane, blitter: :half).rcelly).to eq(2)
            expect(hits).to eq(0)
            expect(plane).not_to be_closed
          end
        end

        it "rifiuta un transcolor che si dichiara nil senza chiamarne nil?" do
          liar = NcHelpers::Hostile.new(nil?: true, is_a?: true)
          expect { visual.geometry(transcolor: liar) }.to raise_error(TypeError, /transcolor deve essere Integer/)
          expect(liar.calls).to be_empty
        end

        it "Geometry.new e Geometry#== rifiutano oggetti che si dichiarano NcVgeom o Geometry senza chiamarli" do
          fake = NcHelpers::Hostile.new(is_a?: true)
          expect { described_class::Geometry.new(fake) }
            .to raise_error(TypeError, "geom deve essere Notcurses::FFI::NcVgeom, non NcHelpers::Hostile")
          expect(fake.calls).to be_empty
          geometry = visual.geometry(blitter: :ascii)
          liar = NcHelpers::Hostile.new(is_a?: true)
          expect(geometry == liar).to be(false)
          expect(liar.calls).to be_empty
        end
      end

      describe "#blit" do
        it "rifiuta un piano che si dichiara nil o Plane senza chiamarne i metodi né il C" do
          nc.stdplane.create_child(rows: 4, cols: 4) do |plane|
            expected = []
            fake_nil = Object.new
            fake_nil.define_singleton_method(:nil?) do
              expected << :nil?
              true
            end
            fake_nil.define_singleton_method(:to_ptr) do
              expected << :to_ptr
              plane.to_ptr
            end
            fake_plane = NcHelpers::Hostile.new(nil?: false, is_a?: true)
            expect(ffi).not_to receive(:ncvisual_blit)
            expect { visual.blit(plane: fake_nil, blitter: :ascii) }
              .to raise_error(TypeError, /plane deve essere Notcurses::Plane, non Object/)
            expect { visual.blit(plane: fake_plane, blitter: :ascii) }
              .to raise_error(TypeError, "plane deve essere Notcurses::Plane, non NcHelpers::Hostile")
            expect(expected).to be_empty
            expect(fake_plane.calls).to be_empty
          end
        end

        it "non chiama context del piano" do
          nc.stdplane.create_child(rows: 4, cols: 4) do |plane|
            calls = 0
            ctx = nc
            plane.define_singleton_method(:context) do
              calls += 1
              close
              ctx
            end
            expect(visual.blit(plane: plane, blitter: :half)).to equal(plane)
            expect(calls).to eq(0)
            expect(plane).not_to be_closed
          end
        end

        it "non chiama to_ptr del parent con child: true" do
          nc.stdplane.create_child(rows: 4, cols: 4) do |parent|
            saved = parent.to_ptr
            hits = 0
            parent.define_singleton_method(:to_ptr) do
              hits += 1
              close if hits == 1
              saved
            end
            allow(ffi).to receive(:ncvisual_blit).and_wrap_original do |m, *args|
              raise "ncvisual_blit con il parent chiuso" if parent.closed?
              m.call(*args)
            end
            child = visual.blit(plane: parent, child: true, blitter: :half)
            child.close
            expect(hits).to eq(0)
            expect(parent).not_to be_closed
          end
        end
      end

      describe "#create_plane" do
        it "rifiuta un parent che si dichiara Plane senza chiamarne i metodi né il C" do
          fake = NcHelpers::Hostile.new(nil?: false, is_a?: true)
          %i[ncplane_create ncpile_create ncvisual_blit].each { |c| expect(ffi).not_to receive(c) }
          expect { visual.create_plane(parent: fake, rows: 4, cols: 2, blitter: :ascii) }
            .to raise_error(TypeError, "plane deve essere Notcurses::Plane, non NcHelpers::Hostile")
          expect(fake.calls).to be_empty
        end

        it "non chiama context del parent" do
          nc.stdplane.create_child(rows: 4, cols: 4) do |parent|
            calls = 0
            ctx = nc
            parent.define_singleton_method(:context) do
              calls += 1
              close
              ctx
            end
            plane = visual.create_plane(parent: parent, rows: 4, cols: 2, blitter: :ascii)
            plane.close
            expect(calls).to eq(0)
            expect(parent).not_to be_closed
          end
        end

        it "non chiama to_ptr del parent" do
          nc.stdplane.create_child(rows: 4, cols: 4) do |parent|
            saved = parent.to_ptr
            hits = 0
            parent.define_singleton_method(:to_ptr) do
              hits += 1
              close if hits == 1
              saved
            end
            allow(ffi).to receive(:ncplane_create).and_wrap_original do |m, *args|
              raise "ncplane_create con il parent chiuso" if parent.closed?
              m.call(*args)
            end
            plane = visual.create_plane(parent: parent, rows: 4, cols: 2, blitter: :ascii)
            plane.close
            expect(hits).to eq(0)
            expect(parent).not_to be_closed
          end
        end
      end

      describe "#rotate" do
        it "chiama il to_f di radians prima del puntatore: chiudere il visual in to_f dà ClosedError" do
          expect(ffi).not_to receive(:ncvisual_geom)
          expect(ffi).not_to receive(:ncvisual_resize_noninterpolative)
          described_class.from_rgba(rgbw, rows: 4, cols: 2) do |v|
            rad = NcHelpers::Hostile.new({is_a?: true, real?: true, to_f: Math::PI / 2}) do |name|
              v.close if name == :to_f
            end
            expect { v.rotate(rad) }.to raise_error(Notcurses::ClosedError)
          end
        end

        it "con il visual chiuso dà ClosedError prima degli errori su radians" do
          v = described_class.from_rgba(rgbw, rows: 4, cols: 2)
          v.close
          expect { v.rotate(Object.new) }.to raise_error(Notcurses::ClosedError)
        end
      end

      describe "#stream" do
        it "chiama il to_f di timescale prima del puntatore: chiudere il visual in to_f dà ClosedError" do
          expect(ffi).not_to receive(:ncvisual_geom)
          expect(ffi).not_to receive(:ncvisual_stream)
          described_class.open(mkv) do |v|
            timescale = NcHelpers::Hostile.new({is_a?: true, real?: true, to_f: 0.01}) do |name|
              v.close if name == :to_f
            end
            expect { v.stream(timescale: timescale) { :stop } }.to raise_error(Notcurses::ClosedError)
          end
        end

        it "il messaggio di timescale usa il Float convertito senza chiamare to_s dell'argomento" do
          timescale = NcHelpers::Hostile.new({is_a?: true, real?: true, to_f: 0.0, to_s: "x"})
          described_class.open(mkv) do |v|
            expect { v.stream(timescale: timescale) { :stop } }
              .to raise_error(ArgumentError, "timescale = 0.0 deve essere > 0")
          end
          expect(timescale.calls).not_to include(:to_s)
        end

        it "tiene i controlli di stato prima di timescale: VisualError senza file, ClosedError se chiuso" do
          v = described_class.from_rgba(rgbw, rows: 4, cols: 2)
          expect { v.stream(timescale: "x") }.to raise_error(Notcurses::VisualError, /non viene da un file/)
          v.close
          expect { v.stream(timescale: "x") }.to raise_error(Notcurses::ClosedError)
        end

        it "rifiuta un piano che si dichiara Plane senza chiamarne i metodi né il C" do
          fake = NcHelpers::Hostile.new(nil?: false, is_a?: true)
          expect(ffi).not_to receive(:ncvisual_geom)
          expect(ffi).not_to receive(:ncvisual_stream)
          described_class.open(mkv) do |v|
            expect { v.stream(plane: fake, blitter: :ascii, timescale: 0.01) { :stop } }
              .to raise_error(TypeError, "plane deve essere Notcurses::Plane, non NcHelpers::Hostile")
          end
          expect(fake.calls).to be_empty
        end

        it "non chiama to_ptr del piano" do
          nc.stdplane.create_child(rows: 5, cols: 10) do |plane|
            saved = plane.to_ptr
            calls = []
            plane.define_singleton_method(:to_ptr) do
              calls << :to_ptr
              saved
            end
            described_class.open(mkv) do |v|
              expect(v.stream(plane: plane, blitter: :half, timescale: 0.01) { :stop }).to be(false)
            end
            expect(calls).to be_empty
          end
        end

        it "con un to_ptr singleton che chiude il piano: il piano resta aperto e il C usa il puntatore vero" do
          nc.stdplane.create_child(rows: 5, cols: 10) do |plane|
            saved = plane.to_ptr
            hits = 0
            plane.define_singleton_method(:to_ptr) do
              hits += 1
              close if hits == 1
              saved
            end
            allow(ffi).to receive(:ncvisual_geom).and_wrap_original do |m, *args|
              raise "ncvisual_geom con il piano chiuso" if plane.closed?
              m.call(*args)
            end
            described_class.open(mkv) do |v|
              expect(v.stream(plane: plane, blitter: :half, timescale: 0.01) { :stop }).to be(false)
            end
            expect(hits).to eq(0)
            expect(plane).not_to be_closed
          end
        end
      end

      describe "#subtitle_plane" do
        it "rifiuta un oggetto che si dichiara Plane senza chiamarne i metodi né il C" do
          fake = NcHelpers::Hostile.new(nil?: false, is_a?: true)
          expect(ffi).not_to receive(:ncvisual_subtitle_plane)
          expect { visual.subtitle_plane(fake) }
            .to raise_error(TypeError, "parent deve essere Notcurses::Plane, non NcHelpers::Hostile")
          expect(fake.calls).to be_empty
        end

        it "non chiama context del parent" do
          nc.stdplane.create_child(rows: 4, cols: 4) do |parent|
            calls = 0
            ctx = nc
            parent.define_singleton_method(:context) do
              calls += 1
              close
              ctx
            end
            expect(visual.subtitle_plane(parent)).to be_nil
            expect(calls).to eq(0)
            expect(parent).not_to be_closed
          end
        end

        it "non chiama to_ptr del parent" do
          nc.stdplane.create_child(rows: 4, cols: 4) do |parent|
            saved = parent.to_ptr
            hits = 0
            parent.define_singleton_method(:to_ptr) do
              hits += 1
              close if hits == 1
              saved
            end
            allow(ffi).to receive(:ncvisual_subtitle_plane).and_wrap_original do |m, *args|
              raise "ncvisual_subtitle_plane con il parent chiuso" if parent.closed?
              m.call(*args)
            end
            expect(visual.subtitle_plane(parent)).to be_nil
            expect(hits).to eq(0)
            expect(parent).not_to be_closed
          end
        end

        it "con il parent chiuso dà ClosedError e non chiama il C" do
          parent = nc.stdplane.create_child(rows: 4, cols: 4)
          parent.close
          expect(ffi).not_to receive(:ncvisual_subtitle_plane)
          expect { visual.subtitle_plane(parent) }.to raise_error(Notcurses::ClosedError, /Plane/)
        end
      end
    end

    # ICH-486: the blitter writes each cell on its own, like ncplane_gradient before ICH-450.
    context "su metà di un glifo largo" do
      red = [255, 0, 0, 255].pack("C*")
      blits = {
        "blit_rgba" => ->(p, x, b) { described_class.blit_rgba(red, plane: p, rows: 1, cols: 1, blitter: b, y: 0, x: x) },
        "blit_bgrx" => ->(p, x, b) { described_class.blit_bgrx(red, plane: p, rows: 1, cols: 1, blitter: b, y: 0, x: x) },
        "blit_rgb_loose" => lambda do |p, x, b|
          described_class.blit_rgb_loose(red, plane: p, rows: 1, cols: 1, blitter: b, y: 0, x: x)
        end,
        "blit_rgb_packed" => lambda do |p, x, b|
          described_class.blit_rgb_packed(red[0, 3], plane: p, rows: 1, cols: 1, blitter: b, y: 0, x: x)
        end,
        "#blit" => lambda do |p, x, b|
          described_class.from_rgba(red, rows: 1, cols: 1) { |v| v.blit(plane: p, blitter: b, y: 0, x: x) }
        end
      }
      cases = %i[ascii half quad sextant octant braille].product([2, 3])
      blits.each do |name, blit|
        it "#{name} lascia vuota l'altra metà con ogni blitter di celle (prima: \"XYZ\" nella riga sotto)" do
          cases.each do |blitter, x|
            nc.stdplane.create_child(rows: 2, cols: 4) do |p|
              p.putstr("ab漢", y: 0, x: 0)
              p.putstr("WXYZ", y: 1, x: 0)
              blit.call(p, x, blitter)
              other = (x == 2) ? 3 : 2
              expect(p.at(y: 0, x: other).egc).to eq(""), "#{blitter} x=#{x}"
              p.putstr("中", y: 0, x: 2)
              expect(p.contents(y: 1, rows: 1)).to eq("WXYZ"), "#{blitter} x=#{x}"
            end
          end
        end
      end

      it 'lo script della issue stampa "WXYZ"' do
        nc.stdplane.create_child(rows: 2, cols: 4) do |pl|
          pl.putstr("ab漢", y: 0, x: 0)
          pl.putstr("WXYZ", y: 1, x: 0)
          described_class.blit_rgba("\xff\x00\x00\xff".b, plane: pl, rows: 1, cols: 1, blitter: :ascii, y: 0, x: 2)
          pl.putstr("中", y: 0, x: 2)
          expect(pl.contents(y: 1, rows: 1)).to eq("WXYZ")
        end
      end

      it "senza glifi larghi sotto il blit disegna come prima" do
        nc.stdplane.create_child(rows: 1, cols: 4) do |p|
          p.putstr("ab漢", y: 0, x: 0)
          described_class.blit_rgba(rgba([0x11, 0x22, 0x33, 0xff]), plane: p, rows: 1, cols: 1, blitter: :ascii, y: 0, x: 1)
          expect(p.contents).to eq("a 漢")
          expect(cell(p, 0, 1)[1]).to eq(0x112233)
        end
      end

      # ICH-561: a :pixel blit shrinks the plane to the sprixel while it keeps the origin (ncplane_resize in
      # ncvisual_render_pixels, visual.c:1127) and cuts the wide glyph that lies across the new edge. In the rspec
      # process there is no pixel terminal: a simulated ncvisual_geom resolves the blitter to :pixel and a simulated
      # ncvisual_blit does the same resize as the C code. On the fake terminal (sixel and Kitty) the test is in
      # spec/integration/pty_spec.rb.
      context "con un blit :pixel che restringe il piano" do
        # 2x6 plane with a wide glyph in columns 2-3 of row 0 and second in row 1. The simulated blit shrinks it to 3
        # columns, then returns the plane or the value of during. The block receives the plane and the lambda of the
        # blit.
        def with_cut_plane(wide: "字", second: "A漢字B", during: nil)
          allow(ffi).to receive(:ncvisual_geom).and_wrap_original do |original, *args|
            rc = original.call(*args)
            # a :pixel geometry has the size of the cell in pixels: without it, check_pixel_fit! rejects the geometry
            # (ICH-750)
            args.last[:blitter] = ffi::NCBLIT_PIXEL
            args.last[:cdimy] = 16
            args.last[:cdimx] = 8
            rc
          end
          pixel = [255, 0, 0, 255].pack("C*")
          nc.stdplane.create_child(rows: 2, cols: 6) do |p|
            p.putstr("漢#{wide}ab", y: 0, x: 0)
            p.putstr(second, y: 1, x: 0)
            allow(ffi).to receive(:ncvisual_blit) do
              ffi.ncplane_resize_simple(p.to_ptr, 2, 3)
              during ? during.call(p) : p.to_ptr
            end
            yield p, -> { described_class.from_rgba(pixel, rows: 1, cols: 1) { |v| v.blit(plane: p, blitter: :pixel) } }
          end
        end

        it 'svuota la metà sinistra rimasta nell\'ultima colonna e lascia interi gli altri glifi (prima: "字")' do
          with_cut_plane do |plane, blit|
            expect(blit.call).to equal(plane)
            expect(plane.dims).to eq([2, 3])
            expect(plane.at(y: 0, x: 2).egc).to eq("")
            expect([plane.contents(y: 0, rows: 1), plane.contents(y: 1, rows: 1)]).to eq(%w[漢 A漢])
          end
        end

        # Two EGCs of 6 MB fill the egcpool (16 MiB): the wide one is cut by the blit, the other one stays. A third one
        # fits only if the wrapper releases the cut EGC from the pool; with the cell only zeroed (nccell_init without
        # nccell_release) the space would stay occupied (review of PR #56).
        it "rilascia dall'egcpool l'EGC tagliato: un altro EGC da 6 MB entra solo dopo il blit" do
          kept = NcHelpers.big_egc("a")
          with_cut_plane(wide: NcHelpers.big_egc("字"), second: kept) do |plane, blit|
            expect { plane.putstr(NcHelpers.big_egc("c"), y: 1, x: 1) }.to raise_error(Notcurses::PlaneError)
            blit.call
            expect(plane.at(y: 0, x: 2).egc).to eq("")
            plane.putstr(NcHelpers.big_egc("c"), y: 1, x: 1)
            expect(plane.at(y: 1, x: 0).egc).to eq(kept)
          end
        end

        it "svuota la metà sinistra anche se il blit solleva dopo il resize" do
          with_cut_plane(during: ->(_p) { raise "boom" }) do |plane, blit|
            expect { blit.call }.to raise_error(RuntimeError, "boom")
            expect(plane.at(y: 0, x: 2).egc).to eq("")
          end
        end

        it "non tocca un piano chiuso durante il blit" do
          closing = lambda do |p|
            p.close
            FFI::Pointer::NULL
          end
          with_cut_plane(during: closing) do |_plane, blit|
            expect { blit.call }.to raise_error(Notcurses::VisualError, /ncvisual_blit/)
          end
        end

        it "con una libreria diversa dalla 3.0.18 non legge i campi privati: la metà resta" do
          with_cut_plane do |plane, blit|
            allow(Notcurses).to receive(:lib_version_components).and_return([3, 0, 16, 0])
            blit.call
            expect(plane.at(y: 0, x: 2).egc).to eq("字")
          end
        end
      end

      # ICH-549: the check reads the glyphs on the sides of the rectangle of the blit, not all the cells of the plane
      # (before: 60x200 cells read for a 1x1 blit).
      def cell_reads
        reads = 0
        allow(ffi).to receive(:ncplane_at_yx_cell).and_wrap_original do |original, *args|
          reads += 1
          original.call(*args)
        end
        yield
        reads
      end

      it "le celle lette dipendono dall'area del blit, non dall'area del piano" do
        reads = [[4, 8], [60, 200]].map do |rows, cols|
          nc.stdplane.create_child(rows: rows, cols: cols) do |p|
            one = cell_reads { described_class.blit_rgba(red, plane: p, rows: 1, cols: 1, blitter: :ascii, y: 0, x: 0) }
            three = cell_reads do
              described_class.blit_rgba(red * 9, plane: p, rows: 3, cols: 3, blitter: :ascii, y: 0, x: 0)
            end
            whole = cell_reads do
              described_class.from_rgba(red, rows: 1, cols: 1) { |v| v.blit(plane: p, blitter: :half, scale: :stretch) }
            end
            [one, three, whole]
          end
        end
        expect(reads[0][0, 2]).to eq(reads[1][0, 2])
        expect(reads[1][0]).to be <= 4 # one row, two sides
        expect(reads[1][1]).to be <= 12
        expect(reads[1][2]).to be <= 60 * 4 # the whole plane: the rows, not the cells
      end

      # braille_blit does not touch a cell with only transparent pixels (blit.c:1203-1206): under an image with
      # transparent parts a wide glyph stays half covered also inside the rectangle, not only on the sides.
      it "il blitter :braille con pixel trasparenti non lascia metà orfane dentro il rettangolo" do
        on = [255, 0, 0, 255]
        off = [0, 0, 0, 0]
        # cells 0, 1 and 2 of the blit (4 rows x 2 columns of pixels per cell); the glyph is in cells 1 and 2
        {2 => [on, on, off], 1 => [on, off, on]}.each do |orphan, cells|
          nc.stdplane.create_child(rows: 2, cols: 5) do |p|
            p.putstr("a漢bc", y: 0, x: 0)
            p.putstr("VWXYZ", y: 1, x: 0)
            pixels = rgba(cells.flat_map { |c| [c, c] } * 4)
            described_class.blit_rgba(pixels, plane: p, rows: 4, cols: 6, blitter: :braille, y: 0, x: 0)
            expect(p.at(y: 0, x: orphan).egc).to eq(""), "cella #{orphan}"
            p.putstr("中", y: 0, x: 1)
            expect(p.contents(y: 1, rows: 1)).to eq("VWXYZ"), "cella #{orphan}"
          end
        end
      end

      # ICH-556: the :braille check inside the rectangle read each cell with ncplane_at_yx_cell (20 ms on a 60x200
      # plane). Now it looks for the wide cells in a copy of the framebuffer and asks the C code only for those.
      it "un blit :braille di un'immagine opaca senza glifi larghi legge celle che non crescono con l'area (ICH-556)" do
        reads = [[4, 8], [60, 200]].map do |rows, cols|
          nc.stdplane.create_child(rows: rows, cols: cols) do |p|
            p.putstr("x" * cols, y: rows - 1, x: 0)
            cell_reads do
              described_class.from_rgba(red, rows: 1, cols: 1) { |v| v.blit(plane: p, blitter: :braille, scale: :stretch) }
            end
          end
        end
        expect(reads[1]).to eq(reads[0])
        expect(reads[1]).to be <= 4
      end

      it "il blitter :braille trova i glifi dentro il rettangolo anche su un piano che ha fatto scroll (ICH-556)" do
        on = [255, 0, 0, 255]
        off = [0, 0, 0, 0]
        nc.stdplane.create_child(rows: 2, cols: 5) do |p|
          p.scrolling = true
          p.scrollup(lines: 1)
          expect(Notcurses::Plane.const_get(:Internals).new(p.to_ptr)[:logrow]).not_to eq(0)
          p.putstr("a漢bc", y: 0, x: 0)
          p.putstr("VWXYZ", y: 1, x: 0)
          pixels = rgba([on, on, off].flat_map { |c| [c, c] } * 4)
          described_class.blit_rgba(pixels, plane: p, rows: 4, cols: 6, blitter: :braille, y: 0, x: 0)
          expect(p.at(y: 0, x: 2).egc).to eq("")
          p.putstr("中", y: 0, x: 1)
          expect(p.contents(y: 1, rows: 1)).to eq("VWXYZ")
        end
      end

      # Review of ICH-556: the check copies the framebuffer one row at a time, in Ruby. A trap handler that shrinks the
      # plane between two rows made it read past the new framebuffer (SIGSEGV). Here the resize after the first copied
      # row acts as the trap, and the stub stops every read outside the framebuffer before the copy.
      it "il controllo :braille non legge oltre il framebuffer se il piano si rimpicciolisce fra due righe" do
        internals = Notcurses::Plane.const_get(:Internals)
        cell = Notcurses::Plane.const_get(:CELL_BYTES)
        nc.stdplane.create_child(rows: 20, cols: 20) do |p|
          outside = []
          shrunk = false
          allow_any_instance_of(FFI::Pointer).to receive(:get_bytes).and_wrap_original do |original, offset, length|
            st = internals.new(p.to_ptr)
            next original.call(offset, length) unless original.receiver.address == st[:fb].address

            size = st[:leny] * st[:lenx] * cell
            if offset + length > size
              outside << [offset, length, size]
              next "\0".b * length
            end

            bytes = original.call(offset, length)
            p.resize(1, 1) unless shrunk
            shrunk = true
            bytes
          end
          begin
            described_class.blit_rgba(red * (80 * 40), plane: p, rows: 80, cols: 40, blitter: :braille, y: 0, x: 0)
          rescue Notcurses::Error
            nil # the blit on the shrunken plane can fail: only the read matters
          end
          expect(shrunk).to be(true)
          expect(outside).to eq([])
        end
      end

      # Round 2 of the review of ICH-556: a trap that shrinks the plane between the crop of the rectangle and the first
      # copy left wide_cells without columns to read (NoMethodError). Now it goes back to the check cell by cell, and
      # the error of the blit is that of master. The TracePoint acts as the trap on the return of ncplane_dim_yx.
      it "il controllo :braille regge un piano rimpicciolito prima della prima copia (review di ICH-556)" do
        # x: 1 leaves 0 columns to read, x: 2 a negative number (round 3 of the review)
        [1, 2].each do |x|
          nc.stdplane.create_child(rows: 2, cols: 4) do |p|
            shrunk = false
            tp = TracePoint.new(:c_return) do |t|
              next unless t.method_id == :ncplane_dim_yx && !shrunk

              shrunk = true
              p.resize(2, 1)
            end
            error = nil
            tp.enable do
              described_class.blit_rgba(red * 8, plane: p, rows: 4, cols: 2, blitter: :braille, y: 0, x: x)
            rescue => e
              error = e
            end
            expect(shrunk).to be(true)
            expect(error).to be_nil.or be_a(Notcurses::Error)
          end
        end
      end

      it "il rettangolo segue y: e x: simbolici, lo scaling e la regione del visual" do
        one = ->(p, **o) { described_class.blit_rgba(red, plane: p, rows: 1, cols: 1, blitter: :ascii, **o) }
        region = lambda do |p|
          described_class.from_rgba(red * 2, rows: 1, cols: 2) { |v| v.blit(plane: p, blitter: :ascii, begx: 1, lenx: 1, x: 2) }
        end
        # text of the row with the glyph, row of the glyph, blit, cell that must stay empty
        [
          # x: :right and x: :center on planes where the column does not match the value of NCALIGN_RIGHT (3) and
          # NCALIGN_CENTER (2): without ncplane_halign the check would look at the wrong column
          ["abcde漢", 0, ->(p) { one.call(p, y: 0, x: :right) }, 5],
          ["abcde漢fghij", 0, ->(p) { one.call(p, y: 0, x: :center) }, 6],
          ["ab漢", 2, ->(p) { one.call(p, y: :bottom, x: 3) }, 2],
          ["ab漢", 0, ->(p) { one.call(p, y: 0, x: 3, scale: :stretch) }, 2],
          ["ab漢", 0, ->(p) { one.call(p, y: 0, x: 3, scale: :scale) }, 2],
          ["ab漢", 0, region, 3]
        ].each_with_index do |(text, row, blit, empty), i|
          nc.stdplane.create_child(rows: 3, cols: text.length + 1) do |p|
            p.putstr(text, y: row, x: 0)
            blit.call(p)
            expect(p.at(y: row, x: empty).egc).to eq(""), "caso #{i}"
            expect(p.at(y: row, x: 0).egc).to eq("a"), "caso #{i}"
          end
        end
      end

      it "la scrittura larga sull'ultima riga non corrompe l'heap (prima: abort di glibc)" do
        skip "serve libc_malloc_debug di glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
        script = <<~'RUBY'
          require 'notcurses'
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            red = "\xff\x00\x00\xff".b
            planes = Array.new(20) { nc.stdplane.create_child(rows: 1, cols: 4).tap { |q| q.putstr('ab漢', y: 0, x: 0) } }
            planes.each { |q| Notcurses::Visual.blit_rgba(red, plane: q, rows: 1, cols: 1, blitter: :ascii, y: 0, x: 2) }
            planes.each { |q| q.putstr('中', y: 0, x: 2) }
            planes.each(&:close)
          end
          puts 'ok'
        RUBY
        expect(NcHelpers.heap_check(script)).to eq([0, "ok\n"])
      end
    end

    describe "i blitter dei plot (:four_by_one, :eight_by_one)" do
      # Without quadrants the C code degrades them to :half; with quadrants it cuts the image.
      it "blit, geometry, create_plane, stream e i blit_* li rifiutano prima del C" do
        %i[four_by_one eight_by_one].each do |b|
          expect { visual.blit(blitter: b) }.to raise_error(ArgumentError, /blitter/)
          expect { visual.geometry(blitter: b) }.to raise_error(ArgumentError, /blitter/)
          expect { visual.create_plane(rows: 2, cols: 2, blitter: b) }.to raise_error(ArgumentError, /blitter/)
          described_class.open(mkv) { |v| expect { v.stream(blitter: b) {} }.to raise_error(ArgumentError, /blitter/) }
          nc.stdplane.create_child(rows: 4, cols: 2) do |plane|
            args = {plane: plane, rows: 4, cols: 2, blitter: b}
            expect { described_class.blit_rgba(rgbw, **args) }.to raise_error(ArgumentError, /blitter/)
            expect { described_class.blit_bgrx(rgbw, **args) }.to raise_error(ArgumentError, /blitter/)
            expect { described_class.blit_rgb_loose(rgbw, **args) }.to raise_error(ArgumentError, /blitter/)
            expect { described_class.blit_rgb_packed("\0" * 24, **args) }.to raise_error(ArgumentError, /blitter/)
          end
        end
      end
    end

    # ICH-636. The path with the C code (:pixel blit and stream on the fake terminal) is in
    # spec/integration/pty_spec.rb; here are the helpers that take the alignments away from the C code and move the
    # plane inside its area.
    describe "allineamento di un blit :pixel su un piano esistente" do
      let(:internal) { described_class.const_get(:Internal) }

      it "unalign! toglie flag e posizione degli assi simbolici e lascia quelli numerici" do
        nc.stdplane.create_child(rows: 4, cols: 10) do |plane|
          vopts = internal.options(nc, plane, y: :bottom, x: 0, blend: true)
          expect(internal.unalign!(vopts)).to eq([Notcurses::FFI::NCALIGN_BOTTOM, Notcurses::FFI::NCALIGN_UNALIGNED])
          expect([vopts[:y], vopts[:x]]).to eq([0, 0])
          expect(vopts[:flags]).to eq(Notcurses::FFI::NCVISUAL_OPTION_BLEND)
          vopts = internal.options(nc, plane, y: 0, x: :left)
          expect(internal.unalign!(vopts)).to eq([Notcurses::FFI::NCALIGN_UNALIGNED, Notcurses::FFI::NCALIGN_LEFT])
          expect([vopts[:y], vopts[:x], vopts[:flags]]).to eq([0, 0, 0])
        end
      end

      it "align_in! sposta il piano ridotto dentro l'area di prima, relativo allo spostamento già fatto" do
        nc.stdplane.create_child(rows: 10, cols: 20, y: 1, x: 1) do |parent|
          plane = parent.create_child(rows: 2, cols: 3, y: 1, x: 2)
          kid = plane.create_child(rows: 1, cols: 1, y: 1, x: 1)
          aligns = [Notcurses::FFI::NCALIGN_CENTER, Notcurses::FFI::NCALIGN_RIGHT]
          expect(internal.align_in!(plane, [4, 10], aligns, [0, 0])).to eq([1, 7])
          expect([plane.yx, kid.yx]).to eq([[2, 9], [1, 1]]) # the children follow
          expect(internal.align_in!(plane, [4, 10], aligns, [1, 7])).to eq([1, 7])
          expect(plane.yx).to eq([2, 9])
          plane.move_rel(0, -5) # a move by other code stays
          expect(internal.align_in!(plane, [6, 10], aligns, [1, 7])).to eq([2, 7])
          expect(plane.yx).to eq([3, 4])
          # a plane larger than the area stays at the start, and without symbolic axes it does not move
          expect(internal.align_in!(plane, [1, 2], aligns, [0, 0])).to eq([0, 0])
          expect(plane.yx).to eq([3, 4])
          unaligned = [Notcurses::FFI::NCALIGN_UNALIGNED] * 2
          expect(internal.align_in!(plane, [9, 9], unaligned, [4, 4])).to eq([4, 4])
          expect(plane.yx).to eq([3, 4])
        end
      end

      it "lo stream sposta il piano solo con y: o x: simbolici, relativo al frame prima" do
        nc.stdplane.create_child(rows: 10, cols: 20) do |parent|
          plane = parent.create_child(rows: 4, cols: 10, y: 2, x: 3)
          expect(visual.send(:stream_aligner, plane, internal.options(nc, plane))).to be_nil
          realign = visual.send(:stream_aligner, plane, internal.options(nc, plane, y: :bottom))
          plane.resize(1, 2) # the C code shrinks the plane to the bitmap of the frame
          realign.call(:frame)
          expect(plane.yx).to eq([5, 3])
          plane.move_rel(0, 4) # the block moves the plane between two frames
          realign.call(:block_done)
          realign.call(:frame)
          expect(plane.yx).to eq([5, 7])
          realign.call(:block_done)
          # second review of PR #80: a resize callback moves the plane inside the C code of the next frame
          plane.move_rel(1, 1)
          realign.call(:frame)
          expect(plane.yx).to eq([5, 8]) # symbolic y: back in the area; numeric x: the move stays
          plane.close
          expect { realign.call(:frame) }.not_to raise_error # closed plane: no move
        end
      end

      # Review of PR #80: a frame discarded because of a close of the visual still moved the plane.
      it "lo stream allinea il frame prima del blocco, ma non quello scartato per un close del visual" do
        nc.stdplane.create_child(rows: 4, cols: 10) do |plane|
          frame = internal.options(nc, plane)
          tspec = Notcurses::FFI::Timespec.new
          calls = []
          v = described_class.from_rgba(rgbw, rows: 4, cols: 2)
          fn = v.send(:stream_function, nc, lambda { |_p, _at|
            calls << :blocco
            :stop
          }, ->(phase) { calls << phase })
          expect(fn.call(nil, frame.to_ptr, tspec.to_ptr, nil)).to eq(1)
          expect(calls).to eq(%i[frame blocco block_done])
          calls.clear
          v.close
          expect(fn.call(nil, frame.to_ptr, tspec.to_ptr, nil)).to eq(1)
          expect(calls).to be_empty
        end
      end
    end

    # ICH-750. The check that rejects a :pixel geometry that is degenerate or wider than the plane, before the C call.
    describe "check_pixel_fit! (ICH-750)" do
      let(:internal) { described_class.const_get(:Internal) }

      def vgeom(**fields)
        geom = Notcurses::FFI::NcVgeom.new
        {rcelly: 1, rcellx: 1, rpixy: 6, rpixx: 8, cdimy: 16, cdimx: 8}.merge(fields).each do |field, value|
          geom[field] = value
        end
        geom
      end

      it "non solleva con una geometria valida e con rcellx uguale alle colonne del piano" do
        expect(internal.check_pixel_fit!(vgeom(rcelly: 4, rcellx: 10, rpixy: 64, rpixx: 80), 10)).to be_nil
        expect(internal.check_pixel_fit!(vgeom(rcelly: 2, rcellx: 3, rpixy: 32, rpixx: 24), 3)).to be_nil
      end

      it "solleva VisualError con le colonne occupate e il consiglio pxoffx: 0 se rcellx supera cols" do
        geom = vgeom(rcelly: 4, rcellx: 11, rpixy: 64, rpixx: 88)
        expect { internal.check_pixel_fit!(geom, 10) }.to raise_error(Notcurses::VisualError) do |error|
          expect(error.message).to include("il bitmap :pixel occupa 11 colonne, il piano ne ha 10", "pxoffx: 0")
        end
      end

      {
        "rcelly zero" => {rcelly: 0, rpixy: 0},
        "rcellx zero" => {rcellx: 0, rpixx: 0},
        "rpixy zero" => {rpixy: 0},
        "rpixx zero" => {rpixx: 0},
        "rpixy oltre rcelly * cdimy" => {rpixy: 17},
        "rpixx oltre rcellx * cdimx" => {rpixx: 9}
      }.each do |name, fields|
        it "solleva VisualError degenere con #{name}" do
          expect { internal.check_pixel_fit!(vgeom(**fields), 10) }
            .to raise_error(Notcurses::VisualError, /bitmap :pixel degenere/)
        end
      end
    end
  end

  context "con i quadranti (rxvt-256color, come Kitty e Ghostty)" do
    it "from_plane e as_rgba rifiutano i blitter dei plot invece di andare in SIGSEGV" do
      # On macOS notcurses does not recognize rxvt from TERM (unix_early_matches is inside #ifndef __APPLE__,
      # termdesc.c:1137-1155): without a real terminal there are no quadrants.
      skip "rxvt-256color attiva i quadranti solo fuori da macOS" if ::FFI::Platform.mac?
      # The 4x1/8x1 blitset has egcs NULL (blit.c:1279, 1282): before the fix the child died with 139.
      script = <<~'RUBY'
        require 'notcurses'
        Notcurses::Context.open(output: '/dev/null', termtype: 'rxvt-256color', suppress_banners: true,
                                drain_input: true) do |nc|
          abort 'niente quadranti' unless nc.can_quadrant?
          nc.stdplane.create_child(rows: 1, cols: 1) do |pl|
            pl.putstr(' ', y: 0, x: 0)
            [:four_by_one, :eight_by_one, Notcurses::FFI::NCBLIT_4x1, Notcurses::FFI::NCBLIT_8x1].each do |b|
              begin
                Notcurses::Visual.from_plane(pl, blitter: b)
                abort "from_plane(#{b.inspect}) non ha sollevato"
              rescue ArgumentError
              end
              begin
                pl.as_rgba(b)
                abort "as_rgba(#{b.inspect}) non ha sollevato"
              rescue ArgumentError
              end
            end
          end
        end
        puts 'ok'
      RUBY
      lib = File.expand_path("../../lib", __dir__)
      out, status = Open3.capture2e({"TERM" => "xterm-256color"}, NcHelpers::TIMEOUT, "-k", "5", "-s", "KILL", "30",
        RbConfig.ruby, "-I", lib, "-e", script, stdin_data: "")
      expect([status.exitstatus, out]).to eq([0, "ok\n"])
    end
  end

  context "quando il contesto si chiude" do
    it "i visual aperti vengono chiusi prima di notcurses_stop" do
      v = nil
      NcHelpers.open_context { v = described_class.from_rgba(rgbw, rows: 4, cols: 2) }
      expect(v).to be_closed
      expect { v.dims }.to raise_error(Notcurses::ClosedError)
      expect(v.close).to be_nil
    end
  end
end
