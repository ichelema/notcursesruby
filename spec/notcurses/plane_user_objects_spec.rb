# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# ICH-789: oggetti dell'utente passati a Notcurses::Plane: predicati che mentono (is_a?, nil?, ==,
# respond_to?, to_ary, Array()), collezioni copiate dopo la lettura del puntatore, Cell dell'utente,
# messaggi d'errore che chiamano metodi dell'argomento.
RSpec.describe "Notcurses::Plane con oggetti dell'utente (ICH-789)" do
  include_context "con un contesto notcurses"

  let(:std) { nc.stdplane }

  def with_parent(rows: 10, cols: 20, y: 3, x: 4, **opts)
    parent = std.create_child(rows: rows, cols: cols, y: y, x: x, **opts)
    yield parent
  ensure
    parent.family_destroy if parent && !parent.closed?
  end

  # Piano dell'utente con i metodi indicati ridefiniti come singleton che si registrano e sollevano:
  # se il wrapper li chiama la spec fallisce con un messaggio chiaro.
  def watched_plane(plane, *names)
    plane.instance_variable_set(:@user_calls, [])
    plane.singleton_class.module_eval(names.map do |name|
      "def #{name}(...)\n  @user_calls << #{name.inspect}\n  raise \"#{name} dell'utente\"\nend\n"
    end.join, __FILE__, __LINE__)
    plane
  end

  # Piano dell'utente con i metodi indicati ridefiniti come singleton che si registrano e delegano al wrapper:
  # se il wrapper li chiama, @user_calls li elenca.
  def recording_plane(plane, *names)
    plane.instance_variable_set(:@user_calls, [])
    plane.singleton_class.module_eval(names.map do |name|
      "def #{name}(...)\n  @user_calls << #{name.inspect}\n  super\nend\n"
    end.join, __FILE__, __LINE__)
    plane
  end

  # Cell dell'utente che registra i metodi chiamati e delega al core.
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

  it "initialize rifiuta un oggetto che si dichiara Context senza chiamarne i metodi" do
    with_parent do |p|
      fake = NcHelpers::Hostile.new(is_a?: true)
      expect { Notcurses::Plane.new(p.address_ptr, owned: false, tracked: false, context: fake) }
        .to raise_error(Notcurses::ClosedError, /nessun Notcurses::Context attivo/)
      expect(fake.calls).to be_empty
    end
  end

  it "initialize rifiuta un puntatore che non è ::FFI::Pointer senza chiamarne i metodi" do
    with_parent do |p|
      fake = NcHelpers::Hostile.new(nil?: false, null?: false)
      expect { Notcurses::Plane.new(fake, owned: false, tracked: false, context: nc) }
        .to raise_error(TypeError, /ncplane\*: .*non è ::FFI::Pointer/)
      expect(fake.calls).to be_empty
    end
  end

  # --- build_options ---

  describe "Plane.build_options" do
    it "rifiuta margins, y e un simbolo finti senza chiamarne i metodi" do
      fake_margins = NcHelpers::Hostile.new(is_a?: true)
      expect { Notcurses::Plane.build_options(context: nc, rows: nil, cols: nil, y: 0, x: 0, margins: fake_margins) }
        .to raise_error(TypeError, /margins deve essere \[alto/)
      expect(fake_margins.calls).to be_empty

      fake_y = NcHelpers::FakeInteger.new(0)
      expect do
        Notcurses::Plane.build_options(context: nc, rows: nil, cols: nil, y: fake_y, x: 0, margins: [1, 1, 1, 1])
      end.to raise_error(ArgumentError, /margins: esclude/)
      expect(fake_y.calls).to be_empty

      fake_symbol = NcHelpers::Hostile.new(is_a?: true, inspect: "FakeY")
      expect { Notcurses::Plane.build_options(context: nc, rows: 2, cols: 2, y: fake_symbol, x: 0) }
        .to raise_error(TypeError, /y deve essere Integer/)
      expect(fake_symbol.calls).to be_empty
    end

    it "non chiama == di resize su :marginalized e accetta ancora un oggetto che risponde a call" do
      fake = NcHelpers::FakeInteger.new(:marginalized)
      expect { Notcurses::Plane.build_options(context: nc, rows: 2, cols: 2, y: 0, x: 0, resize: fake) }
        .to raise_error(TypeError, /resize deve essere un Symbol o rispondere a call/)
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
    it "non chiama == del callback e lo classifica una volta sola" do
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

    it "legge il puntatore dopo respond_to? del callback: se chiude il piano dà ClosedError" do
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

    it "sullo stdplane dà PlaneError prima di classificare il callback e di segnare user_resize" do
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
            puts 'nessun errore'
          rescue Notcurses::PlaneError => e
            puts "errore #{e.message}"
          end
          puts "calls #{calls.inspect} user_resize #{nc.resize_veto.call}"
        end
      RUBY
      out, status, timed_out = NcHelpers.run_child(script, timeout: 30)
      expect(timed_out).to be(false), out
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("errore il resizecb dello stdplane", "calls [] user_resize false")
    end
  end

  # --- piani ricevuti come argomento ---

  describe "piani ricevuti come argomento" do
    it "reparent e reparent_family leggono @ptr e @context senza chiamare to_ptr o context" do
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

    it "reparent e reparent_family rifiutano un oggetto che si dichiara Plane" do
      with_parent do |p|
        liar = NcHelpers::Hostile.new(is_a?: true)
        expect { p.reparent(liar) }
          .to raise_error(TypeError, "new_parent deve essere Notcurses::Plane, non NcHelpers::Hostile")
        expect { p.reparent_family(liar) }
          .to raise_error(TypeError, "new_parent deve essere Notcurses::Plane, non NcHelpers::Hostile")
        expect(liar.calls).to be_empty
      end
    end

    it "descendant_of?, scrollup_child e merge_down non chiamano i metodi del piano ricevuto" do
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

    it "descendant_of? rifiuta un oggetto che si dichiara Plane" do
      with_parent do |p|
        c = p.create_child(rows: 1, cols: 1)
        liar = NcHelpers::Hostile.new(is_a?: true)
        expect { c.descendant_of?(liar) }.to raise_error(TypeError, /ancestor deve essere Notcurses::Plane/)
        expect(liar.calls).to be_empty
      end
    end

    it "translate e move_* leggono il puntatore del piano ricevuto senza chiamarne to_ptr o context" do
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

    it "translate e move_* non credono a nil? che mente né a un finto Plane" do
      with_parent do |p|
        a = p.create_child(rows: 1, cols: 1)
        liar = NcHelpers::Hostile.new(nil?: true, is_a?: true)
        expect { a.translate(0, 0, dst: liar) }.to raise_error(TypeError, /dst deve essere Notcurses::Plane/)
        %i[move_above move_below move_family_above move_family_below].each do |name|
          expect { a.public_send(name, liar) }.to raise_error(TypeError, /other deve essere Notcurses::Plane/)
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

  # --- ordine del primo errore ---

  it "con il piano chiuso tiene la classe del primo errore di oggi" do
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
      expect { call.call }.to raise_error(Notcurses::ClosedError), "caso #{i}"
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
      expect { call.call }.to raise_error(TypeError), "caso #{i}"
    end
    expect(liar.calls).to be_empty
  end

  # --- contents, region! e gli argomenti nil ---

  it "contents non chiama nil? di rows e cols dopo la lettura del puntatore" do
    with_parent(rows: 2, cols: 5) do |p|
      p.putstr("abc", y: 0, x: 0)
      rows = NcHelpers::Hostile.new(nil?: true) { |name| p.close if name == :nil? }
      expect(Notcurses::FFI).not_to receive(:ncplane_at_yx_cell)
      expect { p.contents(y: 0, x: 0, rows: rows) }.to raise_error(TypeError, /rows deve essere Integer/)
      expect(rows.calls).to be_empty
      expect(p).not_to be_closed
    end
  end

  it "gradient, gradient2x1, stain e restyle non chiamano nil? di rows" do
    with_parent(rows: 3, cols: 4) do |p|
      rows = NcHelpers::Hostile.new(nil?: true) { |name| p.close if name == :nil? }
      expect { p.gradient("x", 0, 0, 0, 0, rows: rows) }.to raise_error(TypeError, /rows deve essere Integer/)
      expect(rows.calls).to be_empty
      expect(p).not_to be_closed

      rows2 = NcHelpers::Hostile.new(nil?: true) { |name| p.close if name == :nil? }
      expect { p.gradient2x1(0, 0, 0, 0, rows: rows2) }.to raise_error(TypeError, /rows deve essere Integer/)
      expect(rows2.calls).to be_empty
      expect(p).not_to be_closed

      rows3 = NcHelpers::Hostile.new(nil?: true) { |name| p.close if name == :nil? }
      expect(Notcurses::FFI).not_to receive(:ncplane_stain)
      expect { p.stain(0, 0, 0, 0, rows: rows3) }.to raise_error(TypeError, /rows deve essere Integer/)
      expect(rows3.calls).to be_empty
      expect(p).not_to be_closed

      rows4 = NcHelpers::Hostile.new(nil?: true) { |name| p.close if name == :nil? }
      expect(Notcurses::FFI).not_to receive(:ncplane_format)
      expect { p.restyle(0, rows: rows4) }.to raise_error(TypeError, /rows deve essere Integer/)
      expect(rows4.calls).to be_empty
      expect(p).not_to be_closed
    end
  end

  # --- qrcode ---

  describe "#qrcode" do
    it "rifiuta un oggetto che si dichiara String senza chiamarne i metodi" do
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
          .to raise_error(TypeError, /data deve essere String, non /)
        expect(fake.calls).to be_empty
      end
    end

    it "copia una sottoclasse di String senza chiamarne i metodi e controlla il cursore" do
      with_parent(rows: 20, cols: 40) do |p|
        p.move_cursor(0, 3)
        data = NcHelpers::RecordingString.new("x")
        expect { p.qrcode(data, rows: 12, cols: 23) }.to raise_error(ArgumentError, /cursore in \(0, 3\)/)
        expect(data.calls).to be_empty
        expect(p).not_to be_closed
      end
    end

    it "non chiama b di una sottoclasse di String che chiuderebbe il piano" do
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
        expect { p.qrcode(data, rows: 12, cols: 23) }.to raise_error(ArgumentError, /cursore in \(0, 3\)/)
        expect(p).not_to be_closed
      end
    end
  end

  # --- stili e cella base ---

  it "set_base, styles=, on_styles e off_styles non chiamano i metodi di un Array di stili" do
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

  # --- celle dell'utente ---

  it "putc, polyfill, hline, vline, box e perimeter usano Cell.own! senza chiamare i metodi della Cell" do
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

  it "polyfill non crede alla width di una Cell dell'utente" do
    with_parent(rows: 3, cols: 5) do |p|
      wide_class = Class.new(Notcurses::Cell) do
        def initialize(...)
          @calls = []
          super
        end
      end
      wide_class.module_eval("def width\n  @calls << :width\n  1\nend\n", __FILE__, __LINE__)
      cell = wide_class.new(egc: "\u{1F600}")
      expect { p.polyfill(cell, y: 0, x: 0) }.to raise_error(ArgumentError, /largo 1 colonna/)
      expect(cell_calls(cell)).to be_empty
      expect(p.contents).to eq("")
    end
  end

  # --- box: hide, gradient, set ---

  it "box non chiama to_ary di hide né each di un Array dell'utente" do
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
      expect { p.box(3, 4, y: 0, x: 0, hide: sides) }.to raise_error(ArgumentError, /hide: lato/)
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

  it "box e perimeter con set: un Array dell'utente e 6 Cell dell'utente" do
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
    it "rifiuta un oggetto che si dichiara Plane senza chiamarne i metodi" do
      fake_class = Class.new do
        attr_reader :calls

        def initialize = @calls = []

        def is_a?(klass)
          @calls << :is_a?
          klass == Notcurses::Plane || super
        end

        def fade_setup
          @calls << :fade_setup
          raise("fade_setup dell'utente")
        end
      end
      fake = fake_class.new
      expect { Notcurses::FadeContext.new(fake) }
        .to raise_error(TypeError, /\Aplane deve essere Notcurses::Plane, non /)
      expect(fake.calls).to be_empty
    end

    it "rifiuta un ncfadectx_setup che restituisce NULL o un non ::FFI::Pointer" do
      with_parent(rows: 1, cols: 2) do |p|
        allow(Notcurses::FFI).to receive(:ncfadectx_setup).and_return(::FFI::Pointer::NULL)
        expect { Notcurses::FadeContext.new(p) }.to raise_error(Notcurses::PlaneError, /ncfadectx_setup/)

        hostile = NcHelpers::Hostile.new(null?: false)
        allow(Notcurses::FFI).to receive(:ncfadectx_setup).and_return(hostile)
        expect { Notcurses::FadeContext.new(p) }.to raise_error(TypeError, /non è ::FFI::Pointer/)
        expect(hostile.calls).to be_empty
      end
    end

    it "rifiuta un piano chiuso con ClosedError" do
      p = std.create_child(rows: 1, cols: 2)
      p.close
      expect { Notcurses::FadeContext.new(p) }.to raise_error(Notcurses::ClosedError)
    end

    # ICH-789: FadeContext#initialize chiamava plane.fade_setup, che rileggeva to_ptr del piano (e closed? via
    # Resource#to_ptr): un to_ptr ridefinito sul piano girava prima di ncfadectx_setup. Ora il setup usa il
    # puntatore di Util.ptr_of in un metodo del wrapper che riceve ptr.
    it "new non chiama to_ptr, closed? né fade_setup ridefiniti sul piano" do
      skip "il terminale non permette le dissolvenze" unless nc.can_fade?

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

    # ICH-789: fadeout e fadein chiamavano @plane.to_ptr del piano ricevuto, che può essere ridefinito (e chiuso
    # prima della chiamata C). Ora il puntatore si legge con Util.ptr_of.
    it "fadeout e fadein non chiamano to_ptr né closed? ridefiniti sul piano" do
      skip "il terminale non permette le dissolvenze" unless nc.can_fade?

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

    it "con il piano chiuso dà ClosedError su new, fadeout e fadein" do
      skip "il terminale non permette le dissolvenze" unless nc.can_fade?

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

  # --- messaggi d'errore ---

  it "i messaggi d'errore non chiamano inspect, class o to_s degli argomenti" do
    with_parent(rows: 4, cols: 6) do |p|
      hostile = NcHelpers::Hostile.new({})
      expect { p.box(2, 2, y: 0, x: 0, hide: [hostile]) }
        .to raise_error(ArgumentError, /hide: lato #<NcHelpers::Hostile>/)
      expect(hostile.calls).to be_empty

      label = NcHelpers::RecordingString.new("left")
      expect { p.puttext("a", align: label) }.to raise_error(ArgumentError, /align = "left"/)
      expect { p.putstr("a", align: label) }.to raise_error(ArgumentError, /align = "left"/)
      expect(label.calls).to be_empty

      fake_resize = NcHelpers::Hostile.new(respond_to?: false, class: "Fake")
      expect { p.create_child(rows: 2, cols: 2, resize: fake_resize) }
        .to raise_error(TypeError, /non NcHelpers::Hostile/)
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

  it "check_text! non chiama to_s del nome nei messaggi d'errore" do
    with_parent do |p|
      name = NcHelpers::RecordingString.new("nome")
      expect { p.check_text!("\t", name) }.to raise_error(ArgumentError, /nome contiene un TAB/)
      expect(name.calls).to be_empty
    end
  end

  it "Plane#== rifiuta un oggetto che si dichiara Plane senza chiamarne i metodi" do
    with_parent do |p|
      liar = NcHelpers::Hostile.new(is_a?: true)
      expect(p == liar).to be(false)
      expect(liar.calls).to be_empty
    end
  end
end
