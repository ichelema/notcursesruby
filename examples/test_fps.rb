# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# Frame rate test on a real terminal:
#
#   ruby -Ilib examples/test_fps.rb
#
# Three scenes: a plasma that changes nearly every cell, many moving planes, and
# scrolling text. The panel shows the frames per second and where the time of a
# frame goes. 1, 2 and 3 choose the scene, b switches the plasma between
# half-block cells and pixels, l changes the limit, q or Esc quit and print the
# averages.
#
# p99 is the time that 99% of the last frames stay under, from the start of the
# drawing to the end of the write: it shows the pauses that an average hides, such
# as the garbage collector. The objects are the ones Ruby allocates in that time.
#
# The frames counted are the ones written to the terminal: a terminal can skip
# some of them without telling. Over SSH or in a multiplexer the connection can
# be the limit.

require "notcurses"

MIN_ROWS = 13
MIN_COLS = 44
LIMITS = [nil, 60, 30].freeze # frames per second, nil = no limit

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

# Every frame is computed in advance, so the test measures notcurses and not the
# math in Ruby: the plasma is one map of values whose colors rotate.
class Plasma
  FRAMES = 64
  PIXEL_SIDE = 128 # side of the image that the :pixel blit stretches to the plane

  def initialize(stdplane, rows, cols, blitter)
    @plane = stdplane.create_child(rows: rows, cols: cols, y: 0, x: 0)
    @options = {plane: @plane, blitter: blitter, no_degrade: true}
    @options.update((blitter == :pixel) ? {rows: PIXEL_SIDE, cols: PIXEL_SIDE, scale: :stretch} : {rows: rows * 2, cols: cols})
    @frames = frames(@options[:rows], @options[:cols])
  end

  def draw(count) = Notcurses::Visual.blit_rgba(@frames[count % FRAMES], **@options)

  def close = @plane.close

  private

  def frames(height, width)
    colors = Array.new(256) { |i| rainbow(i / 256.0) }
    values = Array.new(height) { |y| Array.new(width) { |x| plasma(y * 6.0 / height, x * 9.0 / width) } }.flatten
    Array.new(FRAMES) { |i| values.map { |value| colors[(value + (i * 256 / FRAMES)) % 256] }.pack("L<*") }
  end

  def plasma(y, x)
    wave = Math.sin(x) + Math.sin(y) + Math.sin((x + y) / 2) + Math.sin(Math.hypot(x - 4.5, y - 3) * 2)
    ((wave + 4) * 32).to_i
  end

  # One RGBA pixel as a little-endian integer.
  def rainbow(hue)
    red, green, blue = [0, 1, 2].map { |i| (127.5 * (1 + Math.cos(2 * Math::PI * (hue - (i / 3.0))))).round }
    red | (green << 8) | (blue << 16) | (255 << 24)
  end
end

# Overlapping planes that bounce on the borders: the cost of composing them.
class Planes
  COUNT = 80
  HEIGHT = 4
  WIDTH = 10

  def initialize(stdplane, rows, cols, _blitter)
    random = Random.new(1) # the same scene at every run
    @limits = [rows - HEIGHT, cols - WIDTH]
    @boxes = Array.new(COUNT) do |i|
      y, x = @limits.map { |limit| random.rand(0..limit) }
      plane = stdplane.create_child(rows: HEIGHT, cols: WIDTH, y: y, x: x)
      plane.set_base(egc: " ", channels: Notcurses::Channels.rgb(255, 255, 255, *Array.new(3) { random.rand(40..200) }))
      plane.putstr("piano #{i}", y: 1, x: 1)
      [plane, [y, x], [random.rand(0.05..0.4), random.rand(0.1..0.8)]]
    end
  end

  def draw(_count)
    @boxes.each do |plane, position, speed|
      2.times do |axis|
        position[axis] += speed[axis]
        next if position[axis].between?(0, @limits[axis])

        speed[axis] = -speed[axis]
        position[axis] = position[axis].clamp(0, @limits[axis])
      end
      plane.move(*position.map(&:round))
    end
  end

  def close = @boxes.each { |plane, *| plane.close }
end

# One more line at every frame, as in a log.
class Text
  WORDS = %w[apertura lettura scrittura chiusura errore avviso conferma attesa].freeze

  def initialize(stdplane, rows, cols, _blitter)
    @plane = stdplane.create_child(rows: rows, cols: cols, y: 0, x: 0)
    @plane.scrolling = true
    @width = cols - 1
    @colors = Array.new(WORDS.size) { |i| Notcurses::Channels.new.with_fg_palindex(9 + (i % 6)) }
  end

  def draw(count)
    kind = count % WORDS.size
    @plane.channels = @colors[kind]
    @plane.putstr("\n#{format("%08d  %-10s connessione %d", count, WORDS[kind], count * 7919 % 10_000)[0, @width]}")
  end

  def close = @plane.close
