# Generated from notcurses 3.0.17
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../../support/nc_helpers"

# Job delle spec: moduli, perché un job deve essere condivisibile fra Ractor.
module BackgroundSpecJobs
  module Square
    def self.call(x) = x * x
  end

  module ThreadId
    def self.call = Thread.current.object_id
  end

  module Big
    def self.call(n) = "x" * n
  end

  module Size
    def self.call(a) = a.size
  end

  # Gira fino a Job#cancel: senza il controllo il Ractor resterebbe vivo.
  module Spin
    def self.call
      n = 0
      n += 1 until Notcurses::UI::Job.cancelled?
      n
    end
  end

  module Fail
    def self.call(klass) = raise(klass, "fallito nel job")
  end

  module NoMethod
    def self.call = nil.undefined_in_job
  end

  # Lo stesso oggetto non frozen due volte nel risultato: con move: true arrivava rotto (review della PR #49).
  module Repeated
    def self.call
      s = +"x"
      [s, s, {a: s, b: s}]
    end
  end

  module ReadFlag
    def self.call = Notcurses::UI::Job.cancelled?
  end

  # Un Ractor annidato: con un secondo thread nel Ractor del job, su Ruby 3.x l'attesa si bloccherebbe.
  module Nested
    def self.call
      inner = Ractor.new { 6 * 7 }
      inner.respond_to?(:value) ? inner.value : inner.take
    end
  end
end

