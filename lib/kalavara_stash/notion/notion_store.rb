require_relative "notion_database"
require_relative "../categorizer/taxonomy"

module KalavaraStash
  # Saves links to a Notion database and reads them back.
  class NotionStore < NotionDatabase
    # id is the Notion page id.
    # saved_by_id is a Telegram user id, saved_by the name that was stored with it.
    Item = Struct.new(:id, :title, :url, :category, :subcategory, :saved_by, :saved_by_id, keyword_init: true)

    # Our columns and their types. "Name" is the title column of every new database.
    COLUMNS = {
      "Name" => "title",
      "URL" => "url",
      "Category" => "select",
      "Sub-category" => "select",
      "Platform" => "select",
      "Summary" => "rich_text",
      "Tags" => "multi_select",
      "Thumbnail" => "url",
      "Note" => "rich_text",
      "Saved by" => "select",
      "Saved by ID" => "rich_text", # names can change, so we filter by this id
      "Saved on" => "created_time"
    }.freeze

    ITEM_COLUMNS = ["Name", "URL", "Category", "Sub-category", "Saved by", "Saved by ID"].freeze

    # owner_id: links without a "Saved by ID" (the old ones) belong to this user.
    def initialize(owner_id: nil, **settings)
      super(setting: "NOTION_LINKS_DB_ID", **settings)
      @owner_id = owner_id
    end

    # Every saved link, newest first. user_id: only the links of this person.
    def all(user_id: nil) = collect(saved_by(user_id))

    # Returns the id of the new page.
    def save(title:, url:, category:, subcategory:, platform:, summary:, tags:, thumbnail:, note:,
             saved_by:, saved_by_id:)
      create({
               "Name" => { title: rich_text(title) },
               "URL" => { url: url_or_nil(url) },
               "Category" => { select: { name: category } },
               "Sub-category" => { select: { name: subcategory } },
               "Platform" => { select: { name: platform } },
               "Summary" => { rich_text: rich_text(summary) },
               "Tags" => { multi_select: tags.map { |tag| { name: self.class.option_name(tag) } }.uniq },
               "Thumbnail" => { url: url_or_nil(thumbnail) },
               "Note" => { rich_text: rich_text(note) },
               "Saved by" => { select: { name: self.class.option_name(saved_by) } },
               "Saved by ID" => { rich_text: rich_text(saved_by_id) }
             })
    end

    # The newest links. conditions are Notion filters that must all be true.
    # offset: how many links to skip, for the next pages.
    def latest(conditions: [], user_id: nil, offset: 0, limit: 10)
      conditions = [*conditions, saved_by(user_id)].compact
      filter = { and: conditions } if conditions.any?
      collect(filter, max: offset + limit).drop(offset)
    end

    def in_category(category, subcategory = nil, **options)
      conditions = [{ property: "Category", select: { equals: category } }]
      if subcategory
        rule = subcategory == Taxonomy::NONE ? { is_empty: true } : { equals: subcategory }
        conditions << { property: "Sub-category", select: rule }
      end
      latest(conditions: conditions, **options)
    end

    def search(word, **options)
      anywhere = { or: [
        { property: "Name", title: { contains: word } },
        { property: "Summary", rich_text: { contains: word } },
        { property: "Note", rich_text: { contains: word } },
        { property: "URL", url: { contains: word } }
      ] }
      latest(conditions: [anywhere], **options)
    end

    # Notion does not allow commas in select options, or more than 100 characters.
    def self.option_name(name)
      name.to_s.tr(",", " ").squeeze(" ").strip[0, 100]
    end

    private

    # Filter for the links of one person, or nil for everyone.
    def saved_by(user_id)
      return unless user_id

      own = { property: "Saved by ID", rich_text: { equals: user_id.to_s } }
      return own unless user_id == @owner_id

      { or: [own, { property: "Saved by ID", rich_text: { is_empty: true } }] }
    end

    def item_columns = ITEM_COLUMNS

    # Newest links first.
    def sorts = [{ timestamp: "created_time", direction: "descending" }]

    # --- Converting between Ruby values and Notion's format ---

    def url_or_nil(url)
      url if url && url.length.between?(1, 2000)
    end

    def to_item(page)
      id = plain_text(page, "Saved by ID", "rich_text").to_i
      Item.new(id: page["id"], title: plain_text(page, "Name", "title"), url: page.dig("properties", "URL", "url"),
               category: select(page, "Category"), subcategory: select(page, "Sub-category"),
               saved_by: select(page, "Saved by"), saved_by_id: id.zero? ? @owner_id : id)
    end
  end
end
