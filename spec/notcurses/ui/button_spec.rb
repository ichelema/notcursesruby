# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../../support/nc_helpers"

RSpec.describe Notcurses::UI::Button do
  include_context "with a notcurses context"

  let(:app) { Notcurses::UI::App.new(nc) }

  after { app.close }

  def syn(id, **opts) = Notcurses::Input.synthesize(id, **opts)

  def row(rows) = Notcurses::UI::Container.new(app.root, direction: :horizontal, size: rows)

  def lines(component) = Array.new(component.plane.dim_y) { |y| component.plane.contents(y: y, rows: 1) }

  it "draws the label at the center of a colored row, with 3 spaces on each side, or fewer if the plane is narrow" do
    tall = described_class.new(row(3), "OK", size: 10) {}
    expect(lines(tall)).to eq(["", "   OK   ", ""]) # contents skips the empty cells
    expect(tall.plane.at(y: 1, x: 4).egc).to eq("O")
    expect(tall.label).to eq("OK")
    expect(tall).to be_focusable
    {8 => "   OK   ", 5 => " OK ", 2 => "OK", 1 => "O"}.each do |cols, line|
      expect(lines(described_class.new(row(1), "OK", size: cols) {})).to eq([line])
    end
  end

  it "outside the colored row shows the background of the container" do
    blue = Notcurses::Channels.rgb(255, 255, 255, 0, 0, 128)
    box = Notcurses::UI::Container.new(app.root, direction: :horizontal, size: 3, channels: blue)
    button = described_class.new(box, "OK", size: 10) {}
    nc.render
    y, x = button.plane.abs_yx
    backgrounds = [[y, x + 4], [y + 1, x], [y + 1, x + 1]].map { |cell| nc.at(*cell).channels.bg_rgb24 }
    expect(backgrounds).to eq([0x000080, 0x000080, described_class::ACTIVE_CHANNELS.bg_rgb24])
  end

  it "a drag does not repeat the click: notcurses delivers it as repeated presses of BUTTON1 (ICH-283)" do
    hits = []
    first = described_class.new(row(1), "A", size: 10) { hits << :a }
    second = described_class.new(first.parent, "B", size: 10) { hits << :b }
    y, x = first.plane.abs_yx
    bx = second.plane.abs_yx.last
    app.dispatch(syn(Notcurses::Key::BUTTON1, y: y, x: x + 1))
    app.dispatch(syn(Notcurses::Key::BUTTON1, y: y, x: x + 2)) # movement with BUTTON1 down
    app.dispatch(syn(Notcurses::Key::BUTTON1, y: y, x: x + 3))
    app.dispatch(syn(Notcurses::Key::BUTTON1, y: y, x: x + 3, evtype: :release))
    expect(hits).to eq([:a])
    app.dispatch(syn(Notcurses::Key::BUTTON1, y: y, x: x + 1)) # from A dragged onto B
    app.dispatch(syn(Notcurses::Key::BUTTON1, y: y, x: bx + 1))
    app.dispatch(syn(Notcurses::Key::BUTTON1, y: y, x: bx + 1, evtype: :release))
    expect(hits).to eq(%i[a a])
    expect(app.focused).to equal(first)
  end

  it "Enter, Space and the click with BUTTON1 call the block with the button; the other events do not" do
    pressed = []
    button = described_class.new(row(3), "Vai", size: 10) { |b| pressed << b }
    y, x = button.plane.abs_yx
    expect(app.dispatch(syn(Notcurses::Key::ENTER))).to be(true)
    expect(app.dispatch(syn(Notcurses::Key::SPACE))).to be(true)
    expect(app.dispatch(syn(Notcurses::Key::BUTTON1, y: y + 1, x: x + 1))).to be(true)
    expect(pressed).to eq([button] * 3)
    expect(app.dispatch(syn(Notcurses::Key::ENTER, modifiers: [:ctrl]))).to be(false)
    expect(app.dispatch(syn("x".ord))).to be(false)
    expect(app.dispatch(syn(Notcurses::Key::BUTTON1, y: y, x: x, evtype: :release))).to be(false)
    expect(app.dispatch(syn(Notcurses::Key::BUTTON3, y: y, x: x))).to be(false)
    expect(button.offer_input(syn(Notcurses::Key::ENTER, evtype: :release))).to be(false)
    expect(pressed.size).to eq(3)
  end

  it "with the focus uses focused_channels and underlines the label, without the focus uses channels" do
    plain = Notcurses::Channels.rgb(0, 0, 0, 200, 200, 200)
    a = described_class.new(row(1), "A", channels: plain, size: 5) {}
    b = described_class.new(row(1), "B", channels: plain, size: 5) {}
    expect(app.focused).to equal(a)
    expect(a.plane.at(y: 0, x: 2).channels).to eq(described_class::ACTIVE_CHANNELS)
    expect([1, 2, 3].map { |x| a.plane.at(y: 0, x: x).styles }).to eq([[], [:underline], []])
    expect(b.plane.at(y: 0, x: 2).channels).to eq(plain)
    app.focus(b)
    expect(a.plane.at(y: 0, x: 2).channels).to eq(plain)
    expect(a.plane.at(y: 0, x: 2).styles).to eq([])
    expect(b.plane.at(y: 0, x: 2).channels).to eq(described_class::ACTIVE_CHANNELS)
  end

  it "label= redraws and checks the label; without a block or with a label that is not allowed raises" do
    button = described_class.new(row(1), "A", size: 9) {}
    button.label = "Nuovo"
    expect(button.plane.contents(y: 0, rows: 1)).to eq("  Nuovo  ")
    expect { button.label = "a\nb" }.to raise_error(ArgumentError)
    expect { described_class.new(app.root, "x") }.to raise_error(ArgumentError, /block/)
    expect { described_class.new(app.root, nil) {} }.to raise_error(TypeError)
    expect { described_class.new(app.root, "x", focused_channels: "y") {} }.to raise_error(TypeError)
  end

  it "a keycap, which notcurses 3.0.18 splits with a piece 0 columns wide, is ArgumentError; an emoji is not (ICH-232)" do
    keycap = "1\uFE0F\u20E3"
    expect { described_class.new(row(1), keycap, size: 9) {} }.to raise_error(ArgumentError, /#{Regexp.escape(keycap.inspect)}/)
    button = described_class.new(row(1), "\u{1F44D}", size: 9) {}
    expect { button.label = keycap }.to raise_error(ArgumentError, /#{Regexp.escape(keycap.inspect)}/)
    expect(button.label).to eq("\u{1F44D}")
  end
end
