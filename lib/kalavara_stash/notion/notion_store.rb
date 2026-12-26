require_relative "notion_database"
require_relative "../categorizer/taxonomy"
require_relative "../texts"

module KalavaraStash
  # Saves links and texts to a Notion database and reads them back.
  class NotionStore < NotionDatabase
    # id is the Notion page id.
    # path is the place in the domain tree, for example ["Technology", "AI"].
    # check, ai_path, why, prompt: how the AI sorted it, see CheckActions. nil or empty for older
    # links. The lists do not read why.
    # saved_by_id is a Telegram user id, saved_by the name that was stored with it.
    # has_path: false for links from before the tree had more than 2 levels, when nothing moved them since.
    Item = Struct.new(:id, :title, :url, :path, :saved_by, :saved_by_id, :note, :summary, :has_path,
                      :check, :ai_path, :why, :prompt, keyword_init: true) do
      def category = path&.first

      # A text that was saved without a link. The whole text is in the note.
      def text? = url.to_s.empty?

      # For the lists
      def address = text? ? Texts["general.text_address"] : url

      # The place is not the one that the AI chose first.
      def moved? = !ai_path.to_s.empty? && ai_path != Taxonomy.text(path)

      # The user said where it belongs, so the AI does not sort it again.
      def settled? = category != Taxonomy::UNSORTED && (check == CORRECT || (check == WRONG && moved?))
    end

    # What the user says about the place that the AI chose.
    CORRECT = "Correct".freeze
    WRONG = "Wrong".freeze

    # One column for each level of the tree.
    LEVELS = ["Domain", "Sub-Domain", "Area", "Division", "Focus"].freeze
    # The names from before, see scripts/rename_notion_levels.rb.
    OLD_LEVELS = { "Category" => "Domain", "Sub-category" => "Sub-Domain", "Level 3" => "Area", "Level 4" => "Division" }.freeze

    # Our columns and their types. "Name" is the title column of every new database.
    COLUMNS = {
      "Name" => "title",
      "URL" => "url",
      "Domain" => "select",
      "Sub-Domain" => "select",
      "Area" => "select",
      "Division" => "select",
      "Focus" => "select",
      "Path" => "rich_text", # only to read: the bot uses the 5 columns above
      "Subject" => "rich_text",
      "Topics" => "multi_select",
      "Year" => "number",
      "Place" => "multi_select",
      "Action" => "select",
      "Key facts" => "rich_text",
      "Platform" => "select",
      "Summary" => "rich_text",
      "Tags" => "multi_select",
      "Thumbnail" => "url",
      "Note" => "rich_text",
      "Saved by" => "select",
      "Saved by ID" => "rich_text", # names can change, so we filter by this id
      "Saved on" => "created_time",
      "Check" => "select", # what the user says: Correct or Wrong
      "AI path" => "rich_text", # the first place, before the user corrected it
      "Why" => "rich_text",
      "Prompt" => "select", # the version of the prompt
      "AI model" => "select"
    }.freeze

    # A search also looks at the names in these columns, the most important ones first.
    SEARCHED_OPTIONS = [*LEVELS, "Topics", "Tags"].freeze
    # A short word can be in very many tags, and a filter should not get too long.
    MAX_SEARCHED_OPTIONS = 90

    ITEM_COLUMNS = ["Name", "URL", *LEVELS, "Path", "Saved by", "Saved by ID", "Note", "Summary", "Check", "AI path", "Prompt"].freeze

    # owner_id: links without a "Saved by ID" (the old ones) belong to this user.
    def initialize(owner_id: nil, **settings)
      super(setting: "NOTION_LINKS_DB_ID", **settings)
      @owner_id = owner_id
    end

    # Every saved link, newest first. user_id: only the links of this person.
    def all(user_id: nil) = collect(saved_by(user_id))

    # url: nil for a text. answer: what the AI wrote, see #answer_columns. Returns the id of the new page.
    def save(url:, platform:, thumbnail:, note:, saved_by:, saved_by_id:, **answer)
      create({
               **answer_columns(**answer),
               "URL" => { url: url_or_nil(url) },
               "Platform" => { select: { name: platform } },
               "Thumbnail" => { url: url_or_nil(thumbnail) },
               "Note" => { rich_text: long_text(note) },
               "Saved by" => { select: { name: self.class.option_name(saved_by) } },
               "Saved by ID" => { rich_text: rich_text(saved_by_id) }
             })
    end

    # Replaces what the AI wrote about a link, or only the given parts of it. The address,
    # the note and the person stay.
    def update(page_id, **answer)
      request(:patch, "/pages/#{page_id}", properties: answer_columns(**answer))
    end

    # Every link in a branch, of all people. An empty path means every link.
    def all_in(path) = path.empty? ? all : collect({ and: in_path(path) })

    # Moves a branch with everything in it to another place in the tree.
    def move_branch(from, to)
      all_in(from).each { |item| update(item.id, path: to + item.path.drop(from.size)) }
    end

    # The newest links. conditions are Notion filters that must all be true.
    # offset: how many links to skip, for the next pages.
    def latest(conditions: [], user_id: nil, offset: 0, limit: 10)
      conditions = [*conditions, saved_by(user_id)].compact
      filter = { and: conditions } if conditions.any?
      collect(filter, max: offset + limit).drop(offset)
    end

    # only: leave out the links in deeper branches
    def in_branch(path, only: false, **options)
      conditions = in_path(path)
      conditions << { property: LEVELS[path.size], select: { is_empty: true } } if only && LEVELS[path.size]
      latest(conditions: conditions, **options)
    end

    # Every link that a user marked as correct or wrong, newest first.
    def checked = collect({ property: "Check", select: { is_not_empty: true } })

    # The word can be anywhere in the texts, or in the name of a domain, topic or tag.
    def search(word, **options)
      anywhere = { or: [
        { property: "Name", title: { contains: word } },
        { property: "Summary", rich_text: { contains: word } },
        { property: "Note", rich_text: { contains: word } },
        { property: "URL", url: { contains: word } },
        *options_with(word)
      ] }
      latest(conditions: [anywhere], **options)
    end

    # Notion does not allow commas in select options, or more than 100 characters.
    def self.option_name(name)
      name.to_s.tr(",", " ").squeeze(" ").strip[0, 100]
    end

    private

    # New empty columns next to the old ones would hide where every saved link is.
    def add_missing_columns
      old = OLD_LEVELS.select { |before, now| existing_columns[before] && !existing_columns[now] }
      if old.any?
        raise Error, "The columns still have their old names (#{old.keys.join(', ')}). Rename them once with: " \
                     "docker compose run --rm kalavarastash ruby scripts/rename_notion_levels.rb --apply"
      end

      super
    end

    # Filters for every domain, topic and tag with the word in its name. Notion can only
    # compare whole names there, so we look the names up first.
    def options_with(word)
      columns = request(:get, "/data_sources/#{@data_source_id}")["properties"]
      found = SEARCHED_OPTIONS.flat_map do |column|
        type = COLUMNS[column]
        names = (columns.dig(column, type, "options") || []).map { |option| option["name"] }
        names.select { |name| name.downcase.include?(word.downcase) }
             .map { |name| { property: column, type => { (type == "select" ? :equals : :contains) => name } } }
      end
      found.first(MAX_SEARCHED_OPTIONS)
    end

    def in_path(path) = path.zip(LEVELS).map { |name, column| { property: column, select: { equals: name } } }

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

    # Only the columns for the given parts of the answer.
    def answer_columns(path: nil, **answer)
      columns = path ? path_columns(path) : {}
      answer.each do |field, value|
        column, content =
          case field
          when :title then ["Name", { title: rich_text(value) }]
          when :subject then ["Subject", { rich_text: rich_text(value) }]
          when :topics then ["Topics", { multi_select: options(value) }]
          when :year then ["Year", { number: value }]
          when :place then ["Place", { multi_select: options(value) }]
          when :action then ["Action", { select: value && { name: value } }]
          when :key_facts then ["Key facts", { rich_text: rich_text(value.join("\n")) }]
          when :summary then ["Summary", { rich_text: rich_text(value) }]
          when :tags then ["Tags", { multi_select: options(value) }]
          when :check then ["Check", { select: value && { name: value } }]
          when :ai_path then ["AI path", { rich_text: rich_text(value) }]
          when :why then ["Why", { rich_text: long_text(value) }]
          when :prompt then ["Prompt", { select: { name: self.class.option_name(value) } }]
          when :ai_model then ["AI model", { select: { name: self.class.option_name(value) } }]
          else raise ArgumentError, "unknown field #{field}"
          end
        columns[column] = content
      end
      columns
    end

    # Levels that are not used are emptied.
    def path_columns(path)
      levels = LEVELS.each_with_index.to_h { |column, index| [column, { select: path[index] && { name: path[index] } }] }
      levels.merge("Path" => { rich_text: rich_text(Taxonomy.text(path)) })
    end

    def options(names)
      names.map { |name| self.class.option_name(name) }.reject(&:empty?).uniq.map { |name| { name: name } }
    end

    def url_or_nil(url)
      url if url && url.length.between?(1, 2000)
    end

    def to_item(page)
      id = plain_text(page, "Saved by ID", "rich_text").to_i
      Item.new(id: page["id"], title: plain_text(page, "Name", "title"), url: page.dig("properties", "URL", "url"),
               path: LEVELS.map { |column| select(page, column) }.take_while { |name| name },
               saved_by: select(page, "Saved by"), saved_by_id: id.zero? ? @owner_id : id,
               note: plain_text(page, "Note", "rich_text"), summary: plain_text(page, "Summary", "rich_text"),
               has_path: !plain_text(page, "Path", "rich_text").empty?,
               check: select(page, "Check"), ai_path: plain_text(page, "AI path", "rich_text"),
               why: plain_text(page, "Why", "rich_text"), prompt: select(page, "Prompt"))
    end
  end
end
