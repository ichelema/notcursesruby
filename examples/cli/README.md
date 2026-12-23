# CLI mode

[![CLI mode](cli.gif)](app.rb)

A menu and steps that update in place, on the normal screen. At the end the output stays in the scrollback of the terminal.

## What it shows

- `Context.open(cli_mode: true)`
- a `Selector` below the shell prompt
- a spinner that rewrites its own row

## Keys

| Key | Action |
| --- | --- |
| ↑, ↓ | move the selection |
| Enter | choose |
| q, Esc | quit |

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/cli/app.rb
```

To record the GIF again:

```sh
vhs examples/cli/cli.tape
```
