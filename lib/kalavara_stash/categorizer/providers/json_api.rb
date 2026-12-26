require "json"
require "net/http"
require "timeout"
require "uri"
require_relative "base"

module KalavaraStash
  module Categorizer
    # A small helper for providers that we call directly over HTTP.
    module JsonApi
      READ_TIMEOUT = 180 # seconds: a model that thinks a lot needs time

      private

      # Returns [status, answer as a Hash]
      def post_json(url, headers, body)
        uri = URI(url)
        request = Net::HTTP::Post.new(uri, headers.merge("Content-Type" => "application/json"))
        request.body = JSON.generate(body)
        response = with_time_limit do
          Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: READ_TIMEOUT) { |http| http.request(request) }
        end
        [response.code.to_i, parse_hash(response.body)]
      rescue SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError => e
        raise Error, Texts["ai_errors.unreachable", name: name, reason: e.class]
      end

      # read_timeout starts again with every byte, so the wait for a backup needs a real limit.
      def with_time_limit(&) = models.size > 1 ? Timeout.timeout(Base::MODEL_TIMEOUT, &) : yield

      def parse_hash(body)
        data = JSON.parse(body.to_s)
        data.is_a?(Hash) ? data : {}
      rescue JSON::ParserError
        {} # for example an HTML error page
      end

      # The providers explain an error in error.message. Keep it short.
      def error_details(data)
        error = data["error"]
        error["message"].to_s[0, 200] if error.is_a?(Hash)
      end
    end
  end
end
