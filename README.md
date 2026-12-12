# KalavaraStash

A personal Telegram bot that saves and sorts your links. *Kalavara* (കലവറ) is Malayalam for "store room".

Send a link (Instagram, YouTube or any website) to your own Telegram bot. The bot reads what the link is about, Claude picks a category and sub-category, and the link is saved in a Notion database.

```
You:  https://www.instagram.com/reel/... try this on Sunday
Bot:  Saved: Recipes > Breakfast Dishes
      How to make soft appam with rice and coconut milk.
```

Nothing is installed on your computer except Docker: Ruby and all gems live inside the container. A Malayalam setup guide is in [SETUP_ML.md](SETUP_ML.md).

## Setup

1. **Telegram:** talk to [@BotFather](https://t.me/BotFather), send `/newbot`, name it `KalavaraStash`, copy the token.
2. **Claude:** create an API key on [platform.claude.com](https://platform.claude.com/).
3. **Notion:**
   - Create an integration on [notion.so/profile/integrations](https://www.notion.so/profile/integrations) and copy its token. It needs permission to read, insert and update content.
   - Create a new, empty full-page database. Keep the title column named `Name`. The bot adds the other columns itself.
   - In the database open the `...` menu -> Connections and add your integration.
   - Copy the link of the database.
4. **Settings file:**

   ```bash
   cp .env.example .env
   ```

   Fill in `.env`. You can leave `ALLOWED_USER_IDS` empty for now.

## Run it locally

```bash
docker compose up --build
```

Send `/myid` to your bot, put the number in `ALLOWED_USER_IDS` in `.env`, stop with Ctrl+C and run `docker compose up` again. After a code change, a restart is enough. Use `--build` again only when the `Gemfile` changes.

## Commands

| Command | What it does |
|---|---|
| `/categories` | All categories and sub-categories with counts |
| `/list <Category> [Sub-category]` | Latest 10 links of a category |
| `/recent` | Latest 10 links |
| `/search <word>` | Searches titles, summaries, notes and addresses |
| `/refresh` | Reloads the categories after you edit Notion by hand |
| `/myid` | Shows your Telegram user id (works for everyone) |
| `/help` | Shows the commands |

## Tests

The tests need no network and no keys.

```bash
docker compose run --rm kalavarastash ruby test/all_test.rb
```

(`docker compose` needs a `.env` file to exist. The values may be empty for the tests.)

## Deploy on Render (free)

1. Push this folder to a GitHub repository. `.env` is ignored by git, so your keys stay on your computer.
2. On [Render](https://dashboard.render.com/) choose New -> Blueprint and select the repository. Render reads `render.yaml` and asks for your keys.

The bot sees that it runs on Render and switches to webhook mode. A free service sleeps after 15 minutes without messages. The next message wakes it, which takes about a minute.

Use one place at a time: starting the bot locally with the same token removes the webhook, and the Render copy then gets no messages. Restart the Render service to switch back, or create a second bot for testing.

## How it works

| File | Job |
|---|---|
| `bot.rb` | Reads the settings and starts polling or webhook mode |
| `lib/kalavara_stash/message_handler.rb` | Decides what to do with each message and command |
| `lib/kalavara_stash/link_extractor.rb` | Splits a message into links and note |
| `lib/kalavara_stash/metadata.rb`, `lib/kalavara_stash/http_client.rb` | Read title, description and text of a link |
| `lib/kalavara_stash/claude_classifier.rb` | Asks Claude for the category |
| `lib/kalavara_stash/taxonomy.rb` | Keeps the category tree in memory |
| `lib/kalavara_stash/notion_store.rb` | Saves to and reads from Notion |
| `lib/kalavara_stash/webhook_server.rb` | Small web server for Render |

## Good to know

- There is no fixed category list. Claude sees your existing categories and adds a new one only when nothing fits.
- When Claude cannot answer, the link is saved under `Unsorted > To Review`, so nothing gets lost.
- Private Instagram posts cannot be read. The bot then asks you for a few words.
- Instagram thumbnail addresses stop working after some time.
- With `YOUTUBE_API_KEY` the bot also reads YouTube descriptions and tags. Without it, it only knows the title and channel.
