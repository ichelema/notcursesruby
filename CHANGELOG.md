# Changelog

All notable changes to notcursesruby. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Support for Ruby 4.1 (ICH-878). The gem could already be installed there, but it was not tested: now the CI runs the
  whole suite on Ruby 4.1.0 too.

### Fixed

- On Ruby 4.1 a job of `EventLoop#background` that leaves a thread alive no longer delays the jobs of all the loops
  (ICH-878). There `Ractor#value` also waits for the threads of the Ractor: with a thread whose `ensure` takes 3 s, the
  other jobs arrived after 3.0 s, now after 0.05 s. At its end the job stops the threads it has left, for example the
  one of `Timeout.timeout`. If one is still alive after 0.1 s the result arrives as a copy: 200,000 Strings 142 to 204 ms
  after the end of the job, instead of 7 to 10 ms without such a thread, and the copy stops the thread of the loop for 13
  to 60 ms, instead of at most 21 ms. A result or an exception that cannot be copied, for example with a Proc inside,
  then reaches `on_error:` as a `Notcurses::Error`. Ruby 3.1-4.0 do not wait for the threads, and nothing changes there.
- A thread of a job of `EventLoop#background` that kills the one of the job right after the computation no longer stops
  the delivery of all the jobs of the process, on every Ruby version (ICH-878). The delivery thread ended with an
  `ArgumentError`; now such a job gives a `Notcurses::Error`. A job whose start takes more than 1 s, for example because
  of a long `trap` handler, is now delivered within 10 ms after the start instead of 0.2 ms.
- `Context.new` no longer stays stopped until Enter is pressed when keys arrive while the init fails late, for example
  because the terminal loses its size during the init (ICH-886). There notcurses discards the keys typed up to then, and
  the thread of the wrapper that was about to read them waited for other input: with a key every 200 µs, a program with
  20 such errors hung 3 times out of 6, now never out of 20. `InitError` now comes at once. The keys that arrive during
  the error are still lost.
- After an `InitError` that comes when notcurses already waits for the terminal, for example because the terminal loses
  its size during the init, the next `Context.new` no longer waits forever (ICH-874). notcurses leaves its input thread
  in the process, and on a busy machine that thread could read the answers of the terminal to the next init: with 6
  copies on one core, a program with two such errors hung 11 times out of 48, now never. The thread no longer takes the
  keys typed afterwards either, and stdin keeps the `O_NONBLOCK` flag that it had before the init. The thread and its
  file descriptors still stay until the end of the process. With `reassemble_replies: false`, on macOS, or when stdin
  is not a terminal, nothing changes. When only the output is not a terminal, stdin gets its flag back but the thread
  still reads it: see `Context#initialize`.
- `Plane#putstr`, `#printf` and `#puttext` on the scrolling stdplane no longer write past the end of the row when the
  terminal becomes narrower in the middle of the text and cuts wide characters on the edge (ICH-875). Before, the first
  cell of the row below was lost, and on the last row the process could end with "free(): invalid pointer". On a terminal
  that shrinks to 1 column before or during the text a character 2 columns wide raises `PlaneError`, also with `#putegc`
  and `#putc`; the text before it can be already written. On the primary screen with `no_winch_sighandler: false` a resize
  in the middle of a scroll no longer corrupts the memory or ends the process with a SIGSEGV.
- A text written on the scrolling stdplane after a resize of the terminal no longer covers the last character of the row
  above (ICH-875). It happened when the row was full, or longer than the new width: after `Context#render`,
  `Context#refresh`, `Plane#render_pile`, a fade or a frame of `Visual#stream` without a block, and with a text that wraps.
  Now the cursor stays past the end of the row and the text goes to the next one. There `Plane#hline`, `#vline`, `#box` and
  the other methods that start from the cursor raise `PlaneError` without `y:` and `x:`, as they already did after a full
  row; before, they started from the last column. A resize callback sees the cursor past the end of the row too. Only with
  notcurses 3.0.18.
- `Plane#hline` that wraps on the scrolling stdplane no longer writes past the end of the row when the terminal becomes
  narrower during the line, or during the scroll before it, and cuts wide characters on the edge (ICH-875). Before, the
  process could end with "free(): invalid pointer". The line is now drawn with a call for each wrap, and each one checks the
  margins of the context: `TerminalTooSmallError` can come with the line partly drawn. A gradient (`from:` and `to:`) that
  wraps there costs about 2 µs more per cell: on a 50x200 terminal that reads at once, from 0.36 to 1.2 ms with 400 cells
  and from 11 to 34 ms with 10,000. Without a gradient the time is the same.
- With `margins:` the screen shows the rows of the stdplane after a scroll (ICH-823). Before, with a top and bottom margin
  of at least 2 rows together the terminal did not scroll, and `Context#render` left the old rows on the screen until
  `Context#refresh`; with 1 row of margin the rows entered the margin. Now, with a top or bottom margin, the terminal does
  not scroll and the render writes the cells that change. With `cli_mode: true` and such a margin the rows that scroll
  out do not enter the scrollback.
- After a scroll of the stdplane the screen no longer has an empty row above the last one, with the text above it one row
  too high (ICH-603). It happened with `Plane#putstr`, `#printf`, `#puttext`, `#putegc`, `#putc`, `#hline`, `#scrollup` and
  `#scrollup_child`, until `Context#refresh`; a fixed child could disappear, and its bitmap moved up. On the alternate
  screen the terminal no longer scrolls: the render writes the cells that change. On the primary screen (`cli_mode: true`,
  `no_alternate_screen: true`, `Context#leave_alternate_screen`) the terminal scrolls one row at a time, and the rows enter
  the scrollback once and in order. The limits are in `Plane#scrolling=`. Each scrolled row costs more: on a 50x200
  terminal that reads at once, from 0.38 to 0.42 ms with short rows and from 0.54 to 0.71 ms with full rows (from 230
  bytes to 10 KB) on the alternate screen, from 0.38 to 0.85 ms and from 0.52 to 1.04 ms on the primary one, with 6 bytes
  more. On the primary screen `#scrollup` and `#scrollup_child` of n rows cost n scrolls, and send n times a sixel bitmap
  that moves with the text: with a 320x320 image `scrollup(lines: 10)` goes from 5.6 to 62 ms and from 0.58 to 5.8 MB.
- `Plane#resize`, `#resize_region`, `#resize_maximize`, `#resize_marginalized` and `#autogrow=`, on a plane that has
  scrolled, no longer raise a false `PlaneError` ("ncplane_resize failed (-1)") when the resize callback of a child puts
  the plane back to its previous size and raises (ICH-793). The method did not do its work, and the exception of the
  callback came out of the next call, for example `Context#render`; now the method completes the resize and raises that
  exception. The resize is also complete if the callback widens the plane again by one column and raises: before, the
  plane kept the extra column.
- `Plane#resize_region`, when it works in two steps (with `keep_x` > 0, see its documentation), reaches the requested
  size and position even if the resize callback of a child changes the size of the plane in the first step (ICH-793).
  Before, with the plane back to its previous size the method could return without an error, with that size and with the
  plane too high by the extra rows; with a smaller size it raised `PlaneError`. The rows that the callback cuts stay
  empty.
- `Plane#resize_region` in two steps keeps a scroll done by the resize callback of a child in the first step (ICH-793).
  Before, a scroll of one row lost the text written by the callback, and a scroll of more rows left them out of order.
- `Plane#resize`, `#resize_region`, `#resize_maximize`, `#resize_marginalized` and `#autogrow=`, on a plane that has
  scrolled, keep the rows in the visible order also when the resize callback of a child, set directly with
  `Notcurses::FFI.ncplane_set_resizecb`, resizes the plane (ICH-841). Before, the rows were out of order, without an
  error: `cccccc dddddd eeeeee bbbbbb` instead of `bbbbbb cccccc dddddd eeeeee`. Such a callback now also sees the rows
  in the visible order, and a scroll that it does loses no rows. If it puts the plane back to its previous size and
  returns -1, the method completes the resize before it raises `PlaneError`, and `#resize_region` no longer leaves the
  plane too high. Nothing changes for the callbacks set with `resize:` or `Plane#set_resize_callback`.
- `Plane#resize_region` that keeps nothing, `#rotate_cw` and `#rotate_ccw` no longer leave a base cell with an EGC of
  more than 4 bytes on freed memory when a resize callback set directly with `Notcurses::FFI.ncplane_set_resizecb` puts
  the plane back to its previous size (ICH-793). Before, `Plane#base` could end the process with a SIGSEGV. During a
  rotation such a callback still must not give the plane another size: the C code can write past the framebuffer.
- `Plane#putstr` and `#puttext` write the text that follows a Prepend character, such as U+0600 (the Arabic number sign),
  in cells of its own (ICH-795). Before, notcurses joined all of it in one cell: `putstr("\u0600hello world")` returned 1,
  now it returns 11. The Prepend and the character after it stay in one cell, 1 column wide; Ghostty draws the Prepend in
  a column of its own, and there the text after it shifts (see `Plane#putstr`). A zero-width character in the text after
  a Prepend, which the single cell hid, now raises `ArgumentError`, as in any other text. On Ruby 3.1-3.4 this also
  happens after a leading Hangul jamo with a combining mark that Ruby does not know, for example `"\u1100\u0897"`.
- `Notcurses.strwidth` counts all the columns of a text with a Prepend character or with decomposed Hangul syllables
  (ICH-795): "가나다" in the NFD form of the file names of macOS is 6 columns wide, not 2. `Plane#puttext` wraps such a text
  instead of raising `PlaneError`, and `Direct#print_aligned` and the components of `Notcurses::UI` align it in the right
  column. A decomposed syllable with a final consonant is still rejected by the write methods of `Plane`: compose the
  text first with `String#unicode_normalize(:nfc)`.
- `Direct#putegc` writes only the first character also when it starts with a Prepend character or is a decomposed Hangul
  syllable (ICH-795). Before, it wrote the text that follows too.
- `Plane#putc` and `Plane#set_base` reject a character 0 columns wide, such as U+3164 (the Hangul filler), U+200B or a
  combining mark on its own, with `ArgumentError`, like the other write methods of `Plane` (ICH-796). Before, `putc`
  moved the cursor by one column but the terminal did not advance, and the text after the cell shifted on the screen;
  with `set_base` the whole row could shift, also after `Context#refresh`, and with a normal base again it was right
  only after another refresh. The empty cell `""` is still valid. A zero-width `Cell` read with `Plane#at` or
  `Plane#base` cannot be written back either.
