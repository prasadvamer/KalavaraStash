require_relative "../test_helper"
require_relative "../../lib/kalavara_stash/notion/notion_store"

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

    def page(title, saved_by: nil, id: nil)
      { "id" => "page-1", "in_trash" => false, "parent" => { "data_source_id" => "ds" }, "properties" => {
        "Name" => { "title" => [{ "plain_text" => title }] }, "URL" => { "url" => "https://example.com" },
        "Category" => { "select" => { "name" => "Food" } }, "Sub-category" => { "select" => nil },
        "Saved by" => { "select" => saved_by && { "name" => saved_by } },
        "Saved by ID" => { "rich_text" => id ? [{ "plain_text" => id }] : [] }
      } }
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
      @store.in_category("Food", "Soups", user_id: OWNER)
      assert_equal({ and: [{ property: "Category", select: { equals: "Food" } },
                           { property: "Sub-category", select: { equals: "Soups" } }, OWNER_FILTER] }, last_body[:filter])

      @store.answers = [{ "results" => [page("Old"), page("New", saved_by: "PersonB", id: "222")] }]
      assert_equal [OWNER, FRIEND], @store.latest.map(&:saved_by_id)
    end

    def test_search_in_the_links_of_one_person
      @store.search("pasta", user_id: FRIEND)
      anywhere, person = last_body[:filter][:and]
      assert_equal 4, anywhere[:or].size
      assert_equal FRIEND_FILTER, person
    end

    def test_next_pages
      @store.answers = [{ "results" => [page("Link 1")] * 100, "has_more" => true, "next_cursor" => "c1" },
                        { "results" => [page("Link 2")] * 21, "has_more" => true, "next_cursor" => "c2" }]
      assert_equal ["Link 2"] * 11, @store.search("x", offset: 110, limit: 11).map(&:title)
      assert_equal [100, 21], @store.requests.map { |request| request[:body][:page_size] }
      assert_equal "c1", last_body[:start_cursor]
    end

    def test_links_without_a_sub_category
      @store.in_category("Food", Taxonomy::NONE)
      assert_includes last_body[:filter][:and], { property: "Sub-category", select: { is_empty: true } }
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
      page_id = @store.save(title: "T", url: "https://example.com", category: "Food", subcategory: "Soups", platform: "Web",
                            summary: "", tags: [], thumbnail: nil, note: "", saved_by: "PersonB", saved_by_id: FRIEND)
      assert_equal "new-page", page_id
      properties = last_body[:properties]
      assert_equal({ select: { name: "PersonB" } }, properties["Saved by"])
      assert_equal({ rich_text: [{ text: { content: "222" } }] }, properties["Saved by ID"])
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
  end
end
