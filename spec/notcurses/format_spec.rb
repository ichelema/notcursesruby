# frozen_string_literal: true

require_relative "../support/nc_helpers"

module FormatSpecJobs
  # Job of EventLoop#background: it runs in a Ractor that is not the main one.
  module BreakConjuncts
    def self.call(texts) = texts.map { |text| Notcurses.break_conjuncts(text) }
  end

  # Job with a text to split (ICH-795), or with a wrong argument: the error message names the class (ICH-780).
  module StrwidthOf
    def self.call(value) = Notcurses.strwidth(value)
  end

  # Job with a wrong blitter name: the error message shows the String (ICH-780).
  module BlitterNameOf
    def self.call(value) = Notcurses.blitter_name(value)
  end
end

RSpec.describe "Notcurses: formatting functions" do
  describe ".metric" do
    it "formats with the prefixes of the metric system" do
      expect(Notcurses.metric(0)).to eq("0.00")
      expect(Notcurses.metric(1500)).to eq("1.50K")
      expect(Notcurses.metric(2000, omit_decimal: true)).to eq("2K")
      expect(Notcurses.metric(2_500_000)).to eq("2.50M")
      expect(Notcurses.metric(1024, base: 1024, suffix: "i", omit_decimal: true)).to eq("1Ki")
      expect(Notcurses.metric(1500, decimal: 1000)).to eq("1.50")
      expect(Notcurses.metric(2**64 - 1)).to end_with("E")
      expect(Notcurses.metric(1500).encoding).to eq(Encoding::UTF_8)
    end

    it "validates the arguments" do
      expect { Notcurses.metric(-1) }.to raise_error(ArgumentError)
      expect { Notcurses.metric(2**64) }.to raise_error(ArgumentError)
      expect { Notcurses.metric(1, decimal: 0) }.to raise_error(ArgumentError)
      expect { Notcurses.metric(1, base: 10) }.to raise_error(ArgumentError)
      expect { Notcurses.metric(1, suffix: "ii") }.to raise_error(ArgumentError)
      expect { Notcurses.metric(1, suffix: "é") }.to raise_error(ArgumentError)
      expect { Notcurses.metric(1, omit_decimal: 1) }.to raise_error(TypeError)
      expect { Notcurses.metric("1") }.to raise_error(TypeError)
    end

    it "rejects the value/decimal pairs that make ncnmetric overflow (3.0.18 bug)" do
      expect { Notcurses.metric(10**17, decimal: 10**18) }.to raise_error(ArgumentError)
      expect { Notcurses.metric(1, decimal: (2**64 - 1) / 10) }.to raise_error(ArgumentError)
      expect { Notcurses.metric(2**58, decimal: 2**60, base: 1024) }.to raise_error(ArgumentError)
    end

    it "accepts the pairs with a large decimal that do not overflow" do
      expect(Notcurses.metric(10**16, decimal: 10**18)).to eq("10.00m")
      expect(Notcurses.metric(5 * 10**18, decimal: 10**18)).to eq("5.00")
      expect(Notcurses.metric(0, decimal: 10**18)).to eq("0.00")
      expect(Notcurses.si_prefix(10**14, decimal: 10**15)).to eq("100.00m")
    end

    it "with a Float base checks the overflow as with the integer base" do
      expect(Notcurses.metric(2**54 - 1, decimal: 2**60, base: 1024.0)).to eq("16.00m")
      expect { Notcurses.metric(313_413_999_946_230, decimal: 313_413_999_946_230_001, base: 1000.0) }
        .to raise_error(ArgumentError)
    end
  end

  describe "standard prefixes" do
    it "si_prefix, binary_prefix and byte_prefix" do
      expect(Notcurses.si_prefix(1500)).to eq("1.50K")
      expect(Notcurses.binary_prefix(1536)).to eq("1.50K")
      expect(Notcurses.byte_prefix(1024)).to eq("1.00Ki")
      expect(Notcurses.byte_prefix(1024, omit_decimal: true)).to eq("1Ki")
      expect(Notcurses.byte_prefix(1023)).to eq("1023.00")
      expect { Notcurses.si_prefix(-5) }.to raise_error(ArgumentError)
      expect { Notcurses.binary_prefix(1, decimal: 0) }.to raise_error(ArgumentError)
    end

    it "reject the value/decimal pairs that overflow (3.0.18 bug)" do
      expect { Notcurses.si_prefix(10**17, decimal: 10**18) }.to raise_error(ArgumentError)
      expect { Notcurses.binary_prefix(2**58, decimal: 2**60) }.to raise_error(ArgumentError)
      expect { Notcurses.byte_prefix(2**58, decimal: 2**60) }.to raise_error(ArgumentError)
    end

    it "after a UTF-8 context the micro prefix is µ" do
      NcHelpers.open_context { |_nc| expect(Notcurses.metric(1, decimal: 1_000_000)).to eq("1.00µ") }
    end
  end

  describe "names of blitters and scaling modes" do
    it "parse_blitter and blitter_name" do
      expect(Notcurses.parse_blitter("half")).to eq(:half)
      expect(Notcurses.parse_blitter("SEX")).to eq(:sextant)
      expect(Notcurses.parse_blitter("default")).to eq(:default)
      expect(Notcurses.blitter_name(:octant)).to eq("oct")
      expect(Notcurses.blitter_name(:default)).to eq("default")
      expect(Notcurses.blitter_name(Notcurses::FFI::NCBLIT_BRAILLE)).to eq("braille")
      expect { Notcurses.parse_blitter("2x1") }.to raise_error(ArgumentError)
      expect { Notcurses.parse_blitter(:half) }.to raise_error(TypeError)
      expect { Notcurses.blitter_name(:huge) }.to raise_error(ArgumentError)
    end

    it "parse_scale and scale_name" do
      expect(Notcurses.parse_scale("stretch")).to eq(:stretch)
      expect(Notcurses.parse_scale("hires")).to eq(:none_hires)
      expect(Notcurses.parse_scale("scalehi")).to eq(:scale_hires)
      expect(Notcurses.scale_name(:scale)).to eq("scale")
      expect { Notcurses.parse_scale("inflate") }.to raise_error(ArgumentError)
      expect { Notcurses.scale_name(:giant) }.to raise_error(ArgumentError)
    end
  end

  describe ".ucs32_to_utf8" do
    it "converts codepoints to UTF-8" do
      expect(Notcurses.ucs32_to_utf8([0x41, 0x754c, 0x1f600])).to eq("A界😀")
      expect(Notcurses.ucs32_to_utf8([])).to eq("")
      expect(Notcurses.ucs32_to_utf8([0x41]).encoding).to eq(Encoding::UTF_8)
    end

    it "rejects codepoints that are not valid" do
      expect { Notcurses.ucs32_to_utf8([0xd800]) }.to raise_error(ArgumentError)
      expect { Notcurses.ucs32_to_utf8([0x110000]) }.to raise_error(ArgumentError)
      expect { Notcurses.ucs32_to_utf8(["a"]) }.to raise_error(TypeError)
      expect { Notcurses.ucs32_to_utf8("abc") }.to raise_error(TypeError)
    end
  end

  describe ".strwidth" do
    it "measures the columns with the rules of notcurses" do
      expect(Notcurses.strwidth("")).to eq(0)
      expect(Notcurses.strwidth("abc")).to eq(3)
      expect(Notcurses.strwidth("漢字")).to eq(4)
      expect(Notcurses.strwidth("e\u0301")).to eq(1)
      expect(Notcurses.strwidth("a\nb")).to eq(3)
      expect(Notcurses.strwidth("abc".b)).to eq(3)
    end

    it "measures also the text after a ZWJ sequence" do
      astro = [0x1F469, 0x200D, 0x1F680].pack("U*")
      expect(Notcurses.strwidth(astro)).to eq(2)
      expect(Notcurses.strwidth("#{astro}abc")).to eq(5)
      expect(Notcurses.strwidth("a#{astro}#{astro}b")).to eq(6)
      expect { Notcurses.strwidth("ab#{astro}cd\x01") }.to raise_error(ArgumentError, /from byte 15/) # 2 + 11 + 2
    end

    # ICH-795: ncstrwidth joined to the first character all the text after a Prepend or a leading Hangul jamo.
    it "measures also the text after a Prepend and the decomposed Hangul syllables", :aggregate_failures do
      expect(Notcurses.strwidth("\u0600hello world")).to eq(11)
      expect(Notcurses.strwidth("ab\u0600h\u{110BD}hello")).to eq(8)
      expect(Notcurses.strwidth("가나다".unicode_normalize(:nfd))).to eq(6)
      expect(Notcurses.strwidth("나무.txt".unicode_normalize(:nfd))).to eq(8)
      expect(Notcurses.strwidth("\uA960\uAC00\uAC01")).to eq(4)
      expect(Notcurses.strwidth("\u0600")).to eq(1)
      expect { Notcurses.strwidth("\u0600ab\x01") }.to raise_error(ArgumentError, /from byte 4/) # 2 + 1 + 1
    end

    it "rejects the texts that notcurses cannot measure" do
      expect { Notcurses.strwidth("a\x01") }.to raise_error(ArgumentError)
      expect { Notcurses.strwidth("a\xff".b) }.to raise_error(ArgumentError)
      expect { Notcurses.strwidth("a\0") }.to raise_error(ArgumentError)
      expect { Notcurses.strwidth(nil) }.to raise_error(TypeError)
    end
  end

  # ICH-789: metric called base == 1000 with include?, base.to_i and passed base (to_int of ruby-ffi) to ncnmetric; the
  # messages of parse_blitter, parse_scale and strwidth called inspect of the argument; ucs32_to_utf8 validated with the
  # user each and wrote the real Array.
  describe "user objects (ICH-789)" do
    it "metric rejects a base that is not a number without calling its methods" do
      evil_class = Class.new do
        attr_reader :calls

        def initialize
          @calls = []
        end

        def ==(other)
          @calls << [:==, other]
          true
        end

        def to_i
          @calls << :to_i
          1000
        end

        def to_int
          @calls << :to_int
          7
        end

        def inspect
          @calls << :inspect
          "#<EvilBase>"
        end
      end
      evil = evil_class.new
      expect(Notcurses::FFI).not_to receive(:ncnmetric)
      expect { Notcurses.metric(1500, base: evil) }.to raise_error(ArgumentError, /is not valid: use 1000 or 1024/)
      expect(evil.calls).to be_empty
    end

    # finding 7 of the review of PR #98: a base that is not numeric gave TypeError, on master ArgumentError
    it "metric keeps ArgumentError for a base that is not numeric" do
      expect { Notcurses.metric(1500, base: "x") }.to raise_error(ArgumentError, 'base = "x" is not valid: use 1000 or 1024')
      expect { Notcurses.metric(1500, base: nil) }.to raise_error(ArgumentError, "base = nil is not valid: use 1000 or 1024")
    end

    it "metric rejects an Integer base that is not valid and shows it without calling its inspect" do
      expect { Notcurses.metric(1500, base: 10) }.to raise_error(ArgumentError, "base = 10 is not valid: use 1000 or 1024")
    end

    it "parse_blitter and parse_scale show the original String without calling its inspect" do
      name = NcHelpers::RecordingString.new("nope")
      expect { Notcurses.parse_blitter(name) }
        .to raise_error(ArgumentError, 'unknown blitter "nope" (notcurses_lex_blitter)')
      expect(name.calls).to be_empty
      scale = NcHelpers::RecordingString.new("nope")
      expect { Notcurses.parse_scale(scale) }
        .to raise_error(ArgumentError, 'unknown scaling mode "nope" (notcurses_lex_scalemode)')
      expect(scale.calls).to be_empty
    end

    it "parse_blitter and parse_scale show the original bytes of a BINARY String" do
      expect { Notcurses.parse_blitter("\xC3\xA9".b) }
        .to raise_error(ArgumentError, 'unknown blitter "\xC3\xA9" (notcurses_lex_blitter)')
      expect { Notcurses.parse_scale("\xC3\xA9".b) }
        .to raise_error(ArgumentError, 'unknown scaling mode "\xC3\xA9" (notcurses_lex_scalemode)')
    end

    it "strwidth shows the original text without calling its inspect" do
      text = NcHelpers::RecordingString.new("a\u0001")
      expect { Notcurses.strwidth(text) }
        .to raise_error(ArgumentError, /text = "a\\u0001": notcurses cannot measure/)
      expect(text.calls).to be_empty
    end

    # finding 3 of the review of PR #98: the message showed the UTF-8 copy of Util.string!
    it "strwidth shows the original bytes of a BINARY String" do
      expect { Notcurses.strwidth("\xC3\xA9\x01".b) }
        .to raise_error(ArgumentError, 'text = "\xC3\xA9\x01": notcurses cannot measure the text from byte 2')
    end

    it "ucs32_to_utf8 validates and writes the same core copy without calling each or size of the subclass" do
      evil_class = Class.new(Array) do
        attr_reader :calls

        def initialize(real, validated)
          super(real)
          @validated = validated
          @calls = []
        end

        def each(&block)
          @calls << :each
          @validated.each(&block)
        end

        def size
          @calls << :size
          super
        end
      end
      evil = evil_class.new([0x42], [0x110000])
      expect(Notcurses.ucs32_to_utf8(evil)).to eq("B")
      expect(evil.calls).to be_empty
      zero = Class.new(Array) { def size = 0 }.new([0x41])
      expect(Notcurses.ucs32_to_utf8(zero)).to eq("A")
    end

    it "ucs32_to_utf8 rejects an object that claims to be an Array without calling its methods" do
      liar = NcHelpers::Hostile.new(is_a?: true)
      expect { Notcurses.ucs32_to_utf8(liar) }
        .to raise_error(TypeError, "codepoints must be Array, not NcHelpers::Hostile")
      expect(liar.calls).to be_empty
    end
  end

  # ICH-590: Kitty 0.51 draws 1 column wide a conjunct that notcurses and Ghostty count as 2 columns wide.
  describe ".break_conjuncts" do
    zwnj = "\u200C"
    zwj = "\u200D"
    # the viramas that Kitty 0.51 joins to the consonant after them (InCB=Linker of Unicode 17)
    linkers = [
      0x094D, 0x09CD, 0x0ACD, 0x0B4D, 0x0C4D, 0x0D4D, 0x1039, 0x17D2, 0x1A60, 0x1B44, 0x1BAB, 0xA9C0, 0xAAF6,
      0x10A3F, 0x11133, 0x113D0, 0x1193E, 0x11A47, 0x11A99, 0x11F42
    ].map { |cp| [cp].pack("U") }

    it "adds U+200C after each of the 20 viramas that Kitty joins to the consonant after them" do
      linkers.each do |virama|
        expect(Notcurses.break_conjuncts("क#{virama}ष")).to eq("क#{virama}#{zwnj}ष"), virama.ord.to_s(16)
      end
      expect(Notcurses.break_conjuncts("क\u094Dषab")).to eq("क\u094D#{zwnj}षab")
      expect(Notcurses.break_conjuncts("स\u094Dत\u094Dर")).to eq("स\u094D#{zwnj}त\u094D#{zwnj}र")
      expect(Notcurses.break_conjuncts("नमस\u094Dत\u0947")).to eq("नमस\u094D#{zwnj}त\u0947")
    end

    it "adds U+200C also after a virama at the end, which Kitty joins to the next write" do
      expect(Notcurses.break_conjuncts("क\u094D")).to eq("क\u094D#{zwnj}")
    end

    it "leaves a virama followed by U+200C or by U+200D (the half form) and is idempotent" do
      expect(Notcurses.break_conjuncts("क\u094D#{zwnj}ष")).to eq("क\u094D#{zwnj}ष")
      expect(Notcurses.break_conjuncts("क\u094D#{zwj}ष")).to eq("क\u094D#{zwj}ष")
      once = Notcurses.break_conjuncts("क\u094Dषत\u094Dर\u093Fय क\u094D")
      expect(Notcurses.break_conjuncts(once)).to eq(once)
    end

    it "leaves the texts without a linking virama and always returns a new UTF-8 String" do
      ["", "abc", "漢字", "ਕ\u0A4Dਸ", "க\u0BCDஷ", "ಕ\u0CCDಷ"].each do |text|
        result = Notcurses.break_conjuncts(text)
        expect(result).to eq(text)
        expect(result).not_to be(text)
        expect(result.encoding).to eq(Encoding::UTF_8)
      end
      expect(Notcurses.break_conjuncts("क\u094Dष".b)).to eq("क\u094D#{zwnj}ष")
      expect(Notcurses.break_conjuncts("abc")).not_to be_frozen # 'abc' is frozen (frozen_string_literal)
    end

    it "does not change the columns of notcurses" do
      ["क\u094Dष", "नमस\u094Dत\u0947", "क\u094Dषत\u094Dर\u093Fय", "ক\u09CDষ", "ក\u17D2ស", "क\u094D#{zwj}ष"].each do |text|
        expect(Notcurses.strwidth(Notcurses.break_conjuncts(text))).to eq(Notcurses.strwidth(text)), text
      end
    end

    it "rejects the texts that are not valid UTF-8" do
      expect { Notcurses.break_conjuncts(nil) }.to raise_error(TypeError)
      expect { Notcurses.break_conjuncts("a\xff".b) }.to raise_error(ArgumentError)
      expect { Notcurses.break_conjuncts("a\0") }.to raise_error(ArgumentError)
    end

    # Rule 21: Ruby 4.0 (Unicode 17) joins the conjuncts like Kitty, Ruby 3.1-3.4 does not.
    it "uses the viramas that the Unicode version of Ruby joins, when Ruby joins the conjuncts" do
      if "क\u094Dष".grapheme_clusters.size == 1
        marks = [*0x300...0xD800, *0xE000..0x1FFFF].map { |cp| [cp].pack("U") }.grep(/\p{M}/)
        joining = marks.select { |mark| "क#{mark}ष".grapheme_clusters.size == 1 }
        expect(joining).to match_array(linkers)
      else
        expect("क\u094Dष".grapheme_clusters.size).to eq(2)
        expect(Notcurses.break_conjuncts("क\u094Dष")).to eq("क\u094D#{zwnj}ष")
      end
    end

    context "with a plane" do
      include_context "with a notcurses context"

      # Review of PR #67: a constant that is not frozen cannot be read from a Ractor that is not the main one. The test
      # goes through EventLoop#background, the use case.
      it "works in a job of EventLoop#background (a Ractor that is not the main one), like Notcurses.strwidth" do
        texts = ["abc", [0x0915, 0x094D, 0x0937].pack("U*")]
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(5) { ev.stop }
        result = :timeout
        on_error = lambda do |error|
          result = error
          ev.stop
        end
        ev.background(FormatSpecJobs::BreakConjuncts, texts, on_error: on_error) do |value|
          result = value
          ev.stop
        end
        ev.run
        expect(result).to eq(texts.map { |text| Notcurses.break_conjuncts(text) })
      end

      # Review of PR #96, finding 1: the error message of Util.string! read the name of the class with Util.class_name,
      # which used UnboundMethod constants; from a Ractor that is not the main one, reading them gives
      # Ractor::IsolationError instead of the TypeError of the contract.
      # Targeted review of PR #96, finding 1: the message of Util.enum_value with a String also used an UnboundMethod
      # constant (STRING_INSPECT), with the same Ractor::IsolationError.
      it "in a job of EventLoop#background a wrong argument gives the error of the contract" do
        {FormatSpecJobs::StrwidthOf => [42, TypeError, /must be String, not Integer/],
         FormatSpecJobs::BlitterNameOf => ["x", ArgumentError, /blitter = "x" is not valid/]}.each do |job, (arg, klass, text)|
          ev = Notcurses::UI::EventLoop.new(nc)
          ev.after(5) { ev.stop }
          result = :timeout
          on_error = lambda do |error|
            result = error
            ev.stop
          end
          ev.background(job, arg, on_error: on_error) { ev.stop }
          ev.run
          expect(result).to be_a(klass)
          expect(result.message).to match(text)
        end
      end

      # ICH-795: strwidth reads the list of the characters after which it splits the text, which must be shareable.
      it "in a job of EventLoop#background strwidth splits the text after a Prepend" do
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(5) { ev.stop }
        result = :timeout
        on_error = lambda do |error|
          result = error
          ev.stop
        end
        ev.background(FormatSpecJobs::StrwidthOf, "\u0600hello", on_error: on_error) do |value|
          result = value
          ev.stop
        end
        ev.run
        expect(result).to eq(5)
      end

      # Review of PR #67 (rule 21): a virama that the Unicode version of Ruby does not know (U+113D0 since Unicode 16,
      # U+11F42 since Unicode 15) makes with U+200C a grapheme of width 0, and Plane#putstr rejects it.
      it "Plane#putstr rejects the text of the method for a virama that Ruby does not know, and writes it in the other cases" do
        [[0x11390, 0x113D0], [0x11F12, 0x11F42], [0x0915, 0x094D]].each do |consonant, virama|
          text = Notcurses.break_conjuncts([consonant, virama, consonant].pack("U*"))
          nc.stdplane.create_child(rows: 1, cols: 8) do |plane|
            if [virama].pack("U").match?(/\p{Cn}/)
              expect { plane.putstr(text, y: 0, x: 0) }.to raise_error(ArgumentError, /zero-width/)
            else
              expect(plane.putstr(text, y: 0, x: 0)).to eq(Notcurses.strwidth(text))
            end
          end
        end
      end

      it "Plane#putstr writes the text in separate cells and contents returns it" do
        text = Notcurses.break_conjuncts("क\u094Dषab")
        nc.stdplane.create_child(rows: 1, cols: 8) do |plane|
          plane.putstr(text, y: 0, x: 0)
          expect([plane.at(y: 0, x: 0).egc, plane.at(y: 0, x: 1).egc, plane.at(y: 0, x: 2).egc])
            .to eq(["क\u094D#{zwnj}", "ष", "a"])
          expect(plane.contents.rstrip).to eq(text)
        end
      end
    end
  end
end
