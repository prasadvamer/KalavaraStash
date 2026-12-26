require_relative "../test_helper"
require_relative "../../lib/kalavara_stash/notion/level_migration"

module KalavaraStash
  class LevelMigrationTest < Minitest::Test
    # Plays a Notion database: columns is { name => { "id", "type" } }.
    class OfflineMigration < LevelMigration
      attr_reader :patches
      attr_accessor :columns, :broken

      private

      def request(method, path, body = nil)
        return { "data_sources" => [{ "id" => "ds" }] } if path.start_with?("/databases/")
        return { "properties" => columns.dup } if method == :get

        (@patches ||= []) << body[:properties]
        return if broken

        body[:properties].each do |key, change|
          old = columns.keys.find { |name| columns[name]["id"] == key }
          columns[change[:name] || key] = old ? columns.delete(old) : { "id" => "new-#{key}", "type" => change.keys.first }
        end
      end
    end

    OLD = { "Name" => "title", "Category" => "select", "Sub-category" => "select", "Level 3" => "select", "Level 4" => "select", "Path" => "rich_text" }.freeze

    def migration(columns)
      OfflineMigration.new(token: "t", database_id: "d").tap do |migration|
        migration.columns = columns.to_h { |name, type| [name, { "id" => "id-#{name}", "type" => type }] }
      end
    end

    def test_renames_in_one_request_and_keeps_the_columns
      migration = migration(OLD)
      assert_equal ["Category -> Domain", "Sub-category -> Sub-Domain", "Level 3 -> Area", "Level 4 -> Division", "new column: Focus"], migration.steps
      assert_nil migration.patches # looking changes nothing

      migration.apply
      assert_equal [{ "id-Category" => { name: "Domain" }, "id-Sub-category" => { name: "Sub-Domain" }, "id-Level 3" => { name: "Area" },
                      "id-Level 4" => { name: "Division" }, "Focus" => { "select" => {} } }], migration.patches
      assert_equal %w[id-Category id-Sub-category], migration.columns.values_at("Domain", "Sub-Domain").map { |column| column["id"] }

      assert_empty migration.steps # a second time does nothing
      migration.apply
      assert_equal 1, migration.patches.size
    end

    def test_continues_when_only_a_part_is_done
      migration = migration("Name" => "title", "Domain" => "select", "Sub-category" => "select")
      assert_equal ["Sub-category -> Sub-Domain", "new column: Area", "new column: Division", "new column: Focus"], migration.steps
    end

    def test_stops_when_it_cannot_know_what_to_do
      { { "Domain" => "select" } => "both columns: \"Category\" and \"Domain\"", { "Level 3" => "number" } => "type Select: Level 3" }.each do |columns, problem|
        migration = migration(OLD.merge(columns))
        [:steps, :apply].each { |method| assert_includes assert_raises(NotionDatabase::Error) { migration.send(method) }.message, problem }
        assert_nil migration.patches
      end
    end

    def test_says_when_notion_did_not_do_it
      migration = migration(OLD)
      migration.broken = true
      assert_includes assert_raises(NotionDatabase::Error) { migration.apply }.message, "check these columns in Notion: Domain, Sub-Domain, Area, Division, Focus"
    end
  end
end