- `Plane#putstr`, `#printf`, `#puttext`, `#putegc`, `#set_base` and `#gradient` write a character of 8 MiB or more (a base
  with millions of combining marks) also on a plane that already has other long characters, if there is room for it
  (ICH-806). Before, with a character of 6 MB in the plane, one of 9 MB raised `PlaneError` ("the egcpool of the plane
  (16 MiB) has no room"), and so it did after the first one had been overwritten; in the opposite order both fitted. The
  pool of the plane then stays at 16 MiB until `Plane#erase`. The growth takes about 45 ms, once, also if the write then
  finds no room; a `putstr` of 9 MB on an empty plane takes about 310 ms, as before.
- A character of 8 MiB or more appears on the screen also below other long characters (ICH-806). Before, with a
  character of 6 MB in a row above, `Context#render` left its cell empty, without an error. The first write of such a
  character in a context takes about 60 ms more, and the context then keeps 16 MiB for its frames until it closes. From
  then on `Context#render`, `Plane#render_pile` and `Visual#stream` without a block look for the characters that found
  no room, because the earlier frames have left it in pieces, and draw such a frame a second time: about 1.6 ms more for
  each frame of 60x200 cells, and 10 to 25 ms more for a frame drawn twice, both with the output on `/dev/null`. A
  terminal also reads the long characters of such a frame again: up to 160 ms more on a pty, with characters of 6 and 9
  MB. If the long characters on the screen take more than 16 MiB together, the cells of some of them still stay empty,
  without an error.
- The `PlaneError` of a write with a `Cell` (`Plane#putc`, `#hline`, `#vline`, `#polyfill` and the boxes), of `#set_base`
  and of `#gradient`, when the egcpool has no room, says "no room for every copy of" the character (ICH-806): a write
  with a `Cell` keeps at least two copies, so a character of 8 MiB or more never fits, even on an empty plane.
- `Context.new` on a terminal that is not larger than the margins raises `InitError` before notcurses starts, with the
  size of the terminal and the size that it needs (ICH-821). Before, the error came from notcurses, which left its input
  thread and the file descriptors of the thread in the process: with `reassemble_replies: false`, or on macOS, the next
  `Context.new` could wait forever. Now nothing stays behind, and `Context.new` can be called again when the terminal is
  larger. The same holds, also without margins, for a terminal with 0 rows or 0 columns, which first has half a second
  to get its size. Margins whose sum is close to 2**32 are refused too: the init succeeded, and then every render raised
  `TerminalTooSmallError`. Without a terminal, or if during the init the terminal stops being larger than the margins or
  loses its size, the error still comes from notcurses: the documentation of `Context#initialize` says what stays.

## [0.3.0] - 2026-12-24

### Added

- `examples/video/app.rb`, a video player with `Visual#stream`: pause, speed, size of the image, and pixels, sextants
  or half-block cells. It plays the files that FFmpeg reads, without sound.
- `examples/the_big_swallow/app.rb`, a show in five acts with a film of 1901. It runs from a checkout: the gem does not
  contain the film.
- `examples/inside_the_terminal/app.rb`, a show in 3D that the GPU draws live: the cells of a notcurses screen become
  blocks, then the tiles of a ruby. It needs Linux with a GPU.
- `examples/monitor/app.rb`, a system monitor with `Notcurses::UI`: charts of the CPU, the memory and the network, in
  pixels or with a `Plot`, and the list of the processes, to sort and stop. It needs Linux.
- The API documentation of the last release is at <https://ichelema.github.io/notcursesruby/>, with a link from the page
  of the gem on RubyGems.
- `Context.new` and `Direct.new` have the option `reassemble_replies:`, on by default (ICH-820). See `Fixed`. With
  `false` notcurses reads the terminal by itself during the init, as before.

### Changed

- The API documentation and the error messages are in English, like the comments in the code; they were in Italian.
  The exception classes do not change: only code that compares the text of a message needs an update. The `inspect` of
  a closed object (`(closed)`), of a `UI::Timer` (`every 0.5s`, `once`, `(stopped)`) and of a `Visual::Geometry`
  (`cells`) changes in the same way. The entries of the older versions, below, quote the messages as they were.
- Each example has its own folder: `examples/demo.rb` is now `examples/demo/app.rb`, and so on for the others. The
  texts on the screen are in English, and the shortcuts of the `menu` example follow the new names (Alt+e for "Edit",
  Alt+h for "Help"). In the repository each folder also has a README and a recording; the gem contains only the
  `app.rb` files.
- `Cell#dup` and `Cell#clone` return a frozen copy, like the original (ICH-794). A `Cell` is documented as an
  immutable value, but a copy could be changed with `instance_variable_set`, or get singleton methods, and the
  writes trusted its data. Use `Cell#with` to get a cell with other values.
- `UI::Button` has the look of the Lip Gloss (Bubble Tea) buttons: the label on one colored row in the middle of the
  plane, with 3 spaces on each side (fewer on a narrow plane), instead of a border or `[ label ]`. The default colors
  are the new `Button::CHANNELS` (cream on gray) and, with the focus, `Button::ACTIVE_CHANNELS` (cream on pink, with
  the label underlined) instead of `UI::FOCUSED_CHANNELS`; the rest of the plane shows the background of the
  container. The buttons of a `Dialog` have the same look: the dialog can be wider, and its `channels:` no longer
  color the buttons.
- The repository no longer has the `notcurses` submodule: a plain `git clone` is enough, and the specs read the images
  installed with notcurses (ICH-833). `examples/markdown/markdown.md` now shows the notcurses logo on GitHub too: its
  link pointed into the submodule.

### Fixed

- User objects no longer run code between the read of a C pointer and the C call, nor reach the C call
  unchecked, through the shared argument checks and the cases found in ICH-773 (ICH-780). The checks use
  `NilClass ===`, `String ===`, `Integer ===`, `Cell ===` and `Plane ===` instead of asking the argument
  (`nil?`, `is_a?`): an object whose `nil?` returned true skipped the check, and `Direct#print_aligned` and
  `Direct#move_cursor` passed it to the C; `Plane#putstr`, `#puttext`, `#move_cursor`, `#hline`, `#vline`,
  `#putc`, `#as_rgba` and the `Tree` and `Reel` block results asked it after the pointer read, where it could
  close the plane. `Util.string!`, behind most text arguments, now always returns a copy of class `String` made
  with `String.new`, so `Util.string!` never calls the methods of a `String` subclass or singleton methods; the returned
  text is no longer the argument object, and a subclass becomes a plain `String` (for example in `Cell#egc`).
  The value of a `Channels`, `Channel` or `Pixel` subclass is read with the core reader and checked as an
  integer, instead of calling the subclass `value`. `Plot#add_sample` and `#set_sample` with `type: :double`
  call the value's `to_f` before reading the pointer and checking the plane width, so a `to_f` that closes the
  plot raises `ClosedError` and one that narrows the plane raises the `WidgetError` of the width check, instead
  of a C call on a freed or too narrow plot. `Context#get` and `#getvec` wait with the `Float` checked by the
  timeout validation, instead of the original timeout. Error messages and `Cell` subclasses, and the planes with
  singleton methods, are covered by ICH-789.
- User objects no longer run code between the read of a C pointer and the C call, nor reach the C call
  unchecked, in the places left after ICH-780 (ICH-789). Objects that claim to be a `Plane`, `Context`, `Tab`,
  `Input`, `Channel`, `Channels`, `Array` or `Hash` through `is_a?`, a `nil?` that lies, and `Array` or `Hash`
  subclasses whose `reduce`, `each`, `size` or `to_ary` close a plane are now rejected with `TypeError` or
  copied with the core before the pointer read, in `Plane`, `Visual`, `Direct`, `Context`, the widgets,
  `Palette`, `Stats`, `FdPlane`, `Subprocess`, `Channels`, `Input#==`, `Notcurses.metric` and
  `Notcurses.ucs32_to_utf8`. Several of these crashed with SIGSEGV: for example `Plane#move_above` with a
  plane whose `to_ptr` closes it, `Stats.collect` with a fake context, and two `ProgBar.new` on a plane whose
  `widget_plane?` returns false. The pointer, the closed state and the context of a plane or context passed as
  an argument are read with the wrapper's own methods, so a `to_ptr`, `closed?` or `context` redefined on it
  no longer runs; a `Cell` subclass becomes a plain `Cell` before the
  pointer read in `Plane#putc`, `#polyfill`, `#hline`, `#vline`, `#box` and `#perimeter`: with
  `benchmark/plane_writes.rb` (Ruby 4.0.7, 12,000 cells on a 60x200 plane) `putc` takes 60 ms instead of 48 ms
  with a `Cell`, and the same calls with a `Cell` subclass, which is rebuilt with the checks of `Cell.new`, take
  108 ms; `hline`, `vline`, `putegc` and `putstr` are unchanged. `Visual#rotate`,
  `Visual#stream` and `ProgBar#progress=` call `to_f` before reading the pointer that the C call uses. Error
  messages no longer call `inspect`, `to_s` or `class` of the argument, and `Cell.egc!` shows the bytes that
  were passed (`"\xC3\xA9\t"`) instead of their UTF-8 copy. Other methods redefined on a
  wrapper object (on the object itself, on an argument, on the context or on the owner) are not supported, as
  the documentation of `Resource` now says: for example `def plane.transfer_to(_) = nil` followed by two
  `ProgBar.new` on that plane still crashes.
- Argument errors keep their class in a non-main Ractor, for example in an `EventLoop#background` job
  (ICH-780). Since 0.2.1 the error messages read the class name and the text of a `String` through
  `UnboundMethod` constants, which a non-main Ractor cannot read, so `Notcurses.metric("x")`,
  `Notcurses.blitter_name("x")`, `Notcurses.scale_name("x")`, `Notcurses.align(10, "center", 3)`,
  `Notcurses.ucs32_to_utf8(["a"])` and `Channel#with_alpha("blend")` raised `Ractor::IsolationError` there
  instead of `TypeError` or `ArgumentError`.
- A process that exits with a Fiber suspended inside a callback called by notcurses (a resize callback during
  `Plane#rotate_cw`, or an `Enumerator` left halfway through `Visual#stream`) no longer crashes with SIGSEGV after
  its last line when its terminal is a pty it owns, and exits with its own exit status (ICH-737). The stop of the
  context still waits for the Fiber, so the terminal is left unrestored, as before. The crash came from the input
  thread of notcurses, still running because the stop never happened, waking up after Ruby had unloaded
  `libnotcurses` at exit; the libraries now stay loaded until the process ends.
- An asynchronous exception (`Thread#raise`, an exception from a `trap` handler) that arrives while the wrapper
  reads a cell to keep wide glyphs whole, or while a `Reader` looks for a wide glyph before a Backspace, now reaches
  the caller instead of crashing with SIGSEGV (ICH-745). If it arrived right after the temporary cell was created,
  the cleanup passed a NULL cell to `nccell_release`. The cell reads behind the wide glyph checks of the blits,
  `Plane#erase_region`, `#gradient`, `#gradient2x1`, `#polyfill`, `#qrcode`, `#merge_down`, the writes and the
  resizes could reach it.
- On a plane with a bitmap (a `:pixel` blit on an existing plane without `child:`, which leaves the cells under the
  bitmap), a cell blit such as `:braille` that covers half of a wide glyph now clears the other half, as on the
  other planes, instead of leaving it orphaned (ICH-669). The same holds for `Plane#erase_region`, `#gradient`,
  `#gradient2x1`, `#polyfill` and `#qrcode`, which use the same check, on such a plane. notcurses refuses to read
  the cells of a plane with a bitmap (`ncplane_at_yx_cell` fails and logs "invoked on a sprixel plane"), so the
  wide glyph check found no glyph; it now reads the cells from the framebuffer, and no longer writes that error to
  the notcurses log. A `:braille` blit on a 20x80 plane with a bitmap takes about 2 ms, 3 ms with the plane full of
  wide glyphs (7 ms before, on a fake sixel terminal). With a notcurses version other than 3.0.18 the halves stay
  orphaned on a plane with a bitmap.
- `Plane#resize`, `#resize_region`, `#resize_maximize`, `#resize_marginalized` and the `resize: :maximize` callback
  now free the space that the grapheme clusters longer than 4 bytes of the lost cells take in the plane's 16 MiB
  pool (ICH-639). notcurses 3.0.18 freed the cut columns only in row 0, the dropped rows only when the columns
  did not change (and then by logical row, the wrong rows after a scroll), and never the rows above `keep_y`, so
  after a few resizes a write of a long cluster could fail with "the egcpool of the plane (16 MiB) has no room" (in
  Italian in 0.2.3) on a plane that showed none. The space is free when the resize returns, also when a child's resize
  callback raises, but not yet inside the callbacks. The wrapper reads the plane's cells before the resize when the
  pool holds a long cluster and the resize can lose cells; `#resize_maximize` and the `:maximize` callback, which do not
  know the pile size, read them whenever the pool holds a long cluster. The cost grows with the plane area (Ruby 4.0):
  1.6 ms instead of 0.3 ms for one column less on a 50x200 plane with one long cluster, and, in the worst case
  measured, 330 ms instead of 11 ms on a 1000x1000 plane full of 5-byte clusters (640 ms instead of 3 ms down to
  500x500). Resizes that notcurses does by itself (the standard plane when the terminal shrinks, a `:pixel` blit)
  still leave those clusters in the pool, and with a notcurses version other than 3.0.18 the leak stays.
- `Plane#putstr`, `#printf`, `#puttext`, `#putegc` and `#check_text!` now reject with `ArgumentError`, before
  writing, the Hangul fillers U+3164 and U+FFA0 and, on Ruby 3.1-3.4, the marks of Unicode 14 and later where
  notcurses writes them alone (ICH-683). notcurses 3.0.18 wrote them in a cell of their own that
  `Notcurses.strwidth` does not count, so the text took one cell more than measured, and at the end of a line
  `putstr` wrote part of the text and raised `PlaneError`; `putegc` raised `PlaneError`. The wrapper now picks the
  characters to check with `wcwidth`, as notcurses does, instead of the Unicode categories of Ruby, and lets
  notcurses split the same pieces that the write passes to it (for `puttext`, each line after wrapping), so
  `"a\u08CAb"` is still written in 2 columns on every Ruby version. The pieces follow the grapheme clusters of
  Ruby, so the same text can still differ between Ruby versions: `"a\u0897\u0300"` is written on Ruby 4.0 and
  rejected on Ruby 3.1-3.4. Measured on Ruby 4.0.7: `putstr` of 80 columns costs about the same (0.054 ms
  instead of 0.052 ms for accented Latin text, 0.12 ms instead of 0.08 ms with a combining accent on every
  letter); the worst case is a long line with one such character at the end, which notcurses splits up to that
  character: 0.84 s for 1 MiB of ASCII text and a final U+3164 (master accepted it in 0.015 s). `Menu.new` with
  a section name of 1 MiB is faster: 1.5 s instead of 11.3 s in the worst case measured, because the pieces are
  read from one copy of the text instead of a new copy of the rest of the text for each piece.
- A character of 16 MiB or more no longer ends the process with SIGSEGV: the wrapper rejects it with
  `ArgumentError`, before the C call, and the message names the 16 MiB egcpool (ICH-794). Such a character never
  fits in the egcpool of a plane, and with the pool still empty notcurses 3.0.18 read a NULL pointer. The check
  covers `Plane#putstr`, `#printf`, `#puttext`, `#putegc`, `#check_text!`, `#set_base`, `#gradient`, `Cell.new`
  (which accepted the character), the writes with a `Cell` (`#putc`, `#hline`, `#vline`, `#box`, `#polyfill`),
  `Reader#write` and the texts of `Selector`, `MultiSelector`, `Menu`, `Tabbed` and `Plot`. `Plane` and `Reader`
  look at the pieces that notcurses reads, so a longer text made of shorter characters is still written; after
  U+0600 notcurses reads all the following letters as one character. The widgets count the whole text, at most
  16,777,213 bytes. `CellError` suggests the composed form of a character only when that form fits. Measured on
  Ruby 4.0.7: the writes of 80 columns, and `putc`, `putegc` and `Cell.new` with a short character, cost the same
  within 1.3 us per call, and `putc` of a 5 MB character does not cost more (53 ms, 57 ms before);
  `check_text!` of a non-ASCII text over 16 MiB costs more, because notcurses reads it character by character
  down to the last 16 MiB: in the worst case measured, one `é` and 32 MiB of ASCII letters on one line, 15 s
  instead of 1.3 s (9.9 s instead of 2.1 s for 32 MiB of `é`, 16 s instead of 11 s for `e` with U+0301).
  With the system out of memory the same notcurses bug can still end the process, also with a shorter character.
- During `Plane#rotate_cw` and `#rotate_ccw`, a resize callback can no longer reach the temporary plane of
  notcurses (ICH-734). It was the top of the pile, so `Context#top.resize` in the callback made notcurses read past
  its framebuffer (SIGSEGV), and a reference kept after the rotation read freed memory. `Context#top`, `#bottom`,
  `Plane#pile_top`, `#pile_bottom`, `#above` and `#below` now skip it and return the next plane; so does
  `UI::App#component_at`, which uses them. A plane that the wrapper tracks is still returned, even when its name is
  `copy`. A plane named `copy` that it does not track (created with `Notcurses::FFI` and not passed to `Plane.new`)
  is skipped too, when it is bound to the rotating plane or is itself the rotating root. With the system out of
  memory the name of the temporary plane can be missing or unreadable, and then that plane is not skipped.
- A pile root created with `margins:` follows a terminal resize even when its pile is drawn with
  `Plane#render_pile` before `Context#render` (ICH-759). `Plane#resize_marginalized`, also as the
  `resize: :marginalized` callback, read the area from `Context#dims`, which changes only when the standard pile is
  drawn; notcurses calls the callback once, so the root kept the old size (20x74 instead of 26x94 on a terminal going
  from 24x80 to 30x100). It now reads the area of the last render of any pile from a private field of notcurses
  3.0.18; with another version of the library it still uses `Context#dims`.
- `Context#create_pile(margins:)` and `Visual#create_plane(margins:)` without `parent:` use the area of the last
  render of any pile too (ICH-759). After a terminal resize and the render of another pile, before `Context#render`,
  the new root had the old size, and in a context without margins its resize callback did not correct it. If the
  resize to the new area fails, the root is destroyed and they raise `PlaneError` and `VisualError`. If a signal handler
  closes the context while `create_pile(margins:)` creates the root, it raises `ClosedError`, as `create_plane` already
  did, instead of returning a closed `Plane`. After a terminal resize and the render of another pile, before
  `Context#render`, the blit of `create_plane` sees the new size: for example with `blitter: :pixel`, `scale: :scale`
  and a `pxoffx:` it can now raise the `VisualError` of a bitmap wider than the plane, as it already did after
  `Context#render`.
- `Plane#resize_marginalized`, also as the `resize: :marginalized` callback, moves the plane back to its margins even
  when the resize raises (ICH-760). With an exception in the resize callback of a child the plane had the new size in
  the old position until the next call. The first exception still comes out of the method that caused the resize. The
  move also runs when the resize is rejected, for example during a rotation of the plane: the plane keeps its size and
  the method raises `PlaneError` as before.
- `Plane#resize` and `Plane#resize_region` raise `ArgumentError` for a plane of more than 2^31 - 1 cells
  (`rows * cols`) before the C call, and the plane stays as it was (ICH-792). notcurses computes the area with 32 bits:
  from 2^32 cells, for example `resize(65_536, 65_536)`, it wrote past the buffer and the process ended with
  "buffer overflow detected" or SIGSEGV. The limit also covers the taller plane that `resize_region` goes through when
  it keeps a region in two steps. `Plane#create_child`, `Context#create_pile` and `Visual#create_plane` have the same
  limit: with enough free memory (about 32 GiB) the plane was created, and a write near its end crashed. Above the
  limit, a resize up to 2^32 - 1 cells and a creation without enough memory raised `PlaneError` (`VisualError` for
  `create_plane`): code that rescues it for a size that is too large must now rescue `ArgumentError`. On a closed
  plane `Plane#resize` with such a size raises `ArgumentError` instead of `ClosedError`, as with any other invalid
  size.
- `Tree.new` and `Tree#redraw` raise `ArgumentError` when the drawing block moves an item so far to the left that the
  plane of the item, which reaches the right edge of the tree, would have more than 2^31 - 1 cells (ICH-792). From
  2^32 cells, for example `item.move(item.y, -(2**30))` with 4 rows, the process ended with "buffer overflow
  detected"; below, it was a `WidgetError`. The item stays in that column, as before, and a later `redraw` can fail
  in the same way before it calls the block: `Tree#delete` removes the item.
- With `margins:` in the context, a terminal smaller than the margins no longer aborts the process (ICH-816).
  notcurses subtracts the margins from unsigned sizes: with margins `[1, 2, 3, 4]`, `Context#render`,
  `Context#refresh`, `Plane#render_pile` and the writes that scroll the standard plane ended with "buffer overflow
  detected" on a 3x5 terminal. On a 3x80 one `render` raised a generic `RenderError`, `refresh` returned
  `[4294967295, 74]` and `Plane#scrollup` seemed to work without drawing. These calls, and `Visual#stream` without a
  block, now raise the new `TerminalTooSmallError`, a subclass of `RenderError`, before the C call: the message has
  the size of the terminal and the minimum, and nothing is written or scrolled (`Visual#stream` has already put the
  frame on its plane). The same call works again when the terminal is large enough; call `Context#refresh` first,
  because the terminal can have cut the cells that notcurses believes are still there. A context without margins does
  not read the size of the terminal.
- `UI::App#run` and `UI::EventLoop#run` no longer end when the user makes the terminal smaller than the margins of the
  context (ICH-816): it was an error, or the abort of the process. The loop skips the frame, and the input, the timers
  and the tasks go on; the drawing starts again, with the updates that came in the meantime, when the terminal is large
  enough. `on_resize` runs only if the size is different from the last one drawn. Until then the screen does not
  change, but the keys and the clicks still reach the components. A handler that calls `Context#render` or
  `Context#refresh` itself gets `TerminalTooSmallError`.
- `Plane#puttext` with more than one row no longer loses rows on a scrolling standard plane when the size of the terminal
  changed after the last render (ICH-816). The first scroll resized the plane in the middle of the text: some rows were
  lost or out of order, with empty rows between them, and a row wider than the new terminal raised `PlaneError`. Now
  `puttext` renders once before the first row, and wraps the text to the new width.
- An aligned row that fits no longer renders before the write on a scrolling standard plane: `Plane#puttext` with one
  row, and `Plane#putstr` and `#printf` with `align:` (ICH-622). The wrap was predicted from the column of the cursor,
  not from the column of the text, so `puttext` could also render before each row. If the terminal became narrower after
  the last render, the row is now written with the sizes of that render, like `putstr` with `x:` and like the other
  planes, and the next render cuts it; before, it could raise `PlaneError`. A row wider than the plane still renders
  first, so it is accepted if the terminal became wider.
- A reply of the terminal that arrives in two pieces while `Context.new` or `Direct.new` starts notcurses is no longer
  taken for keys that nobody pressed (ICH-820). The start sends about 270 queries, and the replies are about 7 KB: a
  terminal under load is enough to split one. The program then read an Esc and the characters of the reply, for
  example `]4;182;rgb:d7d7/afaf/d7d7`, also in a `UI::TextInput`; or an assert of notcurses stopped the process
  (`in.c:2229`); or, with the last reply in two pieces, `new` never returned. Now, on Linux with MRI, a thread of the
  wrapper gives notcurses only whole replies until the start ends. The keys typed in the meantime still arrive. With a
  terminal that answers at once, opening takes 2.2 ms instead of 1.7 ms; with one other Ruby thread that computes, 0.8 s
  instead of 0.3 s, and with three 2.4 s instead of 0.9 s.
- `examples/the_big_swallow/app.rb` can be left with Esc too: before, such a reply could close it at the start.
- `Context.new(output:)` with a NULL pointer: the message now says that nil is for stdout; it said /dev/tty.
- The page of the `Notcurses` module in the API documentation shows its description, with the rules for threads and
  Fibers: it showed only the first comment lines of a source file. In the pages of `Context`, `Direct`, `Subprocess`
  and `UI::EventLoop`, `ENV['TERM']`, `argv[0]` and `Thread.current[:x]` are code: they were links that led nowhere.
  On the site the names in parentheses, as in "Resizes the plane (`ncplane_resize`)", are code too: they had a `+` on
  each side.

### Known limitations

- When a plane with a bitmap is moved, also together with its parent, and before the render another operation detaches
  or replaces the bitmap (for example `Plane#resize`, `Plane#erase`, destroying the plane or another `:pixel` blit),
  notcurses does not redraw the cells that the bitmap covered (ICH-760). With sixel the old image can stay on the
  screen. `Context#refresh` followed by `Context#render` removes it: the refresh clears the screen and writes every
  cell again, but it also clears the other bitmaps, which the next render draws again. With the move as the last step
  the render is right: it is the order of `Plane#resize_marginalized`. The wrong order can still happen there when
  something stops its resize before the C call, for example an asynchronous exception (a signal, `Thread#raise`), and
  another call follows before the next render.
- The check of the margins runs right before the C call, and notcurses reads the terminal again by itself a few
  microseconds later (ICH-816). If only one size goes below the margins in that time, `Context#render`,
  `Plane#render_pile` and `Context#refresh` raise the same `TerminalTooSmallError`, and `UI::App` skips the frame, as
  long as the system refuses the 64 GiB or so that notcurses asks for; if it grants them, notcurses starts to fill
  them. If both sizes go below at once, in that instant, the process can still abort. The time is longer in two cases:
  with `no_winch_sighandler: false`, which is not the default, because after a resize notcurses reads the size again
  at the end of the frame; and when a `Plane#hline` wraps more than once on a scrolling standard plane, because
  notcurses renders at each wrap inside one call.
- After the start, an escape sequence that arrives in two pieces, for example over a slow network, is still split by
  notcurses (ICH-820): an arrow key or a mouse report becomes the keys Esc, `[` and the characters after it, and then a
  shorter sequence can fail the assert that stops the process. `Direct#cursor_yx` never returns if the reply to it is
  in two pieces.
- With `reassemble_replies: true` an Esc and another key typed within 50 ms during the start become Alt and that key. A
  reply cut after its first or second byte, with the rest more than 50 ms later, still reaches notcurses in two pieces,
  with the effects of before. A child process started in that time gets an internal terminal as its stdin. If notcurses
  stays stuck for more than 5 s at the end of the start, the keys typed in the meantime can be lost. A direct call of a
  raw function that waits for the terminal and holds the GVL, for example `Notcurses::FFI.notcurses_get_blocking` or
  `ncdirect_get_blocking`, never returns before the first key (`Context#get` and `Direct#get` do).

## [0.2.3] - 2026-12-19

### Added

- The gem is now signed. The public certificate is at https://ichelema.it/gems.pem, and the README
  documents how to install with `--trust-policy HighSecurity`.

## [0.2.2] - 2026-12-19

### Fixed

- `Visual#stream` without `plane:` no longer writes the notcurses log line three times when `ncvisual_geom`
  rejects the options, for example `blitter: :half, pxoffx: 1` (ICH-775). The wrapper only raised with
  `plane:`; without it, it called `ncvisual_stream`, which repeats the geometry for the first frame and again
  inside the blit, and logged "error streaming media" too. Now it raises `VisualError` before the C call with
  the same message as `stream(plane:)`, "ncvisual_geom fallita (-1): il primo frame non si può disegnare nel
  piano", instead of "ncvisual_stream fallita (-1)"; the block is not called and the log has one line.

## [0.2.1] - 2026-12-19

### Fixed

- A blit or a `:pixel` stream on a plane being rotated no longer corrupts memory (ICH-681). `Visual#blit`,
  `Visual.blit_rgba`, `blit_bgrx`, `blit_rgb_loose`, `blit_rgb_packed` and `Visual#stream` with a blitter that
  C resolves to `:pixel` reduce the plane to the sprixel inside C, outside the guards of ICH-637: called from a
  resize callback during `Plane#rotate_cw` or `#rotate_ccw` of the same plane they gave SIGSEGV, or
  "double free or corruption" with the stream. Now they raise `PlaneError` before the C call; after the
  rotation the same blit succeeds. `Visual#stream` also checks after every frame that continues: a rotation
  started with the stream running and still in progress (a Fiber suspended in the resize callback) stops the
  stream with `PlaneError`; if the block returned `:stop`, the stream returns `false` as always. Cell blitters
  and the `:pixel` blit with `child: true` remain allowed.
- A `:pixel` blit on an existing plane with `y: :top` or `x: :left` no longer moves the plane by one cell, and
  with a symbolic `y:` the plane no longer loses its first rows (ICH-636). C used the enum value as the shift
  and the resize that reduces the plane to the bitmap discarded the rows above: with `y: :top` row 0
  disappeared, with `y: :center` or `:bottom` on a plane far from the parent's origin they all disappeared, and
  the plane even ended up outside the parent. Applies to `Visual#blit`, `Visual.blit_rgba`, `blit_bgrx`,
  `blit_rgb_loose`, `blit_rgb_packed` and `Visual#stream`.
- `Visual.blit_rgb_packed` called from a notcurses callback (for example a resize callback) draws and returns
  the plane (ICH-736). Previously it closed its temporary visual with `Visual#close`, forbidden in callbacks:
  it always raised `VisualError`, even after drawing, the temporary stayed allocated until the context closed,
  and a blit error, such as the `PlaneError` of the plane being rotated, stayed in `cause`. Now the temporary
  is created and destroyed in C like the one of `blit_rgba`, and the blit error arrives as is. A `Thread#raise`
  arriving at the return from creation no longer leaves the temporary of `blit_rgb_packed` allocated (the
  other `blit_*` already created it safely, ICH-569); one arriving just before destruction no longer leaves it
  allocated in any of the four. With the context already closed `blit_rgb_packed` gives the errors of the other
  `blit_*`: invalid `data`, `rows`, `cols`, `rowstride` and `alpha` raise `ArgumentError` or `TypeError` before
  the plane's `ClosedError`, while the blit option values (for example `blitter:`) are checked afterwards. If C
  does not create the temporary the message is "ncvisual_blit: ncvisual_from_rgb_packed ha restituito NULL".
- `Context#drop_planes` no longer closes open `Visual`s (ICH-726). The YARD of `drop_planes` only talked about
  widgets, but the method closed all the context's children: after the drop every visual method raised
  `ClosedError`. A visual does not use planes: after `drop_planes` it stays open and usable, and
  `Context#close` closes it. To free it earlier `Visual#close` is needed. Widgets and `Notcurses::UI::App` are
  still closed, because their planes disappear.
- With notcurses 3.0.18 a multibyte UTF-8 character split between two input reads no longer blocks the input
  thread (ICH-463): `Context#get`, `Direct#get` and `EventLoop#run` receive all the characters, and
  `Context#close` and `Direct#close` return. With 3.0.17, when notcurses read stdin without a separate terminal,
  `get` stopped before the split character and `close` did not return. The fix is in notcurses
  ([PR #2954](https://github.com/dankamongmen/notcurses/pull/2954)); the limitation leaves the YARD and the
  README.
- After the end of the media of a visual from a file, `Visual#blit`, `#create_plane`, `#resize` and `#stream`
  no longer abort the process, and draw the last frame (ICH-748). At end of media, after a `Visual#decode` that
  returns `false` or a `Visual#stream` that reached the end, C clears ffmpeg's frame, and these calls passed
  the empty frame to libswscale: "Assertion desc failed at libswscale/swscale_internal.h:777". Now the wrapper
  makes the frame valid again with a copy of the pixels right before the first of these calls: about 6 ms for a
  1920x1080 frame and 25 ms for a 3840x2160 one (Ruby 4.0.7). A `stream` after the end draws the last frame
  once, calls the block once and returns `true`, or `false` if the block returns `:stop`. During
  `Visual#rotate` of the same visual, from a `trap` handler, those calls after the end raise `VisualError`.
  After the rewind of `Visual#decode_loop` the first draw makes the copy again, and a `stream` right after
  shows the first frame without waiting.
- A `:pixel` blit on an existing plane (`plane:` without `child:`) that C cannot draw raises a clear
  `VisualError` before the C call, and the plane stays as it was, including the bitmap already drawn
  (ICH-750). With `scale: :stretch`, `:scale` or `:scale_hires` and `pxoffx > 0` C adds `pxoffx` to the plane
  width: the bitmap took one more column, the blit failed with "ncvisual_blit ha restituito NULL" and the
  bitmap already present in the plane disappeared. Now the message says how many columns the bitmap takes and
  that with `pxoffx: 0` it does not exceed the plane width. With sixel the bitmap does not exceed it either on
  a plane as wide as the terminal's maximum width, where C stops. Neither case guarantees the blit: the same
  check also rejects a bitmap that scaling reduces to 0 pixels (for example a 1x1000 pixel image with
  `scale: :scale`) or with `pxoffy`/`pxoffx` larger than the bitmap, even with `scale: :stretch`: the blit
  failed and the plane's `close` aborted the process. `Visual#geometry` with the same options raises the same
  error without drawing. Applies to `Visual#blit`, `Visual.blit_rgba`, `blit_bgrx`, `blit_rgb_loose`,
  `blit_rgb_packed` and to the first frame of `Visual#stream(plane:)`, which now raises before C even when the
  first frame's geometry fails: C erased the plane before failing.
- `Visual#create_plane(parent:)` with a parent closed during creation, for example from the `respond_to?` of
  the `resize:` object or during the region clipping (`begy:`, `begx:`, `leny:`, `lenx:`), raises `ClosedError`
  and does not create the plane (ICH-762), unless an option error is raised earlier. Previously
  `ncvisualplane_create` received the already destroyed parent, and the new plane was born tied to freed
  memory.
- With a file that ffmpeg decodes without a copy to RGBA, for example a rawvideo video with rgba pixels,
  `Visual#at` and `Visual#blit` after the end of the media read the last frame (ICH-763). Previously the
  visual's pixels were ffmpeg's packet buffer, which `av_packet_unref` frees at end of media or after a
  decoding error: the two calls read freed memory, with SIGSEGV or wrong pixels, even after a `Visual#stream`
  that reached the end or a failed `Visual#decode_loop`. Now, if the pixels do not belong to the visual, the
  wrapper makes a copy of them before every `decode` and `decode_loop` and after every `stream` frame that
  continues, holding the GVL. The copy only concerns the formats ffmpeg gives already in RGBA (rawvideo rgba,
  PNG and APNG rgba, QOI, TIFF and PAM rgba, HAP, DXV): 3.3 ms for a 1920x1080 frame and 12.5 ms for a
  3840x2160 one (Ruby 4.0.7). The worst case measured is a rawvideo rgba 3840x2160, where `decode` goes from
  about 3 to 15 ms per frame (same machine, before and after the fix); an FFV1 yuv 1920x1080 video stays at
  5.6 ms, like the other formats that do not arrive in RGBA. With a notcurses version other than 3.0.18 the
  wrapper does not copy, and the limitation remains.
- `Visual#create_plane` with `blitter: :pixel` raises the same `VisualError` as `Visual#blit` on an existing
  plane when the bitmap is degenerate or, with `scale: :stretch`, `:scale` or `:scale_hires`, takes with
  `pxoffx` more columns than the plane, before the C call that draws, and the new plane is destroyed
  (ICH-764). Without scaling (`scale: :none` or `:none_hires`) a bitmap that does not fit in the plane,
  counting one more row with `pxoffy` and one more column with `pxoffx`, is already rejected by `ncvisual_geom`,
  with the failed geometry message (below). Previously `create_plane` created the plane and immediately did the
  blit (`ncvisualplane_create`), outside the check of ICH-750: with `scale: :stretch` and `pxoffx: 1` it gave
  the generic message "ncvisualplane_create ha restituito NULL", and with a degenerate bitmap (for example a
  1x1000 pixel image with `scale: :scale` on a plane of 4x10 cells) the process aborted inside the call, with
  sixel and with Kitty. Applies with and without `parent:` and with a region (`begy:`, `begx:`, `leny:`,
  `lenx:`), checked after the clipping. The other failures have a message per cause:
  "il piano non è stato creato (ncplane_create ha restituito NULL)", or `ncpile_create` without `parent:`,
  "ncvisual_geom ha restituito un errore: il visual non si può disegnare nel piano con queste opzioni" (without
  calling `ncvisual_blit`, which would redo the same computation and repeat the notcurses log) and
  "ncvisual_blit ha restituito NULL".
- `Visual#blit(plane:)`, `Visual#geometry(plane:)`, `Visual#stream(plane:)` and `Visual.blit_rgba`, `blit_bgrx`,
  `blit_rgb_loose` and `blit_rgb_packed` re-read the plane before the geometry and before the drawing (ICH-765).
  With a plane closed while the method is in progress, after the plane check (during the check of the other
  options, during the clipping of the region `begy:`, `begx:`, `leny:`, `lenx:`, or on return from the
  geometry), they raise `ClosedError`, unless an option error is raised earlier: the geometry (`ncvisual_geom`)
  and the drawing (`ncvisual_blit`, `ncblit_bgrx`, `ncblit_rgb_loose`, `ncvisual_stream`) do not start with
  that plane, and after the geometry neither do `ncplane_dim_x`, `ncplane_valign` and `ncplane_halign`.
  Previously these calls received the already destroyed plane. The case happens only with an immediate close: a
  Fiber created outside a `trap` handler and resumed inside the handler (YARD of `Plane#close`), or a user
  argument that closes the plane in the checks. Still possible, only with that Fiber, are a close between the
  last re-read and the C call, and a close during the wide glyph check of a blit that covers plane cells: there
  the wrapper reads the cells with the pointer read earlier (for example with `:braille`).
- `Visual#blit(plane:)` without `child:` and `Visual.blit_rgba`, `blit_bgrx`, `blit_rgb_loose` and
  `blit_rgb_packed`, when `ncvisual_geom` rejects the options (for example `pxoffy`/`pxoffx` with a cell
  blitter, or with `blitter: :pixel` and without scaling a bitmap that does not fit in the plane), raise
  `VisualError` "ncvisual_geom ha restituito un errore: il visual non si può disegnare nel piano con queste opzioni",
  like `Visual#create_plane`, without calling the C drawing (`ncvisual_blit`, `ncblit_bgrx`,
  `ncblit_rgb_loose`) (ICH-769). Previously the drawing redid the same computation, failed again and repeated
  the notcurses log line (two lines instead of one with `loglevel: :error`), and the message was
  "ncvisual_blit ha restituito NULL (...)", "ncvisual_blit fallita (-1)", "ncblit_bgrx fallita (-1)" or
  "ncblit_rgb_loose fallita (-1)". The plane stays as it was. The message
  "ncvisual_blit ha restituito NULL (...)" of `Visual#blit`, which remains for `plane: nil` and `child: true`,
  no longer suggests ":pixel sullo stdplane?" (that case now gives the geometry error) and suggests the
  unstretched `:pixel` bitmap larger than the parent with `child: true`; with `plane:` without `child:`, when
  the C drawing fails after a successful
  geometry (for example a 1000x1 pixel image with `blitter: :half` on a plane of 4x10 cells, which
  `scale: :scale` reduces to 0 columns), the message is "ncvisual_blit ha restituito NULL", without advice.
  The YARD of `Visual#blit` and `Visual#geometry` promises the ICH-750 error on the width only with scaling
  (`:stretch`, `:scale`, `:scale_hires`).
- A user integer argument that redefines `is_a?(Integer)` raises `TypeError` "… deve essere Integer" in every
  method that checks integers (`Util.integer!`, `int!`, `uint!`, `uint8!` and the others), in `y:` and `x:` of
  `Plane#putstr` and similar methods and in `Tabbed#rotate`, without calling its integer methods (`to_int`,
  `coerce`): the value no longer reaches C (ICH-773). On a scrolling standard plane, `x:` is rejected
  before the render that anticipates the newline. As with the `egc` of `Plane#putegc` and `Cell.new(egc:)` the same
  object raises `TypeError` "egc deve essere String", without calling its `chr`. Previously the object reached
  C, and ruby-ffi called its `to_int` in the argument conversion, after reading the pointers: a `to_int` that
  closed the plane made freed memory reach C. Likewise the symbol options (`scale:`, `blitter:`, `align:`,
  `alpha:` and the others) reject with `ArgumentError` a value that is neither a `Symbol` nor a C constant of
  the table without calling its `==`, `hash` or `eql?`, and the real numbers (`timeout:`, `seconds`, `radians`
  and the others) raise `TypeError` if their `to_f` does not return a `Float`. These errors no longer call
  methods of the argument to write the message: previously an argument derived from `BasicObject` gave
  `NoMethodError` (integer and real number checks, `Tabbed#rotate`, symbol options), and a user `inspect` or
  `to_s` that raises replaced the `ArgumentError` (symbol options with a `String`, non-finite or out-of-range
  real numbers). A real number missing `real?` or `to_f` gives `TypeError`, not `NoMethodError`; a
  `NoMethodError` raised inside a `to_f` that exists stays so. An object that declares itself `Numeric` and has
  `real?` and a correct `to_f`, even handled with `method_missing` (for example ActiveSupport's `2.seconds`, or
  a `SimpleDelegator` that declares itself `Numeric`) remains valid.

### Changed

- `Visual#geometry` with `plane:` without `child:` and the `:pixel` blitter raises the same `VisualError` as
  `Visual#blit` when the bitmap is wider than the plane or degenerate (ICH-750). Previously it returned a
  geometry wider than the plane, which the blit could not use.

- The gem requires notcurses 3.0.18 (ICH-755): `Notcurses::HEADER_VERSION` is `"3.0.18"`, and the workarounds
  that read the private fields of the C structs (`Plane`, `Visual`, `Reader`) turn on only with library 3.0.18.
  With another version, for example 3.0.17, the wrapper works but without warning leaves those workarounds
  off, and the bugs they bypass remain. `Plane#resize_marginalized` stays written in Ruby (ICH-758): the C
  function of 3.0.18 no longer moves the plane outside the parent, but uses the current position as the top
  and left margin, while the wrapper brings the plane back to the creation margins.
- `MultiSelector#selected` reads all the items' state from C, including item 0 (ICH-756). notcurses 3.0.18
  writes item 0, which 3.0.17 did not return: the wrapper no longer derives it in Ruby, and a space passed to
  `MultiSelector#offer_input` no longer reads the items' state. With notcurses 3.0.17 item 0 is always
  `false`.
- `Plane#create_child`, `Context#create_pile` and `Visual#create_plane` with `margins:` pass the margins to
  notcurses with `NCPLANE_OPTION_MARGINALIZED`, which 3.0.18 fixes (ICH-757). Size and position stay those of
  before, but C computes them with the parent's size at creation time, and the C plane remembers the bottom
  and right margins (previously those two fields were not initialized). With notcurses 3.0.17 a plane with
  `margins:` has as many extra rows as the top margin and as many extra columns as the left margin, because
  the 3.0.17 flag removes only the bottom and right margins from the parent: the plane covers those two
  margins, and leaves the parent only if the top margin exceeds the bottom (by `alto - basso` rows) or the
  left exceeds the right (by `sinistra - destra` columns). With a bottom margin taller than the parent, or a
  wider right margin, 3.0.17 gets the count wrong too (an unsigned subtraction): it asks C for a plane of
  about 4 billion rows or columns, and creation fails or takes a lot of memory (read in the 3.0.17 C, not
  tried).

- With a `:pixel` blit on an existing plane (`plane:` without `child:`), symbolic `y:` and `x:` align the
  bitmap inside the area the plane occupied before the blit, like cell blitters (ICH-636): `:top` and `:left`
  leave the plane where it is, `:center`, `:bottom` and `:right` move it inside its area, and the children
  follow it. With `scale: :none`, if the bitmap has the same size in cells, the position is that of the new
  plane of `child: true`; with sixel the bitmap of `child: true` can be one row taller than the plane and stick
  out at the top, the one of the blit on the plane cannot. Previously `:center`, `:bottom` and `:right`
  computed the position in the parent and added it to the plane's position. To align in the parent use
  `child: true` on the parent. `Visual#stream` moves the plane after every frame, relative to the previous
  frame: a move from the block between two frames remains.

### Known limitations

- During `Plane#rotate_cw` and `#rotate_ccw` the following stay outside the guards, and can corrupt memory: a
  resize or a `:pixel` blit, from a resize callback, on the rotation's temporary plane, which there is the
  first of the pile (`Context#top`) (ICH-734); the widgets that resize the plane being rotated from C, for
  example `Tabbed#redraw` on the content plane (ICH-735).
- `Visual#stream` checks only the first frame before C (ICH-750). On `plane:` a later frame that does not fit
  in the plane makes the stream fail after C has erased the plane, and a degenerate frame leaves the plane in
  a state that aborts the process on `close`. Without `plane:`, with scaling and `pxoffx`, the stream can fail
  from the second frame, for example with Kitty and `scale: :stretch`.
- With `child: true`, the `:pixel` blitter and scaling the new plane can leave the parent (ICH-751). With `y:`
  and `x:` at 0 or symbolic: up to 2 extra rows with sixel (1 with Kitty), for the 6-pixel bands and for
  `pxoffy`, and one extra column with `pxoffx`; with `y: :bottom` or `x: :right` the origin can be negative.
  With negative numeric `y:` and `x:` the child can grow even more, and with a parent shorter than `-y` rows
  the height starts from that of the pile. The measurements depend on `scale:`, on the cells and on the
  terminal protocol: for example, on a 1x10 parent with `y: -2`, `x: -2`, `pxoffy: 15` and `pxoffx: 5`, on
  8x16 cells and 24 rows, the child is 23x13 with sixel and 29x13 with Kitty with `scale: :stretch`, 6x13 and
  5x13 with `scale: :scale`. notcurses does not clip the child to the parent's edges. `Visual#geometry` with
  the same options gives the child's size.

## [0.2.0] - 2026-12-14

### Added

- Graphics specs on a real terminal (`spec/graphics/`), only with `NC_GRAPHICS=1` in Kitty or Ghostty: terminal
  detection, capabilities, blit with every blitter (including `:pixel`), `Direct#render_image` and `Direct#stream`
  with `:pixel`, and in Kitty the control keys with `kitty @ send-key`. Without the variable the suite does not run
  them.
- `benchmark/plane_writes.rb`: measures the writes of `Plane` against direct FFI on a 60x200 plane and prints a
  markdown table (ICH-594).
- `Notcurses::UI::EventLoop#run` installs a Fiber scheduler for its duration (ICH-606): `Fiber.schedule` in an
  handler creates a task that waits for I/O, `sleep`, Queue, Mutex and `Timeout.timeout` without stopping the cycle.
  The handlers stay on the cycle's Fiber, which is blocking, and the input thread stays. With a task still ready the
  cycle renders at most `max_fps` times per second: a new keyword of `EventLoop#run` and `App#run`, default 60.
  `run` raises `Error` if another library's Fiber scheduler is active in the thread (for example inside
  `Async { }`); a `run` nested in a handler stays allowed. On Ruby 4.0 the scheduler consumes at startup the warning
  "IO::Buffer is experimental", which would otherwise end up on the screen at the first write from a task, and an
  `IO#close` from a handler on an IO a task is waiting on raises `Error` instead of hanging the process.
  `benchmark/fiber/run.rb` measures the final code; the prototype `benchmark/fiber/fiber_app.rb` leaves the
  repository.
- `Notcurses::UI::EventLoop#async` (and therefore also `App#async`) creates a `Notcurses::UI::Task` (ICH-607): the
  block runs in a Fiber of `run`'s scheduler and reads pipes and sockets, or waits for `sleep` and queues, without a
  thread. The block starts at once, up to the first wait; an `async` outside `run` starts at the start of the next
  `run`. `Task#wait` returns the block's value (`nil` for a task stopped or exited with an exception); from an
  handler, on an unfinished task, it raises `Error`, because waiting would stop the cycle: wait from another task
  (`app.async { task.wait }`). `Task#stop` sends `Task::Stop`, which does not inherit from `StandardError`, and the
  task's `ensure` runs before `stop` returns, except from a Fiber that a handler resumes with resume (for example
  `Enumerator#next`), where the task stops after the handler ends; from another thread it raises `Error` (use
  `post { task.stop }`). `Task#pass` yields the cycle: it is needed by a task that reads an always-ready stream,
  which otherwise stops input and render. On exit from `run` the live tasks, including those of `Fiber.schedule`,
  receive `Task::Stop`; a nested `run` uses the outer `run`'s scheduler: the tasks it starts do not progress until
  the nested `run` exits, and they stop at the exit of the outer `run`. `examples/demo.rb` reads the child process
  with a task and `IO.popen`, instead of `Subprocess` and `post`.
- `Notcurses::UI::EventLoop#background(job, *args, on_error: nil) { |risultato| ... }` (and therefore also
  `App#background`) runs `job.call(*args)` in a Ractor and passes the result to the block in the cycle's thread,
  through `post` (ICH-608): a heavy computation no longer stops input and render. `job` is an object shareable
  between Ractors that responds to `call`, usually a module with `self.call`: another value raises `ArgumentError`,
  and an argument that cannot be copied raises in the caller. Arguments that are not shareable are copied in the
  cycle's thread: a large input should be passed frozen. The result, instead, is not copied: it is the job's
  Ractor's final value (ICH-619), and Thread, IO, Mutex and objects with native memory in the result are not
  supported. A `StandardError` of the job arrives at `on_error:` as is, with its class and the job's backtrace;
  without `on_error:`, and for the other exceptions, it exits `run`. `Notcurses::UI::Job#cancel` discards the
  result, even if it is already queued, and the job stops if it checks `Notcurses::UI::Job.cancelled?`; on exit from
  `run` the undelivered jobs receive `cancel`, and `run` does not wait for them. During `run`, from another thread,
  `background` raises `Error`, like `async`: use `post { background(...) }`. Cancellation is one byte of native
  memory read by the job, without a thread in its Ractor: the Ractor terminates as soon as it delivers and does not
  delay the process exit. The screen stays clean: no "experimental" warning and no "terminated with exception" on
  stderr. One thread per process delivers the results without waiting for Ractor messages, and the application can
  wait for its Ractors. Known limitation of Ruby 3.3 and 3.4: with many jobs at work, a Ractor wait of the
  application (`take`, `value`, `Ractor.select`, `Ractor.receive`) can hang the process, because of a Ruby defect
  (in the tests, with 8 jobs 20 times and a thread continuously waiting for a Ractor of its own, 3 runs out of 30
  on Ruby 3.3.13 and 1 out of 30 on 3.4.12). `examples/demo.rb` draws a fractal computed in a Ractor;
  `benchmark/ractor/` uses the final code, and the prototype `benchmark/ractor/background.rb` leaves the
  repository.
- `Notcurses::UI::EventLoop.new` and `App.new` accept `queue_limit:` (ICH-231): the maximum number of `post` blocks
  in the queue. The default `nil` leaves the queue unbounded, as before. With a full queue `post` from another
  thread waits for the cycle to remove a block, even outside `run`; from the cycle's thread (handler, timer, task)
  and in a `trap` handler, in whichever thread `run` runs, it does not wait and queues beyond the limit. The result
  of a `background` job also enters beyond the limit, one block per job: the delivery thread, one per process, does
  not hang on a cycle's queue. `EventLoop#try_post` never waits, works from a `trap` handler too and returns
  `false` with a full queue. The `LogView` example uses `queue_limit:`: the `Subprocess` reading thread waits, and
  the process waits on the pipe.
- `Notcurses::UI::Component#offer_drag(input)` (ICH-457): pointer capture during a mouse drag. Movement with
  BUTTON1..3 held, which notcurses delivers as new presses of the same button, goes to `offer_drag` of the component
  that received the first press and of its containers, even outside the component; the release goes to
  `offer_input` of the same component, not to the one under the pointer. The other components do not see the drag
  and the focus does not change. The default returns `false`: `Button`, `ListView` and `TextInput` do not change,
  and a movement that nobody consumes arrives at `App#on_input` as before. If the component closes, hides or leaves
  the active root (a `Dialog` opens), the rest of the drag, release included, goes only to `on_input`. On the Linux
  console (gpm) the drag is not recognized.
- `Notcurses.break_conjuncts(text)`: the text with U+200C (ZWNJ) after every virama that joins the following
  consonant into a conjunct ("क्ष" → "क्\u200Cष"), for the 20 viramas of Unicode 17 that Kitty 0.51 joins (Devanagari,
  Bengali, Gujarati, Oriya, Telugu, Malayalam, Burmese, Khmer and 12 other scripts). With that text Kitty counts
  the same columns as notcurses for the conjunct; with vowel signs after the consonant it is measured for
  Devanagari, Bengali, Gujarati, Oriya, Telugu and Malayalam. Limitations in the YARD: some vowel signs of Burmese
  and Tai Tham (`"ကာ"`), the conjunct with U+200D on Ruby 3.1-3.4, two recent viramas that `Plane#putstr`
  rejects on Ruby 3.1-3.4. Kitty only: Ghostty 1.4 draws a consonant with a spacing vowel sign (`"रि"`) 2 columns
  wide, which notcurses counts 1 wide, and a conjunct like `"त्रि"` it hides; the method splits it and on Ghostty
  the text after shifts. The virama is visible (no ligature) and `Plane#contents` also returns the U+200C. No write
  method calls it on its own (ICH-590).

### Changed

- The frame write releases the GVL while waiting for the terminal (ICH-609): `Context#render`, `Context#refresh`,
  `Plane#render_pile`, and `Plane#scrollup` and `Plane#scrollup_child` on the stdplane. On a slow terminal (100
  KB/s) a render takes about 120 ms, and previously it stopped all Ruby threads for its whole duration. The call
  releases the GVL only if no other thread is inside a wrapper operation; meanwhile calls from other threads, from
  `trap` handlers, from the `FdPlane` and `Subprocess` block and from the input thread wait at the entrance, so
  that two C calls never overlap. An asynchronous exception (`Thread#raise`, `Timeout`) arrives at the exit of the
  write, with the frame written. With a Ruby thread computing, the write returns only at the GVL's turn (up to
  about 100 ms per thread) and renders per second drop: `Context.new(release_gvl: false)` holds the GVL during the
  write, as before. A user resize callback never runs during the write without GVL, because it might wait for
  another thread that uses the wrapper: after the first registered callback `Context#refresh` and the stdplane's
  scroll hold the GVL, while `render` still releases it. A `trap` handler that runs during the write and waits for
  another thread that uses the wrapper hangs forever, with every Ruby version (with `release_gvl: false` not).
  The tasks of `EventLoop#async` stay still during render. A child created with `fork` during a write without GVL
  of another thread does not stay blocked. The frame of `Visual#stream` holds the GVL; for `Direct` see ICH-612,
  below. `benchmark/gvl/` measures the final code.
