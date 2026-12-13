# Generated from notcurses 3.0.17
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

RSpec.describe Notcurses::Guard do
  # Radice finta: registra le chiusure fisiche; error la fa fallire.
  let(:root_class) do
    Class.new do
      attr_reader :releases
      attr_accessor :error

      def initialize
        @releases = 0
      end

      def release_native!
        @releases += 1
        raise error if error

        nil
      end
    end
  end
  let(:root) { root_class.new }

  it "conta le operazioni in corso, anche annidate, e restituisce il valore del blocco" do
    expect(described_class.busy).to eq(0)
    value = described_class.run do
      described_class.run { expect(described_class.busy).to eq(2) }
      expect(described_class.busy).to eq(1)
      :done
    end
    expect(value).to eq(:done)
    expect(described_class.busy).to eq(0)
  end

  # ICH-668: Visual#stream passa own: 1, perché la sua run non è un'operazione esterna
  it "running_here?(own:) non conta le run del chiamante" do
    expect(described_class.running_here?).to be(false)
    seen = described_class.run do
      outer = [described_class.running_here?, described_class.running_here?(own: 1)]
      described_class.run { outer + [described_class.running_here?(own: 1), described_class.running_here?(own: 2)] }
    end
    expect(seen).to eq([true, false, true, false])
    leave = Queue.new
    # una run di un altro thread conta in busy, ma non è sulla pila di questo
    other = Thread.new { described_class.run { leave.pop } } # rubocop:disable ThreadSafety/NewThread
    Thread.pass until described_class.busy == 1
    expect(described_class.run { [described_class.busy, described_class.running_here?(own: 1)] }).to eq([2, false])
  ensure
    leave&.push(true)
    other&.join
  end

  it "esegue una chiusura in coda all'uscita dell'ultima operazione, una sola volta" do
    described_class.run do
      described_class.run do
        described_class.defer(root)
        described_class.settle_if_idle
      end
      expect(root.releases).to eq(0)
    end
    expect(root.releases).to eq(1)
    described_class.settle_if_idle
    expect(root.releases).to eq(1)
  end

  # ICH-682: ogni uscita di un'operazione su un visual chiuso e non ancora distrutto chiede di nuovo la chiusura
  it "defer non mette in coda due volte lo stesso oggetto" do
    described_class.run do
      3.times { described_class.defer(root) }
    end
    expect(root.releases).to eq(1)
  end

  # Review della PR #77: un gestore trap gira all'inizio di una riga e al ritorno di un metodo C, anche fra il
  # controllo e l'inserimento; un defer dello stesso oggetto dal gestore non lo fa entrare due volte.
  it "un defer dello stesso oggetto che interrompe defer lo lascia in coda una volta" do
    file, first = described_class.method(:defer).source_location
    lines = (first + 1)..(first + 2)
    defer_with = lambda do |fire_at|
      obj = root_class.new
      seen = 0
      tp = TracePoint.new(:line, :c_return) do |t|
        next unless t.path == file && lines.cover?(t.lineno)

        seen += 1
        described_class.defer(obj) if seen == fire_at # come un gestore trap in quel punto
      end
      described_class.run { tp.enable { described_class.defer(obj) } }
      [seen, obj.releases]
    end
    points, = defer_with.call(0)
    expect(points).to be >= 2
    expect((1..points).map { |n| defer_with.call(n).last }).to all(eq(1))
  end

  it "senza operazioni in corso settle_if_idle esegue subito la chiusura" do
    described_class.defer(root)
    described_class.settle_if_idle
    expect(root.releases).to eq(1)
  end

  it "l'errore della chiusura rinviata esce dall'operazione che la esegue" do
    root.error = Notcurses::ContextError.new("stop fallito")
    expect do
      described_class.run { described_class.defer(root) }
    end.to raise_error(Notcurses::ContextError, "stop fallito")
    expect(described_class.busy).to eq(0)
  end

  it "con un'eccezione già in volo l'errore della chiusura diventa un avviso" do
    root.error = Notcurses::ContextError.new("stop fallito")
    expect do
      described_class.run do
        described_class.defer(root)
        raise ArgumentError, "dal blocco"
      end
    end.to raise_error(ArgumentError, "dal blocco")
      .and output(/chiusura rinviata fallita: stop fallito/).to_stderr
    expect(root.releases).to eq(1)
  end

  it "un'eccezione del blocco non lascia il contatore alto" do
    expect { described_class.run { raise "boom" } }.to raise_error(RuntimeError, "boom")
    expect(described_class.busy).to eq(0)
  end

  # ICH-609: la porta esclusiva. Il thread ausiliario resta dentro una run
  # finché il test non scrive in release.
  # rubocop:disable ThreadSafety/NewThread -- la porta si prova con un secondo thread dentro il wrapper
  describe "porta esclusiva" do
    def gate = described_class.instance_variable_get(:@gate)
    def owner = described_class.instance_variable_get(:@exclusive)
    def waiting = described_class.instance_variable_get(:@waiting)
    def handing = described_class.instance_variable_get(:@handing)

    after do
      expect(owner).to be_nil
      expect(gate).not_to be_locked
      expect(waiting).to be_empty
      expect(handing).to be_empty
      expect(described_class.busy).to eq(0)
    end

    # Review della PR #51: un thread dentro hand_off aspetta in wait_gate la
    # chiamata senza GVL di un altro thread. Qui l'altro thread è finto:
    # @exclusive punta a un thread che dorme, finché l'esempio non la libera.
    # hand_off si chiama fuori da exclusive, cioè senza la maschera delle
    # eccezioni asincrone: come un gestore trap che solleva, o Ctrl-C su Ruby
    # 3.1-3.3, che la maschera non rinvia.
    def in_hand_off
      sleeper = Thread.new { sleep }
      entered = Queue.new
      go = Queue.new
      thread = Thread.new do
        described_class.run do
          entered << true
          go.pop
          described_class.send(:hand_off)
        end
      end
      thread.report_on_exception = false
      entered.pop # dentro run: la porta finta non lo ferma all'ingresso
      described_class.instance_variable_set(:@exclusive, sleeper)
      go << true
      Thread.pass until waiting.size == 1 || !thread.alive? # fermo in wait_gate, dentro hand_off
      expect(waiting.size).to eq(1)
      yield thread
    ensure
      described_class.instance_variable_set(:@exclusive, nil)
      sleeper&.kill&.join
      thread.join(5) if thread&.alive? # join rilancia l'eccezione di un thread già finito
    end

    it "una chiusura chiesta mentre un thread è dentro hand_off avviene all'uscita della sua operazione" do
      in_hand_off do |thread|
        described_class.defer(root)
        described_class.settle_if_idle
        expect([handing.size, root.releases]).to eq([1, 0])
        described_class.instance_variable_set(:@exclusive, nil)
        thread.join(5)
        expect(root.releases).to eq(1)
      end
    end

    it "un'eccezione che interrompe hand_off non perde le chiusure e non toglie l'operazione di un altro thread" do
      release = Queue.new
      entered = Queue.new
      other = Thread.new { described_class.run { entered << true && release.pop } }
      entered.pop
      in_hand_off do |thread|
        thread.raise(RuntimeError, "dal gestore")
        expect { thread.join(5) }.to raise_error(RuntimeError, "dal gestore")
        expect([handing.size, described_class.busy]).to eq([0, 1]) # resta l'operazione dell'altro thread
      end
      release << true
      other.join(5)
      described_class.defer(root)
      described_class.settle_if_idle
      expect(root.releases).to eq(1)
    end

    # Terzo giro di review della PR #51: un gestore trap che solleva arriva
    # dopo una chiamata C qualsiasi di hand_off, anche fuori dalle attese. La
    # sonda solleva subito dopo la scrittura numero at di hand_off su @ops o
    # @handing, una per giro, finché hand_off finisce senza eccezioni.
    it "un'eccezione dopo ogni scrittura di hand_off non perde le chiusure e non toglie l'operazione di un altro thread" do
      probe = {at: 0, hits: 0}
      sonda = Class.new(Array) do
        %i[<< pop].each do |name|
          define_method(name) do |*args|
            value = super(*args)
            if Thread.current[:probe] && caller_locations(1, 1).first.base_label == "hand_off" &&
                (probe[:hits] += 1) == probe[:at]
              raise IOError, "dal gestore"
            end
            value
          end
        end
      end
      raised = true
      while raised
        probe[:at] += 1
        probe[:hits] = 0
        described_class.instance_variable_set(:@ops, sonda.new)
        described_class.instance_variable_set(:@handing, sonda.new)
        release = Queue.new
        entered = Queue.new
        other = Thread.new { described_class.run { entered << true && release.pop } }
        entered.pop
        sleeper = Thread.new { sleep }
        go = Queue.new
        thread = Thread.new do
          Thread.current[:probe] = true
          described_class.run do
            entered << true
            go.pop
            described_class.send(:hand_off)
          end
        end
        thread.report_on_exception = false
        entered.pop
        described_class.instance_variable_set(:@exclusive, sleeper) # un altro thread è nel C senza GVL
        go << true
        Thread.pass until waiting.size == 1 || !thread.alive?
        described_class.instance_variable_set(:@exclusive, nil)
        raised = begin
          thread.join(5)
          false
        rescue IOError
          true
        end
        expect([probe[:at], handing.size, described_class.busy]).to eq([probe[:at], 0, 1])
        closed = root_class.new
        described_class.defer(closed)
        described_class.settle_if_idle
        expect([probe[:at], closed.releases]).to eq([probe[:at], 0]) # l'altro thread è ancora dentro run
        release << true
        other.join(5)
        expect([probe[:at], closed.releases]).to eq([probe[:at], 1])
        sleeper.kill.join
      end
      expect(probe[:at]).to be > 3 # la sonda ha colpito più di una scrittura
    ensure
      described_class.instance_variable_set(:@exclusive, nil)
      described_class.instance_variable_set(:@ops, [])
      described_class.instance_variable_set(:@handing, [])
    end

    it "nel figlio di un fork nessun thread è dentro hand_off" do
      handing << true
      pid = fork { exit!(described_class.run { handing.empty? }) }
      expect(Process.waitpid2(pid).last.exitstatus).to eq(0)
    ensure
      handing.pop
    end

    it "con enabled false esegue il blocco con free false, senza prendere la porta" do
      described_class.run do
        described_class.exclusive(false) do |free|
          expect(free).to be(false)
          expect(gate).not_to be_locked
          expect(owner).to be_nil
        end
      end
    end

    it "da solo nel wrapper il blocco ha free true e la porta del thread" do
      value = described_class.run do
        described_class.exclusive(true) do |free|
          expect(free).to be(true)
          expect(owner).to equal(Thread.current)
          :fatto
        end
      end
      expect(value).to eq(:fatto)
    end

    it "con un altro thread dentro il wrapper free è false e la porta resta libera" do
      NcHelpers.with_other_thread_inside do
        described_class.run do
          described_class.exclusive(true) do |free|
            expect(free).to be(false)
            expect(owner).to be_nil
          end
        end
      end
    end

    it "con il veto vero free è false e la porta resta libera" do
      described_class.run do
        described_class.exclusive(true, veto: -> { true }) do |free|
          expect(free).to be(false)
          expect(gate).not_to be_locked
        end
      end
    end

    it "il veto si rilegge a porta chiusa, dopo il conteggio: vero solo alla seconda lettura, free è false" do
      owners = []
      veto = lambda do
        owners << owner
        owners.size > 1
      end
      described_class.run do
        described_class.exclusive(true, veto: veto) do |free|
          expect(free).to be(false)
          expect(owner).to be_nil
        end
      end
      expect(owners).to eq([nil, Thread.current])
    end

    it "annidata nella stessa chiamata: run passa e la seconda exclusive ha free false" do
      frees = described_class.run do
        described_class.exclusive(true) do |outer|
          described_class.run { described_class.exclusive(true) { |inner| [outer, inner] } }
        end
      end
      expect(frees).to eq([true, false])
    end

    it "chi entra da un altro thread aspetta la fine della chiamata, poi entra" do
      log = Queue.new
      other = nil
      described_class.run do
        described_class.exclusive(true) do |free|
          expect(free).to be(true)
          other = Thread.new { described_class.run { log << :altro } }
          Thread.pass until waiting.size == 1
          expect(described_class.busy).to eq(1) # chi aspetta non è un'operazione in corso
          log << :esclusiva
        end
      end
      other.join(5)
      expect([log.pop, log.pop]).to eq(%i[esclusiva altro])
    end

    it "un'eccezione del blocco libera la porta" do
      expect do
        described_class.run { described_class.exclusive(true) { raise ArgumentError, "dal blocco" } }
      end.to raise_error(ArgumentError, "dal blocco")
    end

    it "un'eccezione asincrona arriva all'uscita della sezione, dopo il blocco" do
      inside = Queue.new
      go = false
      finished = false
      thread = Thread.new do
        described_class.run do
          described_class.exclusive(true) do
            inside << true
            Thread.pass until go
            finished = true
          end
        end
      end
      thread.report_on_exception = false
      inside.pop
      thread.raise(RuntimeError, "asincrona")
      go = true
      expect { thread.join(5) }.to raise_error(RuntimeError, "asincrona")
      expect(finished).to be(true)
    end

    it "nel figlio di un fork la porta tenuta da un altro thread del padre è vuota" do
      inside = Queue.new
      go = false
      thread = Thread.new do
        described_class.run do
          described_class.exclusive(true) do
            inside << true
            Thread.pass until go
          end
        end
      end
      inside.pop
      expect(owner).to equal(thread)
      pid = fork do
        empty = described_class.run { owner.nil? && !gate.locked? }
        exit!(empty ? 0 : 1)
      end
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
      status = nil
      until status || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
        sleep 0.01
        status = Process.waitpid2(pid, Process::WNOHANG)
      end
      unless status
        Process.kill(:KILL, pid)
        Process.waitpid(pid)
      end
      expect(status&.last&.exitstatus).to eq(0)
    ensure
      go = true
      thread&.join(5)
    end
  end

  describe "chiamate rinviate da un gestore trap (ICH-540)" do
    def later_queue = described_class.instance_variable_get(:@later)

    after { later_queue.clear }

    it "fuori da un gestore deferral è nil, anche dentro un'operazione" do
      expect(described_class.deferral).to be_nil
      described_class.run { expect(described_class.deferral).to be_nil }
    end

    it "esegue la chiamata all'uscita dell'operazione più esterna del thread principale" do
      calls = []
      described_class.run do
        described_class.run { described_class.later { calls << :job } }
        expect(calls).to eq([])
      end
      expect(calls).to eq([:job])
      expect(later_queue).to be_empty
    end

    it "ignora un ClosedError della chiamata (oggetto già chiuso nel frattempo)" do
      expect do
        described_class.run { described_class.later { raise Notcurses::ClosedError, "già chiuso" } }
      end.not_to raise_error
      expect(later_queue).to be_empty
    end

    it "l'errore della chiamata esce dall'operazione e la chiamata esce dalla coda" do
      expect do
        described_class.run { described_class.later { raise Notcurses::PlaneError, "rinviata" } }
      end.to raise_error(Notcurses::PlaneError, "rinviata")
      expect(later_queue).to be_empty
    end

    # review della PR #66, finding 7
    it "un errore della chiamata non ferma le altre: girano alla stessa uscita, poi esce il primo errore" do
      calls = []
      expect do
        described_class.run do
          described_class.later { raise Notcurses::PlaneError, "prima" }
          described_class.later { calls << :second }
          described_class.later { raise Notcurses::WidgetError, "terza" }
        end
      end.to raise_error(Notcurses::PlaneError, "prima").and output(/chiusura rinviata fallita: terza/).to_stderr
      expect(calls).to eq([:second])
      expect(later_queue).to be_empty
    end

    it "con un'eccezione già in volo l'errore diventa un avviso e le chiamate dopo girano" do
      calls = []
      expect do
        described_class.run do
          described_class.later { raise Notcurses::PlaneError, "rinviata" }
          described_class.later { calls << :second }
          raise ArgumentError, "blocco"
        end
      end.to raise_error(ArgumentError, "blocco").and output(/chiusura rinviata fallita: rinviata/).to_stderr
      expect(calls).to eq([:second])
    end

    # review della PR #66, finding 4
    it "una chiamata messa in coda in un altro Fiber del thread principale aspetta la fine della sua operazione" do
      calls = []
      fiber = Fiber.new do
        described_class.run do
          described_class.later { calls << :job }
          Fiber.yield
        end
      end
      begin
        fiber.resume
        described_class.run { nil }
        expect(calls).to eq([])
      ensure
        fiber.resume if fiber.alive?
      end
      expect(calls).to eq([:job])
      expect(later_queue).to be_empty
    end

    # La chiamata del Fiber sospeso può restare in testa alla coda a lungo
    # (per sempre con un Enumerator lasciato a metà): le uscite delle altre
    # operazioni non leggono la pila (review della PR #66, round 2, finding 2)
    it "con in testa la chiamata di un Fiber sospeso, l'uscita di un'operazione non legge la pila" do
      calls = []
      fiber = Fiber.new do
        described_class.run do
          described_class.later { calls << :job }
          Fiber.yield
        end
      end
      begin
        fiber.resume
        allow(described_class).to receive(:caller_locations).and_call_original
        described_class.run { nil }
        expect(described_class).not_to have_received(:caller_locations)
      ensure
        fiber.resume if fiber.alive?
      end
      expect(calls).to eq([:job])
      expect(later_queue).to be_empty
    end

    it "l'uscita di un'operazione in un altro thread non esegue le chiamate" do
      calls = []
      described_class.later { calls << :job }
      Thread.new { described_class.run { nil } }.join
      expect(calls).to eq([])
      described_class.run { nil }
      expect(calls).to eq([:job])
    end

    # La sonda (Mutex#synchronize solleva ThreadError in un gestore trap) è un
    # comportamento di Ruby, non una promessa: questa spec segnala se cambia.
    it "deferral è :fiber solo in un gestore che ha interrotto un'operazione del thread principale" do
      output, status, timed_out = NcHelpers.run_child(<<~RUBY, timeout: 20)
        require 'notcurses'
        seen = []
        trap('USR1') { seen << Notcurses::Guard.deferral }
        Process.kill('USR1', Process.pid) # a riposo
        Notcurses::Guard.run { Process.kill('USR1', Process.pid) } # dentro un'operazione
        Notcurses::Guard.run { seen << Notcurses::Guard.deferral } # dentro un'operazione, fuori da un gestore
        puts "seen=\#{seen.inspect}"
      RUBY
      expect(timed_out).to be(false), output
      expect(status.success?).to be(true), output
      expect(output).to include("seen=[nil, :fiber, nil]")
    end
  end

  describe "chiusure rinviate a quando nessuna operazione è in corso (ICH-725)" do
    def later_queue = described_class.instance_variable_get(:@later)

    def pending_queue = described_class.instance_variable_get(:@pending)

    after do
      later_queue.clear
      pending_queue.clear
    end

    it "deferral è :idle in un Fiber o in un thread creato dal gestore e in un thread con un'operazione altrui" do
      output, status, timed_out = NcHelpers.run_child(<<~RUBY, timeout: 20)
        require 'notcurses'
        G = Notcurses::Guard
        seen = []
        trap('USR1') do
          seen << Fiber.new { G.deferral }.resume
          seen << Thread.new { G.deferral }.value
        end
        G.run { Process.kill('USR1', Process.pid) } # dentro un'operazione
        Process.kill('USR1', Process.pid) # a riposo
        G.run { seen << Thread.new { G.deferral }.value } # thread non principale, operazione del principale
        seen << Thread.new { G.run { G.deferral } }.value # thread non principale, solo la sua operazione
        puts "seen=\#{seen.inspect}"
      RUBY
      expect(timed_out).to be(false), output
      expect(status.success?).to be(true), output
      expect(output).to include("seen=[:idle, :idle, nil, nil, :idle, nil]")
    end

    it "defer_idle esegue il lavoro all'uscita dell'ultima operazione, una volta, anche se richiesto due volte" do
      calls = []
      job = described_class::IdleJob.new { calls << :job }
      described_class.run do
        described_class.defer_idle(job)
        described_class.defer_idle(job)
        expect(calls).to eq([])
      end
      expect(calls).to eq([:job])
      expect(pending_queue).to be_empty
    end

    it "un errore del wrapper nel lavoro è un avviso e non esce dall'operazione; un ClosedError è muto" do
      failing = described_class::IdleJob.new { raise Notcurses::PlaneError, "boom" }
      closed = described_class::IdleJob.new { raise Notcurses::ClosedError, "chiuso" }
      expect do
        described_class.run do
          described_class.defer_idle(failing)
          described_class.defer_idle(closed)
        end
      end.to output("notcurses: chiusura rinviata fallita: boom (Notcurses::PlaneError)\n").to_stderr
      expect(pending_queue).to be_empty
    end

    it "un lavoro interrotto da un'eccezione asincrona resta in coda e gira all'uscita dell'operazione dopo" do
      calls = []
      job = described_class::IdleJob.new do
        calls << :job
        raise Interrupt if calls.size == 1
      end
      expect { described_class.run { described_class.defer_idle(job) } }.to raise_error(Interrupt)
      expect(pending_queue.key?(job)).to be(true)
      described_class.run { nil }
      expect(calls).to eq(%i[job job])
      expect(pending_queue).to be_empty
    end

    # Il rilascio dopo il lavoro è una sola chiamata C: un'eccezione
    # asincrona, che arriva al ritorno di una chiamata C, non lascia il lavoro
    # intestato a un'esecuzione finita (review della PR #78)
    it "un'eccezione asincrona durante il rilascio dopo il lavoro non ferma la coda" do
      calls = []
      armed = false
      first = described_class::IdleJob.new do
        calls << :first
        armed = true
      end
      second = described_class::IdleJob.new { calls << :second }
      stop = Object.new
      stop.define_singleton_method(:release_native!) { calls << :stop }
      guard_file = described_class.method(:run).source_location.first
      tp = TracePoint.new(:c_return) do |t|
        next unless armed && t.path == guard_file

        armed = false
        raise Interrupt
      end
      expect do
        tp.enable do
          described_class.run do
            described_class.defer_idle(first)
            described_class.defer_idle(second)
            described_class.defer(stop)
          end
        end
      end.to raise_error(Interrupt)
      3.times { described_class.run { nil } }
      expect(calls).to include(:second, :stop)
      expect(pending_queue).to be_empty
    end

    it "un lavoro chiesto prima di una chiamata di later non la aspetta" do
      calls = []
      job = described_class::IdleJob.new { calls << :job }
      suspended = Fiber.new { Fiber.yield }
      suspended.resume
      described_class.run do
        described_class.defer_idle(job)
        later_queue << [suspended, -> { calls << :later }]
      end
      expect(calls).to eq([:job])
    end

    # Dentro il rescue di chi chiama, $! è un'eccezione già gestita: non è
    # un'eccezione in volo, e non trasforma in avviso l'Interrupt di un lavoro
    # (seconda review della PR #78)
    it "dentro il rescue di chi chiama, l'Interrupt di un lavoro dopo una chiamata di later esce" do
      job = described_class::IdleJob.new { raise Interrupt }
      expect do
        raise "già gestita"
      rescue RuntimeError
        described_class.run do
          later_queue << [Fiber.current, -> {}]
          described_class.defer_idle(job)
        end
      end.to raise_error(Interrupt)
    ensure
      described_class.forget(job)
    end

    it "una richiesta ripetuta non cambia la chiamata di later che il lavoro aspetta" do
      job = described_class::IdleJob.new { nil }
      first = [Fiber.current, -> {}]
      later_queue << first
      described_class.run do
        described_class.defer_idle(job)
        later_queue << [Fiber.current, -> {}]
        described_class.defer_idle(job)
        expect(job.after).to equal(first)
      end
      expect(pending_queue).to be_empty
    end

    it "con una chiamata di later in attesa il lavoro aspetta, e la chiusura di un Context no" do
      calls = []
      job = described_class::IdleJob.new { calls << :job }
      stop = Object.new
      stop.define_singleton_method(:release_native!) { calls << :stop }
      suspended = Fiber.new { Fiber.yield }
      suspended.resume
      later_queue << [suspended, -> { calls << :later }]
      described_class.run do
        described_class.defer_idle(job)
        described_class.defer(stop)
      end
      expect(calls).to eq([:stop])
      suspended.resume # il Fiber finisce: la sua chiamata può girare
      described_class.run { nil }
      expect(calls).to eq(%i[stop later job])
    end
  end
  # rubocop:enable ThreadSafety/NewThread
end
