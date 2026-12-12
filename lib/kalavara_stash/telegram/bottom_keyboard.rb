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

    # In tailored mode the choice is one of the names, or all: for two people and for more.
    BOTH = "👥 Both".freeze
    ALL_OF_US = "👥 All of us".freeze
    NAMES_PER_ROW = 3

    PAGES = [RECENT, CATEGORIES, SEARCH, HELP].freeze

    def self.all_label(users)
      return ALL unless users.tailored?

      users.two? ? BOTH : ALL_OF_US
    end

    # What each label of the choice means for this user: { label => user id, or nil for all }
    def self.scopes(user_id, users)
      scopes = ALL_LABELS.to_h { |label| [label, nil] }.merge(MINE_LABELS.to_h { |label| [label, user_id] })
      return scopes unless users.tailored?

      # Both words for all: a phone can still show the keyboard from before a person was added.
      { BOTH => nil, ALL_OF_US => nil, **names(users) }.each { |label, id| [label, "● #{label}", "○ #{label}"].each { |text| scopes[text] = id } }
      scopes
    end

    # whose: the current choice of this user, a user id or nil for all
    def self.markup(users:, whose:)
      all = "#{whose ? '○' : '●'} #{all_label(users)}"
      people = names(users).map { |label, id| "#{id == whose ? '●' : '○'} #{label}" } if users.tailored?
      rows = [[RECENT, CATEGORIES, SEARCH]]
      rows += if people.nil? then [[all, "#{whose ? '●' : '○'} #{MINE}", HELP]]
              elsif users.two? then [[all, *people], [HELP]]
              else [[all, HELP], *people.each_slice(NAMES_PER_ROW)]
              end
      { keyboard: rows.map { |row| row.map { |label| { text: label } } },
        resize_keyboard: true, is_persistent: true, input_field_placeholder: "Send a link" }
    end

    # { "👤 Person A" => user id }
    def self.names(users) = users.known_ids.to_h { |id| ["👤 #{users.name(id)}", id] }
    private_class_method :names
  end
end
