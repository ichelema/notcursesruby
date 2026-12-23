# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "ffi"

# This computer cannot show the example: the message says why.
Unsupported = Class.new(StandardError)

# The parts of EGL, OpenGL 3.3 and FreeType that the example needs, with the ffi
# gem and the libraries of the system.
module EGL
  extend ::FFI::Library

  ffi_lib "libEGL.so.1"

  attach_function :eglGetDisplay, [:pointer], :pointer
  attach_function :eglGetPlatformDisplay, %i[uint pointer pointer], :pointer
  attach_function :eglInitialize, %i[pointer pointer pointer], :uint
  attach_function :eglBindAPI, [:uint], :uint
  attach_function :eglChooseConfig, %i[pointer pointer pointer int pointer], :uint
  attach_function :eglCreateContext, %i[pointer pointer pointer pointer], :pointer
  attach_function :eglMakeCurrent, %i[pointer pointer pointer pointer], :uint

  SURFACE_TYPE = 0x3033
  RENDERABLE_TYPE = 0x3040
  OPENGL_BIT = 0x0008
  NONE = 0x3038
  OPENGL_API = 0x30A2
  CONTEXT_MAJOR_VERSION = 0x3098
  CONTEXT_MINOR_VERSION = 0x30FB
  CONTEXT_PROFILE_MASK = 0x30FD
  CONTEXT_CORE_PROFILE_BIT = 0x0001
  PLATFORM_SURFACELESS = 0x31DD

  # Makes an OpenGL 3.3 core context without a window and without a surface.
  # The first platform does not need a display, so it also works over SSH; an old
  # driver has only the default one.
  def self.open
    names = [PLATFORM_SURFACELESS, nil].lazy.filter_map { |platform| start(platform) }
    name = names.find { |found| !found.match?(/llvmpipe|softpipe/) } and return name

    raise Unsupported, names.first ? "OpenGL renders on the CPU here (#{names.first})" : "EGL gives no OpenGL 3.3 context"
  end

  # The name of the renderer, or nil.
  def self.start(platform)
    display = platform ? eglGetPlatformDisplay(platform, nil, nil) : eglGetDisplay(nil)
    return if display.null? || eglInitialize(display, nil, nil).zero? || eglBindAPI(OPENGL_API).zero?

    config = ::FFI::MemoryPointer.new(:pointer)
    count = ::FFI::MemoryPointer.new(:int)
    eglChooseConfig(display, attributes(SURFACE_TYPE, 0, RENDERABLE_TYPE, OPENGL_BIT), config, 1, count)
    return if count.read_int.zero?

    version = attributes(CONTEXT_MAJOR_VERSION, 3, CONTEXT_MINOR_VERSION, 3, CONTEXT_PROFILE_MASK, CONTEXT_CORE_PROFILE_BIT)
    context = eglCreateContext(display, config.read_pointer, nil, version)
    return if context.null? || eglMakeCurrent(display, nil, nil, context).zero?

    GL.glGetString(GL::RENDERER)
  end

  def self.attributes(*values) = ::FFI::MemoryPointer.new(:int, values.size + 1).write_array_of_int([*values, NONE])
  private_class_method :start, :attributes
end

