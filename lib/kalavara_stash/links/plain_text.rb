require_relative "metadata"

module KalavaraStash
  # A text that somebody saves without a link. The whole text is in the note, and its
  # beginning is the title.
  module PlainText
    PLATFORM = "Text".freeze
    TITLE_LIMIT = 100

    module_function

    # One line. A long text is cut between two words.
    def title(text)
      line = text.split.join(" ")
      return line if line.size <= TITLE_LIMIT

      cut = line[0, TITLE_LIMIT - 1]
      cut = cut[/\A(.{50,})\s/, 1] || cut unless line[cut.size] == " "
      "#{cut.rstrip}…"
    end

    # What the AI gets to see, like Metadata#fetch for a link.
    def info(text, title: nil) = Metadata::Info.new(platform: PLATFORM, title: title, text: text)
  end
end
