# KalavaraStash

A personal Telegram bot that saves and sorts your links. *Kalavara* (കലവറ) is Malayalam for "store room".

Send a link (Instagram, YouTube or any website) to your own Telegram bot. The bot reads what the link is about, an AI picks a category and sub-category, and the link is saved in a Notion database.

```
You:  https://www.instagram.com/reel/... try this on Sunday
Bot:  Saved: Recipes > Breakfast Dishes
      How to make soft appam with rice and coconut milk.
```

Nothing is installed on your computer except Docker: Ruby and all gems live inside the container. A Malayalam setup guide is in [SETUP_ML.md](SETUP_ML.md).

## Setup

1. **Telegram:** talk to [@BotFather](https://t.me/BotFather), send `/newbot`, name it `KalavaraStash`, copy the token.
2. **AI:** choose one from the table in [Choosing the AI](#choosing-the-ai) and create its key.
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

## Several users

Friends and family can use the same bot. Everybody saves into the same Notion database and shares one category tree. Every user can see all saved links and who saved them.

To add somebody:

1. They open your bot and send `/myid`.
2. Add the number to `ALLOWED_USER_IDS` in `.env`, separated by a comma. Keep your own id first.
3. Optional: give them a name with `USER_NAMES`, for example `USER_NAMES=123456:Prasad,789012:Vamer`. Without it the bot uses their first name from Telegram. Give two people with the same first name different names here.
4. Stop the bot with Ctrl+C and run `docker compose up` again.

The bot stores the name in the Notion column `Saved by` and the Telegram user id in `Saved by ID`. It adds both columns itself. Filters use the id, so a changed name does no harm.

**Older links** have no `Saved by ID`. They belong to the first id in `ALLOWED_USER_IDS`, in filters and in the lists.

## Choosing the AI

Set `AI_PROVIDER` in `.env` and fill in the key of that provider. The other keys can stay empty.

| `AI_PROVIDER` | Cost | Limit | Key |
|---|---|---|---|
| `openrouter` | Free models | 20 requests a minute, 50 a day (1,000 a day after buying $10 of credits once) | [openrouter.ai](https://openrouter.ai/) -> Keys |
| `groq` | Free plan | 30 requests a minute, 1,000 a day | [console.groq.com](https://console.groq.com/) -> API Keys |
| `gemini` | Free tier | Shown in AI Studio | [aistudio.google.com](https://aistudio.google.com/) -> Get API key |
| `claude` | Paid credits | Depends on your account | [platform.claude.com](https://platform.claude.com/) -> API keys |

After changing `.env`, stop the bot with Ctrl+C and run `docker compose up` again. `docker compose restart` does not read the new values. Send `/ai` to the bot to see which AI is active. Without `AI_PROVIDER` the bot uses Claude.

- **Privacy:** the bot sends the link, its title, caption or page text, your note and your category names to the AI. On the Gemini free tier, Google may use this to improve its products. With OpenRouter, the rules depend on the company that runs the model.
- **Models:** each provider has a model setting, for example `GROQ_MODEL`. The default `openrouter/free` picks a different free model each time, so the quality can vary. A fixed free model (its name ends in `:free`, see [openrouter.ai/models](https://openrouter.ai/models)) can disappear at any time.
- **Limit reached:** the bot tells you and saves the link under `Unsorted > To Review`.

## Buttons

You do not need to remember any command. Send `/start` once, and these buttons stay at the bottom of the chat:

```
[ 🕒 Recent ]  [ 🗂 Categories ]  [ 🔍 Search ]
[ ● 👥 All ]   [ ○ 👤 Mine ]      [ ❓ Help ]
```

- **🕒 Recent:** the latest links.
- **🗂 Categories:** tap a category, then a sub-category, and you see its links.
- **🔍 Search:** the bot asks for a word. Your next message is the search. If you send a link instead, the bot saves it as usual.
- **👥 All** and **👤 Mine:** choose whose links you see, everyone's or only yours. The ● marks your choice. This also applies to the commands, and the top of each list says whose links you see. After a restart the bot shows everyone's links again. The ● may stay in the old place until the bot's next message.

Under a list of links there are more buttons:

- **👥 All** and the names: show the links of one person. They appear when more than one person uses the bot.
- **🗑 1**, **🗑 2** ...: delete your own links, see [Deleting links](#deleting-links).
- **◀ Back** and **Next ▶**: 10 links per page.

The **☰ Menu** button of Telegram shows all commands with a short description.

## Commands

Commands open the same pages as the buttons. With a name or a word behind them, they go straight to the right page.

| Command | What it does |
|---|---|
| `/categories [Category] [Sub-category]` | The category buttons with counts, like **🗂 Categories**. `/categories Food` shows the sub-categories of Food, `/categories Food Snacks` shows the links |
| `/recent` | The latest links, like **🕒 Recent** |
| `/search <word>` | Searches titles, summaries, notes and addresses. Without a word, the bot asks for it |
| `/delete` | Send it as a reply to a "Saved" message to delete that link |
| `/who` | Names of the people who can use the bot |
| `/refresh` | Reloads the categories after you edit Notion by hand |
| `/ai` | Shows which AI and model sort your links |
| `/myid` | Shows your Telegram user id (works for everyone) |
| `/help` | Shows the commands |

`/categories`, `/recent` and `/search` show the links of everyone, or only yours after you chose **👤 Mine**. Add one of these words, anywhere after the command, to choose for this one page. Your choice of **👥 All** or **👤 Mine** stays as it is.

| Word | Shows | Example |
|---|---|---|
| `mine` | Only your links | `/categories Food mine`, `/recent mine` |
| `all` | The links of everyone | `/recent all` |
| `@Name` | Only the links of one person | `/recent @Vamer`, `/search pasta @Vamer` |

Capital letters do not matter. These words are never part of the search, so `/search mine` does not search for "mine". Use the **🔍 Search** button for that.

### Deleting links

There are two ways. Both ask "Yes" or "No" first.

- Press **🗑 Delete** under a "Saved" message, or **🗑 1**, **🗑 2** ... under every list of links. The numbers are the numbers in the list.
- Reply to a "Saved" message with `/delete`. This works for links that were saved since the bot has this function. For older ones use the buttons under a list.

Everyone can delete only their own links, also the owner of the bot. Lists show buttons only for your own links.

A deleted link moves to the Trash in Notion, where you can restore it for 30 days. Send `/refresh` to the bot after you restore one, so that its category is counted again.

When the last link of a category or sub-category is deleted, the bot and the AI forget that name. It stays as an unused option in the Notion column until you remove it there.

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
| `lib/kalavara_stash/categorizer.rb` | Chooses the AI from `AI_PROVIDER` |
| `lib/kalavara_stash/categorizer/` | One file per AI; `base.rb` has the shared instructions and checks |
| `lib/kalavara_stash/users.rb` | Knows who may use the bot and their names |
| `lib/kalavara_stash/scope.rb` | Understands `all`, `mine` and `@Name` in commands |
| `lib/kalavara_stash/bottom_keyboard.rb` | The buttons at the bottom of the chat |
| `lib/kalavara_stash/browser.rb` | Builds the pages with categories and links, and their buttons |
| `lib/kalavara_stash/delete_buttons.rb` | Builds and reads the delete buttons |
| `lib/kalavara_stash/taxonomy.rb` | Keeps the category tree in memory |
| `lib/kalavara_stash/notion_store.rb` | Saves to and reads from Notion |
| `lib/kalavara_stash/webhook_server.rb` | Small web server for Render |

## Good to know

- There is no fixed category list. The AI sees your existing categories and adds a new one only when nothing fits.
- When the AI cannot answer, the link is saved under `Unsorted > To Review`, so nothing gets lost.
- Private Instagram posts cannot be read. The bot then asks you for a few words.
- Instagram thumbnail addresses stop working after some time.
- With `YOUTUBE_API_KEY` the bot also reads YouTube descriptions and tags. Without it, it only knows the title and channel.
