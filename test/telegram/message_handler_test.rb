require_relative "../test_helper"
require_relative "../../lib/kalavara_stash/telegram/message_handler"
require_relative "../../lib/kalavara_stash/links/metadata"
require_relative "../../lib/kalavara_stash/users"

module KalavaraStash
  class MessageHandlerTest < Minitest::Test
    OWNER = 1
    STRANGER = 2
    FRIEND = 3
    PAGE_ID = "0123abcd-0123-abcd-0123-abcd0123abcd".freeze
    PLAIN_ID = PAGE_ID.delete("-").freeze

    # These fakes remember what they were asked to do.
    class FakeApi
      attr_reader :sent, :edited

      def initialize
        @sent = []
        @edited = []
      end

      def edit_message_text(**message) = @edited << message
      def answer_callback_query(**) = true
      def set_my_commands(commands:) = @commands = commands
      attr_reader :commands
      def send_message(**message) = @sent << message
      def send_chat_action(**) = nil
      def last_text = @sent.last[:text]
    end

    class FakeStore
      attr_accessor :items
      attr_reader :saved, :calls, :trashed

      def initialize
        @saved = []
        @calls = []
        @items = []
        @trashed = []
      end

      def save(**link)
        @saved << link
        PAGE_ID
      end

      def find(page_id) = @items.find { |item| item.id.delete("-") == page_id && !@trashed.include?(page_id) }
      def trash(page_id) = @trashed << page_id
      def all(user_id: nil) = answer(:all, user_id)
      def latest(user_id: nil, **) = answer(:latest, user_id)
      def in_branch(path, user_id: nil, **) = answer(:in_branch, *path, user_id)
      def all_in(path) = answer(:all_in, *path)
      def search(word, user_id: nil, **) = answer(:search, word, user_id)

      private

      def answer(*call)
        @calls << call
        @items
      end
    end

    class FakeCategorizer
      attr_accessor :error
      attr_reader :calls

      def initialize = @calls = []
      def name = "Fake"
      def model = "test-model"

      def categorize(info, note:, categories:, **)
        @calls << { info: info, note: note, categories: categories }
        raise error if error

        { title: "Appam", path: ["recipes", "Break, Fast"], summary: "How to make appam.",
          tags: %w[appam], confidence: "high" }
      end
    end

    def setup
      @api = FakeApi.new
      @store = FakeStore.new
      @categorizer = FakeCategorizer.new
      @http = FakeHttp.new("example.com" => fixture("article.html"))
      @handler = new_handler
    end

    def new_handler(users: Users.new(allowed_ids: [OWNER, FRIEND], names: { OWNER => "PersonA" }))
      MessageHandler.new(api: @api, store: @store, taxonomy: Taxonomy.new([["Recipes", "Desserts"]]),
                         metadata: Metadata.new(http: @http), categorizer: @categorizer,
                         users: users, logger: Logger.new(nil))
    end

    # Builds a message the way Telegram sends it.
    def incoming(text, from: OWNER, **extra)
      user = { id: from, is_bot: false, first_name: "Test" }
      Telegram::Bot::Types::Message.new(
        { message_id: 1, date: 0, chat: { id: from, type: "private" }, from: user, text: text, **extra }
      )
    end

    def test_stranger_gets_no_ai_and_no_notion
      @handler.handle(incoming("https://example.com", from: STRANGER))
      assert_equal "Sorry, KalavaraStash is a private bot.", @api.last_text
      assert_empty @categorizer.calls
      assert_empty @store.saved
      assert_empty @http.requests
    end

    def test_debug_log_follows_a_saved_link
      log = StringIO.new
      @handler = MessageHandler.new(api: @api, store: @store, taxonomy: Taxonomy.new([["Recipes", "Desserts"]]),
                                    metadata: Metadata.new(http: @http), categorizer: @categorizer,
                                    users: Users.new(allowed_ids: [OWNER]), logger: Log.build("debug", default: "info", io: log))
      @handler.handle(incoming("https://example.com/a breakfast idea"))
      lines = log.string
      assert_includes lines, "← Text from Test (1)"
      assert_includes lines, "AI answer in"
      assert_includes lines, "Saved to Notion in"
      assert_includes lines, "Recipes > Break Fast"
      assert_includes lines, "→ Reply to 1: \"Saved: Recipes > Break Fast"
    end

    def test_info_log_stays_quiet
      log = StringIO.new
      @handler = MessageHandler.new(api: @api, store: @store, taxonomy: Taxonomy.new([["Recipes", "Desserts"]]),
                                    metadata: Metadata.new(http: @http), categorizer: @categorizer,
                                    users: Users.new(allowed_ids: [OWNER]), logger: Log.build("info", default: "info", io: log))
      @handler.handle(incoming("/help"))
      assert_empty log.string
    end

    def test_myid_works_for_everyone
      @handler.handle(incoming("/myid", from: STRANGER))
      assert_equal "Your Telegram user id: 2", @api.last_text
    end

    def test_saves_a_link_and_reuses_the_existing_category
      @handler.handle(incoming("https://example.com/a breakfast idea"))
      saved = @store.saved.first
      assert_equal ["Recipes", "Break Fast"], saved[:path] # the AI answered "recipes", and Notion allows no commas
      assert_equal "breakfast idea", saved[:note]
      assert_equal "Saved: Recipes > Break Fast\nHow to make appam.", @api.last_text
      assert_equal "Recipes\n  Desserts (1)", @categorizer.calls.first[:categories]
    end

    def test_asks_when_nothing_is_known_and_uses_the_next_message
      @handler.handle(incoming("https://www.instagram.com/reel/ABC/"))
      assert_empty @categorizer.calls
      assert @api.last_text.start_with?("What is this about? Send a few words.\n")

      @handler.handle(incoming("appam recipe"))
      assert_equal "https://www.instagram.com/reel/ABC/", @store.saved.first[:url]
      assert_equal "appam recipe", @store.saved.first[:note]
    end

    def test_reply_to_the_question_works_after_a_restart
      question = { message_id: 5, date: 0, chat: { id: 10, type: "private" },
                   text: "What is this about? Send a few words.\nhttps://www.instagram.com/reel/ABC/" }
      new_handler.handle(incoming("appam recipe", reply_to_message: question))
      assert_equal "https://www.instagram.com/reel/ABC/", @store.saved.first[:url]
    end

    def test_link_is_saved_even_when_the_ai_fails
      @categorizer.error = Categorizer::Error.new("No answer.")
      @handler.handle(incoming("https://example.com/a"))
      assert_equal "Unsorted", @store.saved.first[:path].first
      assert_equal "Understanding Ruby Blocks", @store.saved.first[:title]
    end

    def test_user_hears_about_the_free_limit
      @categorizer.error = Categorizer::RateLimited.new("The free limit of Groq is reached.")
      @handler.handle(incoming("https://example.com/a"))
      assert_equal "Unsorted", @store.saved.first[:path].first
      assert_includes @api.last_text, "free limit of Groq"
    end

    # --- Web search ---

    # The first answer asks for a search, the second one knows more.
    class SearchingCategorizer < FakeCategorizer
      attr_accessor :query, :second_error, :confidence

      def categorize(_info, lookup: false, findings: nil, **options)
        @calls << { lookup: lookup, findings: findings, note: options[:note] }
        raise second_error if findings && second_error

        answer = { title: "Aaram", summary: "Unknown.", tags: [], confidence: confidence, path: %w[Movies Malayalam] }
        answer = answer.merge(path: %w[Movies Malayalam Thrillers], summary: "A 2026 crime thriller.", confidence: "high") if findings
        lookup ? answer.merge(search_query: query) : answer
      end
    end

    FakeSearch = Struct.new(:results, :queries) do
      def search(query)
        queries << query
        results
      end
    end

    def search_with(results, query: "Aaram malayalam movie", confidence: "low", **options)
      @categorizer = SearchingCategorizer.new
      @categorizer.confidence = confidence
      @categorizer.query = query
      @search = FakeSearch.new(results, [])
      @handler = MessageHandler.new(api: @api, store: @store, taxonomy: Taxonomy.new([%w[Movies Malayalam]]),
                                    metadata: Metadata.new(http: @http), categorizer: @categorizer, web_search: @search,
                                    users: Users.new(allowed_ids: [OWNER]), logger: Logger.new(nil), **options)
    end

    FOUND = [{ title: "Aaram", content: "A crime thriller." }].freeze

    def test_looks_up_texts_and_links
      ["Aaram malayalam movie", "https://example.com/a"].each do |text|
        search_with(FOUND)
        @handler.handle(incoming(text))
        assert_equal ["Aaram malayalam movie"], @search.queries
        assert_equal [{ query: "Aaram malayalam movie", results: FOUND }], @categorizer.calls.filter_map { |call| call[:findings] }
        assert_equal 2, @categorizer.calls.size
        assert_equal "Saved: Movies > Malayalam > Thrillers\nA 2026 crime thriller.", @api.last_text
        refute_includes @store.saved.last, :search_query
      end
      assert_equal "Aaram malayalam movie", @store.saved.first[:title]
    end

    def test_no_search_when_it_is_not_needed
      search_with(FOUND, query: nil)
      @handler.handle(incoming("ok"))
      assert_empty @search.queries
      assert_equal 1, @categorizer.calls.size
    end

    def test_an_unclear_link_is_always_looked_up
      search_with(FOUND, query: nil) # the first answer has a low confidence
      @handler.handle(incoming("https://example.com/a my private note"))
      assert_equal 1, @search.queries.size
      assert @search.queries.first.start_with?("Understanding Ruby Blocks")
      refute_includes @search.queries.first, "private"
      assert_equal 2, @categorizer.calls.size
    end

    def test_always_searches_for_links_but_not_for_texts
      modes = { new_links: "always", reclassify: "never" }
      { "https://example.com/a" => 1, "a private idea" => 0 }.each do |text, searches|
        search_with(FOUND, query: nil, confidence: "high", web_search_modes: modes)
        @handler.handle(incoming(text))
        assert_equal searches, @search.queries.size, text
      end
      search_with(FOUND, query: nil, confidence: "high")
      @handler.handle(incoming("https://example.com/a"))
      assert_empty @search.queries # the AI knows enough
    end

    def test_never_searches
      search_with(FOUND, web_search_modes: { new_links: "never", reclassify: "always" })
      @handler.handle(incoming("https://example.com/a"))
      assert_empty @search.queries
      assert_equal [false], @categorizer.calls.map { |call| call[:lookup] }
    end

    def test_a_failed_search_keeps_the_first_answer
      search_with([])
      @handler.handle(incoming("Aaram malayalam movie"))
      assert_equal 1, @categorizer.calls.size
      assert_equal %w[Movies Malayalam], @store.saved.last[:path]

      search_with(FOUND)
      @categorizer.second_error = Categorizer::RateLimited.new("Limit.")
      @handler.handle(incoming("Aaram malayalam movie"))
      assert_equal %w[Movies Malayalam], @store.saved.last[:path]
    end

    def test_without_a_key_the_ai_is_not_asked_for_a_search
      search_with(FOUND)
      @handler = new_handler
      @handler.handle(incoming("Aaram malayalam movie"))
      assert_equal [false], @categorizer.calls.map { |call| call[:lookup] }
    end

    # --- Texts without a link ---

    def test_saves_a_text_like_a_link
      @handler.handle(incoming("Try cardamom\nin the  coffee", from: FRIEND))
      saved = @store.saved.first
      assert_equal "Try cardamom in the coffee", saved[:title]
      assert_equal "Try cardamom\nin the  coffee", saved[:note]
      assert_nil saved[:url]
      assert_equal [["Recipes", "Break Fast"], "Text", "Test", FRIEND], saved.values_at(:path, :platform, :saved_by, :saved_by_id)
      assert_equal "Saved: Recipes > Break Fast\nHow to make appam.", @api.last_text
      assert_equal ["ok:#{PLAIN_ID}", "fix:#{PLAIN_ID}", "why:#{PLAIN_ID}", "ask:#{PLAIN_ID}"], button_data(@api.sent.last)
      assert_empty @http.requests
      info = @categorizer.calls.first[:info]
      assert_equal ["Text", "Try cardamom\nin the  coffee", nil], info.to_h.values_at(:platform, :text, :url)
    end

    def test_a_long_text_has_a_short_title_and_stays_whole
      text = "coconut " * 400
      @handler.handle(incoming(text))
      saved = @store.saved.first
      assert_operator saved[:title].size, :<=, 100
      assert saved[:title].end_with?("coconut…")
      assert_equal text.strip, saved[:note]
    end

    def test_text_is_saved_even_when_the_ai_fails
      @categorizer.error = Categorizer::Error.new("No answer.")
      @handler.handle(incoming("Try cardamom"))
      assert_equal [["Unsorted", "To Review"], "Try cardamom", "Try cardamom"], @store.saved.first.values_at(:path, :title, :note)
    end

    def test_messages_that_are_not_a_text_to_save
      ["● 👤 Old Name", "👥 Both"].each do |text|
        @handler.handle(incoming(text))
        assert_equal "This button is old. Here are the new ones.", @api.last_text
      end
      without_text = incoming("x").to_h.except(:text)
      [{}, { caption: "my lunch" }].each do |content| # for example a sticker, and a photo
        @handler.handle(Telegram::Bot::Types::Message.new(**without_text, **content))
        assert_equal "Send me a link or a text to save. /help shows what I can do.", @api.last_text
      end
      ["🕒 Recent", "❓ Help", "○ 👤 Mine", "/recent"].each { |text| @handler.handle(incoming(text)) }
      assert_empty @store.saved
    end

    def test_strangers_cannot_save_a_text
      @handler.handle(incoming("hello", from: STRANGER))
      assert_empty @store.saved + @categorizer.calls
    end

    def test_lists_and_delete_with_a_text
      @store.items = [NotionStore::Item.new(id: PAGE_ID, title: "Try cardamom", url: nil, path: ["Recipes"], saved_by_id: OWNER, note: "Try cardamom")]
      ["/recent", "/search cardamom", "/domains recipes desserts"].each do |command|
        @handler.handle(incoming(command))
        assert @api.last_text.end_with?("1️⃣ Try cardamom — PersonA\nRecipes\n📝 Text"), command
      end
      press("ask:#{PLAIN_ID}")
      assert_equal 'Delete "Try cardamom"?', @api.last_text
      press("yes:#{PLAIN_ID}")
      assert_equal [PLAIN_ID], @store.trashed
    end

    def test_ai_command_is_for_every_allowed_user
      [OWNER, FRIEND].each do |user|
        @handler.handle(incoming("/ai", from: user))
        assert_includes @api.last_text, "Status, checked just now"
      end
      @handler.handle(incoming("/ai", from: STRANGER))
      assert_equal "Sorry, KalavaraStash is a private bot.", @api.last_text
    end

    def item(title, user_id)
      NotionStore::Item.new(id: PAGE_ID, title: title, url: "https://example.com", path: ["Recipes", "Desserts"],
                            saved_by_id: user_id)
    end

    def test_saving_records_the_user
      @handler.handle(incoming("https://example.com/a"))
      @handler.handle(incoming("https://example.com/b", from: FRIEND))
      assert_equal [["PersonA", OWNER], ["Test", FRIEND]], @store.saved.map { |link| link.values_at(:saved_by, :saved_by_id) }
    end

    def test_lists_show_everyone_by_default_with_names
      @handler.handle(incoming("/help", from: FRIEND)) # the bot learns the name "Test"
      @store.items = [item("Payasam", OWNER), item("Halwa", FRIEND)]
      @handler.handle(incoming("/domains recipes desserts"))
      assert_equal [:in_branch, "Recipes", "Desserts", nil], @store.calls.last
      assert @api.last_text.start_with?("Recipes > Desserts (everyone)\n\n1️⃣ Payasam — PersonA\n")
      assert_includes @api.last_text, "2️⃣ Halwa — Test\n"
    end

    def test_scopes_reach_the_store
      { "/recent mine" => [:latest, FRIEND],
        "/recent" => [:latest, nil],
        "/domains Recipes desserts @persona" => [:in_branch, "Recipes", "Desserts", OWNER],
        "/search @PersonA rice pudding" => [:search, "rice pudding", OWNER] }.each do |text, call|
        @handler.handle(incoming(text, from: FRIEND))
        assert_equal call, @store.calls.last, text
      end
      assert_equal "Results for \"rice pudding\" (only PersonA): nothing found.", @api.last_text
    end

    def test_categories_are_counted_per_person
      @handler.handle(incoming("/domains"))
      assert_equal "Domains (everyone)\nTap one to open it.", @api.last_text
      assert_equal ["Recipes (1)"], inline_labels
      assert_empty @store.calls

      @store.items = [item("A", OWNER), item("B", OWNER)]
      @handler.handle(incoming("/domains mine"))
      assert_equal [:all, OWNER], @store.calls.last
      assert_equal "Domains (only mine)\nTap one to open it.", @api.last_text
      assert_equal ["Recipes (2)"], inline_labels
    end

    def test_unknown_name
      @handler.handle(incoming("/recent @Binu"))
      assert_equal "I don't know @Binu. Known names: @PersonA, @User 3", @api.last_text
      assert_empty @store.calls
    end

    def test_refresh_reloads_the_categories
      @store.items = [item("A", OWNER)]
      @handler.handle(incoming("/refresh"))
      assert_equal "Reloaded: 1 domains.", @api.last_text
    end

    def press(data, from: OWNER, text: "Delete?")
      @handler.handle(Telegram::Bot::Types::CallbackQuery.new(
                        id: "1", chat_instance: "1", data: data, from: { id: from, is_bot: false, first_name: "Test" },
                        message: { message_id: 7, date: 0, chat: { id: from, type: "private" }, text: text }
                      ))
    end

    def button_data(message) = message.dig(:reply_markup, :inline_keyboard).to_a.flatten.map { |button| button[:callback_data] }

    def test_delete_button_asks_and_yes_deletes
      @handler.handle(incoming("https://example.com/a"))
      assert_equal ["ok:#{PLAIN_ID}", "fix:#{PLAIN_ID}", "why:#{PLAIN_ID}", "ask:#{PLAIN_ID}"], button_data(@api.sent.last)

      @store.items = [item("Appam", OWNER)]
      press("ask:#{PLAIN_ID}")
      assert_equal 'Delete "Appam"?', @api.last_text
      assert_equal ["yes:#{PLAIN_ID}", "no:#{PLAIN_ID}"], button_data(@api.sent.last)
      assert_empty @store.trashed

      press("yes:#{PLAIN_ID}")
      assert_equal [PLAIN_ID], @store.trashed
      assert_equal 7, @api.edited.last[:message_id]
      assert_includes @api.edited.last[:text], "30 days"
      @handler.handle(incoming("/domains recipes")) # Desserts had one link, so it is gone
      assert_equal ["Break Fast (1)", "⬅ Domains"], inline_labels

      press("yes:#{PLAIN_ID}") # pressed twice
      assert_equal "This link is already deleted.", @api.edited.last[:text]
      assert_equal 1, @store.trashed.size
    end

    def test_no_keeps_the_link
      @store.items = [item("Appam", OWNER)]
      press("no:#{PLAIN_ID}")
      assert_equal "Not deleted.", @api.edited.last[:text]
      assert_empty @store.trashed
    end

    def test_nobody_can_delete_the_links_of_others
      { OWNER => FRIEND, FRIEND => OWNER }.each do |owner, other|
        @store.items = [item("Appam", owner)]
        press("ask:#{PLAIN_ID}", from: other)
        assert_includes @api.last_text, "You can delete only your own links."
        press("yes:#{PLAIN_ID}", from: other)
        assert_includes @api.last_text, "You can delete only your own links."
      end
      press("yes:#{PLAIN_ID}", from: STRANGER)
      press("something else")
      assert_empty @store.trashed
    end

    def test_reply_with_delete_works_after_a_restart
      @handler.handle(incoming("https://example.com/a"))
      saved = @api.sent.last
      @store.items = [item("Appam", OWNER)]
      # Telegram sends our message back with its text and links.
      original = { message_id: 5, date: 0, chat: { id: 10, type: "private" }, **saved.slice(:text, :entities) }
      new_handler.handle(incoming("/delete", reply_to_message: original))
      assert_equal 'Delete "Appam"?', @api.last_text
      assert_equal ["yes:#{PLAIN_ID}", "no:#{PLAIN_ID}"], button_data(@api.sent.last)
    end

    def test_delete_without_a_saved_message
      @handler.handle(incoming("/delete"))
      assert_includes @api.last_text, "Reply with /delete"
      other = { message_id: 5, date: 0, chat: { id: 10, type: "private" }, text: "Saved: by hand" }
      @handler.handle(incoming("/delete", reply_to_message: other))
      assert_includes @api.last_text, "Reply with /delete"
    end

    def test_lists_have_a_number_for_every_link
      @store.items = [item("A", FRIEND), item("B", OWNER), item("C", OWNER)]
      @handler.handle(incoming("/recent"))
      assert_equal ["1️⃣", "2️⃣", "3️⃣"], inline_labels
    end

    # --- Buttons instead of commands ---

    def inline_labels = @api.sent.last.dig(:reply_markup, :inline_keyboard).flatten.map { |button| button[:text] }

    def bottom_labels = @api.sent.last.dig(:reply_markup, :keyboard)&.map { |row| row.map { |button| button[:text] } }

    # The second row without its last button
    def choice_row = bottom_labels[1] - ["🤖 AI"]

    def say(text, **options) = @handler.handle(incoming(text, **options))

    def test_bottom_keyboard
      say("/start")
      assert_equal [["🕒 Recent", "🗂 Domains", "🔍 Search"], ["● 👥 All", "○ 👤 Mine", "🤖 AI"]], bottom_labels
      markup = @api.sent.last[:reply_markup]
      assert markup[:resize_keyboard] && markup[:is_persistent]
      say("/start", from: STRANGER)
      assert_nil bottom_labels
    end

    def test_mine_is_remembered_per_user
      say("○ 👤 Mine")
      say("🕒 Recent")
      assert_equal [:latest, OWNER], @store.calls.last
      say("/recent all") # a typed word wins for one command
      assert_equal [:latest, nil], @store.calls.last
      say("🗂 Categories") # the old label, a phone may still show it
      assert_equal [:all, OWNER], @store.calls.last
      say("🕒 Recent", from: FRIEND)
      assert_equal [:latest, nil], @store.calls.last

      say("○ 👥 All")
      say("🕒 Recent")
      assert_equal [:latest, nil], @store.calls.last
    end

    # The answer must always fit the text that the user sees in the chat.
    def test_every_label_sets_what_it_says
      mine = ["○ 👤 Mine", "● 👤 Mine", "👤 Mine", "👤 Show mine"]
      all = ["○ 👥 All", "● 👥 All", "👥 All", "👥 Show all"]
      mine.zip(all).each do |mine_label, all_label|
        say(mine_label)
        assert_equal "👤 Now showing only your links.", @api.last_text
        assert_equal ["○ 👥 All", "● 👤 Mine"], choice_row
        say(mine_label) # it does not switch back
        assert_equal "👤 Already showing only your links.", @api.last_text
        assert_equal ["○ 👥 All", "● 👤 Mine"], choice_row

        say(all_label)
        assert_equal "👥 Now showing everyone's links.", @api.last_text
        assert_equal ["● 👥 All", "○ 👤 Mine"], choice_row
        say(all_label)
        assert_equal "👥 Already showing everyone's links.", @api.last_text
        assert_equal ["● 👥 All", "○ 👤 Mine"], choice_row
      end
    end

    def test_the_old_help_button_still_works
      say("❓ Help")
      refute_includes bottom_labels.flatten, "❓ Help"
      assert @api.last_text.start_with?("KalavaraStash\n\nSend me a link (Instagram, YouTube or any website) or a text")
    end

    def test_strangers_cannot_use_the_buttons
      say("🕒 Recent", from: STRANGER)
      press("new:0:0", from: STRANGER)
      assert_equal ["Sorry, KalavaraStash is a private bot."], @api.sent.map { |message| message[:text] }
      assert_empty @store.calls
    end

    def test_search_asks_for_the_word
      say("🔍 Search")
      assert_equal "What should I search for?", @api.last_text
      say("gold mine") # not a command, so "mine" is a normal word here
      assert_equal [:search, "gold mine", nil], @store.calls.last
      say("hello") # only one message is the answer
      assert_equal ["hello"], @store.saved.map { |saved| saved[:title] }
    end

    def test_a_link_cancels_the_search
      say("🔍 Search")
      say("https://example.com/a")
      assert_equal 1, @store.saved.size
      say("hello")
      assert_empty @store.calls
    end

    def test_commands_and_buttons_cancel_the_search
      ["/help", "❓ Help"].each do |other|
        say("🔍 Search")
        say(other)
        say("hello")
      end
      assert_empty @store.calls
    end

    def test_search_comes_before_an_open_question
      say("https://www.instagram.com/reel/ABC/")
      assert bottom_labels # the question keeps the buttons visible
      say("/search @PersonA")
      say("pasta")
      assert_equal [:search, "pasta", OWNER], @store.calls.last
      say("appam recipe") # still the answer about the link
      assert_equal "appam recipe", @store.saved.first[:note]
    end

    def test_tapping_through_replaces_the_message
      @store.items = [item("Payasam", OWNER)]
      say("🗂 Domains")
      assert_equal ["Recipes (1)"], inline_labels
      press(button_data(@api.sent.last).first)
      data = button_data(@api.edited.last)
      press(data.first)
      assert_equal [:in_branch, "Recipes", "Desserts", nil], @store.calls.last
      assert_includes @api.edited.last[:text], "1️⃣ Payasam — PersonA"
      assert_equal 1, @api.sent.size
    end

    def test_old_menu
      press("subs:00000000:0:0")
      assert_equal "This menu is old. Tap 🗂 Domains again. If that does not help, send /refresh.", @api.last_text
    end

    def test_pressing_the_selected_person_does_nothing
      press("none")
      assert_empty @api.sent + @api.edited
    end

    # What the bot sends after this text, without the history before it.
    def answer_to(text)
      say(text)
      @api.sent.last
    end

    def test_commands_answer_like_the_buttons
      @store.items = [item("Payasam", OWNER), item("Halwa", FRIEND)]
      { "/recent" => "🕒 Recent", "/domains" => "🗂 Domains",
        "/search" => "🔍 Search", "/ai" => "🤖 AI", "/help" => "❓ Help", "/start" => "❓ Help" }.each do |command, label|
        ["○ 👥 All", "○ 👤 Mine"].each do |choice| # both follow the choice of the user
          say(choice)
          assert_equal answer_to(label), answer_to(command), command
        end
      end
    end

    def test_a_typed_scope_opens_the_filtered_page_once
      @store.items = [item("Payasam", OWNER)]
      { "/recent mine" => "🕒 Recent", "/domains mine" => "🗂 Domains" }
        .each do |command, label|
        typed = answer_to(command)
        refute_equal typed, answer_to(label) # the next page shows everyone again
        say("○ 👤 Mine")
        assert_equal typed, answer_to(label)
        say("○ 👥 All")
      end
    end

    def test_categories_opens_the_same_pages_as_tapping
      @store.items = [item("Payasam", OWNER)]
      category = button_data(answer_to("/domains mine")).first
      typed = answer_to("/domains recipes mine")
      press(category)
      assert_equal typed.slice(:text, :reply_markup), @api.edited.last.slice(:text, :reply_markup)

      typed = answer_to("/domains recipes desserts mine")
      press(button_data(@api.edited.last).first)
      assert_equal typed.slice(:text, :reply_markup), @api.edited.last.slice(:text, :reply_markup)
    end

    def test_unknown_commands
      ["/list Recipes", "/who", "/something"].each do |text| # /list and /who existed in older versions
        say(text)
        assert_equal "I don't know that command. Try /help", @api.last_text
      end
    end

    def test_categories_with_an_unknown_name_offers_the_buttons
      say("/domains Travel")
      assert_equal "No domain \"Travel\".\n\nDomains (everyone)\nTap one to open it.", @api.last_text
      assert_equal ["Recipes (1)"], inline_labels
      say("/domains Recipes Soups")
      assert @api.last_text.start_with?("No sub-domain \"Soups\" in Recipes.\n\nRecipes (everyone)")
      assert_equal ["Desserts (1)", "⬅ Domains"], inline_labels
      say("/domains Recipes Desserts Cakes")
      assert @api.last_text.start_with?("No area \"Cakes\" in Recipes > Desserts.\n\n")
    end

    def test_every_level_has_a_name
      names = (1..5).map { |size| @handler.send(:level_below, ["A"] * size) }
      assert_equal %w[sub-domain area division focus focus], names
    end

    def test_command_menu
      @handler.publish_commands
      names = @api.commands.map { |command| command[:command] }
      assert_equal %w[ai delete domains done help myid recent reclassify refresh review revisits search start todo], names.sort
      assert(@api.commands.all? { |command| command[:description].size.between?(1, 256) })
      names.each do |name| # the bot knows all of them
        say("/#{name}")
        refute_includes @api.last_text, "I don't know that command"
      end
    end

    def test_every_command_has_the_same_icon_everywhere
      icons = MessageHandler.menu.transform_values { |description| description.split.first }
      icons.each { |command, icon| assert_match(/\A\p{Emoji}/, icon, command) }
      assert_equal icons.size, icons.values.uniq.size

      in_help = Texts["help.message"].scan(%r{^(\S+) /(\w+).* - })
      assert_equal icons.keys.sort - ["start"], in_help.map(&:last).uniq.sort
      in_help.each { |icon, command| assert_equal icons[command], icon, command }

      BottomKeyboard::PAGES.each { |page| assert_equal icons[page], Texts["keyboard.#{page}"].split.first }
    end

    # --- Tailored mode ---

    def tailored_mode
      @handler = new_handler(users: Users.new(allowed_ids: [OWNER, FRIEND], tailored: true,
                                              names: { OWNER => "Person A", FRIEND => "Person B" }))
    end

    def test_without_tailored_mode_nobody_is_greeted
      say("/start")
      assert @api.last_text.start_with?("KalavaraStash\n\nSend me a link (Instagram, YouTube or any website) or a text")
      assert_includes @api.last_text, "Everyone shares the same domains."
    end

    def test_tailored_start_and_help_speak_to_each_person
      tailored_mode
      { OWNER => ["Person A", "Person B"], FRIEND => ["Person B", "Person A"] }.each do |id, (name, other)|
        say("/start", from: id)
        start = @api.last_text
        assert start.start_with?("Hi #{name}! 👋\n\nKalavaraStash for Person A & Person B\n")
        assert_includes start, "👤 Person A and 👤 Person B - tap a name to turn their links on or off. With both off, you see both. ● marks your choice."
        assert_includes start, "/search pasta @#{other}\n"
        assert_includes start, "⏰ set a revisit, also for the link of #{other}."
        assert_includes start, "You and #{other} share the same domains."
        refute_match(/everyone|somebody else|PersonB|%\{/i, start)

        say("/help", from: id)
        assert start.end_with?(@api.last_text)
        assert_equal @api.last_text, answer_to("❓ Help")[:text] if id == OWNER
      end
    end

    BOTH_ON = ["● 👤 Person A", "● 👤 Person B"].freeze
    ONLY_A = ["● 👤 Person A", "○ 👤 Person B"].freeze
    ONLY_B = ["○ 👤 Person A", "● 👤 Person B"].freeze

    # Taps a button, then checks the answer, the dots and what the next list shows.
    def assert_tap(label, whose, answer, row, from: OWNER)
      say(label, from: from)
      assert_equal answer, @api.last_text, label
      assert_equal row, choice_row, label
      say("🕒 Recent", from: from)
      assert_equal [:latest, whose], @store.calls.last, label
    end

    def test_two_buttons_show_three_states
      tailored_mode
      say("/start")
      assert_equal [["🕒 Recent", "🗂 Domains", "🔍 Search"], [*BOTH_ON, "🤖 AI"]], bottom_labels
      say("🕒 Recent")
      assert_equal [:latest, nil], @store.calls.last # it starts with both

      both = "👥 Now showing links from both of you."
      mine = "👤 Now showing only your links."
      other = "👤 Now showing only links from Person B."
      [["● 👤 Person A", FRIEND, other, ONLY_B], # A off
       ["○ 👤 Person A", nil, both, BOTH_ON],    # A on again
       ["● 👤 Person B", OWNER, mine, ONLY_A],   # B off
       ["○ 👤 Person B", nil, both, BOTH_ON],    # B on again
       ["● 👤 Person A", FRIEND, other, ONLY_B],
       ["● 👤 Person B", nil, both, BOTH_ON],    # the last one off: both
       ["● 👤 Person B", OWNER, mine, ONLY_A],
       ["● 👤 Person A", nil, both, BOTH_ON]].each { |tap| assert_tap(*tap) }
      assert_empty @store.saved
    end

    def test_two_quick_taps_do_the_same_as_one
      tailored_mode
      say("● 👤 Person A")
      assert_tap("● 👤 Person A", FRIEND, "👤 Already showing only links from Person B.", ONLY_B)
      say("○ 👤 Person A")
      assert_tap("○ 👤 Person A", nil, "👥 Already showing links from both of you.", BOTH_ON)
    end

    def test_each_person_has_an_own_choice
      tailored_mode
      say("● 👤 Person B") # A sees only A
      say("/help", from: FRIEND)
      assert_equal BOTH_ON, choice_row
      assert_tap("● 👤 Person A", FRIEND, "👤 Now showing only your links.", ONLY_B, from: FRIEND)
      say("/help")
      assert_equal ONLY_A, choice_row
    end

    def test_typed_words_do_not_move_the_dots
      tailored_mode
      say("● 👤 Person B")
      ["/recent both", "/recent all", "/recent @Person B", "/search pasta both"].each do |text|
        say(text)
        refute_equal OWNER, @store.calls.last.last, text
        say("/help")
        assert_equal ONLY_A, choice_row, text
      end
    end

    def test_older_keyboards_still_work_for_two
      tailored_mode
      assert_tap("○ 👤 Mine", OWNER, "👤 Now showing only your links.", ONLY_A)
      assert_tap("○ 👥 Both", nil, "👥 Now showing links from both of you.", BOTH_ON)
      assert_tap("● 👥 All", nil, "👥 Already showing links from both of you.", BOTH_ON)
    end

    def test_tailored_names_everywhere
      tailored_mode
      say("https://example.com/a", from: FRIEND)
      assert_equal ["Person B", FRIEND], @store.saved.first.values_at(:saved_by, :saved_by_id)

      say("/recent @Nobody")
      assert_equal "I don't know @Nobody. Known names: @Person A, @Person B", @api.last_text

      @store.items = [item("Halwa", FRIEND)]
      say("/recent both")
      assert_equal [:latest, nil], @store.calls.last
      assert @api.last_text.start_with?("Latest links (Person A & Person B)\n\n1️⃣ Halwa — Person B\n")
      press("ask:#{PLAIN_ID}")
      assert_equal "Only Person B can delete this link. You can delete only your own links.", @api.last_text
    end

    def test_tailored_mode_tells_strangers_no_names
      tailored_mode
      ["/start", "👥 Both", "https://example.com/a"].each do |text|
        say(text, from: STRANGER)
        assert_equal "Sorry, KalavaraStash is a private bot.", @api.last_text
        assert_nil bottom_labels
      end
      assert_empty @store.saved
      assert_empty @http.requests
      say("/myid", from: STRANGER)
      assert_equal "Your Telegram user id: 2", @api.last_text
    end

    def tailored_for(count)
      ids = [OWNER, FRIEND, *4..30].first(count) # 2 is the stranger
      names = ids.zip("A".."Z").to_h { |id, letter| [id, "Person #{letter}"] }
      @handler = new_handler(users: Users.new(allowed_ids: ids, names: names, tailored: true))
    end

    def test_tailored_for_three_texts
      tailored_for(3)
      say("/start", from: FRIEND)
      assert @api.last_text.start_with?("Hi Person B! 👋\n\nKalavaraStash for Person A, Person B & Person C\n")
      assert_includes @api.last_text, "👥 All of us, 👤 Person A, 👤 Person B or 👤 Person C - whose links you see."
      assert_includes @api.last_text, 'Add "mine", "all" or @Name'
      assert_includes @api.last_text, "⏰ set a revisit, also for the link of Person A or Person C."
      assert_includes @api.last_text, "You, Person A and Person C share the same domains."
      refute_match(/everyone|both|somebody else|%\{/i, @api.last_text)

      say("/recent both")
      assert_equal "Latest links (Person A, Person B & Person C): nothing found.", @api.last_text
      say("/start", from: STRANGER)
      assert_equal "Sorry, KalavaraStash is a private bot.", @api.last_text
      assert_nil bottom_labels
    end

    def test_tailored_for_three_keyboard
      tailored_for(3)
      say("/start")
      assert_equal [["🕒 Recent", "🗂 Domains", "🔍 Search"], ["● 👥 All of us", "○ 👤 Person A", "○ 👤 Person B"],
                    ["○ 👤 Person C", "🤖 AI"]], bottom_labels
      say("○ 👤 Person C")
      assert_equal "👤 Now showing only links from Person C.", @api.last_text
      assert_equal [["○ 👥 All of us", "○ 👤 Person A", "○ 👤 Person B"], ["● 👤 Person C", "🤖 AI"]], bottom_labels.drop(1)
      say("🕒 Recent")
      assert_equal [:latest, 4], @store.calls.last
      say("○ 👥 All of us")
      assert_equal "👥 Now showing links from all of you.", @api.last_text
      say("○ 👥 Both") # the keyboard from when there were two
      assert_equal "👥 Already showing links from all of you.", @api.last_text
    end

    def test_the_keyboard_has_three_buttons_per_row
      tailored_for(6)
      say("/start")
      assert_equal [3, 3, 3, 2], bottom_labels.map(&:size)
    end

    def test_button_data_fits_the_limit_of_telegram
      [DeleteButtons.for_saved(PAGE_ID), DeleteButtons.confirm(PAGE_ID)].each do |markup|
        button_data({ reply_markup: markup }).each do |data|
          assert_operator data.bytesize, :<=, 64
          assert_equal PLAIN_ID, CheckButtons.parse(data)&.last || DeleteButtons.parse(data).last
        end
      end
      ["", nil, "yes:", "yes:#{PLAIN_ID}0", "drop:#{PLAIN_ID}"].each { |data| assert_nil DeleteButtons.parse(data) }
    end

    def test_long_answers_are_split
      @handler.send(:reply, 10, (["x" * 99] * 100).join("\n"))
      assert_equal 3, @api.sent.size
      assert(@api.sent.all? { |sent| sent[:text].size <= 4096 })
    end
  end
end
