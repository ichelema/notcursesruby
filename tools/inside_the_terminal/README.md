# Inside the terminal

The program that makes [`examples/video/inside_the_terminal.webm`](../../examples/video/inside_the_terminal.webm), in Ruby with the `ffi` gem. It is not in the gem.

- `render.rb` is the program: the story, the camera, the passes on the GPU, and the frames for `ffmpeg`.
- `screen.rb` draws a screen of 80x30 cells with notcurses, in the 360 states of a loop, and reads every cell with `Plane#at`: character, styles, and colors.
- `blocks.rb` gives a height to each cell, and sends the cells and the characters to the GPU as textures.
- `facets.rb` covers the gem with the cells.
- `gl.rb` has the functions of EGL, OpenGL 3.3 and FreeType.
- `scene.glsl` has the shaders.

It needs a GPU, `ffmpeg`, `libEGL.so.1`, `libOpenGL.so.0`, `libfreetype.so.6`, and the font FiraCode Nerd Font Mono in `~/.local/share/fonts/FiraCode` (`FONT` in `blocks.rb`). It opens no window, and it stops if OpenGL renders on the CPU.

From the root of the repository:

```sh
ruby -Ilib tools/inside_the_terminal/render.rb --video examples/video/inside_the_terminal.webm </dev/null
```

To see some frames without the whole video, use `--still 2.5,9,15 --out FOLDER`. `--size 480x360` makes a preview. To see the screen in this terminal:

```sh
ruby -Ilib tools/inside_the_terminal/screen.rb
```
