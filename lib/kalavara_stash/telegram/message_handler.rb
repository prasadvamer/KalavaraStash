require "set"
require_relative "bottom_keyboard"
require_relative "../brain/brain_actions"
require_relative "browser"
require_relative "button_lines"
require_relative "../categorizer/categorizer"
require_relative "check_actions"
require_relative "delete_buttons"
require_relative "fix_actions"
require_relative "link_actions"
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
require_relative "../features"
require_relative "../texts"
require_relative "../users"

module KalavaraStash
  # Decides what to do with each Telegram message and each pressed button.
  class MessageHandler
    include RevisitActions
    include CheckActions
    include FixActions
    include LinkActions
    include BrainActions
    include SortActions

    # What we want to receive from Telegram.
    UPDATES = %w[message callback_query].freeze

    # For the menu button of Telegram, in this order. The descriptions are in
    # config/message_formats.yml, under "commands".
    LEVELS_BELOW = %w[sub_domain area division focus].freeze # the first level is the domain
    COMMANDS = %w[start recent domains search revisits todo done delete ai review reclassify refresh myid help].freeze

    # { "start" => "🚀 Show buttons and help", ... }
    def self.menu = COMMANDS.to_h { |command| [command, Texts["commands.#{command}"]] }

    # The parts of the AI's answer that go to Notion. The path is added separately.
    ANSWER_FIELDS = %i[title summary tags subject topics year place action key_facts].freeze
    MESSAGE_LIMIT = 4000 # Telegram allows 4096 characters

    # revisits: a RevisitStore, or nil when revisits are not set up.
    # brain: a Brain, or nil when it is not set up.
    # web_search: a WebSearch, or nil when it is turned off or has no key.
    # web_search_modes: when to search, see Features#web_search_modes.
    # last_error: the LastError that /ai shows. The AI, the web search and Notion write it.
    # background: runs a block in another thread. The tests run it at once.
    # pause: waits some seconds. The tests do not wait.
    # test_revisit_minutes: when a test revisit comes, or nil to hide its button.
    # auto_delete: an AutoDelete, or nil when every message stays in the chat.
    # ai_limits: an AiLimits, or nil. Only for sorting saved links again.
    # button_lines: the ButtonLines, only used with auto_delete.
    def initialize(api:, store:, taxonomy:, metadata:, categorizer:, users:, logger:,
                   revisits: nil, test_revisit_minutes: nil, clock: -> { Time.now },
                   brain: nil, web_search: nil, web_search_modes: Features::DEFAULT_WEB_SEARCH, last_error: LastError.new,
                   auto_delete: nil, ai_limits: nil,
                   button_lines: ButtonLines.new,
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
      @web_search_modes = web_search_modes
      @status = Status.new(categorizer: categorizer, store: store, web_search: web_search, last_error: last_error,
                           logger: logger, clock: clock)
      @background = background
      @pause = pause
      @auto_delete = auto_delete
      @ai_limits = ai_limits
      @button_lines = button_lines
      @sorting = false # true while saved links are sorted again
      @learning = Mutex.new # one guide at a time
      @suggested = Set.new # changes of the tree that we already asked about
      @browser = Browser.new(store: store, taxonomy: taxonomy, users: users, revisits: revisits)
      @pending = {} # chat id => link that still needs a note from the user
      @searching = {} # chat id => whose links to search, after we asked for a word
      @asked_date = {} # [chat id, user id] => link that gets a revisit, after "Custom"
      @fixing = {} # [chat id, user id] => link that the user wants to correct
      @early_dates = {} # [user id, link] => revisit date, while the link needs a note
      @group = {} # user id => all links, the ones to do or the done ones, see BottomKeyboard::GROUPS
      @chosen = {} # user id => whose links this user wants to see (a user id), nothing for all
    end

    # Fills the menu button of Telegram. Call it once at the start.
    def publish_commands
      @menu_version = Texts.version
      commands = self.class.menu.map { |command, description| { command: command, description: description } }
      @api.set_my_commands(commands: commands)
    rescue Telegram::Bot::Exceptions::ResponseError, Faraday::Error => e
      @logger.warn("Could not set the command menu (#{e.class})")
    end

    # update: a message or a pressed button (Telegram calls it "callback query")
    def handle(update)
      publish_commands if @menu_version && @menu_version != Texts.version # the texts were edited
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
      return finish(message) { reply(chat_id, Texts["general.my_id", id: message.from.id], temporary: :list) } if command == "/myid"

      # Everybody else stops here: no AI call, no Notion call.
      unless @users.allowed?(message.from.id)
        @logger.info("Refused #{who(message.from)}: not in ALLOWED_USER_IDS")
        return reply(chat_id, Texts["general.private_bot"])
      end

      @users.seen(message.from.id, message.from.first_name)
      # Only the very next message can be the word to search for.
      search_options = @searching.delete(chat_id)
      asked_date = @asked_date.delete([chat_id, message.from.id])
      fixing = @fixing.delete([chat_id, message.from.id])
      return finish(message) { ask_to_delete_reply(chat_id, message) } if command == "/delete"
      return finish(message) { run_command(chat_id, message.from.id, command, args) } if command
      page = BottomKeyboard.page(text)
      return finish(message) { press_bottom_button(chat_id, message.from.id, page) } if page

      scopes = BottomKeyboard.scopes(message.from.id, @users, chosen_scope(message.from.id))
      return finish(message) { choose_scope(chat_id, message.from.id, scopes[text]) } if scopes.key?(text)
      group = BottomKeyboard.next_group(text)
      return finish(message, at_once: true) { choose_group(chat_id, message.from.id, group) } if group
      return if asked_date && answer_date(chat_id, message, text, asked_date)
      return if fixing && answer_fix(chat_id, message, text, fixing)

      handle_text(chat_id, message, text, search_options)
    end

    # Does the work for a command or a button at the bottom. The message of the user is
    # temporary too, but it stays when the work failed.
    # at_once: do not wait. A tap sends the label of the button, and that is the old choice: next
    # to the answer with the new choice it only confuses.
    def finish(message, at_once: false)
      yield
      return @auto_delete&.delete_now(message.chat.id, message.message_id) if at_once

      @auto_delete&.add(message.chat.id, message.message_id, :result)
    end

    # context: what we were doing, for the log ("a message from PersonA (111)")
    def report_errors(chat_id, context)
      yield
    rescue Scope::Error => e
      @logger.debug("Could not read the scope: #{e.message}")
      reply(chat_id, e.message, temporary: :error)
    rescue NotionStore::Error => e
      @logger.error("Notion error while handling #{context}: #{e.message}")
      reply(chat_id, Texts["general.notion_problem", problem: e.message], temporary: :error)
    rescue StandardError => e
      # Log only the class and place: the message of some errors contains the bot token.
      @logger.error("#{e.class} while handling #{context}, at #{e.backtrace&.first}")
      Log.our_lines(e).drop(1).each { |line| @logger.debug("    from #{line}") }
      reply(chat_id, Texts["general.error"], temporary: :error)
    end

    # "/domains@MyBot Food" -> ["/domains", "Food"]. Returns nil for normal text.
    def parse_command(text)
      return unless text.start_with?("/")

      command, args = text.split(/\s+/, 2)
      [command.split("@").first.downcase, args.to_s.strip]
    end

    def run_command(chat_id, user_id, command, args)
      case command
      when "/start" then reply_with_buttons(chat_id, start(user_id))
      when "/help" then reply(chat_id, help(user_id), temporary: :list)
      when "/ai"
        @api.send_chat_action(chat_id: chat_id, action: "typing") # the checks need a moment
        reply(chat_id, @status.text, temporary: :result)
      when "/domains", "/recent", "/search", "/todo", "/done" then show(chat_id, user_id, command, args)
      when "/categories" then show(chat_id, user_id, "/domains", args) # the older names of these commands
      when "/unwatched" then show(chat_id, user_id, "/todo", args)
      when "/watched" then show(chat_id, user_id, "/done", args)
      when "/revisits", "/reminders" then show_revisits(chat_id, user_id)
      when "/review" then show_review(chat_id)
      when "/reclassify" then ask_to_sort(chat_id, args)
      when "/refresh"
        items = @store.all
        @taxonomy.reload(items.map(&:path))
        @users.learn(items)
        @brain&.reload
        @brain&.report&.each { |level, line| @logger.public_send(level, line) }
        @logger.info("Reloaded from Notion: #{items.size} links, #{@taxonomy.size} domains")
        reply(chat_id, Texts["general.refreshed", categories: @taxonomy.size, guides: @brain&.guides&.size, rules: @brain&.rules&.size, prompt: @brain&.prompt_name], temporary: :result)
      else reply(chat_id, Texts["general.unknown_command"], temporary: :error)
      end
    end

    def help(user_id)
      unless @users.tailored?
        return Texts["help.message", title: Texts["help.title"], all: "all", name: Texts["help.example_name"],
                                     other: Texts["help.somebody_else"], groups: help_groups, revisits: help_revisits,
                                     choice: Texts["help.choice"], sharing: Texts["help.sharing"]]
      end

      others = @users.other_names(user_id)
      names = @users.allowed_names.map { |name| Texts["keyboard.person", name: name] }
      choice = if @users.two? then Texts["help.choice_two", names: Users.join(names, Texts["words.and"])]
               else Texts["help.choice_more", names: Users.join([BottomKeyboard.all_label(@users), *names], Texts["words.or"])]
               end
      Texts["help.message", title: Texts["help.title_tailored", names: @users.all_names], all: @users.two? ? "both" : "all",
                            name: others.first, other: Users.join(others, Texts["words.or"]), choice: choice, groups: help_groups,
                            revisits: help_revisits, sharing: Texts["help.sharing_tailored", names: Users.join([Texts["help.you"], *others], Texts["words.and"])]]
    end

    # The two buttons that are only there with revisits.
    def help_revisits = (Texts["help.revisits", button: Texts["keyboard.revisits"]] if @revisits)

    def help_groups
      Texts["help.groups", all: Texts["keyboard.show_all"], to_do: Texts["keyboard.to_do"], done: Texts["keyboard.done"]] if @revisits
    end

    def start(user_id) = Texts["help.start", name: (@users.name(user_id) if @users.tailored?), help: help(user_id)]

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
      return reply(chat_id, Texts["general.nothing_to_save"], temporary: :error) if found.note.empty?

      @logger.debug("Note for the link I asked about: #{Log.preview(url, 80)}")

      @pending.delete(chat_id) if @pending[chat_id] == url
      save_link(chat_id, message.from.id, url, note, due)
    end

    # A message without a link is saved itself.
    # line: the message in one line. note, due: the same without a revisit, and its day.
    def save_text(chat_id, message, line, note, due)
      # Photos and files are not saved, so their caption alone is not worth much.
      return reply(chat_id, Texts["general.nothing_to_save"], temporary: :error) if message.text.nil? || note.empty?
      return reply(chat_id, Texts["keyboard.old"]) if BottomKeyboard.old_label?(message.text)

      text = note == line ? message.text.strip : note # with its line breaks, when nothing was cut out
      @logger.debug("No link in the message: saving the text")
      @api.send_chat_action(chat_id: chat_id, action: "typing")
      save_item(chat_id, message.from.id, PlainText.info(text), text, due)
    end

    # Our question contains the link. When the user replies to it, we read the link
    # from there. This also works after a restart, when @pending is empty again.
    def link_from_question(message)
      question = message.reply_to_message
      return unless question&.text&.match?(Texts.pattern("saved.ask_about", last: :url))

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
        @logger.debug("No domain to find yet: asking for a note")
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
      @logger.debug("Domain: #{place} (the AI wrote #{Taxonomy.text(result[:path])})") if path != result[:path]
      start = Log.clock
      page_id = @store.save(**result.slice(*ANSWER_FIELDS), **decision(info, url ? note : "", result, path), url: url, path: path,
                            platform: info.platform, thumbnail: info.thumbnail, note: note,
                            saved_by: @users.name(user_id), saved_by_id: user_id)
      @logger.info("Saved to Notion in #{Log.since(start)}: #{place}, " \
                   "#{Log.preview(result[:title], 50)} (page #{page_id})")
      @taxonomy.add(path)
      revisit = set_revisit_for_new_link(user_id, page_id, result[:title], due)
      @logger.debug("Revisit: #{revisit}") if revisit

      text = Texts["saved.message", place: place, summary: result[:summary],
                                    not_sure: (Texts["saved.not_sure"] if result[:confidence] == "low"),
                                    revisit: (RevisitSchedule.describe(revisit, now) if revisit),
                                    revisit_failed: (Texts["saved.revisit_failed"] if due && !revisit)]
      reply(chat_id, text, entities: DeleteButtons.saved_link(page_id, text), reply_markup: saved_buttons(page_id, revisit))
      learn_in_background(chat_id, path, result)
    end

    # This question stays: it is the only place where the link is after a restart.
    def ask_for_note(chat_id, url)
      @pending[chat_id] = url
      # In a group, force_reply makes sure that the answer reaches us. In a private chat
      # it could hide the buttons at the bottom, and we get every message anyway.
      reply(chat_id, Texts["saved.ask_about", url: url],
            reply_markup: bottom_keyboard(chat_id) || { force_reply: true, input_field_placeholder: Texts["general.few_words"] })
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
      @logger.debug("Asking #{@categorizer.name} (#{@categorizer.model}), #{@taxonomy.size} known domains")
      result = categorize_with_search(info, note: note, categories: @taxonomy.for_ai, brain: knowledge_for(info, note), filing: @brain&.filing_prompt)
      @logger.debug("AI answer in #{Log.since(start)}: #{Taxonomy.text(result[:path])}, " \
                    "confidence #{result[:confidence]}, title #{Log.preview(result[:title], 50)}, " \
                    "tags #{Array(result[:tags]).first(5).join(', ')}")
      result
    rescue Categorizer::Error => e
      @logger.error("AI failed after #{Log.since(start)}, saving to #{Taxonomy::UNSORTED}: #{e.message}")
      title = [info.title, info.description, note, info.text].find { |text| !text.to_s.empty? }
      { title: title[0, 100], path: [Taxonomy::UNSORTED, Taxonomy::TO_REVIEW],
        summary: Texts["saved.without_ai", problem: e.message], tags: [], confidence: "high" }
    end

    # The AI says in its first answer if a web search would help. Only then we search and ask
    # it once more. When one of these fails, the first answer is good enough.
    # kind: :new_links or :reclassify. config/features.yml says for each when to search.
    def categorize_with_search(info, kind: :new_links, **options)
      return @categorizer.categorize(info, **options) unless searches?(kind)

      answer = @categorizer.categorize(info, **options, lookup: true)
      query = answer[:search_query]
      query ||= topic_of_link(info) if answer[:confidence] == "low" || @web_search_modes[kind] == "always"
      unless query
        @logger.debug("Web search: skipped, the AI did not need it (confidence #{answer[:confidence]})")
        return answer
      end

      start = Log.clock
      results = @web_search.search(query)
      @logger.debug("Web search: #{Log.preview(query)}, #{results.size} results in #{Log.since(start)}#{', keeping the first answer' if results.empty?}")
      return answer if results.empty?

      begin
        { **@categorizer.categorize(info, **options, findings: { query: query, results: results }), searched: query }
      rescue Categorizer::Error => e
        @logger.warn("No second answer after the web search: #{e.message}")
        answer
      end
    end

    def searches?(kind) = !@web_search.nil? && @web_search_modes[kind] != "never"

    # When we want to search but the AI has no words for it, we search for what the page says.
    # Never for a text or a note of the user: they can be private.
    def topic_of_link(info)
      return if info.platform == PlainText::PLATFORM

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
      @auto_delete&.restart(chat_id, message_id)
      return if query.data == "none" # an old button for the person who was already selected

      list_button = LinkButtons.parse(query.data)
      return press_list_button(query, *list_button) if list_button

      revisit_button = RevisitButtons.parse(query.data)
      return press_revisit_button(query, *revisit_button) if revisit_button

      watched = RevisitButtons.parse_unwatched(query.data)
      return press_watched_button(query, *watched) if watched

      change = ChangeButtons.parse(query.data)
      return press_change_button(query, change) if change

      sort = SortActions.parse(query.data)
      return press_sort_button(query, sort) if sort

      check = CheckButtons.parse(query.data)
      return press_check_button(query, *check) if check

      action, page_id = DeleteButtons.parse(query.data)
      case action
      when "ask" then ask_to_delete(chat_id, query.from.id, page_id)
      when "yes" then delete(chat_id, message_id, query.from.id, page_id)
      when "no" then edit(chat_id, message_id, Texts["delete.kept"], temporary: :result)
      else open_page(chat_id, query)
      end
    end

    def open_page(chat_id, query)
      view = @browser.open(query.data, viewer: query.from.id, text: message_text(query))
      view ? show_page(chat_id, view, message_id: query.message.message_id) : reply(chat_id, old_menu, temporary: :error)
    end

    def old_menu = Texts["lists.old_menu", button: Texts["keyboard.domains"]]

    # /delete as a reply to a "Saved" message.
    def ask_to_delete_reply(chat_id, message)
      page_id = DeleteButtons.page_id_from(message.reply_to_message)
      return ask_to_delete(chat_id, message.from.id, page_id) if page_id

      reply(chat_id, Texts["delete.how"], temporary: :error)
    end

    def ask_to_delete(chat_id, user_id, page_id)
      item = @store.find(page_id)
      return reply(chat_id, Texts["delete.already_deleted"], temporary: :error) unless item
      return reply(chat_id, not_yours(item), temporary: :error) unless item.saved_by_id == user_id

      reply(chat_id, Texts["delete.ask", title: short_title(item)], reply_markup: DeleteButtons.confirm(page_id), temporary: :list)
    end

    # We check the owner again: in a group, somebody else can press "Yes".
    def delete(chat_id, message_id, user_id, page_id)
      item = @store.find(page_id)
      return edit(chat_id, message_id, Texts["delete.already_deleted"], temporary: :error) unless item
      return reply(chat_id, not_yours(item), temporary: :error) unless item.saved_by_id == user_id

      trash_link(user_id, item)
      edit(chat_id, message_id, Texts["delete.done", title: short_title(item)], temporary: :result)
    end

    def trash_link(user_id, item)
      page_id = DeleteButtons.plain(item.id)
      remove_revisit(user_id, page_id) if @revisits # first: Notion hides the relation to a deleted link
      @store.trash(page_id)
      @taxonomy.remove(item.path)
    end

    def not_yours(item) = Texts["delete.not_yours", name: @users.name(item.saved_by_id)]

    def short_title(item) = (item.title.empty? ? item.url.to_s : item.title)[0, 100]

    # Without an answer Telegram shows a waiting animation on the button. Telegram
    # refuses late answers (for example after a restart); that does no harm.
    def stop_button_animation(query)
      @api.answer_callback_query(callback_query_id: query.id)
    rescue Telegram::Bot::Exceptions::ResponseError, Faraday::Error => e
      @logger.warn("Could not answer a button (#{e.class})")
    end

    # Replaces the text and the buttons of one of our messages.
    # temporary: see #reply. Without it the message stays, also when it was temporary before.
    def edit(chat_id, message_id, text, reply_markup: nil, temporary: nil)
      options = { reply_markup: reply_markup }.compact
      @api.edit_message_text(chat_id: chat_id, message_id: message_id, text: text,
                             link_preview_options: { is_disabled: true }, **options)
      @logger.debug("→ Edited message #{message_id}: #{Log.preview(text)}")
      temporary ? expire(chat_id, message_id, temporary) : @auto_delete&.keep(chat_id, message_id)
      log_temporary_error(chat_id, text) if temporary == :error
    rescue Telegram::Bot::Exceptions::ResponseError, Faraday::Error => e
      @logger.error("Could not edit a message (#{e.class})")
    end

    # --- Showing links ---------------------------------------------------------

    # A typed command and the button for it both end here, so they look the same.
    # A typed "mine" or "@Name" counts for this page only, not for the next ones. The same is
    # true for /todo and /done.
    def show(chat_id, user_id, command, args)
      whose, args = Scope.parse(args, users: @users, user_id: user_id, default: chosen_scope(user_id))
      options = { user_id: whose, viewer: user_id, seen: chosen_seen(user_id) }
      case command
      when "/domains" then categories(chat_id, args, options)
      when "/todo", "/done"
        return reply(chat_id, Texts["revisits.not_set_up"], temporary: :error) unless @revisits

        categories(chat_id, args, { **options, seen: command == "/done" ? "w" : "u" })
      when "/recent" then show_page(chat_id, @browser.recent(**options))
      when "/search" then search(chat_id, args, options)
      end
    end

    # A button at the bottom of the chat. page: see BottomKeyboard.page
    def press_bottom_button(chat_id, user_id, page)
      run_command(chat_id, user_id, "/#{page}", "")
    end

    # whose: a user id, or nil for all
    def choose_scope(chat_id, user_id, whose)
      word = chosen_scope(user_id) == whose ? "choice.already" : "choice.now"
      word = Texts[word]
      @chosen[user_id] = whose
      text = if whose.nil? then Texts[all_links, word: word]
             elsif whose == user_id then Texts["choice.mine", word: word]
             else Texts["choice.person", word: word, name: @users.name(whose)]
             end
      reply_with_buttons(chat_id, text) # with the dot in the right place
    end

    def all_links
      return "choice.all" unless @users.tailored?

      @users.two? ? "choice.all_two" : "choice.all_more"
    end

    # group: a key of BottomKeyboard::GROUPS
    def choose_group(chat_id, user_id, group)
      return reply(chat_id, Texts["revisits.not_set_up"], temporary: :error) unless @revisits

      @group[user_id] = group
      reply_with_buttons(chat_id, Texts["choice.#{BottomKeyboard::GROUPS.fetch(group).first}"])
    end

    # For Browser: "u", "w", or nil for all links
    def chosen_seen(user_id) = (@group[user_id] unless @group[user_id] == "all")

    # nil = everyone
    def chosen_scope(user_id) = @chosen[user_id]

    # args: nothing, or the names of a branch such as "AI Agents"
    def categories(chat_id, args, options)
      return show_page(chat_id, @browser.categories(**options)) if args.empty?

      path, rest = @taxonomy.split_query(args)
      return show_page(chat_id, @browser.categories(**options), note: Texts["lists.no_category", name: args]) unless path

      note = Texts["lists.no_sub_category", level: level_below(path), name: rest, category: Taxonomy.text(path)] unless rest.empty?
      show_page(chat_id, @browser.branch(path, **options), note: note)
    end

    # What the next level below this branch is called. The last one has nothing below it.
    def level_below(path) = Texts["levels.#{LEVELS_BELOW[path.size - 1] || LEVELS_BELOW.last}"]

    def search(chat_id, word, options)
      if word.empty?
        @searching[chat_id] = options
        return reply(chat_id, Texts["lists.ask_word"], temporary: :list, on_delete: forget(@searching, chat_id))
      end

      show_page(chat_id, @browser.search(word.split.join(" ")[0, 100], **options))
    end

    # message_id: the message to replace. Without it we send a new one.
    # note: a line above the page
    def show_page(chat_id, view, message_id: nil, note: nil)
      text = [note, view.text].compact.join("\n\n")
      buttons = { inline_keyboard: view.rows } if view.rows.any?
      return reply(chat_id, text, reply_markup: buttons, temporary: :list) if message_id.nil? || text.size > MESSAGE_LIMIT

      edit(chat_id, message_id, text, reply_markup: buttons, temporary: :list)
    end

    # --- Sending ---------------------------------------------------------------

    # Plain text, cut into parts when it is longer than Telegram allows.
    # entities (links) belong to the first part, the buttons go under the last one.
    # A message without its own buttons brings the bottom keyboard up to date.
    # temporary: :error, :result or :list when the message may disappear, see AutoDelete.
    # When in doubt, leave it out: then the message stays.
    # on_delete: is called when a temporary message disappears.
    # A temporary message never brings the bottom keyboard, because Telegram removes the
    # keyboard together with the message that brought it. See #reply_with_buttons.
    def reply(chat_id, text, entities: nil, reply_markup: nil, temporary: nil, on_delete: nil)
      reply_markup ||= bottom_keyboard(chat_id)
      reply_markup = nil if @auto_delete && temporary && reply_markup&.key?(:keyboard)
      parts = text.scan(/.{1,#{MESSAGE_LIMIT}}(?:\n|\z)|.{1,#{MESSAGE_LIMIT}}/m)
      parts.each.with_index(1) do |part, number|
        options = { entities: (entities if number == 1), reply_markup: (reply_markup if number == parts.size) }.compact
        sent = @api.send_message(chat_id: chat_id, text: part, link_preview_options: { is_disabled: true }, **options)
        next unless @auto_delete && temporary

        expire(chat_id, sent.message_id, temporary, on_delete: (on_delete if number == parts.size))
      end
      @logger.debug("→ Reply to #{chat_id}#{" in #{parts.size} parts" if parts.size > 1}: #{Log.preview(text)}")
      log_temporary_error(chat_id, text) if temporary == :error
    rescue Telegram::Bot::Exceptions::ResponseError, Faraday::Error => e
      @logger.error("Could not send a reply (#{e.class})")
    end

    # For an answer that also shows the bottom keyboard or changes it. With auto_delete the
    # answer disappears, and a short line below it holds the keyboard and stays.
    def reply_with_buttons(chat_id, text)
      reply(chat_id, text, temporary: :list)
      send_button_line(chat_id) if @auto_delete
    end

    # Only one line stays in a chat. The old one goes when the new one is there, so the
    # keyboard is never gone, also when sending fails.
    def send_button_line(chat_id)
      return unless (keyboard = bottom_keyboard(chat_id))

      sent = @api.send_message(chat_id: chat_id, text: Texts["keyboard.line"], reply_markup: keyboard)
      old = @button_lines.replace(chat_id, sent.message_id)
      delete_button_line(chat_id, old) if old
    rescue Telegram::Bot::Exceptions::ResponseError, Faraday::Error => e
      @logger.error("Could not send the line with the buttons (#{e.class})")
    end

    # It can fail: the user deleted the line, or it is older than 48 hours.
    def delete_button_line(chat_id, message_id)
      @api.delete_message(chat_id: chat_id, message_id: message_id)
    rescue Telegram::Bot::Exceptions::ResponseError, Faraday::Error => e
      @logger.warn("Could not delete the old line with the buttons (#{e.class})")
    end

    def expire(chat_id, message_id, kind, on_delete: nil)
      @auto_delete&.add(chat_id, message_id, kind, on_delete: on_delete)
    end

    # An error disappears from the chat, so the log needs it too.
    def log_temporary_error(chat_id, text)
      @logger.info("Error shown to #{chat_id}: #{Log.preview(text)}") if @auto_delete
    end

    # For on_delete of a question: when it disappears, the next message is not its answer any
    # more. A newer question in the same place stays.
    def forget(waiting, key)
      value = waiting[key]
      -> { waiting.delete(key) if waiting[key].equal?(value) }
    end

    # Only for private chats with allowed users. There the chat id is the user id.
    def bottom_keyboard(chat_id)
      return unless @users.allowed?(chat_id)

      BottomKeyboard.markup(users: @users, whose: chosen_scope(chat_id), group: (@group.fetch(chat_id, "all") if @revisits))
    end
  end
end
