require_relative "categorizer"
require_relative "delete_buttons"
require_relative "link_extractor"
require_relative "notion_store"
require_relative "scope"
require_relative "taxonomy"

module KalavaraStash
  # Decides what to do with each Telegram message and each pressed button.
  class MessageHandler
    # What we want to receive from Telegram.
    UPDATES = %w[message callback_query].freeze

    HELP = <<~TEXT.freeze
      KalavaraStash

      Send me a link (Instagram, YouTube or any website) and I will categorise it and save it to Notion. You can add a short note in the same message.

      /categories - all categories with counts
      /list <Category> [Sub-category] - latest 10 links
      /recent - latest 10 links
      /search <word> - search titles, summaries and notes
      /delete - reply with this to a "Saved" message to delete that link
      /who - who uses this bot
      /refresh - reload categories after you edit Notion
      /ai - which AI sorts your links
      /myid - your Telegram user id
      /help - this message

      /categories, /list, /recent and /search show everyone's links. Add "mine" for only your links, or @Name for one person:
      /list Food mine
      /search pasta @Vamer

      The 🗑 buttons delete a link. You can delete only your own links. They go to the Trash in Notion, where you can restore them for 30 days. Send /refresh after you restore one.

      Everyone shares the same categories.
    TEXT

    QUESTION = "What is this about? Send a few words.".freeze
    ALREADY_DELETED = "This link is already deleted.".freeze
    MESSAGE_LIMIT = 4000 # Telegram allows 4096 characters

    def initialize(api:, store:, taxonomy:, metadata:, categorizer:, users:, logger:)
      @api = api
      @store = store
      @taxonomy = taxonomy
      @metadata = metadata
      @categorizer = categorizer
      @users = users
      @logger = logger
      @pending = {} # chat id => link that still needs a note from the user
    end

    # update: a message or a pressed button (Telegram calls it "callback query")
    def handle(update)
      case update
      when Telegram::Bot::Types::Message
        report_errors(update.chat.id) { handle_message(update) } if update.from
      when Telegram::Bot::Types::CallbackQuery
        report_errors(update.message.chat.id) { handle_button(update) } if update.message
      end
    end

    private

    def handle_message(message)
      chat_id = message.chat.id
      text = message.text || message.caption || "" # a photo has a caption, not a text
      command, args = parse_command(text)

      # /myid works for everybody, so that you can find your id during setup.
      return reply(chat_id, "Your Telegram user id: #{message.from.id}") if command == "/myid"

      # Everybody else stops here: no AI call, no Notion call.
      return reply(chat_id, "Sorry, KalavaraStash is a private bot.") unless @users.allowed?(message.from.id)

      @users.seen(message.from.id, message.from.first_name)
      return ask_to_delete_reply(chat_id, message) if command == "/delete"

      command ? run_command(chat_id, message.from.id, command, args) : handle_text(chat_id, message, text)
    end

    def report_errors(chat_id)
      yield
    rescue Scope::Error => e
      reply(chat_id, e.message)
    rescue NotionStore::Error => e
      @logger.error(e.message)
      reply(chat_id, "Notion problem: #{e.message}")
    rescue StandardError => e
      # Log only the class and place: the message of some errors contains the bot token.
      @logger.error("#{e.class} at #{e.backtrace&.first}")
      reply(chat_id, "Something went wrong. Please try again.")
    end

    # "/list@MyBot Recipes" -> ["/list", "Recipes"]. Returns nil for normal text.
    def parse_command(text)
      return unless text.start_with?("/")

      command, args = text.split(/\s+/, 2)
      [command.split("@").first.downcase, args.to_s.strip]
    end

    def run_command(chat_id, user_id, command, args)
      case command
      when "/start", "/help" then reply(chat_id, HELP)
      when "/ai" then reply(chat_id, "AI: #{@categorizer.name} (#{@categorizer.model})")
      when "/who" then reply(chat_id, "Who uses this bot:\n#{@users.allowed_names.map { |name| "• #{name}" }.join("\n")}")
      when "/categories", "/recent", "/list", "/search"
        scope, args = Scope.parse(args, users: @users, user_id: user_id)
        show(chat_id, user_id, command, args, scope)
      when "/refresh"
        items = @store.all
        @taxonomy.reload(Taxonomy.pairs(items))
        @users.learn(items)
        reply(chat_id, "Reloaded: #{@taxonomy.size} categories.")
      else reply(chat_id, "I don't know that command. Try /help")
      end
    end

    # --- Saving links ----------------------------------------------------------

    def handle_text(chat_id, message, text)
      found = LinkExtractor.extract(text, message.entities || message.caption_entities)
      if found.urls.any?
        found.urls.each { |url| save_link(chat_id, message.from.id, url, found.note) }
        return
      end

      # No link in the message: maybe it is the answer to our question.
      url = link_from_question(message) || @pending[chat_id]
      return reply(chat_id, "Send me a link to save. /help shows what I can do.") if url.nil? || found.note.empty?

      @pending.delete(chat_id) if @pending[chat_id] == url
      save_link(chat_id, message.from.id, url, found.note)
    end

    # Our question contains the link. When the user replies to it, we read the link
    # from there. This also works after a restart, when @pending is empty again.
    def link_from_question(message)
      question = message.reply_to_message
      return unless question&.text&.start_with?(QUESTION)

      LinkExtractor.extract(question.text, question.entities).urls.first
    end

    def save_link(chat_id, user_id, url, note)
      @api.send_chat_action(chat_id: chat_id, action: "typing")
      info = @metadata.fetch(url)
      return ask_for_note(chat_id, url) if info.empty? && note.empty?

      result = classify(info, note)
      category, subcategory = existing_names(result[:category], result[:subcategory])
      page_id = @store.save(title: result[:title], url: url, category: category, subcategory: subcategory,
                            platform: info.platform, summary: result[:summary], tags: result[:tags],
                            thumbnail: info.thumbnail, note: note,
                            saved_by: @users.name(user_id), saved_by_id: user_id)
      @taxonomy.add(category, subcategory)

      lines = ["Saved: #{category} > #{subcategory}", result[:summary]]
      lines << "(Not sure about this one. You can change it in Notion.)" if result[:confidence] == "low"
      reply(chat_id, lines.join("\n"), entities: DeleteButtons.saved_link(page_id),
                                       reply_markup: DeleteButtons.for_saved(page_id))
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

    # --- Deleting links --------------------------------------------------------

    def handle_button(query)
      stop_button_animation(query)
      return unless @users.allowed?(query.from.id)

      chat_id = query.message.chat.id
      message_id = query.message.message_id
      action, page_id = DeleteButtons.parse(query.data)
      case action
      when "ask" then ask_to_delete(chat_id, query.from.id, page_id)
      when "yes" then delete(chat_id, message_id, query.from.id, page_id)
      when "no" then edit(chat_id, message_id, "Not deleted.")
      end
    end

    # /delete as a reply to a "Saved" message.
    def ask_to_delete_reply(chat_id, message)
      page_id = DeleteButtons.page_id_from(message.reply_to_message)
      return ask_to_delete(chat_id, message.from.id, page_id) if page_id

      reply(chat_id, "Reply with /delete to one of my \"Saved\" messages. For older links, use the 🗑 buttons under /recent mine or /search.")
    end

    def ask_to_delete(chat_id, user_id, page_id)
      item = @store.find(page_id)
      return reply(chat_id, ALREADY_DELETED) unless item
      return reply(chat_id, not_yours(item)) unless item.saved_by_id == user_id

      reply(chat_id, "Delete \"#{short_title(item)}\"?", reply_markup: DeleteButtons.confirm(page_id))
    end

    # We check the owner again: in a group, somebody else can press "Yes".
    def delete(chat_id, message_id, user_id, page_id)
      item = @store.find(page_id)
      return edit(chat_id, message_id, ALREADY_DELETED) unless item
      return reply(chat_id, not_yours(item)) unless item.saved_by_id == user_id

      @store.trash(page_id)
      @taxonomy.remove(item.category, item.subcategory)
      edit(chat_id, message_id, "Deleted \"#{short_title(item)}\".\nYou can restore it from the Trash in Notion for 30 days.")
    end

    def not_yours(item) = "Only #{@users.name(item.saved_by_id)} can delete this link. You can delete only your own links."

    def short_title(item) = (item.title.empty? ? item.url.to_s : item.title)[0, 100]

    # Without an answer Telegram shows a waiting animation on the button. Telegram
    # refuses late answers (for example after a restart); that does no harm.
    def stop_button_animation(query)
      @api.answer_callback_query(callback_query_id: query.id)
    rescue Telegram::Bot::Exceptions::ResponseError, Faraday::Error => e
      @logger.warn("Could not answer a button (#{e.class})")
    end

    # Replaces the text of one of our messages and removes its buttons.
    def edit(chat_id, message_id, text)
      @api.edit_message_text(chat_id: chat_id, message_id: message_id, text: text)
    rescue Telegram::Bot::Exceptions::ResponseError, Faraday::Error => e
      @logger.error("Could not edit a message (#{e.class})")
    end

    # --- Showing links ---------------------------------------------------------

    def show(chat_id, user_id, command, args, scope)
      case command
      when "/categories" then reply(chat_id, categories_text(scope))
      when "/recent" then reply_items(chat_id, user_id, "Latest links", scope, @store.latest(user_id: scope.user_id))
      when "/list" then list(chat_id, user_id, args, scope)
      when "/search" then search(chat_id, user_id, args, scope)
      end
    end

    def categories_text(scope)
      return "Nothing saved yet. Send me a link!" if @taxonomy.empty?

      # The tree in memory counts everyone's links. For one person we count again.
      taxonomy = scope.user_id ? Taxonomy.from_items(@store.all(user_id: scope.user_id)) : @taxonomy
      return "Categories (#{scope.label}): nothing found." if taxonomy.empty?

      groups = taxonomy.to_h.map do |category, subs|
        ["#{category} (#{subs.values.sum})", *subs.map { |name, count| "  - #{name} (#{count})" }].join("\n")
      end
      ["Categories (#{scope.label})", *groups].join("\n\n")
    end

    def list(chat_id, user_id, args, scope)
      return reply(chat_id, "Usage: /list <Category> [Sub-category] [mine or @Name]") if args.empty?

      category, rest = @taxonomy.split_query(args)
      return reply(chat_id, "No category \"#{args}\". See /categories") unless category

      if rest.empty?
        return reply_items(chat_id, user_id, category, scope, @store.in_category(category, user_id: scope.user_id))
      end

      subcategory = @taxonomy.find_subcategory(category, rest)
      return reply(chat_id, "No sub-category \"#{rest}\" in #{category}. See /categories") unless subcategory

      reply_items(chat_id, user_id, "#{category} > #{subcategory}", scope,
                  @store.in_category(category, subcategory, user_id: scope.user_id))
    end

    def search(chat_id, user_id, word, scope)
      return reply(chat_id, "Usage: /search <word> [mine or @Name]") if word.empty?

      reply_items(chat_id, user_id, "Results for \"#{word}\"", scope, @store.search(word, user_id: scope.user_id))
    end

    def reply_items(chat_id, user_id, title, scope, items)
      heading = "#{title} (#{scope.label})"
      return reply(chat_id, "#{heading}: nothing found.") if items.empty?

      lines = items.map.with_index(1) do |item, number|
        "#{number}. #{item.title} — #{@users.name(item.saved_by_id)}\n#{item.category} > #{item.subcategory}\n#{item.url}"
      end
      # Delete buttons only for the user's own links.
      own = items.each.with_index(1).select { |item, _number| item.saved_by_id == user_id }
      buttons = DeleteButtons.for_list(own.to_h { |item, number| [number, item.id] })
      reply(chat_id, "#{heading}\n\n#{lines.join("\n\n")}", reply_markup: buttons)
    end

    # Plain text, cut into parts when it is longer than Telegram allows.
    # entities (links) belong to the first part, the buttons go under the last one.
    def reply(chat_id, text, entities: nil, reply_markup: nil)
      parts = text.scan(/.{1,#{MESSAGE_LIMIT}}(?:\n|\z)|.{1,#{MESSAGE_LIMIT}}/m)
      parts.each.with_index(1) do |part, number|
        options = { entities: (entities if number == 1), reply_markup: (reply_markup if number == parts.size) }.compact
        @api.send_message(chat_id: chat_id, text: part, link_preview_options: { is_disabled: true }, **options)
      end
    rescue Telegram::Bot::Exceptions::ResponseError, Faraday::Error => e
      @logger.error("Could not send a reply (#{e.class})")
    end
  end
end
