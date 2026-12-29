# frozen_string_literal: true

module Notcurses
  # Root of the exception hierarchy of the wrapper. Argument errors (wrong type
  # or range) are instead +TypeError+ and +ArgumentError+, and are raised before
  # any C call.
  class Error < StandardError; end

  # The context cannot start: +notcurses_init+ or +ncdirect_init+ return NULL,
  # another context is already active in the process (notcurses allows only one),
  # the output cannot be opened or, for a {Context}, the terminal is not larger
  # than the margins or has no size.
  class InitError < Error; end

  # Use of an object after +close+ or +destroy+, or after its owner has been
  # closed (for example a plane after the context has been closed).
  class ClosedError < Error; end

  # +notcurses_render+, +ncpile_render+, +ncpile_rasterize+ or
  # +notcurses_refresh+ return -1.
  class RenderError < Error; end

  # The terminal is smaller than the margins of the context (margins: of
  # {Context#initialize}). The operations that draw raise it before the C call:
  # {Context#render}, {Context#refresh}, {Plane#render_pile} and the fades,
  # {Visual#stream} without a block and, on the scrolling stdplane,
  # {Plane#scrollup}, {Plane#scrollup_child} and the writes that wrap. notcurses
  # 3.0.18 would subtract the margins from unsigned sizes (render.c:84-91), up
  # to aborting the process. A terminal exactly as large as the margins is still
  # drawn, in a 1x1 area.
  #
  # When the terminal is large enough again, the same call succeeds. After the
  # terminal grows, call {Context#refresh} first: the render alone does not
  # rewrite the cells that notcurses considers unchanged, and the terminal may
  # have cut them. {UI::EventLoop#run} skips the frame and does this by itself.
  #
  # The check comes right before the C call, which reads the terminal size again
  # by itself a few microseconds later. If in that time only one of the two
  # sizes drops below the margins, the render and the refresh raise the same
  # error, provided that the system denies the C code the roughly 64 GiB that it
  # requests: if the system grants them, the C code starts to fill them. If both
  # sizes drop below, the process can still abort: this takes a resize that
  # brings both below the margins at once, at that very moment. The time is
  # longer in two cases:
  # - with no_winch_sighandler: false, because after a resize the C code reads
  #   the size again at the end of the frame (render.c:1538-1541);
  # - with a {Plane#hline} that wraps more than once on the scrolling stdplane,
  #   because the C code renders at each newline.
  #
  # A write interrupted between two newlines leaves the text already written,
  # and a fade leaves the colors of the step already applied.
  class TerminalTooSmallError < RenderError; end

  # Failed operation on a context (cursor, mouse, alternate screen, line
  # signals, palette).
  class ContextError < Error; end

  # Failed operation on a plane (-1 or NULL from the C function).
  class PlaneError < Error; end

  # Failed operation on a cell (+nccell_load+, +nccell_duplicate+, ...).
  class CellError < Error; end

  # Failed +ncvisual_*+ or +ncblit_*+ operation.
  class VisualError < Error; end

  # Input error: +notcurses_get+ or +ncdirect_get+ return +(uint32_t)-1+.
  class InputError < Error; end

  # Failed creation of a widget, or failed operation on it.
  class WidgetError < Error; end

  # Failed +ncdirect_*+ operation.
  class DirectError < Error; end
end
