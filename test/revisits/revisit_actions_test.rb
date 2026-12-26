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
    LINE = Texts["lists.separator"]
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
      def update(id, **answer) = answer.each { |field, value| find(id)[field] = value }
      def latest(**) = @items
      def in_branch(path, only: false, **) = @items.select { |item| only ? item.path == path : item.path.first(path.size) == path }
      def search(word, **) = @items.select { |item| item.title.include?(word) }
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

    def press(data, from: ME, text: "Saved: x", reply_markup: nil)
      assert_operator data.bytesize, :<=, 64
      @handler.handle(Telegram::Bot::Types::CallbackQuery.new(
                        id: "1", chat_instance: "1", data: data, from: { id: from, is_bot: false, first_name: "Test" },
                        message: { message_id: 7, date: 0, chat: { id: from, type: "private" }, text: text, reply_markup: reply_markup }.compact
                      ))
    end

    def buttons(message) = message.dig(:reply_markup, :inline_keyboard).to_a.flatten.to_h { |button| [button[:text], button[:callback_data]] }

    def last_text = @api.sent.last[:text]

    # Presses the button with this label under the last message.
    def tap(label, messages = @api.sent)
      message = messages.last
      press(buttons(message).fetch(label), text: message[:text], reply_markup: message[:reply_markup])
    end

    def save_link(from: ME)
      say("https://example.com/a", from: from)
      buttons(@api.sent.last)
    end

    def dues = @revisits.rows.map { |row| [row.chat_id, row.due.iso8601, row.status] }

    # --- Setting ---

    def test_buttons_under_a_new_link
      assert_equal ["3 days", "Friday", "1 week", "1 month", "Custom", "No revisit", "✅ Correct", "❌ Wrong", "🔍 Why?", "🗑 Delete"], save_link.keys
      assert_empty @revisits.rows
    end

    def test_correct_only_changes_its_own_button
      before = save_link
      tap("✅ Correct")
      assert_equal "Correct", @store.items.first.check
      after = buttons(@api.buttons.last)
      assert_equal "none", after["☑️ Marked as correct"]
      assert_equal before.except("✅ Correct"), after.except("☑️ Marked as correct")
      press("none")
      assert_equal 1, @api.sent.size
    end

    def test_each_choice_sets_the_revisit
      choices = save_link
      { "3 days" => "2026-12-17", "Friday" => "2026-12-18", "1 week" => "2026-12-21", "1 month" => "2027-01-14" }.each do |label, date|
        press(choices[label])
        assert_equal [[ME, date, "Pending"]], dues, label # moved, not added
      end
      assert_equal LINK, @revisits.rows.first.link_id
      assert_equal ["✅ Correct", "❌ Wrong", "🔍 Why?", "⏰ Thu 14 Jan", "🗑 Delete"], buttons(@api.buttons.last).keys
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
      assert_equal ["✅ Correct", "❌ Wrong", "🔍 Why?", "⏰ Revisit", "🗑 Delete"], small.keys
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
      assert_equal ["✅ Correct", "❌ Wrong", "🔍 Why?", "⏰ Thu 17 Dec", "🗑 Delete"], buttons(@api.sent.last).keys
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
      tap("1️⃣")
      assert_equal ["✅ Mark as done", "⏰ Set a revisit", "⬅ Back to the list"], buttons(@api.edited.last).keys # no 🗑

      tap("⏰ Set a revisit", @api.edited)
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
      tap("1️⃣")
      assert_equal "#{last_text}\n\n#{LINE}\n👉 1️⃣ Appam", @api.edited.last[:text]
      assert_equal ["✅ Mark as done", "⏰ Set a revisit", "✅ Correct", "❌ Wrong", "🔍 Why?", "🗑 Delete", "⬅ Back to the list"], buttons(@api.edited.last).keys
      list = @api.sent.last
      tap("⬅ Back to the list", @api.edited)
      assert_equal list.values_at(:text, :reply_markup), @api.edited.last.values_at(:text, :reply_markup)
    end

    # The page of a domain with a link of its own and a button for the next level
    def test_a_direct_link_above_the_buttons_of_the_next_level
      @store.items = [["Sambar", "Recipes"], ["Appam", "Recipes", "Breakfast"]].map.with_index(1) do |(title, *path), number|
        NotionStore::Item.new(id: format("%032x", number), title: title, url: "https://example.com", path: path, saved_by_id: ME)
      end
      @handler.instance_variable_get(:@taxonomy).reload(@store.items.map(&:path))
      say("/domains Recipes")
      list = @api.sent.last
      hint = "\n\nTap a section to open it, or a number to choose a link."
      assert list[:text].end_with?(hint)
      assert_equal ["All (2)", "Breakfast (1)", "1️⃣", "⬅ Domains"], buttons(list).keys

      tap("1️⃣")
      assert_equal "#{list[:text].delete_suffix(hint)}\n\n#{LINE}\n👉 1️⃣ Sambar", @api.edited.last[:text]
      tap("⬅ Back to the list", @api.edited)
      assert_equal list.values_at(:text, :reply_markup), @api.edited.last.values_at(:text, :reply_markup)

      tap("1️⃣", @api.edited)
      tap("🗑 Delete", @api.edited)
      tap(Texts["delete.yes_button"], @api.edited)
      assert_equal "Recipes (everyone)\nTap one to open it.", @api.edited.last[:text]
      assert_equal ["Breakfast (1)", "⬅ Domains"], buttons(@api.edited.last).keys
    end

    # --- The page of a link ---

    def test_watched_and_unwatched_again
      press(save_link["1 week"])
      @revisits.add("e" * 32, chat_id: FRIEND, due: TODAY, link_id: LINK, status: "Done")
      say("/recent")
      tap("1️⃣")
      assert @api.edited.last[:text].end_with?("👉 1️⃣ Appam\n⏰ Mon 21 Dec 2026")
      assert_includes buttons(@api.edited.last), "⏰ Move the revisit"

      tap("✅ Mark as done", @api.edited)
      assert_equal %w[Done Done], @revisits.rows.map(&:status)
      assert @api.edited.last[:text].end_with?("👉 1️⃣ Appam\n✅ Done")
      assert_equal 1, @api.edited.last[:text].scan(LINE).size # the old one was replaced
      assert_equal ["👀 Mark as to do", "⏰ Set a revisit", "✅ Correct", "❌ Wrong", "🔍 Why?", "🗑 Delete", "⬅ Back to the list"], buttons(@api.edited.last).keys

      tap("👀 Mark as to do", @api.edited)
      assert_equal [[FRIEND, "2026-12-14", "Done"]], dues # the one of my friend stays
      assert_includes buttons(@api.edited.last), "✅ Mark as done"
    end

    def test_unwatched_keeps_a_revisit_that_is_still_to_come
      press(save_link["1 week"])
      say("/recent")
      press(buttons(@api.sent.last)["1️⃣"].sub("i:", "u:")) # an old page
      assert_equal [[ME, "2026-12-21", "Pending"]], dues
    end

    # Notion may need a moment until it knows.
    def test_the_page_shows_what_was_just_chosen
      save_link
      say("/recent")
      tap("1️⃣")
      def @revisits.for_link(*) = []
      tap("✅ Mark as done", @api.edited)
      assert_includes buttons(@api.edited.last), "👀 Mark as to do"
    end

    def test_delete_in_the_same_message
      save_link
      say("/recent")
      tap("1️⃣")
      link = @api.edited.last
      tap("🗑 Delete", @api.edited)
      assert_equal "#{last_text}\n\n#{LINE}\n👉 1️⃣ Appam\nDelete \"Appam\"?", @api.edited.last[:text]
      question = @api.edited.last
      tap("No", @api.edited)
      assert_equal link, @api.edited.last
      assert_equal 1, @store.items.size

      press(buttons(question)["Yes, delete"], text: question[:text])
      assert_empty @store.items
      assert last_text.start_with?('Deleted "Appam".')
      assert_equal "Latest links (everyone): nothing found.", @api.edited.last[:text]
    end

    def test_only_the_saver_can_delete
      save_link
      say("/recent")
      data = buttons(@api.sent.last)["1️⃣"]
      %w[d: y:].each do |action|
        press(data.sub("i:", action), from: FRIEND)
        assert last_text.start_with?("Only Test can delete this link."), action
      end
      assert_equal 1, @store.items.size
      assert_empty @api.edited
    end

    def test_deleting_the_last_link_of_a_branch_shows_the_categories
      save_link
      def @store.in_branch(*, **) = @items
      say("/domains Recipes Breakfast")
      tap("1️⃣")
      tap("🗑 Delete", @api.edited)
      tap("Yes, delete", @api.edited)
      assert_equal "Nothing saved yet. Send me a link or a text!", @api.edited.last[:text]
    end

    def test_a_deleted_link_behind_a_number
      save_link
      say("/recent")
      @store.items.clear
      tap("1️⃣")
      assert_equal "This link is already deleted.", last_text
    end

    def test_back_to_a_search
      save_link
      def @store.search(word, **) = @items.select { |item| item.title.include?(word) }
      say("/search Appam")
      list = @api.sent.last
      tap("1️⃣")
      tap("🗑 Delete", @api.edited)
      tap("No", @api.edited)
      @handler = new_handler(@revisits) # after a restart
      tap("⬅ Back to the list", @api.edited)
      assert_equal list[:text].sub("— Test", "— User 1"), @api.edited.last[:text] # the name is only in memory
    end

    def test_the_list_does_not_change_when_a_new_link_comes
      save_link
      say("/recent")
      list = last_text
      @store.items.unshift(NotionStore::Item.new(id: "f" * 32, title: "New", url: "https://example.com", path: ["Movies"], saved_by_id: ME))
      tap("1️⃣")
      assert_equal "#{list}\n\n#{LINE}\n👉 1️⃣ Appam", @api.edited.last[:text]
    end

    def test_a_message_without_text
      save_link
      say("/recent")
      press(buttons(@api.sent.last)["1️⃣"], text: nil)
      assert_equal "👉 Appam — Test\nRecipes > Breakfast\nhttps://example.com/a", @api.edited.last[:text]
      assert_includes buttons(@api.edited.last), "⬅ Back to the list"
    end

    def test_a_list_that_is_too_long_leaves_only_its_first_line
      save_link
      @store.items.first.url = "https://example.com/#{'a' * 1920}"
      @store.items << @store.items.first.dup # together almost 4000 characters
      say("/recent")
      tap("1️⃣")
      assert @api.edited.last[:text].start_with?("Latest links (everyone)\n\n#{LINE}\n👉 Appam — Test\nRecipes > Breakfast\nhttps://example.com/")
      assert_equal 1, @api.sent.size - 1 # still the same message
      tap("⬅ Back to the list", @api.edited)
      assert_equal last_text, @api.edited.last[:text]
    end

    def test_back_to_page_2
      @store.items = (1..11).map do |number|
        NotionStore::Item.new(id: format("%032x", number), title: "Link #{number}", url: "https://example.com", path: ["Movies"], saved_by_id: ME)
      end
      def @store.latest(offset:, limit:, **) = @items.drop(offset).first(limit)
      say("/recent")
      tap("Next ▶")
      page = @api.edited.last
      tap("1️⃣1️⃣", @api.edited)
      assert @api.edited.last[:text].start_with?("#{page[:text]}\n\n#{LINE}\n👉 1️⃣1️⃣ Link 11")
      tap("⬅ Back to the list", @api.edited)
      assert_equal page, @api.edited.last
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

    def test_the_button_for_revisits
      due_revisit
      say("/help")
      assert_equal [["🕒 Recent", "⏰ Revisits", "🗂 Domains"], ["🔍 Search", "● 👥 All", "○ 👤 Mine"], ["👁 All", "🤖 AI"]], bottom_rows
      assert_includes last_text, "\n⏰ Revisits - the links you want to revisit\n🗂 Domains - "
      say("/revisits")
      list = @api.sent.last
      say("⏰ Revisits")
      assert_equal list, @api.sent.last
      assert_includes last_text, "1️⃣ Appam"
      assert_empty @store.saved
    end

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
      assert_equal ["1️⃣", "2️⃣"], buttons(@api.sent.last).keys
      list = @api.sent.last

      tap("1️⃣")
      assert_equal "#{list[:text]}\n\n#{LINE}\n👉 1️⃣ Appam\n⏰ Mon 14 Dec 2026", @api.edited.last[:text]
      tap("⬅ Back to the list", @api.edited)
      assert_equal list[:text], @api.edited.last[:text]
      tap("1️⃣", @api.edited)
      tap("✅ Mark as done", @api.edited)
      assert_equal "Done", @revisits.rows.first.status
      tap("⬅ Back to the list", @api.edited)
      assert_includes @api.edited.last[:text], "1️⃣ Old tool"

      # The link of this one is gone.
      tap("1️⃣", @api.edited)
      assert @api.edited.last[:text].end_with?("\n\n#{LINE}\n👉 1️⃣ Old tool\n⏰ Tue 15 Dec 2026")
      assert_equal 2, @api.edited.last[:text].scan("Old tool").size # the list is still there
      assert_equal ["✅ Done", "⬅ Back to the list"], buttons(@api.edited.last).keys
      tap("✅ Done", @api.edited)
      assert_equal "You have no links to revisit.", @api.edited.last[:text]
    end

    def test_old_buttons_of_the_list
      due_revisit
      press("r:tick:-:#{REVISIT}")
      assert_equal "Done", @revisits.rows.first.status
      assert_equal "You have no links to revisit.", @api.edited.last[:text]
      press("r:ask:-:#{PLAIN_LINK}")
      press(buttons(@api.sent.last)["3 days"])
      assert_equal [ME, "2026-12-17", "Pending"], dues.first
    end

    def test_deleting_from_the_list
      due_revisit
      say("/revisits")
      tap("1️⃣")
      tap("🗑 Delete", @api.edited)
      tap("Yes, delete", @api.edited)
      assert_empty @store.items
      assert_equal "You have no links to revisit.", @api.edited.last[:text]
    end

    def test_pages_of_the_list
      11.times { |number| @revisits.add(format("%032x", number), chat_id: ME, due: TODAY + number, title: "Link #{number}") }
      say("/revisits")
      refute_includes last_text, "Link 10"
      press(buttons(@api.sent.last)["Next ▶"])
      assert_includes @api.edited.last[:text], "1️⃣1️⃣ Link 10"
      assert_includes buttons(@api.edited.last), "◀ Back"
    end

    # --- /todo and /done ---

    def test_done_moves_a_link_to_watched
      due = save_link["1 week"]
      press(due)
      say("/todo")
      assert_includes last_text, "👀 To do: Domains"
      assert_equal ["Recipes (1)"], buttons(@api.sent.last).keys

      press("r:done:-:#{@revisits.rows.first.id}")
      say("/todo")
      assert_includes last_text, "nothing to do here"
      say("/done Recipes Breakfast")
      assert_includes last_text, "✅ Done: Recipes > Breakfast"
      assert_includes last_text, "1️⃣ Appam"
      say("/todo", from: FRIEND) # not done for my friend
      assert_includes buttons(@api.sent.last), "Recipes (1)"
      say("/done @Nobody")
      assert_includes last_text, "I don't know @Nobody"
    end

    # --- The button for all links, the ones to do and the done ones ---

    def bottom_rows = @api.sent.last[:reply_markup][:keyboard].map { |row| row.map { |button| button[:text] } }

    # Everything behind the search button
    def after_search = bottom_rows.flatten.drop_while { |label| label != "🔍 Search" }.drop(1)

    # Two links: "Appam" is done, "Dune" is not.
    def one_done_link
      @store.items = [["Appam", LINK], ["Dune", LINK.tr("0", "9")]].map do |title, id|
        NotionStore::Item.new(id: id, title: title, url: "https://example.com", path: %w[Recipes Breakfast], saved_by_id: ME)
      end
      @revisits.add(REVISIT, chat_id: ME, due: nil, link_id: LINK, status: "Done")
      say("/refresh")
    end

    def listed = %w[Appam Dune].select { |title| last_text.include?("#{title} — ") }

    def test_each_tap_goes_to_the_next_group
      one_done_link
      say("/start")
      assert_equal ["● 👥 All", "○ 👤 Mine", "👁 All", "🤖 AI"], after_search
      [["👁 All", "👀 Now showing only links to do.", "👀 To do", %w[Dune]],
       ["👁 All", "👀 Now showing only links to do.", "👀 To do", %w[Dune]], # two quick taps are like one
       ["👀 To do", "✅ Now showing only links that are done.", "✅ Done", %w[Appam]],
       ["✅ Done", "👁 Now showing all links, to do and done.", "👁 All", %w[Appam Dune]]].each do |label, answer, next_label, titles|
        say(label)
        assert_equal answer, last_text
        assert_equal next_label, after_search[-2]
        ["🕒 Recent", "/recent", "/search a", "/domains Recipes Breakfast"].each do |list|
          say(list)
          expected = list.include?("search") ? titles & %w[Appam] : titles
          assert_equal expected, listed, "#{next_label}, #{list}"
        end
      end
      assert_empty @store.saved
    end

    def test_the_group_counts_for_the_search_button_and_the_categories
      one_done_link
      say("👀 To do") # now the done ones
      say("🔍 Search")
      say("a")
      assert_equal %w[Appam], listed
      say("🗂 Domains")
      assert_includes last_text, "✅ Done: Domains"
      assert_includes buttons(@api.sent.last), "Recipes (1)"
    end

    def test_the_group_and_the_commands_for_one_page
      one_done_link
      say("👁 All") # now the ones to do
      say("/done Recipes Breakfast")
      assert_equal %w[Appam], listed
      say("🕒 Recent")
      assert_equal %w[Dune], listed
    end

    def test_everyone_has_an_own_group
      one_done_link
      say("👁 All")
      say("/help", from: FRIEND)
      assert_equal "👁 All", after_search[-2]
      say("🕒 Recent", from: FRIEND)
      assert_equal %w[Appam Dune], listed
    end

    def test_the_help_explains_the_button
      say("/help")
      assert_includes last_text, "\n👁 All - tap it for only 👀 To do, tap again for only ✅ Done."
    end

    def test_the_place_of_the_button_in_tailored_mode
      names = { ME => "Person A", FRIEND => "Person B", 4 => "Person C" }
      { 2 => ["● 👤 Person A", "● 👤 Person B", "👁 All", "🤖 AI"],
        3 => ["● 👥 All of us", "○ 👤 Person A", "○ 👤 Person B", "○ 👤 Person C", "👁 All", "🤖 AI"] }.each do |count, row|
        users = Users.new(allowed_ids: names.keys.first(count), names: names.first(count).to_h, tailored: true)
        @handler.instance_variable_set(:@users, users)
        say("/start")
        assert_equal row, after_search
      end
    end

    def test_the_older_names_of_the_commands_still_work
      one_done_link
      { "/categories" => "/domains", "/unwatched" => "/todo", "/watched" => "/done" }.each do |old, new|
        ["", " Recipes Breakfast", " mine"].each do |names|
          say(new + names)
          answer = @api.sent.last
          say(old + names)
          assert_equal answer, @api.sent.last, old + names
        end
      end
    end

    def unwatched_list(from: ME)
      say("/todo Recipes Breakfast", from: from)
      buttons(@api.sent.last)
    end

    # The buttons "✅ 1️⃣" under older messages
    def old_tick = "w#{unwatched_list['1️⃣'].delete_prefix('i')}"

    def test_tick_marks_a_link_without_a_revisit
      save_link
      press(old_tick)
      assert_equal [[LINK, ME, nil, "Done", "Appam"]], @revisits.rows.map { |row| row.to_h.values_at(:link_id, :chat_id, :due, :status, :title) }
      assert_equal 7, @api.edited.last[:message_id]
      assert_includes @api.edited.last[:text], "Recipes > Breakfast (everyone): nothing to do here."
      assert_includes unwatched_list(from: FRIEND), "1️⃣" # only for me

      # A new revisit brings it back.
      press("r:pick:3d:#{PLAIN_LINK}")
      assert_equal [[ME, "2026-12-17", "Pending"]], dues
      assert_includes unwatched_list, "1️⃣"
    end

    def test_tick_finishes_a_revisit_that_is_still_to_come
      press(save_link["1 week"])
      press(old_tick)
      assert_equal [[ME, "2026-12-21", "Done"]], dues
    end

    def test_tick_for_a_deleted_link_or_without_revisits
      save_link
      tick = old_tick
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
      assert_equal ["✅ Correct", "❌ Wrong", "🔍 Why?", "🗑 Delete"], buttons(@api.sent.last).keys
      assert_equal "revisit 3d", @store.saved.first[:note]
      say("/recent")
      assert_equal ["1️⃣"], buttons(@api.sent.last).keys
      tap("1️⃣")
      assert_equal ["✅ Correct", "❌ Wrong", "🔍 Why?", "🗑 Delete", "⬅ Back to the list"], buttons(@api.edited.last).keys
      press(buttons(@api.sent.last)["1️⃣"].sub("i:", "m:")) # an old page
      assert_equal "Revisits are not set up yet. Add NOTION_REVISITS_DB_ID (see the README).", last_text
      %w[/revisits /todo /done].each do |command|
        say(command)
        assert_equal "Revisits are not set up yet. Add NOTION_REVISITS_DB_ID (see the README).", last_text
      end
      press("r:save:3d:#{PLAIN_LINK}")
      assert_equal "Revisits are not set up yet. Add NOTION_REVISITS_DB_ID (see the README).", last_text
      say("👀 To do") # from an older keyboard
      assert_equal "Revisits are not set up yet. Add NOTION_REVISITS_DB_ID (see the README).", last_text
      say("/help")
      assert_equal ["● 👥 All", "○ 👤 Mine", "🤖 AI"], after_search
      refute_includes last_text, "⏰ Revisits"
      refute_includes last_text, "👁"
    end
  end
end
