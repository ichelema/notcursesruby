# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# A system monitor for Linux, with Notcurses::UI and charts in pixels:
#
#   ruby -Ilib examples/monitor/app.rb
#
# The charts show the CPU, the memory and the network, one sample per second. In
# a terminal without pixel graphics they are made of block characters. The arrows
# and the mouse choose a process, c and m sort by CPU or by memory, Enter asks how
# to stop the process, b switches the charts between pixels and blocks, q or Esc
# quit.
#
# If the charts are empty, press b: a multiplexer such as Zellij can say that the
# terminal has pixel graphics after you attach from one that does not.
#
# As in top, 100% of the CPU of a process is one core: the chart is about the
# whole machine instead.

require "etc"
require "notcurses"

# The numbers of /proc. The kernel only counts (CPU ticks, bytes received), so a
# percentage or a speed is the difference between two calls of update.
class Sampler
  Row = Struct.new(:pid, :name, :cpu, :memory)
  CORES = Etc.nprocessors
  PAGE = Etc.sysconf(Etc::SC_PAGESIZE)
  TICKS = Etc.sysconf(Etc::SC_CLK_TCK).to_f # per second

  attr_reader :cpu, :memory, :total_memory, :received, :sent, :processes

  def initialize
    @ticks = {}
    @counters = [now, *cpu_ticks, *network_bytes]
    update
  end

  def update
    counters = [now, *cpu_ticks, *network_bytes]
    seconds, busy, all, received, sent = counters.zip(@counters).map { |new, old| [new - old, 0].max }
    @counters = counters
    @cpu = 100.0 * busy / [all, 1].max
    @received, @sent = [received, sent].map { |bytes| (bytes / seconds).round }
    info = File.read("/proc/meminfo").scan(/^(\w+): +(\d+) kB/).to_h { |name, size| [name, size.to_i * 1024] }
    @total_memory = info.fetch("MemTotal")
    @memory = @total_memory - info.fetch("MemAvailable")
    update_processes(seconds)
  end

  private

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Ticks of all the cores: busy, and total.
  def cpu_ticks
    ticks = File.open("/proc/stat", &:gets).split.drop(1).first(8).map(&:to_i)
    [ticks.sum - ticks[3] - ticks[4], ticks.sum] # without idle and iowait
  end

  # Bytes received and sent by the network cards. A bridge or a VPN would count
  # the same bytes again; a container has no cards, only virtual interfaces.
  def network_bytes
    interfaces = File.readlines("/proc/net/dev").drop(2).to_h do |line|
      name, numbers = line.split(":")
      [name.strip, numbers.split.values_at(0, 8).map(&:to_i)]
    end
    cards = interfaces.select { |name, _| File.exist?("/sys/class/net/#{name}/device") }
    cards = interfaces.except("lo") if cards.empty?
    [cards.values.sum(&:first), cards.values.sum(&:last)]
  end

  def update_processes(seconds)
    before = @ticks
    @ticks = {}
    @processes = Dir.children("/proc").grep(/\A\d+\z/).filter_map do |pid|
      # the name is in parentheses, and it can contain spaces and parentheses
      head, _, tail = File.binread("/proc/#{pid}/stat").rpartition(")")
      fields = tail.split
      ticks = @ticks[pid] = fields[11].to_i + fields[12].to_i
      cpu = 100 * [ticks - before.fetch(pid, ticks), 0].max / TICKS / seconds
      Row.new(pid.to_i, head.partition("(").last.gsub(/[^ -~]/n, "?"), cpu, fields[21].to_i * PAGE)
    rescue Errno::ENOENT, Errno::ESRCH
      nil # the process ended in the meantime
    end
  end
end

