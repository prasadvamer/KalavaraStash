module KalavaraStash
  # Whose links a command shows: "all", "mine" or "@Name".
  # In tailored mode "both" means the same as "all".
  module Scope
    # The message is meant for the user.
    class Error < StandardError; end

    # Takes the scope word out of the text, wherever it is. Returns the user id (nil for
    # everyone) and the rest of the text:
    #   "web development @PersonB" -> [id of PersonB, "web development"]
    # default: used when there is no scope word.
    def self.parse(text, users:, user_id:, default: nil)
      words = text.split
      all = users.tailored? ? %w[all both] : %w[all]
      start = words.index { |word| [*all, "mine"].include?(word.downcase) || word.start_with?("@") }
      return [default, text] unless start
      return [nil, without(words, start, 1)] if all.include?(words[start].downcase)
      return [user_id, without(words, start, 1)] if words[start].casecmp?("mine")

      # Names can contain spaces, so we try the longest possible name first.
      (words.size - start).downto(1) do |count|
        name = words[start, count].join(" ").delete_prefix("@")
        ids = users.ids_named(name)
        raise Error, "More than one person is called #{name}. Give them different names in USER_NAMES." if ids.size > 1
        return [ids.first, without(words, start, count)] if ids.any?
      end

      known = users.known_names.map { |known_name| "@#{known_name}" }.join(", ")
      raise Error, "I don't know #{words[start]}. Known names: #{known}"
    end

    # For two people there is one switch for each. Turns the one of id on or off.
    # whose and the result: a user id, or nil for both. Both off means both, too.
    def self.switch(whose, id, users:, on:)
      shown = whose ? [whose] : users.known_ids
      shown = on ? shown | [id] : shown - [id]
      shown.first if shown.size == 1
    end

    def self.without(words, start, count)
      (words.first(start) + words.drop(start + count)).join(" ")
    end
    private_class_method :without
  end
end
