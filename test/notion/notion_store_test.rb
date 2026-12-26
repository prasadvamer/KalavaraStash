require_relative "../test_helper"
require_relative "../../lib/kalavara_stash/notion/notion_store"
require_relative "../../lib/kalavara_stash/status/last_error"

module KalavaraStash
  class NotionStoreTest < Minitest::Test
    OWNER = 111
    FRIEND = 222
    OWNER_FILTER = { or: [{ property: "Saved by ID", rich_text: { equals: "111" } },
                          { property: "Saved by ID", rich_text: { is_empty: true } }] }.freeze
    FRIEND_FILTER = { property: "Saved by ID", rich_text: { equals: "222" } }.freeze

    # Remembers the requests and gives prepared answers instead of calling Notion.
    class OfflineStore < NotionStore
      attr_reader :requests
      attr_accessor :answers

      private

      def request(method, path, body = nil)
        (@requests ||= []) << { method: method, path: path, body: body }
        answer = answers&.shift || { "results" => [], "has_more" => false }
        answer.is_a?(Exception) ? raise(answer) : answer
      end
    end

    def setup
      @store = OfflineStore.new(token: "t", database_id: "d", owner_id: OWNER)
    end

    def last_body = @store.requests.last[:body]

    def page(title, saved_by: nil, id: nil, levels: {})
      { "id" => "page-1", "in_trash" => false, "parent" => { "data_source_id" => "ds" }, "properties" => {
        "Name" => { "title" => [{ "plain_text" => title }] }, "URL" => { "url" => "https://example.com" },
        "Domain" => { "select" => { "name" => "Food" } }, "Sub-Domain" => { "select" => nil }, **levels,
        "Saved by" => { "select" => saved_by && { "name" => saved_by } },
        "Saved by ID" => { "rich_text" => id ? [{ "plain_text" => id }] : [] }
      } }
    end

    def test_live_status_counts_only_some_pages
      rows = { "results" => [{}] * 100, "has_more" => true, "next_cursor" => "c" }
      name = { "title" => [{ "plain_text" => "Links" }] }
      @store.answers = [name, rows, { "results" => [{}] * 32, "has_more" => false }]
      assert_equal({ name: "Links", count: 132, more: false }, @store.live_status)
      assert_equal "c", last_body[:start_cursor]

      @store.answers = [name, rows, rows]
      assert_equal({ name: "Links", count: 200, more: true }, @store.live_status(max_pages: 2))
      assert_empty @store.answers
    end

    def test_remembers_the_last_error
      last_error = LastError.new
      store = NotionStore.new(token: "t", database_id: "d", last_error: last_error)
      problem = NotionDatabase::NotFound.new("gone")
      store.define_singleton_method(:send_request) { |*| raise problem }
      assert_nil store.find("x")
      assert_nil last_error.entry # a deleted page is not a problem
      problem = NotionDatabase::Error.new("Notion error 500: busy")
      assert_raises(NotionDatabase::Error) { store.trash("x") }
      assert_equal ["Notion", "error 500: busy"], last_error.entry.to_a.last(2)
    end

    def test_everyone_has_no_user_filter
      @store.latest
      refute last_body.key?(:filter)
    end

    def test_filter_for_a_friend
      @store.latest(user_id: FRIEND)
      assert_equal({ and: [FRIEND_FILTER] }, last_body[:filter])
    end

    def test_old_links_belong_to_the_owner
      @store.in_branch(%w[Food Soups], user_id: OWNER)
      assert_equal({ and: [{ property: "Domain", select: { equals: "Food" } },
                           { property: "Sub-Domain", select: { equals: "Soups" } }, OWNER_FILTER] }, last_body[:filter])

      @store.answers = [{ "results" => [page("Old"), page("New", saved_by: "PersonB", id: "222")] }]
      assert_equal [OWNER, FRIEND], @store.latest.map(&:saved_by_id)
    end

    # The answer of Notion with the names of all domains, topics and tags.
    def names(**columns)
      { "properties" => columns.to_h { |column, names| [column.to_s, { NotionStore::COLUMNS[column.to_s] => { "options" => names.map { |name| { "name" => name } } } }] } }
    end

    def test_search_finds_the_names_of_domains_topics_and_tags
      @store.answers = [names("Domain": %w[Movies Food], "Sub-Domain": ["Old movies"], "Area": %w[MOVIES], "Division": ["Movies A"],
                              "Topics": ["Heist", "Heist movies"], "Tags": %w[movies movie])]
      @store.search("movies")
      assert_equal [{ property: "Domain", "select" => { equals: "Movies" } },
                    { property: "Sub-Domain", "select" => { equals: "Old movies" } },
                    { property: "Area", "select" => { equals: "MOVIES" } },
                    { property: "Division", "select" => { equals: "Movies A" } },
                    { property: "Topics", "multi_select" => { contains: "Heist movies" } },
                    { property: "Tags", "multi_select" => { contains: "movies" } }], last_body[:filter][:and].first[:or].drop(4)
    end

    def test_a_search_with_very_many_tags_stays_short
      @store.answers = [names("Domain": ["Tags"], "Tags": Array.new(200) { |number| "tag #{number}" })]
      @store.search("tag")
      found = last_body[:filter][:and].first[:or].drop(4)
      assert_equal [NotionStore::MAX_SEARCHED_OPTIONS, "Domain"], [found.size, found.first[:property]]
    end

    def test_search_in_the_links_of_one_person
      @store.answers = [names]
      @store.search("pasta", user_id: FRIEND)
      anywhere, person = last_body[:filter][:and]
      assert_equal 4, anywhere[:or].size
      assert_equal FRIEND_FILTER, person
    end

    def test_next_pages
      @store.answers = [names, { "results" => [page("Link 1")] * 100, "has_more" => true, "next_cursor" => "c1" },
                        { "results" => [page("Link 2")] * 21, "has_more" => true, "next_cursor" => "c2" }]
      assert_equal ["Link 2"] * 11, @store.search("x", offset: 110, limit: 11).map(&:title)
      assert_equal [100, 21], @store.requests.drop(1).map { |request| request[:body][:page_size] }
      assert_equal "c1", last_body[:start_cursor]
    end

    def test_links_directly_in_a_branch
      @store.in_branch(%w[Food Soups], only: true)
      assert_equal({ property: "Area", select: { is_empty: true } }, last_body[:filter][:and].last)
      @store.in_branch(%w[A B C D E], only: true)
      assert_equal %w[A B C D E], last_body[:filter][:and].map { |condition| condition[:select][:equals] }
    end

    def test_path_of_old_and_new_rows
      deep = { "Sub-Domain" => { "select" => { "name" => "Soups" } }, "Area" => { "select" => { "name" => "Hot" } },
               "Path" => { "rich_text" => [{ "plain_text" => "Food > Soups > Hot" }] } }
      gap = { "Area" => { "select" => { "name" => "Hot" } } } # edited by hand
      @store.answers = [{ "results" => [page("Old"), page("New", levels: deep), page("Gap", levels: gap)] }]
      assert_equal [[["Food"], false], [%w[Food Soups Hot], true], [["Food"], false]], @store.all.map { |item| [item.path, item.has_path] }
    end

    def test_all_reads_every_page
      @store.answers = [{ "results" => [page("A")], "has_more" => true, "next_cursor" => "next" },
                        { "results" => [page("B")], "has_more" => false }]
      assert_equal %w[A B], @store.all(user_id: OWNER).map(&:title)
      assert_equal "next", last_body[:start_cursor]
      assert_equal OWNER_FILTER, last_body[:filter]
    end

    def test_save_records_the_user
      @store.answers = [{ "id" => "new-page" }]
      page_id = @store.save(title: "T", url: "https://example.com", path: ["Food", "Soups"], platform: "Web",
                            summary: "", tags: [], thumbnail: nil, note: "", saved_by: "PersonB", saved_by_id: FRIEND)
      assert_equal "new-page", page_id
      properties = last_body[:properties]
      assert_equal({ select: { name: "PersonB" } }, properties["Saved by"])
      assert_equal({ rich_text: [{ text: { content: "222" } }] }, properties["Saved by ID"])
    end

    def test_save_a_text_without_a_link
      @store.answers = [{ "id" => "new-page" }]
      text = "a" * 2500
      @store.save(title: "T", url: nil, path: ["Food"], platform: "Text", thumbnail: nil, note: text, saved_by: "PersonB", saved_by_id: FRIEND)
      properties = last_body[:properties]
      assert_equal({ url: nil }, properties["URL"])
      parts = properties["Note"][:rich_text].map { |part| part[:text][:content] }
      assert_equal [text, 3], [parts.join, parts.size]
    end

    def test_address_of_links_and_texts
      assert_equal "https://example.com", NotionStore::Item.new(url: "https://example.com").address
      [nil, ""].each { |url| assert_equal "📝 Text", NotionStore::Item.new(url: url).address }
    end

    def answer(**changes)
      { title: "The Film", path: ["Movies", "Thrillers"], summary: "S", tags: ["a"], subject: "The Film",
        topics: ["Crime, Drama", "Heist"], year: 2025, place: [], action: "Watch", key_facts: ["Genre: Crime", "Length: 2 h"], **changes }
    end

    def test_update_writes_the_details_and_nothing_else
      @store.update("p1", **answer)
      assert_equal [:patch, "/pages/p1"], @store.requests.last.values_at(:method, :path)
      properties = last_body[:properties]
      assert_equal({ multi_select: [{ name: "Crime Drama" }, { name: "Heist" }] }, properties["Topics"])
      assert_equal({ number: 2025 }, properties["Year"])
      assert_equal({ select: { name: "Watch" } }, properties["Action"])
      assert_equal({ rich_text: [{ text: { content: "Genre: Crime\nLength: 2 h" } }] }, properties["Key facts"])
      assert_equal({ select: { name: "Thrillers" } }, properties["Sub-Domain"])
      assert_equal [{ select: nil }] * 3, properties.values_at("Area", "Division", "Focus")
      assert_equal({ rich_text: [{ text: { content: "Movies > Thrillers" } }] }, properties["Path"])
      assert_empty properties.keys & ["URL", "Note", "Saved by", "Saved by ID", "Platform", "Thumbnail"]
      assert_empty properties.keys - NotionStore::COLUMNS.keys

      @store.update("p1", **answer(year: nil, action: nil, subject: nil)) # empties the columns
      assert_equal [{ number: nil }, { select: nil }, { rich_text: [] }], last_body[:properties].values_at("Year", "Action", "Subject")
    end

    def test_how_a_link_was_sorted
      @store.update("p1", check: nil, ai_path: "Movies > Old", why: "r" * 2500, prompt: "one, two", ai_model: "m")
      properties = last_body[:properties]
      assert_equal [{ select: nil }, { select: { name: "one two" } }, { select: { name: "m" } }], properties.values_at("Check", "Prompt", "AI model")
      assert_equal 3, properties["Why"][:rich_text].size

      checked = { "Check" => { "select" => { "name" => "Wrong" } }, "AI path" => { "rich_text" => [{ "plain_text" => "Food > Soups" }] },
                  "Prompt" => { "select" => { "name" => "v1" } } }
      same = checked.merge("AI path" => { "rich_text" => [{ "plain_text" => "Food" }] })
      @store.answers = [{ "results" => [page("A", levels: checked), page("B", levels: same), page("Old")] }]
      items = @store.checked
      assert_equal({ property: "Check", select: { is_not_empty: true } }, last_body[:filter])
      assert_equal ["Wrong", "Food > Soups", "v1"], [items.first.check, items.first.ai_path, items.first.prompt]
      assert_equal [[true, true], [false, false], [false, false]], items.map { |item| [item.moved?, item.settled?] }
    end

    def test_update_can_change_only_some_columns
      @store.update("p1", year: 2025)
      assert_equal({ "Year" => { number: 2025 } }, last_body[:properties])
    end

    def test_move_branch_moves_every_page_with_its_deeper_levels
      soups = { "Sub-Domain" => { "select" => { "name" => "Soups" } } }
      @store.answers = [{ "results" => [page("A")], "has_more" => true, "next_cursor" => "c" }, { "results" => [page("B", levels: soups)] }]
      @store.move_branch(["Food"], %w[Home Cooking])
      assert_equal({ and: [{ property: "Domain", select: { equals: "Food" } }] }, @store.requests.first[:body][:filter])
      paths = @store.requests.last(2).map { |request| request[:body][:properties]["Path"][:rich_text][0][:text][:content] }
      assert_equal ["Home > Cooking", "Home > Cooking > Soups"], paths
    end

    def connect
      columns = NotionStore::COLUMNS.transform_values { |type| { "type" => type } }
      @store.answers = [{ "data_sources" => [{ "id" => "ds" }] }, { "properties" => columns }]
      @store.connect
    end

    def test_find_knows_the_owner
      connect
      @store.answers = [page("Old"), page("New", saved_by: "PersonB", id: "222")]
      assert_equal [OWNER, FRIEND], [@store.find("a"), @store.find("b")].map(&:saved_by_id)
      assert_equal "/pages/b", @store.requests.last[:path]
    end

    def test_find_ignores_pages_that_are_gone_or_somewhere_else
      connect
      @store.answers = [page("A").merge("in_trash" => true), page("B").merge("parent" => { "data_source_id" => "other" }),
                        NotionStore::NotFound.new("gone")]
      3.times { assert_nil @store.find("x") }
    end

    def test_trash
      @store.trash("abc")
      assert_equal({ method: :patch, path: "/pages/abc", body: { in_trash: true } }, @store.requests.last)
    end

    def test_connect_adds_the_new_columns_to_an_old_database
      old = NotionStore::COLUMNS.except("Saved by", "Saved by ID").transform_values { |type| { "type" => type } }
      @store.answers = [{ "data_sources" => [{ "id" => "ds" }] }, { "properties" => old }]
      @store.connect
      assert_equal :patch, @store.requests.last[:method]
      assert_equal({ "Saved by" => { "select" => {} }, "Saved by ID" => { "rich_text" => {} } }, last_body[:properties])
    end

    # Otherwise the bot would add empty columns next to them.
    def test_connect_stops_at_the_old_names_of_the_levels
      old = NotionStore::COLUMNS.except(*NotionStore::LEVELS).merge(NotionStore::OLD_LEVELS.transform_values { "select" })
      @store.answers = [{ "data_sources" => [{ "id" => "ds" }] }, { "properties" => old.transform_values { |type| { "type" => type } } }]
      error = assert_raises(NotionStore::Error) { @store.connect }
      assert_includes error.message, "scripts/rename_notion_levels.rb"
      refute(@store.requests.any? { |request| request[:method] == :patch })
    end
  end
end
