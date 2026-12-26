require_relative "../test_helper"
require_relative "../../lib/kalavara_stash/brain/brain_store"

module KalavaraStash
  class BrainStoreTest < Minitest::Test
    # Remembers the requests and gives prepared answers instead of calling Notion.
    class OfflineStore < BrainStore
      attr_reader :requests
      attr_accessor :answers

      private

      def request(method, path, body = nil)
        (@requests ||= []) << { method: method, path: path, body: body }
        answers&.shift || {}
      end
    end

    def new_store(**options) = OfflineStore.new(token: "t", database_id: "d", **options)

    def test_connect_adds_the_columns
      store = new_store
      store.answers = [{ "data_sources" => [{ "id" => "ds" }] }, { "properties" => { "Name" => { "type" => "title" } } }]
      store.connect
      assert_equal({ "Kind" => { "select" => { options: [{ name: "Category" }, { name: "Rule" }, { name: "Prompt" }] } },
                     "Guide" => { "rich_text" => {} }, "Active" => { "checkbox" => {} }, "Always" => { "checkbox" => {} } }, store.requests.last[:body][:properties])
    end

    def test_needs_its_own_database
      store = new_store(other_ids: ["ds"])
      store.answers = [{ "data_sources" => [{ "id" => "ds" }] }]
      assert_includes assert_raises(BrainStore::Error) { store.connect }.message, "NOTION_BRAIN_DB_ID"
    end

    def test_rows
      store = new_store
      store.answers = [{ "results" => [{ "id" => "1", "properties" => {
        "Name" => { "title" => [{ "plain_text" => "Movies" }] }, "Kind" => { "select" => { "name" => "Category" } },
        "Guide" => { "rich_text" => [{ "plain_text" => "Films." }] }, "Active" => { "checkbox" => false }, "Always" => { "checkbox" => true }
      } }] }, { "id" => "2" }]
      assert_equal [["1", "Movies", "Category", "Films.", false, true]], store.all.map(&:to_a)
      assert_equal "2", store.add(kind: "Rule", name: "No tips").id
      assert_equal({ select: { name: "Rule" } }, store.requests.last[:body][:properties]["Kind"])
    end

    def test_a_long_text_is_saved_complete
      store = new_store
      text = "line\n" * 700
      store.answers = [{ "id" => "1" }]
      store.add(kind: "Prompt", name: "v1", guide: text)
      store.update_guide("1", text)
      store.requests.each do |request|
        parts = request[:body][:properties]["Guide"][:rich_text].map { |part| part[:text][:content] }
        assert_equal text, parts.join
        assert_operator parts.map(&:size).max, :<=, 2000
      end
    end
  end
end
