# Generated from notcurses 3.0.17
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "fileutils"
require "open3"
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
      File.write(File.join(dir, ".gitignore"), "mutants.yml\ntmp/\nfakebin/\n")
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
    expect(out).to include("assente: ERROR")
    expect(out).to include("ripetuto: ERROR")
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

  # Le spec instabili si riconoscono dal file e dall'inizio della descrizione
  # dell'esempio, dentro i loro gruppi come nel repository (memory/punti-aperti.md).
  def unstable_fixture(dir, body)
    write(File.join(dir, "spec/integration/pty_spec.rb"), <<~RUBY)
      require_relative "../../lib/fixture/guard"

      RSpec.describe "Attese del terminale senza GVL (integrazione, pty)" do
        it "get attende senza GVL, getvec legge più eventi (copia di prova)" do
          #{body}
        end
      end
    RUBY
  end

  it "conferma una spec instabile: fallisce di nuovo sul mutante e passa sull'originale" do
    unstable_fixture(@dir, "expect(Fixture::Guard.sign(-1)).to eq(:neg)")
    out, _, status = run_mutate(@dir, <<~YAML)
      - id: instabile
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.positive? ? :neg : :pos"
        specs: [spec/integration/pty_spec.rb]
    YAML
    expect(status.exitstatus).to eq(0)
    expect(out).to include("instabile: KILLED (spec instabile confermata)")
  end

  it "dà ERROR se la spec instabile fallisce anche sul codice originale" do
    unstable_fixture(@dir, "Fixture::Guard.sign(-1)\n    expect(1).to eq(2)")
    out, _, status = run_mutate(@dir, <<~YAML)
      - id: sempre-rossa
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.positive? ? :neg : :pos"
        specs: [spec/integration/pty_spec.rb]
    YAML
    expect(status.exitstatus).to eq(1)
    expect(out).to include("sempre-rossa: ERROR (instabile anche sul codice originale)")
  end

  it "lascia intatti il checkout e la cartella temporanea dopo un Ctrl-C" do
    tmp = File.join(@dir, "tmp")
    FileUtils.mkdir_p(tmp)
    list = File.join(@dir, "mutants.yml")
    File.write(list, <<~YAML)
      - id: lento
        file: lib/fixture/guard.rb
        from: "n.negative? ? :neg : :pos"
        to: "n.positive? ? :neg : :pos"
        specs: [spec/fixture_spec.rb]
    YAML
    pid = spawn(mutate_env.merge("TMPDIR" => tmp), File.join(@dir, "bin/mutate"), list,
      chdir: @dir, out: File::NULL, err: File::NULL)
    began = nil
    200.times do
      began = Dir.children(tmp).any?
      break if began || !Process.wait(pid, Process::WNOHANG).nil?
      sleep 0.05
    end
    if began
      begin
        Process.kill("INT", pid)
      rescue Errno::ESRCH
        nil
      end
      begin
        Process.wait(pid)
      rescue Errno::ECHILD
        nil
      end
    end
    expect(began).to be(true)
    expect(Dir.children(tmp)).to be_empty
    expect(git_status(@dir)).to be_empty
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
