# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../../support/nc_helpers"

RSpec.describe Notcurses::UI::EventLoop do
  def syn(id, **opts) = Notcurses::Input.synthesize(id, **opts)

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Loop with a safety timer: a missed wake-up makes the example fail (:timeout)
  # instead of hanging the suite.
  def new_loop(context = nc, **opts)
    ev = described_class.new(context, **opts)
    ev.after(5) { ev.stop && (@timed_out = true) }
    ev
  end

  def run_loop(ev)
    @timed_out = false
    reason = ev.run
    @timed_out ? :timeout : reason
  end

  def open_fds = NcHelpers.open_fd_count

  # Waits until thread sleeps, at most 2 s: a post that does not wait makes the example fail instead of hanging it.
  def wait_sleeping(thread)
    t0 = clock
    sleep 0.01 until thread.status == "sleep" || !thread.alive? || clock - t0 > 2
    expect(thread.status).to eq("sleep")
  end

  context "con un contesto notcurses" do
    include_context "con un contesto notcurses"

    it "new controlla il contesto" do
      expect { described_class.new(:nc) }.to raise_error(TypeError)
      expect(described_class.new(nc).context).to equal(nc)
    end

    it "run rende all'avvio e una volta per ogni giro con lavoro; un blocco di post ferma il ciclo" do
      ev = new_loop
      calls = []
      ev.post { calls << 1 }
      ev.post do
        calls << 2
        ev.stop
      end
      renders = nc.stats.renders
      expect(run_loop(ev)).to eq(:stop)
      expect(calls).to eq([1, 2])
      expect(nc.stats.renders - renders).to eq(2) # start, then the iteration of the two blocks
      expect(ev).not_to be_running
    end

    it "post da un altro thread sveglia il ciclo, e il blocco gira nel thread del ciclo" do
      ev = new_loop
      seen = []
      waker = Thread.new do
        sleep 0.1
        ev.post do
          seen << Thread.current
          ev.stop
        end
      end
      t0 = clock
      expect(run_loop(ev)).to eq(:stop)
      expect(clock - t0).to be < 2
      expect(seen).to eq([Thread.current])
      waker.join
    end

    it "stop e post funzionano da un altro thread e da un gestore trap" do
      ev = new_loop
      Thread.new {
        sleep 0.05
        ev.stop
      }
      expect(run_loop(ev)).to eq(:stop)

      log = []
      old1 = Signal.trap("USR1") { ev.post { log << :post } }
      old2 = Signal.trap("USR2") { ev.stop }
      Thread.new do
        sleep 0.05
        Process.kill("USR1", Process.pid)
        sleep 0.1
        Process.kill("USR2", Process.pid)
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(log).to eq([:post])
    ensure
      Signal.trap("USR1", old1 || "SYSTEM_DEFAULT")
      Signal.trap("USR2", old2 || "SYSTEM_DEFAULT")
    end

    # ICH-231: optional limit of the queue of post.
    context "con queue_limit" do
      it "new controlla queue_limit: nil o un Integer da 1 a 2**31 - 1" do
        expect(described_class.new(nc, queue_limit: nil)).to be_a(described_class)
        expect(described_class.new(nc, queue_limit: 1)).to be_a(described_class)
        expect(described_class.new(nc, queue_limit: 2**31 - 1)).to be_a(described_class)
        expect { described_class.new(nc, queue_limit: 2**31) }.to raise_error(ArgumentError, /queue_limit/)
        expect { described_class.new(nc, queue_limit: 2**63) }.to raise_error(ArgumentError, /queue_limit/)
        expect { described_class.new(nc, queue_limit: "2") }.to raise_error(TypeError, /queue_limit/)
        expect { described_class.new(nc, queue_limit: 2.0) }.to raise_error(TypeError, /queue_limit/)
        expect { described_class.new(nc, queue_limit: 0) }.to raise_error(ArgumentError, /queue_limit/)
        expect { described_class.new(nc, queue_limit: -1) }.to raise_error(ArgumentError, /queue_limit/)
      end

      it "un produttore più veloce del ciclo resta entro il limite, senza perdere blocchi, nell'ordine di arrivo" do
        ev = new_loop(queue_limit: 2)
        got = []
        queued = [] # blocks in the queue, at most, when a block runs
        sent = 0
        producer = Thread.new do
          200.times do |i|
            ev.post do
              # the finished posts minus the started blocks, this one included: sent counts a post only after its return
              queued << (sent - got.size - 1)
              got << i
              sleep 0.001
              ev.stop if got.size == 200
            end
            sent += 1
          end
        end
        expect(run_loop(ev)).to eq(:stop)
        expect(producer.join(2)).to equal(producer)
        expect(got).to eq((0...200).to_a)
        expect(queued.max).to be_between(1, 2)
      ensure
        producer&.kill&.join
      end

      it "senza limite try_post accoda sempre e restituisce true" do
        ev = new_loop
        log = []
        3.times { |i| expect(ev.try_post { log << i }).to be(true) }
        ev.post { ev.stop }
        expect(run_loop(ev)).to eq(:stop)
        expect(log).to eq([0, 1, 2])
      end

      it "fuori da run un altro thread con la coda piena attende il run successivo" do
        ev = new_loop(queue_limit: 1)
        log = []
        ev.post { log << :primo }
        waiter = Thread.new do
          ev.post do
            log << :attesa
            ev.stop
          end
        end
        wait_sleeping(waiter)
        expect(ev.try_post { log << :no }).to be(false)
        expect(run_loop(ev)).to eq(:stop)
        expect(waiter.join(2)).to equal(waiter)
        expect(log).to eq(%i[primo attesa])
      ensure
        waiter&.kill&.join
      end

      it "un produttore fermato con kill mentre attende non toglie posti alla coda" do
        ev = new_loop(queue_limit: 1)
        results = []
        ev.post do
          # the queue is empty: the place of the stopped producer must be free
          results << ev.try_post { results << :primo }
          results << ev.try_post { results << :secondo } # from the thread of the loop: false, not beyond the limit
          ev.post { ev.stop }
        end
        producer = Thread.new { ev.post { results << :fermato } }
        wait_sleeping(producer)
        producer.kill.join
        expect(run_loop(ev)).to eq(:stop)
        expect(results).to eq([true, false, :primo])
      ensure
        producer&.kill&.join
      end

      it "dopo i post oltre il limite del thread del ciclo la coda torna al limite" do
        ev = new_loop(queue_limit: 2)
        results = []
        ev.post do
          4.times { |i| ev.post { results << i } } # two beyond the limit
          ev.post do
            # the queue is empty: it accepts only two blocks again
            results << Array.new(3) { ev.try_post { nil } }
            ev.post { ev.stop }
          end
        end
        expect(run_loop(ev)).to eq(:stop)
        expect(results).to eq([0, 1, 2, 3, [true, true, false]])
      end

      # A post that waits in the thread of the loop would hang the process: the case runs in a child.
      it "dal thread del ciclo, anche da un trap, post con la coda piena accoda oltre il limite e non attende" do
        script = <<~RUBY
          require "notcurses"
          opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
          Notcurses::Context.open(**opts) do |nc|
            ev = Notcurses::UI::EventLoop.new(nc, queue_limit: 1)
            ev.after(5) { ev.stop && $stdout.write("timeout\\n") }
            log = []
            got = nil
            ev.post do
              log << :a
              ev.post { log << :b } # fills the queue
              trapped = false
              Signal.trap("USR1") do
                ev.post { log << :trap } # trap in the thread of the loop, queue full
                got = ev.try_post { log << :no }
                trapped = true
              end
              Process.kill("USR1", Process.pid)
              sleep 0.01 until trapped
              ev.post { log << :c } # handler, queue full
              ev.post do
                ev.post { log << :resta } # stays in the queue after stop
                ev.stop
              end
            end
            ev.run
            $stdout.write("run: \#{log.inspect} try_post=\#{got.inspect}\\n")
            # after run the thread that ran it does not wait, also from a trap
            done = false
            Signal.trap("USR1") do
              ev.post { log << :trap_dopo }
              done = true
            end
            Process.kill("USR1", Process.pid)
            sleep 0.01 until done
            ev.post { log << :dopo }
            ev.post { ev.stop }
            ev.run
            $stdout.write("dopo: \#{log.inspect}\\n")
          end
        RUBY
        output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
        expect(timed_out).to be(false), output
        expect(status).to be_success, output
        expect(output).to eq("run: [:a, :b, :trap, :c] try_post=false\n" \
                             "dopo: [:a, :b, :trap, :c, :resta, :trap_dopo, :dopo]\n")
      end

      # Inside a trap Ruby defers the other signals: a post that waits there does not stop even with Ctrl+C. The case
      # runs in a child.
      it "in un trap fuori dal thread del ciclo post con la coda piena accoda oltre il limite e non attende" do
        script = <<~RUBY
          require "notcurses"
          clock = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
          opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
          Notcurses::Context.open(**opts) do |nc|
            # before the first run: no thread of the loop
            ev = Notcurses::UI::EventLoop.new(nc, queue_limit: 1)
            log = []
            ev.post { log << :primo }
            done = false
            Signal.trap("USR1") do
              ev.post { log << :trap }
              done = true
            end
            Process.kill("USR1", Process.pid)
            sleep 0.01 until done
            ev.after(5) { ev.stop && log << :timeout }
            ev.every(0.01) { ev.stop if log.size == 2 }
            ev.run
            $stdout.write("prima di run: \#{log.inspect} \#{ev.try_post { nil }} \#{ev.try_post { nil }}\\n")

            # run in another thread, stopped in a block
            ev = Notcurses::UI::EventLoop.new(nc, queue_limit: 1)
            log = []
            busy = Queue.new
            release = Queue.new
            runner = Thread.new { ev.run }
            ev.post do
              busy << true
              release.pop
              log << :occupato
            end
            busy.pop
            ev.post { log << :pieno }
            done = false
            Signal.trap("USR1") do
              ev.post { log << :trap }
              done = true
            end
            Process.kill("USR1", Process.pid)
            sleep 0.01 until done
            $stdout.write("trap tornato con il ciclo fermo: \#{runner.alive? && release.num_waiting == 1}\\n")
            # outside the trap the main thread still waits
            Thread.new do
              sleep 0.3
              release << true
            end
            t0 = clock.call
            ev.post { ev.stop }
            $stdout.write("attesa fuori dal trap: \#{clock.call - t0 >= 0.2}\\n")
            runner.join(5)
            $stdout.write("\#{log.inspect}\\n")
          end
        RUBY
        output, status, timed_out = NcHelpers.run_child(script, timeout: 30)
        expect(timed_out).to be(false), output
        expect(status).to be_success, output
        expect(output).to eq("prima di run: [:primo, :trap] true false\n" \
                             "trap tornato con il ciclo fermo: true\n" \
                             "attesa fuori dal trap: true\n" \
                             "[:occupato, :pieno, :trap]\n")
      end

      # There is a single delivery thread for the jobs per process: if it stays stopped in the post of a full loop, in
      # the process of rspec it would block the background specs that follow. The case runs in a child.
      it "il risultato di un job entra anche nella coda piena di un ciclo fermo, e i job degli altri cicli arrivano" do
        script = <<~RUBY
          require "notcurses"
          module Twice
            def self.call(x) = x * 2
          end
          module SlowTwice
            def self.call(x)
              sleep 0.3
              x * 2
            end
          end
          opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
          Notcurses::Context.open(**opts) do |nc|
            log = []
            a = Notcurses::UI::EventLoop.new(nc, queue_limit: 1)
            a.post { log << :a_primo } # queue full, and the loop does not run
            a.background(Twice, 1) { |r| log << [:a, r] }
            b = Notcurses::UI::EventLoop.new(nc)
            b.after(5) { b.stop && log << :timeout_b }
            b.background(SlowTwice, 2) do |r|
              log << [:b, r]
              b.stop
            end
            b.run
            a.after(5) { a.stop && log << :timeout_a }
            a.every(0.01) { a.stop if log.include?([:a, 2]) }
            a.run
            # the queue returns to the limit: a single place
            $stdout.write("\#{log.inspect} \#{a.try_post { nil }} \#{a.try_post { nil }}\\n")
          end
        RUBY
        output, status, timed_out = NcHelpers.run_child(script, timeout: 30)
        expect(timed_out).to be(false), output
        expect(status).to be_success, output
        expect(output).to eq("[[:b, 4], :a_primo, [:a, 2]] true false\n")
      end

      # A try_post that waits in the trap would hang the process: the case runs in a child.
      it "try_post da un trap con la coda piena restituisce false senza attendere" do
        script = <<~RUBY
          require "notcurses"
          opts = { output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true }
          Notcurses::Context.open(**opts) do |nc|
            ev = Notcurses::UI::EventLoop.new(nc, queue_limit: 1)
            ev.post { nil }
            got = nil
            Signal.trap("USR1") { got = ev.try_post { nil } }
            Process.kill("USR1", Process.pid)
            sleep 0.01 while got.nil?
            $stdout.write("\#{got}\\n")
          end
        RUBY
        output, status, timed_out = NcHelpers.run_child(script, timeout: 20)
        expect(timed_out).to be(false), output
        expect(status).to be_success, output
        expect(output).to eq("false\n")
      end
    end

    it "stop non consegna altri eventi: un blocco arrivato insieme allo stop resta per il run successivo" do
      ev = new_loop
      log = []
      ev.post do
        ev.post { log << :dopo }
        ev.stop
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(log).to eq([])
      ev.post { ev.stop }
      expect(run_loop(ev)).to eq(:stop)
      expect(log).to eq([:dopo])
    end

    it "un stop chiesto quando run non gira vale per il run successivo" do
      ev = new_loop
      ran = false
      ev.stop
      ev.post { ran = true }
      expect(run_loop(ev)).to eq(:stop)
      expect(ran).to be(false) # it exits after the initial render; the block stays in the queue
      ev.post { ev.stop }
      expect(run_loop(ev)).to eq(:stop)
      expect(ran).to be(true)
    end

    it "i timer scattano per scadenza, anche se il ciclo arriva in ritardo" do
      ev = new_loop
      log = []
      ev.after(0.06) { log << :c }
      ev.after(0.02) { log << :a }
      ev.after(0.04) { log << :b }
      ev.after(0.08) { ev.stop }
      sleep 0.1 # at the first iteration they have all expired already
      expect(run_loop(ev)).to eq(:stop)
      expect(log).to eq(%i[a b c])
    end

    it "every ripete il blocco finché cancel lo ferma; un timer fermato non scatta" do
      ev = new_loop
      log = []
      never = ev.after(0.03) { log << :never }
      never.cancel
      every = ev.every(0.02) do |timer|
        log << :e
        next unless log.size == 3

        timer.cancel
        ev.after(0.05) { ev.stop }
      end
      expect(every.interval).to eq(0.02)
      expect(never.interval).to be_nil
      expect(run_loop(ev)).to eq(:stop)
      expect(log).to eq(%i[e e e])
      expect(every).not_to be_active
      expect(never).not_to be_active
    end

    it "inspect di un Timer mostra il tipo e se è fermo" do
      ev = new_loop
      once = ev.after(1) { nil }
      every = ev.every(0.5) { nil }
      expect(once.inspect).to eq("#<Notcurses::UI::Timer una volta>")
      expect(every.inspect).to eq("#<Notcurses::UI::Timer ogni 0.5s>")
      every.cancel
      expect(every.inspect).to eq("#<Notcurses::UI::Timer ogni 0.5s (fermo)>")
    end

    it "run restituisce :interrupt se un blocco solleva Interrupt" do
      ev = new_loop
      ev.post { raise Interrupt }
      expect(run_loop(ev)).to eq(:interrupt)
    end

    it "un timer di after diventa inattivo prima del blocco; a pari scadenza vale l'ordine di creazione" do
      ev = new_loop
      log = []
      timer = ev.after(0) { |t| log << [:primo, t.active?] }
      ev.after(0) do
        log << :secondo
        ev.stop
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(log).to eq([[:primo, false], :secondo])
      expect(timer).not_to be_active
    end

    it "every non recupera le esecuzioni perse dopo un ritardo" do
      ev = new_loop
      times = []
      ev.every(0.01) do |timer|
        times << clock
        sleep 0.08 if times.size == 1 # the loop stays stopped for 8 intervals
        if times.size == 3
          timer.cancel
          ev.stop
        end
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(times[2] - times[1]).to be >= 0.005 # no catch-up: no burst after the delay
    end

    it "un timer every il cui blocco solleva resta programmato per il run successivo" do
      ev = new_loop
      calls = 0
      timer = ev.every(0.01) do
        calls += 1
        raise "errore temporaneo" if calls == 2
      end
      expect { ev.run }.to raise_error(RuntimeError, "errore temporaneo")
      expect(calls).to eq(2)
      expect(timer).to be_active
      ev.after(0.1) { ev.stop }
      expect(run_loop(ev)).to eq(:stop)
      expect(calls).to be > 2
      expect(timer).to be_active
    end

    it "un timer every che si cancella e poi solleva resta fermo; un timer after che solleva non riparte" do
      ev = new_loop
      calls = 0
      timer = ev.every(0.01) do |t|
        calls += 1
        t.cancel
        raise "errore definitivo"
      end
      expect { ev.run }.to raise_error(RuntimeError, "errore definitivo")
      expect(timer).not_to be_active
      once = ev.after(0) do
        calls += 10
        raise "una volta"
      end
      expect { ev.run }.to raise_error(RuntimeError, "una volta")
      expect(once).not_to be_active
      ev.after(0.05) { ev.stop }
      expect(run_loop(ev)).to eq(:stop)
      expect(calls).to eq(11)
    end

    it "un ritardo enorme non fa sollevare IO.select: il timer resta attivo e non scatta" do
      [[:after, 1e20], [:after, Float::MAX], [:every, 1e20]].each do |kind, seconds|
        ev = described_class.new(nc) # without new_loop: its 5 s timer would be the first deadline
        fired = false
        timer = ev.public_send(kind, seconds) { fired = true }
        stopper = Thread.new {
          sleep 0.05
          ev.stop
        }
        expect(ev.run).to eq(:stop)
        stopper.join
        expect(timer).to be_active
        expect(fired).to be(false)
      end
    end

    it "un blocco che si ripubblica non ferma il ciclo: ogni giro esegue solo i blocchi già in coda" do
      ev = new_loop
      count = 0
      repost = lambda do
        count += 1
        ev.post(&repost)
      end
      ev.post(&repost)
      ev.after(0.05) { ev.stop }
      expect(run_loop(ev)).to eq(:stop)
      expect(count).to be > 1
    end

    it "valida gli argomenti" do
      ev = described_class.new(nc)
      expect { ev.post }.to raise_error(ArgumentError)
      expect { ev.after(1) }.to raise_error(ArgumentError)
      expect { ev.after(-1) {} }.to raise_error(ArgumentError)
      expect { ev.after("1") {} }.to raise_error(TypeError)
      expect { ev.every(0) {} }.to raise_error(ArgumentError)
      expect { ev.every(Float::INFINITY) {} }.to raise_error(ArgumentError)
      expect { ev.on_key("ab") {} }.to raise_error(ArgumentError)
      expect { ev.on_key(:q) {} }.to raise_error(TypeError)
      expect { ev.on_key("q", ctrl: 1) {} }.to raise_error(TypeError)
      expect { ev.on_key("q") }.to raise_error(ArgumentError)
      expect { ev.on_input }.to raise_error(ArgumentError)
      expect { ev.on_resize }.to raise_error(ArgumentError)
      expect { ev.dispatch(:q) }.to raise_error(TypeError)
      expect { ev.run(no_flow_control: 1) }.to raise_error(TypeError)
      expect { ev.run(no_linesigs: "true") }.to raise_error(TypeError)
      expect(ev).not_to be_running
    end

    # ICH-789: key_id shows the original String in the message without calling its inspect.
    it "on_key mostra la String originale senza chiamarne inspect (ICH-789)" do
      ev = described_class.new(nc)
      key = +"ab"
      key.instance_variable_set(:@seen, [])
      key.singleton_class.module_eval("def inspect\n  @seen << :inspect\n  super\nend", __FILE__, __LINE__)
      expect { ev.on_key(key) {} }
        .to raise_error(ArgumentError, 'key = "ab": serve un solo carattere (un codepoint)')
      expect(key.instance_variable_get(:@seen)).to be_empty
    end

    it "un'eccezione di un blocco esce da run, che ripristina i trap e chiude il pipe" do
      mine = {"WINCH" => proc {}, "CONT" => proc {}}
      old = mine.to_h { |sig, handler| [sig, Signal.trap(sig, handler)] }
      ev = new_loop
      during = {}
      ev.post do
        mine.each_key do |sig|
          during[sig] = Signal.trap(sig, "SYSTEM_DEFAULT")
          Signal.trap(sig, during[sig])
        end
        raise ArgumentError, "boom"
      end
      fds = open_fds
      expect { ev.run }.to raise_error(ArgumentError, "boom")
      expect(open_fds).to eq(fds)
      mine.each do |sig, handler|
        expect(during[sig]).to be_a(Proc)
        expect(during[sig]).not_to equal(handler) # during run the handler is the one of the loop
        expect(Signal.trap(sig, old[sig] || "SYSTEM_DEFAULT")).to equal(handler)
      end
      expect(ev).not_to be_running
    end

    # The stubs avoid touching the terminal of whoever runs the suite. The
    # context of these examples discards the input (drain_input): run does not
    # read the keys.
    it "un errore del ripristino del terminale non sostituisce l'eccezione di un handler; ISIG si riattiva comunque" do
      allow(nc).to receive_messages(flow_control_disable: true, linesigs?: true, linesigs_disable: nc)
      allow(nc).to receive(:flow_control_enable).and_raise(Notcurses::ContextError, "tcsetattr fallita")
      expect(nc).to receive(:linesigs_enable).twice.and_return(nc)
      ev = new_loop
      ev.post { raise ArgumentError, "boom" }
      expect { ev.run(no_flow_control: true, no_linesigs: true) }.to raise_error(ArgumentError, "boom")
      ev.post { ev.stop }
      expect { ev.run(no_flow_control: true, no_linesigs: true) }.to raise_error(Notcurses::ContextError, "tcsetattr fallita")
      expect(ev).not_to be_running
    end

    it "con ISIG già spento prima di run, no_linesigs non lo tocca" do
      allow(nc).to receive(:linesigs?).and_return(false)
      expect(nc).not_to receive(:linesigs_disable)
      expect(nc).not_to receive(:linesigs_enable)
      ev = new_loop
      ev.post { ev.stop }
      expect(ev.run(no_linesigs: true)).to eq(:stop)
    end

    # notcurses discards the keys without queuing them: only notcurses can raise the signal.
    it "con drain_input run lascia a notcurses i segnali dei tasti" do
      allow(nc).to receive(:linesigs?).and_return(true)
      expect(nc).not_to receive(:linesigs_disable)
      expect(nc).not_to receive(:isig_enable)
      ev = new_loop
      ev.post { ev.stop }
      expect(ev.run).to eq(:stop)
    end

    # The context seems to read the keys, but none arrives.
    def reading_input
      reader, writer = IO.pipe
      allow(nc).to receive_messages(drain_input?: false, inputready_fd: reader.fileno, get: nil)
      yield
    ensure
      reader&.close
      writer&.close
    end

    it "con un contesto che legge i tasti run toglie i loro segnali a notcurses e rimette ISIG con isig_enable" do
      reading_input do
        # the C code does not touch the terminal of whoever runs the tests; the wrapper keeps the state of the flag
        allow(Notcurses::FFI).to receive(:notcurses_linesigs_enable).and_return(0)
        expect(Notcurses::FFI).to receive(:notcurses_linesigs_disable).twice.and_return(0)
        nc.linesigs_enable
        allow(nc).to receive(:linesigs?).and_return(false, true, true, true)
        expect(nc).to receive(:isig_disable).once.and_return(nc) # second run: the flag is already off, ISIG is enough
        expect(nc).to receive(:isig_enable).twice.and_return(nc) # end of the second run, start of the fourth
        ev = new_loop
        2.times do # ICH-454: the first one turns off the flag even with ISIG already off
          ev.post { ev.stop }
          expect(ev.run(no_linesigs: true)).to eq(:stop)
        end
        expect(nc.linesigs_flag?).to be(false) # the flag of notcurses stays off: run raises the signals
        ev.post { ev.stop }
        expect(ev.run).to eq(:stop) # ICH-538: flag already off and ISIG on, run touches nothing
        nc.linesigs_enable
        ev.post { ev.stop }
        expect(ev.run).to eq(:stop) # flag back on: run turns it off again
      end
    end

    it "senza no_linesigs run riaccende ISIG subito; se non ci riesce, ritenta alla fine" do
      reading_input do
        allow(nc).to receive_messages(linesigs?: true, linesigs_flag?: true, linesigs_disable: nc)
        calls = 0
        allow(nc).to receive(:isig_enable) do
          calls += 1
          raise Notcurses::ContextError, "tcsetattr fallita" if calls == 1

          nc
        end
        expect(nc).not_to receive(:linesigs_enable)
        ev = new_loop
        expect { ev.run }.to raise_error(Notcurses::ContextError, "tcsetattr fallita")
        expect(calls).to eq(2)
        ev.post { ev.stop }
        expect(ev.run).to eq(:stop)
        expect(calls).to eq(3) # only at the start: at the end ISIG is already as it was
      end
    end

    it "senza ISIG noto no_linesigs solleva ContextError, e run senza opzioni gira lo stesso" do
      reading_input do
        stub_const("Notcurses::FFI::ISIG", nil)
        expect(nc).not_to receive(:linesigs_disable) # without ISIG run cannot restore it: notcurses keeps the signals
        ev = new_loop
        expect { ev.run(no_linesigs: true) }.to raise_error(Notcurses::ContextError, /ISIG non noto/)
        ev.post { ev.stop }
        expect(ev.run).to eq(:stop)
      end
    end

    it "run dentro run solleva Notcurses::Error" do
      ev = new_loop
      error = nil
      ev.post do
        ev.run
      rescue Notcurses::Error => e
        error = e
        ev.stop
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(error).to be_a(Notcurses::Error)
    end

    it "SIGWINCH sveglia il ciclo, che chiama refresh e on_resize solo se le dimensioni cambiano" do
      ev = new_loop
      sizes = []
      ev.on_resize do |rows, cols|
        sizes << [rows, cols]
        ev.stop
      end
      ev.post { Process.kill("WINCH", Process.pid) } # on /dev/null refresh always gives 24x80
      ev.after(0.2) do
        allow(nc).to receive(:refresh).and_return([30, 100])
        Process.kill("WINCH", Process.pid)
      end
      expect(run_loop(ev)).to eq(:stop)
      expect(sizes).to eq([[30, 100]])
    end

    it "SIGCONT sveglia il ciclo, che ridisegna con refresh senza on_resize se le dimensioni non cambiano" do
      ev = new_loop
      sizes = []
      ev.on_resize { |rows, cols| sizes << [rows, cols] }
      expect(nc).to receive(:refresh).at_least(:once).and_call_original
      ev.post { Process.kill("CONT", Process.pid) } # what the shell sends with fg after Ctrl+Z
      ev.after(0.2) { ev.stop }
      expect(run_loop(ev)).to eq(:stop)
      expect(sizes).to be_empty
    end

    it "con il terminale più piccolo dei margini salta il frame e lo ridisegna al giro dopo, senza on_resize (ICH-816)" do
      ev = new_loop
      sizes = []
      ev.on_resize { |rows, cols| sizes << [rows, cols] }
      small = Notcurses::TerminalTooSmallError
      frames = []
      allow(nc).to receive(:render) { ((frames << :chiesto).size < 3) ? raise(small) : frames << :disegnato }
      allow(nc).to receive(:refresh).and_raise(small)
      ev.post { Process.kill("WINCH", Process.pid) }
      ev.after(0.2) { ev.stop }
      expect(run_loop(ev)).to eq(:stop)
      expect(sizes).to be_empty
      expect(frames.first(4)).to eq(%i[chiesto chiesto chiesto disegnato])
    end

    it "con il gestore di SIGWINCH di notcurses non installa trap" do
      allow(nc).to receive(:no_winch_sighandler?).and_return(false)
      expect(Signal).not_to receive(:trap)
      ev = described_class.new(nc)
      ev.post { ev.stop }
      expect(ev.run).to eq(:stop)
    end

    it "on_key: Ctrl con le maiuscole di notcurses, Shift solo per i codici, niente rilasci; il resto va a on_input" do
      ev = described_class.new(nc)
      log = []
      ev.on_key("c", ctrl: true) { log << :ctrl_c }
      ev.on_key("q") { log << :q }
      ev.on_key(Notcurses::Key::TAB, shift: true) { log << :backtab }
      ev.on_key(Notcurses::Key::TAB) { log << :tab }
      ev.on_key("x", alt: true) { |input| log << [:alt_x, input.id] }
      ev.on_key("q") { log << :secondo_q }
      ev.on_input { |input| log << [:input, input.id] }
      expect(ev.dispatch(syn("C".ord, modifiers: [:ctrl]))).to be(true) # this is how notcurses delivers Ctrl+c
      expect(ev.dispatch(syn("Q".ord, modifiers: [:shift]))).to be(false)
      ev.dispatch(syn("q".ord))
      ev.dispatch(syn("q".ord, modifiers: [:capslock]))
      ev.dispatch(syn("q".ord, evtype: :release))
      ev.dispatch(syn("q".ord, modifiers: [:meta]))
      ev.dispatch(syn(Notcurses::Key::TAB, modifiers: [:shift]))
      ev.dispatch(syn(Notcurses::Key::TAB))
      ev.dispatch(syn("x".ord, modifiers: [:alt]))
      ev.dispatch(syn("x".ord))
      expect(log).to eq([:ctrl_c, [:input, "Q".ord], :q, :q, [:input, "q".ord], [:input, "q".ord], :backtab, :tab,
        [:alt_x, "x".ord], [:input, "x".ord]])
    end

    it "on_key: un carattere corrisponde al testo digitato (eff_text del protocollo kitty), Ctrl resta sul codice" do
      ev = described_class.new(nc)
      log = []
      ev.on_key("!") { log << :bang }
      ev.on_key("1") { log << :one }
      ev.on_key("x", ctrl: true) { log << :ctrl_x }
      ev.dispatch(syn("1".ord, modifiers: [:shift], eff_text: "!")) # kitty Shift+1: id "1", text "!"
      ev.dispatch(syn("X".ord, modifiers: [:ctrl])) # kitty "\e[120;5u" and the byte "\x18": id and eff_text "X"
      ev.dispatch(syn("!".ord)) # classic terminal
      ev.dispatch(syn("1".ord))
      ev.on_input { |input| log << [:input, input.id] }
      expect(ev.dispatch(syn(Notcurses::Key::UP))).to be(false) # empty eff_text: id applies
      expect(log).to eq([:bang, :ctrl_x, :bang, :one, [:input, Notcurses::Key::UP]])
    end
  end

  context "con un contesto proprio" do
    it "run con il contesto chiuso solleva ClosedError; se un blocco chiude il contesto run esce" do
      ev = nil
      NcHelpers.open_context do |c|
        ev = described_class.new(c)
        ev.post { c.close }
        expect(ev.run).to eq(:stop)
      end
      expect { ev.run }.to raise_error(Notcurses::ClosedError)
      expect { described_class.new(ev.context) }.to raise_error(Notcurses::ClosedError)
    end

    def input_threads = Thread.list.select { |t| t.name == "notcurses-input" && t.alive? }

    # stdin is /dev/null: notcurses queues Key::EOF, which arrives from the input thread of run
    it "con un contesto che legge stdin run esce con :eof, poi get legge da notcurses e il thread non resta" do
      NcHelpers.open_context(drain_input: false) do |c|
        ev = described_class.new(c)
        fds = open_fds
        got = :none
        ev.on_input { got = c.get(timeout: 0) } # during run get reads the buffer of the thread
        expect(ev.run).to eq(:eof)
        expect(got).to eq(:none) # only run handles EOF
        expect(input_threads).to be_empty
        expect(open_fds).to eq(fds) # the pipes of the thread are closed
        expect(c.get(timeout: 2).id).to eq(Notcurses::Key::EOF)
        expect(ev.run).to eq(:eof) # another run starts the thread again
        expect(c.getvec(3, timeout: 2).map(&:id)).to eq([Notcurses::Key::EOF])
      end
    end

    # Fake keys for the input thread of run: getvec_into writes the queued
    # events into the buffer, [id, evtype, modifiers, ctrl field]. The context
    # seems to read the keys with ISIG on and the flag of notcurses off. A
    # trap('INT') that counts keeps the signal away from RSpec.
    def feeding_input(context)
      reader, writer = IO.pipe
      queue = []
      allow(context).to receive_messages(drain_input?: false, inputready_fd: reader.fileno, linesigs?: true,
        linesigs_flag?: false, isig_disable: context, isig_enable: context)
      allow(context).to receive(:getvec_into) do |buf, slots|
        reader.read_nonblock(4096, exception: false)
        batch = queue.shift(slots)
        batch.each_with_index do |(id, evtype, mods, ctrl), i|
          s = Notcurses::FFI::NcInput.new(buf + (i * Notcurses::FFI::NcInput.size))
          s.clear # the buffer of InputReader is not zeroed: notcurses writes every struct in full
          s[:id] = id.is_a?(String) ? id.ord : id
          s[:evtype] = evtype
          s[:modifiers] = mods
          s[:ctrl] = ctrl
        end
        batch.size
      end
      type = lambda do |*events|
        queue.concat(events)
        writer.write("x")
      end
      ints = []
      old = Signal.trap("INT") { ints << clock }
      yield type, ints, queue
    ensure
      Signal.trap("INT", old || "DEFAULT")
      reader&.close
      writer&.close
    end

    ctrl = Notcurses::FFI::NCKEY_MOD_CTRL

    it "il thread di input alza un segnale per pressione, scarta ripetizione e rilascio e passa gli altri tasti" do
      NcHelpers.open_context do |c|
        feeding_input(c) do |type, ints|
          ev = new_loop(c)
          keys = []
          ev.on_key("c", ctrl: true) { keys << :ctrl_c }
          ev.on_input do |input|
            keys << input.id
            ev.stop if input.id == "x".ord
          end
          ev.post do
            type.call(["C", 1, ctrl, true], ["C", 2, ctrl, true], ["C", 3, ctrl, true], ["x", 1, 0, false])
            sleep 1 # the signal arrives during the block, from the input thread
          end
          started = clock
          expect(run_loop(ev)).to eq(:stop)
          expect(ints.size).to eq(1)
          expect(ints.first - started).to be < 0.9
          expect(keys).to eq(["x".ord])
          expect(c.held_signal_keys).to be_empty # the release removed the key
        end
      end
    end

    it "il tasto tenuto resta nel contesto fra i run; get e getvec leggono il buffer durante e dopo run" do
      NcHelpers.open_context do |c|
        feeding_input(c) do |type, ints, queue|
          ev = new_loop(c)
          keys = []
          ev.on_key("c", ctrl: true) { |input| keys << [:c, input.evtype] }
          ev.on_key("\\", ctrl: true) { |input| keys << [:backslash, input.evtype] }
          ev.on_input { |input| keys << [input.id, input.evtype] }
          ev.on_key("y") { ev.stop }
          ev.post { type.call(["C", 1, ctrl, true], ["y", 1, 0, false]) }
          expect(run_loop(ev)).to eq(:stop)
          expect(ints.size).to eq(1)
          expect(c.held_signal_keys).to eq({"C".ord => true})
          waited = :none
          ev.post do
            waited = c.get(timeout: 0.05) # nothing in the buffer: it waits on the pipe of the thread
            type.call(["\\", 1, ctrl, true], ["C", 2, ctrl, true], ["C", 3, ctrl, true], ["y", 1, 0, false])
          end
          expect(ev.run(no_linesigs: true)).to eq(:stop)
          expect(waited).to be_nil
          expect(keys).to eq([[:backslash, :press]]) # ICH-537: the new Ctrl+\ does not erase the held Ctrl+C
          expect(c.held_signal_keys).to be_empty
          # stop before the loop reads: the keys stay in the buffer of the context
          ev.post do
            type.call(["a", 1, 0, false], ["b", 1, 0, false], ["d", 1, 0, false])
            sleep 0.01 until queue.empty?
            sleep 0.05
            ev.stop
          end
          expect(ev.run).to eq(:stop)
          expect(c.get(timeout: 0).id).to eq("a".ord)
          expect(c.getvec(5, timeout: 0).map(&:id)).to eq(%w[b d].map(&:ord))
          expect(ints.size).to eq(1)
        end
      end
    end

    it "un Interrupt appena avviato il thread di input (un Ctrl+C già in coda) non lascia il thread acceso" do
      NcHelpers.open_context do |c|
        feeding_input(c) do
          allow(c).to receive(:input_reader_start).and_wrap_original do |original, *args, &filter|
            original.call(*args, &filter)
            raise Interrupt # the signal arrives on return from the method, before run assigns @input
          end
          fds = open_fds
          ev = described_class.new(c)
          expect(ev.run).to eq(:interrupt)
          expect(input_threads).to be_empty
          expect(open_fds).to eq(fds) # the pipes of the thread are closed
          allow(c).to receive(:input_reader_start).and_call_original
          ev.post { ev.stop }
          expect(ev.run).to eq(:stop)
          expect(input_threads).to be_empty
        end
      end
    end

    # In a child process: with the earlier code the second notcurses_stop is a double free.
    it "un close da un gestore trap mentre close aspetta il thread di input ferma notcurses una volta sola" do
      script = <<~'RUBY'
        require 'notcurses'
        $stdout.sync = true
        $stops = 0
        module CountStops
          def stop_notcurses(ptr)
            $stops += 1
            super
          end
        end
        Notcurses::Context.prepend(CountStops)
        module SlowExit
          def pump(input)
            super
          ensure
            sleep 0.5 # the input thread ends late: close waits for it in the join of halt
          end
        end
        Notcurses.const_get(:InputReader).prepend(SlowExit)
        keep_open, stdin_w = IO.pipe # stdin open and empty: no EOF before the block of post
        STDIN.reopen(keep_open)
        opts = { output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true, drain_input: false }
        Notcurses::Context.open(**opts) do |nc|
          trap('USR1') { nc.close }
          ev = Notcurses::UI::EventLoop.new(nc)
          ev.post do
            Thread.new { sleep 0.2; Process.kill('USR1', Process.pid) }
            nc.close
          end
          reason = ev.run
          puts "reason #{reason} stops #{$stops} closed #{nc.closed?}"
        end
        puts 'fine'
      RUBY
      lib = File.expand_path("../../../lib", __dir__)
      out, status = Open3.capture2e({"TERM" => "xterm-256color"}, "timeout", "-k", "5", "-s", "KILL", "30",
        RbConfig.ruby, "-I", lib, "-e", script, stdin_data: "")
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("reason stop stops 1 closed true\n")
      expect(out).to end_with("fine\n")
    end

    # Ruby 3.1, 3.2 and 3.3 do not defer the Interrupt of a signal in Thread.handle_interrupt: the stub simulates it.
    [true, false].each do |deferred|
      it "un Interrupt durante la pulizia di run esce dopo: il contesto resta usabile da un altro ciclo " \
         "(handle_interrupt #{deferred ? "che rimanda" : "che non rimanda, come Ruby 3.1"})" do
        allow(Thread).to receive(:handle_interrupt) { |*, &block| block.call } unless deferred
        NcHelpers.open_context do |c|
          feeding_input(c) do |type, ints|
            ev = described_class.new(c)
            allow(ev).to receive(:line_signal).and_wrap_original do |original, input|
              sleep 0.4 # the input thread stays in the filter while run stops it
              original.call(input)
            end
            main = Thread.current
            ev.post do
              type.call(["C", 1, ctrl, true])
              sleep 0.05 # the thread enters the filter
              Thread.new { (sleep 0.15) && main.raise(Interrupt) }
              ev.stop
            end
            fds = open_fds
            expect { ev.run }.to raise_error(Interrupt) # after the cleanup, not halfway through it
            expect(ev).not_to be_running
            expect(input_threads).to be_empty
            expect(open_fds).to eq(fds)
            other = described_class.new(c)
            keys = []
            other.on_input do |input|
              keys << [input.id, input_threads.size]
              other.stop if input.id == "x".ord
            end
            other.post { type.call(["C", 1, ctrl, true], ["x", 1, 0, false]) }
            started = clock
            expect(other.run).to eq(:stop)
            expect(clock - started).to be < 1
            expect(keys).to eq([["x".ord, 1]]) # the thread runs during run, the Ctrl+C is a signal
            expect(ints.size).to eq(2)
          end
        end
      end
    end

    it "un Thread#kill del thread di run mentre la pulizia aspetta il thread di input arriva a pulizia finita" do
      NcHelpers.open_context do |c|
        feeding_input(c) do |type|
          ev = described_class.new(c)
          allow(ev).to receive(:line_signal).and_wrap_original do |original, input|
            sleep 0.5 # the input thread stays in the filter while run stops it
            original.call(input)
          end
          ev.post do
            type.call(["C", 1, ctrl, true])
            sleep 0.05 # the thread enters the filter
            ev.stop
          end
          fds = open_fds
          worker = Thread.new { ev.run(no_linesigs: true) }
          sleep 0.3 # the cleanup waits for the input thread
          worker.kill
          expect(worker.join(2)).to equal(worker)
          expect(ev).not_to be_running
          expect(input_threads).to be_empty
          expect(open_fds).to eq(fds)
          expect(c).to have_received(:isig_enable) # ISIG restored as it was
        end
      end
    end

    it "un Interrupt che prima di Ruby 3.4 interrompe la pulizia di run la fa ricominciare: run lo solleva alla fine" do
      NcHelpers.open_context do |c|
        feeding_input(c) do
          allow(Thread).to receive(:handle_interrupt) { |*, &block| block.call } # like Ruby 3.1: no deferral
          ev = described_class.new(c)
          injected = []
          allow(c).to receive(:input_reader_stop).and_wrap_original do |original, *args|
            result = original.call(*args)
            raise Interrupt if injected.push(:stop).size == 1 # after the stop of the thread, before the rest

            result
          end
          allow(ev).to receive(:restore_terminal).and_wrap_original do |original, *args|
            raise Interrupt if injected.push(:restore).size == 3 # at the first restore of the terminal

            original.call(*args)
          end
          fds = open_fds
          ev.post { ev.stop }
          expect { ev.run(no_linesigs: true) }.to raise_error(Interrupt)
          expect(injected).to eq(%i[stop stop restore stop restore])
          expect(ev).not_to be_running
          expect(input_threads).to be_empty
          expect(open_fds).to eq(fds)
          expect(c).to have_received(:isig_enable).once
          ev.post { ev.stop }
          expect(ev.run).to eq(:stop) # the loop stays usable
        end
      end
    end

    it "un Interrupt alla prima riga dell'ensure di run non salta la pulizia: run lo solleva alla fine" do
      source = File.readlines(described_class.instance_method(:run).source_location.first)
      start = described_class.instance_method(:run).source_location.last
      ensure_line = (start..source.size).find { |n| source[n - 1].match?(/\A {8}ensure$/) }
      NcHelpers.open_context do |c|
        feeding_input(c) do
          ev = described_class.new(c)
          fds = open_fds
          ev.post { ev.stop }
          hits = []
          # like a signal delivered right after the entry into the ensure, before any other instruction
          trace = TracePoint.new(:line) do |tp|
            raise Interrupt if tp.lineno > ensure_line && hits.push(tp.lineno).size == 1
          end
          expect do
            trace.enable(target: described_class.instance_method(:run)) { ev.run(no_linesigs: true) }
          end.to raise_error(Interrupt)
          expect(hits.size).to be > 1 # the cleanup started again after the Interrupt
          expect(ev).not_to be_running
          expect(input_threads).to be_empty
          expect(open_fds).to eq(fds)
          expect(c).to have_received(:isig_enable).once
        end
      end
    end

    it "un Interrupt durante la pulizia arriva anche quando run gira dentro il rescue di un altro errore" do
      NcHelpers.open_context do |c|
        feeding_input(c) do
          ev = described_class.new(c)
          calls = 0
          allow(c).to receive(:input_reader_stop).and_wrap_original do |original, *args|
            result = original.call(*args)
            raise Interrupt if (calls += 1) == 1 # like a second Ctrl+C during the cleanup

            result
          end
          ev.post { ev.stop }
          begin
            raise ArgumentError, "errore gestito"
          rescue ArgumentError
            # $! is the handled error, not the exception with which run exits
            expect { ev.run }.to raise_error(Interrupt)
          end
          expect(calls).to eq(2) # the cleanup started again
          expect(ev).not_to be_running
          expect(input_threads).to be_empty
        end
      end
    end

    it "c e z senza Ctrl passano dal filtro del thread di input solo mentre il tasto è tenuto" do
      NcHelpers.open_context do |c|
        feeding_input(c) do |type, ints|
          ev = new_loop(c)
          filtered = []
          allow(ev).to receive(:line_signal).and_wrap_original do |original, input|
            filtered << input.id
            original.call(input)
          end
          keys = []
          ev.on_input { |input| keys << input.id }
          ev.on_key("y") { ev.stop }
          ev.post { type.call(*Array.new(500) { |i| [i.even? ? "c" : "z", 1, 0, false] }, ["y", 1, 0, false]) }
          expect(run_loop(ev)).to eq(:stop)
          expect(filtered).to be_empty # building an Input for each c or z would slow down the thread
          expect(keys.size).to eq(500)
          # with Ctrl+C held the c without Ctrl (Ctrl released first) goes through the filter, the z does not
          ev.post { type.call(["C", 1, ctrl, true], ["z", 1, 0, false], ["c", 3, 0, false], ["y", 1, 0, false]) }
          expect(run_loop(ev)).to eq(:stop)
          expect(filtered).to eq(["C".ord, "c".ord])
          expect(ints.size).to eq(1)
        end
      end
    end

    it "un Interrupt mentre close aspetta il thread di input arriva dopo lo stop di notcurses" do
      NcHelpers.open_context do |c|
        feeding_input(c) do |type|
          ev = described_class.new(c)
          allow(ev).to receive(:line_signal).and_wrap_original do |original, input|
            sleep 0.4 # the input thread stays in the filter while close stops it
            original.call(input)
          end
          main = Thread.current
          ev.post do
            type.call(["x", 1, 0, false], ["C", 1, ctrl, true])
            sleep 0.05 # the thread enters the filter
            Thread.new { (sleep 0.15) && main.raise(Interrupt) }
            c.close
          end
          expect(ev.run).to eq(:interrupt) # the Interrupt comes out of close, then of run
          expect(c).to be_closed
          expect(input_threads).to be_empty
        end
      end
    end

    it "Key::EOF arriva a tutti: a un get in un handler e a un run annidato, poi al ciclo che li ha chiamati" do
      NcHelpers.open_context do |c|
        feeding_input(c) do |type|
          outer = new_loop(c)
          got = nil
          outer.post do
            type.call([Notcurses::Key::EOF, 0, 0, false])
            got = c.get(timeout: 2)&.id # the handler reads EOF before the loop
          end
          expect(run_loop(outer)).to eq(:eof)
          expect(got).to eq(Notcurses::Key::EOF)
          expect(c.get(timeout: 0).id).to eq(Notcurses::Key::EOF) # like notcurses: EOF at every read
        end
      end
      NcHelpers.open_context do |c|
        feeding_input(c) do |type|
          outer = new_loop(c)
          inner_reason = nil
          outer.post do
            type.call([Notcurses::Key::EOF, 0, 0, false])
            inner_reason = described_class.new(c).run # the nested run reads EOF before the loop
          end
          expect(run_loop(outer)).to eq(:eof)
          expect(inner_reason).to eq(:eof)
        end
      end
    end

    it "ripetizione e rilascio del tasto tenuto si scartano anche dopo aver lasciato Ctrl; una c nuova arriva" do
      NcHelpers.open_context do |c|
        feeding_input(c) do |type, ints|
          ev = new_loop(c)
          keys = []
          ev.on_key("c") { |input| keys << [:c, input.evtype] }
          ev.on_input { |input| keys << [input.id, input.evtype] }
          ev.on_key("y") { ev.stop }
          held_ctrl_c = lambda do
            ev.post { type.call(["C", 1, ctrl, true], ["y", 1, 0, false]) }
            expect(run_loop(ev)).to eq(:stop)
            expect(c.held_signal_keys).to eq({"C".ord => true})
            keys.clear
          end
          held_ctrl_c.call
          # Ctrl released before C: repeat and release arrive without Ctrl, with a lowercase id
          ev.post { type.call(["c", 2, 0, false], ["c", 3, 0, false], ["y", 1, 0, false]) }
          expect(ev.run(no_linesigs: true)).to eq(:stop)
          expect(keys).to eq([])
          expect(c.held_signal_keys).to be_empty
          held_ctrl_c.call
          # a new press of c, without Ctrl, arrives and clears the record of the held key: its release arrives too
          ev.post { type.call(["c", 1, 0, false], ["c", 2, 0, false], ["c", 3, 0, false], ["y", 1, 0, false]) }
          expect(ev.run).to eq(:stop)
          expect(keys).to eq([[:c, :press], [:c, :repeat], ["c".ord, :release]])
          expect(c.held_signal_keys).to be_empty
          expect(ints.size).to eq(2)
        end
      end
    end

    it "un blocco che chiude il contesto durante run ferma prima il thread di input" do
      NcHelpers.open_context do |c|
        feeding_input(c) do # no EOF: the block certainly runs with the thread alive
          ev = described_class.new(c)
          threads = nil
          ev.post do
            running = input_threads.size
            c.close
            threads = [running, input_threads.size]
          end
          expect(ev.run).to eq(:stop)
          expect(threads).to eq([1, 0])
          expect(c).to be_closed
        end
      end
    end
  end
end
