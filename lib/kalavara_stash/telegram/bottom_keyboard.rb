require_relative "scope"
require_relative "../texts"

module KalavaraStash
  # The buttons that always stay at the bottom of the chat. Pressing one sends its
  # text to the bot like a normal message.
  module BottomKeyboard
    PAGES = %w[recent categories search help].freeze
    NAMES_PER_ROW = 3

    # The page behind a button, one of PAGES, or nil for every other text.
    def self.page(text) = PAGES.find { |page| labels(page).include?(text) }

    # In tailored mode there is a button for each name. For two people these are switches:
    # both names have the dot when the user sees the links of both. More people also get
    # "All of us".
    def self.all_label(users) = Texts[users.tailored? ? "keyboard.all_of_us" : "keyboard.all"]

    # Every label a phone can send for this button, also from older versions of the keyboard.
    def self.labels(name) = [Texts["keyboard.#{name}"], *Texts.lines("old_keyboard.#{name}")].uniq
    private_class_method :labels

    # The dot marks the current choice.
    def self.chosen(label) = Texts["keyboard.chosen", label: label]
    def self.not_chosen(label) = Texts["keyboard.not_chosen", label: label]
    def self.mark(label, on) = on ? chosen(label) : not_chosen(label)
    private_class_method :chosen, :not_chosen, :mark

    # What each label of the choice means for this user: { label => user id, or nil for all }
    # whose: the current choice
    def self.scopes(user_id, users, whose)
      meanings = { **labels("all").to_h { |label| [label, nil] }, **labels("mine").to_h { |label| [label, user_id] } }
      # Every word for all: a phone can still show the keyboard from before a person was added.
      meanings.update(labels("all_of_us").to_h { |label| [label, nil] }, names(users)) if users.tailored?
      scopes = {}
      meanings.each { |label, id| [label, chosen(label), not_chosen(label)].each { |text| scopes[text] = id } }
      return scopes unless users.two?

      # The dot that the user saw decides, so two quick taps do the same as one.
      names(users).each do |label, id|
        scopes[chosen(label)] = Scope.switch(whose, id, users: users, on: false)
        scopes[not_chosen(label)] = Scope.switch(whose, id, users: users, on: true)
      end
      scopes
    end

    # whose: the current choice of this user, a user id or nil for all
    def self.markup(users:, whose:)
      all = mark(all_label(users), whose.nil?)
      people = names(users).map { |label, id| mark(label, id == whose || (users.two? && whose.nil?)) }
      *pages, help = PAGES.map { |page| Texts["keyboard.#{page}"] }
      rows = [pages]
      rows += if !users.tailored? then [[all, mark(Texts["keyboard.mine"], !whose.nil?), help]]
              elsif users.two? then [[*people, help]]
              else [[all, help], *people.each_slice(NAMES_PER_ROW)]
              end
      { keyboard: rows.map { |row| row.map { |label| { text: label } } },
        resize_keyboard: true, is_persistent: true, input_field_placeholder: Texts["keyboard.placeholder"] }
    end

    # Looks like a button for whose links to show, but not one that #scopes knows: a phone can
    # still show the keyboard from before a name was changed. It is not a text to save.
    def self.old_label?(text) = text.match?(/\A(?:[●○] )?(?:👥|👤) \S.{0,70}\z/)

    # { "👤 Person A" => user id }
    def self.names(users) = users.known_ids.to_h { |id| [Texts["keyboard.person", name: users.name(id)], id] }
    private_class_method :names
  end
end
