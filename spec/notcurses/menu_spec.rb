# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# Evento finto che si dichiara Notcurses::Input e chiude il menu quando risponde (ICH-789).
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

# Evento vero, sottoclasse di Input, che esegue un hook in id (ICH-789).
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
  # File (0) | Edit (1, voce dopo un separatore) | divisore (2) | Help (3, a destra)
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

  # Colore di primo piano (0xRRGGBB) della cella.
  def fg_at(plane, y, x)
    channels = ::FFI::MemoryPointer.new(:uint64)
    Notcurses::Util.free(Notcurses::FFI.ncplane_at_yx(plane.to_ptr, y, x, nil, channels))
    Notcurses::Channels.new(value: channels.read_uint64).fg_rgb24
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

  describe "con un contesto aperto" do
    include_context "con un contesto notcurses"

    let(:std) { nc.stdplane }

    def new_menu(**opts, &block) = described_class.open(nc.stdplane, sections: sections, **opts, &block)

    it "new crea un piano figlio di parent, largo quanto parent, e disegna la barra" do
      before = nc.stats.planes
      new_menu do |menu|
        plane = menu.plane
        expect(plane).not_to equal(std)
        expect(plane.parent).to eq(std)
        expect(plane.dims).to eq([6, std.dim_x]) # 3 + la sezione più lunga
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

    it "bottom: true mette la barra in fondo a parent" do
      parent = std.create_child(rows: 10, cols: 30)
      described_class.open(parent, sections: sections, bottom: true) do |menu|
        expect(menu.plane.yx).to eq([4, 0])
        expect(row_text(menu.plane, 5)).to include("File")
      end
      parent.close
    end

    it "il piano del menu segue la larghezza di parent" do
      parent = std.create_child(rows: 8, cols: 30)
      described_class.open(parent, sections: sections) do |menu|
        parent.resize(8, 50)
        expect(menu.plane.dim_x).to eq(50)
        expect(row_text(menu.plane, 0).rstrip).to end_with("Help")
      end
      parent.close
    end

    it "unroll, rollup e selected" do
      new_menu do |menu|
        expect(menu.selected).to be_nil
        expect(menu.unroll(0)).to be true
        item = menu.selected
        expect([item.section, item.desc, item.shortcut]).to eq(["File", "New", nil])
        expect(row_text(menu.plane, 2)).to include("New")
        expect(menu.unroll(1)).to be true
        expect(menu.selected.desc).to eq("Cut")
        expect(menu.unroll(2)).to be false # il divisore
        expect(menu.selected.desc).to eq("Cut") # nessun cambiamento
        expect(menu.rollup).to equal(menu)
        expect(menu.selected).to be_nil
        expect(menu.rollup.selected).to be_nil
        expect { menu.unroll(4) }.to raise_error(ArgumentError)
        expect { menu.unroll(-1) }.to raise_error(ArgumentError)
        expect { menu.unroll("File") }.to raise_error(TypeError)
      end
    end

    it "next_item e prev_item saltano i separatori, in modo circolare" do
      new_menu do |menu|
        # senza sezioni aperte srotola la prima e si sposta dalla sua voce selezionata
        expect(menu.next_item.desc).to eq("Quit")
        expect(menu.next_item.desc).to eq("New")
        expect(menu.prev_item.desc).to eq("Quit")
        expect(menu.selected.shortcut).to eq(ev("Q".ord, modifiers: [:ctrl]))
      end
    end

    it "next_section e prev_section scorrono le sezioni, saltando il divisore" do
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

    it "Item è un value object congelato con la scorciatoia normalizzata" do
      new_menu do |menu|
        menu.unroll(0)
        quit_item = menu.next_item
        expect(quit_item).to be_frozen
        expect(quit_item.shortcut.id).to eq("Q".ord) # Ctrl+q arriva come 'Q' con Ctrl
        expect(quit_item.shortcut.ctrl?).to be true
        expect(quit_item.shortcut).to eq(ev("Q".ord, modifiers: [:ctrl]))
        expect(quit_item.inspect).to include("File", "Quit")
        expect(menu.selected).to equal(quit_item)
      end
    end

    it "set_item_enabled e item_enabled?: la voce disabilitata è saltata e una sezione vuota non si apre" do
      new_menu do |menu|
        expect(menu.item_enabled?("Edit", "Cut")).to be true
        expect(menu.set_item_enabled("Edit", "Cut", false)).to equal(menu)
        expect(menu.item_enabled?("Edit", "Cut")).to be false
        expect(menu.unroll(1)).to be true
        expect(menu.selected.desc).to eq("Copy")
        expect(menu.next_item.desc).to eq("Copy")
        expect(menu.set_item_enabled("Edit", "Cut", false)).to equal(menu) # stato invariato: nessuna chiamata
        menu.set_item_enabled("Edit", "Copy", false)
        expect(menu.selected).to be_nil # la sezione aperta senza voci viene chiusa
        expect(fg_at(menu.plane, 0, 8)).to eq(0xdddddd) # intestazione grigia
        expect(menu.unroll(1)).to be false
        menu.set_item_enabled("Edit", "Copy", true)
        expect(fg_at(menu.plane, 0, 8)).not_to eq(0xdddddd)
        expect(menu.unroll(1)).to be true
        expect(menu.selected.desc).to eq("Copy")
        menu.set_item_enabled("Edit", "Cut", true)
        expect(menu.prev_item.desc).to eq("Cut")
      end
    end

    it "selected non restituisce una voce selezionata e poi disabilitata" do
      new_menu do |menu|
        menu.unroll(0)
        expect(menu.selected.desc).to eq("New")
        menu.set_item_enabled("File", "New", false)
        expect(menu.selected).to be_nil
        expect(menu.next_item.desc).to eq("Quit")
      end
    end

    it "set_item_enabled rifiuta i casi che mandano in segfault il C" do
      new_menu do |menu|
        expect { menu.set_item_enabled("Help", "About", false) }.to raise_error(Notcurses::WidgetError, /divisore/)
        expect { menu.set_item_enabled("File", "Quit", false) }.to raise_error(Notcurses::WidgetError, /separatore/)
        expect { menu.set_item_enabled("Nessuna", "New", false) }.to raise_error(ArgumentError, /sezione/)
        expect { menu.set_item_enabled("File", "Open", false) }.to raise_error(ArgumentError, /voce/)
        expect { menu.set_item_enabled("File", "New", "no") }.to raise_error(TypeError)
        expect { menu.item_enabled?(:File, "New") }.to raise_error(TypeError)
        expect(menu.item_enabled?("Help", "About")).to be true
      end
    end

    it "senza sezioni apribili next_section, prev_section e next_item non chiamano il C (ciclo infinito)" do
      described_class.open(std, sections: [{name: "Solo", items: %w[a]}]) do |menu|
        menu.set_item_enabled("Solo", "a", false)
        expect([menu.next_section, menu.prev_section]).to eq([false, false])
        expect([menu.next_item, menu.prev_item]).to eq([nil, nil])
        expect(menu.unroll(0)).to be false
      end
    end

    it "con il divisore in testa next_item e prev_item non leggono sections[-1]" do
      described_class.open(std, sections: [:right, {name: "Solo", items: %w[a b]}]) do |menu|
        expect(menu.next_item.desc).to eq("b")
        menu.rollup
        expect(menu.prev_item.desc).to eq("a") # la sezione ricorda la voce selezionata
      end
    end

    it "offer_input: scorciatoie delle sezioni, frecce, Esc" do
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
        expect(menu.offer_input(ev(key::ESC))).to be false # nulla aperto
        expect(menu.offer_input(ev(key::F01))).to be true # scorciatoia di Help
        expect(menu.selected.desc).to eq("About")
      end
    end

    it "offer_input non consuma rilasci, eventi vuoti, scorciatoie di voci e scorciatoie con y o x diversi da 0" do
      described_class.open(std, sections: [{name: "Senza", items: %w[a]}, {name: "Con", shortcut: alt_f, items: %w[b]}]) do |menu|
        expect(menu.offer_input(ev(0))).to be false # il C aprirebbe la sezione senza scorciatoia
        expect(menu.selected).to be_nil
        expect(menu.offer_input(ev(0xffff_ffff))).to be false
        expect(menu.offer_input(ev("f".ord, modifiers: [:alt], evtype: :release))).to be false
        expect(menu.offer_input(ev("f".ord, modifiers: [:alt], y: 3))).to be false
        expect(menu.offer_input(ev(key::DOWN))).to be false # nulla aperto
        expect(menu.offer_input(ev("f".ord, modifiers: [:alt], evtype: :unknown))).to be true
      end
      new_menu do |menu|
        menu.unroll(0)
        expect(menu.offer_input(quit)).to be false # le scorciatoie delle voci sono dell'applicazione
        expect { menu.offer_input(:quit) }.to raise_error(TypeError)
      end
    end

    it "offer_input e mouse_selected con il mouse: intestazione e voci" do
      new_menu do |menu|
        expect(menu.offer_input(click(0, 3))).to be true # su "File"
        expect(menu.selected.desc).to eq("New")
        # voci dalla riga 2 (riga 1: bordo), colonne dopo il bordo sinistro
        expect(menu.mouse_selected(click(4, 4)).desc).to eq("Quit")
        expect(menu.selected.desc).to eq("New") # mouse_selected non cambia la selezione
        expect(menu.mouse_selected(click(3, 4))).to be_nil # separatore
        expect(menu.mouse_selected(ev(key::BUTTON1, evtype: :press, y: 4, x: 4))).to be_nil
        expect(menu.mouse_selected(ev(0))).to be_nil
        expect(menu.offer_input(click(4, 4))).to be true # il C restituisce false
        expect(menu.selected.desc).to eq("Quit")
        expect(menu.offer_input(click(0, 9))).to be true # su "Edit"
        expect(menu.selected.section).to eq("Edit")
        expect(menu.offer_input(click(0, 9))).to be true # di nuovo: chiude
        expect(menu.selected).to be_nil
        expect(menu.offer_input(click(20, 20))).to be false # fuori dal menu
        expect { menu.mouse_selected(nil) }.to raise_error(TypeError)
      end
    end

    context "clic sulle voci della sezione aperta (ICH-219)" do
      let(:right_long) do
        [{name: "File", items: ["New", nil, "Quit"]}, :right, {name: "Aiuto in linea", items: ["Info", nil, "Sito"]}]
      end

      # Clic in coordinate del piano del menu.
      def tap(menu, y, x) = click(menu.plane.abs_y + y, menu.plane.abs_x + x)

      # Colonne della riga y fra i due bordi verticali del riquadro disegnato.
      def drawn(menu, y)
        ptr = menu.plane.to_ptr
        bars = (0...menu.plane.dim_x).select do |x|
          Notcurses::Util.take_string(Notcurses::FFI.ncplane_at_yx(ptr, y, x, nil, nil)) == "│"
        end
        expect(bars.size).to eq(2)
        ((bars[0] + 1)...bars[1]).to_a
      end

      # Colonne della riga y in cui mouse_selected trova una voce.
      def found(menu, y) = (0...menu.plane.dim_x).select { |x| menu.mouse_selected(tap(menu, y, x)) }

      # Riga della voce index di una sezione aperta con count voci.
      def item_row(menu, index, count, bottom) = bottom ? menu.plane.dim_y - count - 2 + index : 2 + index

      # In ogni cella fuori dalla barra offer_input seleziona la voce che mouse_selected trova lì, o non cambia nulla.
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

      it "un clic su un separatore non toglie la selezione" do
        # il C leggeva un flag non inizializzato (menu.c:172-175, 722): il difetto dipendeva dalla memoria
        20.times do
          new_menu do |menu|
            menu.unroll(0)
            expect(menu.offer_input(click(3, 4))).to be false
            expect(menu.selected.desc).to eq("New")
          end
        end
      end

      it "un clic su un separatore, su una voce disabilitata o fuori dalle voci non arriva al C" do
        new_menu do |menu|
          menu.set_item_enabled("Edit", "Copy", false)
          menu.unroll(0)
          expect(Notcurses::FFI).not_to receive(:ncmenu_offer_input)
          expect(menu.offer_input(click(3, 4))).to be false # separatore
          expect(menu.selected.desc).to eq("New")
          menu.unroll(1)
          expect(menu.offer_input(click(3, 10))).to be false # "Copy", disabilitata
          expect(menu.offer_input(click(4, 10))).to be false # bordo inferiore
          expect(menu.offer_input(click(2, 20))).to be false # a destra del riquadro
          expect(menu.selected.desc).to eq("Cut")
          menu.rollup
          expect(menu.offer_input(click(2, 10))).to be false # nessuna sezione aperta
        end
      end

      it "una sezione aperta senza voce selezionata non riceve clic" do
        described_class.open(std, sections: [{name: "S", items: ["a", nil]}]) do |menu|
          menu.set_item_enabled("S", "a", false)
          expect(menu.unroll(0)).to be true # il C conta il separatore fra le voci abilitate (menu.c:178)
          expect(menu.selected).to be_nil
          expect(Notcurses::FFI).not_to receive(:ncmenu_offer_input)
          [2, 3].each do |y|
            expect(menu.mouse_selected(click(y, 3))).to be_nil
            expect(menu.offer_input(click(y, 3))).to be false
          end
        end
      end

      [false, true].each do |bottom|
        it "trova le voci di una sezione a destra con il nome più lungo delle voci#{" (barra in basso)" if bottom}" do
          described_class.open(std, sections: right_long, bottom: bottom) do |menu|
            menu.unroll(2)
            info, sep, sito = Array.new(3) { |i| item_row(menu, i, 3, bottom) }
            cols = drawn(menu, info)
            expect(cols.size).to eq(4)
            expect(found(menu, info)).to eq(cols)
            expect(found(menu, sito)).to eq(cols)
            expect(found(menu, sep)).to eq([])
            expect(menu.mouse_selected(tap(menu, sito, cols.first)).desc).to eq("Sito")
            expect(menu.selected.desc).to eq("Info") # mouse_selected non cambia la selezione
            # il C cercava le voci 10 colonne più a destra: larghezza del nome meno larghezza delle voci
            expect(menu.offer_input(tap(menu, sito, cols.last + 10))).to be false
            expect(menu.selected.desc).to eq("Info")
            expect(menu.offer_input(tap(menu, sito, cols.last))).to be true
            expect(menu.selected.desc).to eq("Sito")
            expect_coherent_clicks(menu, bottom)
          end
        end
      end

      it "trova le voci di una sezione a sinistra che notcurses sposta perché non entra" do
        parent = std.create_child(rows: 8, cols: 58)
        sections = [{name: "File", items: ["New"]}, {name: "Larga", items: ["x" * 49, "B"]}]
        described_class.open(parent, sections: sections) do |menu|
          expect(menu.plane.dim_x).to eq(59)
          menu.unroll(1)
          cols = drawn(menu, 2)
          expect(cols).to eq((7..55).to_a) # il nome parte dalla colonna 8, il riquadro dalla 6
          expect(found(menu, 2)).to eq(cols)
          expect(found(menu, 3)).to eq(cols)
          expect_coherent_clicks(menu, false)
        end
        parent.close
      end

      [false, true].each do |bottom|
        it "seleziona una voce che il C cerca fuori dal piano, dopo un resize#{" (barra in basso)" if bottom}" do
          parent = std.create_child(rows: 8, cols: 20)
          sections = [{name: "File", items: ["N"]}, {name: "B", items: %w[X Y]}]
          described_class.open(parent, sections: sections, bottom: bottom) do |menu|
            menu.unroll(1)
            parent.resize(8, 9)
            y = item_row(menu, 1, 2, bottom)
            expect(drawn(menu, y)).to eq([5]) # il C cerca la voce nella colonna 9 (menu.c:662), il piano ne ha 9
            expect(menu.mouse_selected(tap(menu, y, 5)).desc).to eq("Y")
            expect(menu.offer_input(tap(menu, y, 5))).to be true
            expect(menu.selected.desc).to eq("Y")
            expect_coherent_clicks(menu, bottom)
          end
          parent.close
        end
      end

      it "non trova voci se il riquadro non entra nel piano e notcurses non lo disegna" do
        wide = {items: %w[AAAAAAA BBBBBBB]}
        [[wide.merge(name: "F")], [{name: "F", items: ["a"]}, :right, wide.merge(name: "Z")]].each do |sections|
          parent = std.create_child(rows: 8, cols: 20)
          described_class.open(parent, sections: sections) do |menu|
            menu.unroll(sections.size - 1)
            # il piano del menu si stringe, poi ncmenu_unroll fallisce prima del riquadro (menu.c:365, 374, 473-482)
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

      it "misura come il C le voci con una scorciatoia" do
        items = [{desc: "Quit", shortcut: quit}, nil, {desc: "Apri", shortcut: ev("a".ord, modifiers: %i[alt ctrl])},
          {desc: "é", shortcut: ev("é".ord)}]
        rows = [2, 4, 5]
        [[{name: "File", items: items}], [{name: "F", items: ["a"]}, :right, {name: "Z", items: items}]].each do |sections|
          described_class.open(std, sections: sections) do |menu|
            menu.unroll(sections.size - 1)
            cols = drawn(menu, 2)
            expect(cols.size).to eq(16) # "Apri", due spazi, "Alt+Ctrl+A"
            rows.each { |y| expect(found(menu, y)).to eq(cols) }
            expect(found(menu, 3)).to eq([])
            expect_coherent_clicks(menu, false)
          end
        end
      end
    end

    it "valida le sezioni prima della chiamata C" do
      item_sc = ->(id) { [{name: "S", items: [{desc: "a", shortcut: ev(id)}]}] }
      expect { described_class.new(:std, sections: sections) }.to raise_error(TypeError)
      expect { described_class.new(std) }.to raise_error(ArgumentError)
      expect { described_class.new(std, sections: []) }.to raise_error(ArgumentError)
      expect { described_class.new(std, sections: "File") }.to raise_error(TypeError)
      expect { described_class.new(std, sections: [:right]) }.to raise_error(ArgumentError, /unica/)
      expect { described_class.new(std, sections: [:right, :right, {name: "a", items: ["x"]}]) }
        .to raise_error(ArgumentError, /divisore/)
      expect { described_class.new(std, sections: [:left]) }.to raise_error(TypeError)
      expect { described_class.new(std, sections: [{items: ["x"]}]) }.to raise_error(TypeError)
      expect { described_class.new(std, sections: [{name: "a", items: ["x"], colore: 1}]) }
        .to raise_error(ArgumentError, /chiavi/)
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
      # scorciatoie delle voci da U+0800: buffer overflow (U+10000 e i Key: abort del processo)
      [0x800, 0xffff, 0x10000, 0x1f600, Notcurses::Key::UP, Notcurses::Key::F01, 0x1b, 0x85, 0].each do |id|
        expect { described_class.new(std, sections: item_sc.call(id)) }.to raise_error(ArgumentError)
      end
      expect { described_class.new(std, sections: [{name: "a", shortcut: ev(0), items: ["x"]}]) }
        .to raise_error(ArgumentError)
      expect { described_class.new(std, sections: sections, bottom: 1) }.to raise_error(TypeError)
      expect { described_class.new(std, sections: sections, header_channels: "grigio") }.to raise_error(TypeError)
      expect(nc.stats.planes).to eq(1)
    end

    # ICH-789: parent.is_a?(Plane) mentibile accettava un oggetto che poi arrivava a to_ptr (A-FFI). Plane === lo
    # rifiuta senza chiamarne metodi.
    it "new rifiuta un parent che si dichiara Plane senza chiamarne i metodi (ICH-789)" do
      hostile = NcHelpers::Hostile.new(is_a?: true)
      expect { described_class.new(hostile, sections: [{name: "File", items: ["Apri"]}]) }
        .to raise_error(TypeError, "parent deve essere Notcurses::Plane, non NcHelpers::Hostile")
      expect(hostile.calls).to be_empty
    end

    # ICH-789: una scorciatoia finta (is_a? che mente) veniva accettata da shortcut! e il suo id chiudeva parent;
    # il puntatore letto prima di mirror_sections arrivava al C liberato. Ora Input === e il puntatore si rilegge
    # dopo le sezioni.
    it "new rifiuta una scorciatoia che si dichiara Input senza chiamarne i metodi (ICH-789)" do
      parent = std.create_child(rows: 5, cols: 30)
      fake = MenuFakeInput.new(0x66) { parent.close }
      expect(Notcurses::FFI).not_to receive(:ncmenu_create)
      expect { described_class.new(parent, sections: [{name: "File", shortcut: fake, items: ["Apri"]}]) }
        .to raise_error(TypeError, "sections[0][:shortcut] deve essere Notcurses::Input o nil, non MenuFakeInput")
      expect(fake.calls).to be_empty
      expect(parent).not_to be_closed
      parent.close
    end

    # ICH-789: un Input vero con id ridefinito che chiude parent dentro mirror_sections: il puntatore del parent si
    # rilegge dopo le sezioni, quindi la creazione dà ClosedError invece di passare al C il puntatore liberato.
    it "new legge il puntatore di parent dopo le sezioni: una chiusura in shortcut dà ClosedError (ICH-789)" do
      parent = std.create_child(rows: 5, cols: 30)
      hooked = MenuHookedInput.new(Notcurses::Input.synthesize("f".ord).to_ffi, -> { parent.close })
      expect(Notcurses::FFI).not_to receive(:ncmenu_create)
      expect { described_class.new(parent, sections: [{name: "File", shortcut: hooked, items: ["Apri"]}]) }
        .to raise_error(Notcurses::ClosedError)
    end

    # ICH-789: sections, sezioni e voci Hash/Array dell'utente (sottoclassi con metodi ridefiniti) si copiano col core.
    it "copia sections, sezioni e items Hash/Array dell'utente senza chiamarne i metodi (ICH-789)" do
      hash_class = Class.new(Hash) do
        def keys = raise("keys dell'utente")
      end
      array_class = Class.new(Array) do
        def each_with_index = raise("each_with_index dell'utente")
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

    # ICH-789: mouse_selected usava input.is_a?(Input) e il codice dell'evento dopo to_ptr. Input === rifiuta un
    # evento finto senza chiamarne metodi; l'evento vero si legge prima di rileggere il puntatore.
    it "mouse_selected rifiuta un evento che si dichiara Input senza chiamarne i metodi (ICH-789)" do
      new_menu do |menu|
        fake = MenuFakeInput.new(0x71) { menu.close }
        expect { menu.mouse_selected(fake) }
          .to raise_error(TypeError, "input deve essere Notcurses::Input, non MenuFakeInput")
        expect(fake.calls).to be_empty
        expect(menu).not_to be_closed
      end
    end

    # ICH-789: offer_input legge l'evento prima di rileggere il puntatore: chiudere il menu in id dà ClosedError.
    it "offer_input legge l'evento prima del puntatore e una chiusura in id dà ClosedError (ICH-789)" do
      new_menu do |menu|
        event = MenuHookedInput.new(Notcurses::Input.synthesize(0x71).to_ffi, -> { menu.close })
        expect(Notcurses::FFI).not_to receive(:ncmenu_offer_input)
        expect { menu.offer_input(event) }.to raise_error(Notcurses::ClosedError)
      end
    end

    it "offer_input rifiuta un evento che si dichiara Input senza chiamarne i metodi (ICH-789)" do
      new_menu do |menu|
        fake = MenuFakeInput.new(0x71) { menu.close }
        expect(Notcurses::FFI).not_to receive(:ncmenu_offer_input)
        expect { menu.offer_input(fake) }
          .to raise_error(TypeError, "input deve essere Notcurses::Input, non MenuFakeInput")
        expect(fake.calls).to be_empty
        expect(menu).not_to be_closed
      end
    end

    # ICH-789: i messaggi di set_item_enabled e locate! chiamavano inspect degli argomenti (String dell'utente):
    # ora Util.shown mostra i byte originali con String#inspect del core.
    it "set_item_enabled e locate! mostrano i byte originali senza chiamare inspect dell'argomento (ICH-789)" do
      new_menu do |menu|
        sec = NcHelpers::RecordingString.new("Assente")
        item = NcHelpers::RecordingString.new("Assente")
        expect { menu.set_item_enabled(sec, "New", false) }
          .to raise_error(ArgumentError, 'sezione "Assente" inesistente')
        expect { menu.set_item_enabled("File", item, false) }
          .to raise_error(ArgumentError, 'voce "Assente" inesistente nella sezione "File"')
        help = NcHelpers::RecordingString.new("Help")
        expect { menu.set_item_enabled(help, "About", false) }
          .to raise_error(Notcurses::WidgetError, /la sezione "Help" viene dopo il divisore/)
        quit = NcHelpers::RecordingString.new("Quit")
        expect { menu.set_item_enabled("File", quit, false) }
          .to raise_error(Notcurses::WidgetError, /la voce "Quit" viene dopo un separatore/)
        expect([sec.calls, item.calls, help.calls, quit.calls]).to eq([[], [], [], []])
      end
    end

    it "accetta scorciatoie di voci fino a U+07FF e colori come Channels" do
      grey = Notcurses::Channels.new.with_fg_rgb24(0x808080)
      secs = [{name: "S", items: [{desc: "é", shortcut: ev("é".ord, modifiers: [:alt])},
        {desc: "ߛ", shortcut: ev(0x7ff)}]}]
      described_class.open(std, sections: secs, header_channels: grey, section_channels: grey.value) do |menu|
        menu.unroll(0)
        expect(menu.selected.shortcut.alt?).to be true
        expect(row_text(menu.plane, 2)).to include("Alt+é")
      end
    end

    # ICH-640: se write_header fallisce dentro ncmenu_create, il C libera due volte sezioni e menu
    # (menu.c:428-436, 825-833) e il processo termina: ogni caso gira in un processo figlio (regola 11)
    describe "sezioni con cui ncmenu_create termina il processo" do
      {
        "più sezioni dopo :right" => '[sec.("File"), :right, sec.("Uno"), sec.("Due")]',
        "un nome con un carattere di larghezza zero" => '[sec.("File"), :right, sec.("A" + (zwsp * 5))]',
        # larghi zero per wcwidth e per notcurses, ma fuori dalle categorie Unicode che Ruby dà ai caratteri
        # di larghezza zero: U+3164 è una lettera (Lo), U+0897 è un segno (Mn) solo da Unicode 16 (Ruby 4.0)
        "un nome con il riempitivo hangul U+3164" => '[sec.("File"), :right, sec.("A" + ("\u{3164}" * 3))]',
        "un nome con un segno che Ruby 3.4 non conosce" => '[sec.("File"), :right, sec.(("\u{AD}\u{897}" * 3) + "Z")]',
        # per Ruby la sillaba U+AC00 U+11A8 è un grapheme solo, largo 2; notcurses parte da U+115F, unisce
        # U+0E33 e U+AC00 e stacca il jamo finale U+11A8 in una cella larga zero (egcpool.h:123): lo trova
        # solo la misura sul nome intero, non quella per grapheme di Ruby
        "un nome che notcurses divide diversamente da Ruby" =>
          '[sec.("File"), :right, sec.("\u{115F}\u{E33}\u{AC00}\u{11A8}" * 3)]',
        "una scorciatoia su un nome con un'emoji ZWJ" => '[sec.("File"), :right, sec.(family + "X", alt_x)]',
        "nomi più grandi dell'egcpool" => "[sec.(big * 3)]"
      }.each do |title, sections_source|
        it "#{title}: ArgumentError, e parent resta utilizzabile" do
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
                puts "creato"
              rescue ArgumentError
                puts "rifiutato"
              end
              std.putstr("ok", y: 2, x: 0)
              Notcurses::Menu.open(std, sections: [sec.("File"), :right, sec.("Aiuto")]) do |menu|
                puts "valido #{menu.unroll(2)}"
              end
              puts "piani #{nc.stats.planes}"
            end
            puts "fine"
          RUBY
          out, status, timed_out = NcHelpers.run_child(script, timeout: 60, env: {"TERM" => "xterm-256color"})
          expect(timed_out).to be(false), out
          expect(status.exitstatus).to eq(0), out
          expect(out).to include("rifiutato", "valido true", "piani 1", "fine")
        end
      end
    end

    describe "regole delle sezioni per la barra (ICH-640)" do
      let(:family) { "\u{1F468}\u{200d}\u{1F469}\u{200d}\u{1F467}\u{200d}\u{1F466}" }
      let(:alt_x) { ev("X".ord, modifiers: [:alt]) }

      def sec(name, shortcut = nil) = {name: name, items: ["Voce"], shortcut: shortcut}

      # La riga della barra: contents non ripete un glifo largo per ogni sua cella, row_text sì.
      def bar(menu) = menu.plane.contents(y: 0, x: 0, rows: 1)

      it "rifiuta più sezioni dopo :right, anche quelle che il C scriverebbe" do
        [%w[Uno Due], %w[Aiuto Z], %w[Aiuto Z Y]].each do |names|
          expect { described_class.new(std, sections: [sec("File"), :right] + names.map { |n| sec(n) }) }
            .to raise_error(ArgumentError, /una sola sezione dopo il divisore :right, non #{names.size}/)
        end
        expect { described_class.new(std, sections: [:right, sec("Uno"), sec("Due")]) }
          .to raise_error(ArgumentError, /una sola sezione/)
        expect(nc.stats.planes).to eq(1)
      end

      it "rifiuta nel nome i caratteri che Plane#putstr rifiuta, a sinistra e a destra" do
        ["A\u{200b}", "\u{200b}A", "A\u{1F1EE}", "A\u{3164}", "A\u{FFA0}B", "A\u{FE0F}\u{897}"].each do |name|
          [[sec(name)], [sec("File"), :right, sec(name)]].each do |sections|
            expect { described_class.new(std, sections: sections) }
              .to raise_error(ArgumentError, /sections\[\d\]\[:name\].*(larghezza zero|indicatore regionale)/)
          end
        end
        expect(nc.stats.planes).to eq(1)
      end

      it "rifiuta una scorciatoia di sezione che il C sottolineerebbe in un'altra cella, e la accetta senza" do
        # la X dopo l'emoji con ZWJ (per notcurses un solo grapheme con la X: 2 colonne, 9 per codepoint) e
        # dopo una consonante devanagari con un segno vocalico (3 colonne, 4 per codepoint)
        ["#{family}X", "\u{930}\u{93E} X"].each do |name|
          [[sec(name, alt_x)], [sec("File"), :right, sec(name, alt_x)]].each do |sections|
            expect { described_class.new(std, sections: sections) }
              .to raise_error(ArgumentError, /scorciatoia.*shortcut: nil/)
          end
          # il consiglio del messaggio (regola 22): senza la scorciatoia il menu si crea e la sezione si apre
          described_class.open(std, sections: [sec("File"), :right, sec(name)]) do |menu|
            expect(bar(menu)).to end_with("#{name}  ")
            expect(menu.unroll(2)).to be true
          end
        end
        expect(nc.stats.planes).to eq(1)
      end

      it "accetta una scorciatoia su un nome con un accento combinante, un glifo largo o una bandiera" do
        ["Cafe\u{301} X", "\u{6F22}\u{5B57}X", "\u{1F1EE}\u{1F1F9} X"].each do |name|
          described_class.open(std, sections: [sec("File"), :right, sec(name, alt_x)]) do |menu|
            expect(bar(menu)).to end_with("#{name}  ")
            expect(menu.offer_input(alt_x)).to be true
            expect(menu.selected.section).to eq(name)
          end
        end
      end

      # ICH-683: U+0600 è un Prepend: notcurses scrive il nome intero come un solo pezzo largo 1, anche se per Ruby
      # i grapheme sono "\u0600\u0915\u093F" e "\uFFA0" (largo zero per wcwidth). La misura sul nome intero lo accetta.
      it "accetta un nome con U+0600 che notcurses scrive in un solo pezzo largo 1 (ICH-683)" do
        name = "\u{600}\u{915}\u{93F}\u{FFA0}"
        described_class.open(std, sections: [sec("File"), :right, sec(name)]) do |menu|
          expect(bar(menu)).to end_with("#{name}  ")
          expect(menu.unroll(2)).to be true
          expect(menu.selected.section).to eq(name)
        end
        expect(nc.stats.planes).to eq(1)
      end

      it "limita i nomi delle sezioni a SECTION_NAMES_MAX_BYTES byte in tutto" do
        max = described_class::SECTION_NAMES_MAX_BYTES
        expect(max).to eq(1 << 20)
        long = "a#{"\u{301}" * ((max - 4) / 2)}" # un grapheme di max - 3 byte
        alt_a = ev("a".ord, modifiers: [:alt])
        expect { described_class.new(std, sections: [sec(long, alt_a), sec("abcd")]) }
          .to raise_error(ArgumentError, /più di #{max} byte.*sections\[1\]\[:name\] porta il totale a #{max + 1}/)
        expect(nc.stats.planes).to eq(1)
        # al limite, con la scorciatoia che fa copiare nel pool il grapheme lungo (menu.c:337-346)
        described_class.open(std, sections: [sec(long, alt_a), :right, sec("abc")]) do |menu|
          expect(menu.unroll(0)).to be true
          expect(menu.unroll(2)).to be true
        end
      end

      it "con bottom: true una sezione a destra si crea e si apre" do
        parent = std.create_child(rows: 6, cols: 12)
        described_class.open(parent, sections: [sec("F"), :right, sec("Aiuto")], bottom: true) do |menu|
          expect(row_text(menu.plane, menu.plane.dim_y - 1)).to eq("  F  Aiuto  ")
          expect(menu.unroll(2)).to be true
        end
      ensure
        parent&.close
      end

      # ICH-684: ncmenu_create cerca la lettera della scorciatoia per codepoint (menu.c:43-61) e write_header
      # sottolinea la cella a quella colonna (menu.c:337-345). Menu.new rifiuta solo se la cella è sbagliata.
      describe "scorciatoia di sezione e cella sottolineata (ICH-684)" do
        let(:alt_q) { ev("q".ord, modifiers: [:alt]) }
        let(:ra) { "\u{930}\u{93E}" } # consonante devanagari con un segno vocalico: 2 codepoint, 1 colonna

        # Colonne sottolineate della barra, con lo stile letto dal C anche nella metà destra di un glifo largo.
        def underlined(menu)
          plane = menu.plane
          styles = ::FFI::MemoryPointer.new(:uint16)
          (0...plane.dim_x).select do |x|
            Notcurses::Util.free(Notcurses::FFI.ncplane_at_yx(plane.to_ptr, 0, x, styles, nil))
            styles.read_uint16.anybits?(Notcurses::FFI::NCSTYLE_UNDERLINE)
          end
        end

        # La scorciatoia apre la sezione: offer_input restituisce true anche se ncmenu_unroll fallisce (menu.c:750).
        def opens?(menu, shortcut, name) = menu.offer_input(shortcut) && menu.selected&.section == name

        it "accetta la scorciatoia se la lettera non è nel nome" do
          hindi = "\u{92B}\u{93E}\u{907}\u{932}" # «file» in hindi: 4 codepoint, 3 colonne
          [[hindi, alt_f], ["#{ra} Xyz", alt_q], ["#{ra} X", ev(key::F01)]].each do |name, shortcut|
            [[sec(name, shortcut)], [sec("F"), :right, sec(name, shortcut)]].each do |sections|
              described_class.open(std, sections: sections) do |menu|
                expect(bar(menu)).to include(name)
                expect(underlined(menu)).to be_empty
                expect(opens?(menu, shortcut, name)).to be true
              end
            end
          end
          # un id oltre U+10FFFF arriva a towlower com'è, come dal C
          described_class.open(std, sections: [sec("#{ra} X", ev(0x8000_0000))]) do |menu|
            expect(underlined(menu)).to be_empty
          end
        end

        it "accetta la scorciatoia se la lettera è nella colonna del suo grapheme, anche dopo un resize" do
          name = "X #{ra}"
          described_class.open(std, sections: [sec(name, alt_x)]) do |menu|
            expect(underlined(menu)).to eq([2])
            expect(opens?(menu, alt_x, name)).to be true
          end
          parent = std.create_child(rows: 6, cols: 20)
          described_class.open(parent, sections: [sec("F"), :right, sec(name, alt_x)]) do |menu|
            [20, 30, 10].each do |cols| # la barra entra sempre: il genitore più stretto è ICH-689
              parent.resize(6, cols)
              expect(bar(menu)).to end_with("#{name}  ")
              expect(underlined(menu)).to eq([cols - 5]) # il nome è largo 3, più 2 colonne di margine
            end
            expect(opens?(menu, alt_x, name)).to be true
          end
        ensure
          parent&.close
        end

        it "cerca la lettera con towlower di libc, come il C" do
          alt_i = ev("I".ord, modifiers: [:alt])
          alt_k = ev("K".ord, modifiers: [:alt])
          # glibc porta U+0130 a i (String#downcase di Ruby dà "i̇") e il segno Kelvin U+212A a k
          {"x #{ra}" => alt_x, "\u{130} #{ra}" => alt_i, "\u{212A} #{ra}" => alt_k}.each do |name, shortcut|
            described_class.open(std, sections: [sec(name, shortcut)]) do |menu|
              expect(underlined(menu)).to eq([2])
              expect(opens?(menu, shortcut, name)).to be true
            end
          end
          {"#{ra} x" => alt_x, "#{ra} \u{130}" => alt_i, "#{ra} \u{212A}" => alt_k}.each do |name, shortcut|
            expect { described_class.new(std, sections: [sec(name, shortcut)]) }
              .to raise_error(ArgumentError, /colonna 3 .*colonna 2/)
          end
          expect(nc.stats.planes).to eq(1)
        end

        it "rifiuta la scorciatoia se il C sottolineerebbe un'altra cella, e i consigli del messaggio funzionano" do
          thumbs = "\u{1F44D}\u{1F3FD}" # pollice con il tono della pelle: per notcurses 2 colonne, 4 per codepoint
          # con U+0378 (wcwidth -1) davanti la colonna per codepoint è 0, non negativa: il C sottolinea U+0378
          rejected = {"#{ra} Xyz" => [3, 2], "#{ra} X" => [3, 2], "#{thumbs}X\u{6F22}" => [4, 2], "\u{378}aX" => [0, 2]}
          rejected.each do |name, (by_cp, col)|
            [[sec(name, alt_x)], [sec("F"), :right, sec(name, alt_x)]].each do |sections|
              expect { described_class.new(std, sections: sections) }
                .to raise_error(ArgumentError, /colonna #{by_cp} .*colonna #{col}.*shortcut: nil.*né maiuscola né minuscola/)
            end
            # i consigli (regola 22): senza la scorciatoia, o con una lettera che il nome non contiene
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

        it "rifiuta una scorciatoia larga zero dentro un grapheme, che il C sottolineerebbe nella cella dopo" do
          acute = ev(0x301, modifiers: [:alt])
          expect { described_class.new(std, sections: [sec("Cafe\u{301} X", acute)]) }
            .to raise_error(ArgumentError, /colonna 4 .*colonna 3/)
          expect(nc.stats.planes).to eq(1)
        end

        # Con un codepoint che la libc non conosce (wcwidth -1) prima della lettera la colonna per codepoint può
        # essere negativa: ncmenu_create la tiene (menu.c:230-233) e write_header non sottolinea niente
        # (menu.c:337), come per una lettera che il nome non contiene.
        it "accetta la scorciatoia se la colonna per codepoint è negativa, e il C non sottolinea niente" do
          expect(Notcurses::FFI.wcwidth(0x378)).to eq(-1) # U+0378 non è assegnato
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

        # Un wcwidth negativo può pareggiare la somma dei wcwidth con ncstrwidth anche con la colonna per codepoint
        # sbagliata. Se Menu.new accettasse il nome, dopo :right la cella cadrebbe fuori dal piano e ncmenu_create
        # libererebbe due volte il menu (menu.c:428-436): il caso gira in un processo figlio (regola 11).
        it "rifiuta la scorciatoia quando un wcwidth negativo pareggia le due misure del nome" do
          script = <<~'RUBY'
            require 'notcurses'
            name = "\u{1F468}\u{200D}\u{1F469}X\u{378}\u{378}\u{378}"
            alt_x = Notcurses::Input.synthesize("x".ord, modifiers: [:alt])
            sections = lambda do |key|
              [{name: "F", items: ["Voce"]}, :right, {name: name, items: ["Voce"], shortcut: key}]
            end
            Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                    drain_input: true) do |nc|
              puts "misure #{name.each_codepoint.sum { |cp| Notcurses::FFI.wcwidth(cp) }} " \
                   "#{Notcurses::FFI.ncstrwidth(name, nil, nil)}"
              begin
                Notcurses::Menu.new(nc.stdplane, sections: sections.(alt_x)).close
                puts "creato"
              rescue ArgumentError => e
                puts "rifiutato: #{e.message}"
              end
              Notcurses::Menu.open(nc.stdplane, sections: sections.(nil)) { |menu| puts "senza: #{menu.unroll(2)}" }
            end
            puts "fine"
          RUBY
          out, status, timed_out = NcHelpers.run_child(script, timeout: 60, env: {"TERM" => "xterm-256color"})
          expect(timed_out).to be(false), out
          expect(status.exitstatus).to eq(0), out
          expect(out).to include("misure 2 2", "senza: true", "fine")
          expect(out).to match(/rifiutato: .*colonna 4 .*colonna 0/)
          expect(out).not_to include("creato")
        end

        # Criterio 4: notcurses 3.0.18 parte solo con un locale UTF-8 o ASCII (notcurses.c:1208-1220), e nel
        # locale ASCII Widget#text! rifiuta ogni nome non ASCII, con o senza la scorciatoia.
        it "nel locale ASCII una sezione con una scorciatoia ha un nome ASCII, come ogni sezione" do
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
                puts "creato"
              rescue ArgumentError => e
                puts "rifiutato #{shortcut ? "con" : "senza"}: #{e.message}"
              end
            end
            puts "fine"
          RUBY
          env = {"TERM" => "xterm-256color", "LC_ALL" => "C", "LANG" => "C", "LC_CTYPE" => nil}
          out, status, timed_out = NcHelpers.run_child(script, timeout: 60, env: env)
          expect(timed_out).to be(false), out
          expect(status.exitstatus).to eq(0), out
          expect(out).to include("charmap ANSI_X3.4-1968", "ascii File", "fine")
          expect(out).to match(/rifiutato senza: .*non stampabili/).and match(/rifiutato con: .*non stampabili/)
          expect(out).not_to include("creato")
        end

        # Criterio 3: per ogni nome che Menu.new accetta, il menu vero non termina il processo e sottolinea il
        # glifo che contiene il primo carattere uguale alla lettera per towlower, o nessun glifo. L'oracolo
        # prende i glifi dalla barra dello stesso menu senza scorciatoia, non dalla regola di Menu.
        it "su nomi casuali sottolinea sempre il glifo della lettera, o nessuno" do
          script = <<~'RUBY'.sub("SEED", RSpec.configuration.seed.to_s)
            require 'notcurses'
            $stdout.sync = true # se il C termina il processo, il seme, l'ultimo caso e i FAIL restano nell'output
            F = Notcurses::FFI
            seed = SEED
            puts "seme #{seed}"
            rng = Random.new(seed)
            ascii = ["X", "x", "a", "K", "i", "I", " "]
            # U+0378 non è assegnato (wcwidth -1): la colonna per codepoint può essere negativa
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
                puts "caso #{name.inspect} id=#{id} right=#{right}"
                parent = nc.stdplane.create_child(rows: 4, cols: [6, 80].sample(random: rng))
                begin
                  base = Notcurses::Menu.new(parent, sections: sections.(nil))
                rescue ArgumentError
                  counts[:invalid] += 1
                  next
                end
                # glifi del nome nella barra senza scorciatoia: [colonne, testo]. Un glifo occupa le colonne della
                # sua larghezza: la metà destra di un glifo largo può ripetere il testo (un EGC lungo) o essere ""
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
                # con la colonna per codepoint negativa il C non sottolinea niente (menu.c:337)
                by_codepoint = name.each_char.take_while { |c| F.towlower(c.ord) != target }.sum { |c| F.wcwidth(c.ord) }
                begin
                  menu = Notcurses::Menu.new(parent, sections: sections.(shortcut))
                rescue ArgumentError => e
                  counts[e.message.include?("colonna") ? :rejected : :other] += 1
                  next
                end
                got = (0...menu.plane.dim_x).select do |x|
                  Notcurses::Util.free(F.ncplane_at_yx(menu.plane.to_ptr, 0, x, styles, nil))
                  styles.read_uint16.anybits?(F::NCSTYLE_UNDERLINE)
                end
                expected = hit && !by_codepoint.negative? ? hit[0] : []
                puts "FAIL sottolineate #{name.inspect} id=#{id} right=#{right}: #{got} invece di #{expected}" if got != expected
                opened = menu.offer_input(shortcut) && menu.selected&.section == name
                puts "FAIL apertura #{name.inspect} id=#{id} right=#{right}" unless opened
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
            puts "conteggi #{counts.map { |kind, n| "#{kind}=#{n}" }.join(" ")}"
            puts "fine"
          RUBY
          out, status, timed_out = NcHelpers.run_child(script, timeout: 120, env: {"TERM" => "xterm-256color"})
          # nei messaggi solo l'ultimo caso, quello in corso se il C ha terminato il processo
          cases = out.lines.grep(/^caso /)
          diag = out.lines.grep_v(/^caso /).join + cases.last.to_s
          expect(timed_out).to be(false), diag
          expect(status.exitstatus).to eq(0), diag
          expect(out).not_to include("FAIL"), diag
          counts = out[/^conteggi (.*)$/, 1].to_s.scan(/(\w+)=(\d+)/).to_h { |kind, n| [kind.to_sym, n.to_i] }
          expect(counts.values_at(:ascii, :absent, :fast, :slow, :rejected)).to all(be_positive), diag
          expect(counts[:other]).to be_nil, diag
          expect(out).to include("fine")
        end
      end
    end

    it "close distrugge il piano del menu ma non parent, è idempotente, poi ClosedError" do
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

    it "open con un blocco restituisce il valore del blocco e chiude il menu" do
      kept = nil
      result = new_menu do |menu|
        kept = menu
        menu.next_item.desc
      end
      expect(result).to eq("Quit")
      expect(kept).to be_closed
    end

    it "sopravvive alla distruzione di parent; family_destroy di un antenato rifiuta" do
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

    it "non si crea dentro un callback chiamato da notcurses" do
      parent = std.create_child(rows: 3, cols: 3)
      parent.create_child(rows: 1, cols: 1, resize: ->(_p) { described_class.new(std, sections: sections) })
      expect { parent.resize(4, 4) }.to raise_error(Notcurses::WidgetError, /callback/)
      parent.family_destroy
    end

    # ICH-789: mirror_sections e underline_in_name! chiamavano check_zero_width!, check_text! e piece_column su
    # parent, e mouse_selected/offer_input/item_under translate_abs, dim_y e dims su @plane: metodi di Plane che
    # chiamano to_ptr sul piano ricevuto. Ora le letture e le operazioni usano Util.ptr_of e la FFI diretta.
    describe "piani con to_ptr ridefinito (ICH-789)" do
      it "new controlla nome e pezzi con la FFI diretta, senza to_ptr su parent" do
        parent = watch_to_ptr(std.create_child(rows: 10, cols: 30))
        menu = described_class.new(parent, sections: [{name: "a\u{301}\u{301}\u{301}", items: ["x"]}])
        expect(to_ptr_calls(parent)).to be_empty
        menu.close
        parent.close
      end

      it "new con una scorciatoia su un nome non ASCII legge piece_column senza to_ptr su parent" do
        parent = watch_to_ptr(std.create_child(rows: 10, cols: 30))
        shortcut = ev("x".ord, modifiers: [:alt])
        menu = described_class.new(parent, sections: [{name: "X \u{930}\u{93E}", shortcut: shortcut, items: ["x"]}])
        expect(to_ptr_calls(parent)).to be_empty
        menu.close
        parent.close
      end

      it "mouse_selected e offer_input leggono il piano del menu con la FFI diretta, senza to_ptr" do
        menu = described_class.new(std, sections: sections)
        menu.unroll(0)
        menu_plane = watch_to_ptr(menu.plane)
        expect(menu.mouse_selected(click(4, 4)).desc).to eq("Quit")
        expect(menu.offer_input(click(4, 4))).to be(true)
        expect(to_ptr_calls(menu_plane)).to be_empty
        menu.close
      end

      it "offer_input con bottom: true legge dim_y del piano del menu senza to_ptr" do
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

  describe "chiusura da parte del contesto" do
    it "Context#close chiude il menu aperto" do
      menu = plane = nil
      NcHelpers.open_context do |nc|
        menu = described_class.new(nc.stdplane, sections: sections)
        plane = menu.plane
        menu.unroll(0)
      end
      expect([menu, plane]).to all(be_closed)
      expect(menu.close).to be_nil
    end

    it "Context#drop_planes chiude il menu aperto" do
      NcHelpers.open_context do |nc|
        menu = described_class.new(nc.stdplane, sections: sections)
        nc.drop_planes
        expect(menu).to be_closed
        expect(nc.stats.planes).to eq(1)
      end
    end
  end
end
