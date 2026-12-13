require_relative "../test_helper"
require_relative "../../lib/kalavara_stash/revisits/revisit_store"

module KalavaraStash
  class RevisitStoreTest < Minitest::Test
    DUE = Date.new(2026, 12, 15)
    MINE = { property: "User chat_id", number: { equals: 111 } }.freeze

    # Remembers the requests and gives prepared answers instead of calling Notion.
    class OfflineStore < RevisitStore
      attr_reader :requests
      attr_accessor :answers

      private

      def request(method, path, body = nil)
        (@requests ||= []) << { method: method, path: path, body: body }
        answers&.shift || { "results" => [], "has_more" => false }
      end
    end

    def setup
      @store = OfflineStore.new(token: "t", database_id: "d", links_id: "links")
    end

    def last = @store.requests.last

    def row
      { "id" => "r1", "in_trash" => false, "parent" => { "data_source_id" => "ds" }, "properties" => {
        "Name" => { "title" => [{ "plain_text" => "Appam" }] }, "Link" => { "relation" => [{ "id" => "link-1" }] },
        "User chat_id" => { "number" => 111 }, "Due date" => { "date" => { "start" => "2026-12-15" } },
        "Status" => { "select" => { "name" => "Pending" } }
      } }
    end

    def connect(columns)
      @store.answers = [{ "data_sources" => [{ "id" => "ds" }] }, { "properties" => columns }]
      @store.connect
    end

    def test_connect_adds_the_columns_to_an_empty_database
      connect("Name" => { "type" => "title" })
      assert_equal [:patch, "/data_sources/ds"], last.values_at(:method, :path)
      columns = last[:body][:properties]
      assert_equal ["Link", "User chat_id", "Due date", "Status"], columns.keys
      assert_equal({ "relation" => { data_source_id: "links", type: "single_property", single_property: {} } }, columns["Link"])
      assert_equal ["Pending", "Morning sent", "Done", "Missed"], columns["Status"]["select"][:options].map { |option| option[:name] }
      assert_equal({ "number" => {} }, columns["User chat_id"])
    end

    def test_connect_refuses_the_database_with_the_links
      @store.answers = [{ "data_sources" => [{ "id" => "links" }] }]
      assert_raises(RevisitStore::Error) { @store.connect }
      assert_equal 1, @store.requests.size # nothing was changed
    end

    def test_set_creates_a_row
      @store.set(link_id: "link-1", title: "Appam", chat_id: 111, due: DUE, status: "Pending")
      query, create = @store.requests
      assert_equal({ and: [{ property: "Link", relation: { contains: "link-1" } }, MINE] }, query[:body][:filter])
      assert_equal [:post, "/pages"], create.values_at(:method, :path)
      assert_equal({ "Name" => { title: [{ text: { content: "Appam" } }] }, "Link" => { relation: [{ id: "link-1" }] },
                     "User chat_id" => { number: 111 }, "Due date" => { date: { start: "2026-12-15" } },
                     "Status" => { select: { name: "Pending" } } }, create[:body][:properties])
    end

    def test_set_moves_the_row_that_exists
      @store.answers = [{ "results" => [row], "has_more" => false }]
      @store.set(link_id: "link-1", title: "Appam", chat_id: 111, due: DUE + 1, status: "Pending")
      assert_equal [:patch, "/pages/r1"], last.values_at(:method, :path)
      assert_equal({ "Due date" => { date: { start: "2026-12-16" } }, "Status" => { select: { name: "Pending" } } },
                   last[:body][:properties])
    end

    def test_due
      @store.answers = [{ "results" => [row], "has_more" => false }]
      revisit = @store.due(["Pending"], DUE).first
      assert_equal ["r1", "Appam", "link-1", 111, DUE, "Pending"], revisit.to_a
      assert_equal({ and: [{ property: "Due date", date: { on_or_before: "2026-12-15" } },
                           { or: [{ property: "Status", select: { equals: "Pending" } }] }] }, last[:body][:filter])
      assert_includes last[:path], "filter_properties=Link"
    end

    def test_open_for_one_person
      @store.open_for(111)
      mine, open = last[:body][:filter][:and]
      assert_equal MINE, mine
      assert_equal ["Pending", "Morning sent"], open[:or].map { |rule| rule[:select][:equals] }
      assert_equal [{ property: "Due date", direction: "ascending" }], last[:body][:sorts]
    end

    def test_mark_done_without_a_revisit
      @store.mark_done(link_id: "link-1", title: "Appam", chat_id: 111)
      assert_equal [:post, "/pages"], last.values_at(:method, :path)
      assert_equal({ "Name" => { title: [{ text: { content: "Appam" } }] }, "Link" => { relation: [{ id: "link-1" }] },
                     "User chat_id" => { number: 111 }, "Status" => { select: { name: "Done" } } }, last[:body][:properties])
    end

    def test_mark_done_with_a_revisit
      @store.answers = [{ "results" => [row], "has_more" => false }]
      @store.mark_done(link_id: "link-1", title: "Appam", chat_id: 111)
      assert_equal 2, @store.requests.size
      assert_equal [:patch, "/pages/r1"], last.values_at(:method, :path)
      assert_equal({ "Status" => { select: { name: "Done" } } }, last[:body][:properties]) # the date stays
    end

    def test_done_links_of_one_person
      @store.answers = [{ "results" => [row, row.merge("properties" => row["properties"].merge("Link" => { "relation" => [] }))],
                          "has_more" => false }]
      assert_equal ["link-1"], @store.done_links(111) # a deleted link has no id
      assert_equal({ and: [MINE, { or: [{ property: "Status", select: { equals: "Done" } }] }] }, last[:body][:filter])
    end

    def test_a_row_somebody_emptied_by_hand
      connect(RevisitStore::COLUMNS.transform_values { |type| { "type" => type } })
      empty = row.merge("properties" => { "Link" => { "relation" => [] }, "Due date" => { "date" => nil },
                                          "User chat_id" => { "number" => nil }, "Status" => { "select" => nil } })
      @store.answers = [empty]
      assert_equal ["r1", "", nil, nil, nil, nil], @store.find("r1").to_a
    end
  end
end
