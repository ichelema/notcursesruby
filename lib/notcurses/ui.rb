# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Framework for interactive applications, written in Ruby on top of the
  # wrapper: the event loop ({EventLoop}), the focus and the delivery of the
  # input ({App}), the resize and the composite widgets ({Container}, {Label},
  # {Button}, {TextInput}, {ListView}, {LogView}, {Dialog}).
  #
  # Threads: only the thread that runs {EventLoop#run} calls notcurses, except
  # for the input thread of the context, which reads the keys during run; the
  # other threads go through the loop with {EventLoop#post}.
  module UI
  end
end

require_relative "ui/task"
require_relative "ui/job"
require_relative "ui/scheduler"
require_relative "ui/event_loop"
require_relative "ui/component"
require_relative "ui/container"
require_relative "ui/app"
require_relative "ui/label"
require_relative "ui/button"
require_relative "ui/text_input"
require_relative "ui/list_view"
require_relative "ui/log_view"
require_relative "ui/dialog"
