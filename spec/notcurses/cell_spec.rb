# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

RSpec.describe Notcurses::Cell do
  let(:red) { Notcurses::Channels.rgb(255, 0, 0, 0, 0, 0) }

  describe "Ruby value" do
    it "defaults to a space, no style, default colors" do
      cell = described_class.new
      expect([cell.egc, cell.styles, cell.channels, cell.width]).to eq([" ", [], Notcurses::Channels.new, 1])
      expect(cell).to be_frozen
      expect(cell.egc).to be_frozen
      expect(cell.styles).to be_frozen
      expect(cell).not_to be_wide
      expect(cell).not_to be_empty
    end

    it "accepts a grapheme cluster, a codepoint, styles and colors in several forms" do
      expect(described_class.new(egc: "漢").width).to eq(2)
      expect(described_class.new(egc: "漢")).to be_wide
      expect(described_class.new(egc: 0x41).egc).to eq("A")
      expect(described_class.new(egc: "e\u0301").width).to eq(1)
      astronaut = "\u{1F469}\u200D\u{1F680}"
      expect(described_class.new(egc: astronaut).egc).to eq(astronaut)
      empty = described_class.new(egc: "")
      expect([empty.width, empty]).to match([0, be_empty])
      expect(described_class.new(egc: "a", styles: :bold).styles).to eq([:bold])
      expect(described_class.new(egc: "a", styles: %i[bold italic]).styles).to contain_exactly(:bold, :italic)
      expect(described_class.new(egc: "a", styles: Notcurses::FFI::NCSTYLE_UNDERLINE).styles).to eq([:underline])
      expect(described_class.new(egc: "a", channels: red).channels).to eq(red)
      expect(described_class.new(egc: "a", channels: red.value).channels).to eq(red)
    end

    it "clears the service bits of the channels" do
      expect(described_class.new(egc: "a", channels: 0xffff_ffff_ffff_ffff).channels.value).to eq(0x78ff_ffff_78ff_ffff)
    end

    it "rejects several graphemes, control characters and text that is not valid" do
      expect { described_class.new(egc: "ab") }.to raise_error(ArgumentError)
      expect { described_class.new(egc: "\n") }.to raise_error(ArgumentError)
      expect { described_class.new(egc: "\t") }.to raise_error(ArgumentError)
      expect { described_class.new(egc: "\u0085") }.to raise_error(ArgumentError)
      expect { described_class.new(egc: "\xff".b) }.to raise_error(ArgumentError)
      expect { described_class.new(egc: "\0") }.to raise_error(ArgumentError)
      expect { described_class.new(egc: :a) }.to raise_error(TypeError)
      expect { described_class.new(egc: 0xD800) }.to raise_error(RangeError)
      expect { described_class.new(egc: "a", styles: :blink) }.to raise_error(ArgumentError)
      expect { described_class.new(egc: "a", channels: "x") }.to raise_error(TypeError)
    end

    it "==, eql?, hash, with, to_s and inspect" do
      a = described_class.new(egc: "x", styles: :bold, channels: red)
      b = described_class.new(egc: "x", styles: [:bold], channels: red.value)
      expect(a).to eq(b)
      expect(a).to eql(b)
      expect(a.hash).to eq(b.hash)
      expect({a => 1}[b]).to eq(1)
      expect(a).not_to eq(described_class.new(egc: "x"))
      expect(a.with(egc: "y")).to eq(described_class.new(egc: "y", styles: :bold, channels: red))
      expect(a.with(styles: []).styles).to eq([])
      expect(a.to_s).to eq("x")
      expect(a.inspect).to include('egc="x"', "width=1", ":bold")
    end
  end

  describe "with a plane" do
    include_context "with a notcurses context"

    it "a Cell written with putc comes back equal from Plane#at, also with an EGC of more than 4 bytes" do
      nc.stdplane.create_child(rows: 1, cols: 10) do |p|
        cell = described_class.new(egc: "\u{1F469}\u200D\u{1F680}", styles: :italic, channels: red)
        expect(p.putc(cell, y: 0, x: 0)).to eq(2)
        read = p.at(y: 0, x: 0)
        expect(read).to eq(cell)
        expect(read.width).to eq(2)
        expect(p.at(y: 0, x: 1)).to eq(cell) # right half: the glyph of the left half
        p.erase
        expect(p.at(y: 0, x: 0).egc).to eq(p.base.egc)
      end
    end

    # ICH-586: notcurses counts a lone regional indicator as 1 column wide, Ghostty and Kitty draw it 2 columns wide,
    # and the text after it shifts on the screen
    it "Cell.new rejects a lone regional indicator and accepts the flag" do
      expect { described_class.new(egc: "\u{1F1EE}") }.to raise_error(ArgumentError, /lone regional indicator/)
      expect(described_class.new(egc: "\u{1F1EE}\u{1F1F9}").egc).to eq("\u{1F1EE}\u{1F1F9}")
    end

    it "raises CellError when notcurses splits the grapheme (flags)" do
      nc.stdplane.create_child(rows: 1, cols: 10) do |p|
        flag = described_class.new(egc: "\u{1F1EE}\u{1F1F9}")
        expect { p.putc(flag, y: 0, x: 0) }.to raise_error(Notcurses::CellError)
        expect(p.contents).to eq("")
      end
    end

    # ICH-217: notcurses 3.0.18 splits into several characters some graphemes that are a single one for Ruby. Cell.new
    # has no plane and accepts them; the writes with a Cell raise CellError with the reason and with what to use
    # (before: "notcurses does not accept ... as a single character", without alternatives).
    describe "graphemes that notcurses splits (ICH-217)" do
      let(:split) do
        {flag: "\u{1F1EE}\u{1F1F9}", # two regional indicators, each 1 column wide
         ksha: "क\u094Dष", # Devanagari conjunct: "क्" and "ष", each 1 column wide
         jamo: "한", # Hangul with LVT jamo: "하" and U+11AB, 0 columns wide
         keycap: "1\uFE0F\u20E3"} # "1️" and U+20E3, width 0
      end

      # Before Unicode 15.1 (Ruby 3.x) Ruby also splits the conjunct into two graphemes (rule GB9c is missing): Cell.new
      # already rejects it with ArgumentError, like notcurses, and there is no difference to explain.
      let(:ruby_conjunct) { split[:ksha].grapheme_clusters.size == 1 }
      let(:divided) { ruby_conjunct ? split : split.except(:ksha) }

      def message_for(name, egc)
        case name
        # ICH-586: Ghostty 1.4 and Kitty 0.51 draw the flag 2 columns wide, like notcurses (before, the message said
        # that many terminals draw it wider: only ncvt without mode 2027 did that)
        when :flag, :ksha then /splits #{Regexp.escape(egc.inspect)} into 2 characters .*use Plane#putstr(?!.*wide)/
        when :jamo then /#{Regexp.escape(egc.inspect)}.*is 0 columns wide.*Plane#putstr.*composed form "\u{D55C}"/
        else /#{Regexp.escape(egc.inspect)}.*0 columns wide.*Plane#putstr/
        end
      end

      it "Cell.new accepts them with the rules of Ruby" do
        divided.each_value do |egc|
          cell = described_class.new(egc: egc)
          expect([cell.egc, cell.width]).to eq([egc, Notcurses.strwidth(egc)])
        end
        expect { described_class.new(egc: split[:ksha]) }.to raise_error(ArgumentError, /grapheme/) unless ruby_conjunct
      end

      it "putc and set_base raise a CellError that names the grapheme and points to Plane#putstr" do
        nc.stdplane.create_child(rows: 1, cols: 10) do |p|
          divided.each do |name, egc|
            cell = described_class.new(egc: egc)
            expect { p.putc(cell, y: 0, x: 0) }.to raise_error(Notcurses::CellError, message_for(name, egc)), name.to_s
            # before: set_base kept the first piece ("🇮", "하", "क्", "1️") without an error
            expect { p.set_base(egc: egc) }.to raise_error(Notcurses::CellError, message_for(name, egc)), name.to_s
          end
          expect([p.contents, p.base.egc]).to eq(["", ""])
        end
      end

      it "the lines, the fill, the box and the gradient raise CellError for the keycap (1 column wide)" do
        nc.stdplane.create_child(rows: 3, cols: 6) do |p|
          keycap = split[:keycap]
          cell = described_class.new(egc: keycap)
          writes = {
            hline: -> { p.hline(cell, 2, y: 0, x: 0) },
            vline: -> { p.vline(cell, 2, y: 0, x: 0) },
            polyfill: -> { p.polyfill(cell, y: 0, x: 0) },
            box: -> { p.box(3, 3, y: 0, x: 0, set: [cell] * 6) },
            gradient: -> { p.gradient(keycap, 0, 0, 0, 0, rows: 1, cols: 2) }
          }
          writes.each do |name, write|
            expect { write.call }.to raise_error(Notcurses::CellError, message_for(:keycap, keycap)), name.to_s
          end
          expect(p.contents).to eq("")
        end
      end

      it "Plane#putegc raises CellError for flag and conjunct, ArgumentError for a piece of width 0" do
        nc.stdplane.create_child(rows: 1, cols: 10) do |p|
          (divided.keys & %i[flag ksha]).each do |name|
            expect { p.putegc(split[name], y: 0, x: 0) }.to raise_error(Notcurses::CellError, message_for(name, split[name]))
          end
          expect { p.putegc(split[:ksha], y: 0, x: 0) }.to raise_error(ArgumentError, /grapheme/) unless ruby_conjunct
          %i[jamo keycap].each do |name|
            expect { p.putegc(split[name], y: 0, x: 0) }.to raise_error(ArgumentError, /zero-width/)
          end
          expect(p.contents).to eq("")
        end
      end

      it "Plane#putstr writes flag and conjunct in two cells and rejects the graphemes with a piece of width 0" do
        nc.stdplane.create_child(rows: 1, cols: 10) do |p|
          {flag: ["\u{1F1EE}", "\u{1F1F9}"], ksha: ["क\u094D", "ष"]}.each do |name, pieces|
            p.erase
            expect(p.putstr(split[name], y: 0, x: 0)).to eq(2)
            expect([p.contents, p.at(y: 0, x: 0).egc, p.at(y: 0, x: 1).egc]).to eq([split[name], *pieces]), name.to_s
          end
          p.erase
          %i[jamo keycap].each do |name|
            expect { p.putstr(split[name], y: 0, x: 0) }.to raise_error(ArgumentError, /zero-width/), name.to_s
          end
          expect(p.contents).to eq("")
          composed = described_class.new(egc: split[:jamo].unicode_normalize(:nfc))
          expect(p.putc(composed, y: 0, x: 0)).to eq(2)
          expect(p.at(y: 0, x: 0)).to eq(composed)
        end
      end
    end

    it "Plane#base returns a Cell with the width of the C code" do
      nc.stdplane.create_child(rows: 1, cols: 3) do |p|
        p.set_base(egc: "漢", styles: :bold, channels: red)
        base = p.base
        expect(base).to eq(described_class.new(egc: "漢", styles: :bold, channels: red))
        expect(base.width).to eq(2)
      end
    end

    it 'Plane#set_base rejects TAB and "\n" like Cell.new: the TAB would go out raw to the terminal' do
      nc.stdplane.create_child(rows: 1, cols: 3) do |p|
        expect { p.set_base(egc: "\t") }.to raise_error(ArgumentError, /control/)
        expect { p.set_base(egc: "\n") }.to raise_error(ArgumentError, /control/)
        expect(p.base).to be_empty
      end
    end
  end

  # ICH-789: the message of Cell.egc_with_graphemes! shows the original bytes of the String passed (bound
  # String#inspect), not the UTF-8 copy of Util.string!, without calling inspect of a subclass.
  describe "messages with the original bytes (ICH-789)" do
    it "egc! shows the original BINARY bytes" do
      expect { Notcurses::Cell.egc!("\u00e9\t".b) }
        .to raise_error(ArgumentError, 'egc = "\xC3\xA9\t" contains more than one grapheme cluster')
    end

    it "egc! shows the original ISO-8859-1 bytes" do
      text = "\u00e9\t".encode(Encoding::ISO_8859_1)
      expect { Notcurses::Cell.egc!(text) }
        .to raise_error(ArgumentError, 'egc = "\xE9\t" contains more than one grapheme cluster')
    end

    it "egc! does not call inspect of a subclass of String" do
      text = NcHelpers::RecordingString.new("\u00e9\t".b)
      expect { Notcurses::Cell.egc!(text) }
        .to raise_error(ArgumentError, 'egc = "\xC3\xA9\t" contains more than one grapheme cluster')
      expect(text.calls).to be_empty
    end
  end

  # ICH-789: a user Cell (a subclass or one with singleton methods) must be converted into an exact Cell before the read
  # of the pointer, by reading the validated ivars: its methods can close the plane.
  # Finding 6 of the review of PR #98 (ICH-789): == asked the argument for is_a? and the fields
  it "== rejects an object that claims to be a Cell without calling its methods (ICH-789)" do
    liar = NcHelpers::Hostile.new(is_a?: true)
    expect(described_class.new(egc: "x") == liar).to be(false)
    expect(liar.calls).to be_empty
  end

  describe "own! (ICH-789)" do
    let(:cell) { described_class.new(egc: "é", styles: :bold, channels: red) }

    it "returns the same instance for a plain Cell" do
      expect(described_class.own!(cell)).to equal(cell)
    end

    it "creates an exact Cell from a subclass without calling its redefined methods" do
      evil_class = Class.new(described_class) do
        def initialize(...)
          @calls = []
          super
        end

        module_eval(%i[egc width styles channels load_into].map do |name|
          "def #{name}(...)\n  @calls << #{name.inspect}\n  super\nend\n"
        end.join)
      end
      evil = evil_class.new(egc: "é", styles: :bold, channels: red)
      owned = described_class.own!(evil)
      expect(owned.class).to equal(described_class)
      expect(owned).to eq(cell)
      expect(owned).to be_frozen
      expect(evil.instance_variable_get(:@calls)).to be_empty
    end

    it "creates an exact Cell from a Cell with singleton methods without calling them" do
      sneaky = NcHelpers.unfrozen_cell(cell)
      sneaky.instance_variable_set(:@calls, [])
      sneaky.singleton_class.module_eval(%i[egc width styles channels load_into].map do |name|
        "def #{name}(...)\n  @calls << #{name.inspect}\n  super\nend\n"
      end.join)
      owned = described_class.own!(sneaky)
      expect(owned.class).to equal(described_class)
      expect(owned).to eq(cell)
      expect(owned).not_to equal(sneaky)
      expect(owned).to be_frozen
      expect(sneaky.instance_variable_get(:@calls)).to be_empty
    end

    # A Cell is an immutable value: before, the copy made by dup could be changed, and own! trusted its data (targeted
    # reviews of PR #103).
    it "dup and clone give a frozen copy, equal to the original (ICH-794)", :aggregate_failures do
      [cell.dup, cell.clone, cell.clone(freeze: false)].each do |copy|
        expect(copy).to be_frozen
        expect(copy).to eq(cell)
        expect { copy.instance_variable_set(:@egc, "x") }.to raise_error(FrozenError)
      end
    end

    it "copies a Cell that is not frozen with a core String, which does not lie about the length (ICH-794)", :aggregate_failures do
      copy = NcHelpers.unfrozen_cell(cell)
      copy.instance_variable_set(:@egc, Class.new(String) { def bytesize = 1 }.new("e#{"\u0301" * 20}"))
      owned = described_class.own!(copy)
      expect(owned).to be_frozen
      expect(owned.egc.class).to equal(String)
      expect(owned.egc.bytesize).to eq(41)
      expect(described_class.own!(NcHelpers.unfrozen_cell(cell))).to eq(cell)
    end

    # Plane#at gives a Cell for each half of a flag: Cell.new rejects it, but writing it again is legitimate.
    it "accepts the copy of a Cell read from the plane that Cell.new would reject (ICH-794)" do
      half = described_class.from_c("\u{1F1EE}", 0, 0)
      expect(described_class.own!(half.dup)).to eq(half)
    end

    it "validates the ivars like Cell.new: egc not a String, egc not valid and hostile channels" do
      unchecked = Class.new(described_class) do
        def initialize(egc, channels)
          @egc = egc
          @styles = %i[bold]
          @channels = channels
          @width = 1
        end
      end
      hostile = NcHelpers::Hostile.new(is_a?: true)
      bad_egc = unchecked.new(Object.new, Notcurses::Channels.new(value: 0))
      not_egc = unchecked.new("ab", Notcurses::Channels.new(value: 0))
      bad_channels = unchecked.new("a", hostile)
      expect { described_class.own!(bad_egc) }.to raise_error(TypeError, /egc must be String/)
      expect { described_class.own!(not_egc) }.to raise_error(ArgumentError, /egc = "ab" contains more than one grapheme/)
      expect { described_class.own!(bad_channels) }
        .to raise_error(TypeError, /channels must be Notcurses::Channels or Integer/)
      expect(hostile.calls).to be_empty
    end
  end
end
