# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# Piani figli del piano dell'albero, dall'alto: [y, righe, testo della prima riga].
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

  # Blocco di disegno che scrive il valore e usa una riga (o rows[valore] righe).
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

# Evento finto che si dichiara Notcurses::Input e chiude l'albero quando risponde (ICH-789).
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

# Evento vero, sottoclasse di Input, che esegue un hook in to_ffi (ICH-789).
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

# Percorso finto che si dichiara Array e chiude l'albero quando risponde (ICH-789).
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

# String con inspect che registra la chiamata: i messaggi di build_nodes non devono chiamarlo (ICH-789).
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
  include_context "con un contesto notcurses"
  include TreeSpecHelpers

  let(:std) { nc.stdplane }
  let(:items) { ["a", {"b" => ["b0", {"b1" => ["b10"]}]}, "c"] }

  def new_plane(rows: 6, cols: 20) = std.create_child(rows: rows, cols: cols)

  def new_tree(items = self.items, rows: 6, cols: 20, indent: 2, log: [], &block)
    described_class.new(new_plane(rows: rows, cols: cols), items: items, indent: indent, &block || drawer(log))
  end

  # to_ptr ridefinito sul piano (ICH-789): registra ogni chiamata e restituisce
  # il puntatore vero, così il C non riceve memoria liberata e la spec controlla
  # che il metodo dell'utente non giri.
  def watch_to_ptr(plane)
    real = plane.to_ptr
    plane.instance_variable_set(:@user_to_ptr_calls, [])
    plane.instance_variable_set(:@real_ptr, real)
    plane.singleton_class.module_eval("def to_ptr\n  @user_to_ptr_calls << :to_ptr\n  @real_ptr\nend",
      __FILE__, __LINE__ - 1)
    plane
  end

  def to_ptr_calls(plane) = plane.instance_variable_get(:@user_to_ptr_calls)

  # Valori visitati in pre-ordine dalla prima voce.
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
    it "disegna le voci visibili e mette il fuoco sulla prima" do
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

    it "accetta un Hash come voci e un albero vuoto" do
      tree = described_class.new(new_plane, items: {"x" => ["y"], "z" => []}) { |_p, _v, _d| 1 }
      expect(walk(tree)).to eq(%w[x y z])
      tree.close
      empty = described_class.new(new_plane) { |_p, _v, _d| 1 }
      expect(empty).to be_empty
      expect(empty.count).to eq(0)
      empty.close
    end

    it "valida gli argomenti prima di chiamare il C" do
      plane = new_plane
      expect { described_class.new(plane, items: items) }.to raise_error(ArgumentError, /blocco/)
      expect { described_class.new(plane, items: items, draw: drawer) { 1 } }.to raise_error(ArgumentError, /entrambi/)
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

    # ICH-789: items Array/Hash dell'utente (sottoclassi con each_with_index/map ridefiniti) si copiano col core.
    it "copia items Array e Hash dell'utente senza chiamarne i metodi (ICH-789)" do
      array_class = Class.new(Array) do
        def each_with_index = raise("each_with_index dell'utente")
      end
      list = array_class.new
      list << "a"
      tree = described_class.new(new_plane, items: list) { |_p, _v, _d| 1 }
      expect(tree.focused).to eq("a")
      tree.close
      hash_class = Class.new(Hash) do
        def map = raise("map dell'utente")
      end
      hash = hash_class.new
      hash["a"] = []
      tree = described_class.new(new_plane, items: hash) { |_p, _v, _d| 1 }
      expect(tree.focused).to eq("a")
      tree.close
    end

    # ICH-789: build_nodes usava value.inspect nel nome della voce dei figli: ora Util.shown senza chiamare metodi.
    it "build_nodes mostra i byte originali del valore senza chiamare inspect dell'argomento (ICH-789)" do
      calls = []
      value = TreeInspectingString.new("a", -> { calls << :inspect })
      expect { described_class.new(new_plane, items: [{value => "x"}]) { 1 } }
        .to raise_error(TypeError, 'i figli di "a" deve essere un Array o un Hash, non String')
      expect(calls).to be_empty
    end

    # ICH-789: draw chiedeva draw.nil? e mostrava draw.class nel messaggio; respond_to?(:call) resta il contratto.
    it "new rifiuta draw: senza respond_to? e mostra la classe senza chiamare nil? e class (ICH-789)" do
      hostile = NcHelpers::Hostile.new(nil?: false, respond_to?: false, class: "finta")
      expect { described_class.new(new_plane, items: ["a"], draw: hostile) }
        .to raise_error(TypeError, "draw: deve rispondere a call, non NcHelpers::Hostile")
      expect(hostile.calls).to eq([:respond_to?])
      expect(nc.stats.planes).to be >= 1
    end

    it "rifiuta il piano di un altro widget e un piano preso in prestito" do
      tree = new_tree
      expect { described_class.new(tree.plane, items: items) { 1 } }.to raise_error(Notcurses::WidgetError, /widget/)
      borrowed = Notcurses::Plane.new(new_plane.to_ptr, owned: false, context: nc, tracked: false)
      expect { described_class.new(borrowed, items: items) { 1 } }.to raise_error(Notcurses::WidgetError, /prestito/)
      tree.close
    end

    it "open con un blocco chiude l'albero e il piano" do
      plane = new_plane
      result = described_class.open(plane, items: items, draw: drawer) do |tree|
        expect(tree).not_to be_closed
        :fatto
      end
      expect(result).to eq(:fatto)
      expect(plane).to be_closed
    end

    it "un'eccezione del blocco nel primo disegno esce da new e distrugge albero e piano" do
      plane = new_plane
      expect { described_class.new(plane, items: items) { |_p, _v, _d| raise ArgumentError, "boom" } }
        .to raise_error(ArgumentError, "boom")
      expect(plane).to be_closed
      expect(nc.callback_errors).to be_empty
    end

    it "break e throw nel blocco non attraversano il C: LocalJumpError, senza piani orfani" do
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

    it "non si crea dentro un callback chiamato da notcurses" do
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

  describe "navigazione" do
    it "next e prev seguono il pre-ordine e si fermano alle estremità" do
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

    it "goto sposta il fuoco in Ruby (nctree_goto di 3.0.18 è uno stub)" do
      tree = new_tree
      expect(tree.goto([1, 1, 0])).to eq("b10")
      expect(tree.focused_path).to eq([1, 1, 0])
      expect(tree.goto([2])).to eq("c")
      expect { tree.goto([3]) }.to raise_error(ArgumentError)
      expect { tree.goto([0, 0]) }.to raise_error(ArgumentError, /livello 1/)
      expect { tree.goto([]) }.to raise_error(ArgumentError, /vuoto/)
      expect { tree.goto("0") }.to raise_error(TypeError)
      expect { tree.goto([0.5]) }.to raise_error(TypeError)
      tree.close
    end

    # ICH-789: path! copia il percorso con il core prima di to_ptr: una sottoclasse di Array con size ridefinito
    # non gira, e il messaggio di errore mostra gli elementi con Util.shown.
    it "goto non chiama size ridefinito sull'Array del percorso e mostra i byte degli elementi (ICH-789)" do
      tree = new_tree
      allow(Notcurses::FFI).to receive(:nctree_offer_input).and_wrap_original do |m, *args|
        raise "puntatore liberato" if tree.closed?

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
        .to raise_error(ArgumentError, "path [0, #<NcHelpers::Hostile>]: al livello 0 non c'è la voce 0")
      expect(hostile.calls).to be_empty
      empty.close
    end

    # ICH-789: un percorso finto che si dichiara Array e chiude l'albero in +: ora Array === lo rifiuta prima
    # della lettura del puntatore e della chiamata C.
    it "add rifiuta un percorso che si dichiara Array senza chiamarne i metodi (ICH-789)" do
      tree = new_tree
      fake = TreeFakePath.new { tree.close }
      expect(Notcurses::FFI).not_to receive(:nctree_add)
      expect { tree.add(fake, "b") }.to raise_error(TypeError, "path deve essere Array, non TreeFakePath")
      expect(fake.calls).to be_empty
      expect(tree).not_to be_closed
      tree.close
    end

    # ICH-789: un percorso finto che chiude l'albero in last: delete rilegge il puntatore dopo il percorso.
    it "delete rifiuta un percorso che si dichiara Array senza chiamarne i metodi (ICH-789)" do
      tree = new_tree
      fake = TreeFakePath.new { tree.close }
      expect(Notcurses::FFI).not_to receive(:nctree_focused)
      expect { tree.delete(fake) }.to raise_error(TypeError, "path deve essere Array, non TreeFakePath")
      expect(fake.calls).to be_empty
      expect(tree).not_to be_closed
      tree.close
    end

    it "offer_input: frecce, PgUp/PgDn, Home ed End; false per i rilasci e gli altri tasti" do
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

    # ICH-789: offer_input usava input.is_a?(Input) e input.to_ffi dopo idle!: un evento finto o un to_ffi
    # ridefinito chiudeva l'albero. Ora Input === e l'evento si legge prima del puntatore usato dal C.
    it "offer_input rifiuta un evento che si dichiara Input senza chiamarne i metodi (ICH-789)" do
      tree = new_tree
      fake = TreeFakeInput.new { tree.close }
      expect { tree.offer_input(fake) }
        .to raise_error(TypeError, "input deve essere Notcurses::Input, non TreeFakeInput")
      expect(fake.calls).to be_empty
      expect(tree).not_to be_closed
      tree.close
    end

    it "offer_input legge l'evento prima del puntatore e una chiusura in to_ffi dà ClosedError (ICH-789)" do
      tree = new_tree
      event = TreeHookedInput.new(Notcurses::Input.synthesize(0x61).to_ffi, -> { tree.close })
      expect(Notcurses::FFI).not_to receive(:nctree_offer_input)
      expect { tree.offer_input(event) }.to raise_error(Notcurses::ClosedError)
    end
  end

  describe "modifiche" do
    it "add inserisce una voce, anche in fondo, e il fuoco resta sulla stessa voce" do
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

    it "add rifiuta percorsi non validi e un livello troppo indentato" do
      tree = new_tree([{"r" => []}], cols: 5, indent: 2)
      expect { tree.add([], "x") }.to raise_error(ArgumentError, /vuoto/)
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

    it "add in un albero vuoto dà il fuoco alla nuova voce" do
      tree = described_class.new(new_plane, &drawer)
      expect(tree.add([0], "primo").focused).to eq("primo")
      expect(tree.add([0], "prima").focused).to eq("primo")
      expect(walk(tree)).to eq(%w[prima primo])
      tree.close
    end

    it "delete toglie la voce giusta (nctree_del legge spec[-1]) con i discendenti" do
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
      tree.delete([1, 0]) # una voce non ultima a profondità 2: il C sposta i fratelli successivi
      expect(walk(tree)).to eq(%w[a b b1 b2])
      expect(tree.count).to eq(4)
      tree.delete([1, 1])
      expect(walk(tree)).to eq(%w[a b b1])
      tree.close
    end

    it "delete sposta il fuoco sulla voce che prende il posto di quella cancellata" do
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

    it "delete rifiuta il percorso vuoto (double free in 3.0.18) e quelli inesistenti" do
      tree = new_tree
      expect { tree.delete([]) }.to raise_error(ArgumentError, /vuoto/)
      expect { tree.delete([3]) }.to raise_error(ArgumentError)
      expect { tree.delete([0, 0]) }.to raise_error(ArgumentError)
      expect(tree.count).to eq(6)
      tree.close
    end

    it "su un albero vuoto focused, next, prev e offer_input non chiamano il C" do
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
    it "impila le voci di più righe sopra e sotto il fuoco senza sovrapporle" do
      rows = (1..8).to_h { |i| ["v#{i}", (i == 3) ? 1 : 3] }
      tree = described_class.new(new_plane(rows: 20), items: rows.keys, &drawer(rows: rows))
      layouts = []
      [:next, :next, :next, :next, :next, :prev, :prev, :prev].each do |step|
        (step == :next) ? tree.next : tree.prev
        tree.redraw
        layouts << [tree.focused, item_layout(tree.plane)]
      end
      layouts.each do |focused, layout|
        # voci contigue, dentro il piano, e la voce con il fuoco è disegnata
        layout.each_cons(2) { |(y1, r1, _), (y2, _, _)| expect(y1 + r1).to eq(y2) }
        expect(layout.first[0]).to be >= 0
        expect(layout.last[0] + layout.last[1]).to be <= 20
        expect(layout.map(&:last)).to include("#{focused}.0")
      end
      tree.close
    end

    # prima del fix: SIGABRT nel processo figlio con 4 righe (2^32 + 80 celle); con 2 righe un WidgetError che si
    # ripeteva a ogni redraw, perché la voce restava nella colonna nuova (ICH-792)
    it "una voce spostata troppo a sinistra dà ArgumentError, torna nella sua colonna e l'albero si ridisegna" do
      script = <<~RUBY
        require 'notcurses'
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true, drain_input: true) do |nc|
          rows = 1
          moved = nil
          drawn = {}
          draw = lambda do |plane, value, _distance|
            next 0 unless plane

            drawn[value] = plane.x
            plane.move(plane.y, -(2**30)) if value == moved
            rows
          end
          tree = Notcurses::Tree.new(nc.stdplane.create_child(rows: 10, cols: 20), items: {'a' => ['b']}, indent: 3, &draw)
          [2, 4].each do |n|
            rows = n
            moved = 'b'
            begin
              tree.redraw
            rescue ArgumentError => e
              puts e.message
            end
            moved = nil
            drawn.clear
            tree.redraw
            puts "colonne \#{drawn.values.inspect}"
          end
          moved = 'a'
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
        /\A2x1073741844 celle: troppe/, "colonne [0, 3]", /\A4x1073741844 celle: troppe/, "colonne [0, 3]",
        /\Anew 4x1073741844 celle: troppe/
      ]), out
    end

    it "se il C rifiuta il resize di una voce spostata, la voce torna nella sua colonna" do
      moved = false
      columns = []
      tree = described_class.new(new_plane, items: ["a"]) do |plane, _value, _distance|
        next 0 unless plane

        columns << plane.x
        plane.move(plane.y, -5) if moved
        1
      end
      allow(Notcurses::FFI).to receive(:ncplane_resize_simple).and_wrap_original do |original, ptr, rows, cols|
        (cols == 25) ? -1 : original.call(ptr, rows, cols)
      end
      moved = true
      expect { tree.redraw }.to raise_error(Notcurses::WidgetError, /ncplane_resize_simple/)
      moved = false
      columns.clear
      tree.redraw
      expect(columns.uniq).to eq([0])
      tree.close
    end

    context "con voci di altezze diverse (ICH-221)" do
      let(:heights) { {"a" => 1, "b" => 3, "c" => 2, "d" => 1, "e" => 3} }

      def tall_tree(names, rows:, log: [])
        described_class.new(new_plane(rows: rows), items: names, &drawer(log, rows: heights))
      end

      # Esegue i passi con un redraw dopo ognuno: [fuoco, layout] per passo.
      def walk_layouts(tree, steps)
        steps.map do |step|
          tree.public_send(step)
          tree.redraw
          [tree.focused, item_layout(tree.plane)]
        end
      end

      it "la voce con il fuoco sta nella riga data dalle altezze delle voci sopra" do
        tree = tall_tree(%w[a b c], rows: 8)
        fixed = [[0, 1, "a.0"], [1, 3, "b.0"], [4, 2, "c.0"]]
        expect(item_layout(tree.plane)).to eq(fixed)
        steps = %i[next next prev prev next prev next next prev next prev prev]
        expect(walk_layouts(tree, steps)).to eq(%w[b c b a b a b c b c b a].map { |focus| [focus, fixed] })
        tree.close
      end

      it "se le voci non entrano scorre solo quanto serve per mostrare intera la voce con il fuoco" do
        tree = tall_tree(%w[a b c d e], rows: 5)
        start = [[0, 1, "a.0"], [1, 3, "b.0"], [4, 1, "c.0"]]
        bottom = [[0, 1, "c.0"], [1, 1, "d.0"], [2, 3, "e.0"]]
        expect(item_layout(tree.plane)).to eq(start)
        layouts = walk_layouts(tree, %i[next next next next prev prev prev prev])
        expect(layouts).to eq(
          [["b", start],
            ["c", [[0, 3, "b.0"], [3, 2, "c.0"]]], # c era tagliata: l'albero sale di una riga
            ["d", [[0, 2, "b.0"], [2, 2, "c.0"], [4, 1, "d.0"]]], # d era fuori: entra dal fondo
            ["e", bottom],
            ["d", bottom],
            ["c", [[0, 2, "c.0"], [2, 1, "d.0"], [3, 2, "e.0"]]],
            ["b", [[0, 3, "b.0"], [3, 2, "c.0"]]], # b era fuori: entra dall'alto
            ["a", start]]
        )
        layouts.each do |focus, layout|
          y, rows, = layout.find { |_, _, text| text == "#{focus}.0" }
          expect([rows, y + rows <= 5]).to eq([heights[focus], true])
        end
        tree.close
      end

      it "non lascia righe vuote in alto quando la voce che perde il fuoco si accorcia" do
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
        expect(calls).to eq(6) # secondo disegno: il primo lasciava due righe vuote sopra a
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

      it "vale anche dopo più next senza redraw, goto, delete e un resize del piano" do
        tree = tall_tree(%w[a b c d e], rows: 5)
        3.times { tree.next }
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 2, "b.0"], [2, 2, "c.0"], [4, 1, "d.0"]])
        tree.delete([1]) # b: senza il secondo disegno resterebbe una riga vuota sopra a
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 1, "a.0"], [1, 2, "c.0"], [3, 1, "d.0"], [4, 1, "e.0"]])
        tree.goto([3]) # e era tagliata sull'ultima riga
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

      it "dopo delete della voce con il fuoco, la voce che prende il suo posto entra dal fondo se non era disegnata" do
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
        tree.delete([0]) # la prima voce: nessuna voce la precedeva
        tree.redraw
        expect(tree.focused).to eq("b")
        expect(item_layout(tree.plane)).to eq([[0, 1, "b.0"], [1, 1, "c.0"]])
        tree.close
      end

      it "non lascia righe vuote in alto quando una voce si accorcia perché il secondo disegno le dà meno righe" do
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

      it "non lascia righe vuote in fondo se sopra ci sono voci nascoste, dopo add e delete" do
        tree = described_class.new(new_plane(rows: 4), items: %w[a b c], &drawer)
        tree.goto([2])
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 1, "a.0"], [1, 1, "b.0"], [2, 1, "c.0"]]) # tutte visibili: c non scende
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

      it "non lascia righe vuote in fondo se la voce sopra è tagliata, e scende solo quanto serve" do
        tree = described_class.new(new_plane(rows: 5), items: %w[b c d e], &drawer(rows: {"b" => 2, "e" => 2}))
        tree.goto([3])
        tree.redraw
        expect(item_layout(tree.plane)).to eq([[0, 1, "b.0"], [1, 1, "c.0"], [2, 1, "d.0"], [3, 2, "e.0"]]) # b tagliata
        tree.delete([3])
        tree.redraw
        expect(tree.focused).to eq("d")
        # d scende di 2 righe, b torna intera e lascia una riga vuota in alto: l'albero risale di una riga
        expect(item_layout(tree.plane)).to eq([[0, 2, "b.0"], [2, 1, "c.0"], [3, 1, "d.0"]])
        tree.close
      end

      it "dopo un'eccezione del blocco il redraw successivo tiene le righe dell'ultimo disegno riuscito" do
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

    it "passa nil per le voci spinte fuori dallo schermo" do
      log = []
      tree = new_tree((1..6).map { |i| "v#{i}" }, rows: 3, log: log)
      log.clear
      tree.goto([5])
      tree.redraw
      expect(log).to include(["v1", -5, false])
      expect(item_layout(tree.plane).map(&:last)).to eq(%w[v4.0 v5.0 v6.0])
      tree.close
    end

    it "dopo un resize del piano riporta il fuoco dentro il piano" do
      tree = new_tree((1..10).map { |i| "v#{i}" }, rows: 10)
      tree.goto([8])
      tree.redraw
      tree.plane.resize(4, 20)
      expect(tree.redraw).to equal(tree)
      expect(tree.focused).to eq("v9")
      expect(item_layout(tree.plane).last).to eq([3, 1, "v9.0"])
      tree.close
    end

    it "dopo un resize in larghezza i piani delle voci seguono la larghezza dell'albero" do
      f = Notcurses::FFI
      widths = []
      tree = new_tree(["a", {"b" => ["b0"]}]) do |plane, value, _distance|
        next 0 unless plane

        widths << [value, plane.dim_x]
        plane.putstr("#" * plane.dim_x, y: 0, x: 0) # il blocco riempie la riga della voce
        1
      end
      tree.next
      tree.next # fuoco su b0: ogni voce ha un piano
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

    it "un blocco che sposta il piano della voce oltre la larghezza dell'albero non blocca i redraw" do
      tree = new_tree(%w[x y], rows: 4) do |plane, _value, _distance|
        next 0 unless plane

        plane.move(plane.y, 25)
        1
      end
      2.times { expect(tree.redraw).to equal(tree) }
      tree.close
    end

    it "rifiuta un piano diventato troppo stretto per l'indentazione" do
      tree = new_tree
      tree.plane.resize(6, 4)
      expect { tree.redraw }.to raise_error(Notcurses::WidgetError, /indent/)
      tree.plane.resize(6, 20)
      expect(tree.redraw).to equal(tree)
      tree.close
    end

    it "un'eccezione o un ritorno non Integer del blocco escono da redraw e l'albero resta utilizzabile" do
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

    # ICH-780: place_item chiedeva rows.is_a?(Integer) al ritorno del blocco, dopo la lettura del puntatore del
    # piano della voce; un oggetto che mente arrivava a ncplane_resize_simple, e ruby-ffi ne chiama to_int.
    it "rifiuta un ritorno del blocco che si dichiara Integer senza chiamarne i metodi" do
      liar = NcHelpers::Hostile.new(is_a?: true)
      give = nil
      tree = new_tree do |plane, value, _distance|
        next give if give && value == "b"

        plane&.putstr(value, y: 0, x: 0)
        1
      end
      give = liar
      expect { tree.redraw }.to raise_error(TypeError, /righe usate \(Integer\), non NcHelpers::Hostile/)
      expect(liar.calls).to be_empty
      give = nil
      expect(tree.redraw).to equal(tree)
      tree.close
    end

    it "dentro il blocco i metodi dell'albero e la distruzione di piani sollevano WidgetError/PlaneError" do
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

    it "dentro il blocco Tree.new, Tabbed.new e Reel.new sollevano WidgetError" do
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
      expect(errors).to eq(%w[Tree Tabbed Reel].map { |w| "#{w}.new non è permesso dentro un callback chiamato da notcurses" })
      targets.each do |target|
        expect(target).not_to be_closed
        expect(target).not_to be_widget_plane
      end
      tree.close
      targets.each(&:close)
    end
  end

  # ICH-789: initialize, redraw e add leggevano dim_x/dim_y con plane.dim_x e @plane.dim_x: un to_ptr ridefinito
  # sul piano ricevuto girava (e poteva restituire al C un puntatore liberato). Ora la misura è FFI diretta.
  describe "piano con to_ptr ridefinito (ICH-789)" do
    it "new legge dim_x con la FFI diretta, senza to_ptr" do
      plane = watch_to_ptr(new_plane)
      tree = described_class.new(plane, items: items, indent: 2, &drawer)
      expect(to_ptr_calls(plane)).to be_empty
      tree.close
      expect { described_class.new(plane, items: items) { 1 } }.to raise_error(Notcurses::ClosedError)
    end

    it "redraw legge dim_x e dim_y con la FFI diretta, senza to_ptr" do
      plane = new_plane
      tree = described_class.new(plane, items: items, indent: 2, &drawer)
      watch_to_ptr(plane)
      expect(tree.redraw).to equal(tree)
      expect(to_ptr_calls(plane)).to be_empty
      tree.close
    end

    it "add legge dim_x con la FFI diretta, senza to_ptr" do
      plane = new_plane
      tree = described_class.new(plane, items: items, indent: 2, &drawer)
      watch_to_ptr(plane)
      expect(tree.add([0], "z")).to equal(tree)
      expect(to_ptr_calls(plane)).to be_empty
      tree.close
    end
  end

  describe "ciclo di vita" do
    it "close distrugge albero e piano, è idempotente, e poi i metodi sollevano ClosedError" do
      tree = new_tree
      plane = tree.plane
      expect(tree.close).to be_nil
      expect(tree.close).to be_nil
      expect(tree.destroy).to be_nil
      expect(tree).to be_closed
      expect(plane).to be_closed
      expect(tree.inspect).to include("chiuso")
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

    it "il piano appartiene all'albero: Plane#close non fa nulla e un antenato non si distrugge" do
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

RSpec.describe Notcurses::Tree, "con il contesto" do
  include TreeSpecHelpers

  it "Context#close chiude un albero aperto prima di notcurses_stop" do
    tree = nil
    NcHelpers.open_context do |ctx|
      tree = described_class.new(ctx.stdplane.create_child(rows: 4, cols: 10), items: %w[a b], &drawer)
    end
    expect(tree).to be_closed
    expect { tree.focused }.to raise_error(Notcurses::ClosedError)
  end

  it "Context#drop_planes chiude un albero aperto" do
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
