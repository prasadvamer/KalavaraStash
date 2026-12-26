require_relative "notion_store"

module KalavaraStash
  # Renames the columns of the tree from before the levels had names, and adds the ones that
  # are missing. Used by scripts/rename_notion_levels.rb, never by the bot.
  class LevelMigration < NotionStore
    # What has to change, as text: ["Category -> Domain", "new column: Focus"]
    def steps
      columns = read_columns
      renames(columns).map { |old, new| "#{old} -> #{new}" } + added(columns).map { |name| "new column: #{name}" }
    end

    # Everything in one request, so Notion does all of it or nothing.
    def apply
      before = read_columns
      renamed = renames(before)
      changes = renamed.to_h { |old, new| [before[old]["id"], { name: new }] }
      added(before).each { |name| changes[name] = { COLUMNS[name] => {} } }
      return if changes.empty?

      request(:patch, "/data_sources/#{@data_source_id}", properties: changes)
      check(before, renamed)
    end

    private

    def read_columns
      find_data_source unless @data_source_id
      columns = request(:get, "/data_sources/#{@data_source_id}")["properties"]
      both = OLD_LEVELS.select { |old, new| columns[old] && columns[new] }
      if both.any?
        raise Error, "Notion has both columns: #{both.map { |old, new| "\"#{old}\" and \"#{new}\"" }.join(', ')}. " \
                     "Look which one is empty, delete that one in Notion and run this again. Nothing was changed."
      end

      wrong = [*OLD_LEVELS.keys, *LEVELS].select { |name| columns[name] && columns[name]["type"] != "select" }
      raise Error, "These columns must have the type Select: #{wrong.join(', ')}. Nothing was changed." if wrong.any?

      columns
    end

    def renames(columns) = OLD_LEVELS.select { |old, _new| columns[old] }

    def added(columns) = LEVELS.reject { |name| columns[name] || columns[OLD_LEVELS.key(name)] }

    # A renamed column keeps its id. Another id would be another column, without the old values.
    def check(before, renamed)
      after = read_columns
      wrong = renamed.reject { |old, new| after.dig(new, "id") == before[old]["id"] }.values + (LEVELS - after.keys)
      raise Error, "Please check these columns in Notion: #{wrong.uniq.join(', ')}." if wrong.any?
    end
  end
end
