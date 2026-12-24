# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "open3"
require "rbconfig"
require_relative "../support/nc_helpers"

# Fake event that claims to be a Notcurses::Input and closes the reader when it answers (ICH-789).
class ReaderFakeInput
  attr_reader :calls

  def initialize(&hook)
    @hook = hook
    @calls = []
  end

  def is_a?(klass)
    @calls << [:is_a?, klass]
    klass == Notcurses::Input || super
  end

  def kind_of?(klass) = is_a?(klass)
  def class = Notcurses::Input

  def id
    @calls << :id
    @hook&.call
    0x61
  end

  def release? = false
  def modifiers = 0
  def eff_text = "a"

  def to_ffi
    @calls << :to_ffi
    Notcurses::Input.synthesize(0x61).to_ffi
  end
end

# Real event, a subclass of Input, that runs a hook in id (ICH-789).
class ReaderHookedInput < Notcurses::Input
  def initialize(ncinput, hook)
    @hook = hook
    super(ncinput)
  end

  def id
    @hook.call
    super
  end
end

# String with an inspect that closes the reader: the message of write must not call it (ICH-789).
class ReaderInspectingString < NcHelpers::RecordingString
  def initialize(str, hook)
    @hook = hook
    super(str)
  end

  def inspect
    @hook.call
    super
  end
end

