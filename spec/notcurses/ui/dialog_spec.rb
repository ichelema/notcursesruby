# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../../support/nc_helpers"

RSpec.describe Notcurses::UI::Dialog do
  include_context "with a notcurses context"

  let(:app) { Notcurses::UI::App.new(nc) }

  after { app.close }

  def syn(id, **opts) = Notcurses::Input.synthesize(id, **opts)

  def key(id, **opts) = app.dispatch(syn(id, **opts))

  def place(component) = [component.plane.yx, component.plane.dims]

  def buttons_of(dialog) = dialog.children.last.children

  it "is centered and as wide as the text, the title and the buttons need" do
    dialog = described_class.new(app, text: "Uscire davvero?", title: "Conferma", buttons: %w[Sì No])
    expect(place(dialog)).to eq([[9, 29], [5, 22]]) # buttons 9 + 9, plus 4 columns; rows: text, empty, buttons, border
    expect(dialog.parent).to be_nil
    expect([dialog.text, dialog.buttons, dialog.title]).to eq(["Uscire davvero?", %w[Sì No], "Conferma"])
    expect(dialog.plane.contents(y: 0, rows: 1, cols: 12)).to eq("╭ Conferma ─")
    expect(buttons_of(dialog).map(&:label)).to eq(%w[Sì No])
  end

  it "a keycap, which notcurses 3.0.18 splits with a piece 0 columns wide, is ArgumentError in the text, in the title and in the buttons" do
    keycap = Regexp.escape("1\uFE0F\u20E3".inspect)
    expect { described_class.new(app, text: "1\uFE0F\u20E3") }.to raise_error(ArgumentError, /text.*#{keycap}/)
    expect { described_class.new(app, text: "ok", title: "1\uFE0F\u20E3") }.to raise_error(ArgumentError, /title.*#{keycap}/)
    expect { described_class.new(app, text: "ok", buttons: ["1\uFE0F\u20E3"]) }
      .to raise_error(ArgumentError, /buttons\[0\].*#{keycap}/)
    dialog = described_class.new(app, text: "\u{1F44D}", buttons: ["\u{1F44D}"])
    expect([dialog.text, dialog.buttons]).to eq(["\u{1F44D}", ["\u{1F44D}"]])
  end

  it "each button has space for the whole label; equal labels divide the row into equal parts (ICH-293)" do
    {["Save", "Don't save", "Cancel"] => 45, %w[A B Longest] => 34}.each do |labels, width|
      dialog = described_class.new(app, text: "Save?", buttons: labels)
      buttons = buttons_of(dialog)
      expect(dialog.plane.dim_x).to eq(width)
      expect(buttons.map { |b| b.plane.contents(y: 0, rows: 1).strip }).to eq(labels)
      expect(buttons.zip(labels)).to all(satisfy { |b, l| b.plane.dim_x >= Notcurses.strwidth(l) + 6 })
      expect(buttons.map(&:label)).to eq(labels)
      dialog.close
    end
    even = described_class.new(app, text: "una riga di testo piuttosto lunga", buttons: %w[A B C])
    expect(buttons_of(even).map { |b| b.plane.dim_x }.minmax.then { |lo, hi| hi - lo }).to be <= 1
  end

  it "with at least one column per button each button stays visible and the focus does not change (ICH-460)" do
    dialog = described_class.new(app, text: "Delete?", buttons: %w[No Yes])
    first = buttons_of(dialog).first
    dialog.place(24, 4) # the row of the buttons has 2 columns
    expect(buttons_of(dialog)).to all(be_visible)
    expect(buttons_of(dialog).map { |b| b.plane.dim_x }).to eq([1, 1])
    expect(app.focused).to equal(first)
    dialog.close
    [%w[No Yes], ["No", "Yes, delete all the files now"], %w[Salva Annulla Aiuto], %w[A B Longest]].each do |labels|
      dialog = described_class.new(app, text: "Delete?", buttons: labels)
      buttons = buttons_of(dialog)
      (labels.size + 2..dialog.plane.dim_x).reverse_each do |cols| # border: 2 columns
        dialog.place(24, cols)
        widths = buttons.map { |b| b.visible? ? b.plane.dim_x : 0 }
        expect([widths.min.positive?, widths.sum, app.focused]).to eq([true, cols - 2, buttons.first]), "#{labels} at #{cols}"
      end
      dialog.close
    end
    row = Notcurses::UI::Container.new(app.root, direction: :horizontal, size: 1)
    narrow = Notcurses::UI::Label.new(row, text: "x", weight: 7)
    Notcurses::UI::Label.new(row, text: "y", weight: 8)
    row.layout(1, 2)
    expect(narrow).not_to be_visible # the other containers divide the space as before
  end

  it "on a narrow terminal the text wraps at the words and the dialog stays inside the screen" do
    dialog = described_class.new(app, text: "uno due tre quattro cinque sei")
    dialog.place(24, 14)
    expect(place(dialog)).to eq([[8, 0], [8, 14]])
    body = dialog.children.first
    expect(body.text).to eq("uno due\ntre\nquattro\ncinque sei") # wrapped at 10 columns (14 minus border and margins)
    dialog.place(3, 10)
    expect(place(dialog)).to eq([[0, 0], [3, 10]])
  end

  it "measures and wraps the text with a ZWJ sequence" do
    dev = [0x1F469, 0x200D, 0x1F4BB].pack("U*") # one grapheme: 2 columns
    dialog = described_class.new(app, text: "#{dev}abc de", buttons: ["K"])
    expect(dialog.plane.dims).to eq([5, 12]) # text 8 + 4 columns
    dialog.place(24, 9)
    expect(dialog.children.first.text).to eq("#{dev}abc\nde") # wrapped at 5 columns: the first word takes 5
  end

  it "takes the focus, Tab stays inside and the mouse outside the dialog does not reach the components below" do
    under = Notcurses::UI::Button.new(app.root, "Sotto", size: 3) {}
    expect(app.focused).to equal(under)
    dialog = described_class.new(app, text: "Scegli", buttons: %w[A B])
    a, b = buttons_of(dialog)
    expect(app.focused).to equal(a)
    expect(Array.new(3) { key(Notcurses::Key::TAB) && app.focused }).to eq([b, a, b])
    expect { app.focus(under) }.to raise_error(ArgumentError, /modal/)
    expect(app.component_at(1, 1)).to be_nil
    expect(key(Notcurses::Key::BUTTON1, y: 1, x: 1)).to be(false)
    expect(app.focused).to equal(b)
    y, x = dialog.plane.abs_yx
    expect(app.component_at(y, x)).to equal(dialog)
  end

  it "a button closes the dialog and then calls the block with the label; the focus returns where it was" do
    under = Notcurses::UI::Button.new(app.root, "Sotto", size: 3) {}
    choices = []
    dialog = described_class.new(app, text: "Scegli", buttons: %w[A B]) do |choice|
      choices << [choice, dialog.closed?, app.focused]
    end
    key(Notcurses::Key::TAB)
    expect(key(Notcurses::Key::ENTER)).to be(true)
    expect(choices).to eq([["B", true, under]])
    expect(app.focused).to equal(under)
  end

  it "Esc closes the dialog with nil; close closes it without the block and is idempotent" do
    choices = []
    described_class.new(app, text: "x") { |c| choices << c }
    expect(key(Notcurses::Key::ESC)).to be(true)
    expect(choices).to eq([nil])
    quiet = described_class.new(app, text: "y") { |c| choices << c }
    expect(quiet.close).to be_nil
    expect(quiet.close).to be_nil
    expect(choices).to eq([nil])
    expect(app.focused).to be_nil
  end

  it "nested dialogs: when the top one is closed, the focus returns to the dialog below" do
    first = described_class.new(app, text: "primo", buttons: %w[A B])
    key(Notcurses::Key::TAB)
    b = buttons_of(first).last
    second = described_class.new(app, text: "secondo")
    expect(app.focused).to equal(buttons_of(second).first)
    key(Notcurses::Key::ESC)
    expect(second).to be_closed
    expect(app.focused).to equal(b)
    expect(first).not_to be_closed
  end

  it "a component added below while the dialog is open stays below the dialog" do
    dialog = described_class.new(app, text: "sopra")
    filler = Notcurses::UI::Label.new(app.root, text: "riempitivo")
    y, x = dialog.plane.abs_yx
    expect(app.component_at(y, x)).to equal(dialog)
    expect(nc.top.descendant_of?(dialog.plane) || nc.top.equal?(dialog.plane)).to be(true)
    expect(filler).to be_visible
  end

  it "App#close closes the open dialogs; the resize centers them again" do
    dialog = described_class.new(app, text: "centro")
    allow(nc).to receive(:refresh).and_return([30, 100])
    app.on_resize { app.stop }
    app.post { Process.kill("WINCH", Process.pid) }
    app.after(5) { app.stop }
    app.run
    expect(place(dialog)).to eq([[12, 43], [5, 13]]) # as wide as the button: "OK" + 7, plus 4
    app.close
    expect(dialog).to be_closed
  end

  it "if a child raises at creation the dialog is closed and the focus returns where it was (ICH-291)" do
    under = Notcurses::UI::Button.new(app.root, "Sotto", size: 3) {}
    expect { described_class.new(app, text: "Sicuro?", channels: 0x3000_0000) }.to raise_error(ArgumentError, /highcontrast/)
    expect(app.focused).to equal(under)
    allow(Notcurses::UI::Button).to receive(:new).and_raise(ArgumentError, "broken button")
    expect { described_class.new(app, text: "Sicuro?") }.to raise_error(ArgumentError, "broken button")
    expect(app.focused).to equal(under)
    expect { app.focus(under) }.not_to raise_error
    expect(app.component_at(1, 1)).to equal(under)
    allow(nc).to receive(:refresh).and_return([30, 100])
    app.on_resize { app.stop }
    app.post { Process.kill("WINCH", Process.pid) }
    app.after(5) { app.stop }
    expect(app.run).to eq(:stop)
    expect(key(Notcurses::Key::ENTER)).to be(true) # Enter reaches the button below again
    app.focus(nil)
    expect { described_class.new(app, text: "Sicuro?") }.to raise_error(ArgumentError, "broken button")
    expect(app.focused).to be_nil # no focus before, no focus after
    Notcurses::UI::Label.new(app.root, text: "x", size: 1).close # the layout after the close keeps the focus(nil)
    expect(app.focused).to be_nil
  end

  it "a resize that hides the buttons and then shows them gives the focus back; Esc and Enter arrive (ICH-292)" do
    [[Notcurses::Key::ESC, nil], [Notcurses::Key::ENTER, "Yes"]].each do |id, choice|
      choices = []
      dialog = described_class.new(app, text: "Quit?", buttons: %w[Yes No]) { |c| choices << c }
      sizes = [[2, 80], [24, 80]]
      allow(nc).to receive(:refresh) { sizes.shift || [24, 80] }
      seen = :none
      app.on_resize do |rows, _cols|
        next unless rows == 24

        seen = app.focused
        app.stop
      end
      app.post { Process.kill("WINCH", Process.pid) }
      app.after(0.2) { Process.kill("WINCH", Process.pid) }
      app.after(5) { app.stop }
      app.run
      expect([seen, app.focused]).to all(equal(buttons_of(dialog).first))
      expect(key(id)).to be(true)
      expect([dialog.closed?, choices]).to eq([true, [choice]])
    end
  end

  # Two resizes during run (small rows, then 24); the block runs at small rows.
  def shrink_and_restore(small = 2)
    sizes = [[small, 80], [24, 80]]
    allow(nc).to receive(:refresh) { sizes.shift || [24, 80] }
    app.on_resize do |rows, _cols|
      yield if rows == small
      app.stop if rows == 24
    end
    app.post { Process.kill("WINCH", Process.pid) }
    app.after(0.2) { Process.kill("WINCH", Process.pid) }
    app.after(5) { app.stop }
    app.run
  end

  it "the focus returns after the resize even if the dialog closes on a small terminal (ICH-292)" do
    Notcurses::UI::Label.new(app.root, text: "x", size: 2)
    Notcurses::UI::TextInput.new(app.root, size: 1)
    under = Notcurses::UI::TextInput.new(app.root, size: 1)
    app.focus(under)
    described_class.new(app, text: "Quit?", buttons: %w[Yes No])
    shrink_and_restore { key(Notcurses::Key::ESC) }
    expect(app.focused).to equal(under) # the previous one, not the first candidate
  end

  it "the focus returns after the resize even if the dialog opens on a small terminal (ICH-292)" do
    Notcurses::UI::Label.new(app.root, text: "x", size: 2)
    Notcurses::UI::TextInput.new(app.root, size: 1)
    under = Notcurses::UI::TextInput.new(app.root, size: 1)
    app.focus(under)
    choices = []
    dialog = nil
    shrink_and_restore do
      allow(nc).to receive(:dims).and_return([2, 80])
      dialog = described_class.new(app, text: "Quit?", buttons: %w[Yes No]) { |c| choices << c }
    end
    expect(app.focused).to equal(buttons_of(dialog).first)
    expect(key(Notcurses::Key::ENTER)).to be(true)
    expect(choices).to eq(["Yes"])
    expect(app.focused).to equal(under) # on close the one from before the resize returns
  end

  it "the focus returns after the resize even if a button of the dialog had it on a small terminal (ICH-292)" do
    Notcurses::UI::Label.new(app.root, text: "x", size: 4)
    Notcurses::UI::TextInput.new(app.root, size: 1)
    second = Notcurses::UI::TextInput.new(app.root, size: 1)
    app.focus(second)
    shrink_and_restore(4) do
      allow(nc).to receive(:dims).and_return([4, 80])
      dialog = described_class.new(app, text: "Quit?")
      expect(app.focused).to equal(buttons_of(dialog).first) # the button is visible at 4 rows
      key(Notcurses::Key::ESC)
    end
    expect(app.focused).to equal(second)
  end

  it "a dialog opened on a small terminal takes the focus when the resize shows the buttons (ICH-461)" do
    Notcurses::UI::Label.new(app.root, text: "x", size: 1) # no focusable component below
    choices = []
    dialog = nil
    shrink_and_restore do
      allow(nc).to receive(:dims).and_return([2, 80])
      dialog = described_class.new(app, text: "Quit?", buttons: %w[Yes No]) { |c| choices << c }
      expect(app.focused).to be_nil # the buttons have no space
    end
    expect(app.focused).to equal(buttons_of(dialog).first)
    expect(key(Notcurses::Key::ENTER)).to be(true) # Enter reaches the button without Tab
    expect(choices).to eq(["Yes"])
  end

  it "the focus(nil) of the root does not apply in the dialog, and returns when the dialog closes (ICH-461)" do
    under = Notcurses::UI::Button.new(app.root, "Sotto", size: 1) {}
    app.focus(nil)
    dialog = described_class.new(app, text: "Quit?")
    expect(app.focused).to equal(buttons_of(dialog).first)
    key(Notcurses::Key::ESC)
    expect(app.focused).to be_nil # the focus(nil) returns, not the first candidate
    dialog = nil
    shrink_and_restore do
      allow(nc).to receive(:dims).and_return([2, 80])
      dialog = described_class.new(app, text: "Quit?", buttons: %w[Yes No])
    end
    expect(app.focused).to equal(buttons_of(dialog).first) # also when opened on a small terminal
    dialog.close
    expect([app.focused, under.visible?]).to eq([nil, true])
    app.focus(under)
    described_class.new(app, text: "Quit?").close
    expect(app.focused).to equal(under) # without focus(nil) the focus returns where it was
  end

  it "the focus(nil) of the root returns even if the lower dialog closes before the top one (ICH-461)" do
    Notcurses::UI::Button.new(app.root, "Sotto", size: 1) {}
    app.focus(nil)
    lower = described_class.new(app, text: "A")
    upper = described_class.new(app, text: "B")
    lower.close
    expect(app.focused).to equal(buttons_of(upper).first) # the top dialog keeps the focus
    upper.close
    expect(app.focused).to be_nil
  end

  it "if the redraw of the component that loses the focus raises, the focus has already returned below the dialog (ICH-461)" do
    shy = Class.new do
      include Notcurses::UI::Component

      attr_accessor :armed

      def initialize(parent) = attach_component!(parent, size: 1, weight: nil)

      def focusable? = true

      private

      def draw = (raise "draw on focus loss" if armed && !focused?)
    end
    under = Notcurses::UI::Button.new(app.root, "Sotto", size: 1) {}
    dialog = described_class.new(app, text: "Quit?")
    inner = shy.new(dialog)
    app.focus(inner)
    inner.armed = true
    expect { dialog.close }.to raise_error(RuntimeError, "draw on focus loss")
    expect([dialog, inner]).to all(be_closed)
    expect(app.focused).to equal(under)
  end

  it "closing the dialog keeps no focus to give back to a component that was closed below the dialog (ICH-461)" do
    under = Notcurses::UI::Button.new(app.root, "Sotto", size: 1) {}
    dialog = described_class.new(app, text: "Quit?")
    under.close
    dialog.close
    expect(app.focused).to be_nil
    expect(app.focus_state).to eq([nil, nil, false]) # no pending focus
  end

  # Test component: with armed, focusable? raises.
  let(:moody_class) do
    Class.new do
      include Notcurses::UI::Component

      attr_accessor :armed

      def initialize(parent) = attach_component!(parent, size: 1, weight: nil)

      def focusable? = (armed ? raise("broken focusable?") : true)
    end
  end

  it "closing the dialog gives the saved focus back without asking the other components focusable? (ICH-461)" do
    pressed = []
    under = Notcurses::UI::Button.new(app.root, "Sotto", size: 1) { pressed << :under }
    other = moody_class.new(app.root)
    app.focus(under)
    dialog = described_class.new(app, text: "Quit?")
    other.armed = true
    dialog.close
    expect(app.focused).to equal(under)
    expect(key(Notcurses::Key::ENTER)).to be(true)
    expect(pressed).to eq([:under])
    other.armed = false
  end

  it "if the choice of the focus at the close of the dialog raises, the focus does not stay in the closed dialog (ICH-461)" do
    under = Notcurses::UI::Button.new(app.root, "Sotto", size: 1) {}
    other = moody_class.new(app.root)
    app.focus(under)
    dialog = described_class.new(app, text: "Quit?")
    under.close # the saved focus cannot be given back: another candidate is needed
    other.armed = true
    expect { dialog.close }.to raise_error(RuntimeError, "broken focusable?")
    expect(dialog).to be_closed
    expect(app.focused).to be_nil # not a button of the closed dialog
    other.armed = false
    app.send(:resized, *nc.dims)
    expect(app.focused).to equal(other)
  end

  it "if the close of the dialog raises, the next resize gives back the focus saved by the dialog (ICH-461)" do
    Notcurses::UI::Button.new(app.root, "Primo", size: 1) {}
    under = moody_class.new(app.root)
    app.focus(under)
    dialog = described_class.new(app, text: "Quit?")
    under.armed = true # the saved focus is still in the tree, but the choice raises
    expect { dialog.close }.to raise_error(RuntimeError, "broken focusable?")
    expect([dialog.closed?, app.focused]).to eq([true, nil])
    under.armed = false
    app.send(:resized, *nc.dims)
    expect(app.focused).to equal(under) # not the first candidate
  end

  it "if the choice at the close of the dialog raises only once, the focus returns at once to the saved component (ICH-461)" do
    once = Class.new do
      include Notcurses::UI::Component

      attr_accessor :armed

      def initialize(parent) = attach_component!(parent, size: 1, weight: nil)

      def focusable?
        return true unless armed

        self.armed = false # raises only once
        raise "broken focusable?"
      end
    end
    Notcurses::UI::Button.new(app.root, "Primo", size: 1) {}
    under = once.new(app.root)
    app.focus(under)
    dialog = described_class.new(app, text: "Quit?")
    under.armed = true
    expect { dialog.close }.to raise_error(RuntimeError, "broken focusable?")
    expect(dialog).to be_closed
    expect(app.focused).to equal(under) # not the first candidate
  end

  it "without the saved focus the close gives the focus to the first candidate, without asking the ones after it focusable? (ICH-461)" do
    pressed = []
    first = Notcurses::UI::Button.new(app.root, "Primo", size: 1) { pressed << :first }
    under = Notcurses::UI::Button.new(app.root, "Sotto", size: 1) {}
    other = moody_class.new(app.root)
    app.focus(under)
    dialog = described_class.new(app, text: "Quit?")
    under.close # the saved focus cannot be given back
    other.armed = true
    dialog.close
    expect(app.focused).to equal(first)
    expect(key(Notcurses::Key::ENTER)).to be(true)
    expect(pressed).to eq([:first])
    other.armed = false
  end

  it "closing the dialog gives the saved focus back without visiting the other branches of the tree (ICH-461)" do
    counting = Class.new(Notcurses::UI::Container) do
      attr_accessor :visits

      def children
        self.visits = (visits || 0) + 1
        super
      end
    end
    branch = counting.new(app.root, size: 2)
    Notcurses::UI::Label.new(branch, text: "x", size: 1)
    under = Notcurses::UI::Button.new(app.root, "Sotto", size: 1) {}
    app.focus(under)
    dialog = described_class.new(app, text: "Quit?")
    branch.visits = 0
    dialog.close
    expect(app.focused).to equal(under)
    expect(branch.visits).to eq(0)
  end

  it "if the redraw on focus loss and the close of a child raise, the dialog raises the first error again (ICH-459)" do
    faulty = Class.new do
      include Notcurses::UI::Component

      attr_accessor :armed

      def initialize(parent) = attach_component!(parent, size: 1, weight: nil)

      def focusable? = true

      private

      def draw = (raise "draw on focus loss" if armed && !focused?)

      def close_parts = (raise "close of the child" if armed)
    end
    under = Notcurses::UI::Button.new(app.root, "Sotto", size: 1) {}
    dialog = described_class.new(app, text: "Quit?")
    inner = faulty.new(dialog)
    app.focus(inner)
    inner.armed = true
    expect { dialog.close }.to raise_error(RuntimeError, "draw on focus loss")
    expect([dialog, inner]).to all(be_closed)
    expect(app.focused).to equal(under)
  end

  it "the rollback closes the dialog even if the redraw of the focus that returns raises (ICH-291)" do
    touchy = Class.new do
      include Notcurses::UI::Component

      attr_accessor :armed

      def initialize(parent) = attach_component!(parent, size: 1, weight: nil)

      def focusable? = true

      private

      def draw = (raise "broken redraw" if armed && focused?)
    end
    broken = Class.new(described_class) do
      class << self
        attr_accessor :last
      end

      def initialize(...)
        self.class.last = self
        super
      end

      private

      def draw
        super
        raise ArgumentError, "broken creation" if @body
      end
    end
    under = touchy.new(app.root)
    expect(app.focused).to equal(under)
    under.armed = true
    expect { broken.new(app, text: "Sicuro?") }.to raise_error(ArgumentError, "broken creation")
    dialog = broken.last
    expect(dialog).to be_closed
    expect(dialog.children).to eq([]) # the children are closed and leave the dialog
    expect(app.component_at(12, 40)).to equal(app.root) # the dialog does not stay at the center
  end

  it "without focus a key goes to the active root: Esc closes the dialog (ICH-292)" do
    choices = []
    described_class.new(app, text: "x") { |c| choices << c }
    app.focus(nil)
    expect(key(Notcurses::Key::ESC)).to be(true)
    expect(choices).to eq([nil])
  end

  it "validates the arguments; only root and the dialogs sit directly on the App" do
    expect { described_class.new(nc, text: "x") }.to raise_error(TypeError)
    expect { described_class.new(app, text: "a\tb") }.to raise_error(ArgumentError)
    expect { described_class.new(app, text: "x", buttons: []) }.to raise_error(ArgumentError)
    expect { described_class.new(app, text: "x", buttons: "OK") }.to raise_error(TypeError)
    expect { described_class.new(app, text: "x", buttons: ["a\nb"]) }.to raise_error(ArgumentError, /buttons\[0\]/)
    expect { Notcurses::UI::Container.new(app) }.to raise_error(ArgumentError, /root/)
    expect(app.root.children).to eq([])
  end
end
