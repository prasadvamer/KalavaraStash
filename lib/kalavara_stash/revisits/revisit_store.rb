require "date"
require_relative "../notion/notion_database"
require_relative "revisit_schedule"

module KalavaraStash
  # Keeps the revisits in their own Notion database. A row points to a saved link, so
  # several people can have a revisit for the same link without a copy of it.
  class RevisitStore < NotionDatabase
    # chat_id: the Telegram user id, which is also the id of the private chat with the bot.
    Revisit = Struct.new(:id, :title, :link_id, :chat_id, :due, :status, keyword_init: true)

    COLUMNS = {
      "Name" => "title",
      "Link" => "relation",
      "User chat_id" => "number",
      "Due date" => "date",
      "Status" => "select"
    }.freeze

    # links_id: the data source with the saved links (NotionStore#data_source_id).
    def initialize(links_id:, **settings)
      super(setting: "NOTION_REVISITS_DB_ID", **settings)
      @links_id = links_id
    end

    # Sets the revisit of this person for a link, or moves the one that exists.
    def set(link_id:, title:, chat_id:, due:, status:)
      existing = for_link(link_id, chat_id).first
      return move(existing.id, due: due, status: status) if existing

      create({
               "Name" => { title: rich_text(title) },
               "Link" => { relation: [{ id: link_id }] },
               "User chat_id" => { number: chat_id },
               **due_and_status(due, status)
             })
    end

    def move(id, due:, status:)
      request(:patch, "/pages/#{id}", properties: due_and_status(due, status))
    end

    def update_status(id, status)
      request(:patch, "/pages/#{id}", properties: { "Status" => { select: { name: status } } })
    end

    # This person has seen the link, also without a revisit before. Then the row has no date.
    def mark_done(link_id:, title:, chat_id:)
      existing = for_link(link_id, chat_id)
      return existing.each { |revisit| update_status(revisit.id, RevisitSchedule::DONE) } if existing.any?

      create({
               "Name" => { title: rich_text(title) },
               "Link" => { relation: [{ id: link_id }] },
               "User chat_id" => { number: chat_id },
               "Status" => { select: { name: RevisitSchedule::DONE } }
             })
    end

    # The revisits of one person for one link, also the ones that are done.
    def for_link(link_id, chat_id)
      collect({ and: [{ property: "Link", relation: { contains: link_id } }, of(chat_id)] })
    end

    # What is still to come for one person, the next one first.
    def open_for(chat_id) = collect({ and: [of(chat_id), with_status(RevisitSchedule::OPEN)] })

    # The ids of the links that one person marked as done.
    def done_links(chat_id)
      collect({ and: [of(chat_id), with_status([RevisitSchedule::DONE])] }).filter_map(&:link_id)
    end

    # Everybody's revisits with one of these statuses, up to this day.
    def due(statuses, today)
      collect({ and: [{ property: "Due date", date: { on_or_before: today.iso8601 } }, with_status(statuses)] })
    end

    private

    def find_data_source
      super
      return unless @data_source_id == @links_id

      raise Error, "NOTION_REVISITS_DB_ID and NOTION_LINKS_DB_ID are the same. Revisits need their own database."
    end

    def column_settings(name)
      case name
      when "Link" then { data_source_id: @links_id, type: "single_property", single_property: {} }
      when "Status"
        { options: [*RevisitSchedule::OPEN, RevisitSchedule::DONE, RevisitSchedule::MISSED].map { |status| { name: status } } }
      else super
      end
    end

    def of(chat_id) = { property: "User chat_id", number: { equals: chat_id } }

    def with_status(statuses)
      { or: statuses.map { |status| { property: "Status", select: { equals: status } } } }
    end

    def due_and_status(due, status)
      { "Due date" => { date: { start: due.iso8601 } }, "Status" => { select: { name: status } } }
    end

    def item_columns = COLUMNS.keys

    def sorts = [{ property: "Due date", direction: "ascending" }]

    def to_item(page)
      due = page.dig("properties", "Due date", "date", "start")
      Revisit.new(id: page["id"], title: plain_text(page, "Name", "title"),
                   link_id: page.dig("properties", "Link", "relation", 0, "id"),
                   chat_id: page.dig("properties", "User chat_id", "number")&.to_i,
                   due: due && Date.iso8601(due[0, 10]), status: select(page, "Status"))
    end
  end
end
