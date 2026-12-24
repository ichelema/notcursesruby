# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/nckeys.h
# frozen_string_literal: true

module Notcurses
  # Codes of the special keys and of the mouse (+NCKEY_*+ of nckeys.h), without
  # the prefix. The code of a key that produces text is its Unicode codepoint
  # (for example +'a'.ord+).
  #
  # +NCKEY_END+ and +NCKEY_BEGIN+ become {END_KEY} and {BEGIN_KEY}: +END+ and
  # +BEGIN+ are reserved words of Ruby and cannot be constant names.
  module Key
    # @!group Key codes
    # Invalid code: no key.
    INVALID = FFI::NCKEY_INVALID
    # The terminal has changed size (SIGWINCH).
    RESIZE = FFI::NCKEY_RESIZE
    # Up arrow.
    UP = FFI::NCKEY_UP
    # Right arrow.
    RIGHT = FFI::NCKEY_RIGHT
    # Down arrow.
    DOWN = FFI::NCKEY_DOWN
    # Left arrow.
    LEFT = FFI::NCKEY_LEFT
    # Ins.
    INS = FFI::NCKEY_INS
    # Delete.
    DEL = FFI::NCKEY_DEL
    # Backspace.
    BACKSPACE = FFI::NCKEY_BACKSPACE
    # Page Down.
    PGDOWN = FFI::NCKEY_PGDOWN
    # Page Up.
    PGUP = FFI::NCKEY_PGUP
    # Home.
    HOME = FFI::NCKEY_HOME
    # End (+NCKEY_END+).
    END_KEY = FFI::NCKEY_END
    # Function key F00.
    F00 = FFI::NCKEY_F00
    # Function key F01.
    F01 = FFI::NCKEY_F01
    # Function key F02.
    F02 = FFI::NCKEY_F02
    # Function key F03.
    F03 = FFI::NCKEY_F03
    # Function key F04.
    F04 = FFI::NCKEY_F04
    # Function key F05.
    F05 = FFI::NCKEY_F05
    # Function key F06.
    F06 = FFI::NCKEY_F06
    # Function key F07.
    F07 = FFI::NCKEY_F07
    # Function key F08.
    F08 = FFI::NCKEY_F08
    # Function key F09.
    F09 = FFI::NCKEY_F09
    # Function key F10.
    F10 = FFI::NCKEY_F10
    # Function key F11.
    F11 = FFI::NCKEY_F11
    # Function key F12.
    F12 = FFI::NCKEY_F12
    # Function key F13.
    F13 = FFI::NCKEY_F13
    # Function key F14.
    F14 = FFI::NCKEY_F14
    # Function key F15.
    F15 = FFI::NCKEY_F15
    # Function key F16.
    F16 = FFI::NCKEY_F16
    # Function key F17.
    F17 = FFI::NCKEY_F17
    # Function key F18.
    F18 = FFI::NCKEY_F18
    # Function key F19.
    F19 = FFI::NCKEY_F19
    # Function key F20.
    F20 = FFI::NCKEY_F20
    # Function key F21.
    F21 = FFI::NCKEY_F21
    # Function key F22.
    F22 = FFI::NCKEY_F22
    # Function key F23.
    F23 = FFI::NCKEY_F23
    # Function key F24.
    F24 = FFI::NCKEY_F24
    # Function key F25.
    F25 = FFI::NCKEY_F25
    # Function key F26.
    F26 = FFI::NCKEY_F26
    # Function key F27.
    F27 = FFI::NCKEY_F27
    # Function key F28.
    F28 = FFI::NCKEY_F28
    # Function key F29.
    F29 = FFI::NCKEY_F29
    # Function key F30.
    F30 = FFI::NCKEY_F30
    # Function key F31.
    F31 = FFI::NCKEY_F31
    # Function key F32.
    F32 = FFI::NCKEY_F32
    # Function key F33.
    F33 = FFI::NCKEY_F33
    # Function key F34.
    F34 = FFI::NCKEY_F34
    # Function key F35.
    F35 = FFI::NCKEY_F35
    # Function key F36.
    F36 = FFI::NCKEY_F36
    # Function key F37.
    F37 = FFI::NCKEY_F37
    # Function key F38.
    F38 = FFI::NCKEY_F38
    # Function key F39.
    F39 = FFI::NCKEY_F39
    # Function key F40.
    F40 = FFI::NCKEY_F40
    # Function key F41.
    F41 = FFI::NCKEY_F41
    # Function key F42.
    F42 = FFI::NCKEY_F42
    # Function key F43.
    F43 = FFI::NCKEY_F43
    # Function key F44.
    F44 = FFI::NCKEY_F44
    # Function key F45.
    F45 = FFI::NCKEY_F45
    # Function key F46.
    F46 = FFI::NCKEY_F46
    # Function key F47.
    F47 = FFI::NCKEY_F47
    # Function key F48.
    F48 = FFI::NCKEY_F48
    # Function key F49.
    F49 = FFI::NCKEY_F49
    # Function key F50.
    F50 = FFI::NCKEY_F50
    # Function key F51.
    F51 = FFI::NCKEY_F51
    # Function key F52.
    F52 = FFI::NCKEY_F52
    # Function key F53.
    F53 = FFI::NCKEY_F53
    # Function key F54.
    F54 = FFI::NCKEY_F54
    # Function key F55.
    F55 = FFI::NCKEY_F55
    # Function key F56.
    F56 = FFI::NCKEY_F56
    # Function key F57.
    F57 = FFI::NCKEY_F57
    # Function key F58.
    F58 = FFI::NCKEY_F58
    # Function key F59.
    F59 = FFI::NCKEY_F59
    # Function key F60.
    F60 = FFI::NCKEY_F60
    # Enter.
    ENTER = FFI::NCKEY_ENTER
    # Clear screen ("clear-screen or erase").
    CLS = FFI::NCKEY_CLS
    # Keypad: down and left.
    DLEFT = FFI::NCKEY_DLEFT
    # Keypad: down and right.
    DRIGHT = FFI::NCKEY_DRIGHT
    # Keypad: up and left.
    ULEFT = FFI::NCKEY_ULEFT
    # Keypad: up and right.
    URIGHT = FFI::NCKEY_URIGHT
    # Keypad: center.
    CENTER = FFI::NCKEY_CENTER
    # Begin (+NCKEY_BEGIN+).
    BEGIN_KEY = FFI::NCKEY_BEGIN
    # Cancel.
    CANCEL = FFI::NCKEY_CANCEL
    # Close.
    CLOSE = FFI::NCKEY_CLOSE
    # Command.
    COMMAND = FFI::NCKEY_COMMAND
    # Copy.
    COPY = FFI::NCKEY_COPY
    # Exit.
    EXIT = FFI::NCKEY_EXIT
    # Print.
    PRINT = FFI::NCKEY_PRINT
    # Refresh.
    REFRESH = FFI::NCKEY_REFRESH
    # Keypad separator.
    SEPARATOR = FFI::NCKEY_SEPARATOR
    # Caps Lock.
    CAPS_LOCK = FFI::NCKEY_CAPS_LOCK
    # Scroll Lock.
    SCROLL_LOCK = FFI::NCKEY_SCROLL_LOCK
    # Num Lock.
    NUM_LOCK = FFI::NCKEY_NUM_LOCK
    # Print Screen.
    PRINT_SCREEN = FFI::NCKEY_PRINT_SCREEN
    # Pause.
    PAUSE = FFI::NCKEY_PAUSE
    # Menu.
    MENU = FFI::NCKEY_MENU
    # Media: play.
    MEDIA_PLAY = FFI::NCKEY_MEDIA_PLAY
    # Media: pause.
    MEDIA_PAUSE = FFI::NCKEY_MEDIA_PAUSE
    # Media: play or pause.
    MEDIA_PPAUSE = FFI::NCKEY_MEDIA_PPAUSE
    # Media: play in reverse.
    MEDIA_REV = FFI::NCKEY_MEDIA_REV
    # Media: stop.
    MEDIA_STOP = FFI::NCKEY_MEDIA_STOP
    # Media: fast forward.
    MEDIA_FF = FFI::NCKEY_MEDIA_FF
    # Media: rewind.
    MEDIA_REWIND = FFI::NCKEY_MEDIA_REWIND
    # Media: next track.
    MEDIA_NEXT = FFI::NCKEY_MEDIA_NEXT
    # Media: previous track.
    MEDIA_PREV = FFI::NCKEY_MEDIA_PREV
    # Media: record.
    MEDIA_RECORD = FFI::NCKEY_MEDIA_RECORD
    # Media: volume down.
    MEDIA_LVOL = FFI::NCKEY_MEDIA_LVOL
    # Media: volume up.
    MEDIA_RVOL = FFI::NCKEY_MEDIA_RVOL
    # Media: mute.
    MEDIA_MUTE = FFI::NCKEY_MEDIA_MUTE
    # Left Shift.
    LSHIFT = FFI::NCKEY_LSHIFT
    # Left Ctrl.
    LCTRL = FFI::NCKEY_LCTRL
    # Left Alt.
    LALT = FFI::NCKEY_LALT
    # Left Super.
    LSUPER = FFI::NCKEY_LSUPER
    # Left Hyper.
    LHYPER = FFI::NCKEY_LHYPER
    # Left Meta.
    LMETA = FFI::NCKEY_LMETA
    # Right Shift.
    RSHIFT = FFI::NCKEY_RSHIFT
    # Right Ctrl.
    RCTRL = FFI::NCKEY_RCTRL
    # Right Alt.
    RALT = FFI::NCKEY_RALT
    # Right Super.
    RSUPER = FFI::NCKEY_RSUPER
    # Right Hyper.
    RHYPER = FFI::NCKEY_RHYPER
    # Right Meta.
    RMETA = FFI::NCKEY_RMETA
    # ISO Level 3 Shift (AltGr).
    L3SHIFT = FFI::NCKEY_L3SHIFT
    # ISO Level 5 Shift.
    L5SHIFT = FFI::NCKEY_L5SHIFT
    # Mouse: motion with no button pressed.
    MOTION = FFI::NCKEY_MOTION
    # Mouse: button 1.
    BUTTON1 = FFI::NCKEY_BUTTON1
    # Mouse: button 2.
    BUTTON2 = FFI::NCKEY_BUTTON2
    # Mouse: button 3.
    BUTTON3 = FFI::NCKEY_BUTTON3
    # Mouse: button 4 (wheel up).
    BUTTON4 = FFI::NCKEY_BUTTON4
    # Mouse: button 5 (wheel down).
    BUTTON5 = FFI::NCKEY_BUTTON5
    # Mouse: button 6.
    BUTTON6 = FFI::NCKEY_BUTTON6
    # Mouse: button 7.
    BUTTON7 = FFI::NCKEY_BUTTON7
    # Mouse: button 8.
    BUTTON8 = FFI::NCKEY_BUTTON8
    # Mouse: button 9.
    BUTTON9 = FFI::NCKEY_BUTTON9
    # Mouse: button 10.
    BUTTON10 = FFI::NCKEY_BUTTON10
    # Mouse: button 11.
    BUTTON11 = FFI::NCKEY_BUTTON11
    # The process has received SIGCONT. It arrives only with
    # no_winch_sighandler: false, together with the next input: with the
    # default, notcurses has no SIGCONT handler (see
    # {Context#no_winch_sighandler?}).
    SIGNAL = FFI::NCKEY_SIGNAL
    # End of the input: stdin is closed.
    EOF = FFI::NCKEY_EOF
    # Mouse wheel up (same as {BUTTON4}).
    SCROLL_UP = FFI::NCKEY_SCROLL_UP
    # Mouse wheel down (same as {BUTTON5}).
    SCROLL_DOWN = FFI::NCKEY_SCROLL_DOWN
    # Enter (same as {ENTER}).
    RETURN = FFI::NCKEY_RETURN
    # Tab (0x09).
    TAB = FFI::NCKEY_TAB
    # Esc (0x1b).
    ESC = FFI::NCKEY_ESC
    # Space (0x20).
    SPACE = FFI::NCKEY_SPACE
    # @!endgroup

    # Code of a synthesized event (+preterunicode+): +PRETERUNICODEBASE + w+.
    #
    # @param w [Integer] 0..(0xffffffff - PRETERUNICODEBASE); PRETERUNICODEBASE
    #   is past the last Unicode codepoint, so the codes do not collide with the
    #   text
    # @return [Integer]
    # @raise [TypeError, ArgumentError] if w is not an Integer in the range
    def self.preterunicode(w)
      Util.integer!(w, "w", 0..(0xffff_ffff - FFI::PRETERUNICODEBASE))
      FFI.preterunicode(w)
    end

    # @param id [Integer] code of an event
    # @return [Boolean] true if id is an event synthesized by notcurses (+nckey_synthesized_p+)
    # @raise [TypeError, ArgumentError] if id is not an integer in 0..0xffffffff
    def self.synthesized?(id) = FFI.nckey_synthesized_p(Util.uint32!(id, "id"))

    # @param id [Integer] code of an event
    # @return [Boolean] true if id is in the BMP private use area U+E000..U+F8FF (+nckey_pua_p+)
    # @raise [TypeError, ArgumentError] if id is not an integer in 0..0xffffffff
    def self.pua?(id) = FFI.nckey_pua_p(Util.uint32!(id, "id"))

    # @param id [Integer] code of an event
    # @return [Boolean] true if id is in the supplementary private use area A (+nckey_supppuaa_p+)
    # @raise [TypeError, ArgumentError] if id is not an integer in 0..0xffffffff
    def self.supppuaa?(id) = FFI.nckey_supppuaa_p(Util.uint32!(id, "id"))

    # @param id [Integer] code of an event
    # @return [Boolean] true if id is in the supplementary private use area B (+nckey_supppuab_p+)
    # @raise [TypeError, ArgumentError] if id is not an integer in 0..0xffffffff
    def self.supppuab?(id) = FFI.nckey_supppuab_p(Util.uint32!(id, "id"))

    # @param id [Integer] code of an event
    # @return [Boolean] true if id is a mouse event (+nckey_mouse_p+)
    # @raise [TypeError, ArgumentError] if id is not an integer in 0..0xffffffff
    def self.mouse?(id) = FFI.nckey_mouse_p(Util.uint32!(id, "id"))
  end

  # Input event (+ncinput+): a key, a character or a mouse event.
  #
  # Immutable value object: it copies all the fields of the C struct, so it does
  # not depend on C memory. {#to_ffi} rebuilds the struct for the functions that
  # need it (+offer_input+ of the widgets, the +ncinput_*_p+ predicates).
  #
  # @example
  #   input = ctx.get(timeout: 0.5)
  #   exit if input&.id == Notcurses::Key::ESC
  #   puts input.eff_text if input && !input.eff_text.empty?
  class Input
    # Modifiers (+NCKEY_MOD_*+) as symbols.
    MODIFIERS = {
      shift: FFI::NCKEY_MOD_SHIFT,
      alt: FFI::NCKEY_MOD_ALT,
      ctrl: FFI::NCKEY_MOD_CTRL,
      super: FFI::NCKEY_MOD_SUPER,
      hyper: FFI::NCKEY_MOD_HYPER,
      meta: FFI::NCKEY_MOD_META,
      capslock: FFI::NCKEY_MOD_CAPSLOCK,
      numlock: FFI::NCKEY_MOD_NUMLOCK
    }.freeze

    # @return [Integer] Unicode codepoint or {Key} code
    attr_reader :id
    # @return [Integer] row of the mouse event, relative to the rendering area;
    #   it is meaningful only if {#mouse?} (notcurses sets 0 for the keyboard)
    attr_reader :y
    # @return [Integer] column of the mouse event (see {#y})
    attr_reader :x
    # @return [String] {#id} in UTF-8 ("" if it is not a character), frozen.
    #   With the kitty keyboard protocol id is the key without Shift ("1" for
    #   Shift+1): the typed text is {#eff_text}
    attr_reader :utf8
    # @return [Symbol] :unknown, :press, :repeat or :release
    attr_reader :evtype
    # @return [Integer] mask of the modifiers (+NCKEY_MOD_*+). The wrapper adds
    #   NCKEY_MOD_ALT when notcurses 3.0.18 reports Alt (ESC prefix) only in the
    #   deprecated +alt+ field
    attr_reader :modifiers
    # @return [Integer] pixel offset of the row, for the mouse events (-1 if unknown)
    attr_reader :ypx
    # @return [Integer] pixel offset of the column, for the mouse events (-1 if unknown)
    attr_reader :xpx
    # @return [String] effective text (with the modifiers applied), "" if there
    #   is none, frozen
    attr_reader :eff_text

    # @param ncinput [FFI::NcInput] struct filled by notcurses
    # @raise [TypeError] if ncinput is not an FFI::NcInput
    def initialize(ncinput)
      raise TypeError, "ncinput deve essere Notcurses::FFI::NcInput, non #{Util.class_name(ncinput)}" unless FFI::NcInput === ncinput

      @id = ncinput[:id]
      @y = ncinput[:y]
      @x = ncinput[:x]
      @utf8 = ncinput[:utf8].to_s.force_encoding(Encoding::UTF_8).scrub.freeze
      @evtype = Util.enum_symbol(Util::EVTYPES, ncinput[:evtype])
      @modifiers = ncinput[:modifiers]
      @modifiers |= FFI::NCKEY_MOD_ALT if ncinput[:alt]
      @ypx = ncinput[:ypx]
      @xpx = ncinput[:xpx]
      cps = ncinput[:eff_text].to_a.take_while(&:positive?)
      @eff_text = cps.select { |cp| cp <= 0x10ffff && !(0xd800..0xdfff).cover?(cp) }.pack("U*").freeze
      @ctrl_field = ncinput[:ctrl]
      freeze
    end

    # Event built in Ruby, for example to pass to +offer_input+ of a widget. The
    # fields follow those of the real events of notcurses 3.0.18: for the
    # keyboard y, x, ypx and xpx are 0 (not -1 as the header says) and the
    # effective text is the codepoint id (some widgets, like the reader, read
    # only that).
    #
    # @param id [Integer] codepoint or {Key} code
    # @param utf8 [String, nil] text of the key; nil = derived from id if it is
    #   a printable codepoint
    # @param modifiers [Integer, Array<Symbol>] mask or symbols of {MODIFIERS}
    # @param evtype [Symbol] :unknown, :press, :repeat or :release
    # @param y [Integer] row (mouse events, relative to the rendering area)
    # @param x [Integer] column (mouse events)
    # @param eff_text [String, nil] effective text (at most 4 codepoints); nil =
    #   the codepoint id, if it is a character
    # @return [Input]
    # @raise [TypeError, ArgumentError] if an argument is not valid
    def self.synthesize(id, utf8: nil, modifiers: 0, evtype: :press, y: 0, x: 0, eff_text: nil)
      Util.uint32!(id, "id")
      ni = FFI::NcInput.new
      ni[:id] = id
      ni[:y] = Util.int!(y, "y")
      ni[:x] = Util.int!(x, "x")
      text = (NilClass === utf8) ? default_utf8(id) : Util.string!(utf8, "utf8")
      raise ArgumentError, "utf8 = #{text.inspect} supera 4 byte" if text.bytesize > 4

      ni[:utf8].to_ptr.put_bytes(0, text.b)
      ni[:evtype] = Util.enum_value(Util::EVTYPES, evtype, "evtype")
      ni[:modifiers] = modifiers_mask(modifiers)
      # the mouse without pixel coordinates has -1, the keyboard 0
      ni[:ypx] = Key.mouse?(id) ? -1 : 0
      ni[:xpx] = Key.mouse?(id) ? -1 : 0
      effective = (NilClass === eff_text) ? default_eff_text(id) : Util.string!(eff_text, "eff_text").codepoints
      max = FFI::NCINPUT_MAX_EFF_TEXT_CODEPOINTS
      raise ArgumentError, "eff_text supera #{max} codepoint" if effective.size > max

      effective.each_with_index { |cp, i| ni[:eff_text][i] = cp }
      new(ni)
    end

    # @return [FFI::NcInput] new C struct with the fields of this event
    def to_ffi
      ni = FFI::NcInput.new
      ni[:id] = @id
      ni[:y] = @y
      ni[:x] = @x
      ni[:utf8].to_ptr.put_bytes(0, @utf8.b) unless @utf8.empty?
      ni[:evtype] = Util.enum_value(Util::EVTYPES, @evtype, "evtype")
      ni[:modifiers] = @modifiers
      ni[:ypx] = @ypx
      ni[:xpx] = @xpx
      @eff_text.codepoints.first(FFI::NCINPUT_MAX_EFF_TEXT_CODEPOINTS).each_with_index { |cp, i| ni[:eff_text][i] = cp }
      ni
    end

    # @return [Boolean] (+ncinput_shift_p+)
    def shift? = FFI.ncinput_shift_p(to_ffi)

    # @return [Boolean] (+ncinput_ctrl_p+)
    def ctrl? = FFI.ncinput_ctrl_p(to_ffi)

    # Deprecated +ctrl+ field of the struct: notcurses 3.0.18 writes it only for
    # the sequences with Ctrl (kitty, xterm, terminfo), never for a control byte
    # like 0x03, which becomes 'C' with Ctrl only in {#modifiers}.
    # @return [Boolean]
    # @api private
    def ctrl_field? = @ctrl_field

    # @return [Boolean] (+ncinput_alt_p+)
    def alt? = FFI.ncinput_alt_p(to_ffi)

    # @return [Boolean] (+ncinput_meta_p+)
    def meta? = FFI.ncinput_meta_p(to_ffi)

    # @return [Boolean] (+ncinput_super_p+)
    def super? = FFI.ncinput_super_p(to_ffi)

    # @return [Boolean] (+ncinput_hyper_p+)
    def hyper? = FFI.ncinput_hyper_p(to_ffi)

    # @return [Boolean] (+ncinput_capslock_p+)
    def capslock? = FFI.ncinput_capslock_p(to_ffi)

    # @return [Boolean] (+ncinput_numlock_p+)
    def numlock? = FFI.ncinput_numlock_p(to_ffi)

    # @return [Boolean] true if no modifier is active (+ncinput_nomod_p+)
    def nomod? = FFI.ncinput_nomod_p(to_ffi)

    # @return [Array<Symbol>] active modifiers, as keys of {MODIFIERS}
    def modifier_list = MODIFIERS.select { |_sym, bit| (@modifiers & bit) != 0 }.keys

    # @return [Boolean] true if it is a mouse event (+nckey_mouse_p+)
    def mouse? = Key.mouse?(@id)

    # @return [Boolean] true if id is a code synthesized by notcurses (+nckey_synthesized_p+)
    def synthesized? = Key.synthesized?(@id)

    # @return [Boolean] true for :press (and :unknown, which notcurses treats as a press)
    def press? = %i[press unknown].include?(@evtype)

    # @return [Boolean]
    def repeat? = @evtype == :repeat

    # @return [Boolean]
    def release? = @evtype == :release

    # Equality of notcurses (+ncinput_equal_p+): same id, position and modifiers
    # (CapsLock and NumLock excluded); :unknown and :press are equivalent.
    # @param other [Object] object to compare
    # @return [Boolean]
    def ==(other) = Input === other && FFI.ncinput_equal_p(to_ffi, other.to_ffi)
    alias_method :eql?, :==

    # @return [Integer] consistent with {#==}
    def hash
      lock = FFI::NCKEY_MOD_CAPSLOCK | FFI::NCKEY_MOD_NUMLOCK
      [Input, @id, @y, @x, @modifiers & ~lock, @ypx, @xpx].hash
    end

    # @return [String]
    def inspect
      format("#<Notcurses::Input id=0x%<id>x utf8=%<u>p %<ev>s mods=%<m>p y=%<y>d x=%<x>d>",
        id: @id, u: @utf8, ev: @evtype, m: modifier_list, y: @y, x: @x)
    end

    # @api private
    def self.modifiers_mask(modifiers)
      case modifiers
      when Integer then Util.uint32!(modifiers, "modifiers")
      # copy made by the core: the reduce of an Array subclass is user code (ICH-789)
      when Array then Util.array!(modifiers, "modifiers").reduce(0) { |mask, m| mask | Util.enum_value(MODIFIERS, m, "modifiers") }
      else raise TypeError, "modifiers deve essere Integer o Array di Symbol, non #{Util.class_name(modifiers)}"
      end
    end

    # @api private
    def self.default_utf8(id)
      return "" if id < 0x20 || id == 0x7f || id > 0x10ffff || (0xd800..0xdfff).cover?(id)
      return "" if Key.synthesized?(id)

      [id].pack("U")
    end

    # Effective text of a real event without kitty text: the codepoint id.
    # @param id [Integer] codepoint of the event
    # @return [Array<Integer>] [id], or [] if id is not a character
    def self.default_eff_text(id)
      (id > 0x10ffff || (0xd800..0xdfff).cover?(id) || Key.synthesized?(id)) ? [] : [id]
    end
    private_class_method :modifiers_mask, :default_utf8, :default_eff_text
  end
end
