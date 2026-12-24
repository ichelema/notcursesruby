# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Selector (+ncselector+): a list of options, each with a description, from
  # which the user chooses one with the arrow keys, Page Up/Page Down, the mouse
  # wheel or a click.
  #
  # The selector takes ownership of the plane that it receives (see {Widget}):
  # it resizes the plane to the rows and columns that it needs (the rows do not
  # exceed those of the parent; for a root, those of the plane itself), redraws
  # it at each change and destroys it on close (the children of the plane move
  # to its parent). The methods redraw without rendering: call {Context#render}.
  # The scrolling is circular: after the last item comes the first.
  #
  # There is no method to delete items: +ncselector_delitem+ of 3.0.18 leaves
  # the selection and the visible window outside the array of the items
  # (out-of-bounds reads, crashes, double free on destruction). To change the
  # list, close the selector and create another one.
  #
  # @example
  #   plane = nc.stdplane.create_child(rows: 1, cols: 1, y: 1, x: 1)
  #   sel = Notcurses::Selector.new(plane, items: [%w[red warm], %w[blue cold]], title: 'Color')
  #   nc.render
  #   until (ev = nc.get).id == Notcurses::Key::ENTER
  #     nc.render if sel.offer_input(ev)
  #   end
  #   color = sel.selected
  #   sel.close
  class Selector
    include Widget
    extend Resource::ClassMethods

    # Creates the selector on the plane (+ncselector_create+) and draws it.
    #
    # @param plane [Plane] plane owned by the wrapper, not the stdplane and not
    #   already owned by a widget: its ownership passes to the selector
    # @param items [Array<String, Array(String, String)>, Hash{String => String}]
    #   items: a String (option without a description), a pair [option,
    #   description] (description nil = empty), or a Hash option => description
    # @param title [String, nil] title, in a box above the body
    # @param secondary [String, nil] text on the top border of the body
    # @param footer [String, nil] text on the bottom border of the body
    # @param default [Integer] index of the item selected at the start,
    #   0...items.size (0 if there are no items)
    # @param max_display [Integer] maximum number of visible items, 0..UINT_MAX
    #   (0 = all)
    # @param op_channels [Channels, Integer] colors of the options (the selected
    #   item inverts them)
    # @param desc_channels [Channels, Integer] colors of the descriptions
    # @param title_channels [Channels, Integer] colors of the title
    # @param foot_channels [Channels, Integer] colors of secondary and footer
    # @param box_channels [Channels, Integer] colors of the borders
    # @raise [WidgetError] if +ncselector_create+ fails (the plane is then
    #   destroyed); if the plane is the stdplane, already belongs to a widget or
    #   is not owned; inside a callback called by notcurses
    # @raise [TypeError, ArgumentError] if an option is not valid (also a text
    #   with control characters, which the C code does not always check, or a
    #   text of more than 16,777,213 bytes, which may not fit in the egcpool of
    #   the plane)
    # @raise [ClosedError] if the plane is closed
    # @raise [Exception] the exception of a Ruby resize callback of a child of
    #   the plane: the failed resize makes the creation fail
    def initialize(plane, items: [], title: nil, secondary: nil, footer: nil, default: 0, max_display: 0,
      op_channels: 0, desc_channels: 0, title_channels: 0, foot_channels: 0, box_channels: 0)
      Guard.run do
        claim_plane!(plane)
        ctx = Util.context_of(plane)
        ctx.check_not_in_callback!("Selector.new", WidgetError)
        pairs = item_pairs(items)
        keep = [] # MemoryPointers of the strings: the C code copies them during the call
        opts = FFI::NcSelectorOptions.new
        opts[:title] = c_text((NilClass === title) ? nil : text!(title, "title"), keep)
        opts[:secondary] = c_text((NilClass === secondary) ? nil : text!(secondary, "secondary"), keep)
        opts[:footer] = c_text((NilClass === footer) ? nil : text!(footer, "footer"), keep)
        # one extra zeroed item (option NULL) terminates the array
        vec = ::FFI::MemoryPointer.new(FFI::NcSelectorItem, pairs.size + 1)
        pairs.each_with_index do |(option, desc), i|
          item = FFI::NcSelectorItem.new(vec + (i * FFI::NcSelectorItem.size))
          item[:option] = c_text(option, keep)
          item[:desc] = c_text(desc, keep)
        end
        opts[:items] = vec
        opts[:defidx] = Util.integer!(default, "default", 0..[pairs.size - 1, 0].max)
        opts[:maxdisplay] = Util.uint!(max_display, "max_display")
        opts[:opchannels] = Util.channels_value(op_channels, "op_channels")
        opts[:descchannels] = Util.channels_value(desc_channels, "desc_channels")
        opts[:titlechannels] = Util.channels_value(title_channels, "title_channels")
        opts[:footchannels] = Util.channels_value(foot_channels, "foot_channels")
        opts[:boxchannels] = Util.channels_value(box_channels, "box_channels")
        ptr = FFI.ncselector_create(Util.ptr_of(plane, Plane, "plane"), opts)
        if ptr.null?
          plane_destroyed_on_failure!(plane)
          ctx.raise_callback_errors!
          raise WidgetError, "ncselector_create ha restituito NULL (il piano è stato distrutto)"
        end
        attach!(ptr, plane)
      end
    end

    # Plane of the selector (+ncselector_plane+): the same Plane passed to
    # {#initialize}.
    #
    # @return [Plane]
    # @raise [ClosedError] if the selector is closed
    def plane = Guard.run { @context.plane_for(FFI.ncselector_plane(to_ptr)) }

    # Adds an item at the end (+ncselector_additem+), makes the plane larger if
    # needed and redraws. The selection does not change. Equal options are
    # allowed, but {#selected} does not tell them apart.
    #
    # @param option [String] text of the option
    # @param desc [String, nil] description (nil = empty)
    # @return [self]
    # @raise [WidgetError] if +ncselector_additem+ fails
    # @raise [TypeError, ArgumentError] if a text is not valid (also one of more
    #   than 16,777,213 bytes)
    # @raise [Exception] the exception of a Ruby resize callback of a child of
    #   the plane
    # @raise [ClosedError] if the selector is closed
    def add_item(option, desc: nil)
      Guard.run do
        to_ptr # ClosedError before the errors of the arguments (ICH-789)
        keep = []
        item = FFI::NcSelectorItem.new
        item[:option] = c_text(text!(option, "option"), keep)
        item[:desc] = c_text((NilClass === desc) ? nil : text!(desc, "desc"), keep)
        rc = FFI.ncselector_additem(to_ptr, item)
        @context.raise_callback_errors!
        Util.check!(rc, WidgetError, "ncselector_additem")
        self
      end
    end

    # Selected option (+ncselector_selected+).
    #
    # @return [String, nil] nil if the selector has no items
    # @raise [ClosedError] if the selector is closed
    def selected = Guard.run { Util.utf8(FFI.ncselector_selected(to_ptr)) }

    # Selects the next item, wrapping from the last to the first
    # (+ncselector_nextitem+), and redraws.
    #
    # @return [String, nil] the selected option; nil if the selector has no
    #   items
    # @raise [ClosedError] if the selector is closed
    def next_item = Guard.run { Util.utf8(FFI.ncselector_nextitem(to_ptr)) }

    # Selects the previous item, wrapping from the first to the last
    # (+ncselector_previtem+), and redraws.
    #
    # @return [String, nil] the selected option; nil if the selector has no
    #   items
    # @raise [ClosedError] if the selector is closed
    def prev_item = Guard.run { Util.utf8(FFI.ncselector_previtem(to_ptr)) }

    # Passes an event to the selector (+ncselector_offer_input+): the Up and
    # Down arrows and the mouse wheel move the selection by one item, Page Up
    # and Page Down by one page, and a click (release of button 1) on the scroll
    # arrows or on an item selects the item. Key releases, Enter and Esc are not
    # consumed. It redraws the plane, without a render.
    #
    # @param input [Input] event, for example from {Context#get}
    # @return [Boolean] true if the selector has consumed the event; also false
    #   for an empty event (id 0 or 0xffffffff)
    # @raise [TypeError] if input is not an Input
    # @raise [ClosedError] if the selector is closed
    def offer_input(input)
      Guard.run do
        to_ptr # ClosedError before the errors of the event (ICH-789)
        ni = input_struct(input)
        return false if ni.nil?

        FFI.ncselector_offer_input(to_ptr, ni)
      end
    end

    private

    # +ncselector_destroy+ with NULL in place of the char** of the selected
    # option: with a selector without items the C code would read the option
    # from a NULL array (selector.c:273). The option must be read first, with
    # {#selected}.
    def destroy_native = Guard.run { FFI.ncselector_destroy(to_ptr, nil) }

    # @return [Array<Array(String, String)>] validated pairs [option,
    #   description or nil]
    def item_pairs(items)
      item_list(items).each_with_index.map do |item, i|
        item = [item] if String === item
        item = Util.array!(item, "items[#{i}]") if Array === item
        unless Array === item && item.size.between?(1, 2)
          raise TypeError, "items[#{i}] deve essere una String o [opzione, descrizione], non #{Util.shown(item)}"
        end

        option, desc = item
        [text!(option, "items[#{i}] (opzione)"),
          (NilClass === desc) ? nil : text!(desc, "items[#{i}] (descrizione)")]
      end
    end
  end
end
