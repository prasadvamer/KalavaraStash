require_relative "../texts"

module KalavaraStash
  # The buttons "✅ Correct", "❌ Wrong" and "🔍 Why?" of a saved link. Like the delete buttons,
  # they contain the id of the Notion page, so they keep working after a restart.
  module CheckButtons
    # "fix" is also the old button "✏️ Fix" under older messages.
    LABELS = { "ok" => "check.correct_button", "fix" => "check.wrong_button", "why" => "check.why_button" }.freeze

    module_function

    def row(page_id) = LABELS.map { |action, label| { text: Texts[label], callback_data: "#{action}:#{page_id.delete('-')}" } }

    # [action, page id], or nil if it is not ours.
    def parse(data) = data.to_s.match(/\A(ok|fix|why):(\h{32})\z/)&.captures

    # The same buttons, with "Correct" pressed. keyboard: the buttons of the message from Telegram
    def marked(keyboard)
      rows = keyboard.map do |row|
        row.map do |button|
          pressed = parse(button.callback_data)&.first == "ok"
          pressed ? { text: Texts["check.marked_button"], callback_data: "none" } : { text: button.text, callback_data: button.callback_data }
        end
      end
      { inline_keyboard: rows }
    end
  end
end
