require "nokogiri"
require "uri"
require_relative "http_client"

module KalavaraStash
  # Collects information about a link: title, description, image and so on.
  # Every step may fail (private post, website down); then the fields stay empty.
  class Metadata
    Info = Struct.new(:url, :platform, :title, :description, :author, :site_name,
                      :thumbnail, :tags, :text, keyword_init: true) do
      # True when we found nothing that says what the link is about.
      def empty?
        [title, description, text].all? { |value| value.to_s.strip.empty? }
      end
    end

    PAGE_TEXT_LIMIT = 8000
    # Titles of login or error pages. They say nothing about the link.
    GENERIC_TITLE = /\A\W*(instagram|youtube|login\W+instagram|page not found\W+instagram)\W*\z/i

    def initialize(youtube_api_key: nil, http: HttpClient)
      @youtube_api_key = youtube_api_key
      @http = http # tests pass a fake here, so they need no network
    end

    def fetch(url)
      info = case self.class.platform(url)
             when "YouTube" then youtube(url)
             when "Instagram" then instagram(url)
             else web(url)
             end
      info || Info.new(url: url, platform: self.class.platform(url))
    end

    # "Instagram", "YouTube" or "Web"
    def self.platform(url)
      host = URI.parse(url).host.to_s.downcase
      return "YouTube" if host.match?(/(\A|\.)(youtube\.com|youtu\.be)\z/)
      return "Instagram" if host.match?(/(\A|\.)instagram\.com\z/)

      "Web"
    rescue URI::InvalidURIError
      "Web"
    end

    # The video id from watch, youtu.be, shorts, live and embed links.
    def self.youtube_id(url)
      url[%r{(?:youtu\.be/|/shorts/|/live/|/embed/|[?&]v=)([\w-]{11})}, 1]
    end

    # --- YouTube ---------------------------------------------------------------

    def youtube(url)
      id = self.class.youtube_id(url)
      return web(url) unless id # a channel or playlist page

      video_url = "https://www.youtube.com/watch?v=#{id}"
      data = @http.get_json("https://www.youtube.com/oembed?#{URI.encode_www_form(url: video_url, format: 'json')}")
      info = Info.new(url: url, platform: "YouTube", site_name: "YouTube")
      if data
        info.title = data["title"]
        info.author = data["author_name"]
        info.thumbnail = data["thumbnail_url"]
      end
      add_youtube_details(info, id) if @youtube_api_key
      info
    end

    # Optional: the official YouTube API also gives the description and tags.
    def add_youtube_details(info, id)
      data = @http.get_json("https://www.googleapis.com/youtube/v3/videos?part=snippet&id=#{id}",
                            "X-Goog-Api-Key" => @youtube_api_key)
      snippet = data&.dig("items", 0, "snippet")
      return unless snippet

      info.title ||= snippet["title"]
      info.author ||= snippet["channelTitle"]
      info.description = snippet["description"].to_s[0, PAGE_TEXT_LIMIT]
      info.tags = snippet["tags"]&.first(15)
    end

    # --- Instagram -------------------------------------------------------------

    # The post page has the caption in its og:title:
    #   Some Name on Instagram: "the caption"
    # (Instagram's official oEmbed endpoint does not return the caption.)
    def instagram(url)
      info = web(url)
      return unless info

      info.text = nil # the visible page is only menus and buttons
      if (match = info.title.to_s.match(/\A(.+?) on Instagram: "(.*)"\s*\z/m))
        info.author = match[1]
        info.title = nil
        info.description = match[2]
      end
      info
    end

    # --- Any web page ----------------------------------------------------------

    def web(url)
      response = @http.get(url)
      return unless response

      info = parse_html(response.body, url: response.url, charset: response.charset)
      info.url = url
      info.platform = self.class.platform(url)
      info
    end

    # Reads the title, description, image and main text from HTML.
    def parse_html(html, url:, charset: nil)
      # Most pages are UTF-8, also when they forget to say so.
      charset ||= "UTF-8" if html.dup.force_encoding("UTF-8").valid_encoding?
      doc = Nokogiri::HTML(html, nil, charset)

      title = meta(doc, "og:title") || clean(doc.at_css("head title")&.text)
      title = nil if title&.match?(GENERIC_TITLE)
      paragraphs = doc.css("p").map { |p| clean(p.text) }.compact

      Info.new(
        url: url,
        title: title,
        description: meta(doc, "og:description") || meta(doc, "description"),
        site_name: meta(doc, "og:site_name"),
        thumbnail: absolute_url(url, meta(doc, "og:image")),
        text: clean(paragraphs.join(" ")[0, PAGE_TEXT_LIMIT])
      )
    end

    private

    # <meta property="og:title" content="..."> or <meta name="description" content="...">
    def meta(doc, name)
      clean(doc.at_css(%(meta[property="#{name}"], meta[name="#{name}"]))&.[]("content"))
    end

    # Tidies whitespace. Returns nil for empty text.
    def clean(text)
      text = text.to_s.gsub(/[[:space:]]+/, " ").strip
      text.empty? ? nil : text
    end

    def absolute_url(page_url, link)
      link && URI.join(page_url, link).to_s
    rescue URI::Error
      nil
    end
  end
end
