module KalavaraStash
  # The buttons that always stay at the bottom of the chat. Pressing one sends its
  # text to the bot like a normal message.
  module BottomKeyboard
    RECENT = "🕒 Recent".freeze
    CATEGORIES = "🗂 Categories".freeze
    SEARCH = "🔍 Search".freeze
    HELP = "❓ Help".freeze

    # Two buttons choose whose links the user sees. The dot marks the current choice.
    ALL = "👥 All".freeze
    MINE = "👤 Mine".freeze
    # Every label a phone can send, also from older versions of the keyboard.
    ALL_LABELS = [ALL, "● #{ALL}", "○ #{ALL}", "👥 Show all"].freeze
    MINE_LABELS = [MINE, "● #{MINE}", "○ #{MINE}", "👤 Show mine"].freeze

    LABELS = [RECENT, CATEGORIES, SEARCH, *ALL_LABELS, *MINE_LABELS, HELP].freeze

    def self.markup(only_mine:)
      rows = [[RECENT, CATEGORIES, SEARCH],
              ["#{only_mine ? '○' : '●'} #{ALL}", "#{only_mine ? '●' : '○'} #{MINE}", HELP]]
      { keyboard: rows.map { |row| row.map { |label| { text: label } } },
        resize_keyboard: true, is_persistent: true, input_field_placeholder: "Send a link" }
    end
  end
end
