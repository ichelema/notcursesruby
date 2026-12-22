# Generated from notcurses 3.0.18
# Source: notcurses/src/poc/selector.c
# frozen_string_literal: true

# Manual test of Notcurses::Selector on a real terminal:
#
#   ruby -Ilib examples/selector.rb
#
# Arrows, PgUp, PgDn, the wheel or a click move the selection; Enter confirms,
# a adds an item, q or Esc quit without choosing.

require "notcurses"

ITEMS = {
  "Ruby" => "dinamico, a oggetti",
  "Rust" => "compilato, senza garbage collector",
  "C" => "il linguaggio di notcurses",
  "Python" => "dinamico, molte librerie",
  "Go" => "compilato, con le goroutine",
  "Zig" => "compilato, senza macro",
  "Elixir" => "funzionale, sulla BEAM",
  "Haskell" => "funzionale puro",
  "Lua" => "piccolo, da incorporare",
  "OCaml" => "funzionale, tipi inferiti"
}.freeze

def fg(r, g, b) = Notcurses::Channels.new.with_fg_rgb(r, g, b)

choice = Notcurses::Context.open(suppress_banners: true) do |context|
  begin
    context.mice_enable(events: :button)
  rescue Notcurses::ContextError
    nil # terminal without a mouse: the keyboard still works
  end

  # the selector takes the plane and resizes it to what it needs
  plane = context.stdplane.create_child(rows: 1, cols: 1, y: 1, x: 2)
  selector = Notcurses::Selector.new(plane, items: ITEMS, max_display: 6,
    title: "Scegli un linguaggio", secondary: "6 voci visibili", footer: "Invio: scegli  a: aggiungi  q: esci",
    op_channels: fg(0x00, 0xc8, 0x78), desc_channels: fg(0x70, 0x78, 0x90), title_channels: fg(0xf2, 0x5d, 0x94),
    foot_channels: fg(0x88, 0x8b, 0x7e), box_channels: fg(0x5f, 0xaf, 0xff))
  added = 0

  loop do
    context.render
    input = context.get
    next if input.release? && !input.mouse?

    case input.id
    when Notcurses::Key::ENTER then break selector.selected
    when Notcurses::Key::ESC, Notcurses::Key::EOF, "q".ord then break nil
    when "a".ord
      added += 1
      selector.add_item("Nuovo #{added}", desc: "aggiunto in fondo")
    else selector.offer_input(input)
    end
  end
end
puts choice ? "Scelta: #{choice}" : "Nessuna scelta"
