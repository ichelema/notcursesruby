# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../../support/nc_helpers"

RSpec.describe Notcurses::UI::App do
  def syn(id, **opts) = Notcurses::Input.synthesize(id, **opts)

  # User component for the tests: it records the events offered to it, the
  # movements of the drags and the draws; it consumes the events if consume is
  # true, the movements if consume_drag is true.
  let(:probe_class) do
    Class.new do
      include Notcurses::UI::Component

      attr_reader :log, :drags, :draws
      attr_accessor :consume, :consume_drag

      def initialize(parent, focusable: true, consume: false, cursor: nil, size: nil, weight: nil)
        @can_focus = focusable
        @consume = consume
        @consume_drag = false
        @cursor_pos = cursor
        @log = []
        @drags = []
        @draws = 0
        attach_component!(parent, size: size, weight: weight)
      end

      def focusable? = @can_focus

      def offer_input(input)
        @log << input.id
        @consume
      end

      def offer_drag(input)
        @drags << [input.id, input.y]
        @consume_drag
      end

      def cursor = @cursor_pos

      private

      def draw = @draws += 1
    end
  end

  def probe(parent = app.root, **opts) = probe_class.new(parent, **opts)

  context "con un contesto notcurses" do
    include_context "con un contesto notcurses"

    let(:app) { described_class.new(nc) }

    after { app.close }

    it "new accetta queue_limit di EventLoop e lo controlla prima di creare la radice" do
      limited = described_class.new(nc, queue_limit: 1)
      limited.post { nil }
      expect(limited.try_post { nil }).to be(false)
      limited.close
      expect { described_class.new(nc, queue_limit: 0) }.to raise_error(ArgumentError, /queue_limit/)
      expect { described_class.new(nc, queue_limit: "1") }.to raise_error(TypeError, /queue_limit/)
    end

    it "il primo componente focusabile e visibile prende il focus; focus(nil) lo toglie" do
      label = probe(focusable: false, size: 1)
      expect(app.focused).to be_nil
      a = probe(size: 1)
      b = probe(size: 1)
      expect(app.focused).to equal(a)
      expect(a).to be_focused
      expect(b).not_to be_focused
      expect(label).not_to be_focused
      expect(app.focus(nil)).to equal(app)
      expect(app.focused).to be_nil
      expect(b.focus).to equal(b)
      expect(app.focused).to equal(b)
    end

    it "il cambio di focus ridisegna il componente che lo perde e quello che lo prende" do
      a = probe(size: 1)
      b = probe(size: 1)
      c = probe(size: 1)
      counts = [a, b, c].map(&:draws)
      app.focus(b)
      expect([a, b, c].map(&:draws)).to eq([counts[0] + 1, counts[1] + 1, counts[2]])
      app.focus(b) # no change, no draw
      expect(b.draws).to eq(counts[1] + 1)
    end

    it "focus rifiuta i componenti non focusabili, nascosti, chiusi o di un'altra App" do
      label = probe(focusable: false, size: 1)
      closed = probe(size: 1)
      closed.close
      other = described_class.new(nc)
      foreign = probe(other.root, size: 1)
      hidden = probe(size: 1)
      hidden.layout(0, 0) # last: the next layout of the container would show it again
      expect { app.focus(label) }.to raise_error(ArgumentError, /focus/)
      expect { app.focus(hidden) }.to raise_error(ArgumentError, /visibile/)
      expect { app.focus(closed) }.to raise_error(Notcurses::ClosedError)
      expect { app.focus(foreign) }.to raise_error(ArgumentError, /altra App/)
      expect { app.focus(:x) }.to raise_error(TypeError)
    ensure
      other&.close
    end

    it "Tab e Shift+Tab seguono l'albero in profondità, in modo circolare, saltando i nascosti" do
      a = probe(size: 1)
      box = Notcurses::UI::Container.new(app.root, size: 3)
      b = probe(box, size: 1)
      probe(box, focusable: false, size: 1)
      c = probe(box, size: 1)
      d = probe(size: 1)
      hidden = probe(size: 1)
      hidden.layout(0, 0)
      order = Array.new(5) { app.dispatch(syn(Notcurses::Key::TAB)) && app.focused }
      expect(order).to eq([b, c, d, a, b])
      back = Array.new(3) { app.dispatch(syn(Notcurses::Key::TAB, modifiers: [:shift])) && app.focused }
      expect(back).to eq([a, d, c])
      expect(app.focus_next).to equal(d)
      expect(app.focus_prev).to equal(c)
    end

    it "Tab con Ctrl o Alt non sposta il focus; senza componenti focusabili Tab va a on_input" do
      a = probe(size: 1)
      probe(size: 1)
      seen = []
      app.on_input { |input| seen << input.id }
      expect(app.dispatch(syn(Notcurses::Key::TAB, modifiers: [:ctrl]))).to be(false)
      expect(app.focused).to equal(a)
      app.root.children.each(&:close)
      expect(app.focused).to be_nil
      expect(app.dispatch(syn(Notcurses::Key::TAB))).to be(false)
      expect(app.focus_next).to be_nil
      expect(seen).to eq([Notcurses::Key::TAB, Notcurses::Key::TAB])
    end

    it "un tasto va al componente con il focus, poi sale ai contenitori, poi on_key, Tab e on_input" do
      log = []
      grabby = Class.new(Notcurses::UI::Container) do
        attr_accessor :grab, :log

        def offer_input(input)
          @log << [:box, input.id]
          @grab
        end
      end
      box = grabby.new(app.root, size: 3)
      box.log = log
      a = probe(box, size: 1)
      app.on_key("x") { log << :on_key_x }
      app.on_input { |input| log << [:on_input, input.id] }
      expect(app.dispatch(syn("x".ord))).to be(true)
      expect(a.log).to eq(["x".ord])
      expect(log).to eq([[:box, "x".ord], :on_key_x])
      log.clear
      box.grab = true
      expect(app.dispatch(syn("y".ord))).to be(true)
      expect(log).to eq([[:box, "y".ord]])
      log.clear
      a.consume = true
      app.dispatch(syn("x".ord))
      expect(log).to eq([])
      log.clear
      a.consume = false
      box.grab = false
      expect(app.dispatch(syn("z".ord))).to be(false)
      expect(log).to eq([[:box, "z".ord], [:on_input, "z".ord]])
    end

    it "i rilasci dei tasti non arrivano ai componenti; on_key ha la precedenza su Tab" do
      a = probe(size: 1)
      b = probe(size: 1)
      released = []
      app.on_input { |input| released << input.id if input.release? }
      app.dispatch(syn("q".ord, evtype: :release))
      expect(a.log).to eq([])
      expect(released).to eq(["q".ord])
      app.on_key(Notcurses::Key::TAB) { :mio }
      expect(app.dispatch(syn(Notcurses::Key::TAB))).to be(true)
      expect(app.focused).to equal(a)
      expect(b.log).to eq([])
    end

    it "mouse: component_at trova il componente sotto il punto, anche dai piani figli; il clic dà il focus" do
      a = probe(size: 2)
      label = probe(focusable: false, size: 2)
      b = probe(size: 2)
      extra = label.plane.create_child(rows: 1, cols: 5, y: 1, x: 3) # user plane inside label
      loose = nc.stdplane.create_child(rows: 1, cols: 80, y: 4) # plane outside the components, above b
      expect(app.component_at(0, 0)).to equal(a)
      expect(app.component_at(3, 4)).to equal(label)
      expect(app.component_at(4, 10)).to equal(b) # loose does not stop the search
      expect(app.component_at(23, 0)).to equal(app.root)
      expect(app.component_at(-1, 0)).to be_nil
      expect(app.component_at(24, 0)).to be_nil
      expect { app.component_at(:y, 0) }.to raise_error(TypeError)
      expect(app.dispatch(syn(Notcurses::Key::BUTTON1, y: 5, x: 1))).to be(false)
      expect(app.focused).to equal(b)
      expect(b.log).to eq([Notcurses::Key::BUTTON1])
      app.dispatch(syn(Notcurses::Key::BUTTON1, y: 5, x: 1, evtype: :release))
      app.dispatch(syn(Notcurses::Key::BUTTON1, y: 2, x: 1)) # component that is not focusable: the focus stays
      expect(app.focused).to equal(b)
      expect(label.log).to eq([Notcurses::Key::BUTTON1])
      app.dispatch(syn(Notcurses::Key::BUTTON4, y: 0, x: 1)) # wheel: no focus
      expect(app.focused).to equal(b)
      # release: no focus; it goes to label, which has the press (pointer capture, ICH-457)
      app.dispatch(syn(Notcurses::Key::BUTTON1, y: 0, x: 1, evtype: :release))
      expect(app.focused).to equal(b)
      expect(a.log).to eq([Notcurses::Key::BUTTON4])
      expect(label.log).to eq([Notcurses::Key::BUTTON1, Notcurses::Key::BUTTON1])
      app.dispatch(syn(Notcurses::Key::BUTTON2, y: 0, x: 1, evtype: :release)) # release without a press: under the mouse
      expect(a.log).to eq([Notcurses::Key::BUTTON4, Notcurses::Key::BUTTON2])
    ensure
      extra&.close
      loose&.close
    end

    it "mouse: una pressione con lo stesso tasto già premuto è un drag: va al componente catturato, il focus resta " \
       "(ICH-283, ICH-457)" do
      b1 = Notcurses::Key::BUTTON1
      b3 = Notcurses::Key::BUTTON3
      a = probe(size: 2)
      b = probe(size: 2)
      seen = []
      app.on_input { |input| seen << [input.id, input.y] }
      app.dispatch(syn(b1, y: 0, x: 1))
      expect(a.log).to eq([b1])
      expect(app.dispatch(syn(b1, y: 2, x: 1))).to be(false) # drag from a over b: a does not consume the movement
      expect(app.focused).to equal(a)
      expect(a.drags).to eq([[b1, 2]])
      expect([b.log, b.drags]).to eq([[], []])
      expect(seen.last).to eq([b1, 2]) # nobody consumes it: it reaches on_input
      app.dispatch(syn(b3, y: 2, x: 1)) # another button is not a drag: it opens its own capture
      expect(app.focused).to equal(b)
      expect(b.log).to eq([b3])
      app.dispatch(syn(b1, y: 2, x: 1, evtype: :release)) # the release goes to the captured component, not to b
      expect(a.log).to eq([b1, b1])
      expect(b.log).to eq([b3])
      app.dispatch(syn(b3, y: 0, x: 1)) # the release of BUTTON1 leaves BUTTON3 down, captured by b
      expect(app.focused).to equal(b)
      expect(b.drags).to eq([[b3, 0]])
      expect(a.drags).to eq([[b1, 2]])
      app.dispatch(syn(b1, y: 0, x: 1)) # after the release it is a new click
      expect(app.focused).to equal(a)
      # a lost release costs at most one click: the next press is a movement of the captured component, its release
      # closes the capture
      app.dispatch(syn(b1, y: 2, x: 1))
      expect(app.focused).to equal(a)
      expect(a.drags.last).to eq([b1, 2])
      expect(b.log).to eq([b3])
      app.dispatch(syn(b1, y: 2, x: 1, evtype: :release))
      app.dispatch(syn(b1, y: 2, x: 1))
      expect(app.focused).to equal(b)
    end

    it "mouse: il movimento consumato non sale ai contenitori né a on_input; quello non consumato sale (ICH-457)" do
      b1 = Notcurses::Key::BUTTON1
      box = Notcurses::UI::Container.new(app.root, size: 2)
      a = probe(box, size: 2)
      b = probe(size: 2)
      allow(box).to receive(:offer_drag).and_call_original # the default of Component: false
      seen = []
      app.dispatch(syn(b1, y: 0, x: 1))
      app.on_input { |input| seen << input.y }
      a.consume_drag = true
      expect(app.dispatch(syn(b1, y: 2, x: 1))).to be(true)
      expect(box).not_to have_received(:offer_drag)
      expect([a.drags, seen, b.drags, b.log]).to eq([[[b1, 2]], [], [], []])
      a.consume_drag = false
      expect(app.dispatch(syn(b1, y: 3, x: 1))).to be(false)
      expect(box).to have_received(:offer_drag).once # goes up to the containers, then on_input
      expect(seen).to eq([3])
      expect(app.focused).to equal(a)
    end

    describe "mouse: la cattura cade per il resto del drag: movimenti e rilascio vanno solo a on_input (ICH-457)" do
      let(:b1) { Notcurses::Key::BUTTON1 }
      let!(:a) { probe(size: 2) }
      let!(:b) { probe(size: 2) }
      let(:seen) { [] }

      before do
        app.dispatch(syn(b1, y: 0, x: 1)) # a captures the drag
        app.on_input { |input| seen << [input.y, input.evtype] }
      end

      it "se il componente catturato si chiude" do
        a.close # b moves up to rows 0 and 1
        expect(app.dispatch(syn(b1, y: 0, x: 1))).to be(false)
        app.dispatch(syn(b1, y: 0, x: 1, evtype: :release))
        expect([a.log, a.drags]).to eq([[b1], []])
        expect([b.log, b.drags]).to eq([[], []]) # no component receives a release without its press
        expect(seen).to eq([[0, :press], [0, :release]])
      end

      it "se il componente catturato si nasconde, anche quando torna visibile" do
        a.layout(0, 0)
        expect(app.dispatch(syn(b1, y: 2, x: 1))).to be(false)
        app.root.layout(*nc.dims) # a becomes visible again on rows 0 and 1
        expect(app.component_at(0, 1)).to equal(a)
        app.dispatch(syn(b1, y: 0, x: 1))
        app.dispatch(syn(b1, y: 0, x: 1, evtype: :release))
        expect([a.log, a.drags]).to eq([[b1], []])
        expect([b.log, b.drags]).to eq([[], []])
        expect(seen).to eq([[2, :press], [0, :press], [0, :release]])
      end

      it "se si apre un Dialog, anche dopo la sua chiusura" do
        dialog = Notcurses::UI::Dialog.new(app, text: "x")
        expect(app.dispatch(syn(b1, y: 2, x: 1))).to be(false)
        dialog.close
        app.dispatch(syn(b1, y: 0, x: 1))
        app.dispatch(syn(b1, y: 0, x: 1, evtype: :release))
        expect([a.log, a.drags]).to eq([[b1], []])
        expect([b.log, b.drags]).to eq([[], []])
        expect(seen).to eq([[2, :press], [0, :press], [0, :release]])
      end

      # without a mouse event during the interruption: the capture is dropped when App sees it, not at the next movement
      def expect_capture_dropped
        expect(app.component_at(0, 1)).to equal(a)
        expect(app.dispatch(syn(b1, y: 0, x: 1))).to be(false)
        app.dispatch(syn(b1, y: 0, x: 1, evtype: :release))
        expect([a.log, a.drags]).to eq([[b1], []])
        expect(seen).to eq([[0, :press], [0, :release]])
        app.dispatch(syn(b1, y: 0, x: 1)) # after the release it is a new click
        expect(a.log).to eq([b1, b1])
      end

      it "se il componente catturato si nasconde e torna visibile prima del movimento" do
        a.layout(0, 0)
        app.root.layout(*nc.dims)
        expect_capture_dropped
      end

      it "se un Dialog si apre e si chiude prima del movimento" do
        Notcurses::UI::Dialog.new(app, text: "x").close
        expect_capture_dropped
      end

      it "se layout(0, 0) solleva dopo aver nascosto il componente catturato" do
        fail_once = true
        child = a.plane.create_child(rows: 1, cols: 1, resize: lambda { |_plane|
          next 0 unless fail_once

          fail_once = false
          raise "boom" # a resize callback of a child plane, during the resize of the plane that is being hidden
        })
        expect { a.layout(0, 0) }.to raise_error(RuntimeError, "boom")
        app.root.layout(*nc.dims)
        expect_capture_dropped
      ensure
        child&.close
      end

      it "se App non vede più il componente catturato al movimento (controllo a ogni evento)" do
        allow(a).to receive(:visible?).and_return(false)
        expect(app.dispatch(syn(b1, y: 2, x: 1))).to be(false)
        allow(a).to receive(:visible?).and_call_original
        seen.clear
        expect_capture_dropped
      end
    end

    it "mouse: la cattura cade se un contenitore antenato si nasconde e torna visibile prima del movimento (ICH-457)" do
      b1 = Notcurses::Key::BUTTON1
      outer = Notcurses::UI::Container.new(app.root, size: 2)
      a = probe(outer, size: 2)
      seen = []
      app.dispatch(syn(b1, y: 0, x: 1))
      app.on_input { |input| seen << input.evtype }
      outer.layout(0, 0)
      app.root.layout(*nc.dims)
      expect(app.component_at(0, 1)).to equal(a)
      app.dispatch(syn(b1, y: 0, x: 1))
      app.dispatch(syn(b1, y: 0, x: 1, evtype: :release))
      expect([a.log, a.drags]).to eq([[b1], []])
      expect(seen).to eq(%i[press release])
    end

    it "mouse: se il cambio di focus della pressione solleva, il drag va solo a on_input (ICH-457)" do
      b1 = Notcurses::Key::BUTTON1
      probe(size: 2) # has the focus
      b = probe(size: 2)
      fail_once = true
      allow(b).to receive(:redraw).and_wrap_original do |original|
        next original.call unless fail_once

        fail_once = false
        raise "boom"
      end
      seen = []
      app.on_input { |input| seen << input.evtype }
      expect { app.dispatch(syn(b1, y: 2, x: 1)) }.to raise_error(RuntimeError, "boom")
      app.dispatch(syn(b1, y: 3, x: 1))
      app.dispatch(syn(b1, y: 3, x: 1, evtype: :release))
      expect([b.log, b.drags]).to eq([[], []]) # b has not seen the press: no movement and no release
      expect(seen).to eq(%i[press release])
      app.dispatch(syn(b1, y: 2, x: 1)) # after the release it is a new click
      expect(b.log).to eq([b1])
    end

    describe "mouse: il ridisegno del cambio di focus della pressione (ICH-658)" do
      let(:b1) { Notcurses::Key::BUTTON1 }
      let!(:a) { probe(size: 2) } # has the focus
      let!(:b) { probe(size: 2) } # takes the focus with the press
      let(:seen) { [] }

      before { app.on_input { |input| seen << input.evtype } }

      # Runs the block at the first redraw of b: inside change_focus of the press.
      def on_first_redraw
        once = true
        allow(b).to receive(:redraw).and_wrap_original do |original|
          if once
            once = false
            yield
          end
          original.call
        end
      end

      def drag_on_b
        app.dispatch(syn(b1, y: 2, x: 1))
        app.dispatch(syn(b1, y: 3, x: 1))
        app.dispatch(syn(b1, y: 3, x: 1, evtype: :release))
      end

      it "apre e chiude un Dialog: la pressione arriva a b, il drag solo a on_input" do
        on_first_redraw { Notcurses::UI::Dialog.new(app, text: "x").close }
        drag_on_b
        expect([b.log, b.drags]).to eq([[b1], []])
        expect(seen).to eq(%i[press press release])
      end

      it "nasconde e rimostra b: la pressione arriva a b, il drag solo a on_input" do
        on_first_redraw do
          b.layout(0, 0)
          app.root.layout(*nc.dims)
        end
        drag_on_b
        expect(app.component_at(2, 1)).to equal(b)
        expect([b.log, b.drags]).to eq([[b1], []])
        expect(seen).to eq(%i[press press release])
      end

      it "apre un Dialog che resta aperto: la pressione non arriva a b sotto il dialogo, va solo a on_input" do
        dialog = nil
        on_first_redraw do
          dialog = Notcurses::UI::Dialog.new(app, text: "x")
          allow(dialog).to receive(:offer_input).and_call_original
        end
        expect(app.dispatch(syn(b1, y: 2, x: 1))).to be(false)
        expect(dialog).not_to be_closed
        expect(dialog).not_to have_received(:offer_input) # not even to the active root
        expect(b.log).to eq([])
        expect(seen).to eq(%i[press])
        dialog.close
        app.dispatch(syn(b1, y: 3, x: 1))
        app.dispatch(syn(b1, y: 3, x: 1, evtype: :release))
        expect([b.log, b.drags]).to eq([[], []])
        expect(seen).to eq(%i[press press release])
      end

      it "rende b invisibile senza layout e lo rimostra prima del movimento: pressione e drag solo a on_input" do
        hidden = false
        allow(b).to receive(:visible?).and_wrap_original { |original| !hidden && original.call } # user visible?
        on_first_redraw { hidden = true }
        expect(app.dispatch(syn(b1, y: 2, x: 1))).to be(false)
        hidden = false
        app.dispatch(syn(b1, y: 3, x: 1))
        app.dispatch(syn(b1, y: 3, x: 1, evtype: :release))
        expect([b.log, b.drags]).to eq([[], []])
        expect(seen).to eq(%i[press press release])
      end

      it "il ridisegno di a, che perde il focus, chiude b: la pressione va solo a on_input" do
        once = true
        allow(a).to receive(:redraw).and_wrap_original do |original|
          if once
            once = false
            b.close
          end
          original.call
        end
        expect(app.dispatch(syn(b1, y: 2, x: 1))).to be(false)
        expect(b).to be_closed
        expect(b.log).to eq([])
        expect(seen).to eq(%i[press])
        app.dispatch(syn(b1, y: 2, x: 1))
        app.dispatch(syn(b1, y: 2, x: 1, evtype: :release))
        expect(seen).to eq(%i[press press release])
      end

      describe "il ridisegno di a, che perde il focus, chiude il candidato b di Tab" do
        let!(:c) { probe(size: 2) }

        before do
          once = true
          allow(a).to receive(:redraw).and_wrap_original do |original|
            if once
              once = false
              b.close
            end
            original.call
          end
        end

        it "focus_next restituisce il componente con il focus, non b chiuso" do
          expect(app.focus_next).to equal(c)
          expect(app.focused).to equal(c)
          expect(b).to be_closed
        end

        it "Tab passa il focus e resta consumato" do
          expect(app.dispatch(syn(Notcurses::Key::TAB))).to be(true)
          expect(app.focused).to equal(c)
        end
      end

      [[], [:shift]].each do |modifiers|
        it "Tab #{modifiers.inspect}: resta consumato se il ridisegno di a toglie il focus a tutti" do
          once = true
          allow(a).to receive(:redraw).and_wrap_original do |original|
            if once
              once = false
              app.focus(nil)
            end
            original.call
          end
          expect(app.dispatch(syn(Notcurses::Key::TAB, modifiers: modifiers))).to be(true)
          expect(app.focused).to be_nil
          expect(seen).to eq([]) # Tab does not reach on_input
        end
      end

      it "manda un rilascio e un clic nuovo su a: la cattura nuova di a resta" do
        on_first_redraw do
          app.dispatch(syn(b1, y: 2, x: 1, evtype: :release))
          app.dispatch(syn(b1, y: 0, x: 1))
        end
        drag_on_b
        expect(app.focused).to equal(a)
        expect(a.drags).to eq([[b1, 3]]) # movement of the capture of a, also over b
        expect(a.log).to eq([b1, b1]) # the press and the release
        expect([b.log, b.drags]).to eq([[b1], []]) # b receives only its press
      end
    end

    it "mouse: il movimento non sale ai contenitori se il suo callback manda un rilascio e una pressione nuova " \
       "sullo stesso componente (ICH-658)" do
      b1 = Notcurses::Key::BUTTON1
      box = Notcurses::UI::Container.new(app.root, size: 2)
      a = probe(box, size: 2)
      app.dispatch(syn(b1, y: 0, x: 1))
      allow(box).to receive(:offer_drag).and_return(true) # the container would consume the movement
      once = true
      allow(a).to receive(:offer_drag) do
        if once
          once = false
          app.dispatch(syn(b1, y: 1, x: 1, evtype: :release))
          app.dispatch(syn(b1, y: 1, x: 1)) # a new capture, of the same component
        end
        false
      end
      expect(app.dispatch(syn(b1, y: 1, x: 1))).to be(false)
      expect(box).not_to have_received(:offer_drag)
      expect(app.dispatch(syn(b1, y: 1, x: 1))).to be(true) # the movement of the new capture goes up
    end

    it "mouse: una pressione mandata da un callback del rilascio è un clic nuovo (ICH-457)" do
      b1 = Notcurses::Key::BUTTON1
      a = probe(size: 2)
      b = probe(size: 2)
      app.dispatch(syn(b1, y: 0, x: 1))
      allow(a).to receive(:offer_input).and_wrap_original do |original, input|
        app.dispatch(syn(b1, y: 2, x: 1)) if input.release? # a new press on b
        original.call(input)
      end
      app.dispatch(syn(b1, y: 0, x: 1, evtype: :release))
      expect(b.log).to eq([b1])
      expect(a.drags).to eq([])
      app.dispatch(syn(b1, y: 0, x: 1)) # movement of the new capture, also over a
      expect(b.drags).to eq([[b1, 0]])
      app.dispatch(syn(b1, y: 0, x: 1, evtype: :release))
      expect(b.log).to eq([b1, b1])
    end

    it "mouse: la risalita del drag si ferma se il componente catturato fa cadere la cattura durante la consegna " \
       "(ICH-457)" do
      b1 = Notcurses::Key::BUTTON1
      box = Notcurses::UI::Container.new(app.root, size: 2)
      a = probe(box, size: 2)
      seen = []
      dialog = nil
      app.dispatch(syn(b1, y: 0, x: 1))
      allow(box).to receive(:offer_drag).and_return(true) # the container would consume the movement
      allow(box).to receive(:offer_input).and_return(true) # and the release
      app.on_input { |input| seen << input.evtype }
      allow(a).to receive(:offer_drag) do
        dialog = Notcurses::UI::Dialog.new(app, text: "x") # box stays under the modal window
        false
      end
      expect(app.dispatch(syn(b1, y: 2, x: 1))).to be(false)
      expect(box).not_to have_received(:offer_drag)
      dialog.close
      app.dispatch(syn(b1, y: 2, x: 1, evtype: :release))
      expect(box).not_to have_received(:offer_input)
      expect(seen).to eq(%i[press release])
      # the captured component closes during the release: the release does not go up to the container
      app.dispatch(syn(b1, y: 0, x: 1)) # new click: a does not consume it, box does
      expect(box).to have_received(:offer_input).once
      allow(a).to receive(:offer_input) do
        a.close
        false
      end
      expect(app.dispatch(syn(b1, y: 0, x: 1, evtype: :release))).to be(false)
      expect(box).to have_received(:offer_input).once
      expect(seen).to eq(%i[press release release])
    end

    describe "mouse: il rilascio non sale al contenitore se il suo callback (ICH-457)" do
      let(:b1) { Notcurses::Key::BUTTON1 }
      let(:box) { Notcurses::UI::Container.new(app.root, size: 2) }
      let!(:a) { probe(box, size: 2) }
      let(:seen) { [] }

      before do
        app.dispatch(syn(b1, y: 0, x: 1)) # a captures the drag
        allow(box).to receive(:offer_input).and_return(true) # the container would consume the release
        app.on_input { |input| seen << input.evtype }
      end

      def expect_release_to_on_input
        expect(app.dispatch(syn(b1, y: 0, x: 1, evtype: :release))).to be(false)
        expect(box).not_to have_received(:offer_input)
        expect(seen).to eq(%i[release])
      end

      it "apre un Dialog che resta aperto" do
        dialog = nil
        allow(a).to receive(:offer_input) do
          dialog = Notcurses::UI::Dialog.new(app, text: "x")
          false
        end
        expect_release_to_on_input
        expect(dialog).not_to be_closed
      end

      it "nasconde il componente catturato" do
        allow(a).to receive(:offer_input) do
          a.layout(0, 0)
          false
        end
        expect_release_to_on_input
      end

      it "apre e chiude un Dialog (ICH-659)" do
        allow(a).to receive(:offer_input) do
          Notcurses::UI::Dialog.new(app, text: "x").close
          false
        end
        expect_release_to_on_input
      end

      it "nasconde e rimostra il componente catturato (ICH-659)" do
        allow(a).to receive(:offer_input) do
          a.layout(0, 0)
          app.root.layout(*nc.dims)
          false
        end
        expect_release_to_on_input
        expect(app.component_at(0, 1)).to equal(a)
      end
    end

    it "mouse: una pressione fuori dai componenti non apre una cattura (ICH-457)" do
      b1 = Notcurses::Key::BUTTON1
      a = probe(size: 2)
      seen = []
      app.on_input { |input| seen << input.evtype }
      app.dispatch(syn(b1, y: 24, x: 1)) # outside the rendering area: no component
      app.dispatch(syn(b1, y: 0, x: 1))
      app.dispatch(syn(b1, y: 0, x: 1, evtype: :release))
      expect([a.log, a.drags]).to eq([[], []])
      expect(seen).to eq(%i[press press release])
      app.dispatch(syn(b1, y: 0, x: 1)) # after the release it is a new click
      expect(a.log).to eq([b1])
    end

    it "mouse: sulla console Linux (gpm, senza rilasci) ogni pressione arriva ai componenti (ICH-283)" do
      # name and release of the kernel (termdesc.c:940); VTE and a name with non-UTF-8 bytes are not the console
      {"FBcon 6.12.0" => true, "VT 7.3.3-1-cachyos" => true, "VTE 7603" => false,
       "XTerm \xFF".dup.force_encoding(Encoding::UTF_8) => false}.each do |name, console_linux|
        allow(nc).to receive(:detected_terminal).and_return(name)
        console = described_class.new(nc)
        a = probe(console.root, size: 2)
        b = probe(console.root, size: 2)
        console.dispatch(syn(Notcurses::Key::BUTTON1, y: 0, x: 1)) # gpm sends only presses
        console.dispatch(syn(Notcurses::Key::BUTTON1, y: 2, x: 1))
        expect(console.focused).to equal(console_linux ? b : a), name.inspect
        expect(b.log).to eq(console_linux ? [Notcurses::Key::BUTTON1] : []), name.inspect
        console.close
      end
    end

    it "quando il componente con il focus si nasconde o si chiude, il focus passa al successivo" do
      a = probe(size: 1)
      b = probe(size: 1)
      c = probe(size: 1)
      app.focus(c)
      app.root.layout(2, 80) # c is left without space
      expect(c).not_to be_visible
      expect(app.focused).to equal(a)
      app.root.layout(*nc.dims)
      app.focus(b)
      b.close
      expect(app.focused).to equal(c)
      c.close
      expect(app.focused).to equal(a)
      a.close
      expect(app.focused).to be_nil
    end

    it "chiudere un contenitore con il focus dentro passa il focus fuori dal contenitore" do
      box = Notcurses::UI::Container.new(app.root, size: 2)
      a = probe(box, size: 1)
      probe(box, size: 1)
      c = probe(size: 1)
      expect(app.focused).to equal(a)
      box.close
      expect(app.focused).to equal(c)
    end

    it "un componente il cui disegno solleva alla creazione si chiude senza lasciare tracce (ICH-291)" do
      broken = Class.new(probe_class) do
        class << self
          attr_accessor :last, :dirty
        end

        def initialize(parent, **opts)
          self.class.last = self
          super
        end

        private

        def draw = raise(ArgumentError, "disegno rotto")

        def close_parts = (raise "pulizia rotta" if self.class.dirty)
      end
      a = probe(size: 1)
      expect { broken.new(app.root, size: 1) }.to raise_error(ArgumentError, "disegno rotto")
      expect(broken.last).to be_closed
      expect(app.root.children).to eq([a])
      expect(app.focused).to equal(a)
      expect { app.root.layout(30, 100) }.not_to raise_error
      app.focus(nil)
      expect { broken.new(app.root, size: 1) }.to raise_error(ArgumentError, "disegno rotto")
      expect(app.root.children).to eq([a])
      expect(app.focused).to be_nil
      expect { probe(size: 1) }.not_to raise_error
      box = Notcurses::UI::Container.new(app.root, size: 1)
      broken.dirty = true # an error of the cleanup does not replace the error of the draw
      expect { broken.new(box, size: 1) }.to raise_error(ArgumentError, "disegno rotto")
      expect(broken.last).to be_closed
      expect(box.children).to eq([])
      expect { app.root.layout(30, 100) }.not_to raise_error
    end

    it "il rollback lascia il focus com'era anche se il ridisegno del focus solleva (ICH-291)" do
      shy = Class.new(probe_class) do
        class << self
          attr_accessor :last
        end

        def initialize(parent, **opts)
          self.class.last = self
          super
        end

        private

        def draw = (raise ArgumentError, "disegno con il focus" if focused?)
      end
      a = probe(size: 1)
      app.focus(nil)
      expect { shy.new(app.root, size: 1) }.to raise_error(ArgumentError, "disegno con il focus")
      expect(shy.last).to be_closed
      expect(app.root.children).to eq([a])
      expect(app.focused).to be_nil
      y, x = a.plane.abs_yx
      expect(app.component_at(y + 1, x)).not_to equal(shy.last) # the closed plane is no longer registered
      expect { app.root.layout(30, 100) }.not_to raise_error
    end

    it "il rollback ridà il focus al componente che la creazione aveva nascosto (ICH-291)" do
      broken = Class.new(probe_class) do
        private

        def draw = raise(ArgumentError, "disegno rotto")
      end
      box = Notcurses::UI::Container.new(app.root, size: 1)
      old = Notcurses::UI::TextInput.new(box)
      app.focus(old)
      expect { broken.new(box, size: 1) }.to raise_error(ArgumentError, "disegno rotto")
      expect(old).to be_visible
      expect(app.focused).to equal(old)
      app.dispatch(syn("x".ord))
      expect(old.text).to eq("x")
    end

    it "i widget rifiutano channels con lo sfondo :highcontrast prima di creare il piano (ICH-291)" do
      ui = Notcurses::UI
      bad = 0x3000_0000
      [
        -> { ui::Container.new(app.root, channels: bad) },
        -> { ui::Label.new(app.root, text: "x", channels: bad) },
        -> { ui::Button.new(app.root, "x", channels: bad) {} },
        -> { ui::Button.new(app.root, "x", focused_channels: bad) {} },
        -> { ui::TextInput.new(app.root, channels: bad) },
        -> { ui::TextInput.new(app.root, focused_channels: bad) },
        -> { ui::ListView.new(app.root, channels: bad) },
        -> { ui::ListView.new(app.root, focused_channels: bad) },
        -> { ui::LogView.new(app.root, channels: bad) },
        -> { ui::Dialog.new(app, text: "x", channels: bad) }
      ].each_with_index do |make, i|
        expect { make.call }.to raise_error(ArgumentError, /highcontrast/), "caso #{i}"
      end
      expect(app.root.children).to eq([])
    end

    it "prima del render mette il cursore dove dice il componente con il focus, solo quando cambia" do
      probe(size: 2)
      a = probe(size: 1, cursor: [0, 3])
      b = probe(size: 1)
      app.focus(a)
      calls = []
      allow(nc).to receive(:cursor_enable).and_wrap_original { |m, **kw| calls << [:enable, kw] && m.call(**kw) }
      allow(nc).to receive(:cursor_disable).and_wrap_original { |m| calls << [:disable] && m.call }
      app.post { app.post { app.focus(b) && app.post { app.stop } } }
      expect(app.run).to eq(:stop) # on /dev/null cursor_disable raises ContextError: the App ignores it
      expect(calls).to eq([[:enable, {y: 2, x: 3}], [:disable]])
    end

    # Two resizes during run: the terminal shrinks to 2 rows, then goes back to 24.
    # The block runs in the on_resize handler at 2 rows. Returns the component
    # with the focus seen by the handler, by number of rows.
    def shrink_and_restore
      sizes = [[2, 80], [24, 80]]
      allow(nc).to receive(:refresh) { sizes.shift || [24, 80] }
      seen = {}
      app.on_resize do |rows, _cols|
        seen[rows] = app.focused
        yield if rows == 2 && block_given?
        app.stop if rows == 24
      end
      app.post { Process.kill("WINCH", Process.pid) }
      app.after(0.2) { Process.kill("WINCH", Process.pid) }
      app.after(5) { app.stop }
      app.run
      seen
    end

    [0, 1].each do |index|
      it "un resize che mostra di nuovo i componenti ridà il focus a quello che lo aveva, input #{index} (ICH-292)" do
        Notcurses::UI::Label.new(app.root, text: "x", size: 2)
        inputs = Array.new(2) { Notcurses::UI::TextInput.new(app.root, size: 1) }
        target = inputs[index]
        app.focus(target)
        seen = shrink_and_restore
        expect(seen[2]).to be_nil # all hidden: no focus
        expect(seen[24]).to equal(target) # already before the on_resize handlers
        expect(app.focused).to equal(target)
        app.dispatch(syn("x".ord))
        expect(target.text).to eq("x")
      end
    end

    it "focus(nil) resta dopo un resize (ICH-292)" do
      probe(size: 1)
      app.focus(nil)
      expect(shrink_and_restore[24]).to be_nil
      expect(app.focused).to be_nil
    end

    it "una creazione fallita a terminale piccolo non perde il focus da ridare al resize (ICH-291, ICH-292)" do
      shy = Class.new(probe_class) do
        private

        def draw = (raise ArgumentError, "disegno con il focus" if focused?)
      end
      box = Notcurses::UI::Container.new(app.root, size: 2)
      Notcurses::UI::TextInput.new(app.root, size: 1)
      second = Notcurses::UI::TextInput.new(app.root, size: 1)
      app.focus(second)
      failed = false
      shrink_and_restore do
        shy.new(box, size: 1)
      rescue ArgumentError
        failed = true
      end
      expect(failed).to be(true)
      expect(box.children).to eq([])
      expect(app.focused).to equal(second)
    end

    it "focus(nil) mentre i componenti sono nascosti resta dopo il resize che li mostra (ICH-292)" do
      Notcurses::UI::Label.new(app.root, text: "x", size: 2)
      Notcurses::UI::TextInput.new(app.root, size: 1)
      expect(shrink_and_restore { app.focus(nil) }[24]).to be_nil
      expect(app.focused).to be_nil
    end

    it "se il componente che ha perso il focus si chiude, il resize lo dà al primo candidato visibile (ICH-292)" do
      Notcurses::UI::Label.new(app.root, text: "x", size: 2)
      a = Notcurses::UI::TextInput.new(app.root, size: 1)
      b = Notcurses::UI::TextInput.new(app.root, size: 1)
      app.focus(a)
      expect(shrink_and_restore { a.close }[24]).to equal(b)
    end

    it "un componente creato nascosto prende il focus quando il resize lo mostra (ICH-461)" do
      Notcurses::UI::Label.new(app.root, text: "x", size: 2)
      hidden = nil
      seen = shrink_and_restore { hidden = Notcurses::UI::TextInput.new(app.root, size: 1) }
      expect(seen[2]).to be_nil # created without space: no focus
      expect(seen[24]).to equal(hidden)
    end

    it "se il componente con il focus si chiude e il layout mostra un fratello nascosto, il fratello prende il focus (ICH-461)" do
      big = probe(size: 24)
      sibling = probe(size: 3)
      expect([app.focused, sibling.visible?]).to eq([big, false])
      big.close
      expect(sibling).to be_visible
      expect(app.focused).to equal(sibling)
    end

    it "il focus perso per un layout senza resize torna al componente che lo aveva quando torna visibile (ICH-461)" do
      first = probe
      other = probe
      app.focus(other)
      filler = probe(focusable: false, size: 24) # takes all the rows: first and other are hidden
      expect(app.focused).to be_nil
      filler.close
      expect([first, other]).to all(be_visible)
      expect(app.focused).to equal(other) # not the first candidate
    end

    it "dopo un layout senza resize torna il focus di prima, non quello passato di mano durante il layout (ICH-461)" do
      a = probe
      b = probe
      c = probe
      app.focus(b)
      filler = probe(focusable: false, size: nc.dims.first) # b loses the focus, c takes it and is hidden right after
      expect([a, b, c].map(&:visible?)).to eq([false, false, false])
      expect(app.focused).to be_nil
      filler.close
      expect(app.focused).to equal(b)
    end

    it "focus(nil) resta dopo la chiusura di un componente che mostra un fratello nascosto (ICH-461)" do
      big = probe(size: 24)
      sibling = probe(size: 3)
      app.focus(nil)
      big.close
      expect(sibling).to be_visible
      expect(app.focused).to be_nil
    end

    it "la scelta del focus non chiede focusable? al componente che si chiude: il fratello mostrato lo prende (ICH-461)" do
      fickle = Class.new do
        include Notcurses::UI::Component

        def initialize(parent, rows)
          @alive = true
          attach_component!(parent, size: rows, weight: nil)
        end

        def focusable? = @alive || raise("focusable? dopo la chiusura")

        private

        def close_parts = (@alive = false)
      end
      wide = fickle.new(app.root, nc.dims.first) # all the rows: the sibling is hidden
      sibling = probe(size: 1, consume: true)
      expect([app.focused, sibling.visible?]).to eq([wide, false])
      expect { wide.close }.not_to raise_error
      expect(app.focused).to equal(sibling)
      expect(app.dispatch(syn(Notcurses::Key::ENTER))).to be(true)
      expect(sibling.log).to eq([Notcurses::Key::ENTER])
    end

    it "se la scelta del focus solleva in un resize, il resize dopo ridà il focus al componente che lo aveva (ICH-292)" do
      flaky = Class.new do
        include Notcurses::UI::Component

        attr_accessor :armed

        def initialize(parent) = attach_component!(parent, size: 1, weight: nil)

        def focusable?
          return true unless armed

          self.armed = false # raises only once
          raise "focusable? rotto"
        end
      end
      first = flaky.new(app.root)
      second = probe(size: 1)
      app.focus(second)
      first.armed = true
      expect { app.send(:resized, 1, 80) }.to raise_error(RuntimeError, "focusable? rotto") # second is hidden
      expect([second.visible?, app.focused]).to eq([false, nil])
      app.send(:resized, 24, 80)
      expect(app.focused).to equal(second) # not the first candidate
    end

    it "se la scelta del focus solleva a metà di un resize, il resize dopo ridà il focus al componente di prima (ICH-461)" do
      second_ask = Class.new do
        include Notcurses::UI::Component

        attr_accessor :asks # nil: not armed; then counts the questions and raises at the second one

        def initialize(parent) = attach_component!(parent, size: 1, weight: nil)

        def focusable?
          return true unless asks

          self.asks += 1
          raise "focusable? rotto" if asks == 2

          true
        end
      end
      box = Notcurses::UI::Container.new(app.root, border: true, size: 5)
      a = probe(box, size: 1)
      probe(box, size: 1)
      c = second_ask.new(box)
      app.focus(a)
      c.asks = 0
      # two rows with the border: a is hidden and the focus passes to b; b is hidden and the choice raises
      expect { app.send(:resized, 2, 80) }.to raise_error(RuntimeError, "focusable? rotto")
      expect(app.focused).to be_nil
      c.asks = nil
      app.send(:resized, 24, 80)
      expect(app.focused).to equal(a) # not b, which had the focus only during the resize
    end

    # Random test with the invariants of the focus: creations, closes (also with
    # an error), resize, focus, focus(nil), Tab, opening and closing of a
    # Dialog. The test keeps the state of the explicit focus(nil) by itself: a
    # stack, because a Dialog remembers it and restores it when it closes.
    it "test casuale: il focus segue le regole dopo ogni operazione (ICH-459, ICH-460, ICH-461)" do
      ui = Notcurses::UI
      fragile = Class.new(probe_class) do
        private

        def close_parts = raise("chiusura rotta")
      end
      tree = ->(c) { [c, *(c.is_a?(ui::Container) ? c.children.flat_map { |k| tree.call(k) } : [])] }
      size = [24, 80]
      allow(nc).to receive(:dims) { size }
      rng = Random.new(461)
      150.times do |run|
        ui_app = described_class.new(nc)
        dialogs = []
        off = [false] # explicit focus(nil) of the active root; a Dialog adds one
        25.times do |step|
          top = dialogs.last || ui_app.root
          op = %i[create create create close resize resize nil focus tab dialog esc under].sample(random: rng)
          off_before = off.last
          case op
          when :create
            host = tree.call(ui_app.root).select { |c| c.is_a?(ui::Container) && !c.is_a?(ui::Dialog) }.sample(random: rng)
            layout = rng.rand(2).zero? ? {size: rng.rand(1..6)} : {weight: rng.rand(1..3)}
            case rng.rand(4)
            when 0 then probe(host, **layout)
            when 1 then probe(host, focusable: false, **layout)
            when 2 then ui::Container.new(host, direction: %i[vertical horizontal].sample(random: rng), **layout)
            else fragile.new(host, **layout)
            end
          when :close
            victim = tree.call(ui_app.root).drop(1).sample(random: rng)
            if victim
              family = tree.call(victim)
              begin
                victim.close
              rescue RuntimeError
                nil # a fragile one raises: the others are closed anyway (ICH-459)
              end
              expect(family).to all(be_closed), "run #{run}, passo #{step}"
            end
          when :resize
            size = [rng.rand(1..30), rng.rand(1..90)]
            ui_app.send(:resized, *size)
          when :nil
            ui_app.focus(nil)
            off[-1] = true
          when :focus
            target = tree.call(top).select { |c| c.focusable? && c.visible? }.sample(random: rng)
            ui_app.focus(target) if target
          when :tab
            ui_app.focus_next
          when :dialog
            next if dialogs.size >= 2

            buttons = Array.new(rng.rand(1..3)) { |i| %w[No Sì Annulla][i] }
            dialogs << ui::Dialog.new(ui_app, text: "Sicuro?", buttons: buttons)
            off << false
          when :esc
            next if dialogs.empty?

            ui_app.dispatch(syn(Notcurses::Key::ESC))
            dialogs.pop
            off.pop
          when :under # closes the dialog under the top one: the focus does not change
            next if dialogs.size < 2

            kept = ui_app.focused
            dialogs.shift.close
            off.delete_at(1) # the top dialog returns to where the closed one returned
            expect(ui_app.focused).to equal(kept), "run #{run}, passo #{step}, under"
          end
          top = dialogs.last || ui_app.root
          focused = ui_app.focused
          where = "run #{run}, passo #{step}, #{op}"
          if focused
            expect([focused.closed?, focused.visible?, focused.focusable?]).to eq([false, true, true]), where
            expect(tree.call(top)).to include(focused), where
          end
          expect(focused).to be_nil, where if off_before && %i[close resize].include?(op) # focus(nil) stays
          expect(focused).to be_nil, where if op == :esc && off.last # the dialog restores the focus(nil)
          candidates = tree.call(top).select { |c| c.focusable? && c.visible? }
          expect(focused).not_to be_nil, where unless off.last || candidates.empty?
          off[-1] = false if focused # a non-nil focus closes the explicit focus(nil)
          expect(tree.call(ui_app.root)).to all(satisfy { |c| !c.closed? }), where
          dialogs.each do |dialog|
            row = dialog.children.last
            next unless row.visible? && row.plane.dim_x >= row.children.size

            expect(row.children).to all(be_visible), "#{where}: pulsanti del Dialog (ICH-460)"
          end
        end
        begin
          ui_app.close
        rescue RuntimeError
          nil # a fragile one that is still open raises: App#close closes anyway
        end
        expect(ui_app).to be_closed
      end
    end

    it "resize: root prende le nuove dimensioni prima degli handler di on_resize" do
      seen = nil
      app.on_resize do |rows, cols|
        seen = [rows, cols, app.root.plane.dims]
        app.stop
      end
      app.after(0.05) do
        allow(nc).to receive(:refresh).and_return([30, 100])
        Process.kill("WINCH", Process.pid)
      end
      app.after(5) { app.stop }
      expect(app.run).to eq(:stop)
      expect(seen).to eq([30, 100, [30, 100]])
    end

    it "close chiude tutti i componenti ed è idempotente; dopo, run e i componenti nuovi falliscono" do
      a = probe(size: 1)
      box = Notcurses::UI::Container.new(app.root, size: 2)
      b = probe(box, size: 1)
      root = app.root
      expect(app.close).to be_nil
      expect(app.close).to be_nil
      expect(app).to be_closed
      expect([root, a, box, b]).to all(be_closed)
      expect(app.focused).to be_nil
      expect { app.run }.to raise_error(Notcurses::ClosedError)
      expect { probe(size: 1) }.to raise_error(Notcurses::ClosedError)
      expect { described_class.new(:nc) }.to raise_error(TypeError)
    end

    it "close dentro run ferma il ciclo alla fine del giro" do
      ran = []
      app.post { app.close }
      app.post { ran << :stesso_giro }
      app.after(5) { ran << :timeout }
      expect(app.run).to eq(:stop)
      expect(ran).to eq([]) # stop does not deliver other events
      expect(app).to be_closed
    end
  end

  context "con un contesto proprio" do
    it "Context#close chiude l'App e i suoi componenti" do
      app = nil
      component = nil
      NcHelpers.open_context do |c|
        app = described_class.new(c)
        component = probe_class.new(app.root, size: 1)
      end
      expect(app).to be_closed
      expect(component).to be_closed
      expect { described_class.new(app.context) }.to raise_error(Notcurses::ClosedError)
    end
  end
end
