# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# A Markdown viewer in the style of glow, without other libraries:
#
#   ruby -Ilib examples/markdown/app.rb [file.md]
#
# Without a file it shows examples/markdown/markdown.md. It reads headings, paragraphs,
# lists, tasks, quotes, tables, rules, code blocks and images; Ruby code is
# highlighted with Ripper, which comes with Ruby. The images are drawn in pixels
# where the terminal can (Kitty, Ghostty), in half-block cells elsewhere. An
# image as tall as a row of text stays inside its line.
#
# Arrows, j, k or the wheel scroll by row, Space, b, PgUp and PgDn by page, Home
# and End go to the ends, q or Esc quit.
#
# It covers common documents, not every rule of CommonMark.

require "notcurses"
require "cgi/escape"
require "ripper"
require "strscan"

# Colors and styles of a piece of text: fg:, bg: (0xRRGGBB) and styles:.
module Theme
  CODE_BG = 0x262633
  TITLE = {fg: 0xfff7db, bg: 0xf25d94, styles: [:bold]}.freeze
  HEADING = {fg: 0xf25d94, styles: [:bold]}.freeze
  SUBHEADING = {fg: 0x5fafff, styles: [:bold]}.freeze
  CODE = {fg: 0xff8787, bg: CODE_BG}.freeze
  BLOCK = {fg: 0xd0d0d0, bg: CODE_BG}.freeze
  LINK = {fg: 0x5fafff, styles: [:underline]}.freeze
  DIM = {fg: 0x888b7e}.freeze
  MARK = {fg: 0x00c878, styles: [:bold]}.freeze
  QUOTE = {fg: 0xb0b0b0, styles: [:italic]}.freeze

  RUBY = {
    comment: {fg: 0x7f8c98, styles: [:italic]}, keyword: {fg: 0xf25d94}, string: {fg: 0xa5d65f},
    number: {fg: 0xffb86c}, constant: {fg: 0x5fd7d7}, symbol: {fg: 0xc792ea}, variable: {fg: 0x82aaff},
    method: {fg: 0xffd75f}
  }.transform_values { |look| look.merge(bg: CODE_BG) }.freeze

  def self.merge(look, other)
    look.merge(other) { |key, a, b| (key == :styles) ? a | b : b }
  end
end

