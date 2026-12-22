# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# Manual test of gradients with pixel graphics (the Kitty protocol, for
# example in Kitty or Ghostty):
#
#   ruby -Ilib examples/gradient.rb
#
# The same RGBA image is drawn twice: in pixels on the left, in half-block
# cells (:half), which work on every terminal, on the right. Arrows or Space
# change the gradient, q or Esc quit.

require "notcurses"

# Side of the image: the blit stretches it to the size of the plane.
SIDE = 256

PINK = [0xf2, 0x5d, 0x94].freeze
BLUE = [0x2d, 0x7d, 0xff].freeze
GREEN = [0x00, 0xc8, 0x78].freeze
YELLOW = [0xff, 0xd7, 0x5f].freeze
NIGHT = [0x10, 0x10, 0x28].freeze

def mix(from, to, ratio) = from.zip(to).map { |a, b| (a + ((b - a) * ratio)).round }

# Each gradient gives the color [r, g, b] of the point (y, x), with y and x from 0 to 1.
GRADIENTS = {
  "Orizzontale" => ->(_y, x) { mix(PINK, BLUE, x) },
  "Quattro angoli" => ->(y, x) { mix(mix(PINK, YELLOW, x), mix(BLUE, GREEN, x), y) },
  "Radiale" => ->(y, x) { mix(YELLOW, NIGHT, [Math.hypot(y - 0.5, x - 0.5) * 2, 1].min) },
  "Arcobaleno" => ->(_y, x) { [0, 1, 2].map { |i| (127.5 * (1 + Math.cos(2 * Math::PI * (x - (i / 3.0))))).round } },
  "Grigi" => ->(_y, x) { mix([0, 0, 0], [255, 255, 255], x) }
}.freeze

def pixels(gradient)
  last = SIDE - 1.0
  Array.new(SIDE) { |y| Array.new(SIDE) { |x| [*gradient.call(y / last, x / last), 255] } }.flatten.pack("C*")
end

# A new plane for every drawing: the :pixel blit shrinks the plane to the bitmap.
def panel(stdplane, data, x:, rows:, cols:, title:, blitter:)
  stdplane.putstr(title, y: 2, x: x)
  plane = stdplane.create_child(rows: rows, cols: cols, y: 3, x: x)
  Notcurses::Visual.blit_rgba(data, plane: plane, rows: SIDE, cols: SIDE, scale: :stretch, blitter: blitter,
    no_degrade: true)
  plane
end

def draw(context, name, data)
  stdplane = context.stdplane
  stdplane.erase
  rows, cols = context.dims
  height = rows - 5
  width = (cols - 3) / 2
  if height < 1 || width < 1
    stdplane.putstr("Terminale troppo piccolo"[0, cols], y: 0, x: 0)
    return []
  end

  stdplane.putstr("Sfumatura: #{name}"[0, cols], y: 0, x: 0)
  stdplane.putstr("Frecce o Spazio: cambia   q: esci"[0, cols], y: rows - 1, x: 0)
  [
    panel(stdplane, data, x: 1, rows: height, cols: width, title: "Pixel"[0, width], blitter: :pixel),
    panel(stdplane, data, x: width + 2, rows: height, cols: width, title: "Mezze celle"[0, width], blitter: :half)
  ]
end

error = Notcurses::Context.open(suppress_banners: true) do |context|
  next "Il terminale non ha la grafica a pixel: prova con Kitty o Ghostty" unless context.can_pixel?

  images = Hash.new { |cache, name| cache[name] = pixels(GRADIENTS.fetch(name)) }
  names = GRADIENTS.keys
  index = 0
  shown = nil
  panels = []
  loop do
    wanted = [index, context.dims]
    if wanted != shown
      panels.each(&:close)
      name = names[index]
      panels = draw(context, "#{name} (#{context.pixel_support})", images[name])
      shown = wanted
    end
    context.render # also updates dims after a terminal resize

    input = context.get(timeout: 0.2)
    next if input.nil? || input.release?

    case input.id
    when Notcurses::Key::RIGHT, Notcurses::Key::DOWN, Notcurses::Key::SPACE then index = (index + 1) % names.size
    when Notcurses::Key::LEFT, Notcurses::Key::UP then index = (index - 1) % names.size
    when Notcurses::Key::ESC, Notcurses::Key::EOF, "q".ord then break nil
    end
  end
end
abort error if error
