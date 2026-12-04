# Generated from notcurses 3.0.17
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative '../../support/nc_helpers'

RSpec.describe Notcurses::UI::Container do
  include_context 'con un contesto notcurses'

  let(:app) { Notcurses::UI::App.new(nc) }

  after { app.close }

  def place(component) = [component.plane.yx, component.plane.dims]

  it 'root è un Container verticale grande quanto l\'area di rendering' do
    expect(app.root).to be_a(described_class)
    expect(app.root.direction).to eq(:vertical)
    expect(place(app.root)).to eq([[0, 0], nc.dims])
    expect(app.root.parent).to be_nil
    expect(app.root.app).to equal(app)
    expect(app.root.context).to equal(nc)
  end

  it 'in verticale: prima le dimensioni fisse, poi il resto per peso, nell\'ordine di creazione' do
    a = described_class.new(app.root, size: 3)
    b = described_class.new(app.root)
    c = described_class.new(app.root, weight: 2)
    d = described_class.new(app.root, size: 1)
    expect([a, b, c, d].map { |k| place(k) }).to eq([[[0, 0], [3, 80]], [[3, 0], [6, 80]], [[9, 0], [14, 80]],
                                                     [[23, 0], [1, 80]]])
    expect(app.root.children).to eq([a, b, c, d])
    expect([a, b, c, d].map(&:parent).uniq).to eq([app.root])
  end

  it 'in orizzontale con il bordo: i figli stanno dentro il bordo e prendono tutta l\'altezza' do
    row = described_class.new(app.root, direction: :horizontal, border: true)
    a = described_class.new(row, size: 10)
    b = described_class.new(row)
    expect(row).to be_border
    expect(place(row)).to eq([[0, 0], [24, 80]])
    expect(place(a)).to eq([[1, 1], [22, 10]])
    expect(place(b)).to eq([[1, 11], [22, 68]])
    expect(b.plane.abs_yx).to eq([1, 11])
  end

  it 'il bordo è arrotondato e il titolo sta nel bordo in alto, tagliato alla larghezza' do
    box = described_class.new(app.root, border: true, title: 'Titolo', size: 3)
    expect(box.title).to eq('Titolo')
    expect(box.plane.contents(y: 0, rows: 1, cols: 12)).to eq('╭ Titolo ───')
    expect(box.plane.contents(y: 1, rows: 1, cols: 2)).to eq('│') # contents dà "" per le celle vuote
    expect(box.plane.contents(y: 2, rows: 1, cols: 3)).to eq('╰──')
    small = described_class.new(app.root, direction: :horizontal, size: 3)
    tiny = described_class.new(small, border: true, title: 'Lunghissimo', size: 6)
    expect(tiny.plane.contents(y: 0, rows: 1)).to eq('╭ Lun╮')
  end

  it 'un figlio senza spazio è nascosto: piano 1x1 fuori dallo schermo, anche i suoi figli non sono visibili' do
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
    a.close # lo spazio torna: il contenitore rifà il layout
    expect(place(b)).to eq([[0, 0], [10, 80]])
    expect(place(c)).to eq([[10, 0], [14, 80]])
    expect(c).to be_visible
    expect(inner).to be_visible
  end

  it 'layout con 0 righe o colonne nasconde, con dimensioni nuove ridisegna; un contenitore chiuso li rifiuta' do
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

  it 'close chiude i figli e il piano, toglie il contenitore dal genitore ed è idempotente' do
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
    expect(box.inspect).to include('chiuso')
  end

  # Componente di prova: la chiusura solleva error (se c'è); con
  # focusable: true il primo disegno con il focus solleva una volta.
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

        @can_focus = :drawn # il disegno successivo riesce
        raise 'disegno con il focus'
      end

      def close_parts = (raise @error if @error)
    end
  end

  # true se nessun punto del piano di ogni componente porta più a lui (registro dell'App ripulito)
  def unreachable?(components, spots)
    components.zip(spots).all? { |c, (y, x)| !app.component_at(y, x).equal?(c) }
  end

  it 'se la chiusura di un figlio solleva, gli altri figli si chiudono e close rilancia il primo errore (ICH-459)' do
    box = described_class.new(app.root, size: 6)
    a = Notcurses::UI::Label.new(box, text: 'a', size: 1)
    first = fragile_class.new(box, error: RuntimeError.new('primo'))
    b = Notcurses::UI::Label.new(box, text: 'b', size: 1)
    last = fragile_class.new(box, error: RuntimeError.new('ultimo')) # i figli si chiudono dall'ultimo
    d = Notcurses::UI::Label.new(box, text: 'd', size: 1)
    kids = [a, first, b, last, d]
    spots = kids.map { |k| k.plane.abs_yx }
    expect { box.close }.to raise_error(RuntimeError, 'ultimo')
    expect([box, *kids]).to all(be_closed)
    expect(unreachable?(kids, spots)).to be(true)
    expect(app.root.children).to eq([])
    expect { app.root.layout(*nc.dims) }.not_to raise_error
    expect(app.close).to be_nil
  end

  it 'un Interrupt dalla chiusura di un figlio non lascia aperti gli altri figli (ICH-459)' do
    box = described_class.new(app.root, size: 3)
    a = Notcurses::UI::Label.new(box, text: 'a', size: 1)
    stop = fragile_class.new(box, error: Interrupt)
    b = Notcurses::UI::Label.new(box, text: 'b', size: 1)
    expect { box.close }.to raise_error(Interrupt)
    expect([box, a, stop, b]).to all(be_closed)
    expect(app.root.children).to eq([])
  end

  it 'se il componente che prende il focus solleva, i figli del contenitore che si chiude si chiudono (ICH-459)' do
    box = described_class.new(app.root, size: 2)
    button = Notcurses::UI::Button.new(box, 'dentro', size: 1) {}
    label = Notcurses::UI::Label.new(box, text: 'x', size: 1)
    touchy = fragile_class.new(app.root, focusable: true) # prende il focus quando box si chiude
    app.focus(button)
    spots = [button, label].map { |k| k.plane.abs_yx }
    expect { box.close }.to raise_error(RuntimeError, 'disegno con il focus')
    expect([box, button, label]).to all(be_closed)
    expect(unreachable?([button, label], spots)).to be(true)
    expect(app.focused).to equal(touchy)
    expect(app.root.children).to eq([touchy])
    expect { app.root.layout(*nc.dims) }.not_to raise_error
    expect(app.close).to be_nil
  end

  it 'close rilancia la prima eccezione anche se il layout dopo la chiusura ne solleva un\'altra (ICH-459)' do
    first = RuntimeError.new('errore figlio')
    box = described_class.new(app.root, size: nc.dims.first) # tutte le righe: il fratello è nascosto
    kid = fragile_class.new(box, error: first)
    sibling = fragile_class.new(app.root, focusable: true) # il layout lo mostra; con il focus solleva
    expect(sibling).not_to be_visible
    expect { box.close }.to raise_error { |e| expect(e).to equal(first) }
    expect([box, kid]).to all(be_closed)
    expect(app.focused).to equal(sibling)
    expect { app.root.layout(*nc.dims) }.not_to raise_error
  end

  # Componente di prova: la chiusura esce con throw(:leave, :via).
  let(:leaver_class) do
    Class.new do
      include Notcurses::UI::Component

      def initialize(parent) = attach_component!(parent, size: 1, weight: nil)

      private

      def close_parts = throw(:leave, :via)
    end
  end

  it 'un throw dalla chiusura chiude comunque il componente e lo toglie dal contenitore e dall\'App (ICH-459)' do
    box = described_class.new(app.root, size: 3)
    kid = leaver_class.new(box)
    spot = kid.plane.abs_yx
    expect(catch(:leave) { kid.close }).to eq(:via)
    expect(kid).to be_closed
    expect(box.children).to eq([])
    expect(unreachable?([kid], [spot])).to be(true)
  end

  it 'un throw dalla chiusura di un figlio non lascia aperti gli altri figli (ICH-459)' do
    box = described_class.new(app.root, size: 3)
    label = Notcurses::UI::Label.new(box, text: 'a', size: 1)
    kid = leaver_class.new(box) # i figli si chiudono dall'ultimo: label si chiude dopo il throw
    spots = [label, kid].map { |k| k.plane.abs_yx }
    expect(catch(:leave) { box.close }).to eq(:via)
    expect([box, label, kid]).to all(be_closed)
    expect(unreachable?([label, kid], spots)).to be(true)
    expect(app.root.children).to eq([])
  end

  it 'un throw dopo un\'eccezione della chiusura non toglie al chiamante la prima eccezione (ICH-459)' do
    box = described_class.new(app.root, size: 3)
    kid = leaver_class.new(box) # si chiude per secondo ed esce con throw
    stop = fragile_class.new(box, error: SystemExit.new(7)) # si chiude per primo e solleva
    expect { catch(:leave) { box.close } }.to raise_error(SystemExit) { |e| expect(e.status).to eq(7) }
    expect([box, kid, stop]).to all(be_closed)
    expect(app.root.children).to eq([])
  end

  it 'se il primo disegno del fratello che la chiusura mostra solleva, il fratello prende comunque il focus (ICH-461)' do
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

      def draw # il primo disegno solleva, quelli dopo riescono
        error = @error
        @error = nil
        raise error if error
      end
    end
    first = RuntimeError.new('primo disegno')
    wide = Notcurses::UI::Button.new(app.root, 'Tutto', size: nc.dims.first) {} # tutte le righe: il fratello è nascosto
    sibling = late.new(app.root, first)
    expect([app.focused, sibling.visible?]).to eq([wide, false])
    expect { wide.close }.to raise_error { |e| expect(e).to equal(first) }
    expect(wide).to be_closed
    expect(app.focused).to equal(sibling)
    expect(app.dispatch(Notcurses::Input.synthesize(Notcurses::Key::ENTER))).to be(true)
    expect(sibling.keys).to eq([Notcurses::Key::ENTER])
  end

  it 'valida gli argomenti' do
    expect { described_class.new(app.root, direction: :diagonal) }.to raise_error(ArgumentError)
    expect { described_class.new(app.root, size: 2, weight: 1) }.to raise_error(ArgumentError)
    expect { described_class.new(app.root, size: 0) }.to raise_error(ArgumentError)
    expect { described_class.new(app.root, weight: 1.5) }.to raise_error(TypeError)
    expect { described_class.new(app.root, border: 1) }.to raise_error(TypeError)
    expect { described_class.new(app.root, title: "a\tb") }.to raise_error(ArgumentError)
    expect { described_class.new(app.root, channels: 'x') }.to raise_error(TypeError)
    expect { described_class.new(nc.stdplane) }.to raise_error(TypeError)
    expect(app.root.children).to eq([])
  end
end
