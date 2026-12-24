# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "tmpdir"
require_relative "../support/nc_helpers"

# Complete flows of Notcurses::Visual. The fixtures (spec/fixtures/visual/) are
# described in spec/notcurses/visual_spec.rb: rgbw.png (2x4, rows red, green,
# blue, white), frames.mkv (8x8, 4 frames red, green, blue, white) and
# raw_rgba.nut (the same 4 frames in rawvideo rgba, decoded without a copy).
RSpec.describe "Notcurses::Visual (integrazione)" do
  fixtures = File.expand_path("../fixtures/visual", __dir__)

  let(:png) { File.join(fixtures, "rgbw.png") }
  let(:mkv) { File.join(fixtures, "frames.mkv") }
  let(:raw) { File.join(fixtures, "raw_rgba.nut") }
  let(:frame_colors) { [0xff0000, 0x00ff00, 0x0000ff, 0xffffff] }

  # Background color of the cell (y, x), read with the C function.
  def bg(plane, y, x)
    c = Notcurses::FFI::NcCell.new
    Notcurses::FFI.ncplane_at_yx_cell(plane.to_ptr, y, x, c)
    Notcurses::FFI.nccell_release(plane.to_ptr, c)
    c[:channels] & 0xffffff
  end

  # [piles, planes] according to notcurses_debug
  def census(nc)
    text = nc.debug
    [text.scan(" pile *").size, text.lines.grep(/\A\d{4} off/).size]
  end

  context "con un contesto" do
    include_context "con un contesto notcurses"

    it "da pixel costruiti in Ruby a un piano esistente, poi sullo schermo" do
      pixels = Array.new(3) { |y| Array.new(4) { |x| Notcurses::Pixel.rgb(y * 100, x * 60, 7) } }
      data = pixels.flatten.map(&:value).pack("L*")
      plane = nc.stdplane.create_child(rows: 3, cols: 4, y: 1, x: 1)
      Notcurses::Visual.from_rgba(data, rows: 3, cols: 4) do |visual|
        visual.set(2, 3, Notcurses::Pixel.rgb(1, 2, 3))
        expect(visual.blit(plane: plane, blitter: :ascii)).to equal(plane)
      end
      nc.render
      expect(bg(plane, 1, 2)).to eq((100 << 16) | (120 << 8) | 7)
      expect(bg(plane, 2, 3)).to eq(0x010203) # the plane stays drawn after the visual is closed
      plane.close
    end

    it "da file: geometria, piano preparato con quella geometria, piano figlio creato dal blit" do
      before = census(nc)
      Notcurses::Visual.open(png) do |visual|
        geom = visual.geometry(blitter: :half)
        expect([geom.pixy, geom.pixx, geom.rcelly, geom.rcellx, geom.blitter]).to eq([4, 2, 2, 2, :half])

        nc.stdplane.create_child(rows: geom.rcelly, cols: geom.rcellx) do |plane|
          visual.blit(plane: plane, blitter: :half)
          expect([bg(plane, 0, 0), bg(plane, 1, 1)]).to eq([0x00ff00, 0xffffff]) # lower half of the cells
        end

        child = visual.blit(plane: nc.stdplane, child: true, blitter: :ascii, y: :bottom, x: :right)
        rows, cols = nc.stdplane.dims
        expect(child.yx).to eq([rows - 4, cols - 2])
        expect(census(nc)).to eq([before[0], before[1] + 1])
        child.close
      end
      expect(census(nc)).to eq(before)
    end

    it "una regione disegnata con scaling resta la regione chiesta" do
      Notcurses::Visual.open(png) do |visual|
        nc.stdplane.create_child(rows: 4, cols: 4) do |plane|
          visual.blit(plane: plane, blitter: :ascii, begy: 2, leny: 2, scale: :stretch)
          expect((0..3).map { |y| bg(plane, y, 3) }).to eq([0x0000ff, 0x0000ff, 0xffffff, 0xffffff])
        end
      end
    end

    it "decodifica tutti i frame di un video e li disegna uno per uno" do
      seen = []
      nc.stdplane.create_child(rows: 8, cols: 8) do |plane|
        Notcurses::Visual.open(mkv) do |video|
          loop do
            video.blit(plane: plane, blitter: :ascii)
            seen << [video.at(7, 7).to_a.take(3), bg(plane, 7, 7)]
            break unless video.decode
          end
          expect(video.decode).to be(false)
          expect(video.decode_loop).to be(false) # rewound: the first frame again
          expect(video.at(0, 0)).to eq(Notcurses::Pixel.rgb(255, 0, 0))
        end
      end
      expect(seen.map(&:last)).to eq(frame_colors)
      expect(seen.map(&:first)).to eq(frame_colors.map { |c| [c >> 16, (c >> 8) & 0xff, c & 0xff] })
    end

    it "stream con callback: un frame per chiamata, piano di notcurses distrutto alla fine" do
      before = census(nc)
      colors = []
      planes = []
      Notcurses::Visual.open(mkv) do |video|
        done = video.stream(blitter: :ascii) do |plane, deadline|
          expect(deadline).to be <= Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
          planes << plane
          colors << bg(plane, 0, 0)
        end
        expect(done).to be(true)
      end
      expect(colors).to eq(frame_colors)
      expect(planes.uniq.size).to eq(1)
      expect(planes.first).to be_closed
      expect(census(nc)).to eq(before)
    end

    it "stream in un piano dell'utente: il piano resta vivo e con l'ultimo frame" do
      nc.stdplane.create_child(rows: 8, cols: 8) do |plane|
        Notcurses::Visual.open(mkv) do |video|
          yielded = []
          video.stream(plane: plane, blitter: :ascii) { |p, _| yielded << p }
          expect(yielded).to all(equal(plane))
        end
        expect(plane).not_to be_closed
        expect(bg(plane, 0, 0)).to eq(0xffffff)
      end
    end

    it "un'eccezione nel callback ferma lo stream, esce da stream e lascia il contesto usabile" do
      before = census(nc)
      calls = 0
      Notcurses::Visual.open(mkv) do |video|
        expect do
          video.stream(blitter: :ascii) do
            calls += 1
            raise IOError, "interrotto dal callback"
          end
        end.to raise_error(IOError, "interrotto dal callback")
      end
      expect(calls).to eq(1)
      expect(census(nc)).to eq(before) # the plane created by the stream was destroyed
      expect(nc.callback_errors).to be_empty
      plane = nc.stdplane.create_child(rows: 1, cols: 1)
      expect(plane.close).to be_nil # outside the callback planes can be destroyed again
      expect(nc.render).to equal(nc)
    end

    it "dentro il callback dello stream non si chiudono il visual né i piani" do
      nc.stdplane.create_child(rows: 8, cols: 8) do |plane|
        Notcurses::Visual.open(mkv) do |video|
          expect { video.stream(plane: plane, blitter: :ascii) { video.close } }.to raise_error(Notcurses::VisualError)
          expect(video).not_to be_closed
          expect { video.stream(plane: plane, blitter: :ascii) { plane.close } }.to raise_error(Notcurses::PlaneError)
          expect(plane).not_to be_closed
        end
      end
    end

    it "create_plane e i blit di buffer: i piani creati sono del chiamante" do
      before = census(nc)
      Notcurses::Visual.open(png) do |visual|
        plane = visual.create_plane(rows: 2, cols: 2, parent: nc.stdplane, y: :center, x: :center, blitter: :half)
        expect(census(nc)).to eq([before[0], before[1] + 1])
        expect(bg(plane, 1, 0)).to eq(0xffffff)
        rgb = [0x11, 0x22, 0x33] * 4
        Notcurses::Visual.blit_rgb_packed(rgb.pack("C*"), plane: plane, rows: 2, cols: 2, blitter: :ascii)
        expect(bg(plane, 1, 1)).to eq(0x112233)
        expect(census(nc)).to eq([before[0], before[1] + 1]) # the buffer blits do not create planes
        plane.close
      end
      expect(census(nc)).to eq(before)
    end
  end

  context "ciclo di vita con il contesto" do
    it "Context#close distrugge i visual e i piani creati dai blit ancora aperti" do
      visual = nil
      planes = nil
      NcHelpers.open_context do |nc|
        visual = Notcurses::Visual.from_file(png)
        planes = [visual.blit(blitter: :ascii), visual.blit(plane: nc.stdplane, child: true, blitter: :ascii)]
      end
      expect(visual).to be_closed
      expect(planes).to all(be_closed)
      expect { visual.blit }.to raise_error(Notcurses::ClosedError)
      expect(visual.close).to be_nil
    end

    # ICH-726: an ncvisual does not use planes (visual-details.h:22-29), and drop_planes closes only the children with a
    # plane
    it "Context#drop_planes lascia aperti i visual, e Context#close li chiude" do
      # closed? is true even just because the context is closed: the example counts the destroys in the C code, and the
      # stop that must follow them (an ncvisual destroyed after notcurses_stop crashes, ffmpeg.c:735)
      events = []
      allow(Notcurses::FFI).to receive(:ncvisual_destroy).and_wrap_original do |m, ptr|
        events << [:destroy, ptr.address]
        m.call(ptr)
      end
      allow(Notcurses::FFI).to receive(:notcurses_stop).and_wrap_original do |m, ptr|
        events << [:stop]
        m.call(ptr)
      end
      pixel = nil
      video = nil
      addresses = nil
      NcHelpers.open_context do |nc|
        pixel = Notcurses::Visual.from_rgba("\xff".b * 4, rows: 1, cols: 1)
        video = Notcurses::Visual.from_file(mkv)
        addresses = [pixel, video].map { |v| v.to_ptr.address }
        child = pixel.blit(plane: nc.stdplane, child: true, blitter: :ascii)
        nc.drop_planes
        expect(child).to be_closed
        expect([pixel, video]).to all(satisfy { |v| !v.closed? })
        nc.drop_planes
        expect(pixel.blit(plane: nc.stdplane, child: true, blitter: :ascii)).not_to be_closed
        # only one decode: at the end of the video the blit aborts on master too (libswscale)
        expect(video.decode).to be(true)
        expect(video.blit(plane: nc.stdplane, child: true, blitter: :ascii)).not_to be_closed
        pixel.close
        expect(pixel).to be_closed
        expect(video).not_to be_closed
        expect(events).to eq([[:destroy, addresses[0]]])
      end
      expect(events).to eq([[:destroy, addresses[0]], [:destroy, addresses[1]], [:stop]])
      expect(video).to be_closed
      expect { video.blit }.to raise_error(Notcurses::ClosedError)
    end

    it "un visual sopravvive ai piani su cui è stato disegnato" do
      NcHelpers.open_context do |nc|
        Notcurses::Visual.open(png) do |visual|
          visual.blit(plane: nc.stdplane, child: true, blitter: :ascii).close
          expect(visual.at(3, 0)).to eq(Notcurses::Pixel.rgb(255, 255, 255))
        end
      end
    end
  end

  # ICH-748: at the end of the media avcodec_receive_frame empties the ffmpeg frame (av_frame_unref, ffmpeg.c:350;
  # avcodec.h:2411-2414) and ffmpeg_decode returns 1 (ffmpeg.c:325). Every C call that reads the frame passes its format
  # (-1) to sws_getCachedContext (ffmpeg.c:595), and libswscale makes the process abort: one case per child process,
  # with the exit status and the colors of the drawn cells (Visual#at reads the pixels of the visual, which stay, and
  # passes even without the fix).
  context "dopo la fine del media (ICH-748)" do
    # Runs body in a child process with a context nc and returns the output.
    def after_end(body)
      script = <<~RUBY
        require "notcurses"
        def bg(plane, y, x)
          c = Notcurses::FFI::NcCell.new
          Notcurses::FFI.ncplane_at_yx_cell(plane.to_ptr, y, x, c)
          Notcurses::FFI.nccell_release(plane.to_ptr, c)
          c[:channels] & 0xffffff
        end
        def colors(plane, *cells) = cells.map { |y, x| format("%06x", bg(plane, y, x)) }.join(" ")
        def pixels(visual) = (0...visual.dims[0]).flat_map { |y| (0...visual.dims[1]).map { |x| visual.at(y, x).value } }
        def to_end(visual)
          frames = 0
          frames += 1 while visual.decode
          frames
        end
        PNG = #{png.inspect}
        MKV = #{mkv.inspect}
        Notcurses::Context.open(output: "/dev/null", termtype: "xterm-256color", suppress_banners: true,
          drain_input: true) do |nc|
          #{body}
        end
        puts "uscita pulita"
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out # an abort exits with SIGABRT: exitstatus nil
      expect(out).to include("uscita pulita")
      out
    end

    # The copy is exact (equal pixels, also with the padding of the rows of frames.mkv: 8 pixels, 32 bytes) and leaves
    # the frame valid for the next blit.
    it "blit su un'immagine dopo decode false disegna l'unico frame" do
      out = after_end(<<~RUBY)
        v = Notcurses::Visual.from_file(PNG)
        puts "decode \#{v.decode}"
        before = pixels(v)
        plane = v.blit(plane: nc.stdplane, child: true, blitter: :ascii)
        puts "blit \#{colors(plane, [0, 0], [1, 1], [2, 0], [3, 1])} pixel uguali \#{pixels(v) == before}"
        puts "di nuovo \#{colors(v.blit(plane: plane, blitter: :ascii), [0, 0], [3, 1])}"
      RUBY
      expect(out).to include("decode false", "blit ff0000 00ff00 0000ff ffffff pixel uguali true",
        "di nuovo ff0000 ffffff")
    end

    it "blit su un video portato alla fine con decode disegna l'ultimo frame" do
      out = after_end(<<~RUBY)
        v = Notcurses::Visual.from_file(MKV)
        puts "frame \#{to_end(v)}"
        before = pixels(v)
        plane = v.blit(plane: nc.stdplane, child: true, blitter: :ascii)
        puts "blit \#{colors(plane, [0, 0], [7, 7])} pixel uguali \#{pixels(v) == before}"
        puts "di nuovo \#{colors(v.blit(plane: plane, blitter: :ascii), [0, 0], [7, 7])}"
      RUBY
      expect(out).to include("frame 3", "blit ffffff ffffff pixel uguali true", "di nuovo ffffff ffffff")
    end

    it "blit dopo uno stream arrivato alla fine disegna l'ultimo frame" do
      out = after_end(<<~RUBY)
        v = Notcurses::Visual.from_file(MKV)
        puts "stream \#{v.stream(plane: nc.stdplane, blitter: :ascii) { nil }}"
        puts "blit \#{colors(v.blit(plane: nc.stdplane, child: true, blitter: :ascii), [0, 0], [7, 7])}"
      RUBY
      expect(out).to include("stream true", "blit ffffff ffffff")
    end

    # Review of PR #86: inside the block the frame that the C code has just drawn is valid, but after the block the C
    # code still decodes until the end. A blit of the same visual in the block must not remove the mark of the end.
    it "blit dopo uno stream che ha disegnato lo stesso visual nel blocco" do
      out = after_end(<<~RUBY)
        v = Notcurses::Visual.from_file(MKV)
        other = nc.stdplane.create_child(rows: 8, cols: 8, y: 0, x: 10)
        done = v.stream(plane: nc.stdplane, blitter: :ascii) do
          v.blit(plane: other, blitter: :ascii)
          nil
        end
        puts "stream \#{done} blit \#{colors(v.blit(plane: nc.stdplane, child: true, blitter: :ascii), [0, 0], [7, 7])}"
      RUBY
      expect(out).to include("stream true blit ffffff ffffff")
    end

    it "uno stream dopo la fine disegna l'ultimo frame una volta e restituisce true" do
      out = after_end(<<~RUBY)
        v = Notcurses::Visual.from_file(MKV)
        to_end(v)
        plane = nc.stdplane.create_child(rows: 8, cols: 8)
        calls = 0
        done = v.stream(plane: plane, blitter: :ascii) { calls += 1; nil }
        puts "stream \#{done} \#{calls} \#{colors(plane, [0, 0], [7, 7])}"
      RUBY
      expect(out).to include("stream true 1 ffffff ffffff")
    end

    it "create_plane dopo la fine disegna l'ultimo frame" do
      out = after_end(<<~RUBY)
        v = Notcurses::Visual.from_file(MKV)
        to_end(v)
        plane = v.create_plane(rows: 8, cols: 8, parent: nc.stdplane, blitter: :ascii)
        puts "create_plane \#{colors(plane, [0, 0], [7, 7])}"
      RUBY
      expect(out).to include("create_plane ffffff ffffff")
    end

    it "resize dopo la fine ridimensiona l'ultimo frame" do
      out = after_end(<<~RUBY)
        v = Notcurses::Visual.from_file(MKV)
        to_end(v)
        v.resize(4, 4)
        puts "resize \#{v.dims.inspect} \#{colors(v.blit(plane: nc.stdplane, child: true, blitter: :ascii), [0, 0], [3, 3])}"
      RUBY
      expect(out).to include("resize [4, 4] ffffff ffffff")
    end

    # A trap handler delivered on the return of ncvisual_stream, before the wrapper leaves the method: the C code has
    # already emptied the frame with the last decode. The signal comes from a thread created in the block of the last
    # frame, which runs when the main thread goes back into the C code without the GVL.
    it "un gestore trap che fa blit al ritorno di uno stream arrivato alla fine" do
      out = after_end(<<~RUBY)
        v = Notcurses::Visual.from_file(MKV)
        drawn = nil
        trap("USR1") { drawn = v.blit(plane: nc.stdplane, child: true, blitter: :ascii) }
        killer = nil
        calls = 0
        v.stream(plane: nc.stdplane, blitter: :ascii) do
          killer = Thread.new { Process.kill("USR1", Process.pid) } if (calls += 1) == 4
          nil
        end
        killer.join
        sleep 0.01 until drawn
        puts "gestore \#{colors(drawn, [0, 0], [7, 7])}"
      RUBY
      expect(out).to include("gestore ffffff ffffff")
    end

    # Third review of PR #86: the same handler with the stream inside the block of another stream. The thread is inside
    # a callback (the outer block), but not inside a callback of the stream that has reached the end.
    it "un gestore trap che fa blit al ritorno di uno stream arrivato alla fine, dentro il blocco di un altro stream" do
      out = after_end(<<~RUBY)
        v = Notcurses::Visual.from_file(MKV)
        outer = Notcurses::Visual.from_file(MKV)
        other = nc.stdplane.create_child(rows: 8, cols: 8, y: 0, x: 10)
        drawn = nil
        trap("USR1") { drawn = v.blit(plane: nc.stdplane, child: true, blitter: :ascii) }
        outer.stream(plane: nc.stdplane, blitter: :ascii) do
          calls = 0
          killer = nil
          v.stream(plane: other, blitter: :ascii) do
            killer = Thread.new { Process.kill("USR1", Process.pid) } if (calls += 1) == 4
            nil
          end
          killer.join
          sleep 0.01 until drawn
          :stop
        end
        puts "gestore annidato \#{colors(drawn, [0, 0], [7, 7])}"
      RUBY
      expect(out).to include("gestore annidato ffffff ffffff")
    end

    # A trap handler that brings the video to the end, delivered on the return of the decode of the main thread: the
    # state that the main decode leaves must not hide the frame emptied by the handler.
    it "un gestore trap che decodifica fino alla fine durante decode, poi blit" do
      out = after_end(<<~RUBY)
        v = Notcurses::Visual.from_file(MKV)
        2.times { v.decode }
        trap("USR1") { to_end(v) }
        killer = Thread.new { Process.kill("USR1", Process.pid) } # runs when decode releases the GVL
        v.decode
        killer.join
        puts "blit \#{colors(v.blit(plane: nc.stdplane, child: true, blitter: :ascii), [0, 0], [7, 7])}"
      RUBY
      expect(out).to include("blit ffffff ffffff")
    end
  end

  # ICH-763: with rawvideo rgba ffmpeg decodes without a copy to RGBA (force_rgba, ffmpeg.c:241-243), and the pixels of
  # the visual are the buffer of the ffmpeg frame (owndata false): at the end of the media, or after a decoding error,
  # the C code frees that buffer and at/blit read freed memory. One case per child process, like ICH-748.
  context "dopo la fine del media, pixel del decoder (ICH-763)" do
    # With MALLOC_PERTURB_ the freed memory is filled with 0xa5 and GLIBC_TUNABLES removes the tcache: without the fix
    # all the 64 pixels read after the end are wrong (without these variables only the first 4).
    # Runs body in a child process with a context nc and returns the output.
    def decoder_end(body)
      script = <<~RUBY
        require "notcurses"
        def bg(plane, y, x)
          c = Notcurses::FFI::NcCell.new
          Notcurses::FFI.ncplane_at_yx_cell(plane.to_ptr, y, x, c)
          Notcurses::FFI.nccell_release(plane.to_ptr, c)
          c[:channels] & 0xffffff
        end
        def colors(plane, *cells) = cells.map { |y, x| format("%06x", bg(plane, y, x)) }.join(" ")
        def pixels(visual) = (0...visual.dims[0]).flat_map { |y| (0...visual.dims[1]).map { |x| visual.at(y, x) } }
        def hexes(pixels) = pixels.uniq.map { |p| format("%02x%02x%02x", p.r, p.g, p.b) }.join(" ")
        RAW = #{raw.inspect}
        Notcurses::Context.open(output: "/dev/null", termtype: "xterm-256color", suppress_banners: true,
          drain_input: true) do |nc|
          #{body}
        end
        puts "uscita pulita"
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 30,
        env: {"GLIBC_TUNABLES" => "glibc.malloc.tcache_count=0", "MALLOC_PERTURB_" => "165"})
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("uscita pulita")
      out
    end

    it "decode fino alla fine: i pixel sono il bianco dell'ultimo frame e il blit li disegna" do
      out = decoder_end(<<~RUBY)
        v = Notcurses::Visual.from_file(RAW)
        before = pixels(v)
        while v.decode
          before = pixels(v)
        end
        after = pixels(v)
        puts "pixel uguali \#{after == before} \#{hexes(after)}"
        plane = v.blit(plane: nc.stdplane, child: true, blitter: :ascii)
        puts "blit \#{colors(plane, [0, 0], [7, 7])}"
      RUBY
      expect(out.lines.map(&:chomp)).to include("pixel uguali true ffffff", "blit ffffff ffffff")
    end

    it "stream fino alla fine: i pixel sono bianchi e il blit li disegna" do
      out = decoder_end(<<~RUBY)
        v = Notcurses::Visual.from_file(RAW)
        puts "stream \#{v.stream(plane: nc.stdplane, blitter: :ascii) { nil }}"
        puts "pixel \#{hexes(pixels(v))}"
        plane = v.blit(plane: nc.stdplane, child: true, blitter: :ascii)
        puts "blit \#{colors(plane, [0, 0], [7, 7])}"
      RUBY
      expect(out.lines.map(&:chomp)).to include("stream true", "pixel ffffff", "blit ffffff ffffff")
    end

    # 900 bytes: header and two frames of 256 bytes plus 82 bytes of the third one; from_file decodes the red one, the
    # first decode the green one, the second decode raises VisualError on the truncated third frame (at 700 bytes
    # from_file fails, at 1000 the same error on the third frame).
    it "decode su un file troncato a metà: dopo l'errore i pixel sono l'ultimo frame buono" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "truncated.nut")
        File.binwrite(path, File.binread(raw).byteslice(0, 900))
        out = decoder_end(<<~RUBY)
          v = Notcurses::Visual.from_file(#{path.inspect})
          frames = 0
          errore = nil
          begin
            loop do
              break unless v.decode
              frames += 1
            end
          rescue Notcurses::VisualError => e
            errore = e.class
          end
          puts "frames \#{frames} errore \#{errore}"
          puts "pixel \#{hexes(pixels(v))}"
          plane = v.blit(plane: nc.stdplane, child: true, blitter: :ascii)
          puts "blit \#{colors(plane, [0, 0], [7, 7])}"
        RUBY
        expect(out.lines.map(&:chomp)).to include("frames 1 errore Notcurses::VisualError", "pixel 00ff00",
          "blit 00ff00 00ff00")
      end
    end

    it "decode_loop su un file troncato a metà: dopo l'errore i pixel sono l'ultimo frame buono" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "truncated.nut")
        File.binwrite(path, File.binread(raw).byteslice(0, 900))
        out = decoder_end(<<~RUBY)
          v = Notcurses::Visual.from_file(#{path.inspect})
          frames = 0
          errore = nil
          begin
            loop do
              break unless v.decode_loop
              frames += 1
            end
          rescue Notcurses::VisualError => e
            errore = e.class
          end
          puts "frames \#{frames} errore \#{errore}"
          puts "pixel \#{hexes(pixels(v))}"
          plane = v.blit(plane: nc.stdplane, child: true, blitter: :ascii)
          puts "blit \#{colors(plane, [0, 0], [7, 7])}"
        RUBY
        expect(out.lines.map(&:chomp)).to include("frames 1 errore Notcurses::VisualError", "pixel 00ff00",
          "blit 00ff00 00ff00")
      end
    end
  end
end
