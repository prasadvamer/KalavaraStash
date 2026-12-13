require_relative "../../lib/kalavara_stash/revisits/revisit_store"

# Keeps revisits in memory, with the same rules as RevisitStore.
class FakeRevisits
  attr_reader :rows
  attr_accessor :error, :before_find

  def initialize = @rows = []

  def add(id, chat_id:, due:, link_id: "a" * 32, status: "Pending", title: "Appam")
    @rows << KalavaraStash::RevisitStore::Revisit.new(id: id, title: title, link_id: link_id, chat_id: chat_id, due: due, status: status)
    @rows.last
  end

  def set(link_id:, title:, chat_id:, due:, status:)
    raise error if error

    existing = for_link(link_id, chat_id).first
    return move(existing.id, due: due, status: status) if existing

    add(format("%032x", @rows.size + 1), chat_id: chat_id, due: due, link_id: link_id, status: status, title: title)
  end

  def mark_done(link_id:, title:, chat_id:)
    raise error if error

    add(format("%032x", @rows.size + 1), chat_id: chat_id, due: nil, link_id: link_id, title: title) if for_link(link_id, chat_id).empty?
    for_link(link_id, chat_id).each { |row| row.status = "Done" }
  end

  def find(id)
    before_find&.call
    @rows.find { |row| plain(row.id) == plain(id) }&.dup
  end

  def move(id, due:, status:) = row(id).then { |row| row.due, row.status = due, status }

  def update_status(id, status)
    raise error if error

    row(id).status = status
  end

  def trash(id) = @rows.delete(row(id))
  def for_link(link_id, chat_id) = @rows.select { |row| plain(row.link_id) == plain(link_id) && row.chat_id == chat_id }
  def open_for(chat_id) = @rows.select { |row| row.chat_id == chat_id && ["Pending", "Morning sent"].include?(row.status) }.sort_by(&:due)
  def done_links(chat_id) = @rows.select { |row| row.chat_id == chat_id && row.status == "Done" }.map(&:link_id)
  def due(statuses, today) = @rows.select { |row| statuses.include?(row.status) && row.due <= today }.map(&:dup)

  private

  def row(id) = @rows.find { |row| plain(row.id) == plain(id) }
  def plain(id) = id.delete("-")
end
