# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "gl"
require_relative "screen"

# The cells of the screen as blocks: the height of each one, the glyph on its
# back, and the textures with the characters and the colors for the GPU.
class Blocks
  ROWS = Screen::ROWS
  COLS = Screen::COLS
  LIVE = Screen::LIVE
  SOLID = %w[▀ ▁ ▂ ▃ ▄ ▅ ▆ ▇ █].freeze
  BORDER = %w[│ ─ ╭ ╮ ╰ ╯].freeze
  CODE = (2..17)
  PICTURE = (49..78) # columns of the image

  # A word is a building: row => { column of its first character => height }.
  WORDS = {
    2 => {4 => 6.13, 12 => 10.37},
    4 => {4 => 9.85, 28 => 5.67, 31 => 6.19},
    5 => {6 => 6.19, 12 => 5.07, 14 => 5.38},
    6 => {6 => 9.68, 27 => 7.2, 35 => 12.21, 38 => 10.59},
    8 => {6 => 5.21, 10 => 5.35, 12 => 12.88},
    9 => {6 => 8.96, 22 => 7.45, 29 => 7.64, 32 => 7.55, 35 => 10.29, 38 => 7.79},
    11 => {6 => 5.28, 11 => 6.4},
    12 => {8 => 7.85},
    13 => {8 => 6.26, 12 => 7.49, 14 => 5.92, 30 => 5.75},
    14 => {8 => 9.29, 14 => 5.31, 17 => 6.0, 25 => 9.18, 28 => 6.13},
    15 => {6 => 8.12},
    16 => {4 => 6.64}
  }.freeze

  # The heights follow the characters slowly: weights of the states around one.
  SLOWNESS = 6
  WEIGHTS = (-SLOWNESS..SLOWNESS).map { |i| Math.exp(-0.5 * (i / 1.8)**2) }.then { |all| all.map { |w| w / all.sum } }.freeze

  # Some rows, ready for the textures: colors as RGBA bytes, and for each cell
  # the glyph, 1 if it is a solid block, and the glyph on the back.
  Rows = Struct.new(:first, :fg, :bg, :glyphs, :solids, :backs)

  def initialize(screen)
    @screen = screen
    @glyphs = Glyphs.new
    @cells = {}
    @rows = {}
    @heights = {}
    @textures = Array.new(2) { GL.texture(COLS, ROWS, GL::RGBA8, filter: GL::NEAREST) } +
      [GL.texture(COLS, ROWS, GL::RGBA32F, filter: GL::NEAREST)]
    [0...LIVE.begin, (LIVE.end + 1)...ROWS].each do |rows|
      cells = screen.cells(rows)
      upload(describe(rows.begin, cells), heights(rows.begin, cells))
    end
  end

  def textures = [@glyphs.texture, *@textures]

  # Sends to the GPU the screen at this time, from 0 to 30 seconds.
  def show(time)
    step, rest = (time / 30.0 * Screen::STEPS + 1e-6).divmod(1)
    now, soon = [step, step + 1].map { |each| slow_heights(each % Screen::STEPS) }
    step %= Screen::STEPS
    upload(@rows[step] ||= describe(LIVE.begin, live(step)), now.zip(soon).map { |a, b| a + ((b - a) * rest) })
    @glyphs.update
  end

  private

  def upload(rows, heights)
    look = heights.each_with_index.flat_map { |height, i| [rows.glyphs[i], height, rows.solids[i], rows.backs[i]] }
    @textures.zip([rows.fg, rows.bg, look.pack("f*")], [GL::UNSIGNED_BYTE, GL::UNSIGNED_BYTE, GL::FLOAT]) do |texture, data, type|
      GL.glBindTexture(GL::TEXTURE_2D, texture)
      GL.glTexSubImage2D(GL::TEXTURE_2D, 0, 0, rows.first, COLS, heights.size / COLS, GL::RGBA, type, data)
    end
  end

  def live(step) = @cells[step] ||= @screen.live(step)

  def describe(first, cells)
    glyphs = cells.map { |char, styles| @glyphs.index(char, styles.include?(:bold)) }
    Rows.new(first, bytes(cells.map { |cell| cell[2] }), bytes(cells.map(&:last)), glyphs,
      cells.map { |cell| SOLID.include?(cell[0]) ? 1.0 : 0.0 }, backs(first, glyphs, cells))
  end

  def bytes(colors) = colors.map { |rgb| (rgb << 8) | 0xff }.pack("N*")

  # The back of a wall shows the cells of each word in the opposite order: the
  # word reads from there too.
  def backs(first, glyphs, cells)
    lines = (0...cells.size).each_slice(COLS).with_index(first).select { |_, row| CODE.cover?(row) || row == LIVE.begin }
    lines.each_with_object(glyphs.dup) do |(line, _), backs|
      line.chunk_while { |a, b| glyphs[a].positive? && glyphs[b].positive? && cells[a][2] == cells[b][2] }.each do |word|
        word.zip(word.reverse) { |to, from| backs[to] = glyphs[from] }
      end
    end
  end

  # The heights of the LIVE rows.
  def slow_heights(step)
    @heights[step] ||= begin
      around = (-SLOWNESS..SLOWNESS).map { |i| live_heights((step + i) % Screen::STEPS) }
      around.transpose.map { |heights| heights.zip(WEIGHTS).sum { |height, weight| height * weight } }
    end
  end

  def live_heights(step)
    (@live_heights ||= {})[step] ||= begin
      cells = live(step)
      columns = cells.drop(COLS).each_slice(COLS).to_a.transpose.map { |column| column.count { |cell| cell[0] != " " } }
      cells.each_with_index.map { |cell, i| (i < COLS) ? prompt(cell) : bar(cell, columns[i % COLS]) }
    end
  end

  def prompt((char, _, _, bg)) = ((char == " ") ? 0.0 : 3.0) + ((bg == 0xffffff) ? 1.5 : 0.0)

  def bar((char, *), size) = (char == " ") ? 0.0 : 1.0 + size

  # The heights of the rows that do not change.
  def heights(first, cells)
    cells.each_slice(COLS).with_index(first).flat_map do |line, row|
      line.each_with_index.map do |cell, col|
        next 2.2 if row.zero? || row == ROWS - 1
        next edge(cell[0]) unless CODE.cover?(row)

        PICTURE.cover?(col) ? picture(cell) : code(line, row, col)
      end
    end
  end

  def edge(char)
    return 0.0 if char == " "

    BORDER.include?(char) ? 1.1 : 2.4
  end

  def code(line, row, col)
    return 0.0 if line[col][0] == " "

    start = col
    start -= 1 while start.positive? && line[start - 1][0] != " "
    return 1.1 if BORDER.include?(line[start][0])

    (start < 3) ? 1.8 : WORDS.fetch(row).fetch(start)
  end

  def picture((char, _, fg, bg))
    return 2.5 + (4.5 * (light(fg) + light(bg))) if char == "▀"

    (bg == Screen::PANEL) ? 0.0 : 2.5 + (9.0 * light(bg))
  end

  def light(rgb) = (((rgb >> 16) * 0.3) + (((rgb >> 8) & 0xff) * 0.6) + ((rgb & 0xff) * 0.1)) / 255
