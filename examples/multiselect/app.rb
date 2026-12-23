# Generated from notcurses 3.0.18
# Source: notcurses/src/poc/multiselect.c
# frozen_string_literal: true

# Manual test of Notcurses::MultiSelector on a real terminal:
#
#   ruby -Ilib examples/multiselect/app.rb
#
# Arrows, PgUp, PgDn, the wheel or a click move the current item; Space checks
# or unchecks it, Enter confirms, q or Esc quit without choosing.

require "notcurses"

# [option, description, already checked]
ITEMS = [
  ["Tomato", "on the base", true],
  ["Mozzarella", "on the base", true],
  ["Basil", "fresh"],
  ["Mushrooms", "champignon"],
  ["Olives", "black"],
  ["Onion", "from Tropea"],
  ["Anchovies", "salted"],
  ["Pineapple", "at your own risk"]
].freeze

def fg(r, g, b) = Notcurses::Channels.new.with_fg_rgb(r, g, b)

choices = Notcurses::Context.open(suppress_banners: true) do |context|
  begin
    context.mice_enable(events: :button)
  rescue Notcurses::ContextError
    nil # terminal without a mouse: the keyboard still works
  end

  # the widget takes the plane and resizes it to what it needs
  plane = context.stdplane.create_child(rows: 1, cols: 1, y: 1, x: 2)
  selector = Notcurses::MultiSelector.new(plane, items: ITEMS, max_display: 6,
    title: "Build your pizza", secondary: "Space: check", footer: "Enter: confirm  q: quit",
    op_channels: fg(0x00, 0xc8, 0x78), desc_channels: fg(0x70, 0x78, 0x90), title_channels: fg(0xf2, 0x5d, 0x94),
    foot_channels: fg(0x88, 0x8b, 0x7e), box_channels: fg(0x5f, 0xaf, 0xff))

  loop do
    context.render
    input = context.get
    next if input.release? && !input.mouse?

    case input.id
    when Notcurses::Key::ENTER
      # selected has a true or false value for each item, in the order of ITEMS
      break ITEMS.zip(selector.selected).filter_map { |(option, *), on| option if on }
    when Notcurses::Key::ESC, Notcurses::Key::EOF, "q".ord then break nil
    else selector.offer_input(input)
    end
  end
end

if choices.nil?
  puts "No choice"
else
  puts choices.empty? ? "No toppings" : "Toppings: #{choices.join(", ")}"
end
