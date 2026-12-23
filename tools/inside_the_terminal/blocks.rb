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
  SOLID = %w[▀ ▁ ▂ ▃ ▄ ▅ ▆ ▇ █].freeze
  BORDER = %w[│ ─ ╭ ╮ ╰ ╯].freeze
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

  def initialize(screen)
    @screen = screen
    @glyphs = Glyphs.new
    @cells = {}
    @raw = {}
    @smooth = {}
    @layers = {}
    @textures = Array.new(2) { GL.texture(COLS, ROWS, GL::RGBA8, filter: GL::NEAREST) } +
      [GL.texture(COLS, ROWS, GL::RGBA32F, filter: GL::NEAREST)]
    @look = ::FFI::MemoryPointer.new(:float, ROWS * COLS * 4)
    @colors = ::FFI::MemoryPointer.new(:uchar, ROWS * COLS * 4)
  end

  def textures = [@glyphs.texture, *@textures]

  # Sends to the GPU the state of the screen at this time, from 0 to 30 seconds.
  def upload(time)
    step, rest = (time / 30.0 * Screen::STEPS + 1e-6).divmod(1)
    step %= Screen::STEPS
    foreground, background, glyphs, solids, backs = layers(step)
    now = heights(step)
    soon = heights((step + 1) % Screen::STEPS)
    look = Array.new(ROWS * COLS) { |i| [glyphs[i], now[i] + ((soon[i] - now[i]) * rest), solids[i], backs[i]] }
    @look.write_array_of_float(look.flatten)
    write(@textures[0], GL::UNSIGNED_BYTE, @colors.write_bytes(foreground))
    write(@textures[1], GL::UNSIGNED_BYTE, @colors.write_bytes(background))
    write(@textures[2], GL::FLOAT, @look)
    @glyphs.update
  end

  # The height of every cell in a state.
  def heights(step)
    @smooth[step] ||= begin
      around = (-SLOWNESS..SLOWNESS).map { |i| raw((step + i) % Screen::STEPS) }
      Array.new(ROWS * COLS) { |i| WEIGHTS.each_index.sum { |k| WEIGHTS[k] * around[k][i] } }
    end
  end

  # Colors as RGBA bytes, glyphs, solid characters, and glyphs of the backs.
  def layers(step)
    @layers[step] ||= begin
      cells = cells(step)
      glyphs = cells.map { |char, styles| @glyphs.index(char, styles.include?(:bold)) }
      [bytes(cells.map { |cell| cell[2] }), bytes(cells.map(&:last)), glyphs,
        cells.map { |cell| SOLID.include?(cell[0]) ? 1.0 : 0.0 }, backs(glyphs, cells)]
    end
  end

  private

  def write(texture, type, data)
    GL.glBindTexture(GL::TEXTURE_2D, texture)
    GL.glTexSubImage2D(GL::TEXTURE_2D, 0, 0, 0, COLS, ROWS, GL::RGBA, type, data)
  end

  def bytes(colors) = colors.map { |rgb| (rgb << 8) | 0xff }.pack("N*")

  def cells(step)
    @cells[step] ||= begin
      @screen.draw(step)
      @screen.cells
    end
  end

  # The back of a wall shows the cells of each word in the opposite order: the
  # word reads from there too.
  def backs(glyphs, cells)
    [*2..17, 19].each_with_object(glyphs.dup) do |row, backs|
      line = (row * COLS...(row + 1) * COLS)
      line.chunk_while { |a, b| glyphs[a].positive? && glyphs[b].positive? && cells[a][2] == cells[b][2] }.each do |word|
        word.zip(word.reverse) { |to, from| backs[to] = glyphs[from] }
      end
    end
  end

  def raw(step)
    @raw[step] ||= begin
      cells = cells(step)
      heights = ground.dup
      picture(cells, heights)
      prompt(cells, heights)
      spectrum(cells, heights)
      heights
    end
  end

  # What does not change: the bars, the borders and the code.
  def ground
    @ground ||= begin
      cells = cells(0)
      heights = Array.new(ROWS * COLS, 0.0)
      [0, ROWS - 1].each { |row| heights.fill(2.2, row * COLS, COLS) }
      (1..18).each do |row|
        COLS.times do |col|
          char = cells[(row * COLS) + col][0]
          heights[(row * COLS) + col] = (row == 1 || row == 18) ? edge(char) : code(cells, row, col)
        end
      end
      heights
    end
  end

  def edge(char)
    return 0.0 if char == " "

    BORDER.include?(char) ? 1.1 : 2.4
  end

  def code(cells, row, col)
    return 0.0 if cells[(row * COLS) + col][0] == " " || PICTURE.cover?(col)

    start = col
    start -= 1 while start.positive? && cells[(row * COLS) + start - 1][0] != " "
    return 1.1 if BORDER.include?(cells[(row * COLS) + start][0])

    (start < 3) ? 1.8 : WORDS.fetch(row).fetch(start)
  end

  def picture(cells, heights)
    (2..17).each do |row|
      PICTURE.each do |col|
        char, _, fg, bg = cells[(row * COLS) + col]
        half = char == "▀"
        shade = half ? (light(fg) + light(bg)) / 2 : light(bg)
        heights[(row * COLS) + col] = (half || bg != Screen::PANEL) ? 2.5 + (9.0 * shade) : 0.0
      end
    end
  end

  def light(rgb) = (((rgb >> 16) * 0.3) + (((rgb >> 8) & 0xff) * 0.6) + ((rgb & 0xff) * 0.1)) / 255

  def prompt(cells, heights)
    COLS.times do |col|
      char, _, _, bg = cells[(19 * COLS) + col]
      heights[(19 * COLS) + col] = ((char == " ") ? 0.0 : 3.0) + ((bg == 0xffffff) ? 1.5 : 0.0)
    end
  end

  def spectrum(cells, heights)
    COLS.times do |col|
      filled = (20..28).select { |row| cells[(row * COLS) + col][0] != " " }
      filled.each { |row| heights[(row * COLS) + col] = 1.0 + filled.size }
    end
  end
end

# The characters in an array of textures, one layer each. Blocks and lines fill
# the cell, like in a terminal; the others come from the font.
class Glyphs
  WIDTH = 96 # 8 times a cell of 12x24
  HEIGHT = 192
  LAYERS = 128
  LINE = 10
  FONT = File.join(Dir.home, ".local/share/fonts/FiraCode/FiraCodeNerdFontMono-%s.ttf")
  BASELINE = 150

  attr_reader :texture

  def initialize
    @faces = {false => "Medium", true => "Bold"}.transform_values { |weight| FreeType::Face.new(format(FONT, weight), 160) }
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
    else text(char, bold)
    end
  end

  private

  def bind = GL.glBindTexture(GL::TEXTURE_2D_ARRAY, @texture)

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

  def text(char, bold)
    rows, left, top = @faces.fetch(bold).bitmap(char)
    image = "\0".b * (WIDTH * HEIGHT)
    rows.each_with_index do |row, i|
      y = BASELINE - top + i
      next unless (0...HEIGHT).cover?(y)

      from = [-left, 0].max
      part = row.byteslice(from, [WIDTH - left - from, row.bytesize - from].min)
      image[((y * WIDTH) + left + from), part.bytesize] = part
    end
    image
  end
end
