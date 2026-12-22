# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/direct.h
# frozen_string_literal: true

# Manual test of Notcurses::Direct on a real terminal:
#
#   ruby -Ilib examples/direct.rb [image]
#
# Direct mode writes colors, lines and images in the normal line output,
# without the alternate screen: at the end the output stays in the scrollback
# of the terminal. With a file as argument, it draws that image.

require "notcurses"

def fg(r, g, b) = Notcurses::Channels.new.with_fg_rgb(r, g, b)

PINK = fg(0xf2, 0x5d, 0x94)
BLUE = fg(0x5f, 0xaf, 0xff)
GREEN = fg(0x00, 0xc8, 0x78)
GRAY = fg(0x88, 0x8b, 0x7e)

def show_styles(direct)
  direct.supported_styles.each do |style|
    direct.styles = style
    direct.putstr(style.to_s, channels: BLUE)
    direct.styles = []
    direct.putstr("  ")
  end
  direct.putstr("\n\n")
end

# The box uses relative cursor movements, which do not scroll the terminal at
# the bottom of the screen: make room first, then move back up.
def show_box(direct, text)
  rows = 3
  cols = Notcurses.strwidth(text) + 4
  direct.putstr("\n" * rows)
  direct.cursor_up(count: rows)
  direct.box(rows, cols, set: :rounded, ul: PINK, ur: BLUE, ll: BLUE, lr: PINK)
  direct.cursor_up.cursor_left(count: cols - 2)
  direct.putstr(text)
  direct.putstr("\n\n\n")
end

# "\r" moves the cursor to the start of the row: every turn rewrites the bar.
def show_progress(direct, width)
  0.upto(width) do |done|
    direct.putstr("\r")
    direct.putstr("█" * done, channels: GREEN)
    direct.putstr("░" * (width - done), channels: GRAY)
    direct.putstr(format(" %3d%%", 100 * done / width))
    direct.flush # without flush the text stays in the buffer
    sleep 0.03
  end
  direct.putstr("\n\n")
end

Notcurses::Direct.open do |direct|
  _, cols = direct.dims
  width = (cols - 6).clamp(1, 40)

  direct.print_aligned("Notcurses Direct mode", align: :center, channels: PINK)
  direct.putstr("\n")
  direct.putstr("Terminale: #{direct.detected_terminal || "sconosciuto"}\n\n", channels: GRAY)

  show_styles(direct)
  direct.hline("━", width, channels: PINK, to: BLUE)
  direct.putstr("\n\n")
  show_box(direct, "testo in un box")
  show_progress(direct, width)

  if (path = ARGV.first)
    begin
      direct.render_image(path)
    rescue Notcurses::DirectError => e
      direct.putstr("Immagine non disegnata: #{e.message}\n")
    end
  end

  direct.putstr("Premi un tasto (attesa massima 10 s) ")
  direct.flush
  # some terminals also report the release of the Enter that started the script
  input = direct.get(timeout: 10)
  input = direct.get(timeout: 10) while input&.release?
  direct.putstr(input ? "\nTasto: #{input.inspect}\n" : "\nNessun tasto\n")
  direct.flush
end
