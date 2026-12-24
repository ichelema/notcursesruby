# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# ICH-789: user objects passed to Notcurses::Plane: predicates that lie (is_a?, nil?, ==, respond_to?, to_ary, Array()),
# collections copied after the read of the pointer, user Cells, error messages that call methods of the argument.
RSpec.describe "Notcurses::Plane with user objects (ICH-789)" do
  include_context "with a notcurses context"

  let(:std) { nc.stdplane }

  def with_parent(rows: 10, cols: 20, y: 3, x: 4, **opts)
    parent = std.create_child(rows: rows, cols: cols, y: y, x: x, **opts)
    yield parent
  ensure
    parent.family_destroy if parent && !parent.closed?
  end

  # User plane with the given methods redefined as singletons that record themselves and raise: if the wrapper calls
  # them the spec fails with a clear message.
  def watched_plane(plane, *names)
    plane.instance_variable_set(:@user_calls, [])
    plane.singleton_class.module_eval(names.map do |name|
      "def #{name}(...)\n  @user_calls << #{name.inspect}\n  raise \"user #{name}\"\nend\n"
    end.join, __FILE__, __LINE__)
    plane
  end

  # User plane with the given methods redefined as singletons that record themselves and delegate to the wrapper: if the
  # wrapper calls them, @user_calls lists them.
  def recording_plane(plane, *names)
    plane.instance_variable_set(:@user_calls, [])
    plane.singleton_class.module_eval(names.map do |name|
      "def #{name}(...)\n  @user_calls << #{name.inspect}\n  super\nend\n"
    end.join, __FILE__, __LINE__)
    plane
  end

  # User Cell that records the called methods and delegates to the core.
  def recording_cell_class(names)
    klass = Class.new(Notcurses::Cell) do
      def initialize(...)
        @calls = []
        super
      end
    end
    klass.module_eval(names.map do |name|
      "def #{name}(...)\n  @calls << #{name.inspect}\n  super\nend\n"
    end.join, __FILE__, __LINE__)
    klass
  end

  def recording_cell(names = %i[egc width styles channels load_into], egc: "x")
    recording_cell_class(names).new(egc: egc)
  end

  def cell_calls(cell) = cell.instance_variable_get(:@calls)

  # --- initialize ---

  it "initialize rejects an object that claims to be a Context without calling its methods" do
    with_parent do |p|
      fake = NcHelpers::Hostile.new(is_a?: true)
      expect { Notcurses::Plane.new(p.address_ptr, owned: false, tracked: false, context: fake) }
        .to raise_error(Notcurses::ClosedError, /no active Notcurses::Context/)
      expect(fake.calls).to be_empty
    end
  end

  it "initialize rejects a pointer that is not a ::FFI::Pointer without calling its methods" do
    with_parent do |p|
      fake = NcHelpers::Hostile.new(nil?: false, null?: false)
      expect { Notcurses::Plane.new(fake, owned: false, tracked: false, context: nc) }
        .to raise_error(TypeError, /ncplane\*: .*is not a ::FFI::Pointer/)
      expect(fake.calls).to be_empty
    end
  end

  # --- build_options ---

  describe "Plane.build_options" do
    it "rejects a fake margins, y and symbol without calling their methods" do
      fake_margins = NcHelpers::Hostile.new(is_a?: true)
      expect { Notcurses::Plane.build_options(context: nc, rows: nil, cols: nil, y: 0, x: 0, margins: fake_margins) }
        .to raise_error(TypeError, /margins must be \[top/)
      expect(fake_margins.calls).to be_empty

      fake_y = NcHelpers::FakeInteger.new(0)
      expect do
        Notcurses::Plane.build_options(context: nc, rows: nil, cols: nil, y: fake_y, x: 0, margins: [1, 1, 1, 1])
      end.to raise_error(ArgumentError, /margins: excludes/)
      expect(fake_y.calls).to be_empty

      fake_symbol = NcHelpers::Hostile.new(is_a?: true, inspect: "FakeY")
      expect { Notcurses::Plane.build_options(context: nc, rows: 2, cols: 2, y: fake_symbol, x: 0) }
        .to raise_error(TypeError, /y must be Integer/)
      expect(fake_symbol.calls).to be_empty
    end

    it "does not call == of resize on :marginalized and still accepts an object that responds to call" do
      fake = NcHelpers::FakeInteger.new(:marginalized)
      expect { Notcurses::Plane.build_options(context: nc, rows: 2, cols: 2, y: 0, x: 0, resize: fake) }
        .to raise_error(TypeError, /resize must be a Symbol or an object that responds to call/)
      expect(fake.calls).to be_empty

      callable = Class.new do
        def call(_plane)
          nil
        end
      end.new
      opts, keep = Notcurses::Plane.build_options(context: nc, rows: 2, cols: 2, y: 0, x: 0, resize: callable)
      expect(keep[:resize]).to equal(callable)
      expect(opts[:resizecb]).not_to be_null
    end
  end

  # --- set_resize_callback ---

  describe "#set_resize_callback" do
    it "does not call == of the callback and classifies it only once" do
      with_parent do |p|
        c = p.create_child(rows: 1, cols: 1)
        cb_class = Class.new do
          attr_reader :calls

          def initialize = @calls = []

          def call(_plane)
            nil
          end

          def respond_to?(name, *rest)
            @calls << [:respond_to?, name]
            name == :call || super
          end

          def ==(_other)
            @calls << :==
            false
          end
        end
        cb = cb_class.new
        expect(c.set_resize_callback(callback: cb)).to equal(c)
        expect(cb.calls).to eq([[:respond_to?, :call]])
      end
    end

    it "reads the pointer after respond_to? of the callback: if that closes the plane it gives ClosedError" do
      with_parent do |p|
        c = p.create_child(rows: 1, cols: 1)
        closer = Class.new do
          def initialize(close_proc) = (@close_proc = close_proc)

          def call(_plane)
            nil
          end

          def ==(_other) = false

          def respond_to?(name, *rest)
            @close_proc.call if name == :call
            name == :call || super
          end
        end.new(-> { c.close })
        expect(Notcurses::FFI).not_to receive(:ncplane_set_resizecb)
        expect { c.set_resize_callback(callback: closer) }.to raise_error(Notcurses::ClosedError)
      end
    end

    it "on the stdplane gives PlaneError before it classifies the callback and marks user_resize" do
      script = <<~'RUBY'
        require 'notcurses'
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                drain_input: true) do |nc|
          calls = []
          cb = Object.new
          cb.define_singleton_method(:call) { |_plane| }
          cb.define_singleton_method(:respond_to?) { |name, *rest| calls << name; name == :call || super(name) }
          begin
            nc.stdplane.set_resize_callback(callback: cb)
            puts 'no error'
          rescue Notcurses::PlaneError => e
            puts "error #{e.message}"
          end
          puts "calls #{calls.inspect} user_resize #{nc.resize_veto.call}"
        end
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("error the resizecb of the stdplane", "calls [] user_resize false")
    end
  end

  # --- planes received as an argument ---

  describe "planes received as an argument" do
    it "reparent and reparent_family read @ptr and @context without calling to_ptr or context" do
      with_parent do |p|
        a = p.create_child(rows: 2, cols: 2)
        target = watched_plane(p.create_child(rows: 1, cols: 1), :to_ptr, :context)
        expect(a.reparent(target)).to equal(a)
        expect(a.parent).to equal(target)
        target2 = watched_plane(p.create_child(rows: 1, cols: 1), :to_ptr, :context)
        expect(a.reparent_family(target2)).to equal(a)
        expect(a.parent).to equal(target2)
        expect([target, target2].map { |q| q.instance_variable_get(:@user_calls) }).to eq([[], []])
      end
    end

    it "reparent and reparent_family reject an object that claims to be a Plane" do
      with_parent do |p|
        liar = NcHelpers::Hostile.new(is_a?: true)
        expect { p.reparent(liar) }
          .to raise_error(TypeError, "new_parent must be Notcurses::Plane, not NcHelpers::Hostile")
        expect { p.reparent_family(liar) }
          .to raise_error(TypeError, "new_parent must be Notcurses::Plane, not NcHelpers::Hostile")
        expect(liar.calls).to be_empty
      end
    end

    it "descendant_of?, scrollup_child and merge_down do not call the methods of the received plane" do
      with_parent do |p|
        c = p.create_child(rows: 2, cols: 2)
        g = c.create_child(rows: 1, cols: 1)
        ancestor = watched_plane(p.create_child(rows: 1, cols: 1), :to_ptr, :context)
        expect(g.descendant_of?(c)).to be(true)
        expect(g.descendant_of?(ancestor)).to be(false)

        p.scrolling = true
        child = watched_plane(p.create_child(rows: 1, cols: 2), :to_ptr, :context)
        expect(p.scrollup_child(child)).to equal(p)

        src = p.create_child(rows: 2, cols: 5)
        src.putstr("ab", y: 0, x: 0)
        dst = watched_plane(p.create_child(rows: 2, cols: 5), :to_ptr, :context)
        expect(src.merge_down(dst)).to equal(src)
        expect([ancestor, child, dst].all? { |q| q.instance_variable_get(:@user_calls).empty? }).to be(true)
      end
    end

    it "descendant_of? rejects an object that claims to be a Plane" do
      with_parent do |p|
        c = p.create_child(rows: 1, cols: 1)
        liar = NcHelpers::Hostile.new(is_a?: true)
        expect { c.descendant_of?(liar) }.to raise_error(TypeError, /ancestor must be Notcurses::Plane/)
        expect(liar.calls).to be_empty
      end
    end

    it "translate and move_* read the pointer of the received plane without calling its to_ptr or context" do
      with_parent do |p|
        a = p.create_child(rows: 1, cols: 1)
        other = watched_plane(p.create_child(rows: 1, cols: 1), :to_ptr, :context)
        expect(a.translate(0, 0, dst: other)).to eq([0, 0])
        expect(a.move_above(other)).to equal(a)
        expect(a.move_below(other)).to equal(a)
        expect(a.move_family_above(other)).to equal(a)
        expect(a.move_family_below(other)).to equal(a)
        expect(other.instance_variable_get(:@user_calls)).to be_empty
      end
    end

    it "translate and move_* believe neither a nil? that lies nor a fake Plane" do
      with_parent do |p|
        a = p.create_child(rows: 1, cols: 1)
        liar = NcHelpers::Hostile.new(nil?: true, is_a?: true)
        expect { a.translate(0, 0, dst: liar) }.to raise_error(TypeError, /dst must be Notcurses::Plane/)
        %i[move_above move_below move_family_above move_family_below].each do |name|
          expect { a.public_send(name, liar) }.to raise_error(TypeError, /other must be Notcurses::Plane/)
        end
        expect(liar.calls).to be_empty
        expect(a.move_above(nil)).to equal(a)
        expect(a.move_below(nil)).to equal(a)
        expect(a.move_family_above(nil)).to equal(a)
        expect(a.move_family_below(nil)).to equal(a)
        expect(a.translate(0, 0, dst: nil)).to eq([3, 4])
      end
    end
  end

  # --- order of the first error ---

  it "with the plane closed keeps the class of the first error of today" do
    closed = std.create_child(rows: 2, cols: 2)
    closed.close
    liar = NcHelpers::Hostile.new(nil?: true, is_a?: true)
    closed_errors = [
      -> { closed.descendant_of?(liar) },
      -> { closed.scrollup_child(liar) },
      -> { closed.merge_down(liar) },
      -> { closed.styles = liar },
      -> { closed.on_styles(liar) },
      -> { closed.off_styles(liar) },
      -> { closed.box(2, 2, y: 0, x: 0) },
      -> { closed.polyfill(liar, y: 0, x: 0) },
      -> { closed.putc(liar, y: 0, x: 0) },
      -> { closed.set_resize_callback(callback: liar) },
      -> { closed.qrcode(liar, rows: 2, cols: 2) },
      -> { closed.contents(rows: liar) },
      -> { closed.set_base(styles: liar) },
      -> { closed.gradient("x", 0, 0, 0, 0, rows: liar) },
      -> { closed.gradient2x1(0, 0, 0, 0, rows: liar) },
      -> { closed.stain(0, 0, 0, 0, rows: liar) },
      -> { closed.restyle(liar, rows: 0) }
    ]
    closed_errors.each_with_index do |call, i|
      expect { call.call }.to raise_error(Notcurses::ClosedError), "case #{i}"
    end
    type_errors = [
      -> { closed.reparent(:b) },
      -> { closed.reparent_family(:b) },
      -> { closed.translate(0, 0, dst: :b) },
      -> { closed.move_above(:b) },
      -> { closed.move_below(:b) },
      -> { closed.move_family_above(:b) },
      -> { closed.move_family_below(:b) }
    ]
    type_errors.each_with_index do |call, i|
      expect { call.call }.to raise_error(TypeError), "case #{i}"
    end
    expect(liar.calls).to be_empty
  end

  # --- contents, region! and the nil arguments ---

  it "contents does not call nil? of rows and cols after the read of the pointer" do
    with_parent(rows: 2, cols: 5) do |p|
      p.putstr("abc", y: 0, x: 0)
      rows = NcHelpers::Hostile.new(nil?: true) { |name| p.close if name == :nil? }
      expect(Notcurses::FFI).not_to receive(:ncplane_at_yx_cell)
      expect { p.contents(y: 0, x: 0, rows: rows) }.to raise_error(TypeError, /rows must be Integer/)
      expect(rows.calls).to be_empty
      expect(p).not_to be_closed
    end
  end

  it "gradient, gradient2x1, stain and restyle do not call nil? of rows" do
    with_parent(rows: 3, cols: 4) do |p|
      rows = NcHelpers::Hostile.new(nil?: true) { |name| p.close if name == :nil? }
      expect { p.gradient("x", 0, 0, 0, 0, rows: rows) }.to raise_error(TypeError, /rows must be Integer/)
      expect(rows.calls).to be_empty
      expect(p).not_to be_closed

      rows2 = NcHelpers::Hostile.new(nil?: true) { |name| p.close if name == :nil? }
      expect { p.gradient2x1(0, 0, 0, 0, rows: rows2) }.to raise_error(TypeError, /rows must be Integer/)
      expect(rows2.calls).to be_empty
      expect(p).not_to be_closed

      rows3 = NcHelpers::Hostile.new(nil?: true) { |name| p.close if name == :nil? }
      expect(Notcurses::FFI).not_to receive(:ncplane_stain)
      expect { p.stain(0, 0, 0, 0, rows: rows3) }.to raise_error(TypeError, /rows must be Integer/)
      expect(rows3.calls).to be_empty
      expect(p).not_to be_closed

      rows4 = NcHelpers::Hostile.new(nil?: true) { |name| p.close if name == :nil? }
      expect(Notcurses::FFI).not_to receive(:ncplane_format)
      expect { p.restyle(0, rows: rows4) }.to raise_error(TypeError, /rows must be Integer/)
      expect(rows4.calls).to be_empty
      expect(p).not_to be_closed
    end
  end

  # --- qrcode ---

  describe "#qrcode" do
    it "rejects an object that claims to be a String without calling its methods" do
      with_parent(rows: 20, cols: 40) do |p|
        fake = Class.new do
          attr_reader :calls

          def initialize = @calls = []

          def is_a?(klass)
            @calls << :is_a?
            klass == String || super
          end

          def empty?
            @calls << :empty?
            false
          end

          def b
            @calls << :b
            "x"
          end
        end.new
        expect(Notcurses::FFI).not_to receive(:ncplane_qrcode)
        expect { p.qrcode(fake, rows: 12, cols: 23) }
          .to raise_error(TypeError, /data must be String, not /)
        expect(fake.calls).to be_empty
      end
    end

    it "copies a subclass of String without calling its methods and checks the cursor" do
      with_parent(rows: 20, cols: 40) do |p|
        p.move_cursor(0, 3)
        data = NcHelpers::RecordingString.new("x")
        expect { p.qrcode(data, rows: 12, cols: 23) }.to raise_error(ArgumentError, /cursor at \(0, 3\)/)
        expect(data.calls).to be_empty
        expect(p).not_to be_closed
      end
    end

    it "does not call b of a subclass of String that would close the plane" do
      with_parent(rows: 20, cols: 40) do |p|
        data = Class.new(String) do
          attr_accessor :hook

          def b
            hook.call
            super
          end
        end.new("x")
        data.hook = -> { p.close }
        p.move_cursor(0, 3)
        expect(Notcurses::FFI).not_to receive(:ncplane_qrcode)
        expect { p.qrcode(data, rows: 12, cols: 23) }.to raise_error(ArgumentError, /cursor at \(0, 3\)/)
        expect(p).not_to be_closed
      end
    end
  end

  # --- styles and base cell ---

  it "set_base, styles=, on_styles and off_styles do not call the methods of an Array of styles" do
    with_parent(rows: 2, cols: 5) do |p|
      styles_class = Class.new(Array) do
        attr_reader :calls

        def initialize(...)
          @calls = []
          super
        end
      end
      styles_class.module_eval(%i[reduce each each_with_index map].map do |name|
        "def #{name}(...)\n  @calls << #{name.inspect}\n  super\nend\n"
      end.join, __FILE__, __LINE__)
      styles = styles_class.new([:bold])
      expect(p.set_base(egc: "x", styles: styles, channels: 0)).to equal(p)
      expect(p.base.styles).to contain_exactly(:bold)
      p.styles = styles
      expect(p.styles).to contain_exactly(:bold)
      expect(p.on_styles(styles)).to equal(p)
      expect(p.off_styles(styles)).to equal(p)
      expect(styles.calls).to be_empty
    end
  end

  # --- user cells ---

  it "putc, polyfill, hline, vline, box and perimeter use Cell.own! without calling the methods of the Cell" do
    with_parent(rows: 4, cols: 8) do |p|
      cells = []
      c = recording_cell(egc: "x")
      cells << c
      expect(p.putc(c, y: 0, x: 0)).to eq(1)
      c2 = recording_cell(egc: "y")
      cells << c2
      expect(p.polyfill(c2, y: 1, x: 0)).to be >= 0
      c3 = recording_cell(egc: "z")
      cells << c3
      expect(p.hline(c3, 2, y: 2, x: 0)).to equal(p)
      c4 = recording_cell(egc: "|")
      cells << c4
      expect(p.vline(c4, 2, y: 0, x: 3)).to equal(p)
      six = Array.new(6) { recording_cell(egc: "#") }
      cells.concat(six)
      expect(p.box(2, 2, y: 0, x: 5, set: six)).to equal(p)
      p.erase
      six2 = Array.new(6) { recording_cell(egc: "@") }
      cells.concat(six2)
      expect(p.perimeter(set: six2)).to equal(p)
      expect(cells.map { |cell| cell_calls(cell) }).to eq(Array.new(cells.size) { [] })
    end
  end

  it "polyfill does not believe the width of a user Cell" do
    with_parent(rows: 3, cols: 5) do |p|
      wide_class = Class.new(Notcurses::Cell) do
        def initialize(...)
          @calls = []
          super
        end
      end
      wide_class.module_eval("def width\n  @calls << :width\n  1\nend\n", __FILE__, __LINE__)
      cell = wide_class.new(egc: "\u{1F600}")
      expect { p.polyfill(cell, y: 0, x: 0) }.to raise_error(ArgumentError, /1 column wide/)
      expect(cell_calls(cell)).to be_empty
      expect(p.contents).to eq("")
    end
  end

  # --- box: hide, gradient, set ---

  it "box calls neither to_ary of hide nor each of a user Array" do
    with_parent(rows: 4, cols: 6) do |p|
      sides_class = Class.new do
        attr_reader :calls

        def initialize = @calls = []

        def to_ary
          @calls << :to_ary
          [:top]
        end
      end
      sides = sides_class.new
      expect { p.box(3, 4, y: 0, x: 0, hide: sides) }.to raise_error(ArgumentError, /hide: side/)
      expect(sides.calls).to be_empty

      list_class = Class.new(Array) do
        attr_reader :calls

        def initialize(...)
          @calls = []
          super
        end
      end
      list_class.module_eval("def each(...)\n  @calls << :each\n  super\nend\n", __FILE__, __LINE__)
      list = list_class.new([:top])
      expect(p.box(3, 4, y: 0, x: 0, hide: list)).to equal(p)
      expect(list.calls).to be_empty
    end
  end

  it "box and perimeter with set: a user Array and 6 user Cells" do
    with_parent(rows: 4, cols: 6) do |p|
      set_class = Class.new(Array) do
        attr_reader :calls

        def initialize(...)
          @calls = []
          super
        end
      end
      set_class.module_eval(%i[each size all? map].map do |name|
        "def #{name}(...)\n  @calls << #{name.inspect}\n  super\nend\n"
      end.join, __FILE__, __LINE__)
      cells = Array.new(6) { recording_cell(egc: "#") }
      set = set_class.new(cells)
      expect(p.box(2, 2, y: 0, x: 0, set: set)).to equal(p)
      expect(set.calls).to be_empty
      expect(cells.map { |cell| cell_calls(cell) }).to eq(Array.new(6) { [] })
    end
  end

  # --- FadeContext ---

  describe "FadeContext" do
    it "rejects an object that claims to be a Plane without calling its methods" do
      fake_class = Class.new do
        attr_reader :calls

        def initialize = @calls = []

        def is_a?(klass)
          @calls << :is_a?
          klass == Notcurses::Plane || super
        end

        def fade_setup
          @calls << :fade_setup
          raise("user fade_setup")
        end
      end
      fake = fake_class.new
      expect { Notcurses::FadeContext.new(fake) }
        .to raise_error(TypeError, /\Aplane must be Notcurses::Plane, not /)
      expect(fake.calls).to be_empty
    end

    it "rejects an ncfadectx_setup that returns NULL or something that is not a ::FFI::Pointer" do
      with_parent(rows: 1, cols: 2) do |p|
        allow(Notcurses::FFI).to receive(:ncfadectx_setup).and_return(::FFI::Pointer::NULL)
        expect { Notcurses::FadeContext.new(p) }.to raise_error(Notcurses::PlaneError, /ncfadectx_setup/)

        hostile = NcHelpers::Hostile.new(null?: false)
        allow(Notcurses::FFI).to receive(:ncfadectx_setup).and_return(hostile)
        expect { Notcurses::FadeContext.new(p) }.to raise_error(TypeError, /is not a ::FFI::Pointer/)
        expect(hostile.calls).to be_empty
      end
    end

    it "rejects a closed plane with ClosedError" do
      p = std.create_child(rows: 1, cols: 2)
      p.close
      expect { Notcurses::FadeContext.new(p) }.to raise_error(Notcurses::ClosedError)
    end

    # ICH-789: FadeContext#initialize called plane.fade_setup, which read to_ptr of the plane again (and closed? through
    # Resource#to_ptr): a to_ptr redefined on the plane ran before ncfadectx_setup. Now the setup uses the pointer of
    # Util.ptr_of in a method of the wrapper that receives ptr.
    it "new does not call to_ptr, closed? or fade_setup redefined on the plane" do
      skip "the terminal does not allow fades" unless nc.can_fade?

      with_parent(rows: 1, cols: 2) do |p|
        p.set_fg_rgb24(0x102030)
        recording_plane(p, :to_ptr, :closed?, :fade_setup)
        fc = Notcurses::FadeContext.new(p)
        begin
          expect(p.instance_variable_get(:@user_calls)).to be_empty
          expect(fc.iterations).to be_between(1, 255)
        ensure
          fc.close
        end
      end
    end

    # ICH-789: fadeout and fadein called @plane.to_ptr of the received plane, which can be redefined (and closed before
    # the C call). Now the pointer is read with Util.ptr_of.
    it "fadeout and fadein do not call to_ptr or closed? redefined on the plane" do
      skip "the terminal does not allow fades" unless nc.can_fade?

      with_parent(rows: 1, cols: 2) do |p|
        p.set_fg_rgb24(0x102030)
        fc = Notcurses::FadeContext.new(p)
        begin
          recording_plane(p, :to_ptr, :closed?)
          expect(fc.fadeout(0)).to equal(fc)
          expect(fc.fadein(0)).to equal(fc)
          expect(p.instance_variable_get(:@user_calls)).to be_empty
        ensure
          fc.close
        end
      end
    end

    it "with the plane closed gives ClosedError on new, fadeout and fadein" do
      skip "the terminal does not allow fades" unless nc.can_fade?

      p = std.create_child(rows: 1, cols: 2)
      p.set_fg_rgb24(0x102030)
      fc = Notcurses::FadeContext.new(p)
      p.close
      begin
        expect { Notcurses::FadeContext.new(p) }.to raise_error(Notcurses::ClosedError)
        expect { fc.fadeout(0) }.to raise_error(Notcurses::ClosedError)
        expect { fc.fadein(0) }.to raise_error(Notcurses::ClosedError)
      ensure
        fc.close
      end
    end
  end

  # --- error messages ---

  it "the error messages do not call inspect, class or to_s of the arguments" do
    with_parent(rows: 4, cols: 6) do |p|
      hostile = NcHelpers::Hostile.new({})
      expect { p.box(2, 2, y: 0, x: 0, hide: [hostile]) }
        .to raise_error(ArgumentError, /hide: side #<NcHelpers::Hostile>/)
      expect(hostile.calls).to be_empty

      label = NcHelpers::RecordingString.new("left")
      expect { p.puttext("a", align: label) }.to raise_error(ArgumentError, /align = "left"/)
      expect { p.putstr("a", align: label) }.to raise_error(ArgumentError, /align = "left"/)
      expect(label.calls).to be_empty

      fake_resize = NcHelpers::Hostile.new(respond_to?: false, class: "Fake")
      expect { p.create_child(rows: 2, cols: 2, resize: fake_resize) }
        .to raise_error(TypeError, /not NcHelpers::Hostile/)
      expect(fake_resize.calls).to eq([:respond_to?])

      num_class = Class.new(Numeric) do
        attr_reader :calls

        def initialize = @calls = []
        def real? = true
        def to_f = -1.0

        def to_s
          @calls << :to_s
          "x"
        end
      end
      num = num_class.new
      expect { p.fadeout(num) }.to raise_error(ArgumentError, /seconds = /)
      expect(num.calls).to be_empty
    end
  end

  it "check_text! does not call to_s of the name in the error messages" do
    with_parent do |p|
      name = NcHelpers::RecordingString.new("name")
      expect { p.check_text!("\t", name) }.to raise_error(ArgumentError, /name contains a TAB/)
      expect(name.calls).to be_empty
    end
  end

  it "Plane#== rejects an object that claims to be a Plane without calling its methods" do
    with_parent do |p|
      liar = NcHelpers::Hostile.new(is_a?: true)
      expect(p == liar).to be(false)
      expect(liar.calls).to be_empty
    end
  end
end
