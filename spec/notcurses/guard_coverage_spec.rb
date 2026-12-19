# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# Controllo statico di Notcurses::Guard (ICH-464): nei file del wrapper che
# chiamano il C, ogni metodo che legge direttamente un puntatore (to_ptr, @ptr,
# Util.ptr_of) gira dentro un'operazione protetta, così un close da un gestore
# trap o da un altro thread non libera il puntatore prima dell'ultimo uso.
# L'audit a runtime (spec/support/guard_audit.rb) controlla i chiamanti.
# La libreria si carica anche se il controllo legge solo i sorgenti:
# bin/mutate accetta un mutante fermato da queste spec solo se il file
# mutato risulta caricato.
require "notcurses"

RSpec.describe "Notcurses::Guard nei metodi del wrapper" do
  before(:all) do
    require "prism"
  rescue LoadError
    skip "serve la gem prism (in Gemfile.lock tramite rubocop)"
  end

  def lib_dir = File.expand_path("../../lib/notcurses", __dir__)

  def files
    %w[context.rb direct.rb visual.rb plane.rb palette.rb stats.rb].map { |f| File.join(lib_dir, f) } +
      Dir[File.join(lib_dir, "widgets", "*.rb")]
  end

  # "file:metodo" che leggono un puntatore fuori dalla guardia, con il motivo.
  def exceptions = {
    "context.rb:release_native!" => "chiusura fisica: la esegue Guard con nessuna operazione in corso",
    "direct.rb:release_native!" => "chiusura fisica: la esegue Guard con nessuna operazione in corso",
    "direct.rb:get" => "la guardia copre la lettura C, non l'attesa dell'input",
    "context.rb:wait_input" => "to_ptr nel rescue: controllo di chiusura dopo un errore del descrittore",
    "direct.rb:wait_input" => "to_ptr nel rescue: controllo di chiusura dopo un errore del descrittore",
    "direct.rb:_fork" => "la guardia copre solo il flush, non il fork",
    "visual.rb:release_native!" => "ncvisual_destroy: la esegue close o l'ultima operazione sul visual",
    "visual.rb:self.from_file" => "variante C: la lettura non usa il contesto; la guardia copre l'adozione",
    "visual.rb:reshape_free!" => "to_ptr solo come controllo di chiusura, dentro la guardia del metodo che la chiama",
    "plane.rb:keep_glyphs_whole" => "ptr_of solo come rilettura nell'ensure, dentro la guardia del metodo che la chiama",
    "plane.rb:address" => "legge l'indirizzo, non dereferenzia il puntatore",
    "plane.rb:address_ptr" => "restituisce il puntatore grezzo (@api private), non chiama il C"
  }

  def guarded = /\A(?:Guard\.run|visual_guard|created = Guard\.run)\b/

  # Metodi che leggono direttamente un puntatore, con l'inizio del corpo.
  def pointer_methods(path)
    finder = Class.new(Prism::Visitor) do
      attr_reader :hits

      def initialize
        @hits = []
        @stack = []
        super
      end

      def visit_def_node(node)
        @stack.push(node)
        super
        @stack.pop
      end

      def visit_call_node(node)
        mark if %i[to_ptr ptr_of].include?(node.name)
        super
      end

      def visit_instance_variable_read_node(node)
        mark if node.name == :@ptr
        super
      end

      def mark
        d = @stack.last
        @hits << d if d && !@hits.include?(d)
      end
    end.new
    Prism.parse_file(path).value.accept(finder)
    finder.hits.map { |d| ["#{"self." if d.receiver}#{d.name}", d.body&.slice.to_s.lstrip, d.location.start_line] }
  end

  it "ogni metodo che legge un puntatore inizia con la guardia, salvo le eccezioni motivate" do
    missing = []
    seen = []
    files.each do |path|
      rel = path.delete_prefix("#{lib_dir}/")
      pointer_methods(path).each do |name, body, line|
        key = "#{rel}:#{name}"
        next seen << key if exceptions.key?(key)

        missing << "#{key} (riga #{line})" unless body.match?(guarded)
      end
    end
    expect(missing).to be_empty, "metodi senza Guard.run: #{missing.join(", ")}"
    expect(exceptions.keys - seen).to be_empty, "eccezioni non più usate: #{(exceptions.keys - seen).join(", ")}"
  end

  # ICH-682: un close durante un'operazione sul visual trova il visual occupato
  # e lascia la distruzione all'uscita di visual_guard. Vale solo se ogni
  # lettura del puntatore sta dentro il blocco: un to_ptr prima del blocco
  # lascia una finestra in cui il close distrugge subito.
  def visual_pin_exceptions = {
    "release_native!" => "ncvisual_destroy: la esegue close o l'ultima operazione sul visual",
    "reshape_free!" => "to_ptr solo come controllo di chiusura, dentro il pin del metodo che la chiama"
  }

  # Letture del puntatore del visual (to_ptr senza ricevitore o con self, @ptr)
  # nei metodi d'istanza di Visual: [metodo, riga, dentro visual_guard].
  def visual_pointer_reads
    finder = Class.new(Prism::Visitor) do
      attr_reader :reads

      def initialize
        @reads = []
        @scopes = []
        @defs = []
        @pins = 0
        super
      end

      def visit_class_node(node) = scoped(node) { super }

      def visit_module_node(node) = scoped(node) { super }

      def visit_def_node(node)
        @defs.push(node)
        super
      ensure
        @defs.pop
      end

      def visit_call_node(node)
        if node.name == :visual_guard && node.receiver.nil? && node.block
          visit(node.arguments) if node.arguments
          @pins += 1
          begin
            visit(node.block)
          ensure
            @pins -= 1
          end
          return
        end
        read(node) if node.name == :to_ptr && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode))
        super
      end

      def visit_instance_variable_read_node(node)
        read(node) if node.name == :@ptr
        super
      end

      private

      def scoped(node)
        @scopes.push(node.constant_path.slice)
        yield
      ensure
        @scopes.pop
      end

      def read(node)
        d = @defs.last
        return unless d && d.receiver.nil? && @scopes.last == "Visual"

        @reads << [d.name.to_s, node.location.start_line, @pins.positive?]
      end
    end.new
    Prism.parse_file(File.join(lib_dir, "visual.rb")).value.accept(finder)
    finder.reads
  end

  it "in visual.rb il puntatore del visual si legge solo dentro visual_guard (ICH-682)" do
    reads = visual_pointer_reads
    outside = reads.reject { |name, _, pinned| pinned || visual_pin_exceptions.key?(name) }
    expect(outside.map { |name, line, _| "#{name} (riga #{line})" }).to be_empty
    unused = visual_pin_exceptions.keys - reads.map(&:first)
    expect(unused).to be_empty, "eccezioni non più usate: #{unused.join(", ")}"
  end

  # La prima chiamata di metodo che node valuta: prima i figli (ricevente e argomenti di una chiamata, condizione di
  # un if), poi node stesso.
  def first_call(node)
    node.compact_child_nodes.each do |child|
      found = first_call(child)
      return found if found
    end
    node if node.is_a?(Prism::CallNode)
  end

  # ICH-736: Ruby consegna un'eccezione asincrona al ritorno di una chiamata di metodo, anche dentro un ensure. Una
  # chiamata prima di ncvisual_destroy (per esempio src.null?) faceva saltare la distruzione del visual temporaneo
  # dei blit_*.
  it "nell'ensure di Visual.blit_buffer nessuna chiamata precede ncvisual_destroy (ICH-736)" do
    tree = Prism.parse_file(File.join(lib_dir, "visual.rb")).value
    method = tree.breadth_first_search { |node| node.is_a?(Prism::DefNode) && node.name == :blit_buffer }
    ensure_clause = method.breadth_first_search { |node| node.is_a?(Prism::EnsureNode) }
    expect(first_call(ensure_clause.statements)&.name).to eq(:ncvisual_destroy)
  end
end
