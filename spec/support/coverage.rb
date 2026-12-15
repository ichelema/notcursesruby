# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# Coverage con SimpleCov, caricata solo su richiesta e prima di ogni spec:
#
#   TERM=xterm-256color bundle exec rspec --require ./spec/support/coverage.rb < /dev/null
#
# Report HTML e Cobertura (per Codecov) in coverage/. Il codice eseguito nei
# processi figli delle spec (spawn, Open3 con ruby -e) non viene contato.
#
# In un processo di bin/pspec (PSPEC_WORKER) il risultato va in
# coverage/pspec/<n>, senza report e senza soglie: le controlla bin/pspec sul
# risultato unito di tutti i processi.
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
