# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# Generates in doc/ the documentation site, the one that
# .github/workflows/docs.yml publishes. From the root of the repository:
#
#   BUNDLE_GEMFILE=site/Gemfile bundle exec ruby site/build.rb [TAG]
#
# TAG is the version of the files that the links to GitHub point to: master if
# it is missing.
require "fileutils"

REPOSITORY = "https://github.com/ichelema/notcursesruby"

ref = ARGV.fetch(0, "master")

# The theme is here and not in .yardopts: that file is in the gem, and anyone
# who generates the documentation without the plugin would get an error.
system("yard", "doc", "--fail-on-warning", "--plugin", "galtzo", "--template-path", "site/templates",
  exception: true)

# The relative paths of the README are valid in the repository: the images are
# copied to the site, and the links that do not lead to a file of the site go to
# GitHub.
%w[index.html file.README.html].each do |page|
  path = File.join("doc", page)
  html = File.read(path).gsub(/href="([^"#:?]+)"/) do |link|
    target = Regexp.last_match(1)
    next link if File.file?(File.join("doc", target))

    abort "#{page}: the link #{target} does not exist" unless File.exist?(target)
    %(href="#{REPOSITORY}/blob/#{ref}/#{target}")
  end
  html.scan(/<img[^>]* src="([^":?]+)"/).flatten.uniq.each do |image|
    FileUtils.mkdir_p(File.join("doc", File.dirname(image)))
    FileUtils.cp(image, File.join("doc", image))
  end
  File.write(path, html)
end
