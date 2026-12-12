require "json"
require "net/http"
require "uri"

module KalavaraStash
  # Saves links to a Notion database and reads them back.
  #
  # In today's Notion API a database contains one or more "data sources" (tables).
  # Rows and columns belong to the data source, so we look up its id first.
  class NotionStore
    class Error < StandardError; end

    Item = Struct.new(:title, :url, :category, :subcategory, keyword_init: true)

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
      "Saved on" => "created_time"
    }.freeze

    def initialize(token:, database_id:, api_url: API_URL)
      @token = token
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

    # One ["Category", "Sub-category"] pair for every saved link.
    def category_pairs
      pairs = []
      cursor = nil
      loop do
        body = { page_size: 100 }
        body[:start_cursor] = cursor if cursor
        result = query(body, %w[Category Sub-category])
        pairs.concat(result["results"].map { |page| [select(page, "Category"), select(page, "Sub-category")] })
        break unless result["has_more"]

        cursor = result["next_cursor"]
      end
      pairs
    end

    def save(title:, url:, category:, subcategory:, platform:, summary:, tags:, thumbnail:, note:)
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
                "Note" => { rich_text: rich_text(note) }
              })
    end

    # The newest links. filter is a Notion filter, or nil for everything.
    def latest(filter: nil, limit: 10)
      body = { page_size: limit, sorts: [{ timestamp: "created_time", direction: "descending" }] }
      body[:filter] = filter if filter
      query(body, %w[Name URL Category Sub-category])["results"].map { |page| to_item(page) }
    end

    def in_category(category, subcategory = nil)
      conditions = [{ property: "Category", select: { equals: category } }]
      conditions << { property: "Sub-category", select: { equals: subcategory } } if subcategory
      latest(filter: { and: conditions })
    end

    def search(word)
      latest(filter: { or: [
        { property: "Name", title: { contains: word } },
        { property: "Summary", rich_text: { contains: word } },
        { property: "Note", rich_text: { contains: word } },
        { property: "URL", url: { contains: word } }
      ] })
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

    # columns: Notion returns only the title unless we name what we need.
    def query(body, columns)
      params = URI.encode_www_form(columns.map { |column| ["filter_properties", column] })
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
      title = page.dig("properties", "Name", "title").map { |part| part["plain_text"] }.join
      Item.new(title: title, url: page.dig("properties", "URL", "url"),
               category: select(page, "Category"), subcategory: select(page, "Sub-category"))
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
