require_relative "../categorizer/taxonomy"
require_relative "../texts"

module KalavaraStash
  # The question whether a branch of the category tree should be merged, moved or split.
  #
  # The names are in the text of the message and not in the buttons, because Telegram
  # allows only 64 bytes there. So the buttons keep working after a restart.
  module ChangeButtons
    # kind: :merge, :move (also a new name) or :split
    # from: the path of the branch. to: the new path, or the names of the new groups
    Change = Struct.new(:kind, :from, :to)

    # kind => the key of the question
    QUESTIONS = { merge: "tree.ask_merge", move: "tree.ask_move", split: "tree.ask_split" }.freeze

    module_function

    def question(change, reason = nil)
      to = change.kind == :split ? change.to.join(", ") : Taxonomy.text(change.to) # names contain no commas
      Texts[QUESTIONS[change.kind], from: Taxonomy.text(change.from), to: to, reason: reason]
    end

    def markup
      { inline_keyboard: [[{ text: Texts["tree.yes_button"], callback_data: "change:yes" },
                           { text: Texts["tree.no_button"], callback_data: "change:no" }]] }
    end

    # "yes", "no", or nil if it is not ours.
    def parse(data) = data.to_s[/\Achange:(yes|no)\z/, 1]

    # The Change, or nil when the text is not our question.
    def read(text)
      QUESTIONS.each do |kind, key|
        found = text.to_s.match(Texts.pattern(key, last: :to)) or next
        return Change.new(kind, Taxonomy.path(found[:from]), kind == :split ? found[:to].split(", ") : Taxonomy.path(found[:to]))
      end
      nil
    end
  end
end
