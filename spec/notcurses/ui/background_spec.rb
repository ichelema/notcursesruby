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

  # Con la copia del risultato un Proc non passava (allocator undefined for Proc) e arrivava come errore.
  module ProcResult
    def self.call = proc { 6 * 7 }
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

  # Review della PR #72: Ractor.new copiava gli argomenti con il lock del registro preso, e il thread di consegna non
  # consegnava i job degli altri cicli fino alla fine della copia (con 1 500 000 String, 600-850 ms).
  it "Ractor.new copia gli argomenti senza il lock del registro" do
    lock = Notcurses::UI::Job.instance_variable_get(:@lock)
    held = nil
    allow(Notcurses::UI::Job).to receive(:spawn).and_wrap_original do |original, *args|
      held = lock.owned?
      original.call(*args)
    end
    ev = new_loop
    ev.background(BackgroundSpecJobs::Square, 4) { ev.stop }
    expect(run_loop(ev)).to eq(:stop)
    expect(held).to be(false)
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

  # Il risultato è il valore finale del Ractor del job, e non si copia (ICH-619): con la copia, su Ruby 3.x un
  # NoMethodError non passava (allocator undefined for RubyVM::InstructionSequence) e arrivava come RuntimeError.
  it "un NoMethodError del job arriva com'è, con il backtrace del job, su ogni versione" do
    ev = new_loop
    errors = []
    ev.background(BackgroundSpecJobs::NoMethod, on_error: lambda { |e|
      errors << e
      ev.stop
    }) { nil }
    expect(run_loop(ev)).to eq(:stop)
    expect(errors.map(&:class)).to eq([NoMethodError])
    expect(errors.first.message).to include("undefined_in_job")
    expect(errors.first.backtrace.first).to include("background_spec.rb")
  end

  it "un Proc nel risultato arriva e si chiama: il risultato non si copia" do
    ev = new_loop
    seen = nil
    errors = []
    ev.background(BackgroundSpecJobs::ProcResult, on_error: lambda { |e|
      errors << e
      ev.stop
    }) do |r|
      seen = r
      ev.stop
    end
    expect(run_loop(ev)).to eq(:stop)
    expect(errors).to be_empty
    expect(seen.call).to eq(42)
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

# Il corpo del Ractor di un job, eseguito qui nel Ractor principale con un pipe vero: la coverage non conta il codice
# che gira negli altri Ractor.
RSpec.describe Notcurses::UI::Job, "corpo del Ractor" do
  let(:runner) { described_class.const_get(:RUNNER) }
  let(:handle) { described_class.new(nil, proc {}, nil) }
  let(:pipe) { IO.pipe }

  after { pipe.each(&:close) }

  # Gli id che il corpo ha scritto nel pipe, 8 byte ciascuno.
  def ids(count) = Array.new(count) { pipe.first.read(8).unpack1("Q") }

  it "restituisce il risultato come valore finale, scrive l'id nel pipe, e il job legge il flag della cancellazione" do
    first = runner.call(pipe.last.fileno, 7, handle.flag, BackgroundSpecJobs::Square, 9)
    handle.cancel
    second = runner.call(pipe.last.fileno, 8, handle.flag, BackgroundSpecJobs::ReadFlag)
    expect([first, second]).to eq([[:ok, 81], [:ok, true]])
    expect(ids(2)).to eq([7, 8])
    expect(described_class.cancelled?).to be(false) # il corpo toglie il flag dopo il job
    expect(pipe.last).not_to be_closed # il pipe è di tutto il processo: il corpo non lo chiude
  end

  it "restituisce l'eccezione originale, con il backtrace del job" do
    standard = runner.call(pipe.last.fileno, 1, handle.flag, BackgroundSpecJobs::Fail, KeyError)
    other = runner.call(pipe.last.fileno, 2, handle.flag, BackgroundSpecJobs::Fail, NotImplementedError)
    expect([standard.first, standard.last.class, other.first, other.last.class])
      .to eq([:error, KeyError, :error, NotImplementedError])
    expect(standard.last.backtrace.first).to include("background_spec.rb")
    expect(ids(2)).to eq([1, 2])
  end
end

