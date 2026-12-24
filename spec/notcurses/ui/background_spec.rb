# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../../support/nc_helpers"

# Jobs of the specs: modules, because a job must be shareable between Ractors.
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

  # Runs until Job#cancel: without the check the Ractor would stay alive.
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

  # The same non-frozen object twice in the result: with move: true it arrived broken (review of PR #49).
  module Repeated
    def self.call
      s = +"x"
      [s, s, {a: s, b: s}]
    end
  end

  module ReadFlag
    def self.call = Notcurses::UI::Job.cancelled?
  end

  # With the copy of the result a Proc did not pass (allocator undefined for Proc) and arrived as an error.
  module ProcResult
    def self.call = proc { 6 * 7 }
  end

  # A nested Ractor: with a second thread in the Ractor of the job, on Ruby 3.x the wait would hang.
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

  # Loop with a safety timer: a result that does not arrive makes the example fail (:timeout).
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

  # Waits until only the main Ractor is left: the Ractor of a job ends as soon as the job returns.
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

  # Review of PR #72: Ractor.new copied the arguments with the lock of the registry held, and the delivery thread did
  # not deliver the jobs of the other loops until the end of the copy (with 1,500,000 Strings, 600-850 ms).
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

  # The result is the final value of the Ractor of the job, and is not copied (ICH-619): with the copy, on Ruby 3.x a
  # NoMethodError did not pass (allocator undefined for RubyVM::InstructionSequence) and arrived as a RuntimeError.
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

  # Without a lock the second thread read the category already turned off by the first one, and restored it turned off
  # (review of PR #49). The large argument lengthens the copy inside Ractor.new, and therefore the window.
  it "due thread che chiamano background insieme lasciano Warning[:experimental] com'era" do
    previous = Warning[:experimental]
    Warning[:experimental] = true
    ev = new_loop
    big = Array.new(1_000_000) { |i| "s#{i}" }
    seen = []
    threads = Array.new(2) do
      Thread.new { ev.background(BackgroundSpecJobs::Size, big) { |n| seen << n } } # rubocop:disable ThreadSafety/NewThread -- two callers together
    end
    threads.each(&:join)
    expect(Warning[:experimental]).to be(true)
    ev.every(0.01) { ev.stop if seen.size == 2 }
    expect(run_loop(ev)).to eq(:stop)
    expect(seen).to eq([1_000_000, 1_000_000])
  ensure
    Warning[:experimental] = previous
  end

  # From another thread during run the job could deliver before it entered the open jobs, and stay there until the end
  # of run (review of PR #49): like async, background raises, and the message suggests post.
  it "durante run, da un altro thread, solleva Error; con post il job parte dal thread del ciclo" do
    ev = new_loop
    seen = []
    error = nil
    ev.after(0.05) do
      Thread.new do # rubocop:disable ThreadSafety/NewThread -- a caller outside the thread of the loop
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

# The body of the Ractor of a job, run here in the main Ractor with a real pipe: the coverage does not count the code
# that runs in the other Ractors.
RSpec.describe Notcurses::UI::Job, "corpo del Ractor" do
  let(:runner) { described_class.const_get(:RUNNER) }
  let(:handle) { described_class.new(nil, proc {}, nil) }
  let(:pipe) { IO.pipe }

  after { pipe.each(&:close) }

  # The ids that the body wrote into the pipe, 8 bytes each.
  def ids(count) = Array.new(count) { pipe.first.read(8).unpack1("Q") }

  it "restituisce il risultato come valore finale, scrive l'id nel pipe, e il job legge il flag della cancellazione" do
    first = runner.call(pipe.last.fileno, 7, handle.flag, BackgroundSpecJobs::Square, 9)
    handle.cancel
    second = runner.call(pipe.last.fileno, 8, handle.flag, BackgroundSpecJobs::ReadFlag)
    expect([first, second]).to eq([[:ok, 81], [:ok, true]])
    expect(ids(2)).to eq([7, 8])
    expect(described_class.cancelled?).to be(false) # the body removes the flag after the job
    expect(pipe.last).not_to be_closed # the pipe belongs to the whole process: the body does not close it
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