RSpec.describe Notcurses::UI::EventLoop, "#background" do
  include_context "con un contesto notcurses"

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Ciclo con un timer di sicurezza: un risultato che non arriva fa fallire l'esempio (:timeout).
  def new_loop
    ev = described_class.new(nc)
    ev.after(5) { ev.stop && (@timed_out = true) }
    ev
  end

  def run_loop(ev)
    @timed_out = false
    reason = ev.run
    @timed_out ? :timeout : reason
  end

  # Attende che resti solo il Ractor principale: il Ractor di un job finisce appena il job restituisce.
  def wait_ractors(limit = 3)
    deadline = clock + limit
    sleep 0.01 until Ractor.count == 1 || clock > deadline
    Ractor.count
  end

  def registered = Notcurses::UI::Job.instance_variable_get(:@jobs)

  it "controlla gli argomenti prima di avviare un Ractor" do
    ev = new_loop
    expect { ev.background(BackgroundSpecJobs::Square, 2) }.to raise_error(ArgumentError, /serve un blocco/)
    expect { ev.background(->(x) { x }, 2) { nil } }.to raise_error(ArgumentError, /un modulo con self.call/)
    expect { ev.background(42) { nil } }.to raise_error(ArgumentError, /rispondere a call/)
    expect { ev.background(BackgroundSpecJobs::Square, 2, on_error: 1) { nil } }.to raise_error(TypeError, /on_error/)
    expect(Ractor.count).to eq(1)
  end

  it "un argomento che non si può copiare solleva nel chiamante, e il job non resta registrato" do
    ev = new_loop
    before = registered.size
    expect { ev.background(BackgroundSpecJobs::Square, proc { 1 }) { nil } }.to raise_error(TypeError)
    expect(registered.size).to eq(before)
    expect(ev.instance_variable_get(:@jobs)).to be_empty
  end

  it "il blocco riceve il risultato nel thread del ciclo, e il job gira in un altro thread" do
    ev = new_loop
    seen = []
    done = -> { ev.stop if seen.size == 3 }
    ev.background(BackgroundSpecJobs::Square, 12) { |r| seen << [r, Thread.current] && done.call }
    ev.background(BackgroundSpecJobs::ThreadId) { |id| seen << [:job_thread, id != Thread.current.object_id] && done.call }
    ev.background(BackgroundSpecJobs::Big, 1 << 20) { |s| seen << [:big, s.size] && done.call }
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to contain_exactly([144, Thread.current], [:job_thread, true], [:big, 1 << 20])
    expect(ev.instance_variable_get(:@jobs)).to be_empty
  end

  it "un risultato con lo stesso oggetto non frozen due volte arriva intatto" do
    ev = new_loop
    seen = nil
    errors = []
    ev.background(BackgroundSpecJobs::Repeated, on_error: lambda { |e|
      errors << e
      ev.stop
    }) do |r|
      seen = r
      ev.stop
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(errors).to be_empty
    s, again, hash = seen
    expect([s, again, hash[:a], hash[:b]].map { |x| x.upcase }).to eq(%w[X X X X])
    expect(again).to equal(s)
  end

  it "un job chiamato fuori da run consegna al run successivo" do
    ev = new_loop
    seen = []
    ev.background(BackgroundSpecJobs::Square, 3) do |r|
      seen << r
      ev.stop
    end
    expect(wait_ractors).to eq(1)
    expect(seen).to be_empty
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to eq([9])
  end

  it "uno StandardError del job va a on_error:, con il backtrace del job" do
    ev = new_loop
    errors = []
    ev.background(BackgroundSpecJobs::Fail, ArgumentError, on_error: lambda { |e|
      errors << e
      ev.stop
    }) { raise "il blocco non deve girare" }
    expect(run_loop(ev)).to eq(:stop)
    expect(errors.map(&:class)).to eq([ArgumentError])
    expect(errors.first.message).to eq("fallito nel job")
    expect(errors.first.backtrace.first).to include("background_spec.rb")
  end

  it "senza on_error: uno StandardError esce da run" do
    ev = new_loop
    ev.background(BackgroundSpecJobs::Fail, KeyError) { nil }
    expect { ev.run }.to raise_error(KeyError, "fallito nel job")
    expect(ev).not_to be_running
  end

  it "un'eccezione che non è uno StandardError esce da run anche con on_error:" do
    ev = new_loop
    errors = []
    ev.background(BackgroundSpecJobs::Fail, NotImplementedError, on_error: ->(e) { errors << e }) { nil }
    expect { ev.run }.to raise_error(NotImplementedError)
    expect(errors).to be_empty
  end

  it "un'eccezione del blocco o di on_error: esce da run" do
    ev = new_loop
    ev.background(BackgroundSpecJobs::Square, 2) { raise IndexError, "dal blocco" }
    expect { ev.run }.to raise_error(IndexError, "dal blocco")
    ev = new_loop
    ev.background(BackgroundSpecJobs::Fail, ArgumentError, on_error: ->(_e) { raise RangeError, "da on_error" }) { nil }
    expect { ev.run }.to raise_error(RangeError, "da on_error")
  end

  it "un'eccezione che non si copia arriva come RuntimeError con classe e messaggio (NoMethodError su Ruby 3.x)" do
    # facts.rb dello studio ICH-601 (fatto 8): su Ruby 4.0 un NoMethodError con ricevente nil si copia. Una prova
    # qui attenderebbe un Ractor nel Ractor principale, che su Ruby 3.x si blocca dopo il primo job (vedi background)
    copies = RUBY_VERSION.to_i >= 4
    ev = new_loop
    errors = []
    ev.background(BackgroundSpecJobs::NoMethod, on_error: lambda { |e|
      errors << e
      ev.stop
    }) { nil }
    expect(run_loop(ev)).to eq(:stop)
    if copies
      expect(errors.map(&:class)).to eq([NoMethodError])
    else
      expect(errors.map(&:class)).to eq([RuntimeError])
      expect(errors.first.message).to start_with("NoMethodError: ")
    end
    expect(errors.first.backtrace.first).to include("background_spec.rb")
  end

  it "dopo cancel il calcolo si ferma, se il job controlla Job.cancelled?, e il blocco non arriva" do
    ev = new_loop
    seen = []
    job = ev.background(BackgroundSpecJobs::Spin) { |n| seen << n }
    ev.after(0.05) { job.cancel }
    ev.after(0.3) { ev.stop }
    expect(run_loop(ev)).to eq(:stop)
    expect(job).to be_cancelled
    expect(wait_ractors).to eq(1)
    expect(seen).to be_empty
    expect(job.cancel).to equal(job)
  end

  it "dopo cancel il blocco non arriva anche con il risultato già nella coda di post" do
    ev = new_loop
    seen = []
    job = ev.background(BackgroundSpecJobs::Square, 5) { |r| seen << r }
    queue = ev.instance_variable_get(:@queue)
    deadline = clock + 3
    sleep 0.01 until !queue.empty? || clock > deadline
    expect(queue).not_to be_empty
    job.cancel
    ev.post { ev.stop }
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to be_empty
    expect(ev.instance_variable_get(:@jobs)).to be_empty
  end

  it "all'uscita di run i job non consegnati ricevono cancel, e run non li attende" do
    ev = new_loop
    seen = []
    job = ev.background(BackgroundSpecJobs::Spin) { |n| seen << n }
    ev.after(0.05) { ev.stop }
    started = clock
    expect(run_loop(ev)).to eq(:stop)
    expect(clock - started).to be < 1
    expect(job).to be_cancelled
    expect(ev.instance_variable_get(:@jobs)).to be_empty
    expect(wait_ractors).to eq(1)
    ev.post { ev.stop }
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to be_empty
  end

  it "un job consegnato non risulta cancellato, e cancel dopo la consegna non cambia niente" do
    ev = new_loop
    job = ev.background(BackgroundSpecJobs::Square, 4) { ev.stop }
    expect(run_loop(ev)).to eq(:stop)
    expect(job.cancel).to equal(job)
    expect(job).not_to be_cancelled
    expect(job.inspect).to include("done")
  end

  # Senza un lock il secondo thread leggeva la categoria già spenta dal primo e la ripristinava spenta (review della
  # PR #49). L'argomento grande allunga la copia dentro Ractor.new, e quindi la finestra.
  it "due thread che chiamano background insieme lasciano Warning[:experimental] com'era" do
    previous = Warning[:experimental]
    Warning[:experimental] = true
    ev = new_loop
    big = Array.new(1_000_000) { |i| "s#{i}" }
    seen = []
    threads = Array.new(2) do
      Thread.new { ev.background(BackgroundSpecJobs::Size, big) { |n| seen << n } } # rubocop:disable ThreadSafety/NewThread -- due chiamanti insieme
    end
    threads.each(&:join)
    expect(Warning[:experimental]).to be(true)
    ev.every(0.01) { ev.stop if seen.size == 2 }
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to eq([1_000_000, 1_000_000])
  ensure
    Warning[:experimental] = previous
  end

  # Da un altro thread durante run il job poteva consegnare prima di entrare fra i job aperti, e restarci fino alla
  # fine di run (review della PR #49): come async, background solleva, e il messaggio consiglia post.
  it "durante run, da un altro thread, solleva Error; con post il job parte dal thread del ciclo" do
    ev = new_loop
    seen = []
    error = nil
    ev.after(0.05) do
      Thread.new do # rubocop:disable ThreadSafety/NewThread -- un chiamante fuori dal thread del ciclo
        ev.background(BackgroundSpecJobs::Square, 2) { |r| seen << r }
      rescue Notcurses::Error => e
        error = e
        ev.post do
          ev.background(BackgroundSpecJobs::Square, 3) do |r|
            seen << r
            ev.stop
          end
        end
      end
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(error&.message).to include("post { background(...) }")
    expect(seen).to eq([9])
    expect(ev.instance_variable_get(:@jobs)).to be_empty
  end

  it "Job.cancelled? fuori da un job è false" do
    expect(Notcurses::UI::Job.cancelled?).to be(false)
  end

  it "un job può attendere un suo Ractor annidato" do
    ev = new_loop
    seen = []
    ev.background(BackgroundSpecJobs::Nested) do |r|
      seen << r
      ev.stop
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to eq([42])
  end

  it "App eredita background" do
    app = Notcurses::UI::App.new(nc)
    seen = []
    app.after(5) { app.stop }
    app.background(BackgroundSpecJobs::Square, 6) do |r|
      seen << r
      app.stop
    end
    expect(app.run).to eq(:stop)
    expect(seen).to eq([36])
  ensure
    app&.close
  end
