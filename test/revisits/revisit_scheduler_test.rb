require_relative "../test_helper"
require_relative "revisit_fakes"
require_relative "../../lib/kalavara_stash/notion/notion_store"
require_relative "../../lib/kalavara_stash/revisits/revisit_scheduler"
require_relative "../../lib/kalavara_stash/users"

module KalavaraStash
  class RevisitSchedulerTest < Minitest::Test
    ME = 111
    FRIEND = 222
    DAY = Date.new(2026, 12, 15)
    ID = "b" * 32

    class FakeApi
      attr_reader :sent
      attr_accessor :errors

      def initialize
        @sent = []
        @errors = []
      end

      def send_message(**message)
        error = @errors.shift
        raise error if error

        @sent << message
      end
    end

    class FakeLinks
      attr_accessor :item

      def find(_id) = @item
    end

    def setup
      @api = FakeApi.new
      @links = FakeLinks.new
      @links.item = NotionStore::Item.new(id: "a" * 32, title: "Appam", url: "https://example.com", path: ["Recipes"], saved_by_id: FRIEND)
      @revisits = FakeRevisits.new
      @scheduler = new_scheduler
    end

    def new_scheduler(**options)
      RevisitScheduler.new(api: @api, store: @links, revisits: @revisits, logger: Logger.new(nil),
                            users: Users.new(allowed_ids: [ME, FRIEND]), clock: -> { @now }, **options)
    end

    def run_at(clock, day: DAY)
      @now = Time.iso8601("#{day}T#{clock}:00+09:00")
      @scheduler.run
    end

    def status = @revisits.rows.first.status

    def telegram_error(code)
      response = Struct.new(:body).new({ ok: false, error_code: code }.to_json)
      Telegram::Bot::Exceptions::ResponseError.new(response: response)
    end

    def test_a_saved_text_comes_back_whole
      @revisits.add(ID, chat_id: ME, due: DAY)
      @links.item = NotionStore::Item.new(id: "a" * 32, title: "Try…", path: ["Recipes"], note: "Try cardamom\nin coffee", saved_by_id: ME)
      run_at("10:00")
      assert_equal "⏰ Revisit: Try… (Recipes)\nTry cardamom\nin coffee", @api.sent.last[:text]

      { "Try…" => "⏰ Revisit: Try… (Recipes)", nil => "⏰ Revisit: Try… (Recipes)" }.each do |note, text|
        @links.item.note = note
        @revisits.add("c" * 32, chat_id: ME, due: DAY)
        run_at("10:00")
        assert_equal text, @api.sent.last[:text]
        @revisits.trash("c" * 32)
      end

      @links.item.note = "long " * 819
      @revisits.add("d" * 32, chat_id: ME, due: DAY)
      run_at("10:00")
      assert_operator @api.sent.last[:text].size, :<, 4000
    end

    def test_morning_and_evening
      @revisits.add(ID, chat_id: ME, due: DAY)
      run_at("12:00", day: DAY - 1)
      run_at("09:55")
      assert_empty @api.sent

      run_at("10:00")
      message = @api.sent.first
      assert_equal ME, message[:chat_id]
      assert_equal "⏰ Revisit: Appam (Recipes)\nhttps://example.com", message[:text]
      assert_equal ["✅ Done", "😴 Snooze", "🗑 Delete"], message[:reply_markup][:inline_keyboard].flatten.map { |button| button[:text] }
      assert_equal "Morning sent", status

      ["10:05", "17:55"].each { |clock| run_at(clock) }
      assert_equal 1, @api.sent.size

      run_at("18:00")
      assert_equal 2, @api.sent.size
      assert_includes @api.sent.last[:text], "This was the last message about it. Snooze it to hear from me again."
      assert_equal "Missed", status

      run_at("18:05")
      run_at("18:00", day: DAY + 1)
      assert_equal 2, @api.sent.size
    end

    def test_how_often_it_looks
      assert_equal 300, new_scheduler.interval
      assert_equal 60, new_scheduler(test_revisits: true).interval
    end

    def test_the_test_status_is_ignored_when_the_button_is_off
      @revisits.add(ID, chat_id: ME, due: Time.iso8601("#{DAY}T03:40:00+09:00"), status: "Test")
      ["03:45", "10:00", "18:00"].each { |clock| run_at(clock) }
      assert_empty @api.sent
    end

    def test_test_revisit
      @scheduler = new_scheduler(test_revisits: true)
      row = @revisits.add(ID, chat_id: ME, due: Time.iso8601("#{DAY}T03:40:00+09:00"), status: "Test")
      run_at("03:35")
      assert_empty @api.sent
      run_at("03:40")
      assert_equal "Morning sent", status
      row.due = DAY # Notion gives us only the day
      ["03:45", "10:00"].each { |clock| run_at(clock) }
      assert_equal 1, @api.sent.size
      run_at("18:00")
      assert_equal 2, @api.sent.size
    end

    def test_an_unknown_test_status_does_not_stop_normal_revisits
      @scheduler = new_scheduler(test_revisits: true)
      @revisits.add(ID, chat_id: ME, due: DAY)
      @revisits.define_singleton_method(:due) do |statuses, today|
        raise NotionDatabase::Error, "option not found" if statuses == ["Test"]

        super(statuses, today)
      end
      run_at("10:00")
      assert_equal 1, @api.sent.size
    end

    def test_done_stops_the_evening_revisit
      @revisits.add(ID, chat_id: ME, due: DAY)
      run_at("10:00")
      @revisits.update_status(ID, "Done")
      run_at("18:00")
      assert_equal 1, @api.sent.size
    end

    def test_done_while_the_list_is_worked_on
      row = @revisits.add(ID, chat_id: ME, due: DAY)
      @revisits.before_find = -> { row.status = "Done" }
      run_at("10:00")
      assert_empty @api.sent
      assert_equal "Done", status
    end

    def test_nothing_is_lost_when_the_bot_was_off
      @revisits.add(ID, chat_id: ME, due: DAY)
      @scheduler = new_scheduler
      run_at("03:00", day: DAY + 2)
      assert_empty @api.sent
      run_at("11:00", day: DAY + 2)
      run_at("18:00", day: DAY + 2)
      assert_equal 2, @api.sent.size
    end

    def test_only_one_revisit_when_the_first_one_is_sent_in_the_evening
      @revisits.add(ID, chat_id: ME, due: DAY)
      run_at("19:00")
      run_at("19:05")
      assert_equal 1, @api.sent.size
      assert_equal "Missed", status
    end

    def test_a_status_that_notion_refused_does_not_send_twice
      @revisits.add(ID, chat_id: ME, due: DAY)
      @revisits.error = NotionDatabase::Error.new("busy")
      2.times { run_at("10:00") }
      assert_equal 1, @api.sent.size
      assert_equal "Pending", status
      @revisits.error = nil
      run_at("10:10")
      assert_equal 1, @api.sent.size
      assert_equal "Morning sent", status
    end

    def test_telegram_errors
      @revisits.add(ID, chat_id: ME, due: DAY)
      @api.errors = [telegram_error(500), Faraday::TimeoutError.new("slow")]
      2.times { run_at("10:00") }
      assert_equal "Pending", status # try again
      run_at("10:10")
      assert_equal "Morning sent", status

      @api.errors = [telegram_error(403)] # blocked the bot
      run_at("18:00")
      assert_equal "Missed", status
    end

    def test_an_error_does_not_stop_the_others
      @revisits.add(ID, chat_id: ME, due: DAY)
      @revisits.add("c" * 32, chat_id: FRIEND, due: DAY)
      @api.errors = [RuntimeError.new("oops")]
      run_at("10:00")
      assert_equal [FRIEND], @api.sent.map { |message| message[:chat_id] }

      @revisits.define_singleton_method(:due) { |*| raise NotionDatabase::Error, "down" }
      run_at("10:05") # must not raise
    end

    def test_a_deleted_link
      @revisits.add(ID, chat_id: ME, due: DAY)
      @links.item = nil
      run_at("10:00")
      assert_includes @api.sent.first[:text], "The link \"Appam\" was deleted"
      assert_equal "Missed", status
    end

    def test_somebody_who_may_not_use_the_bot_any_more
      @revisits.add(ID, chat_id: 999, due: DAY)
      run_at("10:00")
      assert_empty @api.sent
    end
  end
end
