# Generated from notcurses 3.0.18
# Source: notcurses/src/info/main.c
# frozen_string_literal: true

# notcurses-info in Ruby: prints what notcurses knows about the terminal.
#
#   ruby -Ilib examples/info/app.rb [-v]
#
# notcurses itself prints the first lines (versions, size, colors) and the final
# statistics. Then come the styles, the blitters, the default colors, the pixel
# graphics and a table of glyphs, to see which ones the font has. A "+" means
# supported, a "-" not supported; -v also prints the log of notcurses.
#
# Unlike the C program, it does not show the escapes of terminfo (af, ab, vpa,
# ...), gpm, the Kitty keyboard and the pixel mouse: they are in private structs
# of notcurses, which the gem does not expose. It does not draw the logo either.

require "notcurses"

COLUMNS = 80 # width of the table

GLYPHS = <<~TABLE.lines(chomp: true).map { |row| row.delete_prefix("|") }.freeze
  | ▘▝▀▖▌▞▛▗▚▐▜▄▙▟█⎧ 🬀🬁🬂🬃🬄🬅🬆🬇🬈🬊🬋🬌🬍🬎🬏🬐🬑🬒🬓▌🬔🬕🬖🬗🬘🬙🬚🬛🬜🬝⎫♠♥🯰🯱🯲🯳🯴🯵🯶🯷🯸🯹⅗⅘⅙⅚⅛⎧▕▏⎫┌╥─╥─╥┐🭩⎛⎞
  |╲╿╱ ◨◧ ◪◩ ◖◗ ⫷⫸ ⎩🬟🬠🬡🬢🬣🬤🬥🬦🬧▐🬨🬩🬪🬫🬬🬭🬮🬯🬰🬱🬲🬳🬴🬵🬶🬷🬸🬹🬺🬻█⎭♦♣¼½¾⅐⅑⅒⅓⅔⅕⅖⅜⅝⅞⅟↉⎪🮇▎⎪├╜╓╫╖╙┤🭫⎜⎟
  |╾╳╼ ◲◱ ◶◵ 🮣🮠 🮤🮥◜◝ ◿◺ 🮞🮟 ◢◣ ┌┐─ ┏┓━ ╭╮─ ╔╗═ 🭽🭾▁♟♜♞⩘▵△▹▷▿▽◃◁⭡⭣⭠⭢⭧⭩⭦⭨⎪🮈▍⎪├─╨╫╨─┤┇⎜⎟
  |╱╽╲ ◳◰ ◷◴ 🮡🮢 🮦🮧◟◞ ◹◸ 🮝🮜 ◥◤ └┘│ ┗┛┃ ╰╯│ ╚╝║ 🭼🭿🭵♝♛♚⩗▴⏶⯅▲▸⏵⯈▶▾⏷⯆▼◂⏴⯇◀⎪▐▌⎪╞═╤╬╤═╡┋⎜⎟
  |⎡⠀⠁⠈⠉⠂⠃⠊⠋⠐⠑⠘⠙⠒⠓⠚⠛⠄⠅⠌⠍⠆⠇⠎⠏⠔⠕⠜⠝⠖⠗⠞⠟⠠⠡⠨⠩⠢⠣⠪⠫⠰⠱⠸⠹⠲⠳⠺⠻⠤⠥⠬⠭⠦⠧⠮⠯⠴⠵⠼⠽⠶⠷⠾⠿⎤⎨🮉▋⎬╞╕╘╬╛╒╡┊⎜⎟
  |⎢⡀⡁⡈⡉⡂⡃⡊⡋⡐⡑⡘⡙⡒⡓⡚⡛⡄⡅⡌⡍⡆⡇⡎⡏⡔⡕⡜⡝⡖⡗⡞⡟⡠⡡⡨⡩⡢⡣⡪⡫⡰⡱⡸⡹⡲⡳⡺⡻⡤⡥⡬⡭⡦⡧⡮⡯⡴⡵⡼⡽⡶⡷⡾⡿⎥⎪🮊▊⎪└┴─╨─┴┘╏⎝⎠
  |⎢⢀⢁⢈⢉⢂⢃⢊⢋⢐⢑⢘⢙⢒⢓⢚⢛⢄⢅⢌⢍⢆⢇⢎⢏⢔⢕⢜⢝⢖⢗⢞⢟⢠⢡⢨⢩⢢⢣⢪⢫⢰⢱⢸⢹⢲⢳⢺⢻⢤⢥⢬⢭⢦⢧⢮⢯⢴⢵⢼⢽⢶⢷⢾⢿⎥⎪🮋▉⎪╭──╮⟬⟭╔╗≶≷
  |⎣⣀⣁⣈⣉⣂⣃⣊⣋⣐⣑⣘⣙⣒⣓⣚⣛⣄⣅⣌⣍⣆⣇⣎⣏⣔⣕⣜⣝⣖⣗⣞⣟⣠⣡⣨⣩⣢⣣⣪⣫⣰⣱⣸⣹⣲⣳⣺⣻⣤⣥⣬⣭⣦⣧⣮⣯⣴⣵⣼⣽⣶⣷⣾⣿⎦⎪██⎪│╭╮│╔═╝║⊆⊇
  | ▔🭶🭷🭸🭹🭺🭻▁ 🭁🭌 🭂🭍 🭃🭎 🭄🭏 🭅🭐 🭆🭑 🭇🬼 🭈🬽 🭉🬾 🭊🬿 🭋🭀 ₀₁₂₃₄₅₆₇₈₉ ⎛ ▁▂▃▄▅▆▇█🭫⎞⎪🭨🭪⎪╰╯││║╔═╝⊴⊵
  | ▏🭰🭱🭲🭳🭴🭵▕ 🭒🭝 🭓🭞 🭔🭟 🭕🭠 🭖🭡 🭧🭜 🭢🭗 🭣🭘 🭤🭙 🭥🭚 🭦🭛 ⁰¹²³⁴⁵⁶⁷⁸⁹ ⎝ ▔🮂🮃▀🮄🮅🮆█🭩⎠⎩🭪🭨⎭⧒⧑╰╯╚╝❨❩⟃⟄
