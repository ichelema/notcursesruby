# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Multiselector (+ncmultiselector+): a list of options, each with a checkbox;
  # the space bar toggles the current item, and the arrow keys, Page Up/Page
  # Down, the mouse wheel and clicks change which item is current. The list is
  # fixed: the C code does not allow items to be added or removed.
  #
  # The widget takes ownership of the plane that it receives (see {Widget}): it
  # resizes the plane to the rows and columns that it needs, redraws it at each
  # change and destroys it on close (the children of the plane move to its
  # parent). The methods redraw without rendering: call {Context#render}. The
  # plane must keep at least 2 rows: with a single row the drawing in the C code
  # does not finish (see {#offer_input}). Checkboxes, arrows and borders are
  # drawn in UTF-8 even on a terminal that does not support it (3.0.18).
  #
  # @example
  #   plane = nc.stdplane.create_child(rows: 1, cols: 1, y: 1, x: 1)
  #   ms = Notcurses::MultiSelector.new(plane, items: [['bread', '1 €', true], ['milk', '2 €']])
  #   ms.offer_input(Notcurses::Input.synthesize(' '.ord))
  #   ms.selected #=> [false, false]
  class MultiSelector
    include Widget
    extend Resource::ClassMethods

    # Creates the multiselector on the plane (+ncmultiselector_create+) and
    # draws it.
    #
    # @param plane [Plane] plane owned by the wrapper, not the stdplane and not
    #   already owned by a widget: its ownership passes to the widget. Its
    #   parent (for a root, the plane itself) must have at least 5 rows (7 with
    #   title) and the columns that the widget needs: the wrapper checks this
    #   first, because the C code would destroy the plane
    # @param items [Array<String, Array>, Hash{String => String}] items, at
    #   least one: a String (option), an Array [option, description = "",
    #   selected = false] (description nil = empty), or a Hash option =>
    #   description
    # @param title [String, nil] title, in a box above the body
    # @param secondary [String, nil] text on the top border of the body
    # @param footer [String, nil] text on the bottom border of the body
    # @param max_display [Integer] maximum number of visible items, 0..UINT_MAX
    #   (0 = all)
    # @param op_channels [Channels, Integer] colors of the options (the current
    #   item inverts them)
    # @param desc_channels [Channels, Integer] colors of the descriptions and of
    #   the checkboxes
    # @param title_channels [Channels, Integer] colors of the title
    # @param foot_channels [Channels, Integer] colors of secondary and footer
    # @param box_channels [Channels, Integer] colors of the borders
    # @raise [WidgetError] if the parent is too small; if
    #   +ncmultiselector_create+ fails (the plane is then destroyed); if the
    #   plane is the stdplane, already belongs to a widget or is not owned;
    #   inside a callback called by notcurses
    # @raise [TypeError, ArgumentError] if an option is not valid (also an empty
    #   items: with 0 items the space bar segfaults, selector.c:818; also a text
    #   of more than 16,777,213 bytes, which may not fit in the egcpool of the
    #   plane)
    # @raise [ClosedError] if the plane is closed
    # @raise [Exception] the exception of a Ruby resize callback of a child of
    #   the plane: the failed resize makes the creation fail
    def initialize(plane, items:, title: nil, secondary: nil, footer: nil, max_display: 0,
      op_channels: 0, desc_channels: 0, title_channels: 0, foot_channels: 0, box_channels: 0)
      Guard.run do
        claim_plane!(plane)
        ctx = Util.context_of(plane)
        ctx.check_not_in_callback!("MultiSelector.new", WidgetError)
        entries = item_entries(items)
        title = text!(title, "title") unless NilClass === title
        secondary = text!(secondary, "secondary") unless NilClass === secondary
        footer = text!(footer, "footer") unless NilClass === footer
        keep = [] # MemoryPointers of the strings: the C code copies them during the call
        opts = FFI::NcMultiselectorOptions.new
        opts[:title] = c_text(title, keep)
        opts[:secondary] = c_text(secondary, keep)
        opts[:footer] = c_text(footer, keep)
        # one extra zeroed item (option NULL) terminates the array
        vec = ::FFI::MemoryPointer.new(FFI::NcMselectorItem, entries.size + 1)
        entries.each_with_index do |(option, desc, on), i|
          item = FFI::NcMselectorItem.new(vec + (i * FFI::NcMselectorItem.size))
          item[:option] = c_text(option, keep)
          item[:desc] = c_text(desc, keep)
          item[:selected] = on
        end
        opts[:items] = vec
        opts[:maxdisplay] = Util.uint!(max_display, "max_display")
        opts[:opchannels] = Util.channels_value(op_channels, "op_channels")
        opts[:descchannels] = Util.channels_value(desc_channels, "desc_channels")
        opts[:titlechannels] = Util.channels_value(title_channels, "title_channels")
        opts[:footchannels] = Util.channels_value(foot_channels, "foot_channels")
        opts[:boxchannels] = Util.channels_value(box_channels, "box_channels")
        check_room!(plane, entries, title, secondary, footer)
        ptr = FFI.ncmultiselector_create(Util.ptr_of(plane, Plane, "plane"), opts)
        if ptr.null?
          plane_destroyed_on_failure!(plane)
          ctx.raise_callback_errors!
          raise WidgetError, "ncmultiselector_create ha restituito NULL (il piano è stato distrutto)"
        end
        attach!(ptr, plane)
        @count = entries.size
      end
    end

    # Plane of the widget (+ncmultiselector_plane+): the same Plane passed to
    # {#initialize}.
    #
    # @return [Plane]
    # @raise [ClosedError] if the widget is closed
    def plane = Guard.run { @context.plane_for(FFI.ncmultiselector_plane(to_ptr)) }

    # State of the checkboxes (+ncmultiselector_selected+), in the order of the
    # items. With notcurses 3.0.17 item 0 is always false: that version does not
    # write it (+while(--count)+, fixed in 3.0.18 in selector.c:1006).
    #
    # @return [Array<Boolean>] one element per item
    # @raise [WidgetError] if +ncmultiselector_selected+ fails
    # @raise [ClosedError] if the widget is closed
    def selected
      Guard.run do
        buf = ::FFI::MemoryPointer.new(:bool, @count)
        Util.check!(FFI.ncmultiselector_selected(to_ptr, buf, @count), WidgetError, "ncmultiselector_selected")
        buf.get_array_of_uint8(0, @count).map { |b| b != 0 }
      end
    end

    # Passes an event to the widget (+ncmultiselector_offer_input+): the space
    # bar toggles the current item; the Up and Down arrows and the mouse wheel
    # change the current item by one, Page Up and Page Down by one page; a click
    # (release of button 1) on the scroll arrows or on an item makes the item
    # current. Key releases and Enter are not consumed. It redraws the plane,
    # without a render.
    #
    # @param input [Input] event, for example from {Context#get}
    # @return [Boolean] true if the widget has consumed the event; also false
    #   for an empty event (id 0 or 0xffffffff)
    # @raise [TypeError] if input is not an Input
    # @raise [WidgetError] if the plane of the widget has a single row, before
    #   the C call: in 3.0.18 the drawing loop compares an unsigned with rows -
    #   2 and runs about 2^32 times (selector.c:696)
    # @raise [ClosedError] if the widget is closed
    def offer_input(input)
      Guard.run do
        to_ptr # ClosedError before the errors of the event (ICH-789)
        ni = input_struct(input)
        ptr = to_ptr
        rows = FFI.ncplane_dim_y(FFI.ncmultiselector_plane(ptr))
        raise WidgetError, "il piano del MultiSelector deve avere almeno 2 righe (ne ha #{rows})" if rows < 2
        return false if ni.nil?

        FFI.ncmultiselector_offer_input(ptr, ni)
      end
    end

    private

    def destroy_native = Guard.run { FFI.ncmultiselector_destroy(to_ptr) }

    # @return [Array<Array(String, String, Boolean)>] validated triples [option,
    #   description, selected]; a nil description becomes "" (with NULL the
    #   create function segfaults, selector.c:942, 951)
    def item_entries(items)
      items = item_list(items)
      raise ArgumentError, "items deve avere almeno una voce (con 0 voci lo spazio va in segfault in 3.0.18)" if items.empty?

      items.each_with_index.map do |item, i|
        item = [item] if String === item
        item = Util.array!(item, "items[#{i}]") if Array === item
        unless Array === item && item.size.between?(1, 3)
          raise TypeError,
            "items[#{i}] deve essere una String o [opzione, descrizione, selezionata], non #{Util.shown(item)}"
        end

        option, desc, on = item
        [text!(option, "items[#{i}] (opzione)"), text!(desc || "", "items[#{i}] (descrizione)"),
          Util.bool!((NilClass === on) ? false : on, "items[#{i}] (selezionata)")]
      end
    end

    # +ncmultiselector_create+ fails, and destroys the plane, if the parent does
    # not have the rows or the columns that are needed (selector.c:865-880).
    def check_room!(plane, entries, title, secondary, footer)
      Guard.run do
        parent = FFI.ncplane_parent(Util.ptr_of(plane, Plane, "plane"))
        rows = FFI.ncplane_dim_y(parent)
        cols = FFI.ncplane_dim_x(parent)
        need_rows = (NilClass === title) ? 5 : 7
        longest = entries.map { |option, desc, _| width(option) + width(desc) }.max
        need_cols = [longest + 7, width(secondary) + 2, width(footer) + 2, width(title) + 4].max
        return if rows >= need_rows && cols >= need_cols

        raise WidgetError, "il genitore del piano (#{rows}x#{cols}) è troppo piccolo per il selettore multiplo " \
                           "(servono #{need_rows} righe e #{need_cols} colonne)"
      end
    end

    # Columns of a text that is already validated, 0 for nil.
    def width(text) = (NilClass === text) ? 0 : FFI.ncstrwidth(text, nil, nil)
  end
end
