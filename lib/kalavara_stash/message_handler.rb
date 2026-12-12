require_relative "categorizer"
require_relative "link_extractor"
require_relative "notion_store"
require_relative "taxonomy"

module KalavaraStash
  # Decides what to do with each Telegram message.
  class MessageHandler
    HELP = <<~TEXT.freeze
      KalavaraStash

      Send me a link (Instagram, YouTube or any website) and I will categorise it and save it to Notion. You can add a short note in the same message.

      /categories - all categories with counts
      /list <Category> [Sub-category] - latest 10 links
      /recent - latest 10 links
      /search <word> - search titles, summaries and notes
      /refresh - reload categories after you edit Notion
      /ai - which AI sorts your links
      /myid - your Telegram user id
      /help - this message
    TEXT

    QUESTION = "What is this about? Send a few words.".freeze
    MESSAGE_LIMIT = 4000 # Telegram allows 4096 characters

    def initialize(api:, store:, taxonomy:, metadata:, categorizer:, allowed_ids:, logger:)
      @api = api
      @store = store
      @taxonomy = taxonomy
      @metadata = metadata
      @categorizer = categorizer
      @allowed_ids = allowed_ids
      @logger = logger
      @pending = {} # chat id => link that still needs a note from the user
    end

    def handle(message)
      return unless message.from

      chat_id = message.chat.id
      text = message.text || message.caption || "" # a photo has a caption, not a text
      command, args = parse_command(text)

      # /myid works for everybody, so that you can find your id during setup.
      return reply(chat_id, "Your Telegram user id: #{message.from.id}") if command == "/myid"

      # Everybody else stops here: no AI call, no Notion call.
      return reply(chat_id, "Sorry, KalavaraStash is a private bot.") unless @allowed_ids.include?(message.from.id)

      command ? run_command(chat_id, command, args) : handle_text(chat_id, message, text)
    rescue NotionStore::Error => e
      @logger.error(e.message)
      reply(chat_id, "Notion problem: #{e.message}")
    rescue StandardError => e
      # Log only the class and place: the message of some errors contains the bot token.
      @logger.error("#{e.class} at #{e.backtrace&.first}")
      reply(chat_id, "Something went wrong. Please try again.")
    end

    private

    # "/list@MyBot Recipes" -> ["/list", "Recipes"]. Returns nil for normal text.
    def parse_command(text)
      return unless text.start_with?("/")

      command, args = text.split(/\s+/, 2)
      [command.split("@").first.downcase, args.to_s.strip]
    end

    def run_command(chat_id, command, args)
      case command
      when "/start", "/help" then reply(chat_id, HELP)
      when "/ai" then reply(chat_id, "AI: #{@categorizer.name} (#{@categorizer.model})")
      when "/categories" then reply(chat_id, categories_text)
      when "/recent" then reply_items(chat_id, "Latest links", @store.latest)
      when "/list" then list(chat_id, args)
      when "/search" then search(chat_id, args)
      when "/refresh"
        @taxonomy.reload(@store.category_pairs)
        reply(chat_id, "Reloaded: #{@taxonomy.size} categories.")
      else reply(chat_id, "I don't know that command. Try /help")
      end
    end

    # --- Saving links ----------------------------------------------------------

    def handle_text(chat_id, message, text)
      found = LinkExtractor.extract(text, message.entities || message.caption_entities)
      if found.urls.any?
        found.urls.each { |url| save_link(chat_id, url, found.note) }
        return
      end

      # No link in the message: maybe it is the answer to our question.
      url = link_from_question(message) || @pending[chat_id]
      return reply(chat_id, "Send me a link to save. /help shows what I can do.") if url.nil? || found.note.empty?

      @pending.delete(chat_id) if @pending[chat_id] == url
      save_link(chat_id, url, found.note)
    end

    # Our question contains the link. When the user replies to it, we read the link
    # from there. This also works after a restart, when @pending is empty again.
    def link_from_question(message)
      question = message.reply_to_message
      return unless question&.text&.start_with?(QUESTION)

      LinkExtractor.extract(question.text, question.entities).urls.first
    end

    def save_link(chat_id, url, note)
      @api.send_chat_action(chat_id: chat_id, action: "typing")
      info = @metadata.fetch(url)
      return ask_for_note(chat_id, url) if info.empty? && note.empty?

      result = classify(info, note)
      category, subcategory = existing_names(result[:category], result[:subcategory])
      @store.save(title: result[:title], url: url, category: category, subcategory: subcategory,
                  platform: info.platform, summary: result[:summary], tags: result[:tags],
                  thumbnail: info.thumbnail, note: note)
      @taxonomy.add(category, subcategory)

      lines = ["Saved: #{category} > #{subcategory}", result[:summary]]
      lines << "(Not sure about this one. You can change it in Notion.)" if result[:confidence] == "low"
      reply(chat_id, lines.join("\n"))
    end

    def ask_for_note(chat_id, url)
      @pending[chat_id] = url
      # force_reply opens the reply box in Telegram automatically.
      @api.send_message(chat_id: chat_id, text: "#{QUESTION}\n#{url}",
                        link_preview_options: { is_disabled: true },
                        reply_markup: { force_reply: true, input_field_placeholder: "A few words" })
    end

    # When the AI has no answer we still save the link, so nothing gets lost.
    def classify(info, note)
      @categorizer.categorize(info, note: note, categories: @taxonomy.for_ai)
    rescue Categorizer::Error => e
      @logger.error(e.message)
      title = [info.title, info.description, note].find { |text| !text.to_s.empty? }
      { title: title[0, 100], category: Taxonomy::UNSORTED, subcategory: Taxonomy::TO_REVIEW,
        summary: "#{e.message} Saved without a category.", tags: [], confidence: "high" }
    end

    # Uses the spelling that already exists, so "recipes" does not become a second "Recipes".
    def existing_names(category, subcategory)
      category = NotionStore.option_name(category)
      subcategory = NotionStore.option_name(subcategory)
      category = "Other" if category.empty?
      subcategory = "General" if subcategory.empty?

      category = @taxonomy.find_category(category) || category
      [category, @taxonomy.find_subcategory(category, subcategory) || subcategory]
    end

    # --- Showing links ---------------------------------------------------------

    def categories_text
      return "Nothing saved yet. Send me a link!" if @taxonomy.empty?

      @taxonomy.to_h.map do |category, subs|
        ["#{category} (#{subs.values.sum})", *subs.map { |name, count| "  - #{name} (#{count})" }].join("\n")
      end.join("\n\n")
    end

    def list(chat_id, args)
      return reply(chat_id, "Usage: /list <Category> [Sub-category]") if args.empty?

      category, rest = @taxonomy.split_query(args)
      return reply(chat_id, "No category \"#{args}\". See /categories") unless category
      return reply_items(chat_id, category, @store.in_category(category)) if rest.empty?

      subcategory = @taxonomy.find_subcategory(category, rest)
      return reply(chat_id, "No sub-category \"#{rest}\" in #{category}. See /categories") unless subcategory

      reply_items(chat_id, "#{category} > #{subcategory}", @store.in_category(category, subcategory))
    end

    def search(chat_id, word)
      return reply(chat_id, "Usage: /search <word>") if word.empty?

      reply_items(chat_id, "Results for \"#{word}\"", @store.search(word))
    end

    def reply_items(chat_id, heading, items)
      return reply(chat_id, "#{heading}: nothing found.") if items.empty?

      lines = items.map.with_index(1) do |item, number|
        "#{number}. #{item.title}\n#{item.category} > #{item.subcategory}\n#{item.url}"
      end
      reply(chat_id, "#{heading}\n\n#{lines.join("\n\n")}")
    end

    # Plain text, cut into parts when it is longer than Telegram allows.
    def reply(chat_id, text)
      text.scan(/.{1,#{MESSAGE_LIMIT}}(?:\n|\z)|.{1,#{MESSAGE_LIMIT}}/m).each do |part|
        @api.send_message(chat_id: chat_id, text: part, link_preview_options: { is_disabled: true })
      end
    rescue Telegram::Bot::Exceptions::ResponseError, Faraday::Error => e
      @logger.error("Could not send a reply (#{e.class})")
    end
  end
end
