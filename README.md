<!--
Generated from notcurses 3.0.18
Source: notcurses/include/notcurses/notcurses.h
-->
# notcursesruby

[![License: Apache 2.0](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](https://opensource.org/licenses/Apache-2.0)
[![Gem Version](https://img.shields.io/gem/v/notcursesruby.svg)](https://rubygems.org/gems/notcursesruby)
[![Ruby >= 3.1](https://img.shields.io/badge/Ruby-%3E%3D%203.1-CC342D.svg)](https://www.ruby-lang.org/)
[![notcurses 3.0.18](https://img.shields.io/badge/notcurses-3.0.18-blue.svg)](https://github.com/dankamongmen/notcurses)
[![Builds (GitHub Actions)](https://github.com/ichelema/notcursesruby/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/ichelema/notcursesruby/actions/workflows/ci.yml)
[![codecov](https://codecov.io/gh/ichelema/notcursesruby/branch/master/graph/badge.svg)](https://codecov.io/gh/ichelema/notcursesruby)

notcursesruby is a complete Ruby binding for [notcurses](https://github.com/dankamongmen/notcurses) 3.0.18, the C library for modern terminal interfaces: 24-bit color, Unicode, images and video, and widgets. It is plain Ruby on top of the [ffi](https://github.com/ffi/ffi) gem, so you do not need a compiler.

## Install

You need:

- notcurses **3.0.18** on the system, with `libnotcurses.so.3` and `libnotcurses-core.so.3`;
- Ruby 3.1 or newer (tested on 3.1, 3.2, 3.3, 3.4 and 4.0);
- a terminfo database entry for your terminal, for example `xterm-256color`;
- a UTF-8 locale.

| System | Command | Notes |
| --- | --- | --- |
| Arch Linux | `pacman -S notcurses` | tested with 3.0.18-1 |
| Ubuntu | `apt install libnotcurses3 libnotcurses-core3` | 27.04, untested; Ubuntu 26.04 LTS and 26.10 ship 3.0.17, unsupported |
| Fedora | `dnf install notcurses` | rawhide, untested; Fedora 44 and 45 ship 3.0.17, unsupported |
| macOS (Homebrew) | `brew install notcurses` | 3.0.18, untested; the previous wrapper was tested with 3.0.17_1 on macOS 26.5 (Apple Silicon) |
| Windows | — | unsupported |

The FFI layer binds every function when the library loads. An older 3.0.x may miss a symbol, and `require 'notcurses'` then fails. Another 3.0.x such as 3.0.17 runs, but it silently disables the workarounds that read private C struct fields, so the bugs they work around remain. Images and video also need notcurses built with ffmpeg, which the packages above include.

Install _with_ security:

```sh
# Skip this line if you already have the public certificate installed.
gem cert --add <(curl --compressed --location https://ichelema.it/gems.pem)
gem install ffi
gem install notcursesruby --trust-policy HighSecurity
```

`HighSecurity` rejects unsigned gems, so `ffi` (a dependency, unsigned) must already be installed; without that, use `--trust-policy MediumSecurity`.

Install _without_ security:

```sh
gem install notcursesruby
```

You can also add the gem directly to your project:

```sh
bundle add notcursesruby
```

Once the gem is installed, you only need to require it:

```ruby
require 'notcurses'
```

To build and install from a checkout instead:

```sh
gem build notcursesruby.gemspec
gem install ./notcursesruby-*.gem
```

## Usage

Draw on a plane:

```ruby
require 'notcurses'

Notcurses::Context.open do |nc|
  plane = nc.stdplane
  plane.set_fg_rgb(255, 200, 0).putstr('Hello from notcurses!', y: 1, x: 2)
  nc.render
  nc.get(timeout: 5) # wait up to 5 seconds for a key
end
```

`Context.open` closes the context and restores the terminal at the end of the block, even after an exception.

A `Notcurses::UI` application:

```ruby
require 'notcurses'

reason, text = Notcurses::Context.open do |nc|
  app = Notcurses::UI::App.new(nc)
  form = Notcurses::UI::Container.new(app.root, border: true, title: 'Login')
  Notcurses::UI::Label.new(form, text: 'Name:', size: 1)
  name = Notcurses::UI::TextInput.new(form, size: 1)
  Notcurses::UI::Button.new(form, 'Enter', size: 3) { app.stop }
  app.on_key('x', ctrl: true) { app.stop }
  [app.run, name.text] # :stop, :eof, or :interrupt (Ctrl+C)
end
puts "#{reason}: #{text}"
```

Tab and Shift+Tab move the focus. By default the terminal keeps Ctrl+S, Ctrl+Q, Ctrl+C, Ctrl+Z, and Ctrl+\; `app.run(no_flow_control: true, no_linesigs: true)` delivers them to `on_key` as keys, and Ctrl+C then no longer stops `run`. Ctrl+C alone exits `run` with `:interrupt`.

A complete example (form, list, child-process log, clock, confirmation dialog) is in the repository:

```sh
ruby -Ilib examples/demo.rb
```

For direct mode (styles, gradients, a box, a progress bar, and an optional image in the normal line output, without the alternate screen):

```sh
ruby -Ilib examples/direct.rb [image]
```

For CLI mode (`Context.open(cli_mode: true)`: a menu and steps updated in place, on the normal screen):

```sh
ruby -Ilib examples/cli.rb
```

For gradients drawn in pixels next to the same image in half-block cells, on a terminal with pixel graphics (for example Kitty or Ghostty):

```sh
ruby -Ilib examples/gradient.rb
```

For what notcurses knows about the terminal, as `notcurses-info` does (styles, blitters, colors, pixel graphics, and a table of glyphs):

```sh
ruby -Ilib examples/info.rb
```

For the frame rate, with the time and the data of each frame (a plasma in cells or pixels, moving planes, and scrolling text):

```sh
ruby -Ilib examples/test_fps.rb
```

A Markdown viewer in the style of glow, with highlighted Ruby code and inline images. Without a file it shows `examples/markdown.md`:

```sh
ruby -Ilib examples/markdown.rb [file.md]
```

One example per widget, after the programs in `src/poc` of notcurses:

```sh
ruby -Ilib examples/menu.rb [--bottom]
ruby -Ilib examples/selector.rb
ruby -Ilib examples/multiselect.rb
ruby -Ilib examples/tabbed.rb [--bottom]
ruby -Ilib examples/tree.rb [directory]
```

## How it works

The binding has three layers. `Notcurses::FFI` maps the C API (`notcurses.h` and `direct.h`) function by function, binding or reimplementing every function in Ruby. `Notcurses::Context`, `Plane`, `Visual`, `Direct`, and the widgets wrap it in idiomatic Ruby objects with destructors, exceptions, and keyword arguments. `Notcurses::UI` builds on them with an event loop, focus, resize handling, and composed widgets (`App`, `Container`, `Button`, `TextInput`, `ListView`, `LogView`, `Dialog`).

The gem stays in plain Ruby because ffi calls C directly: there is no compiler and no native extension to build. The cost is a tight dependency on the exact C library version. Several notcurses 3.0.18 bugs are worked around in the wrapper, and a few C functions are not exposed because they do not work in 3.0.18 (rendering to a buffer or file, deleting entries of a `Selector`).

## Limits

- notcurses is not thread-safe. Use a context from one thread at a time; the exception is the input thread that `EventLoop#run` uses to read keys. In `Notcurses::UI`, other threads pass work to the loop with `post`.
- Ctrl+S, Ctrl+Q, and the signal keys do not reach the application without the `run` options above.
- Tested on Linux x86_64 with notcurses 3.0.18. On macOS arm64 (Homebrew) only the previous wrapper version was tested, with notcurses 3.0.17. CI runs on Linux only; run the suite by hand on macOS.
- Pixel blitters were tested on a real terminal only with kitty graphics (Kitty and Ghostty, specs in `spec/graphics/`). Sixel is untested.

## Development

```sh
git clone --recurse-submodules https://github.com/ichelema/notcursesruby
cd notcursesruby
bundle install
TERM=xterm-256color COLORTERM=truecolor LANG=C.UTF-8 bundle exec rspec < /dev/null
```

- Specs open a context on `/dev/null` with `termtype: 'xterm-256color'`, so they do not need a terminal.
- `COLORTERM=truecolor` is needed by the RGB color specs: without it, notcurses disables 24-bit color and some examples fail.
- The `notcurses/` submodule provides the images under `notcurses/data` used by the image specs.
- The differential FFI spec uses `libnotcurses-ffi.so.3` and is skipped when the library is missing.
- Graphics specs on a real terminal, from Kitty or Ghostty: `NC_GRAPHICS=1 bundle exec rspec spec/graphics`.
- macOS: some specs use coreutils `timeout` (`brew install coreutils`).
- Coverage: `bundle exec rspec --require ./spec/support/coverage.rb`; the report is in `coverage/`.
- Linter: `bundle exec rubocop` (Standard rules; existing offenses are listed in `.rubocop_todo.yml`).
- `bin/gate` runs the checks before a PR: the coverage suite, a random-order suite, and RuboCop.

The API documentation is in YARD comments. Generate it into `doc/` with `bundle exec yard doc`; CI does this on each push and uploads it as an artifact. The bindings in `lib/notcurses/ffi/` are not in the generated documentation: they follow the C API described in the notcurses man pages.

License: Apache-2.0. See `LICENSE` and `NOTICE`; the FFI layer is generated from the notcurses 3.0.18 headers.
