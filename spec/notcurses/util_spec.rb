# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# ICH-773: i controlli dei numeri restituivano al wrapper l'oggetto dell'utente
# che ridefinisce is_a?(Integer), o il to_f dell'utente; il wrapper lo passava
# al C, e ruby-ffi ne chiama to_int nella conversione, dopo la lettura dei
# puntatori. Un to_int che chiude il piano faceva arrivare al C memoria liberata.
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

  # Review della PR #93, finding 2: i messaggi d'errore chiamavano class e inspect dell'argomento rifiutato, e un
  # oggetto derivato da BasicObject, che non li ha, dava NoMethodError al posto dell'eccezione del contratto.
  describe "messaggi d'errore con un argomento derivato da BasicObject (ICH-773)" do
    let(:proxy) { Class.new(BasicObject) { def is_a?(klass) = klass == ::Integer }.new }

    it "int! solleva TypeError" do
      expect { described_class.int!(proxy, "v") }.to raise_error(TypeError, /v deve essere Integer, non #<Class:/)
    end

    it "enum_value solleva ArgumentError" do
      expect { described_class.enum_value(described_class::SCALES, proxy, "scale") }
        .to raise_error(ArgumentError, /scale = #<#<Class:.*>> non valido: usa uno di :none/)
    end

    # Review mirata della PR #93, finding 2: il primo controllo di float! chiamava is_a? e real? dell'argomento.
    it "float! solleva TypeError con un argomento derivato da BasicObject o senza real?" do
      bare = BasicObject.new
      numeric_proxy = Class.new(BasicObject) { def is_a?(klass) = klass == ::Numeric }.new
      no_real = Class.new { def is_a?(klass) = klass == Numeric || super }.new
      [bare, numeric_proxy, no_real].each do |value|
        expect { described_class.float!(value, "t") }.to raise_error(TypeError, /t deve essere un numero reale, non /)
      end
    end

    # Terza review della PR #93, finding 1 e 4: un vero Numeric senza real? o senza to_f dava NoMethodError, e
    # Numeric === accettava una sottoclasse che non si dichiara Numeric.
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

    # Terza review della PR #93, finding 2: Kernel === rifiutava un proxy derivato da BasicObject (Delegator) che
    # si dichiara Numeric e ha real? e to_f.
    it "float! accetta un SimpleDelegator che si dichiara Numeric" do
      require "delegate"
      proxy = Class.new(SimpleDelegator) { def is_a?(klass) = klass == Numeric || super }.new(1.25)
      expect(described_class.float!(proxy, "t")).to eql(1.25)
    end

    # Quarta review della PR #93, finding 1 e 2: conta l'esito della chiamata, non respond_to?. Un to_f gestito da
    # method_missing va accettato, un to_f dichiarato da respond_to_missing? ma assente dà TypeError.
    it "float! accetta un Numeric che gestisce to_f con method_missing" do
      # senza respond_to_missing? di proposito: è il proxy che la review ha trovato rifiutato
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

    # Quarta review della PR #93, finding 3: dal fix della terza review float! non chiede respond_to? all'argomento,
    # quindi una duck che lo ridefinisce per negare real? è accettata se real? e to_f funzionano.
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

  # Review mirata della PR #93, finding 1 e 3: enum_value chiamava inspect di una String rifiutata, float! to_s del
  # numero non finito o fuori intervallo; un metodo che solleva sostituiva l'ArgumentError del contratto.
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
end