TABLE

EMOJI = "👾🏴🤘🚬🌍🌎🌏🥆💣🗡🔫⚗️⚛️☢️☣️🌿🎱🏧💉💊🕴📡🤻🦑🇦🇶👩‍🔬🪤🚱✊🏿🔬🧬🏴‍☠️🤽🏼‍♀️"

BITMAPS = {
  none: "no bitmap graphics detected",
  sixel: "sixel graphics supported",
  linuxfb: "framebuffer graphics supported",
  iterm2: "iTerm2 graphics supported",
  kitty_static: "rgba pixel graphics support",
  kitty_animated: "1st gen rgba pixel animation support",
  kitty_selfref: "2nd gen rgba pixel animation support"
}.freeze

# Writes "name+ " or, in italics, "name- ".
def show(plane, name, supported, style: [])
  plane.styles = supported ? style : :italic
  plane.putstr(name)
  plane.styles = :bold
  plane.putstr(supported ? "+" : "-")
  plane.styles = []
  plane.putstr(" ")
end

# Pads the row to the width of the table. On a terminal of exactly 80 columns
# the next write wraps by itself.
def finish_row(plane)
  plane.putstr(" " * [COLUMNS - plane.cursor_x, 0].max)
  plane.putstr("\n") if plane.dim_x > COLUMNS
end

# One grapheme at a time: a space replaces what notcurses cannot write.
def put_glyphs(plane, row)
  row.each_grapheme_cluster do |glyph|
    plane.putstr(glyph)
  rescue ArgumentError, Notcurses::PlaneError
    plane.putstr(" ")
  end
  finish_row(plane)
end

def show_styles(context, plane)
  supported = context.supported_styles
  {bold: "bold", italic: "ital", struck: "struck", undercurl: "ucurl", underline: "uline"}.each do |style, name|
    show(plane, name, supported.include?(style), style: style)
  end
  show(plane, "ccc", context.can_change_color?)
  show(plane, "rgb", context.can_truecolor?)
  show(plane, "fade", context.can_fade?)
  finish_row(plane)
end

def show_blitters(context, plane)
  show(plane, "utf8", context.can_utf8?)
  show(plane, "2x1", context.can_halfblock?)
  show(plane, "2x2", context.can_quadrant?)
  show(plane, "3x2", context.can_sextant?)
  show(plane, "4x2", context.can_octant?)
  show(plane, context.can_utf8? ? "⠃⠗⠇" : "braille", context.can_braille?)
  show(plane, "pixel", context.can_pixel?)
  show(plane, "img", context.can_open_images?)
  show(plane, "vid", context.can_open_videos?)
  finish_row(plane)
end

def show_colors(context, plane)
  {"fg" => context.default_foreground, "bg" => context.default_background}.each do |name, rgb|
    plane.putstr(rgb ? format("default %s 0x%06x ", name, rgb) : "no known default #{name} ")
  end
  finish_row(plane)
  plane.putstr(BITMAPS.fetch(context.pixel_support))
  finish_row(plane)
end

# The table of glyphs, on a gradient of four colors of the terminal palette.
def show_glyphs(context, plane, top)
  GLYPHS.each { |row| put_glyphs(plane, row) }
  # with exactly 80 columns the cursor is still at the end of the last row
  bottom = plane.cursor_y + (plane.cursor_x.zero? ? 0 : 1)
  put_glyphs(plane, EMOJI)
  # a long output scrolls the plane: count the rows from the bottom
  rows = [GLYPHS.size + top, bottom].min
  corners = context.palette.then do |palette|
    [6, 4, 7, 5].map { |i| Notcurses::Channels.rgb(0xff, 0xff, 0xff, *palette.rgb(i)) }
  ensure
    palette.close
  end
  plane.stain(*corners, y: bottom - rows, x: 0, rows: rows, cols: COLUMNS)
end

abort "usage: #{$PROGRAM_NAME} [-v]" unless [[], ["-v"]].include?(ARGV)

# Make room first: when the output scrolls the screen, notcurses can leave a
# wrong row on it.
ROOM = 22
print "\n" * ROOM, "\e[#{ROOM}A"
$stdout.flush

too_narrow = Notcurses::Context.open(no_alternate_screen: true, preserve_cursor: true, no_clear_bitmaps: true,
  drain_input: true, loglevel: ARGV.empty? ? :panic : :trace) do |context|
  plane = context.stdplane
  next true if plane.dim_x < COLUMNS

  # high contrast: notcurses chooses black or white, whichever reads better on the background
  plane.channels = Notcurses::Channels.new.with_fg_rgb(0xff, 0xff, 0xff).with_fg_alpha(:highcontrast)
  plane.scrolling = true
  show_styles(context, plane)
  show_blitters(context, plane)
  show_colors(context, plane)
  show_glyphs(context, plane, 4) if context.can_utf8?
  context.render
  false
end
abort "This program requires at least #{COLUMNS} columns." if too_narrow
