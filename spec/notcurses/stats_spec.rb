# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

RSpec.describe Notcurses::Stats do
  include_context "with a notcurses context"

  it "copies all the fields into a frozen object" do
    nc.render
    stats = nc.stats
    expect(stats).to be_frozen
    expect(stats.to_h.keys).to eq(described_class::FIELDS)
    expect(stats.renders).to be >= 1
    expect(stats.planes).to be >= 1
    expect(stats.render_min_ns).to be_a(Integer)
    expect(stats).to eq(described_class.new(stats_struct(stats)))
    expect(stats.hash).to eq(described_class.new(stats_struct(stats)).hash)
    expect(stats.inspect).to include("renders=")
  end

  it "reset_stats returns the previous values and resets the cumulative ones" do
    nc.render
    before = nc.reset_stats
    after = nc.stats
    expect(before.renders).to be >= 1
    expect(after.renders).to eq(0)
    # until there are samples the C code puts 1 << 62 in the minimums: the wrapper returns nil
    expect(after.render_min_ns).to be_nil
    expect(after.raster_min_bytes).to be_nil
    expect(after.raster_min_ns).to be_nil
    expect(after.writeout_min_ns).to be_nil
    expect(after.planes).to eq(before.planes)
  end

  it "rejects a struct of the wrong type" do
    expect { described_class.new(:x) }.to raise_error(TypeError)
  end

  it "accountname, hostname and osversion return UTF-8 strings" do
    %i[accountname hostname osversion].each do |m|
      value = Notcurses.public_send(m)
      expect(value).to be_a(String).or be_nil
      expect(value.encoding).to eq(Encoding::UTF_8) if value
    end
    # macOS: fixed prefix "macOS" (util.c:100-108); elsewhere the sysname of
    # uname
    expect(Notcurses.osversion).to start_with(::FFI::Platform.mac? ? "macOS" : "Linux")
  end

  it "accountname replaces with U+FFFD the bytes of LOGNAME that are not UTF-8" do
    old = ENV.fetch("LOGNAME", nil)
    ENV["LOGNAME"] = "Jos\xE9".b # Latin-1 name
    name = Notcurses.accountname
    expect(name).to eq("Jos�")
    expect(name).to be_valid_encoding
  ensure
    ENV["LOGNAME"] = old
  end

  it "take_string replaces the bytes that are not UTF-8 and leaves the valid text unchanged" do
    expect(Notcurses::Util.take_string(Notcurses::FFI.strdup("a\xFFb".b))).to eq("a�b")
    expect(Notcurses::Util.take_string(Notcurses::FFI.strdup("kitty 0.35.2"))).to eq("kitty 0.35.2")
  end

  # ICH-789: Stats.collect called context.to_ptr without a check: any object with to_ptr reached
  # notcurses_stats_alloc/notcurses_stats (SIGSEGV with an invalid pointer). The checks and the messages must not call
  # methods of the argument.
  describe "user objects (ICH-789)" do
    it "collect rejects a fake context without calling its methods or reaching the C code" do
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
      expect(Notcurses::FFI).not_to receive(:notcurses_stats_alloc)
      expect { described_class.collect(fake, reset: false) }
        .to raise_error(TypeError, /context must be Notcurses::Context, not /)
      expect(fake.calls).to be_empty
    end

    it "collect rejects an object that claims to be a Context without calling its methods" do
      liar = NcHelpers::Hostile.new(is_a?: true)
      expect { described_class.collect(liar, reset: false) }
        .to raise_error(TypeError, "context must be Notcurses::Context, not NcHelpers::Hostile")
      expect(liar.calls).to be_empty
    end

    it "new rejects an object that claims to be an NcStats without calling its methods" do
      liar = NcHelpers::Hostile.new(is_a?: true)
      expect { described_class.new(liar) }
        .to raise_error(TypeError, "st must be Notcurses::FFI::NcStats, not NcHelpers::Hostile")
      expect(liar.calls).to be_empty
    end

    it "== rejects an object that claims to be a Stats without calling its methods" do
      liar = NcHelpers::Hostile.new(is_a?: true)
      expect(nc.stats == liar).to be(false)
      expect(liar.calls).to be_empty
    end
  end

  # Struct ncstats with the values of stats (to test the constructor).
  def stats_struct(stats)
    st = Notcurses::FFI::NcStats.new
    stats.to_h.each { |k, v| st[k] = v.nil? ? 1 << 62 : v }
    st
  end
end
