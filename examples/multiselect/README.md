# Multiple selection

[![Multiple selection](multiselect.gif)](app.rb)

A list where you can check more than one item.

## What it shows

- `Notcurses::MultiSelector`
- items already checked at the start

## Keys

| Key | Action |
| --- | --- |
| ↑, ↓, PgUp, PgDn | move the current item |
| Space | check or uncheck |
| Enter | confirm |
| q, Esc | quit |

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/multiselect/app.rb
```

To record the GIF again:

```sh
vhs examples/multiselect/multiselect.tape
```
