# Terminal info

[![Terminal info](info.gif)](app.rb)

What notcurses knows about the terminal, like `notcurses-info`: styles, blitters, colors, pixel graphics, and a table of glyphs to see which ones the font has. A `+` means supported, a `-` not supported.

## What it shows

- `Context#supported_styles` and the `can_…?` methods
- `Plane#stain` for the gradient behind the text

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/info/app.rb [-v]
```

`-v` also prints the log of notcurses. The terminal needs at least 80 columns.

To record the GIF again:

```sh
vhs examples/info/info.tape
```
