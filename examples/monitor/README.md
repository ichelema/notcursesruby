# System monitor

[![System monitor](monitor.gif)](app.rb)

A small `htop` for Linux: charts of the CPU, the memory, and the network, and the list of the processes, which you can sort and stop. In a terminal with pixel graphics, such as Kitty or Ghostty, the charts are smooth curves; elsewhere they are made of block characters. As in `top`, 100% of the CPU of a process is one core.

## What it shows

- a component of `Notcurses::UI` that draws a curve in pixels with `Visual.blit_rgba`, and follows the size of the terminal
- `Notcurses::Plot` inside the same component, for the terminals without pixel graphics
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
| Esc | close the dialog |
| b | switch the charts between pixels and blocks |
| q | quit |

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/monitor/app.rb
```

It needs Linux: the numbers come from `/proc`. The mouse works too: click a process or a button.

If the charts are empty, press `b`. A multiplexer such as Zellij can say that the terminal has pixel graphics when it does not, for example after you attach from another terminal.
