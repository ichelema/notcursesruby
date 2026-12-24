# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# The "notcurses" SimpleCov profile: filters, groups, formats and coverage
# thresholds. It is used by spec/support/coverage.rb (one suite) and by
# bin/pspec, which merges the results of its processes with SimpleCov.collate.
require "simplecov"

SimpleCov.profiles.define "notcurses" do
  root File.expand_path("../..", __dir__)
  enable_coverage :branch
  add_filter %r{\A/(spec|notcurses)/}
  # FFI layer (Phase 1): its lines run at load time and would inflate the total.
  add_filter %r{\A/lib/notcurses/ffi(/|\.rb\z)}
  add_group("Wrapper (Phase 2)") { |src| !src.project_filename.start_with?("/lib/notcurses/ui") }
  add_group "UI (Phase 3)", "/lib/notcurses/ui"
  formatter SimpleCov::Formatter::HTMLFormatter
  minimum_coverage 98
  minimum_coverage_by_file 90
end
