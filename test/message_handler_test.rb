require_relative "test_helper"
require_relative "../lib/kalavara_stash/message_handler"
require_relative "../lib/kalavara_stash/metadata"

module KalavaraStash
  class MessageHandlerTest < Minitest::Test
    OWNER = 1
    STRANGER = 2

    # These fakes remember what they were asked to do.
    class FakeApi
      attr_reader :sent

      def initialize = @sent = []
      def send_message(**message) = @sent << message
      def send_chat_action(**) = nil
      def last_text = @sent.last[:text]
    end

    class FakeStore
      attr_reader :saved

      def initialize = @saved = []
      def save(**link) = @saved << link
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
                         allowed_ids: [OWNER], logger: Logger.new(nil))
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

    def test_long_answers_are_split
      @handler.send(:reply, 10, (["x" * 99] * 100).join("\n"))
      assert_equal 3, @api.sent.size
      assert(@api.sent.all? { |sent| sent[:text].size <= 4096 })
    end
  end
end
