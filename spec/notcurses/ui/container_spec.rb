# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../../support/nc_helpers"

RSpec.describe Notcurses::UI::Container do
  include_context "with a notcurses context"

  let(:app) { Notcurses::UI::App.new(nc) }

  after { app.close }

  def place(component) = [component.plane.yx, component.plane.dims]

  it "root is a vertical Container as large as the rendering area" do
    expect(app.root).to be_a(described_class)
    expect(app.root.direction).to eq(:vertical)
    expect(place(app.root)).to eq([[0, 0], nc.dims])
    expect(app.root.parent).to be_nil
    expect(app.root.app).to equal(app)
    expect(app.root.context).to equal(nc)
  end

  it "vertical: first the fixed sizes, then the rest by weight, in order of creation" do
    a = described_class.new(app.root, size: 3)
    b = described_class.new(app.root)
    c = described_class.new(app.root, weight: 2)
    d = described_class.new(app.root, size: 1)
    expect([a, b, c, d].map { |k| place(k) }).to eq([[[0, 0], [3, 80]], [[3, 0], [6, 80]], [[9, 0], [14, 80]],
      [[23, 0], [1, 80]]])
    expect(app.root.children).to eq([a, b, c, d])
    expect([a, b, c, d].map(&:parent).uniq).to eq([app.root])
  end

  it "horizontal with the border: the children are inside the border and take the whole height" do
    row = described_class.new(app.root, direction: :horizontal, border: true)
    a = described_class.new(row, size: 10)
    b = described_class.new(row)
    expect(row).to be_border
    expect(place(row)).to eq([[0, 0], [24, 80]])
    expect(place(a)).to eq([[1, 1], [22, 10]])
    expect(place(b)).to eq([[1, 11], [22, 68]])
    expect(b.plane.abs_yx).to eq([1, 11])
  end

  it "the border is rounded and the title is in the top border, cut to the width" do
    box = described_class.new(app.root, border: true, title: "Titolo", size: 3)
    expect(box.title).to eq("Titolo")
    expect(box.plane.contents(y: 0, rows: 1, cols: 12)).to eq("╭ Titolo ───")
    expect(box.plane.contents(y: 1, rows: 1, cols: 2)).to eq("│") # contents gives "" for the empty cells
    expect(box.plane.contents(y: 2, rows: 1, cols: 3)).to eq("╰──")
    small = described_class.new(app.root, direction: :horizontal, size: 3)
    tiny = described_class.new(small, border: true, title: "Lunghissimo", size: 6)
    expect(tiny.plane.contents(y: 0, rows: 1)).to eq("╭ Lun╮")
  end

  it "a child without space is hidden: 1x1 plane off the screen, its children are not visible either" do
    a = described_class.new(app.root, size: 20)
    b = described_class.new(app.root, size: 10)
    c = described_class.new(app.root)
    inner = described_class.new(c)
    expect(place(b)).to eq([[20, 0], [4, 80]])
    expect(c).not_to be_visible
    expect(inner).not_to be_visible
    expect(c.plane.dims).to eq([1, 1])
    expect(c.plane.abs_y).to be < -1000
    expect(a).to be_visible
    a.close # the space comes back: the container redoes the layout
    expect(place(b)).to eq([[0, 0], [10, 80]])
    expect(place(c)).to eq([[10, 0], [14, 80]])
    expect(c).to be_visible
    expect(inner).to be_visible
  end

  it "layout with 0 rows or columns hides, with a new size redraws; a closed container rejects both" do
    box = described_class.new(app.root, size: 5)
    box.layout(0, 10)
    expect(box).not_to be_visible
    box.layout(4, 20)
    expect(box.plane.dims).to eq([4, 20])
    expect { box.layout(-1, 2) }.to raise_error(ArgumentError)
    expect { box.layout(1, :x) }.to raise_error(TypeError)
    box.close
    expect { box.layout(1, 1) }.to raise_error(Notcurses::ClosedError)
  end

  it "close closes the children and the plane, removes the container from the parent and is idempotent" do
    box = described_class.new(app.root, size: 5)
    kids = Array.new(3) { described_class.new(box) }
    plane = box.plane
    expect(box.close).to be_nil
    expect(box.close).to be_nil
    expect(box).to be_closed
    expect(kids).to all(be_closed)
    expect(plane).to be_closed
    expect(app.root.children).to eq([])
    expect { box.plane }.to raise_error(Notcurses::ClosedError)
    expect { described_class.new(box) }.to raise_error(Notcurses::ClosedError)
    expect(box.inspect).to include("closed")
  end

  # Test component: the close raises error (if there is one); with focusable:
  # true the first draw with the focus raises once.
  let(:fragile_class) do
    Class.new do
      include Notcurses::UI::Component

      def initialize(parent, error: nil, focusable: false)
        @error = error
        @can_focus = focusable
        attach_component!(parent, size: 1, weight: nil)
      end

      def focusable? = @can_focus

      private

      def draw
        return unless focused? && @can_focus == true

        @can_focus = :drawn # the next draw succeeds
        raise "draw with the focus"
      end

      def close_parts = (raise @error if @error)
    end
  end

  # true if no point of the plane of each component leads to it any more (registry of the App cleaned)
  def unreachable?(components, spots)
    components.zip(spots).all? { |c, (y, x)| !app.component_at(y, x).equal?(c) }
  end

  it "if the close of a child raises, the other children are closed and close raises the first error again (ICH-459)" do
    box = described_class.new(app.root, size: 6)
    a = Notcurses::UI::Label.new(box, text: "a", size: 1)
    first = fragile_class.new(box, error: RuntimeError.new("first"))
    b = Notcurses::UI::Label.new(box, text: "b", size: 1)
    last = fragile_class.new(box, error: RuntimeError.new("last")) # the children are closed starting from the last
    d = Notcurses::UI::Label.new(box, text: "d", size: 1)
    kids = [a, first, b, last, d]
    spots = kids.map { |k| k.plane.abs_yx }
    expect { box.close }.to raise_error(RuntimeError, "last")
    expect([box, *kids]).to all(be_closed)
    expect(unreachable?(kids, spots)).to be(true)
    expect(app.root.children).to eq([])
    expect { app.root.layout(*nc.dims) }.not_to raise_error
    expect(app.close).to be_nil
  end

  it "an Interrupt from the close of a child does not leave the other children open (ICH-459)" do
    box = described_class.new(app.root, size: 3)
    a = Notcurses::UI::Label.new(box, text: "a", size: 1)
    stop = fragile_class.new(box, error: Interrupt)
    b = Notcurses::UI::Label.new(box, text: "b", size: 1)
    expect { box.close }.to raise_error(Interrupt)
    expect([box, a, stop, b]).to all(be_closed)
    expect(app.root.children).to eq([])
  end

  it "if the component that takes the focus raises, the children of the container that closes are closed (ICH-459)" do
    box = described_class.new(app.root, size: 2)
    button = Notcurses::UI::Button.new(box, "dentro", size: 1) {}
    label = Notcurses::UI::Label.new(box, text: "x", size: 1)
    touchy = fragile_class.new(app.root, focusable: true) # takes the focus when box closes
    app.focus(button)
    spots = [button, label].map { |k| k.plane.abs_yx }
    expect { box.close }.to raise_error(RuntimeError, "draw with the focus")
    expect([box, button, label]).to all(be_closed)
    expect(unreachable?([button, label], spots)).to be(true)
    expect(app.focused).to equal(touchy)
    expect(app.root.children).to eq([touchy])
    expect { app.root.layout(*nc.dims) }.not_to raise_error
    expect(app.close).to be_nil
  end

  it "close raises the first exception again even if the layout after the close raises another one (ICH-459)" do
    first = RuntimeError.new("child error")
    box = described_class.new(app.root, size: nc.dims.first) # all the rows: the sibling is hidden
    kid = fragile_class.new(box, error: first)
    sibling = fragile_class.new(app.root, focusable: true) # the layout shows it; with the focus it raises
    expect(sibling).not_to be_visible
    expect { box.close }.to raise_error { |e| expect(e).to equal(first) }
    expect([box, kid]).to all(be_closed)
    expect(app.focused).to equal(sibling)
    expect { app.root.layout(*nc.dims) }.not_to raise_error
  end

  # Test component: the close exits with throw(:leave, :via).
  let(:leaver_class) do
    Class.new do
      include Notcurses::UI::Component

      def initialize(parent) = attach_component!(parent, size: 1, weight: nil)

      private

      def close_parts = throw(:leave, :via)
    end
  end

  it "a throw from the close still closes the component and removes it from the container and from the App (ICH-459)" do
    box = described_class.new(app.root, size: 3)
    kid = leaver_class.new(box)
    spot = kid.plane.abs_yx
    expect(catch(:leave) { kid.close }).to eq(:via)
    expect(kid).to be_closed
    expect(box.children).to eq([])
    expect(unreachable?([kid], [spot])).to be(true)
  end

  it "a throw from the close of a child does not leave the other children open (ICH-459)" do
    box = described_class.new(app.root, size: 3)
    label = Notcurses::UI::Label.new(box, text: "a", size: 1)
    kid = leaver_class.new(box) # the children are closed starting from the last: label is closed after the throw
    spots = [label, kid].map { |k| k.plane.abs_yx }
    expect(catch(:leave) { box.close }).to eq(:via)
    expect([box, label, kid]).to all(be_closed)
    expect(unreachable?([label, kid], spots)).to be(true)
    expect(app.root.children).to eq([])
  end

  it "a throw after an exception of the close does not take the first exception away from the caller (ICH-459)" do
    box = described_class.new(app.root, size: 3)
    kid = leaver_class.new(box) # closed second, it exits with throw
    stop = fragile_class.new(box, error: SystemExit.new(7)) # closed first, it raises
    expect { catch(:leave) { box.close } }.to raise_error(SystemExit) { |e| expect(e.status).to eq(7) }
    expect([box, kid, stop]).to all(be_closed)
    expect(app.root.children).to eq([])
  end

  it "if the first draw of the sibling shown by the close raises, the sibling still takes the focus (ICH-461)" do
    late = Class.new do
      include Notcurses::UI::Component

      attr_reader :keys

      def initialize(parent, error)
        @error = error
        @keys = []
        attach_component!(parent, size: 1, weight: nil)
      end

      def focusable? = true

      def offer_input(input)
        @keys << input.id
        true
      end

      private

      def draw # the first draw raises, the ones after it succeed
        error = @error
        @error = nil
        raise error if error
      end
    end
    first = RuntimeError.new("first draw")
    wide = Notcurses::UI::Button.new(app.root, "Tutto", size: nc.dims.first) {} # all the rows: the sibling is hidden
    sibling = late.new(app.root, first)
    expect([app.focused, sibling.visible?]).to eq([wide, false])
    expect { wide.close }.to raise_error { |e| expect(e).to equal(first) }
    expect(wide).to be_closed
    expect(app.focused).to equal(sibling)
    expect(app.dispatch(Notcurses::Input.synthesize(Notcurses::Key::ENTER))).to be(true)
    expect(sibling.keys).to eq([Notcurses::Key::ENTER])
  end

  it "validates the arguments" do
    expect { described_class.new(app.root, direction: :diagonal) }.to raise_error(ArgumentError)
    expect { described_class.new(app.root, size: 2, weight: 1) }.to raise_error(ArgumentError)
    expect { described_class.new(app.root, size: 0) }.to raise_error(ArgumentError)
    expect { described_class.new(app.root, weight: 1.5) }.to raise_error(TypeError)
    expect { described_class.new(app.root, border: 1) }.to raise_error(TypeError)
    expect { described_class.new(app.root, title: "a\tb") }.to raise_error(ArgumentError)
    expect { described_class.new(app.root, channels: "x") }.to raise_error(TypeError)
    expect { described_class.new(nc.stdplane) }.to raise_error(TypeError)
    expect(app.root.children).to eq([])
  end
end