- A line that scrolls the stdplane releases the GVL for the render of its newline (ICH-611): `Plane#putstr`,
  `#printf`, `#puttext`, `#putegc`, `#putc` and `#hline` on a stdplane with scrolling, where every newline, even an
  automatic one, writes a frame. Only the C call of the EGC that wraps releases the GVL, under the conditions of
  `Context#render`, and only if no other Ruby thread is computing (no other thread of `Thread.list` in state
  `"run"`): with a computing thread every call without GVL resumes at the GVL's turn, and 50 lines would go from
  15 ms to 5 s. A thread just created, or just woken by `Queue#push`, `ConditionVariable#signal` or
  `Thread#wakeup`, counts as one that computes until it has had its turn. At 100 KB/s, with no computing threads,
  another thread's pause during a line that rewrites the screen drops from 120 ms to 1.1 ms. An asynchronous
  exception (`Thread#raise`, `Timeout`, Ctrl-C) during the render of a newline arrives as soon as the C call
  returns, right after the EGC that wraps: the frame arrives whole, the text stays written up to there and the next
  write succeeds. Previously it arrived at the same point, but when the render was finished (Ctrl-C) or when the
  other thread took the GVL. `Thread.handle_interrupt(Object => :never) { plane.putstr(text) }` defers it to the
  end of the text. `Plane#scrollup`, `#scrollup_child` and `Context#render` release the GVL as before.
  `Plane#vline`, `#box` and writes with `stained: true` never scroll the plane. `benchmark/gvl/scroll.rb` measures
  the final code.
