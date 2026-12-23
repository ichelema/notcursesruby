# System monitor

[![System monitor](monitor.gif)](app.rb)

A small `htop` for Linux: charts of the CPU, the memory, and the network, and the list of the processes, which you can sort and stop. As in `top`, 100% of the CPU of a process is one core.

## What it shows

- `Notcurses::Plot` inside a component of `Notcurses::UI`, which follows the size of the terminal, with a gradient of colors
- `app.every`: a timer that updates the whole screen
- a `ListView` whose rows move while the choice stays on the same process
- a `Dialog` over components that keep changing

## Keys

| Key | Action |
| --- | --- |
| ↑, ↓, PgUp, PgDn, Home, End | choose a process |
| c | sort by CPU |
| m | sort by memory |
| Enter | stop the process: Terminate sends SIGTERM, Kill sends SIGKILL |
| Tab, Shift+Tab | choose a button of the dialog |
| q, Esc | quit; in the dialog, Esc cancels |

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/monitor/app.rb
```

It needs Linux: the numbers come from `/proc`. The mouse works too: click a process or a button.

To record the GIF again:

```sh
vhs examples/monitor/monitor.tape
```
