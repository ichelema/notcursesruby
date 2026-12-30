# frozen_string_literal: true

require "json"
require_relative "../support/nc_helpers"
require_relative "../support/screen_terminal"

# ICH-603, ICH-823: after a scroll of the stdplane the terminal shows what the
# plane contains. The C code alone writes the changed cells before it scrolls
# the terminal (render.c:1290, 1303), and with margins it does not scroll it
# (render.c:1004). Each example runs a child process on the pty of a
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

  # The labels of the snapshots that compare takes for each name.
  def both(*names) = names.flat_map { |name| ["#{name} render", "#{name} refresh"] }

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

  def expect_random_screens(opts)
    cases = %w[none top bottom float].product([1, 2]).map { |extra, seed| ["#{extra} #{seed}", extra, seed] }
    shots, = run_screen(random_script(opts, cases), labels: both(*cases.map(&:first)))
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
        shots, results = run_screen(body, labels: both("issue"), rows: 16, cols: 60)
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

  describe "without margins (ICH-603)" do
    # The script of the issue: the row above the last one was empty and "b" was one row too high.
    it 'a "\n" in the last row leaves the text of the row above in its place' do
      body = <<~'RUBY'
        open_context(scrolling: true) do |nc|
          std = nc.stdplane
          last = std.dim_y - 1
          std.move_cursor(last, 0)
          std.putstr("b\nc")
          compare(nc, "newline")
          std.erase
          std.putstr("a\nb\nc", y: last - 1, x: 0)
          compare(nc, "three rows")
        end
      RUBY
      shots, = run_screen(body, labels: both("newline", "three rows"))
      expect(shots["newline render"].rows).to eq(([""] * 7) + %w[b c])
      expect(shots["three rows render"].rows).to eq(([""] * 6) + %w[a b c])
      expect_same_screens(shots)
    end

    it "random writes, lines and scrolls give the screen of a refresh" do
      shots = expect_random_screens({scrolling: true})
      expect(shots.values.map(&:alternate)).to all(be(true))
    end

    # An automatic wrap scrolls from the row of the cursor, before the move to y: (notcurses.c:1876-1908).
    it "putegc and putc with y: and the cursor past the end of the last row scroll the screen by one row" do
      body = <<~RUBY
        open_context(scrolling: true) do |nc|
          std = nc.stdplane
          rows, cols = std.dims
          {"putegc" => -> { std.putegc("Z", y: 1) }, "putc" => -> { std.putc(Notcurses::Cell.new(egc: "Z"), y: 1) },
           "putstr" => -> { std.putstr("ZZ", y: 1) }}.each do |name, write|
            rows.times { |y| std.putstr(y.to_s * cols, y: y, x: 0) }
            nc.render
            write.call
            compare(nc, name)
            report(name, text(std))
          end
        end
      RUBY
      names = %w[putegc putc putstr]
      shots, results = run_screen(body, labels: both(*names))
      names.each { |name| expect(shots["#{name} render"].rows).to eq(results.fetch(name)), name }
      expect(results.fetch("putegc")[0, 3]).to eq(["1" * 24, "Z#{"2" * 23}", "3" * 24])
    end

    it "a line that scrolls by several rows and scrollup of more rows than the plane give the screen of a refresh" do
      body = <<~'RUBY'
        open_context(scrolling: true) do |nc|
          std = nc.stdplane
          rows, cols = std.dims
          child = std.create_child(rows: 2, cols: 4, y: rows - 1, x: cols - 6)
          child.putstr("up")
          {
            "line" => -> { std.hline("=", cols * 3, y: rows - 2, x: 4) },
            "gradient" => -> { std.hline("-", cols * 4, y: rows - 3, x: 0, from: Notcurses::Channels.rgb(0, 0, 0, 9, 9, 9), to: Notcurses::Channels.rgb(255, 0, 0, 0, 0, 255)) },
            "tall line" => -> { std.hline("+", cols * (rows - 1), y: rows - 1, x: 4) },
            "one row" => -> { std.hline("=", cols - 4, y: rows - 1, x: 4) },
            "child" => -> { child.move(rows - 1, 0); std.scrollup_child(child) },
            "three" => -> { std.scrollup(lines: 3) },
            "all" => -> { std.scrollup(lines: rows + 5) }
          }.each do |name, scroll|
            rows.times { |y| std.putstr("row #{y}", y: y, x: 0) }
            nc.render
            std.putstr("+pending", y: rows - 1, x: 6)
            scroll.call
            compare(nc, name)
          end
        end
      RUBY
      names = ["line", "gradient", "tall line", "one row", "child", "three", "all"]
      shots, = run_screen(body, labels: both(*names))
      aggregate_failures { expect_same_screens(shots) }
      expect(shots["line render"].rows).to eq(["row 2", "row 3", "row 4", "row 5", "row 6", "row #{"=" * 20}",
        "#{"=" * 18}up====", "=" * 24, "===="])
    end
  end

  describe "on the primary screen (cli_mode, ICH-603)" do
    # The same operations on a plane that grows instead of scrolling: its rows are the whole text, in order. fixed is the
    # row of a fixed child as wide as the stdplane.
    def history_script(opts, fixed) = <<~RUBY
      open_context(**#{opts.inspect}) do |nc|
        std = nc.stdplane
        rows, cols = std.dims
        #{"std.create_child(rows: 1, cols: cols, y: #{fixed}, fixed: true).putstr(\"child\")" if fixed}
        all = nc.create_pile(rows: rows, cols: cols, autogrow: true)
        all.scrolling = true
        all.move_cursor(*std.cursor)
        [3, 4].each do |seed|
          rng = Random.new(seed)
          25.times do
            random_step(rng, [std, all])
            nc.render if rng.rand(3).zero?
          end
        end
        nc.render
        mark("render")
        report("all", text(all))
        nc.refresh
        mark("refresh")
      end
    RUBY

    # Shell text, scrollback and screen against the whole text; the rows that
    # the shell has written before the child stay above it.
    def expect_history(opts, left: 0, fixed: nil)
      shell = ["$ ls", "one  two", "$ ruby app.rb"]
      shots, results = run_screen(history_script(opts, fixed), labels: %w[render refresh],
        text: shell.map { |row| "#{row}\r\n" }.join)
      expected = framed(results.fetch("all"), [0, 0, 0, left])
      expected[0, shell.size] = shell
      shown = shots["render"].scrollback + shots["render"].rows
      [shown, expected].each { |rows| rows[fixed - 9] = "child" } if fixed # it covers a row of the screen, 9 rows high
      wrong = shown.zip(expected).each_with_index.filter_map { |(got, row), i| "row #{i}: #{got.inspect}, not #{row.inspect}" if got != row }
      expect([wrong, shown.size]).to eq([[], expected.size])
      expect(shots["render"].scrollback.size).to be > 40
      expect(shots["render"].alternate).to be(false)
      expect(shots["refresh"].rows).to eq(shots["render"].rows)
    end

    it "every row that leaves the screen enters the scrollback once, in order, after the text of the shell" do
      expect_history({cli_mode: true})
    end

    it "the left and right margins do not change that" do
      expect_history({cli_mode: true, margins: [0, 2, 0, 4]}, left: 4)
    end

    it "a fixed child stays in its row and does not enter the scrollback" do
      expect_history({cli_mode: true}, fixed: 5)
    end

    it "no_alternate_screen: true with a scrolling stdplane does the same" do
      expect_history({no_alternate_screen: true, preserve_cursor: true, scrolling: true})
    end

    it "scrollup of more rows than the plane sends the text to the scrollback, then only clears the screen" do
      body = <<~'RUBY'
        open_context(cli_mode: true) do |nc|
          std = nc.stdplane
          rows = std.dim_y
          std.home
          rows.times { |y| std.putstr("row #{y}", y: y, x: 0) }
          std.scrollup(lines: rows + 5)
          std.putstr("end")
          compare(nc, "scrollup")
        end
      RUBY
      shots, = run_screen(body, labels: both("scrollup"))
      expect(shots["scrollup render"].scrollback).to eq(Array.new(9) { |y| "row #{y}" })
      expect(shots["scrollup render"].rows).to eq(([""] * 8) + ["end"])
      expect_same_screens(shots)
    end

    # The render before the scroll brings the stdplane to the new size and, with fewer or the same columns, takes back to
    # the last column a cursor that was past it (notcurses.c:942-944): the character must not cover that cell.
    {[9, 24] => [*0..6, "z", ""], [7, 20] => [*1..6, "z"]}.each do |size, expected|
      it "on a terminal that has become #{size.join("x")} since the last render putegc after a full row goes to the next one" do
        body = <<~RUBY
          require "io/console"
          TTY.winsize = [7, 24]
          open_context(cli_mode: true) do |nc|
            std = nc.stdplane
            std.dim_y.times { |y| std.putstr(y.to_s * std.dim_x, y: y, x: 0) }
            nc.render
            TTY.winsize = #{size}
            std.putegc("z")
            report("plane", text(std))
            nc.refresh
            mark("refresh")
          end
        RUBY
        shots, results = run_screen(body, labels: ["refresh"])
        rows = expected.map { |row| row.is_a?(Integer) ? row.to_s * size.last : row }
        expect(results.fetch("plane")).to eq(rows)
        expect(shots["refresh"].rows.first(rows.size)).to eq(rows)
        expect(shots["refresh"].scrollback).to eq([]) # the fake terminal keeps its 9 rows: the last one is never reached
      end
    end

    # The render before the line can shrink the stdplane. A line that then starts outside it is an error, and the plane
    # does not scroll; from its last cell the rows are counted with the new size.
    it "a line on a terminal that has shrunk since the last render scrolls the stdplane only if it starts inside it" do
      body = <<~'RUBY'
        require "io/console"
        {"rows" => [[8, 24], 8, 0], "columns" => [[9, 20], 8, 20], "inside" => [[8, 21], 7, 20]}.each do |name, (size, y, x)|
          [{scrolling: true}, {cli_mode: true}].product([true, false]) do |opts, cursor|
            TTY.winsize = [9, 24]
            open_context(**opts) do |nc|
              std = nc.stdplane
              std.dim_y.times { |row| std.putstr("row #{row}", y: row, x: 0) }
              std.move_cursor(y, x)
              nc.render
              TTY.winsize = size
              error = begin
                cursor ? std.hline("=", 27) : std.hline("=", 27, y: y, x: x)
                nil
              rescue Notcurses::PlaneError => e
                e.message
              end
              report("#{name}/#{opts.keys.first}/#{cursor}", [error, text(std)])
            end
          end
        end
      RUBY
      _, results = run_screen(body, labels: [])
      rows = Array.new(9) { |row| "row #{row}" }
      expected = {
        "rows" => ["ncplane_cursor_move_yx(8, 0) failed (-1)", rows.first(8)],
        "columns" => ["ncplane_cursor_move_yx(8, 20) failed (-1)", rows],
        "inside" => [nil, [*rows[2..6], "row 7#{" " * 15}=", "=" * 21, "=" * 5]]
      }
      expect(results.size).to eq(12)
      results.each { |name, result| expect(result).to eq(expected.fetch(name[/\w+/])), "#{name}: #{result.inspect}" }
    end

    it "leave_alternate_screen turns the scrollback on, enter_alternate_screen turns it off" do
      body = <<~'RUBY'
        write = lambda do |nc, name|
          std = nc.stdplane
          std.scrolling = true
          std.erase
          nc.refresh
          std.home
          (std.dim_y + 2).times { |i| std.putstr("#{"\n" if i.positive?}#{name} #{i}") }
          compare(nc, name)
        end
        open_context(scrolling: true) do |nc|
          write.call(nc, "first")
          nc.leave_alternate_screen
          write.call(nc, "primary")
          nc.enter_alternate_screen
          write.call(nc, "alternate")
        end
      RUBY
      names = %w[first primary alternate]
      shots, = run_screen(body, labels: both(*names))
      expect_same_screens(shots)
      expect(names.map { |name| shots["#{name} render"].alternate }).to eq([true, false, true])
      expect(names.map { |name| shots["#{name} render"].scrollback }).to eq([[], ["primary 0", "primary 1"], ["primary 0", "primary 1"]])
      names.each { |name| expect(shots["#{name} render"].rows).to eq(Array.new(9) { |i| "#{name} #{i + 2}" }) }
    end
  end
end
