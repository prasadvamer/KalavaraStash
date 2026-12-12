require_relative "../test_helper"
require_relative "../../lib/kalavara_stash/links/link_extractor"

module KalavaraStash
  class LinkExtractorTest < Minitest::Test
    Entity = Struct.new(:type, :offset, :length, :url)

    def test_url_entity_and_note
      text = "try this https://example.com/a on sunday"
      result = LinkExtractor.extract(text, [Entity.new("url", 9, 21)])
      assert_equal ["https://example.com/a"], result.urls
      assert_equal "try this on sunday", result.note
    end

    # An emoji counts as two positions in Telegram.
    def test_emoji_before_the_link
      result = LinkExtractor.extract("🍛🍛 https://example.com/a yum", [Entity.new("url", 5, 21)])
      assert_equal ["https://example.com/a"], result.urls
      assert_equal "🍛🍛 yum", result.note
    end

    def test_text_link_keeps_the_word_as_note
      result = LinkExtractor.extract("biryani recipe", [Entity.new("text_link", 0, 7, "https://example.com/b")])
      assert_equal ["https://example.com/b"], result.urls
      assert_equal "biryani recipe", result.note
    end

    def test_several_links_keep_their_order
      text = "https://a.com and https://b.com"
      result = LinkExtractor.extract(text, [Entity.new("url", 0, 13), Entity.new("url", 18, 13)])
      assert_equal ["https://a.com", "https://b.com"], result.urls
      assert_equal "and", result.note
    end

    def test_link_without_entity
      result = LinkExtractor.extract("see (https://example.com/a).")
      assert_equal ["https://example.com/a"], result.urls
    end

    def test_no_link
      result = LinkExtractor.extract("just words")
      assert_empty result.urls
      assert_equal "just words", result.note
    end

    def test_clean
      assert_equal "https://youtu.be/abcdefghijk", LinkExtractor.clean("https://youtu.be/abcdefghijk?si=xyz")
      assert_equal "https://www.youtube.com/watch?v=abcdefghijk",
                   LinkExtractor.clean("https://www.youtube.com/watch?v=abcdefghijk&utm_source=x")
      assert_equal "https://example.com", LinkExtractor.clean("example.com")
      assert_equal "https://ml.wikipedia.org/wiki/%E0%B4%95", LinkExtractor.clean("https://ml.wikipedia.org/wiki/ക")
    end
  end
end
