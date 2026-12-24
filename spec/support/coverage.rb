# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# Coverage with SimpleCov, loaded only on request and before any spec:
#
#   TERM=xterm-256color bundle exec rspec --require ./spec/support/coverage.rb < /dev/null
#
# HTML report in coverage/. The code run in the child processes of the specs
# (spawn, Open3 with ruby -e) is not counted.
#
# In a process of bin/pspec (PSPEC_WORKER) the result goes to
# coverage/pspec/<n>, without a report and without thresholds: bin/pspec checks
# them on the merged result of all the processes.
require_relative "coverage_profile"

worker = ENV["PSPEC_WORKER"]
SimpleCov.start "notcurses" do
  if worker
    command_name "pspec #{worker}"
    coverage_dir "coverage/pspec/#{worker}"
    formatter SimpleCov::Formatter::SimpleFormatter
    minimum_coverage 0
    minimum_coverage_by_file 0
  end
end
