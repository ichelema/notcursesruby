# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# Child planes of the plane of the tree, from the top: [y, rows, text of the first row].
module TreeSpecHelpers
  def item_layout(tree_plane)
    f = Notcurses::FFI
    out = []
    ptr = f.ncpile_top(tree_plane.to_ptr)
    until ptr.null?
      if ptr.address != tree_plane.address && f.ncplane_parent(ptr).address == tree_plane.address
        text = Notcurses::Plane.new(ptr, owned: false, context: tree_plane.context, tracked: false).contents(rows: 1)
        out << [f.ncplane_y(ptr), f.ncplane_dim_y(ptr), text]
      end
      ptr = f.ncplane_below(ptr)
    end
    out.sort
  end

  # Drawing block that writes the value and uses one row (or rows[value] rows).
  def drawer(log = [], rows: {})
    lambda do |plane, value, distance|
      log << [value, distance, !plane.nil?]
      next 0 unless plane

      n = rows.fetch(value, 1)
      n.times { |r| plane.putstr("#{value}.#{r}", y: r, x: 0) if r < plane.dim_y }
      n
    end
  end
end

# Fake event that claims to be a Notcurses::Input and closes the tree when it answers (ICH-789).
class TreeFakeInput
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

  def to_ffi
    @calls << :to_ffi
    @hook&.call
    Notcurses::Input.synthesize(0x61).to_ffi
  end
end

# Real event, a subclass of Input, that runs a hook in to_ffi (ICH-789).
class TreeHookedInput < Notcurses::Input
  def initialize(ncinput, hook)
    @hook = hook
    super(ncinput)
  end

  def to_ffi
    @hook.call
    super
  end
end

# Fake path that claims to be an Array and closes the tree when it answers (ICH-789).
class TreeFakePath
  attr_reader :calls

  def initialize(&hook)
    @hook = hook
    @calls = []
  end

  def nil? = false

  def is_a?(klass)
    @calls << [:is_a?, klass]
    klass == Array || super
  end

  def kind_of?(klass) = is_a?(klass)
  def class = Array

  def empty?
    @calls << :empty?
    false
  end

  def size
    @calls << :size
    1
  end

  def each_with_index
    @calls << :each_with_index
    yield 0, 0
    self
  end

  def +(other)
    @calls << [:+, other]
    @hook&.call
    [0, 0xffff_ffff]
  end

  def [](range)
    @calls << [:[], range]
    []
  end

  def last
    @calls << :last
    @hook&.call
    0
  end

  def inspect = "#<TreeFakePath>"
end

# String with an inspect that records the call: the messages of build_nodes must not call it (ICH-789).
class TreeInspectingString < String
  def initialize(str, hook)
    @hook = hook
    super(str)
  end

  def inspect
    @hook.call
    super
  end
end

