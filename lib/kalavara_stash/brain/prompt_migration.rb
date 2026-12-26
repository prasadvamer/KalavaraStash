require_relative "../categorizer/providers/base"
require_relative "brain_store"

module KalavaraStash
  # Puts the text that tells the AI how to file a link into the Brain, where the user can change
  # it. Used by scripts/add_prompt_to_brain.rb, never by the bot.
  class PromptMigration < BrainStore
    NAME = "Filing prompt v1".freeze
    TEXT = Categorizer::Base::FILING.strip.freeze
    NEW_COLUMNS = %w[Active Always].freeze

    # What has to change, as text: ["new column: Active", ...]
    def steps
      read
      steps = missing.map { |name| "new column: #{name} (checkbox)" }
      steps << "new row: \"#{NAME}\" with the prompt from the code (#{TEXT.size} characters)" if @prompts.empty?
      steps << "tick Active in \"#{NAME}\"" if @prompts.empty? || unfinished
      steps
    end

    # Active is ticked last, so the bot never uses a text that did not arrive complete.
    def apply
      read
      add_missing_columns if missing.any?
      return unless @prompts.empty? || unfinished

      id = unfinished ? unfinished.id : add(kind: PROMPT, name: NAME, guide: TEXT).id
      saved = find(id)
      unless saved && same_text?(saved)
        raise Error, "The text in \"#{NAME}\" is not the same as in the code. Delete that row in Notion and run this again."
      end

      request(:patch, "/pages/#{id}", properties: { "Active" => { checkbox: true } })
      raise Error, "Please tick Active in \"#{NAME}\" in Notion yourself." unless find(id)&.active
    end

    private

    def read
      find_data_source unless @data_source_id
      @existing_columns = nil
      check_columns
      @prompts = all.select { |row| row.kind == PROMPT }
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

    # Our row from a run that stopped in the middle.
    def unfinished
      row = @prompts.first
      row if @prompts.size == 1 && row.name == NAME && !row.active && same_text?(row)
    end

    def same_text?(row) = row.guide.strip == TEXT

    # Notion refuses a question about a column that is not there yet.
    def item_columns = super & existing_columns.keys
  end
end
