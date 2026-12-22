# Gradients

[![Gradients](gradient.gif)](app.rb)

The same RGBA image drawn twice: in pixels on the left, in half-block cells on the right. It needs a terminal with pixel graphics, for example Kitty or Ghostty.

## What it shows

- `Visual.blit_rgba` with the `:pixel` and `:half` blitters
- an image computed in Ruby

## Keys

| Key | Action |
| --- | --- |
| arrows, Space | change the gradient |
| q, Esc | quit |

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/gradient/app.rb
```

To record the GIF again:

```sh
examples/record_kitty.sh gradient
```