module GL
  extend ::FFI::Library

  ffi_lib "libOpenGL.so.0"

  {
    glGetString: [[:uint], :string], glGetError: [[], :uint],
    glEnable: [[:uint], :void], glDisable: [[:uint], :void], glBlendFunc: [%i[uint uint], :void],
    glViewport: [%i[int int int int], :void], glClear: [[:uint], :void], glClearColor: [%i[float float float float], :void],
    glPixelStorei: [%i[uint int], :void],
    glCreateShader: [[:uint], :uint], glShaderSource: [%i[uint int pointer pointer], :void], glCompileShader: [[:uint], :void],
    glGetShaderiv: [%i[uint uint pointer], :void], glGetShaderInfoLog: [%i[uint int pointer pointer], :void],
    glCreateProgram: [[], :uint], glAttachShader: [%i[uint uint], :void], glLinkProgram: [[:uint], :void],
    glGetProgramiv: [%i[uint uint pointer], :void], glGetProgramInfoLog: [%i[uint int pointer pointer], :void],
    glUseProgram: [[:uint], :void], glGetUniformLocation: [%i[uint string], :int], glBindAttribLocation: [%i[uint uint string], :void],
    glUniform1i: [%i[int int], :void], glUniform1f: [%i[int float], :void],
    glUniform2fv: [%i[int int pointer], :void], glUniform3fv: [%i[int int pointer], :void], glUniform4fv: [%i[int int pointer], :void],
    glUniformMatrix3fv: [%i[int int uchar pointer], :void], glUniformMatrix4fv: [%i[int int uchar pointer], :void],
    glGenVertexArrays: [%i[int pointer], :void], glBindVertexArray: [[:uint], :void],
    glGenBuffers: [%i[int pointer], :void], glBindBuffer: [%i[uint uint], :void],
    glBufferData: [%i[uint long pointer uint], :void],
    glEnableVertexAttribArray: [[:uint], :void], glVertexAttribDivisor: [%i[uint uint], :void],
    glVertexAttribPointer: [%i[uint int uint uchar int pointer], :void],
    glDrawArrays: [%i[uint int int], :void], glDrawArraysInstanced: [%i[uint int int int], :void],
    glGenTextures: [%i[int pointer], :void], glBindTexture: [%i[uint uint], :void], glActiveTexture: [[:uint], :void],
    glTexParameteri: [%i[uint uint int], :void], glTexParameterf: [%i[uint uint float], :void], glGenerateMipmap: [[:uint], :void],
    glTexImage2D: [%i[uint int int int int int uint uint pointer], :void],
    glTexSubImage2D: [%i[uint int int int int int uint uint pointer], :void],
    glTexImage3D: [%i[uint int int int int int int uint uint pointer], :void],
    glTexSubImage3D: [%i[uint int int int int int int int uint uint pointer], :void],
    glDeleteFramebuffers: [%i[int pointer], :void], glDeleteTextures: [%i[int pointer], :void],
    glDeleteRenderbuffers: [%i[int pointer], :void],
    glGenFramebuffers: [%i[int pointer], :void], glBindFramebuffer: [%i[uint uint], :void],
    glFramebufferTexture2D: [%i[uint uint uint uint int], :void],
    glFramebufferRenderbuffer: [%i[uint uint uint uint], :void], glCheckFramebufferStatus: [[:uint], :uint],
    glGenRenderbuffers: [%i[int pointer], :void], glBindRenderbuffer: [%i[uint uint], :void],
    glRenderbufferStorageMultisample: [%i[uint int uint int int], :void],
    glBlitFramebuffer: [%i[int int int int int int int int uint uint], :void],
    glDrawBuffer: [[:uint], :void], glReadBuffer: [[:uint], :void],
    glReadPixels: [%i[int int int int uint uint pointer], :void]
  }.each { |name, (arguments, result)| attach_function name, arguments, result }

  RENDERER = 0x1F01
  FLOAT = 0x1406
  UNSIGNED_BYTE = 0x1401
  TRIANGLES = 0x0004
  TRIANGLE_STRIP = 0x0005
  DEPTH_TEST = 0x0B71
  BLEND = 0x0BE2
  ONE = 1
  COLOR_BUFFER_BIT = 0x4000
  DEPTH_BUFFER_BIT = 0x0100
  UNPACK_ALIGNMENT = 0x0CF5
  VERTEX_SHADER = 0x8B31
  FRAGMENT_SHADER = 0x8B30
  COMPILE_STATUS = 0x8B81
  LINK_STATUS = 0x8B82
  ARRAY_BUFFER = 0x8892
  STATIC_DRAW = 0x88E4
  TEXTURE_2D = 0x0DE1
  TEXTURE_2D_ARRAY = 0x8C1A
  TEXTURE0 = 0x84C0
  TEXTURE_MAG_FILTER = 0x2800
  TEXTURE_MIN_FILTER = 0x2801
  TEXTURE_WRAP_S = 0x2802
  TEXTURE_WRAP_T = 0x2803
  TEXTURE_MAX_ANISOTROPY = 0x84FE
  TEXTURE_COMPARE_MODE = 0x884C
  TEXTURE_MAX_LEVEL = 0x813D
  COMPARE_REF_TO_TEXTURE = 0x884E
  NEAREST = 0x2600
  LINEAR = 0x2601
  LINEAR_MIPMAP_LINEAR = 0x2703
  CLAMP_TO_EDGE = 0x812F
  RED = 0x1903
  RGB = 0x1907
  RGBA = 0x1908
  DEPTH_COMPONENT = 0x1902
  R8 = 0x8229
  RGBA8 = 0x8058
  RGBA16F = 0x881A
  RGBA32F = 0x8814
  DEPTH_COMPONENT24 = 0x81A6
  FRAMEBUFFER = 0x8D40
  READ_FRAMEBUFFER = 0x8CA8
  DRAW_FRAMEBUFFER = 0x8CA9
  FRAMEBUFFER_COMPLETE = 0x8CD5
  RENDERBUFFER = 0x8D41
  COLOR_ATTACHMENT0 = 0x8CE0
  DEPTH_ATTACHMENT = 0x8D00

  # One new object: GL.create(:Textures)
  def self.create(kind)
    id = ::FFI::MemoryPointer.new(:uint)
    public_send(:"glGen#{kind}", 1, id)
    id.read_uint
  end

  def self.delete(kind, id) = public_send(:"glDelete#{kind}", 1, ::FFI::MemoryPointer.new(:uint).write_uint(id))

  def self.floats(values) = ::FFI::MemoryPointer.new(:float, values.size).write_array_of_float(values)

  def self.check!(place)
    error = glGetError
    raise format("OpenGL error 0x%x: %s", error, place) unless error.zero?
  end

  # A linked program. The uniforms that the compiler removed are ignored.
  class Program
    # The attributes have the same places in every program.
    PLACES = {in_corner: 0, in_normal: 1, in_tile: 2, in_quat: 3, in_c01: 4, in_c23: 5, in_rnd: 6, in_delay: 7, in_at: 0}.freeze

    attr_reader :id

    def initialize(vertex, fragment)
      @id = GL.glCreateProgram
      [[VERTEX_SHADER, vertex], [FRAGMENT_SHADER, fragment]].each { |type, source| GL.glAttachShader(@id, compile(type, source)) }
      PLACES.each { |attribute, place| GL.glBindAttribLocation(@id, place, attribute.to_s) }
      GL.glLinkProgram(@id)
      report(:Program, @id, LINK_STATUS)
      @places = Hash.new { |places, uniform| places[uniform] = GL.glGetUniformLocation(@id, "u_#{uniform}") }
      @scratch = ::FFI::MemoryPointer.new(:float, 100)
    end

    # Matrices are arrays of rows, one after the other.
    def set(values)
      GL.glUseProgram(@id)
      values.each do |uniform, value|
        place = @places[uniform]
        next if place.negative?
        next GL.glUniform1f(place, value) if value.is_a?(Float)
        next GL.glUniform1i(place, value) if value.is_a?(Integer)

        @scratch.write_array_of_float(value)
        case value.size
        when 2 then GL.glUniform2fv(place, 1, @scratch)
        when 3 then GL.glUniform3fv(place, 1, @scratch)
        when 9 then GL.glUniformMatrix3fv(place, 1, 1, @scratch)
        when 16 then GL.glUniformMatrix4fv(place, 1, 1, @scratch)
        else GL.glUniform4fv(place, value.size / 4, @scratch)
        end
      end
    end

    private

    def compile(type, source)
      shader = GL.glCreateShader(type)
      text = ::FFI::MemoryPointer.from_string(source)
      GL.glShaderSource(shader, 1, ::FFI::MemoryPointer.new(:pointer).write_pointer(text), nil)
      GL.glCompileShader(shader)
      report(:Shader, shader, COMPILE_STATUS)
      shader
    end

    def report(kind, id, status)
      done = ::FFI::MemoryPointer.new(:int)
      GL.public_send(:"glGet#{kind}iv", id, status, done)
      return if done.read_int == 1

      log = ::FFI::MemoryPointer.new(:char, 8192)
      GL.public_send(:"glGet#{kind}InfoLog", id, log.size, nil, log)
      raise "#{kind}: #{log.read_string}"
    end
  end

  # A framebuffer with its color texture, or with a renderbuffer when it is only
  # drawn and copied.
  class Target
    attr_reader :id, :texture, :width, :height

    def initialize(width, height, format, samples: 0, texture: true, depth: false)
      @width = width
      @height = height
      @buffers = []
      @id = GL.create(:Framebuffers)
      GL.glBindFramebuffer(FRAMEBUFFER, @id)
      if texture
        @texture = GL.texture(width, height, format)
        GL.glFramebufferTexture2D(FRAMEBUFFER, COLOR_ATTACHMENT0, TEXTURE_2D, @texture, 0)
      else
        attach(COLOR_ATTACHMENT0, format, samples)
      end
      attach(DEPTH_ATTACHMENT, DEPTH_COMPONENT24, samples) if depth
      GL.complete!
    end

    def use
      GL.glBindFramebuffer(FRAMEBUFFER, @id)
      GL.glViewport(0, 0, @width, @height)
    end

    def clear(bits = COLOR_BUFFER_BIT | DEPTH_BUFFER_BIT)
      use
      GL.glClear(bits)
    end

    def delete
      @buffers.each { |buffer| GL.delete(:Renderbuffers, buffer) }
      GL.delete(:Textures, @texture) if @texture
      GL.delete(:Framebuffers, @id)
    end

    private

    def attach(point, format, samples)
      @buffers << (buffer = GL.create(:Renderbuffers))
      GL.glBindRenderbuffer(RENDERBUFFER, buffer)
      GL.glRenderbufferStorageMultisample(RENDERBUFFER, samples, format, @width, @height)
      GL.glFramebufferRenderbuffer(FRAMEBUFFER, point, RENDERBUFFER, buffer)
    end
  end

  # The framebuffer of a shadow map: only depth, compared by the sampler.
  class ShadowMap < Target
    def initialize(size)
      @width = @height = size
      @id = GL.create(:Framebuffers)
      GL.glBindFramebuffer(FRAMEBUFFER, @id)
      @texture = GL.texture(size, size, DEPTH_COMPONENT24, components: DEPTH_COMPONENT)
      GL.glTexParameteri(TEXTURE_2D, TEXTURE_COMPARE_MODE, COMPARE_REF_TO_TEXTURE)
      GL.glFramebufferTexture2D(FRAMEBUFFER, DEPTH_ATTACHMENT, TEXTURE_2D, @texture, 0)
      GL.glDrawBuffer(0)
      GL.glReadBuffer(0)
      GL.complete!
    end
  end

  def self.complete!
    status = glCheckFramebufferStatus(FRAMEBUFFER)
    raise format("framebuffer not complete: 0x%x", status) unless status == FRAMEBUFFER_COMPLETE
  end

  def self.texture(width, height, format, components: RGBA, filter: LINEAR)
    id = create(:Textures)
    glBindTexture(TEXTURE_2D, id)
    glTexImage2D(TEXTURE_2D, 0, format, width, height, 0, components, FLOAT, nil)
    parameters(TEXTURE_2D, filter, filter)
    id
  end

  def self.parameters(target, min, mag)
    {TEXTURE_MIN_FILTER => min, TEXTURE_MAG_FILTER => mag, TEXTURE_WRAP_S => CLAMP_TO_EDGE, TEXTURE_WRAP_T => CLAMP_TO_EDGE}
      .each { |name, value| glTexParameteri(target, name, value) }
  end
