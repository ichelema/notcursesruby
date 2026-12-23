# Menu

[![Menu](menu.gif)](app.rb)

A menu bar with sections, shortcuts, a separator, and a disabled item.

## What it shows

- `Notcurses::Menu`
- `Input.synthesize` for the shortcuts
- the mouse on the menu

## Keys

| Key | Action |
| --- | --- |
| Alt+F, Alt+E, Alt+H | open a section |
| ↓ | open the menu |
| arrows | move the selection |
| Enter | choose |
| Esc | close the section |
| q | quit |

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/menu/app.rb [--bottom]
```

`--bottom` puts the menu at the bottom of the screen.

To record the GIF again:

```sh
vhs examples/menu/menu.tape
```
