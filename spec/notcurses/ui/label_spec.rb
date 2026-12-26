# frozen_string_literal: true

require_relative "../../support/nc_helpers"

RSpec.describe Notcurses::UI::Label do
  include_context "with a notcurses context"

  let(:app) { Notcurses::UI::App.new(nc) }

  after { app.close }

  # Row of 'rows' rows in root, to give the component rows x cols.
  def row(rows) = Notcurses::UI::Container.new(app.root, direction: :horizontal, size: rows)

  def lines(component) = Array.new(component.plane.dim_y) { |y| component.plane.contents(y: y, rows: 1) }

  it "one row of the plane for each line of the text, cut to the width; the extra lines are not visible" do
    label = described_class.new(row(2), text: "uno\nabcd漢字\ntre", size: 6)
    expect(label.plane.dims).to eq([2, 6])
    expect(lines(label)).to eq(%w[uno abcd漢]) # 字 does not fit: it would need 8 columns
    expect(label.text).to eq("uno\nabcd漢字\ntre")
    expect(label.align).to eq(:left)
    expect(label).not_to be_focusable
  end

  it "align: :center and :right align each line within the width" do
    center = described_class.new(row(1), text: "ab", align: :center, size: 6)
    right = described_class.new(row(1), text: "漢", align: :right, size: 5)
    expect(center.plane.contents(y: 0, rows: 1, x: 2, cols: 2)).to eq("ab")
    expect(center.plane.at(y: 0, x: 1).egc).to eq(" ") # base cell
    expect(right.plane.at(y: 0, x: 3).egc).to eq("漢")
  end

  it "cuts and aligns the text with a ZWJ sequence" do
    dev = [0x1F469, 0x200D, 0x1F4BB].pack("U*") # one grapheme: 2 columns
    left = described_class.new(row(1), text: "#{dev} sviluppatrice molto brava", size: 10)
    right = described_class.new(row(1), text: "#{dev}ab", align: :right, size: 10)
    expect(lines(left)).to eq(["#{dev} svilupp"])
    expect(right.plane.at(y: 0, x: 6).egc).to eq(dev)
    expect(right.plane.at(y: 0, x: 9).egc).to eq("b")
  end

  it "cuts and aligns the decomposed Hangul syllables and the text with a Prepend (ICH-795)" do
    nfd = "가나다라".unicode_normalize(:nfd) # 4 graphemes of 2 columns
    left = described_class.new(row(1), text: nfd, size: 5)
    right = described_class.new(row(1), text: "\u0600abc", align: :right, size: 10)
    expect(lines(left)).to eq(["가나".unicode_normalize(:nfd)])
    expect((7..9).map { |x| right.plane.at(y: 0, x: x).egc }).to eq(["\u0600a", "b", "c"])
  end

  it "writes with the given styles and colors; the empty background uses the same colors" do
    channels = Notcurses::Channels.rgb(255, 0, 0, 0, 0, 255)
    label = described_class.new(row(1), text: "x", styles: [:bold], channels: channels, size: 3)
    cell = label.plane.at(y: 0, x: 0)
    expect(cell.styles).to eq([:bold])
    expect(cell.channels).to eq(channels)
    expect(label.plane.base.channels).to eq(channels)
  end

  it "text= redraws; the text is a copy, and a text that is not allowed raises at once" do
    label = described_class.new(row(1), text: "prima", size: 10)
    source = +"dopo"
    label.text = source
    source << "!"
    expect(label.text).to eq("dopo")
    expect(label.plane.contents(y: 0, rows: 1)).to eq("dopo")
    ["a\tb", "a\u0001", "a\u2028", "\u0301a", "a\u200Bb", "a\xffb".b].each do |bad|
      expect { label.text = bad }.to raise_error(ArgumentError), bad.inspect
    end
    expect { label.text = :x }.to raise_error(TypeError)
    expect(label.text).to eq("dopo")
    expect { described_class.new(app.root, text: "x", align: :middle) }.to raise_error(ArgumentError)
    expect { described_class.new(app.root, text: "a\x01") }.to raise_error(ArgumentError)
    expect { described_class.new(app.root, styles: :blink) }.to raise_error(ArgumentError)
  end

  # ICH-232: Text.check! applied only the rules that Ruby sees; the keycap passed and became "?" when it was drawn.
  it 'a grapheme that notcurses 3.0.18 splits with a piece 0 columns wide (keycap) is ArgumentError (before: "?")' do
    keycap = "1\uFE0F\u20E3"
    expect { described_class.new(row(1), text: "#{keycap} ok", size: 6) }
      .to raise_error(ArgumentError, /#{Regexp.escape(keycap.inspect)}/)
    label = described_class.new(row(1), text: "\u{1F44D} ok", size: 6)
    expect(label.plane.contents(y: 0, rows: 1)).to eq("\u{1F44D} ok")
    expect { label.text = "a\n#{keycap}" }.to raise_error(ArgumentError, /#{Regexp.escape(keycap.inspect)}/)
    expect(label.text).to eq("\u{1F44D} ok")
  end

  # ICH-586: notcurses counts a lone regional indicator as 1 column wide, Ghostty and Kitty draw it 2 columns wide: the
  # layout (Text.truncate, Text.wrap) and the screen no longer agree on the columns.
  it "a lone regional indicator is ArgumentError, a flag is not" do
    lone = "\u{1F1EE}"
    flag = "\u{1F1EE}\u{1F1F9}"
    expect { described_class.new(row(1), text: "#{lone} ok", size: 6) }.to raise_error(ArgumentError, /lone regional indicator/)
    expect { described_class.new(row(1), text: "#{flag}#{lone}", size: 6) }.to raise_error(ArgumentError, /regional indicator/)
    label = described_class.new(row(1), text: "#{flag} ok", size: 6)
    expect(label.plane.contents(y: 0, rows: 1)).to eq("#{flag} ok")
    expect { label.text = "a\n#{lone}" }.to raise_error(ArgumentError, /lone regional indicator/)
    expect(label.text).to eq("#{flag} ok")
  end

  # Review of ICH-232: the check of the text before the creation loads the EGCs into the pool of the container, which is
  # not the plane where the component will write; with that pool full it raised PlaneError.
  it "a text with a long EGC is accepted even with the egcpool of the container full (before: PlaneError)" do
    big = ->(c) { "#{c}#{"\u0301" * 3_000_000}" }
    box = row(2)
    2.times { |y| box.plane.putstr(big.call("a"), y: y, x: 0) }
    label = described_class.new(box, text: big.call("b"), size: 1)
    expect(label.text).to eq(big.call("b"))
  end

  it "channels with the :highcontrast background raises at creation, even without space (ICH-291)" do
    box = Notcurses::UI::Container.new(app.root, size: 3)
    expect { described_class.new(box, text: "x", channels: 0x3000_0000) }.to raise_error(ArgumentError, /highcontrast/)
    expect(box.children).to eq([])
    full = described_class.new(box, text: "pieno", size: 3)
    expect { described_class.new(box, text: "x", size: 1, channels: 0x3000_0000) }.to raise_error(ArgumentError, /highcontrast/)
    expect(box.children).to eq([full])
    expect { app.root.layout(30, 100) }.not_to raise_error
  end

  it "closed: text= and plane raise ClosedError" do
    label = described_class.new(row(1), text: "x", size: 3)
    label.close
    expect { label.text = "y" }.to raise_error(Notcurses::ClosedError)
    expect { label.plane }.to raise_error(Notcurses::ClosedError)
  end
end
