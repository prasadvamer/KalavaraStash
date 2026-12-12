require_relative "../test_helper"
require_relative "../../lib/kalavara_stash/links/metadata"

module KalavaraStash
  class MetadataTest < Minitest::Test
    def test_platform
      assert_equal "YouTube", Metadata.platform("https://youtu.be/abcdefghijk")
      assert_equal "YouTube", Metadata.platform("https://m.youtube.com/watch?v=abcdefghijk")
      assert_equal "Instagram", Metadata.platform("https://www.instagram.com/reel/ABC/")
      assert_equal "Web", Metadata.platform("https://notyoutube.com/")
      assert_equal "Web", Metadata.platform("https://example.com/youtube.com")
    end

    def test_youtube_id
      %w[
        https://www.youtube.com/watch?v=abcdefghijk https://www.youtube.com/watch?t=5&v=abcdefghijk
        https://youtu.be/abcdefghijk https://www.youtube.com/shorts/abcdefghijk
      ].each { |url| assert_equal "abcdefghijk", Metadata.youtube_id(url), url }
      assert_nil Metadata.youtube_id("https://www.youtube.com/@channel")
    end

    def test_youtube
      http = FakeHttp.new("youtube.com/oembed" => fixture("youtube_oembed.json"))
      info = Metadata.new(http: http).fetch("https://youtu.be/abcdefghijk")
      assert_equal "Sample Video", info.title
      assert_equal "Sample Channel", info.author
      assert_equal 1, http.requests.size # no API key: the YouTube API is not called
    end

    def test_youtube_with_api_key
      details = { items: [{ snippet: { description: "All about tea", tags: %w[tea munnar] } }] }.to_json
      http = FakeHttp.new("youtube.com/oembed" => fixture("youtube_oembed.json"), "googleapis.com" => details)
      info = Metadata.new(youtube_api_key: "test", http: http).fetch("https://youtu.be/abcdefghijk")
      assert_equal "All about tea", info.description
      assert_equal %w[tea munnar], info.tags
    end

    def test_instagram_caption
      http = FakeHttp.new("instagram.com" => fixture("instagram_post.html"))
      info = Metadata.new(http: http).fetch("https://www.instagram.com/reel/ABC/")
      assert_equal "Instagram", info.platform
      assert_equal "Sample Kitchen", info.author
      assert_equal "Soft appam with coconut milk 🥥 Soak the rice overnight! #kerala", info.description
      assert_equal "https://cdn.example.com/appam.jpg?a=1&b=2", info.thumbnail
      refute info.empty?
    end

    def test_instagram_login_page_counts_as_empty
      http = FakeHttp.new("instagram.com" => fixture("instagram_login.html"))
      assert Metadata.new(http: http).fetch("https://www.instagram.com/reel/ABC/").empty?
    end

    def test_web_page
      http = FakeHttp.new("example.com" => fixture("article.html"))
      info = Metadata.new(http: http).fetch("https://example.com/blog/blocks")
      assert_equal "Web", info.platform
      assert_equal "Understanding Ruby Blocks", info.title
      assert_equal "Blocks, procs and lambdas explained.", info.description
      assert_equal "Sample Blog", info.site_name
      assert_equal "https://example.com/images/cover.png", info.thumbnail
      assert_equal "A block is a piece of code. You pass it to a method. മലയാളം", info.text
    end

    def test_unreachable_page
      info = Metadata.new(http: FakeHttp.new).fetch("https://example.com/")
      assert info.empty?
      assert_equal "Web", info.platform
    end
  end
end
