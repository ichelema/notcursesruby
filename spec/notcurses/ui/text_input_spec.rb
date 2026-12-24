# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../../support/nc_helpers"

RSpec.describe Notcurses::UI::TextInput do
  include_context "with a notcurses context"

  let(:app) { Notcurses::UI::App.new(nc) }

  after { app.close }

  def syn(id, **opts) = Notcurses::Input.synthesize(id, **opts)

  def key(id) = app.dispatch(syn(id))

  def type(text) = text.each_char { |c| app.dispatch(syn(c.ord)) }

  def field(cols, **opts, &block)
    row = Notcurses::UI::Container.new(app.root, direction: :horizontal, size: 1)
    described_class.new(row, size: cols, **opts, &block)
  end

  def shown(input) = input.plane.contents(y: 0, rows: 1)

  it "inserts at the cursor; arrows, Home and End move the cursor; Backspace and Delete remove characters" do
    input = field(20, text: "ac")
    expect(input.position).to eq(2)
    key(Notcurses::Key::LEFT)
    type("b")
    expect(input.text).to eq("abc")
    key(Notcurses::Key::HOME)
    type(">")
    key(Notcurses::Key::END_KEY)
    type("!")
    expect(input.text).to eq(">abc!")
    key(Notcurses::Key::BACKSPACE)
    key(Notcurses::Key::HOME)
    key(Notcurses::Key::DEL)
    expect([input.text, input.position]).to eq(["abc", 0])
    expect(key(Notcurses::Key::BACKSPACE)).to be(true) # nothing to delete, but consumed
    key(Notcurses::Key::END_KEY)
    expect(key(Notcurses::Key::DEL)).to be(true)
    expect(key(Notcurses::Key::RIGHT)).to be(true)
    expect([input.text, input.position, input.cursor]).to eq(["abc", 3, [0, 3]])
    expect(shown(input)).to eq("abc")
  end

  it "the cursor moves by grapheme: a combining mark joins the character before it, alone it is rejected" do
    input = field(20)
    expect(app.dispatch(syn(0x301))).to be(false) # at the start it would be a zero-width character
    type("e")
    app.dispatch(syn(0x301))
    expect([input.text, input.position]).to eq(["e\u0301", 1])
    type("漢")
    expect(input.cursor).to eq([0, 3])
    key(Notcurses::Key::LEFT)
    expect(input.cursor).to eq([0, 1])
    key(Notcurses::Key::BACKSPACE)
    expect(input.text).to eq("漢")
  end

  it "a keycap, which notcurses 3.0.18 splits with a piece 0 columns wide, is rejected; an emoji is not (ICH-232)" do
    keycap = "1\uFE0F\u20E3"
    expect { field(20, text: keycap) }.to raise_error(ArgumentError, /#{Regexp.escape(keycap.inspect)}/)
    input = field(20, text: "\u{1F44D}")
    expect { input.text = "a#{keycap}" }.to raise_error(ArgumentError, /#{Regexp.escape(keycap.inspect)}/)
    type("1\uFE0F")
    expect(app.dispatch(syn(0x20E3))).to be(false) # before: inserted, and drawn as "?"
    expect(input.text).to eq("\u{1F44D}1\uFE0F")
  end

  it "the text scrolls horizontally to keep the cursor visible, also with wide glyphs" do
    input = field(5)
    type("abcd")
    expect([shown(input), input.cursor]).to eq(["abcd", [0, 4]])
    type("漢字")
    expect([shown(input), input.cursor]).to eq(["漢字", [0, 4]]) # with "d" the cursor would leave the field
    key(Notcurses::Key::HOME)
    expect([shown(input), input.cursor]).to eq(["abcd", [0, 0]])
    key(Notcurses::Key::END_KEY)
    key(Notcurses::Key::BACKSPACE)
    key(Notcurses::Key::BACKSPACE)
    expect([shown(input), input.cursor]).to eq(["abcd", [0, 4]]) # shows the start again
  end

  it "a wide glyph under the cursor in the last column stays visible; in 1 column it does not hang" do
    input = field(5, text: "abcd漢")
    key(Notcurses::Key::LEFT)
    expect([shown(input), input.cursor]).to eq(["bcd漢", [0, 3]])
    expect(input.plane.at(y: 0, x: 3).egc).to eq("漢")
    type("x")
    expect([input.text, shown(input), input.cursor]).to eq(["abcdx漢", "cdx漢", [0, 3]])
    narrow = field(1, text: "a漢")
    expect(narrow.offer_input(syn(Notcurses::Key::LEFT))).to be(true) # the glyph does not fit and stays hidden
    expect([narrow.position, narrow.cursor]).to eq([1, [0, 0]])
  end

  it "inserts the typed text (eff_text), not the key without Shift of the kitty protocol" do
    input = field(10)
    app.dispatch(syn("1".ord, modifiers: [:shift], eff_text: "!")) # kitty Shift+1: id and utf8 "1"
    app.dispatch(syn(0xe8, modifiers: [:capslock], eff_text: "È"))
    expect(input.text).to eq("!È")
    expect(input.offer_input(syn(Notcurses::Key::UP))).to be(false) # empty eff_text
    expect(input.offer_input(syn(0x1b))).to be(false) # eff_text "\e": control character
    expect(input.offer_input(syn(0x09))).to be(false)
    expect(input.text).to eq("!È")
  end

  it "Enter calls the block; without a block, with Ctrl or Alt, or with the mouse the event is not consumed" do
    sent = []
    input = field(10) { |i| sent << i.text }
    type("ok")
    expect(key(Notcurses::Key::ENTER)).to be(true)
    expect(sent).to eq(["ok"])
    expect(app.dispatch(syn("A".ord, modifiers: [:ctrl]))).to be(false)
    expect(app.dispatch(syn("x".ord, modifiers: [:alt]))).to be(false)
    expect(input.offer_input(syn(Notcurses::Key::BUTTON1))).to be(false)
    expect(input.offer_input(syn("z".ord, evtype: :release))).to be(false)
    expect(input.offer_input(syn(Notcurses::Key::F01))).to be(false)
    plain = field(10)
    app.focus(plain)
    expect(key(Notcurses::Key::ENTER)).to be(false)
    expect(input.text).to eq("ok")
  end

  it "text= moves the cursor to the end; colors with and without the focus; the cursor reaches the App" do
    input = field(10, text: "x")
    input.text = "nuovo"
    expect([input.text, input.position]).to eq(%w[nuovo] + [5])
    expect { input.text = "a\nb" }.to raise_error(ArgumentError)
    expect(input.plane.base.channels).to eq(Notcurses::UI::FOCUSED_CHANNELS)
    app.focus(nil)
    expect(input.plane.base.channels).to eq(Notcurses::UI::FIELD_CHANNELS)
    expect(input).to be_focusable
  end
end
