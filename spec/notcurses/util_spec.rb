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

  describe "float! (ICH-773)" do
    it "solleva TypeError se to_f non restituisce un Float" do
      numeric = Class.new(Numeric) { def to_f = Rational(1, 2) }
      expect { described_class.float!(numeric.new, "t") }.to raise_error(TypeError, /t: .*#to_f deve restituire un Float/)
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
