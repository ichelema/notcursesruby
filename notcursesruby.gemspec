# frozen_string_literal: true

# The version is read from the file: version.rb uses the FFI constants, and a
# require would load libnotcurses just to build the gem.
version = File.read(File.join(__dir__, "lib/notcurses/version.rb"))[/^\s*VERSION = (['"])([^'"]+)\1/, 2] or
  raise "Notcurses::VERSION not found in lib/notcurses/version.rb"

Gem::Specification.new do |spec|
  spec.name = "notcursesruby"
  spec.version = version
  spec.authors = ["Boscolo Michele"]
  spec.email = ["miboscol@gmail.com"]
  spec.summary = "Build rich terminal applications in Ruby with interactive widgets, real-time graphics, " \
                 "images and video. Complete Notcurses bindings with an event-driven TUI framework."
  spec.description = "1:1 FFI layer for the notcurses 3.0.18 C API, idiomatic Ruby wrappers " \
                     "(Context, Plane, Visual, Direct, C widgets), and Notcurses::UI: event loop, " \
                     "focus, resize handling, and composed widgets. Requires the system notcurses library."
  spec.homepage = "https://github.com/ichelema/notcursesruby"
  spec.license = "Apache-2.0"
  spec.required_ruby_version = ">= 3.1"
  spec.requirements << "notcurses 3.0.18 (libnotcurses.so.3, libnotcurses-core.so.3)"

  spec.metadata = {
    "source_code_uri" => spec.homepage,
    "changelog_uri" => "#{spec.homepage}/blob/master/CHANGELOG.md",
    "documentation_uri" => "https://ichelema.github.io/notcursesruby/",
    "rubygems_mfa_required" => "true"
  }

  # Explicit list instead of git ls-files: the gem can be built outside git too,
  # and spec/ and the internal documentation stay out by construction.
  spec.files = Dir.glob(%w[lib/**/*.rb examples/**/*.rb], base: __dir__).sort +
    %w[README.md LICENSE NOTICE CHANGELOG.md .yardopts]
  spec.require_paths = ["lib"]

  spec.add_dependency "ffi", "~> 1.16"
end
