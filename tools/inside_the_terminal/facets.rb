# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# Vectors are arrays of 3 numbers, matrices are arrays of rows.
module Vec
  module_function

  def add(a, b) = a.zip(b).map { |x, y| x + y }
  def sub(a, b) = a.zip(b).map { |x, y| x - y }
  def scale(a, k) = a.map { |x| x * k }
  def dot(a, b) = a.zip(b).sum { |x, y| x * y }
  def unit(a) = scale(a, 1 / Math.sqrt(dot(a, a)))
  def cross(a, b) = [(a[1] * b[2]) - (a[2] * b[1]), (a[2] * b[0]) - (a[0] * b[2]), (a[0] * b[1]) - (a[1] * b[0])]

  def multiply(a, b)
    columns = b.transpose
    a.map { |row| columns.map { |column| dot(row, column) } }
  end

  # Gauss-Jordan, with the largest pivot.
  def inverse(matrix)
    size = matrix.size
    rows = matrix.each_with_index.map { |row, i| row + Array.new(size) { |j| (i == j) ? 1.0 : 0.0 } }
    size.times do |i|
      pivot = (i...size).max_by { |r| rows[r][i].abs }
      rows[i], rows[pivot] = rows[pivot], rows[i]
      rows[i] = scale(rows[i], 1 / rows[i][i])
      size.times { |r| rows[r] = sub(rows[r], scale(rows[i], rows[r][i])) unless r == i }
    end
    rows.map { |row| row.last(size) }
  end

  # The rotation of a matrix with these columns, as x, y, z, w.
  def quaternion(u, v, n)
    w = Math.sqrt([0, 1 + u[0] + v[1] + n[2]].max)
    x = Math.sqrt([0, 1 + u[0] - v[1] - n[2]].max) * sign(v[2] - n[1])
    y = Math.sqrt([0, 1 - u[0] + v[1] - n[2]].max) * sign(n[0] - u[2])
    z = Math.sqrt([0, 1 - u[0] - v[1] + n[2]].max) * sign(u[1] - v[0])
    unit([x, y, z, w])
  end

  def sign(x) = x.negative? ? -1 : 1
end

# The gem: 25 facets, each one covered with cells.
module Facets
  RADIUS = 24.5 # with this one the gem takes 2282 of the 2400 cells
  Tile = Struct.new(:position, :rotation, :corners)

  module_function

  # Table, crown and pavilion of a gem with 8 sides.
  def polygons
    table = ring(0.60 * RADIUS, 0.36 * RADIUS, 0.5)
    girdle = ring(RADIUS, 0.0, 0.0)
    culet = [0.0, 0.0, -0.98 * RADIUS]
    sides = (0...8).flat_map do |i|
      j = (i + 1) % 8
      [[girdle[i], girdle[j], table[i]], [table[i], girdle[j], table[j]], [girdle[j], girdle[i], culet]]
    end
    [table, *sides]
  end

  def ring(radius, z, turn)
    Array.new(8) do |i|
      angle = 2 * Math::PI * (i + turn) / 8
      [radius * Math.cos(angle), radius * Math.sin(angle), z]
    end
  end

  # The normal of a facet, from inside to outside.
  def normal(polygon)
    n = Vec.unit(Vec.cross(Vec.sub(polygon[1], polygon[0]), Vec.sub(polygon[2], polygon[0])))
    Vec.dot(n, polygon.inject { |a, b| Vec.add(a, b) }).negative? ? Vec.scale(n, -1) : n
  end

  # Normal and distance of each facet, for the shader.
  def planes = polygons.map { |polygon| normal(polygon).then { |n| [*n, Vec.dot(n, polygon[0])] } }

  def tiles = polygons.flat_map { |polygon| cover(polygon) }

  # Rows of cells, parallel to the horizontal side of the facet.
  def cover(polygon)
    n = normal(polygon)
    up = Vec.sub([0.0, 0.0, 1.0], Vec.scale(n, n[2]))
    v = (Vec.dot(up, up) < 1e-12) ? [0.0, 1.0, 0.0] : Vec.unit(up)
    u = Vec.cross(v, n)
    flat = polygon.map { |point| [Vec.dot(point, u), Vec.dot(point, v)] }
    low, high = flat.map(&:last).minmax
    count = [((high - low) / 2).round, 1].max
    origin = Vec.scale(n, Vec.dot(n, polygon[0]))
    rotation = Vec.quaternion(u, v, n)
    (0...count).flat_map do |k|
      row(flat, low + ((high - low) * k / count), low + ((high - low) * (k + 1) / count)).map do |quad|
        x = quad.sum(&:first) / 4
        y = quad.sum(&:last) / 4
        corners = quad.flat_map { |px, py| [shrink(px - x), shrink(py - y)] }
        Tile.new(Vec.add(origin, Vec.add(Vec.scale(u, x), Vec.scale(v, y))), rotation, corners)
      end
    end
  end

  def row(flat, bottom, top)
    a0, a1 = span(flat, bottom + 1e-6)
    b0, b1 = span(flat, top - 1e-6)
    columns = [((a1 - a0 + b1 - b0) / 2).round, 1].max
    Array.new(columns) do |c|
      from = c.fdiv(columns)
      to = (c + 1).fdiv(columns)
      [[a0 + ((a1 - a0) * from), bottom], [a0 + ((a1 - a0) * to), bottom], [b0 + ((b1 - b0) * to), top], [b0 + ((b1 - b0) * from), top]]
    end
  end

  # The line between two cells.
  def shrink(x) = x - (Vec.sign(x) * [x.abs * 0.5, 0.045].min)

  def span(flat, y)
    flat.zip(flat.rotate).filter_map do |(px, py), (qx, qy)|
      px + ((qx - px) * (y - py) / (qy - py)) if (py - y) * (qy - y) <= 0 && py != qy
    end.minmax
  end
