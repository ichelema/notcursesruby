# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "json"

# Writes the code of the class to a separate file, which js/site_source.js loads
# on click, and returns its path. nil for a module spread over several files
# (Notcurses, Notcurses::UI): it is only a container.
def write_source
  return unless options.serializer && object.files.size == 1

  file, first = object.files.first
  text = File.read(file, encoding: "UTF-8")
  node = definition_at(text, file, first) or return
  lines = text.lines[(first - 1)...node.line_range.last]
  indent = lines.grep(/\S/).map { |line| line[/\A */].size }.min
  numbers = (first...(first + lines.size)).to_a.join("\n")
  code = html_syntax_highlight(lines.map { |line| line.sub(/\A {0,#{indent}}/, "") }.join)

  path = "source/#{options.serializer.serialized_path(object).delete_suffix(".html")}.js"
  html = %(<pre class="lines">#{numbers}</pre><pre class="code">#{code}</pre>)
  options.serializer.serialize(path, "window.siteSource = #{JSON.generate(html)};\n")
  path
end

def definition_at(text, file, line)
  YARD::Parser::Ruby::RubyParser.parse(text, file).root.traverse do |node|
    return node if %i[class module assign].include?(node.type) && node.line == line
  end
  nil
end
