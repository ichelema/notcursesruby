# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# Inside the terminal: a screen of notcurses comes off the plane, and each of its
# cells becomes a block in 3D, then a tile of a ruby. The GPU draws the show live,
# without a window, and notcurses puts each frame in the terminal:
#
#   ruby -Ilib examples/inside_the_terminal/app.rb
#   ruby -Ilib examples/inside_the_terminal/app.rb --video FILE.webm   # makes a video, with ffmpeg
#
# Space pauses, the left and right arrows move by one second, b changes the
# blitter: pixels (where the terminal can, for example Kitty or Ghostty), sextants
# or half-block cells. q or Esc quit.
#
# It needs Linux with a GPU (EGL and OpenGL 3.3), FreeType and fontconfig: the
# program calls them with the ffi gem.

require "notcurses"

begin
  require_relative "renderer"
rescue LoadError => e
  abort "This example needs Linux with EGL, OpenGL and FreeType: #{e.message}"
end

class Show
  BAR = Notcurses::Channels.rgb(0xff, 0xf7, 0xdb, 0x40, 0x40, 0x50)
  LENGTH = 30.0 # seconds, then again from the start
  FPS = 24
  SAMPLES = 8 # for the motion blur
  HEIGHT = 720 # of the image in pixels, at most
  DOTS = {sextant: [3, 2], half: [2, 1]}.freeze # rows and columns of pixels in a cell

  def initialize(context, renderer)
    @context = context
    @renderer = renderer
    @blitters = [(:pixel if context.can_pixel?), (:sextant if context.can_sextant?), :half].compact
    @time = 0.0
    @paused = @quit = false
    @frames = [] # when the last ones were drawn
  end

  def run
    last = deadline = now
    until @quit
      layout if @context.dims != @dims
      draw
      running = !@paused
      deadline = [deadline + (1.0 / FPS), now].max # a slow terminal does not catch up
      deadline = now if wait(deadline)
      time = now
      @time = (@time + time - last) % LENGTH if running
      last = time
    end
  end

  private

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # The image is 4:3, above the last row. Each of its pixels is a pixel of the
  # terminal or a part of a cell, so notcurses does not have to scale it.
  def layout
    @plane&.close
    @context.stdplane.erase
    @dims = @context.dims
    rows = [@dims[0] - 1, 1].max
    height, width, rows, cols = (@blitters.first == :pixel) ? pixels(rows, @dims[1]) : cells(rows, @dims[1])
    @plane = @context.stdplane.create_child(rows: rows, cols: cols, y: (@dims[0] - 1 - rows) / 2, x: :center)
    @size = [height, width]
    @renderer.resize(width, height)
    @frames.clear
  end

  def pixels(rows, cols)
    cell = @context.stdplane.pixel_geom
    height = [HEIGHT, rows * cell[:cell_pixel_y], cols * cell[:cell_pixel_x] * 3 / 4].min
    width = height * 4 / 3
    [height, width, height.fdiv(cell[:cell_pixel_y]).ceil, width.fdiv(cell[:cell_pixel_x]).ceil]
  end

  # A cell is twice as high as it is wide.
  def cells(rows, cols)
    rows = rows.clamp(1, [cols * 3 / 8, 1].max)
    cols = (rows * 8 / 3).clamp(1, cols)
    [rows * DOTS[@blitters.first][0], cols * DOTS[@blitters.first][1], rows, cols]
  end

  def draw
    height, width = @size
    row = width * 4
    frame = @renderer.frame(@time, samples: SAMPLES)
    frame = Array.new(height) { |y| frame.byteslice((height - 1 - y) * row, row) }.join # OpenGL starts from the last row
    Notcurses::Visual.blit_rgba(frame, plane: @plane, rows: height, cols: width, blitter: @blitters.first)
    draw_bar
    @context.refresh if resized? # a resize during a write can leave wrong cells
  end

  def draw_bar
    @frames << now
    @frames.shift while @frames.first < @frames.last - 1
    text = format(" %s %4.1f s  %2d fps  %dx%d %s  Space pause  ←→ move  b blitter  q quit",
      @paused ? "‖" : "▶", @time, @frames.size - 1, @size[1], @size[0], Notcurses.blitter_name(@blitters.first))
    @context.stdplane.channels = BAR
    @context.stdplane.putstr(text[0, @dims[1]].ljust(@dims[1]), y: @dims[0] - 1, x: 0)
  end

  # Until the next frame, or until a key when paused. Returns true after a key.
  def wait(deadline)
    loop do
      input = @context.get(timeout: @paused ? 0.2 : [deadline - now, 0].max)
      if input.nil?
        return false if !@paused || resized?
      elsif !input.release?
        press(input.id)
        return true
      end
    end
  end

  # A render updates dims.
  def resized?
    @context.render
    @context.dims != @dims
  end

  def press(key)
    case key
    when Notcurses::Key::SPACE then @paused = !@paused
    when Notcurses::Key::RIGHT then @time = (@time + 1) % LENGTH
    when Notcurses::Key::LEFT then @time = (@time - 1) % LENGTH
    when "b".ord
      @blitters.rotate!
      @dims = nil
    when Notcurses::Key::ESC, Notcurses::Key::EOF, "q".ord then @quit = true
    end
  end
end

begin
  EGL.open
  if ARGV[0] == "--video"
    require_relative "movie"
    path = ARGV.fetch(1) { abort "usage: app.rb --video FILE.webm" }
    Notcurses::Context.open(output: File::NULL, suppress_banners: true) do |context|
      Movie.new(Renderer.new(Screen.new(context))).write(path)
    end
  else
    Notcurses::Context.open(suppress_banners: true) { |context| Show.new(context, Renderer.new(Screen.new(context))).run }
  end
rescue Unsupported => e
  abort "This example needs a GPU and a monospace font: #{e.message}"
end
