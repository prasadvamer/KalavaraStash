require "set"
require_relative "bottom_keyboard"
require_relative "../brain/brain_actions"
require_relative "browser"
require_relative "../categorizer/categorizer"
require_relative "delete_buttons"
require_relative "fix_actions"
require_relative "../links/link_extractor"
require_relative "../links/plain_text"
require_relative "../log"
require_relative "../notion/notion_store"
require_relative "../revisits/revisit_actions"
require_relative "scope"
require_relative "sort_actions"
require_relative "../status/last_error"
require_relative "../status/status"
require_relative "../categorizer/taxonomy"
require_relative "../users"

module KalavaraStash
  # Decides what to do with each Telegram message and each pressed button.
  class MessageHandler
    include RevisitActions
    include FixActions
    include BrainActions
    include SortActions

    # What we want to receive from Telegram.
    UPDATES = %w[message callback_query].freeze

    # The words in %{...} depend on tailored mode, see HELP and #help.
    HELP_TEMPLATE = <<~TEXT.freeze
      %{title}

      Send me a link (Instagram, YouTube or any website) or a text, and I will categorise it and save it to Notion. You can add a short note in the same message as a link.

      You can revisit a link later: choose a day under the "Saved" message, or write "revisit 3d" next to the link or text. I send it to you at 10:00 (Japan time), and again at 18:00 if you did not press Done.

      Did I get it wrong? Tap ✏️ Fix under the "Saved" message and tell me what to change.

      Everything below works for links and for texts.

      Use the buttons at the bottom:
      🕒 Recent - the latest links
      🗂 Categories - tap through the category tree to the links
      🔍 Search - I ask for a word
      %{choice} ● marks your choice.

      You can also type commands. They open the same pages:
      🗂 /categories - all categories
      🗂 /categories Food - open one category, or a deeper one: /categories AI Agents
      🕒 /recent - the latest links
      🔍 /search <word> - search titles, summaries and notes
      ⏰ /revisits - the links you want to revisit
      👀 /unwatched - links you did not mark as done yet, by category: /unwatched Movies. Tap ✅ under a list to mark a link as done
      ✅ /watched - links you marked as done
      🗑 /delete - reply with this to a "Saved" message to delete that link
      🙋 /who - who uses this bot
      🔁 /reclassify - sort saved links again, all or one category: /reclassify Food
      🔄 /refresh - reload categories after you edit Notion
      🤖 /ai - do the AI, web search and Notion work, and how much is used
      🆔 /myid - your Telegram user id
      ❓ /help - this message

      Add "mine", "%{all}" or @Name to /categories, /recent, /search, /unwatched and /watched to choose whose links you see:
      /categories Food mine
      /search pasta @%{name}

      Under a list, ⏰ sets a revisit for your own link and 📌 for the link of %{other}. Only you get it.

      The 🗑 buttons delete a link. You can delete only your own links. They go to the Trash in Notion, where you can restore them for 30 days. Send /refresh after you restore one.

      %{sharing}
    TEXT

    HELP = format(HELP_TEMPLATE, title: "KalavaraStash", all: "all", name: "PersonB", other: "somebody else",
                                 choice: "👥 All or 👤 Mine - everyone's links, or only yours.",
                                 sharing: "Everyone shares the same categories.").freeze

    # For the menu button of Telegram. Each description starts with an icon, the same one
    # as in HELP and on the bottom keyboard.
    COMMANDS = {
      "start" => "🚀 Show buttons and help",
      "recent" => "🕒 Latest links",
      "categories" => "🗂 Browse categories",
      "search" => "🔍 Search saved links",
      "revisits" => "⏰ Links to revisit",
      "unwatched" => "👀 Links not done yet",
      "watched" => "✅ Links marked as done",
      "delete" => "🗑 Delete the link you reply to",
      "who" => "🙋 Who uses this bot",
      "ai" => "🤖 Status of the AI and services",
      "reclassify" => "🔁 Sort saved links again",
      "refresh" => "🔄 Reload after editing Notion",
      "myid" => "🆔 Your Telegram user id",
      "help" => "❓ How to use this bot"
    }.freeze

    OLD_MENU = "This menu is old. Tap #{BottomKeyboard::CATEGORIES} again. If that does not help, send /refresh.".freeze
    QUESTION = "What is this about? Send a few words.".freeze
    NOTHING_TO_SAVE = "Send me a link or a text to save. /help shows what I can do.".freeze
    OLD_KEYBOARD = "This button is old. Here are the new ones.".freeze
    ALREADY_DELETED = "This link is already deleted.".freeze
    # The parts of the AI's answer that go to Notion. The path is added separately.
    ANSWER_FIELDS = %i[title summary tags subject topics year place action key_facts].freeze
    MESSAGE_LIMIT = 4000 # Telegram allows 4096 characters

    # revisits: a RevisitStore, or nil when revisits are not set up.
    # brain: a Brain, or nil when it is not set up.
    # web_search: a WebSearch, or nil when it is turned off or has no key.
    # last_error: the LastError that /ai shows. The AI, the web search and Notion write it.
    # background: runs a block in another thread. The tests run it at once.
    # pause: waits some seconds. The tests do not wait.
    # test_revisit_minutes: when a test revisit comes, or nil to hide its button.
    def initialize(api:, store:, taxonomy:, metadata:, categorizer:, users:, logger:,
                   revisits: nil, test_revisit_minutes: nil, clock: -> { Time.now },
                   brain: nil, web_search: nil, last_error: LastError.new,
                   background: ->(&work) { Thread.new(&work) }, pause: ->(seconds) { sleep(seconds) })
      @api = api
      @store = store
      @taxonomy = taxonomy
      @metadata = metadata
      @categorizer = categorizer
      @users = users
      @logger = logger
      @revisits = revisits
      @test_revisit_minutes = test_revisit_minutes
      @clock = clock
      @brain = brain
      @web_search = web_search
      @status = Status.new(categorizer: categorizer, store: store, web_search: web_search, last_error: last_error,
                           logger: logger, clock: clock)
      @background = background
      @pause = pause
      @sorting = false # true while saved links are sorted again
      @learning = Mutex.new # one guide at a time
      @suggested = Set.new # changes of the tree that we already asked about
      @browser = Browser.new(store: store, taxonomy: taxonomy, users: users, revisits: revisits)
      @pending = {} # chat id => link that still needs a note from the user
      @searching = {} # chat id => whose links to search, after we asked for a word
      @asked_date = {} # [chat id, user id] => link that gets a revisit, after "Custom"
      @fixing = {} # [chat id, user id] => link that the user wants to correct
      @early_dates = {} # [user id, link] => revisit date, while the link needs a note
      @chosen = {} # user id => whose links this user wants to see (a user id), nothing for all
    end

    # Fills the menu button of Telegram. Call it once at the start.
    def publish_commands
      commands = COMMANDS.map { |command, description| { command: command, description: description } }
      @api.set_my_commands(commands: commands)
    rescue Telegram::Bot::Exceptions::ResponseError, Faraday::Error => e
      @logger.warn("Could not set the command menu (#{e.class})")
    end

    # update: a message or a pressed button (Telegram calls it "callback query")
    def handle(update)
      case update
      when Telegram::Bot::Types::Message
        return unless update.from

        log_message(update)
        report_errors(update.chat.id, "a message from #{who(update.from)}") { handle_message(update) }
      when Telegram::Bot::Types::CallbackQuery
        return unless update.message

        @logger.debug("← Button from #{who(update.from)}: #{Log.preview(update.data)}")
        report_errors(update.message.chat.id, "a button from #{who(update.from)}") { handle_button(update) }
      end
    end

    private

    # "PersonA (111)". Ids and first names are fine in the log, tokens and whole messages are not.
    def who(user) = "#{user.first_name} (#{user.id})"

    def log_message(message)
      return unless @logger.debug?

      text = message.text || message.caption
      kind = if text.to_s.start_with?("/") then "command"
             elsif message.text then "text"
             elsif message.photo then "photo"
             elsif message.video then "video"
             else "message"
             end
      kind += " with caption" if message.caption
      chat = message.chat.type == "private" ? "" : " in #{message.chat.type} chat #{message.chat.id}"
      preview = text ? ": #{Log.preview(text)}" : ""
      @logger.debug("← #{kind.capitalize} from #{who(message.from)}#{chat}#{preview}")
    end

    def handle_message(message)
      chat_id = message.chat.id
      text = message.text || message.caption || "" # a photo has a caption, not a text
      command, args = parse_command(text)

      # /myid works for everybody, so that you can find your id during setup.
      return reply(chat_id, "Your Telegram user id: #{message.from.id}") if command == "/myid"

      # Everybody else stops here: no AI call, no Notion call.
      unless @users.allowed?(message.from.id)
        @logger.info("Refused #{who(message.from)}: not in ALLOWED_USER_IDS")
        return reply(chat_id, "Sorry, KalavaraStash is a private bot.")
      end

      @users.seen(message.from.id, message.from.first_name)
      # Only the very next message can be the word to search for.
      search_options = @searching.delete(chat_id)
      asked_date = @asked_date.delete([chat_id, message.from.id])
      fixing = @fixing.delete([chat_id, message.from.id])
      return ask_to_delete_reply(chat_id, message) if command == "/delete"
      return run_command(chat_id, message.from.id, command, args) if command
      return press_bottom_button(chat_id, message.from.id, text) if BottomKeyboard::PAGES.include?(text)

      scopes = BottomKeyboard.scopes(message.from.id, @users, chosen_scope(message.from.id))
      return choose_scope(chat_id, message.from.id, scopes[text]) if scopes.key?(text)
      return if asked_date && answer_date(chat_id, message, text, asked_date)
      return if fixing && answer_fix(chat_id, message, text, fixing)

      handle_text(chat_id, message, text, search_options)
    end

    # context: what we were doing, for the log ("a message from PersonA (111)")
    def report_errors(chat_id, context)
      yield
    rescue Scope::Error => e
      @logger.debug("Could not read the scope: #{e.message}")
      reply(chat_id, e.message)
    rescue NotionStore::Error => e
      @logger.error("Notion error while handling #{context}: #{e.message}")
      reply(chat_id, "Notion problem: #{e.message}")
    rescue StandardError => e
      # Log only the class and place: the message of some errors contains the bot token.
      @logger.error("#{e.class} while handling #{context}, at #{e.backtrace&.first}")
      Log.our_lines(e).drop(1).each { |line| @logger.debug("    from #{line}") }
      reply(chat_id, "Something went wrong. Please try again.")
    end

    # "/categories@MyBot Food" -> ["/categories", "Food"]. Returns nil for normal text.
    def parse_command(text)
      return unless text.start_with?("/")

      command, args = text.split(/\s+/, 2)
      [command.split("@").first.downcase, args.to_s.strip]
    end

    def run_command(chat_id, user_id, command, args)
      case command
      when "/start" then reply(chat_id, "#{greeting(user_id)}#{help(user_id)}")
      when "/help" then reply(chat_id, help(user_id))
      when "/ai"
        @api.send_chat_action(chat_id: chat_id, action: "typing") # the checks need a moment
        reply(chat_id, @status.text)
      when "/who"
        names = @users.allowed_names
        heading = @users.tailored? ? "This bot is just for you #{@users.two? ? 'two' : names.size}:" : "Who uses this bot:"
        reply(chat_id, [heading, *names.map { |name| "• #{name}" }].join("\n"))
      when "/categories", "/recent", "/search", "/unwatched", "/watched" then show(chat_id, user_id, command, args)
      when "/revisits", "/reminders" then show_revisits(chat_id, user_id)
      when "/reclassify" then ask_to_sort(chat_id, args)
      when "/refresh"
        items = @store.all
        @taxonomy.reload(items.map(&:path))
        @users.learn(items)
        @brain&.reload
        @logger.info("Reloaded from Notion: #{items.size} links, #{@taxonomy.size} categories")
        reply(chat_id, "Reloaded: #{@taxonomy.size} categories#{", #{@brain.guides.size} guides and #{@brain.rules.size} rules" if @brain}.")
      else reply(chat_id, "I don't know that command. Try /help")
      end
    end

    def help(user_id)
      return HELP unless @users.tailored?

      others = @users.other_names(user_id)
      names = @users.allowed_names.map { |name| "👤 #{name}" }
      choice = if @users.two? then "#{names.join(' and ')} - tap a name to turn their links on or off. With both off, you see both."
               else "#{Users.join([BottomKeyboard.all_label(@users), *names], 'or')} - whose links you see."
               end
      format(HELP_TEMPLATE, title: "KalavaraStash for #{@users.all_names}", all: @users.two? ? "both" : "all",
                            name: others.first, other: Users.join(others, "or"),
                            choice: choice,
                            sharing: "#{Users.join(['You', *others], 'and')} share the same categories.")
    end

    def greeting(user_id) = ("Hi #{@users.name(user_id)}! 👋\n\n" if @users.tailored?)

    # --- Saving links and texts ------------------------------------------------

    # search_options: set when we have just asked for a word to search.
    def handle_text(chat_id, message, text, search_options)
      found = LinkExtractor.extract(text, message.entities || message.caption_entities)
      note, due = split_note(found.note)
      if found.urls.any?
        @logger.debug("Found #{found.urls.size} link(s)#{note.empty? ? '' : ", note #{Log.preview(note, 40)}"}#{", revisit #{due}" if due}")
        found.urls.each { |url| save_link(chat_id, message.from.id, url, note, due) }
        return
      end

      # No link in the message: maybe it is the answer to one of our questions.
      url = link_from_question(message)
      return search(chat_id, found.note, search_options) if search_options && url.nil? && !found.note.empty?

      url ||= @pending[chat_id]
      return save_text(chat_id, message, found.note, note, due) if url.nil?
      return reply(chat_id, NOTHING_TO_SAVE) if found.note.empty?

      @logger.debug("Note for the link I asked about: #{Log.preview(url, 80)}")

      @pending.delete(chat_id) if @pending[chat_id] == url
      save_link(chat_id, message.from.id, url, note, due)
    end

    # A message without a link is saved itself.
    # line: the message in one line. note, due: the same without a revisit, and its day.
    def save_text(chat_id, message, line, note, due)
      # Photos and files are not saved, so their caption alone is not worth much.
      return reply(chat_id, NOTHING_TO_SAVE) if message.text.nil? || note.empty?
      return reply(chat_id, OLD_KEYBOARD) if BottomKeyboard.old_label?(message.text)

      text = note == line ? message.text.strip : note # with its line breaks, when nothing was cut out
      @logger.debug("No link in the message: saving the text")
      @api.send_chat_action(chat_id: chat_id, action: "typing")
      save_item(chat_id, message.from.id, PlainText.info(text), text, due)
    end

    # Our question contains the link. When the user replies to it, we read the link
    # from there. This also works after a restart, when @pending is empty again.
    def link_from_question(message)
      question = message.reply_to_message
      return unless question&.text&.start_with?(QUESTION)

      LinkExtractor.extract(question.text, question.entities).urls.first
    end

    # due: the day of the revisit, when the message contains one.
    def save_link(chat_id, user_id, url, note, due)
      due ||= @early_dates.delete([user_id, url])
      @api.send_chat_action(chat_id: chat_id, action: "typing")
      start = Log.clock
      info = @metadata.fetch(url)
      log_link_info(url, info, start)
      if info.empty? && note.empty?
        @early_dates[[user_id, url]] = due if due
        @logger.debug("Nothing to categorise yet: asking for a note")
        return ask_for_note(chat_id, url)
      end

      save_item(chat_id, user_id, info, note, due, url: url)
    end

    # url: nil for a text. Then the note is the whole text.
    def save_item(chat_id, user_id, info, note, due, url: nil)
      result = classify(info, url ? note : "")
      result = result.merge(title: PlainText.title(note)) unless url
      path = place_for(result[:path])
      place = Taxonomy.text(path)
      @logger.debug("Category: #{place} (the AI wrote #{Taxonomy.text(result[:path])})") if path != result[:path]
      start = Log.clock
      page_id = @store.save(**result.slice(*ANSWER_FIELDS), url: url, path: path,
                            platform: info.platform, thumbnail: info.thumbnail, note: note,
                            saved_by: @users.name(user_id), saved_by_id: user_id)
      @logger.info("Saved to Notion in #{Log.since(start)}: #{place}, " \
                   "#{Log.preview(result[:title], 50)} (page #{page_id})")
      @taxonomy.add(path)
      revisit = set_revisit_for_new_link(user_id, page_id, result[:title], due)
      @logger.debug("Revisit: #{revisit}") if revisit

      lines = ["Saved: #{place}", result[:summary]]
      lines << "(Not sure about this one. Tap ✏️ Fix to correct me.)" if result[:confidence] == "low"
      lines << "⏰ Revisit: #{RevisitSchedule.describe(revisit, now)}" if revisit
      lines << "(I could not set the revisit. Please choose a day below.)" if due && !revisit
      reply(chat_id, lines.join("\n"), entities: DeleteButtons.saved_link(page_id),
                                       reply_markup: saved_buttons(page_id, revisit))
      learn_in_background(chat_id, path, result)
    end

    def ask_for_note(chat_id, url)
      @pending[chat_id] = url
      # In a group, force_reply makes sure that the answer reaches us. In a private chat
      # it could hide the buttons at the bottom, and we get every message anyway.
      reply(chat_id, "#{QUESTION}\n#{url}",
            reply_markup: bottom_keyboard(chat_id) || { force_reply: true, input_field_placeholder: "A few words" })
    end

    def log_link_info(url, info, start)
      return unless @logger.debug?

      return @logger.debug("Link info for #{Log.preview(url, 80)}: nothing found (#{Log.since(start)})") if info.empty?

      details = { "title" => info.title, "author" => info.author, "description" => info.description }
                .reject { |_name, value| value.to_s.empty? }
                .map { |name, value| "#{name} #{Log.preview(value, 50)}" }
      @logger.debug("Link info for #{Log.preview(url, 80)} (#{Log.since(start)}): #{info.platform}, #{details.join(', ')}")
    end

    # When the AI has no answer we still save the link, so nothing gets lost.
    def classify(info, note)
      start = Log.clock
      @logger.debug("Asking #{@categorizer.name} (#{@categorizer.model}), #{@taxonomy.size} known categories")
      result = categorize_with_search(info, note: note, categories: @taxonomy.for_ai, brain: knowledge_for(info, note))
      @logger.debug("AI answer in #{Log.since(start)}: #{Taxonomy.text(result[:path])}, " \
                    "confidence #{result[:confidence]}, title #{Log.preview(result[:title], 50)}, " \
                    "tags #{Array(result[:tags]).first(5).join(', ')}")
      result
    rescue Categorizer::Error => e
      @logger.error("AI failed after #{Log.since(start)}, saving to #{Taxonomy::UNSORTED}: #{e.message}")
      title = [info.title, info.description, note, info.text].find { |text| !text.to_s.empty? }
      { title: title[0, 100], path: [Taxonomy::UNSORTED, Taxonomy::TO_REVIEW],
        summary: "#{e.message} Saved without a category.", tags: [], confidence: "high" }
    end

    # The AI says in its first answer if a web search would help. Only then we search and ask
    # it once more. When one of these fails, the first answer is good enough.
    def categorize_with_search(info, **options)
      return @categorizer.categorize(info, **options) unless @web_search

      answer = @categorizer.categorize(info, **options, lookup: true)
      query = answer[:search_query] || topic_of_unclear_link(info, answer)
      unless query
        @logger.debug("Web search: skipped, the AI did not need it (confidence #{answer[:confidence]})")
        return answer
      end

      start = Log.clock
      results = @web_search.search(query)
      @logger.debug("Web search: #{Log.preview(query)}, #{results.size} results in #{Log.since(start)}#{', keeping the first answer' if results.empty?}")
      return answer if results.empty?

      begin
        @categorizer.categorize(info, **options, findings: { query: query, results: results })
      rescue Categorizer::Error => e
        @logger.warn("No second answer after the web search: #{e.message}")
        answer
      end
    end

    # When the AI is not sure about a link but has no words for a search, we search for what
    # the page says. Never for a text or a note of the user: they can be private.
    def topic_of_unclear_link(info, answer)
      return if answer[:confidence] != "low" || info.platform == PlainText::PLATFORM

      words = [info.title, info.description].compact.join(" ").gsub(/[#@]\S+/, " ").split.join(" ")
      words[0, 150] unless words.empty?
    end

    # Turns the names from the AI into a path for Notion, with the spelling that exists.
    # Returns an empty path for empty names.
    def clean_path(names)
      path = names.map { |name| one_name(name) }.reject(&:empty?).first(Taxonomy::MAX_LEVELS)
      # "AI > AI" is only one level.
      path = path.each_with_object([]) { |name, kept| kept << name unless kept.any? && Taxonomy.same?(kept.last, name) }
      @taxonomy.resolve(path)
    end

    # Every saved link needs at least a main category.
    def place_for(names) = clean_path(names).then { |path| path.empty? ? ["Other"] : path }

    # One level of a path: no commas (for Notion) and no ">" (we use it between the levels).
    def one_name(name) = NotionStore.option_name(name.to_s.gsub(/[\s>]+/, " "))

    # --- Pressed buttons and deleting links --------------------------------------------------------

    def handle_button(query)
      stop_button_animation(query)
      return unless @users.allowed?(query.from.id)

      chat_id = query.message.chat.id
      message_id = query.message.message_id
      return if query.data == "none" # the person who is already selected

      revisit_button = RevisitButtons.parse(query.data)
      return press_revisit_button(query, *revisit_button) if revisit_button

      watched = RevisitButtons.parse_unwatched(query.data)
      return press_watched_button(query, *watched) if watched

      change = ChangeButtons.parse(query.data)
      return press_change_button(query, change) if change

      sort = SortActions.parse(query.data)
      return press_sort_button(query, sort) if sort

      fix_id = FixButton.parse(query.data)
      return ask_for_correction(chat_id, query.from.id, fix_id) if fix_id

      action, page_id = DeleteButtons.parse(query.data)
      case action
      when "ask" then ask_to_delete(chat_id, query.from.id, page_id)
      when "yes" then delete(chat_id, message_id, query.from.id, page_id)
      when "no" then edit(chat_id, message_id, "Not deleted.")
      else open_page(chat_id, query)
      end
    end

    def open_page(chat_id, query)
      # Telegram sends very old messages without their text.
      text = query.message.text if query.message.respond_to?(:text)
      view = @browser.open(query.data, viewer: query.from.id, text: text)
      view ? show_page(chat_id, view, message_id: query.message.message_id) : reply(chat_id, OLD_MENU)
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

      remove_revisit(user_id, page_id) if @revisits # first: Notion hides the relation to a deleted link
      @store.trash(page_id)
      @taxonomy.remove(item.path)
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

    # Replaces the text and the buttons of one of our messages.
    def edit(chat_id, message_id, text, reply_markup: nil)
      options = { reply_markup: reply_markup }.compact
      @api.edit_message_text(chat_id: chat_id, message_id: message_id, text: text,
                             link_preview_options: { is_disabled: true }, **options)
      @logger.debug("→ Edited message #{message_id}: #{Log.preview(text)}")
    rescue Telegram::Bot::Exceptions::ResponseError, Faraday::Error => e
      @logger.error("Could not edit a message (#{e.class})")
    end

    # --- Showing links ---------------------------------------------------------

    # A typed command and the button for it both end here, so they look the same.
    # A typed "mine" or "@Name" counts for this page only, not for the next ones.
    def show(chat_id, user_id, command, args)
      whose, args = Scope.parse(args, users: @users, user_id: user_id, default: chosen_scope(user_id))
      options = { user_id: whose, viewer: user_id }
      case command
      when "/categories" then categories(chat_id, args, options)
      when "/unwatched", "/watched"
        return reply(chat_id, NOT_SET_UP) unless @revisits

        categories(chat_id, args, { **options, seen: command == "/watched" ? "w" : "u" })
      when "/recent" then show_page(chat_id, @browser.recent(**options))
      when "/search" then search(chat_id, args, options)
      end
    end

    # A button at the bottom of the chat.
    def press_bottom_button(chat_id, user_id, label)
      case label
      when BottomKeyboard::HELP then reply(chat_id, help(user_id))
      when BottomKeyboard::RECENT then show(chat_id, user_id, "/recent", "")
      when BottomKeyboard::SEARCH then show(chat_id, user_id, "/search", "")
      when BottomKeyboard::CATEGORIES then show(chat_id, user_id, "/categories", "")
      end
    end

    # The reply also brings the keyboard with the dot in the right place.
    # whose: a user id, or nil for all
    def choose_scope(chat_id, user_id, whose)
      word = chosen_scope(user_id) == whose ? "Already" : "Now"
      @chosen[user_id] = whose
      text = if whose.nil? then "👥 #{word} showing #{all_links}."
             elsif whose == user_id then "👤 #{word} showing only your links."
             else "👤 #{word} showing only links from #{@users.name(whose)}."
             end
      reply(chat_id, text)
    end

    def all_links
      return "everyone's links" unless @users.tailored?

      "links from #{@users.two? ? 'both' : 'all'} of you"
    end

    # nil = everyone
    def chosen_scope(user_id) = @chosen[user_id]

    # args: nothing, or the names of a branch such as "AI Agents"
    def categories(chat_id, args, options)
      return show_page(chat_id, @browser.categories(**options)) if args.empty?

      path, rest = @taxonomy.split_query(args)
      return show_page(chat_id, @browser.categories(**options), note: "No category \"#{args}\".") unless path

      note = "No sub-category \"#{rest}\" in #{Taxonomy.text(path)}." unless rest.empty?
      show_page(chat_id, @browser.branch(path, **options), note: note)
    end

    def search(chat_id, word, options)
      if word.empty?
        @searching[chat_id] = options
        return reply(chat_id, "What should I search for?")
      end

      show_page(chat_id, @browser.search(word.split.join(" ")[0, 100], **options))
    end

    # message_id: the message to replace. Without it we send a new one.
    # note: a line above the page
    def show_page(chat_id, view, message_id: nil, note: nil)
      text = [note, view.text].compact.join("\n\n")
      buttons = { inline_keyboard: view.rows } if view.rows.any?
      return reply(chat_id, text, reply_markup: buttons) if message_id.nil? || text.size > MESSAGE_LIMIT

      edit(chat_id, message_id, text, reply_markup: buttons)
    end

    # --- Sending ---------------------------------------------------------------

    # Plain text, cut into parts when it is longer than Telegram allows.
    # entities (links) belong to the first part, the buttons go under the last one.
    # A message without its own buttons brings the bottom keyboard up to date.
    def reply(chat_id, text, entities: nil, reply_markup: nil)
      reply_markup ||= bottom_keyboard(chat_id)
      parts = text.scan(/.{1,#{MESSAGE_LIMIT}}(?:\n|\z)|.{1,#{MESSAGE_LIMIT}}/m)
      parts.each.with_index(1) do |part, number|
        options = { entities: (entities if number == 1), reply_markup: (reply_markup if number == parts.size) }.compact
        @api.send_message(chat_id: chat_id, text: part, link_preview_options: { is_disabled: true }, **options)
      end
      @logger.debug("→ Reply to #{chat_id}#{" in #{parts.size} parts" if parts.size > 1}: #{Log.preview(text)}")
    rescue Telegram::Bot::Exceptions::ResponseError, Faraday::Error => e
      @logger.error("Could not send a reply (#{e.class})")
    end

    # Only for private chats with allowed users. There the chat id is the user id.
    def bottom_keyboard(chat_id)
      BottomKeyboard.markup(users: @users, whose: chosen_scope(chat_id)) if @users.allowed?(chat_id)
    end
  end
end
