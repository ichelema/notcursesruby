# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# La versione si legge dal file: version.rb usa le costanti FFI, e un require
# caricherebbe libnotcurses anche solo per costruire la gem.
version = File.read(File.join(__dir__, "lib/notcurses/version.rb"))[/^\s*VERSION = (['"])([^'"]+)\1/, 2] or
  raise "Notcurses::VERSION non trovato in lib/notcurses/version.rb"

Gem::Specification.new do |spec|
  spec.name = "notcursesruby"
  spec.version = version
  spec.authors = ["Boscolo Michele"]
  spec.email = ["miboscol@gmail.com"]
  spec.summary = "Complete Ruby binding for notcurses 3.0.18 with an event-driven UI framework"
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

  signing_key = ENV["GEM_SIGNING_KEY"]
  if signing_key
    spec.signing_key = signing_key
    spec.cert_chain = [File.expand_path("certs/gems.pem", __dir__)]
  end

  # Elenco esplicito invece di git ls-files: la gem si costruisce anche fuori da
  # git, e restano fuori per costruzione submodule, spec/ e documentazione interna.
  spec.files = Dir.glob(%w[lib/**/*.rb examples/**/*.rb], base: __dir__).sort +
    %w[README.md LICENSE NOTICE CHANGELOG.md .yardopts]
  spec.require_paths = ["lib"]

  spec.add_dependency "ffi", "~> 1.16"
end
