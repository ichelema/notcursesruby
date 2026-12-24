# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "fileutils"
require "notcurses"
require "tmpdir"

# Content and metadata of the gem: only the files that are needed, a single
# runtime dependency (rule 10), a version aligned with Notcurses::VERSION and
# with the changelog.
RSpec.describe "notcursesruby.gemspec" do
  root = File.expand_path("..", __dir__)
  spec = Gem::Specification.load(File.join(root, "notcursesruby.gemspec"))

  it "contiene ogni file di lib/ e nessun file interno" do
    lib = Dir.glob("lib/**/*.rb", base: root)
    expect(spec.files).to include(*lib)
    expect(spec.files).to include("README.md", "LICENSE", "NOTICE", "CHANGELOG.md", ".yardopts", "examples/demo/app.rb")
    internal = spec.files.grep(%r{\A(spec|memory|notcurses|\.github)/|\A(RICONSEGNA|handoff|CLAUDE)})
    expect(internal).to be_empty
    expect(spec.files).not_to include("bin/pspec")
    expect(spec.files.reject { |f| File.file?(File.join(root, f)) }).to be_empty
  end

  it "dipende solo da ffi, con lo stesso vincolo del Gemfile" do
    expect(spec.runtime_dependencies.map { |d| [d.name, d.requirement.to_s] }).to eq([["ffi", "~> 1.16"]])
    expect(File.read(File.join(root, "Gemfile"))).to match(/^gem (['"])ffi\1, (['"])~> 1\.16\2$/)
    expect(spec.required_ruby_version.to_s).to eq(">= 3.1")
  end

  it "ha la versione di Notcurses::VERSION e della prima voce del changelog" do
    expect(spec.version.to_s).to eq(Notcurses::VERSION)
    changelog = File.read(File.join(root, "CHANGELOG.md"))
    expect(changelog[/^## \[(\d+\.\d+\.\d+)\]/, 1]).to eq(Notcurses::VERSION)
  end

  # The gemspec reads VERSION from the text of version.rb: the regex does not
  # depend on the style of the quotes (ICH-469).
  %w[' "].each do |quote|
    it "legge VERSION scritta con le virgolette #{quote}" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "lib/notcurses"))
        File.write(File.join(dir, "lib/notcurses/version.rb"), "module Notcurses\n  VERSION = #{quote}9.8.7#{quote}\nend\n")
        FileUtils.cp(File.join(root, "notcursesruby.gemspec"), dir)
        copy = Gem::Specification.load(File.join(dir, "notcursesruby.gemspec"))
        expect(copy&.version.to_s).to eq("9.8.7")
      end
    end
  end
end
