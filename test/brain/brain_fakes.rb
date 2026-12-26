require_relative "../../lib/kalavara_stash/brain/brain"

# Keeps the rows of the Brain in memory instead of in Notion.
class FakeBrainStore
  attr_reader :rows
  attr_accessor :error

  def initialize(*rows)
    @rows = []
    rows.each { |kind, name, guide, *ticked| add(kind: kind, name: name, guide: guide.to_s, ticked: ticked) }
  end

  def all = @rows.map(&:dup)
  def find(id) = @rows.find { |row| row.id == id }&.dup

  # ticked: [:active] or [:always]
  def add(kind:, name:, guide: "", ticked: [])
    raise error if error

    @last_id = @last_id.to_i + 1
    @rows << KalavaraStash::BrainStore::Row.new(id: @last_id.to_s, name: name, kind: kind, guide: guide,
                                              **ticked.to_h { |column| [column, true] })
    @rows.last.dup
  end

  def update_guide(id, guide) = row(id).guide = guide
  def rename(id, name) = row(id).name = name
  def trash(id) = @rows.delete(row(id))

  def row(id) = @rows.find { |row| row.id == id }
  def to_h = @rows.to_h { |row| [row.name, row.guide] }
end
