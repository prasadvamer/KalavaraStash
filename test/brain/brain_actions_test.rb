require "stringio"
require_relative "../test_helper"
require_relative "brain_fakes"
require_relative "../../lib/kalavara_stash/telegram/message_handler"
require_relative "../../lib/kalavara_stash/links/metadata"
require_relative "../../lib/kalavara_stash/users"

module KalavaraStash
  # Learning, the button "❌ Wrong", and merging or renaming categories.
  class BrainActionsTest < Minitest::Test
    ME = 1
    FRIEND = 3
    LINK = "0123abcd-0123-abcd-0123-abcd0123abcd".freeze
    PLAIN_LINK = LINK.delete("-").freeze

    class FakeApi
      attr_reader :sent, :edited

      def initialize
        @sent = []
        @edited = []
      end

      def send_message(**message) = @sent << message
      def edit_message_text(**message) = @edited << message
      def answer_callback_query(**) = true
      def send_chat_action(**) = nil
    end

    class FakeStore
      attr_accessor :error
      attr_reader :items, :updates, :moves, :checks

      def initialize
        @items = []
        @updates = []
        @moves = []
        @checks = []
      end

      def save(**link)
        @items << NotionStore::Item.new(id: LINK, **link.slice(:title, :url, :path, :saved_by_id, :note, :ai_path, :why, :prompt))
        LINK
      end

      def update(id, **answer)
        answer.slice(:check, :ai_path, :why, :prompt).each { |field, value| row(id)[field] = value }
        return @checks << answer if answer.key?(:check) && !answer.key?(:path) # only what the user says

        @updates << answer
        answer.slice(:title, :path).each { |field, value| row(id)[field] = value }
        row(id).has_path = true
      end

      def find(id) = row(id)&.dup
      def row(id) = @items.find { |item| item.id.delete("-") == id.delete("-") }
      def all = @items
      def checked = @items.select(&:check)

      def all_in(path) = @items.select { |item| item.path.first(path.size) == path }.map(&:dup)

      def move_branch(from, to)
        raise error if error

        @moves << [from, to].map { |path| path.join(" > ") }
      end
    end

    class FakeCategorizer
      attr_accessor :answer, :guide, :error, :errors, :guide_error
      attr_reader :calls, :guide_calls

      def initialize
        @calls = []
        @guide_calls = []
        @errors = []
        @answer = { title: "The Film", path: ["Videos", "Clips"], summary: "A film.", tags: [],
                    subject: "The Film", year: 2025, confidence: "high" }
        @guide = { guide: "About videos." }
      end

      def name = "Fake"
      def model = "test-model"

      def categorize(info, **options)
        @calls << options
        problem = errors.shift || error
        raise problem if problem

        answer.respond_to?(:call) ? answer.call(info, options) : answer
      end

      def rewrite_guide(**options)
        @guide_calls << options
        raise guide_error if guide_error

        guide
      end
    end

    def setup
      @api = FakeApi.new
      @store = FakeStore.new
      @categorizer = FakeCategorizer.new
      @brain_store = FakeBrainStore.new(["Rule", "No tips", "", :always])
      @log = StringIO.new
      @handler = new_handler
    end

    def new_handler(brain: :new, background: ->(&work) { work.call }, **options)
      @taxonomy = Taxonomy.new([%w[Films Dramas], %w[Movies Thrillers]])
      brain = Brain.new(store: @brain_store, taxonomy: @taxonomy).tap(&:reload) if brain == :new
      @pauses = []
      MessageHandler.new(api: @api, store: @store, categorizer: @categorizer, brain: brain, background: background,
                         taxonomy: @taxonomy, pause: ->(seconds) { @pauses << seconds },
                         metadata: Metadata.new(http: FakeHttp.new("example.com" => fixture("article.html"))),
                         users: Users.new(allowed_ids: [ME, FRIEND]), logger: Logger.new(@log), **options)
    end

    def say(text, from: ME)
      @handler.handle(Telegram::Bot::Types::Message.new(
                        message_id: 1, date: 0, chat: { id: from, type: "private" }, text: text,
                        from: { id: from, is_bot: false, first_name: "Test" }
                      ))
    end

    def press(data, from: ME, text: "Saved: x")
      @handler.handle(Telegram::Bot::Types::CallbackQuery.new(
                        id: "1", chat_instance: "1", data: data, from: { id: from, is_bot: false, first_name: "Test" },
                        message: { message_id: 7, date: 0, chat: { id: from, type: "private" }, text: text }
                      ))
    end

    def texts = @api.sent.map { |message| message[:text] }
    def rules = @brain_store.rows.select { |row| row.kind == "Rule" }.map(&:name)
    def save_link = say("https://example.com/a")

    # --- Learning ---

    def test_learns_after_the_answer
      later = []
      @handler = new_handler(background: ->(&work) { later << work })
      save_link
      assert texts.last.start_with?("Saved: Videos > Clips")
      assert_empty @categorizer.guide_calls

      later.each(&:call)
      call = @categorizer.guide_calls.first
      assert_equal ["Videos > Clips", "", "Videos > Clips", 2025], [call[:branch], call[:guide], call[:link][:path], call[:link][:year]]
      assert_equal "About videos.", @brain_store.to_h["Videos > Clips"]
      assert_equal 1, @api.sent.size
    end

    def test_the_ai_sees_the_rules
      save_link
      assert_includes @categorizer.calls.first[:brain], "- No tips"
    end

    def test_problems_while_learning_stay_in_the_log
      [Categorizer::Error.new("No answer."), RuntimeError.new("secret")].each do |error|
        @categorizer.guide_error = error
        save_link
        assert texts.last.start_with?("Saved:")
      end
      assert_equal 2, @api.sent.size
      assert_includes @log.string, "Brain: No answer."
      refute_includes @log.string, "secret"
    end

    def test_unsorted_links_teach_nothing
      @categorizer.error = Categorizer::Error.new("No answer.")
      save_link
      assert_empty @categorizer.guide_calls
    end

    def test_a_category_that_is_gone_gets_no_guide
      later = []
      @handler = new_handler(background: ->(&work) { later << work })
      save_link
      press("change:yes", text: merge_question("Videos", "Movies"))
      later.each(&:call)
      refute_includes @brain_store.to_h, "Videos > Clips"
    end

    def test_without_a_brain
      @handler = new_handler(brain: nil)
      save_link
      assert_equal "", @categorizer.calls.first[:brain]
      assert_empty @categorizer.guide_calls
      press("fix:#{PLAIN_LINK}")
      say("it is a movie")
      assert texts.last.end_with?("✏️ Fixed.")
      assert_equal ["No tips"], rules
    end

    def test_refresh_reads_the_brain
      @brain_store.add(kind: "Rule", name: "Another rule")
      say("/refresh")
      assert_equal "Reloaded: 0 domains, 0 guides and 2 rules.", texts.last
    end

    def test_the_prompt_from_the_brain
      save_link
      assert_nil @categorizer.calls.last.fetch(:filing) # the built-in one

      @brain_store.add(kind: "Prompt", name: "Filing prompt v1", guide: "My way", ticked: [:active])
      say("/refresh")
      assert_equal "Reloaded: 1 domains, 1 guides and 1 rules.\nPrompt: Filing prompt v1", texts.last
      press("fix:#{PLAIN_LINK}")
      say("it is a movie")
      add_links(1, %w[Films Dramas])
      say("/reclassify films")
      press("sort:all", text: texts.last)
      assert_equal ["My way"], @categorizer.calls.drop(1).map { |call| call[:filing] }.uniq

      @brain_store.add(kind: "Prompt", name: "v2", guide: "Other", ticked: [:active])
      say("/refresh")
      assert_includes texts.last, "more than one prompt"
      assert_includes @log.string, "WARN"
      save_link
      assert_nil @categorizer.calls.last[:filing]
    end

    def test_the_last_prompt_stays_when_notion_fails
      @brain_store.add(kind: "Prompt", name: "v1", guide: "My way", ticked: [:active])
      @handler = new_handler
      @brain_store.define_singleton_method(:all) { raise BrainStore::Error, "down" }
      say("/refresh")
      assert_equal "Notion problem: down", texts.last
      save_link
      assert_equal "My way", @categorizer.calls.last[:filing]
    end

    # --- Fix ---

    def start_fix
      save_link
      press("fix:#{PLAIN_LINK}")
      @categorizer.answer = @categorizer.answer.merge(path: ["movies", "Thrillers"])
    end

    def test_fix
      start_fix
      assert texts.last.start_with?("What should I change about \"The Film\"?")
      say("this is about the movie")

      correction = @categorizer.calls.last[:correction]
      assert_equal "this is about the movie", correction[:text]
      assert_equal({ title: "The Film", path: "Videos > Clips" }, correction[:saved_as])
      update = @store.updates.first
      assert_equal [%w[Movies Thrillers], 2025], update.values_at(:path, :year)
      refute_includes update, :confidence
      assert_equal "Saved: Movies > Thrillers\nA film.\n✏️ Fixed. I will remember this.", texts.last
      assert_equal 'For links like "The Film" (now Movies > Thrillers): this is about the movie', rules.last
      assert_equal "Movies > Thrillers", @categorizer.guide_calls.last[:branch]

      say("/domains") # Videos had one link, so it is gone
      labels = @api.sent.last.dig(:reply_markup, :inline_keyboard).flatten.map { |button| button[:text] }
      assert_equal ["Films (1)", "Movies (2)"], labels

      say("thanks") # only one message is the correction, the next one is a new text
      assert_equal 1, @store.updates.size
      assert_equal "thanks", @store.items.last.title
    end

    def test_fix_and_sort_a_text
      seen = nil
      @categorizer.answer = lambda do |info, options|
        seen = [info.platform, info.title, info.text, options[:note]]
        { title: "Another title", path: %w[Movies Thrillers], summary: "S", tags: [], confidence: "high" }
      end
      say("Watch it\nwith Amma")
      press("fix:#{PLAIN_LINK}")
      assert texts.last.start_with?("What should I change about \"Watch it with Amma\"?")
      say("it is a movie")
      assert_equal ["Text", "Watch it with Amma", "Watch it\nwith Amma", ""], seen

      @store.row(LINK).title = "Watch it with Amma"
      @store.row(LINK).path = ["Unsorted", "To Review"]
      seen = nil
      say("/reclassify")
      press("sort:all", text: texts.last)
      assert_equal ["Text", "Watch it with Amma", "Watch it\nwith Amma", ""], seen
      refute_includes @store.updates.last, :title # the text stays the title
      assert_equal %w[Movies Thrillers], @store.row(LINK).path
    end

    def test_fix_can_be_tried_again
      start_fix
      @categorizer.error = Categorizer::Error.new("No answer.")
      say("it is a movie")
      assert_equal "No answer. Nothing was changed. Send your correction again to retry.", texts.last
      assert_empty @store.updates
      @categorizer.error = nil
      say("it is a movie")
      assert_equal 1, @store.updates.size
    end

    def test_fix_works_when_the_rule_cannot_be_saved
      start_fix
      @brain_store.error = BrainStore::Error.new("Notion is down.")
      say("it is a movie")
      assert_includes texts, "Saved: Movies > Thrillers\nA film.\n✏️ Fixed."
    end

    def test_a_command_or_a_link_cancels_the_fix
      ["/help", "https://example.com/b"].each do |other|
        start_fix
        say(other)
        say("hello")
      end
      assert_empty @store.updates
    end

    def test_only_the_owner_can_fix
      save_link
      press("fix:#{PLAIN_LINK}", from: FRIEND)
      assert_includes texts.last, "can fix this link"
      say("it is a movie", from: FRIEND)
      assert_empty @store.updates
    end

    # --- Checking how a link was sorted ---

    def answer_with_reason(**changes)
      @categorizer.answer = { title: "The Film", path: %w[Movies Thrillers], summary: "S", tags: [], confidence: "high", model: "m1",
                              reason: "It is a film.", second_choice: "Films > Dramas", **changes }
    end

    def test_why_shows_how_it_was_sorted
      @brain_store.add(kind: "Prompt", name: "Filing prompt v2", guide: "My way", ticked: [:active])
      @brain_store.add(kind: "Category", name: "Movies > Thrillers", guide: "About Ruby blocks")
      @handler = new_handler
      answer_with_reason
      say("https://example.com/a my note")
      press("why:#{PLAIN_LINK}", from: FRIEND)
      text = texts.last
      assert text.start_with?("🔍 The Film\nPlace: Movies > Thrillers\n\nReason: It is a film.\nSecond choice: Films > Dramas\nRead: title"), text
      ['Your note: "my note"', "Rules used: 1", "Complete guides used: Movies > Thrillers", "Prompt: Filing prompt v2", "Model: m1, confidence: high"].each { |part| assert_includes text, part }
      refute_includes text, "Web search"
    end

    def test_why_for_an_older_link
      save_link # without a model there is nothing to save
      press("why:#{PLAIN_LINK}")
      assert_includes texts.last, "I did not save how"
      @store.items.clear
      press("why:#{PLAIN_LINK}")
      assert_equal "This link is already deleted.", texts.last
    end

    def test_correct_and_wrong
      answer_with_reason
      save_link
      press("ok:#{PLAIN_LINK}")
      assert_equal [{ check: "Correct" }], @store.checks
      assert_empty rules - ["No tips"]

      press("fix:#{PLAIN_LINK}") # changed their mind
      assert_equal({ check: "Wrong" }, @store.checks.last)
      press("ok:#{PLAIN_LINK}") # and back, nothing has moved yet
      assert_equal({ check: "Correct" }, @store.checks.last)

      press("fix:#{PLAIN_LINK}")
      answer_with_reason(path: %w[Films Dramas])
      say("it is a drama")
      item = @store.row(LINK)
      assert_equal [%w[Films Dramas], "Movies > Thrillers", "Wrong"], [item.path, item.ai_path, item.check]
      press("why:#{PLAIN_LINK}")
      assert_includes texts.last, "Place: Films > Dramas\nFirst place: Movies > Thrillers\nYou said: ❌ Wrong\n"

      press("ok:#{PLAIN_LINK}") # the new place is right, the first one stays wrong
      assert_equal "Wrong", item.check
      assert_includes texts.last, "still counts it as wrong"
    end

    def test_who_can_check_what
      save_link
      press("ok:#{PLAIN_LINK}", from: FRIEND)
      assert_equal "Only Test can check this link.", texts.last
      @store.row(LINK).path = ["Unsorted", "To Review"]
      press("ok:#{PLAIN_LINK}")
      assert_includes texts.last, "did not sort this link yet"
      press("fix:#{PLAIN_LINK}")
      assert_empty @store.checks # nobody sorted it, so nothing was wrong

      @store.row(LINK).path = %w[Videos Clips] # from before we saved the first place
      press("ok:#{PLAIN_LINK}")
      assert_equal [{ check: "Correct", ai_path: "Videos > Clips" }], @store.checks
    end

    def test_review
      say("/review")
      assert_includes texts.last, "No link is checked yet"
      { "v2" => %w[Correct Correct Wrong], "v1" => %w[Wrong Wrong Wrong], nil => ["Correct"] }.each do |prompt, checks|
        checks.each { |check| add_links(1, %w[Career Jobs], check: check, prompt: prompt, ai_path: "Career > Boosters") }
      end
      add_links(1, %w[Career Boosters], check: "Wrong", prompt: "v1", ai_path: "Career > Boosters") # not corrected yet
      add_links(1, ["Films"])
      say("/review")
      assert_equal "🎯 How well the links were sorted\n\nv2: 2 correct, 1 wrong (67% correct)\n• Career > Boosters → Career > Jobs (1), such as \"Link 2\"\n\n" \
                   "v1: 0 correct, 4 wrong (0% correct)\n• Career > Boosters → Career > Jobs (3), such as \"Link 3\"\n• Career > Boosters (1), such as \"Link 7\"\n\n" \
                   "Unknown prompt: 1 correct, 0 wrong (100% correct)", texts.last
    end

    def test_reclassify_leaves_checked_links_alone_and_saves_the_reason
      add_links(1, %w[Films Dramas], check: "Correct", ai_path: "Films > Dramas")
      add_links(1, %w[Films Dramas], check: "Wrong", ai_path: "Movies")
      add_links(1, %w[Films Dramas], check: "Wrong", ai_path: "Films > Dramas") # wrong, but nobody said where it belongs
      add_links(1, %w[Films Dramas])
      answer_with_reason
      say("/reclassify films")
      assert_includes texts.last, "Links: 2,"
      press("sort:all", text: texts.last)
      assert_equal ["Films > Dramas", "Films > Dramas", "Movies > Thrillers", "Movies > Thrillers"], paths
      item = @store.items[2]
      assert_equal [nil, "Movies > Thrillers", "Built-in"], [item.check, item.ai_path, item.prompt]
      refute_includes item.why, "Complete guides"
    end

    # --- Merging, moving and splitting ---

    def merge_question(from, to) = ChangeButtons.question(ChangeButtons::Change.new(:merge, [from], [to]))

    # Saves a link, and the AI suggests this change. Returns the last message.
    def suggest(from = nil, to = nil, **other)
      @categorizer.guide = { guide: "g", change_from: from, change_to: to, reason: "Same\ntopic.", **other }
      save_link
      @api.sent.last
    end

    def test_merge_needs_a_yes
      question = suggest("films", "movies")
      assert_equal "💡 Merge these branches?\nFrom: Films\nTo: Movies\nSame topic.", question[:text]
      assert_empty @store.moves

      press("change:yes", text: question[:text])
      assert_equal [%w[Films Movies]], @store.moves
      assert_equal 'Use the branch "Movies", not "Films".', rules.last
      assert_equal '✅ Merged "Films" into "Movies".', @api.edited.last[:text]
      assert_equal({ "Dramas" => 1, "Thrillers" => 1 }, @taxonomy.children(["Movies"]))

      press("change:yes", text: question[:text]) # pressed twice
      assert_equal 1, @store.moves.size
      assert_equal "The domains have changed since I asked this.", @api.edited.last[:text]
    end

    def test_move_a_deeper_branch
      question = suggest("Films > Dramas", "movies > Old, Dramas")
      assert question[:text].start_with?("💡 Move or rename this branch?\nFrom: Films > Dramas\nTo: Movies > Old Dramas\n")
      press("change:yes", text: question[:text])
      assert_equal [["Films > Dramas", "Movies > Old Dramas"]], @store.moves
      assert @taxonomy.branch?(["Movies", "Old Dramas"])
    end

    def test_no_is_remembered
      question = suggest("Films", "Movies")
      press("change:no", text: question[:text])
      assert_empty @store.moves
      assert_equal 'Keep the branch "Films" as it is: do not merge it into "Movies".', rules.last
      assert suggest("Movies", "Films")[:text].start_with?("Saved:") # not asked again

      @handler = new_handler # after a restart the rule says it
      [%w[Films Movies], %w[Movies Films]].each { |from, to| assert suggest(from, to)[:text].start_with?("Saved:") }
      assert suggest("Films", "Movies > Old")[:text].start_with?("💡")
    end

    def test_useless_suggestions_are_ignored
      [[nil, nil], ["Unknown", "Movies"], ["Films", "films"], ["Films", ""], ["Films", "Unsorted"],
       ["Films", "Films > Old"], ["Films", "A > B > C > D > E"]].each do |from, to| # inside itself, too deep
        assert suggest(from, to)[:text].start_with?("Saved:"), [from, to].inspect
      end
      [["Movies > Thrillers", %w[Old New]], ["Unknown", %w[A B]], [nil, nil]].each do |branch, groups| # only 1 link, ...
        assert suggest(split_branch: branch, split_into: groups)[:text].start_with?("Saved:"), branch.inspect
      end
    end

    def test_strangers_cannot_change_the_tree
      press("change:yes", from: 2, text: merge_question("Films", "Movies"))
      press("sort:all", from: 2, text: "🔁 Sort saved links again?\nBranch: everything")
      assert_empty @store.moves + @categorizer.calls
    end

    def test_a_problem_in_notion_keeps_the_question
      @store.error = NotionStore::Error.new("down")
      press("change:yes", text: merge_question("Films", "Movies"))
      assert_equal "Notion problem: down", texts.last
      assert_empty @api.edited
      @store.error = nil
      press("change:yes", text: merge_question("Films", "Movies"))
      assert_equal [%w[Films Movies]], @store.moves
    end

    # --- Sorting again ---

    def add_links(count, path, **other)
      count.times do
        number = @store.items.size
        @store.items << NotionStore::Item.new(**{ id: format("%032x", number), title: "Link #{number}", url: "https://example.com/#{number}",
                                                 path: path, saved_by_id: FRIEND, summary: "S", note: "" }, **other)
        @taxonomy.add(path)
      end
    end

    def paths = @store.items.map { |item| item.path.join(" > ") }

    def answer_with(*path) = @categorizer.answer = { title: "New", summary: "New", tags: ["new"], year: 2025, path: path }

    def button_labels(message) = message.dig(:reply_markup, :inline_keyboard).flatten.map { |button| button[:text] }

    def test_split
      add_links(6, ["AI"])
      add_links(1, %w[AI Agents])
      question = suggest(split_branch: "ai", split_into: ["Agents", "Courses, Books", "AI"])
      assert_equal "💡 Split this branch?\nBranch: AI\nGroups: Agents, Courses Books\nSame topic.", question[:text]
      assert_equal "AI", paths.first

      @categorizer.calls.clear
      @categorizer.answer = lambda do |info, _options|
        { path: { "0" => %w[AI agents], "1" => %w[Technology AI Courses\ Books] }.fetch(info.url[-1], %w[Somewhere Else]) }
      end
      press("change:yes", text: question[:text])
      assert_equal 6, @categorizer.calls.size # the link in Agents has its place
      assert_equal ["AI > Agents", "AI > Courses Books", "AI", "AI", "AI", "AI", "AI > Agents"], paths.first(7)
      assert_equal [:path], @store.updates.last.keys
      assert_equal "✅ Done, 6 links.\n• 2 moved\n• 4 already in the right place\nSee the new tree with /domains.", texts.last
      assert_equal 4, @taxonomy.direct(["AI"])
    end

    def test_reclassify_asks_first_and_keeps_the_texts
      add_links(6, %w[Films Dramas])
      answer_with("movies", "Dramas", "Korean")
      say("/reclassify")
      assert texts.last.start_with?("🔁 Sort saved links again?\nBranch: everything\nLinks: 6, ")
      assert_equal ["Yes, all 6", "No"], button_labels(@api.sent.last)
      assert_empty @categorizer.calls

      press("sort:all", text: texts.last)
      assert_equal ["Movies > Dramas > Korean"], paths.uniq
      assert_equal 2025, @store.updates.first[:year]
      assert_empty @store.updates.first.keys & %i[title summary tags]
      assert_equal ["🔁 Sorting everything: 0 of 6", "🔁 Sorting everything: 5 of 6", "🔁 Sorting everything: finished"],
                   @api.edited.map { |message| message[:text] }
      assert_includes texts.last, "• 6 moved"
      assert_equal [SortActions::PAUSE] * 5, @pauses
      assert_equal 6, @taxonomy.total(%w[Movies Dramas Korean])

      first = @categorizer.calls.first
      refute_includes first[:categories], "  Dramas (6)" # the old places do not count
      assert_includes first[:categories], "Films"
      assert_includes first[:brain], "- No tips"
      assert_includes @categorizer.calls[1][:categories], "Korean (1)"
    end

    FakeLimits = Struct.new(:per_day_limit, :waits, :categorizer) do
      def per_day(_model) = per_day_limit
      def wait(_model, requests:) = asked.push(requests) && (waits.shift || 0)
      def asked = @asked ||= []
      def sent(_model) = 100 + (2 * categorizer.calls.size) # each link needs two requests
    end

    def test_reclassify_stays_within_the_limits
      @handler = new_handler(ai_limits: FakeLimits.new(6, [20, 0, 30], @categorizer))
      add_links(5, %w[Films Dramas])
      say("/reclassify")
      press("sort:all", text: texts.last)
      assert_equal [20, SortActions::PAUSE, 30], @pauses
      assert_equal 3, @categorizer.calls.size
      assert texts.last.start_with?("⏸ I stopped after 3 of 5 links."), texts.last
      assert_includes texts.last, "could go over the 6 requests of one day"
    end

    # when_needed is what the AI decides, see MessageHandlerTest
    def test_reclassify_searches_the_web_when_that_is_on
      search = Object.new
      search.define_singleton_method(:search) { |_query| [{ title: "Aaram", content: "A crime thriller." }] }
      @categorizer.answer = lambda do |_info, options|
        { title: "New", path: options[:findings] ? %w[Movies Thrillers] : ["Movies"], summary: "S", tags: [], confidence: "high", model: "m1",
          search_query: ("Aaram movie" if options[:lookup]) }
      end
      limits = FakeLimits.new(4, [], @categorizer)
      modes = { new_links: "never", reclassify: "when_needed" }
      @handler = new_handler(web_search: search, web_search_modes: modes, ai_limits: limits)
      add_links(1, %w[Films Dramas])
      say("/reclassify")
      assert_includes texts.last, "This needs 1 to 2 AI requests, up to 1 web searches and about 1 min."
      press("sort:all", text: texts.last)
      assert_equal [nil, "Aaram movie"], @categorizer.calls.map { |call| call.dig(:findings, :query) }
      assert_equal [%w[Movies Thrillers]], @store.items.map(&:path)
      assert_includes @store.items.last.why, "Aaram movie"
      assert_equal [2], limits.asked # room for both questions

      @handler = new_handler(web_search: search) # the default is never
      say("/reclassify")
      assert_includes texts.last, "This needs 1 AI requests and about 1 min."
    end

    def test_reclassify_one_branch
      add_links(2, %w[Films Dramas])
      add_links(1, ["Music"])
      answer_with("Movies")
      say("/reclassify films dramas")
      assert_includes texts.last, "Branch: Films > Dramas\nLinks: 2,"
      press("sort:all", text: texts.last)
      assert_equal %w[Movies Movies Music], paths

      say("/reclassify Cooking")
      assert_equal "No domain \"Cooking\". Send /domains to see all.", texts.last
    end

    def test_reclassify_no
      add_links(1, ["Music"])
      say("/reclassify")
      press("sort:no", text: texts.last)
      assert_equal "OK, nothing was changed.", @api.edited.last[:text]
      assert_empty @categorizer.calls
    end

    def test_only_the_links_that_are_left
      add_links(2, ["Music"], has_path: true)
      add_links(1, ["Music"])
      answer_with("Movies")
      say("/reclassify")
      assert_equal ["Only the 1 not sorted yet", "Yes, all 3", "No"], button_labels(@api.sent.last)
      press("sort:new", text: texts.last)
      assert_equal %w[Music Music Movies], paths
    end

    def reclassify_everything
      say("/reclassify")
      press("sort:all", text: texts.last)
    end

    def test_waits_once_when_the_ai_is_too_fast
      add_links(1, ["Music"])
      answer_with("Movies")
      @categorizer.errors = [Categorizer::RateLimited.new("Limit.")]
      reclassify_everything
      assert_equal [SortActions::LONG_PAUSE], @pauses
      assert_equal ["Movies"], paths
    end

    def test_stops_at_the_limit
      add_links(3, ["Music"])
      answer_with("Movies")
      @categorizer.errors = [nil, *Array.new(2) { Categorizer::RateLimited.new("Limit.") }]
      reclassify_everything
      assert_equal %w[Movies Music Music], paths
      assert texts.last.start_with?("⏸ I stopped after 1 of 3 links.\n• 1 moved\nLimit.\n")
      say("/reclassify") # not busy any more
      assert_equal "Only the 2 not sorted yet", button_labels(@api.sent.last).first
    end

    def test_one_problem_does_not_stop_the_others_but_three_do
      add_links(5, ["Music"])
      answer_with("Movies")
      @categorizer.errors = [Categorizer::Error.new("No answer.")]
      reclassify_everything
      assert_includes texts.last, "• 4 moved\n• 1 failed"

      @categorizer.error = Categorizer::Error.new("No answer.")
      reclassify_everything
      assert texts.last.start_with?("⏸ I stopped after 3 of 5 links.")
    end

    def test_one_sorting_at_a_time
      later = []
      @handler = new_handler(background: ->(&work) { later << work })
      add_links(2, ["Music"])
      answer_with("Movies")
      reclassify_everything
      say("/reclassify")
      assert_equal "I am still sorting links. Please wait until that is done.", texts.last
      press("change:yes", text: merge_question("Films", "Movies"))
      assert_equal "I am still sorting links. Please wait until that is done.", texts.last
      assert_empty @store.moves

      @store.items.shift # deleted while we wait
      later.each(&:call)
      assert_includes texts.last, "• 1 moved\n• 1 deleted in the meantime"
      say("/reclassify")
      assert_includes texts.last, "Links: 1,"
    end

    def test_a_crash_while_sorting_says_so
      add_links(1, ["Music"])
      @categorizer.error = RuntimeError.new("secret")
      reclassify_everything
      assert_includes texts.last, "Something went wrong while sorting."
      refute_includes @log.string, "secret"
      say("/reclassify")
      refute_equal "I am still sorting links. Please wait until that is done.", texts.last
    end

    def test_unsorted_links_get_everything_and_unreadable_pages_their_old_texts
      add_links(1, ["Unsorted", "To Review"])
      add_links(1, ["Music"], url: "https://gone.test/x")
      infos = []
      @categorizer.answer = lambda do |info, _options|
        infos << info
        { title: "New", summary: "New", tags: [], path: ["Movies"] }
      end
      reclassify_everything
      assert_equal "New", @store.updates[0][:title]
      refute_includes @store.updates[1], :title
      assert_equal ["Link 1", "S"], [infos[1].title, infos[1].description]
      refute @taxonomy.branch?(["Unsorted"])
    end
  end
end
