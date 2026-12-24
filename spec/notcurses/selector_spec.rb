# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# Fake event that claims to be a Notcurses::Input and closes the widget when it answers (ICH-789).
class SelectorFakeInput
  attr_reader :calls

  def initialize(&hook)
    @hook = hook
    @calls = []
  end

  def is_a?(klass)
    @calls << [:is_a?, klass]
    klass == Notcurses::Input || super
  end

  def kind_of?(klass) = is_a?(klass)
  def class = Notcurses::Input

  def id
    @calls << :id
    @hook&.call
    0x61
  end

  def to_ffi
    @calls << :to_ffi
    Notcurses::Input.synthesize(0x61).to_ffi
  end
end

# Real event, a subclass of Input, that runs a hook in id: Input#initialize freezes the instance, so the hook is passed
# to the constructor (ICH-789).
class SelectorHookedInput < Notcurses::Input
  def initialize(ncinput, hook)
    @hook = hook
    super(ncinput)
  end

  def id
    @hook.call
    super
  end
end

RSpec.describe Notcurses::Selector do
  let(:key) { Notcurses::Key }

  def ev(id, **opts) = Notcurses::Input.synthesize(id, **opts)

  # Text of row y of the plane, read with the raw functions.
  def row_text(plane, y)
    (0...plane.dim_x).map do |x|
      Notcurses::Util.take_string(Notcurses::FFI.ncplane_at_yx(plane.to_ptr, y, x, nil, nil))
    end.join
  end

  describe "with an open context" do
    include_context "with a notcurses context"

    let(:std) { nc.stdplane }

    def new_plane(rows: 1, cols: 1, y: 1, x: 1) = std.create_child(rows: rows, cols: cols, y: y, x: x)

    def planes = nc.stats.planes

    it "new takes ownership of the plane, resizes it and draws the items" do
      plane = new_plane
      before = planes
      sel = described_class.new(plane, items: [%w[a uno], %w[bb due], "c"], title: "Titolo", secondary: "s",
        footer: "f", default: 1)
      expect(sel.selected).to eq("bb")
      expect(sel.plane).to equal(plane)
      expect(sel.context).to equal(nc)
      expect(plane).to be_widget_plane
      expect(plane).not_to be_owned
      expect(plane.dims).to eq([9, 10]) # 2 (title) + 4 + 3 items; 2 + 3 + 5 columns
      expect(row_text(plane, 1)).to include("Titolo")
      expect((0...9).map { |y| row_text(plane, y) }.join).to include("bb").and include("due")
      expect(planes).to eq(before)
      sel.close
      expect(planes).to eq(before - 1)
    end

    it "accepts items as String, pairs and Hash, with or without a description" do
      described_class.open(new_plane, items: ["a", ["b"], ["c", nil], %w[d quattro]]) do |sel|
        expect([sel.selected, sel.next_item, sel.next_item, sel.next_item]).to eq(%w[a b c d])
      end
      described_class.open(new_plane, items: {"x" => "ics", "y" => "ipsilon"}) do |sel|
        expect([sel.selected, sel.next_item]).to eq(%w[x y])
      end
    end

    it "next_item and prev_item move in a circular way" do
      described_class.open(new_plane, items: %w[a b c]) do |sel|
        expect([sel.next_item, sel.next_item, sel.next_item]).to eq(%w[b c a])
        expect([sel.prev_item, sel.prev_item]).to eq(%w[c b])
        expect(sel.selected).to eq("b")
      end
    end

    it "max_display limits the visible items and default chooses the initial item" do
      described_class.open(new_plane, items: %w[a b c d e], max_display: 2, default: 4) do |sel|
        expect(sel.selected).to eq("e")
        expect(sel.plane.dim_y).to eq(6) # 4 + 2 visible items
      end
    end

    it "add_item adds at the end, makes the plane grow and does not change the selection" do
      described_class.open(new_plane, items: %w[a b]) do |sel|
        rows, cols = sel.plane.dims
        expect(sel.add_item("una voce lunga", desc: "con descrizione")).to equal(sel)
        expect(sel.add_item("z")).to equal(sel)
        expect(sel.plane.dim_y).to eq(rows + 2)
        expect(sel.plane.dim_x).to be > cols
        expect(sel.selected).to eq("a")
        expect([sel.prev_item, sel.prev_item]).to eq(["z", "una voce lunga"])
      end
    end

    it "a selector without items: selected, next_item and prev_item return nil" do
      described_class.open(new_plane) do |sel|
        expect([sel.selected, sel.next_item, sel.prev_item]).to eq([nil, nil, nil])
        expect(sel.add_item("primo").selected).to eq("primo")
      end
      # closing an empty selector does not pass the char** to the C code (segfault in 3.0.18)
      empty = described_class.new(new_plane)
      expect { empty.close }.not_to raise_error
    end

    it "offer_input consumes arrows, wheel and pages; it does not consume releases, Enter, letters and empty events" do
      described_class.open(new_plane, items: %w[a b c d e], max_display: 2) do |sel|
        expect(sel.offer_input(ev(key::DOWN))).to be true
        expect(sel.selected).to eq("b")
        expect(sel.offer_input(ev(key::UP))).to be true
        expect(sel.offer_input(ev(key::SCROLL_DOWN))).to be true
        expect(sel.selected).to eq("b")
        expect(sel.offer_input(ev(key::SCROLL_UP))).to be true
        expect(sel.offer_input(ev(key::PGDOWN))).to be true # a page = 2 visible items
        expect(sel.selected).to eq("c")
        expect(sel.offer_input(ev(key::PGUP))).to be true
        expect(sel.selected).to eq("a")
        expect(sel.offer_input(ev(key::DOWN, evtype: :release))).to be false
        expect(sel.offer_input(ev(key::ENTER))).to be false
        expect(sel.offer_input(ev("x".ord))).to be false
        expect(sel.offer_input(ev(0))).to be false
        expect(sel.offer_input(ev(0xffff_ffff))).to be false
        expect(sel.selected).to eq("a")
        expect { sel.offer_input(nil) }.to raise_error(TypeError)
      end
    end

    it "offer_input with a click selects the item under the mouse" do
      described_class.open(new_plane(y: 2, x: 3), items: %w[a b c]) do |sel|
        y, x = sel.plane.abs_yx
        # without a title: row 0 border, row 1 up arrow, items from row 2
        expect(sel.offer_input(ev(key::BUTTON1, evtype: :release, y: y + 4, x: x + 3))).to be true
        expect(sel.selected).to eq("c")
        expect(sel.offer_input(ev(key::BUTTON1, evtype: :release, y: y + 2, x: x + 3))).to be true
        expect(sel.selected).to eq("a")
        expect(sel.offer_input(ev(key::BUTTON1, evtype: :release, y: 0, x: 0))).to be false # outside the plane
        expect(sel.offer_input(ev(key::BUTTON1, evtype: :press, y: y + 3, x: x + 3))).to be false
      end
    end

    it "without items the navigation keys are consumed and the clicks are not" do
      described_class.open(new_plane) do |sel|
        y, x = sel.plane.abs_yx
        expect(sel.offer_input(ev(key::DOWN))).to be true
        expect(sel.offer_input(ev(key::BUTTON1, evtype: :release, y: y + 1, x: x + 1))).to be false
        expect(sel.selected).to be_nil
      end
    end

    it "validates the arguments before the C call, without touching the plane" do
      plane = new_plane
      expect { described_class.new(:piano) }.to raise_error(TypeError)
      expect { described_class.new(plane, items: "a") }.to raise_error(TypeError)
      expect { described_class.new(plane, items: [42]) }.to raise_error(TypeError)
      expect { described_class.new(plane, items: [%w[a b c]]) }.to raise_error(TypeError)
      expect { described_class.new(plane, items: ["a\tb"]) }.to raise_error(ArgumentError, /control/)
      expect { described_class.new(plane, items: [["a", "x\n"]]) }.to raise_error(ArgumentError)
      expect { described_class.new(plane, items: ["\xff".b]) }.to raise_error(ArgumentError, /UTF-8/)
      expect { described_class.new(plane, title: "\e[1m") }.to raise_error(ArgumentError)
      expect { described_class.new(plane, footer: 3) }.to raise_error(TypeError)
      expect { described_class.new(plane, items: %w[a b], default: 2) }.to raise_error(ArgumentError)
      expect { described_class.new(plane, default: 1) }.to raise_error(ArgumentError)
      expect { described_class.new(plane, max_display: -1) }.to raise_error(ArgumentError)
      expect { described_class.new(plane, op_channels: "rosso") }.to raise_error(TypeError)
      expect { described_class.new(plane, box_channels: -1) }.to raise_error(ArgumentError)
      expect(plane).to be_owned
      expect(plane.dims).to eq([1, 1])
      plane.close
    end

    # ICH-789: title, secondary and footer asked the argument nil?: an object that answers true skipped text!, and NULL
    # reached the C code. Now NilClass === is used, and the message shows the class without calling methods.
    it "rejects a title, secondary and footer that claim to be nil without calling their methods (ICH-789)" do
      %i[title secondary footer].each do |field|
        plane = new_plane
        hostile = NcHelpers::Hostile.new(nil?: true)
        created = nil
        error = nil
        begin
          created = described_class.new(plane, items: ["uno"], **{field => hostile})
        rescue TypeError => e
          error = e
        end
        created&.close
        expect(error).to be_a(TypeError)
          .and have_attributes(message: match(/#{field} must be String, not NcHelpers::Hostile/))
        expect(hostile.calls).to be_empty
        expect(plane).not_to be_closed
        plane.close
      end
    end

    # ICH-789: the items Hash/Array of the user (subclasses with redefined to_a/each_with_index) are now copied with the
    # core methods.
    it "copies the items Hash and Array of the user without calling their methods (ICH-789)" do
      hash_class = Class.new(Hash) do
        def to_a = raise("user to_a")
      end
      items = hash_class.new
      items["x"] = "ics"
      described_class.open(new_plane, items: items) do |sel|
        expect(sel.selected).to eq("x")
      end
      array_class = Class.new(Array) do
        def each_with_index = raise("user each_with_index")
      end
      list = array_class.new
      list << "a"
      described_class.open(new_plane, items: list) do |sel|
        expect(sel.selected).to eq("a")
      end
    end

    # ICH-789: desc.nil? ran after ptr = to_ptr: a desc that answers true to nil? and closes the selector made the freed
    # pointer reach the C code. Now desc is validated before the pointer and with NilClass ===.
    it "add_item rejects a desc that claims to be nil without calling its methods (ICH-789)" do
      described_class.open(new_plane, items: ["uno"]) do |sel|
        hostile = NcHelpers::Hostile.new(nil?: true) { |name| sel.close if name == :nil? }
        expect(Notcurses::FFI).not_to receive(:ncselector_additem)
        expect { sel.add_item("due", desc: hostile) }.to raise_error(TypeError, /desc must be String, not NcHelpers::Hostile/)
        expect(hostile.calls).to be_empty
        expect(sel).not_to be_closed
      end
    end

    # ICH-789: an event that claims to be an Input but is not one: Input === rejects it without calling its methods.
    it "offer_input rejects an event that claims to be an Input without calling its methods (ICH-789)" do
      described_class.open(new_plane, items: ["uno"]) do |sel|
        fake = SelectorFakeInput.new { sel.close }
        expect { sel.offer_input(fake) }.to raise_error(TypeError, "input must be Notcurses::Input, not SelectorFakeInput")
        expect(fake.calls).to be_empty
        expect(sel).not_to be_closed
      end
    end

    # ICH-789: a real Input with a redefined id (subclass) ran after ptr = to_ptr; when it closed the selector the C
    # code received the freed pointer. Now the code of the event runs first, and the pointer is read again after it.
    it "offer_input reads the event before the pointer, and a close in id gives ClosedError (ICH-789)" do
      sel = described_class.new(new_plane, items: ["uno"])
      event = SelectorHookedInput.new(Notcurses::Input.synthesize(0x61).to_ffi, -> { sel.close })
      expect(Notcurses::FFI).not_to receive(:ncselector_offer_input)
      expect { sel.offer_input(event) }.to raise_error(Notcurses::ClosedError)
    end

    it "accepts the colors as Channels or Integer" do
      white_on_blue = Notcurses::Channels.combine(Notcurses::Channel.rgb(255, 255, 255), Notcurses::Channel.rgb(0, 0, 255))
      described_class.open(new_plane, items: %w[a], op_channels: white_on_blue, desc_channels: white_on_blue.value,
        title_channels: white_on_blue, foot_channels: 0, box_channels: white_on_blue) do |sel|
        expect(sel.selected).to eq("a")
      end
    end

    it "rejects the stdplane, the plane of another widget, a borrowed plane and a closed plane" do
      expect { described_class.new(std) }.to raise_error(Notcurses::WidgetError, /stdplane/)
      first = described_class.new(new_plane, items: %w[a])
      expect { described_class.new(first.plane) }.to raise_error(Notcurses::WidgetError, /widget/)
      expect(first.selected).to eq("a") # the C code would have destroyed the plane and the other widget
      first.close
      raw = Notcurses::FFI.ncplane_create(std.to_ptr, Notcurses::FFI::NcPlaneOptions.new.tap { |o| o[:rows] = o[:cols] = 1 })
      borrowed = nc.top
      expect(borrowed).not_to be_owned
      expect { described_class.new(borrowed) }.to raise_error(Notcurses::WidgetError, /does not own/)
      Notcurses::FFI.ncplane_destroy(raw)
      closed = new_plane
      closed.close
      expect { described_class.new(closed) }.to raise_error(Notcurses::ClosedError)
    end

    it "close destroys the widget and the plane, is idempotent, and then the methods raise ClosedError" do
      plane = new_plane
      sel = described_class.new(plane, items: %w[a b])
      expect(sel.close).to be_nil
      expect(sel).to be_closed
      expect(plane).to be_closed
      expect(sel.close).to be_nil
      expect(sel.destroy).to be_nil
      expect { sel.selected }.to raise_error(Notcurses::ClosedError)
      expect { sel.next_item }.to raise_error(Notcurses::ClosedError)
      expect { sel.prev_item }.to raise_error(Notcurses::ClosedError)
      expect { sel.add_item("c") }.to raise_error(Notcurses::ClosedError)
      expect { sel.offer_input(ev(key::DOWN)) }.to raise_error(Notcurses::ClosedError)
      expect { sel.plane }.to raise_error(Notcurses::ClosedError)
      expect(sel.inspect).to include("closed")
    end

    it "open with a block returns the value of the block and closes the selector" do
      kept = nil
      plane = new_plane
      result = described_class.open(plane, items: %w[a b]) do |sel|
        kept = sel
        sel.next_item
      end
      expect(result).to eq("b")
      expect(kept).to be_closed
      expect(plane).to be_closed
      expect(described_class.open(new_plane).tap(&:close)).to be_closed
    end

    it "the plane stays with the widget: Plane#close does not destroy it, family_destroy of an ancestor refuses" do
      parent = new_plane(rows: 20, cols: 30)
      plane = parent.create_child(rows: 1, cols: 1)
      grandchild = plane.create_child(rows: 1, cols: 1)
      sel = described_class.new(plane, items: %w[a])
      expect(plane.close).to be_nil
      expect(sel.selected).to eq("a")
      expect { parent.family_destroy }.to raise_error(Notcurses::PlaneError, /widget/)
      sel.close
      expect(grandchild).not_to be_closed # the children of the plane go to the parent
      expect(grandchild.parent).to eq(parent)
      parent.family_destroy
      expect(grandchild).to be_closed
    end

    it "the exception of a resize callback of a child makes the creation fail" do
      plane = new_plane
      child = plane.create_child(rows: 1, cols: 1, resize: ->(_p) { raise "resize rejected" })
      expect { described_class.new(plane, items: %w[a]) }.to raise_error(RuntimeError, "resize rejected")
      expect(plane).to be_closed # the C code destroys the plane when the creation fails
      expect(child).not_to be_closed
      child.close
    end

    it "cannot be created inside a callback called by notcurses" do
      parent = new_plane(rows: 3, cols: 3)
      target = new_plane
      parent.create_child(rows: 1, cols: 1, resize: ->(_p) { described_class.new(target, items: %w[a]) })
      expect { parent.resize(4, 4) }.to raise_error(Notcurses::WidgetError, /callback/)
      expect(target).to be_owned
      parent.family_destroy
      target.close
    end
  end

  describe "closing by the context" do
    it "Context#close closes the open selector" do
      sel = plane = nil
      NcHelpers.open_context do |nc|
        plane = nc.stdplane.create_child(rows: 1, cols: 1)
        sel = described_class.new(plane, items: %w[a b])
      end
      expect(sel).to be_closed
      expect(plane).to be_closed
      expect(sel.close).to be_nil
    end

    it "Context#drop_planes closes the open selector" do
      NcHelpers.open_context do |nc|
        sel = described_class.new(nc.stdplane.create_child(rows: 1, cols: 1), items: %w[a])
        nc.drop_planes
        expect(sel).to be_closed
        expect { sel.selected }.to raise_error(Notcurses::ClosedError)
        expect(nc.stats.planes).to eq(1)
      end
    end
  end
end
