# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# Manual test of CLI mode (Notcurses::Context with cli_mode: true) on a real
# terminal:
#
#   ruby -Ilib examples/cli.rb
#
# CLI mode stays on the normal screen, below the lines of the shell, but it
# has planes, widgets and rendering: here a menu that disappears after the
# choice and steps that update in place. Arrows and Enter choose, Esc or q
# quit. At the end the output stays in the scrollback of the terminal.

require "notcurses"

def fg(r, g, b) = Notcurses::Channels.new.with_fg_rgb(r, g, b)

PINK = fg(0xf2, 0x5d, 0x94)
GREEN = fg(0x00, 0xc8, 0x78)
GRAY = fg(0x88, 0x8b, 0x7e)

SPINNER = %w[⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏].freeze

STEPS = {
  "test" => ["Preparo l'ambiente", "Eseguo le spec", "Leggo la coverage"],
  "build" => ["Controllo i file", "Costruisco la gem"],
  "docs" => ["Leggo i commenti YARD", "Scrivo le pagine"]
}.freeze

def write(plane, text, channels = 0)
  plane.channels = channels
  plane.putstr(text)
end

# The selector lives on a child plane: once it is closed, its rows are free
# again for the text of the standard plane.
def choose(context, title, items)
  stdplane = context.stdplane
  plane = stdplane.create_child(rows: 1, cols: 1, y: stdplane.cursor_y, x: 0)
  selector = Notcurses::Selector.new(plane, items: items, title: title, title_channels: PINK,
    op_channels: GREEN, desc_channels: GRAY, box_channels: GRAY)
  loop do
    context.render
    input = context.get
    next if input.release?

    case input.id
    when Notcurses::Key::ENTER then return selector.selected
    when Notcurses::Key::ESC, Notcurses::Key::EOF, "q".ord then return nil
    else selector.offer_input(input)
    end
  end
ensure
  selector&.close
end

# Rewrites the same row at every turn; the final "\n" moves to the next one.
def run_step(context, text)
  plane = context.stdplane
  row = plane.cursor_y
  20.times do |i|
    plane.move_cursor(row, 0)
    write(plane, SPINNER[i % SPINNER.size], PINK)
    write(plane, " #{text}")
    context.render
    sleep 0.05
  end
  plane.move_cursor(row, 0)
  write(plane, "✓", GREEN)
  write(plane, " #{text}\n")
  context.render
end

# The free rows are created before the context opens, so the menu fits even
# when the shell prompt is at the bottom of the screen.
ROWS = 12
print "\n" * ROWS, "\e[#{ROWS}A"
$stdout.flush

row = Notcurses::Context.open(cli_mode: true, suppress_banners: true) do |context|
  plane = context.stdplane
  choice = choose(context, "Cosa vuoi eseguire?",
    [["test", "esegue la suite"], ["build", "costruisce la gem"], ["docs", "genera la documentazione"]])
  if choice
    write(plane, "Scelta: ", GRAY)
    write(plane, "#{choice}\n", PINK)
    STEPS.fetch(choice).each { |text| run_step(context, text) }
    write(plane, "Fatto (dimostrazione: nessun comando eseguito)\n", GRAY)
  else
    write(plane, "Nessuna scelta\n", GRAY)
  end
  context.render
  plane.cursor_y
end

# On close notcurses leaves the cursor at the lowest point it wrote to, below
# the menu that is now gone: move it back under the text.
print "\e[#{row + 1};1H"
