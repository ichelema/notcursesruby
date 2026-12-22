# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "notcurses"
require "open3"
require_relative "guard_audit"

# Helper delle spec del wrapper: contesti su /dev/null, mai su un TTY. Le spec
# vanno eseguite con stdin su /dev/null (il thread di input di notcurses legge
# fd 0).
#
# Un solo contesto (Context o Direct) per processo: ogni gruppo apre il suo in
# before(:all) e lo chiude in after(:all), oppure usa il blocco di open_context.
module NcHelpers
  # Opzioni di un Context di test: output su /dev/null, terminfo fisso (con TERM
  # assente o "dumb" l'init fallirebbe), niente banner, input scartato.
  CONTEXT_OPTIONS = {
    output: "/dev/null", termtype: "xterm-256color", suppress_banners: true, drain_input: true
  }.freeze

  # Cartella dei descrittori aperti del processo: /proc/self/fd su Linux,
  # /dev/fd su macOS, che non ha /proc.
  FD_DIR = File.directory?("/proc/self/fd") ? "/proc/self/fd" : "/dev/fd"

  # Comando timeout di coreutils per i processi figli: "timeout", altrimenti
  # "gtimeout", il nome con il prefisso g di coreutils di Homebrew (brew
  # install coreutils; la 9.12 installa anche "timeout", che macOS non ha).
  # Senza nessuno dei due resta "timeout", e la spec fallisce con Errno::ENOENT.
  TIMEOUT = %w[timeout gtimeout].find do |cmd|
    ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? { |dir| File.executable?(File.join(dir, cmd)) }
  end || "timeout"

  # Allocatore di debug di glibc: con MALLOC_CHECK_=3 termina il processo alla
  # prima free sbagliata o su un heap corrotto.
  MALLOC_DEBUG = "/usr/lib/libc_malloc_debug.so.0"

  # Immagini di notcurses (submodule notcurses): le leggono le spec con il tag
  # :notcurses_data. In un worktree il submodule non c'è: serve un link.
  DATA_DIR = File.expand_path("../../notcurses/data", __dir__)

  # Intero finto dell'utente (ICH-773): si dichiara Integer con is_a? e
  # kind_of? e scrive in calls ogni metodo che riceve, is_a? compreso. Il
  # wrapper lo rifiuta senza chiamarne nessuno: ruby-ffi chiamerebbe il suo
  # to_int nella conversione degli argomenti, dopo la lettura dei puntatori.
  class FakeInteger
    # @return [Array<Symbol, Array(Symbol, Module)>] metodi ricevuti, in
    #   ordine; is_a? con la classe chiesta
    attr_reader :calls

    def initialize(value = 1)
      @value = value
      @calls = []
    end

    def is_a?(klass) = seen([:is_a?, klass]) { klass == Integer || super }
    alias_method :kind_of?, :is_a?

    def to_int = seen(:to_int) { @value }
    def to_i = seen(:to_i) { @value }
    def coerce(other) = seen(:coerce) { [other, @value] }
    def <=>(other) = seen(:<=>) { @value <=> other }
    def ==(other) = seen(:==) { @value == other }
    def eql?(other) = seen(:eql?) { @value.eql?(other) }
    def hash = seen(:hash) { @value.hash }
    def >=(other) = seen(:>=) { @value >= other }
    def <(other) = seen(:<) { @value < other }
    def *(other) = seen(:*) { @value * other }
    def remainder(other) = seen(:remainder) { @value.remainder(other) }
    def zero? = seen(:zero?) { @value.zero? }
    def chr(encoding) = seen(:chr) { @value.chr(encoding) }

    private

    def seen(name)
      @calls << name
      yield
    end
  end

  # Oggetto ostile dell'utente (ICH-780): deriva da BasicObject, scrive in
  # calls ogni metodo di PROTOCOL che riceve e risponde con answers (per
  # esempio nil?: true o is_a?: true); un metodo senza risposta, o fuori da
  # PROTOCOL, dà NoMethodError. Il blocco gira a ogni chiamata, prima della
  # risposta: per esempio chiude il piano. Il wrapper lo rifiuta senza
  # chiamarne nessun metodo.
  class Hostile < BasicObject
    # Metodi che il wrapper potrebbe chiedere a un argomento: controlli,
    # conversioni, confronti e i metodi di Integer, String e Channels.
    PROTOCOL = %i[nil? is_a? kind_of? instance_of? respond_to? class inspect to_s to_str to_int to_i to_f to_ary
      to_sym coerce hash eql? <=> < <= > >= between? clamp zero? real? + - * & | value encoding bytesize].freeze

    # @return [Array<Symbol>] metodi ricevuti, in ordine
    attr_reader :calls

    def initialize(answers = {}, &on_call)
      @answers = answers
      @on_call = on_call
      @calls = []
    end

    # un metodo per nome, scritto come testo: la regola 8 vieta define_method e method_missing
    module_eval(PROTOCOL.map { |name| "def #{name}(*) = seen(#{name.inspect})\n" }.join)

    private

    def seen(name)
      @calls << name
      @on_call&.call(name)
      # con il destinatario, come per un metodo che manca davvero: Util.float! li distingue così (missing_on?)
      @answers.fetch(name) { ::Kernel.raise ::NoMethodError.new("Hostile non risponde a #{name}", name, receiver: self) }
    end
  end

  # String dell'utente (ICH-780): ogni metodo pubblico di String scrive il suo
  # nome in calls prima di girare. Il wrapper ne usa una copia del core senza
  # chiamarne nessun metodo.
  class RecordingString < String
    # un metodo per nome, scritto come testo: la regola 8 vieta define_method
    module_eval(String.public_instance_methods(false).map do |name|
      "def #{name}(...)\n  @calls << #{name.inspect}\n  super\nend\n"
    end.join)

    # @return [Array<Symbol>] metodi ricevuti, in ordine
    attr_reader :calls

    def initialize(...)
      super
      @calls = []
    end
  end

  module_function

  # @return [String] perché la suite non parte senza {DATA_DIR}, con il comando
  #   che la crea: il link al checkout principale, o il submodule lì
  def missing_data_message
    root = File.expand_path("../..", __dir__)
    common = IO.popen(["git", "-C", root, "rev-parse", "--path-format=absolute", "--git-common-dir"],
      err: File::NULL, &:read).strip
    main = common.delete_suffix("/.git")
    fix = if common.empty? || main == root
      "git submodule update --init --depth 1 notcurses"
    else
      "bin/gate (crea il link), oppure ln -s #{main}/notcurses/data #{DATA_DIR}"
    end
    "manca #{DATA_DIR}: le spec con il tag :notcurses_data leggono le sue immagini. Crea la cartella: #{fix}"
  end

  # Esegue script in un processo Ruby figlio sotto {MALLOC_DEBUG}, con lib/ nel
  # load path e stdin vuoto. Chi lo chiama salta l'esempio se {MALLOC_DEBUG}
  # manca.
  #
  # @return [Array(Integer, String)] stato di uscita e output (stdout e stderr)
  def heap_check(script, timeout: 30)
    env = {"TERM" => "xterm-256color", "LD_PRELOAD" => MALLOC_DEBUG, "MALLOC_CHECK_" => "3"}
    lib = File.expand_path("../../lib", __dir__)
    out, status = Open3.capture2e(env, TIMEOUT, "-k", "5", "-s", "KILL", timeout.to_s, RbConfig.ruby, "-I", lib, "-e",
      script, stdin_data: "")
    [status.exitstatus, out]
  end

  # Esegue script in un processo Ruby figlio, con lib/ nel load path e stdin
  # vuoto, e lo uccide dopo timeout secondi: un crash o un blocco non fermano
  # la suite. Un discendente del figlio (per esempio un nipote di spawn) eredita
  # la pipe dell'output e la tiene aperta finché vive (ICH-593): al timeout
  # muore con il figlio, e dopo l'uscita del figlio l'output si aspetta al
  # massimo grace secondi; poi muore chi tiene ancora la pipe (solo Linux, vedi
  # {pipe_holders}). I discendenti si trovano con ps e non con un process
  # group: con spawn(pgroup: true) Process.setsid fallisce con EPERM negli
  # script che rendono un pty il loro terminale di controllo (ui_pty_spec.rb).
  #
  # @param env [Hash] variabili d'ambiente del figlio
  # @param grace [Numeric] secondi di attesa dell'output dopo l'uscita del figlio
  # @return [Array(String, Process::Status, Boolean)] output, stato, true se il
  #   figlio è scaduto o se un discendente tiene ancora aperto l'output
  def run_child(script, timeout:, env: {}, grace: 5)
    lib = File.expand_path("../../lib", __dir__)
    reader, writer = IO.pipe
    pid = spawn(env, RbConfig.ruby, "-I", lib, "-e", script, in: File::NULL, out: writer, err: writer)
    writer.close
    output = "".b
    collector = Thread.new do # rubocop:disable ThreadSafety/NewThread -- legge l'output del figlio
      loop { output << reader.readpartial(65_536) }
    rescue IOError # anche EOFError
      nil
    end
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    sleep 0.05 until (done = Process.wait2(pid, Process::WNOHANG)) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    timed_out = done.nil?
    if timed_out
      kill_tree(pid)
      done = Process.wait2(pid)
    end
    unless collector.join(grace)
      pipe_holders(reader).each do |holder|
        Process.kill(:KILL, holder)
      rescue Errno::ESRCH
        nil
      end
      collector.join(1) || collector.kill.join
      output << "\n[run_child: dopo #{grace} s un processo discendente tiene aperto l'output]\n"
      timed_out = true
    end
    [output.force_encoding(reader.external_encoding), done.last, timed_out]
  ensure
    reader&.close
  end

  # Pid degli altri processi che tengono aperta la pipe di io. Un discendente
  # rimasto orfano non si trova più dal ppid, ma tiene ancora la pipe. Solo
  # Linux (/proc); su macOS restituisce [] e l'orfano resta vivo.
  def pipe_holders(io)
    pipe = File.readlink("/proc/self/fd/#{io.fileno}")
    holders = Dir.glob("/proc/[0-9]*/fd/*").filter_map do |fd|
      fd.split("/")[2].to_i if File.readlink(fd) == pipe
    rescue SystemCallError # processo uscito o di un altro utente
      nil
    end
    holders.uniq - [Process.pid]
  rescue SystemCallError
    []
  end

  # Uccide con SIGKILL pid e tutti i suoi discendenti, trovati con ps prima del
  # primo kill: dopo la morte del padre un figlio passa a init e non si trova
  # più dal ppid.
  def kill_tree(pid)
    pairs = IO.popen(%w[ps -A -o pid= -o ppid=], &:read).lines.map { |line| line.split.map(&:to_i) }
    children = pairs.group_by(&:last).transform_values { |list| list.map(&:first) }
    tree = [pid]
    tree.each { |p| tree.concat(children.fetch(p, [])) }
    tree.each do |p|
      Process.kill(:KILL, p)
    rescue Errno::ESRCH
      nil
    end
  end

  # Numero dei descrittori aperti del processo, compreso quello con cui Dir
  # legge {FD_DIR}.
  #
  # @return [Integer]
  def open_fd_count
    Dir.children(FD_DIR).size
  end

  # Apre un Context di test. Le opzioni sostituiscono quelle di
  # {CONTEXT_OPTIONS} (per esempio drain_input: false per leggere l'input, che
  # da /dev/null è subito EOF).
  #
  # @return [Notcurses::Context] senza blocco; con un blocco, il valore del
  #   blocco (il contesto viene chiuso alla fine)
  def open_context(**opts, &block)
    Notcurses::Context.open(**CONTEXT_OPTIONS, **opts, &block)
  end

  # --- stati difficili per le spec di «piano invariato» (lezione del lotto 8b) ---

  # Un EGC di circa 6 MB (base e 1,5 milioni di U+1D167): tre non entrano nei
  # 16 MiB dell'egcpool di un piano (egcpool.h:36). Il costo di una scrittura
  # cresce con i caratteri: un segno combinante di 4 byte riempie il pool con
  # la metà dei caratteri di U+0301 (ICH-805).
  #
  # @param base [String] carattere di base, diverso per ogni EGC da confrontare
  # @return [String]
  def big_egc(base = "a") = "#{base}#{"\u{1D167}" * 1_500_000}"

  # Copia non congelata di una Cell, con le stesse ivar: solo allocate la dà, perché dup e clone la congelano.
  #
  # @param cell [Notcurses::Cell]
  # @return [Notcurses::Cell]
  def unfrozen_cell(cell)
    copy = Notcurses::Cell.allocate
    cell.instance_variables.each { |ivar| copy.instance_variable_set(ivar, cell.instance_variable_get(ivar)) }
    copy
  end

  # Riempie l'egcpool di plane con due EGC da 6 MB, in colonna 0 delle righe
  # ys: dopo, un altro EGC da 6 MB non entra, se non sovrascrive uno di questi.
  #
  # @param plane [Notcurses::Plane] piano largo almeno 1 colonna, con le righe ys
  # @param ys [Array<Integer>] righe da usare
  # @return [void]
  def fill_egcpool(plane, ys: [0, 1])
    ys.each_with_index { |y, i| plane.putstr(big_egc((97 + i).chr), y: y, x: 0) }
  end

  # Mette la riga y in uno stato «occupato»: "X" in colonna 0, il glifo largo
  # "漢" nelle colonne 2-3, stili e colori del piano non di default e il cursore
  # in cursor. Una scrittura che fallisce su quella riga deve lasciarla così:
  # una riga vuota con i colori di default nasconde le celle che il C svuota o
  # ricolora prima di fallire (notcurses.c:1914-1953).
  #
  # @param plane [Notcurses::Plane] piano largo almeno 4 colonne
  # @param y [Integer] riga
  # @param cursor [Array(Integer, Integer)] posizione finale del cursore
  # @return [void]
  def occupy_row(plane, y, cursor: [0, 1])
    plane.putstr("X", y: y, x: 0)
    plane.putstr("漢", y: y, x: 2)
    plane.channels = Notcurses::Channels.rgb(255, 0, 0, 0, 0, 0)
    plane.styles = :bold
    plane.move_cursor(*cursor)
  end

  # Come occupy_row, per un piano più stretto di 4 colonne: "X" nella cella
  # (0, 0), stili e colori del piano non di default e il cursore su quella
  # cella, dove una scrittura dalla riga 0 arriva per prima.
  #
  # @param plane [Notcurses::Plane]
  # @return [void]
  def occupy_cell(plane)
    plane.putstr("X", y: 0, x: 0)
    plane.channels = Notcurses::Channels.rgb(255, 0, 0, 0, 0, 0)
    plane.styles = :bold
    plane.move_cursor(0, 0)
  end

  # Fotografia di plane da confrontare prima e dopo una scrittura che deve
  # fallire senza cambiarlo: per ogni cella EGC, stili, colori e larghezza
  # (Plane#at legge anche con l'egcpool pieno), poi cursore, stili e colori del
  # piano. Un EGC lungo diventa inizio, byte e hash, così un fallimento non
  # stampa megabyte. Le celle con l'EGC nell'egcpool si leggono con
  # {pooled_cell}: Plane#at su un EGC da 6 MB costa 150 ms (ICH-805).
  #
  # @param plane [Notcurses::Plane]
  # @return [Array]
  def plane_snapshot(plane)
    rows, cols = plane.dims
    cells = Array.new(rows) do |y|
      Array.new(cols) do |x|
        pooled_cell(plane, y, x) || begin
          cell = plane.at(y: y, x: x)
          [snapshot_egc(cell.egc), cell.styles, cell.channels.value, cell.width]
        end
      end
    end
    [cells, plane.cursor, plane.styles, plane.channels.value]
  end

  # @param egc [String]
  # @return [String] egc, oppure inizio, byte e hash se supera i 32 byte
  def snapshot_egc(egc)
    (egc.bytesize > 32) ? "#{egc[0, 3].inspect}... (#{egc.bytesize} byte, #{egc.hash})" : egc
  end

  # La cella (y, x) di {plane_snapshot} se il suo EGC sta nell'egcpool, letta
  # dal framebuffer con i campi privati. Plane#at copia quell'EGC nel pool
  # (half_at, ncplane_at_yx_cell) e cambia lo stato da cui parte la scrittura
  # provata. La metà destra di un glifo largo dà la cella a sinistra, come
  # Plane#at. nil per ogni altra cella, che legge Plane#at: EGC fino a 4 byte,
  # vuota, metà destra orfana in colonna 0 (ncplane_at_yx richiama se stessa
  # con x -1, il cursore, notcurses.c:247-249), piano con un bitmap, campi
  # privati non leggibili.
  #
  # @return [Array, nil]
  def pooled_cell(plane, y, x)
    ptr = plane.to_ptr
    st = plane.send(:internals, ptr)
    return if st.nil? || !st[:sprite].null?

    size = Notcurses::FFI::NcCell.size
    index = (((y + st[:logrow]) % st[:leny]) * st[:lenx]) + x # logical_to_virtual, internal.h:485-489
    cell = Notcurses::FFI::NcCell.new(st[:fb] + (index * size))
    return pooled_cell(plane, y, x - 1) if x.positive? && Notcurses::FFI.nccell_wide_right_p(cell)
    return unless cell[:gcluster] >> 24 == 1 # cell_extended_p, egcpool.h

    egc = Notcurses::FFI.nccell_extended_gcluster(ptr, cell).force_encoding(Encoding::UTF_8)
    [snapshot_egc(egc), Notcurses::Util.styles_symbols(cell[:stylemask]), cell[:channels], cell[:width]]
  end

  # Script per {heap_check}: apre un contesto, esegue setup (codice Ruby con nc
  # e il piano pl, 1x4) e poi call, e solleva Interrupt al ritorno della prima
  # FFI::NcCell.new creata dentro il metodo target, cioè prima che il metodo
  # la assegni (ICH-745). L'evento è il c_return di initialize: su Ruby 4.0
  # Class#new non dà c_call né c_return. Stampa "interrotto" se l'eccezione
  # arriva a chi chiama, "non interrotto" se la cella non nasce in target.
  # @param target [String] nome del metodo, per esempio "half_at"
  # @return [String]
  def cell_interrupt_script(target, call, setup: "")
    <<~RUBY
      require 'notcurses'
      Process.setrlimit(:CORE, 0)
      Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                              drain_input: true) do |nc|
        pl = nc.stdplane.create_child(rows: 1, cols: 4)
        #{setup}
        fired = false
        trace = TracePoint.new(:c_return) do |tp|
          next if fired || tp.method_id != :initialize || !(Notcurses::FFI::NcCell === tp.self)
          next unless caller_locations.any? { |l| l.label == #{target.inspect} || l.label.end_with?(#{"##{target}".inspect}) }

          fired = true
          raise Interrupt
        end
        begin
          trace.enable { #{call} }
          puts 'non interrotto'
        rescue Interrupt
          puts 'interrotto'
        end
      end
    RUBY
  end

  # Esegue il blocco in un thread nuovo, lo ferma al primo ritorno del metodo
  # method_id (dove Ruby consegna le eccezioni asincrone) e gli manda
  # Thread#raise(error, 'interrotto'), poi lo lascia ripartire.
  #
  # @param method_id [Symbol] metodo, per esempio :ncvisual_from_file
  # @param event [Symbol] :c_return per un metodo C, :return per un metodo Ruby
  # @param error [Class] classe dell'eccezione, per esempio Interrupt
  # @param filter [Proc, nil] riceve il TracePoint di ogni ritorno di
  #   method_id; il thread si ferma al primo per cui restituisce vero
  # @return [Array(Object, Array)] il valore del blocco (il messaggio
  #   dell'eccezione di classe error, se la solleva) e il valore restituito dal
  #   metodo (l'indirizzo, per un ::FFI::Pointer)
  def raise_at_c_return(method_id, event: :c_return, error: RuntimeError, filter: nil)
    returned = []
    paused = Queue.new
    resume = Queue.new
    trace = TracePoint.new(event) do |tp|
      next unless tp.method_id == method_id && Thread.current[:raise_at_c_return] && returned.empty?
      next if filter && !filter.call(tp)

      value = tp.return_value
      returned << (value.is_a?(::FFI::Pointer) ? value.address : value)
      paused << true
      resume.pop
    end
    trace.enable
    # rubocop:disable ThreadSafety/NewThread -- il thread da interrompere
    thread = Thread.new do
      Thread.current[:raise_at_c_return] = true
      yield
    rescue error => e
      e.message
    ensure
      paused << false # il blocco è finito senza passare dal metodo: niente attesa infinita
    end
    # rubocop:enable ThreadSafety/NewThread
    if paused.pop
      thread.raise(error, "interrotto")
      resume << true
    end
    [thread.value, returned]
  ensure
    trace&.disable
  end

  # Esegue il blocco mentre un altro thread è dentro un'operazione del wrapper
  # (Notcurses::Guard.run): la porta della scrittura senza GVL resta chiusa
  # (ICH-609).
  #
  # @return [Object] il valore del blocco
  def with_other_thread_inside
    entered = Queue.new
    release = Queue.new
    thread = Thread.new do # rubocop:disable ThreadSafety/NewThread -- l'altro thread dentro il wrapper
      Notcurses::Guard.run do
        entered << true
        release.pop
      end
    end
    entered.pop
    yield
  ensure
    release << true
    thread&.join(5)
  end
end

# Senza notcurses/data le spec con :notcurses_data falliscono una per una, dopo
# minuti di suite (lotto 18: 11 fallimenti in un worktree senza il link): la
# suite si ferma subito, con il comando che crea la cartella. Una run senza
# quelle spec parte lo stesso.
RSpec.configure do |config|
  config.before(:suite) do
    needed = RSpec.world.example_groups.flat_map(&:descendants).any? do |group|
      group.filtered_examples.any? { |example| example.metadata[:notcurses_data] }
    end
    raise NcHelpers.missing_data_message if needed && !File.directory?(NcHelpers::DATA_DIR)
  end
end

# Gruppo con un Context condiviso: @nc in before(:all), chiuso in after(:all).
# Gli esempi non devono chiudere il contesto né lasciare piani aperti che
# servano ad altri esempi.
RSpec.shared_context "con un contesto notcurses" do
  before(:all) { @nc = NcHelpers.open_context }
  after(:all) { @nc&.close }

  let(:nc) { @nc }
end
