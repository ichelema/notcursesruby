# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "tmpdir"
require_relative "../support/nc_helpers"

# Complete flows of Notcurses::Visual. The fixtures (spec/fixtures/visual/) are
# described in spec/notcurses/visual_spec.rb: rgbw.png (2x4, rows red, green,
# blue, white), frames.mkv (8x8, 4 frames red, green, blue, white) and
# raw_rgba.nut (the same 4 frames in rawvideo rgba, decoded without a copy).
RSpec.describe "Notcurses::Visual (integration)" do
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

  context "with a context" do
    include_context "with a notcurses context"

    it "from pixels built in Ruby to an existing plane, then to the screen" do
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

    it "from a file: geometry, plane prepared with that geometry, child plane created by the blit" do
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

    it "a region drawn with scaling stays the requested region" do
      Notcurses::Visual.open(png) do |visual|
        nc.stdplane.create_child(rows: 4, cols: 4) do |plane|
          visual.blit(plane: plane, blitter: :ascii, begy: 2, leny: 2, scale: :stretch)
          expect((0..3).map { |y| bg(plane, y, 3) }).to eq([0x0000ff, 0x0000ff, 0xffffff, 0xffffff])
        end
      end
    end

    it "decodes all the frames of a video and draws them one by one" do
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

    it "stream with a callback: one frame per call, the plane of notcurses destroyed at the end" do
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

    it "stream in a user plane: the plane stays alive and with the last frame" do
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

    it "an exception in the callback stops the stream, comes out of stream and leaves the context usable" do
      before = census(nc)
      calls = 0
      Notcurses::Visual.open(mkv) do |video|
        expect do
          video.stream(blitter: :ascii) do
            calls += 1
            raise IOError, "interrupted by the callback"
          end
        end.to raise_error(IOError, "interrupted by the callback")
      end
      expect(calls).to eq(1)
      expect(census(nc)).to eq(before) # the plane created by the stream was destroyed
      expect(nc.callback_errors).to be_empty
      plane = nc.stdplane.create_child(rows: 1, cols: 1)
      expect(plane.close).to be_nil # outside the callback planes can be destroyed again
      expect(nc.render).to equal(nc)
    end

    it "inside the callback of the stream neither the visual nor the planes can be closed" do
      nc.stdplane.create_child(rows: 8, cols: 8) do |plane|
        Notcurses::Visual.open(mkv) do |video|
          expect { video.stream(plane: plane, blitter: :ascii) { video.close } }.to raise_error(Notcurses::VisualError)
          expect(video).not_to be_closed
          expect { video.stream(plane: plane, blitter: :ascii) { plane.close } }.to raise_error(Notcurses::PlaneError)
          expect(plane).not_to be_closed
        end
      end
    end

    it "create_plane and the buffer blits: the planes created belong to the caller" do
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

  context "lifecycle with the context" do
    it "Context#close destroys the visuals and the planes created by the blits that are still open" do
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
    it "Context#drop_planes leaves the visuals open, and Context#close closes them" do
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

    it "a visual outlives the planes it was drawn on" do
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
  context "after the end of the media (ICH-748)" do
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
        puts "clean exit"
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out # an abort exits with SIGABRT: exitstatus nil
      expect(out).to include("clean exit")
      out
    end

    # The copy is exact (equal pixels, also with the padding of the rows of frames.mkv: 8 pixels, 32 bytes) and leaves
    # the frame valid for the next blit.
    it "blit on an image after decode false draws its only frame" do
      out = after_end(<<~RUBY)
        v = Notcurses::Visual.from_file(PNG)
        puts "decode \#{v.decode}"
        before = pixels(v)
        plane = v.blit(plane: nc.stdplane, child: true, blitter: :ascii)
        puts "blit \#{colors(plane, [0, 0], [1, 1], [2, 0], [3, 1])} pixels equal \#{pixels(v) == before}"
        puts "again \#{colors(v.blit(plane: plane, blitter: :ascii), [0, 0], [3, 1])}"
      RUBY
      expect(out).to include("decode false", "blit ff0000 00ff00 0000ff ffffff pixels equal true",
        "again ff0000 ffffff")
    end

    it "blit on a video brought to the end with decode draws the last frame" do
      out = after_end(<<~RUBY)
        v = Notcurses::Visual.from_file(MKV)
        puts "frame \#{to_end(v)}"
        before = pixels(v)
        plane = v.blit(plane: nc.stdplane, child: true, blitter: :ascii)
        puts "blit \#{colors(plane, [0, 0], [7, 7])} pixels equal \#{pixels(v) == before}"
        puts "again \#{colors(v.blit(plane: plane, blitter: :ascii), [0, 0], [7, 7])}"
      RUBY
      expect(out).to include("frame 3", "blit ffffff ffffff pixels equal true", "again ffffff ffffff")
    end

    it "blit after a stream that has reached the end draws the last frame" do
      out = after_end(<<~RUBY)
        v = Notcurses::Visual.from_file(MKV)
        puts "stream \#{v.stream(plane: nc.stdplane, blitter: :ascii) { nil }}"
        puts "blit \#{colors(v.blit(plane: nc.stdplane, child: true, blitter: :ascii), [0, 0], [7, 7])}"
      RUBY
      expect(out).to include("stream true", "blit ffffff ffffff")
    end

    # Review of PR #86: inside the block the frame that the C code has just drawn is valid, but after the block the C
    # code still decodes until the end. A blit of the same visual in the block must not remove the mark of the end.
    it "blit after a stream that drew the same visual in the block" do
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

    it "a stream after the end draws the last frame once and returns true" do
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

    it "create_plane after the end draws the last frame" do
      out = after_end(<<~RUBY)
        v = Notcurses::Visual.from_file(MKV)
        to_end(v)
        plane = v.create_plane(rows: 8, cols: 8, parent: nc.stdplane, blitter: :ascii)
        puts "create_plane \#{colors(plane, [0, 0], [7, 7])}"
      RUBY
      expect(out).to include("create_plane ffffff ffffff")
    end

    it "resize after the end resizes the last frame" do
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
    it "a trap handler that blits on the return of a stream that has reached the end" do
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
        puts "handler \#{colors(drawn, [0, 0], [7, 7])}"
      RUBY
      expect(out).to include("handler ffffff ffffff")
    end

    # Third review of PR #86: the same handler with the stream inside the block of another stream. The thread is inside
    # a callback (the outer block), but not inside a callback of the stream that has reached the end.
    it "a trap handler that blits on the return of a stream that has reached the end, inside the block of another stream" do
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
        puts "nested handler \#{colors(drawn, [0, 0], [7, 7])}"
      RUBY
      expect(out).to include("nested handler ffffff ffffff")
    end

    # A trap handler that brings the video to the end, delivered on the return of the decode of the main thread: the
    # state that the main decode leaves must not hide the frame emptied by the handler.
    it "a trap handler that decodes until the end during decode, then a blit" do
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
  context "after the end of the media, pixels of the decoder (ICH-763)" do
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
        puts "clean exit"
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 30,
        env: {"GLIBC_TUNABLES" => "glibc.malloc.tcache_count=0", "MALLOC_PERTURB_" => "165"})
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("clean exit")
      out
    end

    it "decode until the end: the pixels are the white of the last frame and the blit draws them" do
      out = decoder_end(<<~RUBY)
        v = Notcurses::Visual.from_file(RAW)
        before = pixels(v)
        while v.decode
          before = pixels(v)
        end
        after = pixels(v)
        puts "pixels equal \#{after == before} \#{hexes(after)}"
        plane = v.blit(plane: nc.stdplane, child: true, blitter: :ascii)
        puts "blit \#{colors(plane, [0, 0], [7, 7])}"
      RUBY
      expect(out.lines.map(&:chomp)).to include("pixels equal true ffffff", "blit ffffff ffffff")
    end

    it "stream until the end: the pixels are white and the blit draws them" do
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
    it "decode on a file truncated halfway: after the error the pixels are the last good frame" do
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
          puts "frames \#{frames} error \#{errore}"
          puts "pixel \#{hexes(pixels(v))}"
          plane = v.blit(plane: nc.stdplane, child: true, blitter: :ascii)
          puts "blit \#{colors(plane, [0, 0], [7, 7])}"
        RUBY
        expect(out.lines.map(&:chomp)).to include("frames 1 error Notcurses::VisualError", "pixel 00ff00",
          "blit 00ff00 00ff00")
      end
    end

    it "decode_loop on a file truncated halfway: after the error the pixels are the last good frame" do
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
          puts "frames \#{frames} error \#{errore}"
          puts "pixel \#{hexes(pixels(v))}"
          plane = v.blit(plane: nc.stdplane, child: true, blitter: :ascii)
          puts "blit \#{colors(plane, [0, 0], [7, 7])}"
        RUBY
        expect(out.lines.map(&:chomp)).to include("frames 1 error Notcurses::VisualError", "pixel 00ff00",
          "blit 00ff00 00ff00")
      end
    end
  end
end
