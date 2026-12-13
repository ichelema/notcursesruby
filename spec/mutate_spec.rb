# Generated from notcurses 3.0.17
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "fileutils"
require "open3"
require "pty"
require "tmpdir"

# bin/mutate su un progetto di prova: la mutazione di una guardia deve far
# fallire una spec, anche quando la spec gira in un processo figlio (ICH-694).
RSpec.describe "bin/mutate" do
  root = File.expand_path("..", __dir__)
  source = File.join(root, "bin/mutate")

  def write(path, text)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  def fixture(dir, source)
    FileUtils.mkdir_p(File.join(dir, "bin"))
    FileUtils.cp(source, File.join(dir, "bin/mutate"))
    FileUtils.chmod("+x", File.join(dir, "bin/mutate"))
    # la suite intera di un mutante gira con bin/pspec della copia
    FileUtils.cp(File.join(File.dirname(source), "pspec"), File.join(dir, "bin/pspec"))
    write(File.join(dir, "lib/fixture/guard.rb"), <<~RUBY)
      module Fixture
        module Guard
          def self.sign(n)
            n.negative? ? :neg : :pos
          end

          def self.unused(n)
            n.abs
          end
        end
      end
    RUBY
    write(File.join(dir, "lib/fixture/dup.rb"), <<~RUBY)
      module Fixture
        def self.dup_a(n)
          n.abs
        end

        def self.dup_b(n)
          n.abs
        end
      end
    RUBY
    write(File.join(dir, "lib/fixture/unused.rb"), <<~RUBY)
      module Fixture
        def self.never_required(n)
          n.abs
        end
      end
    RUBY
    write(File.join(dir, "lib/fixture/other.rb"), <<~RUBY)
      module Fixture
        def self.twice(n)
          n * 2
        end
      end
    RUBY
    write(File.join(dir, "spec/fixture_spec.rb"), <<~RUBY)
      require_relative "../lib/fixture/guard"
      require_relative "../lib/fixture/other"

      RSpec.describe "Fixture::Guard" do
        it "segna i negativi" do
          expect(Fixture::Guard.sign(-1)).to eq(:neg)
          expect(Fixture::Guard.sign(1)).to eq(:pos)
        end
      end
    RUBY
    write(File.join(dir, "spec/child_spec.rb"), <<~RUBY)
      require "rbconfig"

      RSpec.describe "processo figlio" do
        it "carica il codice dal proprio albero, non da un altro" do
          lib = File.expand_path("../lib", __dir__)
          out = IO.popen([RbConfig.ruby, "-I", lib, "-e", 'require "fixture/guard"; print Fixture::Guard.sign(-1)'],
            &:read)
          expect(out).to eq("neg")
        end
      end
    RUBY
  end

  # Un pgrep finto: lo script non vede le suite vere della macchina (per
  # esempio l'altra suite del gate, che gira in parallelo a questa).
  def fake_pgrep(dir, output)
    File.write(File.join(dir, "fakebin/pgrep"), "#!/bin/sh\n#{output.empty? ? "exit 1" : "echo '#{output}'"}\n")
    FileUtils.chmod("+x", File.join(dir, "fakebin/pgrep"))
  end

  def mutate_env
    {"BUNDLE_GEMFILE" => @gemfile, "PATH" => "#{File.join(@dir, "fakebin")}:#{ENV.fetch("PATH")}"}
  end

  def run_mutate(dir, mutants)
    list = File.join(dir, "mutants.yml")
    File.write(list, mutants)
    Open3.capture3(mutate_env, File.join(dir, "bin/mutate"), list, chdir: dir)
  end

  def git_status(dir)
    Open3.capture2("git", "-C", dir, "status", "--short").first
  end

  # Il progetto di prova è un repository con un commit: git status vuoto vuol
  # dire che lo script non ha toccato il checkout. La lista, la cartella
  # temporanea e il pgrep finto sono ignorati.
  around do |example|
    Dir.mktmpdir("mutate_spec.") do |dir|
      fixture(dir, source)
      File.write(File.join(dir, ".gitignore"), "mutants.yml\ntmp/\ntmp.err\nfakebin/\n")
      git = ["git", "-C", dir, "-c", "user.name=spec", "-c", "user.email=spec@example.invalid",
        "-c", "commit.gpgsign=false"]
      system(*git, "init", "-q", exception: true)
      system(*git, "add", "-A", exception: true)
      system(*git, "commit", "-q", "-m", "fixture", exception: true)
      @dir = dir
      # la CI di Ruby 3.1 usa un Gemfile senza lock, con BUNDLE_GEMFILE
      @gemfile = ENV.fetch("BUNDLE_GEMFILE", File.join(Dir.pwd, "Gemfile"))
      FileUtils.mkdir_p(File.join(dir, "fakebin"))
      fake_pgrep(dir, "")
      example.run
    end
  end

  it "ferma il mutante di una guardia, con il codice della copia" do
    out, err, status = run_mutate(@dir, <<~YAML)
      - id: guardia
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.positive? ? :neg : :pos"
        specs: [spec/fixture_spec.rb]
    YAML
    expect(status.exitstatus).to eq(0)
    expect(out).to include("guardia: KILLED")
    expect(err).to be_empty
    expect(git_status(@dir)).to be_empty
  end

  it "ferma il mutante solo tramite una spec con un processo figlio" do
    out, _, status = run_mutate(@dir, <<~YAML)
      - id: figlio
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.positive? ? :neg : :pos"
        specs: [spec/child_spec.rb]
    YAML
    expect(status.exitstatus).to eq(0)
    expect(out).to include("figlio: KILLED")
  end

  it "riprova sulla suite intera un mutante che le spec mirate non fermano" do
    out, _, status = run_mutate(@dir, <<~YAML)
      - id: vivo
        file: lib/fixture/guard.rb
        from: "n.abs"
        to: "n.abs + 1"
        specs: [spec/fixture_spec.rb]
    YAML
    expect(status.exitstatus).to eq(1)
    expect(out).to include("vivo: SURVIVED")
  end

  it "ferma sulla suite intera un mutante che solo un'altra spec copre" do
    write(File.join(@dir, "spec/unused_spec.rb"), <<~RUBY)
      require_relative "../lib/fixture/guard"

      RSpec.describe "Fixture::Guard.unused" do
        it "dà il valore assoluto" do
          expect(Fixture::Guard.unused(-2)).to eq(2)
        end
      end
    RUBY
    out, _, status = run_mutate(@dir, <<~YAML)
      - id: altrove
        file: lib/fixture/guard.rb
        from: "n.abs"
        to: "n.abs + 1"
        specs: [spec/fixture_spec.rb]
    YAML
    expect(out).to include("altrove: KILLED (suite intera)")
    expect(status.exitstatus).to eq(0)
  end

  it "prova ogni mutante sul codice originale, senza i mutanti precedenti di altri file" do
    out, _, status = run_mutate(@dir, <<~YAML)
      - id: primo
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.positive? ? :neg : :pos"
        specs: [spec/fixture_spec.rb]
      - id: secondo
        file: lib/fixture/other.rb
        from: "n * 2"
        to: "n * 2 + 0"
        specs: [spec/fixture_spec.rb]
    YAML
    expect(status.exitstatus).to eq(1)
    expect(out).to include("primo: KILLED")
    expect(out).to include("secondo: SURVIVED")
  end

  it "dà ERROR se il testo da cambiare manca o compare più volte" do
    out, _, status = run_mutate(@dir, <<~YAML)
      - id: assente
        file: lib/fixture/guard.rb
        from: "non esiste"
        to: "x"
        specs: [spec/fixture_spec.rb]
      - id: ripetuto
        file: lib/fixture/dup.rb
        from: "n.abs"
        to: "n.abs + 1"
        specs: [spec/fixture_spec.rb]
    YAML
    expect(status.exitstatus).to eq(1)
    expect(out).to include("assente: ERROR (from compare 0 volte, serve una)")
    expect(out).to include("ripetuto: ERROR (from compare 2 volte, serve una)")
  end

  # Un file di lib/ cambiato nel checkout mentre lo script gira (per esempio
  # durante i minuti della suite intera) non cambia i mutanti successivi.
  it "prende il codice originale dalla copia, non dal checkout" do
    checkout = File.join(@dir, "lib/fixture/guard.rb")
    write(File.join(@dir, "spec/touch_spec.rb"), <<~RUBY)
      require_relative "../lib/fixture/guard"

      RSpec.describe "modifica del checkout" do
        it "cambia il file nel checkout" do
          File.write(#{checkout.dump}, File.read(#{checkout.dump}).sub("n.negative?", "n < 0"))
          expect(Fixture::Guard.sign(-1)).to eq(:neg)
        end
      end
    RUBY
    out, _, status = run_mutate(@dir, <<~YAML)
      - id: primo
        file: lib/fixture/guard.rb
        from: "n.abs"
        to: "n.abs + 1"
        specs: [spec/touch_spec.rb]
      - id: secondo
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.positive? ? :neg : :pos"
        specs: [spec/fixture_spec.rb]
    YAML
    expect(out).to include("primo: SURVIVED")
    expect(out).to include("secondo: KILLED")
    expect(status.exitstatus).to eq(1)
  end

  # Quasi ogni file di lib/ ha byte non ASCII; con il locale C Ruby legge i
  # file come US-ASCII (review della PR #75).
  it "legge file e report in UTF-8 anche con il locale C" do
    write(File.join(@dir, "lib/fixture/half.rb"), <<~RUBY)
      # Metà di un numero: è il caso più semplice.
      module Fixture
        def self.half(n)
          n / 2
        end
      end
    RUBY
    write(File.join(@dir, "spec/half_spec.rb"), <<~RUBY)
      require_relative "../lib/fixture/half"

      RSpec.describe "Fixture.half" do
        it "dà la metà, così è" do
          expect(Fixture.half(4)).to eq(2)
        end
      end
    RUBY
    list = File.join(@dir, "mutants.yml")
    File.write(list, <<~YAML)
      - id: metà
        file: lib/fixture/half.rb
        from: "n / 2"
        to: "n / 3"
        specs: [spec/half_spec.rb]
    YAML
    env = mutate_env.merge("LC_ALL" => "C", "LANG" => "C", "LC_CTYPE" => nil)
    out, err, status = Open3.capture3(env, File.join(@dir, "bin/mutate"), list, chdir: @dir)
    expect(err).to be_empty
    expect(out.force_encoding(Encoding::UTF_8)).to include("metà: KILLED")
    expect(status.exitstatus).to eq(0)
  end

  it "dà ERROR per una voce vuota in specs e prosegue con la lista" do
    out, err, status = run_mutate(@dir, <<~YAML)
      - id: vuota
        file: lib/fixture/guard.rb
        from: "n.abs"
        to: "n.abs + 1"
        specs: [""]
      - id: nulla
        file: lib/fixture/guard.rb
        from: "n.abs"
        to: "n.abs + 1"
        specs: [null]
      - id: guardia
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.positive? ? :neg : :pos"
        specs: [spec/fixture_spec.rb]
    YAML
    expect(err).to be_empty
    expect(out).to include("vuota: ERROR (spec fuori da spec/: )")
    expect(out).to include("nulla: ERROR (spec fuori da spec/: )")
    expect(out).to include("guardia: KILLED")
    expect(status.exitstatus).to eq(1)
  end

  # Un ERROR dice la causa: lo stdout e lo stderr di rspec vanno su /dev/null,
  # e senza queste righe serve rilanciare rspec a mano (review della PR #75).
  it "mostra sotto un ERROR il messaggio di rspec, per esempio un errore di sintassi" do
    out, _, status = run_mutate(@dir, <<~YAML)
      - id: sintassi
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.negative? ? :neg :"
        specs: [spec/fixture_spec.rb]
    YAML
    expect(out).to include("sintassi: ERROR")
    expect(out).to match(/^    .*syntax/i)
    expect(status.exitstatus).to eq(1)
  end

  it "mostra sotto un ERROR lo stderr di bundler" do
    list = File.join(@dir, "mutants.yml")
    File.write(list, <<~YAML)
      - id: senza-gemfile
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.positive? ? :neg : :pos"
        specs: [spec/fixture_spec.rb]
    YAML
    # senza RUBYOPT e BUNDLER_SETUP (il bundler/setup di questa suite) il
    # Gemfile mancante ferma solo il bundle exec dello script, non lo script
    env = mutate_env.merge("BUNDLE_GEMFILE" => File.join(@dir, "non-esiste", "Gemfile"),
      "RUBYOPT" => nil, "BUNDLER_SETUP" => nil)
    out, _, status = Open3.capture3(env, File.join(@dir, "bin/mutate"), list, chdir: @dir)
    expect(out).to include("senza-gemfile: ERROR")
    expect(out).to match(/^    .*Gemfile/)
    expect(status.exitstatus).to eq(1)
  end

  # Lo stderr di rspec raccoglie anche quello che scrivono le spec e notcurses:
  # un byte non UTF-8 non deve fermare la lista (review della PR #75).
  it "mostra uno stderr non UTF-8 e prosegue con la lista" do
    write(File.join(@dir, "spec/bytes_spec.rb"), <<~RUBY)
      require_relative "../lib/fixture/guard"

      RSpec.describe "byte non UTF-8" do
        it "scrive 0xFF sullo stderr e fallisce anche sul codice originale" do
          Fixture::Guard.unused(1)
          $stderr.write([0x63, 0x61, 0x75, 0x73, 0x61, 0x20, 0xFF, 0x0A].pack("C*"))
          expect(1).to eq(2)
        end
      end
    RUBY
    out, err, status = run_mutate(@dir, <<~YAML)
      - id: byte
        file: lib/fixture/guard.rb
        from: "n.abs"
        to: "n.abs + 1"
        specs: [spec/bytes_spec.rb]
      - id: guardia
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.positive? ? :neg : :pos"
        specs: [spec/fixture_spec.rb]
    YAML
    expect(err).to be_empty
    expect(out).to include("byte: ERROR")
    expect(out.b).to include("    causa ".b)
    expect(out).to include("guardia: KILLED")
    expect(out).to include("mutate: 1/2 KILLED")
    expect(status.exitstatus).to eq(1)
  end

  # Il timeout vero con gli stessi flag dello script, ma 2 s invece di 600: allo
  # scadere timeout manda SIGKILL al suo gruppo e muore di segnale, senza exit
  # 137 (review della PR #75).
  it "dice timeout quando timeout ferma rspec" do
    real = ENV.fetch("PATH").split(File::PATH_SEPARATOR).map { |dir| File.join(dir, "timeout") }
      .find { |path| File.executable?(path) }
    File.write(File.join(@dir, "fakebin/timeout"), "#!/bin/sh\nshift 5\nexec #{real} -k 1 -s KILL 2 \"$@\"\n")
    FileUtils.chmod("+x", File.join(@dir, "fakebin/timeout"))
    write(File.join(@dir, "spec/slow_spec.rb"), <<~RUBY)
      require_relative "../lib/fixture/guard"

      RSpec.describe "lenta" do
        it "aspetta" do
          sleep 60
          expect(Fixture::Guard.sign(-1)).to eq(:neg)
        end
      end
    RUBY
    out, _, status = run_mutate(@dir, <<~YAML)
      - id: lento
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.positive? ? :neg : :pos"
        specs: [spec/slow_spec.rb]
    YAML
    expect(out).to include("lento: ERROR (timeout dopo 600 s)")
    expect(status.exitstatus).to eq(1)
  end

  it "dà ERROR se le spec non caricano il file mutato" do
    out, _, status = run_mutate(@dir, <<~YAML)
      - id: mai caricato
        file: lib/fixture/unused.rb
        from: "n.abs"
        to: "n.abs + 1"
        specs: [spec/fixture_spec.rb]
    YAML
    expect(status.exitstatus).to eq(1)
    expect(out).to include("mai caricato: ERROR")
  end

  # Una spec che fallisce anche senza il mutante, e carica il file mutato.
  def red_fixture(dir)
    write(File.join(dir, "spec/red_spec.rb"), <<~RUBY)
      require_relative "../lib/fixture/guard"

      RSpec.describe "sempre rossa" do
        it "fallisce anche sul codice originale" do
          Fixture::Guard.unused(1)
          expect(1).to eq(2)
        end
      end
    RUBY
  end

  # Un mutante che nessuna spec ferma (Guard.unused non ha spec) non è KILLED
  # se a fallire è una spec rossa anche sul codice originale (review della PR #75).
  it "dà ERROR se le spec fallite falliscono anche sul codice originale" do
    red_fixture(@dir)
    out, _, status = run_mutate(@dir, <<~YAML)
      - id: sempre-rossa
        file: lib/fixture/guard.rb
        from: "n.abs"
        to: "n.abs + 1"
        specs: [spec/red_spec.rb]
    YAML
    expect(out).to include("sempre-rossa: ERROR (le spec fallite falliscono anche sul codice originale)")
    expect(status.exitstatus).to eq(1)
  end

  # Un falso rosso, per esempio per carico: la spec fallisce la prima volta e
  # passa quando lo script la ripete sul mutante con lo stesso seme.
  it "dà ERROR se il fallimento non si ripete sul mutante" do
    write(File.join(@dir, "spec/flaky_spec.rb"), <<~RUBY)
      require_relative "../lib/fixture/guard"

      RSpec.describe "instabile" do
        it "fallisce solo la prima volta" do
          Fixture::Guard.unused(1)
          mark = File.join(#{@dir.dump}, "tmp", "flaky")
          first = !File.exist?(mark)
          File.write(mark, "")
          expect(first).to be(false)
        end
      end
    RUBY
    FileUtils.mkdir_p(File.join(@dir, "tmp"))
    out, _, status = run_mutate(@dir, <<~YAML)
      - id: falso-rosso
        file: lib/fixture/guard.rb
        from: "n.abs"
        to: "n.abs + 1"
        specs: [spec/flaky_spec.rb]
    YAML
    expect(out).to include("falso-rosso: ERROR (fallimento non ripetuto sul mutante)")
    expect(status.exitstatus).to eq(1)
  end

  it "dà KILLED se almeno un esempio fallito passa sul codice originale" do
    red_fixture(@dir)
    out, _, status = run_mutate(@dir, <<~YAML)
      - id: misto
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.positive? ? :neg : :pos"
        specs: [spec/red_spec.rb, spec/fixture_spec.rb]
    YAML
    expect(out).to include("misto: KILLED")
    expect(status.exitstatus).to eq(0)
  end

  # Il Ctrl-C arriva mentre rspec gira (una spec lenta): lo script ferma rspec,
  # rimuove la copia ed esce con 130, senza errori su stderr (verify della PR #75).
  it "dopo un Ctrl-C durante rspec esce con 130 e lascia intatti checkout e cartella temporanea" do
    write(File.join(@dir, "spec/slow_spec.rb"), <<~RUBY)
      require_relative "../lib/fixture/guard"

      RSpec.describe "lenta" do
        it "aspetta" do
          sleep 60
          expect(Fixture::Guard.sign(-1)).to eq(:neg)
        end
      end
    RUBY
    tmp = File.join(@dir, "tmp")
    FileUtils.mkdir_p(tmp)
    list = File.join(@dir, "mutants.yml")
    File.write(list, <<~YAML)
      - id: lento
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.positive? ? :neg : :pos"
        specs: [spec/slow_spec.rb]
    YAML
    err = File.join(@dir, "tmp.err")
    before = git_status(@dir)
    pid = spawn(mutate_env.merge("TMPDIR" => tmp), File.join(@dir, "bin/mutate"), list,
      chdir: @dir, out: File::NULL, err: err)
    running = nil
    400.times do
      running = Dir.glob(File.join(tmp, "*/work/markers")).any?
      break if running || !Process.wait(pid, Process::WNOHANG).nil?
      sleep 0.05
    end
    sleep 1 if running # rspec è partito e carica la spec lenta
    Process.kill("INT", pid) if running
    _, status = Process.wait2(pid)
    expect(running).to be(true)
    expect(status.exitstatus).to eq(130)
    expect(File.read(err)).to be_empty
    expect(Dir.children(tmp)).to be_empty
    expect(IO.popen(["pgrep", "-f", tmp], &:read)).to be_empty
    expect(git_status(@dir)).to eq(before)
  end

  # Da un terminale interattivo una spec che cambia il modo del terminale, come
  # fa notcurses, non deve fermare rspec su SIGTTOU (verify della PR #75).
  it "dà un esito anche lanciato da un terminale interattivo" do
    write(File.join(@dir, "spec/tty_spec.rb"), <<~RUBY)
      require "io/console"
      require_relative "../lib/fixture/guard"

      RSpec.describe "terminale" do
        it "cambia il modo del terminale" do
          begin
            File.open("/dev/tty", "r+") { |tty| tty.echo = tty.echo? }
          rescue Errno::ENXIO, Errno::ENOENT
            nil
          end
          expect(Fixture::Guard.sign(-1)).to eq(:neg)
        end
      end
    RUBY
    list = File.join(@dir, "mutants.yml")
    File.write(list, <<~YAML)
      - id: terminale
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.positive? ? :neg : :pos"
        specs: [spec/tty_spec.rb]
    YAML
    output = +""
    tmp = File.join(@dir, "tmp")
    FileUtils.mkdir_p(tmp)
    # l'INT dell'ensure arriva anche a esito stampato, come un Ctrl-C tardivo: non
    # deve interrompere la rimozione della copia
    PTY.spawn(mutate_env.merge("TMPDIR" => tmp), File.join(@dir, "bin/mutate"), list) do |reader, writer, pid|
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
      until output.include?("mutate: 1/1") || output.include?("mutate: 0/1") ||
          Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
        begin
          output << reader.read_nonblock(4096)
        rescue IO::WaitReadable
          reader.wait_readable(0.2)
        rescue EOFError, Errno::EIO
          break
        end
      end
    ensure
      begin
        Process.kill("INT", pid)
      rescue Errno::ESRCH
        nil
      end
      Process.wait(pid)
      # PTY.spawn non chiude i due IO del pty: chiusi dal GC più tardi, durante
      # un'altra spec, falsano il conto dei descrittori (context_spec.rb)
      [reader, writer].each(&:close)
    end
    expect(output).to include("terminale: KILLED")
    expect(Dir.children(tmp)).to be_empty
  end

  it "scrive il testo di to com'è, anche con i backslash" do
    write(File.join(@dir, "lib/fixture/v.rb"), "module Fixture\n  V = 'ab'\nend\n")
    write(File.join(@dir, "spec/v_spec.rb"), <<~RUBY)
      require_relative "../lib/fixture/v"

      RSpec.describe "Fixture::V" do
        it "vale ab" do
          expect(Fixture::V).to eq("ab")
        end
      end
    RUBY
    # \& in una sostituzione di String#sub vorrebbe dire «tutto il testo trovato»
    out, _, status = run_mutate(@dir, <<~'YAML')
      - id: backslash
        file: lib/fixture/v.rb
        from: "V = 'ab'"
        to: 'V = ''a\&b'''
        specs: [spec/v_spec.rb]
    YAML
    expect(out).to include("backslash: KILLED")
    expect(status.exitstatus).to eq(0)
  end

  it "rifiuta una lista YAML malformata come errore d'uso, senza stack trace" do
    _, err, status = run_mutate(@dir, "- id: rotta\n  file: [lib/fixture/guard.rb\n")
    expect(status.exitstatus).to eq(2)
    expect(err).to include("Lista non valida")
    expect(err).not_to match(/^\s+from /)
  end

  it "dà ERROR con il motivo giusto se to è uguale a from" do
    out, _, status = run_mutate(@dir, <<~YAML)
      - id: uguale
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.negative? ? :neg : :pos"
        specs: [spec/fixture_spec.rb]
    YAML
    expect(status.exitstatus).to eq(1)
    expect(out).to include("uguale: ERROR (to uguale a from)")
  end

  it "non parte se un'altra suite è in corso" do
    fake_pgrep(@dir, "999999 /tmp/altro/bin/rspec spec")
    _, err, status = run_mutate(@dir, <<~YAML)
      - id: guardia
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.positive? ? :neg : :pos"
        specs: [spec/fixture_spec.rb]
    YAML
    expect(status.exitstatus).to eq(2)
    expect(err).to include("un'altra suite")
  end
end
