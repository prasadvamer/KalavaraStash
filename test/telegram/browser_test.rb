require_relative "../test_helper"
require_relative "../revisits/revisit_fakes"
require_relative "../../lib/kalavara_stash/telegram/browser"
require_relative "../../lib/kalavara_stash/notion/notion_store"
require_relative "../../lib/kalavara_stash/users"

module KalavaraStash
  class BrowserTest < Minitest::Test
    ME = 111
    FRIEND = 222

    # Answers from a list of items, with the same rules as NotionStore.
    class ListStore
      attr_accessor :items

      def all(user_id: nil) = @items.select { |item| user_id.nil? || item.saved_by_id == user_id }
      def latest(user_id: nil, offset: 0, limit: 10) = all(user_id: user_id).drop(offset).first(limit)
      def search(word, user_id: nil, **page) = pick(user_id, **page) { |item| item.title.include?(word) }

      def in_branch(path, only: false, user_id: nil, **page)
        pick(user_id, **page) { |i| only ? i.path == path : i.path.first(path.size) == path }
      end

      private

      def pick(user_id, offset:, limit:, &) = all(user_id: user_id).select(&).drop(offset).first(limit)
    end

    def setup
      @store = ListStore.new
      @store.items = [item("Payasam", "Recipes", "Desserts", ME), item("Sambar", "Recipes", "Curries", FRIEND),
                      item("Munnar", "Travel", "Kerala", FRIEND)]
      @users = Users.new(allowed_ids: [ME, FRIEND], names: { ME => "PersonA", FRIEND => "PersonB" })
      @browser = new_browser
    end

    def new_browser = Browser.new(store: @store, taxonomy: Taxonomy.from_items(@store.items), users: @users)

    def item(title, category, subcategory, user_id)
      NotionStore::Item.new(id: "0123abcd-0123-abcd-0123-abcd0123abcd", title: title, url: "https://example.com",
                            path: [category, *subcategory], saved_by_id: user_id)
    end

    def labels(view) = view.rows.map { |row| row.map { |button| button[:text] } }

    # Presses the button with this label.
    def tap(view, label, browser: @browser)
      button = view.rows.flatten.find { |candidate| candidate[:text] == label } or flunk "No button #{label}"
      assert_operator button[:callback_data].bytesize, :<=, 64
      browser.open(button[:callback_data], viewer: ME, text: view.text)
    end

    def test_from_categories_to_links_and_back
      view = @browser.categories(user_id: nil, viewer: ME)
      assert_equal "Categories (everyone)\nTap one to open it.", view.text
      assert_equal [["Recipes (2)", "Travel (1)"]], labels(view)

      view = tap(view, "Recipes (2)")
      assert_equal [["All (2)"], ["Curries (1)", "Desserts (1)"], ["⬅ Categories"]], labels(view)

      links = tap(view, "Desserts (1)")
      assert_equal "Recipes > Desserts (everyone)\n\n1️⃣ Payasam — PersonA\nRecipes > Desserts\nhttps://example.com", links.text
      assert_equal [["✓ 👥 All", "PersonA", "PersonB"], ["🗑 1️⃣"], ["⬅ Recipes", "⬅ Categories"]], labels(links)

      assert_includes tap(view, "All (2)").text, "2️⃣ Sambar — PersonB"
      assert_equal view, tap(links, "⬅ Recipes")
      assert_includes tap(links, "⬅ Categories").text, "Categories (everyone)"
    end

    def test_level_by_level
      @store.items = [item("A", "Technology", %w[AI Agents Skills], ME), item("B", "Technology", %w[AI Agents], FRIEND),
                      item("C", "Technology", "AI", ME)]
      @browser = new_browser
      ai = tap(tap(@browser.categories(user_id: nil, viewer: ME), "Technology (3)"), "AI (3)")
      assert_equal "Technology > AI (everyone)\nTap one to open it.", ai.text
      assert_equal [["All (3)"], ["Agents (2)", "Only here (1)"], ["⬅ Technology", "⬅ Categories"]], labels(ai)

      only = tap(ai, "Only here (1)")
      assert only.text.start_with?("Only in Technology > AI (everyone)\n\n1️⃣ C — PersonA\nTechnology > AI\n")
      assert_equal ai, tap(only, "⬅ AI")
      assert_equal ai, tap(tap(ai, "All (3)"), "⬅ AI")

      agents = tap(ai, "Agents (2)")
      skills = tap(agents, "Skills (1)")
      assert skills.text.start_with?("Technology > AI > Agents > Skills (everyone)\n\n1️⃣ A")
      assert_equal agents, tap(skills, "⬅ Agents")
      assert_equal ai, tap(agents, "⬅ AI")

      mine = tap(tap(ai, "All (3)"), "PersonB")
      assert_equal [["All (1)"], ["Agents (1)"], ["⬅ Technology", "⬅ Categories"]], labels(tap(mine, "⬅ AI"))
    end

    def test_buttons_work_after_a_restart
      view = @browser.categories(user_id: nil, viewer: ME)
      assert_includes tap(view, "Travel (1)", browser: new_browser).text, "Travel (everyone)"
    end

    def test_person_buttons
      view = @browser.links(["Recipes"], user_id: nil, viewer: ME)
      friend = tap(view, "PersonB")
      assert_equal "Recipes (only PersonB)", friend.text.lines.first.chomp
      refute_includes friend.text, "Payasam"
      assert_equal ["👥 All", "PersonA", "✓ PersonB"], labels(friend).first
      refute_includes labels(friend).flatten, "🗑 1️⃣" # not my link
      assert_equal "Recipes (only mine)", tap(friend, "PersonA").text.lines.first.chomp
      assert_equal [["Recipes (1)", "Travel (1)"]], labels(tap(friend, "⬅ Categories")) # counts of PersonB
    end

    def test_no_person_buttons_for_a_single_user
      @users = Users.new(allowed_ids: [ME])
      refute_includes labels(new_browser.recent(user_id: nil, viewer: ME)).flatten, "👥 All"
    end

    def test_tailored_mode
      @users = Users.new(allowed_ids: [ME, FRIEND], names: { ME => "Person A", FRIEND => "Person B" }, tailored: true)
      @users.learn([NotionStore::Item.new(saved_by: "Old user", saved_by_id: 333)])
      @browser = new_browser
      assert_equal "Categories (Person A & Person B)\nTap one to open it.", @browser.categories(user_id: nil, viewer: ME).text

      view = @browser.search("a", user_id: nil, viewer: ME)
      assert_equal "Results for \"a\" (Person A & Person B)", view.text.lines.first.chomp
      assert_equal ["✓ Person A", "✓ Person B"], labels(view).first

      only_b = tap(view, "✓ Person A") # turns A off
      assert_equal "Results for \"a\" (only Person B)", only_b.text.lines.first.chomp
      assert_equal ["Person A", "✓ Person B"], labels(only_b).first
      only_a = tap(view, "✓ Person B")
      assert_equal "Results for \"a\" (only mine)", only_a.text.lines.first.chomp
      assert_equal ["✓ Person A", "Person B"], labels(only_a).first
      assert_equal view, tap(only_b, "Person A")  # both on
      assert_equal view, tap(only_b, "✓ Person B") # both off
      assert_equal view, tap(only_a, "Person B")
      assert_equal view, @browser.open("find:0:0", viewer: ME, text: view.text) # the older button "👥 Both"
    end

    def test_tailored_mode_for_three
      @users = Users.new(allowed_ids: [ME, FRIEND, 333], tailored: true,
                         names: { ME => "Person A", FRIEND => "Person B", 333 => "Person C" })
      view = new_browser.recent(user_id: nil, viewer: ME)
      assert_equal "Latest links (Person A, Person B & Person C)", view.text.lines.first.chomp
      assert_equal ["✓ 👥 All of us", "Person A", "Person B", "Person C"], labels(view).first
    end

    def test_pages_of_links
      @store.items = (1..21).map { |number| item("Link #{number}", "Recipes", "Desserts", ME) }
      first = new_browser.recent(user_id: nil, viewer: ME)
      assert_includes labels(first), ["Next ▶"]
      refute_includes first.text, "Link 11"

      second = tap(first, "Next ▶")
      assert_equal "Latest links (everyone), page 2", second.text.lines.first.chomp
      assert_includes second.text, "1️⃣1️⃣ Link 11 — PersonA"
      assert_includes labels(second), ["◀ Back", "Next ▶"]
      assert_includes labels(second).flatten, "🗑 2️⃣0️⃣"

      third = tap(second, "Next ▶")
      assert_includes labels(third), ["◀ Back"]
      assert_equal first, tap(second, "◀ Back")
    end

    def test_pages_of_categories
      @store.items = (10..21).map { |number| item("Link", "Category #{number}", "Sub", ME) }
      @browser = new_browser
      first = @browser.categories(user_id: nil, viewer: ME)
      assert_equal 10, labels(first).flatten.grep(/Category/).size
      assert_equal [["Category 20 (1)", "Category 21 (1)"], ["◀ Back"]], labels(tap(first, "Next ▶"))
    end

    def test_search_keeps_the_word
      word = 'say "hi" (now)'
      @store.items = (1..11).map { |number| item("#{word} #{number}", "Recipes", "Desserts", FRIEND) }
      view = tap(@browser.search(word, user_id: nil, viewer: ME), "Next ▶")
      assert_includes view.text, "#{word} 11"
      view = tap(view, "PersonA")
      assert_equal "Results for \"#{word}\" (only mine): nothing found.", view.text
      assert_includes tap(view, "PersonB").text, "#{word} 1"
    end

    def test_long_names_are_cut_on_buttons
      name = "Personal Development Books"
      @store.items = [item("A", name, [name, "Deep"], ME), item("B", name, "കാപ്പിക്കുരുവിന്റെ ചരിത്രം മുഴുവൻ", ME)]
      view = new_browser.categories(user_id: nil, viewer: ME)
      assert_equal [["Personal Deve… (2)"]], labels(view)
      view = tap(view, "Personal Deve… (2)", browser: new_browser)
      assert_equal "#{name} (everyone)\nTap one to open it.", view.text
      cut = labels(view).flatten.grep(/കാ/).first
      assert_equal "കാപ്പിക്കുരുവിന്റെ ചരിത്രം മുഴുവൻ".grapheme_clusters.first(13).join.rstrip, cut[/\A(.*)… \(1\)\z/, 1]
      deep = tap(view, "Personal Deve… (1)", browser: new_browser)
      assert_includes labels(deep).last, "⬅ Personal Deve…"
    end

    def test_three_short_names_share_a_row
      @store.items = %w[Food Movies Music Travel].map { |name| item("Link", name, nil, ME) }
      assert_equal [["Food (1)", "Movies (1)", "Music (1)"], ["Travel (1)"]], labels(new_browser.categories(user_id: nil, viewer: ME))
      @store.items << item("Link", "Technology", nil, ME) # one longer name: all rows get two
      assert_equal [2, 2, 1], labels(new_browser.categories(user_id: nil, viewer: ME)).map(&:size)
    end

    # --- Unwatched and watched ---

    # Links with the numbers 1 to 5. I finished 1, my revisit of 2 is still to come, I missed
    # the one of 3, number 4 never had one, and only my friend finished 5.
    def with_revisits
      @store.items = [["Dune", "Movies", "Sci-Fi"], ["Heat", "Movies", "Crime"], ["Alien", "Movies", "Sci-Fi"],
                      ["Best of 2026", "Movies", nil], ["Appam", "Recipes", nil]].map.with_index(1) do |(title, *path), number|
        item(title, *path, number == 3 ? FRIEND : ME).tap { |link| link.id = format("%032x", number).sub(/\A(.{8})/, '\\1-') }
      end
      @revisits = FakeRevisits.new
      { 1 => [ME, "Done"], 2 => [ME, "Pending"], 3 => [ME, "Missed"], 5 => [FRIEND, "Done"] }.each do |number, (person, status)|
        @revisits.add("r#{number}", chat_id: person, due: Date.new(2026, 12, 14), link_id: format("%032x", number), status: status)
      end
      @browser = Browser.new(store: @store, taxonomy: Taxonomy.from_items(@store.items), users: @users, revisits: @revisits)
    end

    def titles(view) = view.text.scan(/(?:️⃣|🔟) (.*) — /).flatten

    def test_unwatched_by_category
      with_revisits
      all = @browser.categories(user_id: nil, viewer: ME)
      assert_equal [["👀 Unwatched (4)", "✅ Watched (1)"], ["Movies (4)", "Recipes (1)"]], labels(all)

      unwatched = tap(all, "👀 Unwatched (4)")
      assert_equal "👀 Unwatched: Categories (everyone)\nTap one to open it.", unwatched.text
      assert_equal [["✓ 👀 Unwatched (4)", "✅ Watched (1)"], ["All (4)"], ["Movies (3)", "Recipes (1)"]], labels(unwatched)
      assert_equal all, tap(unwatched, "✓ 👀 Unwatched (4)") # tap again: all links
      assert_equal ["Heat", "Alien", "Best of 2026", "Appam"], titles(tap(unwatched, "All (4)"))
      assert_equal unwatched, tap(tap(unwatched, "All (4)"), "⬅ Categories")

      movies = tap(unwatched, "Movies (3)")
      assert_equal [["✓ 👀 Unwatched (3)", "✅ Watched (1)"], ["All (3)"], ["Crime (1)", "Sci-Fi (1)"], ["Only here (1)"], ["⬅ Categories"]],
                   labels(movies)
      assert_equal ["Heat", "Alien", "Best of 2026"], titles(tap(movies, "All (3)"))
      assert_equal ["Best of 2026"], titles(tap(movies, "Only here (1)"))
      scifi = tap(movies, "Sci-Fi (1)")
      assert_equal ["Alien"], titles(scifi)
      assert_equal movies, tap(scifi, "⬅ Movies")
      assert_equal ["Dune"], titles(tap(scifi, "✅ Watched (1)"))
    end

    def test_unwatched_and_the_person_who_saved_it
      with_revisits
      mine = tap(@browser.recent(user_id: nil, viewer: ME, seen: "u"), "PersonA")
      assert_equal "👀 Unwatched: Latest links (only mine)", mine.text.lines.first.chomp
      assert_equal ["Heat", "Best of 2026", "Appam"], titles(mine)
      # Everyone has their own list: my friend finished only the recipe.
      assert_equal ["Appam"], titles(@browser.recent(user_id: nil, viewer: FRIEND, seen: "w"))
    end

    def test_a_new_revisit_makes_a_link_unwatched_again
      with_revisits
      @revisits.update_status("r1", "Pending")
      empty = @browser.categories(user_id: nil, viewer: ME, seen: "w")
      assert_equal "✅ Watched: Categories (everyone): nothing found.", empty.text
      assert_equal [["👀 Unwatched (5)", "✓ ✅ Watched (0)"]], labels(empty) # still a way out
    end

    def test_lists_of_all_links_need_no_extra_request
      with_revisits
      def @revisits.done_links(_chat_id) = raise("not needed")
      view = @browser.links(["Movies"], user_id: nil, viewer: ME)
      assert_includes labels(view), ["👀 Unwatched", "✅ Watched"]
    end

    def test_pages_of_unwatched_links
      with_revisits
      @store.items = (1..12).map { |number| item("Link #{number}", "Movies", nil, ME).tap { |link| link.id = format("%032x", number) } }
      first = @browser.recent(user_id: nil, viewer: ME, seen: "u") # without link 1
      second = tap(first, "Next ▶")
      assert_equal (2..11).map { |number| "Link #{number}" }, titles(first)
      assert_equal ["Link 12"], titles(second)
      assert_equal first, tap(second, "◀ Back")
    end

    def test_tick_buttons_only_under_unwatched_links
      with_revisits
      ticks = ->(view) { labels(view).flatten.grep(/\A✅ \d/) }
      assert_equal ["✅ 1️⃣", "✅ 2️⃣", "✅ 3️⃣", "✅ 4️⃣"], ticks.(@browser.recent(user_id: nil, viewer: ME, seen: "u")) # also for links of others
      assert_empty ticks.(@browser.recent(user_id: nil, viewer: ME, seen: "w"))
      assert_empty ticks.(@browser.recent(user_id: nil, viewer: ME))
    end

    def test_a_link_that_was_just_done_leaves_the_list
      with_revisits
      @store.items = (1..12).map { |number| item("Link #{number}", "Movies", nil, ME).tap { |link| link.id = format("%032x", number) } }
      # Links 2 to 12 are unwatched, so page 2 has only link 12. Notion does not know yet that it is done.
      view = @browser.open("new.u:0:1", viewer: ME, text: nil, done: format("%032x", 12))
      assert_equal (2..11).map { |number| "Link #{number}" }, titles(view)
      assert_includes labels(view), ["✓ 👀 Unwatched (10)", "✅ Watched (2)"]
      refute_includes labels(view).flatten, "Next ▶"
    end

    def test_tick_button_data
      link = NotionStore::Item.new(id: "fbffbfff-0123-abcd-0123-abcd0123abcd")
      page = "list:1a2b3c4d.u:#{9_999_999_999_999_999}:9999" # the longest one
      data = RevisitButtons.rows_for_unwatched([[link, 1]], page).first.first[:callback_data]
      assert_operator data.bytesize, :<=, 64
      assert_equal [link.id.delete("-"), page], RevisitButtons.parse_unwatched(data)
      assert_nil RevisitButtons.parse_unwatched("w:abc:#{page}")
      assert_nil RevisitButtons.parse_unwatched(page)
    end

    def test_unwatched_needs_revisits
      assert_empty labels(@browser.categories(user_id: nil, viewer: ME)).flatten.grep(/atched/)
      view = @browser.open("cats.u:0:0", viewer: ME, text: nil) # an old button
      assert_equal "Categories (everyone)\nTap one to open it.", view.text
    end

    def test_old_buttons
      gone = "list:#{'0' * 8}:0:0"
      [gone, "list:#{'0' * 8}:-:0:0", "list:#{'0' * 8}:#{'0' * 8}:0:0", "subs:#{'0' * 8}:0:0", "find:0:0", "something else", "", nil].each do |data|
        assert_nil @browser.open(data, viewer: ME, text: nil), data
      end
    end

    def test_button_data_fits_with_long_names_and_ids
      name = "മലയാളം പാചകം " * 7
      id = 9_999_999_999_999_999
      @store.items = Array.new(11) { item("Link", name, [name] * 3, id) }
      browser = Browser.new(store: @store, taxonomy: Taxonomy.from_items(@store.items), users: @users, revisits: FakeRevisits.new)
      view = browser.links([name] * 4, user_id: id, viewer: id, page: 99, seen: "u")
      view.rows.flatten.each { |button| assert_operator button[:callback_data].bytesize, :<=, 64 }
    end
  end
end
