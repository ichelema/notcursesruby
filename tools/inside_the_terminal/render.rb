# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# Makes the video "Inside the terminal" on the GPU, without a window:
#
#   ruby -Ilib tools/inside_the_terminal/render.rb --still 2.5,9,15 --out FOLDER </dev/null
#   ruby -Ilib tools/inside_the_terminal/render.rb --video FILE.webm [--size 480x360] </dev/null
#
# notcurses draws the screen (screen.rb), Plane#at reads its cells, and the
# cells go to the shaders (scene.glsl) as textures. The frames go to ffmpeg.

require "optparse"
require "tmpdir"
require_relative "blocks"
require_relative "facets"

FPS = 24
FRAMES = 720

# Where the camera is, and what the scene does, at each second.
module Story
  FLAT_FOV = 40.0
  FLAT_EYE = 30.0 / Math.tan(FLAT_FOV / 2 * Math::PI / 180)
  WAVE = 5.0
  GATHER = 19.5
  RETURN = 26.0
  FLAT = 29.3
  GEM = [0.0, 0.0, 27.0].freeze
  STREET = 22.5 # the blank row 7 of the screen, with the rows spread by 1.5
  SUN = Vec.unit([-0.55, -0.42, 0.72]).freeze

  CAMERA = [ # time, eye, target, up, field of view
    [4.9, 0, 0, FLAT_EYE, 0, 0, 0, 0, 1, 0, FLAT_FOV],
    [7.2, -6, -50, 62, 0, -3, 1, 0, 0.75, 0.65, 42],
    [9.6, -40, -54, 38, -4, 0, 3, 0, 0.1, 1, 46],
    [11.4, -66, 4, 21, -22, 17, 4, 0, 0, 1, 52],
    [12.8, -48, STREET - 1.0, 7.5, -22, STREET, 4.5, 0, 0, 1, 62],
    [14.2, -34, STREET, 4.2, -10, STREET, 4.6, 0, 0.06, 1, 68],
    [16.4, -9, STREET, 4.6, 14, STREET - 0.8, 5.4, 0, -0.06, 1, 68],
    [17.5, 7, STREET - 0.5, 8.5, 27, 19, 5, 0, 0, 1, 66],
    [18.6, 12, 2, 20, 25, 13, 4, 0, 0, 1, 60],
    [19.8, 16, -30, 34, 5, 4, 9, 0, 0, 1, 52],
    [21.6, 14, -62, 37, 0, 0, 22, 0, 0, 1, 45],
    [24.0, 0, -68, 34, 0, 0, 20, 0, 0, 1, 43],
    [26.0, -14, -66, 36, 0, 0, 20, 0, 0, 1, 43],
    [27.6, -6, -34, 74, 0, -2, 10, 0, 0.7, 0.7, 41],
    [29.2, 0, 0, FLAT_EYE, 0, 0, 0, 0, 1, 0, FLAT_FOV]
  ].map { |key| key.map(&:to_f).freeze }.freeze

  module_function

  def smooth(from, to, time)
    x = ((time - from) / (to - from)).clamp(0.0, 1.0)
    x * x * x * ((x * ((x * 6) - 15)) + 10)
  end

  # A monotone cubic curve through the keys: it never goes past a key.
  def camera(time)
    return CAMERA.first.drop(1) if time <= CAMERA.first[0]
    return CAMERA.last.drop(1) if time >= CAMERA.last[0]

    i = CAMERA.rindex { |key| key[0] <= time }
    a = CAMERA[i]
    b = CAMERA[i + 1]
    step = b[0] - a[0]
    s = (time - a[0]) / step
    (1...a.size).map do |k|
      (((1 + (2 * s)) * ((1 - s)**2)) * a[k]) + (s * ((1 - s)**2) * step * slope(i, k)) +
        (s * s * (3 - (2 * s)) * b[k]) + (s * s * (s - 1) * step * slope(i + 1, k))
    end
  end

  def slope(i, k)
    return 0.0 if i.zero? || i == CAMERA.size - 1

    before, key, after = CAMERA[i - 1, 3]
    h0 = key[0] - before[0]
    h1 = after[0] - key[0]
    d0 = (key[k] - before[k]) / h0
    d1 = (after[k] - key[k]) / h1
    return 0.0 unless (d0 * d1).positive?

    w0 = (2 * h1) + h0
    w1 = h1 + (2 * h0)
    (w0 + w1) / ((w0 / d0) + (w1 / d1))
  end

  def look_at(eye, target, up)
    forward = Vec.unit(Vec.sub(target, eye))
    side = Vec.unit(Vec.cross(forward, up))
    axes = [side, Vec.cross(side, forward), Vec.scale(forward, -1)]
    axes.map { |axis| [*axis, -Vec.dot(axis, eye)] } << [0.0, 0.0, 0.0, 1.0]
  end

  def perspective(fov, near = 0.3, far = 700.0)
    f = 1 / Math.tan(fov * Math::PI / 360)
    [[f * 3 / 4, 0.0, 0.0, 0.0], [0.0, f, 0.0, 0.0],
      [0.0, 0.0, (far + near) / (near - far), 2 * far * near / (near - far)], [0.0, 0.0, -1.0, 0.0]]
  end

  # The sun sees the whole screen.
  def light(radius = 66.0, near = 1.0, far = 260.0)
    box = [[1 / radius, 0.0, 0.0, 0.0], [0.0, 1 / radius, 0.0, 0.0],
      [0.0, 0.0, -2 / (far - near), -(far + near) / (far - near)], [0.0, 0.0, 0.0, 1.0]]
    Vec.multiply(box, look_at(Vec.add([0, 0, 8], Vec.scale(SUN, 130)), [0, 0, 8], [0, 1, 0]))
  end

  LIGHT = light.flatten.freeze

  # The values of the uniforms, without the matrix of the camera.
  def scene(t)
    spin = 0.9 + (0.38 * (t - 21))
    cos = Math.cos(spin)
    sin = Math.sin(spin)
    {
      time: t, sun: SUN, light: LIGHT, gempos: GEM, exposure: 1.0,
      gemrot: [cos, -sin, 0.0, sin, cos, 0.0, 0.0, 0.0, 1.0], gemquat: [0.0, 0.0, Math.sin(spin / 2), Math.cos(spin / 2)],
      lit: smooth(4.9, 6.6, t) * (1 - smooth(27.9, 29.2, t)),
      gap: 0.045 * smooth(4.9, 6.4, t) * (1 - smooth(27.6, 29.1, t)),
      spread: 1 + (0.5 * smooth(8.5, 12.0, t) * (1 - smooth(20.5, 23.0, t))),
      rise: t - WAVE, gather: t - GATHER, return: t - RETURN,
      sink: 1 - smooth(GATHER + 1.5, GATHER + 4.0, t),
      fog: (0.0045 * smooth(8.0, 12.0, t) * (1 - smooth(18.0, 20.5, t))) +
        (0.0156 * smooth(11.2, 13.5, t) * (1 - smooth(16.5, 18.6, t))),
      floor: smooth(8.0, 10.0, t) * (1 - smooth(27.0, 28.6, t)),
      glow: smooth(GATHER + 0.6, GATHER + 2.6, t) * (1 - smooth(RETURN + 0.3, RETURN + 2.0, t))
    }
  end
