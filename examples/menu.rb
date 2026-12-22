# Generated from notcurses 3.0.18
# Source: notcurses/src/poc/menu.c
# frozen_string_literal: true

# Manual test of Notcurses::Menu on a real terminal:
#
#   ruby -Ilib examples/menu.rb [--bottom]
#
# Alt+f, Alt+m and Alt+a (or a click) open a section, and so does the down
# arrow when the menu is closed. The arrows move the selection, Enter or a
# click choose, Esc closes the section. Ctrl+n, Ctrl+o and q are the item
# shortcuts: notcurses shows them, but the application handles them.

require "notcurses"

# With Ctrl, notcurses delivers the uppercase letter: Ctrl+n arrives as "N".
def key(char, *modifiers) = Notcurses::Input.synthesize(char.ord, modifiers: modifiers)

SECTIONS = [
  {name: "File", shortcut: key("f", :alt), items: [
    {desc: "Nuovo", shortcut: key("N", :ctrl)},
    {desc: "Apri", shortcut: key("O", :ctrl)},
    "Salva",
    nil, # separator
    {desc: "Esci", shortcut: key("q")}
  ]},
  {name: "Modifica", shortcut: key("m", :alt), items: %w[Taglia Copia Incolla]},
  :right,
  {name: "Aiuto", shortcut: key("a", :alt), items: ["Informazioni"]}
].freeze

SHORTCUTS = SECTIONS.grep(Hash).flat_map { |section| section[:items].grep(Hash) }.freeze

# Description of the item chosen by the event, or nil.
def chosen(menu, input)
  item = menu.mouse_selected(input)
  item ||= menu.selected if input.id == Notcurses::Key::ENTER
  item&.desc || SHORTCUTS.find { |entry| entry[:shortcut] == input }&.fetch(:desc)
end

bottom = ARGV.include?("--bottom")

Notcurses::Context.open(suppress_banners: true) do |context|
  begin
    context.mice_enable(events: :button)
  rescue Notcurses::ContextError
    nil # terminal without a mouse: the keyboard still works
  end

  plane = context.stdplane
  menu = Notcurses::Menu.new(plane, sections: SECTIONS, bottom: bottom,
    header_channels: Notcurses::Channels.rgb(0xff, 0xf7, 0xdb, 0xf2, 0x5d, 0x94),
    section_channels: Notcurses::Channels.rgb(0xff, 0xf7, 0xdb, 0x40, 0x40, 0x50))
  menu.set_item_enabled("File", "Salva", false) # grayed out: navigation skips it
  plane.putstr("Alt+f, Alt+m, Alt+a o freccia giù: apri   q: esci", y: bottom ? 0 : plane.dim_y - 1, x: 0)

  loop do
    context.render
    input = context.get
    break if input.id == Notcurses::Key::EOF
    next if input.release? && !input.mouse? # a click arrives when the button is released

    if (desc = chosen(menu, input))
      break if desc == "Esci"

      menu.rollup
      row = plane.dim_y / 2
      plane.erase_region(row, 0, 1, plane.dim_x)
      plane.putstr("Scelta: #{desc}", y: row, align: :center)
    elsif !menu.offer_input(input) && input.id == Notcurses::Key::DOWN
      menu.unroll(0)
    end
  end
end
