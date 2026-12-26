require_relative "../texts"

module KalavaraStash
  # The button "✏️ Fix" under a "Saved" message. Like the delete buttons, it contains the
  # id of the Notion page, so it keeps working after a restart.
  module FixButton
    module_function

    def button(page_id) = { text: Texts["saved.fix_button"], callback_data: "fix:#{page_id.delete('-')}" }

    # The page id, or nil if it is not ours.
    def parse(data) = data.to_s[/\Afix:(\h{32})\z/, 1]
  end
end