end

SCENES = {"plasma" => Plasma, "piani" => Planes, "testo" => Text}.freeze

# Frames per second and time per frame, updated twice per second.
class Panel
  INTERVAL = 0.5
  HISTORY = 1000 # frames used for the p99

  attr_reader :average

  def initialize(context, title)
    @context = context
    @plane = context.stdplane.create_child(rows: 11, cols: 40, y: 1, x: 2)
    @plane.set_base(egc: " ", channels: Notcurses::Channels.rgb(0xff, 0xff, 0xff, 0x20, 0x20, 0x30))
    @plane.channels = Notcurses::Channels.rgb(0xff, 0xff, 0xff, 0x20, 0x20, 0x30)
    @plane.perimeter(set: :rounded, channels: Notcurses::Channels.rgb(0xf2, 0x5d, 0x94, 0x20, 0x20, 0x30))
    @plane.putstr(" #{title} ", y: 0, x: 2)
    @start = @window = now
    @total = @frames = 0
    @drawing = 0.0
    @objects = 0
    @times = []
    context.reset_stats
  end

  # Counts a frame: drawing is the time of the scene and time the one of the whole
  # frame, in seconds; objects are the ones allocated.
  def frame(drawing, time, objects)
    @frames += 1
    @drawing += drawing
    @objects += objects
    @times.shift if @times.size == HISTORY
    @times << time
    update if now - @window >= INTERVAL
  end

  def close = @plane.close

  private

  def update
    time = now
    fps = @frames / (time - @window)
    @total += @frames
    @average = @total / (time - @start)
    @lowest = [@lowest, fps].compact.min
    stats = @context.reset_stats # the numbers since the last update
    count = [stats.renders, 1].max
    write(1, format("fps %6.0f   min %5.0f   media %5.0f", fps, @lowest, @average))
    write(2, format("disegno   %9.3f ms", @drawing * 1000 / @frames))
    write(3, format("render    %9.3f ms", stats.render_ns / 1e6 / count))
    write(4, format("raster    %9.3f ms", stats.raster_ns / 1e6 / count))
    write(5, format("scrittura %9.3f ms", stats.writeout_ns / 1e6 / count))
    write(6, format("dati      %9.1f KB per frame", stats.raster_bytes / 1024.0 / count))
    write(7, format("celle     %9d per frame", stats.cellemissions / count))
    write(8, format("p99       %9.3f ms", @times.sort[(@times.size * 0.99).ceil - 1] * 1000))
    write(9, format("oggetti   %9d per frame", @objects / @frames))
    @window = time
    @frames = @objects = 0
    @drawing = 0.0
  end

  def write(row, text) = @plane.putstr(text[0, 36].ljust(36), y: row, x: 2)
end

averages = {}
error = Notcurses::Context.open(suppress_banners: true) do |context|
  scene_index = limit_index = 0
  blitter = :half
  shown = scene = panel = nil
  count = 0
  deadline = now

  loop do
    rows, cols = context.dims
    break "Il terminale deve avere almeno #{MIN_ROWS} righe e #{MIN_COLS} colonne" if rows < MIN_ROWS || cols < MIN_COLS

    limit = LIMITS[limit_index]
    name = SCENES.keys[scene_index]
    title = "#{name}#{" #{blitter}" if name == "plasma"}, #{limit ? "limite #{limit}" : "senza limite"}, #{cols}x#{rows}"
    if title != shown
      [panel, scene].compact.each(&:close)
      context.stdplane.erase
      context.stdplane.putstr("1 plasma  2 piani  3 testo  b blitter  l limite  q esci"[0, cols], y: rows - 1, x: 0)
      scene = SCENES[name].new(context.stdplane, rows - 1, cols, blitter)
      panel = Panel.new(context, title) # after the scene, so it stays on top
      shown = title
      deadline = now
    end

    objects = GC.stat(:total_allocated_objects)
    start = now
    scene.draw(count)
    drawing = now - start
    context.render
    panel.frame(drawing, now - start, GC.stat(:total_allocated_objects) - objects)
    averages[title] = panel.average if panel.average
    count += 1

    # with a limit, wait for the time of the next frame; a key does not shorten the wait
    deadline = limit ? [deadline + (1.0 / limit), now].max : now
    quit = false
    loop do
      input = context.get(timeout: [deadline - now, 0].max)
      break if input.nil?
      next if input.release?

      case input.id
      when "1".ord.."3".ord then scene_index = input.id - "1".ord
      when "b".ord then blitter = (blitter == :half && context.can_pixel?) ? :pixel : :half
      when "l".ord then limit_index = (limit_index + 1) % LIMITS.size
      when Notcurses::Key::ESC, Notcurses::Key::EOF, "q".ord then break quit = true
      end
    end
    break if quit
  end
end
abort error if error
averages.each { |title, fps| puts format("%6.0f fps  %s", fps, title) }
