require "json"
require "net/http"
require "uri"

module KalavaraStash
  # A tiny helper for GET requests. It never raises for network problems:
  # it returns nil, and the caller continues with what it already has.
  module HttpClient
    Response = Struct.new(:body, :content_type, :charset, :url, keyword_init: true)

    # We say honestly that we are a bot. Instagram even needs this: it puts the
    # caption in the page for link-preview bots, but not for normal browsers.
    HEADERS = {
      "User-Agent" => "KalavaraStash/1.0",
      "Accept" => "text/html,application/json;q=0.9,*/*;q=0.8",
      "Accept-Language" => "en"
    }.freeze

    MAX_BYTES = 3_000_000 # stop reading very large pages
    MAX_REDIRECTS = 5

    NETWORK_ERRORS = [
      SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError,
      Net::ProtocolError, Net::HTTPBadResponse, Zlib::Error, URI::Error, ArgumentError
    ].freeze

    def self.get(url, headers = {})
      (MAX_REDIRECTS + 1).times do
        uri = URI.parse(url)
        return nil unless uri.is_a?(URI::HTTP) && uri.host # http and https only

        result = request(uri, headers)
        return result unless result.is_a?(String)

        url = URI.join(url, result).to_s # result is a redirect address: follow it
      end
      nil # too many redirects
    rescue *NETWORK_ERRORS
      nil
    end

    def self.get_json(url, headers = {})
      response = get(url, headers)
      response && JSON.parse(response.body)
    rescue JSON::ParserError
      nil
    end

    # Returns a Response, a redirect address (String), or nil.
    def self.request(uri, headers)
      options = { use_ssl: uri.scheme == "https", open_timeout: 5, read_timeout: 10 }
      Net::HTTP.start(uri.host, uri.port, **options) do |http|
        http.request(Net::HTTP::Get.new(uri, HEADERS.merge(headers))) do |res|
          return res["location"] if res.is_a?(Net::HTTPRedirection)
          return nil unless res.is_a?(Net::HTTPSuccess)
          # Skip videos, PDFs and other files: there is no text for us in them.
          return nil unless res.content_type.to_s.match?(/html|json|xml|text/)

          return Response.new(body: read_limited(res), content_type: res.content_type,
                              charset: res.type_params["charset"], url: uri.to_s)
        end
      end
    end
    private_class_method :request

    def self.read_limited(res)
      body = +""
      res.read_body do |chunk|
        body << chunk
        return body if body.bytesize >= MAX_BYTES
      end
      body
    end
    private_class_method :read_limited
  end
end
