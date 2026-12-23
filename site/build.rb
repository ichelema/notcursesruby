# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# Genera in doc/ il sito della documentazione, quello che pubblica
# .github/workflows/docs.yml. Dalla radice del repository:
#
#   BUNDLE_GEMFILE=site/Gemfile bundle exec ruby site/build.rb [TAG]
#
# TAG è la versione dei file a cui puntano i link su GitHub: master se manca.
require "fileutils"

REPOSITORY = "https://github.com/ichelema/notcursesruby"

ref = ARGV.fetch(0, "master")

# Il tema sta qui e non in .yardopts: quel file è nella gem, e chi genera la
# documentazione senza il plugin avrebbe un errore.
system("yard", "doc", "--fail-on-warning", "--plugin", "galtzo", "--template-path", "site/templates",
  exception: true)

# I percorsi relativi del README valgono nel repository: le immagini si copiano
# nel sito, i link che non portano a un file del sito vanno su GitHub.
%w[index.html file.README.html].each do |page|
  path = File.join("doc", page)
  html = File.read(path).gsub(/href="([^"#:?]+)"/) do |link|
    target = Regexp.last_match(1)
    next link if File.file?(File.join("doc", target))

    abort "#{page}: il link #{target} non esiste" unless File.exist?(target)
    %(href="#{REPOSITORY}/blob/#{ref}/#{target}")
  end
  html.scan(/<img[^>]* src="([^":?]+)"/).flatten.uniq.each do |image|
    FileUtils.mkdir_p(File.join("doc", File.dirname(image)))
    FileUtils.cp(image, File.join("doc", image))
  end
  File.write(path, html)
end