# The last samples, one per column of cells. On a terminal with pixel graphics
# the chart is an image: a smooth curve, and under it the color fades into the
# background. Elsewhere it is a Notcurses::Plot, made of block characters.
class Chart
  include Notcurses::UI::Component

  HISTORY = 1000

  # Without max: the highest sample on the screen is the top of the chart.
  def initialize(parent, color:, max: nil)
    @color = color
    @max = max
    @pixels = true
    @samples = []
    attach_component!(parent, size: nil, weight: 1)
  end

  def add(sample)
    @samples.shift if @samples.size == HISTORY
    @samples << sample
    redraw
  end

  def switch
    @pixels = !@pixels
    redraw
  end

  private

  def draw
    @chart&.close # a Plot closes its plane too
    # a new plane is on top of all the others: move it back under an open dialog
    child = plane.create_child(rows: plane.dim_y, cols: plane.dim_x).move_above(plane)
    @background = context.default_background || 0
    @chart = (@pixels && context.can_pixel?) ? draw_image(child) : draw_plot(child)
  end

  def close_parts = @chart&.close

  # A Plot keeps the number of samples it had room for when it was created, and
  # its scale never shrinks: a new one for each redraw follows the size of the
  # terminal and the samples on the screen.
  def draw_plot(child)
    low, high = [mix(@background, @color, 0.7), @color].map { |rgb| Notcurses::Channels.new.with_fg_rgb24(rgb) }
    plot = Notcurses::Plot.new(child, type: :double, max: @max || 0, detect_max_only: @max.nil?, min_channels: low, max_channels: high)
    samples = @samples.last(plot.slot_count)
    # a low sample keeps half a cell: without it a quiet chart looks empty
    least = (@max || samples.max || 0) * 1.01 / (child.dim_y * 3)
    samples.each_with_index { |sample, x| plot.add_sample(x, [sample, least].max) }
    plot
  end

  # The image is made by columns, and transpose turns them into rows: Ruby
  # computes only the pixels on the edges of the line, and copies the others.
  def draw_image(child)
    samples = @samples.last(child.dim_x + 1)
    return child if samples.size < 2

    cell_height, cell_width = child.pixel_geom.values_at(:cell_pixel_y, :cell_pixel_x)
    height = child.dim_y * cell_height
    width = child.dim_x * cell_width
    @area = Array.new(height) { |y| mix(@background, @color, 0.7 - (0.6 * y / height)) }
    radius = [cell_width / 8.0, 0.75].max # of the line
    edges = stroke(curve(samples, cell_width, radius, height - radius), radius)
    blank = Array.new(height, 0) # transparent
    filled = @area.map { |rgb| opaque(rgb) }
    columns = Array.new(width - edges.size, blank) + edges.map { |edge| column(blank, filled, *edge) }
    rgba = columns.transpose.map { |row| row.pack("N*") }.join
    Notcurses::Visual.blit_rgba(rgba, plane: child, rows: height, cols: width, scale: :stretch, blitter: :pixel)
    child
  end

  # The height of the curve at each pixel. It goes through all the samples, and
  # between two of them it never goes over or under both (a monotone cubic).
  def curve(samples, step, top, bottom)
    max = @max || [samples.max, 1].max
    points = samples.map { |sample| bottom + ((top - bottom) * (sample.to_f / max).clamp(0, 1)) }
    rises = points.each_cons(2).map { |a, b| b - a }
    slopes = [0, *rises.each_cons(2).map { |a, b| (a * b).positive? ? 2 * a * b / (a + b) : 0 }, 0]
    points.each_cons(2).with_index.flat_map do |(from, to), i|
      Array.new(step) do |x|
        t = x / step.to_f
        s = 1 - t
        (from * s * s * (1 + (2 * t))) + (to * t * t * (1 + (2 * s))) + (t * s * ((slopes[i] * s) - (slopes[i + 1] * t)))
      end
    end
  end

  # The line that a round brush draws along the curve: for each column, where it
  # starts and ends, and how many pixels each edge takes to fade.
  def stroke(curve, radius)
    reach = radius.floor
    brush = (-reach..reach).map { |dx| [dx, Math.sqrt((radius**2) - (dx**2))] }
    last = curve.size - 1
    top, bottom = [[-1, :min], [1, :max]].map do |side, pick|
      curve.each_index.map { |x| brush.map { |dx, dy| curve[(x + dx).clamp(0, last)] + (side * dy) }.public_send(pick) }
    end
    fades = [top, bottom].map { |edge| edge.each_index.map { |x| [(edge[[x + 1, last].min] - edge[[x - 1, 0].max]).abs / 2, 1].max } }
    top.zip(bottom, *fades)
  end

  def column(blank, filled, top, bottom, top_fade, bottom_fade)
    first = (top - (top_fade / 2)).floor.clamp(0, blank.size)
    last = (bottom + (bottom_fade / 2)).ceil.clamp(first, blank.size)
    line = (first...last).map do |y|
      above = (((top - y - 0.5) / top_fade) + 0.5).clamp(0, 1)
      below = (((y + 0.5 - bottom) / bottom_fade) + 0.5).clamp(0, 1)
      opaque(mix(mix(@color, @area[y], below), @background, above))
    end
    blank.first(first) + line + filled.drop(last)
  end

  def opaque(rgb) = (rgb << 8) | 0xff

  # Red and blue in one step, then green: a multiplication by 256 at most does
  # not make them overlap.
  def mix(from, to, ratio)
    part = (ratio * 256).round
    [0xff00ff, 0x00ff00].sum { |mask| ((from & mask) + ((((to & mask) - (from & mask)) * part) >> 8)) & mask }
  end
end

