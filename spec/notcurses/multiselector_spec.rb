# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "open3"
require "rbconfig"
require_relative "../support/nc_helpers"

# Fake event that claims to be a Notcurses::Input and closes the widget when it answers (ICH-789).
class MultiSelectorFakeInput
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

# Real event, a subclass of Input, that runs a hook in id (ICH-789).
class MultiSelectorHookedInput < Notcurses::Input
  def initialize(ncinput, hook)
    @hook = hook
    super(ncinput)
  end

  def id
    @hook.call
    super
  end
end

RSpec.describe Notcurses::MultiSelector do
  let(:key) { Notcurses::Key }
  let(:space) { ev(" ".ord) }

  def ev(id, **opts) = Notcurses::Input.synthesize(id, **opts)

  describe "with an open context" do
    include_context "with a notcurses context"

    let(:std) { nc.stdplane }

    def new_plane(rows: 1, cols: 1, y: 1, x: 1, parent: std) = parent.create_child(rows: rows, cols: cols, y: y, x: x)

    it "new takes ownership of the plane and resizes it" do
      plane = new_plane
      before = nc.stats.planes
      ms = described_class.new(plane, items: [["a", "uno", true], ["b"], "c"], title: "T", secondary: "s", footer: "f")
      expect(ms.plane).to equal(plane)
      expect(plane).to be_widget_plane
      expect(plane.dims).to eq([9, 11]) # 2 (title) + 4 + 3 items; "a" + "uno" + 7 columns
      expect(ms.selected).to eq([true, false, false])
      expect(nc.stats.planes).to eq(before)
      ms.close
      expect(nc.stats.planes).to eq(before - 1)
    end

    it "accepts items as String, Array of 1 to 3 elements and Hash" do
      described_class.open(new_plane, items: ["a", ["b"], ["c", nil], ["d", "quattro", true]]) do |ms|
        expect(ms.selected).to eq([false, false, false, true])
      end
      described_class.open(new_plane, items: {"x" => "ics", "y" => nil}) do |ms|
        expect(ms.selected).to eq([false, false])
      end
    end

    it "selected also returns the state of item 0" do
      described_class.open(new_plane, items: [["a", "", true], ["b", "", true]]) do |ms|
        expect(ms.selected).to eq([true, true])
        expect(ms.offer_input(space)).to be true
        expect(ms.selected).to eq([false, true])
        expect(ms.offer_input(ev(key::DOWN))).to be true
        expect(ms.offer_input(space)).to be true
        expect(ms.selected).to eq([false, false])
        expect(ms.offer_input(ev(key::UP))).to be true
        expect(ms.offer_input(space)).to be true
        expect(ms.selected).to eq([true, false])
      end
      described_class.open(new_plane, items: ["solo"]) do |ms|
        expect(ms.selected).to eq([false])
        ms.offer_input(space)
        expect(ms.selected).to eq([true])
        ms.offer_input(ev(" ".ord, modifiers: [:shift])) # the C code toggles with any modifier
        expect(ms.selected).to eq([false])
      end
    end

    # Direct read of the C code into a buffer filled with 0xAA: a byte that the C code does not write stays 0xAA (with a
    # zeroed buffer a false does not tell the two cases apart).
    def c_selected(ms, count)
      buf = ::FFI::MemoryPointer.new(:bool, count)
      buf.put_array_of_uint8(0, [0xAA] * count)
      expect(Notcurses::FFI.ncmultiselector_selected(ms.to_ptr, buf, count)).to eq(0)
      buf.get_array_of_uint8(0, count)
    end

    it "the C code of 3.0.18 also writes item 0, and selected matches the C code" do
      described_class.open(new_plane, items: [["a", "", true], ["b"], ["c"]]) do |ms|
        expect(c_selected(ms, 3)).to eq([1, 0, 0])
        expect(ms.selected).to eq([true, false, false])
        expect(ms.offer_input(space)).to be true # space on item 0
        expect(c_selected(ms, 3)).to eq([0, 0, 0])
        expect(ms.selected).to eq([false, false, false])
        expect(ms.offer_input(ev(key::DOWN))).to be true
        expect(ms.offer_input(space)).to be true # space on item 1
        expect(c_selected(ms, 3)).to eq([0, 1, 0])
        expect(ms.selected).to eq([false, true, false])
      end
      described_class.open(new_plane, items: ["solo"]) do |ms|
        expect(c_selected(ms, 1)).to eq([0])
        expect(ms.selected).to eq([false])
        expect(ms.offer_input(space)).to be true
        expect(c_selected(ms, 1)).to eq([1])
        expect(ms.selected).to eq([true])
      end
    end

    it "offer_input does not read the state of the items, selected reads it once" do
      described_class.open(new_plane, items: [["a", "", true], ["b"]]) do |ms|
        allow(Notcurses::FFI).to receive(:ncmultiselector_selected).and_call_original
        expect(ms.offer_input(space)).to be true
        expect(ms.offer_input(ev(key::DOWN))).to be true
        expect(ms.offer_input(space)).to be true
        expect(Notcurses::FFI).not_to have_received(:ncmultiselector_selected)
        expect(ms.selected).to eq([false, true])
        expect(Notcurses::FFI).to have_received(:ncmultiselector_selected).once
      end
    end

    it "the state matches a Ruby model after a random sequence of keys" do
      rng = Random.new(1234)
      described_class.open(new_plane, items: %w[a b c d e]) do |ms|
        model = [false] * 5
        current = 0
        200.times do
          case rng.rand(4)
          when 0
            ms.offer_input(ev(key::DOWN))
            current = (current + 1) % 5
          when 1
            ms.offer_input(ev(key::UP))
            current = (current - 1) % 5
          else
            ms.offer_input(space)
            model[current] = !model[current]
          end
        end
        expect(ms.selected).to eq(model)
      end
    end

    it "offer_input: navigation, pages, wheel and click; does not consume Enter, releases and empty events" do
      described_class.open(new_plane(y: 2, x: 2), items: %w[a b c d e], max_display: 2) do |ms|
        expect(ms.offer_input(ev(key::PGDOWN))).to be true # a page = 2 items
        expect(ms.offer_input(space)).to be true
        expect(ms.selected).to eq([false, false, true, false, false])
        expect(ms.offer_input(ev(key::PGUP))).to be true
        expect(ms.offer_input(ev(key::SCROLL_DOWN))).to be true
        expect(ms.offer_input(ev(key::SCROLL_UP))).to be true
        expect(ms.offer_input(space)).to be true
        expect(ms.selected).to eq([true, false, true, false, false])
        expect(ms.offer_input(ev(key::ENTER))).to be false
        expect(ms.offer_input(ev(" ".ord, evtype: :release))).to be false
        expect(ms.offer_input(ev(0))).to be false
        expect(ms.offer_input(ev(0xffff_ffff))).to be false
        y, x = ms.plane.abs_yx
        # without a title: row 1 up arrow, items from row 2; the click moves the current item
        expect(ms.offer_input(ev(key::BUTTON1, evtype: :release, y: y + 3, x: x + 4))).to be true
        expect(ms.offer_input(space)).to be true
        expect(ms.selected).to eq([true, true, true, false, false])
        expect(ms.offer_input(ev(key::BUTTON1, evtype: :release, y: 0, x: 0))).to be false
        expect { ms.offer_input("a") }.to raise_error(TypeError)
      end
    end

    # ICH-789: title, secondary and footer asked the argument nil?: an object that answers true skipped text!, and NULL
    # reached the C code. Now NilClass === is used, and the message shows the class without calling methods.
    it "rejects a title, secondary and footer that claim to be nil without calling their methods (ICH-789)" do
      %i[title secondary footer].each do |field|
        plane = new_plane(rows: 10, cols: 30)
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
      described_class.open(new_plane(rows: 10, cols: 30), items: items) do |ms|
        expect(ms.selected).to eq([false])
      end
      array_class = Class.new(Array) do
        def each_with_index = raise("user each_with_index")
      end
      list = array_class.new
      list << "a"
      described_class.open(new_plane(rows: 10, cols: 30), items: list) do |ms|
        expect(ms.selected).to eq([false])
      end
    end

    # ICH-789: the third element (selected) was checked with on.nil?: an object that lies skipped bool! and reached the
    # C code as true/false. Now NilClass === and boolean! reject it without calling methods of the argument.
    it "rejects a selected value that claims to be nil without calling its methods (ICH-789)" do
      plane = new_plane(rows: 10, cols: 30)
      hostile = NcHelpers::Hostile.new(nil?: true)
      expect { described_class.new(plane, items: [["a", nil, hostile]]) }
        .to raise_error(TypeError, "items[0] (selected) must be true or false, not #<NcHelpers::Hostile>")
      expect(hostile.calls).to be_empty
      expect(plane).not_to be_closed
      plane.close
    end

    # ICH-789: an event that claims to be an Input but is not one: Input === rejects it without calling its methods.
    it "offer_input rejects an event that claims to be an Input without calling its methods (ICH-789)" do
      described_class.open(new_plane(rows: 10, cols: 30), items: ["uno"]) do |ms|
        fake = MultiSelectorFakeInput.new { ms.close }
        expect(Notcurses::FFI).not_to receive(:ncmultiselector_plane)
        expect { ms.offer_input(fake) }
          .to raise_error(TypeError, "input must be Notcurses::Input, not MultiSelectorFakeInput")
        expect(fake.calls).to be_empty
        expect(ms).not_to be_closed
      end
    end

    # ICH-789: a real Input with a redefined id ran after ptr = to_ptr: when it closed the widget, ncmultiselector_plane
    # received the freed pointer. Now the event is read first, and the pointer is read again after it.
    it "offer_input reads the event before the pointer, and a close in id gives ClosedError (ICH-789)" do
      ms = described_class.new(new_plane(rows: 10, cols: 30), items: ["uno"])
      event = MultiSelectorHookedInput.new(Notcurses::Input.synthesize(0x61).to_ffi, -> { ms.close })
      expect(Notcurses::FFI).not_to receive(:ncmultiselector_plane)
      expect { ms.offer_input(event) }.to raise_error(Notcurses::ClosedError)
    end

    it "rejects empty or invalid items before the C call" do
      plane = new_plane
      expect { described_class.new(plane) }.to raise_error(ArgumentError, /items/)
      expect { described_class.new(plane, items: []) }.to raise_error(ArgumentError, /at least one item/)
      expect { described_class.new(plane, items: "a") }.to raise_error(TypeError)
      expect { described_class.new(plane, items: [[]]) }.to raise_error(TypeError)
      expect { described_class.new(plane, items: [["a", "b", true, 4]]) }.to raise_error(TypeError)
      expect { described_class.new(plane, items: [["a", "b", "yes"]]) }.to raise_error(TypeError)
      expect { described_class.new(plane, items: [["a\n"]]) }.to raise_error(ArgumentError, /control/)
      expect { described_class.new(plane, items: ["a"], title: "\t") }.to raise_error(ArgumentError)
      expect { described_class.new(plane, items: ["a"], max_display: 2**32) }.to raise_error(ArgumentError)
      expect { described_class.new(plane, items: ["a"], desc_channels: :blue) }.to raise_error(TypeError)
      expect(plane).to be_owned
      plane.close
    end

    it "a parent that is too small gives WidgetError without destroying the plane" do
      short = new_plane(rows: 6, cols: 40)
      plane = new_plane(parent: short, y: 0, x: 0)
      expect { described_class.new(plane, items: ["a"], title: "T") }.to raise_error(Notcurses::WidgetError, /7 rows/)
      narrow = new_plane(rows: 10, cols: 9)
      wide = new_plane(parent: narrow, y: 0, x: 0)
      expect { described_class.new(wide, items: [%w[abc def]]) }.to raise_error(Notcurses::WidgetError, /13 columns/)
      expect([plane, wide]).to all(be_owned)
      described_class.open(plane, items: ["a"]) { |ms| expect(ms.plane.dim_y).to eq(5) }
      short.family_destroy
      narrow.family_destroy
    end

    it "rejects the stdplane and the plane of another widget" do
      expect { described_class.new(std, items: ["a"]) }.to raise_error(Notcurses::WidgetError, /stdplane/)
      described_class.open(new_plane, items: ["a"]) do |ms|
        expect { described_class.new(ms.plane, items: ["b"]) }.to raise_error(Notcurses::WidgetError, /widget/)
        expect(ms.selected).to eq([false])
      end
    end

    it "close destroys the widget and the plane, is idempotent, and then the methods raise ClosedError" do
      plane = new_plane
      ms = described_class.new(plane, items: %w[a b])
      expect(ms.close).to be_nil
      expect(ms).to be_closed
      expect(plane).to be_closed
      expect(ms.destroy).to be_nil
      expect { ms.selected }.to raise_error(Notcurses::ClosedError)
      expect { ms.offer_input(space) }.to raise_error(Notcurses::ClosedError)
      expect { ms.plane }.to raise_error(Notcurses::ClosedError)
    end

    it "open with a block returns the value of the block and closes the widget" do
      kept = nil
      result = described_class.open(new_plane, items: [["a", "", true]]) do |ms|
        kept = ms
        ms.selected
      end
      expect(result).to eq([true])
      expect(kept).to be_closed
    end

    it "cannot be created inside a callback called by notcurses" do
      parent = new_plane(rows: 3, cols: 3)
      target = new_plane
      parent.create_child(rows: 1, cols: 1, resize: ->(_p) { described_class.new(target, items: ["a"]) })
      expect { parent.resize(4, 4) }.to raise_error(Notcurses::WidgetError, /callback/)
      parent.family_destroy
      target.close
    end

    it "offer_input with the plane one row high raises WidgetError without calling the C code" do
      ms = described_class.new(new_plane, items: %w[a b c])
      ms.plane.resize(1, ms.plane.dim_x)
      expect(Notcurses::FFI).not_to receive(:ncmultiselector_offer_input)
      expect { ms.offer_input(ev(key::DOWN)) }.to raise_error(Notcurses::WidgetError, /2 rows/)
      expect { ms.offer_input(space) }.to raise_error(Notcurses::WidgetError, /2 rows/)
      expect(ms.selected).to eq([false, false, false])
      ms.close
    end

    it "offer_input with the plane one row high does not hang the process (before: about 2^32 iterations in the C code)" do
      script = <<~'RUBY'
        require 'notcurses'
        $stdout.sync = true
        ev = ->(id) { Notcurses::Input.synthesize(id) }
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true) do |nc|
          ms = Notcurses::MultiSelector.new(nc.stdplane.create_child(rows: 1, cols: 1), items: %w[a b c])
          ms.plane.resize(1, ms.plane.dim_x)
          begin
            ms.offer_input(ev.(Notcurses::Key::DOWN))
          rescue Notcurses::WidgetError
            puts 'WidgetError'
          end
          ms.plane.resize(2, ms.plane.dim_x)
          down = ms.offer_input(ev.(Notcurses::Key::DOWN))
          ms.offer_input(ev.(' '.ord))
          puts(down == true && ms.selected == [false, true, false] ? 'ok' : "down=#{down} #{ms.selected}")
          ms.close
        end
      RUBY
      lib = File.expand_path("../../lib", __dir__)
      out, status = Open3.capture2e({"TERM" => "xterm-256color"}, NcHelpers::TIMEOUT, "-k", "5", "-s", "KILL", "30",
        RbConfig.ruby, "-I", lib, "-e", script, stdin_data: "")
      expect([status.exitstatus, out]).to eq([0, "WidgetError\nok\n"])
    end
  end

  describe "closing by the context" do
    it "Context#close closes the open widget" do
      ms = plane = nil
      NcHelpers.open_context do |nc|
        plane = nc.stdplane.create_child(rows: 1, cols: 1)
        ms = described_class.new(plane, items: %w[a b])
      end
      expect([ms, plane]).to all(be_closed)
      expect(ms.close).to be_nil
    end

    it "Context#drop_planes closes the open widget" do
      NcHelpers.open_context do |nc|
        plane = nc.stdplane.create_child(rows: 1, cols: 1)
        ms = described_class.new(plane, items: %w[a])
        nc.drop_planes
        expect([ms, plane]).to all(be_closed)
        expect(nc.stats.planes).to eq(1)
      end
    end
  end
end
