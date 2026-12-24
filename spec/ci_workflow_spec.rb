# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# Third-party actions receive the secrets of the workflow: a tag like v7 moves
# at each release, a full SHA does not (ICH-311).
RSpec.describe "CI workflow" do
  %w[ci.yml docs.yml].each do |name|
    it "#{name}: each action outside actions/ is pinned to a full SHA, with the version in a comment" do
      workflow = File.read(File.expand_path("../.github/workflows/#{name}", __dir__))
      uses = workflow.scan(/^\s*(?:-\s*)?uses:\s*(.+)$/).flatten.map(&:strip)
      expect(uses).not_to be_empty
      third_party = uses.reject { |ref| ref.start_with?("actions/") }
      expect(third_party).to all(match(/\A[\w.-]+\/[\w.\/-]+@\h{40} # v\d+(\.\d+)*\z/))
    end
  end
end
