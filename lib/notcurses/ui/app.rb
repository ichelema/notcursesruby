# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module UI
    # Application: an {EventLoop} with the components, the focus and the modal
    # windows.
    #
    # Focus. One component at a time has it, or none. The first focusable and
    # visible component that is created takes the focus if no component has it.
    # When the component with the focus closes or becomes invisible, the focus
    # passes to the next one; if no candidate is visible, no component has the
    # focus. After a resize and after a component has closed, if no component
    # has the focus, the App gives it to the component that had lost it (if that
    # component is still open, visible and in the active root), otherwise to the
    # first visible candidate. An explicit {#focus}(nil) persists after the
    # layouts and the resizes, until a component takes the focus (a new
    # component, Tab, a click, {#focus}); it does not apply in a {Dialog} that
    # opens, and it applies again when the dialog closes. Tab and Shift+Tab
    # follow the order of the component tree (depth first, in order of creation)
    # from the active root: the {Dialog} on top, if there is one, otherwise
    # {#root}.
    #
    # Delivery of an event ({#dispatch}): a key goes to the component with the
    # focus (to the active root if no component has the focus: in this way Esc
    # reaches a {Dialog}), a mouse event goes to the component under the pointer
    # (a press of BUTTON1..3 also gives it the focus, if it is focusable). If
    # the component does not consume it ({Component#offer_input}), the event
    # goes up to the containers, as far as the active root; then {#on_key}, Tab
    # and Shift+Tab, and finally {#on_input}.
    #
    # Drag: notcurses delivers the movement with a button pressed as new presses
    # of the same button. A press of BUTTON1..3 with the same button already
    # pressed (without a release) is a movement of the drag: it does not change
    # the focus and goes to {Component#offer_drag} of the component that
    # received the first press (pointer capture), then to its containers, even
    # outside the component; if nobody consumes it, to {#on_input}. The release
    # goes to {Component#offer_input} of the same component. In this way a drag
    # does not repeat the click, and the other components do not see it. Each
    # button has its own capture. If the component closes, hides or leaves the
    # active root (a {Dialog} opens), or if the press does not land on a
    # component, the drag, release included, goes only to {#on_input}. A lost
    # release costs one click: the next press is a movement of the drag.
    # notcurses discards the mouse events in the margins of the context
    # (+margins:+), including the release, according to the size that it knows:
    # a drag that ends there loses the release (right after a resize that
    # narrows the terminal, an event in a column of the new margins can still
    # arrive). The wheel (BUTTON4 and BUTTON5) has no release, and nothing
    # changes for it. On the Linux console ({Context#detected_terminal} "FBcon"
    # or "VT") the mouse comes from gpm, which sends each event as a press of
    # BUTTON1, including the release: there each press is a click, and a drag
    # repeats the click.
    #
    # Resize: {#root} always takes the whole rendering area and the dialogs are
    # centered again, before the handlers of {#on_resize}.
    #
    # Terminal cursor: before each render the App puts it where
    # {Component#cursor} of the component with the focus says, or hides it.
    #
    # Lifecycle: the App belongs to the context, which closes it with
    # {Context#close}; {#close} closes the dialogs and {#root}.
    #
    # Threads: like {EventLoop}, only from the thread of the loop (or before
    # {#run}); the other threads use {#post} or {#try_post}.
    #
    # @example
    #   reason, text = Notcurses::Context.open do |nc|
    #     app = Notcurses::UI::App.new(nc)
    #     form = Notcurses::UI::Container.new(app.root, border: true, title: 'Login')
    #     Notcurses::UI::Label.new(form, text: 'Name:', size: 1)
    #     name = Notcurses::UI::TextInput.new(form, size: 1)
    #     Notcurses::UI::Button.new(form, 'Enter', size: 3) { app.stop }
    #     app.on_key('x', ctrl: true) { app.stop }
    #     [app.run, name.text] # :stop, :eof, or :interrupt (Ctrl+C)
    #   end
    #   puts "#{reason}: #{text}" # after the block: the close leaves the alternate screen
    #
    # @example A task reads a child process without a thread ({EventLoop#async})
    #   Notcurses::Context.open do |nc|
    #     app = Notcurses::UI::App.new(nc)
    #     log = Notcurses::UI::LogView.new(app.root)
    #     app.async do |task|
    #       IO.popen(%w[ping -c 3 localhost]) do |io|
    #         loop do
    #           log.append(io.readpartial(4096))
    #           task.pass # with a stream that is always full, input and render continue
    #         end
    #       rescue EOFError
    #         log.append("end\n")
    #       end
    #     end
    #     app.on_key('q') { app.stop }
    #     app.run
    #   end
    class App < EventLoop
      MOUSE_FOCUS = [Key::BUTTON1, Key::BUTTON2, Key::BUTTON3].freeze
      LINUX_CONSOLE = /\A(?:FBcon|VT)(?: |\z)/

      # The drag capture of a press: the captured component, nil when the
      # capture is dropped. It is ready at the end of the focus change of the
      # press: one object per press, so the code that runs in the meantime
      # cannot bring the capture back after it has dropped it. Not a Struct: the
      # list of the releases being delivered removes it with Array#delete, which
      # compares with ==, and two equal captures are still two different ones.
      class Capture
        attr_accessor :target, :ready

        def initialize(target)
          @target = target
          @ready = false
        end
      end
      private_constant :MOUSE_FOCUS, :LINUX_CONSOLE, :Capture

      # @return [Container] root of the components: a vertical Container as
      #   large as the rendering area
      attr_reader :root

      # @return [Component, nil] component with the focus
      attr_reader :focused

      # @param context [Context] open context
      # @param queue_limit [Integer, nil] limit of the queue of {#post}, as in
      #   {EventLoop#initialize}; nil (the default) leaves it without a limit
      # @raise [TypeError] if context is not a Context, or queue_limit is not an
      #   Integer or nil
      # @raise [ArgumentError] if queue_limit is not between 1 and 2**31 - 1
      # @raise [ClosedError] if the context is closed
      def initialize(context, queue_limit: nil)
        super
        @components = {} # address of the plane => component
        @stale = [] # components to redraw before the render (redraw_later)
        @modals = []
        @saved_focus = []
        @focused = nil
        @lost_focus = nil # hidden component without a visible replacement
        @focus_off = false # explicit focus(nil) in the active root
        @cursor_at = nil
        @held = {} # BUTTON1..3 button pressed and not released yet => its Capture
        @releasing = [] # Captures of the releases being delivered, already removed from held
        # on the Linux console the mouse comes from gpm, which sends only presses (gpm.c:31)
        @releases = !LINUX_CONSOLE.match?(context.detected_terminal.to_s.b) # the version may not be UTF-8
        @closed = false
        @closing = false
        @root = nil
        context.adopt(self)
        Container.new(self)
      end

      # @return [Boolean] true after {#close}, or if the context is closed
      def closed? = @closed || context.closed?

      # Like {EventLoop#run}, also for the control keys.
      #
      # @param no_flow_control [Boolean] turns IXON off during run: Ctrl+S and
      #   Ctrl+Q arrive as keys
      # @param no_linesigs [Boolean] turns ISIG off during run: Ctrl+C, Ctrl+Z
      #   and Ctrl+\ arrive as keys
      # @param max_fps [Numeric] maximum number of renders per second with a
      #   task that is still ready (see {EventLoop#run})
      # @return [Symbol] :stop, :eof or :interrupt
      # @raise [ClosedError] if the App or the context is closed
      # @raise [Error] if the loop is already running, or if the Fiber scheduler
      #   of another library is active in the thread
      # @raise [ContextError] if the terminal rejects the change of IXON or ISIG
      #   (it does not replace the exception of a handler)
      # @raise [TypeError] if no_flow_control or no_linesigs is not a Boolean,
      #   or max_fps is not a number
      # @raise [ArgumentError] if max_fps is not a finite number greater than 0
      # @raise [Exception] the exception of a handler, of a component, of a
      #   timer, of a block of {#post}, of a task or of a job of {#background}
      def run(no_flow_control: false, no_linesigs: false, max_fps: 60)
        raise ClosedError, "Notcurses::UI::App: applicazione già chiusa" if closed?

        super
      end

      # Closes the open dialogs and {#root}, with all the components; during
      # {#run} it also stops the loop (like {#stop}). Idempotent;
      # {Context#close} calls it too.
      #
      # @return [nil]
      # @raise [PlaneError] if notcurses reports an error when it destroys a
      #   plane (the App counts as closed anyway)
      def close
        return nil if @closed

        stop if running?
        @closing = true
        begin
          @modals.reverse.each(&:close)
          @root&.close
        ensure
          @closed = true
          @focused = nil
          @modals.clear
          @saved_focus.clear
          @held.clear
          @components.clear
          @stale.clear
          context.disown(self)
        end
        nil
      end

      # Gives the focus to a component (nil = to none) and redraws the component
      # that loses it and the one that takes it. nil persists after the layouts
      # and the resizes (the "Focus" paragraph of the class).
      #
      # @param component [Component, nil]
      # @return [self]
      # @raise [ArgumentError] if the component belongs to another App, is not
      #   focusable, is not visible or is outside the open modal window
      # @raise [TypeError] if component is neither a Component nor nil
      # @raise [ClosedError] if the component is closed
      def focus(component)
        unless component.nil?
          raise TypeError, "component deve essere Notcurses::UI::Component, non #{component.class}" unless component.is_a?(Component)

          component.to_ptr
          raise ArgumentError, "il componente è di un'altra App" unless component.app.equal?(self)
          raise ArgumentError, "#{component.class.name} non può avere il focus" unless component.focusable?
          raise ArgumentError, "il componente non è visibile" unless component.visible?
          raise ArgumentError, "il componente è fuori dalla finestra modale aperta" unless inside?(component, active_root)
        end
        @lost_focus = nil # an explicit choice, even nil, takes precedence over the one to restore
        @focus_off = component.nil?
        change_focus(component)
        self
      end

      # Passes the focus to the next component (Tab), in circular order.
      #
      # @return [Component, nil] the component with the focus; nil if no visible
      #   component can have it
      def focus_next = cycle_focus(1) && @focused # the redraws may have moved it

      # Passes the focus to the previous component (Shift+Tab), in circular
      # order.
      #
      # @return [Component, nil] the component with the focus; nil if no visible
      #   component can have it
      def focus_prev = cycle_focus(-1) && @focused

      # Component under a point: the first plane from the top of the pile of the
      # stdplane that contains the point and belongs to a visible component of
      # the active root (directly or through its nearest ancestor). The planes
      # that do not belong to a component do not stop the search.
      #
      # @param y [Integer] row of the rendering area
      # @param x [Integer] column of the rendering area
      # @return [Component, nil]
      # @raise [TypeError, ArgumentError] if y or x is not a C int
      # @raise [ClosedError] if the context is closed
      def component_at(y, x)
        top = active_root
        plane = context.top
        while plane
          if plane.translate_abs(y, x).last
            component = owner_of(plane)
            return component if component&.visible? && inside?(component, top)
          end
          plane = plane.below
        end
        nil
      end

      # Delivers an event: to the component with the focus (or under the mouse,
      # or to the active root if no component has the focus) and to its
      # containers, then {#on_key}, Tab and Shift+Tab, and finally {#on_input}.
      #
      # @param input [Input]
      # @return [Boolean] true if a component, a key of {#on_key} or Tab has
      #   consumed the event
      # @raise [TypeError] if input is not an Input
      # @raise [Exception] the exception of a component or of a handler
      def dispatch(input)
        input!(input)
        return true if offer(input) || key_binding(input) || focus_key(input)

        input_handlers(input)
        false
      end

      # Registers a component that has just been created: the root, a dialog or
      # a child. {Component} calls it at creation.
      #
      # @param component [Component]
      # @return [void]
      # @api private
      def attached(component)
        @components[component.plane.address] = component
        if component.parent
          # a new plane goes to the top of the pile: the dialogs must stay above it
          @modals.each { |dialog| dialog.plane.move_family_top } unless @modals.empty? || inside?(component, @modals.last)
        elsif @root.nil?
          @root = component
          component.plane.move(0, 0)
          component.layout(*context.dims)
        else
          @modals << component
          # every drag capture leaves the active root and is dropped, including the one of a press that is changing the
          # focus
          (@held.values + @releasing).each { |capture| capture.target = nil }
          # also the focus that a resize must give back, and an explicit focus(nil), which does not apply in the dialog
          @saved_focus << [@focused || @lost_focus, @focus_off]
          @focus_off = false
          change_focus(nil)
          component.place(*context.dims)
        end
        return unless @focused.nil? && component.focusable? && component.visible? && inside?(component, active_root)

        change_focus(component)
      end

      # The component closes or hides: if the focus is in the component (or in
      # one of its descendants), it passes to the next one. If a component is
      # already due to get the focus back (a dialog that closes after a failed
      # choice of the focus), the focus passes to that one first. If the choice
      # raises, no component has the focus, and the component that had it is due
      # to get it back.
      #
      # @param component [Component]
      # @return [void]
      # @api private
      def release_focus(component)
        release_capture(component)
        return unless @focused && inside?(@focused, component)
        return @focused = nil if @closing

        lost = @focused
        begin
          if @lost_focus # set along with the focus only if the choice of close_modal raised: the dialog is already out
            change_focus(focus_target)
          else
            order = focus_candidates(all: true)
            index = order.index(@focused)
            order = order.rotate(index + 1) if index
            change_focus(order.find { |c| c.visible? && !inside?(c, component) })
          end
        ensure
          @focused = nil if @focused.equal?(lost) # the focus does not stay in the component that closes or hides
          # resized gives it back when the component becomes visible again, also after an error; it does not overwrite
          # the focus saved by a dialog that closes, already set by close_modal if its choice raised
          @lost_focus ||= lost if @focused.nil?
        end
      end

      # The component hides or closes: the drag capture in the component (or in
      # one of its descendants) is dropped at once, even if the component
      # becomes visible again before the next movement; the same applies to the
      # capture of a press that is changing the focus or of a release being
      # delivered. {#release_focus} and {Component#layout} call it, before the
      # resize of the plane, which can raise.
      #
      # @param component [Component]
      # @return [void]
      # @api private
      def release_capture(component)
        (@held.values + @releasing).each do |capture|
          capture.target = nil if capture.target && inside?(capture.target, component)
        end
      end

      # @param component [Component] closed component
      # @return [void]
      # @api private
      def unregister(component)
        @components.delete(component.plane.address)
      end

      # Redraws the component only once, before the next render: several changes
      # in the same iteration of the loop cost a single drawing. {LogView} calls
      # it during {#run}.
      #
      # @param component [Component]
      # @return [void]
      # @api private
      def redraw_later(component)
        @stale << component unless @stale.include?(component)
      end

      # The dialog closes: the focus goes back to where it was before the
      # opening, including to no component after an explicit {#focus}(nil) (or
      # to the first component of the new active root). If the dialog is not on
      # top, the dialog above it will return the focus to where this one would
      # have returned it.
      #
      # @param dialog [Dialog]
      # @return [void]
      # @raise [Exception] the exception of the redraw of a component: the focus
      #   has already passed
      # @api private
      def close_modal(dialog)
        index = @modals.index(dialog)
        return unless index

        @modals.delete_at(index)
        saved = @saved_focus.delete_at(index)
        return if @closing

        if index < @modals.size
          @saved_focus[index] = saved # the state saved by the dialog above was inside this dialog
          return
        end

        focus, off = saved
        @lost_focus = (off || focus.nil? || focus.closed?) ? nil : focus # if it is hidden, resized gives it back
        @focus_off = off
        change_focus(off ? nil : focus_target) # a single transition: the focus is in its place before the redraws
      end

      # State of the focus before a creation: the component with the focus, the
      # one to which a resize must give it back and the explicit {#focus}(nil).
      #
      # @return [Array(Component, Component, Boolean)] the two components (or
      #   nil) and true after an explicit focus(nil)
      # @api private
      def focus_state = [@focused, @lost_focus, @focus_off]

      # Restores the state of the focus after a failed creation.
      #
      # @param state [Array(Component, Component, Boolean)] value of
      #   {#focus_state}
      # @return [void]
      # @raise [ArgumentError, ClosedError] like {#focus}, if the component can
      #   no longer have the focus
      # @api private
      def restore_focus_state(state)
        focused, lost, off = state
        focus(focused) unless @focused.equal?(focused)
      ensure
        if @focused.nil?
          @lost_focus = lost
          @focus_off = off
        end
      end

      # After a layout that can show components (a resize, the closing of a
      # component): if no component has the focus, and not because of an
      # explicit {#focus}(nil), gives it to the component that had lost it, if
      # that component is still open, visible and in the active root, otherwise
      # to the first visible candidate.
      #
      # @return [void]
      # @raise [Exception] the exception of the drawing of the component that
      #   takes the focus
      # @api private
      def restore_focus
        return if @focused || @focus_off || @closing

        target = focus_target
        change_focus(target) if target
      end

      # Runs a layout (the block) that can hide the component with the focus: if
      # at the end no component has the focus, the component that must get it
      # back is the one that had it before the layout, not the last one that
      # lost it, even if the block raises.
      #
      # @return [void]
      # @raise [Exception] the exception of the block
      # @api private
      def keeping_focus
        before = @focused
        yield
      ensure
        # during the layout the focus can pass to a candidate that hides right afterwards: the one from before counts
        @lost_focus = before if before && @lost_focus
      end

      private

      def active_root = @modals.last || @root

      # The component that has lost the focus, if it is still a candidate, or
      # the first visible candidate. The component that must get the focus back
      # must be in the tree (a component that is closing is already out of its
      # container), and it is checked without visiting the rest of the tree; the
      # first candidate is searched for without calling focusable? on those
      # after it.
      def focus_target
        lost = @lost_focus
        return lost if lost && in_tree?(lost) && lost.visible? && lost.focusable?

        enum_for(:each_node, active_root).find { |c| c.visible? && c.focusable? }
      end

      # @return [Boolean] true if component is in the tree of the active root:
      #   each container on the way to the root still has it among its children
      #   (a component that is closing still has its parent)
      def in_tree?(component)
        node = component
        until node.equal?(active_root)
          parent = node.parent
          return false if parent.nil? || parent.children.none? { |c| c.equal?(node) }

          node = parent
        end
        true
      end

      # @return [Boolean] true if component is ancestor or one of its
      #   descendants
      def inside?(component, ancestor)
        node = component
        node = node.parent until node.nil? || node.equal?(ancestor)
        !node.nil?
      end

      def owner_of(plane)
        component = nil
        until plane.nil? || (component = @components[plane.address])
          plane = plane.parent
        end
        component
      end

      def change_focus(component)
        if component
          @lost_focus = nil
          @focus_off = false
        end
        return if component.equal?(@focused)

        old = @focused
        @focused = component
        old.redraw if old && !old.closed?
        component.redraw if component && !component.closed? # the redraw of old may have closed it
      end

      def cycle_focus(step)
        order = focus_candidates
        return nil if order.empty?

        index = order.index(@focused)
        target = if index then order[(index + step) % order.size]
        else step.positive? ? order.first : order.last
        end
        change_focus(target)
        target
      end

      # Focusable components of the active root, in Tab order.
      def focus_candidates(all: false)
        enum_for(:each_node, active_root).select { |c| c.focusable? && (all || c.visible?) }
      end

      # Passes component and its descendants to the block, in Tab order.
      def each_node(component, &block)
        yield component
        component.children.each { |child| each_node(child, &block) } if component.is_a?(Container)
      end

      # @return [Boolean] true if a component has consumed the event
      def offer(input)
        if input.mouse?
          # notcurses 3.0.18 loses the motion bit (in.c:610-620): during a drag each cell arrives as a new press of the
          # same button. Tracking the pressed buttons costs only one click if a release is lost.
          return offer_captured(input) if @held.key?(input.id) && (input.press? || input.release?)

          target = component_at(input.y, input.x)
          if MOUSE_FOCUS.include?(input.id) && input.press?
            # the redraw of the focus change can drop the capture (a Dialog, the component hidden) or open another one
            # (a release and a press): the capture of this press does not come back
            capture = @held[input.id] = Capture.new(target) if @releases
            change_focus(target) if target&.focusable? && !target.equal?(@focused)
            capture&.ready = true # after the focus change: if it raises, the button stays pressed without a capture
            unless target.nil? || capturable?(target) # hidden or under a Dialog: press and drag only to on_input
              capture&.target = nil
              target = nil
            end
          end
        else
          return false if input.release?

          target = @focused || active_root
        end
        offer_up(target) { |component| component.offer_input(input) }
      end

      # A movement of the drag goes to offer_drag of the captured component and
      # of its containers, the release to offer_input; without a capture, to
      # nobody. The movement and the release no longer go up if a component
      # drops the capture during the delivery, even if it then restores it (a
      # Dialog opened and closed, the component hidden and shown again).
      # @return [Boolean] true if a component has consumed the event
      def offer_captured(input)
        id = input.id
        capture = @held[id]
        target = captor(capture)
        unless input.release?
          return offer_up(target) do |component|
            # even a new capture of the same component (a release and a press) stops the event from going up
            break false unless @held[id].equal?(capture) && captor(capture)

            component.offer_drag(input)
          end
        end

        @held.delete(id) # before the callbacks: a press that they send is a new click
        @releasing << capture # but the capture can still be dropped: release_capture and a Dialog find it here
        begin
          offer_up(target) do |component|
            break false unless captor(capture)

            component.offer_input(input)
          end
        ensure
          @releasing.delete(capture)
        end
      end

      # The captured component, if the capture is ready and the component is
      # still visible and in the active root; otherwise the capture is dropped
      # for the rest of the drag, even if the component becomes visible again or
      # the dialog closes.
      # @return [Component, nil]
      def captor(capture)
        target = capture.target
        return nil unless capture.ready && target
        return target if capturable?(target)

        capture.target = nil
      end

      def capturable?(component) = component.visible? && in_tree?(component)

      # Offers the event (the block) to target and to its containers, as far as
      # the active root, until one consumes it. With target nil, false.
      # @return [Boolean] true if a component has consumed the event
      def offer_up(target)
        top = active_root
        while target && !target.closed?
          return true if yield(target)
          break if target.equal?(top)

          target = target.parent
        end
        false
      end

      # Tab and Shift+Tab, without Ctrl, Alt and the other modifiers.
      def focus_key(input)
        mods = input.modifiers
        return false unless input.id == Key::TAB && !input.release? && mods.nobits?(MOD_CTRL | MOD_ALT | MOD_OTHER)

        !cycle_focus(mods.anybits?(MOD_SHIFT) ? -1 : 1).nil? # consumed if there was a candidate
      end

      def resized(rows, cols)
        keeping_focus do
          @root.layout(rows, cols)
          @modals.each { |dialog| dialog.place(rows, cols) }
        end
        restore_focus
        super
      end

      def render_frame
        # one view at a time leaves the list before the drawing: a drawing that raises is not repeated at each render,
        # and the views after it stay in the queue
        stale, @stale = @stale, []
        begin
          while (component = stale.shift)
            component.redraw unless component.closed?
          end
        ensure
          stale.each { |rest| redraw_later(rest) }
        end
        update_cursor
        super
      end

      def update_cursor
        component = @focused
        pos = component&.visible? ? component.cursor : nil
        at = pos && [component.plane.abs_y + pos[0], component.plane.abs_x + pos[1]]
        return if at == @cursor_at

        @cursor_at = at
        at ? context.cursor_enable(y: at[0], x: at[1]) : context.cursor_disable
      rescue ContextError
        nil # without a tty notcurses does not hide the cursor (tested on /dev/null)
      end
    end
  end
end
