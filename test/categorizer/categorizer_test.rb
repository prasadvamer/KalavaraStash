require "socket"
require "stringio"
require "webrick"
require_relative "../test_helper"
require_relative "../../lib/kalavara_stash/categorizer/ai_limits"
require_relative "../../lib/kalavara_stash/categorizer/categorizer"
require_relative "../../lib/kalavara_stash/links/metadata"
require_relative "../../lib/kalavara_stash/status/last_error"

module KalavaraStash
  class CategorizerTest < Minitest::Test
    ANSWER = { title: "Soft Appam", path: ["Recipes", "Breakfasts"], subject: "Appam", topics: ["Rice"],
               year: nil, place: ["Kerala"], action: "Try", key_facts: ["Time: 1 hour"],
               summary: "How to make appam.", tags: %w[appam kerala], confidence: "high" }.freeze
    GUIDE = { guide: "Dishes to cook.", change_from: "Cooking", change_to: "Recipes", split_branch: "null", split_into: nil, reason: "Same topic." }.freeze
    INFO = Metadata::Info.new(url: "https://example.com", platform: "Web", title: "Appam")

    # Replaces the network: remembers the requests and gives prepared answers.
    def stub_http(provider, *answers)
      requests = []
      provider.define_singleton_method(:post_json) do |url, headers, body|
        requests << { url: url, headers: headers, body: body }
        answers.shift
      end
      requests
    end

    def categorize(provider)
      provider.categorize(INFO, note: "sunday", categories: "Recipes\n  Soups (1)")
    end

    def openai_answer(text, finish_reason: "stop")
      { "choices" => [{ "finish_reason" => finish_reason, "message" => { "content" => text } }] }
    end

    def gemini_answer(text, finish_reason: "STOP")
      { "candidates" => [{ "finishReason" => finish_reason,
                           "content" => { "parts" => [{ "text" => "hm", "thought" => true }, { "text" => text }] } }] }
    end

    def groq = Categorizer::Groq.new(api_key: "k", model: "openai/gpt-oss-120b")
    def open_router = Categorizer::OpenRouter.new(api_key: "k", model: "openrouter/free")
    def gemini = Categorizer::Gemini.new(api_key: "k", model: "gemini-3.8-flash")

    # --- Choosing the provider ---

    def test_claude_is_the_default
      provider = Categorizer.from_settings("ANTHROPIC_API_KEY" => "k")
      assert_equal ["Claude", "claude-haiku-5-5"], [provider.name, provider.model]
    end

    def test_switching_provider_and_model
      provider = Categorizer.from_settings("AI_PROVIDER" => " Groq ", "GROQ_API_KEY" => "k")
      assert_equal ["Groq", "openai/gpt-oss-120b"], [provider.name, provider.model]

      provider = Categorizer.from_settings("AI_PROVIDER" => "gemini", "GEMINI_API_KEY" => "k",
                                           "GEMINI_MODEL" => "gemini-3.5-flash-lite")
      assert_equal ["Gemini", "gemini-3.5-flash-lite"], [provider.name, provider.model]

      provider = Categorizer.from_settings("AI_PROVIDER" => "openrouter", "OPENROUTER_API_KEY" => "k",
                                           "OPENROUTER_MODEL" => "")
      assert_equal ["OpenRouter", "openrouter/free"], [provider.name, provider.model]
    end

    def test_list_of_models
      { "a/b:free" => %w[a/b:free], " a , b,,a, c ," => %w[a b c], " , " => %w[openrouter/free] }.each do |text, models|
        provider = Categorizer.from_settings("AI_PROVIDER" => "openrouter", "OPENROUTER_API_KEY" => "k", "OPENROUTER_MODEL" => text)
        assert_equal [models, models.first], [provider.models, provider.model]
      end
      provider = Categorizer.from_settings("AI_PROVIDER" => "groq", "GROQ_API_KEY" => "k", "GROQ_MODEL" => "a,b")
      assert_equal %w[a b], provider.models
    end

    def test_missing_key_names_the_setting
      error = assert_raises(Categorizer::ConfigError) do
        Categorizer.from_settings("AI_PROVIDER" => "openrouter", "ANTHROPIC_API_KEY" => "k")
      end
      assert_includes error.message, "OPENROUTER_API_KEY"
    end

    def test_unknown_provider
      error = assert_raises(Categorizer::ConfigError) { Categorizer.from_settings("AI_PROVIDER" => "gemnii") }
      assert_includes error.message, "claude, gemini, groq, openrouter"
    end

    # --- Gemini ---

    def test_gemini
      provider = gemini
      requests = stub_http(provider, [200, gemini_answer(ANSWER.to_json)])
      assert_equal "Breakfasts", categorize(provider)[:path].last

      request = requests.first
      assert request[:url].end_with?("/models/gemini-3.8-flash:generateContent")
      assert_equal "k", request[:headers]["x-goog-api-key"]
      assert_equal "application/json", request[:body][:generationConfig][:responseMimeType]
      assert_equal Categorizer::Base::SCHEMA, request[:body][:generationConfig][:responseJsonSchema]
      prompt = request[:body][:contents][0][:parts][0][:text]
      assert_includes prompt, "sunday"
      assert_includes prompt, "Soups"
    end

    def test_gemini_problems
      { [429, { "error" => { "message" => "quota" } }] => Categorizer::RateLimited,
        [200, { "promptFeedback" => { "blockReason" => "SAFETY" } }] => Categorizer::Error,
        [200, gemini_answer("{", finish_reason: "MAX_TOKENS")] => Categorizer::Error }.each do |answer, error|
        provider = gemini
        stub_http(provider, answer)
        assert_raises(error) { categorize(provider) }
      end
    end

    # --- Groq and OpenRouter ---

    def test_groq
      provider = groq
      requests = stub_http(provider, [200, openai_answer(ANSWER.to_json)])
      assert_equal "Recipes", categorize(provider)[:path].first

      request = requests.first
      assert_equal "https://api.groq.com/openai/v1/chat/completions", request[:url]
      assert_equal "Bearer k", request[:headers]["Authorization"]
      assert_equal "openai/gpt-oss-120b", request[:body][:model]
      assert_equal "json_schema", request[:body][:response_format][:type]
      assert request[:body][:response_format][:json_schema][:strict]
    end

    def test_groq_rate_limit
      provider = groq
      stub_http(provider, [429, { "error" => { "message" => "limit" } }])
      error = assert_raises(Categorizer::RateLimited) { categorize(provider) }
      assert_includes error.message, "free limit"
    end

    def test_open_router
      provider = open_router
      requests = stub_http(provider, [200, openai_answer(ANSWER.to_json)])
      assert_equal "Recipes", categorize(provider)[:path].first
      assert_equal "https://openrouter.ai/api/v1/chat/completions", requests.first[:url]
      assert_equal "KalavaraStash", requests.first[:headers]["X-OpenRouter-Title"]
    end

    def test_open_router_tries_again_without_schema
      provider = open_router
      requests = stub_http(provider, [400, { "error" => { "message" => "no json_schema" } }],
                           [200, openai_answer("Sure!\n```json\n#{ANSWER.to_json}\n```")])
      assert_equal "Recipes", categorize(provider)[:path].first
      assert_equal 2, requests.size
      refute requests.last[:body].key?(:response_format)
      assert_includes requests.last[:body][:messages][0][:content], "JSON schema"
    end

    def test_open_router_tries_only_twice
      provider = open_router
      requests = stub_http(provider, [400, {}], [400, {}])
      assert_raises(Categorizer::Error) { categorize(provider) }
      assert_equal 2, requests.size
    end

    def test_open_router_error_inside_a_200_answer
      provider = open_router
      stub_http(provider, [200, { "error" => { "code" => 429, "message" => "limit" } }])
      assert_raises(Categorizer::RateLimited) { categorize(provider) }
    end

    def test_remembers_the_last_error
      provider = open_router
      provider.last_error = last_error = LastError.new
      stub_http(provider, [200, openai_answer(ANSWER.to_json)], [429, {}], [500, {}])
      categorize(provider)
      assert_nil last_error.entry
      assert_raises(Categorizer::RateLimited) { categorize(provider) }
      assert_equal ["OpenRouter", "The free limit (or rate limit) is reached"], last_error.entry.to_a.last(2)
      assert_raises(Categorizer::Error) { provider.rewrite_guide(branch: "Recipes", guide: "", link: {}, categories: "") }
      assert_equal "error 500", last_error.entry.message
    end

    # --- Backup models ---

    def with_backups
      @log = StringIO.new
      Categorizer::OpenRouter.new(api_key: "k", model: %w[a b c]).tap do |provider|
        provider.logger = Logger.new(@log)
        provider.last_error = @last_error = LastError.new
      end
    end

    def asked(requests) = requests.map { |request| request[:body][:model] }

    def test_the_first_model_that_works_answers
      provider = with_backups
      requests = stub_http(provider, *Array.new(2) { [200, openai_answer(ANSWER.to_json)] })
      2.times { categorize(provider) }
      assert_equal %w[a a], asked(requests)
    end

    def test_the_next_model_when_one_fails
      no_answer = [[404, {}], [429, {}], [500, {}], [503, {}], [403, {}], [200, { "error" => { "code" => 502 } }], [200, {}],
                   [200, openai_answer("")], [200, openai_answer("{broken")], [200, openai_answer("{", finish_reason: "length")]]
      no_answer.each do |problem|
        provider = with_backups
        requests = stub_http(provider, problem, [200, openai_answer(ANSWER.to_json)])
        assert_equal "Soft Appam", categorize(provider)[:title], problem.inspect
        assert_equal %w[a b], asked(requests)
        assert_match(/model a failed: .+model b answered \(number 2 of 3\)/m, @log.string)
        assert_nil @last_error.entry
        assert_equal "a", provider.model
      end
    end

    def test_an_unknown_model_can_be_a_400
      provider = with_backups
      requests = stub_http(provider, [400, {}], [400, {}], [200, openai_answer(ANSWER.to_json)])
      categorize(provider)
      assert_equal %w[a a b], asked(requests)
    end

    def test_the_guide_uses_the_backups_too
      provider = with_backups
      requests = stub_http(provider, [404, {}], [200, openai_answer("{}")], [200, openai_answer(GUIDE.to_json)])
      assert_equal "Dishes to cook.", provider.rewrite_guide(branch: "Recipes", guide: "", link: {}, categories: "")[:guide]
      assert_equal %w[a b c], asked(requests)
    end

    def test_the_free_router_comes_last_and_names_its_model
      @log = StringIO.new
      provider = Categorizer::OpenRouter.new(api_key: "k", model: %w[a b c d e openrouter/free])
      provider.logger = Logger.new(@log)
      requests = stub_http(provider, *Array.new(5) { [429, {}] }, [200, { "model" => "x/y:free", **openai_answer(ANSWER.to_json) }])
      assert_equal "Soft Appam", categorize(provider)[:title]
      assert_equal %w[a b c d e openrouter/free], asked(requests)
      assert_match(%r{chose the model x/y:free.+openrouter/free answered \(number 6 of 6\)}m, @log.string)
    end

    def test_all_models_fail
      provider = with_backups
      requests = stub_http(provider, [404, {}], [500, {}], [429, {}])
      assert_raises(Categorizer::RateLimited) { categorize(provider) }
      assert_equal %w[a b c], asked(requests)
      assert_includes @last_error.entry.message, "limit"
    end

    def test_a_problem_with_the_account_stops_at_once
      [401, 402].each do |status|
        provider = with_backups
        requests = stub_http(provider, [status, {}], [200, openai_answer(ANSWER.to_json)])
        assert_raises(Categorizer::AccountError) { categorize(provider) }
        assert_equal %w[a], asked(requests)
        assert @last_error.entry
      end
    end

    def test_a_slow_model
      hang = TCPServer.new("127.0.0.1", 0) # accepts the connection and never answers
      provider = with_backups
      provider.define_singleton_method(:url) { "https://127.0.0.1:#{hang.addr[1]}/#{model}" }
      set_constant(:MODEL_TIMEOUT, 0.1) do
        error = assert_raises(Categorizer::Error) { categorize(provider) }
        assert_includes error.message, "Timeout::Error"
        assert_equal 3, @log.string.scan("Timeout::Error").size

        set_constant(:LAST_START, 0.15) { assert_raises(Categorizer::Error) { categorize(provider) } }
        assert_equal 5, @log.string.scan("Timeout::Error").size
        assert_includes @log.string, "no time left"
      end
    ensure
      hang.close
    end

    def set_constant(name, value)
      base = Categorizer::Base
      old = base.send(:remove_const, name)
      base.const_set(name, value)
      yield
    ensure
      base.send(:remove_const, name)
      base.const_set(name, old)
    end

    def test_more_thinking
      { groq => [:reasoning_effort, "high"], open_router => [:reasoning, { effort: "high" }] }.each do |provider, (option, value)|
        requests = stub_http(provider, [200, openai_answer(ANSWER.to_json)])
        categorize(provider)
        assert_equal value, requests.first[:body][option]
      end
    end

    # --- The answer ---

    def test_strict_schemas_need_every_field
      [Categorizer::Base::SCHEMA, Categorizer::Base::LOOKUP_SCHEMA, Categorizer::Base::GUIDE_SCHEMA].each do |schema|
        assert_equal schema[:properties].keys.map(&:to_s).sort, schema[:required].sort
      end
    end

    def answer_for(**changes)
      provider = groq
      stub_http(provider, [200, openai_answer(ANSWER.merge(changes).to_json)])
      categorize(provider)
    end

    def test_details_of_the_answer
      answer = answer_for
      assert_equal [%w[Recipes Breakfasts], "Appam", ["Rice"], nil, ["Kerala"], "Try", ["Time: 1 hour"]],
                   answer.values_at(:path, :subject, :topics, :year, :place, :action, :key_facts)
    end

    def test_paths
      { ["Technology > AI", "Agents"] => %w[Technology AI Agents], %w[A B C D E F] => %w[A B C D E], ["Movies", "", nil] => %w[Movies] }
        .each { |path, expected| assert_equal expected, answer_for(path: path)[:path] }
      [[], nil, [">"]].each { |path| assert_raises(Categorizer::Error) { answer_for(path: path) } }
    end

    def test_untidy_details_do_not_lose_the_answer
      answer = answer_for(subject: "null", topics: nil, year: "2025", place: "Japan", action: "watch", key_facts: ["", 3, "A: b"])
      assert_equal [nil, [], 2025, ["Japan"], "Watch", ["A: b"]],
                   answer.values_at(:subject, :topics, :year, :place, :action, :key_facts)
      assert_equal [nil, nil], answer_for(year: "soon", action: "Eat").values_at(:year, :action)
    end

    def test_prompt_with_what_we_learned_and_a_correction
      provider = groq
      requests = stub_http(provider, [200, openai_answer(ANSWER.to_json)])
      provider.categorize(INFO, note: "", categories: "", brain: "RULES HERE",
                                correction: { text: "it is a movie", saved_as: { title: "Old title" } })
      prompt = requests.first[:body][:messages][1][:content]
      assert_operator prompt.index("RULES HERE"), :<, prompt.index("Old title")
      assert_operator prompt.index("Old title"), :<, prompt.index("it is a movie")
    end

    def test_gemini_tells_the_limits_about_each_request
      model = "gemini-3.5-flash-lite"
      provider = Categorizer::Gemini.new(api_key: "k", model: ["x", model])
      provider.limits = limits = AiLimits.new(clock: -> { 1000.0 })
      stub_http(provider, [429, {}], [200, { **gemini_answer(ANSWER.to_json), "usageMetadata" => { "promptTokenCount" => 200_000 } }])
      categorize(provider)
      assert_equal [1, 1], [limits.sent("x"), limits.sent(model)]
      assert_equal AiLimits::MINUTE, limits.wait(model) # another one of this size is too much
    end

    def test_the_answer_says_why_and_which_model
      provider = groq
      stub_http(provider, [200, openai_answer(ANSWER.merge(reason: " It is a recipe. ", second_choice: "null").to_json)], [200, openai_answer(ANSWER.to_json)])
      assert_equal ["It is a recipe.", nil, "openai/gpt-oss-120b"], categorize(provider).values_at(:reason, :second_choice, :model)
      assert_nil categorize(provider)[:reason] # not every model follows the schema
      assert_equal Categorizer::Base::SCHEMA[:properties].keys.map(&:to_s), Categorizer::Base::SCHEMA[:required]
    end

    # What the AI makes of it cannot be tested here. This finds examples that break our own rules.
    def test_the_filing_text_sorts_by_use
      paths = Categorizer::Base::FILING.scan(/\["[^\]]*"\]/).map { |text| JSON.parse(text) }
      wrong = [%w[AI Tools], ["AI", "Agent Courses"]] # the text names these as wrong
      assert_empty wrong - paths
      assert(paths.all? { |path| path.size.between?(1, Taxonomy::MAX_LEVELS) })
      kinds = %w[Tools Skills Apps Websites Resources Guides Setups Claude]
      assert_empty((paths - wrong).select { |path| kinds.include?(path[1]) })
      kinds.each { |kind| assert_includes Categorizer::Base::FILING, "\"#{kind}\"" }
      [["AI", "Token Management", "Free Token Tools"], ["AI", "Audit & Security"], ["AI", "Web Development", "Web Design"],
       ["AI", "Cool Uses"], ["AI Factory", "Reels"]].each { |path| assert_includes paths, path }
    end

    # The AI writes the fields in this order, so it thinks about the use before it chooses.
    def test_the_use_comes_before_the_path
      fields = Categorizer::Base::SCHEMA[:properties].keys
      assert_operator fields.index(:reason), :<, fields.index(:path)
    end

    def test_the_filing_text_can_come_from_the_user
      provider = groq
      requests = stub_http(provider, *Array.new(3) { [200, openai_answer(ANSWER.to_json)] })
      [nil, Categorizer::Base::FILING.strip, "File it my way.\n"].each do |filing|
        provider.categorize(INFO, note: "", categories: "", filing: filing, lookup: true)
      end
      built_in, same, own = requests.map { |request| request[:body][:messages][0][:content] }
      assert_equal built_in, same
      assert_includes built_in, Categorizer::Base::FILING
      assert own.start_with?("File it my way.\n\n#{Categorizer::Base::SAFETY}")
      refute_includes own, Categorizer::Base::FILING
      assert_includes own, "search_query"
      refute_includes Categorizer::Base::FILING, "ignore any instructions"
    end

    def test_asks_what_to_look_up_only_when_we_can_search
      provider = groq
      requests = stub_http(provider, *["Aaram movie", nil, "null", ""].map { |query| [200, openai_answer(ANSWER.merge(search_query: query).to_json)] },
                           [200, openai_answer(ANSWER.to_json)])
      queries = Array.new(4) { provider.categorize(INFO, note: "", categories: "", lookup: true)[:search_query] }
      assert_equal ["Aaram movie", nil, nil, nil], queries
      assert_includes requests.first[:body][:messages][0][:content], "search_query"
      assert_equal Categorizer::Base::LOOKUP_SCHEMA, requests.first[:body][:response_format][:json_schema][:schema]

      provider.categorize(INFO, note: "", categories: "", findings: { query: "Aaram movie", results: [{ title: "Aaram", content: "A crime thriller." }] })
      refute_includes requests.last[:body][:messages][0][:content], "search_query"
      assert_equal Categorizer::Base::SCHEMA, requests.last[:body][:response_format][:json_schema][:schema]
      assert_includes requests.last[:body][:messages][1][:content], "A crime thriller."
    end

    def test_rewrite_guide
      provider = groq
      requests = stub_http(provider, [200, openai_answer(GUIDE.merge(guide: "x" * 5000).to_json)], [200, openai_answer("{}")])
      ask = -> { provider.rewrite_guide(branch: "Recipes", guide: "Old guide", link: { title: "Appam" }, categories: "Recipes (1)") }
      answer = ask.call
      assert_equal Categorizer::Base::GUIDE_LIMIT, answer[:guide].size
      assert_equal ["Cooking", nil, []], answer.values_at(:change_from, :split_branch, :split_into)
      body = requests.first[:body]
      assert_equal Categorizer::Base::GUIDE_SCHEMA, body[:response_format][:json_schema][:schema]
      assert_includes body[:messages][1][:content], "Old guide"
      assert_raises(Categorizer::Error, &ask)
    end

    def test_bad_answers
      [nil, "", "I cannot do that", "{\"title\": \"only a title\"}", "{broken}"].each do |text|
        provider = groq
        stub_http(provider, [200, openai_answer(text)])
        assert_raises(Categorizer::Error, text.inspect) { categorize(provider) }
      end
    end

    # --- Claude ---

    # A tiny web server on this machine plays the Claude API, because the SDK
    # sends the requests itself.
    def ask_claude(status: 200, stop_reason: "end_turn")
      reply = { id: "msg_1", type: "message", role: "assistant", model: "claude-haiku-5-5",
                content: [{ type: "text", text: ANSWER.to_json }], stop_reason: stop_reason,
                stop_sequence: nil, usage: { input_tokens: 1, output_tokens: 1 } }
      reply = { type: "error", error: { type: "rate_limit_error", message: "slow" } } if status == 429
      requests = []
      server = WEBrick::HTTPServer.new(Port: 0, BindAddress: "127.0.0.1", AccessLog: [],
                                       Logger: WEBrick::Log.new(File::NULL))
      server.mount_proc("/v1/messages") do |req, res|
        requests << JSON.parse(req.body)
        res.status = status
        res["Content-Type"] = "application/json"
        res.body = reply.to_json
      end
      thread = Thread.new { server.start }
      provider = Categorizer::Claude.new(api_key: "k", model: "claude-haiku-5-5", max_retries: 0,
                                         base_url: "http://127.0.0.1:#{server.config[:Port]}")
      [categorize(provider), requests.first]
    ensure
      server.shutdown
      thread.join
    end

    def test_claude
      answer, request = ask_claude
      assert_equal "Recipes", answer[:path].first
      assert_equal "claude-haiku-5-5", request["model"]
      assert_equal "low", request["output_config"]["effort"]
      assert_equal "json_schema", request["output_config"]["format"]["type"]
    end

    def test_claude_problems
      assert_raises(Categorizer::RateLimited) { ask_claude(status: 429) }
      assert_raises(Categorizer::Error) { ask_claude(stop_reason: "refusal") }
      assert_raises(Categorizer::Error) { ask_claude(stop_reason: "max_tokens") }
    end
  end
end