end

class Renderer
  SAMPLES = 16 # of the motion blur
  CELLS = Blocks::ROWS * Blocks::COLS
  UNITS = {glyphs: 0, cell_fg: 1, cell_bg: 2, cell_look: 3, shadow: 4, reflection: 5, image: 6, bloom: 7}.freeze
  FACES = { # the corners of each side of a block: x and y, and 0 for the top or 1 for the bottom
    [0, 0, 1] => [[-1, -1, 0], [1, -1, 0], [1, 1, 0], [-1, 1, 0]],
    [0, 0, -1] => [[-1, 1, 1], [1, 1, 1], [1, -1, 1], [-1, -1, 1]],
    [0, -1, 0] => [[-1, -1, 1], [1, -1, 1], [1, -1, 0], [-1, -1, 0]],
    [0, 1, 0] => [[1, 1, 1], [-1, 1, 1], [-1, 1, 0], [1, 1, 0]],
    [1, 0, 0] => [[1, -1, 1], [1, 1, 1], [1, 1, 0], [1, -1, 0]],
    [-1, 0, 0] => [[-1, 1, 1], [-1, -1, 1], [-1, -1, 0], [-1, 1, 0]]
  }.freeze

  attr_reader :width, :height

  def initialize(screen, width, height)
    @width = width
    @height = height
    warn "OpenGL: #{renderer = EGL.open} #{GL.glGetString(GL::VERSION)}"
    raise "#{renderer} renders on the CPU" if renderer.match?(/llvmpipe|softpipe/)

    @blocks = Blocks.new(screen)
    create_programs
    create_shapes
    create_targets
    @pixels = ::FFI::MemoryPointer.new(:uchar, width * height * 4)
    GL.check!("the start")
  end

  # The bytes of a frame, RGBA, from the last row.
  def frame(index)
    time = index * 30.0 / (FRAMES - 1)
    @blocks.upload(time)
    still = time <= CAMERA_START || time >= Story::FLAT
    @flat = !Story.scene(time)[:lit].positive?
    prepare(time) unless @flat
    @sum.clear
    samples = still ? 1 : SAMPLES
    samples.times { |k| sample(time, k, samples) }
    finish
    read
  end

  private

  CAMERA_START = Story::CAMERA.first[0]
  private_constant :CAMERA_START

  def create_programs
    parts = File.read(File.join(__dir__, "scene.glsl")).split(%r{^//@ (\S+)\n}).drop(1).each_slice(2).to_h
    program = ->(vertex, fragment) { GL::Program.new(fragment, parts["common"] + parts[vertex], parts["common"] + parts[fragment]) }
    @cell = program.call("cell.vert", "cell.frag")
    @depth = program.call("cell.vert", "shadow.frag")
    @floor = program.call("floor.vert", "floor.frag")
    @sky, @copy, @down, @up, @final = %w[sky copy down up final].map { |name| program.call("screen.vert", "#{name}.frag") }
    [@cell, @depth, @floor, @sky, @copy, @down, @up, @final].each { |each| each.set(UNITS) }
    [@cell, @depth].each { |each| each.set(planes: Facets.planes.flatten) }
  end

  def create_shapes
    corners = FACES.flat_map { |normal, points| points.values_at(0, 1, 2, 0, 2, 3).flat_map { |point| point + normal } }
    @box = shape do
      attributes(corners, in_corner: 3, in_normal: 3)
      attributes(Flights.all(Blocks::ROWS, Blocks::COLS).flatten, each: 1,
        in_tile: 3, in_quat: 4, in_c01: 4, in_c23: 4, in_rnd: 4, in_delay: 3)
    end
    @quad = shape { attributes([-1, -1, 1, -1, -1, 1, 1, 1], in_at: 2) }
  end

  def shape
    id = GL.create(:VertexArrays)
    GL.glBindVertexArray(id)
    yield
    id
  end

  # each: 1 for values that change with the cell, not with the corner.
  def attributes(values, each: 0, **sizes)
    GL.glBindBuffer(GL::ARRAY_BUFFER, GL.create(:Buffers))
    GL.glBufferData(GL::ARRAY_BUFFER, values.size * 4, GL.floats(values.map(&:to_f)), GL::STATIC_DRAW)
    offset = 0
    sizes.each do |name, size|
      place = GL::Program::PLACES.fetch(name)
      GL.glEnableVertexAttribArray(place)
      GL.glVertexAttribPointer(place, size, GL::FLOAT, 0, sizes.values.sum * 4, ::FFI::Pointer.new(offset * 4))
      GL.glVertexAttribDivisor(place, each)
      offset += size
    end
  end

  def create_targets
    big = [@width * 2, @height * 2]
    @shadow = GL::ShadowMap.new(4096)
    @mirror = GL::Target.new(@width, @height, GL::RGBA16F, depth: true)
    @many = GL::Target.new(*big, GL::RGBA16F, samples: 8, texture: false, depth: true)
    @one = GL::Target.new(*big, GL::RGBA16F)
    @sum = GL::Target.new(*big, GL::RGBA32F)
    @image = GL::Target.new(@width, @height, GL::RGBA32F)
    @pyramid = (1..7).map { |i| GL::Target.new([@width >> i, 1].max, [@height >> i, 1].max, GL::RGBA16F) }
    @out = GL::Target.new(@width, @height, GL::RGBA8, texture: false)
    GL.glBindTexture(GL::TEXTURE_2D, @mirror.texture)
    GL.glTexParameteri(GL::TEXTURE_2D, GL::TEXTURE_MIN_FILTER, GL::LINEAR_MIPMAP_LINEAR)
    GL.glTexParameteri(GL::TEXTURE_2D, GL::TEXTURE_MAX_LEVEL, 6)
    GL.glClearColor(0.0, 0.0, 0.0, 1.0)
    GL.glBlendFunc(GL::ONE, GL::ONE)

    glyphs, *cells = @blocks.textures
    bind(:glyphs, glyphs, GL::TEXTURE_2D_ARRAY)
    UNITS.keys.grep(/cell_/).zip(cells) { |name, texture| bind(name, texture) }
    bind(:shadow, @shadow.texture)
    bind(:reflection, @mirror.texture)
  end

  # Leaves the unit after the last one active, for the uploads.
  def bind(name, texture, kind = GL::TEXTURE_2D)
    GL.glActiveTexture(GL::TEXTURE0 + UNITS.fetch(name))
    GL.glBindTexture(kind, texture)
    GL.glActiveTexture(GL::TEXTURE0 + UNITS.size)
  end

  # The shadows, and what the ground reflects.
  def prepare(time)
    camera(time)
    @depth.set(viewproj: Story::LIGHT)
    @shadow.clear(GL::DEPTH_BUFFER_BIT)
    boxes(@depth)
    @cell.set(mirror: 1.0, size: [@width.to_f, @height.to_f])
    @mirror.clear
    boxes(@cell)
    GL.glBindTexture(GL::TEXTURE_2D, @mirror.texture)
    GL.glGenerateMipmap(GL::TEXTURE_2D)
  end

  # One of the images of the motion blur.
  def sample(time, k, samples)
    shutter = ((k + 0.5) / samples) - 0.5
    jitter = [((k * 0.7548777) % 1) - 0.5, ((k * 0.5698403) % 1) - 0.5]
    (samples == 1) ? camera(time) : camera((time + (shutter * 0.5 / FPS)).clamp(0.0, 30.0), jitter)
    size = [@many.width.to_f, @many.height.to_f]
    [@cell, @floor].each { |program| program.set(size: size) }
    @many.clear
    unless @flat
      quad(@sky)
      quad(@floor) if @floor_visible
    end
    boxes(@cell)
    GL.glBindFramebuffer(GL::READ_FRAMEBUFFER, @many.id)
    GL.glBindFramebuffer(GL::DRAW_FRAMEBUFFER, @one.id)
    GL.glBlitFramebuffer(0, 0, @many.width, @many.height, 0, 0, @many.width, @many.height, GL::COLOR_BUFFER_BIT, GL::NEAREST)
    @copy.set(weight: 1.0 / samples)
    add { draw(@copy, @sum, image: @one) }
  end

  # Sets the camera in every program that draws the scene.
  def camera(time, jitter = [0.0, 0.0])
    *place, fov = Story.camera(time)
    eye, target, up = place.each_slice(3).to_a
    projection = Story.perspective(fov)
    shift = [2 * jitter[0] / (@width * 2), 2 * jitter[1] / (@height * 2)]
    shift.each_with_index { |by, row| projection[row] = Vec.add(projection[row], Vec.scale(projection[3], by)) }
    matrix = Vec.multiply(projection, Story.look_at(eye, target, up))
    scene = Story.scene(time)
    @floor_visible = scene[:floor].positive?
    values = {**scene, viewproj: matrix.flatten, eye: eye, mirror: 0.0}
    [@cell, @depth, @floor].each { |program| program.set(values) }
    @sky.set(**values, unproject: Vec.inverse(matrix).flatten)
    @final.set(lit: scene[:lit], exposure: scene[:exposure])
  end

  # From the sum to the final colors, with the light around the bright parts.
  def finish
    @copy.set(weight: 1.0)
    draw(@copy, @image, image: @sum)
    [@image, *@pyramid].each_cons(2).with_index do |(from, to), i|
      @down.set(first: i.zero? ? 1.0 : 0.0)
      draw(@down, to, image: from)
    end
    add { @pyramid.reverse.each_cons(2) { |from, to| draw(@up, to, image: from) } }
    draw(@final, @out, image: @image, bloom: @pyramid[0])
  end

  def read
    @out.use
    GL.glReadPixels(0, 0, @width, @height, GL::RGBA, GL::UNSIGNED_BYTE, @pixels)
    GL.check!("a frame")
    @pixels.read_bytes(@pixels.size)
  end

  def boxes(program)
    GL.glUseProgram(program.id)
    GL.glBindVertexArray(@box)
    GL.glEnable(GL::DEPTH_TEST)
    GL.glDrawArraysInstanced(GL::TRIANGLES, 0, 36, CELLS)
    GL.glDisable(GL::DEPTH_TEST)
  end

  def quad(program)
    GL.glUseProgram(program.id)
    GL.glBindVertexArray(@quad)
    GL.glDrawArrays(GL::TRIANGLE_STRIP, 0, 4)
  end

  def draw(program, target, **sources)
    sources.each { |name, source| bind(name, source.texture) }
    target.use
    quad(program)
  end

  def add
    GL.glEnable(GL::BLEND)
    yield
    GL.glDisable(GL::BLEND)
  end
end

# Sends frames to ffmpeg. OpenGL starts from the last row: vflip.
class Movie
  # BT.601 is what FFmpeg supposes for a file that does not say it.
  VP9 = %w[-an -vf scale=out_color_matrix=bt601:out_range=tv,format=yuv420p -c:v libvpx-vp9
    -colorspace smpte170m -color_primaries bt709 -color_trc iec61966-2-1 -color_range tv
    -g 240 -row-mt 1 -tile-columns 1 -threads 16 -lag-in-frames 25 -auto-alt-ref 1 -deadline good].freeze

  def initialize(renderer)
    @renderer = renderer
  end

  def still(index, path)
    write([index], "-frames:v", "1", path)
  end

  # Two passes, so the frames go to a lossless file first.
  def video(path, bitrate)
    Dir.mktmpdir do |dir|
      master = File.join(dir, "master.mkv")
      write(0...FRAMES, "-c:v", "libx264rgb", "-preset", "ultrafast", "-qp", "0", master)
      options = ["-i", master, *VP9, "-b:v", bitrate, "-passlogfile", File.join(dir, "vp9")]
      ffmpeg(*options, "-cpu-used", "4", "-pass", "1", "-f", "null", File::NULL)
      ffmpeg(*options, "-cpu-used", "1", "-pass", "2", path)
    end
  end

  private

  def write(frames, *output)
    size = "#{@renderer.width}x#{@renderer.height}"
    input = ["-f", "rawvideo", "-pix_fmt", "rgba", "-s", size, "-r", FPS.to_s, "-i", "-", "-vf", "vflip"]
    IO.popen(["ffmpeg", "-y", "-loglevel", "error", *input, *output], "wb") do |pipe|
      frames.each do |index|
        pipe.write(@renderer.frame(index))
        warn "frame #{index}" if (index % 120).zero? && frames.size > 1
      end
    end
    raise "ffmpeg failed" unless $?.success?
  end

  def ffmpeg(*options)
    system("ffmpeg", "-y", "-loglevel", "error", *options, exception: true)
  end
end

if $PROGRAM_NAME == __FILE__
  options = {size: "960x720", bitrate: "1260k", out: "."}
  OptionParser.new do |parser|
    parser.on("--still SECONDS", Array, "PNG files of these seconds, separated by commas")
    parser.on("--out FOLDER", "for the PNG files")
    parser.on("--video FILE", "WebM file")
    parser.on("--bitrate RATE", "of the video, 1260k by default: less than 5 MB")
    parser.on("--size WIDTHxHEIGHT", /\A\d+x\d+\z/, "960x720 by default")
  end.parse!(into: options)

  Notcurses::Context.open(output: File::NULL, suppress_banners: true) do |context|
    movie = Movie.new(Renderer.new(Screen.new(context), *options[:size].split("x").map(&:to_i)))
    options.fetch(:still, []).each do |second|
      index = (second.to_f * FPS).round.clamp(0, FRAMES - 1)
      path = File.join(options[:out], format("frame_%03d.png", index))
      movie.still(index, path)
      puts path
    end
    movie.video(options[:video], options[:bitrate]) if options[:video]
  end
end
