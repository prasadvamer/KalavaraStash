require "minitest/autorun"
require "json"
require "logger"
require "telegram/bot"

def fixture(name)
  File.read(File.join(__dir__, "fixtures", name))
end

# Stands in for HttpClient. pages: { "part of the url" => "body" }
class FakeHttp
  attr_reader :requests

  def initialize(pages = {})
    @pages = pages
    @requests = []
  end

  def get(url, _headers = {})
    @requests << url
    body = @pages.find { |part, _body| url.include?(part) }&.last
    body && KalavaraStash::HttpClient::Response.new(body: body.dup, url: url)
  end

  def get_json(url, headers = {})
    response = get(url, headers)
    response && JSON.parse(response.body)
  end
end
