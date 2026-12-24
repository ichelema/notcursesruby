# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module UI
    # Last lines of a growing text, for example the output of a {Subprocess} or
    # of an {FdPlane}. The lines are kept in Ruby (at most max_lines): the plane
    # never scrolls, so a resize redraws everything without the bug of the
    # permuted rows of notcurses 3.0.18.
    #
    # {#append} also accepts the raw bytes of the reader thread: the unfinished
    # line (also a UTF-8 character split between two chunks) is set aside until
    # the next "\n". Each line, finished or not, keeps at most max_line_bytes
    # bytes: beyond the limit the oldest bytes are dropped, and the line then
    # begins at the start of a UTF-8 character. "\r" replaces the line: the last
    # non-empty piece between two "\r" remains, and the limit applies to that
    # piece, so a progress bar shows the last value ("10%\r20%\r30%" shows
    # "30%") and its memory stays limited. The "\r" characters at the end do not
    # erase anything: "\r\n" is the same as "\n", even in two chunks. Memory of
    # the lines in the worst case: max_lines lines of max_line_bytes bytes, plus
    # the unfinished line (with the defaults 1000 lines of 65,536 bytes, 62.5
    # MiB). To keep longer lines raise max_line_bytes. The text is cleaned only
    # when it is drawn, only for the visible lines (invalid UTF-8 and control
    # characters become "?", TAB becomes spaces). It does not take the focus.
    #
    # Drawing: during {App#run} {#append} and {#clear} change {#lines} at once,
    # but the plane is redrawn only once, before the next render: a stream of
    # chunks costs one drawing per render, not one per chunk. Inside a handler,
    # therefore, the plane still shows the earlier text: to read it updated call
    # {#redraw}, and what the handler writes on the plane after {#append} is
    # erased by the render. An error of the drawing propagates out of {App#run}.
    # If run exits without a render (because a handler raises an exception,
    # because a task stops the loop before the first iteration, or because of an
    # {#append} in the ensure of a task, which runs when run exits), the view is
    # redrawn at the first render of the next run. Outside run the drawing is
    # immediate.
    #
    # Threads: {#append} only from the thread of the loop; the reader thread
    # passes the data with {EventLoop#post}. Without queue_limit
    # ({EventLoop#initialize}) a process that writes faster than the loop makes
    # the queue and the memory grow; with queue_limit the reader thread waits
    # when the queue is full, and the process waits on the pipe.
    #
    # @example
    #   app = Notcurses::UI::App.new(nc, queue_limit: 64)
    #   log = Notcurses::UI::LogView.new(app.root)
    #   Notcurses::Subprocess.new(log.plane, 'ping', '-c', '3', 'localhost') do |_s, bytes|
    #     app.post { log.append(bytes) unless log.closed? }
    #   end
    class LogView
      include Component

      # @return [Integer] lines kept in memory
      attr_reader :max_lines

      # @return [Integer] maximum number of bytes kept in each line, finished or
      #   not, after the last "\r"; a "\r" at the end of the unfinished line
      #   does not count. {#lines} can return more bytes: it replaces the
      #   invalid bytes with U+FFFD (3 bytes)
      attr_reader :max_line_bytes

      # @param parent [Container] container
      # @param max_lines [Integer] finished lines to keep, >= 1: the oldest ones
      #   are dropped first
      # @param max_line_bytes [Integer] bytes to keep in each line, finished or
      #   not, >= 4 (a UTF-8 character split at the end of the unfinished line
      #   must fit): the oldest ones are dropped first; a "\r" at the end does
      #   not count
      # @param channels [Channels, Integer] colors of the text and of the
      #   background
      # @param size [Integer, nil] fixed size in the container, >= 1
      # @param weight [Integer, nil] share of the remaining space, >= 1 (default 1)
      # @raise [ArgumentError] if max_lines is less than 1, if max_line_bytes is
      #   less than 4, with size and weight together, if channels has the
      #   background with alpha :highcontrast
      # @raise [TypeError] if an argument has the wrong type
      # @raise [ClosedError] if the container is closed
      def initialize(parent, max_lines: 1000, max_line_bytes: 65_536, channels: 0, size: nil, weight: nil)
        @max_lines = Util.integer!(max_lines, "max_lines", 1..Util::NONNEG_INT.max)
        @max_line_bytes = Util.integer!(max_line_bytes, "max_line_bytes", 4..Util::NONNEG_INT.max)
        @channels = Util.plane_channels_value(channels, "channels")
        @lines = []
        @partial = "".b
        attach_component!(parent, size: size, weight: weight)
      end

      # Adds text and redraws: during {App#run} before the next render, outside
      # run at once. In each line "\r" replaces the text before it (the last
      # non-empty piece remains); each line, finished or not, keeps at most
      # {#max_line_bytes} bytes of that piece, the last ones.
      #
      # @param data [String] text or raw bytes, also with unfinished lines
      # @return [self]
      # @raise [TypeError] if data is not a String
      # @raise [ClosedError] if the component is closed
      def append(data)
        to_ptr
        raise TypeError, "data must be String, not #{data.class}" unless data.is_a?(String)

        parts = (@partial + data.b).split("\n", -1)
        partial = parts.pop || "".b # "".split("\n", -1) is []
        text = bound(partial)
        text = "".b + text if text.equal?(partial) # the last part of split shares the buffer of the whole chunk
        # a single "\r" at the end is enough for "\r\n" in two chunks; outside the limit, so it does not remove text in
        # the cut
        text << "\r" if partial.end_with?("\r")
        @partial = text
        @lines.concat(parts.map { |line| bound(line) })
        @lines.shift(@lines.size - @max_lines) if @lines.size > @max_lines
        changed
      end

      # Removes all the lines and redraws, like {#append}.
      #
      # @return [self]
      # @raise [ClosedError] if the component is closed
      def clear
        to_ptr
        @lines.clear
        @partial = "".b
        changed
      end

      # @return [Array<String>] lines in memory, with the unfinished line at the
      #   end if there is one (the text after "\r", without the "\r" characters
      #   at the end); UTF-8, with the invalid bytes replaced by U+FFFD
      def lines
        all = @partial.empty? ? @lines : @lines + [@partial[latest(@partial)]]
        all.map { |line| line.dup.force_encoding(Encoding::UTF_8).scrub }
      end

      private

      # During run a single drawing per render (ICH-605): 2.8 ms for a 60x200 plane, against 0.08 ms for append.
      def changed
        @app.running? ? @app.redraw_later(self) : redraw
        self
      end

      # Bytes of the most recent text of line: the last non-empty piece between two "\r", without the "\r" characters at
      # the end.
      def latest(line)
        stop = line.rindex(/[^\r]/)&.succ || 0
        cr = stop.positive? && line.rindex("\r", stop - 1)
        (cr ? cr + 1 : 0)...stop
      end

      # The most recent text of line ({latest}) without the oldest bytes beyond max_line_bytes: line itself if it does
      # not change, otherwise a new String, because a long slice shares the buffer of line and the kept line would hold
      # the whole chunk (ICH-596: 20 lines of 4 MB cut to 65,536 bytes held 80 MB). The cut begins at the start of a
      # UTF-8 character: it skips at most 3 continuation bytes (0b10xxxxxx), as many as a valid character has. With
      # max_line_bytes >= 4 the cut stays before the last byte and does not touch a character split at the end.
      def bound(line)
        range = latest(line)
        cut = range.begin
        if range.size > @max_line_bytes
          cut = range.end - @max_line_bytes
          stop = cut + 3
          cut += 1 while cut < stop && (line.getbyte(cut) & 0xC0) == 0x80
        end
        return line if cut.zero? && range.end == line.bytesize

        "".b + line.byteslice(cut...range.end)
      end

      def draw
        rows = @plane.dim_y
        @plane.set_base(egc: " ", channels: @channels)
        @plane.channels = @channels
        shown = @partial.empty? ? @lines.last(rows) : @lines.last(rows - 1) << @partial[latest(@partial)]
        shown.each_with_index { |line, y| put_text(y, Text.clean(line)) }
      end
    end
  end
end
