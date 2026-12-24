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

  describe "interi finti dell'utente (ICH-773)" do
    %i[int! uint! uint8! uint16! uint32! uint64! int64! nonneg_int!].each do |check|
      it "#{check} rifiuta un oggetto che ridefinisce is_a?(Integer) senza chiamarne i metodi" do
        expect { described_class.public_send(check, fake, "v") }.to raise_error(TypeError, /v deve essere Integer/)
        expect(fake.calls).to be_empty
      end
    end

    it "integer! accetta ancora gli Integer, anche oltre 64 bit" do
      expect(described_class.integer!(2**70, "v", 0..)).to eql(2**70)
      expect(described_class.int!(-3, "v")).to eql(-3)
    end

    it "enum_value rifiuta un oggetto che non è Symbol né Integer senza chiamarne ==, hash o eql?" do
      expect { described_class.enum_value(described_class::SCALES, fake, "scale") }
        .to raise_error(ArgumentError, /scale = .* non valido: usa uno di :none/)
      expect(fake.calls).to be_empty
    end

    it "enum_value accetta ancora i simboli e le costanti C della tabella" do
      expect(described_class.enum_value(described_class::SCALES, :stretch, "scale"))
        .to eql(described_class::SCALES[:stretch])
      expect(described_class.enum_value(described_class::SCALES, described_class::SCALES[:scale], "scale"))
        .to eql(described_class::SCALES[:scale])
      expect { described_class.enum_value(described_class::SCALES, "stretch", "scale") }.to raise_error(ArgumentError)
    end
  end

  # Review of PR #93, finding 2: the error messages called class and inspect of the rejected argument, and an object
  # derived from BasicObject, which does not have them, gave NoMethodError instead of the exception of the contract.
  describe "messaggi d'errore con un argomento derivato da BasicObject (ICH-773)" do
    let(:proxy) { Class.new(BasicObject) { def is_a?(klass) = klass == ::Integer }.new }

    it "int! solleva TypeError" do
      expect { described_class.int!(proxy, "v") }.to raise_error(TypeError, /v deve essere Integer, non #<Class:/)
    end

    it "enum_value solleva ArgumentError" do
      expect { described_class.enum_value(described_class::SCALES, proxy, "scale") }
        .to raise_error(ArgumentError, /scale = #<#<Class:.*>> non valido: usa uno di :none/)
    end

    # Targeted review of PR #93, finding 2: the first check of float! called is_a? and real? of the argument.
    it "float! solleva TypeError con un argomento derivato da BasicObject o senza real?" do
      bare = BasicObject.new
      numeric_proxy = Class.new(BasicObject) { def is_a?(klass) = klass == ::Numeric }.new
      no_real = Class.new { def is_a?(klass) = klass == Numeric || super }.new
      [bare, numeric_proxy, no_real].each do |value|
        expect { described_class.float!(value, "t") }.to raise_error(TypeError, /t deve essere un numero reale, non /)
      end
    end

    # Third review of PR #93, findings 1 and 4: a genuine Numeric without real? or without to_f gave NoMethodError, and
    # Numeric === accepted a subclass that does not claim to be Numeric.
    it "float! solleva TypeError per un Numeric senza real? o to_f e per uno che non si dichiara Numeric" do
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
        expect { described_class.float!(value, "t") }.to raise_error(TypeError, /t deve essere un numero reale, non /)
      end
    end

    # Third review of PR #93, finding 2: Kernel === rejected a proxy derived from BasicObject (Delegator) that claims to
    # be Numeric and has real? and to_f.
    it "float! accetta un SimpleDelegator che si dichiara Numeric" do
      require "delegate"
      proxy = Class.new(SimpleDelegator) { def is_a?(klass) = klass == Numeric || super }.new(1.25)
      expect(described_class.float!(proxy, "t")).to eql(1.25)
    end

    # Fourth review of PR #93, findings 1 and 2: the outcome of the call counts, not respond_to?. A to_f handled by
    # method_missing must be accepted, a to_f declared by respond_to_missing? but missing gives TypeError.
    it "float! accetta un Numeric che gestisce to_f con method_missing" do
      # without respond_to_missing? on purpose: it is the proxy that the review found rejected
      dynamic = Class.new(Numeric) { def method_missing(name, *args) = (name == :to_f) ? 1.25 : super }.new # rubocop:disable Style/MissingRespondToMissing
      expect(described_class.float!(dynamic, "t")).to eql(1.25)
    end

    it "float! solleva TypeError se respond_to_missing? dichiara un to_f che manca" do
      lying = Class.new(Numeric) { def respond_to_missing?(name, include_all = false) = name == :to_f || super }.new
      expect { described_class.float!(lying, "t") }.to raise_error(TypeError, /t deve essere un numero reale, non /)
    end

    it "float! lascia passare un NoMethodError nato dentro un to_f che esiste" do
      inner = Class.new(Numeric) { def to_f = nil.undefined_method_in_to_f }.new
      on_self = Class.new(Numeric) { def to_f = itself.undefined_helper }.new
      by_hand = Class.new(Numeric) { def to_f = raise(NoMethodError, "sollevato da to_f") }.new
      other_to_f = Class.new(Numeric) { def to_f = BasicObject.new.to_f }.new
      expect { described_class.float!(inner, "t") }.to raise_error(NoMethodError, /undefined_method_in_to_f/)
      expect { described_class.float!(on_self, "t") }.to raise_error(NoMethodError, /undefined_helper/)
      expect { described_class.float!(by_hand, "t") }.to raise_error(NoMethodError, "sollevato da to_f")
      expect { described_class.float!(other_to_f, "t") }.to raise_error(NoMethodError, /to_f/)
    end

    # Fourth review of PR #93, finding 3: since the fix of the third review float! does not ask the argument for
    # respond_to?, so a duck that redefines it to deny real? is accepted if real? and to_f work.
    it "float! accetta una duck che nega real? con il suo respond_to?" do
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
  describe "messaggi d'errore senza metodi dell'argomento (ICH-773)" do
    it "enum_value mostra una String rifiutata senza chiamarne inspect" do
      text = +"x"
      def text.inspect = raise("inspect chiamato")
      expect { described_class.enum_value(described_class::SCALES, text, "scale") }
        .to raise_error(ArgumentError, /scale = "x" non valido/)
    end

    it "float! mostra un numero non finito o fuori intervallo senza chiamarne to_s" do
      numeric = Class.new(Numeric) do
        attr_accessor :result

        def to_f = result
        def to_s = raise("to_s chiamato")
      end
      infinite = numeric.new.tap { |n| n.result = Float::INFINITY }
      negative = numeric.new.tap { |n| n.result = -1.0 }
      expect { described_class.float!(infinite, "t") }.to raise_error(ArgumentError, /t = Infinity non è un numero finito/)
      expect { described_class.float!(negative, "t", 0.0..) }
        .to raise_error(ArgumentError, /t = -1\.0 fuori dall'intervallo 0\.0\.\./)
    end

    it "float! mostra ancora il valore dei numeri del core" do
      expect { described_class.float!(2, "t", 0.0..1.0) }.to raise_error(ArgumentError, /t = 2 fuori dall'intervallo/)
      expect { described_class.float!(1.5, "t", 0.0..1.0) }.to raise_error(ArgumentError, /t = 1\.5 fuori dall'intervallo/)
      expect { described_class.float!(Rational(3, 2), "t", 0.0..1.0) }.to raise_error(ArgumentError, %r{t = 3/2 fuori})
    end
  end

  describe "float! (ICH-773)" do
    it "solleva TypeError se to_f non restituisce un Float" do
      numeric = Class.new(Numeric) { def to_f = Rational(1, 2) }
      expect { described_class.float!(numeric.new, "t") }.to raise_error(TypeError, /t: .*#to_f deve restituire un Float/)
    end

    it "solleva TypeError se to_f restituisce un oggetto che si dichiara Float, senza chiamarne i metodi" do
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
      expect { described_class.float!(numeric, "t") }.to raise_error(TypeError, /t: .*#to_f deve restituire un Float, non #<Class:/)
      expect(calls).to be_empty
    end

    it "accetta un oggetto che si dichiara Numeric con un to_f che dà un Float, come ActiveSupport::Duration" do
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
  describe "oggetti dell'utente (ICH-780)" do
    let(:liar) { NcHelpers::Hostile.new(nil?: true, is_a?: true) }

    it "string! rifiuta un oggetto che si dichiara String senza chiamarne i metodi" do
      expect { described_class.string!(liar, "s") }.to raise_error(TypeError, "s deve essere String, non NcHelpers::Hostile")
      expect(liar.calls).to be_empty
    end

    it "string_or_nil! e c_string rifiutano un oggetto che si dichiara nil senza chiamarne i metodi" do
      expect { described_class.string_or_nil!(liar, "s") }.to raise_error(TypeError, /s deve essere String/)
      expect { described_class.c_string(liar, "s") }.to raise_error(TypeError, /s deve essere String/)
      expect(liar.calls).to be_empty
    end

    it "string! restituisce una String del core senza chiamare i metodi di una sottoclasse" do
      sub = NcHelpers::RecordingString.new("àb")
      s = described_class.string!(sub, "s")
      expect(described_class.class_name(s)).to eq("String")
      expect(s).to eq("àb")
      expect(sub.calls).to be_empty
    end

    it "string! non chiama i metodi singleton di una String" do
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

    it "string! converte ancora BINARY e le altre codifiche, senza cambiare l'argomento" do
      binary = "\xC3\xA0".b.freeze
      latin = (+"\xE0").force_encoding(Encoding::ISO_8859_1)
      [binary, latin, "à"].each do |text|
        s = described_class.string!(text, "s")
        expect([s, s.encoding]).to eq(["à", Encoding::UTF_8])
      end
      expect(binary.encoding).to eq(Encoding::BINARY)
      expect(latin.encoding).to eq(Encoding::ISO_8859_1)
    end

    it "c_region rifiuta coordinate che si dichiarano nil senza chiamarne i metodi" do
      expect { described_class.c_region(liar, 0, nil, nil) }.to raise_error(TypeError, /y deve essere Integer/)
      expect { described_class.c_region(0, 0, nil, liar) }.to raise_error(TypeError, /cols deve essere Integer/)
      expect(liar.calls).to be_empty
    end

    it "ptr_of rifiuta un oggetto che si dichiara della classe senza chiamarne is_a? e to_ptr" do
      expect { described_class.ptr_of(liar, Notcurses::Plane, "plane") }
        .to raise_error(TypeError, "plane deve essere Notcurses::Plane, non NcHelpers::Hostile")
      expect(liar.calls).to be_empty
    end

    it "channels_value e channel_value non chiamano value di una sottoclasse" do
      channels = Class.new(Notcurses::Channels) { def value = raise("value dell'utente") }.new(value: 0x1122_3344_5566_7788)
      channel = Class.new(Notcurses::Channel) { def value = raise("value dell'utente") }.new(value: 0xffff_ffff)
      expect(described_class.channels_value(channels)).to eql(0x1122_3344_5566_7788 & described_class::CHANNELS_MASK)
      expect(described_class.channel_value(channel)).to eql(0xffff_ffff & described_class::CHANNEL_MASK)
    end

    it "channels_value e channel_value rifiutano una sottoclasse che non valida il suo valore" do
      unchecked = lambda do |klass, value|
        Class.new(klass) { def initialize(value) = @value = value }.new(value)
      end
      expect { described_class.channels_value(unchecked.call(Notcurses::Channels, liar), "c") }
        .to raise_error(TypeError, /c deve essere Integer/)
      expect { described_class.channel_value(unchecked.call(Notcurses::Channel, liar), "c") }
        .to raise_error(TypeError, /c deve essere Integer/)
      expect(liar.calls).to be_empty
      expect { described_class.channels_value(unchecked.call(Notcurses::Channels, 2**64), "c") }.to raise_error(ArgumentError)
      expect { described_class.channel_value(unchecked.call(Notcurses::Channel, 2**32), "c") }.to raise_error(ArgumentError)
    end
  end

  # ICH-789: the pointer of a wrapper object received as an argument is read with the bound methods of the wrapper, not
  # with the methods of the object: a redefined to_ptr or closed? (subclass or singleton) can close the object and
  # return the freed pointer. The pointer must be an FFI::Pointer that is not NULL.
  describe "ptr_of (ICH-789)" do
    include_context "con un contesto notcurses"

    it "restituisce il puntatore del piano senza chiamare un to_ptr singleton che chiude" do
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

    it "rifiuta un piano chiuso anche con closed? singleton che mente" do
      # without the block of create_child: its ensure would call close with the singleton closed? still false
      plane = nc.stdplane.create_child(rows: 1, cols: 2)
      plane.close
      plane.instance_variable_set(:@seen, [])
      plane.singleton_class.module_eval("def closed?\n  @seen << :closed?\n  false\nend", __FILE__, __LINE__)
      expect { described_class.ptr_of(plane, Notcurses::Plane, "plane") }
        .to raise_error(Notcurses::ClosedError, /oggetto già chiuso/)
      expect(plane.instance_variable_get(:@seen)).to be_empty
    end

    it "rifiuta una sottoclasse con @ptr che non è un FFI::Pointer" do
      unchecked = Class.new(Notcurses::Plane) do
        def initialize
          @ptr = "non un puntatore"
          @closed = false
        end
      end.new
      expect { described_class.ptr_of(unchecked, Notcurses::Plane, "plane") }
        .to raise_error(TypeError, /plane.*puntatore/)
    end

    it "rifiuta un oggetto mai attaccato con @ptr nil" do
      unattached = Class.new(Notcurses::Plane) do
        def initialize
        end
      end.new
      expect { described_class.ptr_of(unattached, Notcurses::Plane, "plane") }
        .to raise_error(TypeError, /plane.*puntatore/)
    end

    it "rifiuta un @ptr NULL" do
      null = Class.new(Notcurses::Plane) do
        def initialize
          @ptr = ::FFI::Pointer::NULL
          @closed = false
        end
      end.new
      expect { described_class.ptr_of(null, Notcurses::Plane, "plane") }
        .to raise_error(TypeError, /plane.*NULL/)
    end

    it "restituisce il puntatore di un piano aperto e accetta nil con nil_ok" do
      nc.stdplane.create_child(rows: 1, cols: 2) do |plane|
        expect(described_class.ptr_of(plane, Notcurses::Plane, "plane").address).to eq(plane.to_ptr.address)
      end
      expect(described_class.ptr_of(nil, Notcurses::Plane, "plane", nil_ok: true)).to be_null
    end
  end

  # ICH-789: the context of a received plane is read from the ivar with the bound core method, not with context, which a
  # user object can redefine to close the plane.
  describe "context_of (ICH-789)" do
    include_context "con un contesto notcurses"

    it "legge @context senza chiamare un context singleton che chiude il piano" do
      nc.stdplane.create_child(rows: 1, cols: 2) do |plane|
        ctx = plane.context
        plane.instance_variable_set(:@seen, [])
        plane.singleton_class.module_eval("def context\n  @seen << :context\n  close\n  nil\nend", __FILE__, __LINE__)
        expect(described_class.context_of(plane)).to equal(ctx)
        expect(plane.instance_variable_get(:@seen)).to be_empty
        expect(plane.closed?).to be(false)
      end
    end

    it "rifiuta un oggetto che si dichiara Plane senza chiamarne i metodi" do
      liar = NcHelpers::Hostile.new(is_a?: true)
      expect { described_class.context_of(liar) }
        .to raise_error(TypeError, "plane deve essere Notcurses::Plane, non NcHelpers::Hostile")
      expect(liar.calls).to be_empty
    end
  end

  # ICH-789: array! and hash! copy a user collection into a core one without calling its methods (each, reduce, to_ary,
  # to_hash...): those methods can close the target after the pointer is read.
  describe "array! e hash! (ICH-789)" do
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

    it "array! copia in un Array esatto senza chiamare metodi di una sottoclasse o singleton" do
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

    it "hash! copia in un Hash esatto senza chiamare metodi di una sottoclasse o singleton" do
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

    it "array! e hash! rifiutano un oggetto che si dichiara Array o Hash senza chiamarne i metodi" do
      liar = NcHelpers::Hostile.new(is_a?: true)
      expect { described_class.array!(liar, "list") }
        .to raise_error(TypeError, "list deve essere Array, non NcHelpers::Hostile")
      expect { described_class.hash!(liar, "opts") }
        .to raise_error(TypeError, "opts deve essere Hash, non NcHelpers::Hostile")
      expect { described_class.array!({a: 1}, "list") }.to raise_error(TypeError, /list deve essere Array, non Hash/)
      expect { described_class.hash!([1], "opts") }.to raise_error(TypeError, /opts deve essere Hash, non Array/)
      expect(liar.calls).to be_empty
    end
  end

  # ICH-789: shown shows an argument in the error messages without calling its methods; a String shows the original
  # bytes (also BINARY), another object only its class.
  describe "shown (ICH-789)" do
    it "mostra una String con i byte originali anche se è una sottoclasse con metodi che registrano" do
      text = NcHelpers::RecordingString.new("\u00e9\t".b)
      expect(described_class.shown(text)).to eq('"\xC3\xA9\t"')
      expect(text.calls).to be_empty
    end

    it "mostra i valori del core e la classe degli altri oggetti senza chiamarne i metodi" do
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
    it "non chiama reduce di una sottoclasse di Array" do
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

    it "mantiene il comportamento per Symbol, Integer e Array annidati e rifiuta un non Array" do
      styles = described_class::STYLES
      expect(described_class.styles_mask([:bold, [styles[:italic]], styles[:underline]]))
        .to eq(styles[:bold] | styles[:italic] | styles[:underline])
      expect(described_class.styles_mask([])).to eq(0)
      expect { described_class.styles_mask(:bold) }.to raise_error(TypeError, /styles deve essere Array/)
    end
  end

  # ICH-789: styles_value copies the Array before reduce and does not call class of the argument in the message:
  # styles=, set_base and box call styles_value after the pointer is read.
  describe "styles_value (ICH-789)" do
    it "non chiama reduce di una sottoclasse di Array" do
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

    it "rifiuta un oggetto dell'utente senza chiamarne metodi" do
      hostile = NcHelpers::Hostile.new
      expect { described_class.styles_value(hostile) }
        .to raise_error(TypeError, /non NcHelpers::Hostile/)
      expect(hostile.calls).to be_empty
    end
  end

  # ICH-789: check_ptr! does not call nil?/null? of the argument; an object that is not an FFI::Pointer gives TypeError.
  describe "check_ptr! (ICH-789)" do
    it "rifiuta un oggetto che non è FFI::Pointer senza chiamarne nil? o null?" do
      liar = NcHelpers::Hostile.new(nil?: false, null?: false)
      expect { described_class.check_ptr!(liar, Notcurses::PlaneError, "ncplane*") }
        .to raise_error(TypeError, "ncplane*: NcHelpers::Hostile non è ::FFI::Pointer")
      expect(liar.calls).to be_empty
    end

    it "tratta nil e NULL come errore del contratto e restituisce un puntatore valido" do
      ptr = ::FFI::MemoryPointer.new(:int)
      expect { described_class.check_ptr!(nil, Notcurses::PlaneError, "ncplane*") }
        .to raise_error(Notcurses::PlaneError, "ncplane* ha restituito NULL")
      expect { described_class.check_ptr!(::FFI::Pointer::NULL, Notcurses::PlaneError, "ncplane*") }
        .to raise_error(Notcurses::PlaneError, "ncplane* ha restituito NULL")
      expect(described_class.check_ptr!(ptr, Notcurses::PlaneError, "ncplane*")).to equal(ptr)
    end
  end

  # ICH-789: bool! and segments_width do not call inspect of the argument in the error message.
  describe "messaggi senza inspect dell'argomento (ICH-789)" do
    it "bool! mostra la classe di un oggetto senza chiamarne inspect o ==" do
      hostile = NcHelpers::Hostile.new(inspect: "falso", class: "finta")
      expect { described_class.bool!(hostile, "flag") }
        .to raise_error(TypeError, "flag deve essere true o false, non #<NcHelpers::Hostile>")
      expect(hostile.calls).to be_empty
    end

    it "segments_width mostra i byte originali della String senza chiamarne inspect" do
      text = NcHelpers::RecordingString.new("a\u0001")
      segments = [described_class.string!(text, "text")]
      expect { described_class.segments_width(text, segments) }
        .to raise_error(ArgumentError, /text = "a\\u0001": notcurses non riesce a misurare/)
      expect(text.calls).to be_empty
    end
  end
end
