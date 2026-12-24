# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "notcurses"

RSpec.describe Notcurses::Error do
  it "is the root of all the exceptions of the wrapper" do
    expect(described_class.superclass).to eq(StandardError)
    [Notcurses::InitError, Notcurses::ClosedError, Notcurses::RenderError, Notcurses::ContextError,
      Notcurses::PlaneError, Notcurses::CellError, Notcurses::VisualError, Notcurses::InputError,
      Notcurses::WidgetError, Notcurses::DirectError].each do |klass|
      expect(klass.superclass).to eq(described_class)
      expect { raise klass, "message" }.to raise_error(described_class, "message")
    end
  end

  it "TerminalTooSmallError is a RenderError: code that already rescues RenderError also sees a terminal that is too small" do
    expect(Notcurses::TerminalTooSmallError.superclass).to eq(Notcurses::RenderError)
  end
end
