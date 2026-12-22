# Selection

[![Selection](selector.gif)](app.rb)

A list where you choose one item.

## What it shows

- `Notcurses::Selector`
- a list longer than its window
- `Selector#add_item` while the list is open

## Keys

| Key | Action |
| --- | --- |
| ↑, ↓, PgUp, PgDn | move the selection |
| a | add an item |
| Enter | choose |
| q, Esc | quit |

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/selector/app.rb
```

To record the GIF again:

```sh
vhs examples/selector/selector.tape
```