RSpec.describe Notcurses::Tree do
  include_context "with a notcurses context"
  include TreeSpecHelpers

  let(:std) { nc.stdplane }
  let(:items) { ["a", {"b" => ["b0", {"b1" => ["b10"]}]}, "c"] }

  def new_plane(rows: 6, cols: 20) = std.create_child(rows: rows, cols: cols)

  def new_tree(items = self.items, rows: 6, cols: 20, indent: 2, log: [], &block)
    described_class.new(new_plane(rows: rows, cols: cols), items: items, indent: indent, &block || drawer(log))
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

  # Values visited in pre-order from the first item.
  def walk(tree)
    tree.goto([0])
    seen = [tree.focused]
    loop do
      v = tree.next
      break if v.equal?(seen.last)

      seen << v
    end
    seen
  end

  describe ".new" do
    it "draws the visible items and puts the focus on the first one" do
      log = []
      plane = new_plane
      tree = described_class.new(plane, items: items, indent: 2, &drawer(log))
      expect(log.first).to eq(["a", 0, true])
      expect(log.map(&:first)).to eq(%w[a b b0 b1 b10 c])
      expect(tree.count).to eq(6)
      expect(tree.size).to eq(6)
      expect(tree).not_to be_empty
      expect(tree.focused).to eq("a")
      expect(tree.focused_path).to eq([0])
      expect(tree.plane).to equal(plane)
      expect(tree.context).to equal(nc)
      expect(plane).to be_widget_plane
      expect(item_layout(plane)).to eq([[0, 1, "a.0"], [1, 1, "b.0"], [2, 1, "b0.0"], [3, 1, "b1.0"], [4, 1, "b10.0"],
        [5, 1, "c.0"]])
      tree.close
    end

    it "accepts a Hash as items and an empty tree" do
      tree = described_class.new(new_plane, items: {"x" => ["y"], "z" => []}) { |_p, _v, _d| 1 }
      expect(walk(tree)).to eq(%w[x y z])
      tree.close
      empty = described_class.new(new_plane) { |_p, _v, _d| 1 }
      expect(empty).to be_empty
      expect(empty.count).to eq(0)
      empty.close
    end

    it "validates the arguments before it calls the C code" do
      plane = new_plane
      expect { described_class.new(plane, items: items) }.to raise_error(ArgumentError, /block/)
      expect { described_class.new(plane, items: items, draw: drawer) { 1 } }.to raise_error(ArgumentError, /both/)
      expect { described_class.new(plane, items: items, draw: :disegna) }.to raise_error(TypeError, /call/)
      expect { described_class.new(plane, items: "a") { 1 } }.to raise_error(TypeError)
      expect { described_class.new(plane, items: ["a", %w[b c]]) { 1 } }.to raise_error(TypeError, /Hash/)
      expect { described_class.new(plane, items: [{"a" => "b"}]) { 1 } }.to raise_error(TypeError)
      expect { described_class.new(plane, items: items, indent: -1) { 1 } }.to raise_error(ArgumentError)
      expect { described_class.new(plane, items: items, indent: 10) { 1 } }.to raise_error(ArgumentError, /indent/)
      expect { described_class.new(:piano, items: items) { 1 } }.to raise_error(TypeError)
      expect { described_class.new(std, items: items) { 1 } }.to raise_error(Notcurses::WidgetError, /stdplane/)
      expect(plane).not_to be_closed
      expect(plane).not_to be_widget_plane
      plane.close
    end

    # ICH-789: the items Array/Hash of the user (subclasses with redefined each_with_index/map) are copied with the core
    # methods.
    it "copies the items Array and Hash of the user without calling their methods (ICH-789)" do
      array_class = Class.new(Array) do
        def each_with_index = raise("user each_with_index")
      end
      list = array_class.new
      list << "a"
      tree = described_class.new(new_plane, items: list) { |_p, _v, _d| 1 }
      expect(tree.focused).to eq("a")
      tree.close
      hash_class = Class.new(Hash) do
        def map = raise("user map")
      end
      hash = hash_class.new
      hash["a"] = []
      tree = described_class.new(new_plane, items: hash) { |_p, _v, _d| 1 }
      expect(tree.focused).to eq("a")
      tree.close
    end

    # ICH-789: build_nodes used value.inspect in the name of the entry of the children: now Util.shown, without calling
    # methods.
    it "build_nodes shows the original bytes of the value without calling inspect of the argument (ICH-789)" do
      calls = []
      value = TreeInspectingString.new("a", -> { calls << :inspect })
      expect { described_class.new(new_plane, items: [{value => "x"}]) { 1 } }
        .to raise_error(TypeError, 'the children of "a" must be an Array or a Hash, not String')
      expect(calls).to be_empty
    end

    # ICH-789: draw asked draw.nil? and showed draw.class in the message; respond_to?(:call) is still the contract.
    it "new rejects a draw: that fails respond_to? and shows the class without calling nil? and class (ICH-789)" do
      hostile = NcHelpers::Hostile.new(nil?: false, respond_to?: false, class: "finta")
      expect { described_class.new(new_plane, items: ["a"], draw: hostile) }
        .to raise_error(TypeError, "draw: must be an object that responds to call, not NcHelpers::Hostile")
      expect(hostile.calls).to eq([:respond_to?])
      expect(nc.stats.planes).to be >= 1
    end

    it "rejects the plane of another widget and a borrowed plane" do
      tree = new_tree
      expect { described_class.new(tree.plane, items: items) { 1 } }.to raise_error(Notcurses::WidgetError, /widget/)
      borrowed = Notcurses::Plane.new(new_plane.to_ptr, owned: false, context: nc, tracked: false)
      expect { described_class.new(borrowed, items: items) { 1 } }.to raise_error(Notcurses::WidgetError, /borrowed/)
      tree.close
    end

    it "open with a block closes the tree and the plane" do
      plane = new_plane
      result = described_class.open(plane, items: items, draw: drawer) do |tree|
        expect(tree).not_to be_closed
        :fatto
      end
      expect(result).to eq(:fatto)
      expect(plane).to be_closed
    end

    it "an exception of the block in the first draw comes out of new and destroys the tree and the plane" do
      plane = new_plane
      expect { described_class.new(plane, items: items) { |_p, _v, _d| raise ArgumentError, "boom" } }
        .to raise_error(ArgumentError, "boom")
      expect(plane).to be_closed
      expect(nc.callback_errors).to be_empty
    end

    it "break and throw in the block do not cross the C code: LocalJumpError, without orphaned planes" do
      before = nc.stats.planes
      plane = new_plane
      expect { described_class.new(plane, items: items) { |_p, _v, _d| break :uscita } }.to raise_error(LocalJumpError)
      expect(plane).to be_closed
      expect(nc.stats.planes).to eq(before)
      expect(nc.callback_errors).to be_empty
      draw = ->(_p, _v, _d) { 1 }
      tree = described_class.new(new_plane, items: items, draw: ->(pl, v, d) { draw.call(pl, v, d) })
      draw = ->(_p, _v, _d) { throw :fuori }
      expect { catch(:fuori) { tree.redraw } }.to raise_error(LocalJumpError)
      expect(nc.callback_errors).to be_empty
      tree.close
    end

    it "cannot be created inside a callback called by notcurses" do
      parent = std.create_child(rows: 3, cols: 3)
      target = new_plane
      parent.create_child(rows: 1, cols: 1, resize: ->(_p) { described_class.new(target, items: ["x"]) { 1 } })
      expect { parent.resize(4, 4) }.to raise_error(Notcurses::WidgetError, /callback/)
      expect(target).not_to be_closed
      expect(target).not_to be_widget_plane
      parent.family_destroy
      target.close
    end
  end

  describe "navigation" do
    it "next and prev follow the pre-order and stop at the ends" do
      tree = new_tree
      expect(tree.next).to eq("b")
      expect(tree.next).to eq("b0")
      expect(tree.next).to eq("b1")
      expect(tree.focused_path).to eq([1, 1])
      expect([tree.next, tree.next, tree.next]).to eq(%w[b10 c c])
      expect(tree.prev).to eq("b10")
      tree.goto([0])
      expect(tree.prev).to eq("a")
      tree.close
    end

    it "goto moves the focus in Ruby (nctree_goto of 3.0.18 is a stub)" do
      tree = new_tree
      expect(tree.goto([1, 1, 0])).to eq("b10")
      expect(tree.focused_path).to eq([1, 1, 0])
      expect(tree.goto([2])).to eq("c")
      expect { tree.goto([3]) }.to raise_error(ArgumentError)
      expect { tree.goto([0, 0]) }.to raise_error(ArgumentError, /level 1/)
      expect { tree.goto([]) }.to raise_error(ArgumentError, /empty/)
      expect { tree.goto("0") }.to raise_error(TypeError)
      expect { tree.goto([0.5]) }.to raise_error(TypeError)
      tree.close
    end

    # ICH-789: path! copies the path with the core methods before to_ptr: an Array subclass with a redefined size does
    # not run, and the error message shows the elements with Util.shown.
    it "goto does not call size redefined on the Array of the path and shows the bytes of the elements (ICH-789)" do
      tree = new_tree
      allow(Notcurses::FFI).to receive(:nctree_offer_input).and_wrap_original do |m, *args|
        raise "freed pointer" if tree.closed?

        m.call(*args)
      end
      path = [0]
      def path.size
        tree.close
        1
      end
      expect(tree.goto(path)).to eq("a")
      expect(tree).not_to be_closed
      tree.close

      empty = described_class.new(new_plane) { |_p, _v, _d| 1 }
      hostile = NcHelpers::Hostile.new(inspect: "x")
      expect { empty.goto([0, hostile]) }
        .to raise_error(ArgumentError, "path [0, #<NcHelpers::Hostile>]: at level 0 there is no item 0")
      expect(hostile.calls).to be_empty
      empty.close
    end

    # ICH-789: a fake path that claims to be an Array and closes the tree in +: now Array === rejects it before the read
    # of the pointer and the C call.
    it "add rejects a path that claims to be an Array without calling its methods (ICH-789)" do
      tree = new_tree
      fake = TreeFakePath.new { tree.close }
      expect(Notcurses::FFI).not_to receive(:nctree_add)
      expect { tree.add(fake, "b") }.to raise_error(TypeError, "path must be Array, not TreeFakePath")
      expect(fake.calls).to be_empty
      expect(tree).not_to be_closed
      tree.close
    end

    # ICH-789: a fake path that closes the tree in last: delete reads the pointer again after the path.
    it "delete rejects a path that claims to be an Array without calling its methods (ICH-789)" do
      tree = new_tree
      fake = TreeFakePath.new { tree.close }
      expect(Notcurses::FFI).not_to receive(:nctree_focused)
      expect { tree.delete(fake) }.to raise_error(TypeError, "path must be Array, not TreeFakePath")
      expect(fake.calls).to be_empty
      expect(tree).not_to be_closed
      tree.close
    end

    it "offer_input: arrows, PgUp/PgDn, Home and End; false for the releases and the other keys" do
      tree = new_tree
      key = ->(id, **kw) { Notcurses::Input.synthesize(id, **kw) }
      expect(tree.offer_input(key.call(Notcurses::Key::DOWN))).to be(true)
      expect(tree.focused).to eq("b")
      expect(tree.offer_input(key.call(Notcurses::Key::PGDOWN))).to be(true)
      expect(tree.focused).to eq("b0")
      expect(tree.offer_input(key.call(Notcurses::Key::UP))).to be(true)
      expect(tree.offer_input(key.call(Notcurses::Key::END_KEY))).to be(true)
      expect(tree.focused).to eq("c")
      expect(tree.offer_input(key.call(Notcurses::Key::PGUP))).to be(true)
      expect(tree.focused).to eq("b10")
      expect(tree.offer_input(key.call(Notcurses::Key::HOME))).to be(true)
      expect(tree.focused).to eq("a")
      expect(tree.offer_input(key.call(Notcurses::Key::DOWN, evtype: :release))).to be(false)
      expect(tree.offer_input(key.call("x".ord))).to be(false)
      expect(tree.focused).to eq("a")
      expect { tree.offer_input(Notcurses::Key::DOWN) }.to raise_error(TypeError)
      tree.close
    end

    # ICH-789: offer_input used input.is_a?(Input) and input.to_ffi after idle!: a fake event or a redefined to_ffi
    # closed the tree. Now the check is Input === and the event is read before the pointer used by the C code.
    it "offer_input rejects an event that claims to be an Input without calling its methods (ICH-789)" do
      tree = new_tree
      fake = TreeFakeInput.new { tree.close }
      expect { tree.offer_input(fake) }
        .to raise_error(TypeError, "input must be Notcurses::Input, not TreeFakeInput")
      expect(fake.calls).to be_empty
      expect(tree).not_to be_closed
      tree.close
    end

    it "offer_input reads the event before the pointer, and a close in to_ffi gives ClosedError (ICH-789)" do
      tree = new_tree
      event = TreeHookedInput.new(Notcurses::Input.synthesize(0x61).to_ffi, -> { tree.close })
      expect(Notcurses::FFI).not_to receive(:nctree_offer_input)
      expect { tree.offer_input(event) }.to raise_error(Notcurses::ClosedError)
    end
  end

  describe "changes" do
    it "add inserts an item, also at the end, and the focus stays on the same item" do
      tree = new_tree
      tree.goto([2])
      expect(tree.add([0], "z")).to equal(tree)
      expect(tree.focused).to eq("c")
      expect(tree.focused_path).to eq([3])
      tree.add([2, 2], "b2").add([4], "fine")
      expect(tree.count).to eq(9)
      expect(walk(tree)).to eq(%w[z a b b0 b1 b10 b2 c fine])
      tree.redraw
      tree.close
    end

    it "add rejects invalid paths and a level that is indented too much" do
      tree = new_tree([{"r" => []}], cols: 5, indent: 2)
      expect { tree.add([], "x") }.to raise_error(ArgumentError, /empty/)
      expect { tree.add([2], "x") }.to raise_error(ArgumentError)
      expect { tree.add([0, 1], "x") }.to raise_error(ArgumentError)
      expect { tree.add([1, 0], "x") }.to raise_error(ArgumentError)
      expect { tree.add([-1], "x") }.to raise_error(ArgumentError)
      expect { tree.add(nil, "x") }.to raise_error(TypeError)
      tree.add([0, 0], "f").add([0, 0, 0], "g")
      expect { tree.add([0, 0, 0, 0], "troppo") }.to raise_error(ArgumentError, /indent/)
      expect(tree.count).to eq(3)
      tree.close
    end

    it "add in an empty tree gives the focus to the new item" do
      tree = described_class.new(new_plane, &drawer)
      expect(tree.add([0], "primo").focused).to eq("primo")
      expect(tree.add([0], "prima").focused).to eq("primo")
      expect(walk(tree)).to eq(%w[prima primo])
      tree.close
    end

    it "delete removes the right item (nctree_del reads spec[-1]) with its descendants" do
      tree = new_tree(%w[x y z])
      expect(tree.delete([1])).to equal(tree)
      expect(walk(tree)).to eq(%w[x z])
      tree.close
      tree = new_tree
      tree.delete([1, 1])
      expect(walk(tree)).to eq(%w[a b b0 c])
      expect(tree.count).to eq(4)
      tree.redraw
      expect(item_layout(tree.plane).map(&:last)).to eq(%w[a.0 b.0 b0.0 c.0])
      tree.close
      tree = new_tree(["a", {"b" => %w[b0 b1 b2]}])
      tree.delete([1, 0]) # an item that is not the last one, at depth 2: the C code moves the following siblings
      expect(walk(tree)).to eq(%w[a b b1 b2])
      expect(tree.count).to eq(4)
      tree.delete([1, 1])
      expect(walk(tree)).to eq(%w[a b b1])
      tree.close
    end

    it "delete moves the focus to the item that takes the place of the deleted one" do
      tree = new_tree
      tree.goto([1, 1, 0])
      tree.delete([1, 1])
      expect(tree.focused).to eq("c")
      tree.goto([2])
      tree.delete([2])
      expect(tree.focused).to eq("b0")
      tree.goto([0])
      tree.delete([1])
      expect(tree.focused).to eq("a")
      tree.close
    end

    it "delete rejects the empty path (double free in 3.0.18) and the paths that do not exist" do
      tree = new_tree
      expect { tree.delete([]) }.to raise_error(ArgumentError, /empty/)
      expect { tree.delete([3]) }.to raise_error(ArgumentError)
      expect { tree.delete([0, 0]) }.to raise_error(ArgumentError)
      expect(tree.count).to eq(6)
      tree.close
    end

    it "on an empty tree focused, next, prev and offer_input do not call the C code" do
      tree = new_tree(%w[solo])
      tree.delete([0])
      expect(tree).to be_empty
      expect(tree.focused).to be_nil
      expect(tree.focused_path).to be_nil
      expect(tree.next).to be_nil
      expect(tree.prev).to be_nil
      expect(tree.offer_input(Notcurses::Input.synthesize(Notcurses::Key::HOME))).to be(false)
      expect(tree.offer_input(Notcurses::Input.synthesize(Notcurses::Key::DOWN))).to be(false)
      expect(tree.redraw).to equal(tree)
      tree.add([0], "di nuovo")
      expect(tree.focused).to eq("di nuovo")
      tree.redraw
      expect(item_layout(tree.plane).map(&:last)).to eq(["di nuovo.0"])
      tree.close
    end
  end

  describe "#redraw" do
    it "stacks the items of several rows above and below the focus without overlaps" do
      rows = (1..8).to_h { |i| ["v#{i}", (i == 3) ? 1 : 3] }
      tree = described_class.new(new_plane(rows: 20), items: rows.keys, &drawer(rows: rows))
      layouts = []
      [:next, :next, :next, :next, :next, :prev, :prev, :prev].each do |step|
        (step == :next) ? tree.next : tree.prev
        tree.redraw
        layouts << [tree.focused, item_layout(tree.plane)]
      end
      layouts.each do |focused, layout|
        # contiguous items, inside the plane, and the item with focus is drawn
        layout.each_cons(2) { |(y1, r1, _), (y2, _, _)| expect(y1 + r1).to eq(y2) }
        expect(layout.first[0]).to be >= 0
        expect(layout.last[0] + layout.last[1]).to be <= 20
        expect(layout.map(&:last)).to include("#{focused}.0")
      end
      tree.close
    end

    # before the fix: SIGABRT in the child process with 4 rows (2^32 + 80 cells), SIGSEGV at the next draw with the tree
    # of 1100 rows, where one row fits in the limit and all the free rows do not (ICH-792)
    it "an item moved too far to the left gives ArgumentError, also at the next draw, and delete removes it" do
      script = <<~RUBY
        require 'notcurses'
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true, drain_input: true) do |nc|
          rows, moved, drawn = 1, nil, []
          draw = lambda do |plane, value, _distance|
            next 0 unless plane

            drawn << [value, plane.x]
            plane.move(plane.y, moved.last) if moved&.first == value
            rows
          end
          redraw = lambda do |tree|
            drawn.clear
            tree.redraw
            puts "drawn \#{drawn.uniq.inspect}"
          rescue ArgumentError => e
            puts e.message
          end
          tree = Notcurses::Tree.new(nc.stdplane.create_child(rows: 10, cols: 20), items: {'a' => ['b']}, indent: 3, &draw)
          rows = 4
          moved = ['b', -(2**30)]
          redraw.call(tree)
          moved = nil
          redraw.call(tree)
          tree.delete([0, 0])
          tree.add([0, 0], 'b')
          redraw.call(tree)

          rows = 1
          tall = Notcurses::Tree.new(nc.stdplane.create_child(rows: 1100, cols: 20), items: ['a'], &draw)
          moved = ['a', -(2**22)]
          redraw.call(tall)
          redraw.call(tall)

          rows = 4
          moved = ['a', -(2**30)]
          begin
            Notcurses::Tree.new(nc.stdplane.create_child(rows: 10, cols: 20), items: ['a'], &draw)
          rescue ArgumentError => e
            puts "new \#{e.message}"
          end
        end
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out.lines.map(&:chomp)).to match([
        /\A4x1073741844 cells: too many for the plane of an item of the Tree/, /\A\d+x1073741844 cells: too many/, 'drawn [["a", 0], ["b", 3]]',
        'drawn [["a", 0]]', /\A1100x4194324 cells: too many/, /\Anew 4x1073741844 cells: too many/
      ]), out
    end

    context "with items of different heights (ICH-221)" do
      let(:heights) { {"a" => 1, "b" => 3, "c" => 2, "d" => 1, "e" => 3} }

      def tall_tree(names, rows:, log: [])
        described_class.new(new_plane(rows: rows), items: names, &drawer(log, rows: heights))
      end

      # Runs the steps with a redraw after each one: [focus, layout] per step.
      def walk_layouts(tree, steps)
        steps.map do |step|
          tree.public_send(step)
          tree.redraw
          [tree.focused, item_layout(tree.plane)]
        end
      end

      it "the item with the focus is on the row given by the heights of the items above it" do
        tree = tall_tree(%w[a b c], rows: 8)
        fixed = [[0, 1, "a.0"], [1, 3, "b.0"], [4, 2, "c.0"]]
        expect(item_layout(tree.plane)).to eq(fixed)
        steps = %i[next next prev prev next prev next next prev next prev prev]
        expect(walk_layouts(tree, steps)).to eq(%w[b c b a b a b c b c b a].map { |focus| [focus, fixed] })
        tree.close
      end

      it "if the items do not fit it scrolls only as much as needed to show the whole item with the focus" do
        tree = tall_tree(%w[a b c d e], rows: 5)
        start = [[0, 1, "a.0"], [1, 3, "b.0"], [4, 1, "c.0"]]
        bottom = [[0, 1, "c.0"], [1, 1, "d.0"], [2, 3, "e.0"]]
        expect(item_layout(tree.plane)).to eq(start)
        layouts = walk_layouts(tree, %i[next next next next prev prev prev prev])
        expect(layouts).to eq(
          [["b", start],
            ["c", [[0, 3, "b.0"], [3, 2, "c.0"]]], # c was cut: the tree goes up by one row
            ["d", [[0, 2, "b.0"], [2, 2, "c.0"], [4, 1, "d.0"]]], # d was outside: it enters from the bottom
            ["e", bottom],
            ["d", bottom],
            ["c", [[0, 2, "c.0"], [2, 1, "d.0"], [3, 2, "e.0"]]],
            ["b", [[0, 3, "b.0"], [3, 2, "c.0"]]], # b was outside: it enters from the top
            ["a", start]]
        )
        layouts.each do |focus, layout|
          y, rows, = layout.find { |_, _, text| text == "#{focus}.0" }
          expect([rows, y + rows <= 5]).to eq([heights[focus], true])
        end
        tree.close
      end

      it "leaves no empty rows at the top when the item that loses the focus gets shorter" do
        calls = 0
        tree = described_class.new(new_plane(rows: 6), items: %w[a b c]) do |plane, value, distance|
          calls += 1
          next 0 unless plane

          plane.putstr("#{value}.0", y: 0, x: 0)
          distance.zero? ? 3 : 1
        end
        expect(item_layout(tree.plane)).to eq([[0, 3, "a.0"], [3, 1, "b.0"], [4, 1, "c.0"]])
        calls = 0
        tree.next
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 1, "a.0"], [1, 3, "b.0"], [4, 1, "c.0"]])
        expect(calls).to eq(6) # second draw: the first one left two empty rows above a
        tree.next
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 1, "a.0"], [1, 1, "b.0"], [2, 3, "c.0"]])
        calls = 0
        tree.prev
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 1, "a.0"], [1, 3, "b.0"], [4, 1, "c.0"]])
        expect(calls).to eq(3)
        tree.close
      end

      it "also holds after several next without redraw, goto, delete and a resize of the plane" do
        tree = tall_tree(%w[a b c d e], rows: 5)
        3.times { tree.next }
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 2, "b.0"], [2, 2, "c.0"], [4, 1, "d.0"]])
        tree.delete([1]) # b: without the second draw an empty row would stay above a
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 1, "a.0"], [1, 2, "c.0"], [3, 1, "d.0"], [4, 1, "e.0"]])
        tree.goto([3]) # e was cut on the last row
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 1, "c.0"], [1, 1, "d.0"], [2, 3, "e.0"]])
        tree.goto([0])
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 1, "a.0"], [1, 2, "c.0"], [3, 1, "d.0"], [4, 1, "e.0"]])
        tree.goto([3])
        tree.plane.resize(3, 20)
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 3, "e.0"]])
        tree.close
      end

      it "after delete of the item with the focus, the item that takes its place enters from the bottom if it was not drawn" do
        tree = described_class.new(new_plane(rows: 4), items: %w[a b c d e f g], &drawer(rows: {"d" => 2, "e" => 2}))
        tree.goto([3])
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 1, "b.0"], [1, 1, "c.0"], [2, 2, "d.0"]])
        tree.delete([3])
        tree.redraw
        expect(tree.focused).to eq("e")
        expect(item_layout(tree.plane)).to eq([[0, 1, "b.0"], [1, 1, "c.0"], [2, 2, "e.0"]])
        tree.close

        tree = described_class.new(new_plane(rows: 4), items: %w[a b c], &drawer)
        tree.delete([0]) # the first item: no item came before it
        tree.redraw
        expect(tree.focused).to eq("b")
        expect(item_layout(tree.plane)).to eq([[0, 1, "b.0"], [1, 1, "c.0"]])
        tree.close
      end

      it "leaves no empty rows at the top when an item gets shorter because the second draw gives it fewer rows" do
        tree = described_class.new(new_plane(rows: 6), items: %w[a b]) do |plane, value, distance|
          next 0 unless plane

          plane.putstr("#{value}.0", y: 0, x: 0)
          next 1 if value == "b"
          next 4 if distance.zero?

          (plane.dim_y >= 4) ? 2 : 1
        end
        expect(item_layout(tree.plane)).to eq([[0, 4, "a.0"], [4, 1, "b.0"]])
        tree.next
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 1, "a.0"], [1, 1, "b.0"]])
        tree.close
      end

      it "leaves no empty rows at the bottom if there are hidden items above, after add and delete" do
        tree = described_class.new(new_plane(rows: 4), items: %w[a b c], &drawer)
        tree.goto([2])
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 1, "a.0"], [1, 1, "b.0"], [2, 1, "c.0"]]) # all visible: c does not drop
        tree.add([0], "z")
        tree.redraw
        expect(tree.focused).to eq("c")
        expect(item_layout(tree.plane)).to eq([[0, 1, "z.0"], [1, 1, "a.0"], [2, 1, "b.0"], [3, 1, "c.0"]])
        tree.close

        tree = described_class.new(new_plane(rows: 4), items: %w[a b c d e], &drawer)
        tree.goto([4])
        tree.redraw
        3.times { tree.prev }
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 1, "b.0"], [1, 1, "c.0"], [2, 1, "d.0"], [3, 1, "e.0"]])
        tree.delete([4])
        tree.redraw
        expect(tree.focused).to eq("b")
        expect(item_layout(tree.plane)).to eq([[0, 1, "a.0"], [1, 1, "b.0"], [2, 1, "c.0"], [3, 1, "d.0"]])
        tree.close

        tree = described_class.new(new_plane(rows: 4), items: %w[a b c d e], &drawer(rows: {"e" => 4}))
        tree.goto([4])
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 4, "e.0"]])
        tree.delete([4])
        tree.redraw
        expect(tree.focused).to eq("d")
        expect(item_layout(tree.plane)).to eq([[0, 1, "a.0"], [1, 1, "b.0"], [2, 1, "c.0"], [3, 1, "d.0"]])
        tree.close
      end

      it "leaves no empty rows at the bottom if the item above is cut, and goes down only as much as needed" do
        tree = described_class.new(new_plane(rows: 5), items: %w[b c d e], &drawer(rows: {"b" => 2, "e" => 2}))
        tree.goto([3])
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 1, "b.0"], [1, 1, "c.0"], [2, 1, "d.0"], [3, 2, "e.0"]]) # b cut
        tree.delete([3])
        tree.redraw
        expect(tree.focused).to eq("d")
        # d goes down by 2 rows, b is whole again and leaves an empty row at the top: the tree goes back up by one row
        expect(item_layout(tree.plane)).to eq([[0, 2, "b.0"], [2, 1, "c.0"], [3, 1, "d.0"]])
        tree.close
      end

      it "after an exception of the block the next redraw keeps the rows of the last successful draw" do
        boom = false
        tree = described_class.new(new_plane(rows: 8), items: %w[a b c]) do |plane, value, _distance|
          raise "boom" if boom && plane

          plane&.putstr("#{value}.0", y: 0, x: 0)
          heights.fetch(value)
        end
        tree.next
        boom = true
        expect { tree.redraw }.to raise_error(RuntimeError, "boom")
        boom = false
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 1, "a.0"], [1, 3, "b.0"], [4, 2, "c.0"]])
        tree.close
      end
    end

    it "passes nil for the items pushed off the screen" do
      log = []
      tree = new_tree((1..6).map { |i| "v#{i}" }, rows: 3, log: log)
      log.clear
      tree.goto([5])
      tree.redraw
      expect(log).to include(["v1", -5, false])
      expect(item_layout(tree.plane).map(&:last)).to eq(%w[v4.0 v5.0 v6.0])
      tree.close
    end

    it "after a resize of the plane brings the focus back inside the plane" do
      tree = new_tree((1..10).map { |i| "v#{i}" }, rows: 10)
      tree.goto([8])
      tree.redraw
      tree.plane.resize(4, 20)
      expect(tree.redraw).to equal(tree)
      expect(tree.focused).to eq("v9")
      expect(item_layout(tree.plane).last).to eq([3, 1, "v9.0"])
      tree.close
    end

    it "after a resize in width the planes of the items follow the width of the tree" do
      f = Notcurses::FFI
      widths = []
      tree = new_tree(["a", {"b" => ["b0"]}]) do |plane, value, _distance|
        next 0 unless plane

        widths << [value, plane.dim_x]
        plane.putstr("#" * plane.dim_x, y: 0, x: 0) # the block fills the row of the item
        1
      end
      tree.next
      tree.next # focus on b0: each item has a plane
      tp = tree.plane.to_ptr
      {10 => [10, 10, 8], 30 => [30, 30, 28], 9 => [9, 9, 7]}.each do |cols, expected|
        tree.plane.resize(6, cols)
        widths.clear
        tree.redraw
        expect(widths.sort.map(&:last)).to eq(expected)
        ptr = f.ncpile_top(tp)
        until ptr.null?
          if ptr.address != tp.address && f.ncplane_parent(ptr).address == tp.address
            expect(f.ncplane_abs_x(ptr) + f.ncplane_dim_x(ptr)).to be <= f.ncplane_abs_x(tp) + f.ncplane_dim_x(tp)
          end
          ptr = f.ncplane_below(ptr)
        end
      end
      tree.close
    end

    it "a block that moves the plane of the item beyond the width of the tree does not block the redraws" do
      tree = new_tree(%w[x y], rows: 4) do |plane, _value, _distance|
        next 0 unless plane

        plane.move(plane.y, 25)
        1
      end
      2.times { expect(tree.redraw).to equal(tree) }
      tree.close
    end

    it "rejects a plane that has become too narrow for the indentation" do
      tree = new_tree
      tree.plane.resize(6, 4)
      expect { tree.redraw }.to raise_error(Notcurses::WidgetError, /indent/)
      tree.plane.resize(6, 20)
      expect(tree.redraw).to equal(tree)
      tree.close
    end

    it "an exception or a non-Integer return value of the block comes out of redraw and the tree is still usable" do
      fail_on = nil
      tree = new_tree do |plane, value, _distance|
        raise "boom #{value}" if value == fail_on
        next :righe if value == "b" && fail_on == :tipo

        plane&.putstr(value, y: 0, x: 0)
        1
      end
      fail_on = "b0"
      expect { tree.redraw }.to raise_error(RuntimeError, "boom b0")
      fail_on = :tipo
      expect { tree.redraw }.to raise_error(TypeError, /Integer/)
      fail_on = nil
      expect(tree.redraw).to equal(tree)
      expect(nc.callback_errors).to be_empty
      expect(tree.next).to eq("b")
      tree.close
    end

    # ICH-780: place_item asked rows.is_a?(Integer) of the value returned by the block, after the read of the pointer of
    # the plane of the item; an object that lies reached ncplane_resize_simple, and ruby-ffi calls its to_int.
    it "rejects a block result that claims to be an Integer without calling its methods" do
      liar = NcHelpers::Hostile.new(is_a?: true)
      give = nil
      tree = new_tree do |plane, value, _distance|
        next give if give && value == "b"

        plane&.putstr(value, y: 0, x: 0)
        1
      end
      give = liar
      expect { tree.redraw }.to raise_error(TypeError, /rows used \(Integer\), not NcHelpers::Hostile/)
      expect(liar.calls).to be_empty
      give = nil
      expect(tree.redraw).to equal(tree)
      tree.close
    end

    it "inside the block the methods of the tree and the destruction of planes raise WidgetError/PlaneError" do
      errors = []
      other = new_plane
      tree = nil
      tree = new_tree do |plane, value, _distance|
        if tree && value == "a"
          [-> { tree.next }, -> { tree.add([0], "x") }, -> { tree.close }, -> { tree.focused }].each do |call|
            call.call
          rescue Notcurses::WidgetError => e
            errors << e.class
          end
          begin
            other.close
          rescue Notcurses::PlaneError => e
            errors << e.class
          end
        end
        plane&.putstr(value, y: 0, x: 0)
        1
      end
      tree.redraw
      expect(errors).to eq(([Notcurses::WidgetError] * 4) + [Notcurses::PlaneError])
      expect(tree.count).to eq(6)
      expect(other).not_to be_closed
      tree.close
      other.close
    end

    it "inside the block Tree.new, Tabbed.new and Reel.new raise WidgetError" do
      targets = Array.new(3) { new_plane }
      makers = [->(pl) { described_class.new(pl, items: ["x"]) { 1 } }, ->(pl) { Notcurses::Tabbed.new(pl) },
        ->(pl) { Notcurses::Reel.new(pl) }]
      errors = []
      tree = nil
      tree = new_tree do |plane, value, _distance|
        if tree && value == "a"
          makers.zip(targets).each do |make, target|
            make.call(target)
          rescue Notcurses::WidgetError => e
            errors << e.message
          end
        end
        plane&.putstr(value, y: 0, x: 0)
        1
      end
      tree.redraw
      expect(errors).to eq(%w[Tree Tabbed Reel].map { |w| "#{w}.new is not allowed inside a callback called by notcurses" })
      targets.each do |target|
        expect(target).not_to be_closed
        expect(target).not_to be_widget_plane
      end
      tree.close
      targets.each(&:close)
    end
  end

  # ICH-789: initialize, redraw and add read dim_x/dim_y with plane.dim_x and @plane.dim_x: a to_ptr redefined on the
  # received plane ran (and could return a freed pointer to the C code). Now the size is a direct FFI call.
  describe "plane with a redefined to_ptr (ICH-789)" do
    it "new reads dim_x with the direct FFI, without to_ptr" do
      plane = watch_to_ptr(new_plane)
      tree = described_class.new(plane, items: items, indent: 2, &drawer)
      expect(to_ptr_calls(plane)).to be_empty
      tree.close
      expect { described_class.new(plane, items: items) { 1 } }.to raise_error(Notcurses::ClosedError)
    end

    it "redraw reads dim_x and dim_y with the direct FFI, without to_ptr" do
      plane = new_plane
      tree = described_class.new(plane, items: items, indent: 2, &drawer)
      watch_to_ptr(plane)
      expect(tree.redraw).to equal(tree)
      expect(to_ptr_calls(plane)).to be_empty
      tree.close
    end

    it "add reads dim_x with the direct FFI, without to_ptr" do
      plane = new_plane
      tree = described_class.new(plane, items: items, indent: 2, &drawer)
      watch_to_ptr(plane)
      expect(tree.add([0], "z")).to equal(tree)
      expect(to_ptr_calls(plane)).to be_empty
      tree.close
    end
  end

  describe "lifecycle" do
    it "close destroys the tree and the plane, is idempotent, and then the methods raise ClosedError" do
      tree = new_tree
      plane = tree.plane
      expect(tree.close).to be_nil
      expect(tree.close).to be_nil
      expect(tree.destroy).to be_nil
      expect(tree).to be_closed
      expect(plane).to be_closed
      expect(tree.inspect).to include("closed")
      expect { tree.redraw }.to raise_error(Notcurses::ClosedError)
      expect { tree.focused }.to raise_error(Notcurses::ClosedError)
      expect { tree.focused_path }.to raise_error(Notcurses::ClosedError)
      expect { tree.next }.to raise_error(Notcurses::ClosedError)
      expect { tree.prev }.to raise_error(Notcurses::ClosedError)
      expect { tree.count }.to raise_error(Notcurses::ClosedError)
      expect { tree.empty? }.to raise_error(Notcurses::ClosedError)
      expect { tree.plane }.to raise_error(Notcurses::ClosedError)
      expect { tree.goto([0]) }.to raise_error(Notcurses::ClosedError)
      expect { tree.add([0], "x") }.to raise_error(Notcurses::ClosedError)
      expect { tree.delete([0]) }.to raise_error(Notcurses::ClosedError)
      expect { tree.offer_input(Notcurses::Input.synthesize(Notcurses::Key::DOWN)) }.to raise_error(Notcurses::ClosedError)
    end

    it "the plane belongs to the tree: Plane#close does nothing and an ancestor cannot be destroyed" do
      parent = new_plane(rows: 8)
      plane = parent.create_child(rows: 4, cols: 10)
      tree = described_class.new(plane, items: %w[a b], &drawer)
      expect(plane.close).to be_nil
      expect(plane).not_to be_closed
      expect { parent.family_destroy }.to raise_error(Notcurses::PlaneError, /widget/)
      tree.close
      expect(plane).to be_closed
      parent.family_destroy
    end
  end
end

RSpec.describe Notcurses::Tree, "with the context" do
  include TreeSpecHelpers

  it "Context#close closes an open tree before notcurses_stop" do
    tree = nil
    NcHelpers.open_context do |ctx|
      tree = described_class.new(ctx.stdplane.create_child(rows: 4, cols: 10), items: %w[a b], &drawer)
    end
    expect(tree).to be_closed
    expect { tree.focused }.to raise_error(Notcurses::ClosedError)
  end

  it "Context#drop_planes closes an open tree" do
    NcHelpers.open_context do |ctx|
      plane = ctx.stdplane.create_child(rows: 4, cols: 10)
      tree = described_class.new(plane, items: %w[a b], &drawer)
      ctx.drop_planes
      expect(tree).to be_closed
      expect(plane).to be_closed
      ctx.render
    end
  end
end