end

# The characters in an array of textures, one layer each. Blocks and lines fill
# the cell, like in a terminal; the others come from the font.
class Glyphs
  WIDTH = 96 # 8 times a cell of 12x24
  HEIGHT = 192
  LAYERS = 128
  LINE = 10
  SIZE = 160 # of the font: a character of a monospace font is about 0.6 times as wide
  BASELINE = 150
  FONTS = "FiraCode Nerd Font Mono,FiraCode Nerd Font,Fira Code,monospace" # the first one of the system

  attr_reader :texture

  def initialize
    @faces = {false => "medium", true => "bold"}.transform_values { |weight| face(weight) }
    @indices = {[" ", false] => 0}
    @texture = GL.create(:Textures)
    bind
    GL.glPixelStorei(GL::UNPACK_ALIGNMENT, 1)
    GL.glTexImage3D(GL::TEXTURE_2D_ARRAY, 0, GL::R8, WIDTH, HEIGHT, LAYERS, 0, GL::RED, GL::UNSIGNED_BYTE, "\0" * (WIDTH * HEIGHT * LAYERS))
    GL.parameters(GL::TEXTURE_2D_ARRAY, GL::LINEAR_MIPMAP_LINEAR, GL::LINEAR)
    GL.glTexParameterf(GL::TEXTURE_2D_ARRAY, GL::TEXTURE_MAX_ANISOTROPY, 16.0)
    @changed = true
  end

  def index(char, bold)
    @indices[[char, bold && char != " "]] ||= begin
      layer = @indices.size
      raise "more than #{LAYERS} characters" if layer >= LAYERS

      bind
      GL.glTexSubImage3D(GL::TEXTURE_2D_ARRAY, 0, 0, 0, layer, WIDTH, HEIGHT, 1, GL::RED, GL::UNSIGNED_BYTE, draw(char, bold))
      @changed = true
      layer
    end
  end

  # The smaller versions of the new characters.
  def update
    return unless @changed

    bind
    GL.glGenerateMipmap(GL::TEXTURE_2D_ARRAY)
    @changed = false
  end

  private

  def face(weight)
    path, index = IO.popen(["fc-match", "-f", "%{file}\n%{index}", "#{FONTS}:#{weight}"], &:readlines)
    raise Unsupported, "fontconfig finds no monospace font" unless index

    FreeType::Face.new(path.chomp, index.to_i, SIZE)
  rescue Errno::ENOENT
    raise Unsupported, "the program fc-match of fontconfig is missing"
  end

  def bind = GL.glBindTexture(GL::TEXTURE_2D_ARRAY, @texture)

  # One byte of coverage per pixel, from the first row.
  def draw(char, bold)
    x0 = (WIDTH - LINE) / 2
    y0 = (HEIGHT - LINE) / 2
    case char
    when "▀" then fill { |_, y| y < HEIGHT / 2 }
    when "▁".."█" then fill { |_, y| y >= HEIGHT - (HEIGHT * (char.ord - "▁".ord + 1) / 8) }
    when "─" then fill { |_, y| (y0...y0 + LINE).cover?(y) }
    when "│" then fill { |x, _| (x0...x0 + LINE).cover?(x) }
    when "╭", "╮", "╰", "╯" then corner(char, x0, y0)
    else text(char, @faces.fetch(bold))
    end
  end

  def fill = Array.new(WIDTH * HEIGHT) { |i| yield(i % WIDTH, i / WIDTH) ? 255 : 0 }.pack("C*")

  # A quarter of a circle, and the vertical line up to the edge of the cell.
  def corner(char, x0, y0)
    radius = (WIDTH + LINE) / 2
    right = "╭╰".include?(char)
    below = "╭╮".include?(char)
    cx = right ? x0 + radius : x0 + LINE - radius
    cy = below ? y0 + radius : y0 + LINE - radius
    fill do |x, y|
      next (x0...x0 + LINE).cover?(x) if below ? y >= cy : y < cy

      (radius - LINE..radius).cover?(Math.hypot(x + 0.5 - cx, y + 0.5 - cy)) && (right ? x < cx : x >= cx)
    end
  end

  # The part of the character inside the cell.
  def text(char, face)
    rows, left, top = face.bitmap(char)
    image = "\0".b * (WIDTH * HEIGHT)
    from = [-left, 0].max
    rows.each_with_index do |row, i|
      y = BASELINE - top + i
      size = [WIDTH - left, row.bytesize].min - from
      next unless (0...HEIGHT).cover?(y) && size.positive?

      image[(y * WIDTH) + left + from, size] = row.byteslice(from, size)
    end
    image
  end
end
