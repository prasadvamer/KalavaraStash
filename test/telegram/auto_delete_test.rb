require "stringio"
require "tmpdir"
require_relative "../test_helper"
require_relative "../revisits/revisit_fakes"
require_relative "../../lib/kalavara_stash/links/metadata"
require_relative "../../lib/kalavara_stash/telegram/auto_delete"
require_relative "../../lib/kalavara_stash/telegram/message_handler"
require_relative "../../lib/kalavara_stash/users"

module KalavaraStash
  # The times, and which messages of the bot are temporary.
  class AutoDeleteTest < Minitest::Test
    ME = 1
    FRIEND = 3
    STRANGER = 9
    LINK = "0123abcd0123abcd0123abcd0123abcd".freeze
    LINE = "👋 Send me a link or text for later, I'll manage it for you!".freeze
    COMMAND = 1 # the message id of everything that the user sends

    class FakeApi
      attr_reader :sent, :edited, :deleted
      attr_accessor :delete_error, :send_error

      def initialize
        @sent = []
        @edited = []
        @deleted = []
      end

      # The first message of the bot has the id 101.
      def send_message(**message)
        raise send_error if send_error

        @sent << message
        Struct.new(:message_id).new(100 + @sent.size)
      end

      def delete_message(chat_id:, message_id:)
        raise delete_error if delete_error

        @deleted << message_id
      end

      def edit_message_text(**message) = @edited << message
      def edit_message_reply_markup(**) = true
      def answer_callback_query(**) = true
      def send_chat_action(**) = nil
      def last_id = 100 + @sent.size
    end

    class FakeStore
      attr_accessor :items, :error

      def initialize = @items = []

      def save(**link)
        @items << NotionStore::Item.new(id: LINK, **link.slice(:title, :url, :path, :saved_by_id))
        LINK
      end

      def find(id) = @items.find { |item| item.id == id }
      def trash(id) = @items.delete(find(id))
      def update(*, **) = nil
      def all_in(_path) = @items

      def latest(**)
        raise error if error

        @items
      end

      def search(*, **) = @items
    end

    class FakeCategorizer
      def name = "Fake"
      def model = "test-model"
      def categorize(*, **) = { title: "Appam", path: %w[Recipes Breakfast], summary: "How to make appam.", tags: [], confidence: "high" }
    end

    def setup
      @api = FakeApi.new
      @store = FakeStore.new
      @revisits = FakeRevisits.new
      @log = StringIO.new
      @seconds = 0
      logger = Log.build("info", default: "info", io: @log)
      @auto_delete = AutoDelete.new(api: @api, seconds: { error: 20, result: 60, list: 120 }, logger: logger, clock: -> { @seconds })
      @logger = logger
      @handler = MessageHandler.new(api: @api, store: @store, taxonomy: Taxonomy.new, categorizer: FakeCategorizer.new,
                                    metadata: Metadata.new(http: FakeHttp.new("example.com" => fixture("article.html"))),
                                    users: Users.new(allowed_ids: [ME, FRIEND]), logger: logger, revisits: @revisits,
                                    clock: -> { Time.iso8601("2026-12-14T12:00:00+09:00") }, auto_delete: @auto_delete)
    end

    # --- The timer ---

    def test_each_kind_has_its_own_time
      { error: 1, result: 2, list: 3 }.each { |kind, id| @auto_delete.add(ME, id, kind) }
      assert_deleted_at 19
      assert_deleted_at 20, 1
      assert_deleted_at 60, 1, 2
      assert_deleted_at 119, 1, 2
      assert_deleted_at 120, 1, 2, 3
      assert_deleted_at 999, 1, 2, 3 # only once
    end

    def test_restart_and_keep
      @auto_delete.add(ME, 1, :error)
      @auto_delete.add(ME, 2, :error)
      wait_until 15
      @auto_delete.restart(ME, 1)
      @auto_delete.restart(ME, 77) # not temporary
      @auto_delete.keep(ME, 2)
      assert_deleted_at 34
      assert_deleted_at 35, 1
      assert_deleted_at 999, 1
    end

    def test_a_failed_delete_stops_nothing_and_hides_the_message_of_the_error
      @api.delete_error = Faraday::ConnectionFailed.new("https://api.telegram.org/botSECRET")
      @auto_delete.add(ME, 1, :error)
      wait_until 20
      assert_includes @log.string, "Could not delete a message (Faraday::ConnectionFailed)"
      refute_includes @log.string, "SECRET"

      @api.delete_error = nil
      @auto_delete.add(ME, 2, :error)
      assert_deleted_at 40, 2
    end

    # --- What is temporary ---

    def test_an_error_and_the_command
      send_text("/nonsense")
      assert_includes @log.string, "Error shown to 1: \"I don't know that command"
      assert_deleted_at 20, 101
      assert_deleted_at 60, 101, COMMAND
    end

    def test_the_command_stays_when_its_work_failed
      @store.error = NotionStore::Error.new("Notion is down.")
      send_text("/recent")
      assert_deleted_at 999, 101

      @store.error = RuntimeError.new("unexpected")
      send_text("/recent")
      wait_until 9999
      refute_includes @api.deleted, COMMAND
    end

    def test_saved_links_and_what_the_user_sent_stay
      send_text("https://example.com/a breakfast idea")
      send_text("https://www.instagram.com/reel/ABC/") # the bot asks what it is about
      assert_deleted_at 9999
    end

    def test_help_and_myid_disappear_like_a_list
      ["/help", "❓ Help", "/myid"].each { |text| send_text(text) }
      assert_deleted_at 60, COMMAND
      assert_deleted_at 119, COMMAND
      assert_deleted_at 120, COMMAND, 101, 102, 103
    end

    def test_myid_of_a_stranger_disappears_but_the_refusal_stays
      send_text("/myid", from: STRANGER)
      send_text("hello", from: STRANGER)
      assert_deleted_at 60, COMMAND
      assert_deleted_at 9999, COMMAND, 101
    end

    def test_a_tap_starts_the_time_of_a_list_again
      add_link
      send_text("/recent")
      wait_until 100
      tap("new:0:0", 101)
      wait_until 219
      refute_includes @api.deleted, 101
      wait_until 220
      assert_includes @api.deleted, 101
    end

    def test_delete_question_becomes_a_confirmation
      add_link
      tap("ask:#{LINK}", 50)
      wait_until 100
      tap("yes:#{LINK}", 101)
      assert_deleted_at 159
      assert_deleted_at 160, 101 # and not the "Saved" message 50
    end

    def test_nobody_answers_the_delete_question
      add_link
      tap("ask:#{LINK}", 50)
      assert_deleted_at 120, 101
      assert_equal 1, @store.items.size
    end

    def test_an_answered_revisit_stays
      revisit = @revisits.add("f" * 32, chat_id: ME, due: Date.new(2026, 12, 14))
      tap("r:done:-:#{revisit.id}", 50)
      assert_equal 1, @api.edited.size
      assert_deleted_at 9999
    end

    def test_a_message_stays_when_its_new_text_is_not_temporary
      @auto_delete.add(ME, 50, :list)
      @handler.send(:edit, ME, 50, "Working")
      assert_deleted_at 9999
    end

    # --- Questions that wait for a text ---

    def test_the_search_question_disappears_and_the_next_text_is_saved
      send_text("/search")
      wait_until 120
      send_text("a new idea")
      assert_equal 1, @store.items.size
    end

    def test_an_answer_in_time_is_a_search
      send_text("/search")
      wait_until 119
      send_text("appam")
      assert_empty @store.items
      assert_includes @api.sent.last[:text], "appam"
    end

    def test_an_old_question_does_not_end_a_newer_one
      send_text("/search")
      wait_until 60
      send_text("/search")
      wait_until 120
      send_text("appam")
      assert_empty @store.items
    end

    def test_asking_for_a_date_again_starts_the_time_again
      add_link
      tap("r:pick:custom:#{LINK}", 50)
      wait_until 100
      send_text("no date at all")
      wait_until 130 # the first question is gone
      send_text("5 days")
      assert_equal Date.new(2026, 12, 19), @revisits.rows.first.due
    end

    def test_the_date_question_ends
      add_link
      tap("r:pick:custom:#{LINK}", 50)
      wait_until 120
      send_text("5 days")
      assert_empty @revisits.rows
    end

    def test_the_fix_question_ends
      add_link
      tap("fix:#{LINK}", 50)
      wait_until 120
      assert_empty @handler.instance_variable_get(:@fixing)
    end

    # --- The buttons at the bottom ---

    def test_temporary_messages_do_not_bring_the_buttons_at_the_bottom
      ["/nonsense", "/search", "/help", "❓ Help"].each.with_index(1) do |text, count|
        send_text(text)
        assert_equal count, @api.sent.size, text # no line either
        refute @api.sent.last.key?(:reply_markup), text
      end
    end

    def test_start_disappears_but_the_line_with_the_buttons_stays
      send_text("/start")
      assert_equal 2, @api.sent.size
      refute @api.sent.first.key?(:reply_markup)
      assert_equal LINE, @api.sent.last[:text]
      assert @api.sent.last[:reply_markup].key?(:keyboard)
      assert_deleted_at 119, COMMAND
      assert_deleted_at 9999, COMMAND, 101
    end

    def test_a_choice_disappears_and_brings_a_new_line
      send_text("/start") # 101, and the line 102
      send_text(Texts["keyboard.mine"]) # 103, and the line 104
      refute @api.sent[2].key?(:reply_markup)
      assert_equal LINE, @api.sent.last[:text]
      assert_includes bottom_labels, Texts["keyboard.chosen", label: Texts["keyboard.mine"]]
      assert_equal [102], @api.deleted
      wait_until 9999
      assert_equal [COMMAND, 101, 102, 103], @api.deleted.sort
      send_text("/start") # keeps the choice
      assert_includes bottom_labels, Texts["keyboard.chosen", label: Texts["keyboard.mine"]]
    end

    def test_the_button_for_the_group_brings_a_new_line
      send_text("/start") # 101, and the line 102
      send_text(Texts["keyboard.show_all"]) # 103, and the line 104
      refute @api.sent[2].key?(:reply_markup)
      assert_equal LINE, @api.sent.last[:text]
      assert_includes bottom_labels, Texts["keyboard.to_do"]
      assert_equal [102, COMMAND], @api.deleted # the tap goes at once
      wait_until 9999
      assert_equal [COMMAND, 101, 102, 103], @api.deleted.sort
    end

    # The tap sends the old label. Only the answer with the new choice stays for a while.
    def test_a_tap_on_the_button_for_the_group_leaves_only_the_new_choice
      [["show_all", "to_do"], ["to_do", "done"], ["done", "show_all"]].each do |old, new|
        @api.deleted.clear
        send_text(Texts["keyboard.#{old}"])
        assert_includes @api.deleted, COMMAND, old
        assert_equal Texts["choice.#{new}"], @api.sent[-2][:text]
        assert_includes bottom_labels, Texts["keyboard.#{new}"]
        refute_includes bottom_labels, Texts["keyboard.#{old}"]
      end
    end

    def test_a_tap_that_cannot_be_deleted_stops_nothing
      @api.delete_error = Faraday::ConnectionFailed.new("https://api.telegram.org/botSECRET")
      send_text(Texts["keyboard.show_all"])
      assert_includes bottom_labels, Texts["keyboard.to_do"]
      assert_includes @log.string, "Could not delete a message"
      refute_includes @log.string, "SECRET"
    end

    def test_a_tap_on_the_button_for_the_group_stays_without_auto_delete
      @handler.instance_variable_set(:@auto_delete, nil)
      send_text(Texts["keyboard.show_all"])
      assert_empty @api.deleted
      assert_includes bottom_labels, Texts["keyboard.to_do"]
    end

    def test_the_old_line_stays_when_the_new_one_cannot_be_sent
      send_text("/start")
      @api.send_error = Faraday::ConnectionFailed.new("https://api.telegram.org/botSECRET")
      send_text("/start")
      assert_empty @api.deleted
      refute_includes @log.string, "SECRET"

      @api.send_error = nil
      send_text("/start")
      assert_equal [102], @api.deleted
    end

    def test_a_line_that_cannot_be_deleted_stops_nothing
      send_text("/start")
      @api.delete_error = Faraday::ConnectionFailed.new("https://api.telegram.org/botSECRET")
      send_text("/start")
      assert_includes @log.string, "Could not delete the old line"
      refute_includes @log.string, "SECRET"

      @api.delete_error = nil
      send_text("/start")
      assert_equal [104], @api.deleted # not 102 again
    end

    def test_each_chat_has_its_own_line
      send_text("/start")
      send_text("/start", from: FRIEND)
      assert_empty @api.deleted
    end

    def test_no_line_in_a_group
      send_text("/start", chat: -5)
      send_text(Texts["keyboard.mine"], chat: -5)
      assert_equal 2, @api.sent.size
      refute(@api.sent.any? { |message| message.key?(:reply_markup) })
    end

    def test_the_line_is_replaced_after_a_restart
      with_line_file do |path|
        send_text("/start")
        restart_with(path)
        send_text("/start")
        assert_equal [102], @api.deleted
      end
    end

    def test_a_broken_file_stops_nothing
      with_line_file do |path|
        ["{broken", "[]", "1", "", "{\"1\": \"102\"}", "\xFF"].each do |content|
          File.write(path, content)
          restart_with(path)
          send_text("/start")
          assert_equal LINE, @api.sent.last[:text], content.inspect
        end
        assert_empty @api.deleted
        assert_includes @log.string, "Cannot read button_lines.json"
      end
    end

    def test_a_file_that_cannot_be_written_stops_nothing
      with_line_file do |path|
        File.write(path, "")
        restart_with(File.join(path, "button_lines.json")) # path is a file, not a folder
        2.times { send_text("/start") }
        assert_equal [102], @api.deleted # still known in memory
        assert_includes @log.string, "Cannot write button_lines.json"
      end
    end

    def test_start_without_auto_delete_is_one_message_with_the_buttons
      @handler.instance_variable_set(:@auto_delete, nil)
      send_text("/start")
      assert_equal 1, @api.sent.size
      assert @api.sent.last[:reply_markup].key?(:keyboard)
    end

    def test_a_choice_without_auto_delete_brings_the_buttons_itself
      @handler.instance_variable_set(:@auto_delete, nil)
      send_text(Texts["keyboard.mine"])
      assert_equal 1, @api.sent.size
      assert @api.sent.last[:reply_markup].key?(:keyboard)
    end

    private

    def wait_until(seconds)
      @seconds = seconds
      @auto_delete.run
    end

    def assert_deleted_at(seconds, *ids)
      wait_until(seconds)
      assert_equal ids, @api.deleted, "after #{seconds} seconds"
    end

    def add_link = @store.save(title: "Appam", url: "https://example.com/a", path: %w[Recipes Breakfast], saved_by_id: ME)

    def bottom_labels = @api.sent.last[:reply_markup][:keyboard].flatten.map { |button| button[:text] }

    # A file outside of the real data folder, already in use by the handler.
    def with_line_file
      Dir.mktmpdir do |dir|
        path = File.join(dir, "button_lines.json")
        restart_with(path)
        yield path
      end
    end

    # After a restart only the file knows the line.
    def restart_with(path)
      @handler.instance_variable_set(:@button_lines, ButtonLines.new(path: path, logger: @logger))
    end

    def send_text(text, from: ME, chat: from)
      user = { id: from, is_bot: false, first_name: "Test" }
      @handler.handle(Telegram::Bot::Types::Message.new(message_id: COMMAND, date: 0, chat: { id: chat, type: chat.negative? ? "group" : "private" }, from: user, text: text))
    end

    def tap(data, message_id)
      message = { message_id: message_id, date: 1, chat: { id: ME, type: "private" }, text: "Text" }
      @handler.handle(Telegram::Bot::Types::CallbackQuery.new(id: "1", from: { id: ME, is_bot: false, first_name: "Test" },
                                                              chat_instance: "1", data: data, message: message))
    end
  end
end
