# Video player

[![Video player](video.gif)](app.rb)

A video player with pause and speed. notcurses decodes the file with the FFmpeg libraries, so it plays every format that FFmpeg reads (MP4, MKV, WebM, MOV, AVI, animated GIF, and more), also from a URL. The `ffmpeg` program is not needed.

The first row is the one of `ncplayer`, the player of notcurses: the number of the frame, the blitter, and the time.

## What it shows

- `Visual#stream` with a block that decides when to show each frame
- the `:pixel`, `:sextant` and `:half` blitters on the same video
- keys and terminal resizes handled during the video

## Keys

| Key | Action |
| --- | --- |
| Space | pause; at the end, play again |
| +, - | change the speed, from 0.25x to 4x |
| ↑, ↓ | change the size of the image in pixels, from 320x240 to 1440x1080 |
| b | change the blitter: pixels, sextants, half-block cells |
| q, Esc | quit |

## Usage

From the root of the repository:

```sh
ruby -Ilib examples/video/app.rb [file or URL]
```

Without a file it plays [`inside_the_terminal.webm`](inside_the_terminal.webm), 30 seconds in 3D: a notcurses screen comes off the plane, and each of its cells becomes a block with its character and its color, then a tile of a ruby. The first frame is also the last. The example [inside_the_terminal](../inside_the_terminal) draws the same show live, and makes this file.

There is no sound: notcurses reads only the images. For a video with fewer colors and fewer frames, try the film of 1901 of [the_big_swallow](../the_big_swallow):

```sh
ruby -Ilib examples/video/app.rb examples/the_big_swallow/the_big_swallow.webm
```

A video in pixels is a lot of data. notcurses compresses it only in Kitty itself, not in Ghostty nor inside Zellij:

| Video | Image | Kitty | Kitty with Zellij |
| --- | --- | --- | --- |
| Inside the terminal, 24 frames per second | 640x480 | 11 MB per second | 39 MB per second |
| Inside the terminal, 24 frames per second | 960x720 | 21 MB per second | 88 MB per second |
| The Big Swallow, 16 frames per second | 640x480 | 3 MB per second | 26 MB per second |
| The Big Swallow, 16 frames per second | 960x720 | 4 MB per second | 59 MB per second |

Over SSH too much data fills the connection and stops the whole session: leave Zellij, or press ↓ or b. When the terminal is slow, the player skips frames.

To record the GIF again:

```sh
examples/record_kitty.sh video 6 24
```
