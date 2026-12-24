# frozen_string_literal: true

# YARD shows +name+ as code only at the start of a line or after a space: here
# it does so after an open parenthesis too, as in (+ncplane_resize+).
module CodeAfterParenthesis
  def html_markup_rdoc(text)
    super(text.gsub(/\(\+([^\s+](?:[^+\n]*?[^\s+])?)\+/) { "(<code>#{h(Regexp.last_match(1))}</code>" })
  end
end

YARD::Templates::Helpers::HtmlHelper.prepend(CodeAfterParenthesis)
