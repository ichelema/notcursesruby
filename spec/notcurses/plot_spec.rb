# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

RSpec.describe Notcurses::Plot do
  # Child plane of the stdplane to give to the plot.
  def new_plane(rows: 3, cols: 20) = nc.stdplane.create_child(rows: rows, cols: cols)

  # to_ptr redefined on the plane (ICH-789): it records each call and returns
  # the real pointer, so the C code does not receive freed memory and the spec
  # checks that the user method does not run.
  def watch_to_ptr(plane)
    real = plane.to_ptr
    plane.instance_variable_set(:@user_to_ptr_calls, [])
    plane.instance_variable_set(:@real_ptr, real)
    plane.singleton_class.module_eval("def to_ptr\n  @user_to_ptr_calls << :to_ptr\n  @real_ptr\nend",
      __FILE__, __LINE__ - 1)
    plane
  end

  def to_ptr_calls(plane) = plane.instance_variable_get(:@user_to_ptr_calls)

  # Raw call to ncuplot_sample/ncdplot_sample with an x already in C
  # coordinates.
  def raw_sample(plot, xc)
    if plot.type == :double
      buf = ::FFI::MemoryPointer.new(:double)
      [Notcurses::FFI.ncdplot_sample(plot.to_ptr, xc, buf), buf.read_double]
    else
      buf = ::FFI::MemoryPointer.new(:uint64)
      [Notcurses::FFI.ncuplot_sample(plot.to_ptr, xc, buf), buf.read_uint64]
    end
  end

  describe "with a shared context" do
    include_context "with a notcurses context"

    describe "creation" do
      it "takes ownership of the plane and computes blitter, slots and window" do
        plane = new_plane(cols: 20)
        plot = described_class.new(plane)
        expect(plot.type).to eq(:uint64)
        expect(plot.blitter).to eq(:half) # 8x1 without quadrants degrades to 4x1 and then to 2x1
        expect(plot.slot_count).to eq(20)
        expect(plot.window).to eq(0..0)
        expect(plot.plane).to equal(plane)
        expect(plot.context).to equal(nc)
        expect(plane).to be_widget_plane
        expect(plane.close).to be_nil # the plane belongs to the plot: close does nothing
        expect(plane).not_to be_closed
        expect(plot.inspect).to match(/Notcurses::Plot 0x/)
        plot.close
      end

      it "chooses the blitter with the fallback chain of the C code, and the C code uses the same number of slots" do
        caps = nc.capabilities
        expect(caps.quadrants? || caps.sextants? || caps.octants?).to be(false) # headless context
        expected = {default: :half, ascii: :ascii, half: :half, quad: :half, sextant: :half, octant: :half,
                    braille: :braille, pixel: :half, four_by_one: :half, eight_by_one: :half}
        expected.each do |requested, blitter|
          plot = described_class.new(new_plane(rows: 2, cols: 10), blitter: requested)
          expect(plot.blitter).to eq(blitter), "blitter #{requested}"
          expect(plot.slot_count).to eq((blitter == :braille) ? 20 : 10)
          # after a jump the C code has slotx = slot_count: C x 1 is in the window, 0 is behind it
          expect(plot.add_sample(10**12, 4)).to be(true)
          expect(raw_sample(plot, 1).first).to eq(0), "blitter #{requested}"
          expect(raw_sample(plot, 0).first).to eq(-1), "blitter #{requested}"
          plot.close
        end
      end

      it "computes the slots with range_x and label_ticks like the C code" do
        {[{range_x: 5}, :ascii, 20] => 5, [{range_x: 50}, :ascii, 20] => 20,
         [{label_ticks: true}, :ascii, 20] => 13, [{label_ticks: true}, :braille, 20] => 26,
         [{label_ticks: true, range_x: 4}, :ascii, 10] => 3}.each do |(opts, requested, cols), slots|
          plot = described_class.new(new_plane(cols: cols), blitter: requested, **opts)
          expect(plot.slot_count).to eq(slots), opts.inspect
          plot.add_sample(10**9, 1)
          expect(raw_sample(plot, 1).first).to eq(0)
          expect(raw_sample(plot, 0).first).to eq(-1)
          plot.close
        end
      end

      it "with no_degrade: rejects a blitter that is not available before the C call, without touching the plane" do
        plane = new_plane
        expect { described_class.new(plane, blitter: :quad, no_degrade: true) }
          .to raise_error(Notcurses::WidgetError, /not available/)
        expect(plane).not_to be_closed
        expect(plane).not_to be_widget_plane
        plot = described_class.new(plane, blitter: :braille, no_degrade: true)
        expect(plot.blitter).to eq(:braille)
        plot.close
      end

      it "copies the title and accepts colors, styles and flags" do
        title = +"TITOLO"
        plane = new_plane(cols: 30)
        plot = described_class.new(plane, title: title, label_ticks: true, max_channels: Notcurses::Channels.new(value: 0),
          min_channels: 0, legend_style: %i[bold], exponential: true,
          print_sample: true)
        title.replace("XXXXXX")
        plot.add_sample(0, 10)
        expect(plane.contents).to include("TITOLO")
        expect(plane.contents).not_to include("XXXXXX")
        plot.close
        plot = described_class.new(new_plane, detect_max_only: true)
        expect(plot.add_sample(3, 7)).to be(true)
        plot.close
      end

      it "validates the options before it takes the plane" do
        plane = new_plane(cols: 7)
        expect { described_class.new(plane, type: :int) }.to raise_error(ArgumentError)
        expect { described_class.new(plane, min: -1, max: 5) }.to raise_error(ArgumentError)
        expect { described_class.new(plane, min: 2**64) }.to raise_error(ArgumentError)
        expect { described_class.new(plane, min: 1.5, max: 2) }.to raise_error(TypeError)
        expect { described_class.new(plane, min: 5, max: 5) }.to raise_error(ArgumentError, /automatic domain/)
        expect { described_class.new(plane, min: 9, max: 5) }.to raise_error(ArgumentError, /< min/)
        expect { described_class.new(plane, min: 0, max: 5, detect_max_only: true) }.to raise_error(ArgumentError)
        expect { described_class.new(plane, type: :double, max: Float::NAN) }.to raise_error(ArgumentError)
        expect { described_class.new(plane, type: :double, min: "0") }.to raise_error(TypeError)
        expect { described_class.new(plane, blitter: :nessuno) }.to raise_error(ArgumentError)
        expect { described_class.new(plane, blitter: 42) }.to raise_error(ArgumentError) # outside the enum: C aborts
        expect { described_class.new(plane, range_x: -1) }.to raise_error(ArgumentError)
        expect { described_class.new(plane, title: "a\nb") }.to raise_error(ArgumentError)
        expect { described_class.new(plane, title: 7) }.to raise_error(TypeError)
        expect { described_class.new(plane, legend_style: :lampeggiante) }.to raise_error(ArgumentError)
        expect { described_class.new(plane, max_channels: "rosso") }.to raise_error(TypeError)
        expect { described_class.new(plane, exponential: 1) }.to raise_error(TypeError)
        expect { described_class.new(plane, no_degrade: nil) }.to raise_error(TypeError)
        # 7 columns with the labels: the C code would write outside the plane
        expect { described_class.new(plane, label_ticks: true) }.to raise_error(Notcurses::WidgetError, /at least 8/)
        expect(plane).not_to be_closed
        expect(plane).not_to be_widget_plane
        plane.close
        expect { described_class.new(:piano) }.to raise_error(TypeError)
        expect { described_class.new(plane) }.to raise_error(Notcurses::ClosedError)
        expect { described_class.new(nc.stdplane) }.to raise_error(Notcurses::WidgetError, /stdplane/)
      end

      it "rejects the plane of another widget" do
        plane = new_plane
        first = described_class.new(plane)
        expect { described_class.new(plane) }.to raise_error(Notcurses::WidgetError, /already belongs to a widget/)
        first.close
      end

      it "passes the chosen blitter to the C code with NODEGRADE: if the C code does not have it, it fails instead of changing the slots" do
        # fake capabilities with the quadrants: the Ruby code chooses :quad (2 slots per column), the C code does not
        # have them
        fake = instance_double(Notcurses::Capabilities, utf8?: true, braille?: true, octants?: false,
          sextants?: false, quadrants?: true, halfblocks?: true)
        allow(nc).to receive(:capabilities).and_return(fake)
        plane = new_plane
        expect { described_class.new(plane, blitter: :quad) }.to raise_error(Notcurses::WidgetError, /NULL/)
        expect(plane).to be_closed # the C code takes the plane even when it fails
      end

      it "if the C function returns NULL raises WidgetError and the plane is destroyed" do
        plane = new_plane
        ptr = plane.address_ptr
        allow(Notcurses::FFI).to receive(:ncuplot_create).and_return(::FFI::Pointer::NULL)
        expect { described_class.new(plane) }.to raise_error(Notcurses::WidgetError, /NULL/)
        expect(plane).to be_closed
        Notcurses::FFI.ncplane_destroy(ptr) # the stub has not really destroyed it
      end

      # ICH-789: initialize and pixel_plot? read dim_x and pixel_geom with Plane methods on the received plane, which
      # call to_ptr: a to_ptr redefined by the user ran. Now the sizes are direct FFI calls on Util.ptr_of.
      it "new reads dim_x with the direct FFI, without to_ptr" do
        plane = watch_to_ptr(new_plane)
        plot = described_class.new(plane)
        expect(to_ptr_calls(plane)).to be_empty
        plot.close
      end

      it "new with the pixel blitter reads pixel_geom with the direct FFI, without to_ptr" do
        plane = watch_to_ptr(new_plane)
        plot = described_class.new(plane, blitter: :pixel)
        expect(plot.blitter).to eq(:half)
        expect(to_ptr_calls(plane)).to be_empty
        plot.close
      end

      it "with the pixel blitter chosen reads cell_pixel_x with the direct FFI, without to_ptr" do
        allow(nc).to receive(:pixel_support).and_return(:kitty)
        allow(Notcurses::FFI).to receive(:ncplane_pixel_geom) do |_ptr, py, px, pcy, pcx, pmy, pmx|
          py.write_uint(0)
          px.write_uint(0)
          pcy.write_uint(2)
          pcx.write_uint(1)
          pmy.write_uint(0)
          pmx.write_uint(0)
          nil
        end
        plane = watch_to_ptr(new_plane)
        expect { described_class.new(plane, blitter: :pixel) }.to raise_error(Notcurses::WidgetError, /NULL/)
        expect(to_ptr_calls(plane)).to be_empty
      end
    end

    describe "uint64 samples" do
      it "add_sample adds, set_sample replaces, sample reads, and the window advances" do
        plot = described_class.new(new_plane, range_x: 10)
        expect(plot.add_sample(0, 3)).to be(true)
        expect(plot.add_sample(0, 4)).to be(true)
        expect(plot.sample(0)).to eq(7)
        expect(plot.set_sample(0, 1)).to be(true)
        expect(plot.sample(0)).to eq(1)
        expect(plot.add_sample(5, 2)).to be(true)
        expect(plot.window).to eq(0..5)
        expect(plot.sample(3)).to eq(0)
        expect(plot.sample(6)).to be_nil
        expect(plot.add_sample(14, 0)).to be(true)
        expect(plot.window).to eq(5..14)
        expect(plot.sample(4)).to be_nil
        expect(plot.sample(5)).to eq(2)
        plot.close
      end

      it "after a jump of the window reads the right values (3.0.18 bug F9.9)" do
        plot = described_class.new(new_plane, range_x: 10)
        expect(plot.add_sample(13, 7)).to be(true) # the C code alone would read 0
        expect(plot.sample(13)).to eq(7)
        expect(plot.add_sample(14, 5)).to be(true)
        expect(plot.sample(14)).to eq(5)
        expect(plot.add_sample(1_000, 3)).to be(true)
        expect(plot.add_sample(1_003, 2)).to be(true)
        expect([plot.sample(1_000), plot.sample(1_003), plot.sample(1_001)]).to eq([3, 2, 0])
        expect(plot.window).to eq(994..1_003)
        plot.close
      end

      it "with the fixed domain checks the right slot and returns false outside the domain (value stored)" do
        plot = described_class.new(new_plane, range_x: 10, min: 1, max: 100)
        expect(plot.add_sample(13, 50)).to be(true) # the C code alone would return -1
        expect(plot.add_sample(14, 500)).to be(false)
        expect(plot.sample(14)).to eq(500)
        expect(plot.set_sample(14, 60)).to be(true)
        expect(plot.set_sample(13, 0)).to be(false)
        expect(plot.sample(13)).to eq(0)
        plot.close
      end

      it "discards the x values behind the window without calling the C code (set_sample would write outside the buffer)" do
        plot = described_class.new(new_plane, range_x: 10)
        plot.add_sample(20, 1)
        expect(Notcurses::FFI).not_to receive(:ncuplot_set_sample)
        expect(Notcurses::FFI).not_to receive(:ncuplot_add_sample)
        expect(plot.set_sample(10, 9)).to be(false)
        expect(plot.add_sample(3, 9)).to be(false)
        expect(plot.sample(11)).to eq(0)
        plot.close
      end

      # ICH-789: check_width! and initialize read the width with FFI.ncplane_dim_x (plane.dim_x calls the same FFI
      # function): the stub makes the Ruby code see a plane of 40 columns while the C code has 20.
      it "if the window of the Ruby code were wider than the one of the C code, set_sample would not write outside the buffer" do
        plane = new_plane(cols: 20)
        allow(Notcurses::FFI).to receive(:ncplane_dim_x).and_return(40) # Ruby computes 40 slots, the C code has 20
        plot = described_class.new(plane, blitter: :ascii)
        expect(plot.slot_count).to eq(40)
        plot.add_sample(1_000, 1)
        expect(Notcurses::FFI).not_to receive(:ncuplot_set_sample)
        expect { plot.set_sample(1_000 - 30, 5) }.to raise_error(Notcurses::WidgetError, /does not match/)
        plot.close
      end

      it "accepts x up to 2^64-1 without passing negative indexes to the C code" do
        plot = described_class.new(new_plane, range_x: 10)
        expect(plot.add_sample(2**64 - 1, 9)).to be(true)
        expect(plot.sample(2**64 - 1)).to eq(9)
        expect(plot.set_sample(2**64 - 5, 4)).to be(true)
        expect(plot.sample(2**64 - 5)).to eq(4)
        expect { plot.add_sample(2**64, 1) }.to raise_error(ArgumentError)
        expect { plot.sample(-1) }.to raise_error(ArgumentError)
        expect { plot.set_sample(1.5, 1) }.to raise_error(TypeError)
        plot.close
      end

      it "validates the values and the sum" do
        plot = described_class.new(new_plane)
        expect { plot.add_sample(0, -1) }.to raise_error(ArgumentError)
        expect { plot.add_sample(0, 1.0) }.to raise_error(TypeError)
        expect { plot.set_sample(0, 2**64) }.to raise_error(ArgumentError)
        plot.set_sample(0, 2**64 - 1)
        expect { plot.add_sample(0, 1) }.to raise_error(ArgumentError, /does not fit in the type/)
        expect(plot.sample(0)).to eq(2**64 - 1)
        plot.close
      end

      # Documented 3.0.18 limit, not worked around (plot.c:298-306): it fails if a new notcurses changes it. Above the
      # limit the C conversion is undefined: "184.47P" on x86-64-v4, "0.00" on generic x86-64 (CI).
      it "with label_ticks the labels are wrong above about 1.8e17 (3.0.18 limit)" do
        {10**17 => [%w[100.00P]], 2 * 10**17 => [%w[184.47P], %w[0.00]]}.each do |value, labels|
          plot = described_class.new(new_plane, label_ticks: true, blitter: :ascii) # add_sample adds: a new plot
          plot.add_sample(0, value)
          expect(labels).to include((0...3).map { |y| plot.plane.contents(y: y, rows: 1, cols: 7) }.uniq)
          expect(plot.sample(0)).to eq(value)
          plot.close
        end
      end
    end

    describe "double samples" do
      it "uses Float and the fixed domain" do
        plot = described_class.new(new_plane, type: :double, range_x: 10, min: -5, max: 5)
        expect(plot.type).to eq(:double)
        expect(plot.add_sample(0, -2.5)).to be(true)
        expect(plot.sample(0)).to eq(-2.5)
        expect(plot.add_sample(1, 9)).to be(false)
        expect(plot.sample(1)).to eq(9.0)
        expect(plot.set_sample(1, 1)).to be(true)
        expect(plot.add_sample(30, 0.5)).to be(true)
        expect(plot.sample(30)).to eq(0.5)
        expect(plot.sample(1)).to be_nil
        expect { plot.add_sample(31, Float::INFINITY) }.to raise_error(ArgumentError)
        expect { plot.set_sample(31, Float::NAN) }.to raise_error(ArgumentError)
        expect { plot.add_sample(31, "x") }.to raise_error(TypeError)
        plot.close
      end

      # ICH-780: add_sample and set_sample read the pointer and then called the to_f of the value. A to_f that closes
      # the plot made the freed pointer reach the C code; one that shrinks the plane to 7 columns skipped check_width!,
      # and the C code wrote outside the plane. The C call must not happen: the negative expectation raises in place of
      # the C code.
      it "add_sample and set_sample call to_f before they read the pointer and check the plane" do
        value = Class.new(Numeric) do
          attr_accessor :hook

          def to_f
            hook.call
            1.0
          end
        end.new
        {add_sample: :ncdplot_add_sample, set_sample: :ncdplot_set_sample}.each do |name, c_name|
          expect(Notcurses::FFI).not_to receive(c_name)

          plot = described_class.new(new_plane(cols: 20), type: :double, label_ticks: true)
          value.hook = -> { plot.close }
          expect { plot.public_send(name, 5, value) }.to raise_error(Notcurses::ClosedError)

          plot = described_class.new(new_plane(cols: 20), type: :double, label_ticks: true)
          value.hook = -> { plot.plane.resize(3, 7) }
          expect { plot.public_send(name, 5, value) }.to raise_error(Notcurses::WidgetError, /7 columns/)
          plot.close
        end
      end

      it "a closed plot gives ClosedError before the errors of the value" do
        plot = described_class.new(new_plane, type: :double)
        plot.close
        expect { plot.add_sample(0, "x") }.to raise_error(Notcurses::ClosedError)
        expect { plot.set_sample(0, Float::NAN) }.to raise_error(Notcurses::ClosedError)
      end

      it "rejects a sum that is not finite" do
        plot = described_class.new(new_plane, type: :double)
        plot.add_sample(0, Float::MAX)
        expect { plot.add_sample(0, Float::MAX) }.to raise_error(ArgumentError, /does not fit in the type/)
        plot.close
      end
    end

    describe "resized plane" do
      it "with label_ticks rejects the samples if the plane shrinks to 7 columns (the C code would write outside it)" do
        plot = described_class.new(new_plane(cols: 20), label_ticks: true)
        expect(plot.add_sample(0, 1)).to be(true)
        plot.plane.resize(3, 7)
        expect { plot.add_sample(1, 1) }.to raise_error(Notcurses::WidgetError, /7 columns/)
        expect { plot.set_sample(1, 1) }.to raise_error(Notcurses::WidgetError)
        plot.plane.resize(3, 12)
        expect(plot.add_sample(1, 1)).to be(true)
        plot.close
      end

      # ICH-789: check_width! read the width with @plane.dim_x, a method that the user can redefine: a singleton dim_x
      # that closes the plot made the freed pointer reach the C code (SIGSEGV). Now the width is read with
      # FFI.ncplane_dim_x on the pointer of Util.ptr_of: the singleton method does not run and the C code receives a
      # live plane.
      it "check_width! measures the plane with the direct FFI, without calling dim_x (ICH-789)" do
        script = <<~'RUBY'
          require 'notcurses'
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true, drain_input: true) do |nc|
            plane = nc.stdplane.create_child(rows: 5, cols: 20)
            plot = Notcurses::Plot.new(plane, label_ticks: true)
            $plot = plot
            def plane.dim_x = ($plot.close; 30)
            puts "add_sample: #{plot.add_sample(1, 2)}"
            puts "set_sample: #{plot.set_sample(0, 1)}"
            plot.close
          end
          puts "fine"
        RUBY
        out, status, timed_out = NcHelpers.run_child(script, timeout: 30, env: {"TERM" => "xterm-256color"})
        expect(timed_out).to be(false), out
        expect(status.exitstatus).to eq(0), out
        expect(out).to include("add_sample: true", "set_sample: true", "fine")
      end
    end

    describe "closing" do
      it "close destroys the plane and the plot, is idempotent, destroy is an alias" do
        plane = new_plane
        plot = described_class.new(plane)
        before = nc.stats.planes
        expect(plot.close).to be_nil
        expect(plot).to be_closed
        expect(plane).to be_closed
        expect(nc.stats.planes).to eq(before - 1)
        expect(plot.close).to be_nil
        expect(plot.destroy).to be_nil
        expect(plot.inspect).to include("closed")
        %i[plane type blitter slot_count window to_ptr].each do |m|
          expect { plot.public_send(m) }.to raise_error(Notcurses::ClosedError), m.to_s
        end
        expect { plot.add_sample(0, 1) }.to raise_error(Notcurses::ClosedError)
        expect { plot.set_sample(0, 1) }.to raise_error(Notcurses::ClosedError)
        expect { plot.sample(0) }.to raise_error(Notcurses::ClosedError)
      end

      it "open with a block closes the plot at the end" do
        plane = new_plane
        kept = nil
        result = described_class.open(plane, type: :double) do |plot|
          kept = plot
          plot.add_sample(0, 1.5)
          :fatto
        end
        expect(result).to eq(:fatto)
        expect(kept).to be_closed
        expect(plane).to be_closed
      end

      it "drop_planes closes the plot before it destroys the planes" do
        plane = new_plane
        plot = described_class.new(plane, blitter: :braille)
        plot.add_sample(3, 3)
        nc.drop_planes
        expect(plot).to be_closed
        expect(plane).to be_closed
      end

      it "family_destroy of an ancestor refuses while the plot is open" do
        parent = new_plane(rows: 6, cols: 30)
        plot = described_class.new(parent.create_child(rows: 3, cols: 20))
        expect { parent.family_destroy }.to raise_error(Notcurses::PlaneError, /widget/)
        plot.close
        parent.family_destroy
        expect(parent).to be_closed
      end
    end
  end

  describe "closing the context" do
    it "Context#close closes the open plot before notcurses_stop" do
      plot = nil
      plane = nil
      NcHelpers.open_context do |ctx|
        plane = ctx.stdplane.create_child(rows: 3, cols: 20)
        plot = described_class.new(plane, type: :double, label_ticks: true)
        plot.add_sample(5, 2.0)
      end
      expect(plot).to be_closed
      expect(plane).to be_closed
      expect(plot.close).to be_nil
    end
  end
end
