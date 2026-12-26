require "json"
require "net/http"
require "openssl"
require "uri"
require_relative "../texts"

module KalavaraStash
  # GET requests for the status checks of /ai. Somebody is waiting, so it gives up early.
  module StatusHttp
    class Error < StandardError; end

    # Returns [status, answer as a Hash]
    def self.get(url, headers)
      uri = URI(url)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 4, read_timeout: 6) do |http|
        http.request(Net::HTTP::Get.new(uri, headers))
      end
      data = JSON.parse(response.body.to_s)
      [response.code.to_i, data.is_a?(Hash) ? data : {}]
    rescue JSON::ParserError
      [response.code.to_i, {}] # for example an HTML error page
    rescue Timeout::Error
      raise Error, Texts["status.timeout"]
    rescue SystemCallError, SocketError, IOError, OpenSSL::SSL::SSLError, Net::ProtocolError, Net::HTTPBadResponse
      raise Error, Texts["status.no_connection"]
    end
  end
end
