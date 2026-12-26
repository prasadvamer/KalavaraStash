require_relative "../test_helper"
require "stringio"
require_relative "../../lib/kalavara_stash/notion/notion_store"
require_relative "../../lib/kalavara_stash/status/status"

module KalavaraStash
  class StatusTest < Minitest::Test
    # answers: { "part of the url" => [status, data], or an error }
    class FakeStatusHttp
      attr_reader :requests

      def initialize(answers)
        @answers = answers
        @requests = []
      end

      def get(url, headers)
        @requests << [url, headers]
        answer = @answers.find { |part, _answer| url.include?(part) }.last
        answer.is_a?(Exception) ? raise(answer) : answer
      end
    end

    FakeStore = Struct.new(:answer) do
      def live_status
        raise answer if answer.is_a?(Exception)

        answer.respond_to?(:call) ? answer.call : answer
      end
    end

    def setup
      @log = StringIO.new
      @last_error = LastError.new(clock: -> { Time.utc(2026, 12, 13, 5, 5) })
      @key = { "limit" => nil, "usage" => 0.5, "is_free_tier" => true, "free_model_daily_requests" => { "used" => 12, "limit" => 50 } }
      @answers = { "openrouter.ai" => [200, { "data" => @key }],
                   "tavily.com" => [200, { "account" => { "plan_usage" => 0, "plan_limit" => 1000 } }] }
      @store = FakeStore.new({ name: "Links", count: 132, more: false })
      @search = WebSearch.new(api_key: "secret-key", logger: Logger.new(nil))
    end

    def categorizer(provider = "openrouter", model = nil)
      name = provider.upcase.sub("CLAUDE", "ANTHROPIC")
      Categorizer.from_settings("AI_PROVIDER" => provider, "#{name}_API_KEY" => "secret-key", "#{provider.upcase}_MODEL" => model)
    end

    def text(ai: categorizer, **options)
      @http = FakeStatusHttp.new(@answers)
      Status.new(categorizer: ai, store: @store, logger: Logger.new(@log), last_error: @last_error, http: @http, web_search: @search,
                 clock: -> { Time.utc(2026, 12, 13, 5) }, **options).text
    end

    def test_everything_works
      assert_equal <<~TEXT.strip, text
        🤖 Status, checked just now

        • AI: OpenRouter (openrouter/free)

         Free requests today: 12 / 50, resets 9:00 JST
         Spent: $0.50, free tier


        • Web search: Tavily on, 0 / 1000 monthly limit


        • Notion: "Links", 132 items


        Last error: none
      TEXT
      assert_equal ["https://api.tavily.com/usage", "https://openrouter.ai/api/v1/key"], @http.requests.map(&:first).sort
    end

    def test_backup_models
      assert_includes text(ai: categorizer("openrouter", "a, b,c")), "• AI: OpenRouter (a)\n\n Backups:\n  b\n  c\n\n Free requests today"
    end

    def test_limit_of_the_key_and_missing_fields
      @answers["openrouter.ai"] = [200, { "data" => { "limit" => 10, "usage" => 2.5 } }]
      answer = text
      assert_includes answer, "Spent: $2.50 / $10\n"
      refute_includes answer, "Free requests"
      @key.merge!("limit" => 7.5, "usage" => 0.01)
      @answers["openrouter.ai"] = [200, { "data" => @key }]
      assert_includes text, "Spent: $0.01 / $7.50, free tier"
    end

    def test_one_failing_service_does_not_break_the_others
      @answers["openrouter.ai"] = [401, { "error" => { "message" => "secret-key" } }]
      answer = text
      assert_includes answer, "• AI: error (OpenRouter rejected the API key)"
      assert_includes answer, "Tavily on"
      assert_includes answer, '"Links"'

      setup
      @store.answer = NotionDatabase::Error.new("Could not reach Notion (Net::ReadTimeout).")
      answer = text
      assert_includes answer, "• Notion: error (timeout)"
      assert_includes answer, "• AI: OpenRouter"

      @store.answer = RuntimeError.new("secret-key")
      assert_includes text, "• Notion: error (RuntimeError)"
      refute_includes answer + @log.string, "secret-key"
    end

    def test_last_error
      @last_error.record("OpenRouter", "The free limit (or rate limit) of OpenRouter is reached. Try again later.")
      assert text.end_with?("\n\n\nLast error: 13 Dec 14:05, OpenRouter: The free limit (or rate limit) is reached")
      @answers["tavily.com"] = [401, {}]
      assert text.end_with?("Last error: 13 Dec 14:05, Tavily: rejected the key. Check TAVILY_API_KEY")
    end

    def test_a_slow_service_is_not_waited_for
      @store.answer = -> { sleep 5 }
      start = Log.clock
      answer = text(timeout: 0.2)
      assert_operator Log.clock - start, :<, 2
      assert_includes answer, "• Notion: error (timeout)"
      assert_includes answer, "Tavily on"
    end

    def test_web_search_without_numbers
      [{}, { "account" => nil }, { "account" => { "plan_usage" => 3, "plan_limit" => nil } }].each do |data|
        @answers["tavily.com"] = [200, data]
        assert_includes text, "\n\n\n• Web search: Tavily on\n\n\n• Notion"
      end
    end

    def test_web_search_is_off_without_a_key_that_works
      [[401, {}], StatusHttp::Error.new("no connection")].each do |problem|
        @answers["tavily.com"] = problem
        assert_includes text, "\n\n\n• Web search: off\n\n\n• Notion"
      end
      assert_includes @log.string, "Check TAVILY_API_KEY"
      @search = nil
      assert_includes text, "\n\n\n• Web search: off\n\n\n• Notion"
    end

    def test_more_items_than_we_count
      @store.answer = { name: "Links", count: 300, more: true }
      assert_includes text, '"Links", 300+ items'
    end

    def test_the_other_providers
      { "groq" => "https://api.groq.com/openai/v1/models/m", "claude" => "https://api.anthropic.com/v1/models/m",
        "gemini" => "https://generativelanguage.googleapis.com/v1beta/models/m" }.each do |provider, url|
        @answers["models/m"] = [200, {}]
        ai = categorizer(provider, "m")
        assert_includes text(ai: ai), "• AI: #{ai.name} (m)\n\n\n• Web search"
        assert_includes @http.requests.to_h.fetch(url).values.join, "secret-key"

        backups = text(ai: categorizer(provider, "m,n"))
        assert_includes backups, "• AI: #{ai.name} (m)\n\n Backups:\n  n\n\n\n• Web search"

        @answers["models/m"] = [404, {}]
        assert_includes text(ai: ai), "• AI: error (#{ai.name} does not know the model m)"
      end
    end
  end
end
