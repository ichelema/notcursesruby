# Generated from notcurses 3.0.17
# Source: notcurses/src/lib/fbuf.h
# frozen_string_literal: true

# Parti comuni di benchmark/gvl/run.rb e benchmark/gvl/facts.rb (studio
# ICH-602): il terminale finto a velocità fissa, il processo figlio con i
# suoi canali e le funzioni di misura. Si carica con require_relative.
#
# Il terminale finto sta nel processo di run.rb o facts.rb, mai in quello
# dell'applicazione: un terminale nello stesso processo si fermerebbe con il
# GVL e non misurerebbe niente.

require "json"
require "pty"
require "io/console"
# IO#wait_readable è nel core da Ruby 3.2: su 4.0 require "io/wait" stampa un avviso (come context.rb)
require "io/wait" unless IO.method_defined?(:wait_readable)
require "rbconfig"

GVL_ROOT = File.expand_path("../..", __dir__)

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

def percentile(values, pct)
  sorted = values.sort
  sorted[((sorted.size * pct).ceil - 1).clamp(0, sorted.size - 1)]
end

def median(values) = percentile(values, 0.5)

def fmt(value, digits = 1) = format("%.#{digits}f", value).tr(".", ",")

# Terminale finto a velocità fissa, su un pty 60x200: risponde a DA1 e alla
# posizione del cursore, anche se la domanda arriva spezzata fra due letture.
# Con rate 0 legge senza limite; altrimenti al più rate byte al secondo (un
# secchiello di token, una quota ogni millisecondo), così il buffer del pty
# si riempie e le write dell'applicazione aspettano. In pausa non legge
# niente (e non risponde alle domande).
class Terminal
  QUERIES = /\e\[6n|\e\[c/
  ANSWERS = {"\e[6n" => "\e[5;7R", "\e[c" => "\e[?62;22c"}.freeze
  TAIL = 3        # byte da tenere per una domanda spezzata: la più lunga ha 4 byte
  TICK_S = 0.001  # una quota di lettura ogni millisecondo
  BURST_S = 0.002 # il secchiello tiene al più 2 ms di quote
  QUIET_S = 0.01  # pty vuoto: nessun dato per 10 ms dopo una lettura a vuoto

  attr_reader :path

  def initialize
    @master, @slave = PTY.open
    @slave.winsize = [60, 200]
    @path = @slave.path
    @lock = Mutex.new
    @rate = 0
    @paused = false
    @bytes = 0
    @last_data = @last_empty = now
    @tail = "".b
    @thread = Thread.new { pump } # rubocop:disable ThreadSafety/NewThread -- lettore del pty
  end

  def rate=(value)
    @lock.synchronize { @rate = value }
  end

  # Smette di leggere: il buffer del pty si riempie e la write aspetta.
  def pause!
    @lock.synchronize { @paused = true }
  end

  # Torna a leggere alla velocità di prima.
  def resume!
    @lock.synchronize { @paused = false }
  end

  # Scrive text sul master, come tasti battuti sul terminale.
  def type(text)
    @master.write(text)
  end

  # Byte letti finora dal master.
  def bytes = @lock.synchronize { @bytes }

  # Aspetta il pty vuoto: una lettura a vuoto dopo l'ultimo dato e QUIET_S
  # senza dati, almeno QUIET_S dopo la chiamata. false alla scadenza.
  def drain(timeout)
    start = now
    loop do
      t = now
      done = @lock.synchronize { @last_empty > @last_data && t - [@last_data, start].max >= QUIET_S }
      return true if done
      return false if t - start > timeout

      sleep TICK_S
    end
  end

  def close
    @slave.close unless @slave.closed?
    @master.close unless @master.closed?
    @thread.kill unless @thread.join(1)
  end

  private

  def pump
    tokens = 0.0
    t_prev = now
    loop do
      rate, paused = @lock.synchronize { [@rate, @paused] }
      t = now
      if paused
        sleep TICK_S
      elsif rate.zero?
        @master.wait_readable(0.05)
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
      @bytes += data.bytesize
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

# Processo figlio dell'applicazione (app è il percorso dello script), con lo
# stdout sullo stderr di questo processo: righe dal figlio su fd 3, comandi
# al figlio su fd 4.
class Child
  def initialize(app, args, env, timeout)
    @timeout = timeout
    @res_r, res_w = IO.pipe
    ctl_r, @ctl_w = IO.pipe
    @pid = Process.spawn(env, RbConfig.ruby, "-I", File.join(GVL_ROOT, "lib"), app, *args,
      3 => res_w, 4 => ctl_r, :out => :err)
    res_w.close
    ctl_r.close
  end

  # La riga successiva del figlio, intera.
  def line
    raise "il figlio non risponde entro #{fmt(@timeout, 0)} s" unless @res_r.wait_readable(@timeout)

    @res_r.gets || raise("il figlio ha chiuso il canale")
  end

  # La riga successiva del figlio, che deve iniziare con word, senza word.
  def expect(word)
    got = line
    raise "atteso #{word}, arrivato #{got.inspect}" unless got.start_with?(word)

    got.delete_prefix(word).strip
  end

  def tell(text) = @ctl_w.puts(text)

  def go = tell("go")

  # Chiude i canali, aspetta il figlio al più il timeout e poi gli manda
  # SIGKILL. nil se è uscito con 0, altrimenti come è finito.
  def finish
    @ctl_w.close
    @res_r.close
    status = wait(@timeout)
    unless status
      Process.kill(:KILL, @pid)
      Process.wait(@pid)
      return "bloccato: SIGKILL dopo #{fmt(@timeout, 0)} s"
    end
    return nil if status.success?

    status.signaled? ? "morto per SIG#{Signal.signame(status.termsig)}" : "uscito con #{status.exitstatus}"
  end

  private

  def wait(seconds)
    deadline = now + seconds
    while now < deadline
      _, status = Process.wait2(@pid, Process::WNOHANG)
      return status if status

      sleep 0.01
    end
    nil
  end
end
