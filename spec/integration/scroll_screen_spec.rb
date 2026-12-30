# frozen_string_literal: true

require "json"
require_relative "../support/nc_helpers"
require_relative "../support/screen_terminal"

# ICH-823: after a scroll of the stdplane the terminal shows what the plane
# contains. With margins the C code alone does not scroll the terminal
# (render.c:1009). Each example runs a child process on the pty of a
# {ScreenTerminal}, which keeps the text of the screen and the scrollback.
#
# The reference is the screen after Context#refresh, which clears the terminal
# and writes every cell again.
RSpec.describe "The screen after a scroll of the stdplane (integration, pty)" do
  # Common start of the children: the pty as stdin and as output of the context.
  def prelude = <<~'RUBY'
    require "json"
    require "notcurses"
    $stdout.sync = true
    TTY = File.open(ENV.fetch("NC_TTY"), "r+")
    TTY.sync = true
    $stdin.reopen(TTY)
    F = Notcurses::FFI

    def report(name, value) = puts("result #{name} #{JSON.generate(value)}")
    def mark(label) = TTY.write("\e]7777;#{label}\a")

    def open_context(**opts, &)
      Notcurses::Context.open(output: ENV.fetch("NC_TTY"), termtype: "xterm-256color", suppress_banners: true,
        drain_input: true, **opts, &)
    end

    # The rows of the plane, without the spaces at the end. Not Plane#contents,
    # which skips the cells without a character.
    def text(plane)
      rows, cols = plane.dims
      Array.new(rows) do |y|
        row = +""
        x = 0
        while x < cols
          cell = plane.at(y: y, x: x)
          row << (cell.egc.strip.empty? ? " " : cell.egc)
          x += [cell.width, 1].max
        end
        row.rstrip
      end
    end

    # Snapshots of the screen after a render and after a refresh.
    def compare(nc, label)
      nc.render
      mark("#{label} render")
      nc.refresh
      mark("#{label} refresh")
    end

    # One random operation that can scroll std, from the cursor. With planes it
    # runs on each of them: the same text on the stdplane and on a plane that
    # grows instead of scrolling.
    def random_step(rng, planes)
      cols = planes.first.dim_x
      word = Array.new(rng.rand(1..(cols * 2))) { rng.rand(6).zero? ? " " : rng.rand(97..122).chr }.join
      op = rng.rand(9)
      lines = rng.rand(1..3)
      cell = Notcurses::Cell.new(egc: "漢")
      planes.each do |plane|
        case op
        when 0, 1 then plane.putstr("#{word}\n")
        when 2 then plane.putstr("#{word}\n#{word.reverse}\n\n#{word[0, 5]}")
        when 3 then plane.puttext("#{word}\n#{word.reverse}", align: :center)
        when 4 then (cols / 2).times { |i| plane.putegc(word[i % word.size]) }
        when 5 then (cols / 2).times { plane.putc(cell) }
        when 6 then plane.putstr("漢字" * (cols / 3))
        when 7
          plane.putstr("\n") if plane.cursor_x >= cols # a line starts from a cell of the plane
          plane.hline("=", word.size)
        when 8 then plane.scrollup(lines: lines)
        end
      end
    end
  RUBY

  # @param text [String] output of the shell before the child
  # @return [Array(Hash, Hash)] snapshots by label and "result" lines by name
  def run_screen(body, labels:, rows: 9, cols: 24, text: "")
    terminal = ScreenTerminal.new(rows, cols, text: text)
    out, status, timed_out = NcHelpers.run_child("#{prelude}\n#{body}", timeout: 60, env: {"NC_TTY" => terminal.path})
    expect(timed_out).to be(false), "the child did not finish:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    results = out.lines.grep(/\Aresult /).to_h do |line|
      name, json = line.delete_prefix("result ").split(" ", 2)
      [name, JSON.parse(json)]
    end
    [labels.to_h { |label| [label, terminal.snapshot(label) || raise("no snapshot #{label.inspect}:\n#{out}")] }, results]
  ensure
    terminal&.close
  end

  # Rows of the whole terminal with the rows of the plane inside the margins
  # [top, right, bottom, left].
  def framed(rows, margins)
    top, _, bottom, left = margins
    ([""] * top) + rows.map { |row| "#{" " * left}#{row}".rstrip } + ([""] * bottom)
  end

  # For each case of the child: the screen after the render against the screen
  # after the refresh.
  def expect_same_screens(shots)
    shots.keys.filter_map { |label| label.delete_suffix(" render") if label.end_with?(" render") }.each do |name|
      expect(shots["#{name} render"].rows).to eq(shots["#{name} refresh"].rows), lambda {
        [name, "after render:", *shots["#{name} render"].rows, "after refresh:", *shots["#{name} refresh"].rows].join("\n")
      }
    end
  end

  # Random operations with a fixed seed, with children that do not move and
  # children that move with the text.
  def random_script(opts, cases) = <<~RUBY
    open_context(**#{opts.inspect}) do |nc|
      std = nc.stdplane
      rows, cols = std.dims
      #{cases.inspect}.each do |name, extra, seed|
        std.erase
        std.home
        child = case extra
        when "top", "bottom" then std.create_child(rows: 1, cols: cols - 4, y: (extra == "top") ? 0 : rows - 1, x: 2, fixed: true)
        when "float" then std.create_child(rows: 1, cols: 5, y: rows - 1, x: 3)
        end
        child&.putstr("child")
        rng = Random.new(seed)
        30.times do
          random_step(rng, [std])
          nc.render if rng.rand(3).zero?
        end
        compare(nc, name)
        child&.close
      end
    end
  RUBY

  def random_cases
    %w[none top bottom float].product([1, 2]).map { |extra, seed| ["#{extra} #{seed}", extra, seed] }
  end

  def expect_random_screens(opts)
    cases = random_cases
    shots, = run_screen(random_script(opts, cases), labels: cases.flat_map { |name,| ["#{name} render", "#{name} refresh"] })
    aggregate_failures { expect_same_screens(shots) }
    shots
  end

  describe "with margins (ICH-823)" do
    # The script of the issue. One scroll for each frame and top + bottom margin >= 2: the terminal did not scroll.
    # One row of margin, or more scrolls in a frame: the whole terminal scrolled, margins included.
    [[1, 2, 3, 4], [0, 0, 2, 0], [1, 0, 0, 0], [0, 0, 1, 0]].each do |margins|
      it "with #{margins} scrollup and putstr leave on the screen the rows of the plane" do
        body = <<~RUBY
          open_context(margins: #{margins}) do |nc|
            std = nc.stdplane
            std.scrolling = true
            rows = std.dim_y
            (rows + 6).times do |i|
              std.scrollup if i >= rows
              std.putstr("row \#{i + 1}", y: [i, rows - 1].min, x: 0)
              nc.render if i.even?
            end
            compare(nc, "issue")
            report("plane", text(std))
          end
        RUBY
        shots, results = run_screen(body, labels: ["issue render", "issue refresh"], rows: 16, cols: 60)
        expected = framed(results.fetch("plane"), margins)
        expect(expected).to include(end_with("row 7")) # the plane has scrolled
        expect(shots["issue render"].rows).to eq(expected)
        expect(shots["issue refresh"].rows).to eq(expected)
      end
    end

    [[1, 0, 0, 0], [1, 2, 3, 4]].each do |margins|
      it "with #{margins} random writes, lines and scrolls give the screen of a refresh" do
        expect_random_screens({scrolling: true, margins: margins})
      end
    end

    # The rows cannot leave the terminal in order, with a margin that stays: they do not enter the scrollback.
    it "with cli_mode and a top or bottom margin the screen is right and nothing enters the scrollback" do
      aggregate_failures do
        [[1, 0, 0, 0], [0, 0, 2, 0]].each do |margins|
          shots = expect_random_screens({cli_mode: true, margins: margins})
          expect(shots.values.flat_map(&:scrollback)).to eq([])
        end
      end
    end
  end
end
