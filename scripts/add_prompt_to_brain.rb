# Copies the text that tells the AI how to file a link from the code into the Stash Brain, where
# you can change it. The first time it adds the checkboxes "Active" and "Always" and the row
# "Filing prompt v1". When the code has a newer text, it adds that as the next version and makes
# it active. The older versions stay in Notion.
#
# Your guides and rules stay as they are. Run it while the bot is stopped:
#
#   docker compose stop
#   docker compose run --rm kalavarastash ruby scripts/add_prompt_to_brain.rb           # only shows what would change
#   docker compose run --rm kalavarastash ruby scripts/add_prompt_to_brain.rb --apply   # changes it
#   docker compose up -d
#
# Running it again does no harm: it only does what is still missing.

$stdout.sync = true

require_relative "../lib/kalavara_stash/brain/prompt_migration"

unknown = ARGV - ["--apply"]
abort "Unknown option: #{unknown.join(' ')}. The only one is --apply." if unknown.any?

token, database_id = %w[NOTION_TOKEN NOTION_BRAIN_DB_ID].map do |name|
  value = ENV[name].to_s.strip
  abort "#{name} is empty. Fill it in in .env." if value.empty?
  value
end

begin
  migration = KalavaraStash::PromptMigration.new(token: token, database_id: database_id)
  steps = migration.steps
  if steps.empty?
    puts "Nothing to do: the Stash Brain already has the prompt from the code."
  elsif ARGV.include?("--apply")
    migration.apply
    puts "Done:", steps.map { |step| "  #{step}" }, "You can start the bot again: docker compose up -d"
  else
    puts "This would change in the Stash Brain:", steps.map { |step| "  #{step}" },
         "Nothing was changed. Stop the bot, then run it again with --apply."
  end
rescue KalavaraStash::NotionDatabase::Error => e
  abort "Stopped. #{e.message}"
end
