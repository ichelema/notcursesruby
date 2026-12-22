# Generated from notcurses 3.0.18
# Source: notcurses/src/poc/tree.c
# frozen_string_literal: true

# Manual test of Notcurses::Tree on a real terminal:
#
#   ruby -Ilib examples/tree/app.rb [directory]
#
# Shows the files of a directory (default: lib/ of the project). The arrows,
# Home and End move the focus; Enter quits and prints the path, q or Esc quit.

require "notcurses"

MAX_DEPTH = 6 # the indentation of the deepest item must fit in the plane

FOCUS = Notcurses::Channels.rgb(0xff, 0xf7, 0xdb, 0xf2, 0x5d, 0x94)
FOLDER = Notcurses::Channels.new.with_fg_rgb(0x5f, 0xaf, 0xff)

# The items of Tree: a file is a leaf, a directory is {path => children}.
def entries(dir, depth = 1)
  Dir.children(dir).sort.map do |name|
    path = File.join(dir, name)
    next path if depth == MAX_DEPTH || File.symlink?(path) || !File.directory?(path)

    {path => entries(path, depth + 1)}
  end
rescue SystemCallError
  [] # unreadable directory
end

def label(path, cols)
  text = File.basename(path).scrub("?").gsub(/[[:cntrl:]]/, "?")
  text += "/" if File.directory?(path)
  text = text.chop while Notcurses.strwidth(text) > cols
  text
end

root = ARGV.fetch(0) { File.expand_path("../../lib", __dir__) }
abort "Not a directory: #{root}" unless File.directory?(root)

choice = Notcurses::Context.open(suppress_banners: true) do |context|
  stdplane = context.stdplane
  rows, cols = context.dims
  stdplane.putstr("Arrows: move   Enter: choose   q: quit"[0, cols], y: rows - 1, x: 0)
  plane = stdplane.create_child(rows: [rows - 2, 1].max, cols: cols, y: 0, x: 0)

  # The block draws an item and returns the rows it used; distance is the
  # distance from the focused item.
  tree = Notcurses::Tree.new(plane, items: [{root => entries(root)}], indent: 2) do |item, path, distance|
    next 0 unless item # the item left the screen

    channels = if distance.zero?
      FOCUS
    else
      File.directory?(path) ? FOLDER : 0
    end
    item.set_base(egc: " ", channels: channels)
    item.channels = channels
    item.putstr(label(path, item.dim_x), y: 0, x: 0)
    1
  end

  loop do
    tree.redraw
    context.render
    input = context.get
    next if input.release?

    case input.id
    when Notcurses::Key::ENTER then break tree.focused
    when Notcurses::Key::ESC, Notcurses::Key::EOF, "q".ord then break nil
    else tree.offer_input(input)
    end
  end
end
puts choice if choice
