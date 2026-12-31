# frozen_string_literal: true

module Notcurses
  module FFI
    # ffi_lib is loaded in ffi.rb (libnotcurses, libnotcurses-core, libc)
    # Return type SomeClass.by_ref: NULL becomes an instance with .null? ==
    # true, not nil.
    # blocking: true (the call releases the GVL) only for the functions that
    # wait for the terminal or for time to pass: the init functions (answer to
    # DA1, without a timeout with a tty), ncdirect_cursor_yx,
    # ncdirect_cursor_move_yx, ncdirect_readline, ncvisual_stream,
    # ncdirect_render_image and ncdirect_raster_frame (with a pixel blitter, or
    # with an alignment on a terminal without hpa, they ask for the cursor
    # position: direct.c:225 and 439). Also ncvisual_from_file, ncvisual_decode,
    # ncvisual_decode_loop, ncdirect_render_frame and ncdirectf_from_file: they
    # open or read the file with ffmpeg, which is I/O without a time limit
    # (FIFO, URL, slow file system). Only on macOS, also notcurses_stop:
    # tcsetattr(TCSAFLUSH) (notcurses.c:147) waits until the terminal has read
    # the queued output, while on Linux a pty does not wait. The others hold the
    # GVL during the call.
    # The functions that write the frame (ncpile_rasterize, notcurses_refresh,
    # ncplane_scrollup and ncplane_scrollup_child on the stdplane) have a twin
    # with the same C symbol, the suffix _nogvl and blocking: true (ICH-609).
    # The writes that wrap on the scrolling stdplane (ncplane_putegc_yx,
    # ncplane_putc_yx, ncplane_hline_interp) also write a frame: the render is
    # inside ncplane_put (notcurses.c:1981-1984, ICH-611). The wrapper calls the
    # twin only from Guard.exclusive, that is, when no other thread is inside a
    # wrapper operation: every new function with blocking: true that touches the
    # state of the context goes through there.

    # ═══════════════════════════════════════
    # Notcurses lifecycle
    # ═══════════════════════════════════════

    # --- version ---
    attach_function :notcurses_version, [], :string
    attach_function :notcurses_version_components, [:pointer, :pointer, :pointer, :pointer], :void

    # --- init/stop ---
    attach_function :notcurses_init, [NotcursesOptions.by_ref, :pointer], :pointer, blocking: true
    attach_function :notcurses_core_init, [NotcursesOptions.by_ref, :pointer], :pointer, blocking: true
    attach_function :notcurses_stop, [:pointer], :int, blocking: ::FFI::Platform.mac?

    # --- options ---
    attach_function :notcurses_lex_margins, [:string, NotcursesOptions.by_ref], :int
    attach_function :notcurses_lex_blitter, [:string, :pointer], :int
    attach_function :notcurses_str_blitter, [:ncblitter_e], :string
    attach_function :notcurses_lex_scalemode, [:string, :pointer], :int
    attach_function :notcurses_str_scalemode, [:ncscale_e], :string

    # --- screen ---
    attach_function :notcurses_enter_alternate_screen, [:pointer], :int
    attach_function :notcurses_leave_alternate_screen, [:pointer], :int
    attach_function :notcurses_refresh, [:pointer, :pointer, :pointer], :int
    attach_function :notcurses_refresh_nogvl, :notcurses_refresh, [:pointer, :pointer, :pointer], :int, blocking: true

    # --- stdplane ---
    attach_function :notcurses_stdplane, [:pointer], :pointer
    attach_function :notcurses_stdplane_const, [:pointer], :pointer
    attach_function :notcurses_drop_planes, [:pointer], :void

    # --- rendering ---
    attach_function :ncpile_render, [:pointer], :int
    attach_function :ncpile_rasterize, [:pointer], :int
    attach_function :ncpile_rasterize_nogvl, :ncpile_rasterize, [:pointer], :int, blocking: true
    # REVIEW: 3.0.18 bug (src/lib/render.c): without postpaint the text is not emitted (*buflen 0); *buf is the internal
    # buffer of notcurses (mmap on Linux, malloc elsewhere): do not call free() even though the header asks for it
    attach_function :ncpile_render_to_buffer, [:pointer, :pointer, :pointer], :int
    # REVIEW: 3.0.18 bug (src/lib/render.c): it writes nothing to fp (raster_and_write uses nc->rstate.f) and frees
    # pile->crender without resetting it (double free in notcurses_stop)
    attach_function :ncpile_render_to_file, [:pointer, :pointer], :int
    # ALLOC: returns memory that must be freed with free()
    attach_function :notcurses_at_yx, [:pointer, :uint, :uint, :pointer, :pointer], :pointer

    # --- cursor ---
    attach_function :notcurses_cursor_enable, [:pointer, :int, :int], :int
    attach_function :notcurses_cursor_disable, [:pointer], :int
    attach_function :notcurses_cursor_yx, [:pointer, :pointer, :pointer], :int

    # --- capabilities ---
    attach_function :notcurses_supported_styles, [:pointer], :uint16
    attach_function :notcurses_palette_size, [:pointer], :uint
    # ALLOC: returns memory that must be freed with free()
    attach_function :notcurses_detected_terminal, [:pointer], :pointer
    attach_function :notcurses_capabilities, [:pointer], NcCapabilities.by_ref
    attach_function :notcurses_check_pixel_support, [:pointer], :ncpixelimpl_e
    attach_function :notcurses_canopen_images, [:pointer], :bool
    attach_function :notcurses_canopen_videos, [:pointer], :bool

    # ═══════════════════════════════════════
    # NcPlane
    # ═══════════════════════════════════════

    # --- pile ---
    attach_function :ncpile_top, [:pointer], :pointer
    attach_function :ncpile_bottom, [:pointer], :pointer
    attach_function :ncpile_create, [:pointer, NcPlaneOptions.by_ref], :pointer

    # --- creation ---
    attach_function :ncplane_create, [:pointer, NcPlaneOptions.by_ref], :pointer
    attach_function :ncplane_resize_maximize, [:pointer], :int
    attach_function :ncplane_resize_marginalized, [:pointer], :int
    attach_function :ncplane_resize_realign, [:pointer], :int
    attach_function :ncplane_resize_placewithin, [:pointer], :int
    # callback: int(*resizecb)(struct ncplane*)
    attach_function :ncplane_set_resizecb, [:pointer, :pointer], :void
    # callback: int (*)(struct ncplane*)
    attach_function :ncplane_resizecb, [:pointer], :pointer
    attach_function :ncplane_set_name, [:pointer, :string], :int
    # ALLOC: returns memory that must be freed with free()
    attach_function :ncplane_name, [:pointer], :pointer
    attach_function :ncplane_dup, [:pointer, :pointer], :pointer
    attach_function :ncplane_resize, [:pointer, :int, :int, :uint, :uint, :int, :int, :uint, :uint], :int
    attach_function :ncplane_destroy, [:pointer], :int
    attach_function :ncplane_family_destroy, [:pointer], :int

    # --- relations ---
    attach_function :ncplane_notcurses, [:pointer], :pointer
    attach_function :ncplane_notcurses_const, [:pointer], :pointer
    attach_function :ncplane_reparent, [:pointer, :pointer], :pointer
    attach_function :ncplane_reparent_family, [:pointer, :pointer], :pointer
    attach_function :ncplane_parent, [:pointer], :pointer
    attach_function :ncplane_parent_const, [:pointer], :pointer

    # --- geometry ---
    attach_function :ncplane_dim_yx, [:pointer, :pointer, :pointer], :void
    attach_function :ncplane_pixel_geom, [:pointer, :pointer, :pointer, :pointer, :pointer, :pointer, :pointer], :void
    attach_function :ncplane_translate, [:pointer, :pointer, :pointer, :pointer], :void
    attach_function :ncplane_translate_abs, [:pointer, :pointer, :pointer], :bool
    attach_function :ncplane_yx, [:pointer, :pointer, :pointer], :void
    attach_function :ncplane_y, [:pointer], :int
    attach_function :ncplane_x, [:pointer], :int
    attach_function :ncplane_abs_yx, [:pointer, :pointer, :pointer], :void
    attach_function :ncplane_abs_y, [:pointer], :int
    attach_function :ncplane_abs_x, [:pointer], :int
    attach_function :ncplane_center_abs, [:pointer, :pointer, :pointer], :void

    # --- z-order ---
    attach_function :ncplane_move_yx, [:pointer, :int, :int], :int
    attach_function :ncplane_move_above, [:pointer, :pointer], :int
    attach_function :ncplane_move_below, [:pointer, :pointer], :int
    attach_function :ncplane_move_family_above, [:pointer, :pointer], :int
    attach_function :ncplane_move_family_below, [:pointer, :pointer], :int
    attach_function :ncplane_below, [:pointer], :pointer
    attach_function :ncplane_above, [:pointer], :pointer

    # --- scrolling ---
    attach_function :ncplane_set_scrolling, [:pointer, :uint], :bool
    attach_function :ncplane_scrolling_p, [:pointer], :bool
    attach_function :ncplane_set_autogrow, [:pointer, :uint], :bool
    attach_function :ncplane_autogrow_p, [:pointer], :bool
    attach_function :ncplane_scrollup, [:pointer, :int], :int
    attach_function :ncplane_scrollup_nogvl, :ncplane_scrollup, [:pointer, :int], :int, blocking: true
    attach_function :ncplane_scrollup_child, [:pointer, :pointer], :int
    attach_function :ncplane_scrollup_child_nogvl, :ncplane_scrollup_child, [:pointer, :pointer], :int, blocking: true
    attach_function :ncplane_rotate_cw, [:pointer], :int
    attach_function :ncplane_rotate_ccw, [:pointer], :int

    # --- cursor ---
    attach_function :ncplane_cursor_move_yx, [:pointer, :int, :int], :int
    attach_function :ncplane_cursor_move_rel, [:pointer, :int, :int], :int
    attach_function :ncplane_home, [:pointer], :void
    attach_function :ncplane_cursor_yx, [:pointer, :pointer, :pointer], :void

    # --- content ---
    attach_function :ncplane_set_base_cell, [:pointer, NcCell.by_ref], :int
    attach_function :ncplane_set_base, [:pointer, :string, :uint16, :uint64], :int
    attach_function :ncplane_base, [:pointer, NcCell.by_ref], :int
    # ALLOC: returns memory that must be freed with free()
    attach_function :ncplane_at_cursor, [:pointer, :pointer, :pointer], :pointer
    attach_function :ncplane_at_cursor_cell, [:pointer, NcCell.by_ref], :int
    # ALLOC: returns memory that must be freed with free()
    attach_function :ncplane_at_yx, [:pointer, :int, :int, :pointer, :pointer], :pointer
    attach_function :ncplane_at_yx_cell, [:pointer, :int, :int, NcCell.by_ref], :int
    # ALLOC: returns memory that must be freed with free()
    attach_function :ncplane_contents, [:pointer, :int, :int, :uint, :uint], :pointer
    attach_function :ncplane_set_userptr, [:pointer, :pointer], :pointer
    attach_function :ncplane_userptr, [:pointer], :pointer
    # NOTE: might belong to NcVisual
    # ALLOC: returns memory that must be freed with free()
    attach_function :ncplane_as_rgba, [:pointer, :ncblitter_e, :int, :int, :uint, :uint, :pointer, :pointer], :pointer
    attach_function :ncplane_mergedown_simple, [:pointer, :pointer], :int
    attach_function :ncplane_mergedown, [:pointer, :pointer, :int, :int, :uint, :uint, :int, :int], :int
    attach_function :ncplane_erase, [:pointer], :void
    attach_function :ncplane_erase_region, [:pointer, :int, :int, :int, :int], :int
    attach_function :ncplane_greyscale, [:pointer], :void
    # NOTE: might belong to NcVisual
    attach_function :ncplane_qrcode, [:pointer, :pointer, :pointer, :pointer, :size_t], :int

    # --- output ---
    # NOTE: might belong to Notcurses lifecycle (string utilities)
    attach_function :ncstrwidth, [:string, :pointer, :pointer], :int
    attach_function :ncplane_putc_yx, [:pointer, :int, :int, NcCell.by_ref], :int
    attach_function :ncplane_putc_yx_nogvl, :ncplane_putc_yx, [:pointer, :int, :int, NcCell.by_ref], :int, blocking: true
    attach_function :ncplane_putchar_stained, [:pointer, :char], :int
    attach_function :ncplane_putegc_yx, [:pointer, :int, :int, :string, :pointer], :int
    attach_function :ncplane_putegc_yx_nogvl, :ncplane_putegc_yx, [:pointer, :int, :int, :string, :pointer], :int,
      blocking: true
    attach_function :ncplane_putegc_stained, [:pointer, :string, :pointer], :int
    # gclust: const wchar_t*, array of :wchar_t terminated by 0
    attach_function :ncplane_putwegc_stained, [:pointer, :pointer, :pointer], :int
    attach_function :ncplane_putnstr_aligned, [:pointer, :int, :ncalign_e, :size_t, :string], :int
    # gclustarr: const wchar_t*, array of :wchar_t terminated by 0
    attach_function :ncplane_putwstr_stained, [:pointer, :pointer], :int
    # REVIEW: a va_list cannot be built from Ruby; use the inline ncplane_printf* functions of inline_reimpl.rb
    attach_function :ncplane_vprintf_aligned, [:pointer, :int, :ncalign_e, :string, :pointer], :int
    # REVIEW: a va_list cannot be built from Ruby; use the inline ncplane_printf* functions of inline_reimpl.rb
    attach_function :ncplane_vprintf_yx, [:pointer, :int, :int, :string, :pointer], :int
    # REVIEW: a va_list cannot be built from Ruby; use the inline ncplane_printf* functions of inline_reimpl.rb
    attach_function :ncplane_vprintf_stained, [:pointer, :string, :pointer], :int
    attach_function :ncplane_puttext, [:pointer, :int, :ncalign_e, :string, :pointer], :int

    # --- styles ---
    attach_function :ncplane_styles, [:pointer], :uint16
    attach_function :ncplane_format, [:pointer, :int, :int, :uint, :uint, :uint16], :int
    attach_function :ncplane_set_styles, [:pointer, :uint], :void
    attach_function :ncplane_on_styles, [:pointer, :uint], :void
    attach_function :ncplane_off_styles, [:pointer, :uint], :void

    # --- lines and boxes ---
    attach_function :ncplane_hline_interp, [:pointer, NcCell.by_ref, :uint, :uint64, :uint64], :int
    attach_function :ncplane_hline_interp_nogvl, :ncplane_hline_interp, [:pointer, NcCell.by_ref, :uint, :uint64, :uint64],
      :int, blocking: true
    attach_function :ncplane_vline_interp, [:pointer, NcCell.by_ref, :uint, :uint64, :uint64], :int
    attach_function :ncplane_box, [:pointer, NcCell.by_ref, NcCell.by_ref, NcCell.by_ref, NcCell.by_ref, NcCell.by_ref, NcCell.by_ref, :uint, :uint, :uint], :int
    attach_function :ncplane_polyfill_yx, [:pointer, :int, :int, NcCell.by_ref], :int
    attach_function :ncplane_gradient, [:pointer, :int, :int, :uint, :uint, :string, :uint16, :uint64, :uint64, :uint64, :uint64], :int
    attach_function :ncplane_gradient2x1, [:pointer, :int, :int, :uint, :uint, :uint32, :uint32, :uint32, :uint32], :int
    attach_function :ncplane_stain, [:pointer, :int, :int, :uint, :uint, :uint64, :uint64, :uint64, :uint64], :int

    # --- nccell (content and style) ---
    attach_function :nccell_load, [:pointer, NcCell.by_ref, :string], :int
    # twin with the text as a pointer: the code that splits a long text into
    # pieces advances in the buffer, without copying the rest of the text at
    # each call (ICH-683; ruby-ffi 1.17 rejects an FFI::Pointer for a :string
    # parameter)
    attach_function :nccell_load_ptr, :nccell_load, [:pointer, NcCell.by_ref, :pointer], :int
    attach_function :nccell_duplicate, [:pointer, NcCell.by_ref, NcCell.by_ref], :int
    attach_function :nccell_release, [:pointer, NcCell.by_ref], :void
    attach_function :nccell_extended_gcluster, [:pointer, NcCell.by_ref], :string

    # ═══════════════════════════════════════
    # Input
    # ═══════════════════════════════════════

    # --- reading ---
    attach_function :notcurses_get, [:pointer, Timespec.by_ref, NcInput.by_ref], :uint32
    # ni: array of vcount NcInput (e.g. ::FFI::MemoryPointer.new(NcInput, vcount))
    attach_function :notcurses_getvec, [:pointer, Timespec.by_ref, :pointer, :int], :int
    attach_function :notcurses_inputready_fd, [:pointer], :int

    # --- mouse and signals ---
    attach_function :notcurses_mice_enable, [:pointer, :uint], :int
    attach_function :notcurses_linesigs_disable, [:pointer], :int
    attach_function :notcurses_linesigs_enable, [:pointer], :int

    # --- ucs32 ---
    # NOTE: might belong to Notcurses lifecycle (UTF-8 utilities)
    # ucs32: array of ucs32count uint32_t; resultbuf: buffer of buflen bytes
    attach_function :notcurses_ucs32_to_utf8, [:pointer, :uint, :pointer, :size_t], :int

    # ═══════════════════════════════════════
    # Channels / Colors
    # ═══════════════════════════════════════

    # --- colors of the plane ---
    # NOTE: might belong to NcPlane
    attach_function :ncplane_channels, [:pointer], :uint64
    # NOTE: might belong to NcPlane
    attach_function :ncplane_set_channels, [:pointer, :uint64], :void
    # NOTE: might belong to NcPlane
    attach_function :ncplane_set_bchannel, [:pointer, :uint32], :uint64
    # NOTE: might belong to NcPlane
    attach_function :ncplane_set_fchannel, [:pointer, :uint32], :uint64
    # NOTE: might belong to NcPlane
    attach_function :ncplane_set_fg_rgb8, [:pointer, :uint, :uint, :uint], :int
    # NOTE: might belong to NcPlane
    attach_function :ncplane_set_bg_rgb8, [:pointer, :uint, :uint, :uint], :int
    # NOTE: might belong to NcPlane
    attach_function :ncplane_set_bg_rgb8_clipped, [:pointer, :int, :int, :int], :void
    # NOTE: might belong to NcPlane
    attach_function :ncplane_set_fg_rgb8_clipped, [:pointer, :int, :int, :int], :void
    # NOTE: might belong to NcPlane
    attach_function :ncplane_set_fg_rgb, [:pointer, :uint32], :int
    # NOTE: might belong to NcPlane
    attach_function :ncplane_set_bg_rgb, [:pointer, :uint32], :int
    # NOTE: might belong to NcPlane
    attach_function :ncplane_set_fg_default, [:pointer], :void
    # NOTE: might belong to NcPlane
    attach_function :ncplane_set_bg_default, [:pointer], :void
    # NOTE: might belong to NcPlane
    attach_function :ncplane_set_fg_palindex, [:pointer, :uint], :int
    # NOTE: might belong to NcPlane
    attach_function :ncplane_set_bg_palindex, [:pointer, :uint], :int
    # NOTE: might belong to NcPlane
    attach_function :ncplane_set_fg_alpha, [:pointer, :int], :int
    # NOTE: might belong to NcPlane
    attach_function :ncplane_set_bg_alpha, [:pointer, :int], :int

    # --- palette ---
    attach_function :ncpalette_new, [:pointer], NcPalette.by_ref
    attach_function :ncpalette_use, [:pointer, NcPalette.by_ref], :int
    attach_function :ncpalette_free, [NcPalette.by_ref], :void

    # --- default ---
    attach_function :notcurses_default_foreground, [:pointer, :pointer], :int
    attach_function :notcurses_default_background, [:pointer, :pointer], :int

    # ═══════════════════════════════════════
    # NcVisual
    # ═══════════════════════════════════════

    # --- ncvisual ---
    attach_function :ncvisual_from_file, [:string], :pointer, blocking: true
    attach_function :ncvisual_from_rgba, [:pointer, :int, :int, :int], :pointer
    attach_function :ncvisual_from_rgb_packed, [:pointer, :int, :int, :int, :int], :pointer
    attach_function :ncvisual_from_rgb_loose, [:pointer, :int, :int, :int, :int], :pointer
    attach_function :ncvisual_from_bgra, [:pointer, :int, :int, :int], :pointer
    # palette: array of at least palsize uint32_t channels
    attach_function :ncvisual_from_palidx, [:pointer, :int, :int, :int, :int, :int, :pointer], :pointer
    attach_function :ncvisual_from_plane, [:pointer, :ncblitter_e, :int, :int, :uint, :uint], :pointer
    attach_function :ncvisual_from_sixel, [:string, :uint, :uint], :pointer
    attach_function :ncvisual_geom, [:pointer, :pointer, NcVisualOptions.by_ref, NcVgeom.by_ref], :int
    attach_function :ncvisual_destroy, [:pointer], :void
    attach_function :ncvisual_decode, [:pointer], :int, blocking: true
    attach_function :ncvisual_decode_loop, [:pointer], :int, blocking: true
    attach_function :ncvisual_rotate, [:pointer, :double], :int
    attach_function :ncvisual_resize, [:pointer, :int, :int], :int
    attach_function :ncvisual_resize_noninterpolative, [:pointer, :int, :int], :int
    attach_function :ncvisual_polyfill_yx, [:pointer, :uint, :uint, :uint32], :int
    attach_function :ncvisual_at_yx, [:pointer, :uint, :uint, :pointer], :int
    attach_function :ncvisual_set_yx, [:pointer, :uint, :uint, :uint32], :int
    attach_function :ncvisual_blit, [:pointer, :pointer, NcVisualOptions.by_ref], :pointer
    attach_function :ncvisual_subtitle_plane, [:pointer, :pointer], :pointer
    attach_function :ncvisual_media_defblitter, [:pointer, :ncscale_e], :ncblitter_e
    attach_function :ncvisual_simple_streamer, [:pointer, NcVisualOptions.by_ref, Timespec.by_ref, :pointer], :int
    # callback: int (*ncstreamcb)(struct ncvisual*, struct ncvisual_options*, const struct timespec*, void*)
    attach_function :ncvisual_stream, [:pointer, :pointer, :float, :pointer, NcVisualOptions.by_ref, :pointer], :int,
      blocking: true

    # --- ncblit ---
    attach_function :ncblit_rgba, [:pointer, :int, NcVisualOptions.by_ref], :int
    attach_function :ncblit_bgrx, [:pointer, :int, NcVisualOptions.by_ref], :int
    attach_function :ncblit_rgb_packed, [:pointer, :int, NcVisualOptions.by_ref, :int], :int
    attach_function :ncblit_rgb_loose, [:pointer, :int, NcVisualOptions.by_ref, :int], :int

    # ═══════════════════════════════════════
    # Widgets (selector, menu, reader, reel, tabbed, tree, plot, progbar)
    # ═══════════════════════════════════════

    # --- ncreel ---
    attach_function :ncreel_create, [:pointer, NcReelOptions.by_ref], :pointer
    attach_function :ncreel_plane, [:pointer], :pointer
    # callback: int (*tabletcb)(struct nctablet* t, bool drawfromtop)
    attach_function :ncreel_add, [:pointer, :pointer, :pointer, :pointer, :pointer], :pointer
    attach_function :ncreel_tabletcount, [:pointer], :int
    attach_function :ncreel_del, [:pointer, :pointer], :int
    attach_function :ncreel_redraw, [:pointer], :int
    attach_function :ncreel_offer_input, [:pointer, NcInput.by_ref], :bool
    attach_function :ncreel_focused, [:pointer], :pointer
    attach_function :ncreel_next, [:pointer], :pointer
    attach_function :ncreel_prev, [:pointer], :pointer
    attach_function :ncreel_destroy, [:pointer], :void
    attach_function :nctablet_userptr, [:pointer], :pointer
    attach_function :nctablet_plane, [:pointer], :pointer

    # --- ncselector ---
    attach_function :ncselector_create, [:pointer, NcSelectorOptions.by_ref], :pointer
    attach_function :ncselector_additem, [:pointer, NcSelectorItem.by_ref], :int
    attach_function :ncselector_delitem, [:pointer, :string], :int
    attach_function :ncselector_selected, [:pointer], :string
    attach_function :ncselector_plane, [:pointer], :pointer
    attach_function :ncselector_previtem, [:pointer], :string
    attach_function :ncselector_nextitem, [:pointer], :string
    attach_function :ncselector_offer_input, [:pointer, NcInput.by_ref], :bool
    # ALLOC: the string written to *item (char**) must be freed with free()
    attach_function :ncselector_destroy, [:pointer, :pointer], :void

    # --- ncmultiselector ---
    attach_function :ncmultiselector_create, [:pointer, NcMultiselectorOptions.by_ref], :pointer
    # selected: array of count bool (e.g. ::FFI::MemoryPointer.new(:bool,
    # count))
    attach_function :ncmultiselector_selected, [:pointer, :pointer, :uint], :int
    attach_function :ncmultiselector_plane, [:pointer], :pointer
    attach_function :ncmultiselector_offer_input, [:pointer, NcInput.by_ref], :bool
    attach_function :ncmultiselector_destroy, [:pointer], :void

    # --- nctree ---
    attach_function :nctree_create, [:pointer, NcTreeOptions.by_ref], :pointer
    attach_function :nctree_plane, [:pointer], :pointer
    attach_function :nctree_redraw, [:pointer], :int
    attach_function :nctree_offer_input, [:pointer, NcInput.by_ref], :bool
    attach_function :nctree_focused, [:pointer], :pointer
    attach_function :nctree_next, [:pointer], :pointer
    attach_function :nctree_prev, [:pointer], :pointer
    # spec: array of unsigned terminated by UINT_MAX (e.g. ::FFI::MemoryPointer.new(:uint, n + 1))
    attach_function :nctree_goto, [:pointer, :pointer, :pointer], :pointer
    # spec: array of unsigned terminated by UINT_MAX (e.g. ::FFI::MemoryPointer.new(:uint, n + 1))
    attach_function :nctree_add, [:pointer, :pointer, NcTreeItem.by_ref], :int
    # spec: array of unsigned terminated by UINT_MAX (e.g. ::FFI::MemoryPointer.new(:uint, n + 1))
    attach_function :nctree_del, [:pointer, :pointer], :int
    attach_function :nctree_destroy, [:pointer], :void

    # --- ncmenu ---
    attach_function :ncmenu_create, [:pointer, NcMenuOptions.by_ref], :pointer
    attach_function :ncmenu_unroll, [:pointer, :int], :int
    attach_function :ncmenu_rollup, [:pointer], :int
    attach_function :ncmenu_nextsection, [:pointer], :int
    attach_function :ncmenu_prevsection, [:pointer], :int
    attach_function :ncmenu_nextitem, [:pointer], :int
    attach_function :ncmenu_previtem, [:pointer], :int
    attach_function :ncmenu_item_set_status, [:pointer, :string, :string, :bool], :int
    attach_function :ncmenu_selected, [:pointer, NcInput.by_ref], :string
    attach_function :ncmenu_mouse_selected, [:pointer, NcInput.by_ref, NcInput.by_ref], :string
    attach_function :ncmenu_plane, [:pointer], :pointer
    attach_function :ncmenu_offer_input, [:pointer, NcInput.by_ref], :bool
    attach_function :ncmenu_destroy, [:pointer], :void

    # --- ncprogbar ---
    attach_function :ncprogbar_create, [:pointer, NcProgbarOptions.by_ref], :pointer
    attach_function :ncprogbar_plane, [:pointer], :pointer
    attach_function :ncprogbar_set_progress, [:pointer, :double], :int
    attach_function :ncprogbar_progress, [:pointer], :double
    attach_function :ncprogbar_destroy, [:pointer], :void

    # --- nctabbed ---
    attach_function :nctabbed_create, [:pointer, NcTabbedOptions.by_ref], :pointer
    attach_function :nctabbed_destroy, [:pointer], :void
    attach_function :nctabbed_redraw, [:pointer], :void
    attach_function :nctabbed_ensure_selected_header_visible, [:pointer], :void
    attach_function :nctabbed_selected, [:pointer], :pointer
    attach_function :nctabbed_leftmost, [:pointer], :pointer
    attach_function :nctabbed_tabcount, [:pointer], :int
    attach_function :nctabbed_plane, [:pointer], :pointer
    attach_function :nctabbed_content_plane, [:pointer], :pointer
    # callback: void (*tabcb)(struct nctab* t, struct ncplane* ncp, void* curry)
    attach_function :nctab_cb, [:pointer], :pointer
    attach_function :nctab_name, [:pointer], :string
    attach_function :nctab_name_width, [:pointer], :int
    attach_function :nctab_userptr, [:pointer], :pointer
    attach_function :nctab_next, [:pointer], :pointer
    attach_function :nctab_prev, [:pointer], :pointer
    # callback: void (*tabcb)(struct nctab* t, struct ncplane* ncp, void* curry)
    attach_function :nctabbed_add, [:pointer, :pointer, :pointer, :pointer, :string, :pointer], :pointer
    attach_function :nctabbed_del, [:pointer, :pointer], :int
    attach_function :nctab_move, [:pointer, :pointer, :pointer, :pointer], :int
    attach_function :nctab_move_right, [:pointer, :pointer], :void
    attach_function :nctab_move_left, [:pointer, :pointer], :void
    attach_function :nctabbed_rotate, [:pointer, :int], :void
    attach_function :nctabbed_next, [:pointer], :pointer
    attach_function :nctabbed_prev, [:pointer], :pointer
    attach_function :nctabbed_select, [:pointer, :pointer], :pointer
    attach_function :nctabbed_channels, [:pointer, :pointer, :pointer, :pointer], :void
    attach_function :nctabbed_separator, [:pointer], :string
    attach_function :nctabbed_separator_width, [:pointer], :int
    attach_function :nctabbed_set_hdrchan, [:pointer, :uint64], :void
    attach_function :nctabbed_set_selchan, [:pointer, :uint64], :void
    attach_function :nctabbed_set_sepchan, [:pointer, :uint64], :void
    # callback (parameter newcb and return value): void (*tabcb)(struct nctab* t, struct ncplane* ncp, void* curry)
    attach_function :nctab_set_cb, [:pointer, :pointer], :pointer
    attach_function :nctab_set_name, [:pointer, :string], :int
    attach_function :nctab_set_userptr, [:pointer, :pointer], :pointer
    attach_function :nctabbed_set_separator, [:pointer, :string], :int

    # --- ncplot ---
    attach_function :ncuplot_create, [:pointer, NcPlotOptions.by_ref, :uint64, :uint64], :pointer
    attach_function :ncdplot_create, [:pointer, NcPlotOptions.by_ref, :double, :double], :pointer
    attach_function :ncuplot_plane, [:pointer], :pointer
    attach_function :ncdplot_plane, [:pointer], :pointer
    attach_function :ncuplot_add_sample, [:pointer, :uint64, :uint64], :int
    attach_function :ncdplot_add_sample, [:pointer, :uint64, :double], :int
    attach_function :ncuplot_set_sample, [:pointer, :uint64, :uint64], :int
    attach_function :ncdplot_set_sample, [:pointer, :uint64, :double], :int
    attach_function :ncuplot_sample, [:pointer, :uint64, :pointer], :int
    attach_function :ncdplot_sample, [:pointer, :uint64, :pointer], :int
    attach_function :ncuplot_destroy, [:pointer], :void
    attach_function :ncdplot_destroy, [:pointer], :void

    # --- ncreader ---
    attach_function :ncreader_create, [:pointer, NcReaderOptions.by_ref], :pointer
    attach_function :ncreader_clear, [:pointer], :int
    attach_function :ncreader_plane, [:pointer], :pointer
    attach_function :ncreader_offer_input, [:pointer, NcInput.by_ref], :bool
    attach_function :ncreader_move_left, [:pointer], :int
    attach_function :ncreader_move_right, [:pointer], :int
    attach_function :ncreader_move_up, [:pointer], :int
    attach_function :ncreader_move_down, [:pointer], :int
    attach_function :ncreader_write_egc, [:pointer, :string], :int
    # ALLOC: returns memory that must be freed with free()
    attach_function :ncreader_contents, [:pointer], :pointer
    # ALLOC: the string written to *contents (char**) must be freed with free()
    attach_function :ncreader_destroy, [:pointer, :pointer], :void

    # --- ncfdplane ---
    # NOTE: might belong to Input (I/O wrapper, not a widget)
    # callback: int(*ncfdplane_callback)(struct ncfdplane* n, const void* buf, size_t s, void* curry)
    # callback: int(*ncfdplane_done_cb)(struct ncfdplane* n, int fderrno, void* curry)
    attach_function :ncfdplane_create, [:pointer, NcFdplaneOptions.by_ref, :int, :pointer, :pointer], :pointer
    # NOTE: might belong to Input (I/O wrapper, not a widget)
    attach_function :ncfdplane_plane, [:pointer], :pointer
    # NOTE: might belong to Input (I/O wrapper, not a widget)
    attach_function :ncfdplane_destroy, [:pointer], :int

    # --- ncsubproc ---
    # NOTE: might belong to Input (I/O wrapper, not a widget)
    # arg: array of char* terminated by NULL (e.g. ::FFI::MemoryPointer.new(:pointer, n + 1))
    # callback: int(*ncfdplane_callback)(struct ncfdplane* n, const void* buf, size_t s, void* curry)
    # callback: int(*ncfdplane_done_cb)(struct ncfdplane* n, int fderrno, void* curry)
    attach_function :ncsubproc_createv, [:pointer, NcSubprocOptions.by_ref, :string, :pointer, :pointer, :pointer], :pointer
    # NOTE: might belong to Input (I/O wrapper, not a widget)
    # arg: array of char* terminated by NULL (e.g. ::FFI::MemoryPointer.new(:pointer, n + 1))
    # callback: int(*ncfdplane_callback)(struct ncfdplane* n, const void* buf, size_t s, void* curry)
    # callback: int(*ncfdplane_done_cb)(struct ncfdplane* n, int fderrno, void* curry)
    attach_function :ncsubproc_createvp, [:pointer, NcSubprocOptions.by_ref, :string, :pointer, :pointer, :pointer], :pointer
    # NOTE: might belong to Input (I/O wrapper, not a widget)
    # arg, env: arrays of char* terminated by NULL (e.g. ::FFI::MemoryPointer.new(:pointer, n + 1))
    # callback: int(*ncfdplane_callback)(struct ncfdplane* n, const void* buf, size_t s, void* curry)
    # callback: int(*ncfdplane_done_cb)(struct ncfdplane* n, int fderrno, void* curry)
    attach_function :ncsubproc_createvpe, [:pointer, NcSubprocOptions.by_ref, :string, :pointer, :pointer, :pointer, :pointer], :pointer
    # NOTE: might belong to Input (I/O wrapper, not a widget)
    attach_function :ncsubproc_plane, [:pointer], :pointer
    # NOTE: might belong to Input (I/O wrapper, not a widget)
    attach_function :ncsubproc_destroy, [:pointer], :int

    # ═══════════════════════════════════════
    # Fade / Animation
    # ═══════════════════════════════════════

    # --- fade ---
    # callback: int (*fadecb)(struct notcurses* nc, struct ncplane* n, const struct timespec*, void* curry)
    attach_function :ncplane_fadeout, [:pointer, Timespec.by_ref, :pointer, :pointer], :int
    # callback: int (*fadecb)(struct notcurses* nc, struct ncplane* n, const struct timespec*, void* curry)
    attach_function :ncplane_fadein, [:pointer, Timespec.by_ref, :pointer, :pointer], :int
    attach_function :ncfadectx_setup, [:pointer], :pointer
    attach_function :ncfadectx_iterations, [:pointer], :int
    # callback: int (*fadecb)(struct notcurses* nc, struct ncplane* n, const struct timespec*, void* curry)
    attach_function :ncplane_fadeout_iteration, [:pointer, :pointer, :int, :pointer, :pointer], :int
    # callback: int (*fadecb)(struct notcurses* nc, struct ncplane* n, const struct timespec*, void* curry)
    attach_function :ncplane_fadein_iteration, [:pointer, :pointer, :int, :pointer, :pointer], :int
    # callback: int (*fadecb)(struct notcurses* nc, struct ncplane* n, const struct timespec*, void* curry)
    attach_function :ncplane_pulse, [:pointer, Timespec.by_ref, :pointer, :pointer], :int
    attach_function :ncfadectx_free, [:pointer], :void

    # ═══════════════════════════════════════
    # Stats / Debug
    # ═══════════════════════════════════════

    # --- stats ---
    # ALLOC: returns memory that must be freed with free() (st.to_ptr)
    attach_function :notcurses_stats_alloc, [:pointer], NcStats.by_ref
    attach_function :notcurses_stats, [:pointer, NcStats.by_ref], :void
    attach_function :notcurses_stats_reset, [:pointer, NcStats.by_ref], :void

    # --- debug ---
    # NOTE: might belong to Notcurses lifecycle (system information)
    # ALLOC: returns memory that must be freed with free()
    attach_function :notcurses_accountname, [], :pointer
    # NOTE: might belong to Notcurses lifecycle (system information)
    # ALLOC: returns memory that must be freed with free()
    attach_function :notcurses_hostname, [], :pointer
    # NOTE: might belong to Notcurses lifecycle (system information)
    # ALLOC: returns memory that must be freed with free()
    attach_function :notcurses_osversion, [], :pointer
    attach_function :notcurses_debug, [:pointer, :pointer], :void

    # --- metric ---
    # NOTE: might belong to Notcurses lifecycle (number formatting)
    # REVIEW: the C function returns buf (memory of the caller) or NULL; :string gives a copy of it (nil if NULL)
    attach_function :ncnmetric, [:uintmax_t, :size_t, :uintmax_t, :pointer, :int, :uintmax_t, :int], :string

    # ═══════════════════════════════════════
    # NcDirect (direct.h)
    # ═══════════════════════════════════════

    # --- init/stop ---
    attach_function :ncdirect_init, [:string, :pointer, :uint64], :pointer, blocking: true
    attach_function :ncdirect_core_init, [:string, :pointer, :uint64], :pointer, blocking: true
    attach_function :ncdirect_stop, [:pointer], :int

    # --- colors ---
    attach_function :ncdirect_set_fg_rgb, [:pointer, :uint], :int
    attach_function :ncdirect_set_bg_rgb, [:pointer, :uint], :int
    attach_function :ncdirect_set_fg_palindex, [:pointer, :int], :int
    attach_function :ncdirect_set_bg_palindex, [:pointer, :int], :int
    attach_function :ncdirect_palette_size, [:pointer], :uint
    attach_function :ncdirect_set_fg_default, [:pointer], :int
    attach_function :ncdirect_set_bg_default, [:pointer], :int

    # --- styles ---
    attach_function :ncdirect_supported_styles, [:pointer], :uint16
    attach_function :ncdirect_set_styles, [:pointer, :uint], :int
    attach_function :ncdirect_on_styles, [:pointer, :uint], :int
    attach_function :ncdirect_off_styles, [:pointer, :uint], :int
    attach_function :ncdirect_styles, [:pointer], :uint16

    # --- output ---
    attach_function :ncdirect_putstr, [:pointer, :uint64, :string], :int
    attach_function :ncdirect_putegc, [:pointer, :uint64, :string, :pointer], :int
    # ruby-ffi varargs: type/value pairs after fmt (e.g. :int, 5, :string, 'x')
    # NOTE: 3.0.18 bug (src/lib/direct.c:818): it writes with puts() to stdout, not to the FILE* of ncdirect_init, and
    # adds "\n"; it returns the value of puts(), not the columns
    attach_function :ncdirect_printf_aligned, [:pointer, :int, :ncalign_e, :string, :varargs], :int
    attach_function :ncdirect_flush, [:pointer], :int

    # --- screen ---
    attach_function :ncdirect_dim_x, [:pointer], :uint
    attach_function :ncdirect_dim_y, [:pointer], :uint
    attach_function :ncdirect_clear, [:pointer], :int

    # --- cursor ---
    attach_function :ncdirect_cursor_move_yx, [:pointer, :int, :int], :int, blocking: true
    attach_function :ncdirect_cursor_enable, [:pointer], :int
    attach_function :ncdirect_cursor_disable, [:pointer], :int
    attach_function :ncdirect_cursor_up, [:pointer, :int], :int
    attach_function :ncdirect_cursor_left, [:pointer, :int], :int
    attach_function :ncdirect_cursor_right, [:pointer, :int], :int
    attach_function :ncdirect_cursor_down, [:pointer, :int], :int
    attach_function :ncdirect_cursor_yx, [:pointer, :pointer, :pointer], :int, blocking: true
    attach_function :ncdirect_cursor_push, [:pointer], :int
    attach_function :ncdirect_cursor_pop, [:pointer], :int

    # --- lines and boxes ---
    attach_function :ncdirect_hline_interp, [:pointer, :string, :uint, :uint64, :uint64], :int
    attach_function :ncdirect_vline_interp, [:pointer, :string, :uint, :uint64, :uint64], :int
    # wchars: const wchar_t*, array of 6 :wchar_t (UL, UR, LL, LR, HL, VL)
    attach_function :ncdirect_box, [:pointer, :uint64, :uint64, :uint64, :uint64, :pointer, :uint, :uint, :uint], :int
    attach_function :ncdirect_rounded_box, [:pointer, :uint64, :uint64, :uint64, :uint64, :uint, :uint, :uint], :int
    attach_function :ncdirect_double_box, [:pointer, :uint64, :uint64, :uint64, :uint64, :uint, :uint, :uint], :int

    # --- input ---
    # ALLOC: returns memory that must be freed with free()
    attach_function :ncdirect_readline, [:pointer, :string], :pointer, blocking: true
    attach_function :ncdirect_get, [:pointer, Timespec.by_ref, NcInput.by_ref], :uint32
    attach_function :ncdirect_inputready_fd, [:pointer], :int

    # --- images ---
    attach_function :ncdirect_render_image, [:pointer, :string, :ncalign_e, :ncblitter_e, :ncscale_e], :int, blocking: true
    attach_function :ncdirect_render_frame, [:pointer, :string, :ncblitter_e, :ncscale_e, :int, :int], :pointer, blocking: true
    attach_function :ncdirect_raster_frame, [:pointer, :pointer, :ncalign_e], :int, blocking: true
    attach_function :ncdirectf_from_file, [:pointer, :string], :pointer, blocking: true
    attach_function :ncdirectf_free, [:pointer], :void
    attach_function :ncdirectf_render, [:pointer, :pointer, NcVisualOptions.by_ref], :pointer
    attach_function :ncdirectf_geom, [:pointer, :pointer, NcVisualOptions.by_ref, NcVgeom.by_ref], :int
    # callback: int (*ncstreamcb)(struct ncvisual*, struct ncvisual_options*, const struct timespec*, void*)
    attach_function :ncdirect_stream, [:pointer, :string, :pointer, NcVisualOptions.by_ref, :pointer], :int

    # --- capabilities ---
    attach_function :ncdirect_capabilities, [:pointer], NcCapabilities.by_ref
    # ALLOC: returns memory that must be freed with free()
    attach_function :ncdirect_detected_terminal, [:pointer], :pointer
    attach_function :ncdirect_canutf8, [:pointer], :bool
    attach_function :ncdirect_check_pixel_support, [:pointer], :int
    attach_function :ncdirect_canget_cursor, [:pointer], :bool

    # ═══════════════════════════════════════
    # libc
    # ═══════════════════════════════════════
    # fopen/fclose are needed for the FILE* of notcurses_init/ncdirect_init,
    # free (bound to ncpalette_free, below) for the ALLOC memory,
    # tcgetattr/tcsetattr for flow control (IXON), which notcurses does not
    # touch, and to read ISIG, the others for the inline reimplementations.
    # fileno gives the fd of the FILE* of ncdirect_init: a long write of Direct
    # calls fflush and then writes to the fd from Ruby, without the GVL, like
    # fbuf_finalize (fbuf.h:317-329); a _nogvl twin of ncdirect_putstr would
    # lose text, because fputs does not repeat the write after EINTR (ICH-612).
    # fflush(NULL) flushes the output streams of libc before the stop of Direct
    # moves fd 1 to /dev/null: ncdirect_stop flushes the stdout of libc when the
    # fd has already been moved (fbuf.h:321), and the text in that buffer would
    # be lost (ICH-560).
    # dup2 moves fd 1 to /dev/null during the stop of Direct and then puts it
    # back: on Ruby 3.1-3.4 IO#reopen notifies the other threads stopped on fd
    # 1, and their operation raises IOError; dup2 does not go through Ruby
    # (ICH-630).
    # open reopens the terminal for InitRelay without handing the GVL over:
    # after a File.open the init waits for its turn, about 100 ms for each Ruby
    # thread that computes (ICH-886). Without the mode argument: not for O_CREAT.
    # Menu.new needs towlower and wcwidth to know which cell of the bar
    # ncmenu_create underlines for the shortcut of a section: the C code looks
    # for the letter in the name with the same functions (menu.c:43-61,
    # ICH-684).

    # --- stdio ---
    attach_function :fopen, [:string, :string], :pointer
    attach_function :fclose, [:pointer], :int
    attach_function :fileno, [:pointer], :int
    attach_function :fflush, [:pointer], :int

    # --- descriptors ---
    attach_function :open, [:string, :int], :int
    attach_function :dup2, [:int, :int], :int

    # --- memory ---
    # free is ncpalette_free of libnotcurses-core, which only runs free(p)
    # (notcurses.c:2594-2596): the call goes through the dynamic linker and
    # reaches the allocator of the process, also the one of LD_PRELOAD
    # (jemalloc, tcmalloc, libc_malloc_debug), with which strdup and notcurses
    # have allocated. The free looked up with dlsym() in the handle of libc
    # would always be the one of glibc, and with another allocator it would
    # terminate the process (ICH-449, ICH-483).
    attach_function :free, :ncpalette_free, [:pointer], :void
    # ALLOC: returns memory that must be freed with free()
    attach_function :strdup, [:string], :pointer

    # --- strings and wide characters ---
    attach_function :snprintf, [:pointer, :size_t, :string, :varargs], :int
    attach_function :wcwidth, [:wchar_t], :int
    # wint_t towlower(wint_t): wint_t is unsigned int on glibc and int on macOS,
    # with the same 32 bits; ncmenu_create passes it the uint32_t id of the
    # shortcut as it is (menu.c:54)
    attach_function :towlower, [:uint32], :uint32
    attach_function :wcswidth, [:pointer, :size_t], :int
    attach_function :wcslen, [:pointer], :size_t
    attach_function :wcsrtombs, [:pointer, :pointer, :size_t, :pointer], :size_t
    attach_function :wcrtomb, [:pointer, :wchar_t, :pointer], :size_t

    # --- terminal (<termios.h>) ---
    # termios: struct Termios of structs.rb; IXON, ISIG and TCSANOW in
    # constants.rb
    attach_function :tcgetattr, [:int, :pointer], :int
    attach_function :tcsetattr, [:int, :int, :pointer], :int
  end
end
