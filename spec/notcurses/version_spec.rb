# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "notcurses"

RSpec.describe "Notcurses version" do
  it "VERSION is the version of the gem" do
    expect(Notcurses::VERSION).to match(/\A\d+\.\d+\.\d+\z/)
  end

  it "lib_version is the loaded version, in UTF-8" do
    v = Notcurses.lib_version
    expect(v).to match(/\A\d+\.\d+\.\d+/)
    expect(v.encoding).to eq(Encoding::UTF_8)
  end

  it "lib_version starts with HEADER_VERSION: the headers of the FFI layer are those of the loaded library" do
    expect(Notcurses.lib_version).to start_with(Notcurses::HEADER_VERSION)
  end

  it "lib_version_components matches lib_version" do
    major, minor, patch, _tweak = Notcurses.lib_version_components
    expect(Notcurses.lib_version).to start_with("#{major}.#{minor}.#{patch}")
  end

  it "HEADER_VERSION is the version of the FFI layer" do
    expect(Notcurses::HEADER_VERSION).to eq("3.0.18")
  end

  it "version_comparable validates and computes the ordered number" do
    expect(Notcurses.version_comparable(3, 0, 18)).to eq(Notcurses::FFI::NOTCURSES_VERNUM_ORDERED)
    expect { Notcurses.version_comparable(256, 0, 0) }.to raise_error(ArgumentError)
    expect { Notcurses.version_comparable("3", 0, 0) }.to raise_error(TypeError)
  end
end