RSpec.describe Notcurses::Reader do
  let(:key) { Notcurses::Key }

  def ev(id, **opts) = Notcurses::Input.synthesize(id, **opts)

  def ctrl(letter) = ev(letter.ord, modifiers: [:ctrl])

  def alt(letter) = ev(letter.ord, modifiers: [:alt])

  describe "with an open context" do
    include_context "with a notcurses context"

    let(:std) { nc.stdplane }

    # The context is shared: an earlier example that left the cursor on with cursor_enable would make the cursor_disable
    # of this example fail (without a tty the C code does not turn the cursor off). When the known state is unknown,
    # cursor_disable tolerates the error of the C code and brings the requested cursor back to hidden. This comes before
    # the expectations on the FFI calls of the example, which would count these calls.
    before do
      nc.cursor_state_unknown!
      nc.cursor_disable
    end

    def new_plane(rows: 2, cols: 10) = std.create_child(rows: rows, cols: cols, y: 3, x: 3)

    def new_reader(rows: 2, cols: 10, **opts, &block) = described_class.open(new_plane(rows: rows, cols: cols), **opts, &block)

    # to_ptr redefined on the plane (ICH-789): it records each call and returns
    # the real pointer, so the C code does not receive freed memory and the spec
    # checks that the user method does not run.
    def watch_to_ptr(plane)
      real = plane.to_ptr
      plane.instance_variable_set(:@user_to_ptr_calls, [])
      plane.instance_variable_set(:@real_ptr, real)
      plane.singleton_class.module_eval("def to_ptr\n  @user_to_ptr_calls << :to_ptr\n  @real_ptr\nend",
        __FILE__, __LINE__ - 1)
      plane
    end

    def to_ptr_calls(plane) = plane.instance_variable_get(:@user_to_ptr_calls)

    it "new takes ownership of the plane, clears it and creates the hidden plane of the text" do
      plane = new_plane
      Notcurses::FFI.ncplane_putstr_yx(plane.to_ptr, 0, 0, "vecchio")
      Notcurses::FFI.ncplane_cursor_move_yx(plane.to_ptr, 1, 4)
      before = nc.stats.planes
      reader = described_class.new(plane)
      expect(nc.stats.planes).to eq(before + 1)
      expect(reader.plane).to equal(plane)
      expect(plane).to be_widget_plane
      expect(reader.contents).to eq("")
      expect(plane.cursor).to eq([0, 0])
      reader.close
      expect(nc.stats.planes).to eq(before - 1) # view and hidden plane
    end

    it "write writes grapheme clusters and returns self; at the end of the row it overwrites the last column" do
      new_reader(rows: 1, cols: 5) do |reader|
        expect(reader.write("ab")).to equal(reader)
        expect(reader.contents).to eq("ab")
        expect(reader.plane.cursor).to eq([0, 2])
        reader.write("cdefg")
        expect(reader.contents).to eq("abcdg")
        reader.clear
        reader.write("e\u0301漢") # a grapheme of two codepoints and a wide glyph
        expect(reader.contents).to eq("e\u0301漢")
        expect(reader.write("")).to equal(reader)
      end
    end

    # ICH-789: write showed the original bytes with inspect of the argument: a String subclass could close the reader
    # while it answered. Now the message uses the core String#inspect, without calling the argument.
    it "write shows the original bytes in the message without calling inspect of the argument (ICH-789)" do
      new_reader(rows: 1, cols: 5) do |reader|
        hook_calls = []
        text = ReaderInspectingString.new("\xC3\xA9\x01".b, lambda do
          hook_calls << :inspect
          reader.close
        end)
        expect { reader.write(text) }
          .to raise_error(ArgumentError, 'text = "\xC3\xA9\x01" contains control characters')
        expect([text.calls, hook_calls]).to eq([[], []])
        expect(reader).not_to be_closed
      end
    end

    # ICH-789: cursor and no_cmd_keys went to Util.flag/Util.bool!, which calls inspect of the argument in the message:
    # an inspect that closes the plane left it closed. Now boolean! shows the class without calling methods.
    it "new rejects cursor and no_cmd_keys that are not booleans without calling methods of the argument (ICH-789)" do
      %i[no_cmd_keys cursor].each do |field|
        plane = new_plane(rows: 1, cols: 5)
        hostile = NcHelpers::Hostile.new(inspect: "x") { |name| plane.close if name == :inspect }
        expect { described_class.new(plane, **{field => hostile}) }
          .to raise_error(TypeError, "#{field} must be true or false, not #<NcHelpers::Hostile>")
        expect(hostile.calls).to be_empty
        expect(plane).not_to be_closed
        plane.close
      end
    end

    # ICH-789: an event that claims to be an Input but is not one: Input === rejects it without calling its methods.
    it "offer_input rejects an event that claims to be an Input without calling its methods (ICH-789)" do
      new_reader(rows: 1, cols: 5) do |reader|
        fake = ReaderFakeInput.new { reader.close }
        expect(Notcurses::FFI).not_to receive(:ncreader_write_egc)
        expect { reader.offer_input(fake) }
          .to raise_error(TypeError, "input must be Notcurses::Input, not ReaderFakeInput")
        expect(fake.calls).to be_empty
        expect(reader).not_to be_closed
      end
    end

    # ICH-789: a real Input with a redefined id (subclass) ran inside redraw, after prepare!: when it closed the reader,
    # the C code received the freed pointer (ncreader_write_egc). Now the event is read before redraw.
    it "offer_input reads the event before the redraw, and a close in id gives ClosedError (ICH-789)" do
      new_reader(rows: 1, cols: 5) do |reader|
        event = ReaderHookedInput.new(Notcurses::Input.synthesize(0x61).to_ffi, -> { reader.close })
        expect(Notcurses::FFI).not_to receive(:ncreader_write_egc)
        expect { reader.offer_input(event) }.to raise_error(Notcurses::ClosedError)
      end
    end

    it "write rejects control characters and wrong types; a wide glyph that does not fit gives WidgetError" do
      new_reader(rows: 1, cols: 5) do |reader|
        expect { reader.write("a\nb") }.to raise_error(ArgumentError, /control/)
        expect { reader.write("\e[1m") }.to raise_error(ArgumentError)
        expect { reader.write("\xff".b) }.to raise_error(ArgumentError, /UTF-8/)
        expect { reader.write(:testo) }.to raise_error(TypeError)
        expect(reader.contents).to eq("")
        reader.write("abcd")
        expect { reader.write("漢") }.to raise_error(Notcurses::WidgetError, /ncreader_write_egc/)
        expect(reader.contents).to eq("abcd")
      end
    end

    it "a TAB writes spaces up to the tab stop; in the last column a single space (the C code would write past the row)" do
      new_reader(rows: 2, cols: 5) do |reader|
        reader.write("a\tb")
        expect(reader.contents).to eq("a   b")
        reader.move_down
        reader.move_right
        expect(reader.contents).to eq("a   b")
        reader.clear
        reader.write("abcd")
        expect(reader.offer_input(ev(key::TAB))).to be true
        expect(reader.contents).to eq("abcd ") # the row below stays empty
        reader.write("\t")
        expect(reader.contents).to eq("abcd ")
      end
    end

    it "offer_input writes the text of the events, also of 4 codepoints, and does not consume releases and special keys" do
      new_reader do |reader|
        expect(reader.offer_input(ev("a".ord))).to be true
        expect(reader.offer_input(ev("b".ord, modifiers: [:shift], eff_text: "B"))).to be true
        expect(reader.offer_input(ev("x".ord, eff_text: "wxyz"))).to be true # the C code would read past eff_text
        expect(reader.contents).to eq("aBwxyz")
        expect(reader.offer_input(ev(key::ESC))).to be true # consumed, writes nothing
        expect(reader.offer_input(ev("c".ord, evtype: :release))).to be false
        expect(reader.offer_input(ev(key::ENTER))).to be false
        expect(reader.offer_input(ev(key::F01))).to be false
        expect(reader.offer_input(ev(0))).to be false
        expect(reader.offer_input(ev(0xffff_ffff))).to be false
        expect(reader.contents).to eq("aBwxyz")
        expect { reader.offer_input("a") }.to raise_error(TypeError)
      end
    end

    it "offer_input: arrows and Backspace" do
      new_reader do |reader|
        reader.write("abc")
        expect(reader.offer_input(ev(key::LEFT))).to be true
        expect(reader.offer_input(ev(key::BACKSPACE))).to be true
        expect(reader.contents).to eq("ac") # deletes the cell, without moving the rest
        expect(reader.plane.cursor).to eq([0, 1])
        expect(reader.offer_input(ev(key::RIGHT))).to be true
        expect(reader.offer_input(ev(key::DOWN))).to be true
        expect(reader.offer_input(ev(key::DOWN))).to be true # consumed even if the cursor does not move
        expect(reader.offer_input(ev(key::UP))).to be true
        expect(reader.plane.cursor).to eq([0, 2])
      end
    end

    it "Backspace right after the character of column 0 deletes it, also below the first row (before: it stayed)" do
      new_reader(rows: 2, cols: 6) do |reader|
        reader.write("ab")
        2.times { expect(reader.offer_input(ev(key::BACKSPACE))).to be true }
        expect([reader.contents, reader.plane.at(y: 0, x: 0).egc, reader.plane.cursor]).to eq(["", "", [0, 0]])
        expect(reader.offer_input(ev(key::BACKSPACE))).to be true # at (0, 0) it does nothing
        reader.write("c")
        reader.move_down
        reader.offer_input(ctrl("A"))
        reader.write("d")
        expect(reader.offer_input(ev(key::BACKSPACE))).to be true
        expect([reader.contents, reader.plane.cursor]).to eq(["c", [1, 0]])
        reader.write("e")
        expect(reader.contents).to eq("ce")
      end
    end

    it "with a library other than 3.0.18 Backspace on column 0 does not read the private fields" do
      allow(Notcurses).to receive(:lib_version_components).and_return([3, 0, 16, 0])
      expect(described_class.const_get(:Internals)).not_to receive(:new)
      new_reader(rows: 2, cols: 6) do |reader|
        reader.write("ab")
        2.times { expect(reader.offer_input(ev(key::BACKSPACE))).to be true }
      end
    end

    it "Backspace deletes the wide glyph of column 0, even with the cursor in the middle of the glyph, without orphaned halves" do
      [2, 1].each do |col|
        new_reader(rows: 1, cols: 6) do |reader|
          reader.write("漢")
          reader.move_left if col == 1 # the left arrow moves by one column
          expect(reader.offer_input(ev(key::BACKSPACE))).to be true
          expect([reader.contents, reader.plane.at(y: 0, x: 0).egc]).to eq(["", ""]), "cursor in column #{col}"
          expect(orphan_wide_right?(reader.plane, 0)).to be(false)
          reader.write("漢漢漢")
          expect(reader.contents).to eq("漢漢漢")
        end
      end
    end

    it "Backspace on a wide glyph brings the cursor to its first column, without gaps (ICH-581, before: to the second one)" do
      [false, true].each do |cursor|
        new_reader(rows: 2, cols: 10, cursor: cursor) do |reader|
          reader.write("漢")
          expect(reader.plane.cursor).to eq([0, 2])
          expect(reader.offer_input(ev(key::BACKSPACE))).to be true
          expect([reader.contents, reader.plane.cursor]).to eq(["", [0, 0]])
          expect(nc.cursor_yx).to eq([3, 3]) if cursor # cursor of the terminal: plane at (3, 3)
          reader.write("a")
          expect([reader.contents, reader.plane.at(y: 0, x: 0).egc, reader.plane.at(y: 0, x: 1).egc]).to eq(["a", "a", ""])
          reader.clear.write("a漢")
          expect(reader.offer_input(ev(key::BACKSPACE))).to be true
          expect(reader.plane.cursor).to eq([0, 1])
          expect(nc.cursor_yx).to eq([3, 4]) if cursor
          reader.write("c")
          cells = (0..3).map { |x| reader.plane.at(y: 0, x: x).egc }
          expect([reader.contents, cells, reader.plane.cursor]).to eq(["ac", ["a", "c", "", ""], [0, 2]])
          reader.offer_input(ev(key::BACKSPACE)) # after a narrow character nothing changes
          expect([reader.contents, reader.plane.cursor]).to eq(["a", [0, 1]])
        end
      end
    end

    it "Backspace on a wide glyph of the second row brings the cursor to its first column (ICH-581)" do
      [false, true].each do |cursor|
        new_reader(rows: 2, cols: 10, cursor: cursor) do |reader|
          reader.write("abc")
          reader.move_down
          reader.write("漢")
          expect(reader.plane.cursor).to eq([1, 5])
          expect(reader.offer_input(ev(key::BACKSPACE))).to be true
          expect([reader.contents, reader.plane.cursor]).to eq(["abc", [1, 3]])
          expect(nc.cursor_yx).to eq([4, 6]) if cursor # plane at (3, 3)
          reader.write("d")
          expect([reader.contents, reader.plane.at(y: 1, x: 3).egc, reader.plane.at(y: 1, x: 4).egc]).to eq(["abcd", "d", ""])
        end
      end
    end

    it "Ctrl+U also deletes the character of column 0, ASCII or wide glyph (before: it stayed)" do
      new_reader(rows: 1, cols: 6) do |reader|
        reader.write("abc")
        reader.move_left
        expect(reader.offer_input(ctrl("U"))).to be true
        expect([reader.contents, reader.plane.cursor]).to eq(["c", [0, 0]])
        reader.clear.write("漢")
        reader.move_left
        expect(reader.offer_input(ctrl("U"))).to be true
        expect([reader.contents, orphan_wide_right?(reader.plane, 0)]).to eq(["", false])
      end
    end

    it "Ctrl+W deletes the word that starts at column 0 (before: it stayed) and leaves the space of column 0" do
      new_reader(rows: 1, cols: 8) do |reader|
        reader.write("ab")
        expect(reader.offer_input(ctrl("W"))).to be true
        expect([reader.contents, reader.plane.cursor]).to eq(["", [0, 0]])
        reader.write("ab cd")
        3.times { reader.move_left }
        expect(reader.offer_input(ctrl("W"))).to be true
        expect(reader.contents).to eq(" cd")
        reader.clear.write(" ab") # a space in column 0 stops the word, as for the C code
        expect(reader.offer_input(ctrl("W"))).to be true
        expect([reader.contents, reader.plane.cursor]).to eq([" ", [0, 0]])
        reader.clear.write("漢")
        reader.move_left
        expect(reader.offer_input(ctrl("W"))).to be true
        expect([reader.contents, orphan_wide_right?(reader.plane, 0)]).to eq(["", false])
      end
    end

    it "Backspace at the start of a row goes back to the row above with view and text aligned (before: abort with the left arrow)" do
      new_reader(rows: 3, cols: 5, cursor: true) do |reader| # cursor: true, the reader moves the cursor of the terminal
        reader.write("abcde")
        reader.move_down
        reader.offer_input(ctrl("A"))
        expect(reader.plane.cursor).to eq([1, 0])
        expect(reader.offer_input(ev(key::BACKSPACE))).to be true
        expect(reader.plane.cursor).to eq([0, 4])
        expect(nc.cursor_yx).to eq([3, 7]) # cursor of the terminal: plane at (3, 3)
        expect(reader.contents).to eq("abcd")
        3.times { expect(reader.offer_input(ev(key::LEFT))).to be true }
        expect(reader.plane.cursor).to eq([0, 1])
        expect(reader.move_left).to be true
        expect(reader.move_left).to be false
        reader.write("Z")
        expect(reader.contents).to eq("Zbcd")
      end
    end

    # true if row y of the plane has a right half of a wide glyph (gcluster 0, width >= 2) without its left half
    def orphan_wide_right?(plane, y)
      cell = Notcurses::FFI::NcCell.new
      cells = (0...plane.dim_x).map do |x|
        Notcurses::FFI.ncplane_at_yx_cell(plane.to_ptr, y, x, cell)
        [cell[:gcluster], cell[:width]]
      end
      cells.each_cons(2).any? { |(left, _), (right, width)| right.zero? && width >= 2 && left.zero? }
    ensure
      Notcurses::FFI.nccell_release(plane.to_ptr, cell)
    end

    it "Backspace, Ctrl+U and Ctrl+W on a wide glyph do not leave an orphaned right half in the view" do
      [ev(key::BACKSPACE), ctrl("U"), ctrl("W")].each do |input|
        new_reader(rows: 1, cols: 6) do |reader|
          reader.write("漢漢漢")
          reader.offer_input(ev(key::RIGHT))
          expect(reader.offer_input(input)).to be true
          expect(reader.contents).to eq("漢漢") if input.id == key::BACKSPACE
          expect(orphan_wide_right?(reader.plane, 0)).to be(false), input.inspect
          expect(reader.plane.cursor).to eq((input.id == key::BACKSPACE) ? [0, 4] : [0, 0])
        end
      end
    end

    it "after Backspace, Ctrl+U and Ctrl+W the right halves of the wide glyphs of the view stay wide (before: width 0)" do
      [ev(key::BACKSPACE), ctrl("U"), ctrl("W")].each do |input|
        new_reader(rows: 1, cols: 8) do |reader|
          reader.write("漢漢漢")
          2.times { reader.move_left } # column 4: glyphs before and after the cursor
          expect(reader.offer_input(input)).to be true
          cell = Notcurses::FFI::NcCell.new
          widths = (0...8).map do |x|
            Notcurses::FFI.ncplane_at_yx_cell(reader.plane.to_ptr, 0, x, cell)
            cell[:width].tap { Notcurses::FFI.nccell_release(reader.plane.to_ptr, cell) }
          end
          lefts = (0...8).step(2).select { |x| reader.plane.at(y: 0, x: x).egc == "漢" } # left halves
          expect(lefts).not_to be_empty, input.inspect
          lefts.each do |x|
            expect([widths[x + 1], reader.plane.at(y: 0, x: x + 1).egc]).to eq([2, "漢"]), "#{input.inspect} x=#{x + 1}"
          end
        end
      end
    end

    it "the wide glyph written at the end of the row after those keys stays in the plane (before: corrupted heap, abort)" do
      skip "needs libc_malloc_debug from glibc" unless File.exist?("/usr/lib/libc_malloc_debug.so.0")
      script = <<~RUBY
        require 'notcurses'
        ev = ->(id, **o) { Notcurses::Input.synthesize(id, **o) }
        keys = [ev.(Notcurses::Key::BACKSPACE), ev.('U'.ord, modifiers: [:ctrl]), ev.('W'.ord, modifiers: [:ctrl])]
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true) do |nc|
          keys.each do |input|
            Notcurses::Reader.open(nc.stdplane.create_child(rows: 1, cols: 6)) do |reader|
              reader.write('漢漢漢')
              reader.move_right
              reader.offer_input(input)
              reader.move_right while reader.plane.cursor[1] < 4
              reader.write('漢') # in column 4: with the orphaned right half in 5 the C code wrote past the row
            end
          end
        end
        puts 'ok'
      RUBY
      env = {"TERM" => "xterm-256color", "LD_PRELOAD" => "/usr/lib/libc_malloc_debug.so.0", "MALLOC_CHECK_" => "3"}
      lib = File.expand_path("../../lib", __dir__)
      out, status = Open3.capture2e(env, NcHelpers::TIMEOUT, "-k", "5", "-s", "KILL", "30", RbConfig.ruby, "-I", lib, "-e", script,
        stdin_data: "")
      expect([status.exitstatus, out]).to eq([0, "ok\n"])
    end

    it "Backspace, Ctrl+U and Ctrl+W on column 0 clear it without corrupting the heap" do
      skip "needs libc_malloc_debug from glibc" unless File.exist?("/usr/lib/libc_malloc_debug.so.0")
      script = <<~'RUBY'
        require 'notcurses'
        ev = ->(id, **o) { Notcurses::Input.synthesize(id, **o) }
        keys = [ev.(Notcurses::Key::BACKSPACE), ev.('U'.ord, modifiers: [:ctrl]), ev.('W'.ord, modifiers: [:ctrl])]
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true) do |nc|
          keys.product(%w[a 漢]).each do |input, glyph|
            Notcurses::Reader.open(nc.stdplane.create_child(rows: 1, cols: 6)) do |reader|
              reader.write(glyph)
              reader.move_left # on the wide glyph: cursor in the middle, in column 1
              reader.move_right if glyph == 'a'
              reader.offer_input(input)
              raise "#{input.id} #{glyph}: #{reader.contents.inspect}" unless reader.contents.empty?
              reader.write('漢漢漢')
              reader.move_right while reader.plane.cursor[1] < 4
              reader.write('漢')
            end
          end
        end
        puts 'ok'
      RUBY
      env = {"TERM" => "xterm-256color", "LD_PRELOAD" => "/usr/lib/libc_malloc_debug.so.0", "MALLOC_CHECK_" => "3"}
      lib = File.expand_path("../../lib", __dir__)
      out, status = Open3.capture2e(env, NcHelpers::TIMEOUT, "-k", "5", "-s", "KILL", "30", RbConfig.ruby, "-I", lib, "-e", script,
        stdin_data: "")
      expect([status.exitstatus, out]).to eq([0, "ok\n"])
    end

    it "a zero-width character in the last column is discarded (before: cursor past the row, text lost)" do
      new_reader(rows: 1, cols: 8) do |reader|
        reader.write("Mi piace")
        expect(reader.plane.cursor).to eq([0, 7])
        expect([0x2764, 0xFE0F].map { |cp| reader.offer_input(ev(cp)) }).to eq([true, true]) # "❤️" typed
        expect([reader.plane.cursor, reader.contents]).to eq([[0, 7], "Mi piac❤"])
        expect(reader.offer_input(ev("x".ord))).to be true
        expect(reader.contents).to eq("Mi piacx")
      end
      ["\u200B", "\u0301"].each do |zw|
        new_reader(rows: 1, cols: 8) do |reader|
          reader.write("Mi piace").write(zw)
          expect(reader.plane.cursor).to eq([0, 7]), zw.inspect
          expect(reader.write("x").contents).to eq("Mi piacx")
        end
      end
      new_reader(rows: 1, cols: 8) do |reader| # before the last column it has a cell of its own, as before
        expect(reader.write("ab\u200Bc").contents).to eq("ab\u200Bc")
        expect(reader.plane.cursor).to eq([0, 4])
      end
    end

    it "Backspace and a key to the left after a zero-width character in the last column (before: abort)" do
      script = <<~'RUBY'
        require 'notcurses'
        ev = ->(id, **o) { Notcurses::Input.synthesize(id, **o) }
        keys = { 'left' => ev.(Notcurses::Key::LEFT), 'ctrl_b' => ev.('B'.ord, modifiers: [:ctrl]),
                 'ctrl_w' => ev.('W'.ord, modifiers: [:ctrl]) }
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true) do |nc|
          Notcurses::Reader.open(nc.stdplane.create_child(rows: 1, cols: 8)) do |reader|
            reader.write('Mi piace')
            [0x2764, 0xFE0F].each { |cp| reader.offer_input(ev.(cp)) }
            reader.offer_input(ev.(Notcurses::Key::BACKSPACE))
            ARGV[0] == 'move_left' ? reader.move_left : reader.offer_input(keys.fetch(ARGV[0]))
            raise "cursor #{reader.plane.cursor}" unless ARGV[0] == 'ctrl_w' || reader.plane.cursor == [0, 5]
          end
        end
        puts 'ok'
      RUBY
      lib = File.expand_path("../../lib", __dir__)
      %w[left ctrl_b ctrl_w move_left].each do |final|
        out, status = Open3.capture2e({"TERM" => "xterm-256color"}, NcHelpers::TIMEOUT, "-k", "5", "-s", "KILL", "30",
          RbConfig.ruby, "-I", lib, "-e", script, final, stdin_data: "")
        expect([status.exitstatus, out]).to eq([0, "ok\n"]), final
      end
    end

    it "write does not lose the graphemes that notcurses splits" do
      # keycap, flag and Devanagari conjunct: notcurses splits them, each piece has a cell
      ["1\u{FE0F}\u{20E3}x", "\u{1F1EE}\u{1F1F9}x", "क\u094Dषx"].each do |text|
        new_reader(rows: 1, cols: 10) do |reader|
          expect([reader.write(text).contents, reader.plane.cursor]).to eq([text, [0, 3]]), text.inspect
        end
      end
      {"\u{1F44D}\u{1F3FD}x" => [0, 3], "e\u0301x" => [0, 2], "❤\u{FE0F}x" => [0, 2]}.each do |text, cursor|
        new_reader(rows: 1, cols: 10) do |reader|
          expect([reader.write(text).contents, reader.plane.cursor]).to eq([text, cursor]), text.inspect
        end
      end
      # U+2028 depends on the wcwidth of the libc (egcpool.h:134-141). glibc: -1, nccell_load reads 1 byte and the C
      # code receives the whole character, which it rejects. macOS: 0, U+2028 is a whole EGC and the C code writes it.
      new_reader(rows: 1, cols: 10) do |reader|
        if ::FFI::Platform.mac?
          expect(reader.write("a\u2028b").contents).to eq("a\u2028b")
        else
          expect { reader.write("a\u2028b") }.to raise_error(Notcurses::WidgetError, /"\\u2028"/)
          expect(reader.contents).to eq("a")
        end
      end
    end

    it "write raises WidgetError if nccell_load fails (for example with the egcpool of the view full)" do
      new_reader(rows: 1, cols: 10) do |reader|
        allow(Notcurses::FFI).to receive(:nccell_load).and_return(-1)
        expect(Notcurses::FFI).not_to receive(:ncreader_write_egc)
        expect { reader.write("1\u{FE0F}\u{20E3}x") }.to raise_error(Notcurses::WidgetError, /nccell_load/)
      end
    end

    it "if nccell_load fails in the middle of a grapheme the first piece stays written and the rest does not reach the C code" do
      new_reader(rows: 1, cols: 10) do |reader|
        calls = 0
        allow(Notcurses::FFI).to receive(:nccell_load).and_wrap_original { |m, *a| ((calls += 1) == 1) ? m.call(*a) : -1 }
        allow(Notcurses::FFI).to receive(:ncreader_write_egc).and_call_original
        expect { reader.write("1\u{FE0F}\u{20E3}") }.to raise_error(Notcurses::WidgetError, /nccell_load/)
        expect(Notcurses::FFI).to have_received(:ncreader_write_egc).once
        expect(reader.contents).to eq("1\u{FE0F}")
      end
    end

    it "a zero-width piece of a split grapheme, on the last column, is discarded" do
      new_reader(rows: 1, cols: 5) do |reader|
        reader.write("abcd1\u{FE0F}\u{20E3}") # U+20E3 stays alone on the last column
        expect(reader.plane.cursor).to eq([0, 4])
        expect(reader.write("x").contents).to eq("abcdx")
      end
    end

    it "contents does not make the egcpool of the view grow" do
      text = "e#{"\u0301" * 50}" * 10 # 10 EGCs of 101 bytes: they fit in the egcpool of the view
      new_reader(rows: 1, cols: 10) do |reader|
        reader.write(text)
        expect(20_000.times.count { reader.contents == text }).to eq(20_000) # before: WidgetError after about 16,450
      end
    end

    # ICH-789: contents reads the view with the FFI (not with Plane#contents); a cell that ncplane_at_yx_cell does not
    # copy (egcpool full, ICH-490) is read with ncplane_at_yx, as in Plane#contents.
    it "contents reads with ncplane_at_yx a cell that ncplane_at_yx_cell does not copy" do
      new_reader(rows: 1, cols: 4) do |reader|
        reader.write("ab")
        failed = false
        allow(Notcurses::FFI).to receive(:ncplane_at_yx_cell).and_wrap_original do |m, *args|
          next m.call(*args) if failed

          failed = true
          -1
        end
        expect(reader.contents).to eq("ab")
        expect(failed).to be(true)
      end
    end

    it "a failed move of the cursor of the view raises WidgetError before the C call" do
      new_reader(rows: 1, cols: 8) do |reader|
        reader.write("abc")
        allow(Notcurses::FFI).to receive(:ncplane_cursor_move_yx).and_return(-1)
        expect(Notcurses::FFI).not_to receive(:ncreader_move_left)
        expect { reader.move_left }.to raise_error(Notcurses::WidgetError, /ncplane_cursor_move_yx/)
      end
      allow(Notcurses::FFI).to receive(:ncplane_cursor_move_yx).and_call_original
      new_reader(rows: 1, cols: 8) do |reader|
        reader.write("abc")
        allow(Notcurses::FFI).to receive(:ncplane_cursor_move_yx).and_return(0, -1) # prepare!, then the workaround
        expect(Notcurses::FFI).not_to receive(:ncreader_offer_input)
        expect { reader.offer_input(ev(key::BACKSPACE)) }.to raise_error(Notcurses::WidgetError, /ncplane_cursor_move_yx/)
      end
    end

    it "the shortcuts with Ctrl and Alt" do
      new_reader(rows: 1, cols: 10) do |reader|
        reader.write("uno due")
        expect(reader.offer_input(ctrl("A"))).to be true
        expect(reader.plane.cursor).to eq([0, 0])
        expect(reader.offer_input(ctrl("F"))).to be true
        expect(reader.offer_input(ctrl("B"))).to be true
        expect(reader.plane.cursor).to eq([0, 0])
        expect(reader.offer_input(alt("f"))).to be true
        expect(reader.plane.cursor).to eq([0, 3])
        expect(reader.offer_input(ctrl("E"))).to be true
        expect(reader.plane.cursor).to eq([0, 9])
        expect(reader.offer_input(alt("b"))).to be true
        expect(reader.plane.cursor).to eq([0, 3])
        reader.offer_input(ctrl("E"))
        reader.move_left
        reader.move_left
        expect(reader.offer_input(ctrl("W"))).to be true
        expect(reader.contents).to eq("uno ")
        expect(reader.offer_input(ctrl("U"))).to be true
        expect(reader.contents).to eq(" ") # column 0 too (3.0.18 left it: 'u ')
        expect(reader.plane.cursor).to eq([0, 0])
        expect(reader.offer_input(ctrl("a"))).to be false # the letters with Ctrl arrive in upper case
        expect(reader.offer_input(ctrl("Z"))).to be false
        expect(reader.offer_input(alt("x"))).to be false
      end
    end

    it "no_cmd_keys leaves Ctrl and Alt to the application" do
      new_reader(no_cmd_keys: true) do |reader|
        reader.write("ab")
        expect(reader.offer_input(ctrl("A"))).to be false
        expect(reader.offer_input(alt("b"))).to be false
        expect(reader.offer_input(ev("q".ord, modifiers: [:ctrl], eff_text: "q"))).to be false
        expect(reader.plane.cursor).to eq([0, 2])
        expect(reader.contents).to eq("ab")
      end
    end

    it "move_left, move_right, move_up and move_down say whether the cursor has moved" do
      new_reader(rows: 2, cols: 3) do |reader|
        expect(reader.move_left).to be false
        expect(reader.move_up).to be false
        expect(reader.move_right).to be true
        expect(reader.move_down).to be true
        expect(reader.plane.cursor).to eq([1, 1])
        expect(reader.move_down).to be false
        expect(reader.move_right).to be true
        expect(reader.move_right).to be false # last column of the last row
        expect(reader.move_up).to be true
        expect(reader.move_right).to be true # from the last column to the start of the row below
        expect(reader.plane.cursor).to eq([1, 0])
        expect(reader.move_left).to be true # from column 0 to the last column of the row above
        expect(reader.plane.cursor).to eq([0, 2])
      end
    end

    it "clear empties the text and brings the cursor back to (0, 0)" do
      new_reader do |reader|
        reader.write("testo")
        expect(reader.clear).to equal(reader)
        expect(reader.contents).to eq("")
        expect(reader.plane.cursor).to eq([0, 0])
      end
    end

    it "protects the view and the hidden text from the changes to the plane" do
      new_reader(rows: 1, cols: 5) do |reader|
        reader.write("abc")
        reader.plane.move_cursor(0, 0) # the C code would misalign view and text (read outside the plane)
        expect(reader.move_left).to be true
        expect(reader.plane.cursor).to eq([0, 2])
        reader.plane.autogrow = true
        expect { reader.write("d") }.to raise_error(Notcurses::WidgetError, /autogrow/)
        reader.plane.autogrow = false
        reader.plane.scrolling = true
        expect { reader.offer_input(ev("d".ord)) }.to raise_error(Notcurses::WidgetError)
        reader.plane.scrolling = false
        reader.plane.resize(1, 8)
        expect { reader.move_right }.to raise_error(Notcurses::WidgetError, /resized/)
        reader.plane.resize(1, 5)
        expect(reader.move_right).to be true
        expect(reader.contents).to eq("abc")
      end
    end

    it "rejects the stdplane, the plane of a widget, planes with scrolling or autogrow and invalid options" do
      expect { described_class.new(std) }.to raise_error(Notcurses::WidgetError, /stdplane/)
      new_reader do |reader|
        expect { described_class.new(reader.plane) }.to raise_error(Notcurses::WidgetError, /widget/)
        expect(reader.contents).to eq("")
      end
      plane = new_plane
      plane.scrolling = true
      expect { described_class.new(plane) }.to raise_error(Notcurses::WidgetError, /scrolling/)
      plane.scrolling = false
      plane.autogrow = true
      expect { described_class.new(plane) }.to raise_error(Notcurses::WidgetError, /autogrow/)
      plane.autogrow = false
      expect { described_class.new(plane, cursor: 1) }.to raise_error(TypeError)
      expect { described_class.new(plane, no_cmd_keys: nil) }.to raise_error(TypeError)
      # HORSCROLL is not offered: with two wide glyphs the C code terminates the process (assertion xproject >= 0)
      expect { described_class.new(plane, horizontal_scroll: true) }.to raise_error(ArgumentError)
      expect(plane).to be_owned
      plane.close
    end

    it "cursor: true is accepted and the close turns the cursor off without errors" do
      new_reader(cursor: true) { |reader| reader.write("a") }
    end

    it "with cursor: false each redraw turns off again the cursor of the terminal, which the C code turns on (before: it stayed on)" do
      nc.cursor_disable # known state (the context belongs to the whole file): hidden
      new_reader do |reader|
        expect(Notcurses::FFI).to receive(:notcurses_cursor_disable).exactly(4).times.and_call_original
        reader.write("a")
        reader.offer_input(ev(key::BACKSPACE))
        reader.move_right
        reader.offer_input(ev("b".ord))
      end
      expect(Notcurses::FFI).not_to receive(:notcurses_cursor_disable)
      expect(nc.cursor_disable).to equal(nc) # still hidden for the wrapper: idempotent, without calling the C code
    end

    it "with cursor: false the redraw puts the cursor that is on back at the position of Context#cursor_enable" do
      nc.cursor_enable(y: 1, x: 2)
      new_reader do |reader|
        expect(Notcurses::FFI).to receive(:notcurses_cursor_enable).with(nc.to_ptr, 1, 2).twice.and_call_original
        reader.write("a")
        reader.move_left
      end
      # without a tty the C code does not turn off the cursor that is on, and cursor_disable raises: a reader with
      # cursor: true makes the state unknown, and cursor_disable tolerates it
      new_reader(cursor: true) { |reader| reader.write("a") }
      expect(nc.cursor_disable).to equal(nc)
    end

    # one call of each operation that redraws: each redraw of the C code turns the cursor on
    def redraw_all(reader)
      reader.write("ab")
      reader.offer_input(ev(key::BACKSPACE))
      reader.offer_input(ctrl("U"))
      reader.offer_input(ctrl("W"))
      reader.move_left
      reader.move_right
      reader.move_up
      reader.move_down
    end

    it "after a reader with cursor: true, a reader with cursor: false turns the cursor off again at each redraw (ICH-580, before: on)" do
      nc.cursor_disable
      new_reader(cursor: true) { |reader| reader.write("a") }
      new_reader do |reader|
        expect(Notcurses::FFI).to receive(:notcurses_cursor_disable).exactly(8).times.and_call_original
        redraw_all(reader)
      end
    end

    it "after a reader with cursor: true, a reader with cursor: false restores the cursor of cursor_enable (ICH-580, before: on in the field)" do
      nc.cursor_enable(y: 1, x: 2)
      new_reader(cursor: true) { |reader| reader.write("a") }
      new_reader do |reader|
        expect(Notcurses::FFI).to receive(:notcurses_cursor_enable).with(nc.to_ptr, 1, 2).exactly(8).times.and_call_original
        redraw_all(reader)
      end
    end

    it "cursor_enable and cursor_disable with an open reader with cursor: true apply to the readers with cursor: false (ICH-580)" do
      new_reader(cursor: true) do |reader|
        reader.write("a")
        nc.cursor_enable(y: 1, x: 2)
        reader.write("b") # the reader with cursor: true turns the cursor on again in the field
        new_reader do |other|
          expect(Notcurses::FFI).to receive(:notcurses_cursor_enable).with(nc.to_ptr, 1, 2).exactly(8).times.and_call_original
          redraw_all(other)
        end
        reader.write("c") # state of the C code unknown again: cursor_disable calls the C code and tolerates the error
        nc.cursor_disable
        reader.write("d")
        new_reader do |other|
          expect(Notcurses::FFI).to receive(:notcurses_cursor_disable).exactly(8).times.and_call_original
          redraw_all(other)
        end
      end
    end

    it "with cursor: true the reader leaves the cursor of the terminal on in the field, as notcurses wants" do
      new_reader(cursor: true) do |reader|
        expect(Notcurses::FFI).not_to receive(:notcurses_cursor_disable)
        expect(Notcurses::FFI).not_to receive(:notcurses_cursor_enable)
        reader.write("a")
        reader.move_left
      end
    end

    it "Context#cursor_disable does not raise if the close of a reader with cursor: true has already turned the cursor off" do
      nc.cursor_enable(y: 1, x: 2)
      new_reader(cursor: true) { |reader| reader.write("a") }
      expect(nc.cursor_disable).to equal(nc)
    end

    it "close destroys the view and the hidden plane, is idempotent and then the methods raise ClosedError" do
      plane = new_plane
      reader = described_class.new(plane)
      reader.write("x")
      expect(reader.close).to be_nil
      expect([reader, plane]).to all(be_closed)
      expect(reader.destroy).to be_nil
      expect { reader.contents }.to raise_error(Notcurses::ClosedError)
      expect { reader.write("a") }.to raise_error(Notcurses::ClosedError)
      expect { reader.offer_input(ev("a".ord)) }.to raise_error(Notcurses::ClosedError)
      expect { reader.clear }.to raise_error(Notcurses::ClosedError)
      expect { reader.move_left }.to raise_error(Notcurses::ClosedError)
      expect { reader.move_right }.to raise_error(Notcurses::ClosedError)
      expect { reader.move_up }.to raise_error(Notcurses::ClosedError)
      expect { reader.move_down }.to raise_error(Notcurses::ClosedError)
      expect { reader.plane }.to raise_error(Notcurses::ClosedError)
    end

    it "open with a block returns the value of the block and closes the reader" do
      kept = nil
      result = new_reader do |reader|
        kept = reader
        reader.write("ciao").contents
      end
      expect(result).to eq("ciao")
      expect(kept).to be_closed
    end

    it "cannot be created inside a callback called by notcurses" do
      parent = std.create_child(rows: 3, cols: 3)
      target = new_plane
      parent.create_child(rows: 1, cols: 1, resize: ->(_p) { described_class.new(target) })
      expect { parent.resize(4, 4) }.to raise_error(Notcurses::WidgetError, /callback/)
      parent.family_destroy
      target.close
    end

    # ICH-789: initialize, contents, clear, offer_input, put_egc, moved?, wrap_backspace and rewind_wide_backspace read
    # scrolling?, autogrow?, dims, cursor, contents and abs_yx on the received plane: Plane methods that call to_ptr.
    # Now the reads are direct FFI calls on Util.ptr_of.
    describe "plane with a redefined to_ptr (ICH-789)" do
      it "new reads scrolling, autogrow, dims and cursor with the direct FFI, without to_ptr" do
        plane = watch_to_ptr(new_plane)
        reader = described_class.new(plane)
        expect(to_ptr_calls(plane)).to be_empty
        reader.close
        expect { described_class.new(plane) }.to raise_error(Notcurses::ClosedError)
      end

      it "contents, clear, write, move_right and offer_input read content and cursor without to_ptr" do
        reader = new_reader(rows: 2, cols: 5)
        plane = reader.plane
        watch_to_ptr(plane)
        expect(reader.contents).to eq("")
        expect(reader.write("ab")).to equal(reader)
        expect(reader.move_right).to be(true)
        expect(reader.clear).to equal(reader)
        expect(reader.offer_input(ev(key::DOWN))).to be(true)
        expect(to_ptr_calls(plane)).to be_empty
        reader.close
      end

      it "wrap_backspace and rewind_wide_backspace read abs_yx with the direct FFI, without to_ptr" do
        reader = new_reader(rows: 2, cols: 5, cursor: true)
        plane = reader.plane
        watch_to_ptr(plane)
        reader.write("a")
        reader.move_left
        reader.move_down
        expect(reader.offer_input(ev(key::BACKSPACE))).to be(true)
        reader.clear
        reader.write("漢a")
        2.times { expect(reader.offer_input(ev(key::BACKSPACE))).to be(true) }
        expect(to_ptr_calls(plane)).to be_empty
        reader.close
      end
    end
  end

  describe "closing by the context (notcurses_stop with a live reader: double free in 3.0.18)" do
    it "Context#close closes the open readers" do
      readers = []
      planes = []
      NcHelpers.open_context do |nc|
        2.times { planes << nc.stdplane.create_child(rows: 1, cols: 5) }
        planes.each { |plane| readers << described_class.new(plane).write("ab") }
      end
      expect(readers + planes).to all(be_closed)
    end

    it "Context#drop_planes closes the open readers" do
      NcHelpers.open_context do |nc|
        reader = described_class.new(nc.stdplane.create_child(rows: 1, cols: 5))
        reader.write("ab")
        nc.drop_planes
        expect(reader).to be_closed
        expect(nc.stats.planes).to eq(1)
      end
    end
  end

  # ICH-745: the same form as Plane#half_at; the case runs in a child process (rule 11).
  it "an asynchronous exception at the creation of the cell of wide_right_cell? reaches the caller (before: SIGSEGV)" do
    skip "#{NcHelpers::MALLOC_DEBUG} is missing" unless File.exist?(NcHelpers::MALLOC_DEBUG)

    script = NcHelpers.cell_interrupt_script("wide_right_cell?",
      "begin; rd.send(:wide_right_cell?, pl.to_ptr, 0, 1); ensure; rd.close; end",
      setup: "pl.putstr('漢', y: 0, x: 0); rd = Notcurses::Reader.open(nc.stdplane.create_child(rows: 1, cols: 6))")
    expect(NcHelpers.heap_check(script)).to eq([0, "interrupted\n"])
  end
end
