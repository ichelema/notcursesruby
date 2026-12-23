# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/in.c
# frozen_string_literal: true

require "io/console"
require "io/nonblock"
begin
  require "pty"
rescue LoadError
  nil # senza pty l'init legge il terminale direttamente (InitRelay.start)
end

module Notcurses
  # Passaggio fra il terminale e notcurses durante l'init (ICH-820).
  #
  # Il thread di input di notcurses tratta come tasti una sequenza di escape
  # incompleta che occupa tutto il buffer letto (+process_melange+,
  # in.c:2413), e non azzera lo stato dell'automa (+amata.used+). Una risposta
  # del terminale spezzata fra due letture dava tasti mai premuti, oppure
  # faceva fallire l'assert di in.c:2229; con la risposta a DA1 spezzata
  # l'init non tornava mai (+inputlayer_get_responses+, in.c:2921-2925). Le
  # risposte sono circa 7 KB, e il kernel divide una scrittura lunga ogni 2048
  # byte: basta un terminale sotto carico.
  #
  # Durante l'init il fd 0 è lo slave di un pty interno. Un thread Ruby legge
  # il terminale e scrive nel pty solo sequenze intere, senza cambiare i byte né
  # il loro ordine; alla fine il fd 0 torna il terminale ({#finish}).
  #
  # Dopo lo scambio il thread di notcurses può essere ancora fermo nel +ppoll+
  # cominciato prima (in.c:2562): il kernel lo sveglia solo per il pty, e al
  # risveglio guarda il file che adesso è il fd 0. Lo stesso thread Ruby aspetta
  # quindi i primi dati del terminale e sveglia notcurses con un byte nel pty,
  # che non legge nessuno ({#wake}).
  #
  # Il thread rimanda le interruzioni per tutta la sua vita: un Thread#kill
  # lascerebbe fermo l'init, o l'input dopo l'init. Lo ferma {#stop}, che gira
  # in {Context#close}, in {Direct#close}, nel rollback dell'init e nell'hook
  # +at_exit+. Un contesto aperto o adottato dopo quell'hook (per esempio nei
  # test di +minitest/autorun+) non lo chiude nessuno: {#wake} guarda se il
  # thread principale è ancora vivo, altrimenti all'uscita Ruby aspetterebbe
  # il thread per sempre.
  #
  # Senza Mutex: {#stop} e {#close} si possono chiamare da un gestore +trap+.
  #
  # @api private
  class InitRelay
    # Secondi di attesa per il resto di un Esc da solo, o di un introduttore di
    # 2 byte: possono essere un tasto (Esc, Alt+[). Una sequenza incompleta più
    # lunga è di sicuro una risposta, e aspetta il suo resto. Una risposta
    # tagliata lì, con il resto più tardi, passa quindi in due pezzi: limite
    # scritto nello YARD di {Context#initialize}.
    HOLD = 0.05
    # Byte di una scrittura nel pty: oltre 2048 il kernel la divide.
    BLOCK = 1024
    # Byte che possono restare nel pty senza che notcurses li abbia letti. Il
    # buffer di lettura ne tiene 4096: un blocco che non ci sta si divide.
    ROOM = 3072
    # Secondi di attesa massima perché notcurses legga quello che c'è nel pty:
    # quando supera ROOM, e prima dello scambio alla fine dell'init. Lo scambio
    # con dei byte ancora nel pty li perde, e la +read+ che li cercava può
    # valere per notcurses come la fine dell'input (in.c:2180-2191): la seconda
    # attesa è lunga, e finisce appena il pty è vuoto.
    DRAIN = 0.05
    LAST_DRAIN = 5
    # Secondi fra due sveglie, se notcurses non è ancora uscito dal ppoll.
    RETRY = 0.01
    # Secondi fra due controlli dell'uscita del processo, dopo l'init.
    EXIT_CHECK = 0.5
    ESC = 0x1b
    private_constant :HOLD, :BLOCK, :ROOM, :DRAIN, :LAST_DRAIN, :RETRY, :EXIT_CHECK, :ESC

    class << self
      # Mette il passaggio al posto del fd. Senza un terminale, fuori da
      # Linux e MRI, o se qualcosa fallisce (per esempio nessun fd libero, o
      # nessun devpts) non cambia niente.
      # @param fd [Integer] il fd da cui notcurses legge
      # @return [InitRelay, nil]
      def start(fd: 0)
        io = IO.for_fd(fd, autoclose: false)
        new(io) if supported? && io.tty?
      rescue
        nil # PTY.open solleva RuntimeError, non SystemCallError
      end

      # Chiama il blocco, cioè la funzione C dell'init, e poi {#finish}.
      # @param relay [InitRelay, nil]
      # @return [::FFI::Pointer] il valore del blocco
      def around(relay)
        ptr = yield
      ensure
        relay&.finish(!ptr.nil? && !ptr.null?)
      end

      # Byte della prima sequenza intera di buf: una sequenza di escape, o il
      # testo fino all'Esc successivo.
      # @param buf [String] byte (ASCII-8BIT)
      # @return [Integer, nil] nil se buf è vuoto o la sequenza è incompleta
      def unit_size(buf)
        return if buf.empty?
        return [buf.index("\e") || buf.bytesize, BLOCK].min unless buf.getbyte(0) == ESC

        case buf.getbyte(1)
        when nil then nil
        when ESC then 1 # un Esc premuto, poi un'altra sequenza
        when 0x5b # CSI: fino al byte finale
          last = buf.index(/[\x40-\x7e\e]/n, 2)
          last && ((buf.getbyte(last) == ESC) ? last : last + 1)
        when 0x5d, 0x50, 0x5f, 0x5e, 0x58 then string_size(buf) # OSC, DCS, APC, PM, SOS
        when 0x4f # SS3
          third = buf.getbyte(2)
          third && ((third == ESC) ? 2 : 3)
        else 2 # Alt+tasto
        end
      end

      private

      # Una stringa finisce con BEL o con Esc \. Un Esc seguito da altro la
      # interrompe, come in notcurses, e comincia la sequenza dopo.
      def string_size(buf)
        last = buf.index(/[\a\e]/n, 2)
        return unless last
        return last + 1 unless buf.getbyte(last) == ESC

        after = buf.getbyte(last + 1)
        after && ((after == 0x5c) ? last + 2 : last)
      end

      # Lo scambio del fd si regge sul ppoll di Linux, che al risveglio
      # rilegge il fd per numero.
      def supported?
        RUBY_ENGINE == "ruby" && RUBY_PLATFORM.include?("linux") && !!defined?(::PTY)
      end
    end

    # @param io [IO] il fd da cui notcurses legge, in prestito (autoclose: false)
    def initialize(io)
      @io = io
      @pid = Process.pid
      @pumped = Thread::Queue.new # dal thread: la pompa ha finito
      @swapped = Thread::Queue.new # al thread: true se il fd è tornato il terminale e l'init è riuscito
      @ios = []
      @unread = 0 # byte scritti dall'ultima volta che il pty era vuoto
      redirect_to_pty
    rescue
      @swapped << false
      stop if @stop_w
      @thread&.join
      @ios.each(&:close)
      raise
    end

    # Fine dell'init: rimette il terminale al posto del fd, con O_NONBLOCK
    # come il C lo ha lasciato nel pty. Con l'init riuscito aspetta prima che
    # notcurses abbia letto tutto. Non solleva: il chiamante perderebbe il
    # puntatore dell'init.
    # @param ready [Boolean] true se l'init è riuscito
    # @return [void]
    def finish(ready)
      attempt { settle } if ready
      attempt { @terminal.nonblock = @slave.nonblock? }
      swapped = attempt { redirect(@terminal) }
      attempt { @slave.close }
    ensure
      @swapped << (ready && swapped)
      stop unless ready
    end

    # Chiede al thread di finire, senza aspettarlo. Idempotente. In un figlio
    # di fork non fa niente: il pipe è condiviso con il padre.
    # @return [void]
    def stop
      # un errore: il thread ha finito, e ha chiuso il pipe o solo il suo lato
      attempt { @stop_w.write_nonblock("\0", exception: false) } if @pid == Process.pid
    end

    # Ferma il thread, che chiude tutti i fd, e lo aspetta. Idempotente. In un
    # figlio di fork chiude solo le copie dei fd.
    # @return [void]
    def close
      return @ios.each(&:close) unless @pid == Process.pid

      stop
      @thread.join
    end

    private

    def redirect_to_pty
      @cloexec = @io.close_on_exec?
      @ios.push(@terminal = @io.dup)
      @ios.push(*(@master, @slave = PTY.open))
      @slave.raw!
      @slave.nonblock = @terminal.nonblock? # il C salva il flag del fd, e lo rimette allo stop (in.c:1973, 2663)
      @ios.push(*(@stop_r, @stop_w = IO.pipe))
      # le interruzioni restano rimandate anche nel thread, che nasce con questa maschera
      # rubocop:disable ThreadSafety/NewThread -- è lo scopo della classe
      @thread = Thread.handle_interrupt(Object => :never) { Thread.new { run } }
      # rubocop:enable ThreadSafety/NewThread
      @thread.name = "notcurses-relay"
      redirect(@slave)
    end

    # dup2 di target sul fd, che tiene il suo close_on_exec.
    # @return [true]
    def redirect(target)
      Util.dup2!(target.fileno, @io.fileno)
      @io.close_on_exec = @cloexec
      true
    end

    # Un errore di un passo non ferma i passi dopo: il valore è nil.
    def attempt
      yield
    rescue SystemCallError, IOError
      nil
    end

    # Ferma la pompa e aspetta che notcurses abbia letto tutto.
    def settle
      stop
      @pumped.pop
      wait_drained(LAST_DRAIN)
    end

    # Corpo del thread. La pompa finisce anche da sola, se il terminale si chiude.
    def run
      attempt { pump }
      @pumped << true
      attempt { wake } if @swapped.pop
    ensure
      @ios.each(&:close)
    end

    # Passa le sequenze dal terminale al pty fino a {#stop}. Allo stop concede
    # {HOLD} secondi al resto di una sequenza, poi passa quello che ha.
    def pump
      pending = "".b
      stop_at = nil
      until stop_at && pending.empty?
        # quando passare una sequenza incompleta senza aspettare il resto
        limit = stop_at || (Util.monotonic + HOLD if pending.bytesize.between?(1, 2))
        ready, = IO.select([@terminal, @stop_r], nil, nil, limit && [limit - Util.monotonic, 0].max)
        next write(pending) if ready.nil?

        if ready.include?(@terminal)
          pending << @terminal.readpartial(65_536)
          forward(pending)
        end
        if ready.include?(@stop_r)
          @stop_r.readpartial(1)
          stop_at ||= Util.monotonic + HOLD
        end
      end
    end

    # Scrive le sequenze intere all'inizio di pending, a blocchi, e le toglie.
    def forward(pending)
      block = "".b
      while (size = InitRelay.unit_size(pending))
        write(block) if block.bytesize + size > BLOCK
        block << pending.slice!(0, size)
      end
      write(block)
    end

    # Scrive data nel pty e la svuota. Le attese sono poche, e la scrittura
    # tiene il GVL: con altri thread che calcolano ogni rilascio costa fino a
    # 100 ms per thread. Dopo un init fallito il pty è chiuso, e i dati si
    # perdono: la pompa finisce comunque la sequenza cominciata, perché la sua
    # seconda metà non arrivi come tasti al contesto successivo.
    def write(data)
      return if data.empty?

      attempt do
        if (@unread += data.bytesize) > ROOM
          wait_drained(DRAIN)
          @unread = data.bytesize
        end
        written = @master.write_nonblock(data, exception: false)
        written = 0 if written == :wait_writable
        @master.write(data.byteslice(written..)) if written < data.bytesize
      end
      data.clear
    end

    # Aspetta che il pty sia vuoto. IO.select e non FIONREAD, che non conta i
    # byte ancora in viaggio nel kernel.
    def wait_drained(seconds)
      limit = Util.monotonic + seconds
      sleep 0.00005 while IO.select([@slave], nil, nil, 0) && Util.monotonic < limit
    end

    # Sveglia il ppoll di notcurses rimasto sul pty quando il terminale ha dei
    # dati, finché notcurses non ne esce. Una volta può non bastare: un altro
    # processo (per esempio un editor lanciato dall'applicazione) può leggere i
    # dati per primo, e notcurses torna ad aspettare sul pty. Solo con dei
    # dati: una lettura a vuoto vale per notcurses come la fine dell'input
    # (in.c:2180-2191). Chiuso lo slave, il pty resta aperto solo per quel
    # ppoll: quando finisce, il master diventa leggibile (hangup). Il thread
    # principale non è più vivo quando Ruby, finiti gli hook +at_exit+, aspetta
    # gli altri thread.
    def wake
      ends = [@master, @stop_r]
      while Thread.main.alive?
        ready, = IO.select([@terminal, *ends], nil, nil, EXIT_CHECK)
        next unless ready
        break if ready.intersect?(ends)

        @master.write("\0")
        break if IO.select(ends, nil, nil, RETRY)
      end
    end
  end
  private_constant :InitRelay
end
