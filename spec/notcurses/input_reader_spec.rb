# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# The input thread of EventLoop#run, with a fake source instead of notcurses: a
# pipe as the readiness descriptor and a getvec that writes the queued ids into
# the buffer (getvec raises a queued exception).
RSpec.describe "Notcurses::InputReader" do
  let(:reader_class) { Notcurses.const_get(:InputReader) }
  let(:size) { Notcurses::FFI::NcInput.size }
  let(:pipe) { IO.pipe }
  let(:queue) { [] }
  let(:pulls) { [] }
  let(:getvec) do
    lambda do |buf, slots|
      pipe.first.read_nonblock(4096, exception: false) # notcurses empties the pipe at each read
      raise queue.shift if queue.first.is_a?(Exception)

      batch = []
      batch << queue.shift while batch.size < slots && queue.first.is_a?(Integer)
      pipe.last.write("x") unless queue.empty? # something else is left (an error): the pipe becomes readable again
      pulls << [slots, batch.size]
      batch.each_with_index do |id, i|
        s = Notcurses::FFI::NcInput.new(buf + (i * size))
        s.clear # the buffer is not zeroed: notcurses writes each whole struct
        s[:id] = id
      end
      batch.size
    end
  end
  let(:reader) { reader_class.new(-> { pipe.first.fileno }, getvec) }
  let(:seen) { [] }
  let(:ids) { {"C".ord => true, "Z".ord => true} }
  # discards C, lets Z through
  let(:filter) { ->(input) { (seen << input.id) && input.id == "C".ord } }

  after do
    # stop closes the pipes also after a halt or an error, which leave the thread stopped but the pipes open
    reader.stop(filter)
    pipe.each { |io| io.close unless io.closed? }
  end

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def feed(*keys)
    queue.concat(keys.map { |k| k.is_a?(String) ? k.ord : k })
    pipe.last.write("x")
  end

  # Takes events as the loop does: waits on ready_io, then take until nil.
  def take_ids(count, timeout: 2)
    ids = []
    deadline = clock + timeout
    while ids.size < count && clock < deadline
      reader.ready_io.wait_readable(0.05)
      while (event = reader.take)
        ids << event.id
        return ids if event.id == Notcurses::Key::EOF # EOF stays in the buffer: take would give it again
      end
    end
    ids
  end

  def wait_until(timeout: 2)
    deadline = clock + timeout
    sleep 0.01 until yield || clock > deadline
    yield
  end

  it "passa al filtro solo gli id scelti e mette gli altri nel buffer, nell'ordine di arrivo" do
    expect(reader.start(filter, ids)).to be_a(IO)
    expect(reader).to be_active
    feed("a", "C", "b", "Z", "c")
    expect(take_ids(4)).to eq(%w[a b Z c].map(&:ord))
    expect(seen).to eq(%w[C Z].map(&:ord))
    expect(reader.take).to be_nil
  end

  it "legge la coda prima di attendere: gli eventi già in coda all'avvio arrivano senza un byte sul pipe" do
    queue.concat(%w[a b].map(&:ord))
    reader.start(filter, ids)
    expect(take_ids(2)).to eq(%w[a b].map(&:ord))
  end

  it "legge a blocchi di 256 eventi, e take_many si ferma a count" do
    reader.start(filter, ids)
    feed(*Array.new(600, "a"))
    expect(wait_until { pulls.sum(&:last) == 600 }).to be(true)
    expect(pulls.first(3)).to eq([[256, 256], [256, 256], [256, 88]])
    expect(reader.take_many(500).size).to eq(500)
    expect(reader.take_many(500).size).to eq(100)
    expect(reader.take_many(5)).to eq([])
  end

  it "dopo Key::EOF non legge più la coda" do
    reader.start(filter, ids)
    feed("a", Notcurses::Key::EOF, "b")
    expect(take_ids(2)).to eq(["a".ord, Notcurses::Key::EOF]) # like the C code, nothing after EOF in the same block
    calls = pulls.size
    feed("c")
    sleep 0.1
    expect(pulls.size).to eq(calls)
    expect(reader).to be_active
  end

  it "Key::EOF resta nel buffer: take e take_many lo ridanno a ogni lettore, anche dopo stop e un altro start" do
    reader.start(filter, ids)
    feed("a", Notcurses::Key::EOF)
    expect(take_ids(2)).to eq(["a".ord, Notcurses::Key::EOF])
    expect(reader.take.id).to eq(Notcurses::Key::EOF)
    expect(reader.take_many(5).map(&:id)).to eq([Notcurses::Key::EOF])
    expect(reader).to be_pending
    reader.stop(filter)
    expect(reader.take.id).to eq(Notcurses::Key::EOF)
    io = reader.start(filter, ids)
    feed(Notcurses::Key::EOF) # a later run reads EOF again from notcurses: only one stays in the buffer
    expect(io.wait_readable(1)).to be_truthy
    expect(wait_until { queue.empty? }).to be(true)
    expect(reader.take_many(5).map(&:id)).to eq([Notcurses::Key::EOF])
    expect(reader.instance_variable_get(:@pending).size).to eq(1)
  end

  it "un thread finito per un errore viene riavviato dal run dopo" do
    reader.start(filter, ids)
    feed(Notcurses::InputError.new("lettura fallita"))
    expect(wait_until { !reader.active? }).to be(true)
    expect { reader.take }.to raise_error(Notcurses::InputError)
    inner = ->(_input) { false }
    reader.start(inner, ids) # a nested run with the dead thread restarts it
    expect(reader).to be_active
    feed("a")
    expect(take_ids(1)).to eq(["a".ord])
    reader.stop(inner)
  end

  # Ruby 3.1, 3.2 and 3.3 do not defer the Interrupt of a signal inside Thread.handle_interrupt: the stub simulates it.
  [true, false].each do |deferred|
    it "un'eccezione asincrona durante stop arriva dopo la pulizia: filtro tolto, thread fermo, pipe chiusi " \
       "(handle_interrupt #{deferred ? "che rimanda" : "che non rimanda, come Ruby 3.1"})" do
      allow(Thread).to receive(:handle_interrupt) { |*, &block| block.call } unless deferred
      reader.start(filter, ids)
      main = Thread.current
      slow = ->(_input) { (sleep 0.4) && false } # the input thread stays in the filter
      reader.start(slow, ids)
      reader.stop(filter) # only the nested runs are left: the thread continues
      feed("C")
      sleep 0.1
      Thread.new { (sleep 0.1) && main.raise(Interrupt) } # rubocop:disable ThreadSafety/NewThread
      if deferred
        expect { reader.stop(slow) }.to raise_error(Interrupt) # deferred to the end of stop
      else
        expect(reader.stop(slow)).to be_a(Interrupt) # caught in the wait for the thread
      end
      expect(reader).not_to be_active
      expect(reader.ready_io).to be_nil
      reader.start(filter, ids)
      expect(reader).to be_active
    end
  end

  it "il thread di input si ferma con Thread#kill, anche se nasce dentro il Thread.handle_interrupt di start" do
    reader.start(filter, ids)
    thread = Thread.list.find { |t| t.name == "notcurses-input" && t.alive? }
    thread.kill
    expect(thread.join(1)).to equal(thread)
    expect(reader).not_to be_active
  end

  it "uno stop interrotto mentre chiude i pipe non ne perde nessuno: uno stop ripetuto chiude gli altri" do
    reader.start(filter, ids)
    pipes = %i[@ready_r @ready_w @stop_r @stop_w].map { |name| reader.instance_variable_get(name) }
    calls = 0
    allow(pipes[2]).to receive(:close).and_wrap_original do |original|
      original.call
      raise Interrupt if (calls += 1) == 1 # like the Interrupt of a signal on Ruby 3.1, after the close
    end
    expect { reader.stop(filter) }.to raise_error(Interrupt)
    expect(pipes.last).not_to be_closed
    expect(reader.stop(filter)).to be_nil
    expect(pipes).to all(be_closed)
    expect(reader.ready_io).to be_nil
  end

  it "un'eccezione asincrona fra la creazione del thread e la sua registrazione non lascia un thread che legge" do
    created = nil
    allow(Thread).to receive(:new).and_wrap_original do |original, *args, &block|
      created = original.call(*args, &block)
      raise Interrupt # like the Interrupt of a signal on Ruby 3.1, before @thread = ...
    end
    feed("a")
    expect { reader.start(filter, ids) }.to raise_error(Interrupt)
    expect(reader.stop(filter)).to be_nil # closes the gate: the thread exits without reading
    expect(created.join(1)).to equal(created)
    expect(pulls).to be_empty
    expect(reader.ready_io).to be_nil
  end

  it "un errore di lettura arriva dopo gli eventi letti prima e ferma il thread" do
    reader.start(filter, ids)
    feed("a", "b", Notcurses::InputError.new("lettura fallita"))
    expect(wait_until { !reader.active? }).to be(true)
    expect(reader).to be_pending
    expect(reader.take_many(5).map(&:id)).to eq(%w[a b].map(&:ord)) # stops before the error
    expect { reader.take_many(5) }.to raise_error(Notcurses::InputError, "lettura fallita")
    expect(reader).not_to be_pending
  end

  it "take solleva l'errore al suo posto nella sequenza" do
    reader.start(filter, ids)
    feed("a", Notcurses::InputError.new("lettura fallita"))
    expect(wait_until { !reader.active? }).to be(true)
    expect(reader.take.id).to eq("a".ord)
    expect { reader.take }.to raise_error(Notcurses::InputError)
    expect(reader.take).to be_nil
  end

  it "stop chiude i pipe e tiene il buffer; il run dopo trova subito gli eventi rimasti" do
    reader.start(filter, ids)
    feed("a", "b")
    expect(wait_until { reader.ready_io.wait_readable(0) }).to be_truthy
    reader.stop(filter)
    expect(reader).not_to be_active
    expect(reader.ready_io).to be_nil
    expect(reader.take.id).to eq("a".ord) # outside run, without a pipe
    io = reader.start(filter, ids)
    expect(io.wait_readable(1)).to be_truthy # a byte for the remaining event
    expect(reader.take.id).to eq("b".ord)
  end

  it "run annidati: vale il filtro del più interno, e il thread si ferma all'ultimo stop" do
    inner = []
    inner_filter = ->(input) { (inner << input.id) && true }
    reader.start(filter, ids)
    reader.start(inner_filter, ids)
    feed("Z")
    expect(wait_until { inner.size == 1 }).to be(true)
    reader.stop(->(_input) { true }) # a filter that was never registered: nothing changes
    expect(reader).to be_active
    reader.stop(inner_filter)
    expect(reader).to be_active
    feed("Z")
    expect(take_ids(1)).to eq(["Z".ord])
    expect(seen).to eq(["Z".ord])
    reader.stop(filter)
    expect(reader).not_to be_active
  end

  it "un run annidato che parte durante un blocco filtra gli eventi seguenti dello stesso blocco" do
    inner = []
    inner_filter = ->(input) { (inner << input.id) && true }
    outer_filter = lambda do |input|
      seen << input.id
      reader.start(inner_filter, ids) if input.id == "Z".ord # like a nested run that starts now
      false
    end
    reader.start(outer_filter, ids)
    feed("Z", "C", "a")
    expect(take_ids(2)).to eq(%w[Z a].map(&:ord))
    expect(seen).to eq(["Z".ord])
    expect(inner).to eq(["C".ord]) # the "C" of the same block goes to the filter of the inner run
    reader.stop(inner_filter)
    reader.stop(outer_filter)
    expect(reader).not_to be_active
  end

  it "se l'avvio fallisce il filtro non resta nella pila" do
    calls = 0
    fd = lambda do
      raise Notcurses::InputError, "descrittore non disponibile" if (calls += 1) == 1

      pipe.first.fileno
    end
    failing = reader_class.new(fd, getvec)
    expect { failing.start(filter, ids) }.to raise_error(Notcurses::InputError)
    expect(failing).not_to be_active
    failing.start(filter, ids)
    failing.stop(filter) # with a filter left by the first start the thread would stay on
    expect(failing).not_to be_active
  end

  it "halt è idempotente e sveglia chi aspetta su ready_io" do
    io = reader.start(filter, ids)
    waiter = Thread.new { io.wait_readable(5) } # rubocop:disable ThreadSafety/NewThread
    sleep 0.05
    start = clock
    expect(reader.halt).to be_nil
    expect(waiter.value).to be_truthy
    expect(clock - start).to be < 1
    expect(reader).not_to be_active
    expect(reader.halt).to be_nil
    reader.stop(filter)
    expect(reader.ready_io).to be_nil
  end

  it "halt da un gestore trap, mentre il thread gira, lo ferma prima di tornare" do
    reader.start(filter, ids)
    stopped = nil
    old = Signal.trap("USR1") do
      reader.halt
      stopped = !reader.active?
    end
    Process.kill("USR1", Process.pid)
    expect(wait_until { !stopped.nil? }).to be(true)
    expect(stopped).to be(true)
  ensure
    Signal.trap("USR1", old || "DEFAULT")
  end
end
