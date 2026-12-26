# KalavaraStash: entry point. Start it with: docker compose up
#
# The bot can receive messages in two ways:
#   - long polling: the bot keeps asking Telegram "anything new?" (local use)
#   - webhook:      Telegram calls our web server (used on Render)

$stdout.sync = true # show log lines immediately

require "logger"
require "telegram/bot"
require_relative "lib/kalavara_stash/brain/brain"
require_relative "lib/kalavara_stash/categorizer/categorizer"
require_relative "lib/kalavara_stash/features"
require_relative "lib/kalavara_stash/log"
require_relative "lib/kalavara_stash/telegram/auto_delete"
require_relative "lib/kalavara_stash/telegram/button_lines"
require_relative "lib/kalavara_stash/telegram/message_handler"
require_relative "lib/kalavara_stash/links/metadata"
require_relative "lib/kalavara_stash/links/web_search"
require_relative "lib/kalavara_stash/notion/notion_store"
require_relative "lib/kalavara_stash/revisits/revisit_scheduler"
require_relative "lib/kalavara_stash/revisits/revisit_store"
require_relative "lib/kalavara_stash/status/last_error"
require_relative "lib/kalavara_stash/categorizer/taxonomy"
require_relative "lib/kalavara_stash/categorizer/ai_limits"
require_relative "lib/kalavara_stash/texts"
require_relative "lib/kalavara_stash/users"
require_relative "lib/kalavara_stash/telegram/webhook_server"

REQUIRED = %w[TELEGRAM_BOT_TOKEN NOTION_TOKEN NOTION_LINKS_DB_ID].freeze

# Read an environment variable; treat an empty one as missing.
def env(name)
  value = ENV[name].to_s.strip
  value.empty? ? nil : value
end

missing = REQUIRED.reject { |name| env(name) }
abort "Missing settings: #{missing.join(', ')}. Fill them in (see .env.example)." if missing.any?

begin
  categorizer = KalavaraStash::Categorizer.from_settings(ENV)
rescue KalavaraStash::Categorizer::ConfigError => e
  abort "#{e.message} Change it in .env."
end

begin
  ai_limits = KalavaraStash::AiLimits.new
  categorizer.limits = ai_limits
rescue KalavaraStash::AiLimits::Error => e
  abort e.message
end

begin
  features = KalavaraStash::Features.load(env: ENV)
rescue KalavaraStash::Features::Error => e
  abort e.message
end

# Render sets RENDER_EXTERNAL_URL by itself (https://your-service.onrender.com).
webhook_url = env("WEBHOOK_URL") || env("RENDER_EXTERNAL_URL")

# On your own computer (long polling) the log shows every message; on a server only problems.
begin
  logger = KalavaraStash::Log.build(env("LOG_LEVEL"), default: webhook_url ? "info" : "debug")
rescue KalavaraStash::Log::Error => e
  abort "#{e.message} Change it in .env."
end
if logger.debug?
  logger.info("Log level: debug, every message is shown (set LOG_LEVEL=info in .env for less)")
end

begin
  KalavaraStash::Texts.load(logger: logger)
rescue KalavaraStash::Texts::Error => e
  abort e.message
end
token = env("TELEGRAM_BOT_TOKEN")
last_error = KalavaraStash::LastError.new(path: KalavaraStash::LastError::FILE, logger: logger) # for /ai
categorizer.last_error = last_error
categorizer.logger = logger

# A long-polling request stays open for 20 seconds, so allow a bit more than that.
Telegram::Bot.configure { |config| config.connection_timeout = 30 }
# We only need normal messages and pressed buttons (not edits, reactions and so on).
bot = Telegram::Bot::Client.new(token, allowed_updates: KalavaraStash::MessageHandler::UPDATES)

begin
  users = KalavaraStash::Users.from_settings(ENV, features.tailored_mode?)
rescue KalavaraStash::Users::Error => e
  abort "#{e.message} Change it in .env, or turn tailored_mode off (config/features.yml or TAILORED_MODE)."
end
logger.info("Tailored mode: on") if users.tailored?
logger.warn("ALLOWED_USER_IDS is empty: only /myid will work") unless users.owner_id

begin
  store = KalavaraStash::NotionStore.new(token: env("NOTION_TOKEN"), database_id: env("NOTION_LINKS_DB_ID"),
                                         owner_id: users.owner_id, last_error: last_error)
  store.connect
  items = store.all
  taxonomy = KalavaraStash::Taxonomy.from_items(items)
  users.learn(items)
rescue KalavaraStash::NotionStore::Error => e
  abort "Could not open the Notion database. #{e.message}"
