# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

RSpec.describe Notcurses::Palette do
  include_context "con un contesto notcurses"

  it "copia la palette del contesto (senza tty tutte le voci sono 0)" do
    pal = described_class.new(nc)
    expect(pal.size).to eq(256)
    expect(pal.context).to equal(nc)
    expect(pal.to_a.size).to eq(256)
    expect(pal[0]).to eq(0)
    pal.close
  end

  it "imposta e legge le voci" do
    pal = nc.palette
    pal[1] = 0x123456
    expect(pal[1]).to eq(0x123456)
    expect(pal.rgb(1)).to eq([0x12, 0x34, 0x56])
    expect(pal.set_rgb(2, 255, 128, 0)).to equal(pal)
    expect(pal[2]).to eq(0xff8000)
    expect(pal.rgb(2)).to eq([255, 128, 0])
    pal.close
  end

  it "rifiuta indici e componenti fuori intervallo (il C accetta 256: heap overflow)" do
    pal = nc.palette
    expect { pal[256] }.to raise_error(ArgumentError)
    expect { pal[-1] }.to raise_error(ArgumentError)
    expect { pal[256] = 0 }.to raise_error(ArgumentError)
    expect { pal[0] = 0x1000000 }.to raise_error(ArgumentError)
    expect { pal.set_rgb(256, 0, 0, 0) }.to raise_error(ArgumentError)
    expect { pal.set_rgb(0, 256, 0, 0) }.to raise_error(ArgumentError)
    expect { pal.rgb(256) }.to raise_error(ArgumentError)
    expect { pal["1"] }.to raise_error(TypeError)
    pal.close
  end

  it "use installa la palette (xterm-256color può cambiare i colori)" do
    pal = nc.palette
    pal.set_rgb(3, 1, 2, 3)
    expect(pal.use).to equal(pal)
    # una copia nuova della palette del contesto vede la voce; nessun altro esempio legge la voce 3
    expect(described_class.open(nc) { |p| p.rgb(3) }).to eq([1, 2, 3])
    nc.render
    pal.close
  end

  it "close è idempotente; dopo close i metodi sollevano ClosedError; open con un blocco" do
    pal = nc.palette
    expect(pal.close).to be_nil
    expect(pal.free).to be_nil
    expect(pal).to be_closed
    expect { pal[0] }.to raise_error(Notcurses::ClosedError)
    expect { pal.use }.to raise_error(Notcurses::ClosedError)
    value = described_class.open(nc) { |p| p.size }
    expect(value).to eq(256)
  end

  it "rifiuta un contesto non valido" do
    expect { described_class.new(:nc) }.to raise_error(TypeError)
  end

  # ICH-789: context.is_a?(Context), context.to_ptr e context.class sono codice dell'argomento; un oggetto che
  # si dichiara Context arriva a ncpalette_new con il suo puntatore (SIGSEGV se invalido).
  describe "oggetti dell'utente (ICH-789)" do
    it "new rifiuta un contesto finto senza chiamarne i metodi né arrivare al C" do
      fake_class = Class.new do
        attr_reader :calls

        def initialize(ptr)
          @ptr = ptr
          @calls = []
        end

        def is_a?(klass)
          @calls << [:is_a?, klass]
          klass == Notcurses::Context || super
        end

        def to_ptr
          @calls << :to_ptr
          @ptr
        end

        def class
          @calls << :class
          super
        end
      end
      fake = fake_class.new(nc.to_ptr)
      expect(Notcurses::FFI).not_to receive(:ncpalette_new)
      expect { described_class.new(fake) }.to raise_error(TypeError, /context deve essere Notcurses::Context, non /)
      expect(fake.calls).to be_empty
    end

    it "new rifiuta un oggetto che si dichiara Context senza chiamarne i metodi" do
      liar = NcHelpers::Hostile.new(is_a?: true)
      expect { described_class.new(liar) }
        .to raise_error(TypeError, "context deve essere Notcurses::Context, non NcHelpers::Hostile")
      expect(liar.calls).to be_empty
    end

    it "use legge il puntatore del contesto dall'ivar senza chiamare un to_ptr ridefinito" do
      ctx = Class.new(Notcurses::Context).allocate
      ctx.instance_variable_set(:@ptr, nc.to_ptr)
      ctx.instance_variable_set(:@seen, [])
      ctx.singleton_class.module_eval("def to_ptr\n  @seen << :to_ptr\n  raise 'to_ptr del contesto'\nend", __FILE__, __LINE__)
      pal = described_class.new(ctx)
      expect(pal.use).to equal(pal)
      expect(ctx.instance_variable_get(:@seen)).to be_empty
    ensure
      pal&.close
    end
  end
end
