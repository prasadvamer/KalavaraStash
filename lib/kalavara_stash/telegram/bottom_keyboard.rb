require_relative "scope"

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

    # In tailored mode there is a button for each name. For two people these are switches:
    # both names have the dot when the user sees the links of both. More people also get
    # "All of us".
    ALL_OF_US = "👥 All of us".freeze
    BOTH = "👥 Both".freeze # only on older keyboards
    NAMES_PER_ROW = 3

    PAGES = [RECENT, CATEGORIES, SEARCH, HELP].freeze

    def self.all_label(users) = users.tailored? ? ALL_OF_US : ALL

    # What each label of the choice means for this user: { label => user id, or nil for all }
    # whose: the current choice
    def self.scopes(user_id, users, whose)
      scopes = ALL_LABELS.to_h { |label| [label, nil] }.merge(MINE_LABELS.to_h { |label| [label, user_id] })
      return scopes unless users.tailored?

      # Both words for all: a phone can still show the keyboard from before a person was added.
      { BOTH => nil, ALL_OF_US => nil, **names(users) }.each { |label, id| [label, "● #{label}", "○ #{label}"].each { |text| scopes[text] = id } }
      return scopes unless users.two?

      # The dot that the user saw decides, so two quick taps do the same as one.
      names(users).each do |label, id|
        scopes["● #{label}"] = Scope.switch(whose, id, users: users, on: false)
        scopes["○ #{label}"] = Scope.switch(whose, id, users: users, on: true)
      end
      scopes
    end

    # whose: the current choice of this user, a user id or nil for all
    def self.markup(users:, whose:)
      all = "#{whose ? '○' : '●'} #{all_label(users)}"
      people = names(users).map do |label, id|
        "#{id == whose || (users.two? && whose.nil?) ? '●' : '○'} #{label}"
      end
      rows = [[RECENT, CATEGORIES, SEARCH]]
      rows += if !users.tailored? then [[all, "#{whose ? '●' : '○'} #{MINE}", HELP]]
              elsif users.two? then [[*people, HELP]]
              else [[all, HELP], *people.each_slice(NAMES_PER_ROW)]
              end
      { keyboard: rows.map { |row| row.map { |label| { text: label } } },
        resize_keyboard: true, is_persistent: true, input_field_placeholder: "Send a link or a text" }
    end

    # Looks like a button for whose links to show, but not one that #scopes knows: a phone can
    # still show the keyboard from before a name was changed. It is not a text to save.
    def self.old_label?(text) = text.match?(/\A(?:[●○] )?(?:👥|👤) \S.{0,70}\z/)

    # { "👤 Person A" => user id }
    def self.names(users) = users.known_ids.to_h { |id| ["👤 #{users.name(id)}", id] }
    private_class_method :names
  end
end
