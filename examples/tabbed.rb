# Generated from notcurses 3.0.18
# Source: notcurses/src/poc/tabbed.c
# frozen_string_literal: true

# Manual test of Notcurses::Tabbed on a real terminal:
#
#   ruby -Ilib examples/tabbed.rb [--bottom]
#
# The left and right arrows change tab, [ and ] scroll the names, comma and
# period move the selected tab, a adds a tab, r removes it, q or Esc quit.

require "notcurses"

HELP = "←/→: cambia  [ ]: scorri  , .: sposta  a: aggiungi  r: rimuovi  q: esci"
NAMES = %w[mela banana ciliegia dattero fico kiwi limone mango noce oliva pera].freeze

# The block of a tab draws the content at every redraw, if the tab is selected.
def add_tab(tabbed, name, after: nil)
  created = Time.now.strftime("%T")
  tabbed.add(name, after: after) do |tab, content|
    content.erase
    content.putstr("Tab: #{tab.name}", y: 0, x: 0)
    content.putstr("Creato alle #{created}", y: 1, x: 0) if content.dim_y > 1
  end
end

Notcurses::Context.open(suppress_banners: true) do |context|
  stdplane = context.stdplane
  rows, cols = context.dims
  stdplane.putstr(HELP[0, cols], y: 0, x: 0)
  plane = stdplane.create_child(rows: [rows - 3, 2].max, cols: [cols - 4, 1].max, y: 2, x: 2)
  tabbed = Notcurses::Tabbed.new(plane, separator: " │ ", bottom: ARGV.include?("--bottom"),
    selected_channels: Notcurses::Channels.rgb(0xff, 0xf7, 0xdb, 0xf2, 0x5d, 0x94),
    header_channels: Notcurses::Channels.rgb(0xff, 0xf7, 0xdb, 0x40, 0x40, 0x50),
    separator_channels: Notcurses::Channels.rgb(0x88, 0x8b, 0x7e, 0x40, 0x40, 0x50))
  colors = Notcurses::Channels.rgb(0xff, 0xff, 0xff, 0x18, 0x30, 0x48)
  tabbed.content_plane.set_base(egc: " ", channels: colors)
  tabbed.content_plane.channels = colors
  # without after: the new tab goes right after the selected one
  %w[uno due tre quattro].inject(nil) { |last, name| add_tab(tabbed, name, after: last) }
  names = NAMES.cycle

  loop do
    tabbed.ensure_selected_header_visible
    tabbed.redraw # the other methods only change the state
    tabbed.content_plane.erase if tabbed.empty? # without tabs no block erases the last content
    context.render
    input = context.get
    next if input.release?

    selected = tabbed.selected # nil without tabs
    case input.id
    when Notcurses::Key::RIGHT then tabbed.next
    when Notcurses::Key::LEFT then tabbed.prev
    when "[".ord then tabbed.rotate(-1)
    when "]".ord then tabbed.rotate(1)
    when ",".ord then selected&.move_left
    when ".".ord then selected&.move_right
    when "a".ord then add_tab(tabbed, names.next)
    when "r".ord then tabbed.delete(selected) if selected
    when Notcurses::Key::ESC, Notcurses::Key::EOF, "q".ord then break
    end
  end
end
