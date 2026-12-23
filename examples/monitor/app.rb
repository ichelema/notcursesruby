# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# A system monitor for Linux, with Notcurses::UI and Notcurses::Plot:
#
#   ruby -Ilib examples/monitor/app.rb
#
# The charts show the CPU, the memory and the network, one sample per second.
# The arrows and the mouse choose a process, c and m sort by CPU or by memory,
# Enter asks how to stop the process, q or Esc quit.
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

# The last samples as a Notcurses::Plot, one column per sample. A Plot keeps the
# number of samples it had room for when it was created, and its scale never
# shrinks: a new one for each redraw follows the size of the terminal and the
# samples on the screen.
class Chart
  include Notcurses::UI::Component

  HISTORY = 1000

  # colors: the ones of the lowest and of the highest row, with a gradient between
  # them. Without max: the highest sample on the screen is the top of the chart.
  def initialize(parent, colors:, max: 0)
    low, high = colors.map { |rgb| Notcurses::Channels.new.with_fg_rgb24(rgb) }
    @options = {type: :double, max: max, detect_max_only: max.zero?, min_channels: low, max_channels: high}
    @samples = []
    attach_component!(parent, size: nil, weight: 1)
  end

  def add(sample)
    @samples.shift if @samples.size == HISTORY
    @samples << sample
    redraw
  end

  private

  def draw
    @plot&.close # with its plane
    # a new plane is on top of all the others: move it back under an open dialog
    child = plane.create_child(rows: plane.dim_y, cols: plane.dim_x).move_above(plane)
    @plot = Notcurses::Plot.new(child, **@options)
    @samples.last(@plot.slot_count).each_with_index { |sample, x| @plot.add_sample(x, sample) }
  end

  def close_parts = @plot&.close
end

class Monitor
  UI = Notcurses::UI
  FRAME = Notcurses::Channels.new.with_fg_rgb(0x88, 0x8b, 0x7e)
  BAR = Notcurses::Channels.rgb(0xff, 0xf7, 0xdb, 0x40, 0x40, 0x50)
  FOCUS = Notcurses::Channels.rgb(0xff, 0xf7, 0xdb, 0xf2, 0x5d, 0x94)
  # the gradients of the charts, from the lowest row to the highest one
  PINK = [0xa94168, 0xf25d94].freeze
  BLUE = [0x396999, 0x5fafff].freeze
  GREEN = [0x007848, 0x00c878].freeze

  HELP = " ↑/↓: choose  c: sort by CPU  m: sort by memory  Enter: stop  q: quit"
  SIGNALS = {"Terminate" => :TERM, "Kill" => :KILL}.freeze

  def initialize(context)
    @app = UI::App.new(context)
    @sampler = Sampler.new
    @sort = :cpu
    build
    @app.on_key("c") { sort(:cpu) }
    @app.on_key("m") { sort(:memory) }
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
  def chart(parent, colors, max: 0) = [UI::Label.new(parent, styles: :bold, size: 1), Chart.new(parent, colors: colors, max: max)]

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
