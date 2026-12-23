# Tabs

[![Tabs](tabbed.gif)](app.rb)

Tabs that you can add, remove, and move.

## What it shows

- `Notcurses::Tabbed`
- a block that draws the content of the selected tab

## Keys

| Key | Action |
| --- | --- |
| ←, → | change tab |
| [, ] | scroll the names |
| , . | move the selected tab |
| a | add a tab |
| r | remove the tab |
| q, Esc | quit |

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/tabbed/app.rb [--bottom]
```

`--bottom` puts the names under the content.

To record the GIF again:

```sh
vhs examples/tabbed/tabbed.tape
```
