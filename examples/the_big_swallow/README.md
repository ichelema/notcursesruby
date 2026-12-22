# The Big Swallow

A show in five acts, with a film that is 125 years old. It lasts less than 100 seconds: watch it to the end before you read the code.

## What it shows

- `Visual#stream` on exact frames of a film, in pixels or in half-block cells
- `Plane#fadein` and `Plane#fadeout`
- an image drawn in cells with `Visual#blit`
- text that appears one character at a time, with a blinking cursor

## Keys

| Key | Action |
| --- | --- |
| q | leave the show |

## Usage

From the root of the repository, in a terminal of at least 24 rows and 80 columns:

```sh
ruby -Ilib examples/the_big_swallow/app.rb
```

The film is *The Big Swallow* (1901) by James Williamson, which is in the [public domain](https://commons.wikimedia.org/wiki/File:The_Big_Swallow_(1901).ogv). There is no sound. For a player with pause and speed see [video](../video).
