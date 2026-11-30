# Generated from notcurses 3.0.17
# Source: notcurses/src/lib/fbuf.h
# frozen_string_literal: true

require "pty"
require "io/console"
# IO#wait_readable è nel core da Ruby 3.2: su 4.0 require "io/wait" stampa un avviso (come context.rb)
require "io/wait" unless IO.method_defined?(:wait_readable)

# Terminale finto lento per spec/integration/gvl_spec.rb, su un pty 60x200,
# dal prototipo benchmark/gvl/term.rb (studio ICH-602). Legge al più rate
# byte al secondo (un secchiello di token, una quota ogni millisecondo): il
# buffer del pty si riempie e la write del frame (blocking_write, fbuf.h)
# aspetta il lettore. Risponde a DA1 e alla posizione del cursore, anche se la
# domanda arriva spezzata fra due letture, e tiene tutti i byte letti.
#
# Sta nel processo di rspec, mai in quello dell'applicazione: un terminale
# nello stesso processo si fermerebbe con il GVL e non misurerebbe niente.
class SlowTerminal
  QUERIES = /\e\[6n|\e\[c/
  ANSWERS = {"\e[6n" => "\e[5;7R", "\e[c" => "\e[?62;22c"}.freeze
  TAIL = 3        # byte da tenere per una domanda spezzata: la più lunga ha 4 byte
  TICK_S = 0.001  # una quota di lettura ogni millisecondo
  BURST_S = 0.002 # il secchiello tiene al più 2 ms di quote
  QUIET_S = 0.05  # pty vuoto: nessun dato per 50 ms dopo una lettura a vuoto

  # @return [String] percorso dello slave, da aprire nel processo figlio
  attr_reader :path

  # @param rate [Integer] byte al secondo
  def initialize(rate)
    @master, @slave = PTY.open
    @slave.winsize = [60, 200]
    @path = @slave.path
    @lock = Mutex.new
    @rate = rate
    @log = "".b
    @last_data = @last_empty = now
    @tail = "".b
    @thread = Thread.new { pump } # rubocop:disable ThreadSafety/NewThread -- lettore del pty
  end

  # Legge senza limite finché il pty resta vuoto per {QUIET_S}, al più
  # timeout secondi: dopo l'uscita del figlio il lettore prende il resto.
  #
  # @return [String] i byte letti dall'inizio
  def drain(timeout: 5)
    @lock.synchronize { @rate = nil }
    start = now
    loop do
      t = now
      done = @lock.synchronize { @last_empty > @last_data && t - [@last_data, start].max >= QUIET_S }
      break if done || t - start > timeout

      sleep TICK_S
    end
    @lock.synchronize { @log.dup }
  end

  def close
    @slave.close unless @slave.closed?
    @master.close unless @master.closed?
    @thread.kill unless @thread.join(1)
  end

  private

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def pump
    tokens = 0.0
    t_prev = now
    loop do
      rate = @lock.synchronize { @rate }
      t = now
      if rate.nil?
        @master.wait_readable(TICK_S)
        take(65_536)
      else
        tokens = (tokens + (rate * (t - t_prev))).clamp(0.0, [rate * BURST_S, 1.0].max)
        tokens -= take(tokens.floor) if tokens >= 1
        sleep TICK_S
      end
      t_prev = t
    end
  rescue IOError, Errno::EIO
    nil
  end

  # Legge al più n byte senza aspettare e restituisce quanti ne ha letti.
  def take(n)
    data = @master.read_nonblock(n, exception: false)
    raise IOError, "EOF sul master" if data.nil?

    t = now
    if data == :wait_readable
      @lock.synchronize { @last_empty = t }
      return 0
    end
    answer(data)
    @lock.synchronize do
      @log << data
      @last_data = t
    end
    data.bytesize
  end

  def answer(data)
    buf = @tail + data
    last = 0
    buf.scan(QUERIES) do |q|
      @master.write(ANSWERS.fetch(q))
      last = Regexp.last_match.end(0)
    end
    rest = buf.byteslice(last..)
    # una domanda intera nella coda avrebbe già avuto risposta
    @tail = rest.byteslice([rest.bytesize - TAIL, 0].max..)
  end
end
