require "json"
require "net/http"
require "uri"
require_relative "taxonomy"

module KalavaraStash
  # Saves links to a Notion database and reads them back.
  #
  # In today's Notion API a database contains one or more "data sources" (tables).
  # Rows and columns belong to the data source, so we look up its id first.
  class NotionStore
    class Error < StandardError; end
    class NotFound < Error; end

    # id is the Notion page id.
    # saved_by_id is a Telegram user id, saved_by the name that was stored with it.
    Item = Struct.new(:id, :title, :url, :category, :subcategory, :saved_by, :saved_by_id, keyword_init: true)

    API_URL = "https://api.notion.com/v1".freeze
    API_VERSION = "2026-12-01".freeze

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
    def initialize(token:, database_id:, owner_id: nil, api_url: API_URL)
      @token = token
      @owner_id = owner_id
      @api_url = api_url
      # Accept the plain id or the full link of the database.
      @database_id = database_id[/\h{8}-\h{4}-\h{4}-\h{4}-\h{12}|\h{32}/] || database_id
    end

    # Finds the data source and adds the columns that are missing.
    def connect
      database = request(:get, "/databases/#{@database_id}")
      @data_source_id = database.dig("data_sources", 0, "id") or raise Error, "The database has no data source."
      add_missing_columns
    end

    # Every saved link, newest first. user_id: only the links of this person.
    def all(user_id: nil) = collect(saved_by(user_id))

    # Returns the id of the new page.
    def save(title:, url:, category:, subcategory:, platform:, summary:, tags:, thumbnail:, note:,
             saved_by:, saved_by_id:)
      request(:post, "/pages",
              parent: { type: "data_source_id", data_source_id: @data_source_id },
              properties: {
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
              })["id"]
    end

    # One saved link, or nil when it is in the Trash, gone, or not in our database.
    def find(page_id)
      page = request(:get, "/pages/#{page_id}")
      to_item(page) if !page["in_trash"] && page.dig("parent", "data_source_id") == @data_source_id
    rescue NotFound
      nil
    end

    # Moves the page to the Trash of Notion, where it can be restored for 30 days.
    def trash(page_id)
      request(:patch, "/pages/#{page_id}", in_trash: true)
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

    def add_missing_columns
      existing = request(:get, "/data_sources/#{@data_source_id}")["properties"].transform_values { |p| p["type"] }

      wrong = COLUMNS.select { |name, type| existing[name] && existing[name] != type }
      raise Error, "Wrong column type, please change: #{wrong.map { |n, t| "#{n} -> #{t}" }.join(', ')}" if wrong.any?
      raise Error, "Please rename the title column to \"Name\"." unless existing["Name"]

      missing = COLUMNS.reject { |name, _type| existing[name] }
      return if missing.empty?

      request(:patch, "/data_sources/#{@data_source_id}",
              properties: missing.transform_values { |type| { type => {} } })
    end

    # Filter for the links of one person, or nil for everyone.
    def saved_by(user_id)
      return unless user_id

      own = { property: "Saved by ID", rich_text: { equals: user_id.to_s } }
      return own unless user_id == @owner_id

      { or: [own, { property: "Saved by ID", rich_text: { is_empty: true } }] }
    end

    # Reads one page of results after the other (Notion sends at most 100 at once).
    def collect(filter, max: nil)
      items = []
      cursor = nil
      loop do
        size = max ? [max - items.size, 100].min : 100
        result = query(filter: filter, page_size: size, start_cursor: cursor)
        items.concat(result["results"].map { |page| to_item(page) })
        break if !result["has_more"] || (max && items.size >= max)

        cursor = result["next_cursor"]
      end
      items
    end

    # Newest links first. Options that are nil are left out.
    def query(**options)
      # Notion returns only the title unless we name what we need.
      params = URI.encode_www_form(ITEM_COLUMNS.map { |column| ["filter_properties", column] })
      body = { sorts: [{ timestamp: "created_time", direction: "descending" }], **options.compact }
      request(:post, "/data_sources/#{@data_source_id}/query?#{params}", body)
    end

    # --- Converting between Ruby values and Notion's format ---

    def rich_text(text)
      text = text.to_s[0, 2000] # Notion's limit
      text.empty? ? [] : [{ text: { content: text } }]
    end

    def url_or_nil(url)
      url if url && url.length.between?(1, 2000)
    end

    def to_item(page)
      id = plain_text(page, "Saved by ID", "rich_text").to_i
      Item.new(id: page["id"], title: plain_text(page, "Name", "title"), url: page.dig("properties", "URL", "url"),
               category: select(page, "Category"), subcategory: select(page, "Sub-category"),
               saved_by: select(page, "Saved by"), saved_by_id: id.zero? ? @owner_id : id)
    end

    def plain_text(page, column, type)
      (page.dig("properties", column, type) || []).map { |part| part["plain_text"] }.join
    end

    def select(page, column)
      page.dig("properties", column, "select", "name")
    end

    # --- HTTP ---

    def request(method, path, body = nil)
      uri = URI("#{@api_url}#{path}")
      req = Net::HTTP.const_get(method.capitalize).new(uri)
      req["Authorization"] = "Bearer #{@token}"
      req["Notion-Version"] = API_VERSION
      req["Content-Type"] = "application/json"
      req.body = JSON.generate(body) if body

      attempts = 0
      begin
        attempts += 1
        response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
                                                       open_timeout: 10, read_timeout: 30) { |http| http.request(req) }
        busy = %w[429 529].include?(response.code)
        # Notion is busy: it tells us how many seconds to wait.
        sleep((response["Retry-After"] || 2).to_i.clamp(1, 30)) if busy && attempts < 3
      end while busy && attempts < 3

      raise NotFound, error_message(response) if response.code == "404"
      raise Error, error_message(response) unless response.is_a?(Net::HTTPSuccess)

      JSON.parse(response.body)
    rescue SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError => e
      raise Error, "Could not reach Notion (#{e.class})."
    rescue JSON::ParserError
      raise Error, "Notion sent an unreadable answer."
    end

    def error_message(response)
      case response.code
      when "401" then "Notion rejected the token. Check NOTION_TOKEN."
      when "404" then "Notion cannot find the database. Check NOTION_DATABASE_ID, and that the " \
                      "database is connected to your integration (... menu -> Connections)."
      else
        details = begin
          JSON.parse(response.body)["message"]
        rescue JSON::ParserError
          nil
        end
        "Notion error #{response.code}: #{details}"
      end
    end
  end
end
