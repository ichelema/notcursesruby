# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Version of the gem (of the Ruby binding, not of the C library).
  VERSION = "0.2.3"

  # Version of the C headers from which the FFI layer was generated.
  HEADER_VERSION = [FFI::NOTCURSES_VERSION_MAJOR, FFI::NOTCURSES_VERSION_MINOR,
    FFI::NOTCURSES_VERSION_PATCH].join(".").freeze

  # Version of the notcurses library loaded at runtime (+notcurses_version+).
  #
  # @return [String] for example "3.0.18", in UTF-8
  def self.lib_version
    FFI.notcurses_version.force_encoding(Encoding::UTF_8)
  end

  # Numeric components of the version loaded at runtime
  # (+notcurses_version_components+).
  #
  # @return [Array(Integer, Integer, Integer, Integer)] major, minor, patch, tweak
  def self.lib_version_components
    ptrs = Array.new(4) { ::FFI::MemoryPointer.new(:int) }
    FFI.notcurses_version_components(*ptrs)
    ptrs.map(&:read_int)
  end

  # Comparable version number (+NOTCURSES_VERSION_COMPARABLE+).
  #
  # @param major [Integer] 0..255
  # @param minor [Integer] 0..255
  # @param patch [Integer] 0..255
  # @return [Integer] +(major << 16) + (minor << 8) + patch+
  # @raise [TypeError] if an argument is not an Integer
  # @raise [ArgumentError] if an argument is outside 0..255
  def self.version_comparable(major, minor, patch)
    Util.uint8!(major, "major")
    Util.uint8!(minor, "minor")
    Util.uint8!(patch, "patch")
    FFI.NOTCURSES_VERSION_COMPARABLE(major, minor, patch)
  end
end
