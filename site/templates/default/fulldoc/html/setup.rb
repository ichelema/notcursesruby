# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "json"

def generate_assets
  super
  asset("js/search_index.js", "window.siteSearchIndex = #{JSON.generate(search_index)};\n")
end

# The entries of the search (js/site_search.js): [type, path, URL, item of the
# sidebar list, first sentence of the documentation].
def search_index
  methods = prune_method_listing(Registry.all(:method), false)
  constants = run_verifier(Registry.all(:constant))
  objects = (options.objects + methods + constants).reject(&:root?).map do |object|
    owner = object.is_a?(CodeObjects::NamespaceObject) ? object : object.namespace
    summary = object.docstring.summary.gsub(/\{([^}\s]+)[^}]*\}/, '\1').delete("+`")
    [object.type, object.path, url_for(object), owner.path, summary]
  end
  objects + options.files.map { |file| [:page, file.title, url_for_file(file), nil, ""] }
end
