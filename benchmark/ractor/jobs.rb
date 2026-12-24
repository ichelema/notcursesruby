# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/visual.c
# frozen_string_literal: true

# Study ICH-601: computing workloads in pure Ruby for the Ractors, without
# notcurses. Each workload is a module with self.call: a module is shareable
# (Ractor.shareable?), so it can be passed to Ractor.new on Ruby 3.1-4.0, while
# a lambda written in the main program cannot (its self, main, is not
# shareable). The inputs are frozen strings: they pass to a Ractor without a
# copy.
#
# - Segment: counts the graphemes of a text (like Notcurses.strwidth before it
#   writes a long line).
# - PlotData: reads a CSV of numbers and computes the moving average, the
#   samples of a Plot.
# - Pixels: converts an RGBA image to grayscale and halves it, the bytes for
#   Visual.from_rgba or Visual.blit_rgba. Decoding with notcurses
#   (ncvisual_from_file) in another Ractor works only with a context open in the
#   main Ractor (notcurses_init installs the image engine, media/shim.c:12), and
#   rule 3 excludes it: notcurses stays in only one thread at a time.
module Jobs
  # Counts the graphemes of the text.
  module Segment
    def self.call(text) = text.each_grapheme_cluster.count
  end

  # Moving average over window values of a CSV of numbers, one line per number.
  module PlotData
    def self.call(csv, window = 50)
      values = csv.each_line.map(&:to_f)
      sum = 0.0
      values.each_with_index.map do |v, i|
        sum += v
        sum -= values[i - window] if i >= window
        sum / [i + 1, window].min
      end
    end
  end

  # Grayscale and half the size: returns [RGBA bytes, rows, cols].
  module Pixels
    def self.call(rgba, rows, cols)
      out_rows = rows / 2
      out_cols = cols / 2
      src = rgba.unpack("C*")
      out = Array.new(out_rows * out_cols * 4)
      out_rows.times do |y|
        out_cols.times do |x|
          i = (((y * 2) * cols) + (x * 2)) * 4
          grey = ((src[i] * 299) + (src[i + 1] * 587) + (src[i + 2] * 114)) / 1000
          o = ((y * out_cols) + x) * 4
          out[o] = out[o + 1] = out[o + 2] = grey
          out[o + 3] = src[i + 3]
        end
      end
      [out.pack("C*"), out_rows, out_cols]
    end
  end

  # A job that raises, for the error path.
  module Fail
    def self.call(*) = raise(ArgumentError, "job fallito")
  end

  # A long job that checks the cancellation (Notcurses::UI::Job.cancelled?:
  # notcurses must be loaded).
  module Spin
    def self.call(seconds)
      t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      n = 0
      until Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0 > seconds
        n += 1
        return [:cancelled, n] if (n % 1000).zero? && Notcurses::UI::Job.cancelled?
      end
      [:done, n]
    end
  end

  # Deterministic and frozen inputs, of size scale: with 1 each job lasts about
  # 140-210 ms on one core (Ruby 3.1.7, 3.4.12 and 4.0.7, compute.rb).
  def self.inputs(scale = 1)
    {
      Segment => [((("é漢a" * 50) + "\n") * (6_000 * scale)).freeze],
      PlotData => [(Array.new(900_000 * scale) { |i| ((i * 7919) % 1000).to_s }.join("\n") + "\n").freeze],
      Pixels => [Array.new(960 * scale * 1280 * 4) { |i| (i * 31) & 0xff }.pack("C*").freeze, 960 * scale, 1280]
    }
  end
end
