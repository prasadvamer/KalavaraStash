require "json"
require "net/http"
require "uri"

module KalavaraStash
  # Searches the web with Tavily (tavily.com), to find out what a link or a text is about.
  # Like HttpClient it never raises: without results the bot continues with what it has.
  class WebSearch
    URL = "https://api.tavily.com/search".freeze
    MAX_RESULTS = 5
    RESULT_LIMIT = 1200 # characters of each result that the AI gets
    QUERY_LIMIT = 300
    NETWORK_ERRORS = [SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError,
                      Net::ProtocolError, Net::HTTPBadResponse, JSON::ParserError].freeze

    def initialize(api_key:, logger:)
      @api_key = api_key
      @logger = logger
    end

    # Returns a list of { title: "...", content: "..." }, empty when nothing was found.
    def search(query)
      status, data = post(query: query[0, QUERY_LIMIT], search_depth: "basic", max_results: MAX_RESULTS)
      unless status == 200 && data.is_a?(Hash)
        @logger.warn("Web search: #{problem(status)}")
        return []
      end
      Array(data["results"]).grep(Hash).filter_map do |result|
        content = result["content"].to_s.strip
        { title: result["title"].to_s, content: content[0, RESULT_LIMIT] } unless content.empty?
      end
    rescue *NETWORK_ERRORS => e
      @logger.warn("Web search: no answer from Tavily (#{e.class})")
      []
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
      when 401, 403 then "Tavily rejected the key. Check TAVILY_API_KEY."
      when 429, 432, 433 then "the limit of Tavily is reached (#{status})."
      else "Tavily error #{status}."
      end
    end
  end
end
