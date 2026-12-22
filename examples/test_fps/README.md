# Frame rate

[![Frame rate](test_fps.gif)](app.rb)

Three scenes: a plasma that changes nearly every cell, many moving planes, and scrolling text. The panel shows the frames per second and where the time of a frame goes.

## What it shows

- `Context#reset_stats`: the times and the data of each frame
- `Visual.blit_rgba` at every frame
- many overlapping planes

## Keys

| Key | Action |
| --- | --- |
| 1, 2, 3 | choose the scene |
| b | switch the plasma between half-block cells and pixels |
| l | change the limit of frames per second |
| q, Esc | quit and print the averages |

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/test_fps/app.rb
```

The numbers depend on the terminal and on the computer. Run it on a local terminal: without a limit it writes as fast as it can, tens of MB per second, and over SSH it stops the whole session.

To record the GIF again:

```sh
vhs examples/test_fps/test_fps.tape
```
