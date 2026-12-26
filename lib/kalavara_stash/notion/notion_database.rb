require "json"
require "net/http"
require "uri"
require_relative "../texts"

module KalavaraStash
  # What our Notion databases have in common: the columns, reading rows and the HTTP calls.
  # A subclass lists its COLUMNS (name => type) and turns a page into its own item (#to_item).
  #
  # In today's Notion API a database contains one or more "data sources" (tables).
  # Rows and columns belong to the data source, so we look up its id first.
  class NotionDatabase
    class Error < StandardError; end
    class NotFound < Error; end

    SERVICE = "Notion".freeze
    API_URL = "https://api.notion.com/v1".freeze
    API_VERSION = "2026-12-01".freeze

    attr_reader :data_source_id

    # setting: the name of the variable with the database id, for error messages.
    # last_error: a LastError, or nil
    def initialize(token:, database_id:, setting:, api_url: API_URL, last_error: nil)
      @token = token
      @last_error = last_error
      @setting = setting
      @api_url = api_url
      # Accept the plain id or the full link of the database.
      @database_id = database_id[/\h{8}-\h{4}-\h{4}-\h{4}-\h{12}|\h{32}/] || database_id
    end

    # Finds the data source and adds the columns that are missing.
    def connect
      find_data_source
      add_missing_columns
    end

    # One row, or nil when it is in the Trash, gone, or not in our database.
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

    # The name of the database and the number of rows, for /ai. It counts at most max_pages
    # times 100 rows, because Notion has no faster way. more: true when there are more.
    def live_status(max_pages: 3)
      name = (request(:get, "/databases/#{@database_id}")["title"] || []).map { |part| part["plain_text"] }.join
      count = 0
      cursor = nil
      max_pages.times do
        body = { page_size: 100, start_cursor: cursor }.compact
        result = request(:post, "/data_sources/#{@data_source_id}/query?filter_properties=Name", body)
        count += result["results"].size
        cursor = result["has_more"] ? result["next_cursor"] : nil
        break unless cursor
      end
      { name: name, count: count, more: !cursor.nil? }
    end

    private

    def find_data_source
      database = request(:get, "/databases/#{@database_id}")
      @data_source_id = database.dig("data_sources", 0, "id") or raise Error, "The database has no data source."
    end

    def add_missing_columns
      columns = self.class::COLUMNS
      existing = existing_columns

      wrong = columns.select { |name, type| existing[name] && existing[name] != type }
      raise Error, "Wrong column type, please change: #{wrong.map { |n, t| "#{n} -> #{t}" }.join(', ')}" if wrong.any?
      raise Error, "Please rename the title column to \"Name\"." unless existing["Name"]

      missing = columns.reject { |name, _type| existing[name] }
      return if missing.empty?

      request(:patch, "/data_sources/#{@data_source_id}",
              properties: missing.to_h { |name, type| [name, { type => column_settings(name) }] })
    end

    # { name => type }, read once at the start
    def existing_columns
      @existing_columns ||= request(:get, "/data_sources/#{@data_source_id}")["properties"].transform_values { |p| p["type"] }
    end

    # Most columns need no settings.
    def column_settings(_name) = {}

    def create(properties)
      request(:post, "/pages", parent: { type: "data_source_id", data_source_id: @data_source_id },
                               properties: properties)["id"]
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

    # Options that are nil are left out.
    def query(**options)
      # Notion returns only the title unless we name what we need.
      params = URI.encode_www_form(item_columns.map { |column| ["filter_properties", column] })
      request(:post, "/data_sources/#{@data_source_id}/query?#{params}", { sorts: sorts, **options.compact })
    end

    # --- Converting between Ruby values and Notion's format ---

    def rich_text(text)
      text = text.to_s[0, 2000] # Notion's limit
      text.empty? ? [] : [{ text: { content: text } }]
    end

    # Notion's limit is for one part of a text, so a long text gets several parts. They are
    # shorter than the limit, because an emoji can count as 2.
    def long_text(text) = text.to_s.scan(/.{1,1000}/m).map { |part| { text: { content: part } } }

    def plain_text(page, column, type)
      (page.dig("properties", column, type) || []).map { |part| part["plain_text"] }.join
    end

    def select(page, column)
      page.dig("properties", column, "select", "name")
    end

    # --- HTTP ---

    def request(method, path, body = nil)
      send_request(method, path, body)
    rescue NotFound # often only a deleted page
      raise
    rescue Error => e
      @last_error&.record(SERVICE, e.message)
      raise
    end

    def send_request(method, path, body)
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
      raise Error, Texts["notion_errors.unreachable", reason: e.class]
    rescue JSON::ParserError
      raise Error, Texts["notion_errors.unreadable"]
    end

    def error_message(response)
      case response.code
      when "401" then Texts["notion_errors.wrong_token"]
      when "404" then Texts["notion_errors.not_found", setting: @setting]
      else
        details = begin
          JSON.parse(response.body)["message"]
        rescue JSON::ParserError
          nil
        end
        Texts["notion_errors.other", status: response.code, details: details]
      end
    end
  end
end
