# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Text field (+ncreader+): it collects the input in a plane, with the cursor,
  # the arrow keys, Backspace and the editing shortcuts in readline style.
  #
  # The reader takes ownership of the plane that it receives (see {Widget}),
  # which becomes the view of the text; the C code keeps a hidden copy of the
  # text in a second plane, a child of the stdplane. On close it destroys both.
  # The text does not wrap: at the end of a row the cursor stays on the last
  # column and the next character overwrites it; the arrow keys change row. A
  # zero-width character (U+FE0F, ZWJ, U+200B, an isolated combining mark)
  # written on the last column is discarded.
  #
  # The wrapper protects the view and the hidden copy, which the C code keeps
  # aligned without checks (a misalignment terminates the process with an
  # assertion or reads outside the plane): it rejects planes with scrolling or
  # autogrow, puts the cursor of the view back in its place before each
  # operation, and raises WidgetError if in the meantime the plane was resized,
  # or scrolling or autogrow was enabled on it. Do not write on the plane of the
  # reader, nor on the hidden copy: the copy is a child of the stdplane that can
  # be reached by navigating the pile (for example with {Plane#below}), and the
  # wrapper does not protect it.
  #
  # Each redraw of the C code turns on the terminal cursor and moves it into the
  # field (+notcurses_cursor_enable+), even without NCREADER_OPTION_CURSOR. With
  # cursor: false the wrapper immediately puts it back as requested by the last
  # call to {Context#cursor_enable} or {Context#cursor_disable}, or hidden if
  # there was none, even after a reader with cursor: true (without a tty the C
  # code does not turn it off); with cursor: true the reader shows it in the
  # field and the close turns it off. When a reader with cursor: true and one
  # with cursor: false are open together, the last operation decides: the cursor
  # stays as it was left by the reader that redrew last.
  #
  # 3.0.18 bugs to know about:
  # - NCREADER_OPTION_HORSCROLL is not offered: with horizontal scrolling two
  #   wide glyphs are enough to terminate the process (assertion
  #   +xproject >= 0+, reader.c:90) and {#contents} loses the text that has left
  #   the view; NCREADER_OPTION_VERSCROLL is not implemented;
  # - the channels and the style of the text (+tchannels+, +tattrword+) have no
  #   effect and are not offered.
  #
  # @example
  #   plane = nc.stdplane.create_child(rows: 1, cols: 30, y: 5, x: 2)
  #   reader = Notcurses::Reader.new(plane, cursor: true)
  #   until (ev = nc.get).id == Notcurses::Key::ENTER
  #     nc.render if reader.offer_input(ev)
  #   end
  #   name = reader.contents
  #   reader.close
  class Reader
    include Widget
    extend Resource::ClassMethods

    # Private fields of +struct ncreader+ up to textarea (notcurses 3.0.18,
    # src/lib/internal.h:213-222): the public API does not give the hidden plane
    # of the text. The workaround for column 0 uses them only through text_area,
    # which checks the version of the library and the fields.
    #
    # @api private
    class Internals < ::FFI::Struct
      layout :ncp, :pointer, :tchannels, :uint64, :tattrs, :uint32, :textarea, :pointer
    end
    private_constant :Internals

    # Bit of the stylemask that notcurses 3.0.18 does not use (the NCSTYLE_*
    # styles go up to 0x0010): it marks the cells of the hidden copy during
    # Backspace, Ctrl+U and Ctrl+W (see {#offer_input}).
    RECOPY_STYLE = 0x8000
    private_constant :RECOPY_STYLE

    # Creates the reader on the plane (+ncreader_create+), which is cleared.
    #
    # @param plane [Plane] plane owned by the wrapper, not the stdplane, not
    #   already owned by a widget, without scrolling or autogrow: its ownership
    #   passes to the reader
    # @param no_cmd_keys [Boolean] NCREADER_OPTION_NOCMDKEYS: do not handle the
    #   shortcuts with Ctrl and Alt (they are left to the application)
    # @param cursor [Boolean] NCREADER_OPTION_CURSOR: the reader shows the
    #   terminal cursor in the field and turns it off on close; with false the
    #   cursor stays as the application requested with {Context#cursor_enable}
    #   or {Context#cursor_disable}, even after a reader with cursor: true. When
    #   a reader with cursor: true and one with cursor: false are open together,
    #   the last operation decides (see the description of the class)
    # @raise [WidgetError] if +ncreader_create+ fails (the plane is then
    #   destroyed); if the plane is the stdplane, already belongs to a widget,
    #   is not owned, scrolls or grows by itself; inside a callback called by
    #   notcurses
    # @raise [TypeError] if an option is not true or false
    # @raise [ClosedError] if the plane is closed
    def initialize(plane, no_cmd_keys: false, cursor: false)
      Guard.run do
        claim_plane!(plane)
        ctx = Util.context_of(plane)
        ctx.check_not_in_callback!("Reader.new", WidgetError)
        opts = FFI::NcReaderOptions.new
        opts[:flags] = Util.flag(no_cmd_keys, FFI::NCREADER_OPTION_NOCMDKEYS, "no_cmd_keys") |
          Util.flag(cursor, FFI::NCREADER_OPTION_CURSOR, "cursor")
        @no_cmd_keys = no_cmd_keys
        @manage_cursor = cursor
        # ncplane_put would scroll or grow only the view (reader.c:90-104)
        view = Util.ptr_of(plane, Plane, "plane")
        raise WidgetError, "il piano di un reader non può avere lo scrolling attivo" if FFI.ncplane_scrolling_p(view)
        raise WidgetError, "il piano di un reader non può avere l'autogrow attivo" if FFI.ncplane_autogrow_p(view)

        ptr = FFI.ncreader_create(view, opts)
        if ptr.null?
          plane_destroyed_on_failure!(plane)
          raise WidgetError, "ncreader_create ha restituito NULL (il piano è stato distrutto)"
        end
        attach!(ptr, plane)
        # the hidden copy starts empty with the cursor at (0, 0): this makes the view start in the same way
        FFI.ncreader_clear(ptr)
        @dims = [FFI.ncplane_dim_y(view), FFI.ncplane_dim_x(view)]
        @cursor = cursor_at(view)
      end
    end

    # Plane of the reader (+ncreader_plane+): the same Plane passed to
    # {#initialize}, the view of the text.
    #
    # @return [Plane]
    # @raise [ClosedError] if the reader is closed
    def plane = Guard.run { @context.plane_for(FFI.ncreader_plane(to_ptr)) }

    # Passes an event to the reader and redraws, without a render. It consumes:
    # - the text of the event ({Input#eff_text}), written one codepoint at a
    #   time with +ncreader_write_egc+, even if the write fails (for Esc it
    #   returns true and writes nothing);
    # - Backspace, which deletes the character before the cursor;
    # - the arrow keys, even when the cursor cannot move;
    # - without no_cmd_keys: Ctrl+B and Ctrl+F (one character back and forward),
    #   Ctrl+A and Ctrl+E (start and end of the row), Ctrl+U (deletes back to
    #   the start of the row), Ctrl+W (deletes the word before the cursor),
    #   Alt+b and Alt+f (one word back and forward). The letters with Ctrl are
    #   uppercase, as notcurses produces them.
    # It does not consume the key releases, the other special keys (Enter, F1,
    # ...) or the other combinations with Ctrl or Alt. The events that are not
    # text go to +ncreader_offer_input+.
    #
    # The wrapper writes the text, as the C code would (reader.c:404-410), to
    # avoid two 3.0.18 bugs: with 4 codepoints the C code reads past the
    # eff_text array, and a TAB in the last column makes it write one cell past
    # the row (past the plane on the last row, notcurses.c:1939, 1959-1960):
    # there the wrapper writes a space, the result that the C code intends. A
    # zero-width character in the last column (for example the U+FE0F of "❤️",
    # which arrives on its own) is discarded and counts as written: the C code
    # would move the cursor past the row, losing the text that follows, and
    # Backspace with a Left arrow would terminate the process. Another bug,
    # worked around: Backspace at the start of a row after the first moves to
    # the row above only in the hidden copy (reader.c:265); the wrapper also
    # moves the view (otherwise the next Left arrow terminates the process) and
    # the terminal cursor. Also: Backspace, Ctrl+U and Ctrl+W on a wide glyph
    # left its right half in the view, and the next wide glyph at the end of the
    # row wrote past the plane (notcurses.c:1960-1964): the wrapper clears the
    # view before these keys, and the redraw of the C code copies it again from
    # the hidden copy. The redraw, however, did not copy the width of the right
    # halves of the remaining wide glyphs (+cellcmp_and_dupfar+ does not compare
    # it, internal.h:1510-1523), and {Plane#at} on those cells did not return
    # the glyph: the wrapper marks the cells of the hidden copy during the call,
    # so the redraw copies every changed cell with its width. Finally,
    # Backspace, Ctrl+U and Ctrl+W did not delete the character in column 0: the
    # C code deletes by writing "" with +ncplane_putegc_yx+, which fails in
    # column 0 ((unsigned)x + cols - 1 with cols 0, notcurses.c:1886). The
    # wrapper clears that cell in the view and in the hidden copy, with both
    # halves of a wide glyph; Ctrl+W stops earlier, as in the C code, on a
    # separator (for example a space) in column 0. Backspace after a wide glyph
    # moved the cursors to its right half, because the C code deletes the column
    # before the cursor and moves the cursors there (reader.c:263-265), and the
    # next character left a hole in the row (ICH-581): the wrapper moves the
    # cursors of the hidden copy, of the view and, with cursor: true, of the
    # terminal to the first column of the glyph.
    #
    # @param input [Input] event, for example from {Context#get}
    # @return [Boolean] true if the reader has consumed the event; also false
    #   for an empty event (id 0 or 0xffffffff)
    # @raise [WidgetError] if the plane of the reader was modified from outside;
    #   if the cursor of the view does not go back to its place
    #   (+ncplane_cursor_move_yx+ fails), before the C call; if the cell in
    #   column 0 cannot be cleared (+ncplane_putc_yx+ fails)
    # @raise [TypeError] if input is not an Input
    # @raise [ClosedError] if the reader is closed
    def offer_input(input)
      Guard.run do
        to_ptr # ClosedError before the errors of the event (ICH-789)
        ni = input_struct(input)
        return false if ni.nil?

        # reads of the event before the redraw: the methods of input are user code and can close the reader, which
        # prepare! reads afterwards (ICH-789)
        release = input.release?
        mods = input.modifiers
        id = input.id
        plain = !release && !mods.anybits?(FFI::NCKEY_MOD_CTRL | FFI::NCKEY_MOD_ALT)
        eff_text = (plain && !Key.synthesized?(id)) ? Util.string!(input.eff_text, "input.eff_text") : nil
        y, x = @cursor
        backspace = plain && id == Key::BACKSPACE
        wrap = backspace && x.zero? && y.positive?
        # Backspace, Ctrl+U and Ctrl+W delete only in the hidden copy, and the
        # redraw copies a cell only if EGC, style or channels are different,
        # without comparing the width (cellcmp_and_dupfar,
        # internal.h:1510-1523): a wide right half would stay in the view. Once
        # it is cleared, the view is copied again, but its empty cells have EGC
        # "" like the right halves of the hidden copy, which the redraw would
        # leave with width 0 (ICH-484). With RECOPY_STYLE on every cell of the
        # hidden copy, which the C code deletes with style 0, the redraw copies
        # every changed cell, also in the later redraws of Ctrl+U and Ctrl+W;
        # then the style goes back to 0 in both planes.
        ctrl = !@no_cmd_keys && !release && mods.anybits?(FFI::NCKEY_MOD_CTRL)
        deletion = backspace ? :backspace : (ctrl && x.positive? && {0x55 => :line, 0x57 => :word}[id])
        redraw do |ptr|
          if eff_text
            eff_text.each_char { |egc| put_egc(ptr, egc) }
            return true
          end
          text = deletion && text_area(ptr)
          wide_start = wide_glyph_start(text, y, x) if text && backspace && x >= 2
          if deletion
            FFI.ncplane_erase(Util.ptr_of(@plane, Plane, "plane"))
            FFI.ncplane_format(text, 0, 0, 0, 0, RECOPY_STYLE) if text
            move_view_cursor!(y, x)
          end
          consumed =
            begin
              FFI.ncreader_offer_input(ptr, ni)
            ensure
              [text, Util.ptr_of(@plane, Plane, "plane")].each { |plane| FFI.ncplane_format(plane, 0, 0, 0, 0, 0) } if text
            end
          wrap_backspace(y - 1) if wrap
          rewind_wide_backspace(text, y, wide_start) if wide_start
          @cursor = view_cursor
          clear_column_zero!(text, deletion, y, x) if text
          consumed
        end
      end
    end

    # Writes text at the cursor position (+ncreader_write_egc+, one notcurses
    # EGC at a time) and redraws, without a render. At the end of the row the
    # cursor stays on the last column and the text that follows overwrites it; a
    # zero-width character on the last column is discarded (see {#offer_input}).
    #
    # notcurses splits some Ruby graphemes into more than one EGC (the keycap
    # "1️⃣", the flags, the Devanagari conjuncts such as "क्ष"), and
    # +ncreader_write_egc+ writes only the first EGC of the string: the wrapper
    # passes the pieces one at a time, following the segmentation of notcurses
    # (+nccell_load+). A split grapheme therefore takes more than one cell.
    # Kitty 0.51 draws a conjunct 1 column wide even when it is in two cells: on
    # Kitty write the text of {Notcurses.break_conjuncts}; the wrapper does not
    # change the text that the user types ({#offer_input}).
    #
    # @param text [String] UTF-8 text, without control characters except "\t"
    #   (it becomes spaces up to the next tab stop)
    # @return [self]
    # @raise [WidgetError] if +ncreader_write_egc+ fails (for example a wide
    #   glyph that does not fit in the last column): the text before it stays
    #   written; if +nccell_load+ cannot split the text (for example with the
    #   egcpool of the view full), with the text before it written; if the plane
    #   of the reader was modified from outside; if the cursor of the view does
    #   not go back to its place (+ncplane_cursor_move_yx+ fails), before the C
    #   call
    # @raise [TypeError, ArgumentError] if text is not a valid String, or if
    #   notcurses would load a piece of it as a character of 16 MiB or more,
    #   which does not fit in any egcpool (before writing)
    # @raise [ClosedError] if the reader is closed
    def write(text)
      Guard.run do
        redraw do |ptr|
          str = Util.string!(text, "text")
          raise ArgumentError, "text = #{Util.shown(text)} contiene caratteri di controllo" if str.match?(/[\p{Cc}&&[^\t]]/)

          view = Util.ptr_of(@plane, Plane, "plane")
          if str.bytesize > Util::MAX_EGC_BYTES
            # the whole text before the first write: a piece that is too long does not leave the text before it written
            check = Plane.instance_method(:long_pieces!).bind(@plane)
            str.each_grapheme_cluster { |g| check.call(view, g) }
          end
          cell = FFI::NcCell.new
          str.each_grapheme_cluster do |g|
            off = 0
            while off < g.bytesize
              len = FFI.nccell_load(view, cell, g.byteslice(off..))
              FFI.nccell_release(view, cell) # only the length is needed: free the stash in the pool of the view now
              Util.check!(len, WidgetError, "nccell_load(#{g.byteslice(off..).inspect})") # -1: for example a full pool
              # a piece that cuts a codepoint (U+2028 gives 1 byte): the rest goes to the C code, which rejects it
              egc = g.byteslice(off, len)
              egc = g.byteslice(off..) if egc.empty? || !egc.valid_encoding?
              Util.check!(put_egc(ptr, egc), WidgetError, "ncreader_write_egc(#{egc.inspect})")
              off += egc.bytesize
            end
          end
          self
        end
      end
    end

    # Text of the reader: the rows of the view, joined without separators,
    # skipping the empty cells; a wide glyph appears once (like
    # +ncreader_contents+).
    #
    # 3.0.18 bug, worked around: +ncreader_contents+ is +ncplane_contents+ on
    # the view, which at every call leaves in the egcpool of the view a copy of
    # each EGC of more than 4 bytes (the pool grows up to the limit of 16 MiB,
    # then the read fails): the wrapper reads the cells of the view one by one,
    # like {Plane#contents}.
    #
    # @return [String]
    # @raise [PlaneError] if reading a cell fails
    # @raise [ClosedError] if the reader is closed
    def contents
      Guard.run do
        to_ptr
        view_contents
      end
    end

    # Deletes the text and moves the cursor back to (0, 0) (+ncreader_clear+),
    # without redrawing and without moving the terminal cursor.
    #
    # @return [self]
    # @raise [ClosedError] if the reader is closed
    def clear
      Guard.run do
        FFI.ncreader_clear(to_ptr)
        @cursor = view_cursor
        self
      end
    end

    # Moves the cursor one column to the left (+ncreader_move_left+); from
    # column 0 it goes to the last column of the row above. Redraws.
    #
    # @return [Boolean] false if the cursor was at (0, 0)
    # @raise [WidgetError] if the plane of the reader was modified from outside;
    #   or if the cursor of the view does not go back to its place
    # @raise [ClosedError] if the reader is closed
    def move_left = moved?(redraw { |ptr| FFI.ncreader_move_left(ptr) })

    # Moves the cursor one column to the right (+ncreader_move_right+), also
    # over empty cells; from the last column it goes to the start of the row
    # below. Redraws.
    #
    # @return [Boolean] false if the cursor was on the last column of the last
    #   row
    # @raise [WidgetError] if the plane of the reader was modified from outside;
    #   or if the cursor of the view does not go back to its place
    # @raise [ClosedError] if the reader is closed
    def move_right = moved?(redraw { |ptr| FFI.ncreader_move_right(ptr) })

    # Moves the cursor one row up, in the same column (+ncreader_move_up+).
    # Redraws.
    #
    # @return [Boolean] false if the cursor was on the first row
    # @raise [WidgetError] if the plane of the reader was modified from outside;
    #   or if the cursor of the view does not go back to its place
    # @raise [ClosedError] if the reader is closed
    def move_up = moved?(redraw { |ptr| FFI.ncreader_move_up(ptr) })

    # Moves the cursor one row down, in the same column (+ncreader_move_down+).
    # Redraws.
    #
    # @return [Boolean] false if the cursor was on the last row
    # @raise [WidgetError] if the plane of the reader was modified from outside;
    #   or if the cursor of the view does not go back to its place
    # @raise [ClosedError] if the reader is closed
    def move_down = moved?(redraw { |ptr| FFI.ncreader_move_down(ptr) })

    private

    # +ncreader_destroy+ with NULL in place of the char** of the text: the text
    # must be read first, with {#contents}. With cursor: true the C code turns
    # off the cursor.
    def destroy_native
      Guard.run do
        FFI.ncreader_destroy(to_ptr, nil)
        @context.cursor_state_unknown! if @manage_cursor
      end
    end

    # Cursor of the view, read directly with the FFI on the pointer of
    # Util.ptr_of: cursor is a method of Plane that calls to_ptr (ICH-789).
    def view_cursor
      Guard.run { cursor_at(Util.ptr_of(@plane, Plane, "plane")) }
    end

    # Origin of the view relative to the pile, read directly with the FFI
    # (ICH-789).
    def view_abs_yx
      Guard.run do
        ptr = Util.ptr_of(@plane, Plane, "plane")
        y = ::FFI::MemoryPointer.new(:int)
        x = ::FFI::MemoryPointer.new(:int)
        FFI.ncplane_abs_yx(ptr, y, x)
        [y.read_int, x.read_int]
      end
    end

    def cursor_at(ptr)
      y = ::FFI::MemoryPointer.new(:uint)
      x = ::FFI::MemoryPointer.new(:uint)
      FFI.ncplane_cursor_yx(ptr, y, x)
      [y.read_uint, x.read_uint]
    end

    # Content of the view, read directly with the FFI on the pointer of
    # Util.ptr_of: contents is a method of Plane that calls to_ptr, closed? and
    # dims (ICH-789). unpooled_egc of Plane receives the pointer.
    def view_contents
      Guard.run do
        ptr = Util.ptr_of(@plane, Plane, "plane")
        rows = FFI.ncplane_dim_y(ptr)
        cols = FFI.ncplane_dim_x(ptr)
        unpooled = Plane.instance_method(:unpooled_egc)
        out = String.new(encoding: Encoding::BINARY)
        cell = FFI::NcCell.new
        begin
          rows.times do |yy|
            cols.times do |xx|
              len = FFI.ncplane_at_yx_cell(ptr, yy, xx, cell)
              if len.negative?
                out << unpooled.bind_call(@plane, ptr, yy, xx)
                next
              end

              egc = FFI.nccell_extended_gcluster(ptr, cell)
              out << egc if len.positive? && egc != "\n" # the cell that ncplane_put leaves after a newline
            end
          end
        ensure
          FFI.nccell_release(ptr, cell)
        end
        out.force_encoding(Encoding::UTF_8)
      end
    end

    # Checks the view before an operation that the C code redraws: the same size
    # as the hidden copy, no scrolling and no autogrow, the cursor where the
    # reader left it (the C code uses it to project the hidden copy: if it was
    # moved, it leads to reads outside the plane, reader.c:134-136).
    #
    # @return [::FFI::Pointer] the pointer of the reader
    def prepare!
      Guard.run do
        ptr = to_ptr
        view = Util.ptr_of(@plane, Plane, "plane")
        if FFI.ncplane_dim_y(view) != @dims[0] || FFI.ncplane_dim_x(view) != @dims[1] ||
            FFI.ncplane_scrolling_p(view) || FFI.ncplane_autogrow_p(view)
          raise WidgetError, "il piano del reader è stato ridimensionato o ha attivato scrolling o autogrow"
        end

        move_view_cursor!(*@cursor)
        @context.cursor_state_unknown! if @manage_cursor # the redraw of the C code turns on the terminal cursor
        ptr
      end
    end

    # Passes to the block, which calls the C code, the pointer of the reader
    # checked by prepare!. With cursor: false it then puts the terminal cursor
    # back as the application left it: every redraw of the C code turns it on
    # and moves it (reader.c:105).
    def redraw
      Guard.run do
        ptr = prepare!
        begin
          yield ptr
        ensure
          @context.restore_cursor! unless @manage_cursor
        end
      end
    end

    # +ncreader_write_egc+ of a grapheme cluster. In the last column a TAB
    # becomes a space and a zero-width character is discarded: the C code would
    # move the view and the hidden copy to x == columns (reader.c:240-246), and
    # from there every write fails and Backspace + Left arrow terminates the
    # process (assertion xproject >= 0, reader.c:90).
    #
    # @return [Integer] the return value of the C function (0 for the discarded
    #   character)
    def put_egc(ptr, egc)
      last = @cursor[1] == @dims[1] - 1
      return 0 if last && FFI.ncstrwidth(egc, nil, nil).zero?

      egc = " " if egc == "\t" && last
      rc = FFI.ncreader_write_egc(ptr, egc)
      @cursor = view_cursor
      rc
    end

    # After the Backspace at the start of a row, moves the cursor of the view,
    # and with cursor: true the terminal cursor that the redraw of the C code
    # has left in column 0, to the end of row y, where the C code has moved the
    # hidden copy (reader.c:265).
    def wrap_backspace(y)
      Guard.run do
        x = @dims[1] - 1
        FFI.ncplane_cursor_move_yx(Util.ptr_of(@plane, Plane, "plane"), y, x)
        next unless @manage_cursor

        ay, ax = view_abs_yx
        FFI.notcurses_cursor_enable(@context.to_ptr, ay + y, ax + x) # like ncreader_redraw, result ignored
      end
    end

    # Before a Backspace from column x >= 2 of row y: the first column of the
    # wide glyph whose right half is in column x - 1 of the hidden copy, nil if
    # column x - 1 is not a right half. The C code deletes by writing "" on
    # column x - 1 (reader.c:263), and +ncplane_put+ removes both halves of the
    # glyph (notcurses.c:1920-1926), but the C code moves the cursors to x - 1,
    # the column of the old right half (reader.c:264-265).
    def wide_glyph_start(text, y, x)
      Guard.run do
        col = x - 1
        next unless wide_right_cell?(text, y, col)

        col -= 1 while col.positive? && wide_right_cell?(text, y, col)
        col
      end
    end

    # true if the cell (y, x) of a plane is the right half of a wide glyph
    # (width >= 2 and no EGC, like +nccell_wide_right_p+).
    def wide_right_cell?(plane, y, x)
      cell = FFI::NcCell.new
      FFI.ncplane_at_yx_cell(plane, y, x, cell) >= 0 && FFI.nccell_wide_right_p(cell)
    ensure
      FFI.nccell_release(plane, cell) if cell
    end

    # After a Backspace that has deleted a wide glyph, which started in column
    # col of row y: moves to its first column the cursors of the hidden copy and
    # of the view, and with cursor: true the terminal cursor that the redraw of
    # the C code has left on the old right half, like {#wrap_backspace}.
    def rewind_wide_backspace(text, y, col)
      Guard.run do
        [text, Util.ptr_of(@plane, Plane, "plane")].each { |plane| FFI.ncplane_cursor_move_yx(plane, y, col) }
        next unless @manage_cursor

        ay, ax = view_abs_yx
        FFI.notcurses_cursor_enable(@context.to_ptr, ay + y, ax + col) # like ncreader_redraw, result ignored
      end
    end

    # After Backspace, Ctrl+U or Ctrl+W (deletion :backspace, :line or :word,
    # from the cursor at (y, x)) clears column 0 of row y where the C code has
    # tried to delete it without success (+ncplane_putegc_yx+ of "" fails in
    # column 0, notcurses.c:1886): Backspace from column 1, Ctrl+U always,
    # Ctrl+W if it has reached column 0. An empty cell written with
    # +ncplane_putc_yx+ has one column and passes the check; +ncplane_put+ also
    # removes both halves of a wide glyph (notcurses.c:1918-1930). The wrapper
    # writes in the hidden copy and in the view, then moves their cursors back
    # to column 0.
    def clear_column_zero!(text, deletion, y, x)
      Guard.run do
        attempted =
          case deletion
          when :backspace then x == 1
          when :line then true
          else word_reaches_column_zero?(text, y)
          end
        next unless attempted

        cell = FFI::NcCell.new
        [text, Util.ptr_of(@plane, Plane, "plane")].each do |plane|
          Util.check!(FFI.ncplane_putc_yx(plane, y, 0, cell), WidgetError, "ncplane_putc_yx(#{y}, 0)")
          FFI.ncplane_cursor_move_yx(plane, y, 0)
        end
      end
    end

    # true if Ctrl+W has moved the cursor to column 0 of row y to delete its
    # character. The C code stops earlier on a separator, which stays: a
    # character of the Unicode category Z (iswordbreak, internal.h:1500-1504),
    # read in the hidden copy like is_egc_wordbreak (reader.c:271-288); an EGC
    # that the C code cannot read stops it.
    def word_reaches_column_zero?(text, y)
      Guard.run do
        next false unless @cursor == [y, 0]

        egc = Util.take_string(FFI.ncplane_at_yx(text, y, 0, nil, nil))
        !egc.nil? && !egc.match?(/\A\p{Z}/)
      end
    end

    # Hidden plane of the text, from the private field textarea (see Internals);
    # nil, and no workaround, if the library is not 3.0.18 or if the fields do
    # not match the public API (ncreader_plane, size of the view).
    def text_area(ptr)
      Guard.run do
        next unless Util.private_layouts?

        st = Internals.new(ptr)
        text = st[:textarea]
        text if st[:ncp] == FFI.ncreader_plane(ptr) && !text.null? &&
          FFI.ncplane_dim_y(text) == @dims[0] && FFI.ncplane_dim_x(text) == @dims[1]
      end
    end

    # Moves the cursor of the view back to (y, x): if this fails, the view and
    # the hidden copy are no longer aligned and the C code must not be called.
    def move_view_cursor!(y, x)
      Guard.run do
        Util.check!(FFI.ncplane_cursor_move_yx(Util.ptr_of(@plane, Plane, "plane"), y, x),
          WidgetError, "ncplane_cursor_move_yx(#{y}, #{x})")
      end
    end

    # Result of a move (-1 = no move possible, not an error).
    def moved?(rc)
      @cursor = view_cursor
      rc.zero?
    end
  end
end
