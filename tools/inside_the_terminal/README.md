# Inside the terminal

The programs that make [`examples/video/inside_the_terminal.webm`](../../examples/video/inside_the_terminal.webm). They are not in the gem.

1. `screen.rb` draws a screen of 80x30 cells with notcurses, in the 360 states of a loop, and reads every cell with `Plane#at`: character, styles, and colors.
2. `render.py` draws one block per cell on the GPU, without a window (EGL). The scene is in `scene.glsl`. It stops if OpenGL renders on the CPU.
3. `encode.sh` makes the VP9 file, in two passes. The default bitrate keeps it under 5 MB.

It needs a GPU with OpenGL 4.3, Python with `moderngl`, `numpy` and `pillow`, `ffmpeg`, and the font FiraCode Nerd Font Mono in `~/.local/share/fonts/FiraCode` (`FONT` in `render.py`).

From the root of the repository, with `out` as a folder outside it:

```sh
ruby -Ilib tools/inside_the_terminal/screen.rb "$out/cells.json" </dev/null
uv run --with moderngl --with numpy --with pillow tools/inside_the_terminal/render.py "$out/cells.json" --video "$out/master.mkv"
tools/inside_the_terminal/encode.sh "$out/master.mkv" examples/video/inside_the_terminal.webm
```

To see some frames without the whole video, use `--still 2.5,9,15 --out "$out"`. `--size 480x360` makes a preview.
