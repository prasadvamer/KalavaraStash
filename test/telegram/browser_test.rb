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
      assert_equal "Domains (everyone)\nTap one to open it.", view.text
      assert_equal [["Recipes (2)", "Travel (1)"]], labels(view)

      view = tap(view, "Recipes (2)")
      assert_equal [["All (2)"], ["Curries (1)", "Desserts (1)"], ["⬅ Domains"]], labels(view)

      links = tap(view, "Desserts (1)")
      assert_equal "Recipes > Desserts (everyone)\n\n1️⃣ Payasam — PersonA\nRecipes > Desserts\nhttps://example.com", links.text
      assert_equal [["1️⃣"], ["⬅ Recipes", "⬅ Domains"]], labels(links)

      assert_includes tap(view, "All (2)").text, "2️⃣ Sambar — PersonB"
      assert_equal view, tap(links, "⬅ Recipes")
      assert_includes tap(links, "⬅ Domains").text, "Domains (everyone)"
    end

    def test_level_by_level
      @store.items = [item("A", "Technology", %w[AI Agents Skills], ME), item("B", "Technology", %w[AI Agents], FRIEND),
                      item("C", "Technology", "AI", ME)]
      @browser = new_browser
      ai = tap(tap(@browser.categories(user_id: nil, viewer: ME), "Technology (3)"), "AI (3)")
      assert_equal "Technology > AI (everyone)\n\n1️⃣ C — PersonA\nTechnology > AI\nhttps://example.com\n\n" \
                   "Tap a section to open it, or a number to choose a link.", ai.text
      assert_equal [["All (3)"], ["Agents (2)"], ["1️⃣"], ["⬅ Technology", "⬅ Domains"]], labels(ai)
      assert_equal ai, @browser.open(LinkButtons.parse(ai.rows[2].first[:callback_data]).last, viewer: ME, text: ai.text)

      # The button "Only here" under older messages
      only = @browser.open(ai.rows.first.first[:callback_data].sub("list", "only"), viewer: ME, text: nil)
      assert only.text.start_with?("Only in Technology > AI (everyone)\n\n1️⃣ C — PersonA\nTechnology > AI\n")
      assert_equal ai, tap(only, "⬅ AI")
      assert_equal ai, tap(tap(ai, "All (3)"), "⬅ AI")

      agents = tap(ai, "Agents (2)")
      skills = tap(agents, "Skills (1)")
      assert skills.text.start_with?("Technology > AI > Agents > Skills (everyone)\n\n1️⃣ A")
      assert_equal agents, tap(skills, "⬅ Agents")
      assert_equal ai, tap(agents, "⬅ AI")

      mine = open_for(FRIEND, tap(ai, "All (3)"), "1️⃣") # only the links of PersonB
      assert_equal [["Agents (1)"], ["⬅ Technology", "⬅ Domains"]], labels(tap(mine, "⬅ AI"))
    end

    # The same list, but only with the links of one person.
    def open_for(person, view, number)
      data = view.rows.flatten.find { |button| button[:text] == number }[:callback_data]
      @browser.open(LinkButtons.parse(data).last.sub(":0:", ":#{person}:"), viewer: ME, text: view.text)
    end

    def test_buttons_work_after_a_restart
      view = @browser.categories(user_id: nil, viewer: ME)
      assert_includes tap(view, "Travel (1)", browser: new_browser).text, "Travel (everyone)"
    end

    def test_the_chosen_person_stays
      friend = @browser.links(["Recipes"], user_id: FRIEND, viewer: ME)
      assert_equal "Recipes (only PersonB)", friend.text.lines.first.chomp
      refute_includes friend.text, "Payasam"
      assert_equal [["Recipes (1)", "Travel (1)"]], labels(tap(friend, "⬅ Domains")) # counts of PersonB
    end

    def test_lists_have_only_numbers_and_no_people
      views = [@browser.recent(user_id: nil, viewer: ME), @browser.search("a", user_id: nil, viewer: ME)]
      views.each { |view| assert_equal [["1️⃣", "2️⃣", "3️⃣"]], labels(view) } # also for the links of others
      assert_equal [["1️⃣", "2️⃣"], ["⬅ Recipes", "⬅ Domains"]], labels(@browser.links(["Recipes"], user_id: nil, viewer: ME))
    end

    def test_old_person_buttons_still_work
      view = @browser.search("a", user_id: nil, viewer: ME)
      assert_equal "Results for \"a\" (only PersonB)", @browser.open("find:#{FRIEND}:0", viewer: ME, text: view.text).text.lines.first.chomp
      assert_equal "Latest links (only mine)", @browser.open("new:#{ME}:0", viewer: ME, text: nil).text.lines.first.chomp
    end

    def test_tailored_mode
      @users = Users.new(allowed_ids: [ME, FRIEND], names: { ME => "Person A", FRIEND => "Person B" }, tailored: true)
      @users.learn([NotionStore::Item.new(saved_by: "Old user", saved_by_id: 333)])
      @browser = new_browser
      assert_equal "Domains (Person A & Person B)\nTap one to open it.", @browser.categories(user_id: nil, viewer: ME).text

      view = @browser.search("a", user_id: nil, viewer: ME)
      assert_equal "Results for \"a\" (Person A & Person B)", view.text.lines.first.chomp
      only_b = @browser.search("a", user_id: FRIEND, viewer: ME)
      assert_equal "Results for \"a\" (only Person B)", only_b.text.lines.first.chomp
      only_a = @browser.search("a", user_id: ME, viewer: ME)
      assert_equal "Results for \"a\" (only mine)", only_a.text.lines.first.chomp
      [view, only_a, only_b].each do |list| # the older buttons with the names and "👥 Both"
        assert_equal view, @browser.open("find:0:0", viewer: ME, text: list.text)
        assert_equal only_b, @browser.open("find:#{FRIEND}:0", viewer: ME, text: list.text)
      end
    end

    def test_tailored_mode_for_three
      @users = Users.new(allowed_ids: [ME, FRIEND, 333], tailored: true,
                         names: { ME => "Person A", FRIEND => "Person B", 333 => "Person C" })
      view = new_browser.recent(user_id: nil, viewer: ME)
      assert_equal "Latest links (Person A, Person B & Person C)", view.text.lines.first.chomp
      assert_equal [["1️⃣", "2️⃣", "3️⃣"]], labels(view)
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
      assert_equal ["1️⃣6️⃣", "1️⃣7️⃣", "1️⃣8️⃣", "1️⃣9️⃣", "2️⃣0️⃣"], labels(second)[1]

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
      view = @browser.open("find:#{ME}:0", viewer: ME, text: view.text)
      assert_equal "Results for \"#{word}\" (only mine): nothing found.", view.text
      assert_includes @browser.open("find:#{FRIEND}:0", viewer: ME, text: view.text).text, "#{word} 1"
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

    # --- To do and done ---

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
      assert_equal [["Movies (4)", "Recipes (1)"]], labels(@browser.categories(user_id: nil, viewer: ME))

      unwatched = @browser.categories(user_id: nil, viewer: ME, seen: "u")
      assert_equal "👀 To do: Domains (everyone)\nTap one to open it.", unwatched.text
      assert_equal [["All (4)"], ["Movies (3)", "Recipes (1)"]], labels(unwatched)
      assert_equal ["Heat", "Alien", "Best of 2026", "Appam"], titles(tap(unwatched, "All (4)"))

      movies = tap(unwatched, "Movies (3)")
      assert_equal [["All (3)"], ["Crime (1)", "Sci-Fi (1)"], ["1️⃣"], ["⬅ Domains"]], labels(movies)
      assert_equal ["Best of 2026"], titles(movies)
      assert_equal unwatched, tap(movies, "⬅ Domains")
      assert_equal ["Heat", "Alien", "Best of 2026"], titles(tap(movies, "All (3)"))
      scifi = tap(movies, "Sci-Fi (1)")
      assert_equal ["Alien"], titles(scifi)
      assert_equal movies, tap(scifi, "⬅ Movies")
      assert_equal ["Dune"], titles(@browser.links(%w[Movies Sci-Fi], user_id: nil, viewer: ME, seen: "w"))
    end

    def test_unwatched_and_the_person_who_saved_it
      with_revisits
      mine = @browser.recent(user_id: ME, viewer: ME, seen: "u")
      assert_equal "👀 To do: Latest links (only mine)", mine.text.lines.first.chomp
      assert_equal ["Heat", "Best of 2026", "Appam"], titles(mine)
      # Everyone has their own list: my friend finished only the recipe.
      assert_equal ["Appam"], titles(@browser.recent(user_id: nil, viewer: FRIEND, seen: "w"))
    end

    def test_a_new_revisit_makes_a_link_unwatched_again
      with_revisits
      @revisits.update_status("r1", "Pending")
      empty = @browser.categories(user_id: nil, viewer: ME, seen: "w")
      assert_equal "✅ Done: Domains (everyone): nothing done here yet.\nThese are only links that you marked as done. " \
                   "To see every link, choose 👁 All at the bottom.", empty.text
      assert_empty labels(empty)
    end

    def test_nothing_to_do
      with_revisits
      @store.items = @store.items.first(1)
      [@browser.recent(user_id: nil, viewer: ME, seen: "u"), @browser.search("Dune", user_id: nil, viewer: ME, seen: "u")].each do |view|
        assert_includes view.text, "(everyone): nothing to do here.\nThese are only links that you did not mark as done."
      end
      assert_equal "Results for \"x\" (everyone): nothing found.", @browser.search("x", user_id: nil, viewer: ME).text
    end

    def test_search_in_one_group
      with_revisits
      assert_equal %w[Dune], titles(@browser.search("e", user_id: nil, viewer: ME, seen: "w"))
      found = @browser.search("e", user_id: nil, viewer: ME, seen: "u")
      assert_equal "👀 To do: Results for \"e\" (everyone)", found.text.lines.first.chomp
      assert_equal ["Heat", "Alien", "Best of 2026"], titles(found)
      assert_equal ["Alien"], titles(@browser.search("e", user_id: FRIEND, viewer: ME, seen: "u")) # with the chosen person
    end

    def test_pages_of_a_search_in_one_group
      with_revisits
      @store.items = (1..12).map { |number| item("Link #{number}", "Movies", nil, ME).tap { |link| link.id = format("%032x", number) } }
      first = @browser.search("Link", user_id: ME, viewer: ME, seen: "u")
      second = tap(first, "Next ▶")
      assert_equal (2..11).map { |number| "Link #{number}" }, titles(first)
      assert_equal "👀 To do: Results for \"Link\" (only mine), page 2", second.text.lines.first.chomp
      assert_equal ["Link 12"], titles(second)
      assert_equal first, tap(second, "◀ Back")
      [first, second].each { |view| view.rows.flatten.each { |button| assert_operator button[:callback_data].bytesize, :<=, 64 } }
    end

    def test_from_all_links_back_to_the_categories
      with_revisits
      @store.items = (1..12).map { |number| item("Link #{number}", number < 3 ? "Travel" : "Movies", nil, ME).tap { |link| link.id = format("%032x", number) } }
      @revisits.add("r12", chat_id: ME, due: nil, link_id: format("%032x", 12), status: "Done")
      @browser = Browser.new(store: @store, taxonomy: Taxonomy.from_items(@store.items), users: @users, revisits: @revisits)
      { "u" => 10, "w" => 2 }.each do |seen, count|
        categories = @browser.categories(user_id: nil, viewer: ME, seen: seen)
        all = tap(categories, "All (#{count})")
        assert_equal ["⬅ Domains"], labels(all).last
        assert_equal categories, tap(all, "⬅ Domains")
        # The page that comes back after a tap on a number
        number = all.rows.first.first[:callback_data]
        assert_equal all, @browser.open(LinkButtons.parse(number).last, viewer: ME, text: all.text)
        second = @browser.open("every.#{seen}:0:1", viewer: ME, text: nil)
        assert_equal ["⬅ Domains"], labels(second).last
      end
      refute_includes labels(@browser.recent(user_id: nil, viewer: ME, seen: "u")).flatten, "⬅ Domains"
    end

    # "All" is only there when it shows more than the one button below it.
    def test_all_needs_more_than_one_button
      with_revisits
      @store.items = [item("Dune", "Movies", %w[Sci-Fi Space], ME), item("Heat", "Movies", %w[Sci-Fi Mars], FRIEND),
                      item("Alien", "Movies", %w[Sci-Fi Space], ME)].each.with_index(1) { |link, number| link.id = format("%032x", number) }
      page = lambda do |*path, person: nil, seen: nil| # without the row to go back
        browser = Browser.new(store: @store, taxonomy: Taxonomy.from_items(@store.items), users: @users, revisits: @revisits)
        view = path.empty? ? browser.categories(user_id: person, viewer: ME, seen: seen) : browser.branch(path, user_id: person, viewer: ME, seen: seen)
        labels(view).flatten.grep_v(/⬅/)
      end
      assert_equal ["Sci-Fi (3)"], page.("Movies")
      assert_equal ["All (3)", "Space (2)", "Mars (1)"].sort, page.("Movies", "Sci-Fi").sort # level 3
      assert_equal ["Space (2)"], page.("Movies", "Sci-Fi", person: ME)
      assert_equal ["Space (1)"], page.("Movies", "Sci-Fi", seen: "w") # only 1 is done
      assert_equal ["Movies (2)"], page.(seen: "u")

      @store.items << item("Best of 2026", "Movies", nil, ME).tap { |link| link.id = format("%032x", 4) }
      assert_equal ["All (4)", "Sci-Fi (3)", "1️⃣"], page.("Movies")
      assert_equal ["Sci-Fi (1)"], page.("Movies", person: FRIEND)
      @store.items << item("Appam", "Recipes", nil, ME).tap { |link| link.id = format("%032x", 5) }
      assert_equal ["All (4)", "Movies (3)", "Recipes (1)"], page.(seen: "u")
    end

    # 12 links directly in Movies and one in each of 11 deeper branches
    def with_direct_links
      with_revisits
      paths = [["Movies"]] * 12 + (1..11).map { |number| ["Movies", format("Part %02d", number)] }
      @store.items = paths.map.with_index(1) do |path, number|
        item("Link #{number}", path[0], path[1], ME).tap { |link| link.id = format("%032x", number) }
      end
      @browser = Browser.new(store: @store, taxonomy: Taxonomy.from_items(@store.items), users: @users, revisits: @revisits)
    end

    def test_pages_of_direct_links_keep_the_buttons_of_the_next_level
      with_direct_links
      first = @browser.branch(["Movies"], user_id: nil, viewer: ME)
      second = tap(first, "Next ▶")
      assert_equal (1..10).map { |number| "Link #{number}" }, titles(first)
      assert_equal ["Link 11", "Link 12"], titles(second)
      assert_equal "Movies (everyone), page 2", second.text.lines.first.chomp
      [first, second].each do |view|
        assert_equal ["All (23)"], labels(view).first
        assert_equal 11, labels(view).flatten.grep(/Part/).size
        assert_equal ["⬅ Domains"], labels(view).last
      end
      assert_equal first, tap(second, "◀ Back")
    end

    def test_a_direct_link_that_was_just_deleted_or_done
      with_direct_links
      ["", ".u"].each do |group|
        page = @browser.branch(["Movies"], user_id: nil, viewer: ME, seen: group[1]).rows.first.first[:callback_data].sub("list", "subs")
        view = @browser.open(page, viewer: ME, text: nil, without: format("%032x", 4))
        refute_includes titles(view), "Link 4"
        assert_equal 10, titles(view).size
      end
      second = tap(@browser.branch(["Movies"], user_id: nil, viewer: ME, seen: "u"), "Next ▶")
      page = LinkButtons.parse(second.rows.flatten.find { |button| button[:text] == "1️⃣1️⃣" }[:callback_data]).last
      view = @browser.open(page, viewer: ME, text: nil, done: format("%032x", 12)) # it was alone on page 2, link 1 is done
      assert_equal (2..11).map { |number| "Link #{number}" }, titles(view)
      assert_equal ["All (21)"], labels(view).first
    end

    def test_direct_links_without_a_deeper_branch_for_this_person
      @store.items = [item("A", "Movies", nil, ME), item("B", "Movies", "Crime", FRIEND)]
      view = new_browser.branch(["Movies"], user_id: ME, viewer: ME)
      assert_equal [["1️⃣"], ["⬅ Domains"]], labels(view)
      refute_includes view.text, "Tap a section"
    end

    # Opens everything that can be reached from the categories, down to the 5th level.
    def test_every_page_behind_the_categories_has_a_way_back
      with_revisits
      deep = %w[Tech AI Agents Tools Skills]
      paths = [["Movies"], *(1..5).map { |size| deep.first(size) }]
      @store.items = paths.flat_map { |path| [path] * 12 }.map.with_index(1) do |path, number|
        NotionStore::Item.new(id: format("%032x", number), title: "Link #{number}", url: "https://example.com", path: path, saved_by_id: ME)
      end
      @store.items.each_slice(3) { |link, *| @revisits.add("d#{link.id}", chat_id: ME, due: nil, link_id: link.id, status: "Done") }
      browser = Browser.new(store: @store, taxonomy: Taxonomy.from_items(@store.items), users: @users, revisits: @revisits)
      [nil, "u", "w"].product([nil, ME, FRIEND]).each do |seen, person| # the friend has no links: empty pages
        start = browser.categories(user_id: person, viewer: ME, seen: seen)
        waiting = [["cats", start]] + paths.map { |path| ["", browser.branch(path, user_id: person, viewer: ME, seen: seen)] }
        opened = {}
        until waiting.empty?
          data, view = waiting.shift
          assert_equal start, tap(view, "⬅ Domains", browser: browser), "#{data} #{seen}" unless data.start_with?("cats")
          view.rows.flatten.each do |button|
            assert_operator button[:callback_data].bytesize, :<=, 64
            next if button[:callback_data].start_with?("i:") || opened[button[:callback_data]]

            opened[button[:callback_data]] = true
            waiting << [button[:callback_data], browser.open(button[:callback_data], viewer: ME, text: view.text)]
          end
        end
        assert_operator opened.size, :>, 15 if person != FRIEND
      end
      assert_equal ["⬅ Tools", "⬅ Domains"], labels(browser.links(deep, user_id: nil, viewer: ME)).last
    end

    # The buttons "👀 Unwatched" and "✅ Watched" under older messages
    def test_old_group_buttons_still_work
      with_revisits
      { "new.u:0:0" => "👀 To do: Latest links", "cats.w:0:0" => "✅ Done: Domains", "new:0:0" => "Latest links" }.each do |data, heading|
        assert @browser.open(data, viewer: ME, text: nil).text.start_with?(heading), data
      end
    end

    def test_lists_of_all_links_need_no_extra_request
      with_revisits
      def @revisits.done_links(_chat_id) = raise("not needed")
      assert_equal 4, titles(@browser.links(["Movies"], user_id: nil, viewer: ME)).size
      refute_empty labels(@browser.categories(user_id: nil, viewer: ME))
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

    def test_watched_and_unwatched_lists_have_only_numbers_too
      with_revisits
      numbers = ->(seen) { labels(@browser.recent(user_id: nil, viewer: ME, seen: seen)) }
      assert_equal [["1️⃣", "2️⃣", "3️⃣", "4️⃣"]], numbers.("u")
      assert_equal [["1️⃣"]], numbers.("w")
      assert_equal [["1️⃣", "2️⃣", "3️⃣", "4️⃣", "5️⃣"]], numbers.(nil)
    end

    # Notion may still find the link that was just deleted.
    def test_a_link_that_was_just_deleted_is_left_out
      with_revisits
      @store.items = (1..11).map { |number| item("Link #{number}", "Movies", nil, ME).tap { |link| link.id = format("%032x", number) } }
      gone = ->(data, number, text = nil) { @browser.open(data, viewer: ME, text: text, without: format("%032x", number)) }
      first = gone.("new:0:0", 3)
      assert_equal ["Link 1", "Link 2", *(4..11).map { |number| "Link #{number}" }], titles(first)
      refute_includes labels(first).flatten, "Next ▶"
      # It was alone on page 2, so page 1 comes.
      ["new:0:1", "new.u:0:1"].each { |data| assert_includes titles(gone.(data, 11)), "Link 10", data }
      search = @browser.search("Link", user_id: nil, viewer: ME)
      assert_equal "Results for \"Link\" (everyone)", gone.("find:0:1", 11, search.text).text.lines.first.chomp
    end

    def test_a_link_that_was_just_done_leaves_the_list
      with_revisits
      @store.items = (1..12).map { |number| item("Link #{number}", "Movies", nil, ME).tap { |link| link.id = format("%032x", number) } }
      # Links 2 to 12 are unwatched, so page 2 has only link 12. Notion does not know yet that it is done.
      view = @browser.open("new.u:0:1", viewer: ME, text: nil, done: format("%032x", 12))
      assert_equal (2..11).map { |number| "Link #{number}" }, titles(view)
      refute_includes labels(view).flatten, "Next ▶"
    end

    def test_number_button_data
      id = "fbffbfff-0123-abcd-0123-abcd0123abcd"
      page = "list:1a2b3c4d.u:#{9_999_999_999_999_999}:9999" # the longest one
      buttons = LinkButtons.numbers([[NotionStore::Item.new(id: id), 1]], page) + LinkButtons.confirm_delete(id, page) +
                [true, false].flat_map { |watched| LinkButtons.actions(id, page, own: true, watched: watched) }
      buttons.flatten.each { |button| assert_operator button[:callback_data].bytesize, :<=, 64 }
      data = buttons.first.first[:callback_data]
      assert_equal [:open, id.delete("-"), page], LinkButtons.parse(data)
      ["r:page:12:-", "find:0:0", "only:1a2b3c4d:0:0", "subs:1a2b3c4d.u:0:1"].each { |list| assert_equal list, LinkButtons.parse("d:#{'A' * 22}:#{list}")&.last }
      ["i:abc:#{page}", "i:#{'A' * 22}:else", "x:#{'A' * 22}:#{page}", page, nil].each { |other| assert_nil LinkButtons.parse(other) }

      # The ticks under older messages
      assert_equal [id.delete("-"), page], RevisitButtons.parse_unwatched("w#{data.delete_prefix('i')}")
      assert_nil RevisitButtons.parse_unwatched("w:abc:#{page}")
      assert_nil RevisitButtons.parse_unwatched(page)
    end

    def test_unwatched_needs_revisits
      view = @browser.open("cats.u:0:0", viewer: ME, text: nil) # an old button
      assert_equal "Domains (everyone)\nTap one to open it.", view.text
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
      @store.items = Array.new(11) { item("Link", name, [name] * 4, id) }
      browser = Browser.new(store: @store, taxonomy: Taxonomy.from_items(@store.items), users: @users, revisits: FakeRevisits.new)
      view = browser.links([name] * 5, user_id: id, viewer: id, page: 99, seen: "u")
      view.rows.flatten.each { |button| assert_operator button[:callback_data].bytesize, :<=, 64 }
    end
  end
end