end
logger.info("Connected to Notion: #{taxonomy.size} domains")

# Revisits are optional: without their database the bot only saves links.
if env("NOTION_REVISITS_DB_ID")
  begin
    revisits = KalavaraStash::RevisitStore.new(token: env("NOTION_TOKEN"), links_id: store.data_source_id,
                                                 database_id: env("NOTION_REVISITS_DB_ID"), last_error: last_error)
    revisits.connect
  rescue KalavaraStash::RevisitStore::Error => e
    abort "Could not open the Notion database for revisits. #{e.message}"
  end
end
logger.info("Revisits: #{revisits ? 'on' : 'off (NOTION_REVISITS_DB_ID is empty)'}")

# The Brain is optional too: without its database the bot does not learn.
if env("NOTION_BRAIN_DB_ID")
  begin
    brain_store = KalavaraStash::BrainStore.new(token: env("NOTION_TOKEN"), database_id: env("NOTION_BRAIN_DB_ID"),
                                                other_ids: [store, revisits].compact.map(&:data_source_id), last_error: last_error)
    brain_store.connect
    brain = KalavaraStash::Brain.new(store: brain_store, taxonomy: taxonomy)
    brain.reload
  rescue KalavaraStash::BrainStore::Error => e
    # Saving links works without it, with the built-in prompt.
    brain = nil
    logger.error("Brain: off until the next start, could not open its Notion database. #{e.message}")
  end
  brain&.report&.each { |level, line| logger.public_send(level, line) }
else
  logger.info("Brain: off (NOTION_BRAIN_DB_ID is empty)")
end
logger.info("Test revisit button: on, #{features.test_revisit_minutes} min") if features.test_revisit_button?
logger.info("AI: #{categorizer.name} (#{categorizer.models.join(', ')})")

if features.web_search? && env("TAVILY_API_KEY")
  web_search = KalavaraStash::WebSearch.new(api_key: env("TAVILY_API_KEY"), logger: logger, last_error: last_error)
end
logger.info("Web search: #{if web_search then "on (#{features.web_search_modes.map { |kind, mode| "#{kind}: #{mode}" }.join(', ')})"
                           elsif features.web_search? then 'off (TAVILY_API_KEY is empty)'
                           else 'off (web_search is false)'
                           end}")

features.warnings.each { |warning| logger.warn(warning) }
if features.auto_delete?
  auto_delete = KalavaraStash::AutoDelete.new(api: bot.api, seconds: features.keep_seconds, logger: logger)
  auto_delete.start
end
logger.info("Auto-delete: #{auto_delete ? features.keep_seconds.map { |kind, seconds| "#{kind} #{seconds}s" }.join(', ') : 'off'}")

handler = KalavaraStash::MessageHandler.new(
  api: bot.api,
  store: store,
  taxonomy: taxonomy,
  metadata: KalavaraStash::Metadata.new(youtube_api_key: env("YOUTUBE_API_KEY")),
  categorizer: categorizer,
  users: users,
  logger: logger,
  revisits: revisits,
  brain: brain,
  web_search: web_search,
  web_search_modes: features.web_search_modes,
  last_error: last_error,
  auto_delete: auto_delete,
  ai_limits: ai_limits,
  button_lines: KalavaraStash::ButtonLines.new(path: KalavaraStash::ButtonLines::FILE, logger: logger),
  test_revisit_minutes: (features.test_revisit_minutes if features.test_revisit_button?)
)

handler.publish_commands

if revisits
  KalavaraStash::RevisitScheduler.new(api: bot.api, store: store, revisits: revisits, users: users, logger: logger,
                                       test_revisits: features.test_revisit_button?).start
end

if webhook_url
  KalavaraStash::WebhookServer.new(
    api: bot.api, token: token, public_url: webhook_url,
    port: (env("PORT") || 10_000).to_i, handler: handler, logger: logger
  ).start
else
  begin
    # Telegram refuses long polling while a webhook is set, so remove it first.
    bot.api.delete_webhook
    logger.info("Long polling started. Send the bot a link!")
    bot.listen { |update| handler.handle(update) }
  rescue Telegram::Bot::Exceptions::ResponseError => e
    abort "Telegram rejected TELEGRAM_BOT_TOKEN. Check it in .env." if [401, 404].include?(e.error_code)
    # Telegram had a temporary problem: wait a little and continue.
    logger.error("Telegram error #{e.error_code}, retrying in 5 seconds")
    sleep 5
    retry
  rescue Faraday::Error => e
    logger.error("Cannot reach Telegram (#{e.class}), retrying in 5 seconds")
    sleep 5
    retry
  rescue Interrupt
    logger.info("Stopped")
  end
end
