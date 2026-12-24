# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  module FFI
    # The platform types used by the API come from the types.conf of the ffi
    # gem: :size_t and :time_t always, :wchar_t and :uintmax_t when they are
    # there (they are missing for example on FreeBSD, OpenBSD, NetBSD and Linux
    # i386/ppc64/riscv64/s390x). Where they are missing, the code below makes
    # them :int32 (wchar_t has 32 bits on every system with termios) and
    # :uint64. These typedefs are valid only inside Notcurses::FFI:
    # ::FFI::MemoryPointer.new uses :int32, not :wchar_t.
    {wchar_t: :int32, uintmax_t: :uint64}.each do |name, type|
      ::FFI.find_type(name)
    rescue TypeError
      typedef type, name
    end

    # The struct typedefs (nccell, ncplane_options, ...) are ::FFI::Struct
    # classes in structs.rb. The opaque structs (struct notcurses, struct
    # ncplane, ... and the typedefs ncdirectv/ncdirectf of direct.h) are used
    # only through a pointer: :pointer.

    # --- Enums (typedef enum { ... } X_e;) ---
    # 4-byte enums: gcc uses unsigned int if no value is negative, int for
    # ncloglevel_e; :int has the same size and the same ABI class.
    typedef :int, :ncblitter_e
    typedef :int, :ncalign_e
    typedef :int, :ncscale_e
    typedef :int, :ncloglevel_e
    typedef :int, :ncintype_e
    typedef :int, :ncpixelimpl_e

    # --- Callbacks (typedefs of function pointers) ---
    # In the signatures of functions.rb the callbacks stay :pointer (rule of the
    # project); these aliases document the C typedefs for Phase 2.

    # typedef int (*fadecb)(struct notcurses* nc, struct ncplane* n,
    #                       const struct timespec*, void* curry);
    typedef :pointer, :fadecb
    # typedef int (*ncstreamcb)(struct ncvisual*, struct ncvisual_options*,
    #                           const struct timespec*, void*);
    typedef :pointer, :ncstreamcb
    # typedef int (*tabletcb)(struct nctablet* t, bool drawfromtop);
    typedef :pointer, :tabletcb
    # typedef void (*tabcb)(struct nctab* t, struct ncplane* ncp, void* curry);
    typedef :pointer, :tabcb
    # typedef int(*ncfdplane_callback)(struct ncfdplane* n, const void* buf,
    #                                  size_t s, void* curry);
    typedef :pointer, :ncfdplane_callback
    # typedef int(*ncfdplane_done_cb)(struct ncfdplane* n, int fderrno, void* curry);
    typedef :pointer, :ncfdplane_done_cb

    # --- Semantic aliases (NOT present in the 3.0.18 C header) ---
    # The header uses uint32_t/uint64_t directly; libnotcurses-sys calls them
    # NcChannel/NcChannels. The FFI signatures use the real C types.
    typedef :uint32, :ncchannel
    typedef :uint64, :ncchannels

    # --- libc (<termios.h>) ---
    # unsigned long on macOS, unsigned int on Linux and BSD
    typedef(::FFI::Platform::IS_MAC ? :ulong : :uint, :tcflag_t)
  end
end
