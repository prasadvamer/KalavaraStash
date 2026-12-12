module KalavaraStash
  # The people who may use the bot, and the names we show for them.
  #
  # A name comes from USER_NAMES. Without an entry there we use the Telegram first name.
  class Users
    # ALLOWED_USER_IDS=111,222 and USER_NAMES=111:Prasad,222:Vamer
    def self.from_settings(settings)
      ids = settings["ALLOWED_USER_IDS"].to_s.split(",").map(&:to_i).select(&:positive?)
      names = settings["USER_NAMES"].to_s.split(",").to_h do |entry|
        id, name = entry.split(":", 2)
        [id.to_i, name.to_s.strip.delete_prefix("@")]
      end
      new(allowed_ids: ids, names: names)
    end

    def initialize(allowed_ids:, names: {})
      @allowed_ids = allowed_ids.uniq
      @names = names.reject { |id, name| !id.positive? || name.empty? }
      @first_names = {} # user id => name, for people who are not in USER_NAMES
    end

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

    def name(id) = @names[id] || @first_names[id] || "User #{id}"

    def allowed_names = @allowed_ids.map { |id| name(id) }

    # Everybody who can be used in "@Name". Includes people who were removed from
    # ALLOWED_USER_IDS but still have saved links.
    def known_names = known_ids.map { |id| name(id) }

    # Ids of the people with this name. Two people can have the same first name.
    def ids_named(text) = known_ids.select { |id| name(id).downcase == text.downcase }

    private

    def known_ids = @allowed_ids | @first_names.keys
  end
end
