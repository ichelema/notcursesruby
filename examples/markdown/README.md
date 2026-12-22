# Markdown viewer

[![Markdown viewer](markdown.gif)](app.rb)

A viewer in the style of glow, with highlighted Ruby code and inline images. The images are in pixels where the terminal can, in half-block cells elsewhere.

## What it shows

- images that scroll with the text
- styles and colors on one plane
- a layout that follows the size of the terminal

## Keys

| Key | Action |
| --- | --- |
| ↑, ↓, j, k | scroll by row |
| Space, b, PgDn, PgUp | scroll by page |
| Home, End | go to the start or to the end |
| q, Esc | quit |

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/markdown/app.rb [file.md]
```

Without a file it shows [markdown.md](markdown.md).

To record the GIF again:

```sh
examples/record_kitty.sh markdown
```