end

# What each cell does in the video, as 22 numbers for the vertex shader: its
# tile of the gem (position, rotation, 4 corners), 3 random numbers, 1 if it
# stays out of the gem, and its delays in the wave, the gem and the return.
module Flights
  module_function

  # The screen covers the gem like a cloth: its center becomes the table.
  def all(rows, cols)
    random = Random.new(7)
    total = rows * cols
    places = Array.new(total) { |i| [(i % cols) + 0.5 - (cols / 2), rows - (((i / cols) + 0.5) * 2)] }
    ranks = by(total) { |i| reach(*places[i]) }
    tiles = Facets.tiles
    loose = (0...total).to_a.sample(total - tiles.size, random: random)
    chosen = assign(places, ranks.each_with_index.reject { |_, rank| loose.include?(rank) }.map(&:first), tiles)
    rank = ranks.each_with_index.to_h
    far = places.map { |place| from_cursor(*place) }.max
    Array.new(total) do |i|
      x, y, z = Array.new(3) { random.rand }
      late = rank[i].fdiv(total - 1)
      delays = [from_cursor(*places[i]) / far * 2.6, late + (x * 0.35), ((1 - late) * 0.7) + (y * 0.3)]
      [*numbers(chosen[i]), x, y, z, chosen[i] ? 0.0 : 1.0, *delays]
    end
  end

  def by(count) = (0...count).sort_by { |i| [yield(i), i] }

  def reach(x, y) = [x.abs / 40, y.abs / 30].max + (0.25 * Math.hypot(x / 40, y / 30))

  def from_cursor(x, y) = Math.hypot(x + 36.5, y + 9)

  # Cells and tiles in rings from the center, each ring sorted by angle.
  def assign(places, cells, tiles)
    order = by(tiles.size) do |i|
      x, y, z = tiles[i].position
      (z > 0.3 * Facets::RADIUS) ? Math.hypot(x, y) / Facets::RADIUS : 2 - (z / Facets::RADIUS)
    end
    cells.each_slice(90).zip(order.each_slice(90)).each_with_object({}) do |(some, found), chosen|
      some = some.sort_by { |i| Math.atan2(places[i][1], places[i][0]) }
      found = found.sort_by { |i| Math.atan2(tiles[i].position[1], tiles[i].position[0]) }
      some.zip(found) { |cell, tile| chosen[cell] = tiles[tile] }
    end
  end

  def numbers(tile)
    return [*tile.position, *tile.rotation, *tile.corners] if tile

    [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, -0.275, -0.55, 0.275, -0.55, 0.275, 0.55, -0.275, 0.55]
  end
end
