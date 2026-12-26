require_relative "../test_helper"
require_relative "../../lib/kalavara_stash/brain/prompt_migration"

module KalavaraStash
  class PromptMigrationTest < Minitest::Test
    # Plays a Notion database: columns is { name => type }, pages is a list of pages.
    class OfflineMigration < PromptMigration
      attr_reader :writes
      attr_accessor :columns, :pages, :damage

      private

      def request(method, path, body = nil)
        return { "data_sources" => [{ "id" => "ds" }] } if path.start_with?("/databases/")
        return query_pages(path) if path.include?("/query")
        return page(path) if method == :get && path.start_with?("/pages/")
        return { "properties" => columns.transform_values { |type| { "type" => type } } } if method == :get

        (@writes ||= []) << [method, path]
        return body[:properties].each { |name, column| columns[name] = column.keys.first } if path.start_with?("/data_sources/")

        method == :post ? new_page(body[:properties]) : page(path)["properties"].merge!(stored(body[:properties]))
      end

      def query_pages(path)
        asked = URI.decode_www_form(path.split("?").last).map(&:last)
        raise NotionDatabase::Error, "unknown column" if (asked - columns.keys).any?

        { "results" => pages }
      end

      def page(path) = pages.find { |page| path.end_with?("/#{page['id']}") }

      def new_page(properties)
        pages << { "id" => "new", "parent" => { "data_source_id" => "ds" }, "properties" => stored(properties) }
        pages.last
      end

      def stored(properties)
        properties.to_h do |name, value|
          type, content = value.first
          content = content.map { |part| { "plain_text" => part[:text][:content] } } if content.is_a?(Array)
          content = content.first(1) if damage && name == "Guide"
          content = content.transform_keys(&:to_s) if content.is_a?(Hash)
          [name, { type.to_s => content }]
        end
      end
    end

    OLD = { "Name" => "title", "Kind" => "select", "Guide" => "rich_text" }.freeze

    def migration(columns = OLD, *pages)
      OfflineMigration.new(token: "t", database_id: "d").tap do |migration|
        migration.columns = columns.dup
        migration.pages = pages
      end
    end

    def row(kind, name, guide, active: false)
      { "id" => name, "parent" => { "data_source_id" => "ds" },
        "properties" => { "Name" => { "title" => [{ "plain_text" => name }] }, "Kind" => { "select" => { "name" => kind } },
                          "Guide" => { "rich_text" => [{ "plain_text" => guide }] }, "Active" => { "checkbox" => active } } }
    end

    def test_adds_the_columns_and_the_prompt
      rule = row("Rule", "No tips", "")
      migration = migration(OLD, rule)
      assert_equal 4, migration.steps.size
      assert_nil migration.writes # looking changes nothing

      before = Marshal.load(Marshal.dump(rule))
      migration.apply
      assert_equal before, rule
      assert_equal %w[checkbox checkbox], migration.columns.values_at("Active", "Always")
      saved = migration.all.last
      assert_equal ["Filing prompt v1", "Prompt", Categorizer::Base::FILING.strip, true], [saved.name, saved.kind, saved.guide, saved.active]
      assert_operator saved.guide.size, :>, 2000

      writes = migration.writes.size
      assert_empty migration.steps # a second time does nothing
      migration.apply
      assert_equal [writes, 2], [migration.writes.size, migration.pages.size]
    end

    def test_continues_after_a_stop_in_the_middle
      migration = migration({ **OLD, "Active" => "checkbox", "Always" => "checkbox" }, row("Prompt", "Filing prompt v1", PromptMigration::TEXT))
      assert_equal ['tick Active in "Filing prompt v1"'], migration.steps
      migration.apply
      assert_equal [[:patch, "/pages/Filing prompt v1"]], migration.writes
      assert_empty migration.steps
    end

    NEW = { **OLD, "Active" => "checkbox", "Always" => "checkbox" }.freeze

    def test_a_newer_text_in_the_code_becomes_the_next_version
      old = row("Prompt", "Filing prompt v1", "old text", active: true)
      migration = migration(NEW, old)
      assert_equal ["new row: \"Filing prompt v2\" with the prompt from the code (#{PromptMigration::TEXT.size} characters)",
                    'untick Active in "Filing prompt v1" (the row stays)', 'tick Active in "Filing prompt v2"'], migration.steps
      migration.apply
      assert_equal [["Filing prompt v1", "old text", false], ["Filing prompt v2", PromptMigration::TEXT, true]],
                   migration.all.map { |row| [row.name, row.guide, row.active] }
      assert_empty migration.steps
    end

    def test_a_damaged_new_version_leaves_the_old_one_active
      migration = migration(NEW, row("Prompt", "Filing prompt v1", "old text", active: true))
      migration.damage = true
      assert_raises(NotionDatabase::Error) { migration.apply }
      assert_equal [true, false], migration.all.map(&:active)
    end

    def test_a_newer_version_of_the_user_stays_active
      migration = migration(NEW, row("Prompt", "Filing prompt v1", PromptMigration::TEXT), row("Prompt", "v2", "my text", active: true))
      assert_empty migration.steps
      migration.apply
      assert_nil migration.writes
    end

    def test_a_damaged_copy_is_never_active
      migration = migration()
      migration.damage = true
      assert_includes assert_raises(NotionDatabase::Error) { migration.apply }.message, "not the same as in the code"
      refute migration.all.last.active
    end

    def test_stops_when_it_is_another_database
      { { "Name" => "title", "URL" => "url" } => "does not look like the Stash Brain",
        { **OLD, "Active" => "select" } => "Active -> checkbox" }.each do |columns, problem|
        migration = migration(columns)
        [:steps, :apply].each { |method| assert_includes assert_raises(NotionDatabase::Error) { migration.send(method) }.message, problem }
        assert_nil migration.writes
      end
    end
  end
end
