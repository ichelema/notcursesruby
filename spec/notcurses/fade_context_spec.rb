# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

RSpec.describe Notcurses::FadeContext do
  include_context "with a notcurses context"

  before { skip "the terminal does not allow fades" unless nc.can_fade? }

  def with_colored_plane
    nc.stdplane.create_child(rows: 1, cols: 5) do |p|
      p.set_fg_rgb24(0xc86432).set_bg_rgb24(0x102030)
      p.putstr("fade", y: 0, x: 0)
      yield p
    end
  end

  it "Plane#fade_context takes a snapshot of the colors; with a block returns the value of the block and frees the snapshot" do
    with_colored_plane do |p|
      kept = nil
      result = p.fade_context do |fc|
        kept = fc
        expect(fc.plane).to equal(p)
        expect(fc.iterations).to eq(200)
        :ok
      end
      expect(result).to eq(:ok)
      expect(kept).to be_closed
      fc = p.fade_context
      expect(fc).to be_a(described_class)
      expect(fc.close).to be_nil
      expect(fc.close).to be_nil
    end
  end

  it "fadeout and fadein apply the steps between the snapshot colors and black" do
    with_colored_plane do |p|
      p.fade_context do |fc|
        expect(fc.fadeout(fc.iterations)).to equal(fc)
        expect(p.at(y: 0, x: 0).channels.fg_rgb24).to eq(0)
        fc.fadein(fc.iterations / 2)
        expect(p.at(y: 0, x: 0).channels.fg_rgb).to eq([100, 50, 25])
        fc.fadein(fc.iterations)
        expect(p.at(y: 0, x: 0).channels.fg_rgb24).to eq(0xc86432)
        fc.fadeout(0)
        expect(p.at(y: 0, x: 0).channels.bg_rgb24).to eq(0x102030)
      end
    end
  end

  it "rejects steps outside the range and the use after close" do
    with_colored_plane do |p|
      fc = p.fade_context
      expect { fc.fadeout(-1) }.to raise_error(ArgumentError)
      expect { fc.fadein(fc.iterations + 1) }.to raise_error(ArgumentError)
      expect { fc.fadein(1.5) }.to raise_error(TypeError)
      fc.close
      expect { fc.fadeout(0) }.to raise_error(Notcurses::ClosedError)
    end
  end

  it "does not outlive the plane, and rejects anything that is not a Plane" do
    fc = nil
    with_colored_plane { |p| fc = p.fade_context }
    expect { fc.fadeout(0) }.to raise_error(Notcurses::ClosedError)
    fc.close
    expect { described_class.new(:plane) }.to raise_error(TypeError)
  end

  # ICH-214: ncfadectx_setup reads the colors in logical order (fade.c:38), the steps write them in physical order
  # (fade.c:122, 185)
  it "on a plane that has scrolled fades each row with its own colors (before: colors shifted by one row)" do
    nc.stdplane.create_child(rows: 3, cols: 2, vscroll: true) do |p|
      fg = -> { Array.new(3) { |y| p.at(y: y, x: 0).channels.fg_rgb24 } }
      [0x400000, 0x800000, 0xc00000].each_with_index { |rgb, y| p.set_fg_rgb24(rgb).putstr("ab", y: y, x: 0) }
      p.set_fg_rgb24(0x00c800).putstr("\ncd")
      expect(fg.call).to eq([0x800000, 0xc00000, 0x00c800])
      p.fade_context do |fc|
        expect(fc.iterations).to eq(200)
        fc.fadeout(fc.iterations / 2)
        expect(fg.call).to eq([0x400000, 0x600000, 0x006400])
        expect(p.contents).to eq("ababcd")
        # a scroll after the snapshot does not move the colors of the remaining rows; the new row takes the colors of
        # the row that scrolled out
        p.set_fg_rgb24(0x0000c8).putstr("\nef")
        fc.fadein(fc.iterations)
        expect(fg.call).to eq([0xc00000, 0x00c800, 0x800000])
      end
      expect(p.contents).to eq("abcdef")
    end
  end
end
