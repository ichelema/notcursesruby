# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Menu (+ncmenu+): a bar of sections at the top (or at the bottom) of a plane;
  # each section unrolls into a box of items.
  #
  # The menu creates a plane of its own, a child of parent, as wide as parent
  # and as tall as the longest section plus three rows, with a transparent
  # background; parent still belongs to the caller. The plane of the menu
  # follows the width of parent when parent changes size (with bottom: true it
  # does not go back to the bottom, 3.0.18) and is destroyed on close (see
  # {Widget}). The methods redraw without rendering: call {Context#render}.
  #
  # Items can be disabled ({#set_item_enabled}): a disabled item is gray and the
  # navigation skips it; a section without enabled items and without separators
  # has a gray header and does not unroll.
  #
  # Shortcuts: {#offer_input} handles those of the sections, and compares them
  # with the event like +ncinput_equal_p+ (id, modifiers, and y, x in cells and
  # pixels, which are 0 for a key); the C code shows those of the items next to
  # the item ("Alt+", "Ctrl+") but does not handle them: compare them in the
  # application with {Item#shortcut} ({Input#==}). The wrapper writes the
  # shortcuts in the way in which notcurses produces the events: with Ctrl,
  # Shift or CapsLock a lowercase ASCII letter becomes uppercase (Ctrl+q arrives
  # as 'Q' with Ctrl), evtype :press, coordinates 0.
  #
  # Mouse: {#offer_input} and {#mouse_selected} find an item in the cells where
  # it is drawn, also in the sections aligned to the right and in those that
  # notcurses moves to the left because they do not fit in the plane; a click on
  # a separator does not change the selection.
  #
  # NCMENU_OPTION_HIDING is not offered: in 3.0.18 it is not implemented.
  #
  # @example
  #   quit = Notcurses::Input.synthesize('Q'.ord, modifiers: [:ctrl]) # Ctrl+q
  #   menu = Notcurses::Menu.new(nc.stdplane, sections: [
  #     { name: 'File', shortcut: Notcurses::Input.synthesize('f'.ord, modifiers: [:alt]),
  #       items: ['New', nil, { desc: 'Quit', shortcut: quit }] },
  #     :right,
  #     { name: 'Help', items: ['About'] }
  #   ])
  #   loop do
  #     ev = nc.get
  #     break if ev == quit || (ev.id == Notcurses::Key::ENTER && menu.selected&.desc == 'Quit')
  #     nc.render if menu.offer_input(ev)
  #   end
  class Menu
    include Widget
    extend Resource::ClassMethods

    # Bytes allowed for the names of the sections, in total (1 MiB). The C code
    # keeps the names in the egcpool of the plane of the menu, which grows by
    # doubling up to 16 MiB (egcpool.h:36, 47-73): with a name that does not
    # fit, the write of the bar fails and +ncmenu_create+ terminates the
    # process. Below this limit the pool holds the names and a copy of one of
    # their graphemes, for the underline of the shortcut (menu.c:337-346,
    # internal.h:909-926; +ncplane_put+ releases the cell before it loads it
    # again, notcurses.c:1926, 1951), and does not exceed 8 MiB.
    SECTION_NAMES_MAX_BYTES = 1 << 20

    # Item of a menu, as returned by {Menu#selected}, {Menu#mouse_selected},
    # {Menu#next_item} and {Menu#prev_item}. Immutable value object.
    class Item
      # @return [String] name of the section of the item
      attr_reader :section
      # @return [String] description of the item
      attr_reader :desc
      # @return [Input, nil] shortcut shown next to the item
      attr_reader :shortcut

      # @api private
      def initialize(section, desc, shortcut)
        @section = section
        @desc = desc
        @shortcut = shortcut
        freeze
      end

      # @return [String]
      def inspect = "#<Notcurses::Menu::Item #{@section.inspect} / #{@desc.inspect}>"
    end

    # Creates the menu (+ncmenu_create+) and draws its header.
    #
    # @param parent [Plane] plane on which the menu sits (the stdplane is
    #   allowed too): it still belongs to the caller
    # @param sections [Array<Hash, Symbol>] sections, from left to right. Each
    #   section is a Hash
    #   +{ name: String, items: Array, shortcut: Input or nil }+; each item of
    #   +items+ is a String (the description), a Hash
    #   +{ desc: String, shortcut: Input or nil }+ or nil (horizontal
    #   separator), and at least one item that is not a separator is required.
    #   The symbol +:right+ (at most one, not alone) aligns to the right the
    #   section that follows it: only one section goes after +:right+. The
    #   shortcut of an item must be a printable character below U+0800: from
    #   U+0800 up the C code writes past the buffer of the description, and from
    #   U+10000 up (and for every {Key}) the process terminates
    #   (menu.c:103-124). If notcurses 3.0.18 cannot write the bar,
    #   +ncmenu_create+ frees the menu twice and the process terminates
    #   (menu.c:428-436, 825-833): for this reason the name of a section must
    #   follow the rules of {Plane#putstr} (for example no lone regional
    #   indicator) and must not have characters that notcurses writes with zero
    #   width (U+200B, the Hangul filler U+3164), the names must take at most
    #   {SECTION_NAMES_MAX_BYTES} bytes in total, and in a section with a
    #   shortcut the letter, if it is in the name, must be in the column of its
    #   grapheme. notcurses 3.0.18 looks for the letter like +towlower+ of libc
    #   (upper or lower case) and counts its column by codepoint, with +wcwidth+
    #   (menu.c:43-61): after an emoji with ZWJ or with a skin tone, or after an
    #   Indic consonant with a vowel sign, the column is wrong. A letter that
    #   the name does not contain is always fine, and so is a letter whose
    #   column by codepoint is negative (after a codepoint that libc does not
    #   know, with +wcwidth+ -1): notcurses does not underline it, and the
    #   shortcut opens the section. With the ASCII locale, the only one besides
    #   UTF-8 with which notcurses starts, a non-ASCII name is rejected in every
    #   section, with or without a shortcut
    # @param bottom [Boolean] NCMENU_OPTION_BOTTOM: bar at the bottom of parent
    # @param header_channels [Channels, Integer] colors of the bar and of the
    #   borders
    # @param section_channels [Channels, Integer] colors of the items (the
    #   selected item inverts them)
    # @raise [WidgetError] if +ncmenu_create+ fails, or inside a callback called
    #   by notcurses
    # @raise [TypeError, ArgumentError] if an option is not valid (also an item
    #   of more than 16,777,213 bytes, which may not fit in the egcpool)
    # @raise [ClosedError] if parent is closed
    def initialize(parent, sections:, bottom: false, header_channels: 0, section_channels: 0)
      Guard.run do
        raise TypeError, "parent deve essere Notcurses::Plane, non #{Util.class_name(parent)}" unless Plane === parent

        Util.ptr_of(parent, Plane, "parent") # ClosedError before the errors of the sections (ICH-789)
        ctx = Util.context_of(parent)
        ctx.check_not_in_callback!("Menu.new", WidgetError)
        @sections = mirror_sections(parent, sections)
        keep = [] # MemoryPointers of strings and arrays: the C code copies them during the call
        secs = ::FFI::MemoryPointer.new(FFI::NcMenuSection, @sections.size)
        @sections.each_with_index do |sec, si|
          next if sec.nil? # divider: zeroed struct (name NULL)

          s = FFI::NcMenuSection.new(secs + (si * FFI::NcMenuSection.size))
          s[:name] = c_text(sec[:name], keep)
          s[:itemcount] = sec[:items].size
          s[:items] = c_items(sec[:items], si, keep)
          put_input(s[:shortcut], sec[:shortcut]) if sec[:shortcut]
        end
        opts = FFI::NcMenuOptions.new
        opts[:sections] = secs
        opts[:sectioncount] = @sections.size
        opts[:headerchannels] = Util.channels_value(header_channels, "header_channels")
        opts[:sectionchannels] = Util.channels_value(section_channels, "section_channels")
        opts[:flags] = Util.flag(bottom, FFI::NCMENU_OPTION_BOTTOM, "bottom")
        # the pointer of the parent is read again after the sections, which run user code (ICH-789)
        ptr = Util.check_ptr!(FFI.ncmenu_create(Util.ptr_of(parent, Plane, "parent"), opts), WidgetError, "ncmenu_create")
        # the C code creates the plane of the menu, and ncmenu_destroy destroys it
        attach!(ptr, Plane.new(FFI.ncmenu_plane(ptr), owned: false, context: ctx))
        @bottom = bottom
      end
    end

    # Plane of the menu (+ncmenu_plane+): a child of parent, created by the
    # menu. Do not change its userptr: the C code keeps the menu there.
    #
    # @return [Plane]
    # @raise [ClosedError] if the menu is closed
    def plane = Guard.run { @context.plane_for(FFI.ncmenu_plane(to_ptr)) }

    # Unrolls a section (+ncmenu_unroll+), closing the open one, and selects its
    # first enabled item if the section did not have a selected item.
    #
    # @param index [Integer] position of the section in sections: (the divider
    #   counts), 0...sections.size
    # @return [Boolean] true if the section is open; false, without changing
    #   anything, for the divider and for a section without enabled items
    # @raise [WidgetError] if the drawing fails
    # @raise [TypeError, ArgumentError] if index is not a valid index
    # @raise [ClosedError] if the menu is closed
    def unroll(index)
      Guard.run do
        ptr = to_ptr
        Util.integer!(index, "index", 0...@sections.size)
        return false unless unrollable?(index)

        Util.check!(FFI.ncmenu_unroll(ptr, index), WidgetError, "ncmenu_unroll")
        true
      end
    end

    # Closes the open section (+ncmenu_rollup+); without an open section it does
    # nothing.
    #
    # @return [self]
    # @raise [WidgetError] if the drawing of the header fails
    # @raise [ClosedError] if the menu is closed
    def rollup
      Guard.run do
        Util.check!(FFI.ncmenu_rollup(to_ptr), WidgetError, "ncmenu_rollup")
        self
      end
    end

    # Unrolls the next section that can be opened, wrapping from the last to the
    # first (+ncmenu_nextsection+); without an open section it starts from the
    # first.
    #
    # @return [Boolean] true if a section is open; false, without calling the C
    #   code, if no section can be opened (the C code would stay in an infinite
    #   loop, menu.c:566-574)
    # @raise [WidgetError] if the drawing fails
    # @raise [ClosedError] if the menu is closed
    def next_section
      Guard.run do
        ptr = to_ptr
        return false unless any_unrollable?

        Util.check!(FFI.ncmenu_nextsection(ptr), WidgetError, "ncmenu_nextsection")
        true
      end
    end

    # Unrolls the previous section that can be opened, wrapping from the first
    # to the last (+ncmenu_prevsection+); without an open section it starts from
    # the last.
    #
    # @return [Boolean] true if a section is open; false, without calling the C
    #   code, if no section can be opened (the C code would stay in an infinite
    #   loop, menu.c:581-589)
    # @raise [WidgetError] if the drawing fails
    # @raise [ClosedError] if the menu is closed
    def prev_section
      Guard.run do
        ptr = to_ptr
        return false unless any_unrollable?

        Util.check!(FFI.ncmenu_prevsection(ptr), WidgetError, "ncmenu_prevsection")
        true
      end
    end

    # Selects the next enabled item of the open section, wrapping from the last
    # to the first (+ncmenu_nextitem+). Without an open section it unrolls the
    # first section and moves from its selected item.
    #
    # @return [Item, nil] the selected item (like {#selected}); nil, without
    #   changing anything, if no section can be opened
    # @raise [WidgetError] if the drawing fails
    # @raise [ClosedError] if the menu is closed
    def next_item
      Guard.run do
        ptr = to_ptr
        return nil unless item_move_ready?(ptr)

        Util.check!(FFI.ncmenu_nextitem(ptr), WidgetError, "ncmenu_nextitem")
        selected
      end
    end

    # Selects the previous enabled item of the open section, wrapping from the
    # first to the last (+ncmenu_previtem+). Without an open section it unrolls
    # the first section and moves from its selected item.
    #
    # @return [Item, nil] the selected item (like {#selected}); nil, without
    #   changing anything, if no section can be opened
    # @raise [WidgetError] if the drawing fails
    # @raise [ClosedError] if the menu is closed
    def prev_item
      Guard.run do
        ptr = to_ptr
        return nil unless item_move_ready?(ptr)

        Util.check!(FFI.ncmenu_previtem(ptr), WidgetError, "ncmenu_previtem")
        selected
      end
    end

    # Selected item in the open section (+ncmenu_selected+).
    #
    # @return [Item, nil] nil if no section is open, if the section has no
    #   selected item, or if the selected item is disabled (in 3.0.18 disabling
    #   an item does not move the selection)
    # @raise [ClosedError] if the menu is closed
    def selected
      Guard.run do
        ni = FFI::NcInput.new
        item_at(FFI.ncmenu_selected(to_ptr, ni), ni)
      end
    end

    # Item under a click, without changing the selection. Use it to decide by
    # yourself, before {#offer_input}, what to do with a click.
    #
    # Written in Ruby: +ncmenu_mouse_selected+ of 3.0.18 looks for the items in
    # columns other than those in which +ncmenu_unroll+ draws them, for the
    # sections aligned to the right whose name is longer than the items and for
    # the sections moved to the left because they did not fit (menu.c:471-475,
    # 657-664). The wrapper computes the box again as the C code draws it.
    #
    # @param click [Input] mouse event: only the release of button 1 counts
    #   ({Key::BUTTON1}, evtype :release), with the coordinates of the rendering
    #   area, on an enabled item of the open section
    # @return [Item, nil] the item, or nil
    # @raise [TypeError] if click is not an Input
    # @raise [ClosedError] if the menu is closed
    def mouse_selected(click)
      Guard.run do
        to_ptr # ClosedError before the errors of the event (ICH-789)
        ni = input_struct(click)
        ptr = to_ptr
        return nil unless ni && button1_release?(ni)

        y, x, inside = translate_abs(ni[:y], ni[:x])
        sec, index = item_under(ptr, y, x) if inside
        sec && sec[:items][index]
      end
    end

    # Passes an event to the menu (+ncmenu_offer_input+). It consumes:
    # - the release of button 1 on the header: it unrolls the section under the
    #   click, or closes it if it is already open; elsewhere on the header it
    #   closes the open section;
    # - the release of button 1 on an enabled item of the open section: it
    #   selects the item (the C function of 3.0.18 returns false, the wrapper
    #   true);
    # - the shortcut of a section that can be opened: it unrolls the section;
    # - with an open section: Left and Right change section, Up, Down and the
    #   mouse wheel change item, Esc closes the section.
    # Clicks outside the menu do not close the open section, and the shortcuts
    # of the items are not handled. A click on a separator, on a disabled item
    # or outside the items changes nothing. It redraws the plane, without a
    # render.
    #
    # 3.0.18 bugs, worked around, in the clicks on the items: the C code reads
    # the uninitialized flag of the separators (menu.c:172-175, 722), and a
    # click on a separator could remove the selection; the C code also looks for
    # the items in columns other than those in which they are drawn (see
    # {#mouse_selected}), and after a resize those columns can be outside the
    # plane. For a click outside the bar the wrapper finds the item under the
    # click by itself and does not pass the click to the C code: it moves the
    # selection to the item with +ncmenu_nextitem+. If the open section does not
    # fit in the plane, notcurses does not draw it and no item receives the
    # click.
    #
    # @param input [Input] event, for example from {Context#get}
    # @return [Boolean] true if the menu has consumed the event; also false for
    #   an empty event (id 0, which the C code would confuse with the empty
    #   shortcut of a section, or 0xffffffff)
    # @raise [TypeError] if input is not an Input
    # @raise [ClosedError] if the menu is closed
    def offer_input(input)
      Guard.run do
        to_ptr # ClosedError before the errors of the event (ICH-789)
        ni = input_struct(input)
        ptr = to_ptr
        return false if ni.nil?
        return FFI.ncmenu_offer_input(ptr, ni) unless button1_release?(ni)

        y, x, inside = translate_abs(ni[:y], ni[:x])
        return false unless inside # like the C code (menu.c:715-717)
        return FFI.ncmenu_offer_input(ptr, ni) if y == (@bottom ? plane_dims[0] - 1 : 0) # bar

        sec, index = item_under(ptr, y, x)
        return false if sec.nil?

        # not with ncmenu_offer_input: the column in which it looks for the item can be outside the plane
        # (menu.c:657-664, 715-717). ncmenu_nextitem skips separators and disabled items and redraws (menu.c:599-611)
        item = sec[:items][index]
        sec[:items].size.times do
          break if selected.equal?(item)

          FFI.ncmenu_nextitem(ptr)
        end
        selected.equal?(item)
      end
    end

    # Enables or disables an item (+ncmenu_item_set_status+) and redraws.
    #
    # 3.0.18 bugs, worked around. The logic of the C code is inverted: a call
    # that changes the state updates only the flag of the item, and a second
    # call with the same value updates the counter, the header and the drawing;
    # the wrapper keeps the state and calls the C function twice, only when the
    # state changes. The C code compares with strcmp the names of the sections
    # and the descriptions of the items that precede the one that it looks for,
    # and segfaults on the divider and on the separators (menu.c:788-791): the
    # wrapper rejects the sections after the divider and the items preceded by a
    # separator. With repeated names the first section and the first item are
    # used, as in the C code.
    #
    # @param section [String] name of the section
    # @param item [String] description of the item
    # @param enabled [Boolean]
    # @return [self]
    # @raise [ArgumentError] if the section or the item does not exist
    # @raise [WidgetError] for a section after the divider or an item after a
    #   separator, or if +ncmenu_item_set_status+ fails
    # @raise [TypeError] if an argument does not have the right type
    # @raise [ClosedError] if the menu is closed
    def set_item_enabled(section, item, enabled)
      Guard.run do
        ptr = to_ptr
        Util.bool!(enabled, "enabled")
        si, ii = locate!(section, item)
        divider = @sections.index(nil)
        if divider && si > divider
          raise WidgetError, "set_item_enabled: la sezione #{Util.shown(section)} viene dopo il divisore " \
                             "(notcurses 3.0.18 andrebbe in segfault)"
        end
        sec = @sections[si]
        if sec[:items].first(ii).include?(nil)
          raise WidgetError, "set_item_enabled: la voce #{Util.shown(item)} viene dopo un separatore " \
                             "(notcurses 3.0.18 andrebbe in segfault)"
        end
        return self if sec[:enabled][ii] == enabled

        2.times do
          rc = FFI.ncmenu_item_set_status(ptr, sec[:name], sec[:items][ii].desc, enabled)
          Util.check!(rc, WidgetError, "ncmenu_item_set_status")
        end
        sec[:enabled][ii] = enabled
        self
      end
    end

    # @param section [String] name of the section (with repeated names, the
    #   first one)
    # @param item [String] description of the item (with repeated items, the
    #   first one)
    # @return [Boolean] true if the item is enabled (see {#set_item_enabled})
    # @raise [ArgumentError] if the section or the item does not exist
    # @raise [TypeError] if an argument is not a String
    # @raise [ClosedError] if the menu is closed
    def item_enabled?(section, item)
      Guard.run do
        to_ptr
        si, ii = locate!(section, item)
        @sections[si][:enabled][ii]
      end
    end

    private

    def destroy_native = Guard.run { FFI.ncmenu_destroy(to_ptr) }

    # Checks of the name of a section on the bar: check_zero_width! and
    # check_text! of Plane call to_ptr, which the user can redefine on the
    # parent that the menu receives (ICH-789). This code uses the pointer of
    # Util.ptr_of and the methods of Plane that receive the pointer (nc_pieces,
    # output_text!). Only check_zero_width! looks for the pieces of width 0, on
    # the whole name, as the C code writes it (menu.c:334): output_text! would
    # look for them in the pieces of Plane#putstr, and would reject a name that
    # the C code writes correctly (ICH-683).
    def check_name!(parent, text, name)
      Guard.run do
        ptr = Util.ptr_of(parent, Plane, "parent")
        check_zero_width!(parent, ptr, text, name)
        Plane.instance_method(:output_text!).bind_call(parent, ptr, text, Util.string!(name, "name"), measure: false)
      end
    end

    # Rejects a text with a piece that notcurses writes with zero width, in a
    # cell of its own. +wcwidth+ makes the choice, as in notcurses
    # (egcpool.h:134): if a codepoint has a zero or negative +wcwidth+,
    # notcurses splits the whole text into pieces (+nccell_load+), not the
    # pieces of {Plane#putstr} or one Ruby grapheme at a time, because the C
    # code writes the whole name, uses the first character of a piece to decide
    # where the piece ends (egcpool.h:123) and can detach a final jamo from a
    # syllable that for Ruby is a single grapheme. Menu uses it for a name that
    # the C code writes in a space computed with +ncstrwidth+, where one extra
    # cell goes outside the plane (ICH-640). It costs one call to +wcwidth+ per
    # codepoint. If even a single codepoint has a zero or negative +wcwidth+, it
    # also costs one call to +nccell_load+ per piece of the whole text
    # (+Plane#nc_pieces+). Measured on Ruby 4.0.7, with the egcpool of the plane
    # far from the limit of 16 MiB and a text of 1 MiB: nothing for an ASCII
    # text; 0.04 s for 349,525 CJK glyphs (no +nccell_load+); 0.16 s for 349,525
    # letters with a combining accent; 0.45 s in the worst case, one letter with
    # a combining accent and then ASCII letters (1,048,574 pieces; 0.23 s at 512
    # KiB, 0.11 s at 256 KiB). A text of 6 bytes with an accent costs less than
    # 0.1 ms. With the egcpool of the plane almost full the cost is different:
    # every piece of more than 4 bytes looks for its place in the pool one byte
    # at a time (egcpool.c:56-90). With 8 bytes free out of 16 MiB, 2,000 pieces
    # of 5 bytes (10 KB) cost 15.9 s, that is, 8 ms per piece; with 64 bytes
    # free, 0.8 ms per piece; with 2 MB free, 0.01 s in total. It works on the
    # pointer already read with Util.ptr_of: a to_ptr redefined on the plane
    # that it receives does not run (ICH-789).
    def check_zero_width!(plane, ptr, text, name)
      return if text.ascii_only? || text.each_codepoint.all? { |cp| FFI.wcwidth(cp).positive? }

      read = Plane.instance_method(:nc_pieces).bind_call(plane, ptr, text) do |piece, width|
        next unless width.zero?

        codes = piece.each_codepoint.first(4).map { |cp| format("U+%04X", cp) }.join(" ")
        raise ArgumentError, "#{name} = #{Util.egc_label(text)}: notcurses 3.0.18 scrive #{codes} come un " \
                             "carattere di larghezza zero, in una cella propria"
      end
      raise ArgumentError, "#{name}: notcurses non accetta #{Util.egc_label(text)}" if read < text.bytesize
    end

    # Column, from the start of +text+, of the piece that notcurses writes for
    # the character at byte +byte+. The pieces are those of a write of the whole
    # text (egcpool.h:104-154), and each one takes the columns of its first
    # character with a nonzero width: a character inside a piece is in the
    # column of the piece. {Menu.new} uses it to know in which cell notcurses
    # writes the letter of a shortcut. It splits the text like
    # {#check_zero_width!}, up to the piece of the byte, and the time grows with
    # the number of pieces before the byte. Measured on Ruby 4.0.7 in
    # {Menu.new}, with the egcpool of the plane far from the limit, a name of 1
    # MiB and the shortcut Alt+X: 0.25 s with the X at the start of a Hindi
    # name; 1.0-1.2 s with 1 MiB of ASCII letters that ends with the X and an
    # Indic consonant with a vowel sign, in either order (with the X after the
    # sign, Menu.new rejects the name). The worst case is the same name with a
    # zero-width character at the start, for example an e with U+0301:
    # {Menu.new} splits it twice, in {#check_zero_width!} and here, and takes
    # 1.5 s. With the egcpool almost full every piece of more than 4 bytes costs
    # as much as in {#check_zero_width!}. It reads the plane with Util.ptr_of: a
    # to_ptr redefined on the plane that it receives does not run (ICH-789).
    def piece_column(plane, text, byte, name)
      Guard.run do
        ptr = Util.ptr_of(plane, Plane, "parent")
        col = 0
        off = 0
        reached = Plane.instance_method(:nc_pieces).bind_call(plane, ptr, text) do |piece, width|
          break true if off + piece.bytesize > byte

          col += width
          off += piece.bytesize
        end
        raise ArgumentError, "#{name}: notcurses non accetta #{Util.egc_label(text)}" unless reached == true

        col
      end
    end

    # Translates an absolute point into the coordinates of the plane of the
    # menu: translate_abs of Plane calls to_ptr (ICH-789).
    def translate_abs(y, x)
      Guard.run do
        ptr = Util.ptr_of(@plane, Plane, "plane")
        yp = ::FFI::MemoryPointer.new(:int)
        xp = ::FFI::MemoryPointer.new(:int)
        yp.write_int(Util.int!(y, "y"))
        xp.write_int(Util.int!(x, "x"))
        inside = FFI.ncplane_translate_abs(ptr, yp, xp)
        [yp.read_int, xp.read_int, inside]
      end
    end

    # Rows and columns of the plane of the menu, read directly with the FFI
    # (ICH-789).
    def plane_dims
      Guard.run do
        ptr = Util.ptr_of(@plane, Plane, "plane")
        [FFI.ncplane_dim_y(ptr), FFI.ncplane_dim_x(ptr)]
      end
    end

    # Ruby mirror of the sections: nil for the divider; for the others
    # { name:, shortcut:, items: [Item or nil], enabled: [Boolean or nil], xoff:, bodycols: }.
    # xoff and bodycols are those that the C code computes (menu.c:138-165,
    # 202-211): the column of the name in the bar, negative (from the right
    # edge) after the divider, and the columns of the widest item.
    #
    # Rejects the sections with which write_header fails inside ncmenu_create
    # (menu.c:295-358, 428): there the C code destroys the plane, the destructor
    # of the widget frees the sections and the menu (notcurses.c:482-489,
    # menu.c:825-833) and ncmenu_create frees them again (menu.c:432-436). The
    # process terminates (ICH-640).
    def mirror_sections(parent, sections)
      raise TypeError, "sections deve essere un Array, non #{Util.class_name(sections)}" unless Array === sections

      # core copy: the methods of a subclass of Array or Hash are user code (ICH-789)
      sections = Util.array!(sections, "sections")
      raise ArgumentError, "sections deve avere almeno una sezione" if sections.empty?
      raise ArgumentError, "sections ammette al massimo un divisore :right" if sections.count { |s| :right.equal?(s) } > 1
      if sections.size == 1 && :right.equal?(sections[0])
        raise ArgumentError, "il divisore :right non può essere l'unica sezione"
      end

      # each section after the divider gets xoff = -(columns + 2) (menu.c:207-208): write_header writes the second one
      # from dimx - 2, and a name that is only partly written is an error (menu.c:316-336, notcurses.h:2283-2285)
      divider = sections.index { |s| :right.equal?(s) }
      if divider && sections.size - divider > 2
        raise ArgumentError, "sections ammette una sola sezione dopo il divisore :right, non " \
                             "#{sections.size - divider - 1}: notcurses 3.0.18 scrive le altre sopra il bordo " \
                             "destro della barra"
      end

      xoff = 2
      right = false
      bytes = 0
      sections.each_with_index.map do |sec, si|
        if :right.equal?(sec)
          right = true
          next nil
        end

        where = "sections[#{si}]"
        raise TypeError, "#{where} deve essere un Hash o :right, non #{Util.shown(sec)}" unless Hash === sec

        sec = Util.hash!(sec, where)
        extra = sec.keys.reject { |k| Symbol === k && (k == :name || k == :items || k == :shortcut) }
        unless extra.empty?
          raise ArgumentError, "#{where}: chiavi sconosciute [#{extra.map { |k| Util.shown(k) }.join(", ")}]"
        end
        name_at = "#{where}[:name]"
        name = text!(sec[:name], name_at)
        bytes += name.bytesize
        if bytes > SECTION_NAMES_MAX_BYTES
          raise ArgumentError, "sections: i nomi delle sezioni occupano più di #{SECTION_NAMES_MAX_BYTES} byte in " \
                               "tutto (#{name_at} porta il totale a #{bytes})"
        end
        # a zero-width piece takes a cell (notcurses.c:1957) that ncstrwidth does not count: the name of a section on
        # the right goes past the edge. check_zero_width! measures the whole name, as the C code writes it
        check_name!(parent, name, name_at)
        items = sec[:items]
        raise TypeError, "#{where}[:items] deve essere un Array, non #{Util.class_name(items)}" unless Array === items
        items = Util.array!(items, "#{where}[:items]")
        raise ArgumentError, "#{where} deve avere almeno una voce che non sia un separatore" if items.compact.empty?

        entries = items.each_with_index.map { |it, ii| mirror_item(name, it, "#{where}[:items][#{ii}]") }
        cols = FFI.ncstrwidth(name, nil, nil)
        shortcut = shortcut!(sec[:shortcut], "#{where}[:shortcut]", item: false)
        underline_in_name!(parent, name, cols, shortcut.id, name_at) if shortcut
        mirror = {name: name, shortcut: shortcut,
                  items: entries, enabled: entries.map { |entry| entry && true },
                  xoff: right ? -(cols + 2) : xoff, bodycols: entries.compact.map { |entry| item_cols(entry) }.max}
        xoff += cols + 2
        mirror
      end
    end

    # With a shortcut write_header underlines in the name the cell of its
    # character (menu.c:337-345), at the column that ncmenu_create counts by
    # codepoint ({#find_letter}). The correct cell is the first one of the piece
    # that notcurses writes for that character ({#piece_column}): with another
    # column the C code underlines another cell or, outside the plane, fails and
    # frees the menu twice (ICH-640). The C code decodes the name with mbrtowc
    # according to the locale (menu.c:50): with an open context the locale is
    # UTF-8, where the characters are those of each_char, or ASCII
    # (notcurses.c:1208-1220), where Widget#text! already rejects every
    # non-ASCII name.
    def underline_in_name!(parent, name, cols, letter, where)
      return if name.ascii_only?

      char, by_codepoint, byte = find_letter(name, letter)
      # when the column is negative (a codepoint with wcwidth -1 before the letter) ncmenu_create keeps it
      # (menu.c:230-233) and write_header underlines nothing (menu.c:337)
      return if char.nil? || by_codepoint.negative?

      # A piece is as wide as its first character with a nonzero width (egcpool.h:130-144): when no wcwidth is negative
      # and their sum is equal to ncstrwidth, each piece has at most one character with a nonzero width, and a letter
      # with a nonzero width is in the column of its piece. So the name is split only when the two measurements differ.
      widths = name.each_codepoint.map { |cp| FFI.wcwidth(cp) }
      return if FFI.wcwidth(char.ord).positive? && widths.sum == cols && widths.none?(&:negative?)

      col = piece_column(parent, name, byte, where)
      return if col == by_codepoint

      raise ArgumentError, "#{where} = #{Util.egc_label(name)}: notcurses 3.0.18 cerca la scorciatoia nel nome per " \
                           "codepoint e sottolineerebbe la colonna #{by_codepoint} del nome, ma #{char.inspect} è " \
                           "nella colonna #{col}: togli la scorciatoia della sezione (shortcut: nil) o scegli una " \
                           "lettera che il nome non contiene, né maiuscola né minuscola"
    end

    # First character of the name that is equal to the letter according to
    # towlower, with its column by codepoint (the sum, which can be negative, of
    # the wcwidth of the characters before it) and its offset in bytes, like
    # mbstr_find_codepoint (menu.c:43-61); nil if the name does not contain the
    # letter.
    def find_letter(name, letter)
      target = FFI.towlower(letter)
      col = 0
      byte = 0
      name.each_char do |char|
        return [char, col, byte] if FFI.towlower(char.ord) == target

        col += FFI.wcwidth(char.ord)
        byte += char.bytesize
      end
      nil
    end

    # Columns of an item in the box: the description and, with a shortcut, two
    # spaces and its text ("Alt+", "Ctrl+" and the character: menu.c:94-126,
    # 159-162).
    def item_cols(item)
      cols = FFI.ncstrwidth(item.desc, nil, nil)
      key = item.shortcut
      return cols if key.nil?

      mods = key.modifiers
      label = "#{"Alt+" if mods.anybits?(FFI::NCKEY_MOD_ALT)}#{"Ctrl+" if mods.anybits?(FFI::NCKEY_MOD_CTRL)}" \
              "#{[key.id].pack("U")}"
      cols + 2 + FFI.ncstrwidth(label, nil, nil)
    end

    def button1_release?(ni) = ni[:id] == Key::BUTTON1 && ni[:evtype] == FFI::NCTYPE_RELEASE

    # Enabled item drawn at the point (y, x) of the plane of the menu. The box
    # is that of ncmenu_unroll (menu.c:466-476, 484-485): it starts from xoff,
    # or from the right edge for the sections after the divider, and moves to
    # the left if it does not fit; if it does not fit even then, the C code does
    # not draw it (menu.c:473-482) and no item can be clicked. The open section
    # is found from the selected item, which carries its position (see c_items);
    # without a selected item no enabled item can be clicked.
    #
    # @return [Array(Hash, Integer), nil] the open section and the index of the
    #   item
    def item_under(ptr, y, x)
      selected = FFI::NcInput.new
      return nil if FFI.ncmenu_selected(ptr, selected).nil?

      sec = @sections[selected[:ypx]]
      dimy, dimx = plane_dims
      body = sec[:bodycols]
      left = sec[:xoff].negative? ? dimx + sec[:xoff] - 2 : sec[:xoff]
      left = dimx - (body + 4) if left + body + 2 >= dimx
      return nil if left.negative?

      index = @bottom ? y - (dimy - sec[:items].size) + 2 : y - 2
      return nil unless x.between?(left + 1, left + body) && index.between?(0, sec[:items].size - 1) && sec[:enabled][index]

      [sec, index]
    end

    # @return [Item, nil] nil for a separator
    def mirror_item(section, item, where)
      case item
      when nil then nil
      when String then Item.new(section, text!(item, where), nil)
      when Hash
        item = Util.hash!(item, where)
        extra = item.keys.reject { |k| Symbol === k && (k == :desc || k == :shortcut) }
        unless extra.empty?
          raise ArgumentError, "#{where}: chiavi sconosciute [#{extra.map { |k| Util.shown(k) }.join(", ")}]"
        end

        Item.new(section, text!(item[:desc], "#{where}[:desc]"), shortcut!(item[:shortcut], "#{where}[:shortcut]", item: true))
      else raise TypeError, "#{where} deve essere una String, un Hash o nil (separatore), non #{Util.class_name(item)}"
      end
    end

    # Shortcut in the form in which notcurses produces the event of the key
    # (in.c:490-498): a lowercase ASCII letter made uppercase with Ctrl, Shift
    # or CapsLock, evtype :press, y = x = ypx = xpx = 0 (Input.synthesize).
    def shortcut!(input, where, item:)
      return nil if NilClass === input
      raise TypeError, "#{where} deve essere Notcurses::Input o nil, non #{Util.class_name(input)}" unless Input === input

      id = input.id
      raise ArgumentError, "#{where}: un Input con id 0 non è una scorciatoia (usa nil)" if id.zero?
      if item && !(id.between?(0x20, 0x7ff) && !id.between?(0x7f, 0x9f))
        raise ArgumentError, "#{where}: la scorciatoia di una voce deve essere un carattere stampabile sotto U+0800 " \
                             "(notcurses 3.0.18 scrive oltre il buffer della descrizione), non #{format("0x%x", id)}"
      end
      modifiers = input.modifiers
      upcase = modifiers.anybits?(FFI::NCKEY_MOD_CTRL | FFI::NCKEY_MOD_SHIFT | FFI::NCKEY_MOD_CAPSLOCK)
      id -= 0x20 if upcase && id.between?(0x61, 0x7a)
      Input.synthesize(id, modifiers: modifiers)
    end

    # C array of the items of a section. Each item carries its position
    # (section, item) in ypx/xpx of its shortcut, fields that the C code does
    # not use for the items: ncmenu_selected copies the shortcut back, and the
    # wrapper recognizes the item, and the open section, even with repeated
    # descriptions.
    def c_items(items, si, keep)
      vec = ::FFI::MemoryPointer.new(FFI::NcMenuItem, items.size)
      keep << vec
      items.each_with_index do |item, ii|
        next if item.nil? # separator: desc NULL

        entry = FFI::NcMenuItem.new(vec + (ii * FFI::NcMenuItem.size))
        entry[:desc] = c_text(item.desc, keep)
        put_input(entry[:shortcut], item.shortcut) if item.shortcut
        entry[:shortcut][:ypx] = si
        entry[:shortcut][:xpx] = ii
      end
      vec
    end

    # Copies the event into the nested ncinput struct dst.
    def put_input(dst, input)
      Guard.run do
        dst.to_ptr.put_bytes(0, input.to_ffi.to_ptr.get_bytes(0, FFI::NcInput.size))
      end
    end

    # @return [Item, nil] item at the position that the C code copied into ni;
    #   nil if desc is NULL or the item is disabled
    def item_at(desc, ni)
      return nil if desc.nil?

      sec = ni[:ypx].negative? ? nil : @sections[ni[:ypx]]
      return nil if sec.nil? || ni[:xpx].negative? || !sec[:enabled][ni[:xpx]]

      sec[:items][ni[:xpx]]
    end

    # The C code unrolls a section only if it has a name and its counter
    # (enabled items plus separators, menu.c:178) is positive.
    def unrollable?(index)
      sec = @sections[index]
      !sec.nil? && sec[:enabled].any? { |state| state != false }
    end

    def any_unrollable? = @sections.each_index.any? { |i| unrollable?(i) }

    # Without an open section ncmenu_nextitem and ncmenu_previtem unroll section
    # 0; if it cannot be opened, they read and write sections[-1] (menu.c:599,
    # 620). Without a selected item the wrapper first opens the first section
    # that can be opened.
    def item_move_ready?(ptr)
      return true if unrollable?(0) || !FFI.ncmenu_selected(ptr, nil).nil?

      first = @sections.each_index.find { |i| unrollable?(i) }
      return false if first.nil?

      Util.check!(FFI.ncmenu_unroll(ptr, first), WidgetError, "ncmenu_unroll")
      true
    end

    # Position of the first section with that name and of its first item with
    # that description, as the C code looks for them.
    def locate!(section, item)
      name = Util.string!(section, "section")
      desc = Util.string!(item, "item")
      si = @sections.index { |sec| sec && sec[:name] == name }
      raise ArgumentError, "sezione #{Util.shown(section)} inesistente" if si.nil?

      ii = @sections[si][:items].index { |entry| entry&.desc == desc }
      raise ArgumentError, "voce #{Util.shown(item)} inesistente nella sezione #{Util.shown(section)}" if ii.nil?

      [si, ii]
    end
  end
end
