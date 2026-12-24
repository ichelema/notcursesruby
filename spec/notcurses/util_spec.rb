# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# ICH-773: the checks of the numbers returned to the wrapper the user object
# that redefines is_a?(Integer), or the result of the user to_f; the wrapper
# passed it to the C code, and ruby-ffi calls its to_int in the conversion,
# after the pointers are read. A to_int that closes the plane made freed memory
# reach the C code.
RSpec.describe Notcurses::Util do
  let(:fake) { NcHelpers::FakeInteger.new(1) }

  describe "fake user integers (ICH-773)" do
    %i[int! uint! uint8! uint16! uint32! uint64! int64! nonneg_int!].each do |check|
      it "#{check} rejects an object that redefines is_a?(Integer) without calling its methods" do
        expect { described_class.public_send(check, fake, "v") }.to raise_error(TypeError, /v must be Integer/)
        expect(fake.calls).to be_empty
      end
    end

    it "integer! still accepts Integers, also beyond 64 bits" do
      expect(described_class.integer!(2**70, "v", 0..)).to eql(2**70)
      expect(described_class.int!(-3, "v")).to eql(-3)
    end

    it "enum_value rejects an object that is neither Symbol nor Integer without calling its ==, hash or eql?" do
      expect { described_class.enum_value(described_class::SCALES, fake, "scale") }
        .to raise_error(ArgumentError, /scale = .* is not valid: use one of :none/)
      expect(fake.calls).to be_empty
    end

    it "enum_value still accepts the symbols and the C constants of the table" do
      expect(described_class.enum_value(described_class::SCALES, :stretch, "scale"))
        .to eql(described_class::SCALES[:stretch])
      expect(described_class.enum_value(described_class::SCALES, described_class::SCALES[:scale], "scale"))
        .to eql(described_class::SCALES[:scale])
      expect { described_class.enum_value(described_class::SCALES, "stretch", "scale") }.to raise_error(ArgumentError)
    end
  end

  # Review of PR #93, finding 2: the error messages called class and inspect of the rejected argument, and an object
  # derived from BasicObject, which does not have them, gave NoMethodError instead of the exception of the contract.
  describe "error messages with an argument derived from BasicObject (ICH-773)" do
    let(:proxy) { Class.new(BasicObject) { def is_a?(klass) = klass == ::Integer }.new }

    it "int! raises TypeError" do
      expect { described_class.int!(proxy, "v") }.to raise_error(TypeError, /v must be Integer, not #<Class:/)
    end

    it "enum_value raises ArgumentError" do
      expect { described_class.enum_value(described_class::SCALES, proxy, "scale") }
        .to raise_error(ArgumentError, /scale = #<#<Class:.*>> is not valid: use one of :none/)
    end

    # Targeted review of PR #93, finding 2: the first check of float! called is_a? and real? of the argument.
    it "float! raises TypeError with an argument derived from BasicObject or without real?" do
      bare = BasicObject.new
      numeric_proxy = Class.new(BasicObject) { def is_a?(klass) = klass == ::Numeric }.new
      no_real = Class.new { def is_a?(klass) = klass == Numeric || super }.new
      [bare, numeric_proxy, no_real].each do |value|
        expect { described_class.float!(value, "t") }.to raise_error(TypeError, /t must be a real number, not /)
      end
    end

    # Third review of PR #93, findings 1 and 4: a genuine Numeric without real? or without to_f gave NoMethodError, and
    # Numeric === accepted a subclass that does not claim to be Numeric.
    it "float! raises TypeError for a Numeric without real? or to_f and for one that does not claim to be Numeric" do
      without_real = Class.new(Numeric) do
        undef_method :real?
        def to_f = 1.25
      end
      without_to_f = Class.new do
        def is_a?(klass) = klass == Numeric || super
        def real? = true
      end
      not_numeric = Class.new(Numeric) do
        def is_a?(klass) = klass != Numeric && super
        def to_f = 1.25
      end
      [without_real.new, Numeric.new, without_to_f.new, not_numeric.new].each do |value|
        expect { described_class.float!(value, "t") }.to raise_error(TypeError, /t must be a real number, not /)
      end
    end

    # Third review of PR #93, finding 2: Kernel === rejected a proxy derived from BasicObject (Delegator) that claims to
    # be Numeric and has real? and to_f.
    it "float! accepts a SimpleDelegator that claims to be Numeric" do
      require "delegate"
      proxy = Class.new(SimpleDelegator) { def is_a?(klass) = klass == Numeric || super }.new(1.25)
      expect(described_class.float!(proxy, "t")).to eql(1.25)
    end

    # Fourth review of PR #93, findings 1 and 2: the outcome of the call counts, not respond_to?. A to_f handled by
    # method_missing must be accepted, a to_f declared by respond_to_missing? but missing gives TypeError.
    it "float! accepts a Numeric that handles to_f with method_missing" do
      # without respond_to_missing? on purpose: it is the proxy that the review found rejected
      dynamic = Class.new(Numeric) { def method_missing(name, *args) = (name == :to_f) ? 1.25 : super }.new # rubocop:disable Style/MissingRespondToMissing
      expect(described_class.float!(dynamic, "t")).to eql(1.25)
    end

    it "float! raises TypeError if respond_to_missing? declares a to_f that is missing" do
      lying = Class.new(Numeric) { def respond_to_missing?(name, include_all = false) = name == :to_f || super }.new
      expect { described_class.float!(lying, "t") }.to raise_error(TypeError, /t must be a real number, not /)
    end

    it "float! lets through a NoMethodError raised inside a to_f that exists" do
      inner = Class.new(Numeric) { def to_f = nil.undefined_method_in_to_f }.new
      on_self = Class.new(Numeric) { def to_f = itself.undefined_helper }.new
      by_hand = Class.new(Numeric) { def to_f = raise(NoMethodError, "raised by to_f") }.new
      other_to_f = Class.new(Numeric) { def to_f = BasicObject.new.to_f }.new
      expect { described_class.float!(inner, "t") }.to raise_error(NoMethodError, /undefined_method_in_to_f/)
      expect { described_class.float!(on_self, "t") }.to raise_error(NoMethodError, /undefined_helper/)
      expect { described_class.float!(by_hand, "t") }.to raise_error(NoMethodError, "raised by to_f")
      expect { described_class.float!(other_to_f, "t") }.to raise_error(NoMethodError, /to_f/)
    end

    # Fourth review of PR #93, finding 3: since the fix of the third review float! does not ask the argument for
    # respond_to?, so a duck that redefines it to deny real? is accepted if real? and to_f work.
    it "float! accepts a duck that denies real? with its own respond_to?" do
      duck = Class.new do
        def is_a?(klass) = klass == Numeric || super
        def real? = true
        def to_f = 1.25
        def respond_to?(name, include_all = false) = name != :real? && super
      end.new
      expect(described_class.float!(duck, "t")).to eql(1.25)
    end
  end

  # Targeted review of PR #93, findings 1 and 3: enum_value called inspect of a rejected String, float! called to_s of a
  # number that is not finite or outside the range; a method that raises replaced the ArgumentError of the contract.
  describe "error messages without methods of the argument (ICH-773)" do
    it "enum_value shows a rejected String without calling its inspect" do
      text = +"x"
      def text.inspect = raise("inspect called")
      expect { described_class.enum_value(described_class::SCALES, text, "scale") }
        .to raise_error(ArgumentError, /scale = "x" is not valid/)
    end

    it "float! shows a number that is not finite or outside the range without calling its to_s" do
      numeric = Class.new(Numeric) do
        attr_accessor :result

        def to_f = result
        def to_s = raise("to_s called")
      end
      infinite = numeric.new.tap { |n| n.result = Float::INFINITY }
      negative = numeric.new.tap { |n| n.result = -1.0 }
      expect { described_class.float!(infinite, "t") }.to raise_error(ArgumentError, /t = Infinity is not a finite number/)
      expect { described_class.float!(negative, "t", 0.0..) }
        .to raise_error(ArgumentError, /t = -1\.0 is outside the range 0\.0\.\./)
    end

    it "float! still shows the value of the core numbers" do
      expect { described_class.float!(2, "t", 0.0..1.0) }.to raise_error(ArgumentError, /t = 2 is outside the range/)
      expect { described_class.float!(1.5, "t", 0.0..1.0) }.to raise_error(ArgumentError, /t = 1\.5 is outside the range/)
      expect { described_class.float!(Rational(3, 2), "t", 0.0..1.0) }.to raise_error(ArgumentError, %r{t = 3/2 is outside})
    end
  end

  describe "float! (ICH-773)" do
    it "raises TypeError if to_f does not return a Float" do
      numeric = Class.new(Numeric) { def to_f = Rational(1, 2) }
      expect { described_class.float!(numeric.new, "t") }.to raise_error(TypeError, /t: .*#to_f must return a Float/)
    end

    it "raises TypeError if to_f returns an object that claims to be a Float, without calling its methods" do
      calls = []
      fake_float = Class.new(BasicObject) do
        def initialize(calls) = @calls = calls
        def is_a?(klass) = (@calls << :is_a?) && klass == ::Float
        def finite? = (@calls << :finite?) && true
      end.new(calls)
      numeric = Class.new(Numeric) do
        attr_accessor :result

        def to_f = result
      end.new
      numeric.result = fake_float
      expect { described_class.float!(numeric, "t") }.to raise_error(TypeError, /t: .*#to_f must return a Float, not #<Class:/)
      expect(calls).to be_empty
    end

    it "accepts an object that claims to be Numeric with a to_f that gives a Float, like ActiveSupport::Duration" do
      duration = Class.new do
        def is_a?(klass) = klass == Numeric || super
        def real? = true
        def to_f = 2.0
      end
      expect(described_class.float!(duration.new, "t")).to eql(2.0)
    end
  end

  # ICH-780: the checks asked the argument for nil?, is_a?(String), is_a?(klass) and value. A user object that lies
  # skips the check and reaches the C code, or runs code (for example it closes the plane) after the pointer is read.
  # The checks use Module#=== and the core readers, without calling methods of the argument.
  describe "user objects (ICH-780)" do
    let(:liar) { NcHelpers::Hostile.new(nil?: true, is_a?: true) }

    it "string! rejects an object that claims to be a String without calling its methods" do
      expect { described_class.string!(liar, "s") }.to raise_error(TypeError, "s must be String, not NcHelpers::Hostile")
      expect(liar.calls).to be_empty
    end

    it "string_or_nil! and c_string reject an object that claims to be nil without calling its methods" do
      expect { described_class.string_or_nil!(liar, "s") }.to raise_error(TypeError, /s must be String/)
      expect { described_class.c_string(liar, "s") }.to raise_error(TypeError, /s must be String/)
      expect(liar.calls).to be_empty
    end

    it "string! returns a core String without calling the methods of a subclass" do
      sub = NcHelpers::RecordingString.new("àb")
      s = described_class.string!(sub, "s")
      expect(described_class.class_name(s)).to eq("String")
      expect(s).to eq("àb")
      expect(sub.calls).to be_empty
    end

    it "string! does not call the singleton methods of a String" do
      text = +"àb"
      text.instance_variable_set(:@seen, [])
      # singleton methods written as text: rule 8 forbids define_method
      text.singleton_class.module_eval(%i[encoding valid_encoding? include? encode dup force_encoding].map do |name|
        "def #{name}(...)\n  @seen << #{name.inspect}\n  super\nend\n"
      end.join)
      s = described_class.string!(text, "s")
      expect(text.instance_variable_get(:@seen)).to be_empty
      expect(s.singleton_methods).to be_empty
      expect(s).to eq("àb")
    end

    it "string! still converts BINARY and the other encodings, without changing the argument" do
      binary = "\xC3\xA0".b.freeze
      latin = (+"\xE0").force_encoding(Encoding::ISO_8859_1)
      [binary, latin, "à"].each do |text|
        s = described_class.string!(text, "s")
        expect([s, s.encoding]).to eq(["à", Encoding::UTF_8])
      end
      expect(binary.encoding).to eq(Encoding::BINARY)
      expect(latin.encoding).to eq(Encoding::ISO_8859_1)
    end

    it "c_region rejects coordinates that claim to be nil without calling their methods" do
      expect { described_class.c_region(liar, 0, nil, nil) }.to raise_error(TypeError, /y must be Integer/)
      expect { described_class.c_region(0, 0, nil, liar) }.to raise_error(TypeError, /cols must be Integer/)
      expect(liar.calls).to be_empty
    end

    it "ptr_of rejects an object that claims to be of the class without calling its is_a? or to_ptr" do
      expect { described_class.ptr_of(liar, Notcurses::Plane, "plane") }
        .to raise_error(TypeError, "plane must be Notcurses::Plane, not NcHelpers::Hostile")
      expect(liar.calls).to be_empty
    end

    it "channels_value and channel_value do not call value of a subclass" do
      channels = Class.new(Notcurses::Channels) { def value = raise("user value") }.new(value: 0x1122_3344_5566_7788)
      channel = Class.new(Notcurses::Channel) { def value = raise("user value") }.new(value: 0xffff_ffff)
      expect(described_class.channels_value(channels)).to eql(0x1122_3344_5566_7788 & described_class::CHANNELS_MASK)
      expect(described_class.channel_value(channel)).to eql(0xffff_ffff & described_class::CHANNEL_MASK)
    end

    it "channels_value and channel_value reject a subclass that does not validate its value" do
      unchecked = lambda do |klass, value|
        Class.new(klass) { def initialize(value) = @value = value }.new(value)
      end
      expect { described_class.channels_value(unchecked.call(Notcurses::Channels, liar), "c") }
        .to raise_error(TypeError, /c must be Integer/)
      expect { described_class.channel_value(unchecked.call(Notcurses::Channel, liar), "c") }
        .to raise_error(TypeError, /c must be Integer/)
      expect(liar.calls).to be_empty
      expect { described_class.channels_value(unchecked.call(Notcurses::Channels, 2**64), "c") }.to raise_error(ArgumentError)
      expect { described_class.channel_value(unchecked.call(Notcurses::Channel, 2**32), "c") }.to raise_error(ArgumentError)
    end
  end

  # ICH-789: the pointer of a wrapper object received as an argument is read with the bound methods of the wrapper, not
  # with the methods of the object: a redefined to_ptr or closed? (subclass or singleton) can close the object and
  # return the freed pointer. The pointer must be an FFI::Pointer that is not NULL.
  describe "ptr_of (ICH-789)" do
    include_context "with a notcurses context"

    it "returns the pointer of the plane without calling a singleton to_ptr that closes it" do
      nc.stdplane.create_child(rows: 1, cols: 2) do |plane|
        old = plane.to_ptr
        plane.instance_variable_set(:@seen, [])
        plane.instance_variable_set(:@stale, old)
        plane.singleton_class.module_eval("def to_ptr\n  @seen << :to_ptr\n  close\n  @stale\nend", __FILE__, __LINE__)
        ptr = described_class.ptr_of(plane, Notcurses::Plane, "plane")
        expect(ptr.address).to eq(old.address)
        expect(plane.instance_variable_get(:@seen)).to be_empty
        expect(plane.closed?).to be(false)
      end
    end

    it "rejects a closed plane even with a singleton closed? that lies" do
      # without the block of create_child: its ensure would call close with the singleton closed? still false
      plane = nc.stdplane.create_child(rows: 1, cols: 2)
      plane.close
      plane.instance_variable_set(:@seen, [])
      plane.singleton_class.module_eval("def closed?\n  @seen << :closed?\n  false\nend", __FILE__, __LINE__)
      expect { described_class.ptr_of(plane, Notcurses::Plane, "plane") }
        .to raise_error(Notcurses::ClosedError, /object already closed/)
      expect(plane.instance_variable_get(:@seen)).to be_empty
    end

    it "rejects a subclass with an @ptr that is not an FFI::Pointer" do
      unchecked = Class.new(Notcurses::Plane) do
        def initialize
          @ptr = "not a pointer"
          @closed = false
        end
      end.new
      expect { described_class.ptr_of(unchecked, Notcurses::Plane, "plane") }
        .to raise_error(TypeError, /plane.*pointer/)
    end

    it "rejects an object that was never attached, with a nil @ptr" do
      unattached = Class.new(Notcurses::Plane) do
        def initialize
        end
      end.new
      expect { described_class.ptr_of(unattached, Notcurses::Plane, "plane") }
        .to raise_error(TypeError, /plane.*pointer/)
    end

    it "rejects a NULL @ptr" do
      null = Class.new(Notcurses::Plane) do
        def initialize
          @ptr = ::FFI::Pointer::NULL
          @closed = false
        end
      end.new
      expect { described_class.ptr_of(null, Notcurses::Plane, "plane") }
        .to raise_error(TypeError, /plane.*NULL/)
    end

    it "returns the pointer of an open plane and accepts nil with nil_ok" do
      nc.stdplane.create_child(rows: 1, cols: 2) do |plane|
        expect(described_class.ptr_of(plane, Notcurses::Plane, "plane").address).to eq(plane.to_ptr.address)
      end
      expect(described_class.ptr_of(nil, Notcurses::Plane, "plane", nil_ok: true)).to be_null
    end
  end

  # ICH-789: the context of a received plane is read from the ivar with the bound core method, not with context, which a
  # user object can redefine to close the plane.
  describe "context_of (ICH-789)" do
    include_context "with a notcurses context"

    it "reads @context without calling a singleton context that closes the plane" do
      nc.stdplane.create_child(rows: 1, cols: 2) do |plane|
        ctx = plane.context
        plane.instance_variable_set(:@seen, [])
        plane.singleton_class.module_eval("def context\n  @seen << :context\n  close\n  nil\nend", __FILE__, __LINE__)
        expect(described_class.context_of(plane)).to equal(ctx)
        expect(plane.instance_variable_get(:@seen)).to be_empty
        expect(plane.closed?).to be(false)
      end
    end

    it "rejects an object that claims to be a Plane without calling its methods" do
      liar = NcHelpers::Hostile.new(is_a?: true)
      expect { described_class.context_of(liar) }
        .to raise_error(TypeError, "plane must be Notcurses::Plane, not NcHelpers::Hostile")
      expect(liar.calls).to be_empty
    end
  end

  # ICH-789: array! and hash! copy a user collection into a core one without calling its methods (each, reduce, to_ary,
  # to_hash...): those methods can close the target after the pointer is read.
  describe "array! and hash! (ICH-789)" do
    array_overrides = %i[each reduce map to_ary to_a size length []]
    hash_overrides = %i[each each_pair reduce map to_hash to_a size length [] keys]

    def recording_array_class(names)
      Class.new(Array) do
        attr_reader :calls

        def initialize(...)
          @calls = []
          super
        end

        module_eval(names.map do |name|
          "def #{name}(...)\n  @calls << #{name.inspect}\n  super\nend\n"
        end.join)
      end
    end

    def recording_hash_class(names)
      Class.new(Hash) do
        attr_reader :calls

        def initialize(entries)
          super()
          @calls = []
          Hash.instance_method(:update).bind_call(self, entries)
        end

        module_eval(names.map do |name|
          "def #{name}(...)\n  @calls << #{name.inspect}\n  super\nend\n"
        end.join)
      end
    end

    def with_singleton_recorders(instance, names)
      instance.instance_variable_set(:@calls, [])
      instance.singleton_class.module_eval(names.map do |name|
        "def #{name}(...)\n  @calls << #{name.inspect}\n  super\nend\n"
      end.join)
      instance
    end

    it "array! copies into an exact Array without calling methods of a subclass or singleton methods" do
      base = [1, "a", :b]
      sub = recording_array_class(array_overrides).new(base)
      singleton = with_singleton_recorders(base.dup, array_overrides)
      [sub, singleton].each do |value|
        copy = described_class.array!(value, "list")
        expect(copy.class).to equal(Array)
        expect(copy).to eq(base)
        expect(copy).not_to equal(value)
        expect(value.instance_variable_get(:@calls)).to be_empty
      end
    end

    it "hash! copies into an exact Hash without calling methods of a subclass or singleton methods" do
      base = {"a" => 1, "b" => 2}
      sub = recording_hash_class(hash_overrides).new(base)
      singleton = with_singleton_recorders(base.dup, hash_overrides)
      [sub, singleton].each do |value|
        copy = described_class.hash!(value, "opts")
        expect(copy.class).to equal(Hash)
        expect(copy).to eq(base)
        expect(copy).not_to equal(value)
        expect(value.instance_variable_get(:@calls)).to be_empty
      end
    end

    it "array! and hash! reject an object that claims to be an Array or a Hash without calling its methods" do
      liar = NcHelpers::Hostile.new(is_a?: true)
      expect { described_class.array!(liar, "list") }
        .to raise_error(TypeError, "list must be Array, not NcHelpers::Hostile")
      expect { described_class.hash!(liar, "opts") }
        .to raise_error(TypeError, "opts must be Hash, not NcHelpers::Hostile")
      expect { described_class.array!({a: 1}, "list") }.to raise_error(TypeError, /list must be Array, not Hash/)
      expect { described_class.hash!([1], "opts") }.to raise_error(TypeError, /opts must be Hash, not Array/)
      expect(liar.calls).to be_empty
    end
  end

  # ICH-789: shown shows an argument in the error messages without calling its methods; a String shows the original
  # bytes (also BINARY), another object only its class.
  describe "shown (ICH-789)" do
    it "shows a String with the original bytes even if it is a subclass with methods that record" do
      text = NcHelpers::RecordingString.new("\u00e9\t".b)
      expect(described_class.shown(text)).to eq('"\xC3\xA9\t"')
      expect(text.calls).to be_empty
    end

    it "shows the core values and the class of the other objects without calling their methods" do
      expect(described_class.shown(:bold)).to eq(":bold")
      expect(described_class.shown(3)).to eq("3")
      expect(described_class.shown(nil)).to eq("nil")
      expect(described_class.shown(true)).to eq("true")
      expect(described_class.shown(1.5)).to eq("1.5")
      hostile = NcHelpers::Hostile.new(inspect: "falso", class: "finta")
      expect(described_class.shown(hostile)).to eq("#<NcHelpers::Hostile>")
      expect(hostile.calls).to be_empty
    end
  end

  # ICH-789: styles_mask copies the list before reduce: the reduce of an Array subclass is user code.
  describe "styles_mask (ICH-789)" do
    it "does not call reduce of an Array subclass" do
      list = Class.new(Array) do
        attr_reader :calls

        def initialize(items)
          super
          @calls = []
        end

        def reduce(...)
          @calls << :reduce
          super
        end
      end.new([:bold, :italic])
      expect(described_class.styles_mask(list)).to eq(described_class::STYLES[:bold] | described_class::STYLES[:italic])
      expect(list.calls).to be_empty
    end

    it "keeps the behavior for Symbol, Integer and nested Arrays and rejects an argument that is not an Array" do
      styles = described_class::STYLES
      expect(described_class.styles_mask([:bold, [styles[:italic]], styles[:underline]]))
        .to eq(styles[:bold] | styles[:italic] | styles[:underline])
      expect(described_class.styles_mask([])).to eq(0)
      expect { described_class.styles_mask(:bold) }.to raise_error(TypeError, /styles must be Array/)
    end
  end

  # ICH-789: styles_value copies the Array before reduce and does not call class of the argument in the message:
  # styles=, set_base and box call styles_value after the pointer is read.
  describe "styles_value (ICH-789)" do
    it "does not call reduce of an Array subclass" do
      list = Class.new(Array) do
        attr_reader :calls

        def initialize(items)
          super
          @calls = []
        end

        def reduce(...)
          @calls << :reduce
          super
        end
      end.new([:bold, :italic])
      expect(described_class.styles_value(list)).to eq(described_class::STYLES[:bold] | described_class::STYLES[:italic])
      expect(list.calls).to be_empty
    end

    it "rejects a user object without calling its methods" do
      hostile = NcHelpers::Hostile.new
      expect { described_class.styles_value(hostile) }
        .to raise_error(TypeError, /not NcHelpers::Hostile/)
      expect(hostile.calls).to be_empty
    end
  end

  # ICH-789: check_ptr! does not call nil?/null? of the argument; an object that is not an FFI::Pointer gives TypeError.
  describe "check_ptr! (ICH-789)" do
    it "rejects an object that is not an FFI::Pointer without calling its nil? or null?" do
      liar = NcHelpers::Hostile.new(nil?: false, null?: false)
      expect { described_class.check_ptr!(liar, Notcurses::PlaneError, "ncplane*") }
        .to raise_error(TypeError, "ncplane*: NcHelpers::Hostile is not a ::FFI::Pointer")
      expect(liar.calls).to be_empty
    end

    it "treats nil and NULL as an error of the contract and returns a valid pointer" do
      ptr = ::FFI::MemoryPointer.new(:int)
      expect { described_class.check_ptr!(nil, Notcurses::PlaneError, "ncplane*") }
        .to raise_error(Notcurses::PlaneError, "ncplane* returned NULL")
      expect { described_class.check_ptr!(::FFI::Pointer::NULL, Notcurses::PlaneError, "ncplane*") }
        .to raise_error(Notcurses::PlaneError, "ncplane* returned NULL")
      expect(described_class.check_ptr!(ptr, Notcurses::PlaneError, "ncplane*")).to equal(ptr)
    end
  end

  # ICH-789: bool! and segments_width do not call inspect of the argument in the error message.
  describe "messages without inspect of the argument (ICH-789)" do
    it "bool! shows the class of an object without calling its inspect or ==" do
      hostile = NcHelpers::Hostile.new(inspect: "falso", class: "finta")
      expect { described_class.bool!(hostile, "flag") }
        .to raise_error(TypeError, "flag must be true or false, not #<NcHelpers::Hostile>")
      expect(hostile.calls).to be_empty
    end

    it "segments_width shows the original bytes of the String without calling its inspect" do
      text = NcHelpers::RecordingString.new("a\u0001")
      segments = [described_class.string!(text, "text")]
      expect { described_class.segments_width(text, segments) }
        .to raise_error(ArgumentError, /text = "a\\u0001": notcurses cannot measure/)
      expect(text.calls).to be_empty
    end
  end
end
