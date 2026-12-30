# frozen_string_literal: true

# Static check of Notcurses::Guard (ICH-464): in the files of the wrapper that
# call the C code, each method that reads a pointer directly (to_ptr, @ptr,
# Util.ptr_of) runs inside a protected operation, so a close from a trap handler
# or from another thread does not free the pointer before its last use. The
# runtime audit (spec/support/guard_audit.rb) checks the callers. The library is
# loaded even if the check only reads the sources: bin/mutate accepts a mutant
# stopped by these specs only if the mutated file turns out to be loaded.
require "notcurses"

RSpec.describe "Notcurses::Guard in the methods of the wrapper" do
  before(:all) do
    require "prism"
  rescue LoadError
    skip "needs the prism gem (in Gemfile.lock through rubocop)"
  end

  def lib_dir = File.expand_path("../../lib/notcurses", __dir__)

  def files
    %w[context.rb direct.rb visual.rb plane.rb palette.rb stats.rb].map { |f| File.join(lib_dir, f) } +
      Dir[File.join(lib_dir, "widgets", "*.rb")]
  end

  # "file:method" that read a pointer outside the guard, with the reason.
  def exceptions = {
    "context.rb:release_native!" => "physical close: Guard runs it with no operation in progress",
    "direct.rb:release_native!" => "physical close: Guard runs it with no operation in progress",
    "direct.rb:get" => "the guard covers the C read, not the wait for the input",
    "context.rb:wait_input" => "to_ptr in the rescue: close check after an error of the descriptor",
    "direct.rb:wait_input" => "to_ptr in the rescue: close check after an error of the descriptor",
    "direct.rb:_fork" => "the guard covers only the flush, not the fork",
    "visual.rb:release_native!" => "ncvisual_destroy: close or the last operation on the visual runs it",
    "visual.rb:self.from_file" => "C variant: the read does not use the context; the guard covers the adoption",
    "visual.rb:reshape_free!" => "to_ptr only as a close check, inside the guard of the method that calls it",
    "plane.rb:keep_glyphs_whole" => "ptr_of only as a second read in the ensure, inside the guard of the method that calls it",
    "plane.rb:keeping_row_end" => "inside the guard of the method that calls it: a nested one would hold the GVL",
    "plane.rb:address" => "reads the address, does not dereference the pointer",
    "plane.rb:address_ptr" => "returns the raw pointer (@api private), does not call the C code"
  }

  def guarded = /\A(?:Guard\.run|visual_guard|created = Guard\.run)\b/

  # Methods that read a pointer directly, with the start of the body.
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

  it "each method that reads a pointer starts with the guard, except those listed with a reason" do
    missing = []
    seen = []
    files.each do |path|
      rel = path.delete_prefix("#{lib_dir}/")
      pointer_methods(path).each do |name, body, line|
        key = "#{rel}:#{name}"
        next seen << key if exceptions.key?(key)

        missing << "#{key} (line #{line})" unless body.match?(guarded)
      end
    end
    expect(missing).to be_empty, "methods without Guard.run: #{missing.join(", ")}"
    expect(exceptions.keys - seen).to be_empty, "exceptions no longer used: #{(exceptions.keys - seen).join(", ")}"
  end

  # ICH-682: a close during an operation on the visual finds the visual busy and
  # leaves the destruction to the exit of visual_guard. This holds only if each
  # read of the pointer is inside the block: a to_ptr before the block leaves a
  # window in which the close destroys at once.
  def visual_pin_exceptions = {
    "release_native!" => "ncvisual_destroy: close or the last operation on the visual runs it",
    "reshape_free!" => "to_ptr only as a close check, inside the pin of the method that calls it"
  }

  # Reads of the pointer of the visual (to_ptr without a receiver or with self, @ptr)
  # in the instance methods of Visual: [method, line, inside visual_guard].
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

  it "in visual.rb the pointer of the visual is read only inside visual_guard (ICH-682)" do
    reads = visual_pointer_reads
    outside = reads.reject { |name, _, pinned| pinned || visual_pin_exceptions.key?(name) }
    expect(outside.map { |name, line, _| "#{name} (line #{line})" }).to be_empty
    unused = visual_pin_exceptions.keys - reads.map(&:first)
    expect(unused).to be_empty, "exceptions no longer used: #{unused.join(", ")}"
  end

  # The first method call that node evaluates: first the children (receiver and arguments of a call, condition of an
  # if), then node itself.
  def first_call(node)
    node.compact_child_nodes.each do |child|
      found = first_call(child)
      return found if found
    end
    node if node.is_a?(Prism::CallNode)
  end

  # ICH-736: Ruby delivers an asynchronous exception on return from a method call, also inside an ensure. With a call
  # before ncvisual_destroy (for example src.null?) the exception skipped the destruction of the temporary visual of the
  # blit_* methods.
  it "in the ensure of Visual.blit_buffer no call comes before ncvisual_destroy (ICH-736)" do
    tree = Prism.parse_file(File.join(lib_dir, "visual.rb")).value
    method = tree.breadth_first_search { |node| node.is_a?(Prism::DefNode) && node.name == :blit_buffer }
    ensure_clause = method.breadth_first_search { |node| node.is_a?(Prism::EnsureNode) }
    expect(first_call(ensure_clause.statements)&.name).to eq(:ncvisual_destroy)
  end
end
