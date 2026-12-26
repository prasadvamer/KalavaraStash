require "json"
require "net/http"
require "uri"
require_relative "../texts"

module KalavaraStash
  # Searches the web with Tavily (tavily.com), to find out what a link or a text is about.
  # Like HttpClient it never raises: without results the bot continues with what it has.
  class WebSearch
    class Error < StandardError; end # only from #live_status

    SERVICE = "Tavily".freeze
    URL = "https://api.tavily.com/search".freeze
    USAGE_URL = "https://api.tavily.com/usage".freeze
    MAX_RESULTS = 5
    RESULT_LIMIT = 1200 # characters of each result that the AI gets
    QUERY_LIMIT = 300
    NETWORK_ERRORS = [SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError,
                      Net::ProtocolError, Net::HTTPBadResponse, JSON::ParserError].freeze

    # last_error: a LastError, or nil
    def initialize(api_key:, logger:, last_error: nil)
      @api_key = api_key
      @last_error = last_error
      @logger = logger
    end

    # Returns a list of { title: "...", content: "..." }, empty when nothing was found.
    def search(query)
      status, data = post(query: query[0, QUERY_LIMIT], search_depth: "basic", max_results: MAX_RESULTS)
      unless status == 200 && data.is_a?(Hash)
        @logger.warn("Web search: #{problem(status)}")
        @last_error&.record(SERVICE, problem(status))
        return []
      end
      Array(data["results"]).grep(Hash).filter_map do |result|
        content = result["content"].to_s.strip
        { title: result["title"].to_s, content: content[0, RESULT_LIMIT] } unless content.empty?
      end
    rescue *NETWORK_ERRORS => e
      @logger.warn("Web search: no answer from Tavily (#{e.class})")
      @last_error&.record(SERVICE, Texts["web_search_errors.no_answer", reason: e.class])
      []
    end

    # Asks Tavily about the key and the used credits. This is not a search.
    # http: see StatusHttp. Returns Tavily's answer, or raises an Error.
    def live_status(http)
      status, data = http.get(USAGE_URL, { "Authorization" => "Bearer #{@api_key}" })
      raise Error, problem(status) unless status == 200

      data
    end

    private

    # Returns [status, answer]
    def post(body)
      uri = URI(URL)
      request = Net::HTTP::Post.new(uri, "Authorization" => "Bearer #{@api_key}", "Content-Type" => "application/json")
      request.body = JSON.generate(body)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 15) { |http| http.request(request) }
      status = response.code.to_i
      [status, (JSON.parse(response.body) if status == 200)]
    end

    def problem(status)
      case status
      when 401, 403 then Texts["web_search_errors.wrong_key"]
      when 429, 432, 433 then Texts["web_search_errors.limit", status: status]
      else Texts["web_search_errors.other", status: status]
      end
    end
  end
end
