# notcursesruby

<p align="center">
  <a href="examples/the_big_swallow"><img src="examples/the_big_swallow/finale.gif" width="100%" alt="A ruby drops into the terminal and bounces. Notcurses for Ruby: because a terminal is a terrible thing to waste."></a>
</p>

<div align="center">

[![License: Apache 2.0](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](https://opensource.org/licenses/Apache-2.0)
[![Gem Version](https://img.shields.io/gem/v/notcursesruby.svg)](https://rubygems.org/gems/notcursesruby)
[![Ruby >= 3.1](https://img.shields.io/badge/Ruby-%3E%3D%203.1-CC342D.svg)](https://www.ruby-lang.org/)
[![notcurses 3.0.18](https://img.shields.io/badge/notcurses-3.0.18-blue.svg)](https://github.com/dankamongmen/notcurses)
[![Builds (GitHub Actions)](https://github.com/ichelema/notcursesruby/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/ichelema/notcursesruby/actions/workflows/ci.yml)
[![ABI: 100%](https://img.shields.io/badge/ABI-100%25-brightgreen.svg)](lib/notcurses/ffi)

</div>

Build rich terminal applications in Ruby with interactive widgets, real-time graphics, images and video. Complete Notcurses bindings with an event-driven TUI framework.

<table>
  <tr>
    <td width="50%" align="center" valign="top">
      <a href="examples/monitor"><img src="examples/monitor/monitor.gif" width="100%" alt="A system monitor: charts of the CPU, the memory and the network, and a table of the processes."></a><br>
      <a href="examples/monitor">monitor</a>: charts in pixels
    </td>
    <td width="50%" align="center" valign="top">
      <a href="examples/inside_the_terminal"><img src="examples/inside_the_terminal/inside_the_terminal.gif" width="100%" alt="The cells of a terminal screen as blocks in 3D, next to a large ruby."></a><br>
      <a href="examples/inside_the_terminal">inside_the_terminal</a>: live 3D on the GPU
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="top">
      <a href="examples/markdown"><img src="examples/markdown/markdown.gif" width="100%" alt="A Markdown viewer that scrolls a document with images and highlighted Ruby code."></a><br>
      <a href="examples/markdown">markdown</a>: highlighted code and inline images
    </td>
    <td width="50%" align="center" valign="top">
      <a href="examples/demo"><img src="examples/demo/demo.gif" width="100%" alt="An application with a form, a list, a log and a fractal computed in a Ractor."></a><br>
      <a href="examples/demo">demo</a>: a <code>Notcurses::UI</code> application
    </td>
  </tr>
</table>

## Features

- Covers every function of the C API (`notcurses.h` and `direct.h`).
- Wraps the C API in Ruby objects, with blocks that release the resources and exceptions for the errors.
- Draws images and video in cells or, if the terminal supports it, in pixels.
- Provides the notcurses widgets: menu, selector, multiselector, tree, tabbed, reel, plot, progress bar, and reader.
- Provides direct mode and CLI mode for programs that stay on the normal screen.
- Provides `Notcurses::UI`, a framework with an event loop, focus, mouse, timers, background jobs, and ready-made components.

## Requirements

- Ruby 3.1 or newer.
- notcurses **3.0.18**.

## Setup

To install _with_ security, run:

```sh
# 💡 Skip this line if you already have the public certificate installed.
gem cert --add <(curl --compressed --location https://ichelema.it/gems.pem)
# HighSecurity rejects unsigned gems, and ffi is unsigned: install it first.
gem install ffi
gem install notcursesruby --trust-policy HighSecurity
```

To install _without_ security, run:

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

## Usage

### TUI mode

The default mode, for full-screen applications:

```ruby
require 'notcurses'

Notcurses::Context.open do |nc|
  plane = nc.stdplane
  plane.set_fg_rgb(255, 200, 0).putstr('Hello from notcurses!', y: 1, x: 2)
  nc.render
  nc.get(timeout: 5) # wait up to 5 seconds for a key
end
```

`Context.open` restores the terminal at the end of the block, even after an exception.

### CLI mode

The same API on the normal screen, with scrolling output:

```ruby
Notcurses::Context.open(cli_mode: true, suppress_banners: true) do |nc|
  nc.stdplane.set_fg_rgb(255, 200, 0).putstr("Hello from CLI mode!\n")
  nc.render
end
```

### Direct mode

Styles, colors, and images in the normal line output, without planes:

```ruby
Notcurses::Direct.open do |direct|
  direct.set_fg_rgb(255, 200, 0).putstr("Hello from direct mode!\n")
end
```

### UI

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

Tab and Shift+Tab move the focus. Ctrl+C stops `run`, which returns `:interrupt`.

### FFI

The C functions, with their original names:

```ruby
nc = Notcurses::FFI.notcurses_init(Notcurses::FFI::NotcursesOptions.new, nil)
raise 'notcurses_init failed' if nc.null?

Notcurses::FFI.notcurses_stop(nc)
```

## Examples

Each folder in [`examples`](examples) has the source, a recording, and the keys. To run the demo from a checkout:

```sh
ruby -Ilib examples/demo/app.rb
```

| Example | Shows |
| --- | --- |
| [demo](examples/demo) | a `Notcurses::UI` application: form, list, log, clock, and dialog |
| [monitor](examples/monitor) | a system monitor for Linux: charts, and the processes to sort and stop |
| [cli](examples/cli) | CLI mode: a menu and steps updated in place |
| [direct](examples/direct) | direct mode: styles, gradients, a box, a progress bar, and an image |
| [gradient](examples/gradient) | gradients in pixels and in half-block cells |
| [info](examples/info) | what notcurses knows about the terminal, like `notcurses-info` |
| [test_fps](examples/test_fps) | the frame rate, with the time and the data of each frame |
| [markdown](examples/markdown) | a Markdown viewer with highlighted Ruby code and inline images |
| [video](examples/video) | a video player for every format that FFmpeg reads |
| [the_big_swallow](examples/the_big_swallow) | a show in five acts, with a film of 1901 |
| [inside_the_terminal](examples/inside_the_terminal) | the cells of a screen as blocks in 3D, drawn live by the GPU |
| [menu](examples/menu), [selector](examples/selector), [multiselect](examples/multiselect), [tabbed](examples/tabbed), [tree](examples/tree) | one widget each |

## Performance

Ruby runs one thread at a time, so a reader thread or a long computation delays the interface. `Notcurses::UI` has two tools for this:

- `async` runs a task in a `Fiber`. The task waits for pipes, sockets, and timers while the loop handles the keys.
- `background` runs a computation in a `Ractor`, on another core, and passes the result to a block.

```ruby
module Sum
  def self.call(max) = (1..max).sum { |n| n * n }
end

app.async do |task|
  IO.popen(%w[ls /]) do |io|
    while (line = io.gets)
      log.append(line)
      task.pass # let the loop draw
    end
  end
end

app.background(Sum, 1_000_000) { |sum| log.append("sum: #{sum}\n") }
```

16 MB from a pipe to a `LogView`:

| Reader | Throughput | CPU per MB |
| --- | --- | --- |
| Thread | 20 MB/s | 51 ms |
| Fiber | 68 MB/s | 14 ms |

How long a key press waits while 4 jobs compute (median, lower is better):

| Job | In the handler | Thread | Ractor |
| --- | --- | --- | --- |
| Count the graphemes of a text | 457 ms | 425 ms | 0.8 ms |
| Moving average of a CSV | 398 ms | 417 ms | 1.1 ms |
| Image to grayscale | 349 ms | 339 ms | 26 ms |

With `background` the 4 jobs also finish 2.3 to 2.8 times sooner than in the handler. Measured with Ruby 4.0.7 on 4 cores. On Ruby 3.x the keys stay fast, but jobs that create many objects can take longer than in the handler.

To run the benchmarks from a checkout:

```sh
ruby -Ilib benchmark/fiber/run.rb pipe
ruby -Ilib benchmark/ractor/run.rb
```

## Development

To contribute, run:

```sh
git clone https://github.com/ichelema/notcursesruby
cd notcursesruby
bundle install
```

## Tests

To test, run:

```sh
TERM=xterm-256color COLORTERM=truecolor LANG=C.UTF-8 bundle exec rspec < /dev/null
```

The image specs read the pictures of notcurses in `/usr/share/notcurses`. On Arch Linux the `notcurses` package installs them, on Debian the `notcurses-data` package.

To check the style before a pull request, run:

```sh
bundle exec rubocop
```

## Coverage

Coverage data is collected with [SimpleCov](https://github.com/simplecov-ruby/simplecov) in CI, which fails under 98% of the lines, or under 90% in one file. To create the report in `coverage/`, run:

```sh
TERM=xterm-256color COLORTERM=truecolor LANG=C.UTF-8 bundle exec rspec --require ./spec/support/coverage.rb < /dev/null
```

The FFI layer is not counted: its lines run when the library loads, and they would inflate the total. Code that runs only in child processes of the specs is not counted either.

## Documentation

The API documentation of the last release is at [ichelema.github.io/notcursesruby](https://ichelema.github.io/notcursesruby/).

<a href="https://ichelema.github.io/notcursesruby/"><img src="site/documentation.png" width="600" alt="Home page of the API documentation"></a>

To generate the documentation into `doc/`, run:

```sh
bundle exec yard doc
```

## [License](LICENSE)

## [Versions](CHANGELOG.md)

## Credits

- Built on [notcurses](https://github.com/dankamongmen/notcurses) by Nick Black. The FFI layer is generated from its headers: see [NOTICE](NOTICE).
- Engineered by [Michele Boscolo](https://github.com/ichelema).
