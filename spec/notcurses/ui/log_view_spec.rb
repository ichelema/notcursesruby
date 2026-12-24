# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../../support/nc_helpers"

RSpec.describe Notcurses::UI::LogView do
  include_context "with a notcurses context"

  let(:app) { Notcurses::UI::App.new(nc) }

  after { app.close }

  def log(rows, cols: 12, **opts)
    row = Notcurses::UI::Container.new(app.root, direction: :horizontal, size: rows)
    described_class.new(row, size: cols, **opts)
  end

  def lines(component) = Array.new(component.plane.dim_y) { |y| component.plane.contents(y: y, rows: 1) }

  it "shows the last lines; the unfinished line is set aside and is visible at the bottom" do
    view = log(3)
    expect(view.append("uno\ndue\n")).to equal(view)
    expect(lines(view)).to eq(["uno", "due", ""])
    view.append("tre\nquat")
    expect(lines(view)).to eq(%w[due tre quat])
    view.append("tro\n")
    expect(lines(view)).to eq(%w[due tre quattro])
    expect(view.lines).to eq(%w[uno due tre quattro])
    expect(view).not_to be_focusable
  end

  it 'raw bytes: a UTF-8 character split between two chunks is put back together; invalid UTF-8 becomes "?"' do
    view = log(2)
    bytes = "é漢".b
    view.append(bytes[0, 1])
    view.append(bytes[1..] + "\n")
    view.append("a\xffb\n".b)
    expect(lines(view)).to eq(%W[é漢 a?b])
    expect(view.lines).to eq(%W[é漢 a�b])
  end

  it 'control characters and U+2028 become "?", TAB becomes spaces, "\r\n" is the same as "\n"' do
    view = log(3, cols: 20)
    view.append("a\tb\r\n")
    view.append("x\u0001y\u2028z\e[0m\n")
    view.append("\u0301solo\n")
    expect(lines(view)).to eq(["a       b", "x?y?z?[0m", "?solo"])
  end

  # Targeted review of ICH-232: with the egcpool full putstr raises PlaneError, which the fallback of put_text did not
  # catch.
  it "with the egcpool full a long EGC becomes \"?\": append does not raise" do
    view = log(3, cols: 4, max_line_bytes: 6_000_001) # advice of the YARD: lines longer than the default (ICH-596)
    big = ->(c) { "#{c}#{"\u0301" * 3_000_000}\n" }
    expect { view.append(%w[a b c].map(&big).join) }.not_to raise_error
    expect(lines(view).map(&:bytesize)).to eq([6_000_001, 6_000_001, 1])
    expect(lines(view).last).to eq("?")
  end

  it 'a keycap, which notcurses 3.0.18 splits with a piece 0 columns wide, becomes "?": the raw bytes are not rejected' do
    view = log(1, cols: 12)
    view.append("1\uFE0F\u20E3 ok\n")
    expect([view.lines, lines(view)]).to eq([["1\uFE0F\u20E3 ok"], ["? ok"]])
  end

  it "keeps at most max_lines finished lines; clear removes everything" do
    view = log(5, max_lines: 3)
    view.append((1..6).map { |i| "r#{i}\n" }.join)
    view.append("parz")
    expect(view.max_lines).to eq(3)
    expect(view.lines).to eq(%w[r4 r5 r6 parz])
    expect(lines(view)).to eq(%w[r4 r5 r6 parz] + [""])
    expect(view.clear).to equal(view)
    expect(view.lines).to eq([])
    expect(lines(view)).to eq([""] * 5)
  end

  it "append with an empty string does not change the lines, even with an unfinished line (ICH-282)" do
    view = log(3)
    expect(view.append("")).to equal(view) # new view
    expect(view.lines).to eq([])
    view.append("x\n")
    expect(view.append("")).to equal(view) # after a finished line
    expect(view.lines).to eq(%w[x])
    view.clear
    expect(view.append("")).to equal(view) # after clear
    expect(view.lines).to eq([])
    view.append("par")
    view.append("") # with an unfinished line
    view.append("tial\n")
    expect(view.lines).to eq(%w[partial])
    view.append("")
    view.append("next\n")
    expect(view.lines.last).to eq("next")
    view.parent.layout(3, 12)
    app.root.layout(*nc.dims)
    expect(lines(view)).to eq(["partial", "next", ""])
  end

  it "the layout redraws from the lines in memory: a shorter plane shows the last ones" do
    view = log(4)
    view.append("1\n2\n3\n4\n")
    view.layout(2, 12)
    expect(lines(view)).to eq(%w[3 4])
    view.layout(4, 12)
    expect(lines(view)).to eq(%w[1 2 3 4])
  end

  # ICH-230: the unfinished line has a byte limit and "\r" replaces the line.
  def partial_bytes(view) = view.instance_variable_get(:@partial).bytesize

  it '1 MiB without "\n" leaves the unfinished line within max_line_bytes (default 65,536)' do
    view = log(1)
    expect(view.max_line_bytes).to eq(65_536)
    256.times { view.append("x" * 4096) }
    expect(partial_bytes(view)).to eq(65_536)
    view.append("y" * 1_048_576) # also in a single chunk
    expect(view.lines).to eq(["y" * 65_536])
    expect(lines(view)).to eq(["y" * 12])
  end

  it "beyond the limit drops the oldest bytes without splitting a UTF-8 character" do
    view = log(1, max_line_bytes: 4)
    view.append("a漢字") # 7 bytes: the cut at 3 falls inside 漢
    expect(view.lines).to eq(["字"])
    emoji = "😀".b
    view.append(emoji[0, 2]) # half of 😀 at the end: the cut does not touch it
    view.append(emoji[2..])
    expect([view.lines, lines(view)]).to eq([["😀"], ["😀"]])
    view.append("\n#{"\x80" * 10}".b) # invalid UTF-8: skips at most 3 continuation bytes
    expect([view.lines.last, partial_bytes(view)]).to eq(["�", 1])
  end

  it '"\r" without "\n": the view shows the most recent text and the memory stays limited' do
    view = log(2)
    view.append("10%\r20%\r30%")
    expect(lines(view)).to eq(["30%", ""])
    view.append("\r40%\r") # a "\r" at the end does not erase anything
    expect([view.lines, lines(view)]).to eq([["40%"], ["40%", ""]])
    1000.times { |i| view.append("\r#{i}%") }
    expect([view.lines, partial_bytes(view)]).to eq([["999%"], 4])
    view.append("\r") # "\r\n" in two chunks is the same as "\n"
    view.append("\n")
    expect([view.lines, lines(view)]).to eq([["999%"], ["999%", ""]])
  end

  # Review of ICH-230: the "\r" characters at the end counted toward the limit, and the cut removed the text.
  it 'the "\r" characters at the end beyond the limit do not erase the text of the unfinished line' do
    view = log(1, max_line_bytes: 4)
    view.append("abc\r\r\r\r\r")
    expect(view.lines).to eq(["abc"])
    view.append("\n")
    expect(view.lines).to eq(["abc"])
    view = log(1)
    view.append("progress 50%")
    100.times { view.append("\r" * 1000) } # 100,000 bytes of "\r", beyond the default
    expect([view.lines, partial_bytes(view)]).to eq([["progress 50%"], 13])
    # targeted review: the "\r" at the end does not count toward the limit, even with a text as long as the limit
    %w[😀 abcd].each do |text|
      view = log(1, max_line_bytes: 4)
      [text, "\r", "\n"].each { |data| view.append(data) }
      expect(view.lines).to eq([text])
    end
  end

  it '"\r" also applies in the finished lines: the last non-empty piece remains' do
    view = log(3)
    view.append("10%\r20%\nok\r\r\n\r\n")
    expect([view.lines, lines(view)]).to eq([["20%", "ok", ""], ["20%", "ok", ""]])
  end

  # ICH-596: the finished lines have the limit in bytes too.
  it "a finished line that arrived in chunks of 8192 bytes stays within the limit (before: 70,624 bytes)" do
    view = log(1)
    chunk = "x" * 8192
    (300_000 / 8192).times { view.append(chunk) }
    view.append("#{"x" * (300_000 % 8192)}\n")
    expect(view.lines.map(&:bytesize)).to eq([65_536])
  end

  it "a finished line in a single append stays within the limit, with the last bytes" do
    view = log(1)
    view.append("#{"a" * 1_048_575}b\n")
    expect(view.lines).to eq(["#{"a" * 65_535}b"])
  end

  it "the cut of a finished line does not split a UTF-8 character" do
    view = log(1)
    view.append("a#{"漢" * 21_846}\n") # 65,539 bytes: the cut at 3 falls inside the first 漢
    expect(view.lines).to eq(["漢" * 21_845])
  end

  it 'in a finished line the limit applies to the text after the last "\r"' do
    view = log(2)
    view.append("ok#{"\r" * 100_000}\n#{"x" * 100_000}\rdone\n")
    expect(view.lines).to eq(%w[ok done])
  end

  it "the kept lines do not hold the buffer of the chunk they come from" do
    require "objspace"
    retained = ->(str) { ObjectSpace.memsize_of(str) + ObjectSpace.reachable_objects_from(str).grep(String).sum { ObjectSpace.memsize_of(_1) } }
    stored = ->(view) { view.instance_variable_get(:@lines) + [view.instance_variable_get(:@partial)] }
    # 2000 bytes: Ruby copies a short slice into the object, a long one shares the buffer. The unfinished line "q" does
    # not change, but it is the last part of split: it shares the buffer of the whole chunk.
    tail = log(3)
    tail.append("#{"y" * 4_000_000}\r#{"d" * 2000}\n#{"w" * 4_000_000}\n#{"q" * 2000}")
    cut = log(1)
    cut.append("#{"z" * 4_000_000}\r#{"p" * 2000}")
    GC.start
    expect([stored.call(tail).map(&:bytesize), stored.call(cut).map(&:bytesize)]).to eq([[2000, 65_536, 2000], [2000]])
    expect([stored.call(tail).sum(&retained), stored.call(cut).sum(&retained)]).to all(be < 100_000)
  end

  it "validates the arguments; when closed raises ClosedError" do
    view = log(1)
    expect { view.append(:x) }.to raise_error(TypeError)
    expect { described_class.new(app.root, max_lines: 0) }.to raise_error(ArgumentError)
    expect { described_class.new(app.root, max_line_bytes: 3) }.to raise_error(ArgumentError)
    expect { described_class.new(app.root, max_line_bytes: "4") }.to raise_error(TypeError)
    view.close
    expect { view.append("x") }.to raise_error(Notcurses::ClosedError)
    expect { view.clear }.to raise_error(Notcurses::ClosedError)
  end

  # ICH-605: during App#run append and clear redraw the view only once, before the render.
  describe "during App#run" do
    def in_run
      app.post do
        yield
        app.stop
      end
      expect(app.run).to eq(:stop)
    end

    it "several appends in a handler redraw the view only once" do
      view = log(3)
      expect(view).to receive(:redraw).once.and_call_original
      in_run { 3.times { |i| view.append("#{i}\n") } }
      expect(lines(view)).to eq(%w[0 1 2])
    end

    it "in the handler lines is already new and the plane is not; after the render the plane is new. The same with clear" do
      view = log(2)
      view.append("vecchio\n")
      seen = nil
      in_run do
        view.append("nuovo\n")
        seen = [view.lines, lines(view)]
      end
      expect(seen).to eq([%w[vecchio nuovo], ["vecchio", ""]])
      expect(lines(view)).to eq(%w[vecchio nuovo])
      in_run do
        view.clear
        seen = [view.lines, lines(view)]
      end
      expect(seen).to eq([[], %w[vecchio nuovo]])
      expect(lines(view)).to eq(["", ""])
    end

    it "redraw after append updates the plane at once in the handler (advice of the YARD)" do
      view = log(2)
      seen = nil
      in_run { seen = lines(view.append("uno\n").redraw) }
      expect(seen).to eq(["uno", ""])
      in_run do # the render erases what the handler writes on the plane after append
        view.append("due\n")
        view.plane.putstr("zz", y: 0, x: 4)
      end
      expect(lines(view)).to eq(%w[uno due])
    end

    it "a hidden view is not drawn; a later layout shows the last lines" do
      view = log(3)
      in_run do
        view.layout(0, 0)
        view.append("1\n2\n3\n4\n")
      end
      view.layout(3, 12)
      expect(lines(view)).to eq(%w[2 3 4])
    end

    it "a layout between append and render: the render draws at the new size" do
      view = log(3)
      in_run do
        view.append("1\n2\n3\n")
        view.layout(2, 12)
      end
      expect(lines(view)).to eq(%w[2 3])
    end

    it "append and then close of the view, or of App: the render does not touch the closed planes" do
      view = log(2)
      in_run { view.append("x\n").close }
      expect(view).to be_closed
      other = log(2)
      in_run do
        other.append("y\n")
        app.close
      end
      expect(other).to be_closed
    end

    it "with an open Dialog the view below is updated and the focus stays in the Dialog" do
      view = log(2)
      Notcurses::UI::Dialog.new(app, text: "x")
      focused = app.focused
      in_run { view.append("sotto\n") }
      expect([lines(view), app.focused]).to eq([["sotto", ""], focused])
    end

    it "an error of the drawing comes out of run, not of append; the next run does not repeat it" do
      view = log(2)
      allow(view).to receive(:draw).and_raise(Notcurses::PlaneError, "test")
      app.post { view.append("x\n") }
      expect { app.run }.to raise_error(Notcurses::PlaneError, "test")
      in_run {}
    end

    # Review of ICH-605: the views after the one that raises left the queue without being drawn.
    it "an error in the drawing of a view does not prevent the drawing of the views after it" do
      first = log(2)
      second = log(2)
      allow(first).to receive(:draw).and_raise(Notcurses::PlaneError, "test")
      app.post do
        first.append("a\n")
        second.append("b\n")
      end
      expect { app.run }.to raise_error(Notcurses::PlaneError, "test")
      in_run {}
      expect(lines(second)).to eq(["b", ""])
    end

    it "a task that writes during run: the render shows the lines" do
      view = log(2)
      app.async do
        sleep 0.01 # resumes in an iteration of the loop, which ends with a render
        view.append("da un task\n")
        app.stop
      end
      expect(app.run).to eq(:stop)
      expect(lines(view)).to eq(["da un task", ""])
    end

    it "a run that exits without a render: the view is redrawn at the first render of the next run (YARD)" do
      view = log(2)
      app.async do # starts before the first iteration of the loop and stops it: no render
        view.append("prima\n")
        app.stop
      end
      expect(app.run).to eq(:stop)
      expect(lines(view)).to eq(["", ""])
      in_run {}
      expect(lines(view)).to eq(["prima", ""])
      app.post do # the exception of a handler comes out of run before the render
        view.append("dopo\n")
        raise "handler"
      end
      expect { app.run }.to raise_error(RuntimeError, "handler")
      expect(lines(view)).to eq(["prima", ""])
      in_run {}
      expect(lines(view)).to eq(%w[prima dopo])
      app.async do # review of ICH-605: the ensure of a task runs on exit from run, after the last render
        sleep
      ensure
        view.append("fine\n")
      end
      in_run {}
      expect([view.lines, lines(view)]).to eq([%w[prima dopo fine], %w[prima dopo]])
      in_run {}
      expect(lines(view)).to eq(%w[dopo fine])
    end
  end
end