# Il valore finale del Ractor di un job e la consegna dei job pronti, con Ractor finti: la coverage gira su Ruby 4.0,
# che non ha take.
RSpec.describe Notcurses::UI::Job, "valore finale" do
  def final_value(ractor) = described_class.send(:final_value, ractor)

  def deliver_ready(id, deadline) = described_class.send(:deliver_ready, id, deadline)

  # Come un Ractor di Ruby 3.x: niente value, e lo stato in fondo a inspect, "terminated" dopo running chiamate.
  let(:ractor3) do
    Class.new do
      def initialize(running) = (@running = running)

      def inspect = (@running -= 1).positive? ? "#<Ractor:#9 job.rb:1 running>" : "#<Ractor:#9 job.rb:1 terminated>"

      def take = [:ok, @running]
    end
  end

  # Un Ractor il cui value solleva error.
  let(:failing) do
    Class.new do
      def initialize(error) = (@error = error)

      def value = raise(@error)
    end
  end

  # Un job finto: ricorda la consegna.
  let(:job_class) { Struct.new(:delivered) { def deliver(*message) = (self.delivered = message) } }

  it "su Ruby 3.x un Ractor è pronto solo quando risulta finito; su Ruby 4.0 subito" do
    ractor = ractor3.new(2)
    expect([described_class.send(:ready?, ractor), described_class.send(:ready?, ractor)]).to eq([false, true])
    expect(described_class.send(:ready?, failing.new(nil))).to be(true)
    expect(final_value(ractor3.new(1))).to eq([:ok, 1])
  end

  # Gli id negativi non arrivano mai nel pipe: il thread di consegna vero non li tocca.
  it "un job non pronto aspetta senza consegnare; alla scadenza si consegna, e senza Ractor aspetta start" do
    registry = described_class.instance_variable_get(:@jobs)
    lock = described_class.instance_variable_get(:@lock)
    later = Notcurses::Util.monotonic + 60
    alive = job_class.new
    lock.synchronize { registry[-1] = [alive, nil] }
    expect(deliver_ready(-1, later)).to be(false) # Ractor.new non ancora tornato in start
    expect(deliver_ready(-1, 0)).to be(false) # anche dopo la scadenza: start aggiunge il Ractor, o toglie il job
    lock.synchronize { registry[-1] = [alive, ractor3.new(100)] }
    expect(deliver_ready(-1, later)).to be(false) # Ractor ancora vivo
    expect(alive.delivered).to be_nil
    expect(deliver_ready(-1, 0)).to be(true) # scaduto: take arriva comunque
    expect(alive.delivered&.first).to eq(:ok)
    expect(deliver_ready(-3, later)).to be(true) # id sconosciuto: per esempio un job tolto da start
    expect(registry.keys & [-1]).to be_empty
  ensure
    lock&.synchronize { registry.delete(-1) }
  end

  it "un errore di take o value arriva come errore del job, con la causa di Ractor::RemoteError" do
    cause = KeyError.new("nel job")
    remote = begin
      begin
        raise cause
      rescue KeyError
        raise Ractor::RemoteError, "remota"
      end
    rescue Ractor::RemoteError => e
      e
    end
    closed = Ractor::ClosedError.new("chiuso")
    expect(final_value(failing.new(remote))).to eq([:error, cause])
    expect(final_value(failing.new(closed))).to eq([:error, closed])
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

  # ICH-619: su Ruby 3.3 e 3.4 il Ractor.receive del thread di consegna bloccava il processo intero con molti job
  # concorrenti che restituiscono molte String: circa un'esecuzione su quattro con 8 job per 20 ondate e 300 String.
  # Qui 8 job per 200 ondate, dieci volte quel carico nello stesso processo.
  it "molti job concorrenti che restituiscono molte String consegnano tutti, senza bloccare il processo" do
    script = <<~RUBY
      require "notcurses"
      module Strings
        def self.call(n) = Array.new(n) { |i| "s\#{i}" }
      end
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      got = 0
      Notcurses::Context.open(**opts) do |nc|
        200.times do
          ev = Notcurses::UI::EventLoop.new(nc)
          ev.after(10) { ev.stop }
          seen = 0
          8.times do
            ev.background(Strings, 300) do |r|
              seen += 1 if r.size == 300 && r.last == "s299"
              ev.stop if seen == 8
            end
          end
          ev.run
          got += seen
        end
      end
      $stdout.write("consegnati \#{got}\\n")
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 60)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("consegnati 1600\n")
  end

  # Prima di ICH-619 il thread di consegna restava in Ractor.receive: su Ruby 3.1 un take dell'applicazione non
  # tornava, su 3.3 e 3.4 tornava ma il processo non usciva (fatto 4 dello studio ICH-601: due thread dello stesso
  # Ractor che attendono insieme un Ractor si bloccano). La seconda parte prova la finestra fra l'id nel pipe e la fine
  # del Ractor del job: su Ruby 3.x il thread di consegna non entra in take finché il Ractor non è finito.
  it "l'applicazione attende un suo Ractor dopo un job e durante una consegna, e il processo esce" do
    script = <<~RUBY
      require "notcurses"
      Warning[:experimental] = false
      def wait_for(r) = r.respond_to?(:value) ? r.value : r.take
      module Square
        def self.call(x) = x * x
      end
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      got = nil
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(5) { ev.stop }
        ev.background(Square, 3) do |r|
          got = r
          ev.stop
        end
        ev.run
      end
      after = wait_for(Ractor.new { 6 * 7 })
      # come il thread di consegna, con un job finto (id negativo, che non arriva mai nel pipe)
      busy = Ractor.new do
        sleep 0.3
        [:ok, 5]
      end
      job = Struct.new(:message) { def deliver(*message) = (self.message = message) }.new
      Notcurses::UI::Job.instance_variable_get(:@lock).synchronize do
        Notcurses::UI::Job.instance_variable_get(:@jobs)[-1] = [job, busy]
      end
      deadline = Notcurses::Util.monotonic + 5
      taker = Thread.new { sleep 0.0002 until Notcurses::UI::Job.send(:deliver_ready, -1, deadline) }
      sleep 0.05
      during = wait_for(Ractor.new { 7 * 6 })
      taker.join
      $stdout.write("consegnato \#{got}, dopo \#{after}, durante \#{during}, valore \#{job.message.inspect}\\n")
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("consegnato 9, dopo 42, durante 42, valore [:ok, 5]\n")
  end

  # Il pipe e il thread di consegna sono del processo: il figlio di fork non ha il thread, e scriverebbe i suoi id nel
  # pipe del padre. Il primo background del figlio riparte con un pipe e un thread suoi.
  it "nel figlio di fork background consegna, e il padre continua a consegnare" do
    script = <<~RUBY
      require "notcurses"
      module Square
        def self.call(x) = x * x
      end
      OPTS = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      def square(x)
        got = :nessuno
        Notcurses::Context.open(**OPTS) do |nc|
          ev = Notcurses::UI::EventLoop.new(nc)
          ev.after(3) { ev.stop }
          ev.background(Square, x) do |r|
            got = r
            ev.stop
          end
          ev.run
        end
        got
      end
      before = square(3)
      rd, wr = IO.pipe
      pid = fork do
        rd.close
        wr.write(square(4).to_s)
        wr.close
        exit!(0)
      end
      wr.close
      child = rd.read
      Process.wait(pid)
      $stdout.write("padre \#{before}, figlio \#{child}, padre dopo \#{square(5)}\\n")
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("padre 9, figlio 16, padre dopo 25\n")
  end

  # Su Ruby 3.x il thread di consegna aspetta che il Ractor del job risulti finito, e un thread lasciato vivo dal job
  # ritarda la fine del Ractor: dopo 1 s il thread prende comunque il valore. Su Ruby 4.0 value non aspetta il thread.
  it "un job che lascia un thread vivo nel suo Ractor consegna entro circa 1 s" do
    script = <<~RUBY
      require "notcurses"
      module Lingering
        def self.call
          Thread.new { sleep 3 }
          :fatto
        end
      end
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      got = nil
      elapsed = nil
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(5) { ev.stop }
        t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        ev.background(Lingering) do |r|
          got = r
          elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
          ev.stop
        end
        ev.run
      end
      $stdout.write("\#{got.inspect} \#{elapsed.round(2)}\\n")
      $stdout.flush
      exit!(0) # senza aspettare il thread lasciato dal job
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    result, elapsed = output.split
    expect(result).to eq(":fatto"), output
    expect(Float(elapsed)).to be < 1.8
  end

  # Review della PR #72: un Ctrl+C durante la copia di un argomento grande arrivava, su Ruby 3.4 e 4.0, dopo l'avvio del
  # job e prima che il ciclo lo registrasse: all'uscita di run il job non riceveva cancel e restava al lavoro. Il
  # segnale lo manda un altro processo, 30 ms dopo l'inizio di background: arriva durante la copia di 400 000 String.
  # Secondo giro di review: il job annullato restava per sempre nel registro di Job, anche se non era mai partito.
  it "un Ctrl+C durante background non lascia un job al lavoro dopo run, né nel registro di Job" do
    script = <<~RUBY
      require "notcurses"
      module Spin
        def self.call(_data)
          n = 0
          n += 1 until Notcurses::UI::Job.cancelled?
          n
        end
      end
      big = Array.new(400_000) { |i| "s\#{i}" }
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      reason = nil
      got = 0
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(5) { ev.stop }
        ev.after(0.01) do
          Process.detach(Process.spawn("sleep 0.03; kill -INT \#{Process.pid}"))
          ev.background(Spin, big) { got += 1 }
        end
        reason = ev.run
      end
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 2
      sleep 0.01 until Ractor.count == 1 || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      registry = Notcurses::UI::Job.instance_variable_get(:@jobs)
      $stdout.write("\#{reason}, Ractor \#{Ractor.count}, blocchi \#{got}, registro \#{registry.size}\\n")
      $stdout.flush
      exit!(0) # senza aspettare un job rimasto al lavoro
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("interrupt, Ractor 1, blocchi 0, registro 0\n")
  end

  # Review della PR #72: un'interruzione subito dopo Ractor.new lasciava il job partito fuori dal registro di Job, e il
  # byte della cancellazione si poteva liberare mentre il job lo leggeva. Secondo giro: uno StandardError da un gestore
  # trap dopo Ractor.new toglieva dai registri il job partito senza annullarlo, e un'eccezione che non è uno
  # StandardError lasciava per sempre nei registri il job mai partito. Ora ogni eccezione dell'avvio annulla il job e lo
  # toglie dai registri, e il byte non si libera più. Qui spawn solleva dopo Ractor.new, o al posto di Ractor.new.
  it "un'eccezione dell'avvio annulla il job, lo toglie dai registri e tiene il byte della cancellazione" do
    script = <<~RUBY
      require "notcurses"
      module Spin
        def self.call
          n = 0
          n += 1 until Notcurses::UI::Job.cancelled?
          n
        end
      end
      Notcurses::UI::Job.singleton_class.prepend(Module.new do
        def new(*) = ($job = super)

        private

        def spawn(*)
          raise SystemStackError, "stack level too deep" if $raise == SystemStackError

          super.tap { raise $raise }
        end
      end)
      registry = Notcurses::UI::Job.instance_variable_get(:@jobs)
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        [Interrupt, RuntimeError, SystemStackError].each do |klass|
          $raise = klass
          error = begin
            ev.background(Spin) { nil }
          rescue klass => e
            e
          end
          deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 3
          sleep 0.01 until Ractor.count == 1 || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
          freeable = $job.instance_variable_get(:@flag_memory).autorelease?
          $stdout.write("\#{error.class}: ciclo \#{ev.instance_variable_get(:@jobs).size}, registro \#{registry.size}, " \\
                        "annullato \#{$job.cancelled?}, byte liberabile \#{freeable}, Ractor \#{Ractor.count}\\n")
        end
      end
      $stdout.flush
      exit!(0) # senza aspettare un job rimasto al lavoro
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 30)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq(%w[Interrupt RuntimeError SystemStackError].map do |name|
      "#{name}: ciclo 0, registro 0, annullato true, byte liberabile false, Ractor 1\n"
    end.join)
  end

  # Secondo giro di review della PR #72: alla scadenza di 1 s il thread di consegna scartava un job ancora senza Ractor
  # nel registro, anche se il job era partito e start non era finito (per esempio per un gestore trap lungo durante
  # Ractor.new), e il risultato si perdeva. Qui spawn torna 1,5 s dopo Ractor.new.
  it "un job il cui Ractor entra nel registro dopo più di 1 s consegna lo stesso" do
    script = <<~RUBY
      require "notcurses"
      module Square
        def self.call(x) = x * x
      end
      Notcurses::UI::Job.singleton_class.prepend(Module.new do
        private

        def spawn(*)
          super.tap { sleep 1.5 }
        end
      end)
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      got = nil
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(5) { ev.stop }
        ev.background(Square, 3) do |r|
          got = r
          ev.stop
        end
        ev.run
      end
      $stdout.write("\#{got.inspect}\\n")
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("9\n")
  end

  # Review della PR #72: il processo risultava già servito prima che il thread di consegna nascesse, e dopo un
  # Thread.new fallito nessun background consegnava più.
  it "se il thread di consegna non nasce, il background successivo lo crea e consegna" do
    script = <<~RUBY
      require "notcurses"
      module Square
        def self.call(x) = x * x
      end
      Thread.singleton_class.prepend(Module.new do
        def new(*args, &block)
          if !@failed && caller_locations(1, 1).first.path.end_with?("ui/job.rb")
            @failed = true
            raise ThreadError, "can't create Thread: Resource temporarily unavailable"
          end
          super
        end
      end)
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(3) { ev.stop }
        first = begin
          ev.background(Square, 2) { nil }
        rescue ThreadError => e
          e.class
        end
        got = nil
        ev.background(Square, 3) do |r|
          got = r
          ev.stop
        end
        ev.run
        $stdout.write("primo \#{first}, poi \#{got.inspect}\\n")
      end
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("primo ThreadError, poi 9\n")
  end

  # Secondo giro di review della PR #72: un'interruzione che esce da Thread.new a thread già nato lasciava un thread di
  # consegna orfano. Il background successivo chiudeva il suo pipe, e il thread moriva scrivendo su stderr il
  # backtrace di IOError, cioè sullo schermo. L'output del figlio comprende stderr.
  it "un thread di consegna orfano finisce in silenzio quando il background successivo chiude il suo pipe" do
    script = <<~RUBY
      require "notcurses"
      module Square
        def self.call(x) = x * x
      end
      Thread.singleton_class.prepend(Module.new do
        def new(*args, &block)
          thread = super
          if !$orphan && caller_locations(1, 1).first.path.end_with?("ui/job.rb")
            $orphan = thread
            raise Interrupt
          end
          thread
        end
      end)
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(3) { ev.stop }
        first = begin
          ev.background(Square, 2) { nil }
        rescue Interrupt => e
          e.class
        end
        got = nil
        ev.background(Square, 3) do |r|
          got = r
          ev.stop
        end
        ev.run
        orphan = begin
          $orphan.join(2) ? $orphan.status.inspect : "vivo"
        rescue IOError => e
          e.class
        end
        $stdout.write("primo \#{first}, poi \#{got.inspect}, orfano \#{orphan}\\n")
      end
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("primo Interrupt, poi 9, orfano false\n")
  end

  # Review della PR #72: il thread di consegna aspettava un job alla volta, e su Ruby 3.x tre job così ritardavano in
  # serie di 1, 2 e 3 s anche gli altri job. Il thread lasciato vivo ha un ensure lento: su Ruby 3.4 il Ractor lo
  # ferma alla fine del blocco, e l'ensure tiene vivo il Ractor.
  it "più job che lasciano un thread vivo non ritardano gli altri, e consegnano entro circa 1 s" do
    script = <<~RUBY
      require "notcurses"
      module Lingering
        def self.call
          Thread.new do
            sleep 3
          ensure
            sleep 3
          end
          :fatto
        end
      end
      module Square
        def self.call(x) = x * x
      end
      opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
      times = {}
      Notcurses::Context.open(**opts) do |nc|
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.after(8) { ev.stop }
        t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        done = lambda do |key|
          times[key] = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0).round(2)
          ev.stop if times.size == 4
        end
        3.times { |i| ev.background(Lingering) { done.call("lingering\#{i}") } }
        ev.after(0.05) { ev.background(Square, 2) { done.call("square") } }
        ev.run
      end
      $stdout.write(times.sort.map { |k, v| "\#{k}=\#{v}" }.join(" ") + "\\n")
      $stdout.flush
      exit!(0) # senza aspettare i thread lasciati dai job
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    times = output.scan(/(\w+)=([\d.]+)/).to_h { |k, v| [k, Float(v)] }
    expect(times.keys).to eq(%w[lingering0 lingering1 lingering2 square]), output
    expect(times["square"]).to be < 0.6, output
    expect(times.values_at("lingering0", "lingering1", "lingering2")).to all(be < 1.6), output
  end
end
