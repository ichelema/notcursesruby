# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# Fake tab that claims to be a Notcurses::Tab and closes the widget when it answers (ICH-789).
class TabbedFakeTab
  attr_reader :calls

  def initialize(tabbed, ptr = ::FFI::Pointer::NULL, &hook)
    @tabbed = tabbed
    @ptr = ptr
    @hook = hook
    @calls = []
  end

  def nil? = false

  def is_a?(klass)
    @calls << [:is_a?, klass]
    klass == Notcurses::Tab || super
  end

  def kind_of?(klass) = is_a?(klass)
  def class = Notcurses::Tab

  def closed?
    @calls << :closed?
    @hook&.call
    false
  end

  def tabbed
    @calls << :tabbed
    @tabbed
  end

  def to_ptr
    @calls << :to_ptr
    @ptr
  end
end

# String with an inspect that closes the Tabbed: the messages of label! must not call it (ICH-789).
class TabbedInspectingString < NcHelpers::RecordingString
  def initialize(str, hook)
    @hook = hook
    super(str)
  end

  def inspect
    @hook.call
    super
  end
end

RSpec.describe Notcurses::Tabbed do
  include_context "with a notcurses context"

  let(:std) { nc.stdplane }

  # a failed example does not leave planes on the screen of the others
  after { nc.drop_planes }
  let(:draw) { ->(tab, content) { content.erase.putstr("contenuto #{tab.name}", y: 0, x: 0) } }

  def new_plane(rows: 4, cols: 20) = std.create_child(rows: rows, cols: cols)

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

  def names(tabbed) = tabbed.tabs.map(&:name)

  # Row y of the screen after a render (the empty cells do not count).
  def screen_row(y, cols = 20)
    nc.render
    (0...cols).map { |x| nc.at(y, x)&.egc.to_s }.join
  end

  # Plane of the header: the child of the plane of the widget that is not the content (the C code does not expose it).
  def header_of(tabbed)
    found = []
    pl = tabbed.plane.pile_top
    while pl
      found << pl if pl.parent.equal?(tabbed.plane) && !pl.equal?(tabbed.content_plane)
      pl = pl.below
    end
    expect(found.size).to eq(1)
    found.first
  end

  # Tabbed with the tabs a, b, c, in this order; the block writes the name in the content.
  def abc(plane = new_plane, **opts)
    tabbed = described_class.new(plane, **opts)
    %w[a b c].each { |n| tabbed.add(n, after: tabbed.tabs.last, &draw) }
    tabbed
  end

  describe ".new" do
    it "creates header and content; the plane now belongs to the widget" do
      plane = new_plane
      tabbed = described_class.new(plane, separator: " | ")
      content = tabbed.content_plane
      expect(tabbed.plane).to equal(plane)
      expect(tabbed.context).to equal(nc)
      expect(content.dims).to eq([3, 20])
      expect(content.y).to eq(1)
      expect(content.parent).to equal(plane)
      expect(plane).to be_widget_plane
      expect(content).to be_widget_plane
      expect(tabbed.tab_count).to eq(0)
      expect(tabbed.tabs).to eq([])
      expect(tabbed.selected).to be_nil
      expect(tabbed.leftmost).to be_nil
      expect(tabbed.separator).to eq(" | ")
      expect(tabbed.separator_width).to eq(3)
      expect(tabbed.redraw).to equal(tabbed)
      tabbed.close
    end

    it "with bottom: true the content is at the top and the header on the last row (ICH-220)" do
      tabbed = described_class.new(new_plane, bottom: true)
      expect(tabbed.content_plane.y).to eq(0)
      expect(tabbed.content_plane.dim_y).to eq(3)
      expect(header_of(tabbed).y).to eq(3) # the C code creates it on the last row but one (tabbed.c:191)
      tabbed.add("Basso") { |_tab, content| 3.times { |i| content.putstr("r#{i}", y: i, x: 0) } }
      tabbed.redraw
      expect([0, 1, 2, 3].map { |y| screen_row(y) }).to eq(%w[r0 r1 r2 Basso])
      tabbed.close
    end

    it "validates the arguments and leaves the plane to the caller" do
      plane = new_plane
      small = new_plane(rows: 1)
      expect { described_class.new(small) }.to raise_error(Notcurses::WidgetError, /2 rows/)
      small.close
      expect { described_class.new(plane, separator: "a\tb") }.to raise_error(ArgumentError, /control/)
      expect { described_class.new(plane, separator: "\xff".b) }.to raise_error(ArgumentError, /UTF-8/)
      expect { described_class.new(plane, separator: 5) }.to raise_error(TypeError)
      expect { described_class.new(plane, selected_channels: "rosso") }.to raise_error(TypeError)
      expect { described_class.new(plane, bottom: 1) }.to raise_error(TypeError)
      expect { described_class.new(:piano) }.to raise_error(TypeError)
      expect { described_class.new(std) }.to raise_error(Notcurses::WidgetError, /stdplane/)
      borrowed = Notcurses::Plane.new(plane.to_ptr, owned: false, context: nc, tracked: false)
      expect { described_class.new(borrowed) }.to raise_error(Notcurses::WidgetError, /borrowed/)
      expect(plane).not_to be_closed
      expect(plane).not_to be_widget_plane
      plane.close
    end

    # ICH-789: separator.nil? and Tabbed.label! called methods of the argument: a separator that claims to be nil passed
    # NULL to the C code, and inspect in a message is user code (here it closed the plane).
    it "new rejects a fake separator without calling its methods and shows the original bytes (ICH-789)" do
      plane = new_plane
      hostile = NcHelpers::Hostile.new(nil?: true)
      expect { described_class.new(plane, separator: hostile) }
        .to raise_error(TypeError, "separator must be String, not NcHelpers::Hostile")
      expect(hostile.calls).to be_empty
      expect(plane).not_to be_closed
      calls = []
      evil = TabbedInspectingString.new("\t", lambda do
        calls << :inspect
        plane.close
      end)
      expect { described_class.new(plane, separator: evil) }
        .to raise_error(ArgumentError, 'separator = "\t" contains control characters')
      expect([evil.calls, calls]).to eq([[], []])
      expect(plane).not_to be_closed
      plane.close
    end

    it "rejects the plane of a widget and a plane with a widget among its descendants" do
      parent = new_plane(rows: 8)
      inner = described_class.new(parent.create_child(rows: 3, cols: 10))
      expect { described_class.new(inner.plane) }.to raise_error(Notcurses::WidgetError, /widget/)
      expect { described_class.new(inner.content_plane) }.to raise_error(Notcurses::WidgetError, /widget/)
      expect { described_class.new(parent) }.to raise_error(Notcurses::WidgetError, /descendant/)
      expect(parent).not_to be_widget_plane
      inner.close
      tabbed = described_class.new(parent)
      tabbed.close
      expect(parent).to be_closed
    end

    it "open with a block closes the widget and the plane" do
      plane = new_plane
      result = described_class.open(plane, separator: "|") do |tabbed|
        tabbed.add("x")
        :fatto
      end
      expect(result).to eq(:fatto)
      expect(plane).to be_closed
    end

    it "cannot be created inside a callback called by notcurses" do
      parent = std.create_child(rows: 3, cols: 3)
      target = new_plane
      parent.create_child(rows: 1, cols: 1, resize: ->(_p) { described_class.new(target) })
      expect { parent.resize(4, 4) }.to raise_error(Notcurses::WidgetError, /callback/)
      expect(target).not_to be_closed
      expect(target).not_to be_widget_plane
      parent.family_destroy
      target.close
    end
  end

  describe "tab" do
    it "add puts the new tab after the selected one, or after the one of after: / before the one of before:" do
      tabbed = described_class.new(new_plane)
      s = tabbed.add("s")
      expect(tabbed.selected).to equal(s)
      expect(tabbed.leftmost).to equal(s)
      a = tabbed.add("a", after: s)
      b = tabbed.add("b", after: a)
      expect(names(tabbed)).to eq(%w[s a b])
      expect(tabbed.add("z").name).to eq("z")
      expect(names(tabbed)).to eq(%w[s z a b])
      x = tabbed.add("x", after: a, before: b)
      expect(names(tabbed)).to eq(%w[s z a x b])
      tabbed.add("y", before: s)
      expect(names(tabbed)).to eq(%w[s z a x b y])
      expect(tabbed.tab_count).to eq(6)
      expect(tabbed.selected).to equal(s)
      expect(a.next).to equal(x)
      expect(a.prev.name).to eq("z")
      expect(s.prev.name).to eq("y")
      expect(tabbed.tabs.last.next).to equal(s)
      expect(x).to be_a(Notcurses::Tab)
      expect(x.tabbed).to equal(tabbed)
      tabbed.close
    end

    it "add rejects invalid names, after: and before: (a NULL name crashes)" do
      tabbed = abc
      a, b, c = tabbed.tabs
      other = described_class.new(new_plane)
      foreign = other.add("o")
      expect { tabbed.add(nil) }.to raise_error(TypeError)
      expect { tabbed.add(5) }.to raise_error(TypeError)
      expect { tabbed.add("a\nb") }.to raise_error(ArgumentError, /control/)
      expect { tabbed.add("\u0085") }.to raise_error(ArgumentError, /control/)
      expect { tabbed.add("\xff".b) }.to raise_error(ArgumentError, /UTF-8/)
      expect { tabbed.add("x", after: :a) }.to raise_error(TypeError)
      expect { tabbed.add("x", before: foreign) }.to raise_error(ArgumentError, /is not an open tab/)
      expect { tabbed.add("x", after: a, before: a) }.to raise_error(ArgumentError, /directly follows/)
      expect { tabbed.add("x", after: a, before: c) }.to raise_error(ArgumentError, /directly follows/)
      expect(tabbed.add("x", after: c, before: a).name).to eq("x")
      tabbed.delete(b)
      expect { tabbed.add("y", after: b) }.to raise_error(ArgumentError, /is not an open tab/)
      expect(names(tabbed)).to eq(%w[a c x])
      other.close
      tabbed.close
    end

    # ICH-789: member_ptr reads the membership without methods of the Tab; a tab of another Tabbed or a deleted tab does
    # not reach the C code. The mocks keep the C code out even if the check were missing (in that case the C code would
    # receive a foreign or freed tab and the process would crash).
    it "add, delete and select with a foreign or deleted tab do not call the C code (ICH-789)" do
      tabbed = abc
      a, b, = tabbed.tabs
      other = described_class.new(new_plane)
      foreign = other.add("o")
      tabbed.delete(b)
      %i[nctabbed_add nctabbed_del nctabbed_select].each { |c| expect(Notcurses::FFI).not_to receive(c) }
      [foreign, b].each do |tab|
        expect { tabbed.add("x", after: tab) }.to raise_error(ArgumentError, /is not an open tab/)
        expect { tabbed.delete(tab) }.to raise_error(ArgumentError, /is not an open tab/)
        expect { tabbed.select(tab) }.to raise_error(ArgumentError, /is not an open tab/)
      end
      expect(tabbed.tabs).to include(a)
      RSpec::Mocks.space.proxy_for(Notcurses::FFI).reset
      other.close
      tabbed.close
    end

    # ICH-789: member_ptr used tab.is_a?(Tab), tab.closed?, tab.tabbed and tab.to_ptr (user methods). A fake Tab reached
    # the C code after it had closed the widget; now Tab === rejects it and the reads use bound methods.
    it "add, delete and select reject a fake Tab without calling its methods (ICH-789)" do
      described_class.open(new_plane) do |tb|
        fake = TabbedFakeTab.new(tb) { tb.close }
        expect(Notcurses::FFI).not_to receive(:nctabbed_add)
        expect { tb.add("x", after: fake) }
          .to raise_error(TypeError, "after must be Notcurses::Tab, not TabbedFakeTab")
        expect(fake.calls).to be_empty
        expect(tb).not_to be_closed
        expect(Notcurses::FFI).not_to receive(:nctabbed_del)
        expect { tb.delete(fake) }.to raise_error(TypeError, "tab must be Notcurses::Tab, not TabbedFakeTab")
        expect(fake.calls).to be_empty
        expect(Notcurses::FFI).not_to receive(:nctabbed_select)
        expect { tb.select(fake) }.to raise_error(TypeError, "tab must be Notcurses::Tab, not TabbedFakeTab")
        expect(fake.calls).to be_empty
        expect(tb).not_to be_closed
      end
    end

    # ICH-789: member_ptr does not call closed? and tabbed redefined on the Tab: it reads the state with the bound
    # method and the membership by address in @tabs.
    it "member_ptr does not call the redefined closed? and tabbed of the Tab (ICH-789)" do
      described_class.open(new_plane) do |tb|
        a = tb.add("A")
        a.instance_variable_set(:@hook, -> { tb.close || true })
        a.singleton_class.module_eval("def closed? = @hook.call\ndef tabbed = raise(\"user tabbed\")", __FILE__, __LINE__)
        expect(tb.add("B", after: a).name).to eq("B")
        expect(tb).not_to be_closed
      end
    end

    it "a BINARY name with valid UTF-8 becomes UTF-8" do
      tabbed = described_class.new(new_plane)
      tab = tabbed.add("Bé".b)
      expect(tab.name).to eq("Bé")
      expect(tab.name.encoding).to eq(Encoding::UTF_8)
      expect(tab.name_width).to eq(2)
      tabbed.close
    end

    it "name=, name_width, callback and callback=" do
      tabbed = described_class.new(new_plane, separator: "|")
      tab = tabbed.add("uno", &draw)
      expect(tab.callback).to equal(draw)
      tab.name = "Ж"
      expect(tab.name).to eq("Ж")
      expect(tab.name_width).to eq(1)
      expect { tab.name = nil }.to raise_error(TypeError)
      expect { tab.name = "x\ty" }.to raise_error(ArgumentError, /control/)
      expect(tab.name).to eq("Ж")
      tabbed.redraw
      expect(screen_row(1)).to eq("contenuto Ж")
      tab.callback = nil
      expect(tab.callback).to be_nil
      tabbed.content_plane.erase
      tabbed.redraw
      expect(screen_row(0)).to eq("Ж")
      expect(screen_row(1)).to eq("")
      tab.callback = ->(_tab, content) { content.putstr("nuovo", y: 0, x: 0) }
      tabbed.redraw
      expect(screen_row(1)).to eq("nuovo")
      expect { tab.callback = 5 }.to raise_error(TypeError, /call/)
      tabbed.close
    end

    # ICH-789: Tabbed.label! called inspect of the String passed to it: with a control character and a subclass with an
    # inspect that closes the widget, the Tabbed stayed closed. Now it shows the original bytes.
    it "name= shows the original bytes without calling inspect of the argument (ICH-789)" do
      described_class.open(new_plane) do |tabbed|
        tab = tabbed.add("Uno")
        calls = []
        evil = TabbedInspectingString.new("\n", lambda do
          calls << :inspect
          tabbed.close
        end)
        expect { tab.name = evil }
          .to raise_error(ArgumentError, 'name = "\n" contains control characters')
        expect([evil.calls, calls]).to eq([[], []])
        expect(tabbed).not_to be_closed
      end
    end

    it "a tab without a block does not draw the content" do
      tabbed = described_class.new(new_plane)
      tab = tabbed.add("vuoto")
      expect(tab.callback).to be_nil
      expect(tabbed.redraw).to equal(tabbed)
      expect(screen_row(0)).to eq("vuoto")
      tabbed.close
    end

    it "delete removes the tab; the selection and the first tab shown pass to the next one" do
      tabbed = abc
      a, b, c = tabbed.tabs
      other = described_class.new(new_plane)
      foreign = other.add("o")
      expect(tabbed.delete(a)).to equal(tabbed)
      expect(a).to be_closed
      expect(tabbed.selected).to equal(b)
      expect(tabbed.leftmost).to equal(b)
      expect(names(tabbed)).to eq(%w[b c])
      expect { a.name }.to raise_error(Notcurses::ClosedError)
      expect { tabbed.delete(a) }.to raise_error(ArgumentError, /is not an open tab/)
      expect { tabbed.delete(foreign) }.to raise_error(ArgumentError, /is not an open tab/)
      expect { tabbed.delete(:b) }.to raise_error(TypeError)
      tabbed.delete(c).delete(b)
      expect(tabbed.tab_count).to eq(0)
      expect(foreign).not_to be_closed
      other.close
      tabbed.close
    end

    it "empty? is true without tabs, like Tree#empty?" do
      tabbed = described_class.new(new_plane)
      expect(tabbed).to be_empty
      tab = tabbed.add("a")
      expect(tabbed).not_to be_empty
      tabbed.delete(tab)
      expect(tabbed).to be_empty
      tabbed.close
      expect { tabbed.empty? }.to raise_error(Notcurses::ClosedError)
    end

    it "select, next and prev follow the circular list; size is tab_count" do
      tabbed = abc
      a, b, c = tabbed.tabs
      expect(tabbed.select(c)).to equal(a)
      expect(tabbed.selected).to equal(c)
      expect(tabbed.next).to equal(a)
      expect(tabbed.prev).to equal(c)
      expect(tabbed.prev).to equal(b)
      expect(tabbed.leftmost).to equal(a)
      expect([tabbed.size, tabbed.tab_count]).to eq([3, 3])
      other = described_class.new(new_plane)
      expect { tabbed.select(other.add("o")) }.to raise_error(ArgumentError)
      expect { tabbed.select(nil) }.to raise_error(TypeError)
      expect(tabbed.selected).to equal(b)
      other.close
      tabbed.close
    end

    it "rotate scrolls the header without changing the selection" do
      tabbed = abc
      expect(tabbed.rotate(1)).to equal(tabbed)
      expect(names(tabbed)).to eq(%w[c a b])
      tabbed.rotate(-1)
      expect(names(tabbed)).to eq(%w[a b c])
      tabbed.rotate(-1)
      expect(names(tabbed)).to eq(%w[b c a])
      tabbed.rotate(3)
      expect(names(tabbed)).to eq(%w[b c a])
      tabbed.rotate(-4)
      expect(names(tabbed)).to eq(%w[c a b])
      expect(tabbed.selected.name).to eq("a")
      expect { tabbed.rotate("1") }.to raise_error(TypeError)
      tabbed.close
    end

    # ICH-773: rotate checked amt with is_a?(Integer) after it had read the pointer, then called amt.remainder: a fake
    # integer could close the widget before nctabbed_rotate.
    it "rotate rejects a fake integer without calling its methods or nctabbed_rotate" do
      tabbed = abc
      fake = NcHelpers::FakeInteger.new(1)
      expect(Notcurses::FFI).not_to receive(:nctabbed_rotate)
      expect { tabbed.rotate(fake) }.to raise_error(TypeError, /amt must be Integer/)
      expect(fake.calls).to be_empty
      expect(names(tabbed)).to eq(%w[a b c])
      tabbed.close
    end

    # Review of PR #93, finding 2: the message called amt.class, which an object derived from BasicObject does not have.
    it "rotate rejects with TypeError a fake integer derived from BasicObject" do
      tabbed = abc
      proxy = Class.new(BasicObject) { def is_a?(klass) = klass == ::Integer }.new
      expect { tabbed.rotate(proxy) }.to raise_error(TypeError, /amt must be Integer, not #<Class:/)
      tabbed.close
    end

    it "without tabs rotate, next and prev do not call the C code (nctabbed_rotate crashes)" do
      tabbed = described_class.new(new_plane)
      expect(tabbed.rotate(5)).to equal(tabbed)
      expect(tabbed.rotate(-1)).to equal(tabbed)
      expect(tabbed.next).to be_nil
      expect(tabbed.prev).to be_nil
      expect(tabbed.ensure_selected_header_visible).to equal(tabbed)
      expect(tabbed.redraw).to equal(tabbed)
      tabbed.close
    end

    it "move moves the tab and keeps the first tab shown consistent" do
      tabbed = abc
      a, b, c = tabbed.tabs
      expect(c.move(after: a)).to equal(c)
      expect(names(tabbed)).to eq(%w[a c b])
      a.move(after: b) # a was the first: the first becomes c
      expect(names(tabbed)).to eq(%w[c b a])
      a.move(before: c) # before the first: it becomes the first
      expect(names(tabbed)).to eq(%w[a c b])
      b.move(before: c)
      expect(names(tabbed)).to eq(%w[a b c])
      expect(tabbed.leftmost).to equal(a)
      expect(tabbed.tab_count).to eq(3)
      tabbed.close
    end

    it "move of the first tab before its successor does not rotate the header" do
      tabbed = abc
      a, b, = tabbed.tabs
      expect(a.move(before: b)).to equal(a)
      expect(names(tabbed)).to eq(%w[a b c])
      expect(tabbed.leftmost).to equal(a)
      tabbed.close

      tabbed = described_class.new(new_plane)
      %w[a b].each { |n| tabbed.add(n, after: tabbed.tabs.last, &draw) }
      a, b = tabbed.tabs
      a.move(before: b)
      expect(names(tabbed)).to eq(%w[a b])
      expect(tabbed.leftmost).to equal(a)
      tabbed.close

      {2 => %w[b c a], 1 => %w[b a c]}.each do |idx, expected| # the other moves of the first do not change
        tabbed = abc
        tabbed.tabs[0].move(after: tabbed.tabs[idx])
        expect(names(tabbed)).to eq(expected)
        tabbed.close
      end
    end

    it "move rejects after: and before: together (adjacency inverted in 3.0.18), neither of the two and foreign tabs" do
      tabbed = abc
      a, b, c = tabbed.tabs
      other = described_class.new(new_plane)
      foreign = other.add("o")
      expect { c.move(after: a, before: b) }.to raise_error(ArgumentError, /exactly one/)
      expect { c.move }.to raise_error(ArgumentError, /exactly one/)
      expect { c.move(after: c) }.to raise_error(ArgumentError, /itself/)
      expect { c.move(before: foreign) }.to raise_error(ArgumentError, /is not an open tab/)
      expect { foreign.move(after: a) }.to raise_error(ArgumentError, /is not an open tab/)
      expect { c.move(after: "a") }.to raise_error(TypeError)
      expect(names(tabbed)).to eq(%w[a b c])
      expect(names(other)).to eq(%w[o])
      other.close
      tabbed.close
    end

    # ICH-789: move asked after.nil? and before.nil?, and member_ptr read is_a?/closed?/tabbed/to_ptr of the Tab.
    it "move rejects a fake after and a Tab that claims to be nil without calling their methods (ICH-789)" do
      described_class.open(new_plane) do |tabbed|
        a = tabbed.add("A")
        fake = TabbedFakeTab.new(tabbed) { tabbed.close }
        expect(Notcurses::FFI).not_to receive(:nctab_move)
        expect { a.move(after: fake) }.to raise_error(TypeError, "after must be Notcurses::Tab, not TabbedFakeTab")
        expect(fake.calls).to be_empty
        hostile = NcHelpers::Hostile.new(nil?: true)
        expect { a.move(before: hostile) }
          .to raise_error(TypeError, "before must be Notcurses::Tab, not NcHelpers::Hostile")
        expect(hostile.calls).to be_empty
        expect(tabbed).not_to be_closed
      end
    end

    # ICH-789: move compared target.equal?(self) by calling equal? of the argument; now it uses the bound
    # BasicObject#equal?.
    it "move does not call the redefined equal? of the argument (ICH-789)" do
      tabbed = abc
      a, b, = tabbed.tabs
      def b.equal?(_other) = true
      expect(a.move(after: b)).to equal(a)
      expect(names(tabbed)).to eq(%w[b a c])
      tabbed.close
    end

    it "move_left and move_right swap the tab with its neighbor, also at the edges" do
      tabbed = abc
      a, b, = tabbed.tabs
      expect(b.move_left).to equal(b)
      expect(names(tabbed)).to eq(%w[b a c])
      expect(b.move_right).to equal(b)
      expect(names(tabbed)).to eq(%w[a b c])
      a.move_left # the first tab shown becomes the last
      expect(names(tabbed)).to eq(%w[b c a])
      a.move_right # the last one becomes the first tab shown
      expect(names(tabbed)).to eq(%w[a b c])
      tabbed.close
      solo = described_class.new(new_plane)
      tab = solo.add("solo")
      tab.move_left.move_right
      expect(names(solo)).to eq(%w[solo])
      solo.close
    end
  end

  describe "#redraw" do
    it "calls the block of the selected tab with the plane of the content and writes the names" do
      calls = []
      tabbed = described_class.new(new_plane, separator: "|")
      %w[Uno Due].each do |n|
        tabbed.add(n, after: tabbed.tabs.last) do |tab, content|
          calls << [tab.name, content.equal?(tabbed.content_plane)]
          draw.call(tab, content)
        end
      end
      tabbed.redraw
      expect(calls).to eq([["Uno", true]])
      expect(screen_row(0)).to eq("Uno|Due")
      expect(screen_row(1)).to eq("contenuto Uno")
      tabbed.next
      tabbed.redraw
      expect(screen_row(1)).to eq("contenuto Due")
      expect(calls.last).to eq(["Due", true])
      tabbed.close
    end

    it "ensure_selected_header_visible scrolls the header to the selected tab" do
      tabbed = described_class.new(new_plane(rows: 3, cols: 10), separator: "|")
      tabs = %w[T1 T2 T3 T4 T5 T6].map { |n| tabbed.add(n, after: tabbed.tabs.last) }
      tabbed.redraw
      expect(screen_row(0, 12)).to eq("T1|T2|T3|T")
      tabbed.select(tabs.last)
      expect(tabbed.ensure_selected_header_visible).to equal(tabbed)
      expect(tabbed.leftmost.name).to eq("T3")
      tabbed.redraw
      expect(screen_row(0, 12)).to eq("T3|T4|T5|T")
      tabbed.close
    end

    context "after a resize of the plane (ICH-220)" do
      # Six tabs, 34 columns of header: it fills every width under test. The block numbers the rows of the content.
      def wide(plane, **opts)
        tabbed = described_class.new(plane, separator: "|", **opts)
        %w[Alfa Beta Gamma Delta Epsilon Zeta].each do |n|
          tabbed.add(n, after: tabbed.tabs.last) do |_tab, content|
            content.erase
            content.dim_y.times { |r| content.putstr("r#{r}#{"." * (content.dim_x - 2)}", y: r, x: 0) }
          end
        end
        tabbed.redraw
      end

      it "the header covers the new width and the content covers the remaining rows" do
        plane = new_plane
        tabbed = wide(plane)
        expect(screen_row(0, 40)).to eq("Alfa|Beta|Gamma|Delt")
        plane.resize(4, 30)
        tabbed.redraw
        expect(header_of(tabbed).yx + header_of(tabbed).dims).to eq([0, 0, 1, 30])
        expect(tabbed.content_plane.yx + tabbed.content_plane.dims).to eq([1, 0, 3, 30])
        expect(screen_row(0, 40)).to eq("Alfa|Beta|Gamma|Delta|Epsilon|")
        expect(screen_row(3, 40)).to eq("r2#{"." * 28}")
        plane.resize(6, 12)
        tabbed.redraw
        expect(header_of(tabbed).dims).to eq([1, 12])
        expect(tabbed.content_plane.dims).to eq([5, 12])
        expect(screen_row(0, 40)).to eq("Alfa|Beta|Ga") # before, one column went outside the plane
        expect(screen_row(5, 40)).to eq("r4#{"." * 10}")
        tabbed.close
      end

      it "with bottom: true the header stays on the last row" do
        plane = new_plane
        tabbed = wide(plane, bottom: true)
        expect([2, 3].map { |y| screen_row(y, 40) }).to eq(["r2#{"." * 18}", "Alfa|Beta|Gamma|Delt"])
        std.create_child(rows: 1, cols: 1).close # a plane destroyed elsewhere does not stop the redraw
        plane.resize(6, 30)
        tabbed.redraw
        expect(header_of(tabbed).yx + header_of(tabbed).dims).to eq([5, 0, 1, 30])
        expect(tabbed.content_plane.yx + tabbed.content_plane.dims).to eq([0, 0, 5, 30])
        expect([4, 5].map { |y| screen_row(y, 40) }).to eq(["r4#{"." * 28}", "Alfa|Beta|Gamma|Delta|Epsilon|"])
        plane.resize(3, 12)
        tabbed.redraw
        expect([1, 2].map { |y| screen_row(y, 40) }).to eq(["r1#{"." * 10}", "Alfa|Beta|Ga"])
        tabbed.close
      end

      it "without tabs redraw still updates header and content" do
        [false, true].each do |bottom|
          plane = new_plane
          tabbed = described_class.new(plane, bottom: bottom)
          plane.resize(6, 30)
          tabbed.redraw
          expect(header_of(tabbed).yx + header_of(tabbed).dims).to eq([bottom ? 5 : 0, 0, 1, 30])
          expect(tabbed.content_plane.yx + tabbed.content_plane.dims).to eq([bottom ? 0 : 1, 0, 5, 30])
          tabbed.close
        end
      end

      it "ensure_selected_header_visible uses the new width even before redraw" do
        plane = new_plane(rows: 3, cols: 30)
        tabbed = described_class.new(plane, separator: "|")
        tabs = %w[T1 T2 T3 T4 T5 T6].map { |n| tabbed.add(n, after: tabbed.tabs.last) }
        plane.resize(3, 10)
        tabbed.select(tabs.last)
        tabbed.ensure_selected_header_visible
        expect(tabbed.leftmost.name).to eq("T3")
        tabbed.close
      end

      it "a wide glyph cut by the new edge does not leave a half in the header" do
        plane = new_plane(rows: 3, cols: 10)
        tabbed = described_class.new(plane)
        tab = tabbed.add("abc漢")
        tabbed.redraw
        plane.resize(3, 4)
        tabbed.select(tab)
        tabbed.ensure_selected_header_visible # resizes the header without redrawing it
        expect(screen_row(0, 12)).to eq("abc")
        tabbed.close
      end

      it "with the plane reduced to 1 row redraw raises WidgetError and leaves the planes as they are" do
        plane = new_plane
        tabbed = wide(plane)
        plane.resize(1, 12)
        expect { tabbed.redraw }.to raise_error(Notcurses::WidgetError, /at least 2 rows \(it has 1\)/)
        expect(header_of(tabbed).dims).to eq([1, 20])
        expect(tabbed.content_plane.dims).to eq([3, 20])
        plane.resize(4, 12)
        expect(tabbed.redraw.content_plane.dims).to eq([3, 12])
        tabbed.close
      end
    end

    # ICH-780: channels_value passed to the C code the value of a Channels subclass, without a check.
    it "the color setters use the value of a Channels subclass without calling its value method" do
      tabbed = described_class.new(new_plane)
      sub = Class.new(Notcurses::Channels) { def value = raise("user value") }.new(value: 0x1234)
      tabbed.header_channels = sub
      tabbed.selected_channels = sub
      tabbed.separator_channels = sub
      expect([tabbed.header_channels, tabbed.selected_channels, tabbed.separator_channels].map(&:value)).to eq([0x1234] * 3)
      tabbed.close
    end

    it "colors: initial values, getters and setters" do
      tabbed = described_class.new(new_plane, selected_channels: Notcurses::Channels.new(value: 0x1234),
        header_channels: 0x5678, separator_channels: 0)
      expect(tabbed.selected_channels).to eq(Notcurses::Channels.new(value: 0x1234))
      expect(tabbed.header_channels.value).to eq(0x5678)
      expect(tabbed.separator_channels.value).to eq(0)
      tabbed.header_channels = Notcurses::Channels.rgb(255, 0, 0, 0, 0, 0)
      expect(tabbed.header_channels.fg_rgb).to eq([255, 0, 0])
      tabbed.selected_channels = 0
      expect(tabbed.selected_channels.value).to eq(0)
      tabbed.separator_channels = Notcurses::Channels.new(value: 0x9abc)
      expect(tabbed.separator_channels.value).to eq(0x9abc)
      expect { tabbed.header_channels = "rosso" }.to raise_error(TypeError)
      expect { tabbed.separator_channels = -1 }.to raise_error(ArgumentError)
      tabbed.close
    end

    # ICH-789: separator= asked separator.nil? (an object that answers true gave ArgumentError), and label! used inspect
    # of the argument in the message.
    it "separator= rejects a fake nil and shows the original bytes without calling its methods (ICH-789)" do
      described_class.open(new_plane) do |tabbed|
        hostile = NcHelpers::Hostile.new(nil?: true)
        expect { tabbed.separator = hostile }
          .to raise_error(TypeError, "separator must be String, not NcHelpers::Hostile")
        expect(hostile.calls).to be_empty
        calls = []
        evil = TabbedInspectingString.new("\n", lambda do
          calls << :inspect
          tabbed.close
        end)
        expect { tabbed.separator = evil }
          .to raise_error(ArgumentError, 'separator = "\n" contains control characters')
        expect([evil.calls, calls]).to eq([[], []])
        expect(tabbed).not_to be_closed
      end
    end

    it "separator and separator=" do
      tabbed = described_class.new(new_plane)
      expect(tabbed.separator).to be_nil
      expect(tabbed.separator_width).to eq(0)
      tabbed.separator = " / "
      expect(tabbed.separator).to eq(" / ")
      expect(tabbed.separator.encoding).to eq(Encoding::UTF_8)
      expect(tabbed.separator_width).to eq(3)
      tabbed.add("a", &draw)
      tabbed.add("b", after: tabbed.tabs.last, &draw)
      tabbed.redraw
      expect(screen_row(0)).to eq("a / b")
      tabbed.separator = ""
      expect(tabbed.separator_width).to eq(0)
      expect { tabbed.separator = nil }.to raise_error(ArgumentError, /nil/)
      expect { tabbed.separator = "\t" }.to raise_error(ArgumentError, /control/)
      expect { tabbed.separator = 5 }.to raise_error(TypeError)
      expect(tabbed.separator).to eq("")
      tabbed.close
    end
  end

  describe "blocks of the tabs" do
    it "an exception of the block comes out of redraw and the widget stays consistent" do
      tabbed = described_class.new(new_plane)
      tab = tabbed.add("X") { |_tab, _content| raise ArgumentError, "boom" }
      expect { tabbed.redraw }.to raise_error(ArgumentError, "boom")
      expect(nc.callback_errors).to be_empty
      expect(screen_row(0)).to eq("X") # the names are written anyway
      expect(tabbed.tab_count).to eq(1)
      tab.callback = draw
      expect(tabbed.redraw).to equal(tabbed)
      expect(screen_row(1)).to eq("contenuto X")
      tabbed.close
    end

    it "throw in the block does not cross the C code: LocalJumpError from redraw" do
      tabbed = described_class.new(new_plane)
      tabbed.add("X") { |_tab, _content| throw :fuori }
      expect { catch(:fuori) { tabbed.redraw } }.to raise_error(LocalJumpError)
      expect(nc.callback_errors).to be_empty
      tabbed.close
    end

    it "inside the block the methods that change the widget raise WidgetError, destroying planes raises PlaneError" do
      tabbed = abc
      a, b, = tabbed.tabs
      other = new_plane
      errors = []
      seen = nil
      a.callback = lambda do |tab, content|
        seen = [tab.name, tabbed.tab_count, names(tabbed)]
        [-> { tabbed.add("x") }, -> { tabbed.next }, -> { tabbed.rotate(1) }, -> { tabbed.delete(b) },
          -> { tab.name = "y" }, -> { tab.move_left }, -> { b.move(after: tab) }, -> { tab.callback = nil },
          -> { tabbed.separator = "-" }, -> { tabbed.header_channels = 0 }, -> { tabbed.close }].each do |call|
          call.call
        rescue Notcurses::WidgetError => e
          errors << e.class
        end
        [-> { other.close }, -> { content.close }].each do |call|
          call.call
        rescue Notcurses::PlaneError => e
          errors << e.class
        end
      end
      tabbed.redraw
      expect(seen).to eq(["a", 3, %w[a b c]])
      expect(errors).to eq(([Notcurses::WidgetError] * 11) + [Notcurses::PlaneError])
      expect(names(tabbed)).to eq(%w[a b c])
      expect(tabbed.selected).to equal(a)
      expect(other).not_to be_closed
      other.close
      tabbed.close
    end

    it "inside the block Tree.new, Tabbed.new and Reel.new raise WidgetError" do
      tabbed = abc
      targets = Array.new(3) { new_plane }
      makers = [->(pl) { Notcurses::Tree.new(pl, items: ["x"]) { 1 } }, ->(pl) { described_class.new(pl) },
        ->(pl) { Notcurses::Reel.new(pl) }]
      errors = []
      tabbed.tabs.first.callback = lambda do |_tab, _content|
        makers.zip(targets).each do |make, target|
          make.call(target)
        rescue Notcurses::WidgetError => e
          errors << e.message
        end
      end
      tabbed.redraw
      expect(errors).to eq(%w[Tree Tabbed Reel].map { |w| "#{w}.new is not allowed inside a callback called by notcurses" })
      targets.each do |target|
        expect(target).not_to be_closed
        expect(target).not_to be_widget_plane
      end
      tabbed.close
      targets.each(&:close)
    end
  end

  # ICH-789: initialize, redraw and fit_header! read dim_y/dims with Plane methods on the received plane, which call
  # to_ptr (and closed?): a to_ptr redefined by the user ran. Now the size is a direct FFI call.
  describe "plane with a redefined to_ptr (ICH-789)" do
    it "new reads dim_y and dims with the direct FFI, without to_ptr" do
      plane = watch_to_ptr(new_plane)
      tabbed = described_class.new(plane)
      expect(to_ptr_calls(plane)).to be_empty
      tabbed.close
      expect { described_class.new(plane) }.to raise_error(Notcurses::ClosedError)
    end

    it "redraw and fit_header! read dims with the direct FFI, without to_ptr" do
      plane = new_plane
      tabbed = described_class.new(plane, separator: "|")
      tabbed.add("a", &draw)
      watch_to_ptr(plane)
      expect(tabbed.redraw).to equal(tabbed)
      expect(to_ptr_calls(plane)).to be_empty
      tabbed.close
    end

    # ICH-789: the registry of the planes of the context (Context#tracked_planes) asked each plane closed?, including
    # the received plane with a redefined closed?.
    it "new and redraw do not call a closed? redefined on the plane" do
      plane = new_plane
      calls = []
      plane.define_singleton_method(:closed?) do
        calls << :closed?
        super()
      end
      tabbed = described_class.new(plane, separator: "|")
      tabbed.add("a", &draw)
      tabbed.redraw
      expect(calls).to be_empty
      tabbed.close
    end
  end

  describe "lifecycle" do
    it "close destroys the widget, the tabs, the plane and the descendants; it is idempotent; then ClosedError" do
      tabbed = abc
      a, = tabbed.tabs
      plane = tabbed.plane
      content = tabbed.content_plane
      child = plane.create_child(rows: 1, cols: 1)
      grandchild = content.create_child(rows: 1, cols: 1)
      expect(tabbed.close).to be_nil
      expect(tabbed.close).to be_nil
      expect(tabbed.destroy).to be_nil
      expect(tabbed).to be_closed
      expect([plane, content, child, grandchild]).to all(be_closed)
      expect(a).to be_closed
      expect(tabbed.inspect).to include("closed")
      [-> { tabbed.redraw }, -> { tabbed.add("x") }, -> { tabbed.delete(a) }, -> { tabbed.selected },
        -> { tabbed.leftmost }, -> { tabbed.tab_count }, -> { tabbed.tabs }, -> { tabbed.select(a) },
        -> { tabbed.next }, -> { tabbed.prev }, -> { tabbed.rotate(1) },
        -> { tabbed.ensure_selected_header_visible }, -> { tabbed.plane }, -> { tabbed.content_plane },
        -> { tabbed.header_channels }, -> { tabbed.selected_channels }, -> { tabbed.separator_channels },
        -> { tabbed.header_channels = 0 }, -> { tabbed.selected_channels = 0 }, -> { tabbed.separator_channels = 0 },
        -> { tabbed.separator }, -> { tabbed.separator = "-" }, -> { tabbed.separator_width },
        -> { a.name }, -> { a.name = "x" }, -> { a.name_width }, -> { a.next }, -> { a.prev },
        -> { a.callback = nil }, -> { a.move_left }, -> { a.move_right }].each do |call|
        expect { call.call }.to raise_error(Notcurses::ClosedError)
      end
    end

    it "plane and content belong to the widget: Plane#close does nothing and an ancestor cannot be destroyed" do
      parent = new_plane(rows: 8)
      plane = parent.create_child(rows: 4, cols: 10)
      tabbed = described_class.new(plane)
      expect(plane.close).to be_nil
      expect(tabbed.content_plane.close).to be_nil
      expect(plane).not_to be_closed
      expect(tabbed.content_plane).not_to be_closed
      expect { parent.family_destroy }.to raise_error(Notcurses::PlaneError, /widget/)
      tabbed.close
      parent.family_destroy
      expect(parent).to be_closed
    end

    it "close refuses a descendant that is the plane of another open widget" do
      tabbed = described_class.new(new_plane(rows: 8))
      inner = described_class.new(tabbed.content_plane.create_child(rows: 3, cols: 10))
      expect { tabbed.close }.to raise_error(Notcurses::WidgetError, /descendant/)
      expect(tabbed).not_to be_closed
      expect(tabbed.tab_count).to eq(0)
      inner.close
      expect(tabbed.close).to be_nil
    end
  end
end

RSpec.describe Notcurses::Tabbed, "with the context" do
  def open_tabbed(ctx)
    plane = ctx.stdplane.create_child(rows: 4, cols: 20)
    tabbed = described_class.new(plane, separator: "|")
    tab = tabbed.add("a") { |_tab, content| content.putstr("x", y: 0, x: 0) }
    tabbed.redraw
    [tabbed, tab, plane.create_child(rows: 1, cols: 1)]
  end

  it "Context#close closes an open Tabbed before notcurses_stop" do
    objs = nil
    NcHelpers.open_context { |ctx| objs = open_tabbed(ctx) }
    expect(objs).to all(be_closed)
    expect { objs.first.redraw }.to raise_error(Notcurses::ClosedError)
  end

  it "Context#drop_planes closes an open Tabbed and its planes" do
    NcHelpers.open_context do |ctx|
      tabbed, tab, child = open_tabbed(ctx)
      plane = tabbed.plane
      ctx.drop_planes
      expect([tabbed, tab, child, plane]).to all(be_closed)
      ctx.render
    end
  end
end
