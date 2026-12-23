# Tree

[![Tree](tree.gif)](app.rb)

The files of a directory, as a tree.

## What it shows

- `Notcurses::Tree`
- a block that draws each item

## Keys

| Key | Action |
| --- | --- |
| arrows, Home, End | move the focus |
| Enter | quit and print the path |
| q, Esc | quit |

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/tree/app.rb [directory]
```

Without a directory it shows `lib/`.

To record the GIF again:

```sh
vhs examples/tree/tree.tape
```
