# Generated from notcurses 3.0.17
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# Il profilo SimpleCov "notcurses": filtri, gruppi, formati e soglie della
# coverage. Lo usano spec/support/coverage.rb (una suite) e bin/pspec, che
# unisce con SimpleCov.collate i risultati dei suoi processi.
require "simplecov"
require "simplecov-cobertura"

SimpleCov.profiles.define "notcurses" do
  root File.expand_path("../..", __dir__)
  enable_coverage :branch
  add_filter %r{\A/(spec|notcurses|libnotcurses-sys)/}
  # Layer FFI (Fase 1): le sue righe si eseguono al caricamento e gonfierebbero il totale.
  add_filter %r{\A/lib/notcurses/ffi(/|\.rb\z)}
  add_group("Wrapper (Fase 2)") { |src| !src.project_filename.start_with?("/lib/notcurses/ui") }
  add_group "UI (Fase 3)", "/lib/notcurses/ui"
  formatter SimpleCov::Formatter::MultiFormatter.new([SimpleCov::Formatter::HTMLFormatter,
    SimpleCov::Formatter::CoberturaFormatter])
  minimum_coverage 98
  minimum_coverage_by_file 90
end