# The final value of the Ractor of a job and the delivery of the ready jobs, with fake Ractors: the coverage runs on
# Ruby 4.0, which has no take.
RSpec.describe Notcurses::UI::Job, "valore finale" do
  def final_value(ractor) = described_class.send(:final_value, ractor)

  def deliver_ready(id, deadline) = described_class.send(:deliver_ready, id, deadline)

  # Like a Ractor of Ruby 3.x: no value, and the state at the end of inspect, "terminated" after as many calls as
  # running says.
  let(:ractor3) do
    Class.new do
      def initialize(running) = (@running = running)

      def inspect = (@running -= 1).positive? ? "#<Ractor:#9 job.rb:1 running>" : "#<Ractor:#9 job.rb:1 terminated>"

      def take = [:ok, @running]
    end
  end

  # A Ractor whose value raises error.
  let(:failing) do
    Class.new do
      def initialize(error) = (@error = error)

      def value = raise(@error)
    end
  end

  # A fake job: it remembers the delivery.
  let(:job_class) { Struct.new(:delivered) { def deliver(*message) = (self.delivered = message) } }

  it "su Ruby 3.x un Ractor è pronto solo quando risulta finito; su Ruby 4.0 subito" do
    ractor = ractor3.new(2)
    expect([described_class.send(:ready?, ractor), described_class.send(:ready?, ractor)]).to eq([false, true])
    expect(described_class.send(:ready?, failing.new(nil))).to be(true)
    expect(final_value(ractor3.new(1))).to eq([:ok, 1])
  end

  # The negative ids never arrive in the pipe: the real delivery thread does not touch them.
  it "un job non pronto aspetta senza consegnare; alla scadenza si consegna, e senza Ractor aspetta start" do
    registry = described_class.instance_variable_get(:@jobs)
    lock = described_class.instance_variable_get(:@lock)
    later = Notcurses::Util.monotonic + 60
    alive = job_class.new
    lock.synchronize { registry[-1] = [alive, nil] }
    expect(deliver_ready(-1, later)).to be(false) # in start, Ractor.new has not returned yet
    expect(deliver_ready(-1, 0)).to be(false) # even after the deadline: start adds the Ractor, or removes the job
    lock.synchronize { registry[-1] = [alive, ractor3.new(100)] }
    expect(deliver_ready(-1, later)).to be(false) # Ractor still alive
    expect(alive.delivered).to be_nil
    expect(deliver_ready(-1, 0)).to be(true) # expired: take arrives anyway
    expect(alive.delivered&.first).to eq(:ok)
    expect(deliver_ready(-3, later)).to be(true) # unknown id: for example a job removed by start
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
  # The "experimental" warning appears only once per process, at the first successful Ractor.new: it needs a process
  # without Ractors. The first Ractor.new fails (a Proc cannot be copied) and does not use up the warning.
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

  # With move: true Ruby 3.4.12 had a segmentation fault in the GC already with 2 concurrent jobs that return non-frozen
  # Strings (review of PR #49): the case runs in a child, and the suite survives the crash.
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

  # With a second thread in the Ractor of the job (the prototype of study ICH-601) the exit took about 1 s.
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

  # ICH-619: on Ruby 3.3 and 3.4 the Ractor.receive of the delivery thread hung the whole process with many concurrent
  # jobs that return many Strings: about one run in four with 8 jobs for 20 waves and 300 Strings. Here 8 jobs for 200
  # waves, ten times that load in the same process.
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

  # Before ICH-619 the delivery thread stayed in Ractor.receive: on Ruby 3.1 a take of the application did not return,
  # on 3.3 and 3.4 it returned but the process did not exit (fact 4 of study ICH-601: two threads of the same Ractor
  # that wait for a Ractor at the same time hang). The second part tests the window between the id in the pipe and the
  # end of the Ractor of the job: on Ruby 3.x the delivery thread does not enter take until the Ractor has finished.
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
      # like the delivery thread, with a fake job (negative id, which never arrives in the pipe)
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

  # The pipe and the delivery thread belong to the process: the child of fork does not have the thread, and would write
  # its ids into the pipe of the parent. The first background of the child starts again with a pipe and a thread of its
  # own.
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

  # On Ruby 3.x the delivery thread waits until the Ractor of the job appears finished, and a thread left alive by the
  # job delays the end of the Ractor: after 1 s the thread takes the value anyway. On Ruby 4.0 value does not wait for
  # the thread.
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
      exit!(0) # without waiting for the thread left by the job
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    result, elapsed = output.split
    expect(result).to eq(":fatto"), output
    expect(Float(elapsed)).to be < 1.8
  end

  # Review of PR #72: a Ctrl+C during the copy of a large argument arrived, on Ruby 3.4 and 4.0, after the start of the
  # job and before the loop registered it: on exit from run the job did not receive cancel and kept working. Another
  # process sends the signal, 30 ms after the start of background: it arrives during the copy of 400,000 Strings. Second
  # round of review: the cancelled job stayed forever in the registry of Job, even if it had never started.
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
      exit!(0) # without waiting for a job still at work
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq("interrupt, Ractor 1, blocchi 0, registro 0\n")
  end

  # Review of PR #72: an interruption right after Ractor.new left the started job out of the registry of Job, and the
  # cancellation byte could be freed while the job was reading it. Second round: a StandardError from a trap handler
  # after Ractor.new removed the started job from the registries without cancelling it, and an exception that is not a
  # StandardError left the job that never started in the registries forever. Now every exception of the start cancels
  # the job and removes it from the registries, and the byte is no longer freed. Here spawn raises after Ractor.new, or
  # instead of Ractor.new.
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
      exit!(0) # without waiting for a job still at work
    RUBY
    output, status, timed_out = NcHelpers.run_child(script, timeout: 30)
    expect(timed_out).to be(false), output
    expect(status).to be_success, output
    expect(output).to eq(%w[Interrupt RuntimeError SystemStackError].map do |name|
      "#{name}: ciclo 0, registro 0, annullato true, byte liberabile false, Ractor 1\n"
    end.join)
  end

  # Second round of review of PR #72: at the deadline of 1 s the delivery thread discarded a job still without a Ractor
  # in the registry, even if the job had started and start had not finished (for example because of a long trap handler
  # during Ractor.new), and the result was lost. Here spawn returns 1.5 s after Ractor.new.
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

  # Review of PR #72: the process already appeared served before the delivery thread was created, and after a failed
  # Thread.new no background delivered any more.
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

  # Second round of review of PR #72: an interruption that comes out of Thread.new with the thread already created left
  # an orphaned delivery thread. The next background closed its pipe, and the thread died writing the backtrace of
  # IOError to stderr, that is to the screen. The output of the child includes stderr.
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

  # Review of PR #72: the delivery thread waited for one job at a time, and on Ruby 3.x three jobs like these delayed
  # the other jobs too, in series, by 1, 2 and 3 s. The thread left alive has a slow ensure: on Ruby 3.4 the Ractor
  # stops it at the end of the block, and the ensure keeps the Ractor alive.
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
      exit!(0) # without waiting for the threads left by the jobs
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
