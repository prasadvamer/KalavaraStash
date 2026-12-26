require_relative "scope"
require_relative "../texts"

module KalavaraStash
  # The buttons that always stay at the bottom of the chat. Pressing one sends its
  # text to the bot like a normal message.
  module BottomKeyboard
    # The pages at the start, and the one at the end. Each one does the same as the command with
    # this name.
    FIRST_PAGES = %w[recent revisits domains search].freeze
    PAGES = [*FIRST_PAGES, "ai"].freeze
    PER_ROW = 3 # with more, a phone cuts the labels
    # The button that chooses between all links, the ones to do and the done ones. It shows the
    # current choice, and a tap goes to the next one: { choice => [its text, the next choice] }
    # "u" and "w" are the same as "seen" in Browser.
    GROUPS = { "all" => ["show_all", "u"], "u" => ["to_do", "w"], "w" => ["done", "all"] }.freeze

    # The page behind a button, one of PAGES, or nil for every other text. "help" is only for
    # phones that still show an older keyboard.
    def self.page(text)
      PAGES.find { |page| labels(page).include?(text) } || ("help" if Texts.lines("old_keyboard.help").include?(text))
    end

    # What a tap on this label chooses, a key of GROUPS, or nil for every other text. The label
    # that the user saw decides, so two quick taps do the same as one.
    def self.next_group(text) = GROUPS.values.find { |name, _next| labels(name).include?(text) }&.last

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
    # group: a key of GROUPS, or nil without revisits: then this button and "revisits" are left out
    def self.markup(users:, whose:, group: nil)
      all = mark(all_label(users), whose.nil?)
      people = names(users).map { |label, id| mark(label, id == whose || (users.two? && whose.nil?)) }
      pages = group ? FIRST_PAGES : FIRST_PAGES - ["revisits"]
      choices = if !users.tailored? then [all, mark(Texts["keyboard.mine"], !whose.nil?)]
                elsif users.two? then people
                else [all, *people]
                end
      last = [*(GROUPS.fetch(group).first if group), "ai"]
      labels = [*pages.map { |page| Texts["keyboard.#{page}"] }, *choices, *last.map { |name| Texts["keyboard.#{name}"] }]
      { keyboard: labels.each_slice(PER_ROW).map { |row| row.map { |label| { text: label } } },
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
