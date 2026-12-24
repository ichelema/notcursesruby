# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "ffi"

module Notcurses
  # Raw FFI layer: a 1:1 mapping of the notcurses C API (Phase 1).
  module FFI
    extend ::FFI::Library

    # libnotcurses exports only notcurses_init/ncdirect_init: the rest of the
    # API is in libnotcurses-core. libc is needed for fopen/fclose and for the
    # reimplementations of the static inline functions; free comes from
    # libnotcurses-core (ncpalette_free, functions.rb).
    ffi_lib ["notcurses", "libnotcurses.so", "libnotcurses.dylib",
      "libnotcurses.so.3", "libnotcurses.3.dylib"],
      ["notcurses-core", "libnotcurses-core.so", "libnotcurses-core.dylib",
        "libnotcurses-core.so.3", "libnotcurses-core.3.dylib"],
      ::FFI::Library::LIBC
  end
end

require_relative "ffi/typedefs"
require_relative "ffi/enums"
require_relative "ffi/constants"
require_relative "ffi/structs"
require_relative "ffi/functions"
require_relative "ffi/inline_reimpl"
