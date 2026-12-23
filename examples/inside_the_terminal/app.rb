# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# Inside the terminal: a screen of notcurses comes off the plane, and each of its
# cells becomes a block in 3D, then a tile of a ruby. The GPU draws the show live,
# without a window, and notcurses fills the terminal with each frame:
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
  LENGTH = 30.0 # seconds, then again from the start
  FPS = 24
  DOTS = {sextant: [3, 2], half: [2, 1]}.freeze # rows and columns of pixels in a cell
  # notcurses compresses each frame for the terminal, and a big window takes too
  # long: with more pixels than this the scene has one pixel for each 2x2.
  MANY = 1_300_000

  def initialize(context, renderer)
    @context = context
    @renderer = renderer
    @blitters = [(:pixel if context.can_pixel?), (:sextant if context.can_sextant?), :half].compact
    @time = 0.0
    @paused = @quit = false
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

  # One pixel of the image for each pixel of the terminal, or for each part of a
  # cell: notcurses scales only the images of a big window.
  def layout
    @plane&.close
    @dims = @context.dims
    @plane = @context.stdplane.create_child(rows: @dims[0], cols: @dims[1])
    cell = @context.stdplane.pixel_geom.values_at(:cell_pixel_y, :cell_pixel_x)
    cell = [2, 1] unless cell.all?(&:positive?) # a terminal that does not say it
    size = @dims.zip(DOTS.fetch(@blitters.first, cell)).map { |cells, dots| cells * dots }
    @big = size.inject(:*) > MANY
    @size = @big ? size.map { |side| (side / 2.0).ceil } : size
    aspect = (@dims[1] * cell[1]).fdiv(@dims[0] * cell[0])
    @renderer.resize(*@size.reverse, aspect: aspect)
  end

  def draw
    frame = @renderer.frame(@time, samples: @big ? 4 : 8)
    Notcurses::Visual.blit_rgba(frame, plane: @plane, rows: @size[0], cols: @size[1], blitter: @blitters.first,
      scale: @big ? :stretch : :none, no_interpolate: true)
    @context.refresh if resized? # a resize during a write can leave wrong cells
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
