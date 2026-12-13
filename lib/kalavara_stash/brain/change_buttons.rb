require_relative "../categorizer/taxonomy"

module KalavaraStash
  # The question whether a branch of the category tree should be merged, moved or split.
  #
  # The names are in the text of the message and not in the buttons, because Telegram
  # allows only 64 bytes there. So the buttons keep working after a restart.
  module ChangeButtons
    # kind: :merge, :move (also a new name) or :split
    # from: the path of the branch. to: the new path, or the names of the new groups
    Change = Struct.new(:kind, :from, :to)

    HEADINGS = { merge: "💡 Merge these branches?", move: "💡 Move or rename this branch?", split: "💡 Split this branch?" }.freeze
    QUESTION = /\A(#{Regexp.union(HEADINGS.values)})\n(?:From|Branch): (.+)\n(?:To|Groups): (.+)$/

    module_function

    def question(change, reason = nil)
      from = Taxonomy.text(change.from)
      names = if change.kind == :split then ["Branch: #{from}", "Groups: #{change.to.join(', ')}"] # names contain no commas
              else ["From: #{from}", "To: #{Taxonomy.text(change.to)}"]
              end
      [HEADINGS[change.kind], *names, *reason].join("\n")
    end

    def markup
      { inline_keyboard: [[{ text: "Yes", callback_data: "change:yes" }, { text: "No", callback_data: "change:no" }]] }
    end

    # "yes", "no", or nil if it is not ours.
    def parse(data) = data.to_s[/\Achange:(yes|no)\z/, 1]

    # The Change, or nil when the text is not our question.
    def read(text)
      heading, from, to = text.to_s.match(QUESTION)&.captures
      return unless heading

      kind = HEADINGS.key(heading)
      Change.new(kind, Taxonomy.path(from), kind == :split ? to.split(", ") : Taxonomy.path(to))
    end
  end
end
