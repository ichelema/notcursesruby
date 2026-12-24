# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "notcurses"

# Audit of Notcurses::Guard (ICH-464): a to_ptr called by lib/notcurses with no
# protected operation in progress (Guard.busy zero) makes the example fail. The
# exceptions are ALLOWED_FILES and ALLOWED, which do not pass the pointer to the
# C code outside a guard. With GUARD_AUDIT=record the audit does not make
# anything fail and at the end prints the points found.
module GuardAudit
  LIB = "#{File.expand_path("../../lib/notcurses", __dir__)}/".freeze

  # Files of lib/notcurses without FFI calls: they use to_ptr only to check
  # whether an object is closed and go through the public methods, which are
  # already protected.
  ALLOWED_FILES = %w[ui/ fd_plane.rb subprocess.rb].freeze

  # "file:method" relative to lib/notcurses, with the reason.
  ALLOWED = {
    "direct.rb:get" => "check at the entry; the C read is protected, the wait is not",
    "context.rb:wait_input" => "to_ptr in the rescue: close check after an error of the descriptor",
    "direct.rb:wait_input" => "to_ptr in the rescue: close check after an error of the descriptor",
    "visual.rb:decode" => "C variant: it occupies only the visual (visual_guard)",
    "visual.rb:decode_loop" => "C variant: it occupies only the visual (visual_guard)"
  }.freeze

  @found = Hash.new(0)

  class << self
    attr_reader :found

    # @param locations [Array<Thread::Backtrace::Location>] callers of to_ptr
    def check(locations)
      loc = locations.find { |l| !l.label.to_s.end_with?("to_ptr") }
      return unless loc&.path&.start_with?(LIB)

      file = loc.path.delete_prefix(LIB)
      return if ALLOWED_FILES.any? { |f| file.start_with?(f) }

      key = "#{file}:#{loc.base_label.to_s.sub(/\A.*[#.]/, "")}"
      @found["#{key} (line #{loc.lineno})"] += 1 unless ALLOWED.key?(key) # rubocop:disable ThreadSafety/ClassInstanceVariable
    end

    def record? = ENV["GUARD_AUDIT"] == "record"
  end

  # Intercepts Resource#to_ptr (also the super of FdPlane#to_ptr).
  module ToPtr
    def to_ptr
      GuardAudit.check(caller_locations(1, 4)) if Notcurses::Guard.busy.zero?
      super
    end
  end
  Notcurses::Resource.prepend(ToPtr)
end

RSpec.configure do |config|
  config.after do
    raise "Notcurses::Guard.busy is negative: #{Notcurses::Guard.busy}" if Notcurses::Guard.busy.negative?
    next if GuardAudit.record? || GuardAudit.found.empty?

    found = GuardAudit.found.keys
    GuardAudit.found.clear
    raise "to_ptr outside Notcurses::Guard.run: #{found.join(", ")}"
  end
  config.after(:suite) do
    next unless GuardAudit.record?

    GuardAudit.found.sort_by { |_, n| -n }.each { |k, n| warn format("guard-audit %6d %s", n, k) }
  end
end