class Monitor
  UI = Notcurses::UI
  FRAME = Notcurses::Channels.new.with_fg_rgb(0x88, 0x8b, 0x7e)
  BAR = Notcurses::Channels.rgb(0xff, 0xf7, 0xdb, 0x40, 0x40, 0x50)
  FOCUS = Notcurses::Channels.rgb(0xff, 0xf7, 0xdb, 0xf2, 0x5d, 0x94)
  PINK = 0xf25d94
  BLUE = 0x5fafff
  GREEN = 0x00c878

  HELP = " c/m: sort  b: blocks  Enter: stop  q: quit"
  SIGNALS = {"Terminate" => :TERM, "Kill" => :KILL}.freeze

  def initialize(context)
    @app = UI::App.new(context)
    @sampler = Sampler.new
    @sort = :cpu
    build
    @app.on_key("c") { sort(:cpu) }
    @app.on_key("m") { sort(:memory) }
    @app.on_key("b") { [@cpu, @memory, @received, @sent].each { |_, chart| chart.switch } }
    ["q", Notcurses::Key::ESC].each { |key| @app.on_key(key) { @app.stop } }
    @app.after(0.2) { update } # the first numbers, without waiting for a second
    @app.every(1) { update }
  end

  def run = @app.run

  private

  def build
    top = UI::Container.new(@app.root, direction: :horizontal, weight: 2)
    bottom = UI::Container.new(@app.root, direction: :horizontal, weight: 3)
    @cpu = chart(panel(top, "CPU"), PINK, max: 100)
    @memory = chart(panel(top, "Memory"), BLUE, max: 100)
    processes = panel(bottom, "Processes", weight: 3)
    @header = UI::Label.new(processes, channels: BAR, size: 1)
    @list = UI::ListView.new(processes, focused_channels: FOCUS) { ask }
    network = panel(bottom, "Network", weight: 2)
    @received = chart(network, GREEN)
    @sent = chart(network, GREEN)
    bar = UI::Container.new(@app.root, direction: :horizontal, size: 1)
    @status = UI::Label.new(bar, text: HELP, channels: BAR)
    @clock = UI::Label.new(bar, channels: BAR, size: 9)
  end

  def panel(parent, title, weight: 1)
    UI::Container.new(parent, border: true, title: title, channels: FRAME, weight: weight)
  end

  # A line of text with the current value, and the chart under it.
  def chart(parent, color, max: nil) = [UI::Label.new(parent, styles: :bold, size: 1), Chart.new(parent, color: color, max: max)]

  def update
    @sampler.update
    show(@cpu, @sampler.cpu, format("%.0f%% of %d cores", @sampler.cpu, Sampler::CORES))
    share = 100.0 * @sampler.memory / @sampler.total_memory
    show(@memory, share, format("%.0f%%  %s of %s", share, size(@sampler.memory), size(@sampler.total_memory)))
    show(@received, @sampler.received, "↓ #{size(@sampler.received)}/s")
    show(@sent, @sampler.sent, "↑ #{size(@sampler.sent)}/s")
    show_processes
    @clock.text = Time.now.strftime("%T")
  end

  def show((label, chart), sample, text)
    label.text = text
    chart.add(sample)
  end

  def size(bytes) = "#{Notcurses.byte_prefix(bytes, omit_decimal: true)}B"

  def show_processes
    # the rows move at every update: the choice stays on the process, or on the first row
    chosen = selected if @list.selected&.positive?
    @rows = @sampler.processes.sort_by { |row| [-row[@sort], -row.memory, row.pid] }
    titles = {cpu: "CPU%", memory: "MEMORY"}.map { |key, title| (key == @sort) ? "▼#{title}" : title }
    @header.text = format("%7s %-15s %6s %10s", "PID", "NAME", *titles)
    @list.items = @rows.map { |row| format("%7d %-15.15s %6.1f %10s", row.pid, row.name, row.cpu, size(row.memory)) }
    index = @rows.index { |row| row.pid == chosen.pid } if chosen
    @list.selected = index if index
  end

  def selected = @rows[@list.selected]

  def sort(key)
    @sort = key
    show_processes
  end

  # The rows can move while the dialog is open: it is about this process.
  def ask
    process = selected
    UI::Dialog.new(@app, text: "Stop #{process.name} (#{process.pid})?", title: "Stop a process",
      buttons: ["Cancel", *SIGNALS.keys], channels: BAR) do |choice|
      signal(process, SIGNALS[choice]) if SIGNALS.key?(choice)
    end
  end

  def signal(process, name)
    Process.kill(name, process.pid)
    report("SIG#{name} sent to #{process.name} (#{process.pid})")
  rescue Errno::EPERM, Errno::ESRCH => e
    report("#{process.name} (#{process.pid}): #{e.message}")
  end

  def report(text)
    @reset&.cancel
    @status.text = " #{text}"
    @reset = @app.after(4) { @status.text = HELP }
  end
end

abort "This example reads /proc: it needs Linux." unless File.readable?("/proc/stat")

Notcurses::Context.open(suppress_banners: true) do |context|
  begin
    context.mice_enable
  rescue Notcurses::ContextError
    nil # terminal without a mouse: the keyboard is enough
  end
  Monitor.new(context).run
end
