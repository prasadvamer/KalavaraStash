require "uri"

module KalavaraStash
  # Finds the links in a Telegram message. The rest of the text is the user's note.
  module LinkExtractor
    Result = Struct.new(:urls, :note, keyword_init: true)

    URL_PATTERN = %r{https?://[^\s<>"]+}i
    # Parameters that only track who shared the link. Removing them is safe.
    TRACKING = /\A(utm_\w+|igshid|igsh|si|fbclid|gclid)\z/i

    # entities: Telegram's list of "special" text parts (links, bold, ...).
    def self.extract(text, entities = [])
      # Telegram counts positions in UTF-16 units. An emoji is 2 units there but
      # 1 character in Ruby, so we cut the text in its UTF-16 form.
      utf16 = text.to_s.encode("UTF-16LE", invalid: :replace, undef: :replace)
      links = (entities || []).select { |e| %w[url text_link].include?(e.type) }
      urls = []

      # Go backwards: removing a later link does not move the earlier ones.
      links.sort_by(&:offset).reverse_each do |entity|
        start = entity.offset * 2
        length = entity.length * 2
        if entity.type == "text_link" # a word with a hidden link: keep the word as note
          urls.unshift(entity.url)
        else
          urls.unshift(utf16.byteslice(start, length).encode("UTF-8"))
          utf16 = utf16.byteslice(0, start) + utf16.byteslice((start + length)..)
        end
      end

      note = utf16.encode("UTF-8")
      # Also catch links that Telegram did not mark.
      note = note.gsub(URL_PATTERN) do |match|
        url = match.sub(/[.,;:!?)\]}'"]+\z/, "")
        urls << url
        match.delete_prefix(url)
      end

      Result.new(urls: urls.map { |url| clean(url) }.uniq, note: note.gsub(/\s+/, " ").strip)
    end

    # "youtu.be/abc?si=123" -> "https://youtu.be/abc"
    def self.clean(url)
      url = "https://#{url}" unless url.match?(%r{\A[a-z][a-z0-9+.-]*://}i)
      # Percent-encode characters such as Malayalam letters; URI needs plain ASCII.
      url = url.gsub(/[^\x21-\x7E]/) { |char| char.bytes.map { |b| format("%%%02X", b) }.join }

      uri = URI.parse(url)
      if uri.query
        kept = uri.query.split("&").reject { |pair| pair.split("=").first.to_s.match?(TRACKING) }
        uri.query = kept.empty? ? nil : kept.join("&")
      end
      uri.to_s
    rescue URI::InvalidURIError
      url
    end
  end
end
