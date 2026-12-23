# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "facets"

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

  # fov is the vertical angle of a 4:3 image: a wider one shows more at the
  # sides, a narrower one more above and below.
  def perspective(fov, aspect, near = 0.3, far = 700.0)
    f = [aspect * 3 / 4, 1.0].min / Math.tan(fov * Math::PI / 360)
    [[f / aspect, 0.0, 0.0, 0.0], [0.0, f, 0.0, 0.0],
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
