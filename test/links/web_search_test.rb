require_relative "../test_helper"
require "stringio"
require_relative "../../lib/kalavara_stash/links/web_search"
require_relative "../../lib/kalavara_stash/status/last_error"

module KalavaraStash
  class WebSearchTest < Minitest::Test
    def setup
      @log = StringIO.new
      @search = WebSearch.new(api_key: "secret", logger: Logger.new(@log), last_error: @last_error = LastError.new)
    end

    # Replaces the network. answer: [status, data], or an error
    def stub(answer)
      requests = []
      @search.define_singleton_method(:post) do |body|
        requests << body
        answer.is_a?(Class) ? raise(answer) : answer
      end
      requests
    end

    def test_results
      requests = stub([200, { "results" => [{ "title" => "Aaram", "url" => "https://example.com", "content" => "A thriller. " * 500 },
                                            { "title" => "Empty", "content" => "" }] }])
      results = @search.search("x" * 1000)
      assert_equal ["Aaram"], results.map { |result| result[:title] }
      assert_equal WebSearch::RESULT_LIMIT, results.first[:content].size
      assert_equal ["basic", WebSearch::QUERY_LIMIT], [requests.first[:search_depth], requests.first[:query].size]
    end

    def test_remembers_the_last_error
      { [200, { "results" => [] }] => nil, [432, nil] => "the limit is reached (432)",
        SocketError => "no answer (SocketError)" }.each do |answer, message|
        stub(answer)
        @search.search("Aaram")
        message ? assert_equal(message, @last_error.entry.message) : assert_nil(@last_error.entry)
      end
    end

    def test_problems_give_no_results
      [[401, nil], [432, nil], [500, nil], [200, []], [200, {}], [200, { "results" => nil }],
       Net::ReadTimeout, SocketError, JSON::ParserError].each do |answer|
        stub(answer)
        assert_equal [], @search.search("Aaram"), answer.inspect
      end
      assert_includes @log.string, "Check TAVILY_API_KEY"
      assert_includes @log.string, "limit of Tavily"
      refute_includes @log.string, "secret"
    end
  end
end
