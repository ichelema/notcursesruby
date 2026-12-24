# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

RSpec.describe Notcurses::Palette do
  include_context "with a notcurses context"

  it "copies the palette of the context (without a tty all the entries are 0)" do
    pal = described_class.new(nc)
    expect(pal.size).to eq(256)
    expect(pal.context).to equal(nc)
    expect(pal.to_a.size).to eq(256)
    expect(pal[0]).to eq(0)
    pal.close
  end

  it "sets and reads the entries" do
    pal = nc.palette
    pal[1] = 0x123456
    expect(pal[1]).to eq(0x123456)
    expect(pal.rgb(1)).to eq([0x12, 0x34, 0x56])
    expect(pal.set_rgb(2, 255, 128, 0)).to equal(pal)
    expect(pal[2]).to eq(0xff8000)
    expect(pal.rgb(2)).to eq([255, 128, 0])
    pal.close
  end

  it "rejects indexes and components outside the range (the C code accepts 256: heap overflow)" do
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

  it "use installs the palette (xterm-256color can change the colors)" do
    pal = nc.palette
    pal.set_rgb(3, 1, 2, 3)
    expect(pal.use).to equal(pal)
    # a new copy of the palette of the context sees the entry; no other example reads entry 3
    expect(described_class.open(nc) { |p| p.rgb(3) }).to eq([1, 2, 3])
    nc.render
    pal.close
  end

  it "close is idempotent; after close the methods raise ClosedError; open with a block" do
    pal = nc.palette
    expect(pal.close).to be_nil
    expect(pal.free).to be_nil
    expect(pal).to be_closed
    expect { pal[0] }.to raise_error(Notcurses::ClosedError)
    expect { pal.use }.to raise_error(Notcurses::ClosedError)
    value = described_class.open(nc) { |p| p.size }
    expect(value).to eq(256)
  end

  it "rejects a context that is not valid" do
    expect { described_class.new(:nc) }.to raise_error(TypeError)
  end

  # ICH-789: context.is_a?(Context), context.to_ptr and context.class are code of the argument; an object that claims to
  # be a Context reaches ncpalette_new with its pointer (SIGSEGV if it is not valid).
  describe "user objects (ICH-789)" do
    it "new rejects a fake context without calling its methods or reaching the C code" do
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
      expect { described_class.new(fake) }.to raise_error(TypeError, /context must be Notcurses::Context, not /)
      expect(fake.calls).to be_empty
    end

    it "new rejects an object that claims to be a Context without calling its methods" do
      liar = NcHelpers::Hostile.new(is_a?: true)
      expect { described_class.new(liar) }
        .to raise_error(TypeError, "context must be Notcurses::Context, not NcHelpers::Hostile")
      expect(liar.calls).to be_empty
    end

    it "use reads the pointer of the context from the ivar without calling a redefined to_ptr" do
      ctx = Class.new(Notcurses::Context).allocate
      ctx.instance_variable_set(:@ptr, nc.to_ptr)
      ctx.instance_variable_set(:@seen, [])
      ctx.singleton_class.module_eval("def to_ptr\n  @seen << :to_ptr\n  raise 'to_ptr of the context'\nend", __FILE__, __LINE__)
      pal = described_class.new(ctx)
      expect(pal.use).to equal(pal)
      expect(ctx.instance_variable_get(:@seen)).to be_empty
    ensure
      pal&.close
    end
  end
end