# The blocks of a document, as arrays: [:heading, level, text], [:text, text],
# [:list, items], [:quote, blocks], [:code, language, code],
# [:table, aligns, rows] and [:rule].
class Blocks
  FENCE = /\A {0,3}(`{3,}|~{3,})\s*([^\s`]*)/
  HEADING = /\A {0,3}(\#{1,6})(?:\s+(.*?))?(?:\s+#+)?\s*\z/
  RULE = /\A {0,3}([-*_])(?:\s*\1){2,}\s*\z/
  QUOTE = /\A {0,3}> ?/
  ITEM = /\A( {0,3})([-*+]|\d{1,9}[.)])( +|\z)/
  DELIMITER = /\A\s*\|?\s*:?-+:?\s*(?:\|\s*:?-+:?\s*)*\|?\s*\z/

  def self.parse(text)
    text = text.scrub.gsub(/\r\n?/, "\n").gsub("\t", "    ").gsub(/<!--.*?-->/m, "")
    new(text.gsub(/[^\P{Cntrl}\n]/, "").split("\n")).parse
  end

  def initialize(lines)
    @lines = lines
  end

  def parse
    blocks = []
    blocks << block until skip_blank
    blocks
  end

  private

  def skip_blank
    @lines.shift while @lines.first&.strip&.empty?
    @lines.empty?
  end

  def block
    case @lines.first
    when FENCE then fence($1, $2)
    when HEADING
      @lines.shift
      [:heading, $1.size, $2.to_s]
    when RULE
      @lines.shift
      [:rule]
    when QUOTE then [:quote, Blocks.new(take { |line| line.match?(QUOTE) }.map { |line| line.sub(QUOTE, "") }).parse]
    when ITEM then list
    when /\A {4}/ then [:code, "", take { |line| line.match?(/\A {4}|\A\s*\z/) }.map { |line| line.delete_prefix("    ") }.join("\n").rstrip]
    else table? ? table : paragraph
    end
  end

  def take
    count = @lines.index { |line| !yield(line) } || @lines.size
    @lines.shift(count)
  end

  def fence(mark, language)
    @lines.shift
    close = /\A {0,3}#{Regexp.escape(mark)}#{Regexp.escape(mark[0])}*\s*\z/
    code = take { |line| !line.match?(close) }
    @lines.shift
    [:code, language.downcase, code.join("\n")]
  end

  # Each item is [mark, blocks]: its lines are the ones indented as its text.
  def list
    items = []
    ordered = @lines.first[ITEM, 2].match?(/\d/)
    while (match = ITEM.match(@lines.first.to_s)) && match[2].match?(/\d/) == ordered && !@lines.first.match?(RULE)
      indent = [match[0].size, match[1].size + match[2].size + 4].min
      first = @lines.shift[indent..].to_s
      rest = []
      rest << @lines.shift while @lines.any? && (inside?(@lines.first, indent) || goes_on?(rest.last, @lines.first))
      items << [match[2], Blocks.new([first, *rest.map { |line| line.sub(/\A {0,#{indent}}/, "") }]).parse]
      skip_blank
    end
    [:list, items]
  end

  def inside?(line, indent) = line.strip.empty? || line[/\A */].size >= indent

  # The text of an item can go on without its indentation, but not after an empty line.
  def goes_on?(previous, line) = !starts_block?(line) && (previous.nil? || !previous.strip.empty?)

  def starts_block?(line) = [FENCE, HEADING, RULE, QUOTE, ITEM].any? { |rule| line.match?(rule) }

  def table? = @lines[0].include?("|") && @lines[1].to_s.include?("-") && @lines[1].match?(DELIMITER) && @lines[1].include?("|")

  def table
    header, delimiter = @lines.shift(2)
    aligns = cells(delimiter).map { |cell| align(cell) }
    rows = [header, *take { |line| line.include?("|") }].map do |line|
      row = cells(line).first(aligns.size)
      row.fill("", row.size...aligns.size)
    end
    [:table, aligns, rows]
  end

  def align(cell)
    return :left unless cell.end_with?(":")

    cell.start_with?(":") ? :center : :right
  end

  def cells(line) = line.strip.delete_prefix("|").delete_suffix("|").split(/(?<!\\)\|/, -1).map { |cell| cell.strip.gsub("\\|", "|") }

  def paragraph
    text = [@lines.shift]
    until @lines.empty? || @lines.first.strip.empty?
      if @lines.first.match?(/\A {0,3}(?:=+|-+)\s*\z/)
        return [:heading, @lines.shift.include?("=") ? 1 : 2, text.join(" ").strip]
      end
      break if starts_block?(@lines.first)

      text << @lines.shift
    end
    [:text, text.map(&:lstrip).join("\n")]
  end
end

# The text inside a block, as pieces [text, look]. An image is the piece
# [alt, look with image: path].
class Inline
  LABEL = /(?:!\[[^\]]*\]\([^)]*\)|\\.|[^\[\]\\])*/
  TARGET = /\(\s*<?([^)\s>]*)>?(?:\s+(?:"[^"]*"|'[^']*'))?\s*\)/
  IMAGE = /!\[([^\]]*)\]#{TARGET}/
  LINK = /\[(#{LABEL})\]#{TARGET}/
  PAIRS = {"**" => :bold, "__" => :bold, "~~" => :struck, "*" => :italic, "_" => :italic}.freeze

  def self.parse(text, look = {}) = new(text, look).parse

  def initialize(text, look)
    @scanner = StringScanner.new(text)
    @look = look
    @pieces = []
  end

  def parse
    add(*step) until @scanner.eos?
    @pieces
  end

  private

  def add(text, look = @look)
    text.is_a?(Array) ? @pieces.concat(text) : @pieces << [text, look]
  end

  def step
    if @scanner.scan(/\\([[:punct:]])/) then @scanner[1]
    elsif @scanner.scan(/(?: {2,}|\\)\n|<br\s*\/?>\n?/) then "\n"
    elsif @scanner.scan(/\s+/) then " "
    elsif @scanner.scan(/(`+)(.+?)(?<!`)\1(?!`)/m) then [@scanner[2].tr("\n", " "), Theme.merge(@look, Theme::CODE)]
    elsif @scanner.scan(IMAGE) then [@scanner[1], @look.merge(image: @scanner[2])]
    elsif @scanner.scan(LINK) then [link(@scanner[1], @scanner[2])]
    elsif @scanner.scan(/<(https?:[^\s>]+)>/) then [@scanner[1], Theme.merge(@look, Theme::LINK)]
    elsif @scanner.scan(/<\/?[a-zA-Z][\w-]*(?:\s[^>]*)?\/?>/) then ""
    elsif (inner = emphasis) then [inner]
    else CGI.unescapeHTML(@scanner.scan(/&\w+;|&#\w+;|[^\\\s`!\[<*_~&]+|./m))
    end
  end

  def link(label, target)
    pieces = Inline.parse(label, Theme.merge(@look, Theme::LINK))
    return pieces if target.start_with?("#") || label == target || pieces.any? { |_, look| look[:image] }

    pieces << [" (#{target})", Theme.merge(@look, Theme::DIM)]
  end

  def emphasis
    mark = @scanner.check(/\*\*|__|~~|\*|_/) or return
    word = mark.start_with?("_") ? "(?![[:alnum:]])" : ""
    return if !word.empty? && @pieces.last&.first.to_s.match?(/[[:alnum:]]\z/)

    quoted = Regexp.escape(mark)
    return unless @scanner.scan(/#{quoted}(?=\S)(.+?)(?<=\S)#{quoted}(?!#{Regexp.escape(mark[0])})#{word}/m)

    Inline.parse(@scanner[1], Theme.merge(@look, {styles: [PAIRS[mark]]}))
  end
end

# Colors for Ruby code, from the tokens of Ripper.
module RubyCode
  KINDS = {
    on_comment: :comment, on_embdoc: :comment, on_embdoc_beg: :comment, on_embdoc_end: :comment,
    on_kw: :keyword, on_const: :constant, on_int: :number, on_float: :number, on_rational: :number,
    on_imaginary: :number, on_ivar: :variable, on_gvar: :variable, on_cvar: :variable, on_label: :symbol,
    on_symbeg: :symbol, on_tstring_beg: :string, on_tstring_content: :string, on_tstring_end: :string,
    on_heredoc_beg: :string, on_heredoc_end: :string, on_backtick: :string, on_CHAR: :string,
    on_regexp_beg: :string, on_regexp_end: :string, on_words_beg: :string, on_qwords_beg: :string,
    on_symbols_beg: :string, on_qsymbols_beg: :string, on_words_sep: :string
  }.freeze

  SYMBOL = %i[on_ident on_const on_kw on_op on_ivar].freeze # after a colon

  # Pieces [text, look]; plain text if Ripper does not give the whole code back.
  def self.pieces(code)
    tokens = Ripper.lex(code)
    return [[code, Theme::BLOCK]] unless tokens.map { |token| token[2] }.join == code

    previous = nil
    tokens.map do |_, type, text|
      kind = KINDS[type]
      kind = :symbol if previous == "sym" && SYMBOL.include?(type)
      kind = :method if previous == "def" && type == :on_ident
      previous = (type == :on_symbeg) ? "sym" : text unless type == :on_sp
      [text, kind ? Theme::RUBY.fetch(kind) : Theme::BLOCK]
    end
  end
end

# An image of the document, sized in cells. Every row of cells is drawn on a
# plane of its own: when the document scrolls, only the new row is drawn.
class Picture
  attr_reader :rows, :cols

  # cell is the size of a cell of the screen in pixels, [height, width]; dots is
  # the size of a cell for the blitter.
  def initialize(path, blitter, cell, dots, max_rows, max_cols)
    @visual = Notcurses::Visual.open(path)
    @blitter = blitter
    @dots = dots
    size = @visual.geometry
    height = size.pixy / cell[0].to_f
    width = size.pixx / cell[1].to_f
    scale = (height <= 1.5) ? 1 / height : [1, max_rows / height, max_cols / width].min
    @rows = (height * scale).round.clamp(1, max_rows)
    @cols = (width * scale).round.clamp(1, max_cols)
    @visual.resize(@rows * dots[0], @cols * dots[1])
  end

  def draw(parent, row, y, x)
    @visual.blit(plane: parent, child: true, y: y, x: x, blitter: @blitter, begy: row * @dots[0], leny: @dots[0])
  end

  def close = @visual.close
end

# Turns the blocks into rows of the given width. A row is an array of pieces; a
# piece with picture: and strip: in its look is a row of an image.
class Layout
  def initialize(directory, blitter, cell, dots, max_rows)
    @directory = directory
    @options = [blitter, cell, dots, max_rows]
    @pictures = {}
  end

  def rows(blocks, width, look = {})
    blocks.map { |block| send(*block, width, look) }.reject(&:empty?).inject { |all, rows| all + [[]] + rows } || []
  end

  def close = @pictures.each_value { |picture| picture&.close }

  private

  def heading(level, text, width, look)
    case level
    when 1 then wrap(Inline.parse(text, Theme.merge(look, Theme::TITLE)), width - 2).map { |row| [[" ", Theme::TITLE], *row, [" ", Theme::TITLE]] }
    when 2 then prefix(wrap(Inline.parse(text, Theme.merge(look, Theme::HEADING)), width - 2), "▌ ", "▌ ", Theme::HEADING)
    else wrap(Inline.parse(text, Theme.merge(look, Theme::SUBHEADING)), width)
    end
  end

  # An image taller than a row splits the paragraph.
  def text(text, width, look)
    pieces = pictures(Inline.parse(text, look), width)
    pieces.slice_when { |a, b| tall?(a) || tall?(b) }.flat_map do |part|
      next wrap(part, width) unless tall?(part.first)

      picture = part.first[1][:picture]
      Array.new(picture.rows) { |strip| [strip_piece(picture, strip)] }
    end
  end

  def quote(blocks, width, look) = prefix(rows(blocks, width - 2, Theme.merge(look, Theme::QUOTE)), "│ ", "│ ", Theme::DIM)

  def list(items, width, look)
    items.flat_map do |mark, blocks|
      kind, body = blocks.first
      mark = "•" unless mark.match?(/\d/)
      if kind == :text && (task = body[/\A\[[ xX]\] /])
        mark = (task[1] == " ") ? "☐" : "☑"
        blocks = [[:text, body.delete_prefix(task)], *blocks.drop(1)]
      end
      size = Notcurses.strwidth(mark) + 1
      # a nested list follows its item without an empty row
      parts = blocks.slice_when { |a, b| a.first == :text && b.first == :list }
      prefix(parts.flat_map { |part| rows(part, width - size, look) }, "#{mark} ", " " * size, Theme::MARK)
    end
  end

  def code(language, code, width, _look)
    pieces = %w[ruby rb].include?(language) ? RubyCode.pieces(code) : [[code, Theme::BLOCK]]
    label = Theme.merge(Theme::BLOCK, Theme::DIM)
    body = lines(pieces).flat_map { |line| chop(line, width - 4) }.map { |row| pad([["  ", Theme::BLOCK], *row], width, Theme::BLOCK) }
    [pad([[language, label], [" ", label]], width, label, :right), *body, pad([], width, Theme::BLOCK)]
  end

  def table(aligns, rows, width, look)
    cells = rows.map.with_index do |row, index|
      row.map { |cell| pictures(Inline.parse(cell, index.zero? ? Theme.merge(look, Theme::SUBHEADING) : look), width, tall: false) }
    end
    sizes = cells.transpose.map { |column| column.map { |pieces| lines(pieces).map { |row| size(row) }.max }.max.clamp(1, nil) }
    room = [width - (3 * (sizes.size - 1)), sizes.size].max
    sizes[sizes.index(sizes.max)] -= 1 while sizes.sum > room
    header, *body = cells.map { |row| table_row(row, sizes, aligns) }
    header + [[[sizes.map { |size| "─" * size }.join("─┼─"), Theme::DIM]]] + body.flatten(1)
  end

  def table_row(cells, sizes, aligns)
    columns = cells.zip(sizes).map { |pieces, size| wrap(pieces, size) }
    Array.new([columns.map(&:size).max, 1].max) do |index|
      columns.zip(sizes, aligns).map { |rows, size, align| pad(rows[index] || [], size, {}, align) }
        .inject { |row, cell| [*row, [" │ ", Theme::DIM], *cell] }
    end
  end

  def rule(width, _look) = [[["─" * width, Theme::DIM]]]

  def prefix(rows, first, rest, look)
    rows = [[]] if rows.empty?
    rows.map.with_index { |row, index| [[index.zero? ? first : rest, look], *row] }
  end

  # Loads the images; one that cannot be drawn becomes its description.
  def pictures(pieces, width, tall: true)
    pieces.map do |text, look|
      next [text, look] unless look[:image]

      picture = picture(look[:image], width)
      if picture && (tall || picture.rows == 1)
        (picture.rows == 1) ? strip_piece(picture, 0) : [text, {picture: picture}]
      else
        ["[image: #{text.empty? ? look[:image] : text}]", Theme.merge(look.except(:image), Theme::DIM)]
      end
    end
  end

  def picture(path, width)
    @pictures.fetch([path, width]) do |key|
      @pictures[key] = begin
        file = File.expand_path(path, @directory)
        Picture.new(file, *@options, width) if File.file?(file)
      rescue Notcurses::VisualError
        nil # not an image, or a format that ffmpeg does not read
      end
    end
  end

  def tall?(piece) = piece[1][:picture] && !piece[1][:strip]

  def strip_piece(picture, strip) = [" " * picture.cols, {picture: picture, strip: strip}]

  def size(row) = row.sum { |text, _| Notcurses.strwidth(text) }

  def pad(row, width, look, align = :left)
    gap = [width - size(row), 0].max
    left = {left: 0, center: gap / 2, right: gap}.fetch(align)
    [[" " * left, look], *row, [" " * (gap - left), look]].reject { |text, _| text.empty? }
  end

  # Splits the pieces at the newlines.
  def lines(pieces)
    pieces.each_with_object([[]]) do |(text, look), all|
      first, *rest = text.split("\n", -1)
      all.last << [first, look] if first && !first.empty?
      rest.each { |part| all << (part.empty? ? [] : [[part, look]]) }
    end
  end

  # Splits a line at the width, also inside words.
  def chop(line, width)
    rows = [[]]
    used = 0
    line.each do |text, look|
      text.each_grapheme_cluster do |glyph|
        columns = Notcurses.strwidth(glyph)
        if used + columns > width && used.positive?
          rows << []
          used = 0
        end
        same = rows.last.last&.last.equal?(look)
        same ? rows.last.last[0] << glyph : rows.last << [+glyph, look]
        used += columns
      end
    end
    rows
  end

  # Splits the pieces at the spaces. A word can have more pieces, for example a
  # bold one and a comma.
  def wrap(pieces, width)
    width = [width, 1].max
    lines(pieces).flat_map do |line|
      words = line.flat_map { |text, look| look[:picture] ? [[text, look]] : text.split(/( +)/).reject(&:empty?).map { |part| [part, look] } }
      fill(words.chunk_while { |a, b| !space?(a) && !space?(b) }, width).map { |row| space?(row.last) ? row[0...-1] : row }
    end
  end

  def fill(words, width)
    used = 0
    words.each_with_object([[]]) do |word, rows|
      columns = size(word)
      next if space?(word.first) && (used.zero? || used + columns > width)

      if used + columns <= width
        rows.last.concat(word)
        used += columns
      else
        parts = (columns <= width || word.any? { |_, look| look[:picture] }) ? [word] : chop(word, width)
        rows.pop if rows.last.empty?
        rows.concat(parts)
        used = size(rows.last)
      end
    end
  end

  def space?(piece) = piece && !piece[1][:picture] && piece[0].strip.empty?
end

# The document on the screen.
class Viewer
  WIDTH = 100 # longer lines are hard to read

  def initialize(context, path)
    @context = context
    @path = path
    @blocks = Blocks.parse(File.read(path, encoding: "UTF-8"))
    @top = 0
    @strips = {}
  end

  def run
    loop do
      build if @dims != @context.dims
      draw
      @context.render # also updates dims after a terminal resize
      input = @context.get(timeout: 0.3)
      next if input.nil? || input.release?
      break unless scroll(input)
    end
  end

  private

  def build
    @rows&.then { |rows| @position = @top.to_f / [rows.size, 1].max }
    @strips.each_value(&:close)
    @strips.clear
    @layout&.close
    @dims = @context.dims
    @height = [@dims[0] - 2, 1].max
    pixel = @context.can_pixel?
    size = @context.stdplane.pixel_geom.values_at(:cell_pixel_y, :cell_pixel_x)
    size = [20, 10] if size.any?(&:zero?) # the terminal does not say it
    @layout = Layout.new(File.dirname(@path), pixel ? :pixel : :half, size, pixel ? size : [2, 1], [@height - 2, 1].max)
    @rows = @layout.rows(@blocks, (@dims[1] - 4).clamp(1, WIDTH))
    @top = (@position * @rows.size).round if @position
  end

  def draw
    @top = @top.clamp(0, [@rows.size - @height, 0].max)
    plane = @context.stdplane
    plane.erase
    wanted = {}
    @rows[@top, @height].each_with_index do |row, y|
      x = 2
      row.each_with_index do |(text, look), index|
        if look[:picture]
          wanted[[@top + y, index]] = [look, y, x]
        else
          write(plane, text, look, y, x)
        end
        x += Notcurses.strwidth(text)
      end
    end
    draw_strips(wanted)
    draw_status(plane)
  end

  def draw_strips(wanted)
    (@strips.keys - wanted.keys).each { |key| @strips.delete(key).close }
    wanted.each do |key, (look, y, x)|
      if @strips[key]
        @strips[key].move(y, x)
      else
        @strips[key] = look[:picture].draw(@context.stdplane, look[:strip], y, x)
      end
    end
  end

  def draw_status(plane)
    last = [@rows.size - @height, 0].max
    percent = last.zero? ? 100 : 100 * @top / last
    text = " #{File.basename(@path)}  #{percent}%  ↑↓ row  Space/b page  Home/End  q quit"
    write(plane, text[0, @dims[1]].ljust(@dims[1]), {fg: 0xfff7db, bg: 0x404050}, @dims[0] - 1, 0)
  end

  def write(plane, text, look, y, x)
    text = text.chop while !text.empty? && x + Notcurses.strwidth(text) > @dims[1]
    return if text.empty?

    channels = Notcurses::Channels.new
    channels = channels.with_fg_rgb24(look[:fg]) if look[:fg]
    channels = channels.with_bg_rgb24(look[:bg]) if look[:bg]
    plane.channels = channels
    plane.styles = look.fetch(:styles, [])
    plane.putstr(text, y: y, x: x)
  rescue ArgumentError, Notcurses::PlaneError # a character that notcurses does not write, for example a lone accent
    plane.putstr("?" * Notcurses.strwidth(text), y: y, x: x)
  end

  # Returns false to quit.
  def scroll(input)
    case input.id
    when Notcurses::Key::DOWN, Notcurses::Key::ENTER, "j".ord then @top += 1
    when Notcurses::Key::UP, "k".ord then @top -= 1
    when Notcurses::Key::SCROLL_DOWN then @top += 3
    when Notcurses::Key::SCROLL_UP then @top -= 3
    when Notcurses::Key::PGDOWN, Notcurses::Key::SPACE then @top += @height
    when Notcurses::Key::PGUP, "b".ord then @top -= @height
    when Notcurses::Key::HOME, "g".ord then @top = 0
    when Notcurses::Key::END_KEY, "G".ord then @top = @rows.size
    when Notcurses::Key::ESC, Notcurses::Key::EOF, "q".ord then return false
    end
    true
  end
end

path = ARGV.fetch(0) { File.join(__dir__, "markdown.md") }
abort "File not found: #{path}" unless File.file?(path)

Notcurses::Context.open(suppress_banners: true) do |context|
  begin
    context.mice_enable(events: :button)
  rescue Notcurses::ContextError
    nil # terminal without a mouse: the keyboard still works
  end
  Viewer.new(context, path).run
end
