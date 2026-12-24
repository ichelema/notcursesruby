# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Navigable tree of items (+struct nctree*+): nested items, one of which has
  # the focus; the block given to {#initialize} draws the visible items.
  #
  # Items. +items+ is an Array: each element is a leaf (any object that is not
  # an Array or a Hash) or a Hash, in which each pair +value => children+ is an
  # item with its children (an Array or a Hash of the same format, which can
  # also be empty). An item is identified by its path: an Array of indexes, one
  # per level ([1, 0] is the first child of the second item).
  #
  # @example
  #   items = ['README', { 'lib' => ['notcurses.rb', { 'widgets' => ['tree.rb'] }] }]
  #   tree = Notcurses::Tree.new(plane, items: items, indent: 2) do |item_plane, value, distance|
  #     next 0 unless item_plane # item that has left the screen
  #     item_plane.putstr(distance.zero? ? "> #{value}" : value.to_s, y: 0, x: 0)
  #     1
  #   end
  #   tree.next
  #   tree.redraw
  #
  # Drawing. The block receives +(plane, value, distance)+: the plane of the
  # item, empty, as wide as the tree minus the indentation and as tall as the
  # space left in the drawing direction (for the item with the focus, which is
  # drawn first, as tall as the tree); the value of the item; the distance from
  # the item with the focus (0 = the focus, negative for the items above,
  # positive for those below). The block returns the number of rows used
  # (Integer, limited to 1..rows of the plane) and the plane is reduced to those
  # rows. For an item above the focus that does not fit, the block can choose
  # the final part of its content. An item pushed off the screen receives a nil
  # plane (notcurses has just destroyed its plane) and the return value does not
  # count. The plane is valid only during the block. Inside the block it is not
  # possible to call the methods of the tree, to create widgets or to destroy
  # planes (WidgetError). break, return and throw cannot leave the block through
  # the C code: they become a LocalJumpError, which comes out like an exception
  # of the block.
  #
  # Redraw: as in notcurses, only {#initialize} and {#redraw} draw; the other
  # methods change the state and leave the redraw to the caller.
  #
  # Row of the focus. Items can have different heights. At each {#redraw} the
  # item with the focus stays in the row where it was in the last drawing; if it
  # does not fit there entirely, the tree scrolls only as much as needed to show
  # all of it. An item that was not drawn enters from the bottom if it comes
  # after the item that had the focus in the last drawing, and from the top if
  # it comes before it (if that item has been deleted, the place that it had
  # counts). No empty rows are left above the first item. No empty rows are left
  # at the bottom if there are hidden or cut items above, for example after
  # {#add}, {#delete} or a resize: the item with the focus moves down by those
  # rows (an item is cut when the block returns more rows than those of its
  # plane). As long as all the items fit in the plane, each item is therefore in
  # the row given by the heights of the items above it. Only the focus at the
  # time of the drawing counts: the same applies after several {#next} and
  # {#prev}, {#goto}, {#add} and {#delete}. An item taller than the tree shows
  # its first rows.
  #
  # Lifecycle: the tree takes ownership of the plane and destroys it with
  # {#close} (the children of the plane move to its parent). In the C code it is
  # not bound to the plane: the {Context} closes it before +notcurses_stop+ and
  # before {Context#drop_planes}.
  #
  # 3.0.18 bugs, worked around by the wrapper:
  # - +nctree_del+ reads +spec[-1]+ as the last index (tree.c:253): the wrapper
  #   puts the last index in front of the array;
  # - after +nctree_add+ (realloc, tree.c:182-186) and +nctree_del+ the focus of
  #   the C code points to freed memory: the wrapper moves the focus back to the
  #   same item (HOME plus +nctree_next+), or to the item that takes the place
  #   of the deleted one;
  # - +nctree_focused+, +nctree_next+, +nctree_prev+ and +nctree_offer_input+ on
  #   an empty tree dereference NULL (tree.c:351,398,607): the wrapper does not
  #   call the C code;
  # - +nctree_del+ with an empty path causes a double free (tree.c:250):
  #   rejected;
  # - +nctree_goto+ is a stub (tree.c:610-616): {#goto} is written in Ruby;
  # - the items of several rows above the focus overlapped, and the planes
  #   already created did not change height or width (tree.c:419-456): the
  #   wrapper stacks the items by itself and adapts them to the current width of
  #   the tree;
  # - with items of different heights the row of the focus moved: +nctree_prev+
  #   subtracts from the row the height of the item that loses the focus, and
  #   +nctree_next+ stops it at the last row of the plane, where an item of
  #   several rows stays cut (tree.c:349-361,396-408): the wrapper chooses the
  #   row by itself (see "Row of the focus");
  # - an indentation wider than the plane creates planes of negative width
  #   (tree.c:444): rejected.
  class Tree
    include Widget
    extend Resource::ClassMethods

    # Terminator of the C paths.
    UINT_MAX = 0xffff_ffff
    private_constant :UINT_MAX

    # Internal item: id (the curry passed to the C code), user value, children.
    Node = Struct.new(:id, :value, :children)
    private_constant :Node

    # Creates the tree on the plane (+nctree_create+) and draws it for the first
    # time.
    #
    # @param plane [Plane] plane of the tree, owned by the wrapper; its
    #   ownership passes to the tree (not the stdplane, not the plane of another
    #   widget)
    # @param items [Array, Hash] items (see the description of the class)
    # @param indent [Integer] columns of indentation per level, 0..INT_MAX; the
    #   indentation of the deepest item must fit in the plane
    # @param draw [#call, nil] alternative to the block, useful with +open+:
    #   +call(plane, value, distance)+
    # @yieldparam plane [Plane, nil] plane of the item, nil if the item leaves
    #   the screen
    # @yieldparam value [Object] value of the item
    # @yieldparam distance [Integer] distance from the item with the focus
    # @yieldreturn [Integer] rows used
    # @raise [ArgumentError] with neither a block nor draw: (or with both), with
    #   items or an indent that are not valid, with an indentation that does not
    #   fit in the plane, or if the block moves an item too far to the left (see
    #   {#redraw})
    # @raise [TypeError] if plane is not a Plane, the items are not Array/Hash
    #   or draw: does not respond to call
    # @raise [WidgetError] if the plane cannot be given to the tree (stdplane,
    #   plane of a widget, borrowed plane); inside a callback called by
    #   notcurses (the plane stays intact); if +nctree_create+ fails (in that
    #   case notcurses has destroyed the plane)
    # @raise [Exception] the exception of the block during the first drawing: in
    #   that case the tree is destroyed, with the plane
    # @raise [ClosedError] if the plane is closed
    def initialize(plane, items: [], indent: 0, draw: nil, &block)
      Guard.run do
        raise ArgumentError, "pass the drawing block or draw:, not both" if draw && block

        draw ||= block
        raise ArgumentError, "Tree.new requires a block that draws the items (or draw:)" if NilClass === draw
        raise TypeError, "draw: must be an object that responds to call, not #{Util.class_name(draw)}" unless draw.respond_to?(:call)

        claim_plane!(plane)
        Util.context_of(plane).check_not_in_callback!("Tree.new", WidgetError)
        Util.integer!(indent, "indent", Util::NONNEG_INT)
        @context = Util.context_of(plane)
        @tree_plane = plane
        @draw = draw
        @indent = indent
        @drawing = false
        @next_id = 0
        @rows = {} # id of the item => row, from the last successful drawing
        @pass = {} # the same, for the drawing in progress
        @nodes = {}
        @roots = build_nodes(items, "items")
        check_indent!(max_depth(@roots), FFI.ncplane_dim_x(Util.ptr_of(plane, Plane, "plane")), ArgumentError)
        fn = ::FFI::Function.new(:int, %i[pointer pointer int]) { |pl, curry, dist| draw_item(pl, curry, dist) }
        @callbacks = [fn]
        keep = []
        opts = FFI::NcTreeOptions.new
        opts[:items] = item_array(@roots, keep)
        opts[:count] = @roots.size
        opts[:nctreecb] = fn
        opts[:indentcols] = indent
        ptr = FFI.nctree_create(Util.ptr_of(plane, Plane, "plane"), opts)
        if ptr.null?
          plane_destroyed_on_failure!(plane)
          raise WidgetError, "nctree_create returned NULL"
        end

        attach!(ptr, plane, owns_plane: true)
        @rows = @pass
        @focus_id = @roots.first&.id
        return if @context.callback_errors.empty?

        close_now # at once, also in a trap handler: the widget has never left new
        @context.raise_callback_errors!
      end
    end

    # Redraws the visible items (+nctree_redraw+), calling the block for each
    # one. The wrapper chooses the row of the item with the focus (see
    # "Row of the focus" in the class). If the drawing leaves empty rows above
    # the first item, the wrapper draws again without those rows, as long as
    # there are any left; if it leaves empty rows at the bottom with hidden or
    # cut items above, it draws again with the focus further down. In these
    # cases the block is called more than once for the visible items.
    #
    # @return [self]
    # @raise [WidgetError] if +nctree_redraw+ fails, if the plane is too narrow
    #   for the indentation of the deepest item, or inside the block
    # @raise [Exception] the exception raised by the block (the drawing stops
    #   there; the tree stays usable)
    # @raise [ArgumentError] if the block has moved an item so far to the left
    #   that its plane, which extends to the right edge of the tree, would have
    #   more than 2^31 - 1 cells (see {Plane#resize}) with the rows used or, in
    #   later drawings, with the free ones. The item stays in that column, and
    #   later drawings can fail in the same way before they call the block:
    #   {#delete} removes it
    # @raise [ClosedError] if the tree is closed
    def redraw
      Guard.run do
        ptr = idle!
        cols = FFI.ncplane_dim_x(Util.ptr_of(@plane, Plane, "plane"))
        check_indent!(max_depth(@roots), cols, WidgetError)
        rc = draw_pass(ptr)
        unless rc.zero? || @nodes.empty?
          # the active row of the C code can be past the plane after a resize (tree.c:522)
          refocus(ptr, focused_node(ptr).id)
          rc = draw_pass(ptr)
        end
        Util.check!(rc, WidgetError, "nctree_redraw")
        return self if @nodes.empty?

        focus = focused_node(ptr).id
        close_top_gap(ptr, focus)
        # empty rows at the bottom with hidden or cut items above: the focus moves down by those rows, only once
        free = FFI.ncplane_dim_y(Util.ptr_of(@plane, Plane, "plane")) - @frontier_bottom
        if free.positive? && (@cut_above || !@pass.key?(@roots.first.id))
          Util.check!(draw_pass(ptr, @pass.fetch(focus) + free), WidgetError, "nctree_redraw")
          close_top_gap(ptr, focus) # the items above can use fewer rows than those freed
        end
        @rows = @pass
        @focus_id = focus
        self
      end
    end

    # Passes an event to the tree (+nctree_offer_input+): the Up and Down
    # arrows, PgUp and PgDn (one item), Home (first item), End (last). It does
    # not redraw: call {#redraw}.
    #
    # @param input [Input] event
    # @return [Boolean] true if the event was consumed; false for the other
    #   events, for key releases and on an empty tree
    # @raise [TypeError] if input is not an Input
    # @raise [WidgetError] inside the drawing block
    # @raise [ClosedError] if the tree is closed
    def offer_input(input)
      raise TypeError, "input must be Notcurses::Input, not #{Util.class_name(input)}" unless Input === input

      Guard.run do
        idle! # ClosedError before the event (ICH-789)
        return false if @nodes.empty?

        # the event is read before the read of the pointer that the C code uses (ICH-789)
        ni = input.to_ffi
        raise TypeError, "input.to_ffi must be Notcurses::FFI::NcInput, not #{Util.class_name(ni)}" unless FFI::NcInput === ni

        FFI.nctree_offer_input(idle!, ni)
      end
    end

    # Value of the item with the focus (+nctree_focused+).
    #
    # @return [Object, nil] nil if the tree is empty
    # @raise [WidgetError] inside the drawing block
    # @raise [ClosedError] if the tree is closed
    def focused
      Guard.run do
        ptr = idle!
        @nodes.empty? ? nil : focused_node(ptr).value
      end
    end

    # Path of the item with the focus.
    #
    # @return [Array<Integer>, nil] nil if the tree is empty
    # @raise [WidgetError] inside the drawing block
    # @raise [ClosedError] if the tree is closed
    def focused_path
      Guard.run do
        ptr = idle!
        @nodes.empty? ? nil : path_of(focused_node(ptr).id)
      end
    end

    # Moves the focus to the next item in pre-order: the first child, then the
    # sibling, then the sibling of an ancestor (+nctree_next+). At the last item
    # the focus does not change. It does not redraw.
    #
    # @return [Object, nil] value of the item with the focus; nil if the tree is
    #   empty
    # @raise [WidgetError] inside the drawing block
    # @raise [ClosedError] if the tree is closed
    def next
      Guard.run do
        ptr = idle!
        @nodes.empty? ? nil : @nodes.fetch(FFI.nctree_next(ptr).address).value
      end
    end

    # Moves the focus to the previous item in pre-order (+nctree_prev+). At the
    # first item the focus does not change. It does not redraw.
    #
    # @return [Object, nil] value of the item with the focus; nil if the tree is
    #   empty
    # @raise [WidgetError] inside the drawing block
    # @raise [ClosedError] if the tree is closed
    def prev
      Guard.run do
        ptr = idle!
        @nodes.empty? ? nil : @nodes.fetch(FFI.nctree_prev(ptr).address).value
      end
    end

    # Moves the focus to the item at the path. Written in Ruby: +nctree_goto+ of
    # 3.0.18 is a stub that does not move the focus (tree.c:610-616). The
    # wrapper moves the focus to the first item and then advances it with
    # +nctree_next+. It does not redraw.
    #
    # @param path [Array<Integer>] path of an existing item
    # @return [Object] value of the item
    # @raise [ArgumentError, TypeError] if the path is not valid
    # @raise [WidgetError] inside the drawing block
    # @raise [ClosedError] if the tree is closed
    def goto(path)
      Guard.run do
        idle! # ClosedError before the errors of the path (ICH-789)
        p = path!(path)
        ptr = idle! # read again after the path from the user (ICH-789)
        node = node_at(p)
        refocus(ptr, node.id)
        node.value
      end
    end

    # Adds an item without children at the position of the path (+nctree_add+):
    # the last index goes from 0 to the number of siblings (at the end). The
    # focus stays on the item that had it; in an empty tree it goes to the new
    # item. It does not redraw.
    #
    # @param path [Array<Integer>] position of the new item
    # @param value [Object] value of the item
    # @return [self]
    # @raise [ArgumentError, TypeError] if the path is not valid, or if the
    #   indentation of the new level does not fit in the plane
    # @raise [WidgetError] if +nctree_add+ fails, or inside the drawing block
    # @raise [ClosedError] if the tree is closed
    def add(path, value)
      Guard.run do
        idle! # ClosedError before the errors of the path (ICH-789)
        p = path!(path, insert: true)
        cols = FFI.ncplane_dim_x(Util.ptr_of(@plane, Plane, "plane")) # read before the pointer for the C call (ICH-789)
        check_indent!(p.size, cols, ArgumentError)
        ptr = idle! # read again after the path and the width from the user (ICH-789)
        focus_id = @nodes.empty? ? nil : focused_node(ptr).id
        node = new_node(value, [])
        item = FFI::NcTreeItem.new
        item[:curry] = ::FFI::Pointer.new(node.id)
        item[:subs] = ::FFI::Pointer::NULL
        item[:subcount] = 0
        spec = ::FFI::MemoryPointer.new(:uint, p.size + 1)
        spec.write_array_of_uint(p + [UINT_MAX])
        rc = FFI.nctree_add(ptr, spec, item)
        if rc.negative?
          @nodes.delete(node.id)
          raise WidgetError, "nctree_add failed (#{rc})"
        end

        level(p[0...-1]).insert(p.last, node)
        refocus(ptr, focus_id || node.id)
        self
      end
    end

    # Deletes the item at the path and all its descendants (+nctree_del+), with
    # their planes. If the focus was inside the deleted part, it goes to the
    # item that takes its place in pre-order (or to the last one). It does not
    # redraw.
    #
    # @param path [Array<Integer>] path of an existing item, not empty
    # @return [self]
    # @raise [ArgumentError, TypeError] if the path is not valid (also if it is
    #   empty: in 3.0.18 it leads to a double free)
    # @raise [WidgetError] if +nctree_del+ fails, or inside the drawing block
    # @raise [ClosedError] if the tree is closed
    def delete(path)
      Guard.run do
        idle! # ClosedError before the errors of the path (ICH-789)
        p = path!(path)
        ptr = idle! # read again after the path from the user (ICH-789)
        victim = node_at(p)
        gone = preorder([victim]).map(&:id)
        focus_id = focused_node(ptr).id
        index = preorder(@roots).index(victim)
        # nctree_del reads spec[-1] as the last index (tree.c:253): the last index also goes in front
        buf = ::FFI::MemoryPointer.new(:uint, p.size + 2)
        buf.write_array_of_uint([p.last] + p + [UINT_MAX])
        rc = FFI.nctree_del(ptr, buf + ::FFI.type_size(:uint))
        @context.planes_destroyed!
        Util.check!(rc, WidgetError, "nctree_del")
        level(p[0...-1]).delete_at(p.last)
        gone.each { |id| @nodes.delete(id) }
        return self if @roots.empty?

        order = preorder(@roots)
        # the focus of the last drawing is gone: in follows_last_focus? the item that preceded it counts
        @focus_id = index.zero? ? nil : order[index - 1].id if gone.include?(@focus_id)
        focus_id = order[[index, order.size - 1].min].id if gone.include?(focus_id)
        refocus(ptr, focus_id)
        self
      end
    end

    # @return [Integer] number of items, at all levels
    # @raise [ClosedError] if the tree is closed
    def count
      Guard.run do
        to_ptr
        @nodes.size
      end
    end
    alias_method :size, :count

    # @return [Boolean] true if the tree has no items
    # @raise [ClosedError] if the tree is closed
    def empty? = count.zero?

    # Plane of the tree (+nctree_plane+): the one given to {#initialize}.
    #
    # @return [Plane]
    # @raise [ClosedError] if the tree is closed
    def plane = Guard.run { @context.plane_for(FFI.nctree_plane(to_ptr)) }

    private

    def destroy_native
      Guard.run do
        FFI.nctree_destroy(@ptr)
      end
    end

    # Pointer of the tree, outside the drawing block.
    def idle!
      Guard.run do
        raise WidgetError, "Notcurses::Tree: method not allowed inside the drawing block" if @drawing

        to_ptr
      end
    end

    # One drawing by the C code. focus_row forces the row of the item with the
    # focus.
    # @return [Integer] result of nctree_redraw
    def draw_pass(ptr, focus_row = nil)
      @pass = {}
      @cut_above = false # an item above the focus has asked for more rows than the free ones
      @focus_row = focus_row
      rc = FFI.nctree_redraw(ptr)
      @context.planes_destroyed!
      @context.raise_callback_errors!
      rc
    ensure
      @focus_row = nil
    end

    # Redraws as long as empty rows are left above the first item. Each drawing
    # moves the focus up by at least one row: there are at most as many drawings
    # as there are rows in the plane.
    def close_top_gap(ptr, focus)
      while (gap = @pass[@roots.first.id])&.positive?
        Util.check!(draw_pass(ptr, @pass.fetch(focus) - gap), WidgetError, "nctree_redraw")
      end
    end

    # Trampoline of nctreecb. The wrapper decides the position of the items by
    # itself: the C code places the items above the focus starting from their
    # first row, does not change the height of the planes already created and
    # gets the row of the focus wrong (see focus_row). The frontiers follow
    # those of the C code, which computes them again from the final position of
    # the planes (tree.c:469-474).
    def draw_item(plane_ptr, curry, distance)
      Util.guard(@context.callback_errors, -1) do
        @context.planes_destroyed! if plane_ptr.null? # the C code has just destroyed the plane of the item
        node = @nodes.fetch(curry.address)
        avail = prepare_item(plane_ptr, distance) unless plane_ptr.null?
        @drawing = true
        rows = begin
          @context.callback_scope { @draw.call(@context.plane_for(plane_ptr), node.value, distance) }
        ensure
          @drawing = false
        end
        place_item(plane_ptr, rows, distance, avail, node.id) unless plane_ptr.null?
        0
      end
    end

    # Empty plane as tall as the free space in the drawing direction. The focus
    # (distance 0) comes first and has the whole tree: its row is chosen later,
    # when the block has said how many rows it uses.
    # @return [Integer] available rows
    def prepare_item(ptr, distance)
      height = FFI.ncplane_dim_y(@tree_plane.address_ptr)
      avail = if distance.zero?
        height
      elsif distance.negative?
        @frontier_top + 1
      else
        height - @frontier_bottom
      end
      raise WidgetError, "nctree: no free row for the item (distance #{distance})" unless avail.positive?

      resize_item(ptr, avail)
      FFI.ncplane_erase(ptr)
      avail
    end

    # Reduces the plane to the rows used and puts it in the row of the focus or
    # against its frontier.
    def place_item(ptr, rows, distance, avail, id)
      # Integer === and not is_a?: the pointer of the plane of the item has already been read (ICH-780)
      raise TypeError, "the block of the Tree must return the number of rows used (Integer), not #{Util.class_name(rows)}" unless Integer === rows

      @cut_above ||= distance.negative? && rows > avail
      rows = rows.clamp(1, avail)
      resize_item(ptr, rows)
      y = if distance.zero?
        focus_row(id, avail - rows)
      elsif distance.negative?
        @frontier_top - rows + 1
      else
        @frontier_bottom
      end
      Util.check!(FFI.ncplane_move_yx(ptr, y, FFI.ncplane_x(ptr)), WidgetError, "ncplane_move_yx")
      @frontier_top = y - 1 if distance <= 0
      @frontier_bottom = y + rows if distance >= 0
      @pass[id] = y
    end

    # Row of the item with the focus, between 0 and last (the last row where the
    # item fits entirely). The active row of the C code is of no use:
    # nctree_prev subtracts from it the height of the item that loses the focus
    # instead of that of the item that takes it (tree.c:349-361), and
    # nctree_next stops it at the last row without looking at the height of the
    # new item (tree.c:396-408). The wrapper keeps the item in the row of the
    # last drawing; an item that was not drawn enters from the bottom if it
    # follows the item that had the focus then, from the top in the other cases.
    # After the drawing the C code reads the active row again from the position
    # of the plane (tree.c:550).
    def focus_row(id, last)
      row = @focus_row || @rows[id]
      row ||= follows_last_focus?(id) ? last : 0
      row.clamp(0, last)
    end

    def follows_last_focus?(id)
      order = preorder(@roots).map(&:id)
      before = order.index(@focus_id)
      !before.nil? && order.index(id) > before
    end

    # The width too: the C code sets it only when it creates the plane (tree.c:456). At least 1 column: the block may
    # have moved the plane past the right edge. When it has been moved far to the left, the plane can exceed the limit
    # of Plane.area! (ICH-792).
    def resize_item(ptr, rows)
      cols = [FFI.ncplane_dim_x(@tree_plane.address_ptr) - FFI.ncplane_x(ptr), 1].max
      return if FFI.ncplane_dim_y(ptr) == rows && FFI.ncplane_dim_x(ptr) == cols

      Plane.area!(rows, cols, target: "the plane of an item of the Tree")
      rc = FFI.ncplane_resize_simple(ptr, rows, cols)
      Util.check!(rc, WidgetError, "ncplane_resize_simple")
    end

    # Ruby items from the user items.
    # @return [Array<Node>]
    def build_nodes(items, name)
      if Hash === items
        return Util.hash!(items, name).map do |value, subs|
          new_node(value, build_nodes(subs, "the children of #{Util.shown(value)}"))
        end
      end
      raise TypeError, "#{name} must be an Array or a Hash, not #{Util.class_name(items)}" unless Array === items

      # core copy: the methods of a subclass of Array or Hash are user code (ICH-789)
      Util.array!(items, name).each_with_index.flat_map do |entry, i|
        case entry
        when Hash
          Util.hash!(entry, "#{name}[#{i}]").map do |value, subs|
            new_node(value, build_nodes(subs, "the children of #{Util.shown(value)}"))
          end
        when Array then raise TypeError, "#{name}[#{i}] is an Array: for an item with children use a Hash { value => [children] }"
        else [new_node(entry, [])]
        end
      end
    end

    def new_node(value, children)
      @next_id += 1 # non-null, unique curry (goto_last_item stops on a repeated curry)
      @nodes[@next_id] = Node.new(@next_id, value, children)
    end

    # C array of nctree_item for one level; keep keeps the nested arrays alive.
    def item_array(nodes, keep)
      return ::FFI::Pointer::NULL if nodes.empty?

      buf = ::FFI::MemoryPointer.new(FFI::NcTreeItem, nodes.size)
      keep << buf
      nodes.each_with_index do |node, i|
        item = FFI::NcTreeItem.new(buf + (i * FFI::NcTreeItem.size))
        item[:curry] = ::FFI::Pointer.new(node.id)
        item[:subs] = item_array(node.children, keep)
        item[:subcount] = node.children.size
      end
      buf
    end

    def max_depth(nodes)
      nodes.map { |node| 1 + max_depth(node.children) }.max || 0
    end

    # The deepest item must have at least one column (tree.c:444).
    def check_indent!(depth, cols, error)
      return if depth.zero? || ((depth - 1) * @indent) < cols

      raise error, "indent #{@indent} at level #{depth} does not fit in the plane of width #{cols}"
    end

    # @return [Array<Integer>] path, validated
    def path!(path, insert: false)
      path = Util.array!(path, "path") # core copy: the methods of the subclass are user code (ICH-789)
      raise ArgumentError, "empty path: give at least one index" if path.empty?

      nodes = @roots
      path.each_with_index do |idx, depth|
        last = depth == path.size - 1
        limit = (last && insert) ? nodes.size : nodes.size - 1
        Util.integer!(idx, "path[#{depth}]", 0..[limit, 0].max)
        if idx > limit
          shown = path.map { |v| Util.shown(v) }.join(", ")
          raise ArgumentError, "path [#{shown}]: at level #{depth} there is no item #{idx}"
        end

        nodes = nodes[idx].children unless last
      end
      path
    end

    def node_at(path) = level(path[0...-1])[path.last]

    # Children of the item at the path ([] = the top-level items).
    def level(path) = path.reduce(@roots) { |nodes, idx| nodes[idx].children }

    def preorder(nodes, out = [])
      nodes.each do |node|
        out << node
        preorder(node.children, out)
      end
      out
    end

    def path_of(id, nodes = @roots, prefix = [])
      nodes.each_with_index do |node, i|
        return prefix + [i] if node.id == id

        found = path_of(id, node.children, prefix + [i])
        return found if found
      end
      nil
    end

    def focused_node(ptr) = @nodes.fetch(FFI.nctree_focused(ptr).address)

    # Focus on the item id: HOME (goto_first_item computes curitem and the path again, tree.c:113-124), then nctree_next
    # up to the item. Only on a tree that is not empty.
    def refocus(ptr, id)
      ni = FFI::NcInput.new
      ni[:id] = FFI::NCKEY_HOME
      ni[:evtype] = FFI::NCTYPE_PRESS
      FFI.nctree_offer_input(ptr, ni)
      steps = preorder(@roots).index { |node| node.id == id }
      steps.times { FFI.nctree_next(ptr) }
    end
  end
end
