require_relative "../notion/notion_database"

module KalavaraStash
  # Keeps what the bot learned in its own Notion database, where you can read and change it.
  #   Kind "Category": Name is the branch ("Technology > AI"), Guide says what belongs there
  #   Kind "Rule":     Name is the rule, for example a correction of the user. With Always, the
  #                    AI gets it for every link
  #   Kind "Prompt":   Guide is a version of the text that tells the AI how to file a link. The
  #                    one with Active is used
  class BrainStore < NotionDatabase
    Row = Struct.new(:id, :name, :kind, :guide, :active, :always, keyword_init: true)

    CATEGORY = "Category".freeze
    RULE = "Rule".freeze
    PROMPT = "Prompt".freeze

    COLUMNS = { "Name" => "title", "Kind" => "select", "Guide" => "rich_text", "Active" => "checkbox", "Always" => "checkbox" }.freeze

    # other_ids: the data sources of our other databases, to notice a mix-up in .env.
    def initialize(other_ids: [], **settings)
      super(setting: "NOTION_BRAIN_DB_ID", **settings)
      @other_ids = other_ids
    end

    # Every row, oldest first.
    def all = collect(nil)

    def add(kind:, name:, guide: "")
      id = create({ "Name" => { title: rich_text(name) }, "Kind" => { select: { name: kind } },
                    "Guide" => { rich_text: long_text(guide) } })
      Row.new(id: id, name: name, kind: kind, guide: guide)
    end

    def update_guide(id, guide)
      request(:patch, "/pages/#{id}", properties: { "Guide" => { rich_text: long_text(guide) } })
    end

    def rename(id, name)
      request(:patch, "/pages/#{id}", properties: { "Name" => { title: rich_text(name) } })
    end

    private

    def find_data_source
      super
      return unless @other_ids.include?(@data_source_id)

      raise Error, "NOTION_BRAIN_DB_ID is the same as another database in your settings. The Brain needs its own."
    end

    def column_settings(name)
      name == "Kind" ? { options: [{ name: CATEGORY }, { name: RULE }, { name: PROMPT }] } : super
    end

    def item_columns = COLUMNS.keys

    def sorts = [{ timestamp: "created_time", direction: "ascending" }]

    def to_item(page)
      Row.new(id: page["id"], name: plain_text(page, "Name", "title"), kind: select(page, "Kind"),
              guide: plain_text(page, "Guide", "rich_text"), active: checked?(page, "Active"), always: checked?(page, "Always"))
    end

    def checked?(page, column) = page.dig("properties", column, "checkbox") == true
  end
end
