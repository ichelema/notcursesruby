# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# Fake event that claims to be a Notcurses::Input and closes the menu when it answers (ICH-789).
class MenuFakeInput
  attr_reader :calls

  def initialize(id = 0x71, &hook)
    @id = id
    @hook = hook
    @calls = []
  end

  def is_a?(klass)
    @calls << [:is_a?, klass]
    klass == Notcurses::Input || super
  end

  def kind_of?(klass) = is_a?(klass)
  def class = Notcurses::Input
  def modifiers = 0

  def id
    @calls << :id
    @hook&.call
    @id
  end

  def to_ffi
    @calls << :to_ffi
    Notcurses::Input.synthesize(@id).to_ffi
  end
end

# Real event, a subclass of Input, that runs a hook in id (ICH-789).
class MenuHookedInput < Notcurses::Input
  def initialize(ncinput, hook)
    @hook = hook
    super(ncinput)
  end

  def id
    @hook.call
    super
  end
end

RSpec.describe Notcurses::Menu do
  let(:key) { Notcurses::Key }
  let(:quit) { ev("q".ord, modifiers: [:ctrl]) }
  let(:alt_f) { ev("f".ord, modifiers: [:alt]) }
  # File (0, with an item after a separator) | Edit (1) | divider (2) | Help (3, on the right)
  let(:sections) do
    [{name: "File", shortcut: alt_f, items: ["New", nil, {desc: "Quit", shortcut: quit}]},
      {name: "Edit", items: %w[Cut Copy]},
      :right,
      {name: "Help", shortcut: ev(key::F01), items: ["About"]}]
  end

  def ev(id, **opts) = Notcurses::Input.synthesize(id, **opts)

  def click(y, x) = ev(Notcurses::Key::BUTTON1, evtype: :release, y: y, x: x)

  def row_text(plane, y)
    (0...plane.dim_x).map do |x|
      Notcurses::Util.take_string(Notcurses::FFI.ncplane_at_yx(plane.to_ptr, y, x, nil, nil))
    end.join
  end

  # Foreground color (0xRRGGBB) of the cell.
  def fg_at(plane, y, x)
    channels = ::FFI::MemoryPointer.new(:uint64)
    Notcurses::Util.free(Notcurses::FFI.ncplane_at_yx(plane.to_ptr, y, x, nil, channels))
    Notcurses::Channels.new(value: channels.read_uint64).fg_rgb24
  end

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

  describe "with an open context" do
    include_context "with a notcurses context"

    let(:std) { nc.stdplane }

    def new_menu(**opts, &block) = described_class.open(nc.stdplane, sections: sections, **opts, &block)

    it "new creates a child plane of parent, as wide as parent, and draws the bar" do
      before = nc.stats.planes
      new_menu do |menu|
        plane = menu.plane
        expect(plane).not_to equal(std)
        expect(plane.parent).to eq(std)
        expect(plane.dims).to eq([6, std.dim_x]) # 3 + the longest section
        expect(plane.yx).to eq([0, 0])
        expect(plane).to be_widget_plane
        expect(std).not_to be_widget_plane
        expect(nc.stats.planes).to eq(before + 1)
        header = row_text(plane, 0)
        expect(header).to start_with("  File  Edit")
        expect(header.rstrip).to end_with("Help")
        expect(menu.context).to equal(nc)
      end
      expect(nc.stats.planes).to eq(before)
      expect(std).not_to be_closed
    end

    it "bottom: true puts the bar at the bottom of parent" do
      parent = std.create_child(rows: 10, cols: 30)
      described_class.open(parent, sections: sections, bottom: true) do |menu|
        expect(menu.plane.yx).to eq([4, 0])
        expect(row_text(menu.plane, 5)).to include("File")
      end
      parent.close
    end

    it "the plane of the menu follows the width of parent" do
      parent = std.create_child(rows: 8, cols: 30)
      described_class.open(parent, sections: sections) do |menu|
        parent.resize(8, 50)
        expect(menu.plane.dim_x).to eq(50)
        expect(row_text(menu.plane, 0).rstrip).to end_with("Help")
      end
      parent.close
    end

    it "unroll, rollup and selected" do
      new_menu do |menu|
        expect(menu.selected).to be_nil
        expect(menu.unroll(0)).to be true
        item = menu.selected
        expect([item.section, item.desc, item.shortcut]).to eq(["File", "New", nil])
        expect(row_text(menu.plane, 2)).to include("New")
        expect(menu.unroll(1)).to be true
        expect(menu.selected.desc).to eq("Cut")
        expect(menu.unroll(2)).to be false # the divider
        expect(menu.selected.desc).to eq("Cut") # no change
        expect(menu.rollup).to equal(menu)
        expect(menu.selected).to be_nil
        expect(menu.rollup.selected).to be_nil
        expect { menu.unroll(4) }.to raise_error(ArgumentError)
        expect { menu.unroll(-1) }.to raise_error(ArgumentError)
        expect { menu.unroll("File") }.to raise_error(TypeError)
      end
    end

    it "next_item and prev_item skip the separators, in a circular way" do
      new_menu do |menu|
        # without open sections it unrolls the first one and moves from its selected item
        expect(menu.next_item.desc).to eq("Quit")
        expect(menu.next_item.desc).to eq("New")
        expect(menu.prev_item.desc).to eq("Quit")
        expect(menu.selected.shortcut).to eq(ev("Q".ord, modifiers: [:ctrl]))
      end
    end

    it "next_section and prev_section go through the sections, skipping the divider" do
      new_menu do |menu|
        expect(menu.next_section).to be true
        expect(menu.selected.section).to eq("File")
        expect(menu.next_section).to be true
        expect(menu.selected.section).to eq("Edit")
        expect(menu.next_section).to be true
        expect(menu.selected.section).to eq("Help")
        expect(menu.next_section).to be true
        expect(menu.selected.section).to eq("File")
        expect(menu.prev_section).to be true
        expect(menu.selected.section).to eq("Help")
        menu.rollup
        expect(menu.prev_section).to be true
        expect(menu.selected.section).to eq("Help")
      end
    end

    it "Item is a frozen value object with the normalized shortcut" do
      new_menu do |menu|
        menu.unroll(0)
        quit_item = menu.next_item
        expect(quit_item).to be_frozen
        expect(quit_item.shortcut.id).to eq("Q".ord) # Ctrl+q arrives as 'Q' with Ctrl
        expect(quit_item.shortcut.ctrl?).to be true
        expect(quit_item.shortcut).to eq(ev("Q".ord, modifiers: [:ctrl]))
        expect(quit_item.inspect).to include("File", "Quit")
        expect(menu.selected).to equal(quit_item)
      end
    end

    it "set_item_enabled and item_enabled?: the disabled item is skipped and an empty section does not open" do
      new_menu do |menu|
        expect(menu.item_enabled?("Edit", "Cut")).to be true
        expect(menu.set_item_enabled("Edit", "Cut", false)).to equal(menu)
        expect(menu.item_enabled?("Edit", "Cut")).to be false
        expect(menu.unroll(1)).to be true
        expect(menu.selected.desc).to eq("Copy")
        expect(menu.next_item.desc).to eq("Copy")
        expect(menu.set_item_enabled("Edit", "Cut", false)).to equal(menu) # state unchanged: no call
        menu.set_item_enabled("Edit", "Copy", false)
        expect(menu.selected).to be_nil # the open section without items is closed
        expect(fg_at(menu.plane, 0, 8)).to eq(0xdddddd) # gray header
        expect(menu.unroll(1)).to be false
        menu.set_item_enabled("Edit", "Copy", true)
        expect(fg_at(menu.plane, 0, 8)).not_to eq(0xdddddd)
        expect(menu.unroll(1)).to be true
        expect(menu.selected.desc).to eq("Copy")
        menu.set_item_enabled("Edit", "Cut", true)
        expect(menu.prev_item.desc).to eq("Cut")
      end
    end

    it "selected does not return an item that was selected and then disabled" do
      new_menu do |menu|
        menu.unroll(0)
        expect(menu.selected.desc).to eq("New")
        menu.set_item_enabled("File", "New", false)
        expect(menu.selected).to be_nil
        expect(menu.next_item.desc).to eq("Quit")
      end
    end

    it "set_item_enabled rejects the cases that make the C code segfault" do
      new_menu do |menu|
        expect { menu.set_item_enabled("Help", "About", false) }.to raise_error(Notcurses::WidgetError, /divider/)
        expect { menu.set_item_enabled("File", "Quit", false) }.to raise_error(Notcurses::WidgetError, /separator/)
        expect { menu.set_item_enabled("Nessuna", "New", false) }.to raise_error(ArgumentError, /section/)
        expect { menu.set_item_enabled("File", "Open", false) }.to raise_error(ArgumentError, /item/)
        expect { menu.set_item_enabled("File", "New", "no") }.to raise_error(TypeError)
        expect { menu.item_enabled?(:File, "New") }.to raise_error(TypeError)
        expect(menu.item_enabled?("Help", "About")).to be true
      end
    end

    it "without sections that can open next_section, prev_section and next_item do not call the C code (infinite loop)" do
      described_class.open(std, sections: [{name: "Solo", items: %w[a]}]) do |menu|
        menu.set_item_enabled("Solo", "a", false)
        expect([menu.next_section, menu.prev_section]).to eq([false, false])
        expect([menu.next_item, menu.prev_item]).to eq([nil, nil])
        expect(menu.unroll(0)).to be false
      end
    end

    it "with the divider in first place next_item and prev_item do not read sections[-1]" do
      described_class.open(std, sections: [:right, {name: "Solo", items: %w[a b]}]) do |menu|
        expect(menu.next_item.desc).to eq("b")
        menu.rollup
        expect(menu.prev_item.desc).to eq("a") # the section remembers the selected item
      end
    end

    it "offer_input: section shortcuts, arrows, Esc" do
      new_menu do |menu|
        expect(menu.offer_input(alt_f)).to be true
        expect(menu.selected.desc).to eq("New")
        expect(menu.offer_input(ev(key::DOWN))).to be true
        expect(menu.selected.desc).to eq("Quit")
        expect(menu.offer_input(ev(key::UP))).to be true
        expect(menu.offer_input(ev(key::SCROLL_DOWN))).to be true
        expect(menu.offer_input(ev(key::SCROLL_UP))).to be true
        expect(menu.offer_input(ev(key::RIGHT))).to be true
        expect(menu.selected.section).to eq("Edit")
        expect(menu.offer_input(ev(key::LEFT))).to be true
        expect(menu.selected.section).to eq("File")
        expect(menu.offer_input(ev(key::ESC))).to be true
        expect(menu.selected).to be_nil
        expect(menu.offer_input(ev(key::ESC))).to be false # nothing open
        expect(menu.offer_input(ev(key::F01))).to be true # shortcut of Help
        expect(menu.selected.desc).to eq("About")
      end
    end

    it "offer_input does not consume releases, empty events, item shortcuts and shortcuts with y or x other than 0" do
      described_class.open(std, sections: [{name: "Senza", items: %w[a]}, {name: "Con", shortcut: alt_f, items: %w[b]}]) do |menu|
        expect(menu.offer_input(ev(0))).to be false # the C code would open the section without a shortcut
        expect(menu.selected).to be_nil
        expect(menu.offer_input(ev(0xffff_ffff))).to be false
        expect(menu.offer_input(ev("f".ord, modifiers: [:alt], evtype: :release))).to be false
        expect(menu.offer_input(ev("f".ord, modifiers: [:alt], y: 3))).to be false
        expect(menu.offer_input(ev(key::DOWN))).to be false # nothing open
        expect(menu.offer_input(ev("f".ord, modifiers: [:alt], evtype: :unknown))).to be true
      end
      new_menu do |menu|
        menu.unroll(0)
        expect(menu.offer_input(quit)).to be false # the shortcuts of the items belong to the application
        expect { menu.offer_input(:quit) }.to raise_error(TypeError)
      end
    end

    it "offer_input and mouse_selected with the mouse: header and items" do
      new_menu do |menu|
        expect(menu.offer_input(click(0, 3))).to be true # on "File"
        expect(menu.selected.desc).to eq("New")
        # items from row 2 (row 1: border), columns after the left border
        expect(menu.mouse_selected(click(4, 4)).desc).to eq("Quit")
        expect(menu.selected.desc).to eq("New") # mouse_selected does not change the selection
        expect(menu.mouse_selected(click(3, 4))).to be_nil # separator
        expect(menu.mouse_selected(ev(key::BUTTON1, evtype: :press, y: 4, x: 4))).to be_nil
        expect(menu.mouse_selected(ev(0))).to be_nil
        expect(menu.offer_input(click(4, 4))).to be true # the C function returns false
        expect(menu.selected.desc).to eq("Quit")
        expect(menu.offer_input(click(0, 9))).to be true # on "Edit"
        expect(menu.selected.section).to eq("Edit")
        expect(menu.offer_input(click(0, 9))).to be true # again: it closes
        expect(menu.selected).to be_nil
        expect(menu.offer_input(click(20, 20))).to be false # outside the menu
        expect { menu.mouse_selected(nil) }.to raise_error(TypeError)
      end
    end

    context "click on the items of the open section (ICH-219)" do
      let(:right_long) do
        [{name: "File", items: ["New", nil, "Quit"]}, :right, {name: "Aiuto in linea", items: ["Info", nil, "Sito"]}]
      end

      # Click in coordinates of the plane of the menu.
      def tap(menu, y, x) = click(menu.plane.abs_y + y, menu.plane.abs_x + x)

      # Columns of row y between the two vertical borders of the drawn box.
      def drawn(menu, y)
        ptr = menu.plane.to_ptr
        bars = (0...menu.plane.dim_x).select do |x|
          Notcurses::Util.take_string(Notcurses::FFI.ncplane_at_yx(ptr, y, x, nil, nil)) == "│"
        end
        expect(bars.size).to eq(2)
        ((bars[0] + 1)...bars[1]).to_a
      end

      # Columns of row y in which mouse_selected finds an item.
      def found(menu, y) = (0...menu.plane.dim_x).select { |x| menu.mouse_selected(tap(menu, y, x)) }

      # Row of the item index of an open section with count items.
      def item_row(menu, index, count, bottom) = bottom ? menu.plane.dim_y - count - 2 + index : 2 + index

      # In each cell outside the bar offer_input selects the item that mouse_selected finds there, or changes nothing.
      def expect_coherent_clicks(menu, bottom)
        bar = bottom ? menu.plane.dim_y - 1 : 0
        (0...menu.plane.dim_y).each do |y|
          next if y == bar

          (0...menu.plane.dim_x).each do |x|
            before = menu.selected
            under = menu.mouse_selected(tap(menu, y, x))
            expect(menu.offer_input(tap(menu, y, x))).to be(!under.nil?)
            expect(menu.selected).to equal(under || before)
          end
        end
      end

      it "a click on a separator does not remove the selection" do
        # the C code read an uninitialized flag (menu.c:172-175, 722): the defect depended on the memory
        20.times do
          new_menu do |menu|
            menu.unroll(0)
            expect(menu.offer_input(click(3, 4))).to be false
            expect(menu.selected.desc).to eq("New")
          end
        end
      end

      it "a click on a separator, on a disabled item or outside the items does not reach the C code" do
        new_menu do |menu|
          menu.set_item_enabled("Edit", "Copy", false)
          menu.unroll(0)
          expect(Notcurses::FFI).not_to receive(:ncmenu_offer_input)
          expect(menu.offer_input(click(3, 4))).to be false # separator
          expect(menu.selected.desc).to eq("New")
          menu.unroll(1)
          expect(menu.offer_input(click(3, 10))).to be false # "Copy", disabled
          expect(menu.offer_input(click(4, 10))).to be false # bottom border
          expect(menu.offer_input(click(2, 20))).to be false # to the right of the box
          expect(menu.selected.desc).to eq("Cut")
          menu.rollup
          expect(menu.offer_input(click(2, 10))).to be false # no open section
        end
      end

      it "an open section without a selected item does not receive clicks" do
        described_class.open(std, sections: [{name: "S", items: ["a", nil]}]) do |menu|
          menu.set_item_enabled("S", "a", false)
          expect(menu.unroll(0)).to be true # the C code counts the separator among the enabled items (menu.c:178)
          expect(menu.selected).to be_nil
          expect(Notcurses::FFI).not_to receive(:ncmenu_offer_input)
          [2, 3].each do |y|
            expect(menu.mouse_selected(click(y, 3))).to be_nil
            expect(menu.offer_input(click(y, 3))).to be false
          end
        end
      end

      [false, true].each do |bottom|
        it "finds the items of a section on the right with the name longer than the items#{" (bar at the bottom)" if bottom}" do
          described_class.open(std, sections: right_long, bottom: bottom) do |menu|
            menu.unroll(2)
            info, sep, sito = Array.new(3) { |i| item_row(menu, i, 3, bottom) }
            cols = drawn(menu, info)
            expect(cols.size).to eq(4)
            expect(found(menu, info)).to eq(cols)
            expect(found(menu, sito)).to eq(cols)
            expect(found(menu, sep)).to eq([])
            expect(menu.mouse_selected(tap(menu, sito, cols.first)).desc).to eq("Sito")
            expect(menu.selected.desc).to eq("Info") # mouse_selected does not change the selection
            # the C code looked for the items 10 columns further right: width of the name minus width of the items
            expect(menu.offer_input(tap(menu, sito, cols.last + 10))).to be false
            expect(menu.selected.desc).to eq("Info")
            expect(menu.offer_input(tap(menu, sito, cols.last))).to be true
            expect(menu.selected.desc).to eq("Sito")
            expect_coherent_clicks(menu, bottom)
          end
        end
      end

      it "finds the items of a section on the left that notcurses moves because it does not fit" do
        parent = std.create_child(rows: 8, cols: 58)
        sections = [{name: "File", items: ["New"]}, {name: "Larga", items: ["x" * 49, "B"]}]
        described_class.open(parent, sections: sections) do |menu|
          expect(menu.plane.dim_x).to eq(59)
          menu.unroll(1)
          cols = drawn(menu, 2)
          expect(cols).to eq((7..55).to_a) # the name starts at column 8, the box at column 6
          expect(found(menu, 2)).to eq(cols)
          expect(found(menu, 3)).to eq(cols)
          expect_coherent_clicks(menu, false)
        end
        parent.close
      end

      [false, true].each do |bottom|
        it "selects an item that the C code looks for outside the plane, after a resize#{" (bar at the bottom)" if bottom}" do
          parent = std.create_child(rows: 8, cols: 20)
          sections = [{name: "File", items: ["N"]}, {name: "B", items: %w[X Y]}]
          described_class.open(parent, sections: sections, bottom: bottom) do |menu|
            menu.unroll(1)
            parent.resize(8, 9)
            y = item_row(menu, 1, 2, bottom)
            expect(drawn(menu, y)).to eq([5]) # the C code looks for the item in column 9 (menu.c:662), the plane has 9
            expect(menu.mouse_selected(tap(menu, y, 5)).desc).to eq("Y")
            expect(menu.offer_input(tap(menu, y, 5))).to be true
            expect(menu.selected.desc).to eq("Y")
            expect_coherent_clicks(menu, bottom)
          end
          parent.close
        end
      end

      it "finds no items if the box does not fit in the plane and notcurses does not draw it" do
        wide = {items: %w[AAAAAAA BBBBBBB]}
        [[wide.merge(name: "F")], [{name: "F", items: ["a"]}, :right, wide.merge(name: "Z")]].each do |sections|
          parent = std.create_child(rows: 8, cols: 20)
          described_class.open(parent, sections: sections) do |menu|
            menu.unroll(sections.size - 1)
            # the plane of the menu shrinks, then ncmenu_unroll fails before the box (menu.c:365, 374, 473-482)
            expect { parent.resize(8, 10) }.to raise_error(Notcurses::PlaneError)
            expect(menu.plane.dim_x).to eq(10)
            (1...menu.plane.dim_y).each do |y|
              expect(row_text(menu.plane, y)).not_to include("│")
              expect(found(menu, y)).to eq([])
            end
            expect_coherent_clicks(menu, false)
            expect(menu.selected.desc).to eq("AAAAAAA")
          end
          parent.close
        end
      end

      it "measures the items with a shortcut as the C code does" do
        items = [{desc: "Quit", shortcut: quit}, nil, {desc: "Apri", shortcut: ev("a".ord, modifiers: %i[alt ctrl])},
          {desc: "é", shortcut: ev("é".ord)}]
        rows = [2, 4, 5]
        [[{name: "File", items: items}], [{name: "F", items: ["a"]}, :right, {name: "Z", items: items}]].each do |sections|
          described_class.open(std, sections: sections) do |menu|
            menu.unroll(sections.size - 1)
            cols = drawn(menu, 2)
            expect(cols.size).to eq(16) # "Apri", two spaces, "Alt+Ctrl+A"
            rows.each { |y| expect(found(menu, y)).to eq(cols) }
            expect(found(menu, 3)).to eq([])
            expect_coherent_clicks(menu, false)
          end
        end
      end
    end

    it "validates the sections before the C call" do
      item_sc = ->(id) { [{name: "S", items: [{desc: "a", shortcut: ev(id)}]}] }
      expect { described_class.new(:std, sections: sections) }.to raise_error(TypeError)
      expect { described_class.new(std) }.to raise_error(ArgumentError)
      expect { described_class.new(std, sections: []) }.to raise_error(ArgumentError)
      expect { described_class.new(std, sections: "File") }.to raise_error(TypeError)
      expect { described_class.new(std, sections: [:right]) }.to raise_error(ArgumentError, /only section/)
      expect { described_class.new(std, sections: [:right, :right, {name: "a", items: ["x"]}]) }
        .to raise_error(ArgumentError, /divider/)
      expect { described_class.new(std, sections: [:left]) }.to raise_error(TypeError)
      expect { described_class.new(std, sections: [{items: ["x"]}]) }.to raise_error(TypeError)
      expect { described_class.new(std, sections: [{name: "a", items: ["x"], colore: 1}]) }
        .to raise_error(ArgumentError, /keys/)
      expect { described_class.new(std, sections: [{name: "a", items: []}]) }.to raise_error(ArgumentError)
      expect { described_class.new(std, sections: [{name: "a", items: [nil, nil]}]) }.to raise_error(ArgumentError)
      expect { described_class.new(std, sections: [{name: "a", items: "x"}]) }.to raise_error(TypeError)
      expect { described_class.new(std, sections: [{name: "a", items: [1]}]) }.to raise_error(TypeError)
      expect { described_class.new(std, sections: [{name: "a\n", items: ["x"]}]) }.to raise_error(ArgumentError)
      expect { described_class.new(std, sections: [{name: "a", items: [{desc: "\t"}]}]) }.to raise_error(ArgumentError)
      expect { described_class.new(std, sections: [{name: "a", items: [{desc: "x", tasto: 1}]}]) }
        .to raise_error(ArgumentError)
      expect { described_class.new(std, sections: [{name: "a", items: [{desc: "x", shortcut: "q"}]}]) }
        .to raise_error(TypeError)
      # item shortcuts from U+0800: buffer overflow (U+10000 and the Keys: abort of the process)
      [0x800, 0xffff, 0x10000, 0x1f600, Notcurses::Key::UP, Notcurses::Key::F01, 0x1b, 0x85, 0].each do |id|
        expect { described_class.new(std, sections: item_sc.call(id)) }.to raise_error(ArgumentError)
      end
      expect { described_class.new(std, sections: [{name: "a", shortcut: ev(0), items: ["x"]}]) }
        .to raise_error(ArgumentError)
      expect { described_class.new(std, sections: sections, bottom: 1) }.to raise_error(TypeError)
      expect { described_class.new(std, sections: sections, header_channels: "grigio") }.to raise_error(TypeError)
      expect(nc.stats.planes).to eq(1)
    end

    # ICH-789: parent.is_a?(Plane), which can lie, accepted an object that then reached to_ptr (A-FFI). Plane ===
    # rejects it without calling its methods.
    it "new rejects a parent that claims to be a Plane without calling its methods (ICH-789)" do
      hostile = NcHelpers::Hostile.new(is_a?: true)
      expect { described_class.new(hostile, sections: [{name: "File", items: ["Apri"]}]) }
        .to raise_error(TypeError, "parent must be Notcurses::Plane, not NcHelpers::Hostile")
      expect(hostile.calls).to be_empty
    end

    # ICH-789: shortcut! accepted a fake shortcut (an is_a? that lies), and its id closed parent; the pointer read
    # before mirror_sections reached the C code freed. Now the check is Input === and the pointer is read again after
    # the sections.
    it "new rejects a shortcut that claims to be an Input without calling its methods (ICH-789)" do
      parent = std.create_child(rows: 5, cols: 30)
      fake = MenuFakeInput.new(0x66) { parent.close }
      expect(Notcurses::FFI).not_to receive(:ncmenu_create)
      expect { described_class.new(parent, sections: [{name: "File", shortcut: fake, items: ["Apri"]}]) }
        .to raise_error(TypeError, "sections[0][:shortcut] must be Notcurses::Input or nil, not MenuFakeInput")
      expect(fake.calls).to be_empty
      expect(parent).not_to be_closed
      parent.close
    end

    # ICH-789: a real Input with a redefined id that closes parent inside mirror_sections: the pointer of the parent is
    # read again after the sections, so the creation gives ClosedError instead of passing the freed pointer to C.
    it "new reads the pointer of parent after the sections: a close in shortcut gives ClosedError (ICH-789)" do
      parent = std.create_child(rows: 5, cols: 30)
      hooked = MenuHookedInput.new(Notcurses::Input.synthesize("f".ord).to_ffi, -> { parent.close })
      expect(Notcurses::FFI).not_to receive(:ncmenu_create)
      expect { described_class.new(parent, sections: [{name: "File", shortcut: hooked, items: ["Apri"]}]) }
        .to raise_error(Notcurses::ClosedError)
    end

    # ICH-789: sections, and the Hash/Array sections and items of the user (subclasses with redefined methods), are
    # copied with the core methods.
    it "copies sections, and the Hash/Array sections and items of the user, without calling their methods (ICH-789)" do
      hash_class = Class.new(Hash) do
        def keys = raise("user keys")
      end
      array_class = Class.new(Array) do
        def each_with_index = raise("user each_with_index")
      end
      sec = hash_class.new
      sec[:name] = "File"
      sec[:items] = ["Apri"]
      sections_list = array_class.new
      sections_list << sec
      described_class.open(std, sections: sections_list) { |menu| expect(menu.unroll(0)).to be true }

      item = hash_class.new
      item[:desc] = "Apri"
      items_list = array_class.new
      items_list << item
      described_class.open(std, sections: [{name: "File", items: items_list}]) do |menu|
        expect(menu.unroll(0)).to be true
      end
    end

    # ICH-789: mouse_selected used input.is_a?(Input) and the code of the event after to_ptr. Input === rejects a fake
    # event without calling its methods; the real event is read before the pointer is read again.
    it "mouse_selected rejects an event that claims to be an Input without calling its methods (ICH-789)" do
      new_menu do |menu|
        fake = MenuFakeInput.new(0x71) { menu.close }
        expect { menu.mouse_selected(fake) }
          .to raise_error(TypeError, "input must be Notcurses::Input, not MenuFakeInput")
        expect(fake.calls).to be_empty
        expect(menu).not_to be_closed
      end
    end

    # ICH-789: offer_input reads the event before it reads the pointer again: closing the menu in id gives ClosedError.
    it "offer_input reads the event before the pointer, and a close in id gives ClosedError (ICH-789)" do
      new_menu do |menu|
        event = MenuHookedInput.new(Notcurses::Input.synthesize(0x71).to_ffi, -> { menu.close })
        expect(Notcurses::FFI).not_to receive(:ncmenu_offer_input)
        expect { menu.offer_input(event) }.to raise_error(Notcurses::ClosedError)
      end
    end

    it "offer_input rejects an event that claims to be an Input without calling its methods (ICH-789)" do
      new_menu do |menu|
        fake = MenuFakeInput.new(0x71) { menu.close }
        expect(Notcurses::FFI).not_to receive(:ncmenu_offer_input)
        expect { menu.offer_input(fake) }
          .to raise_error(TypeError, "input must be Notcurses::Input, not MenuFakeInput")
        expect(fake.calls).to be_empty
        expect(menu).not_to be_closed
      end
    end

    # ICH-789: the messages of set_item_enabled and locate! called inspect of the arguments (user Strings): now
    # Util.shown shows the original bytes with the core String#inspect.
    it "set_item_enabled and locate! show the original bytes without calling inspect of the argument (ICH-789)" do
      new_menu do |menu|
        sec = NcHelpers::RecordingString.new("Assente")
        item = NcHelpers::RecordingString.new("Assente")
        expect { menu.set_item_enabled(sec, "New", false) }
          .to raise_error(ArgumentError, 'the section "Assente" does not exist')
        expect { menu.set_item_enabled("File", item, false) }
          .to raise_error(ArgumentError, 'the item "Assente" does not exist in the section "File"')
        help = NcHelpers::RecordingString.new("Help")
        expect { menu.set_item_enabled(help, "About", false) }
          .to raise_error(Notcurses::WidgetError, /the section "Help" comes after the divider/)
        quit = NcHelpers::RecordingString.new("Quit")
        expect { menu.set_item_enabled("File", quit, false) }
          .to raise_error(Notcurses::WidgetError, /the item "Quit" comes after a separator/)
        expect([sec.calls, item.calls, help.calls, quit.calls]).to eq([[], [], [], []])
      end
    end

    it "accepts item shortcuts up to U+07FF and colors as Channels" do
      grey = Notcurses::Channels.new.with_fg_rgb24(0x808080)
      secs = [{name: "S", items: [{desc: "é", shortcut: ev("é".ord, modifiers: [:alt])},
        {desc: "ߛ", shortcut: ev(0x7ff)}]}]
      described_class.open(std, sections: secs, header_channels: grey, section_channels: grey.value) do |menu|
        menu.unroll(0)
        expect(menu.selected.shortcut.alt?).to be true
        expect(row_text(menu.plane, 2)).to include("Alt+é")
      end
    end

    # ICH-640: if write_header fails inside ncmenu_create, the C code frees sections and menu twice (menu.c:428-436,
    # 825-833) and the process terminates: each case runs in a child process (rule 11)
    describe "sections with which ncmenu_create terminates the process" do
      {
        "several sections after :right" => '[sec.("File"), :right, sec.("Uno"), sec.("Due")]',
        "a name with a zero-width character" => '[sec.("File"), :right, sec.("A" + (zwsp * 5))]',
        # zero columns wide for wcwidth and for notcurses, but outside the Unicode categories that Ruby gives to the
        # zero-width characters: U+3164 is a letter (Lo), U+0897 is a mark (Mn) only since Unicode 16 (Ruby 4.0)
        "a name with the hangul filler U+3164" => '[sec.("File"), :right, sec.("A" + ("\u{3164}" * 3))]',
        "a name with a mark that Ruby 3.4 does not know" => '[sec.("File"), :right, sec.(("\u{AD}\u{897}" * 3) + "Z")]',
        # for Ruby the syllable U+AC00 U+11A8 is a single grapheme, 2 columns wide; notcurses starts from U+115F, joins
        # U+0E33 and U+AC00 and splits off the final jamo U+11A8 into a zero-width cell (egcpool.h:123): only the
        # measurement of the whole name finds it, not the one per Ruby grapheme
        "a name that notcurses splits differently from Ruby" =>
          '[sec.("File"), :right, sec.("\u{115F}\u{E33}\u{AC00}\u{11A8}" * 3)]',
        "a shortcut on a name with a ZWJ emoji" => '[sec.("File"), :right, sec.(family + "X", alt_x)]',
        "names larger than the egcpool" => "[sec.(big * 3)]"
      }.each do |title, sections_source|
        it "#{title}: ArgumentError, and parent is still usable" do
          script = <<~'RUBY'.sub("SECTIONS", sections_source)
            require 'notcurses'
            sec = ->(name, shortcut = nil) { {name: name, items: ["Voce"], shortcut: shortcut} }
            alt_x = Notcurses::Input.synthesize("X".ord, modifiers: [:alt])
            zwsp = "\u{200b}"
            family = "\u{1F468}\u{200d}\u{1F469}\u{200d}\u{1F467}\u{200d}\u{1F466}"
            big = "a#{"\u{301}" * 3_000_000}"
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                    drain_input: true) do |nc|
              std = nc.stdplane
              begin
                Notcurses::Menu.new(std, sections: SECTIONS)
                puts "created"
              rescue ArgumentError
                puts "rejected"
              end
              std.putstr("ok", y: 2, x: 0)
              Notcurses::Menu.open(std, sections: [sec.("File"), :right, sec.("Aiuto")]) do |menu|
                puts "valid #{menu.unroll(2)}"
              end
              puts "planes #{nc.stats.planes}"
            end
            puts "fine"
          RUBY
          out, status, timed_out = NcHelpers.run_child(script, timeout: 60, env: {"TERM" => "xterm-256color"})
          expect(timed_out).to be(false), out
          expect(status.exitstatus).to eq(0), out
          expect(out).to include("rejected", "valid true", "planes 1", "fine")
        end
      end
    end

    describe "rules of the sections for the bar (ICH-640)" do
      let(:family) { "\u{1F468}\u{200d}\u{1F469}\u{200d}\u{1F467}\u{200d}\u{1F466}" }
      let(:alt_x) { ev("X".ord, modifiers: [:alt]) }

      def sec(name, shortcut = nil) = {name: name, items: ["Voce"], shortcut: shortcut}

      # The row of the bar: contents does not repeat a wide glyph for each of its cells, row_text does.
      def bar(menu) = menu.plane.contents(y: 0, x: 0, rows: 1)

      it "rejects several sections after :right, even the ones that the C code would write" do
        [%w[Uno Due], %w[Aiuto Z], %w[Aiuto Z Y]].each do |names|
          expect { described_class.new(std, sections: [sec("File"), :right] + names.map { |n| sec(n) }) }
            .to raise_error(ArgumentError, /only one section after the :right divider, not #{names.size}/)
        end
        expect { described_class.new(std, sections: [:right, sec("Uno"), sec("Due")]) }
          .to raise_error(ArgumentError, /only one section/)
        expect(nc.stats.planes).to eq(1)
      end

      it "rejects in the name the characters that Plane#putstr rejects, on the left and on the right" do
        ["A\u{200b}", "\u{200b}A", "A\u{1F1EE}", "A\u{3164}", "A\u{FFA0}B", "A\u{FE0F}\u{897}"].each do |name|
          [[sec(name)], [sec("File"), :right, sec(name)]].each do |sections|
            expect { described_class.new(std, sections: sections) }
              .to raise_error(ArgumentError, /sections\[\d\]\[:name\].*(zero-width|regional indicator)/)
          end
        end
        expect(nc.stats.planes).to eq(1)
      end

      it "rejects a section shortcut that the C code would underline in another cell, and accepts the section without it" do
        # the X after the emoji with ZWJ (for notcurses a single grapheme with the X: 2 columns, 9 by codepoint) and
        # after a Devanagari consonant with a vowel sign (3 columns, 4 by codepoint)
        ["#{family}X", "\u{930}\u{93E} X"].each do |name|
          [[sec(name, alt_x)], [sec("File"), :right, sec(name, alt_x)]].each do |sections|
            expect { described_class.new(std, sections: sections) }
              .to raise_error(ArgumentError, /shortcut.*shortcut: nil/)
          end
          # the advice of the message (rule 22): without the shortcut the menu is created and the section opens
          described_class.open(std, sections: [sec("File"), :right, sec(name)]) do |menu|
            expect(bar(menu)).to end_with("#{name}  ")
            expect(menu.unroll(2)).to be true
          end
        end
        expect(nc.stats.planes).to eq(1)
      end

      it "accepts a shortcut on a name with a combining accent, a wide glyph or a flag" do
        ["Cafe\u{301} X", "\u{6F22}\u{5B57}X", "\u{1F1EE}\u{1F1F9} X"].each do |name|
          described_class.open(std, sections: [sec("File"), :right, sec(name, alt_x)]) do |menu|
            expect(bar(menu)).to end_with("#{name}  ")
            expect(menu.offer_input(alt_x)).to be true
            expect(menu.selected.section).to eq(name)
          end
        end
      end

      # ICH-683: U+0600 is a Prepend: notcurses writes the whole name as a single piece 1 column wide, even if for Ruby
      # the graphemes are "\u0600\u0915\u093F" and "\uFFA0" (zero columns wide for wcwidth). The measurement of the
      # whole name accepts it.
      it "accepts a name with U+0600 that notcurses writes in a single piece 1 column wide (ICH-683)" do
        name = "\u{600}\u{915}\u{93F}\u{FFA0}"
        described_class.open(std, sections: [sec("File"), :right, sec(name)]) do |menu|
          expect(bar(menu)).to end_with("#{name}  ")
          expect(menu.unroll(2)).to be true
          expect(menu.selected.section).to eq(name)
        end
        expect(nc.stats.planes).to eq(1)
      end

      it "limits the section names to SECTION_NAMES_MAX_BYTES bytes in total" do
        max = described_class::SECTION_NAMES_MAX_BYTES
        expect(max).to eq(1 << 20)
        long = "a#{"\u{301}" * ((max - 4) / 2)}" # a grapheme of max - 3 bytes
        alt_a = ev("a".ord, modifiers: [:alt])
        expect { described_class.new(std, sections: [sec(long, alt_a), sec("abcd")]) }
          .to raise_error(ArgumentError, /more than #{max} bytes.*sections\[1\]\[:name\] brings the total to #{max + 1}/)
        expect(nc.stats.planes).to eq(1)
        # at the limit, with the shortcut that makes the C code copy the long grapheme into the pool (menu.c:337-346)
        described_class.open(std, sections: [sec(long, alt_a), :right, sec("abc")]) do |menu|
          expect(menu.unroll(0)).to be true
          expect(menu.unroll(2)).to be true
        end
      end

      it "with bottom: true a section on the right is created and opens" do
        parent = std.create_child(rows: 6, cols: 12)
        described_class.open(parent, sections: [sec("F"), :right, sec("Aiuto")], bottom: true) do |menu|
          expect(row_text(menu.plane, menu.plane.dim_y - 1)).to eq("  F  Aiuto  ")
          expect(menu.unroll(2)).to be true
        end
      ensure
        parent&.close
      end

      # ICH-684: ncmenu_create looks for the letter of the shortcut by codepoint (menu.c:43-61) and write_header
      # underlines the cell at that column (menu.c:337-345). Menu.new rejects only if the cell is wrong.
      describe "section shortcut and underlined cell (ICH-684)" do
        let(:alt_q) { ev("q".ord, modifiers: [:alt]) }
        let(:ra) { "\u{930}\u{93E}" } # Devanagari consonant with a vowel sign: 2 codepoints, 1 column

        # Underlined columns of the bar, with the style read by the C code also in the right half of a wide glyph.
        def underlined(menu)
          plane = menu.plane
          styles = ::FFI::MemoryPointer.new(:uint16)
          (0...plane.dim_x).select do |x|
            Notcurses::Util.free(Notcurses::FFI.ncplane_at_yx(plane.to_ptr, 0, x, styles, nil))
            styles.read_uint16.anybits?(Notcurses::FFI::NCSTYLE_UNDERLINE)
          end
        end

        # The shortcut opens the section: offer_input returns true even if ncmenu_unroll fails (menu.c:750).
        def opens?(menu, shortcut, name) = menu.offer_input(shortcut) && menu.selected&.section == name

        it "accepts the shortcut if the letter is not in the name" do
          hindi = "\u{92B}\u{93E}\u{907}\u{932}" # "file" in Hindi: 4 codepoints, 3 columns
          [[hindi, alt_f], ["#{ra} Xyz", alt_q], ["#{ra} X", ev(key::F01)]].each do |name, shortcut|
            [[sec(name, shortcut)], [sec("F"), :right, sec(name, shortcut)]].each do |sections|
              described_class.open(std, sections: sections) do |menu|
                expect(bar(menu)).to include(name)
                expect(underlined(menu)).to be_empty
                expect(opens?(menu, shortcut, name)).to be true
              end
            end
          end
          # an id above U+10FFFF reaches towlower as it is, as from the C code
          described_class.open(std, sections: [sec("#{ra} X", ev(0x8000_0000))]) do |menu|
            expect(underlined(menu)).to be_empty
          end
        end

        it "accepts the shortcut if the letter is in the column of its grapheme, even after a resize" do
          name = "X #{ra}"
          described_class.open(std, sections: [sec(name, alt_x)]) do |menu|
            expect(underlined(menu)).to eq([2])
            expect(opens?(menu, alt_x, name)).to be true
          end
          parent = std.create_child(rows: 6, cols: 20)
          described_class.open(parent, sections: [sec("F"), :right, sec(name, alt_x)]) do |menu|
            [20, 30, 10].each do |cols| # the bar always fits: a narrower parent is ICH-689
              parent.resize(6, cols)
              expect(bar(menu)).to end_with("#{name}  ")
              expect(underlined(menu)).to eq([cols - 5]) # the name is 3 columns wide, plus 2 margin columns
            end
            expect(opens?(menu, alt_x, name)).to be true
          end
        ensure
          parent&.close
        end

        it "looks for the letter with towlower of libc, like the C code" do
          alt_i = ev("I".ord, modifiers: [:alt])
          alt_k = ev("K".ord, modifiers: [:alt])
          # glibc maps U+0130 to i (String#downcase of Ruby gives "i̇") and the Kelvin sign U+212A to k
          {"x #{ra}" => alt_x, "\u{130} #{ra}" => alt_i, "\u{212A} #{ra}" => alt_k}.each do |name, shortcut|
            described_class.open(std, sections: [sec(name, shortcut)]) do |menu|
              expect(underlined(menu)).to eq([2])
              expect(opens?(menu, shortcut, name)).to be true
            end
          end
          {"#{ra} x" => alt_x, "#{ra} \u{130}" => alt_i, "#{ra} \u{212A}" => alt_k}.each do |name, shortcut|
            expect { described_class.new(std, sections: [sec(name, shortcut)]) }
              .to raise_error(ArgumentError, /column 3 .*column 2/)
          end
          expect(nc.stats.planes).to eq(1)
        end

        it "rejects the shortcut if the C code would underline another cell, and the advice in the message works" do
          thumbs = "\u{1F44D}\u{1F3FD}" # thumb with a skin tone: for notcurses 2 columns, 4 by codepoint
          # with U+0378 (wcwidth -1) in front the column by codepoint is 0, not negative: the C code underlines U+0378
          rejected = {"#{ra} Xyz" => [3, 2], "#{ra} X" => [3, 2], "#{thumbs}X\u{6F22}" => [4, 2], "\u{378}aX" => [0, 2]}
          rejected.each do |name, (by_cp, col)|
            [[sec(name, alt_x)], [sec("F"), :right, sec(name, alt_x)]].each do |sections|
              expect { described_class.new(std, sections: sections) }
                .to raise_error(ArgumentError, /column #{by_cp} .*column #{col}.*shortcut: nil.*in upper or lower case/)
            end
            # the advice (rule 22): without the shortcut, or with a letter that the name does not contain
            described_class.open(std, sections: [sec("F"), :right, sec(name)]) do |menu|
              expect(bar(menu)).to end_with("#{name}  ")
              expect(menu.unroll(2)).to be true
            end
            described_class.open(std, sections: [sec("F"), :right, sec(name, alt_q)]) do |menu|
              expect(underlined(menu)).to be_empty
              expect(opens?(menu, alt_q, name)).to be true
            end
          end
          expect(nc.stats.planes).to eq(1)
        end

        it "rejects a zero-width shortcut inside a grapheme, which the C code would underline in the next cell" do
          acute = ev(0x301, modifiers: [:alt])
          expect { described_class.new(std, sections: [sec("Cafe\u{301} X", acute)]) }
            .to raise_error(ArgumentError, /column 4 .*column 3/)
          expect(nc.stats.planes).to eq(1)
        end

        # With a codepoint that the libc does not know (wcwidth -1) before the letter, the column by codepoint can be
        # negative: ncmenu_create keeps it (menu.c:230-233) and write_header underlines nothing (menu.c:337), as for a
        # letter that the name does not contain.
        it "accepts the shortcut if the column by codepoint is negative, and the C code underlines nothing" do
          expect(Notcurses::FFI.wcwidth(0x378)).to eq(-1) # U+0378 is not assigned
          ["\u{378}X", "a\u{378}\u{378}Xyz"].each do |name|
            [[sec(name, alt_x)], [sec("F"), :right, sec(name, alt_x)]].each do |sections|
              described_class.open(std, sections: sections) do |menu|
                expect(underlined(menu)).to be_empty
                expect(opens?(menu, alt_x, name)).to be true
              end
            end
          end
          expect(nc.stats.planes).to eq(1)
        end

        # A negative wcwidth can make the sum of the wcwidth values equal to ncstrwidth even with a wrong column by
        # codepoint. If Menu.new accepted the name, after :right the cell would fall outside the plane and ncmenu_create
        # would free the menu twice (menu.c:428-436): the case runs in a child process (rule 11).
        it "rejects the shortcut when a negative wcwidth makes the two measurements of the name equal" do
          script = <<~'RUBY'
            require 'notcurses'
            name = "\u{1F468}\u{200D}\u{1F469}X\u{378}\u{378}\u{378}"
            alt_x = Notcurses::Input.synthesize("x".ord, modifiers: [:alt])
            sections = lambda do |key|
              [{name: "F", items: ["Voce"]}, :right, {name: name, items: ["Voce"], shortcut: key}]
            end
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                    drain_input: true) do |nc|
              puts "widths #{name.each_codepoint.sum { |cp| Notcurses::FFI.wcwidth(cp) }} " \
                   "#{Notcurses::FFI.ncstrwidth(name, nil, nil)}"
              begin
                Notcurses::Menu.new(nc.stdplane, sections: sections.(alt_x)).close
                puts "created"
              rescue ArgumentError => e
                puts "rejected: #{e.message}"
              end
              Notcurses::Menu.open(nc.stdplane, sections: sections.(nil)) { |menu| puts "without: #{menu.unroll(2)}" }
            end
            puts "fine"
          RUBY
          out, status, timed_out = NcHelpers.run_child(script, timeout: 60, env: {"TERM" => "xterm-256color"})
          expect(timed_out).to be(false), out
          expect(status.exitstatus).to eq(0), out
          expect(out).to include("widths 2 2", "without: true", "fine")
          expect(out).to match(/rejected: .*column 4 .*column 0/)
          expect(out).not_to include("created")
        end

        # Criterion 4: notcurses 3.0.18 starts only with a UTF-8 or ASCII locale (notcurses.c:1208-1220), and in the
        # ASCII locale Widget#text! rejects every non-ASCII name, with or without the shortcut.
        it "in the ASCII locale a section with a shortcut has an ASCII name, like every section" do
          script = <<~'RUBY'
            require 'notcurses'
            sec = ->(name, shortcut = nil) { {name: name, items: ["Voce"], shortcut: shortcut} }
            alt_f = Notcurses::Input.synthesize("f".ord, modifiers: [:alt])
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                    drain_input: true, inhibit_setlocale: true) do |nc|
              puts "charmap #{Encoding.locale_charmap}"
              Notcurses::Menu.open(nc.stdplane, sections: [sec.("File", alt_f)]) do |menu|
                puts "ascii #{menu.offer_input(alt_f) && menu.selected.section}"
              end
              [nil, alt_f].each do |shortcut|
                Notcurses::Menu.new(nc.stdplane, sections: [sec.("Caf\u{E9} f", shortcut)])
                puts "created"
              rescue ArgumentError => e
                puts "rejected #{shortcut ? "with" : "without"}: #{e.message}"
              end
            end
            puts "fine"
          RUBY
          env = {"TERM" => "xterm-256color", "LC_ALL" => "C", "LANG" => "C", "LC_CTYPE" => nil}
          out, status, timed_out = NcHelpers.run_child(script, timeout: 60, env: env)
          expect(timed_out).to be(false), out
          expect(status.exitstatus).to eq(0), out
          expect(out).to include("charmap ANSI_X3.4-1968", "ascii File", "fine")
          expect(out).to match(/rejected without: .*non-printable/).and match(/rejected with: .*non-printable/)
          expect(out).not_to include("created")
        end

        # Criterion 3: for each name that Menu.new accepts, the real menu does not terminate the process and underlines
        # the glyph that contains the first character equal to the letter for towlower, or no glyph. The oracle takes
        # the glyphs from the bar of the same menu without a shortcut, not from the rule of Menu.
        it "on random names always underlines the glyph of the letter, or none" do
          script = <<~'RUBY'.sub("SEED", RSpec.configuration.seed.to_s)
            require 'notcurses'
            $stdout.sync = true # if the C code ends the process, the output keeps the seed, the last case and the FAILs
            F = Notcurses::FFI
            seed = SEED
            puts "seed #{seed}"
            rng = Random.new(seed)
            ascii = ["X", "x", "a", "K", "i", "I", " "]
            # U+0378 is not assigned (wcwidth -1): the column by codepoint can be negative
            tokens = ascii + ["\u{930}\u{93E}", "\u{92B}\u{93E}", "\u{915}\u{94D}\u{937}", "\u{E01}\u{E33}",
                              "\u{E01}\u{E34}", "e\u{301}", "\u{6F22}", "\u{1F44D}", "\u{1F44D}\u{1F3FD}",
                              "\u{1F468}\u{200D}\u{1F469}", "\u{200D}", "\u{2764}\u{FE0F}", "\u{1F1EE}\u{1F1F9}",
                              "\u{212A}", "\u{130}", "\u{3A3}", "\u{3C3}", "\u{378}"]
            ids = ["X", "x", "K", "k", "I", "i", "\u{3C3}"].map(&:ord) + [Notcurses::Key::F01, 0x301]
            counts = Hash.new(0)
            styles = ::FFI::MemoryPointer.new(:uint16)
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                    drain_input: true) do |nc|
              600.times do
                pool = rng.rand < 0.15 ? ascii : tokens
                name = Array.new(rng.rand(1..5)) { pool.sample(random: rng) }.join
                id = ids.sample(random: rng)
                shortcut = Notcurses::Input.synthesize(id, modifiers: [:alt])
                right = rng.rand(2).zero?
                sections = lambda do |key|
                  sec = {name: name, items: ["Voce"], shortcut: key}
                  right ? [{name: "F", items: ["Voce"]}, :right, sec] : [sec]
                end
                puts "case #{name.inspect} id=#{id} right=#{right}"
                parent = nc.stdplane.create_child(rows: 4, cols: [6, 80].sample(random: rng))
                begin
                  base = Notcurses::Menu.new(parent, sections: sections.(nil))
                rescue ArgumentError
                  counts[:invalid] += 1
                  next
                end
                # glyphs of the name in the bar without a shortcut: [columns, text]. A glyph takes the columns of its
                # width: the right half of a wide glyph can repeat the text (a long EGC) or be ""
                cols = F.ncstrwidth(name, nil, nil)
                start = right ? base.plane.dim_x - cols - 2 : 2
                glyphs = []
                x = start
                while x < start + cols
                  egc = Notcurses::Util.take_string(F.ncplane_at_yx(base.plane.to_ptr, 0, x, nil, nil))
                  width = [F.ncstrwidth(egc, nil, nil), 1].max
                  glyphs << [(x...(x + width)).to_a, egc]
                  x += width
                end
                base.close
                target = F.towlower(id)
                hit = glyphs.find { |_, egc| egc.each_codepoint.any? { |cp| F.towlower(cp) == target } }
                # with a negative column by codepoint the C code underlines nothing (menu.c:337)
                by_codepoint = name.each_char.take_while { |c| F.towlower(c.ord) != target }.sum { |c| F.wcwidth(c.ord) }
                begin
                  menu = Notcurses::Menu.new(parent, sections: sections.(shortcut))
                rescue ArgumentError => e
                  counts[e.message.include?("column") ? :rejected : :other] += 1
                  next
                end
                got = (0...menu.plane.dim_x).select do |x|
                  Notcurses::Util.free(F.ncplane_at_yx(menu.plane.to_ptr, 0, x, styles, nil))
                  styles.read_uint16.anybits?(F::NCSTYLE_UNDERLINE)
                end
                expected = hit && !by_codepoint.negative? ? hit[0] : []
                puts "FAIL underlined #{name.inspect} id=#{id} right=#{right}: #{got} instead of #{expected}" if got != expected
                opened = menu.offer_input(shortcut) && menu.selected&.section == name
                puts "FAIL opening #{name.inspect} id=#{id} right=#{right}" unless opened
                mixed = name.each_codepoint.sum { |cp| F.wcwidth(cp) } != cols
                kind = if name.ascii_only? then :ascii
                       elsif hit.nil? then :absent
                       elsif by_codepoint.negative? then :unmarked
                       elsif mixed then :slow
                       else :fast
                       end
                counts[kind] += 1
                menu.close
              ensure
                parent.close
              end
            end
            puts "counts #{counts.map { |kind, n| "#{kind}=#{n}" }.join(" ")}"
            puts "fine"
          RUBY
          out, status, timed_out = NcHelpers.run_child(script, timeout: 120, env: {"TERM" => "xterm-256color"})
          # in the messages only the last case, the one in progress if the C code terminated the process
          cases = out.lines.grep(/^case /)
          diag = out.lines.grep_v(/^case /).join + cases.last.to_s
          expect(timed_out).to be(false), diag
          expect(status.exitstatus).to eq(0), diag
          expect(out).not_to include("FAIL"), diag
          counts = out[/^counts (.*)$/, 1].to_s.scan(/(\w+)=(\d+)/).to_h { |kind, n| [kind.to_sym, n.to_i] }
          expect(counts.values_at(:ascii, :absent, :fast, :slow, :rejected)).to all(be_positive), diag
          expect(counts[:other]).to be_nil, diag
          expect(out).to include("fine")
        end
      end
    end

    it "close destroys the plane of the menu but not parent, is idempotent, then ClosedError" do
      parent = std.create_child(rows: 10, cols: 30)
      menu = described_class.new(parent, sections: sections)
      plane = menu.plane
      expect(menu.close).to be_nil
      expect([menu, plane]).to all(be_closed)
      expect(parent).not_to be_closed
      expect(menu.destroy).to be_nil
      expect { menu.unroll(0) }.to raise_error(Notcurses::ClosedError)
      expect { menu.rollup }.to raise_error(Notcurses::ClosedError)
      expect { menu.next_section }.to raise_error(Notcurses::ClosedError)
      expect { menu.prev_section }.to raise_error(Notcurses::ClosedError)
      expect { menu.next_item }.to raise_error(Notcurses::ClosedError)
      expect { menu.prev_item }.to raise_error(Notcurses::ClosedError)
      expect { menu.selected }.to raise_error(Notcurses::ClosedError)
      expect { menu.mouse_selected(click(0, 0)) }.to raise_error(Notcurses::ClosedError)
      expect { menu.offer_input(alt_f) }.to raise_error(Notcurses::ClosedError)
      expect { menu.set_item_enabled("File", "New", false) }.to raise_error(Notcurses::ClosedError)
      expect { menu.item_enabled?("File", "New") }.to raise_error(Notcurses::ClosedError)
      expect { menu.plane }.to raise_error(Notcurses::ClosedError)
      parent.close
    end

    it "open with a block returns the value of the block and closes the menu" do
      kept = nil
      result = new_menu do |menu|
        kept = menu
        menu.next_item.desc
      end
      expect(result).to eq("Quit")
      expect(kept).to be_closed
    end

    it "survives the destruction of parent; family_destroy of an ancestor refuses" do
      grand = std.create_child(rows: 12, cols: 40)
      parent = grand.create_child(rows: 10, cols: 30)
      menu = described_class.new(parent, sections: sections)
      expect { grand.family_destroy }.to raise_error(Notcurses::PlaneError, /widget/)
      parent.close
      expect(menu.plane.parent).to eq(grand)
      expect(menu.unroll(0)).to be true
      menu.close
      grand.family_destroy
    end

    it "cannot be created inside a callback called by notcurses" do
      parent = std.create_child(rows: 3, cols: 3)
      parent.create_child(rows: 1, cols: 1, resize: ->(_p) { described_class.new(std, sections: sections) })
      expect { parent.resize(4, 4) }.to raise_error(Notcurses::WidgetError, /callback/)
      parent.family_destroy
    end

    # ICH-789: mirror_sections and underline_in_name! called check_zero_width!, check_text! and piece_column on parent,
    # and mouse_selected/offer_input/item_under called translate_abs, dim_y and dims on @plane: Plane methods that call
    # to_ptr on the received plane. Now the reads and the operations use Util.ptr_of and the direct FFI.
    describe "planes with a redefined to_ptr (ICH-789)" do
      it "new checks name and pieces with the direct FFI, without to_ptr on parent" do
        parent = watch_to_ptr(std.create_child(rows: 10, cols: 30))
        menu = described_class.new(parent, sections: [{name: "a\u{301}\u{301}\u{301}", items: ["x"]}])
        expect(to_ptr_calls(parent)).to be_empty
        menu.close
        parent.close
      end

      it "new with a shortcut on a non-ASCII name reads piece_column without to_ptr on parent" do
        parent = watch_to_ptr(std.create_child(rows: 10, cols: 30))
        shortcut = ev("x".ord, modifiers: [:alt])
        menu = described_class.new(parent, sections: [{name: "X \u{930}\u{93E}", shortcut: shortcut, items: ["x"]}])
        expect(to_ptr_calls(parent)).to be_empty
        menu.close
        parent.close
      end

      it "mouse_selected and offer_input read the plane of the menu with the direct FFI, without to_ptr" do
        menu = described_class.new(std, sections: sections)
        menu.unroll(0)
        menu_plane = watch_to_ptr(menu.plane)
        expect(menu.mouse_selected(click(4, 4)).desc).to eq("Quit")
        expect(menu.offer_input(click(4, 4))).to be(true)
        expect(to_ptr_calls(menu_plane)).to be_empty
        menu.close
      end

      it "offer_input with bottom: true reads dim_y of the plane of the menu without to_ptr" do
        parent = std.create_child(rows: 10, cols: 30)
        menu = described_class.new(parent, sections: [{name: "File", items: ["New"]}], bottom: true)
        menu.unroll(0)
        bar_y = menu.plane.abs_y + menu.plane.dim_y - 1
        menu_plane = watch_to_ptr(menu.plane)
        expect(menu.offer_input(click(bar_y, 3))).to be(true)
        expect(to_ptr_calls(menu_plane)).to be_empty
        menu.close
        parent.close
      end
    end
  end

  describe "closing by the context" do
    it "Context#close closes the open menu" do
      menu = plane = nil
      NcHelpers.open_context do |nc|
        menu = described_class.new(nc.stdplane, sections: sections)
        plane = menu.plane
        menu.unroll(0)
      end
      expect([menu, plane]).to all(be_closed)
      expect(menu.close).to be_nil
    end

    it "Context#drop_planes closes the open menu" do
      NcHelpers.open_context do |nc|
        menu = described_class.new(nc.stdplane, sections: sections)
        nc.drop_planes
        expect(menu).to be_closed
        expect(nc.stats.planes).to eq(1)
      end
    end
  end
end