end

# Il corpo del Ractor di un job, eseguito qui nel Ractor principale con un canale finto: la coverage non conta il
# codice che gira negli altri Ractor, e un canale finto prova anche il ripiego per un'eccezione che non si copia, che
# su Ruby 4.0 un NoMethodError con ricevente nil non raggiunge.
RSpec.describe Notcurses::UI::Job, "corpo del Ractor" do
  # Registra i messaggi come Ractor#send; con fail_error il primo messaggio d'errore solleva, come la copia di
  # un'eccezione che contiene un oggetto non copiabile.
  let(:channel_class) do
    Class.new do
      attr_reader :messages

      def initialize(fail_error: false)
        @messages = []
        @fail_error = fail_error
      end

      def send(message, move: false)
        if @fail_error && message[1] == :error
          @fail_error = false
          raise TypeError, "allocator undefined for Thread"
        end
        @messages << [message, move]
      end
    end
  end

  let(:runner) { described_class.const_get(:RUNNER) }
  let(:handle) { described_class.new(nil, proc {}, nil) }

  it "manda il risultato per copia, e il job legge il flag della cancellazione" do
    out = channel_class.new
    runner.call(out, 7, handle.flag, BackgroundSpecJobs::Square, 9)
    handle.cancel
    runner.call(out, 8, handle.flag, BackgroundSpecJobs::ReadFlag)
    expect(out.messages).to eq([[[7, :ok, 81], false], [[8, :ok, true], false]])
    expect(described_class.cancelled?).to be(false) # il corpo toglie il flag dopo il job
  end

  it "manda l'eccezione con il backtrace e la classe decisa sull'originale" do
    out = channel_class.new
    runner.call(out, 1, handle.flag, BackgroundSpecJobs::Fail, KeyError)
    runner.call(out, 2, handle.flag, BackgroundSpecJobs::Fail, NotImplementedError)
    (id, status, error, trace, standard), move = out.messages.first
    expect([id, status, error.class, standard, move]).to eq([1, :error, KeyError, true, false])
    expect(trace.first).to include("background_spec.rb")
    expect(out.messages.last.first.values_at(0, 2, 4).map { |v| v.is_a?(Exception) ? v.class : v })
      .to eq([2, NotImplementedError, false])
  end

  it "un'eccezione che non si copia diventa RuntimeError con classe e messaggio, con lo stesso backtrace" do
    out = channel_class.new(fail_error: true)
    runner.call(out, 3, handle.flag, BackgroundSpecJobs::Fail, IndexError)
    (id, status, error, trace, standard), = out.messages.first
    expect([id, status, error.class, error.message, standard]).to eq([3, :error, RuntimeError, "IndexError: fallito nel job", true])
    expect(trace.first).to include("background_spec.rb")
  end
