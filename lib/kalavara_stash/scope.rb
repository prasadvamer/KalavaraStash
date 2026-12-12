module KalavaraStash
  # Whose links a command shows: everyone's (default), "mine", or "@Name".
  # user_id is nil for everyone.
  Scope = Struct.new(:user_id, :label, keyword_init: true) do
    # Takes the scope word out of the text, wherever it is:
    #   "web development @Vamer" -> [scope of Vamer, "web development"]
    def self.parse(text, users:, user_id:)
      words = text.split
      start = words.index { |word| word.casecmp?("mine") || word.start_with?("@") }
      return [new(label: "everyone"), text] unless start
      return [new(user_id: user_id, label: "only mine"), without(words, start, 1)] unless words[start].start_with?("@")

      # Names can contain spaces, so we try the longest possible name first.
      (words.size - start).downto(1) do |count|
        name = words[start, count].join(" ").delete_prefix("@")
        ids = users.ids_named(name)
        raise Scope::Error, "More than one person is called #{name}. Give them different names in USER_NAMES." if ids.size > 1
        return [new(user_id: ids.first, label: "only #{users.name(ids.first)}"), without(words, start, count)] if ids.any?
      end

      known = users.known_names.map { |known_name| "@#{known_name}" }.join(", ")
      raise Scope::Error, "I don't know #{words[start]}. Known names: #{known}"
    end

    def self.without(words, start, count)
      (words.first(start) + words.drop(start + count)).join(" ")
    end
    private_class_method :without
  end

  # The message is meant for the user.
  class Scope::Error < StandardError; end
end
