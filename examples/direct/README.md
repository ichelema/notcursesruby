# Direct mode

[![Direct mode](direct.gif)](app.rb)

Styles, a line with a gradient, a box, a progress bar, and an image in the normal line output, without planes.

## What it shows

- `Direct#putstr` with styles and colors
- `Direct#hline` and `Direct#box` with gradients
- `Direct#render_image`

## Keys

| Key | Action |
| --- | --- |
| any key | quit |

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/direct/app.rb [image]
```

To record the GIF again:

```sh
vhs examples/direct/direct.tape
```