end

RSpec.describe Notcurses::UI::Job, "in un processo nuovo" do
  # Il warning «experimental» esce una sola volta per processo, al primo Ractor.new riuscito: serve un processo
  # senza Ractor. Il primo Ractor.new fallisce (un Proc non si copia) e non consuma il warning.
  it "stderr resta vuoto: nessun warning experimental e nessun terminated with exception" do
    script = <<~RUBY
      require "notcurses"
      module Fail
        def self.call = raise(ArgumentError, "fallito")
      end
      module Square
        def self.call(x) = x * x
      end
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(5) { ev.stop }
        begin
          ev.background(Square, proc { 1 }) { nil }
        rescue TypeError
          nil
        end
        seen = []
        ev.background(Fail, on_error: ->(e) { seen << e.message }) { nil }
        ev.background(Square, 3) { |r| seen << r }
        ev.every(0.01) { ev.stop if seen.size == 2 }
        ev.run
        $stdout.write("seen \#{seen.sort_by(&:to_s).inspect}\\n")
      end
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("seen [9, \"fallito\"]\n")
  end

  # Con move: true Ruby 3.4.12 andava in segmentation fault nel GC già con 2 job concorrenti che restituiscono String
  # non frozen (review della PR #49): il caso gira in un figlio, e la suite sopravvive al crash.
  it "più job concorrenti che restituiscono String non frozen consegnano tutti, senza crash" do
    script = <<~RUBY
      require "notcurses"
      module Strings
        def self.call(id) = Array.new(10) { |k| "\#{id}-\#{k}" }
      end
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      Notcurses::Context.open(**opts) do |nc|
        got = []
        3.times do |wave|
          ev = Notcurses::UI::EventLoop.new(nc)
          ev.after(10) { ev.stop }
          5.times do |i|
            ev.background(Strings, wave * 5 + i) do |r|
              got << r
              ev.stop if got.size == (wave + 1) * 5
            end
          end
          ev.run
        end
        $stdout.write("consegnati \#{got.size}, String \#{got.flatten.size}\\n")
      end
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 30)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("consegnati 15, String 150\n")
  end

  # Con un secondo thread nel Ractor del job (il prototipo dello studio ICH-601) l'exit durava circa 1 s.
  it "l'exit del processo con un job che non controlla Job.cancelled? non ha ritardo" do
    script = <<~RUBY
      require "notcurses"
      module Forever
        def self.call = loop { nil }
      end
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.background(Forever) { nil }
        ev.after(0.1) { ev.stop }
        ev.run
      end
      $stdout.write("exit \#{Process.clock_gettime(Process::CLOCK_MONOTONIC)}\\n")
      exit 0
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    ended = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    at = output[/\Aexit (\d+\.\d+)\n\z/, 1]
    expect(at).not_to be_nil, output
    expect(ended - Float(at)).to be < 0.5
  end
end
