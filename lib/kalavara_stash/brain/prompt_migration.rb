require_relative "../categorizer/providers/base"
require_relative "brain_store"

module KalavaraStash
  # Puts the text that tells the AI how to file a link into the Brain, where the user can change
  # it. Used by scripts/add_prompt_to_brain.rb, never by the bot.
  class PromptMigration < BrainStore
    NAME = "Filing prompt v%d".freeze
    TEXT = Categorizer::Base::FILING.strip.freeze
    NEW_COLUMNS = %w[Active Always].freeze

    # What has to change, as text: ["new column: Active", ...]
    def steps
      read
      steps = missing.map { |name| "new column: #{name} (checkbox)" }
      return steps if done?

      steps << "new row: \"#{name}\" with the prompt from the code (#{TEXT.size} characters)" unless @ours
      steps + others.map { |row| "untick Active in \"#{row.name}\" (the row stays)" } + ["tick Active in \"#{name}\""]
    end

    # Active changes last, so the bot never uses a text that did not arrive complete.
    def apply
      read
      add_missing_columns if missing.any?
      return if done?

      id = @ours ? @ours.id : add(kind: PROMPT, name: name, guide: TEXT).id
      saved = find(id)
      unless saved && same_text?(saved)
        raise Error, "The text in \"#{name}\" is not the same as in the code. Delete that row in Notion and run this again."
      end

      others.each { |row| tick(row.id, false) }
      tick(id, true)
      raise Error, "Please tick Active in \"#{name}\" in Notion yourself." unless find(id)&.active
    end

    private

    def read
      find_data_source unless @data_source_id
      @existing_columns = nil
      check_columns
      @prompts = all.select { |row| row.kind == PROMPT } # the oldest first
      @ours = (@prompts.last if @prompts.any? && same_text?(@prompts.last))
    end

    def check_columns
      if %w[Name Kind Guide].any? { |name| existing_columns[name].nil? }
        raise Error, "This does not look like the Stash Brain: it needs the columns Name, Kind and Guide. " \
                     "Check NOTION_BRAIN_DB_ID. Nothing was changed."
      end

      wrong = COLUMNS.select { |name, type| existing_columns[name] && existing_columns[name] != type }
      return if wrong.empty?

      raise Error, "Wrong column type, please change: #{wrong.map { |name, type| "#{name} -> #{type}" }.join(', ')}. Nothing was changed."
    end

    def missing = NEW_COLUMNS.reject { |name| existing_columns[name] }

    # The text is there and in use. Or it is there and the user made a newer version: then
    # theirs counts.
    def done?
      return @ours.active && others.empty? if @ours

      @prompts.any? { |row| same_text?(row) }
    end

    # The other versions that are in use now.
    def others = @prompts.select { |row| row.active && !row.equal?(@ours) }

    def name = @ours ? @ours.name : format(NAME, @prompts.map { |row| row.name[/v(\d+)\s*\z/, 1].to_i }.max.to_i + 1)

    def tick(id, active) = request(:patch, "/pages/#{id}", properties: { "Active" => { checkbox: active } })

    def same_text?(row) = row.guide.strip == TEXT

    # Notion refuses a question about a column that is not there yet.
    def item_columns = super & existing_columns.keys
  end
end
