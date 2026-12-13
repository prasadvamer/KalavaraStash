require_relative "test_helper"
require_relative "../lib/kalavara_stash/log"

module KalavaraStash
  class LogTest < Minitest::Test
    def test_default_level_and_setting
      assert Log.build(nil, default: "debug", io: StringIO.new).debug?
      refute Log.build("", default: "info", io: StringIO.new).debug?
      assert_equal Logger::WARN, Log.build(" WARN ", default: "debug", io: StringIO.new).level
    end

    def test_unknown_level
      error = assert_raises(Log::Error) { Log.build("loud", default: "info") }
      assert_includes error.message, "LOG_LEVEL=loud"
    end

    def test_short_lines
      io = StringIO.new
      Log.build(nil, default: "info", io: io).info("Hello")
      assert_match(/\A\d{4}-\d\d-\d\d \d\d:\d\d:\d\d INFO  Hello\n\z/, io.string)
    end

    def test_preview_is_one_short_line
      assert_equal '"a b"', Log.preview("a\n\n b")
      assert_equal "\"#{'x' * 9}…\"", Log.preview("x" * 50, 10)
    end
  end
end
