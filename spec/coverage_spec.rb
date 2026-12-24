# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# Coverage of Phase 1: each FFI function (397 attach_function and 248 inline
# reimplementations) is called by the idiomatic wrapper or is excluded here,
# with the reason.
RSpec.describe "Coverage of the FFI functions" do
  root = File.expand_path("..", __dir__)
  ffi_dir = File.join(root, "lib/notcurses/ffi")
  attached = File.read(File.join(ffi_dir, "functions.rb")).scan(/^\s*attach_function :(\w+)/).flatten
  inline = File.read(File.join(ffi_dir, "inline_reimpl.rb")).scan(/^\s*def self\.(\w+)/).flatten
  sources = Dir[File.join(root, "lib/notcurses/**/*.rb")].reject { |f| f.start_with?(ffi_dir) }
  used = sources.flat_map { |f| File.read(f).scan(/\bFFI\.(\w+)/).flatten }.uniq

  reasons = {
    const: "const variant, identical to the one without const",
    libc: "libc function that supports the inline reimplementations of Phase 1",
    text: "grouped in Plane#putstr/#putegc/#putc/#printf (wchar_t, varargs and va_list are not needed from Ruby)",
    wchar: "wchar_t conversion: in Ruby use String#encode",
    box: "grouped in Plane#box/#perimeter (set: :rounded, :double, :ascii, ...)",
    cell_value: "Cell is a Ruby value: EGC, styles and width in Ruby, colors with Channels (ncchannels_*); no C nccell is kept",
    cell_macro: "macro with bugs on non-ASCII characters (invalid EGC or fake wide cell): Cell.new goes through nccell_load",
    cell_alloc: "allocates with strdup: Cell reads the EGC with nccell_extended_gcluster",
    cell_dup: "clears the cell if source and destination are the same and does not copy between planes: a Cell is copied as a value",
    cell_load: "Cell.new accepts a String or a codepoint and is loaded with nccell_prime",
    load_box: "Plane#box loads the 6 cells one by one, and checks that notcurses reads each glyph as a single EGC",
    render_buffer: "3.0.18 bug: render_to_file does a double free, the buffer of render_to_buffer is internal memory",
    ruby_resize: "resize_marginalized of 3.0.18 uses the current position as the top and left margin (ICH-758); " \
                 "resize_placewithin of 3.0.18 compares absolute coordinates: reimplemented in Ruby, " \
                 "Plane#resize_marginalized/#resize_placewithin",
    context: "Plane#context returns the Ruby Context",
    at_cursor: "Plane#at without coordinates reads the cell of the cursor",
    set_base_cell: "Plane#set_base(egc:, styles:, channels:) uses ncplane_set_base",
    contents: "3.0.18 bug (each call leaves copies in the egcpool): Plane#contents is written in Ruby",
    userptr: "notcurses uses userptr for the widgets (the menu): in Ruby an object is associated with the Plane through the Ruby structures",
    mergedown: "3.0.18 bug (ignores the region): Plane#merge_down uses ncplane_mergedown_simple",
    puttext: "3.0.18 bug (infinite loop, -1 after a complete write, alignment): Plane#puttext is written in Ruby",
    fade: "renders the standard pile, sleeps while it holds the GVL, does not reach the end with a slow callback: Plane#fadeout/#fadein use FadeContext",
    pulse: "3.0.18 bug (stays black after the first cycle, does not return without a callback): Plane#pulse is written in Ruby",
    aligned: "Plane#putstr(align:) computes the column with ncplane_halign and writes with ncplane_putstr_yx",
    get_blocking: "waits while it holds the GVL and without a timeout: Context#get/Direct#get wait in Ruby on inputready_fd",
    get: "Context#get uses notcurses_get_nblock after the wait in Ruby",
    direct_printf: 'writes to stdout and adds "\n", varargs: Direct#print_aligned',
    direct_stream: "ignores the return value of the callback, SIGSEGV with vopts NULL, GVL for the whole video: Direct#stream is written in Ruby",
    direct_get: "called through the inline ncdirect_get_nblock",
    simple_streamer: "crashes with vopts->n NULL; Visual#stream without a block does its work in Ruby (render and wait) to " \
                     "check at each frame whether the visual or the context has been closed",
    blit_rgb_packed: "3.0.18 bug (stride of 1 byte instead of 3): Visual.blit_rgb_packed uses ncvisual_from_rgb_packed and ncvisual_blit",
    blit_rgba: "creates a second ncvisual with the same pixels (blit.c:1463): Visual.blit_rgba draws with ncvisual_blit the " \
               "ncvisual that it creates for the check of the wide glyphs (ICH-562)",
    from_palidx: "3.0.18 bug (ignores the palette colors, visual.c:969): Visual.from_palidx builds the RGBA pixels in Ruby",
    visualplane_create: "creates the plane and does the blit at once: Visual#create_plane runs its steps (ncplane_create or " \
                        "ncpile_create, then ncvisual_blit) to check the :pixel geometry between the two (ICH-764)",
    rotate: "3.0.18 bug (loses the first row and the first column, visual.c:746): Visual#rotate is written in Ruby",
    byte_order: "byte order macro: in Ruby the pixels are read and written with pack/unpack",
    printf_format: "width macros for the printf formats: Notcurses.metric and the *_prefix methods return a String (aligned with String#rjust)",
    delitem: "3.0.18 bug (selector.c:436-441: selection out of range, startdisp never updated, segfault in the redraw, double free in the destroy): Selector does not delete items",
    fdplane: "3.0.18 bug (a destroy during or inside the callback hangs the interpreter, fd.c:136-148; busy loop with follow at end of file, fd.c:50-70; the return value of the callback does not stop the thread): FdPlane is written in Ruby",
    subproc: "3.0.18 bug (the destroy deadlocks with the child alive, fd.c:432-436; 3 fds left open, fd.c:231-234 and 438; stdin inherited, fd.c:196; failed exec not reported, fd.c:207; SIGKILL to a recycled PID, fd.c:411): Subprocess is written in Ruby",
    reel: "3.0.18 bug (corrupted heap in trim_reel_overhang, reel.c:494-544; infinite_scroll and circular validated and then ignored, reel.c:774-781): Reel and Tablet are written in Ruby",
    tree_goto: "stub in 3.0.18 (tree.c:609-616): Tree#goto is written in Ruby with nctree_next/nctree_prev",
    tab_cb: "returns the C pointer of the trampoline: Tab#callback returns the Ruby Proc",
    menu_mouse: "looks for the items in columns different from the drawn ones (menu.c:471-475, 657-664): " \
                "Menu#mouse_selected is written in Ruby (ICH-219)",
    tab_userptr: "the curry passed to the C code is always NULL: the user data is in the Tab and in the closure of the block",
    tabbed_channels: "called through the inlines nctabbed_hdrchan, nctabbed_selchan and nctabbed_sepchan"
  }.freeze

  excluded = {
    "notcurses_stdplane_const" => :const, "ncplane_notcurses_const" => :const, "ncplane_parent_const" => :const,
    "notcurses_stddim_yx_const" => :const,
    "strdup" => :libc, "snprintf" => :libc, "wcswidth" => :libc, "wcslen" => :libc, "wcsrtombs" => :libc,
    "wcrtomb" => :libc,
    "ncpile_render_to_buffer" => :render_buffer, "ncpile_render_to_file" => :render_buffer,
    "ncplane_resize_marginalized" => :ruby_resize, "ncplane_resize_placewithin" => :ruby_resize,
    "ncplane_notcurses" => :context, "ncplane_at_cursor" => :at_cursor, "ncplane_at_cursor_cell" => :at_cursor,
    "ncplane_set_base_cell" => :set_base_cell, "ncplane_contents" => :contents, "ncreader_contents" => :contents,
    "ncplane_set_userptr" => :userptr, "ncplane_userptr" => :userptr, "ncplane_mergedown" => :mergedown,
    "ncplane_puttext" => :puttext, "ncplane_fadeout" => :fade, "ncplane_fadein" => :fade, "ncplane_pulse" => :pulse,
    "ncplane_putstr_aligned" => :aligned, "ncplane_putnstr_aligned" => :aligned,
    "ncplane_putc" => :text, "ncplane_putchar_yx" => :text, "ncplane_putchar" => :text, "ncplane_putegc" => :text,
    "ncplane_putchar_stained" => :text, "ncplane_putnstr_yx" => :text, "ncplane_putnstr" => :text,
    "ncplane_putwegc" => :text, "ncplane_putwegc_yx" => :text, "ncplane_putwegc_stained" => :text,
    "ncplane_putwstr_yx" => :text, "ncplane_putwstr_aligned" => :text, "ncplane_putwstr" => :text,
    "ncplane_putwstr_stained" => :text, "ncplane_pututf32_yx" => :text, "ncplane_putwc_yx" => :text,
    "ncplane_putwc" => :text, "ncplane_putwc_utf32" => :text, "ncplane_putwc_stained" => :text,
    "ncplane_vprintf" => :text, "ncplane_vprintf_yx" => :text, "ncplane_vprintf_aligned" => :text,
    "ncplane_vprintf_stained" => :text, "ncplane_printf" => :text, "ncplane_printf_yx" => :text,
    "ncplane_printf_aligned" => :text, "ncplane_printf_stained" => :text,
    "ncwcsrtombs" => :wchar,
    "ncplane_box_sized" => :box, "ncplane_perimeter" => :box, "ncplane_rounded_box" => :box,
    "ncplane_perimeter_rounded" => :box, "ncplane_rounded_box_sized" => :box, "ncplane_double_box" => :box,
    "ncplane_ascii_box" => :box, "ncplane_perimeter_double" => :box, "ncplane_double_box_sized" => :box,
    "nccells_load_box" => :load_box,
    "NCCELL_INITIALIZER" => :cell_macro, "NCCELL_CHAR_INITIALIZER" => :cell_macro,
    "NCCELL_TRIVIAL_INITIALIZER" => :cell_macro,
    "nccell_duplicate" => :cell_dup, "nccell_strdup" => :cell_alloc, "nccell_extract" => :cell_alloc,
    "nccell_load_char" => :cell_load, "nccell_load_egc32" => :cell_load, "nccell_load_ucs32" => :cell_load,
    "notcurses_get" => :get, "notcurses_get_blocking" => :get_blocking, "ncdirect_get_blocking" => :get_blocking,
    "ncdirect_printf_aligned" => :direct_printf, "ncdirect_stream" => :direct_stream, "ncdirect_get" => :direct_get,
    "ncvisual_simple_streamer" => :simple_streamer, "ncblit_rgb_packed" => :blit_rgb_packed, "ncblit_rgba" => :blit_rgba,
    "ncvisual_from_palidx" => :from_palidx, "ncvisual_rotate" => :rotate, "ncvisualplane_create" => :visualplane_create,
    "htole" => :byte_order,
    "NCMETRICFWIDTH" => :printf_format, "NCPREFIXFMT" => :printf_format, "NCIPREFIXFMT" => :printf_format,
    "NCBPREFIXFMT" => :printf_format,
    "ncselector_delitem" => :delitem,
    "ncfdplane_create" => :fdplane, "ncfdplane_plane" => :fdplane, "ncfdplane_destroy" => :fdplane,
    "ncsubproc_createv" => :subproc, "ncsubproc_createvp" => :subproc, "ncsubproc_createvpe" => :subproc,
    "ncsubproc_plane" => :subproc, "ncsubproc_destroy" => :subproc,
    "nctree_goto" => :tree_goto, "nctab_cb" => :tab_cb, "nctab_userptr" => :tab_userptr,
    "nctab_set_userptr" => :tab_userptr, "nctabbed_channels" => :tabbed_channels,
    "ncmenu_mouse_selected" => :menu_mouse
  }
  %w[ncreel_create ncreel_plane ncreel_add ncreel_tabletcount ncreel_del ncreel_redraw ncreel_offer_input
    ncreel_focused ncreel_next ncreel_prev ncreel_destroy nctablet_plane nctablet_userptr].each do |name|
    excluded[name] = :reel
  end
  %w[nccell_set_styles nccell_styles nccell_on_styles nccell_off_styles nccell_double_wide_p
    nccell_cols nccellcmp nccell_set_fg_default nccell_set_bg_default nccell_set_fg_alpha
    nccell_set_bg_alpha nccell_set_bchannel nccell_set_fchannel nccell_set_channels nccell_channels nccell_bchannel
    nccell_fchannel nccell_fg_rgb nccell_bg_rgb nccell_fg_alpha nccell_bg_alpha nccell_fg_rgb8 nccell_bg_rgb8
    nccell_set_fg_rgb8 nccell_set_fg_rgb8_clipped nccell_set_fg_rgb nccell_set_fg_palindex nccell_fg_palindex
    nccell_set_bg_rgb8 nccell_set_bg_rgb8_clipped nccell_set_bg_rgb nccell_set_bg_palindex nccell_bg_palindex
    nccell_fg_default_p nccell_fg_palindex_p nccell_bg_default_p nccell_bg_palindex_p].each do |name|
    excluded[name] = :cell_value
  end
  excluded.freeze

  it "each FFI function is called by the wrapper or excluded with a reason" do
    missing = (attached + inline) - used - excluded.keys
    expect(missing).to be_empty, "functions neither used nor excluded: #{missing.join(", ")}"
  end

  it "the exclusions cover only functions that exist and are not used, each with a reason" do
    expect(excluded.keys - (attached + inline)).to be_empty
    expect(excluded.keys & used).to be_empty
    expect(excluded.values - reasons.keys).to be_empty
  end

  it "counts 645 functions, without duplicate names" do
    expect(attached.size).to eq(397)
    expect(inline.size).to eq(248)
    expect((attached + inline).uniq.size).to eq(645)
  end
end
