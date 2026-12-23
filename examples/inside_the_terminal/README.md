# Inside the terminal

[![Inside the terminal](inside_the_terminal.gif)](app.rb)

A screen of notcurses comes off the plane: each of its cells becomes a block in 3D with its character and its color, and then a tile of a ruby. This is not a video: the GPU draws the show live, and notcurses fills the terminal with each frame. It lasts 30 seconds, then it starts again.

## What it shows

- `Plane#at`, which reads the character, the styles and the colors of every cell
- `Context#create_pile`, for a screen that notcurses draws but does not show
- `Visual.blit_rgba` up to 24 times per second, with the `:pixel`, `:sextant` and `:half` blitters
- OpenGL without a window, called from Ruby with the `ffi` gem

## Keys

| Key | Action |
| --- | --- |
| Space | pause |
| ←, → | move by one second |
| b | change the blitter: pixels, sextants, half-block cells |
| q, Esc | quit |

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/inside_the_terminal/app.rb
```

It needs Linux and a GPU, with `libEGL.so.1`, `libOpenGL.so.0`, `libfreetype.so.6` and the `fc-match` program of fontconfig. The characters come from the font FiraCode, or from the monospace font of the system.

The GPU is the one of the computer where the program runs: over SSH it is the one of the server.

In pixels each frame is a whole image, which notcurses compresses for the terminal. In Kitty, with an RTX 4070:

| Terminal | Blitter | Frames per second |
| --- | --- | --- |
| 1285x667 pixels | pixels | 20 to 24 |
| 2570x1334 pixels | pixels, one for each 2x2 | 10 to 16 |
| 257x58 cells | sextants or half-block cells | 24 |

When it is slow, for example over SSH, make the window smaller or press b.

To make the video of [`examples/video`](../video) again, with the `ffmpeg` program:

```sh
ruby -Ilib examples/inside_the_terminal/app.rb --video examples/video/inside_the_terminal.webm
```

To record the GIF again:

```sh
examples/record_kitty.sh inside_the_terminal 8 32
```

## The files

- `app.rb`: the loop that shows the frames, and the keys.
- `screen.rb`: the screen of 80x30 cells, in the 360 states of a loop.
- `blocks.rb`: the height of each cell, and the textures with the cells and the characters.
- `facets.rb`: the ruby, covered with the cells.
- `story.rb`: the camera and the times of the show.
- `renderer.rb`: the passes on the GPU.
- `scene.rb`: the shaders, in GLSL.
- `gl.rb`: the functions of EGL, OpenGL 3.3 and FreeType.
- `movie.rb`: the WebM file.