- Long writes of `Direct` release the GVL while waiting for the terminal (ICH-612): `Direct#putstr` and
  `Direct#print_aligned` with a text over `Direct::LONG_WRITE` (1024) bytes. On a slow terminal (100 KB/s) a 64 KB
  `putstr` takes about half a second, and previously it stopped all Ruby threads for its whole duration; now
  another thread's pause is 1-2 ms. The write releases the GVL under the conditions of the ICH-611 lines: no other
  thread inside a wrapper operation, and no other Ruby thread computing (a thread just created or just woken
  counts, and right after `Direct.new` the init's internal thread also counts). The wrapper empties the output
  buffer and writes the text to its descriptor from Ruby, so the long text arrives at the terminal without
  `flush`; `ncdirect_putstr` without GVL would lose text, because Ruby wakes the thread with a signal and `fputs`
  does not repeat the interrupted write. A `Thread#raise` or a `Timeout` arrive after the whole text; a Ctrl-C
  interrupts the write at once and leaves the text half-written, and the next write succeeds. The same does a
  `Thread#raise` with a `SignalException` (for example `Interrupt`), which Ruby does not distinguish from a
  Ctrl-C. Ruby delivers Ctrl-C to the main thread: a long write in another thread arrives at the end. A `trap`
  handler with repeated signals no longer interrupts the writing of the long text. The limitation remains for
  writes that hold the GVL and for C calls that precede the long text. For colors and buffer emptying, on a
  terminal the wrapper waits before the terminal accepts data, and the window of a terminal that stops right after
  remains; on a pipe, a file or a caller's `FILE*` with a large buffer a signal can still make them fail with
  `DirectError`, before the text. The cursor movement of `print_aligned` comes before this wait: a signal can make
  it fail with `DirectError` even on a terminal. A `trap` handler runs inside the long write: if it writes with the
  same `Direct`, its text ends up in the middle of the long text; if it waits for another thread that uses the
  wrapper it hangs forever. `Direct.new(release_gvl: false)` holds the GVL in every write, as before.
  `Direct#putegc`, the lines, the boxes and `Direct#flush` hold the GVL. The FFI layer exposes the libc's
  `fileno`.
- During `Notcurses::UI::App#run`, `Notcurses::UI::LogView#append` and `#clear` change `#lines` at once, but the view
  redraws only once, before the next render: previously every `append` redrew all the visible lines, 2.8 ms on a
  60x200 plane (ICH-605). With `benchmark/fiber/run.rb pipe` (16 MB in chunks of 8192 bytes, Ruby 4.0.7) the CPU
  per MB drops from 426 to 90 ms with threads and from 385 to 9 ms with tasks. Inside a handler the plane still
  shows the previous text: to read it updated call `LogView#redraw`, and what the handler writes on the plane after
  `append` the render deletes. A drawing error exits `App#run`, not `append`. If `run` exits without a render
  (because of a handler's exception, because of a task that stops the cycle before the first round, or because of
  an `append` in a task's `ensure`, which runs on exit from `run`), the view redraws at the first render of the
  next `run`. Outside `run` the drawing stays immediate.
- `Notcurses::Plane#putstr`, `#printf`, `#puttext`, `#putegc`, `#putc`, `#hline` and `#vline` read the plane's
  dimensions, cursor, scrolling and autogrow once per call, and segment the text into graphemes once: previously
  `putegc` read the dimensions twice and `putstr` up to five times, with three searches over the whole text. The
  behavior, signatures and error messages do not change. On a 60x200 plane (Ruby 4.0.7), compared with direct
  FFI: `putegc("x")` from 38x to 11.7x, `putc` from 29x to 14.3x, `putstr` with accents from 4.5x to 1.6x, `hline`
  from 4.6x to 2.7x, `vline` from 8.2x to 4.9-5.1x, `putstr` with a 6 MB EGC from 18.5x to 4.4x (ICH-594).
  `putegc` remembers the EGCs of at most 4 bytes that it has already checked, as long as the context is open:
  repeated `putegc("é")` and `putegc("漢")` cost 8x direct FFI, and 19x the first time for each character.
- Under a Fiber scheduler the blocks that notcurses calls inside a C call (resize of a plane, `Visual#stream`, `Tree`,
  `Tabbed`) run in a blocking context: `sleep` and I/O in the block stop the thread and do not go through the
  scheduler (ICH-604). Previously the Fiber could suspend halfway through the C call, and another Fiber could
  re-enter notcurses while the ffi frame stack, which is per thread, was still open. Without a scheduler, and in the
  root Fiber, nothing changes, even inside a `Fiber.new`. On Ruby 3.1, under a scheduler, the block runs in a new
  blocking Fiber: `Fiber.current` and the caller Fiber's local values change, and a `throw` out of the block
  becomes `UncaughtThrowError` instead of `LocalJumpError`.
- `Visual#rotate` reads and writes the pixels in bulk (ICH-554): on a 1024x1024 image it costs about 0.2 s instead
  of 0.9 s, with the same result pixel by pixel. Previously it called `ncvisual_at_yx` and `ncvisual_set_yx` once
  per pixel. With notcurses 3.0.17 the wrapper reads the visual's private fields (pixels, dimensions, `rowstride`);
  with another version one C call per pixel remains. During the rotation `Visual#resize`, `#resize_noninterpolative`,
  `#rotate`, `#decode`, `#decode_loop` and `#stream` on the same visual, called from a `trap` handler or a
  callback, raise `VisualError`: they would reallocate the buffer the wrapper is writing.
- The wide glyph check of a `:braille` blit on an existing plane (`Visual#blit(plane:)`, `Visual.blit_rgba` and the
  other `blit_*`) looks for the glyphs inside the rectangle in a copy of the framebuffer, and asks the C for only
  the wide cells (ICH-556): a blit of a 60x200 plane without wide glyphs costs about 0.9 ms instead of 23 ms.
  Previously it read every cell with `ncplane_at_yx_cell`. Every wide glyph in the rectangle adds its reads: with
  the plane full of wide glyphs the cost stays what it was before. The result does not change. The same holds for
  `Plane#polyfill` and `Plane#qrcode`, which use the same check. With a notcurses version other than 3.0.17, or on
  a plane with a bitmap, the check still reads every cell.
- `Visual.blit_rgba` creates a single temporary `ncvisual` instead of two (ICH-562): it draws with `ncvisual_blit`
  the one the wrapper creates for the wide glyph check, instead of calling `ncblit_rgba`, which created another one
  with the same pixels. The pixels are copied only once; the time of a blit stays almost the same. A blit error
  names `ncvisual_blit`.

### Removed

- `Notcurses::Util.timespec` (`@api private`): it had no callers.

### Fixed

- `Plane#close`, `Plane#family_destroy` and `Widget#close` no longer destroy the object while a wrapper operation
  uses it, when the call comes from a Fiber or from a thread created by a `trap` handler
  (`Thread.new { plane.close }.join`), from an idle handler while another thread is in an operation, or from a
  non-main thread (ICH-725). ICH-540's deferral recognized only the handler that runs on the interrupted operation:
  in the other cases the C destructor started at once and the operation resumed on freed memory. Now the
  destruction waits until no operation is in progress in the process; until then the object stays open (`closed?`
  is false at the return of `close`), and a destruction error becomes a warning on stderr. `Context#drop_planes`
  raises `ContextError` also from a Fiber created by the handler. They remain as limitations, in the YARD: the
  main thread outside handlers, a Fiber created outside the handler and resumed inside, and
  `Thread.new { nc.drop_planes }.join` in the handler.
- `Visual` no longer uses an already destroyed visual when a `trap` handler closes it from a Fiber or a new thread,
  or closes it while another thread uses it (ICH-682). Only `decode`, `decode_loop` and `stream` occupied the
  visual: a `close` during the other methods, or a `decode` called by the handler in a Fiber or in a new thread,
  called `ncvisual_destroy` at once, and `rotate`, `blit` or `at` then used freed memory. Now every instance
  method of `Visual` occupies the visual while it uses the pointer, and the destruction happens after the end of
  the method: after `decode`, `decode_loop` and `stream` at their return, as before; after the other methods when
  no wrapper operation is in progress in the process. Measured cost (64x64 visual, one thread only, without YJIT,
  Ruby 4.0.7 and 3.1.7): `at`, `set` and `polyfill` cost as before (differences between -0.12 and +0.05 µs), because
  the coordinate check no longer calls `dims`; on an open visual the worst case is `dims`, +0.16-0.23 µs (from
  0.90-1.05 to 1.09-1.21 µs). The worst measured case is `dims` on an already closed visual, which raises
  `ClosedError`: +0.6-0.9 µs (from 5.7-6.1 to 6.4-6.8 µs).
- `Notcurses::UI::App`: the drag release no longer goes up to the containers if the captured component's callback
  drops the capture and restores it in the same delivery, for example opening and closing a `Dialog` or hiding and
  showing the component again (ICH-659). The release checked only the component's final state, and a container
  that consumed it received it instead of `on_input`. Now the release capture stays visible when a `Dialog` opens
  and when the component is hidden or closed, even during the delivery. A press sent by a release callback stays a
  new click.
- `Notcurses::UI::App`: the focus-change redraw of a mouse press no longer gives the drag capture to a component
  that should not have it (ICH-658). The capture was registered after the focus change without looking at what had
  happened in the meantime: if the component's `draw` opened and closed a `Dialog`, or hid it and showed it again,
  the component received movement and release anyway; if it sent a release and a new click on another component,
  the new click's capture was overwritten. Now every press has a capture of its own, which the opening of a
  `Dialog` and the component being hidden or closed drop also during the focus change. Moreover, if at the end of
  the focus change the component is no longer visible or in the active root (for example a `Dialog` opened by its
  `draw` that stays open), the press and the rest of the drag go only to `on_input`: previously the press arrived
  at the component under the modal window. If the redraw of the component that loses focus closes the one of the
  press, the press goes only to `on_input`; with Tab, `focus_next` and `focus_prev` the focus passes to the next
  component, and the two methods return the component that has the focus: previously `App` redrew the already
  closed component and raised `ClosedError`, which inside `run` exited the cycle. Movement also stops if its
  callback sends a release and a new press on the same component: previously it went up to the containers.
- `EventLoop#background` no longer hangs the process on Ruby 3.3 and 3.4 with many concurrent jobs that return many
  Strings (ICH-619). The thread that delivered the results received them with `Ractor.receive`, and that wait hung
  because of a Ruby defect: with the real API, 8 jobs 20 times and 300 Strings per result, 2 runs out of 20 on Ruby
  3.3.13 and on 3.4.12 (about one in four in the batch 20 tests). Now every job writes its id to a pipe, and the
  thread takes the job's Ractor's final value: `take` on Ruby 3.x, when the Ractor has finished, and `value` on
  Ruby 4.0, instead of `Ractor::Port`. With the same load, 0 hangs out of 50 on Ruby 3.3.13 and on 3.4.12. The
  result is no longer copied: a `NoMethodError` of the job arrives as is also on Ruby 3.x (previously it arrived
  as `RuntimeError`), and a Proc in the result arrives. From the call to the delivery, with the job creating the
  data (5 trials per case on Ruby 3.1.7, 3.4.12 and 4.0.7): 200,000 Strings go from 57-145 ms to 24-56 ms, 16 MB
  of Strings from 1-20 ms to 1-12 ms, while 1,000,000 Floats stays 37-59 ms, as before. After the first job the
  application can again wait for its Ractors on Ruby 3.x, and in the child of `fork` `background` delivers
  (previously it never delivered).
- `Menu.new` no longer terminates the process with the sections that notcurses 3.0.17 fails to write in the bar
  (ICH-640). When the writing of the bar fails, `ncmenu_create` frees the menu twice (`free(): invalid pointer` or
  `double free`). Now `Menu.new` raises `ArgumentError` before the C call in four cases: more than one section
  after `:right`; a section name with a character that notcurses writes zero columns wide (for example U+200B or
  the hangul filler U+3164) or that `Plane#putstr` rejects (for example a lone regional indicator); a section with
  a shortcut that notcurses would underline in another cell, for example a letter after a ZWJ emoji (the exact rule
  is the one of ICH-684, below); section names over `Menu::SECTION_NAMES_MAX_BYTES` (1 MiB) in total. It changes a
  behavior: two sections after `:right` with a second name of 1 or 2 columns previously created the menu, with the
  two names attached.
- `Menu.new` accepts a section with a shortcut when the name does not contain the letter, or when notcurses
  underlines it in the right cell (ICH-684). ICH-640's check rejected every name with per-codepoint columns
  (`wcwidth`) different from those of the bar, even a Hindi name with Alt+F. notcurses 3.0.17 searches for the
  letter with the libc's `towlower`, uppercase or lowercase too, and counts its column per codepoint
  (`menu.c:43-61`). Now `Menu.new` does the same search, with `towlower` in the FFI layer
  (`Notcurses::FFI.towlower`), and rejects only if that column is not the column of the letter's grapheme: for
  example an `X` after `रा`, after an emoji with the skin tone or inside a ZWJ emoji. With a negative column, after
  a codepoint that the libc does not know (`wcwidth` -1), notcurses underlines nothing and `Menu.new` accepts the
  name. The error message advises removing the shortcut or choosing a letter that the name does not contain. It
  changes a behavior: a zero-width shortcut inside a grapheme (for example U+0301 in the name
  `"Cafe\u{301} X"`, with the `e` followed by the combining accent) previously created the menu with the underline
  in the next cell, now it raises `ArgumentError`. A long name with the letter at the end costs more: on Ruby
  4.0.7, with a 1 MiB name of ASCII letters that ends with the letter and `रा`, in one order or the other,
  `Menu.new` takes 5.4-6.0 s, while previously it raised `ArgumentError` in 0.3 s; with the letter at the start or
  absent, 0.14-0.23 s. The worst case is the same name with a zero-width character at the start (for example an
  `e` with U+0301), which `Menu.new` splits twice: 10.6-11.2 s, while previously it raised `ArgumentError` in
  5.4-5.7 s.
- `Visual#rotate` and `Visual#blit` no longer use an already destroyed visual when a `trap` handler interrupts
  them, closes the visual and then calls `decode`, `decode_loop` or `stream` (ICH-668). The `close` deferred the
  destruction, but the exit of `decode`, `decode_loop` and `stream`, which raise `ClosedError`, called
  `ncvisual_destroy` at once: `rotate` then wrote the pixels to freed memory. Now the destruction happens at the
  exit of the outermost operation. Outside another operation in the same thread, a `close` during `decode`,
  `decode_loop` or `stream` destroys the visual at their return, as before.
- `Plane#rotate_cw` and `#rotate_ccw` no longer corrupt memory when a child's resize callback resizes the plane
  during the rotation (ICH-637). The 3.0.17 C copies the cells with the temporary plane's dimensions
  (`fill.c:448-451`): a `Plane#resize` from the callback shrank the framebuffer and the copy wrote past the heap
  (SIGSEGV, "malloc: top chunk is corrupt"). Now a `resize`, `resize_region` or `resize_maximize` on the plane
  being rotated raises `PlaneError`; the C receives -1 and skips the copy, and the error exits the method that
  started the rotation. The `:maximize` resizecb too, which now goes through a Ruby trampoline, and a second
  `rotate_cw`/`rotate_ccw` on the same plane raise `PlaneError`. A callback that catches the error lets the
  rotation complete. A `:pixel` blit on the plane being rotated stays outside the check (ICH-681).
- `Notcurses::UI::LogView`: finished lines too keep at most `max_line_bytes:` bytes (default 65,536), the last ones of
  the text after the last "\r", starting from a UTF-8 character start (ICH-596). Previously the limit applied only
  to the unfinished line: with `Subprocess` a finished line went over it by one chunk (300,000 bytes without "\n",
  then "\n", gave a line of 70,624 bytes), and a line finished in a single `append` stayed whole
  (`append("y" * 10_000_000 + "\n")` kept 10 MB). Every kept line now has its own bytes: previously a line shortened
  by the limit or by "\r" could retain the whole chunk it came from (two 2000-byte lines, cut by 4 MB chunks, kept
  12 MB). Memory of the lines in the worst case: `max_lines` lines of `max_line_bytes` bytes, 62.5 MiB with the
  defaults. The keyword was called `max_partial_bytes:`, never shipped in a release.
- On Kitty a text with an Indian conjunct ("क्ष", "नमस्ते") stays aligned if the application passes it through
  `Notcurses.break_conjuncts` (ICH-590). Kitty 0.51 draws the conjunct 1 column wide, even when the consonant
  arrives with a later write, while notcurses 3.0.17 and Ghostty 1.4 count it 2 wide: the text after shifted left
  and a later write left old characters on the screen (`"क्षab|"`, then `"X"` in column 3, showed `"क्षabX"`).
  The wrapper does not change the text on its own: the YARD of `Plane#putstr`, `Cell`, `Notcurses.strwidth` and
  `Reader#write` refers to the method, and the method's YARD lists the cases that remain misaligned.
- `Direct#stream` and `Visual.from_plane` call the block outside the wrapper operations (ICH-541). Previously a
  Fiber suspended in the block, for example an external Enumerator left halfway through on `Direct#stream`, kept
  an operation in progress forever: `close` and the `at_exit` hook did not stop notcurses, the terminal stayed not
  restored and a new init raised `InitError`. Now `close` stops at once, and resuming the Enumerator raises
  `ClosedError`. A `close` during the block of `Direct#stream` also changes (from the block, from a `trap` handler
  or from another thread): it stops notcurses at once, no longer at the return of `stream`. The limitation remains
  for a Fiber suspended in the block of a callback called by the C (`Visual#stream`, resize callback): the stop
  stays waiting until the Fiber resumes, because after the block the C still uses the context.
- `Plane#close`, `Plane#family_destroy` and `Widget#close` (with the subclasses) called from a `trap` handler that
  interrupted a wrapper operation no longer destroy the object while the operation uses it (ICH-540). Previously
  the interrupted C function ran on freed memory: for example a `Plane#close` from the handler during a `putstr`
  on the same plane terminated the process with SIGSEGV. Now the destruction happens at the end of the interrupted
  operation: until then the object stays open (a `render` in the handler still draws it), and a destruction error
  exits the interrupted operation. `Context#drop_planes` called from the same handler raises `ContextError` and
  destroys nothing: the handler can record the request, and the main code call `drop_planes` afterwards. Outside
  `trap` handlers the close stays immediate. For this reason every method of `Tabbed`, `Tree` and `Reel` that uses
  the widget is a single operation: a Fiber suspended in the block of a `Reel` tablet defers the context stop until
  it resumes, as in the block of a callback called by the C.
- `Plane#base` reads a base cell with an EGC longer than 4 bytes even when the plane's egcpool is full (ICH-592).
  `ncplane_base` copies the base's EGC into the pool, and with the pool full `base` raised `PlaneError`
  ("ncplane_base fallita (-1)") even if the base was correct. Now, when the copy does not fit, the wrapper reads
  the base from the plane's private fields, without copying. With a notcurses version other than 3.0.17 it still
  uses `ncplane_base`, and the error message names the egcpool.
- `Plane#putstr`, `#putegc` and `#puttext` that fail because the egcpool has no space for an EGC longer than 4 bytes
  leave the destination glyph as it was even with the pool almost full (ICH-591). The wrapper put the glyph back
  with two copies in the pool, and when the glyph was in turn a long EGC the second copy could fail to fit: for
  example, with a 3 MB glyph and the pool at 15 MB, a 6 MB write over the glyph erased it. Now the restore uses a
  single copy, which fits in the space left free by the glyph. With a 2-column-wide EGC that does not fit, the
  restore also emptied the cell to the left of the glyph, that is the last of the row above in column 0; in cell
  (0, 0) it wrote outside the plane and could terminate the process. The C leaves in the destination cell the width
  of the EGC it did not write: now the wrapper empties the cell before the restore. A failed write on an empty cell
  no longer writes into the cell a copy of the base cell, which did not follow changes of the base.
- `Notcurses::FFI.free` frees memory with the process's allocator (ICH-483). Previously it was glibc's `free`,
  which ffi looks up with `dlsym()` in libc: with an allocator loaded with `LD_PRELOAD` (jemalloc, tcmalloc,
  `libc_malloc_debug`) it freed memory of another allocator and could terminate the process. It happened in
  `FFI.ncplane_putwegc` and `FFI.ncplane_putwegc_yx`, which free the string from `ncwcsrtombs`, and for those
  freeing with `FFI.free` the ALLOC memory of the FFI layer. Now `FFI.free` is `ncpalette_free` of
  libnotcurses-core, which executes only `free(p)`. The wrapper had not used `FFI.free` since the fix of ICH-449.
- `Plane#puttext` runs all the text checks before writing the first line (ICH-227). Previously it checked each
  line just before writing it, and for Ruby those checks are waits: in the block of an `FdPlane` or a
  `Subprocess`, `close` could stop `puttext` between one line and the next and leave the text half written. It
  happened on every Ruby version: on Ruby 3.4 and 4.0 with long lines of accented letters, on Ruby 3.1 with
  combining marks, flags and ZWJ sequences. Now, like `Plane#putstr`, `puttext` writes the whole text or does not
  write it. Exceptions are the scrolling stdplane and a plane with autogrow when the Ruby resize callback of one
  of its children waits: that wait belongs to the block, and there `close` stops the writing. A text that
  `puttext` rejects for a zero-width character at the start of a line, or for a line that when written is wider
  than the plane, no longer leaves the previous lines written. The width that the plane has at the call applies:
  `puttext` rejects that line even if a resize callback would widen the plane during the write, whereas
  previously in that case it wrote it. The YARD of `FdPlane` no longer gives the limit for Ruby 3.1 only and
  says how to write the text in every case: `Thread.handle_interrupt(Object => :never)` around the write, in
  the block. Inside that mask `close` also waits for a resize callback that waits.
- `Container#close` closes every child even when closing a child raises, and `Component#close` closes the
  children even when the redraw of the component that takes the focus raises (ICH-459). Previously the remaining
  children stayed open and registered in the App, and a later `close` on them raised `ClosedError`. Now `close`
  re-raises the first exception after closing everything, even with an `Interrupt` or a `SystemExit`.
- On a narrow area `Dialog` keeps all buttons visible as long as the row has one column per button
  (ICH-460). With label weights (ICH-293) the button with the shortest label could stay at 0 columns: with
  `%w[No Yes]` at 4 columns `No` hid itself, the focus moved to `Yes` and stayed there even after the area
  became wide again. Now a button at 0 columns takes one column from the widest button. On a wide area the
  division does not change, and the other containers divide the space as before.
- When nobody has the focus, the App gives it to a component that becomes visible after a resize or after
  closing a component (ICH-461). Previously the focus remained unassigned until a Tab in three cases: a `Dialog`
  opened on a small terminal after the resize that shows the buttons (Enter did not reach the buttons), a
  component created hidden, and a hidden sibling that receives the space of the component with the focus that
  closes. The focus goes to the component that had lost it, if it is visible again, otherwise to the first
  visible candidate: also after a component that takes all the space and then closes. An explicit `focus(nil)`
  remains after layouts and resizes. In the `Dialog` that opens it does not apply, and now it returns when the
  dialog closes, as the YARD of `Dialog` says; previously the focus went to the first focusable component.
- The YARD example of `Notcurses::UI::App` prints the text after the `Context.open` block, like the README
  example (ICH-473). Inside the block the line ended up on the alternate screen, and closing cleared it.
- In `Menu` mouse clicks find the items in the cells where they are drawn, and a click on a separator no longer
  removes the selection (ICH-219). Notcurses 3.0.17 does not initialize the `disabled` flag of separators
  (`menu.c:172-175`) and reads it on click (`menu.c:722`): according to the memory content the separator became
  the selected item and `Menu#selected` returned `nil`. For a section after `:right` with a name longer than the
  items, and for a left section shifted because it did not fit the plane, the C looks for the click in columns
  different from those of the drawn box (`menu.c:471-475` against `657-664`): with a name 14 wide and items 4
  wide the gap was 10 columns, and `Menu#offer_input` selected the item with a click in the void and not with a
  click on the item. Now `Menu#mouse_selected` and `Menu#offer_input` compute the box in Ruby as the C draws it.
  A click on a separator, on a disabled item or outside the items changes nothing, and `offer_input` returns
  `false`. `offer_input` selects the item with `ncmenu_nextitem`: after a resize that narrows the plane the C
  can look for the click in a column outside the plane (`menu.c:657-664`, `715-717`). If after the resize the
  open section no longer fits the plane, notcurses does not draw it and clicks do not find items. The wrapper no
  longer calls `ncmenu_mouse_selected`.
- In `Tree` the item with the focus stays in the right row even with items of different heights (ICH-221). In
  notcurses 3.0.17 `nctree_prev` subtracts from the focus row the height of the item that loses it instead of
  that of the item that takes it (`tree.c:349-361`): at each `prev` empty rows remained at the top and the items
  moved down. `nctree_next` stops the row at the last one of the plane (`tree.c:396-408`): an item of several
  rows that took the focus at the bottom showed only the first row. Now the wrapper chooses the row: the item
  with the focus stays where it was in the last drawing and, if it does not fit whole there, the tree scrolls
  only as much as needed; an item that was not drawn enters from the bottom or from the top; above the first
  item no empty rows remain; at the bottom no empty rows remain if above there are hidden or cut items, for
  example after `add` or `delete`. As long as all the items fit the plane, each item sits in the row given by
  the heights of the items above. The drawing block receives for the item with the focus a plane as tall as the
  tree. If a drawing leaves empty rows at the top, for example when the item that loses the focus shortens,
  `Tree#redraw` draws again, as long as any remain, and calls the block more than once for the visible items.
- The header of `Tabbed` follows the resize of the widget plane (ICH-220). In notcurses 3.0.17
  `nctabbed_redraw` asks for the header a resize to -1 rows, which fails without an error (`tabbed.c:35`, `39`):
  after a wider plane the names stayed cut at the old width, after a narrower plane they went out of the plane.
  With `bottom: true` the header was on the second-to-last row, above the last row of the content (`tabbed.c:37`,
  `191`). Now `Tabbed#redraw` brings the header to the width of the plane and, with `bottom: true`, onto the
  last row, also right after `Tabbed.new`; without tabs it also resizes the content, which the C in that case
  does not touch. After a resize of the plane it is enough to call `redraw`.
  `Tabbed#ensure_selected_header_visible` uses the new width also before `redraw`. If the plane has been reduced
  to fewer than 2 rows `redraw` raises `WidgetError` and leaves header and content as they are.
- A plane that has scrolled keeps the rows in the visible order when it is duplicated, resized, rotated, merged
  or faded (ICH-214). After the first scroll notcurses 3.0.17 keeps the rows in a circular buffer (`logrow`,
  `notcurses.c:1777`) and in those operations ignores it or leaves it stale: `Plane#duplicate` put the last row
  at the top, `Plane#resize` with more rows left empty rows in the middle and with fewer rows lost one, a resize
  that changed the columns, `Plane#rotate_cw`, `#rotate_ccw` and `#merge_down` on the destination plane rotated
  the rows, `FadeContext` (hence `Plane#fadeout`, `#fadein` and `#pulse`) applied the colors to the wrong row,
  and autogrow turned on after a scroll lost one row at the first growth. Now `duplicate`, `resize`,
  `resize_region`, `resize_maximize`, `resize_marginalized`, `autogrow=`, the rotations, `merge_down` and
  `FadeContext` are fixed; `duplicate`, `merge_down` and `FadeContext` also on the stdplane. The wrapper writes
  only two integers in the private fields of the plane, `logrow` and the cursor column, and only with library
  3.0.17. Before a resize, and when turning on autogrow, it straightens the rows with two C resizes, the first
  with one extra column: on a plane that has scrolled the resize callbacks of the children run two extra times
  and see that width, with the rows already straight. A cursor stopped at the end of a row stays at the end of
  the row. If a callback scrolls the plane during the second resize, the wrapper repeats the two resizes only
  once: with a callback that scrolls the plane at every resize the bug remains. A `trap` handler that writes to
  the plane in those steps can write to the wrong row. If the second of the two resizes fails for lack of
  memory, the plane is left with one extra column and the method raises `PlaneError`.
  With `FadeContext` the colors stay tied to the rows in memory: if the plane scrolls after the snapshot, the new
  row takes the colors of the row that left. Limitations: the resizes that the C does by itself on a plane that
  has scrolled remain wrong (the stdplane when the terminal changes size, a child with `resize: :maximize`, a
  `:pixel` blit on an existing plane), and a plane with a bitmap is not straightened.
- `Direct#close` (and `#stop`) with `output:` to a file or to a `FILE*` no longer loses the text that C code left
  in the libc stdout buffer, for example the `printf` of a native extension with stdout on a pipe or on a file
  (ICH-560). To hide the reset of `ncdirect_stop` the wrapper makes fd 1 point to `/dev/null` during the stop
  (ICH-222), and the stop flushed that buffer with the fd already moved (`fbuf.h:321`). Now the wrapper calls
  `fflush(NULL)` before moving fd 1: the text reaches stdout, in order, and the reset still does not arrive. It
  also applies to the stop after a failed init. Limitations: if stdout rejects the write (a full non-blocking
  fd, or a signal during the write) that text is lost as before; if stdout or another libc stream is stuck, for
  example a full pipe that nobody reads, `close` waits without releasing the GVL. `fflush(NULL)` also flushes
  the streams that `Direct` does not use, for example a `FILE*` of a native extension: if one of them rejects
  the write, the libc can discard the text of its buffer (measured with glibc). The FFI layer exposes the libc
  `fflush`.
- `Direct#stream` with `blitter: :pixel` and frames of different heights has a defined outcome (ICH-567): after a
  frame as tall as the screen every following frame starts from row 0 of the screen, even if it is shorter and
  if the first frame had started from another row, both on terminals that scroll after a bitmap on the last row
  and on the others. The code does not change: the YARD now describes the outcome and the specs pin it on the
  two terminal types. It is not guaranteed that short frames return to the rows of the first one, because
  `stream` cannot know how much the screen has scrolled. The YARD also reports a bug of notcurses 3.0.17, not
  worked around: with the cursor on row 2 a frame as tall as the screen starts from row 1 (`direct.c:452-455`).
- A blit with the `:pixel` blitter onto an existing plane (`Visual#blit(plane:)` without `child:`, `Visual.blit_rgba`
  and the other `Visual.blit_*`) no longer leaves the left half of a wide glyph cut by the new right edge
  (ICH-561). After the blit the C shrinks the plane to the bitmap dimensions (`visual.c:1127`): with `漢字ab` on
  a plane 10 wide and a bitmap 3 cells wide, column 2 held the left half of `字`, and once the bitmap was removed
  an orphaned half remained. Now the wrapper empties that cell after the blit, also if the blit raises after
  shrinking the plane, with a symbolic `y:`, on a plane that has scrolled, on a plane that already has a bitmap
  and on a plane that becomes 1x1. If the resize callback of a child plane widens the plane during the blit,
  `Plane#resize`, `#resize_region` and `#resize_maximize` empty the cut half before widening. The whole glyphs
  under the bitmap stay as before (ICH-550). With a library other than 3.0.17 the left half remains: the fix
  reads the cells from the private fields.
- `Plane#qrcode` with the cursor outside (0, 0) raises `ArgumentError` before the C call, and no longer corrupts
  the heap (ICH-542). `ncplane_qrcode` of notcurses 3.0.17 uses the cursor position as an index into its own
  pixel buffer (`fill.c:612-616`): with the cursor at (0, 3) the process stopped with
  `malloc(): corrupted top size`. From every position the C still draws the code from (0, 0) of the plane. Move
  the cursor to (0, 0) before the call; for a code in another position draw it on a child plane (`create_child`
  with `y:` and `x:`). The defect showed only with notcurses compiled with libqrcodegen: the Arch Linux build has
  only the stub.
- `Notcurses::Direct` and `Notcurses::Context` with `output: nil` no longer make the operations on fd 1 of other
  threads fail with `IOError` ("stream closed in another thread"), on Ruby 3.1–3.4 (ICH-628). The wrapper closed
  the borrowed IO of fd 1 to restore the terminal on exit (ICH-576): in the init internal thread, after the
  return of `new`, or during `new` with stdout on a pipe or on a file. On those versions `IO#close` interrupts
  whoever uses the same fd number, even if the fd stays open: a write on `$stdout` right after `new` failed, on
  the terminal always with Ruby 3.4 and almost always with Ruby 3.1 and `$stdout.sync = true`. Now the wrapper
  does not close that IO; the IOs it actually opens (`output:` equal to a path, `/dev/tty`) are closed as before.
- `Notcurses::Direct#close` no longer makes the writes on `$stdout` of other threads fail with `IOError` ("stream
  closed in another thread"), on Ruby 3.1–3.4 (ICH-630). When stdout is not the output (for example with
  `output:` to a file), during the stop the wrapper moves fd 1 to `/dev/null` and then puts it back (ICH-222),
  and it did so with `IO#reopen`: on those versions `IO#reopen` interrupts whoever waits on the same fd number.
  With stdout on a full pipe the waiting write failed at every `close`, on Ruby 3.1 and 3.4. Now the wrapper
  moves fd 1 with the libc `dup2`, which Ruby does not see. The text written during the stop is lost, as before.
  If restoring fd 1 fails, `close` raises `SystemCallError` and frees the registry anyway: previously it stayed
  busy, and every later `Direct.open` raised `InitError`.
- `Notcurses::Direct` with `output: nil` no longer loses text on a slow terminal when stdout and stdin come from
  the same `open`, as in a normal terminal (ICH-610). notcurses puts stdin in `O_NONBLOCK`, and the flag also
  applied to stdout: a `putstr` of 64 KB at 100 KB/s raised `DirectError` with 11–30 KB received. Now the
  wrapper reopens the stdout terminal with an `open` of its own (`/proc/self/fd/1`, Linux only) and closes it in
  `close`; if it cannot (tty of another user after `su`, socket, macOS) it turns off `O_NONBLOCK` on fd 1 until
  `close`, also on the fd 0 that shares it (on macOS not tested). The long write now waits for the terminal
  (about 500 ms for 64 KB at 100 KB/s) holding the GVL. This changes the behaviour: with the reopened terminal
  the text of `Direct` no longer goes through the libc stdout, and a `$stdout.reopen` after the init no longer
  moves the output of `Direct`; in that case `close` moves fd 1 to `/dev/null` during the stop, as with a file
  output.
- `Notcurses::UI::LogView`: the unfinished line has a byte limit, `max_line_bytes:` of `LogView.new` (default
  65,536, minimum 4); beyond the limit the oldest bytes come out, starting from a UTF-8 character start
  (ICH-230). Previously a producer without "\n" made the line grow without limit, and every `append` cost more:
  4.7 s for the first MiB in 4 KiB chunks, 14 s for the second; now about 0.6 s per MiB. "\r" replaces the line,
  also in a finished line: the last non-empty piece remains, so "10%\r20%\r30%" shows "30%" instead of
  "10%?20%?30%". Trailing "\r" do not delete anything: "\r\n" still means "\n".
- `Notcurses::UI`: `Label`, `Button`, `TextInput`, `ListView`, `Dialog` and the title of `Container` check the
  text also with the notcurses rules: a grapheme that notcurses 3.0.17 splits with a 0-wide piece, like the keycap
  "1️⃣", raises `ArgumentError` at creation and in the setters, with a message that names the grapheme; in
  `TextInput` the key that would complete it is not inserted (ICH-232). Previously the check passed and the
  drawing wrote "?". `LogView`, which shows raw bytes, still shows it as "?", and so does a long EGC without
  space in the egcpool, instead of raising `PlaneError`.
- `Cell`: with a grapheme that notcurses 3.0.17 splits into several characters (flags, Devanagari conjuncts,
  hangul with the jamo L, V and T, keycaps) the writes with one cell raise `CellError` with the pieces and with
  what to use: `Plane#putstr` for conjuncts and flags, the composed form
  (`String#unicode_normalize(:nfc)`) for hangul (ICH-217). Previously the message said only "notcurses non
  accetta ... come un solo carattere". `Plane#set_base` with one of those graphemes raises `CellError`:
  previously it silently kept the first piece (for example "🇮" of "🇮🇹"). `Cell.new` does not change: it checks
  with the Ruby rules, because without a plane it does not know how notcurses splits the grapheme. The YARD of
  `Cell` lists the cases.
- `Plane#putstr`, `#putegc` and `#puttext`: with the plane egcpool full (16 MiB) an EGC longer than 4 bytes
  raises `PlaneError` with a message that names the egcpool and the EGC (ICH-533). notcurses writes the EGCs that
  fit and stops there; the glyph where it stops (which the C empties before failing) and the cursor return as
  they were, so a single EGC that does not fit leaves the plane as it was. An EGC that overwrites cells with
  long EGCs fits if the C, which first frees those cells, finds space. Previously an EGC with combining marks
  raised `ArgumentError` ("notcurses non accetta"), like an invalid text, even when the C would have written it;
  without combining marks `putstr` and `puttext` raised `PlaneError` without naming the pool, and `putegc`
  `CellError` ("divide in più caratteri"). The zero-width character check, which loads the pieces with
  `nccell_load`, uses a temporary plane when the pool is full. The error messages show only the beginning and
  the bytes of a long EGC.
- `Plane#putc`, `#hline`, `#vline`, `#box`, `#perimeter`, `#polyfill`, `#gradient` and `#set_base`: when the plane
  egcpool (16 MiB) has no space for an EGC longer than 4 bytes, or for the copies that the C makes of it (one for
  the temporary cell, one for the line, one per written cell), they raise `PlaneError` with a message that names
  the egcpool, and the plane, the base cell and the cursor remain as they were (ICH-582). Before writing the
  wrapper tries it on a copy of the plane (`ncplane_dup`). Previously the writes with a `Cell` raised `CellError`
  ("notcurses non accetta ... come un solo carattere"), as if the cell were invalid, with the whole EGC in the
  message, and `hline`, `vline` and `box` moved the cursor; with the pool almost full the C changed the plane
  before failing: cells written halfway, the destination cell emptied, the base lost, and lines and box left
  their working copy in the pool until `erase`. `set_base` with a flag followed by combining marks silently kept
  the first indicator: now it raises `CellError`, as with an empty pool; also U+2028 and U+2029, which the C
  truncated to a broken byte in the base, raise `CellError`. The cells that notcurses really splits (flags,
  keycaps) still raise `CellError`. The error messages show only the beginning and the bytes of a long EGC.
- A lone regional indicator (a grapheme cluster with a single indicator, U+1F1E6..U+1F1FF) raises `ArgumentError`
  in `Cell.new`, `Plane#putstr`, `#putegc`, `#puttext`, `#printf`, `#set_base`, `#gradient` and in the text of
  `Notcurses::UI` components (ICH-586). notcurses 3.0.17 counts it 1 column wide, while Ghostty 1.4 and Kitty
  0.51 draw it 2 wide: the text after it shifted and the following writes left old characters on the screen. A
  flag (two indicators) is written as before: notcurses, Ghostty and Kitty count it 2 wide. The `CellError`
  message for a flag in a `Cell` no longer says that many terminals draw it wider: only a terminal that does not
  group graphemes does, like libghostty-vt without mode 2027.
- `Reader#offer_input`: Backspace, Ctrl+U and Ctrl+W also delete the character of column 0, ASCII or wide glyph
  (ICH-218). Previously the character remained, because the C deletes by writing `""` and in column 0 the write
  fails (`notcurses.c:1883`); the next character overwrote it. Ctrl+W still stops, as in the C, on a separator
  in column 0 (for example a space). With `cursor: false` a reader no longer leaves the terminal cursor on:
  after every redraw, which the C does by turning the cursor on in the field, the wrapper restores the state of
  the last call to `Context#cursor_enable` (including the position) or `#cursor_disable`. Without a tty the C
  does not turn off the cursor. With `cursor: true` the reader shows the cursor in the field, as before.
- `Reader#offer_input`: after Backspace, Ctrl+U and Ctrl+W the right halves of the wide glyphs left in the view
  have the width of the glyph again, and `reader.plane.at` on those cells returns the glyph (ICH-484). Previously
  the redraw of the C, which does not compare the width of the cells (`internal.h:1510-1523`), left them 0 wide,
  and `plane.at` returned an empty cell. `Reader#contents` was already correct.
- `Reader#offer_input`: Backspace after a wide glyph moves the cursor to the first column of the glyph, in the
  view, in the hidden copy and, with `cursor: true`, in the terminal (ICH-581). Previously the C deleted the two
  halves of the glyph but left the cursors on the right half column (`reader.c:263-265`): the write after left a
  hole in the row (`"a漢"`, Backspace, `"c"`: cells `a`, empty, `c`) and `contents` did not show it. It also
  applies on rows below the first one.
- `Reader` with `cursor: false`: after a reader with `cursor: true` it sets the terminal cursor again as the last
  call to `Context#cursor_enable` (with the position) or `#cursor_disable` asked, or hidden if there were none
  (ICH-580). Previously the reader with `cursor: true` made the cursor state unknown, and the readers with
  `cursor: false` did nothing: the cursor stayed on in the field even after `Context#cursor_disable`. Now
  `Context` keeps separate the state asked by the application and the known state of the C cursor, which only
  serves to make `#cursor_disable` idempotent (which still tolerates a cursor already hidden by the closing of a
  reader with `cursor: true`). With a reader with `cursor: true` and one with `cursor: false` open together, the
  last operation decides. The readers with `cursor: true` do not change.
- `Context.new` and `Direct.new`: when the init rollback raises (for example a stop error), the caller receives
  the exception for which `new` gave up: the `Interrupt` of Ctrl-C, the exception of a `Thread#raise` or the
  `InitError` of a NULL init (ICH-577). Previously the rollback error replaced it, and a `rescue Interrupt`
  around `new` no longer triggered. The rollback error is discarded, without writing to stderr; registry,
  output `FILE*` and `TERM` go back in place as before.
- `Context.new` and `Direct.new` with a terminal that never answers the init queries: SIGTERM, a Ctrl-C or two
  Ctrl-C close the process in about 2 seconds (ICH-576). Previously the process stayed alive, and only SIGKILL
  closed it: the C waits for the answer without a timeout (`pthread_cond_wait`, `in.c:2924-2925`), `new` waited
  for the init thread, and on exit Ruby waited for the same thread. Now, after a signal or an `exit` (also from a
  signal `trap` handler), `new` waits at most 2 seconds and then exits with the signal exception or the
  `SystemExit`; if the process exits with the init still stuck, the wrapper `at_exit` hook closes it without
  waiting for the other threads, with death by the signal (or the `exit` status). Before exiting it restores the
  terminal as the init found it: echo and canonical mode, `O_NONBLOCK` of fd 0, the kitty keyboard and
  (`Context`) the alternate screen. With a terminal that answers within 2 seconds nothing changes; beyond that,
  a single Ctrl-C behaves as the second one did before (`new` exits, and the context stays registered until the
  answer).
- `Direct#stream` with the `:pixel` blitter redraws every frame on the rows of the first one also at the bottom
  of the screen (ICH-458). Previously a frame shorter than the screen could end up on the last row (for example
  with the cursor at the bottom: the C moves up a frame that does not fit below the cursor, `direct.c:442-448`);
  the C then sent a CUP to the row below the screen (`direct.c:607-613`), and on a terminal that does not scroll
  the screen after a bitmap on the last row the frames after the first started one row higher: the last row of
  the first frame stayed visible. Now, on terminals with pixel graphics, before every frame `stream` makes room
  below the cursor: the cursor goes down as many rows as the frame has (the screen scrolls if needed) and goes
  back up. The frame starts from the cursor row and does not end on the last row: one free row remains below,
  and the outcome is the same on terminals that scroll the screen after a bitmap on the last row and on those
  that do not (the cursor position does not distinguish them: for this reason `stream` cannot leave a frame on
  the last row). `Direct#render_image` and `Frame#raster` do not change: there a frame that does not fit below
  the cursor still ends up on the last row. The cost is a few bytes per frame (one VT character per row and one
  CUU), without other queries to the terminal. A frame as tall as the screen starts from row 0 as before, and
  on terminals that scroll after a bitmap on the last row the screen still scrolls by one row at every frame.
  With cell blitters, and with `:pixel` on a terminal without pixel graphics, the output does not change. The
  stream must be started with the cursor at the start of a row: with `align: :left` the first frame starts from
  the cursor column and the following ones from column 0; at the bottom of the screen previously the C, moving
  up the first frame, brought it back to column 0. If the cursor does not move to make room for the frame or
  does not go back up over the previous frame, `stream` raises `DirectError`.
- `Direct#close` (and `#stop`) with `output:` to a file or to a `FILE*` no longer writes the reset of
  `ncdirect_stop` (`\e[39;49m\e(B\e[m`) on the process stdout (ICH-222, `direct.c:841`): during the stop fd 1
  points to `/dev/null`, then returns as it was, also with fd 1 closed at startup or with `FD_CLOEXEC`, and with
  Ruby `$stdout` closed or without `flush`. Another thread that writes on stdout during the stop loses that
  output; a child process created by another thread during the stop inherits fd 1 on `/dev/null`. If fd 1 cannot
  be moved (for example without free descriptors) the reset reaches stdout as before. An fd 1 opened read-only is
  not moved: if the terminal has a reset the C cannot write it and `close` raises `DirectError`, as before.
  `Direct::Frame#close` still does not free the frame memory: in 3.0.17 there is no safe free (`free_plane` is
  not exported, `ncplane_destroy` crashes on a `Direct` plane); the YARD explains the reason.
- `Plane#qrcode` over a half of a wide glyph no longer leaves the other half orphaned (ICH-488): the C draws the
  code with the `:half` blitter, which writes each cell by itself, like the blits of ICH-486. Checked on a build
  of notcurses 3.0.17 with libqrcodegen: a code from the cursor at (0, 0) that covers the left half left the
  right half, and a later wide write erased the first cell of the row below. Now the other half becomes an empty
  cell. On the build without qrcodegen (the Arch Linux one) the spec is skipped.
- `Visual.from_palidx` now gives the pixels the palette colors and `Visual#rotate` at multiples of π/2 no longer
  loses pixels (ICH-223):
  `ncvisual_from_palidx` of 3.0.17 ignores the palette, and `ncvisual_rotate` loses the first row and the first
  column (it compares with `>` instead of `>=`, visual.c:746, even at 0 radians) and, with different transparent
  borders on the sides, also opaque pixels (it rotates the box of opaque pixels around its center and the pixels
  around the image center, visual.c:658-705: a 4x4 with 4 opaque pixels at the bottom right became a 2x2 with no
  opaque pixels). `from_palidx` builds the RGBA pixels in Ruby (channel RGB, alpha 0 if `:transparent` otherwise
  255, white for the default color) and creates the visual as `from_rgba`; an index >= `palette.size` still
  raises `VisualError`, and a palette entry with a palette index (`Channel.palindex`), which has no RGB color,
  raises `ArgumentError` (ICH-551). `rotate` repeats in Ruby the C algorithm with the two fixes, without changing
  the visual pointer: the cost is proportional to the area (pixels read and written in a block by ICH-554, in
  the "Changed" section). An asynchronous exception (for example `Thread#raise`) arrives after the pixel write:
  the visual is either fully rotated or as it was.
- `Visual.blit_rgba`, `.blit_bgrx`, `.blit_rgb_loose`, `.blit_rgb_packed` and `Visual#blit` on an existing plane
  over a half of a wide glyph no longer leave the other half orphaned (ICH-486): the C writes each cell by
  itself, and a later wide write near the orphaned right half erased the first cell of the row below (on the
  last row it wrote outside the framebuffer). Now the other half becomes an empty cell, as in the fills of
  ICH-450, with every cell blitter. The check reads only the glyphs across the sides of the blit rectangle,
  which the wrapper computes with `ncvisual_geom` (ICH-549): the cost is proportional to the blit rows, not to
  the plane area. With `:braille`, which does not touch cells with only transparent pixels, it also reads the
  glyphs inside the rectangle. With a blitter that becomes `:pixel` the C does not write cells and the wrapper
  does not run the check (ICH-550): the wide glyphs under the bitmap stay whole.
- A `trap` handler that closes the context or the `Direct` and then returns to the interrupted code no longer makes C
  use an already freed pointer (ICH-464). The signal could arrive between `to_ptr` and the C call, or between two C
  calls with the same pointer (for example `ncpile_render` and `ncpile_rasterize` inside `Context#render`: 37 crashes
  in 80 runs). Now every wrapper method that uses a C pointer runs inside `Notcurses::Guard.run` (349 methods in 16
  files): `close` immediately marks the context closed and defers the stop to the end of the interrupted operation,
  and the next call raises `ClosedError`. A `close` while waiting in `Context#get`, `#getvec` or `Direct#get` raises
  `ClosedError` instead of `Errno::EBADF`. `Context#close` inside a callback called by C (for example from a `trap`
  handler during the block of `Visual#stream` or a resize callback) no longer raises `ContextError`: the stop happens
  at the end of the operation. `Visual#close` from a `trap` handler also defers `ncvisual_destroy` to the end of the
  interrupted operation (for example `Visual#dims`); operations in progress in other threads do not defer it. An
  asynchronous exception (a second Ctrl+C) inside `close` before the stop, even on the return of a C method, no
  longer loses it: a later `close` or the `at_exit` hook runs it once. The same holds for `ncvisual_destroy`: a later
  `Visual#close` or the context close runs it. A static check and an audit in the suite (`to_ptr` outside the guard)
  keep the coverage complete. Two limitations remain documented: closing a plane or a widget from a `trap` handler is
  not deferred (ICH-540), and a Fiber suspended inside an operation keeps the stop
  waiting (ICH-541).
- Closing the context, the `Direct` or a `Visual` while another thread is inside `Visual#decode`, `#decode_loop`,
  `#stream`, `Visual.from_file`, `Direct#render_frame` or `Direct#stream` no longer frees the memory that C is using
  (ICH-475). Previously the `at_exit` hook or a `close` from another thread during the C call without the GVL gave
  SIGSEGV, SIGABRT or a hang (`Visual#stream` on exit: 30 crashes in 30). Now `close` immediately marks the object
  closed (new calls raise `ClosedError`) and defers the physical close to the end of the operation in progress, in
  its thread (`Notcurses::Guard`, `@api private`). `decode`, `decode_loop` and `from_file` do not use the context in
  C: the context stops immediately and the visual is destroyed when the read returns; `from_file` raises
  `ClosedError` and destroys the visual just created. `Visual#stream` and `Direct#stream` stop at the next frame.
  `Visual#stream` without a block does in Ruby the work of `ncvisual_simple_streamer` (render and wait until the
  frame), to check the close at every frame. `Direct#stream` rereads the pointer at every frame. A `Visual#close`
  from another thread during the block of `stream` no longer raises `VisualError`: the callback check for
  `Visual#close` applies only in the callback thread.
- After an `EventLoop#run` that exited with `:interrupt` for the kitty Ctrl+C (`\e[99;5u`) or the xterm Ctrl+C with
  modifyOtherKeys (`\e[27;5;99~`), a `run(no_linesigs: true)` no longer delivers that Ctrl+C to `on_key` (ICH-455).
  notcurses raised the signal and also put the key in the queue, and `run` exited before reading it. Now the input
  thread of `run` reads the key before raising the signal: only the following keys remain, and they arrive at the next
  `run`. Also the repeat and release of a held Ctrl+C stay out of later `run` calls, even of another `EventLoop` or
  `App` on the same context, after the press of another signal key and when the user releases Ctrl before the key
  (ICH-537): the context remembers every signal key held until its release (`Context#held_signal_keys`, new,
  `@api private`).
- `EventLoop#run` follows the terminal's ISIG also for kitty signal keys after an `stty` (ICH-454). notcurses decides
  whether to raise the signal from its own flag, which `stty` does not change: after `stty -isig` a
  `run(no_linesigs: true)` exited with `:interrupt` instead of delivering Ctrl+C to `on_key`, and after
  `Context#linesigs_disable` and `stty isig` Ctrl+C did nothing. Now `run` turns off the notcurses flag at startup, if
  it is on, even with ISIG already off, and decides only from ISIG. The wrapper keeps the state of the flag
  (`Context#linesigs_flag?`, new, `@api private`): `run` no longer calls `linesigs_disable` with the flag already
  off, which with `loglevel: :warning` wrote "linedisc signals already disabled" at every `run` after the first
  (ICH-538). With the flag already off `run(no_linesigs: true)` turns off only ISIG (`Context#isig_disable`, new,
  `@api private`).
- `EventLoop#run` raises a single signal for each press of kitty Ctrl+C, Ctrl+Z and Ctrl+\ (ICH-456). notcurses raised
  it also for the repeat and release of the key, even after the end of `run`: a Ctrl+C interrupted twice. Now at
  startup `run` removes the task from notcurses (`Context#linesigs_disable`) and restores ISIG as it was
  (`Context#isig_enable`, new, `@api private`). During `run` a context input thread (`InputReader`,
  `Context#input_reader_start` and `#input_reader_stop`, new, `@api private`) reads the keys as they arrive and
  raises the signal on the press, immediately even while a handler, a timer or a `post` block occupies the loop, and
  also for Ctrl+C with CapsLock or NumLock (ICH-536); the repeat and release raise nothing. The thread reads the
  notcurses queue in chunks (`notcurses_getvec`, which notcurses allows in parallel with the render) and keeps it
  empty: a burst of 10000 keys with the loop busy, with the machine unloaded, no longer loses the Ctrl+C that
  follows. During `run` `Context#get` and `#getvec` read the events of the thread, and `Key::EOF` remains available
  at every read, as in notcurses. A second Ctrl+C while `run` cleans up arrives at the end of the cleanup (`run`
  raises `Interrupt`); also on Ruby 3.1, 3.2 and 3.3, where the Interrupt of a signal is not deferred, because the
  cleanup restarts and finishes (on these versions a window remains: see "Known limitations", ICH-539). Limitations:
  the thread needs the GVL, so a handler that holds it delays the signal (with more than 8192 keys in the meantime
  notcurses also discards Ctrl+C); notcurses delivers the events more slowly than it queues them: in the tests, with
  the machine unloaded, 10000 keys at once lose nothing; with other processes occupying the CPU even the Ctrl+C after
  10000 keys was lost, rarely, and with 20000-50000 keys, under load, in about one run out of six. During `run` to
  wait for a key you need `Context#get` with a timeout, not `Context#inputready_fd`; after `run` the descriptor does
  not report the events already read by the thread, and before waiting on it you need `Context#get(timeout: 0)`.
  After `run` the notcurses flag remains off: outside `run` a kitty Ctrl+C raises no signals and arrives at the next
  `run`; `Context#linesigs_enable` gives the task back to notcurses. With a context that discards input
  (`drain_input: true`) `run` does not read the keys and the task remains with notcurses. Without a terminal (input
  from a pipe) notcurses does not turn off the flag, and the limitation remains.
- `Plane#merge_down` no longer covers the glyph that in `src` follows an orphaned left half of a wide glyph (ICH-532).
  The wrapper rewrote the left half as a whole glyph, and the glyph after disappeared from `dst`. Now, during the
  merge, the wrapper changes the orphaned half into a space with the same styles and colors (`src` returns as it was
  afterwards): `dst` shows the space and the glyph of `src`, even wide or of more than 4 bytes, with the colors
  composed as in the other cells. If the glyph does not fit in the egcpool of `dst`, the merge fails with
  `PlaneError` and `dst` does not change.
- `Plane#rotate_cw`, `#rotate_ccw` and `#resize_region` (which preserves nothing) no longer lose the base cell with
  the egcpool full (ICH-531). During the C call the wrapper released the EGC of the base from the pool, and C could
  use that space: after the call the base found no room, became empty and the error of `ncplane_set_base` hid the
  error of C. Now the EGC stays in the pool during the call. If C rejects the rotation, the base remains as it was
  and the method raises the error of C. If C does the resize, the base returns before the first Ruby resize callback
  of a child: a callback that fills the pool sees its writes fail, not the base.
- `Plane#contents` reads EGCs of more than 4 bytes even with the egcpool of the plane full (ICH-490).
  `ncplane_at_yx_cell` copies the EGC into the pool (16 MiB) and fails when there is no space: `contents` raised
  `PlaneError` with the content intact. Now it reads those cells with `ncplane_at_yx`, which does not use the pool,
  as `Plane#at`. A plane with a bitmap still raises `PlaneError`.
- `Plane#at` raises `PlaneError` on a plane with a bitmap (sixel or Kitty) instead of going to SIGSEGV (ICH-493).
  With Kitty C frees the sprixel sequence after drawing and `ncplane_at_yx` does `strdup(NULL)`. The same holds for
  sixel, where `at` returned the escape sequence: like `Plane#contents`, a plane with a bitmap is not read cell by
  cell.
- `Plane#resize_region` without a preserved region (`keep_rows: 0`), `#rotate_cw` and `#rotate_ccw` no longer leave
  the base cell on a freed egcpool (ICH-489). notcurses empties the pool when the resize preserves nothing, but the
  base cell keeps its offset: with an EGC of more than 4 bytes (for example `👍🏽`) `Plane#base` went to SIGSEGV. The
  wrapper puts back the same base cell (EGC, styles and channels) after the resize.
- `Plane#merge_down` no longer leaves in `dst` a broken cell after an orphaned left half of a wide glyph in `src`
  (ICH-530). notcurses leaves the cell on the right with `gcluster` 0 and the width of the cell of `src`; the wrapper
  looked only for right halves with width 0. Now it rewrites this cell too (the content is that of ICH-532).
  Previously the next sequence of writes on that row corrupted the heap (`free(): invalid pointer` in
  `Plane#close`).
- `Plane#merge_down`: the restoration of `dst` (egcpool full) checks size, pool pointer and pool size in a single
  expression, right before writing the old framebuffer (ICH-529). Previously the check was a lambda with a loop: a
  `trap` handler that resized `dst` between the check and the write made it write 288 bytes into a block of 64
  (corrupted heap or SIGSEGV).
- `Plane#resize`, `#resize_region`, `#resize_maximize` and the border check before writes clear the half of a wide
  glyph cut by the resize even when notcurses cannot reread the glyph. With the plane egcpool full (16 MiB)
  `ncplane_at_yx_cell` fails on EGCs of more than 4 bytes: the wrapper now reads those cells with `ncplane_at_yx`,
  which does not use the pool, and measures their width. Previously the cut left half remained in the last column,
  and the next write on that cell erased the first cell of the row below or, on the last row, corrupted the heap; a
  wide glyph unreadable and left whole in the last two columns lost the right half instead. Also `#erase_region`,
  `#gradient`, `#gradient2x1` and `#polyfill` now read those cells, and no longer clear both halves when in doubt.
  The read applies only with the 3.0.17 library, because the wrapper must recognize planes with a bitmap from the
  private fields of the C plane (ICH-487).
- `Plane#merge_down` puts back the right half also for the wide glyphs of `dst` that notcurses cannot reread (egcpool
  of `dst` full, EGC of more than 4 bytes): it reads them with `ncplane_at_yx`, which does not use the pool, and
  rewrites them with the styles and colors of the cell; if the rewrite fails too, the two halves become empty cells.
  Styles, colors and cursor of `dst` do not change. Previously those glyphs remained with the right half of width 0,
  and some sequences of writes erased the first cell of the row below or corrupted the heap (ICH-485).
- `Plane#resize_region` with `keep_x > 0` preserves the EGCs of more than 4 bytes of the region (emoji with ZWJ or
  with a modifier, letters with multiple combining marks). Previously notcurses 3.0.17 released part of them from
  the egcpool: those cells remained empty, `Plane#contents` raised `PlaneError`, and after other writes a cell could
  show the EGC of another one. The wrapper does the resize in two steps (first with some extra empty rows at the
  top, then removes them): when needed, that is with `keep_x + x_off > -y_off * cols`, the resize callbacks of the
  children are called twice (ICH-215). On a plane that has already scrolled the two steps preserve every row, in
  their order.
- `Plane#duplicate` copies also the `fixed` flag and the vertical alignment of the plane: the copy of a plane created
  with `fixed: true` no longer scrolls with the parent, and `resize_realign` realigns it like the original.
  Previously `ncplane_dup` of notcurses 3.0.17 zeroed them (ICH-216).
- `Plane#merge_down` repeated on a `dst` with EGCs of more than 4 bytes (emoji with a modifier, letters with multiple
  combining marks) leaves the content of `dst` unchanged. Previously notcurses 3.0.17 copied at every merge those
  EGCs into the egcpool of `dst` without releasing the old copies: the pool grew to the 16 MiB limit, then the cells
  of `dst` remained empty without error (ICH-482). If during a merge the new copies do not fit in the pool (EGC of
  `dst` for more than about 8 MiB), `merge_down` leaves `dst` as it was and raises `PlaneError`.
- The strings and buffers allocated by notcurses (`Plane#at`, `Plane#name`, `Plane#as_rgba`, `Context#stats`,
  `Context#at`, `detected_terminal`, `Notcurses.hostname` and the others) are freed with the `free` of notcurses.
  Previously the wrapper used the `free` of glibc even when `LD_PRELOAD` puts another allocator (jemalloc, tcmalloc,
  `libc_malloc_debug`), and the process terminated with `double free or corruption` (ICH-449).
- `Plane#erase_region`, `#gradient`, `#gradient2x1` and `#polyfill` on a single half of a wide glyph clear the other
  half too, even when the C call fails halfway (`PlaneError`). Previously the orphaned half remained, and a nearby
  wide write erased the first cell of the row after, or on the last row wrote outside the plane and corrupted the
  heap (ICH-450). If notcurses cannot read a cell (egcpool full), the wrapper treats it as a possible left half and,
  when in doubt, clears the two halves of the glyph.
- The check of orphaned halves after resizes made by notcurses applies to the C plane, not to the single `Plane`: a
  borrowed `Plane` (`tracked: false`) uses the state of the tracked `Plane` of the same plane, and without a tracked
  `Plane` it checks the borders at every write. Previously a wide glyph written by a second wrapper and cut by a
  terminal resize escaped the check of the first, and its next write erased the first cell of the row below or, on
  the last row, corrupted the heap (ICH-448).
- `Plane#merge_down` leaves in `dst` wide glyphs with a normal right half: `dst.at` on the right half returns the
  glyph, and a write on one of the two halves erases the whole glyph, as on every other plane; the cursor of `dst`
  does not change, even when it is at the end of a row. Previously the right half remained with width 0 (bug of
  notcurses 3.0.17): `at` returned the base cell, and some sequences of writes left an orphaned right half, erased
  the first cell of the row below or corrupted the heap (ICH-481).
- macOS: `Context#close` releases the GVL during `notcurses_stop`, which with `tcsetattr(TCSAFLUSH)` waits for the
  terminal to read the queued output. Previously a terminal served by a thread of the same process (for example a
  pty in the tests) blocked the close forever. An asynchronous exception (`Thread#raise`, `Timeout`) for the thread
  that closes arrives after the stop, and does not leave the terminal in the notcurses mode. On Linux the call does
  not change.
- `Visual.from_file`, `Visual#decode`, `Visual#decode_loop`, `Direct#render_frame`, `Direct#load_image`,
  `Direct::Image.new` and `Direct#stream` open and read the file with ffmpeg without the GVL: with a FIFO, a URL or
  a slow file system the other Ruby threads run. Previously a FIFO filled by a thread of the same process blocked
  the call forever (ICH-312). An asynchronous exception (`Thread#raise`, `Timeout`, the kill of `FdPlane#close`)
  wakes the call and arrives at its return: `Visual.from_file`, `Direct#load_image` and `Direct::Image.new` free
  first the visual or the image created by C, with the file open (ICH-474); on Ruby 3.1, 3.2 and 3.3 a Ctrl-C can
  still leave them allocated, and on every version a window of one instruction remains at the return of the method,
  with the resource already handed over.
- `require 'notcurses'` works also where the `types.conf` of the ffi gem has no `wchar_t` or `uintmax_t` (FreeBSD,
  NetBSD, OpenBSD, Linux i386, ppc64, riscv64 and s390x): previously it raised `TypeError`. Also `Direct#box` no
  longer depends on the global map of ffi types (ICH-313).
- `Context#close`, `Direct#close` and `Context#drop_planes`: an exception during the C call (for example a Ctrl-C)
  leaves the object closed, the destroyed planes invalid and the registry free; previously the `at_exit` hook called
  the stop again on freed memory (SIGSEGV) (ICH-268).
- `Context#close` and `Direct#close` in a child created with `fork` do not call notcurses: the child no longer
  restores the parent's terminal and does not hang in the stop (ICH-269).
- `Context#close` and `Direct#close` work inside a `trap` handler (ICH-270).
- `fork` first flushes the output buffer of an open `Direct`: text not yet flushed is not duplicated at the exit of
  the child (ICH-433).
- A resize that cuts a wide glyph no longer leaves an orphaned half on the border of the plane: the next write on
  that cell erased a cell of the nearby row or corrupted the heap. It applies to `Plane#resize`, `#resize_region` and
  `#resize_maximize` and to the resizes made by notcurses (stdplane when the terminal shrinks, children with
  `resize: :maximize`) (ICH-271).
- `Visual.from_plane` and `Plane#as_rgba` no longer go to SIGSEGV with the `:four_by_one` and `:eight_by_one` plot
  blitters on terminals with quadrants (Kitty, Ghostty, rxvt): they raise `ArgumentError`. The same holds for
  `Visual#blit`, `#geometry`, `#create_plane`, `#stream` and `Visual.blit_*`, which previously cut the image without
  error. `Plot` still accepts the two blitters (ICH-272).
- `Reader#offer_input` and `#write` discard a zero-width character (U+FE0F of "❤️", ZWJ, U+200B, an isolated
  combining mark) on the last column: previously the cursor went beyond the row, the following text was lost and
  Backspace followed by a left arrow terminated the process (assertion of `ncreader_redraw`). If the view cursor does
  not return to its place, the `Reader` methods raise `WidgetError` before the C call (ICH-273).
- `Reader#write` no longer loses the part of the graphemes that notcurses splits into multiple EGCs (the keycap
  "1️⃣", flags, Devanagari conjuncts): it writes the pieces one at a time, each in a cell (ICH-274).
- `Reader#contents` reads the view with `Plane#contents`: `ncreader_contents` left in the egcpool of the view a copy
  of every long EGC at each call, and after some tens of thousands of reads `contents` raised `WidgetError`. Now it
  can raise `PlaneError` if reading a cell fails (ICH-275).
- `Tree.new`, `Tabbed.new` and `Reel.new` raise `WidgetError` inside a callback called by notcurses, like the other
  widgets, and leave the plane open: previously the block of a tablet could create the widget on a child of the
  tablet plane, the reel destroyed that plane in the same redraw and the close freed the planes a second time
  (abort) or left the `Tabbed` on freed planes (SIGSEGV, `ClosedError` in `Context#close`) (ICH-276).
- `MultiSelector#offer_input` raises `WidgetError` before the C call if the widget plane has a single row: previously
  the notcurses drawing looped about 2^32 times holding the GVL and the process hung (ICH-277).
- `EventLoop#run` (and therefore `UI::App`) redraws the screen after Ctrl+Z and `fg`: with the default
  `no_winch_sighandler: true` it also installs `trap('CONT')` and calls `Context#refresh`, without `on_resize` if the
  dimensions do not change; previously the text written by the shell remained on the screen until the next resize.
  The YARD of `Context` and of `Key::SIGNAL` now says that this flag also removes the SIGCONT handler of notcurses
  (ICH-278).
- `UI::TextInput` inserts the typed text (`Input#eff_text`) and `EventLoop#on_key` compares a printable character
  with that text: with the kitty keyboard protocol (Kitty, Ghostty) Shift+1 inserted "1" instead of "!" and activated
  `on_key('1')` instead of `on_key('!')`. The YARD of `Input#utf8` says that it is the key without Shift, and that of
  `on_key` the limitation of Alt or Ctrl with Shift and a symbol (ICH-279).
- `EventLoop#run` (and therefore `UI::App`) exits with `:interrupt` also for the kitty Ctrl+C with CapsLock or NumLock
  active, and raises SIGSTOP and SIGQUIT for Ctrl+Z and Ctrl+\ (previously notcurses delivered the key and the loop
  went on). With ISIG active these kitty keys, and the xterm Ctrl+C with modifyOtherKeys, no longer reach
  components, `on_key` and `on_input`, not even the event that notcurses queues for Ctrl+C without blocks; the
  control bytes (0x03 from a pipe or with intr remapped) remain keys, even with kitty (ICH-280).
- `UI::TextInput` scrolls the text also for the grapheme under the cursor: a wide glyph after the cursor in the last
  column remained cut, and Del erased a character that was not visible (ICH-281).
- `UI::LogView#append` accepts an empty string: without a pending unfinished line (new view, after `clear` or after a
  `"\n"`) the unfinished line became `nil`, and from then on `append`, `lines`, the redraw and the layout of the
  container raised `NoMethodError` (ICH-282).
- `UI::App`: a drag with BUTTON1..3 pressed no longer repeats the click. notcurses delivers the movement as new
  presses of the same button: a `Button` called the block at every cell and the focus moved to every component
  crossed. Now a press with the same button already pressed does not change the focus and does not reach the
  components as a press: it goes to `Component#offer_drag` of the component of the first press (see "Added",
  ICH-457), then to `on_input` if nobody consumes it. On the Linux console (gpm, without releases) every press
  remains a click (ICH-283).
- `Direct#stream` draws every frame over the previous one: with frames narrower than the terminal previously it went
  up one row less, every frame went down one row, the first row of the previous frames remained on the screen and at
  the bottom of the terminal the screen scrolled at every frame (ICH-284). With the `:pixel` blitter and a frame
  lower than the screen at the bottom of the terminal the outcome no longer depends on the terminal: see the entry
  of ICH-458.
- `Notcurses.strwidth` measures also the text after a ZWJ sequence (U+200D): `"👩‍🚀abc"` is worth 5 columns, not 2.
  The workaround of the bug of notcurses 3.0.17, previously only in `Plane#putstr`, now applies to `Direct#putegc`
  (it writes only the first EGC, not the rest of the text too), `Direct#print_aligned` (right column and returned
  value; `ArgumentError` for a control character after the sequence), `Plane#puttext` (a word with ZWJ wider than
  the plane wraps instead of raising `PlaneError`) and the UI, which cuts and aligns the text with `strwidth`: a
  `Label` with `"👩‍💻 sviluppatrice molto brava"` and `size: 10` no longer raises `PlaneError` (ICH-285, ICH-286).
- `Tree#redraw` fits the item planes to the current width of the tree: after a `Plane#resize` in width the drawing
  block received planes as wide as before, and on a narrower tree it drew outside the tree (ICH-287).
- `Tab#move(before:)` of the first displayed tab towards its successor no longer rotates the header: with A, B and
  C, `a.move(before: b)` leaves "A B C" instead of "B C A" (ICH-289).
- YARD of `ProgBar`: documented the color rule of notcurses 3.0.17 on the dimensions of the plane. On a plane 1
  column wide, and without UTF-8 also 1 row high, left and right must have the same colors, otherwise every
  `progress=` raises `WidgetError`; the behavior does not change (ICH-288).
- YARD of `Plot`: documented the limitation of notcurses 3.0.17 of the labels of `label_ticks:`. From about
  1.84·10^17 upward, with `:uint64` and with `:double`, the labels are wrong ("184.47P" or "0.00", depending on the
  notcurses build), while the samples keep their value; the behavior does not change (ICH-290).
- UI: a component whose drawing raises during creation is closed, leaves the container and the App, and the focus
  remains as it was; previously it remained among the children and every later layout (a new sibling, a resize)
  raised again. A `Dialog` that fails at creation is closed and the focus remains as it was; previously the modal
  window remained active. `Component#close` and `Dialog#close` remove the component from the container and from the
  App even if the focus redraw raises. The constructors of `Container`, `Label`, `Button`, `TextInput`, `ListView`,
  `LogView` and `Dialog` reject immediately `channels:` and `focused_channels:` with the `:highcontrast` background
  (`ArgumentError`), even for a hidden widget; previously a `Container` without a title accepted them (ICH-291).
- `App`: a resize that hides all focusable components and a later resize that shows them again give the focus back
  to the component that had it before the resize (or to the first visible candidate), before the `on_resize`
  handlers, even if in the meantime a dialog opens or closes; previously the focus remained with nobody until Tab.
  Without focus a key goes to the active root, so Esc closes an open `Dialog`. An explicit `focus(nil)` remains also
  after a resize (ICH-292).
- `Dialog`: every button has room for the whole label; previously the row was split into equal parts and a label
  longer than average remained cut. The width of the dialog does not change (ICH-293).
- `Context#get`, `Context#getvec` and `Direct#get` raise `ArgumentError` for a `timeout` above 2147483647 seconds
  (2^31 - 1, about 68 years); previously a value beyond `time_t` (for example `1e19` or `Float::MAX`) gave an
  undocumented `RangeError` during the wait. `nil` remains the way to wait without limit (ICH-294).
- `Context#getvec` reads in chunks of 8192 events, the size of the notcurses input queue, until the queue is empty or
  `count` is reached: previously `getvec(2**31 - 1)` asked for a buffer of 104 GiB, and at the end of input a large
  `count` cost seconds and hundreds of MB for a single EOF event. The memory depends on the events read, not on
  `count` (ICH-295).
- `EventLoop#every`: a timer whose block raises remains scheduled and still fires in the next `run`, until
  `Timer#cancel`; previously it no longer fired, while `Timer#active?` remained true (ICH-296).
- `EventLoop#run` delivers immediately the keys that the previous run left in the queue (exited with `stop` or with
  the exception of a handler): the first round does not wait. Previously they arrived only with the next key, timer
  or `post` (ICH-298).
- `EventLoop#run` no longer raises `RangeError` with a timer with a huge delay (`after(1e20)`, `after(Float::MAX)`,
  `every(1e20)`): the wait of a round lasts at most one day, and the timer remains active (ICH-299).
- `Input#utf8` and `Input#eff_text` return frozen strings: `ev.utf8 << ...` raises `FrozenError`. Previously it
  modified the event, and from then on `to_ffi`, `==` and the modifier predicates raised `IndexError` (ICH-300).
- `Notcurses.accountname`, `.hostname`, `.osversion` and `detected_terminal` of `Context` and `Direct` always return
  valid UTF-8: invalid bytes (for example a Latin-1 `LOGNAME`) become U+FFFD. Previously the String was not valid,
  and `Plane#putstr` or a regex raised `ArgumentError` (ICH-301).
- `Notcurses.metric`, `.si_prefix`, `.binary_prefix` and `.byte_prefix` raise `ArgumentError` for the value/decimal
  pairs that overflow `ncnmetric` (bug of notcurses 3.0.17, only with `decimal` above (2^64 - 1)/base); previously
  they returned wrong digits and prefix without error. The range of `decimal` does not change (ICH-302).
- YARD of `Context#refresh` and `#create_pile`: the value and the options refer to the rendering area (the terminal
  minus the margins), like `#dims`, not to the terminal (ICH-303).
- The gemspec and the `Gemfile` require `ffi ~> 1.16` (previously `~> 1.15`): the suite uses
  `FFI::Library#attached_functions`, which exists since ffi 1.16.0, and ffi 1.15.0 and 1.15.1 do not look for
  libraries in `/opt/homebrew/lib` (ICH-305).
- README, example `Notcurses::UI`: the result is printed after the block of `Context.open`; previously the line
  ended on the alternate screen and the close erased it (ICH-304).
- `Process.daemon` with an open `Context` or `Direct` raises `ContextError` or `DirectError` before the fork, and the
  context remains open and usable (ICH-441): close it before `Process.daemon`. Previously the process that had
  created the context exited inside `daemon(3)` without the stop (`Process.daemon` does not go through
  `Process._fork`), and the terminal remained without echo and in non-canonical mode, with `Context` also on the
  alternate screen and with the cursor hidden. The error arrives also while another thread is inside `Context.new`
  or `Direct.new`, with the terminal already in the init mode. Without an open context, or in a child process
  created with `fork`, `Process.daemon` does not change.
- `Context.new` and `Direct.new` interrupted during the init no longer leave the registry busy nor the C context
  active (ICH-226). The internal thread of the init also runs the rollback, and finishes it after a second Ctrl-C
  and after a `Thread#kill` of the thread that calls `new`. Previously a second Ctrl-C while the terminal had not
  answered yet made the rollback exit halfway: every later init raised `InitError`, and on exit the process could
  terminate with SIGSEGV. Now the second Ctrl-C makes `new` exit immediately, and until the return of the init a new
  init still raises `InitError`; afterwards the registry is free. An error of the C call arrives to the caller
  without writing anything to stderr (previously the thread wrote its own report), and the registry remains free
  (previously it remained busy). An asynchronous exception right after the opening of `output:` no longer leaves the
  file open. A window of one instruction remains at the return of `new`, with the context already adopted: the
  context remains open and registered, and the `at_exit` hook closes it.

### Known limitations

- notcurses 3.0.17 hangs when a read of the input ends in the middle of a multi-byte UTF-8 character:
  `Context#get`, `Direct#get` and `EventLoop#run` no longer receive input, and `Context#close` and `Direct#close` do
  not return. It happens with stdin on the terminal (for example a long paste of non-ASCII text) or redirected
  without `/dev/tty`. The wrapper cannot avoid it: the limitation is in the YARD and in the README, and the fix is
  proposed to notcurses ([PR #2954](https://github.com/dankamongmen/notcurses/pull/2954)) (ICH-463).
- On Ruby 3.1, 3.2 and 3.3 `Thread.handle_interrupt` does not defer the Interrupt of a signal (it defers it since
  Ruby 3.4). Two signals, the second delivered in a few steps of code, can skip a part of the cleanup (ICH-539). In
  `EventLoop#run`, a second signal after the interruption of the cleanup, before it restarts, makes `run` exit with
  the steps left to do: the WINCH and CONT traps, the wakeup pipes, ISIG or IXON and `running?`, which remains true
  (a new `run` of the same loop raises `Error`). In `Context#close` during `run`, the same case in the wait for the
  input thread makes `close` exit before the stop: the context remains open, and a later `close` completes the stop.
  In the tests with 200 signals 0.2 ms apart the window was never seen. The limitation is in the YARD.

## [0.1.0] - 2026-10-27

First version. Complete binding of notcurses 3.0.17.

### Added

- **Raw FFI layer** (`Notcurses::FFI`): 1:1 mapping of the C API of `notcurses.h` and `direct.h`. 385
  `attach_function` (373 of notcurses, 12 of libc), 248 `static inline` functions and macros reimplemented in
  Ruby, 27 structs, 6 enums, 343 constants. The functions that wait for the terminal release the GVL
  (`blocking: true`).
- **Idiomatic Ruby wrapper:** `Context`, `Plane`, `Cell`, `Channel` and `Channels`, `Input` and `Key`, `Palette`,
  `Pixel`, `Stats`, `Visual`, `Direct`, `FdPlane`, `Subprocess` and the C widgets (`Selector`, `MultiSelector`,
  `Menu`, `Reader`, `Reel`, `Tabbed`, `Tree`, `Plot`, `ProgBar`). Every C pointer has a destructor (`close` or
  `destroy`), every C error becomes an exception of the `Notcurses::Error` hierarchy, options with a default
  are keyword arguments.
- **`Notcurses::UI`:** event loop (`EventLoop`: `post`, `stop`, timers, `on_key`, `on_input`, `on_resize`),
  `App` with focus, mouse and modal dialogs, widgets composed in Ruby (`Container`, `Label`, `Button`,
  `TextInput`, `ListView`, `LogView`, `Dialog`).
- `EventLoop#run` and `App#run` accept `no_flow_control:` (Ctrl+S and Ctrl+Q arrive as keys) and
  `no_linesigs:` (Ctrl+C, Ctrl+Z and Ctrl+\ arrive as keys).
- `examples/demo.rb`: manual test of `Notcurses::UI` on a real terminal.

### Known limitations

- Several bugs of notcurses 3.0.17 are bypassed in the wrapper; some C functions are not offered because they
  do not work in 3.0.17 (for example `ncpile_render_to_buffer` and `ncpile_render_to_file`).
- notcurses is not thread-safe: a context must be used from one thread at a time.
- Tested only on Linux x86_64. macOS is not tested; Windows is not supported.

[Unreleased]: https://github.com/ichelema/notcursesruby/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/ichelema/notcursesruby/compare/v0.2.3...v0.3.0
[0.2.3]: https://github.com/ichelema/notcursesruby/compare/v0.2.2...v0.2.3
[0.2.2]: https://github.com/ichelema/notcursesruby/compare/v0.2.1...v0.2.2
[0.2.1]: https://github.com/ichelema/notcursesruby/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/ichelema/notcursesruby/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/ichelema/notcursesruby/commits/master
