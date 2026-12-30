# frozen_string_literal: true

require "pty"
require "io/console"

# Fake terminal that keeps the text of its screen and its scrollback, for
# spec/integration/scroll_spec.rb: it follows the sequences that notcurses
# writes with the xterm-256color terminfo entry (cursor moves, line feed,
# scroll, erase, alternate screen) and ignores styles and colors. It answers the
# queries of the init.
#
# The child process asks for a snapshot with an OSC of its own, written on the
# same pty after a frame ({MARK}): it arrives in order with the frames, so the
# child does not wait for an answer.
#
# Like {SlowTerminal} it lives in the rspec process: a child that holds the GVL
# during a write does not stop the reader.
class ScreenTerminal
  TOKEN = /\A(?:\e[P_].*?\e\\|\e\].*?(?:\a|\e\\)|\e\[[0-?]*[ -\/]*[@-~]|\e[()*+].|\e[^\[\]P_()*+]
           |[\xC2-\xDF][\x80-\xBF]|[\xE0-\xEF][\x80-\xBF]{2}|[\xF0-\xF4][\x80-\xBF]{3}|[\x00-\x1A\x1C-\x7F])/mnx
  # OSC with the label of a snapshot.
  MARK = /\A\e\]7777;(.*)\a\z/mn
  WIDE = 0x2E80..0xFFDC

  # Screen, scrollback, whether the screen is the alternate one.
  Snapshot = Struct.new(:rows, :scrollback, :alternate)

  # @return [String] path of the slave, to open in the child process
  attr_reader :path

  # @param rows [Integer]
  # @param cols [Integer]
  # @param text [String] output of the shell before the child starts
  def initialize(rows, cols, text: "")
    @rows = rows
    @cols = cols
    @screens = {primary: blank, alternate: blank}
    @current = :primary
    @scrollback = []
    @y = @x = 0
    @buffer = "".b
    @snapshots = {}
    @lock = Mutex.new
    feed(text.b)
    @master, @slave = PTY.open
    @slave.winsize = [rows, cols]
    @path = @slave.path
    @thread = Thread.new { pump } # rubocop:disable ThreadSafety/NewThread -- reader of the pty
  end

  # @param label [String] label of the OSC
  # @param timeout [Numeric] seconds to wait for the reader
  # @return [Snapshot, nil] nil if the child has not asked for it
  def snapshot(label, timeout: 5)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    loop do
      found = @lock.synchronize { @snapshots[label] }
      return found if found || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.005
    end
  end

  def close
    @slave.close
    @master.close
    @thread.join(1) || @thread.kill
  end

  private

  def blank = Array.new(@rows) { blank_row }
  def blank_row = Array.new(@cols, " ")
  def screen = @screens.fetch(@current)

  def pump
    loop { feed(@master.readpartial(65_536)) }
  rescue IOError, Errno::EIO
    nil
  end

  # A sequence split between two reads stays in the buffer until the next read.
  def feed(data)
    @buffer << data
    while (token = @buffer.slice!(TOKEN))
      handle(token)
    end
  end

  def handle(token)
    if (label = token[MARK, 1]) then @lock.synchronize { @snapshots[label.force_encoding(Encoding::UTF_8)] = shot }
    elsif token.start_with?("\e[") then csi(token)
    elsif token == "\n" then line_feed
    elsif token == "\r" then @x = 0
    elsif token == "\b" then @x = [@x - 1, 0].max
    elsif token == "\e7" then @saved = [@y, @x]
    elsif token == "\e8" then @y, @x = @saved || [0, 0]
    elsif !token.start_with?("\e") && token.ord >= 0x20 then print_char(token.force_encoding(Encoding::UTF_8))
    end
  end

  def shot = Snapshot.new(screen.map { |row| row.join.rstrip }, @scrollback.map { |row| row.join.rstrip }, @current == :alternate)

  # A missing parameter, or 0, counts as 1 for the moves. Of the private
  # sequences only the alternate screen counts: "\e[?1;1;0S" asks for the sixel
  # colors, it does not scroll.
  def csi(token)
    params = token[2..-2]
    final = token[-1]
    if params.match?(/\A[<=>?]/)
      alternate(final == "h") if params == "?1049" && "hl".include?(final)
      return
    end
    first, second = params.split(";").map(&:to_i)
    count = [first.to_i, 1].max
    case final
    when "A" then @y = [@y - count, 0].max
    when "B" then @y = [@y + count, @rows - 1].min
    when "C" then @x = [@x + count, @cols - 1].min
    when "D" then @x = [@x - count, 0].max
    when "G" then @x = [count, @cols].min - 1
    when "d" then @y = [count, @rows].min - 1
    when "H"
      @y = [count, @rows].min - 1
      @x = second.to_i.clamp(1, @cols) - 1
    when "S" then count.times { scroll }
    when "J" then erase_display(first.to_i)
    when "K" then erase_line(first.to_i)
    when "X" then blank_cells(@x...[@x + count, @cols].min)
    when "c" then @master.write("\e[?62;22c") if params.empty?
    when "n" then @master.write("\e[#{@y + 1};#{[@x, @cols - 1].min + 1}R") if params == "6"
    end
  end

  # The primary screen keeps its text while the alternate one is on, which
  # starts empty.
  def alternate(on)
    @screens[:alternate] = blank if on
    @current = on ? :alternate : :primary
  end

  def erase_display(mode)
    first, last = {0 => [@y + 1, @rows], 1 => [0, @y], 2 => [0, @rows]}.fetch(mode, [0, 0])
    (first...last).each { |y| screen[y] = blank_row }
    erase_line(mode) if mode < 2
  end

  def erase_line(mode)
    from, to = {0 => [@x, @cols], 1 => [0, @x + 1], 2 => [0, @cols]}.fetch(mode)
    blank_cells(from...to)
  end

  # Clears the columns, and the other half of a wide character that they cut.
  def blank_cells(columns)
    row = screen[@y]
    row[columns.begin - 1] = " " if columns.begin.positive? && row[columns.begin] == ""
    row[columns.end] = " " if row[columns.end] == ""
    row.fill(" ", columns)
  end

  def line_feed
    if @y == @rows - 1 then scroll
    else @y += 1
    end
  end

  # Only the rows of the primary screen enter the scrollback.
  def scroll
    row = screen.shift
    @scrollback << row if @current == :primary
    screen << blank_row
  end

  # After a character in the last column the cursor waits past the edge, and the
  # next character wraps (am and xenl of terminfo). The right half of a wide
  # character is an empty string.
  def print_char(char)
    width = WIDE.cover?(char.ord) ? 2 : 1
    if @x + width > @cols
      @x = 0
      line_feed
    end
    blank_cells(@x...(@x + width))
    screen[@y][@x] = char
    screen[@y][@x + 1] = "" if width == 2
    @x += width
  end
end
