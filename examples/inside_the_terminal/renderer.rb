# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "blocks"
require_relative "facets"
require_relative "gl"
require_relative "scene"
require_relative "story"

# Draws the show on the GPU, without a window: one block per cell of the screen.
class Renderer
  SHUTTER = 1 / 48.0 # seconds, for the motion blur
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

  def initialize(screen)
    @blocks = Blocks.new(screen)
    create_programs
    create_shapes
    create_shadow
    GL.check!("the start")
  end

  # The size of the frames in pixels, and the shape of the image that they fill:
  # the pixels are not always square.
  def resize(width, height, aspect: width.fdiv(height))
    @width = width
    @height = height
    @aspect = aspect
    [@mirror, @many, @one, @sum, @image, @final_image, @out, *@pyramid].compact.each(&:delete)
    create_targets(width * 2, height * 2)
    @pixels = ::FFI::MemoryPointer.new(:uchar, width * height * 4)
    GL.check!("the size #{width}x#{height}")
  end

  # The bytes of the frame at a time from 0 to 30 seconds: RGBA, from the first
  # row. samples: images for the motion blur.
  def frame(time, samples:)
    @blocks.show(time)
    still = time <= CAMERA_START || time >= Story::FLAT
    @flat = !Story.scene(time)[:lit].positive?
    prepare(time) unless @flat
    @sum.clear
    samples = 1 if still
    samples.times { |k| sample(time, k, samples) }
    finish
    read
  end

  private

  CAMERA_START = Story::CAMERA.first[0]
  private_constant :CAMERA_START

  def create_programs
    @cell = program(Scene::CELL_VERTEX, Scene::CELL)
    @depth = program(Scene::CELL_VERTEX, Scene::SHADOW)
    @floor = program(Scene::FLOOR_VERTEX, Scene::FLOOR)
    @sky, @copy, @down, @up, @final =
      [Scene::SKY, Scene::COPY, Scene::DOWN, Scene::UP, Scene::FINAL].map { |shader| program(Scene::SCREEN_VERTEX, shader) }
    [@cell, @depth, @floor, @sky, @copy, @down, @up, @final].each { |each| each.set(UNITS) }
    [@cell, @depth].each { |each| each.set(planes: Facets.planes.flatten) }
  end

  def program(vertex, fragment) = GL::Program.new(Scene::COMMON + vertex, Scene::COMMON + fragment)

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

  # What does not depend on the size of the frames.
  def create_shadow
    @shadow = GL::ShadowMap.new(4096)
    glyphs, *cells = @blocks.textures
    bind(:glyphs, glyphs, GL::TEXTURE_2D_ARRAY)
    UNITS.keys.grep(/cell_/).zip(cells) { |name, texture| bind(name, texture) }
    bind(:shadow, @shadow.texture)
    GL.glClearColor(0.0, 0.0, 0.0, 1.0)
    GL.glBlendFunc(GL::ONE, GL::ONE)
  end

  # The images are drawn at twice the size, then made smaller.
  def create_targets(*big)
    @mirror = GL::Target.new(@width, @height, GL::RGBA16F, depth: true)
    @many = GL::Target.new(*big, GL::RGBA16F, samples: 8, texture: false, depth: true)
    @one = GL::Target.new(*big, GL::RGBA16F)
    @sum = GL::Target.new(*big, GL::RGBA32F)
    @image = GL::Target.new(@width, @height, GL::RGBA32F)
    @pyramid = (1..7).map { |i| GL::Target.new([@width >> i, 1].max, [@height >> i, 1].max, GL::RGBA16F) }
    @final_image, @out = Array.new(2) { GL::Target.new(@width, @height, GL::RGBA8, texture: false) }
    GL.glBindTexture(GL::TEXTURE_2D, @mirror.texture)
    GL.glTexParameteri(GL::TEXTURE_2D, GL::TEXTURE_MIN_FILTER, GL::LINEAR_MIPMAP_LINEAR)
    GL.glTexParameteri(GL::TEXTURE_2D, GL::TEXTURE_MAX_LEVEL, 6)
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
    (samples == 1) ? camera(time) : camera((time + (shutter * SHUTTER)).clamp(0.0, 30.0), jitter)
    size = [@many.width.to_f, @many.height.to_f]
    [@cell, @floor].each { |program| program.set(size: size) }
    @many.clear
    unless @flat
      quad(@sky)
      quad(@floor) if @floor_visible
    end
    boxes(@cell)
    blit(@many, @one, 0, @one.height)
    @copy.set(weight: 1.0 / samples)
    add { draw(@copy, @sum, image: @one) }
  end

  # Sets the camera in every program that draws the scene.
  def camera(time, jitter = [0.0, 0.0])
    *place, fov = Story.camera(time)
    eye, target, up = place.each_slice(3).to_a
    projection = Story.perspective(fov, @aspect)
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
    draw(@final, @final_image, image: @image, bloom: @pyramid[0])
  end

  # OpenGL starts from the last row: the copy turns the image upside down.
  def read
    blit(@final_image, @out, @height, 0)
    @out.use
    GL.glReadPixels(0, 0, @width, @height, GL::RGBA, GL::UNSIGNED_BYTE, @pixels)
    GL.check!("a frame")
    @pixels.read_bytes(@pixels.size)
  end

  # Copies an image between two rows of the target.
  def blit(from, to, first, last)
    GL.glBindFramebuffer(GL::READ_FRAMEBUFFER, from.id)
    GL.glBindFramebuffer(GL::DRAW_FRAMEBUFFER, to.id)
    GL.glBlitFramebuffer(0, 0, from.width, from.height, 0, first, to.width, last, GL::COLOR_BUFFER_BIT, GL::NEAREST)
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
