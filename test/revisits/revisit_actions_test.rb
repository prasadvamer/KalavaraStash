require_relative "../test_helper"
require_relative "revisit_fakes"
require_relative "../../lib/kalavara_stash/telegram/message_handler"
require_relative "../../lib/kalavara_stash/links/metadata"
require_relative "../../lib/kalavara_stash/users"

module KalavaraStash
  class RevisitActionsTest < Minitest::Test
    ME = 1
    FRIEND = 3
    TODAY = Date.new(2026, 12, 14) # a Monday
    LINK = "0123abcd-0123-abcd-0123-abcd0123abcd".freeze
    PLAIN_LINK = LINK.delete("-").freeze
    REVISIT = "0000000000000000000000000000000f".freeze

    class FakeApi
      attr_reader :sent, :edited, :buttons

      def initialize
        @sent = []
        @edited = []
        @buttons = []
      end

      def send_message(**message) = @sent << message
      def edit_message_text(**message) = @edited << message
      def edit_message_reply_markup(**message) = @buttons << message
      def answer_callback_query(**) = true
      def send_chat_action(**) = nil
    end

    class FakeStore
      attr_accessor :items
      attr_reader :saved

      def initialize
        @items = []
        @saved = []
      end

      def save(**link)
        @saved << link
        @items << NotionStore::Item.new(id: LINK, **link.slice(:title, :url, :path, :saved_by_id))
        LINK
      end

      def find(id) = @items.find { |item| item.id.delete("-") == id.delete("-") }
      def trash(id) = @items.delete(find(id))
      def latest(**) = @items
      def all(user_id: nil) = @items.select { |item| user_id.nil? || item.saved_by_id == user_id }
    end

    class FakeCategorizer
      attr_reader :notes

      def initialize = @notes = []
      def name = "Fake"
      def model = "test-model"

      def categorize(_info, note:, categories:, **)
        @notes << note
        { title: "Appam", path: ["Recipes", "Breakfast"], summary: "How to make appam.", tags: [], confidence: "high" }
      end
    end

    def setup
      @api = FakeApi.new
      @store = FakeStore.new
      @revisits = FakeRevisits.new
      @categorizer = FakeCategorizer.new
      @now = Time.iso8601("2026-12-14T12:00:00+09:00")
      @handler = new_handler(@revisits)
    end

    def new_handler(revisits, test_revisit_minutes: nil)
      MessageHandler.new(api: @api, store: @store, taxonomy: Taxonomy.new, categorizer: @categorizer,
                         metadata: Metadata.new(http: FakeHttp.new("example.com" => fixture("article.html"))),
                         users: Users.new(allowed_ids: [ME, FRIEND]), logger: Logger.new(nil),
                         revisits: revisits, test_revisit_minutes: test_revisit_minutes, clock: -> { @now })
    end

    def say(text, from: ME)
      @handler.handle(Telegram::Bot::Types::Message.new(
                        message_id: 1, date: 0, chat: { id: from, type: "private" }, text: text,
                        from: { id: from, is_bot: false, first_name: "Test" }
                      ))
    end

    def press(data, from: ME, text: "Saved: x")
      assert_operator data.bytesize, :<=, 64
      @handler.handle(Telegram::Bot::Types::CallbackQuery.new(
                        id: "1", chat_instance: "1", data: data, from: { id: from, is_bot: false, first_name: "Test" },
                        message: { message_id: 7, date: 0, chat: { id: from, type: "private" }, text: text }
                      ))
    end

    def buttons(message) = message.dig(:reply_markup, :inline_keyboard).to_a.flatten.to_h { |button| [button[:text], button[:callback_data]] }

    def last_text = @api.sent.last[:text]

    def save_link(from: ME)
      say("https://example.com/a", from: from)
      buttons(@api.sent.last)
    end

    def dues = @revisits.rows.map { |row| [row.chat_id, row.due.iso8601, row.status] }

    # --- Setting ---

    def test_buttons_under_a_new_link
      assert_equal ["3 days", "Friday", "1 week", "1 month", "Custom", "No revisit", "✏️ Fix", "🗑 Delete"], save_link.keys
      assert_empty @revisits.rows
    end

    def test_each_choice_sets_the_revisit
      choices = save_link
      { "3 days" => "2026-12-17", "Friday" => "2026-12-18", "1 week" => "2026-12-21", "1 month" => "2027-01-14" }.each do |label, date|
        press(choices[label])
        assert_equal [[ME, date, "Pending"]], dues, label # moved, not added
      end
      assert_equal LINK, @revisits.rows.first.link_id
      assert_equal ["⏰ Thu 14 Jan", "✏️ Fix", "🗑 Delete"], buttons(@api.buttons.last).keys
      assert_equal 7, @api.buttons.last[:message_id]
    end

    def test_test_revisit
      @handler = new_handler(@revisits, test_revisit_minutes: 1)
      press(save_link["🧪 Test revisit (1 min)"])
      row = @revisits.rows.first
      assert_equal ["2026-12-14T12:01:00+09:00", "Test"], [row.due.iso8601, row.status]
      assert_includes last_text, "between 12:01 and 12:02 JST"
    end

    def test_test_revisit_with_other_minutes
      @handler = new_handler(@revisits, test_revisit_minutes: 3)
      press(save_link["🧪 Test revisit (3 min)"])
      assert_equal "2026-12-14T12:03:00+09:00", @revisits.rows.first.due.iso8601
      assert_includes last_text, "between 12:03 and 12:04 JST"
    end

    def test_the_test_revisit_button_is_everywhere_or_nowhere
      { 2 => 3, nil => 0 }.each do |minutes, count|
        @handler = new_handler(@revisits, test_revisit_minutes: minutes)
        @store.items.clear
        save_link
        press("r:open:-:#{PLAIN_LINK}")
        press("r:ask:-:#{PLAIN_LINK}")
        messages = [@api.sent[-2], @api.buttons.last, @api.sent.last]
        assert_equal count, messages.count { |message| buttons(message).keys.any? { |label| label.start_with?("🧪") } }
      end
    end

    def test_an_old_test_revisit_button_does_nothing_when_it_is_off
      press(save_link["3 days"])
      before = dues
      changes = @api.buttons.size
      %w[save pick].each do |action|
        press("r:#{action}:test:#{PLAIN_LINK}")
        assert_equal "The test revisit button is turned off (see config/features.yml).", last_text
      end
      assert_equal before, dues
      assert_equal [changes, 0], [@api.buttons.size, @api.edited.size]
    end

    def test_no_revisit_and_changing_the_mind
      choices = save_link
      press(choices["3 days"])
      press(choices["No revisit"])
      assert_empty @revisits.rows
      small = buttons(@api.buttons.last)
      assert_equal ["⏰ Revisit", "✏️ Fix", "🗑 Delete"], small.keys
      press(small["⏰ Revisit"])
      assert_equal choices, buttons(@api.buttons.last)
    end

    def test_custom
      press(save_link["Custom"])
      assert last_text.start_with?("When?")
      say("whenever")
      assert_includes last_text, "I don't understand this date."
      say("2020-01-01")
      assert_equal "That time is already over. Send a later date.", last_text
      say("5 days")
      assert_equal [[ME, "2026-12-19", "Pending"]], dues
      assert_equal "⏰ Revisit set for \"Appam\": Sat 19 Dec 2026, 10:00 JST", last_text
      assert_includes buttons(@api.buttons.last), "⏰ Sat 19 Dec"
      say("5 days") # only one answer
      assert_equal "Send me a link or a text to save. /help shows what I can do.", last_text
    end

    def test_revisit_in_a_text
      say("Call the dentist, revisit 3d")
      assert_equal ["Call the dentist", "Call the dentist"], @store.saved.last.values_at(:title, :note)
      assert_equal [[ME, "2026-12-17", "Pending"]], dues
      say("/revisits")
      assert_includes last_text, "1️⃣ Call the dentist\n⏰ Thu 17 Dec 2026\n📝 Text"

      say("remind me to call\nmom tomorrow") # the date is a part of the sentence
      assert_equal "remind me to call\nmom tomorrow", @store.saved.last[:note]
      assert_includes last_text, "⏰ Revisit: Tue 15 Dec"

      say("revisit 3d") # nothing to save
      assert_equal 2, @store.saved.size
      assert_equal "Send me a link or a text to save. /help shows what I can do.", last_text
    end

    def test_custom_today
      press(save_link["Custom"])
      say("today")
      assert_equal [[ME, "2026-12-14", "Morning sent"]], dues
      assert_includes last_text, "18:00 JST"
    end

    def test_other_messages_cancel_custom
      custom = save_link["Custom"]
      ["/help", "❓ Help", "https://example.com/b"].each do |other|
        press(custom)
        say(other)
        say("5 days")
        assert_empty @revisits.rows, other
      end
      assert_equal 2, @store.saved.size
    end

    def test_words_next_to_the_link
      say("https://example.com/a nice, revisit 3d")
      assert_equal [[ME, "2026-12-17", "Pending"]], dues
      assert_equal "nice", @store.saved.first[:note]
      assert_equal ["nice"], @categorizer.notes
      assert last_text.end_with?("⏰ Revisit: Thu 17 Dec 2026, 10:00 JST")
      assert_equal ["⏰ Thu 17 Dec", "✏️ Fix", "🗑 Delete"], buttons(@api.sent.last).keys
    end

    def test_the_date_waits_for_the_answer_about_the_link
      say("https://www.instagram.com/reel/ABC/ revisit 3d")
      assert last_text.start_with?("What is this about? Send a few words.")
      say("appam recipe")
      assert_equal "appam recipe", @store.saved.first[:note]
      assert_equal [[ME, "2026-12-17", "Pending"]], dues
    end

    def test_the_link_is_saved_when_the_revisit_fails
      @revisits.error = NotionStore::Error.new("down")
      say("https://example.com/a revisit 3d")
      assert last_text.start_with?("Saved: Recipes > Breakfast")
      assert_includes last_text, "I could not set the revisit."
      assert_includes buttons(@api.sent.last), "3 days"
    end

    # --- Links of other people ---

    def test_revisit_the_link_of_somebody_else
      press(save_link(from: FRIEND)["3 days"], from: FRIEND)
      say("/recent")
      assert_includes buttons(@api.sent.last), "📌 1️⃣"
      refute_includes buttons(@api.sent.last), "🗑 1️⃣"

      press(buttons(@api.sent.last)["📌 1️⃣"])
      assert_equal "When do you want to revisit \"Appam\"?", last_text
      press(buttons(@api.sent.last)["1 week"])
      assert_equal [[FRIEND, "2026-12-17", "Pending"], [ME, "2026-12-21", "Pending"]], dues
      assert_equal [LINK], @revisits.rows.map(&:link_id).uniq
      assert_equal 1, @store.saved.size
      assert_includes @api.edited.last[:text], "Mon 21 Dec 2026, 10:00 JST"
    end

    def test_own_links_in_a_list
      save_link
      say("/recent")
      assert_includes buttons(@api.sent.last), "⏰ 1️⃣"
    end

    def test_only_the_saver_uses_the_buttons_under_saved
      choices = save_link
      press(choices["3 days"], from: FRIEND)
      assert_empty @revisits.rows
      assert_empty @api.buttons
      assert last_text.start_with?("When do you want to revisit")
    end

    # --- Answering ---

    DUE_TEXT = "⏰ Revisit: Appam (Recipes)\nhttps://example.com\nThis was the last message about it. Snooze it to hear from me again.".freeze

    def due_revisit(owner: ME)
      @store.items = [NotionStore::Item.new(id: LINK, title: "Appam", url: "https://example.com", path: ["Recipes"], saved_by_id: owner)]
      @revisits.add(REVISIT, chat_id: ME, due: TODAY, link_id: LINK, status: "Morning sent")
      buttons({ reply_markup: RevisitButtons.for_due(REVISIT) })
    end

    def test_done
      press(due_revisit["✅ Done"], text: DUE_TEXT)
      assert_equal [[ME, "2026-12-14", "Done"]], dues
      assert_equal "✅ Done: Appam (Recipes)\nhttps://example.com", @api.edited.last[:text]
    end

    def test_snooze
      press(due_revisit["😴 Snooze"], text: DUE_TEXT)
      options = buttons(@api.buttons.last)
      assert_equal ["Tomorrow", "3 days", "1 week", "⬅ Back"], options.keys
      { "Tomorrow" => "2026-12-15", "3 days" => "2026-12-17", "1 week" => "2026-12-21" }.each do |label, date|
        press(options[label], text: DUE_TEXT)
        assert_equal [[ME, date, "Pending"]], dues
      end
      assert_equal "😴 Snoozed until Mon 21 Dec 2026, 10:00 JST: Appam (Recipes)\nhttps://example.com", @api.edited.last[:text]
      press(options["⬅ Back"], text: DUE_TEXT)
      assert_includes buttons(@api.buttons.last), "✅ Done"
    end

    def test_delete_own_link_asks_first
      press(due_revisit["🗑 Delete"], text: DUE_TEXT)
      assert_equal 'Delete "Appam"?', last_text
      assert_equal 1, @store.items.size
      press(buttons(@api.sent.last)["Yes, delete"])
      assert_empty @store.items
      assert_empty @revisits.rows
    end

    def test_delete_keeps_the_link_of_somebody_else
      press(due_revisit(owner: FRIEND)["🗑 Delete"], text: DUE_TEXT)
      assert_equal 1, @store.items.size
      assert_empty @revisits.rows
      assert_equal "🗑 Revisit deleted: Appam (Recipes)\nhttps://example.com", @api.edited.last[:text]
    end

    def test_nobody_answers_the_revisits_of_others
      actions = due_revisit
      [actions["✅ Done"], actions["🗑 Delete"], "r:later:1w:#{REVISIT}", "r:tick:-:#{REVISIT}"].each do |data|
        press(data, from: FRIEND)
        assert_equal "This revisit does not exist any more.", last_text
      end
      assert_equal [[ME, "2026-12-14", "Morning sent"]], dues
    end

    # --- /revisits ---

    def test_list
      say("/revisits")
      assert_equal "You have no links to revisit.", last_text

      due_revisit
      @revisits.add("e" * 32, chat_id: FRIEND, due: TODAY, link_id: LINK)
      @revisits.add("d" * 32, chat_id: ME, due: TODAY + 1, link_id: "c" * 32, title: "Old tool")
      say("/revisits")
      assert_equal ["1️⃣ Appam\n⏰ Mon 14 Dec 2026\nhttps://example.com", "2️⃣ Old tool\n⏰ Tue 15 Dec 2026\n(this link was deleted)"],
                   last_text.split("\n\n").drop(1)
      assert_equal last_text, (say("/reminders"); last_text) # the old name still works
      list = buttons(@api.sent.last)
      assert_equal ["✅ 1️⃣", "⏰ 1️⃣", "✅ 2️⃣", "⏰ 2️⃣"], list.keys

      press(list["✅ 1️⃣"])
      assert_equal "Done", @revisits.rows.first.status
      assert_includes @api.edited.last[:text], "1️⃣ Old tool"
      press(list["⏰ 1️⃣"])
      press(buttons(@api.sent.last)["3 days"])
      assert_equal [ME, "2026-12-17", "Pending"], dues.first
    end

    def test_pages_of_the_list
      11.times { |number| @revisits.add(format("%032x", number), chat_id: ME, due: TODAY + number, title: "Link #{number}") }
      say("/revisits")
      refute_includes last_text, "Link 10"
      press(buttons(@api.sent.last)["Next ▶"])
      assert_includes @api.edited.last[:text], "1️⃣1️⃣ Link 10"
      assert_includes buttons(@api.edited.last), "◀ Back"
    end

    # --- /unwatched and /watched ---

    def test_done_moves_a_link_to_watched
      due = save_link["1 week"]
      press(due)
      say("/unwatched")
      assert_includes last_text, "👀 Unwatched: Categories"
      assert_equal ["✓ 👀 Unwatched (1)", "✅ Watched (0)", "All (1)", "Recipes (1)"], buttons(@api.sent.last).keys

      press("r:done:-:#{@revisits.rows.first.id}")
      say("/unwatched")
      assert_includes last_text, "nothing found"
      say("/watched Recipes Breakfast")
      assert_includes last_text, "✅ Watched: Recipes > Breakfast"
      assert_includes last_text, "1️⃣ Appam"
      say("/unwatched", from: FRIEND) # not done for my friend
      assert_includes buttons(@api.sent.last), "✓ 👀 Unwatched (1)"
      say("/watched @Nobody")
      assert_includes last_text, "I don't know @Nobody"
    end

    def unwatched_list(from: ME)
      say("/unwatched Recipes Breakfast", from: from)
      buttons(@api.sent.last)
    end

    def test_tick_marks_a_link_without_a_revisit
      save_link
      press(unwatched_list["✅ 1️⃣"])
      assert_equal [[LINK, ME, nil, "Done", "Appam"]], @revisits.rows.map { |row| row.to_h.values_at(:link_id, :chat_id, :due, :status, :title) }
      assert_equal 7, @api.edited.last[:message_id]
      assert_includes @api.edited.last[:text], "Recipes > Breakfast (everyone): nothing found."
      assert_includes buttons(@api.edited.last), "✅ Watched (1)"
      assert_includes unwatched_list(from: FRIEND), "✅ 1️⃣" # only for me

      # A new revisit brings it back.
      press("r:pick:3d:#{PLAIN_LINK}")
      assert_equal [[ME, "2026-12-17", "Pending"]], dues
      assert_includes unwatched_list, "✅ 1️⃣"
    end

    def test_tick_finishes_a_revisit_that_is_still_to_come
      press(save_link["1 week"])
      press(unwatched_list["✅ 1️⃣"])
      assert_equal [[ME, "2026-12-21", "Done"]], dues
    end

    def test_tick_for_a_deleted_link_or_without_revisits
      save_link
      tick = unwatched_list["✅ 1️⃣"]
      @store.items.clear
      press(tick)
      assert_equal "This link is already deleted.", last_text
      assert_empty @revisits.rows
      @handler = new_handler(nil)
      press(tick)
      assert_equal "Revisits are not set up yet. Add NOTION_REVISITS_DB_ID (see the README).", last_text
    end

    # --- Without NOTION_REVISITS_DB_ID ---

    def test_not_set_up
      @handler = new_handler(nil)
      say("https://example.com/a revisit 3d")
      assert_equal ["✏️ Fix", "🗑 Delete"], buttons(@api.sent.last).keys
      assert_equal "revisit 3d", @store.saved.first[:note]
      say("/recent")
      assert_equal ["🗑 1️⃣"], buttons(@api.sent.last).keys.grep(/🗑|⏰|📌/)
      %w[/revisits /unwatched /watched].each do |command|
        say(command)
        assert_equal "Revisits are not set up yet. Add NOTION_REVISITS_DB_ID (see the README).", last_text
      end
      press("r:save:3d:#{PLAIN_LINK}")
      assert_equal "Revisits are not set up yet. Add NOTION_REVISITS_DB_ID (see the README).", last_text
    end
  end
end
