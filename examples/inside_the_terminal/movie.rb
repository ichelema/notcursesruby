# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "tmpdir"

# The show as a WebM file of 30 seconds, whose last frame is equal to the first.
# It needs the ffmpeg program.
class Movie
  FPS = 24
  FRAMES = 720
  SAMPLES = 16 # for the motion blur
  WIDTH = 960
  HEIGHT = 720
  BITRATE = "1260k" # less than 5 MB

  # BT.601 is what FFmpeg supposes for a file that does not say it.
  VP9 = %w[-an -vf scale=out_color_matrix=bt601:out_range=tv,format=yuv420p -c:v libvpx-vp9
    -colorspace smpte170m -color_primaries bt709 -color_trc iec61966-2-1 -color_range tv
    -g 240 -row-mt 1 -tile-columns 1 -threads 16 -lag-in-frames 25 -auto-alt-ref 1 -deadline good].freeze

  def initialize(renderer)
    @renderer = renderer
    renderer.resize(WIDTH, HEIGHT)
  end

  # VP9 in two passes reads the frames twice, so they go to a lossless file first.
  def write(path)
    Dir.mktmpdir do |dir|
      master = File.join(dir, "master.mkv")
      draw(master)
      options = ["-i", master, *VP9, "-b:v", BITRATE, "-passlogfile", File.join(dir, "vp9")]
      ffmpeg(*options, "-cpu-used", "4", "-pass", "1", "-f", "null", File::NULL)
      ffmpeg(*options, "-cpu-used", "1", "-pass", "2", path)
    end
  end

  private

  # OpenGL starts from the last row: vflip.
  def draw(master)
    input = ["-f", "rawvideo", "-pix_fmt", "rgba", "-s", "#{WIDTH}x#{HEIGHT}", "-r", FPS.to_s, "-i", "-", "-vf", "vflip"]
    output = ["-c:v", "libx264rgb", "-preset", "ultrafast", "-qp", "0", master]
    IO.popen(["ffmpeg", "-y", "-loglevel", "error", *input, *output], "wb") do |pipe|
      FRAMES.times do |index|
        pipe.write(@renderer.frame(index * 30.0 / (FRAMES - 1), samples: SAMPLES))
        warn "frame #{index} of #{FRAMES}" if (index % 120).zero?
      end
    end
    raise "ffmpeg failed" unless $?.success?
  end

  def ffmpeg(*options)
    system("ffmpeg", "-y", "-loglevel", "error", *options, exception: true)
  end
end
