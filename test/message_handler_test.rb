require_relative "test_helper"
require_relative "../lib/kalavara_stash/message_handler"
require_relative "../lib/kalavara_stash/metadata"
require_relative "../lib/kalavara_stash/users"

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
      def latest(user_id: nil) = answer(:latest, user_id)
      def in_category(*names, user_id: nil) = answer(:in_category, *names, user_id)
      def search(word, user_id: nil) = answer(:search, word, user_id)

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

      def categorize(_info, note:, categories:)
        @calls << { note: note, categories: categories }
        raise error if error

        { title: "Appam", category: "recipes", subcategory: "Break, Fast", summary: "How to make appam.",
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

    def new_handler
      MessageHandler.new(api: @api, store: @store, taxonomy: Taxonomy.new([["Recipes", "Desserts"]]),
                         metadata: Metadata.new(http: @http), categorizer: @categorizer,
                         users: Users.new(allowed_ids: [OWNER, FRIEND], names: { OWNER => "Prasad" }),
                         logger: Logger.new(nil))
    end

    # Builds a message the way Telegram sends it.
    def incoming(text, from: OWNER, **extra)
      user = { id: from, is_bot: false, first_name: "Test" }
      Telegram::Bot::Types::Message.new(
        { message_id: 1, date: 0, chat: { id: 10, type: "private" }, from: user, text: text, **extra }
      )
    end

    def test_stranger_gets_no_ai_and_no_notion
      @handler.handle(incoming("https://example.com", from: STRANGER))
      assert_equal "Sorry, KalavaraStash is a private bot.", @api.last_text
      assert_empty @categorizer.calls
      assert_empty @store.saved
      assert_empty @http.requests
    end

    def test_myid_works_for_everyone
      @handler.handle(incoming("/myid", from: STRANGER))
      assert_equal "Your Telegram user id: 2", @api.last_text
    end

    def test_saves_a_link_and_reuses_the_existing_category
      @handler.handle(incoming("https://example.com/a breakfast idea"))
      saved = @store.saved.first
      assert_equal "Recipes", saved[:category] # the AI answered "recipes"
      assert_equal "Break Fast", saved[:subcategory] # Notion allows no commas
      assert_equal "breakfast idea", saved[:note]
      assert_equal "Saved: Recipes > Break Fast\nHow to make appam.", @api.last_text
      assert_equal({ "Recipes" => ["Desserts"] }, @categorizer.calls.first[:categories])
    end

    def test_asks_when_nothing_is_known_and_uses_the_next_message
      @handler.handle(incoming("https://www.instagram.com/reel/ABC/"))
      assert_empty @categorizer.calls
      assert @api.last_text.start_with?(MessageHandler::QUESTION)

      @handler.handle(incoming("appam recipe"))
      assert_equal "https://www.instagram.com/reel/ABC/", @store.saved.first[:url]
      assert_equal "appam recipe", @store.saved.first[:note]
    end

    def test_reply_to_the_question_works_after_a_restart
      question = { message_id: 5, date: 0, chat: { id: 10, type: "private" },
                   text: "#{MessageHandler::QUESTION}\nhttps://www.instagram.com/reel/ABC/" }
      new_handler.handle(incoming("appam recipe", reply_to_message: question))
      assert_equal "https://www.instagram.com/reel/ABC/", @store.saved.first[:url]
    end

    def test_link_is_saved_even_when_the_ai_fails
      @categorizer.error = Categorizer::Error.new("No answer.")
      @handler.handle(incoming("https://example.com/a"))
      assert_equal "Unsorted", @store.saved.first[:category]
      assert_equal "Understanding Ruby Blocks", @store.saved.first[:title]
    end

    def test_user_hears_about_the_free_limit
      @categorizer.error = Categorizer::RateLimited.new("The free limit of Groq is reached.")
      @handler.handle(incoming("https://example.com/a"))
      assert_equal "Unsorted", @store.saved.first[:category]
      assert_includes @api.last_text, "free limit of Groq"
    end

    def test_ai_command
      @handler.handle(incoming("/ai"))
      assert_equal "AI: Fake (test-model)", @api.last_text
    end

    def item(title, user_id)
      NotionStore::Item.new(id: PAGE_ID, title: title, url: "https://example.com", category: "Recipes", subcategory: "Desserts",
                            saved_by_id: user_id)
    end

    def test_saving_records_the_user
      @handler.handle(incoming("https://example.com/a"))
      @handler.handle(incoming("https://example.com/b", from: FRIEND))
      assert_equal [["Prasad", OWNER], ["Test", FRIEND]], @store.saved.map { |link| link.values_at(:saved_by, :saved_by_id) }
    end

    def test_lists_show_everyone_by_default_with_names
      @handler.handle(incoming("/help", from: FRIEND)) # the bot learns the name "Test"
      @store.items = [item("Payasam", OWNER), item("Halwa", FRIEND)]
      @handler.handle(incoming("/list recipes"))
      assert_equal [:in_category, "Recipes", nil], @store.calls.last
      assert @api.last_text.start_with?("Recipes (everyone)\n\n1. Payasam — Prasad\n")
      assert_includes @api.last_text, "2. Halwa — Test\n"
    end

    def test_scopes_reach_the_store
      { "/recent mine" => [:latest, FRIEND],
        "/recent" => [:latest, nil],
        "/list Recipes desserts @prasad" => [:in_category, "Recipes", "Desserts", OWNER],
        "/search @Prasad rice pudding" => [:search, "rice pudding", OWNER] }.each do |text, call|
        @handler.handle(incoming(text, from: FRIEND))
        assert_equal call, @store.calls.last, text
      end
      assert_equal "Results for \"rice pudding\" (only Prasad): nothing found.", @api.last_text
    end

    def test_categories_are_counted_per_person
      @handler.handle(incoming("/categories"))
      assert_equal "Categories (everyone)\n\nRecipes (1)\n  - Desserts (1)", @api.last_text
      assert_empty @store.calls

      @store.items = [item("A", OWNER), item("B", OWNER)]
      @handler.handle(incoming("/categories mine"))
      assert_equal [:all, OWNER], @store.calls.last
      assert_equal "Categories (only mine)\n\nRecipes (2)\n  - Desserts (2)", @api.last_text
    end

    def test_unknown_name
      @handler.handle(incoming("/recent @Binu"))
      assert_equal "I don't know @Binu. Known names: @Prasad, @User 3", @api.last_text
      assert_empty @store.calls
    end

    def test_who
      @handler.handle(incoming("/who", from: FRIEND))
      assert_equal "Who uses this bot:\n• Prasad\n• Test", @api.last_text
      @handler.handle(incoming("/who", from: STRANGER))
      assert_equal "Sorry, KalavaraStash is a private bot.", @api.last_text
    end

    def test_refresh_reloads_the_categories
      @store.items = [item("A", OWNER)]
      @handler.handle(incoming("/refresh"))
      assert_equal "Reloaded: 1 categories.", @api.last_text
    end

    def press(data, from: OWNER)
      @handler.handle(Telegram::Bot::Types::CallbackQuery.new(
                        id: "1", chat_instance: "1", data: data, from: { id: from, is_bot: false, first_name: "Test" },
                        message: { message_id: 7, date: 0, chat: { id: 10, type: "private" }, text: "Delete?" }
                      ))
    end

    def button_data(message) = message.dig(:reply_markup, :inline_keyboard).to_a.flatten.map { |button| button[:callback_data] }

    def test_delete_button_asks_and_yes_deletes
      @handler.handle(incoming("https://example.com/a"))
      assert_equal ["ask:#{PLAIN_ID}"], button_data(@api.sent.last)

      @store.items = [item("Appam", OWNER)]
      press("ask:#{PLAIN_ID}")
      assert_equal 'Delete "Appam"?', @api.last_text
      assert_equal ["yes:#{PLAIN_ID}", "no:#{PLAIN_ID}"], button_data(@api.sent.last)
      assert_empty @store.trashed

      press("yes:#{PLAIN_ID}")
      assert_equal [PLAIN_ID], @store.trashed
      assert_equal 7, @api.edited.last[:message_id]
      assert_includes @api.edited.last[:text], "30 days"
      @handler.handle(incoming("/categories")) # Desserts had one link, so it is gone
      refute_includes @api.last_text, "Desserts"

      press("yes:#{PLAIN_ID}") # pressed twice
      assert_equal MessageHandler::ALREADY_DELETED, @api.edited.last[:text]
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

    def test_lists_have_buttons_only_for_own_links
      @store.items = [item("A", FRIEND), item("B", OWNER), item("C", OWNER)]
      @handler.handle(incoming("/recent"))
      assert_equal [["🗑 2", "🗑 3"]], @api.sent.last.dig(:reply_markup, :inline_keyboard).map { |row| row.map { |b| b[:text] } }

      @store.items = [item("A", FRIEND)]
      @handler.handle(incoming("/recent"))
      refute @api.sent.last.key?(:reply_markup)
    end

    def test_button_data_fits_the_limit_of_telegram
      [DeleteButtons.for_saved(PAGE_ID), DeleteButtons.confirm(PAGE_ID)].each do |markup|
        button_data({ reply_markup: markup }).each do |data|
          assert_operator data.bytesize, :<=, 64
          assert_equal PLAIN_ID, DeleteButtons.parse(data).last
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
