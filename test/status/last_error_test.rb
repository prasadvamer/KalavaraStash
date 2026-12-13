require_relative "../test_helper"
require "stringio"
require "tmpdir"
require_relative "../../lib/kalavara_stash/status/last_error"

module KalavaraStash
  class LastErrorTest < Minitest::Test
    def setup
      @now = Time.utc(2026, 12, 13, 5)
      @dir = Dir.mktmpdir
      @path = File.join(@dir, "data", "last_error.json")
      @log = StringIO.new
    end

    def teardown = FileUtils.remove_entry(@dir)

    def last_error(path: @path) = LastError.new(path: path, logger: Logger.new(@log), clock: -> { @now })

    def shown(service, text) = last_error(path: nil).tap { |error| error.record(service, text) }.entry.message

    def test_keeps_the_newest_after_a_restart
      error = last_error
      assert_nil error.entry
      error.record("Tavily", "Tavily error 500.")
      error.record("Notion", "Notion error 502: busy")
      assert_equal [@now, "Notion", "error 502: busy"], last_error.entry.to_a
    end

    def test_a_broken_file_is_no_error
      FileUtils.mkdir_p(File.dirname(@path))
      ["{broken", "[]", "{}", "1", '{"time": "soon", "service": "a", "message": "b"}', '{"time": 5, "service": "a", "message": "b"}'].each do |content|
        File.write(@path, content)
        assert_nil last_error.entry, content
      end
      assert_includes @log.string, "Cannot read"
    end

    def test_a_file_that_cannot_be_written_stops_nothing
      File.write(File.join(@dir, "data"), "a file, not a folder")
      error = last_error
      error.record("Notion", "busy")
      assert_equal "busy", error.entry.message
      assert_includes @log.string, "Cannot write"
    end

    def test_short_messages_without_the_name
      assert_equal "The free limit (or rate limit) is reached",
                   shown("OpenRouter", "The free limit (or rate limit) of OpenRouter is reached. Try again later.")
      assert_equal "rejected the API key", shown("Groq", "Groq rejected the API key.")
      assert_equal LastError::MESSAGE_LIMIT, shown("Groq", "a b " * 200).size
    end

    def test_no_keys
      ["Wrong key: sk-or-v1-abc123.", "Incorrect sk-ab***xyz", "Bearer abc", "key tvly-dev-12ab", "AIzaSyB1234",
       "x 0123456789abcdef0123456789abcdef"].each do |text|
        refute_match(/abc|xyz|12ab|SyB/, shown("Groq", text), text)
      end
    end
  end
end
