require_relative "test_helper"
require "stringio"
require "tmpdir"
require_relative "../lib/kalavara_stash/telegram/message_handler"
require_relative "../lib/kalavara_stash/links/metadata"
require_relative "../lib/kalavara_stash/texts"

module KalavaraStash
  class TextsTest < Minitest::Test
    ACCEPTED = File.join(__dir__, "fixtures", "accepted_texts.json")
    UPDATE = "docker compose run --rm -e ACCEPT_TEXTS=1 kalavarastash ruby test/texts_test.rb".freeze

    # Texts from a file that the test can change.
    def with_file(text)
      Dir.mktmpdir do |folder|
        @path = File.join(folder, "message_formats.yml")
        @log = StringIO.new
        write(text)
        yield Texts.new(path: @path, logger: Logger.new(@log))
      end
    end

    # Every version gets another time, also when the test is faster than the clock of the disk.
    def write(text)
      File.write(@path, text)
      @time = (@time || Time.at(1_000_000)) + 1
      File.utime(@time, @time, @path)
    end

    def test_values
      with_file("a: '{name} has {count}, {nmae}'") do |texts|
        assert_equal "Anu has 3, {nmae}", texts["a", name: "Anu", count: 3, other: 1] # a wrong name stays visible
        assert_equal " has 0, {nmae}", texts["a", name: nil, count: 0]
      end
    end

    def test_optional_parts
      with_file("a: |\n  Saved: {name}[\n\n  On {date}][ ({who})]\nb: 'a [hidden] key'\nc: 'x[ {nmae}]'") do |texts|
        assert_equal "Saved: Tea\n\nOn 24 Dec", texts["a", name: "Tea", date: "24 Dec", who: ""]
        assert_equal "Saved: Tea (Anu)", texts["a", name: "Tea", date: nil, who: "Anu"]
        assert_equal "a [hidden] key", texts["b"]
        assert_equal "x {nmae}", texts["c", name: nil]
      end
    end

    def test_values_are_never_read_as_a_format
      with_file("a: '{title} by {name}'") do |texts|
        assert_equal "[{name}] \\1 {x} by Anu", texts["a", title: "[{name}] \\1 {x}", name: "Anu"]
      end
    end

    def test_reads_values_from_a_message
      with_file("ask: |\n  Sort? (a+b)\n  Branch: {branch}[ - {more}]\n  Links: {count}\nhead: '[{group}: ]{title} ({whose})'\nfind: 'Results for \"{word}\"'") do |texts|
        text = texts["ask", branch: "Tech > AI", more: nil, count: 3]
        assert_equal "Tech > AI", texts.pattern("ask", last: :branch).match(text)[:branch]
        assert_nil texts.pattern("ask", last: :branch).match("Something else")
        heading = texts.pattern("head", last: :whose, title: "find")
        ["", "Group: "].each { |group| assert_equal 'a "b" (c)', heading.match("#{group}Results for \"a \"b\" (c)\" (everyone)\nmore")[:word] }
      end
    end

    def test_an_edit_works_without_a_restart
      with_file("a: one") do |texts|
        version = texts.version
        assert_equal "one", texts["a"]
        write("a: two")
        assert_equal "two", texts["a"]
        refute_equal version, texts.version
      end
    end

    def test_a_mistake_keeps_the_last_good_text
      with_file("g:\n  a: one\n  b: two\n  c: three") do |texts|
        ["g: [", "", "just words", "g:\n  a: 'open"].each do |broken|
          write(broken)
          assert_equal "one", texts["g.a"], broken
        end
        assert_equal 4, @log.string.scan("keeps the last good texts").size

        write("g:\n  a: No\n  b: ''\n  d: new") # not a text, empty, and c is gone
        assert_equal %w[one two three new], %w[g.a g.b g.c g.d].map { |key| texts[key] }
        ["g.a must be a text", "g.b must be a text", "g.c is missing"].each { |problem| assert_includes @log.string, problem }

        File.delete(@path)
        assert_equal "one", texts["g.a"]
        write("g:\n  a: 1st\n  b: 2nd\n  c: 3rd")
        assert_equal "1st", texts["g.a"]
      end
    end

    def test_a_mistake_at_the_start_is_explained
      ["a: [", "", "a: ", "a: 5"].each { |text| assert_raises(Texts::Error, text) { with_file(text) { nil } } }
      assert_raises(Texts::Error) { Texts.new(path: "/does/not/exist.yml") }
    end

    def test_an_unknown_key_does_not_stop_the_bot
      with_file("a: one") { |texts| assert_equal "{b.c}", texts["b.c"] }
      assert_includes @log.string, "b.c is missing"
    end

    # --- The real file ---

    def test_the_code_uses_every_text_and_no_other
      code = Dir[File.expand_path("../lib/**/*.rb", __dir__)].map { |file| File.read(file) }.join
      used = code.scan(/"([a-z_]+\.[a-z_]+)"/).flatten
      groups = code.scan(/Texts(?:\.lines\(|\[)"([a-z_]+\.)#\{/).flatten.uniq # "commands.#{command}"
      known = Texts.new.to_h.keys
      assert_empty code.scan(/Texts(?:\.lines\(|\.pattern\(|\[)"([a-z_.]+)"/).flatten - known
      assert_empty(known.reject { |key| used.include?(key) || groups.any? { |group| key.start_with?(group) } })
    end

    # So that nobody changes a text by mistake.
    def test_every_change_of_a_text_is_accepted
      texts = Texts.new.to_h
      File.write(ACCEPTED, "#{JSON.pretty_generate(texts)}\n") if ENV["ACCEPT_TEXTS"]
      accepted = JSON.parse(File.read(ACCEPTED))
      changed = (texts.keys | accepted.keys).reject { |key| texts[key] == accepted[key] }
      assert_empty changed, "These texts changed. If that is right, run: #{UPDATE}\n"
    end

    # --- The bot with other texts ---

    class FakeApi
      attr_reader :menus, :sent

      def initialize
        @menus = []
        @sent = []
      end

      def set_my_commands(commands:) = @menus << commands
      def send_message(**message) = @sent << message
    end

    # Runs the block with a copy of the real file, which #replace can change.
    def with_real_texts
      with_file(File.read(Texts::FILE)) do |texts|
        before = Texts.instance_variable_get(:@default)
        Texts.instance_variable_set(:@default, texts)
        yield
      ensure
        Texts.instance_variable_set(:@default, before)
      end
    end

    def replace(old, new)
      text = File.read(@path)
      assert_includes text, old
      write(text.sub(old, new))
    end

    def test_new_texts_reach_the_menu_and_old_buttons_still_work
      with_real_texts do
        api = FakeApi.new
        handler = MessageHandler.new(api: api, store: nil, taxonomy: Taxonomy.new, metadata: nil, categorizer: nil,
                                     users: Users.new(allowed_ids: [1]), logger: Logger.new(nil))
        handler.publish_commands
        replace('recent: "🕒 Latest links"', 'recent: "🕒 Newest links"')
        replace('help: "❓ Help"', 'help: "❓ What can I do?"')
        ["❓ Help", "❓ What can I do?"].each do |label| # the first one is still on the phone
          handler.handle(Telegram::Bot::Types::Message.new(message_id: 1, date: 0, chat: { id: 1, type: "private" },
                                                           from: { id: 1, is_bot: false, first_name: "Test" }, text: label))
          assert api.sent.last[:text].start_with?("KalavaraStash\n"), label
        end
        assert_equal 2, api.menus.size
        assert_includes api.menus.last, { command: "recent", description: "🕒 Newest links" }
        assert_equal "❓ What can I do?", api.sent.last[:reply_markup][:keyboard].last.last[:text]
      end
    end

    def test_the_link_to_notion_follows_the_first_word
      { "Saved: Food" => 5, "✅ Saved" => 1, "🏺 Saved" => 2, "Kept" => 4 }.each do |text, length| # in UTF-16
        assert_equal length, DeleteButtons.saved_link("0" * 32, text).first[:length], text
      end
    end
  end
end
