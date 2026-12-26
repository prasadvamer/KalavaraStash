require_relative "texts"

module KalavaraStash
  # The people who may use the bot, and the names we show for them.
  #
  # A name comes from USER_NAMES. Without an entry there we use the Telegram first name.
  #
  # In tailored mode there are two or more people, and all need an entry in USER_NAMES.
  class Users
    class Error < StandardError; end

    # ALLOWED_USER_IDS=111,222 and USER_NAMES=111:PersonA,222:PersonB
    def self.from_settings(settings, tailored = false)
      ids = settings["ALLOWED_USER_IDS"].to_s.split(",").map(&:to_i).select(&:positive?)
      names = settings["USER_NAMES"].to_s.split(",").to_h do |entry|
        id, name = entry.split(":", 2)
        [id.to_i, name.to_s.strip.delete_prefix("@")]
      end
      new(allowed_ids: ids, names: names, tailored: tailored)
    end

    def initialize(allowed_ids:, names: {}, tailored: false)
      @allowed_ids = allowed_ids.uniq
      @names = names.reject { |id, name| !id.positive? || name.empty? }
      @first_names = {} # user id => name, for people who are not in USER_NAMES
      @tailored = tailored
      check_tailored if tailored
    end

    # ["A", "B", "C"], "&" -> "A, B & C"
    def self.join(names, word) = [names[0..-2].join(", "), names.last].reject(&:empty?).join(" #{word} ")

    def tailored? = @tailored

    # Tailored mode for exactly two people has its own buttons, see BottomKeyboard.
    def two? = tailored? && @allowed_ids.size == 2

    # "Person A & Person B" or "Person A, Person B & Person C"
    def all_names = self.class.join(allowed_names, Texts["words.ampersand"])

    # Everybody except this user.
    def other_names(id) = (@allowed_ids - [id]).map { |other| name(other) }

    def allowed?(id) = @allowed_ids.include?(id)

    # Links that were saved before the bot knew several users belong to the first id.
    def owner_id = @allowed_ids.first

    # Call this with every message: Telegram sends the current first name.
    def seen(id, first_name)
      @first_names[id] = first_name unless first_name.to_s.empty?
    end

    # Names stored in Notion, so that "@Name" also works right after a restart.
    # items: newest first.
    def learn(items)
      items.each do |item|
        @first_names[item.saved_by_id] ||= item.saved_by if item.saved_by_id && item.saved_by
      end
    end

    def name(id) = @names[id] || @first_names[id] || Texts["general.unknown_user", id: id]

    def allowed_names = @allowed_ids.map { |id| name(id) }

    # Everybody who can be used in "@Name". Includes people who were removed from
    # ALLOWED_USER_IDS but still have saved links, but not in tailored mode.
    def known_names = known_ids.map { |id| name(id) }

    # Ids of the people with this name. Two people can have the same first name.
    def ids_named(text) = known_ids.select { |id| name(id).downcase == text.downcase }

    def known_ids = tailored? ? @allowed_ids : @allowed_ids | @first_names.keys

    private

    # The messages go to the log, so they contain no names or ids.
    def check_tailored
      raise Error, "tailored_mode needs two or more ids in ALLOWED_USER_IDS, found #{@allowed_ids.size}." if @allowed_ids.size < 2

      names = @allowed_ids.filter_map { |id| @names[id]&.downcase }
      raise Error, "tailored_mode needs a name in USER_NAMES for every id in ALLOWED_USER_IDS." if names.size != @allowed_ids.size
      raise Error, "tailored_mode needs a different name for each person in USER_NAMES." if names.uniq.size != names.size
    end
  end
end
