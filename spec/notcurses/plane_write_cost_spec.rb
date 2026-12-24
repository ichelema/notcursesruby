# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/notcurses.c
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# ICH-594: the writes of Plane read the state of the plane only once and segment
# the text into graphemes only once. The specs count the calls, without time
# thresholds: a slow run does not make them fail.
RSpec.describe Notcurses::Plane, "cost of the writes" do
  include_context "with a notcurses context"

  # FFI functions that read the state of the plane, by kind of state. The
  # functions of the C library are counted: ncplane_dim_x and ncplane_dim_y,
  # ncplane_cursor_x and ncplane_cursor_y are reimplemented in Ruby on top of
  # ncplane_dim_yx and ncplane_cursor_yx (inline_reimpl.rb), and one read would
  # count twice.
  def state_functions
    {
      dims: %i[ncplane_dim_yx],
      cursor: %i[ncplane_cursor_yx],
      scrolling: %i[ncplane_scrolling_p],
      autogrow: %i[ncplane_autogrow_p],
      width: %i[ncstrwidth],
      load: %i[nccell_load nccell_load_ptr]
    }
  end

  # Runs the block and counts the reads of the state of the plane by kind, the
  # width measurements by the C code (ncstrwidth) and the passes of Ruby over
  # the text as graphemes (each_grapheme_cluster and grapheme_clusters).
  #
  # @return [Hash{Symbol => Integer}] zero for what the block does not call
  def count_work
    counts = Hash.new(0)
    active = true
    state_functions.each do |kind, names|
      names.each do |name|
        allow(Notcurses::FFI).to receive(name).and_wrap_original do |original, *args|
          counts[kind] += 1 if active
          original.call(*args)
        end
      end
    end
    segmenting = %i[each_grapheme_cluster grapheme_clusters]
    trace = TracePoint.new(:c_call) do |tp|
      counts[:graphemes] += 1 if tp.defined_class == String && segmenting.include?(tp.method_id)
    end
    begin
      trace.enable { yield }
    ensure
      active = false
    end
    counts
  end

  # At most one read per kind of state.
  def expect_single_read(counts)
    %i[dims cursor scrolling autogrow].each do |kind|
      expect(counts[kind]).to be <= 1, "#{kind}: #{counts[kind]} reads instead of one at most"
    end
  end

  # At most one pass of Ruby over the text as graphemes.
  def expect_single_segmentation(counts)
    expect(counts[:graphemes]).to be <= 1, "#{counts[:graphemes]} passes over the text as graphemes instead of one at most"
  end

  # Child plane of the stdplane, destroyed with its family at the end.
  def with_plane(rows: 10, cols: 200, **opts)
    plane = nc.stdplane.create_child(rows: rows, cols: cols, y: 0, x: 0, **opts)
    yield plane
  ensure
    plane.family_destroy if plane && !plane.closed?
  end

  describe "one cell" do
    it "putegc with an ASCII character and (y, x) reads the state once" do
      with_plane do |p|
        counts = count_work { p.putegc("x", y: 1, x: 2) }
        expect_single_read(counts)
        expect_single_segmentation(counts)
        expect(counts[:width]).to be <= 1
        expect(p.at(y: 1, x: 2).egc).to eq("x")
      end
    end

    it "putegc from the cursor, with an accent and with a wide character, reads the state once" do
      with_plane do |p|
        ["é", "e\u0301", "漢"].each do |egc|
          counts = count_work { p.putegc(egc) }
          expect_single_read(counts)
          expect_single_segmentation(counts)
          expect(counts[:width]).to be <= 1
        end
      end
    end

    it "putegc does not check again a short EGC that it has already written" do
      with_plane do |p|
        ["é", "漢"].each do |egc|
          p.putegc(egc, y: 1, x: 2)
          counts = count_work { p.putegc(egc, y: 1, x: 4) }
          expect(counts[:load]).to eq(0)
          expect(counts[:width]).to eq(0)
          expect(p.at(y: 1, x: 4).egc).to eq(egc)
        end
      end
    end

    it "putegc does not remember a rejected EGC: it rejects it every time" do
      with_plane do |p|
        2.times do
          expect { p.putegc("\u0301", y: 1, x: 2) }.to raise_error(ArgumentError, /zero-width/)
          expect { p.putegc("é", y: 1, x: 2, stained: :yes) }.to raise_error(TypeError)
        end
        expect(p.putegc("é", y: 1, x: 2)).to eq(1)
      end
    end

    it "putegc with stained reads the state once" do
      with_plane do |p|
        counts = count_work { p.putegc("x", y: 1, x: 2, stained: true) }
        expect_single_read(counts)
        expect_single_segmentation(counts)
      end
    end

    it "putc reads the state once" do
      with_plane do |p|
        cell = Notcurses::Cell.new(egc: "x")
        counts = count_work { p.putc(cell, y: 1, x: 2) }
        expect_single_read(counts)
        expect_single_segmentation(counts)
        expect(p.at(y: 1, x: 2).egc).to eq("x")
      end
    end
  end

  describe "lines" do
    it "hline reads the state once" do
      with_plane do |p|
        counts = count_work { p.hline("-", 10, y: 1, x: 0) }
        expect_single_read(counts)
        expect_single_segmentation(counts)
        expect(p.at(y: 1, x: 9).egc).to eq("-")
      end
    end

    it "hline from the cursor reads the state once" do
      with_plane do |p|
        counts = count_work { p.hline("-", 10) }
        expect_single_read(counts)
      end
    end

    it "vline reads the state once" do
      with_plane do |p|
        counts = count_work { p.vline("|", 5, y: 0, x: 3) }
        expect_single_read(counts)
        expect_single_segmentation(counts)
        expect(p.at(y: 4, x: 3).egc).to eq("|")
      end
    end
  end

  describe "text" do
    {
      "ASCII" => "ciao mondo",
      "wide characters" => "漢字漢字漢字",
      "letters with a combining accent" => "e\u0301" * 5
    }.each do |name, text|
      it "putstr with #{name} reads the state once and measures the width once" do
        with_plane do |p|
          counts = count_work { p.putstr(text, y: 1, x: 2) }
          expect_single_read(counts)
          expect_single_segmentation(counts)
          expect(counts[:width]).to be <= 1
          expect(p.cursor).to eq([1, 2 + Notcurses.strwidth(text)])
        end
      end

      it "putstr from the cursor with #{name} reads the state once" do
        with_plane do |p|
          counts = count_work { p.putstr(text) }
          expect_single_read(counts)
          expect_single_segmentation(counts)
          expect(counts[:width]).to be <= 1
        end
      end
    end

    it "putstr with align: reads the state once" do
      with_plane do |p|
        counts = count_work { p.putstr("ciao", y: 1, align: :center) }
        expect_single_read(counts)
        expect_single_segmentation(counts)
      end
    end

    it "printf reads the state once" do
      with_plane do |p|
        counts = count_work { p.printf("%s-%d", "ab", 3, y: 1, x: 0) }
        expect_single_read(counts)
        expect_single_segmentation(counts)
        expect(p.cursor).to eq([1, 4])
      end
    end

    it "puttext on three rows reads the state once" do
      with_plane(rows: 5, cols: 12) do |p|
        counts = count_work { p.puttext("uno due tre quattro cinque sei", y: 0) }
        expect_single_read(counts)
        expect_single_segmentation(counts)
        expect(p.at(y: 2, x: 0).egc).to eq("c")
      end
    end

    it "putstr on a plane that does not scroll does not read the state again between two segments" do
      long = "\u0301" * 3
      with_plane(rows: 2, cols: 10) do |p|
        counts = count_work { p.putstr("a#{long}b#{long}cde", y: 0, x: 0) }
        expect_single_read(counts)
        expect_single_segmentation(counts)
        expect(p.cursor).to eq([0, 5])
      end
    end

    it "putstr with a ZWJ splits the text and measures the pieces without segmenting again" do
      text = "👩\u200D🚀abc"
      with_plane do |p|
        counts = count_work { p.putstr(text, y: 1, x: 0) }
        expect_single_read(counts)
        expect_single_segmentation(counts)
        expect(p.cursor).to eq([1, Notcurses.strwidth(text)])
      end
    end

    it "putstr with an EGC of 6 MB segments the text and measures the width once" do
      with_plane(rows: 2, cols: 10) do |p|
        counts = count_work { p.putstr(NcHelpers.big_egc, y: 0, x: 0) }
        expect_single_read(counts)
        expect_single_segmentation(counts)
        expect(counts[:width]).to be <= 1
        expect(p.cursor).to eq([0, 1])
      end
    end
  end

  describe "on a plane that scrolls or grows" do
    it "putstr of a text that fits reads the state once" do
      with_plane(rows: 3, cols: 20, vscroll: true) do |p|
        counts = count_work { p.putstr("ciao", y: 1, x: 2) }
        expect_single_read(counts)
        expect_single_segmentation(counts)
      end
    end

    it "putstr on a plane that grows to the right writes the whole text also with several segments" do
      long = "\u0301" * 3
      with_plane(rows: 1, cols: 3, autogrow: true) do |p|
        expect(p.putstr("a#{long}b#{long}cde", y: 0, x: 0)).to eq(5)
        expect(p.dims).to eq([1, 5])
        expect(%w[a b c d e].each_with_index.map { |egc, x| p.at(y: 0, x: x).egc[0] == egc }).to all(be(true))
      end
    end
  end
end
