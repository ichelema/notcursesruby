# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# The terminal screen of the video "Inside the terminal": draws it with
# notcurses on a plane of 80x30 cells and reads every cell with Plane#at.
#
#   ruby -Ilib tools/inside_the_terminal/screen.rb cells.json     # exports the STEPS states of the loop
#   ruby -Ilib tools/inside_the_terminal/screen.rb --show [STEP]  # shows one state in this terminal
#
# The states are a loop: state STEPS would be equal to state 0.

require "json"
require "notcurses"

class Screen
  ROWS = 30
  COLS = 80
  STEPS = 360 # 12 per second for 30 seconds

  BG = 0x0b0d17
  PANEL = 0x10131f
  FRAME = 0x4a5578
  TEXT = 0xe6e9f5
  DIM = 0x5b658a
  KEYWORD = 0xff5c8a
  CONST = 0x4fd6ff
  STRING = 0x9df06a
  CALL = 0xffd35c
  NUMBER = 0xc59bff
  RUBY = 0xd0103a

  CODE = [
    [[KEYWORD, "require"], [STRING, ' "notcurses"']],
    [],
    [[CONST, "Notcurses::Context"], [CALL, ".open"], [KEYWORD, " do"], [TEXT, " |nc|"]],
    [[TEXT, "  plane"], [KEYWORD, " ="], [TEXT, " nc"], [CALL, ".stdplane"]],
    [[TEXT, "  plane"], [CALL, ".putstr"], [STRING, '("Hello, Ruby!"'], [NUMBER, ", y: 1)"]],
    [],
    [[TEXT, "  gem"], [KEYWORD, " ="], [CONST, " Notcurses::Visual"], [CALL, ".open"], [STRING, '("gem.png")']],
    [[TEXT, "  gem"], [CALL, ".blit"], [TEXT, "(plane: plane,"], [NUMBER, " y: 3, x: 3)"]],
    [],
    [[KEYWORD, "  loop do"]],
    [[TEXT, "    nc"], [CALL, ".render"]],
    [[TEXT, "    key"], [KEYWORD, " ="], [TEXT, " nc"], [CALL, ".get"], [NUMBER, "(timeout: 0.04)"]],
    [[KEYWORD, "    break if"], [TEXT, " key&.id"], [KEYWORD, " =="], [STRING, ' "q"'], [CALL, ".ord"]],
    [[KEYWORD, "  end"]],
    [[KEYWORD, "end"]],
    []
  ].freeze

  COMMAND = "ruby -Ilib inside_the_terminal.rb"
  TYPING = (10..50) # states: one or more characters per state
  CLEARED = 285 # while the cells are a gem

  SPECTRUM = [0x00e5ff, 0x2f8dff, 0x8a5cff, 0xff3fa4, 0xff3b3b, 0xff9a2e, 0xffe14d].freeze
  EIGHTHS = [" ", "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█"].freeze

  # Facets of the picture, in a square from -1 to 1 with y down.
  T = [[-0.52, -0.62], [0.0, -0.62], [0.52, -0.62]].freeze
  G = [[-0.98, -0.2], [-0.42, -0.2], [0.42, -0.2], [0.98, -0.2]].freeze
  C = [0.0, 0.86].freeze
  FACETS = [
    [[T[0], G[0], G[1]], 0xe8264f], [[T[0], G[1], T[1]], 0xff7d95], [[T[1], G[1], G[2]], 0xffc2cc],
    [[T[1], G[2], T[2]], 0xf0506f], [[T[2], G[2], G[3]], 0xa80b30],
    [[G[0], C, G[1]], 0xb90d35], [[G[1], C, G[2]], 0xf22c55], [[G[2], C, G[3]], 0x78061f]
  ].freeze

  def initialize(context)
    @plane = context.stdplane.create_child(rows: ROWS, cols: COLS)
    @plane.set_base(channels: channels(TEXT, BG))
  end

  def draw(step)
    @plane.erase
    bar(0, " ◆ notcursesruby", "notcurses 3.0.18 ", 0xffffff, RUBY)
    panel(1, 0, 18, 48, " app.rb ")
    panel(1, 48, 18, 32, " gem.png ")
    code
    picture
    prompt(step)
    spectrum(step)
    bar(ROWS - 1, " ▶ RUNNING", "80x30  24 fps ", 0x06141c, 0x35d0c0)
  end

  def cells
    base = @plane.base
    Array.new(ROWS * COLS) do |i|
      cell = @plane.at(y: i / COLS, x: i % COLS)
      cell = base if cell.empty?
      raise "wide cell at #{i.divmod(COLS)}" if cell.wide?

      [cell.egc, cell.styles, cell.channels.fg_rgb24, cell.channels.bg_rgb24]
    end
  end

  private

  def channels(fg, bg) = Notcurses::Channels.new.with_fg_rgb24(fg).with_bg_rgb24(bg)

  def put(y, x, text, fg, bg, styles = [])
    @plane.channels = channels(fg, bg)
    @plane.styles = styles
    @plane.putstr(text, y: y, x: x)
    @plane.styles = []
  end

  def bar(y, left, right, fg, bg)
    put(y, 0, left + right.rjust(COLS - left.size), fg, bg, :bold)
  end

  def panel(y, x, rows, cols, title)
    rows.times { |i| put(y + i, x, " " * cols, TEXT, PANEL) }
    @plane.move_cursor(y, x)
    @plane.box(rows, cols, set: :rounded, channels: channels(FRAME, PANEL))
    put(y, x + 2, title, 0xffffff, PANEL, :bold)
  end

  def code
    CODE.each_with_index do |line, i|
      put(2 + i, 1, (i + 1).to_s.rjust(2), DIM, PANEL)
      x = 4
      line.each do |color, text|
        put(2 + i, x, text, color, PANEL)
        x += text.size
      end
    end
  end

  # 30x16 cells of half blocks: an image of 30x32 pixels.
  def picture
    @picture ||= image(30, 32).pack("C*")
    child = @plane.create_child(rows: 16, cols: 30, y: 2, x: 49)
    Notcurses::Visual.blit_rgba(@picture, plane: child, rows: 32, cols: 30, blitter: :half)
    child.merge_down(@plane)
  ensure
    child&.close
  end

  def image(width, height, samples = 4)
    Array.new(height * width) do |i|
      sum = [0, 0, 0]
      (samples * samples).times do |s|
        px = ((i % width) + (((s % samples) + 0.5) / samples)) / width * 2 - 1
        py = ((i / width) + (((s / samples) + 0.5) / samples)) / height * 2 - 1
        rgb(facet(px * 1.04, py * 1.04) || PANEL).each_with_index { |v, c| sum[c] += v }
      end
      sum.map { |v| v / (samples * samples) } + [255]
    end.flatten
  end

  def facet(x, y)
    FACETS.each do |(a, b, c), color|
      sides = [[a, b], [b, c], [c, a]].map { |p, q| ((q[0] - p[0]) * (y - p[1])) - ((q[1] - p[1]) * (x - p[0])) }
      return color if sides.all? { |s| s >= 0 } || sides.all? { |s| s <= 0 }
    end
    nil
  end

  def prompt(step)
    typed = ((step - TYPING.begin) * COMMAND.size / TYPING.size.to_f).ceil.clamp(0, COMMAND.size)
    typed = 0 if step >= CLEARED
    put(19, 1, "$", STRING, BG, :bold)
    put(19, 3, COMMAND[0, typed], TEXT, BG)
    blink = TYPING.cover?(step) || (step / 6).even?
    put(19, 3 + typed, " ", BG, 0xffffff) if blink
  end

  # 20 bars of 3 columns, 9 rows high.
  def spectrum(step)
    20.times do |bar|
      level = (height(bar, step) * 72).round.clamp(3, 72)
      9.times do |row|
        fill = (level - (row * 8)).clamp(0, 8)
        color = mix(gradient(bar / 19.0), 0xffffff, row * 0.035)
        put(28 - row, 1 + (bar * 4), EIGHTHS[fill] * 3, color, BG) if fill.positive?
      end
    end
  end

  # Whole numbers of cycles in the loop.
  def height(bar, step)
    t = 2 * Math::PI * step / STEPS
    0.5 + (0.24 * Math.sin((9 * t) + (bar * 0.55))) + (0.16 * Math.sin((-14 * t) + (bar * 1.3))) +
      (0.1 * Math.sin((23 * t) + (bar * 2.1)))
  end

  def gradient(position)
    i, rest = (position * (SPECTRUM.size - 1)).divmod(1)
    mix(SPECTRUM[i], SPECTRUM[[i + 1, SPECTRUM.size - 1].min], rest)
  end

  def mix(from, to, ratio)
    rgb(from).zip(rgb(to)).inject(0) { |sum, (a, b)| (sum << 8) | (a + ((b - a) * ratio)).round }
  end

  def rgb(color) = [color >> 16, (color >> 8) & 0xff, color & 0xff]
end

if ARGV[0] == "--show"
  Notcurses::Context.open(suppress_banners: true) do |context|
    Screen.new(context).draw(ARGV.fetch(1, 0).to_i)
    context.render
    context.get
  end
else
  Notcurses::Context.open(output: File::NULL, suppress_banners: true) do |context|
    screen = Screen.new(context)
    table = {}
    steps = Array.new(Screen::STEPS) do |step|
      screen.draw(step)
      screen.cells.map { |cell| table[cell] ||= table.size }
    end
    File.write(ARGV.fetch(0), JSON.generate(rows: Screen::ROWS, cols: Screen::COLS, cells: table.keys, steps: steps))
    warn "#{steps.size} states, #{table.size} different cells, #{table.keys.map(&:first).uniq.size} characters"
  end
end
