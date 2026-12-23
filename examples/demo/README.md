# UI demo

[![UI demo](demo.gif)](app.rb)

A complete `Notcurses::UI` application: a form, a list, a log, a clock, and a confirmation dialog. A `Fiber` reads a child process and a `Ractor` computes a fractal, while the interface keeps responding.

## What it shows

- `Container`, `Label`, `TextInput`, `Button`, `ListView`, `LogView`, and `Dialog`
- `app.async`: a task that reads the output of a process
- `app.background`: a computation in a `Ractor`
- `app.every`: a timer
- a custom component, with `Notcurses::UI::Component`

## Keys

| Key | Action |
| --- | --- |
| Tab, Shift+Tab | move the focus |
| Enter | press the button, choose the item |
| Ctrl+X | ask to quit |
| Ctrl+C | quit at once |

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/demo/app.rb
```

The mouse works too: click an item or a button.

To record the GIF again:

```sh
vhs examples/demo/demo.tape
```
