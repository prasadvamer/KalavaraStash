require_relative "../../lib/kalavara_stash/brain/brain"

# Keeps the rows of the Brain in memory instead of in Notion.
class FakeBrainStore
  attr_reader :rows
  attr_accessor :error

  def initialize(*rows)
    @rows = []
    rows.each { |kind, name, guide| add(kind: kind, name: name, guide: guide.to_s) }
  end

  def all = @rows.map(&:dup)
  def find(id) = @rows.find { |row| row.id == id }&.dup

  def add(kind:, name:, guide: "")
    raise error if error

    @last_id = @last_id.to_i + 1
    @rows << KalavaraStash::BrainStore::Row.new(id: @last_id.to_s, name: name, kind: kind, guide: guide)
    @rows.last.dup
  end

  def update_guide(id, guide) = row(id).guide = guide
  def rename(id, name) = row(id).name = name
  def trash(id) = @rows.delete(row(id))

  def row(id) = @rows.find { |row| row.id == id }
  def to_h = @rows.to_h { |row| [row.name, row.guide] }
end