end

# The coverage of a character, from FreeType.
module FreeType
  extend ::FFI::Library

  ffi_lib "libfreetype.so.6"

  attach_function :FT_Init_FreeType, [:pointer], :int
  attach_function :FT_New_Face, %i[pointer string long pointer], :int
  attach_function :FT_Set_Pixel_Sizes, %i[pointer uint uint], :int
  attach_function :FT_Load_Char, %i[pointer ulong int32], :int

  RENDER = 4
  # Offsets on 64 bits, from freetype/freetype.h of FreeType 2.
  FACE_GLYPH = 152
  SLOT_BITMAP = 152
  BITMAP_BUFFER = SLOT_BITMAP + 16
  SLOT_LEFT = 192

  class Face
    def initialize(path, index, size)
      library = ::FFI::MemoryPointer.new(:pointer)
      face = ::FFI::MemoryPointer.new(:pointer)
      check(FreeType.FT_Init_FreeType(library), "FT_Init_FreeType")
      check(FreeType.FT_New_Face(library.read_pointer, path, index, face), "FT_New_Face(#{path})")
      @face = face.read_pointer
      check(FreeType.FT_Set_Pixel_Sizes(@face, 0, size), "FT_Set_Pixel_Sizes")
    end

    # Rows of bytes, the column of the first byte, and the height of the first
    # row on the baseline.
    def bitmap(char)
      check(FreeType.FT_Load_Char(@face, char.ord, RENDER), "FT_Load_Char(#{char})")
      slot = @face.get_pointer(FACE_GLYPH)
      rows, width, pitch = slot.get_array_of_int32(SLOT_BITMAP, 3)
      left, top = slot.get_array_of_int32(SLOT_LEFT, 2)
      buffer = slot.get_pointer(BITMAP_BUFFER)
      [Array.new(rows) { |row| buffer.get_bytes(row * pitch, width) }, left, top]
    end

    private

    def check(error, name)
      raise format("%s failed (FreeType error 0x%x)", name, error) unless error.zero?
    end
  end
end
