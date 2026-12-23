# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# A video player. notcurses decodes the file with the FFmpeg libraries, so it
# plays every format that FFmpeg reads, without the ffmpeg program:
#
#   ruby -Ilib examples/video/app.rb [file or URL]
#
# Without a file it plays a part of The Big Swallow (1901) by James Williamson,
# which is in the public domain. There is no sound: notcurses reads only the
# images. The first row is the one of ncplayer, the player of notcurses.
#
# Space pauses, + and - change the speed, the up and down arrows change the size
# of the image in pixels, q or Esc quit. b changes the blitter: pixels (where the
# terminal can, for example Kitty or Ghostty), sextants or half-block cells.
# At the end Space plays the video again.

require "notcurses"

class Player
  BAR = Notcurses::Channels.rgb(0xff, 0xf7, 0xdb, 0x40, 0x40, 0x50)
  GREEN = Notcurses::Channels.new.with_fg_rgb(0x00, 0xc8, 0x78)

  def initialize(context, path)
    @context = context
    @path = path
    @blitters = [(:pixel if context.can_pixel?), (:sextant if context.can_sextant?), :half].compact
    @height = 720 # of the image in pixels, 4:3
    @speed = 1.0
    @paused = @quit = false
  end

  def run
    until @quit
      Notcurses::Visual.open(@path) do |video|
        @frame = 1
        @time = 0.0
        loop { break if play(video) || @quit }
        @paused = true
        play(video) while @paused && !@quit # the last frame, until Space
      end
    end
  end

  private

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def pixel? = @blitters.first == :pixel

  # Returns true at the end of the video, false when a key or a resize stops it:
  # the next call starts again from the same frame.
  def play(video)
    @dims = @context.dims
    @context.stdplane.erase
    plane = create_plane
    previous = nil
    drawn = 0
    # without interpolation notcurses compresses the pixels better
    video.stream(plane: plane, timescale: 1 / @speed, blitter: @blitters.first, scale: :scale,
      y: :center, x: :center, no_interpolate: pixel?) do |_plane, deadline|
      if previous
        @frame += 1
        @time += (deadline - previous) * @speed
      end
      previous = deadline
      # a slow terminal skips the late frames, but shows one every 0.25 seconds
      next if now > deadline && now - drawn < 0.25

      continue = show(deadline)
      drawn = now
      :stop unless continue
    end
  ensure
    plane&.close
  end

  # Between the first and the last row. In pixels the plane has the size of the image.
  def create_plane
    rows = [@dims[0] - 2, 1].max
    cols = @dims[1]
    if pixel?
      cell = @context.stdplane.pixel_geom
      rows = (@height / cell[:cell_pixel_y]).clamp(1, rows)
      cols = (@height * 4 / 3 / cell[:cell_pixel_x]).clamp(1, cols)
    end
    @context.stdplane.create_child(rows: rows, cols: cols, y: :center, x: :center)
  end

  # Shows the frame until the deadline, or until a key when paused. Returns false
  # after a key or a resize.
  def show(deadline)
    loop do
      draw_top
      draw_bar
      @context.render # also updates dims after a resize
      if @context.dims != @dims
        @context.refresh # a resize during a write can leave wrong cells
        return false
      end

      input = @context.get(timeout: @paused ? 0.2 : [deadline - now, 0].max)
      return true if input.nil? && !@paused
      next if input.nil? || input.release?

      press(input.id)
      return false
    end
  end

  def press(key)
    case key
    when Notcurses::Key::SPACE then @paused = !@paused
    when "+".ord, "=".ord then @speed = [@speed * 2, 4.0].min
    when "-".ord then @speed = [@speed / 2, 0.25].max
    when Notcurses::Key::UP then @height = [@height + 120, 1080].min
    when Notcurses::Key::DOWN then @height = [@height - 120, 240].max
    when "b".ord then @blitters.rotate!
    when Notcurses::Key::ESC, Notcurses::Key::EOF, "q".ord then @quit = true
    end
  end

  def draw_top
    left = format("frame %06d (%s)", @frame, Notcurses.blitter_name(@blitters.first))
    right = Time.at(@time).utc.strftime("%H:%M:%S.0%L") # ncplayer writes the milliseconds with 4 digits
    draw_row(0, GREEN, left + right.rjust(@dims[1] - left.size))
  end

  def draw_bar
    size = "#{@height * 4 / 3}x#{@height}  " if pixel?
    draw_row(@dims[0] - 1, BAR, format(" %s %gx  %sSpace pause  +/- speed  ↑↓ size  b blitter  q quit",
      @paused ? "‖" : "▶", @speed, size))
  end

  def draw_row(row, channels, text)
    plane = @context.stdplane
    plane.channels = channels
    plane.putstr(text[0, @dims[1]].ljust(@dims[1]), y: row, x: 0)
  end
end

path = ARGV.fetch(0) { File.join(__dir__, "the_big_swallow.webm") }
abort "The film is not in the gem: give the player a file or a URL" if ARGV.empty? && !File.exist?(path)

error = Notcurses::Context.open(suppress_banners: true) do |context|
  next "notcurses was built without video support" unless context.can_open_videos?

  Player.new(context, path).run
  nil
rescue Notcurses::VisualError => e
  "Cannot play #{path}\n#{e.message}"
end
abort error if error
