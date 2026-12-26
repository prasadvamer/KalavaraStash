# Gives the columns of the domain tree in Notion their new names and adds "Focus":
#
#   Category -> Domain, Sub-category -> Sub-Domain, Level 3 -> Area, Level 4 -> Division
#
# Only the names of the columns change. What is in them stays. Run it once, while the bot is stopped:
#
#   docker compose stop
#   docker compose run --rm kalavarastash ruby scripts/rename_notion_levels.rb           # only shows what would change
#   docker compose run --rm kalavarastash ruby scripts/rename_notion_levels.rb --apply   # changes it
#   docker compose up -d
#
# Running it again does no harm: it only does what is still missing.

$stdout.sync = true

require_relative "../lib/kalavara_stash/notion/level_migration"

unknown = ARGV - ["--apply"]
abort "Unknown option: #{unknown.join(' ')}. The only one is --apply." if unknown.any?

token, database_id = %w[NOTION_TOKEN NOTION_LINKS_DB_ID].map do |name|
  value = ENV[name].to_s.strip
  abort "#{name} is empty. Fill it in in .env." if value.empty?
  value
end

begin
  migration = KalavaraStash::LevelMigration.new(token: token, database_id: database_id)
  steps = migration.steps
  if steps.empty?
    puts "Nothing to do: the columns already have the new names."
  elsif ARGV.include?("--apply")
    migration.apply
    puts "Done:", steps.map { |step| "  #{step}" }, "You can start the bot again: docker compose up -d"
  else
    puts "This would change in Notion:", steps.map { |step| "  #{step}" },
         "Nothing was changed. Stop the bot, then run it again with --apply."
  end
rescue KalavaraStash::NotionDatabase::Error => e
  abort "Stopped. #{e.message}"
end
