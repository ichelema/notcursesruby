# System monitor

[![System monitor](monitor.gif)](app.rb)

A small `htop` for Linux: charts of the CPU, the memory, and the network, and a list of processes to sort and stop.

## What it shows

- charts in pixels, in a component of `Notcurses::UI`
- `ListView` and `Dialog`
- `app.every`: a timer

## Keys

| Key | Action |
| --- | --- |
| ↑, ↓ | choose a process |
| c, m | sort by CPU, by memory |
| Enter | stop the process |
| q, Esc | quit |

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/monitor/app.rb
```
