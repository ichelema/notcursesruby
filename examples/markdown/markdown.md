# Markdown viewer test

This document tests `examples/markdown/app.rb`. The text can be **bold**, *italic*,
***both***, ~~struck~~ or `code`, and it wraps by itself at the width of the window.
A [link](https://github.com/ichelema/notcursesruby) shows its address.

## Images

![notcurses logo](../../notcurses/data/notcurses.png)

A small image ![gem](images/gem.png) stays inside its line of text. A taller image takes
rows of its own:

![gradient](images/gradient.png)

If the file is missing, its description appears: ![missing image](images/none.png)

## Ruby code

```ruby
require "notcurses"

# A colored greeting, without the alternate screen
class Greeter
  COLORS = {pink: 0xf25d94, blue: 0x5fafff}.freeze

  def initialize(name, color: :pink)
    @name = name
    @color = COLORS.fetch(color)
  end

  def call(times = 3)
    channels = Notcurses::Channels.new.with_fg_rgb24(@color)
    Notcurses::Direct.open do |direct|
      times.times { |i| direct.putstr("#{i + 1}. Hello #{@name}!\n", channels: channels) }
    end
  end
end

Greeter.new("world", color: :blue).call if $PROGRAM_NAME == __FILE__
```

The other languages have no colors:

```json
{"name": "notcurses", "version": [3, 0, 18]}
```

## Lists

- an item with a long text, which wraps and stays aligned under the start of the text and not under the bullet
- an item with other items
  - nested
  - nested with `code`
    1. first
    2. second
- [x] done
- [ ] to do

## Quotes and tables

> A quote, with **bold** text and a list:
>
> - one
> - two

| Blitter | Cells | Dots per cell |
| :------ | :---: | ------------: |
| `:half` | yes ![gem](images/gem.png) | 2 |
| `:quad` | yes | 4 |
| `:pixel` | no | depends on the terminal |

---

### End of the document

Wide characters and emoji: 日本語, 👩‍🔬, 🇮🇹.
