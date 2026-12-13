require_relative "../test_helper"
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
      assert_equal [["All in Recipes (2)"], ["Curries (1)", "Desserts (1)"], ["⬅ Categories"]], labels(view)

      links = tap(view, "Desserts (1)")
      assert_equal "Recipes > Desserts (everyone)\n\n1️⃣ Payasam — PersonA\nRecipes > Desserts\nhttps://example.com", links.text
      assert_equal [["✓ 👥 All", "PersonA", "PersonB"], ["🗑 1️⃣"], ["⬅ Recipes", "⬅ Categories"]], labels(links)

      assert_includes tap(view, "All in Recipes (2)").text, "2️⃣ Sambar — PersonB"
      assert_equal view, tap(links, "⬅ Recipes")
      assert_includes tap(links, "⬅ Categories").text, "Categories (everyone)"
    end

    def test_level_by_level
      @store.items = [item("A", "Technology", %w[AI Agents Skills], ME), item("B", "Technology", %w[AI Agents], FRIEND),
                      item("C", "Technology", "AI", ME)]
      @browser = new_browser
      ai = tap(tap(@browser.categories(user_id: nil, viewer: ME), "Technology (3)"), "AI (3)")
      assert_equal "Technology > AI (everyone)\nTap one to open it.", ai.text
      assert_equal [["All in AI (3)"], ["Agents (2)", "Only in AI (1)"], ["⬅ Technology", "⬅ Categories"]], labels(ai)

      only = tap(ai, "Only in AI (1)")
      assert only.text.start_with?("Only in Technology > AI (everyone)\n\n1️⃣ C — PersonA\nTechnology > AI\n")
      assert_equal ai, tap(only, "⬅ AI")
      assert_equal ai, tap(tap(ai, "All in AI (3)"), "⬅ AI")

      agents = tap(ai, "Agents (2)")
      skills = tap(agents, "Skills (1)")
      assert skills.text.start_with?("Technology > AI > Agents > Skills (everyone)\n\n1️⃣ A")
      assert_equal agents, tap(skills, "⬅ Agents")
      assert_equal ai, tap(agents, "⬅ AI")

      mine = tap(tap(ai, "All in AI (3)"), "PersonB")
      assert_equal [["All in AI (1)"], ["Agents (1)"], ["⬅ Technology", "⬅ Categories"]], labels(tap(mine, "⬅ AI"))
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
      view = new_browser.links([name] * 4, user_id: id, viewer: id, page: 99)
      view.rows.flatten.each { |button| assert_operator button[:callback_data].bytesize, :<=, 64 }
    end
  end
end
