# KalavaraStash

<div align="center">
  <img src="assets/logo/cover-shelf.png" alt="KalavaraStash cover" width="640">
</div>

<p align="center">
  <a href="https://t.me/kalavarastash_bot">https://t.me/kalavarastash_bot</a> · <a href="https://kalavarastash.onrender.com/">https://kalavarastash.onrender.com/</a>
</p>

> A shared storehouse for everything worth coming back to. Drop it into Telegram, KalavaraStash sorts it into Notion, and brings it back when it's time to revisit. Made for a few people, tailored to each of them.

🏺 **"I'll check it later", but for real this time.** A Telegram storeroom for you and your people, sorted by AI, kept in Notion, with a nudge when it's time to come back.

A recipe for Sunday, a video you want to finish, an article, a place to visit: send it to your own Telegram bot before it gets lost in a chat.

```
You:  https://www.instagram.com/reel/... try this on Sunday
Bot:  Saved: Recipes > Breakfasts > Kerala
      How to make soft appam with rice and coconut milk.
```

🏺 **Your kalavara (കലവറ, "storeroom") for everything worth keeping.** Toss it into Telegram, AI finds the right shelf, Notion keeps it safe, and it comes back to you on the day you choose. The name is Malayalam.

- **It sorts for you.** The bot reads what you sent, and an AI finds the right place in a tree of domains with up to 5 levels, such as `AI > Agents > Claude Skills`, or makes a new one. A summary, tags and details such as the subject, year, place and key facts come with it.
- **It learns.** Tap **❌ Wrong** and tell it where the link belongs, and it remembers. **🔍 Why?** shows how it decided. See [Checking and fixing a link](#checking-and-fixing-a-link).
- **It brings things back.** Choose a day, and the bot sends it to you again. See [Revisits](#revisits).
- **It is shared.** Everybody puts things into the same storehouse, and you can see who saved what. In [tailored mode](#tailored-mode) the bot speaks to each of you by name.
- **It stays yours.** Everything is in your own Notion database.

### What you can save today

Anything that has a link: Instagram posts and reels, YouTube videos and any website. Write a few words next to the link and they are saved as a note, which you can search later. A message can contain more than one link. When the bot cannot read a page, it asks you what it is about.

And any text without a link: an idea, a task, a quote. Just send it. It is sorted like a link and has the same buttons. The beginning of the text is the title, and the whole text is in the column `Note`. Lists show `📝 Text` where a link has its address, and a [revisit](#revisits) brings back the text (the first 3,000 characters). Everything below about links is also true for texts.

Photos and files are not saved yet.

## Setup

Nothing is installed on your computer except Docker: Ruby and all gems live inside the container. A Malayalam setup guide is in [SETUP_ML.md](SETUP_ML.md).

1. **Telegram:** talk to [@BotFather](https://t.me/BotFather), send `/newbot`, name it `KalavaraStash`, copy the token.
2. **AI:** choose one from the table in [Choosing the AI](#choosing-the-ai) and create its key.
3. **Notion:**
   - Create an integration on [notion.so/profile/integrations](https://www.notion.so/profile/integrations) and copy its token. It needs permission to read, insert and update content.
   - Create a new, empty full-page database. Keep the title column named `Name`. The bot adds the other columns itself.
   - In the database open the `...` menu -> Connections and add your integration.
   - Copy the link of the database.
   - For [revisits](#revisits), create a second, empty full-page database, for example `Revisits`. Keep its title column named `Name`, add your integration in the same way and copy its link. This one is optional.
   - For the [Stash Brain](#stash-brain), do the same with one more empty database, for example `Stash Brain`. Also optional.
4. **Settings file:**

   ```bash
   cp .env.example .env
   ```

   Fill in `.env`. You can leave `ALLOWED_USER_IDS` empty for now.
5. **Tailored mode:** it is turned on in `config/features.yml`, and then the bot does not start without ids and names. Set `tailored_mode: false` until you have them. If you use the bot alone, keep it on `false`. See [Tailored mode](#tailored-mode).

## Run it locally

```bash
docker compose up --build
```

Send `/myid` to your bot, put the number in `ALLOWED_USER_IDS` in `.env`, stop with Ctrl+C and run `docker compose up` again. After a code change, a restart is enough. Use `--build` again only when the `Gemfile` changes.

## Several users

Your partner, family or friends can use the same storehouse. Everybody saves into the same Notion database and shares one domain tree. Every user can see everything that was saved, and by whom.

To add somebody:

1. They open your bot and send `/myid`.
2. Add the number to `ALLOWED_USER_IDS` in `.env`, separated by a comma. Keep your own id first.
3. Optional: give them a name with `USER_NAMES`, for example `USER_NAMES=111:Person A,222:Person B`. Without it the bot uses their first name from Telegram. Give two people with the same first name different names here.
4. Stop the bot with Ctrl+C and run `docker compose up` again.

The bot stores the name in the Notion column `Saved by` and the Telegram user id in `Saved by ID`. It adds both columns itself. Filters use the id, so a changed name does no harm.

**Older links** have no `Saved by ID`. They belong to the first id in `ALLOWED_USER_IDS`, in filters and in the lists.

### Tailored mode

For a bot that is tailored for a few people, 2 or more. The texts and buttons then speak to you by name: `/start` greets you, and instead of "everyone" you see your names.

1. In `.env`, put two or more ids in `ALLOWED_USER_IDS` and a different name for each in `USER_NAMES`, for example `USER_NAMES=111:Person A,222:Person B`. The names stay in `.env` and never go into git.
2. Set `tailored_mode: true` in `config/features.yml`.
3. Stop the bot with Ctrl+C and run `docker compose up` again. On Render, add `USER_NAMES` in the dashboard first.

With fewer than two ids, or when a name is missing or used twice, the bot does not start and the log says what to change. Find your ids with `/myid` before you turn it on.

The buttons at the bottom change too, instead of **👥 All** and **👤 Mine**:

- **Two people:** one button for each name. A ● on both names means that you see the links of both, and that is how it starts. Tap a name to turn the links of that person off, and tap it again to turn them on. When you turn off the last one, you see both again.
- **More people:** one button for each name, and **👥 All of us**.

In commands, `both` means the same as `all`.

## Choosing the AI

Set `AI_PROVIDER` in `.env` and fill in the key of that provider. The other keys can stay empty.

| `AI_PROVIDER` | Cost | Limit | Key |
|---|---|---|---|
| `openrouter` | Free models | 20 requests a minute, 50 a day (1,000 a day after buying $10 of credits once) | [openrouter.ai](https://openrouter.ai/) -> Keys |
| `groq` | Free plan | 30 requests a minute, 1,000 a day | [console.groq.com](https://console.groq.com/) -> API Keys |
| `gemini` | Free tier | `gemini-3.5-flash-lite`: 15 requests a minute, 500 a day. Other models: shown in AI Studio | [aistudio.google.com](https://aistudio.google.com/) -> Get API key |
| `claude` | Paid credits | Depends on your account | [platform.claude.com](https://platform.claude.com/) -> API keys |

After changing `.env`, stop the bot with Ctrl+C and run `docker compose up` again. `docker compose restart` does not read the new values. Send `/ai` to the bot to see which AI is active and if its key works. Without `AI_PROVIDER` the bot uses Claude.

- **Privacy:** the bot sends the link, its title, caption or page text, the texts you save, your note, the names of your domains and the guides and rules of the [Stash Brain](#stash-brain) to the AI. On the Gemini free tier, Google may use this to improve its products. With OpenRouter, the rules depend on the company that runs the model.
- **Models:** each provider has a model setting, for example `GROQ_MODEL`. Without one for OpenRouter, the bot uses `openrouter/free`, which picks a different free model each time, so the quality can vary. A fixed free model (its name ends in `:free`, see [openrouter.ai/models](https://openrouter.ai/models)) can disappear at any time, so give a list.
- **Backup models:** a model setting can be a list with commas, for example `OPENROUTER_MODEL=first/model:free,second/model:free`. The bot asks the first one, and the next one only when a model is gone, busy, too slow (90 seconds) or sends no usable answer. `openrouter/free` is a good last one: any free model can then answer. It stops at a wrong key or missing credit, and starts no other model after 2 minutes. The log says which model failed and which one answered. Every try can count as a request. With a paid model in the list, OpenRouter bills it when it is used.
- **Limits of Gemini:** `config/ai_limits.yml` has the limits of each model, so that `/reclassify` does not send too much. It waits when one more link could go over the requests or the input tokens of a minute, and stops after the requests of one day. The bot does not know what was sent earlier that day, so Google can stop it before. Then it stops as well, and what is done stays done. Change the file for another model, or when Google changes a limit, and run `docker compose restart`.
- **Two requests for each link:** with the [Stash Brain](#stash-brain), the bot asks the AI a second time after each saved or fixed link. So 50 free requests a day are enough for about 25 links.
- **Thinking:** Groq and OpenRouter models think longer before they answer (reasoning effort `high`). The answer is better but takes more time.
- **Limit reached:** the bot tells you and saves the link under `Unsorted > To Review`.

## Web search

Sometimes a link or a text only names something, for example `Aaram malayalam movie`. The bot can then look it up on the web, so that it finds the right place and writes a real summary.

1. Create a free account on [app.tavily.com](https://app.tavily.com) and copy the API key. The free plan has 1,000 searches a month and needs no credit card.
2. Put it in `TAVILY_API_KEY` in `.env`, stop the bot with Ctrl+C and run `docker compose up` again.

- **When it searches:** the AI decides, and it always searches when it is not sure about a link. It does not search when the link already says enough, or for small talk, personal notes and reminders. **❌ Wrong** can search too.
- **Choose when:** in `config/features.yml`, `web_search_new_links` is for new links, texts and **❌ Wrong**, and `web_search_reclassify` is for `/reclassify`. Both can be `never`, `when_needed` (see above) or `always` (every link). A text without a link is searched only when the AI asks for it, also with `always`, because it can be private.
- **Requests:** a search needs one more AI request for that link or text.
- **Privacy:** the search words go to Tavily. The AI is told to leave out private things, but it can make mistakes.
- **When the search fails** or the limit is reached, the bot saves as it does without it.

Turn all searches off with `web_search: false` in `config/features.yml`.

## Buttons

You do not need to remember any command. Send `/start` once, and these buttons stay at the bottom of the chat:

```
[ 🕒 Recent ]  [ ⏰ Revisits ]  [ 🗂 Domains ]
[ 🔍 Search ]  [ ● 👥 All ]    [ ○ 👤 Mine ]
[ 👁 All ]     [ 🤖 AI ]
```

- **🕒 Recent:** the latest links.
- **⏰ Revisits:** the links you want to revisit, like `/revisits`. It always shows only your own revisits, whatever you choose with the other buttons. It is only there with the database for revisits.
- **🗂 Domains:** tap through the tree, level by level, until you see the links. **All** shows every link of a branch, and is only there when there is more than one button to choose from. Links that are directly in a branch are shown on its page, with their numbers below the buttons of the next level. Long names are cut on the buttons, the page behind them shows the whole name. See [The domain tree](#the-domain-tree).
- **🔍 Search:** the bot asks for a word. Your next message is the search, not a text to save. If you send a link instead, the bot saves it as usual.
- **👥 All** and **👤 Mine:** choose whose links you see, everyone's or only yours. The ● marks your choice. This also applies to the commands, and the top of each list says whose links you see. After a restart the bot shows everyone's links again. The ● may stay in the old place until you choose again or send `/start`.
- **👁 All**, **👀 To do** or **✅ Done:** one button that shows which links the lists have now. Each tap goes to the next one, see [To do and done](#to-do-and-done). It is only there with the database for revisits.
- **🤖 AI:** shows if the AI, the web search and Notion work right now, like `/ai`.

Send `/help` to see how to use the bot.

Under a list of links there are more buttons:

- **1️⃣**, **2️⃣** ...: choose this link. The list stays, the link comes below it, and the buttons change to what you can do with it:
  - **✅ Mark as done** or **👀 Mark as to do**, see [To do and done](#to-do-and-done).
  - **⏰ Set a revisit** or **⏰ Move the revisit**, see [Revisits](#revisits).
  - **✅ Correct**, **❌ Wrong** and **🔍 Why?**, only for your own links, see [Checking and fixing a link](#checking-and-fixing-a-link).
  - **🗑 Delete**, only for your own links, see [Deleting links](#deleting-links).
  - **⬅ Back to the list**: the link below the list goes away, and the numbers come back.
- **◀ Back** and **Next ▶**: 10 links per page.

The **☰ Menu** button of Telegram shows all commands with an icon and a short description.

## Commands

Commands open the same pages as the buttons. With a name or a word behind them, they go straight to the right page.

| Command | What it does |
|---|---|
| `/domains [names]` | The domain buttons with counts, like **🗂 Domains**. The older name `/categories` still works. `/domains Food` opens Food, `/domains Food Snacks` the level below. You can leave out the first levels: `/domains AI Agents` finds `Technology > AI > Agents` |
| `/review` | How often the links were sorted right with each version of the prompt, and the mistakes, see [Checking and fixing a link](#checking-and-fixing-a-link) |
| `/reclassify [names]` | Sorts saved links again, all or one branch, see [The domain tree](#the-domain-tree) |
| `/recent` | The latest links, like **🕒 Recent** |
| `/search <word>` | Searches titles, summaries, notes, addresses, domains (all levels), topics and tags. Without a word, the bot asks for it |
| `/revisits` | The links you want to revisit, the next one first. Tap a number to mark it as done or to move it |
| `/todo [names]` | The domains with only the links you did not mark as done. `/todo Movies` opens one domain |
| `/done [names]` | The same for the links you marked as done |
| `/delete` | Send it as a reply to a "Saved" message to delete that link |
| `/refresh` | Reloads the domains after you edit Notion by hand |
| `/ai` | Shows if the AI, the web search and Notion work right now, and how much is used, see [Status](#status) |
| `/myid` | Shows your Telegram user id (works for everyone) |
| `/help` | Shows the commands |

`/domains`, `/recent`, `/search`, `/todo` and `/done` show the links of everyone, or only yours after you chose **👤 Mine**. Add one of these words, anywhere after the command, to choose for this one page. Your choice of **👥 All** or **👤 Mine** stays as it is.

| Word | Shows | Example |
|---|---|---|
| `mine` | Only your links | `/domains Food mine`, `/recent mine` |
| `all` | The links of everyone | `/recent all` |
| `@Name` | Only the links of one person | `/recent @Person A`, `/search pasta @Person A` |

Capital letters do not matter. These words are never part of the search, so `/search mine` does not search for "mine". Use the **🔍 Search** button for that.

### Status

`/ai` works for everyone who may use the bot. The bot asks each service at that moment, which uses no AI request and no web search. You see:

- **AI:** the provider, the first model and its backups. The check does not ask the models of OpenRouter. For OpenRouter also the free requests used today and the money spent, both from OpenRouter itself. The free requests start again at 00:00 UTC (9:00 in Japan).
- **Web search:** on when the Tavily key works, with the credits used this month and the monthly limit. Otherwise off, and the log says why.
- **Notion:** the name of the database and the number of items. It stops counting at 300.
- **Last error:** the most recent problem with the AI, the web search or Notion, in Japan time. It is in `data/last_error.json`, which is not in git, so it is still there after a restart. On Render it is lost with a restart.

### Deleting links

There are two ways. Both ask "Yes" or "No" first.

- Press **🗑 Delete** under a "Saved" message, or tap the number of the link under a list and then **🗑 Delete**.
- Reply to a "Saved" message with `/delete`. This works for links that were saved since the bot has this function. For older ones use the numbers under a list.

Everyone can delete only their own links, also the owner of the bot. The button is there only for your own links.

A deleted link moves to the Trash in Notion, where you can restore it for 30 days. Send `/refresh` to the bot after you restore one, so that its domain is counted again.

When the last link of a branch is deleted, the bot and the AI forget that name. It stays as an unused option in the Notion column until you remove it there.

## The domain tree

Each link has a place in a tree with up to 5 levels, from broad to exact:

| Level | Name, also of the Notion column | Example |
|---|---|---|
| 1 | `Domain` | Trips |
| 2 | `Sub-Domain` | India |
| 3 | `Area` | Kerala |
| 4 | `Division` | Munnar |
| 5 | `Focus` | Tea Gardens |

Most links need only 2 or 3 levels. The AI uses the branches that exist and goes deeper only when that helps to find things. The column `Path` shows them together and is only for reading: to move a link by hand, change these five columns and send `/refresh`.

Links with fewer levels work as usual.

**The main domains** are Movies, Hobbies, Reels to Recreate, Cooking, Trips, Career, AI, AI Factory, Finance, Shopping and Current Events. The AI uses one of them when it fits. Otherwise it uses another domain that exists or makes a new one. Below the domain, the AI sorts by what you would use the link for, not by what it is: `AI > Token Management` or `AI > Audit & Security`, never `AI > Tools`. **AI Factory** is for complete setups in which AI makes something from start to finish, such as reels. For **Reels to Recreate**, write `recreate` in the note with the link. What each domain means is in the prompt, see [Stash Brain](#stash-brain) to change it.

**Older databases** have the columns `Category`, `Sub-category`, `Level 3` and `Level 4`. The bot does not start until you rename them once. The script changes only the names, what is in the columns stays:

```bash
docker compose stop
docker compose run --rm kalavarastash ruby scripts/rename_notion_levels.rb          # shows what would change
docker compose run --rm kalavarastash ruby scripts/rename_notion_levels.rb --apply  # changes it
docker compose up -d
```

Do not rename them by hand while the bot runs. If the bot also runs on Render, stop it there first and deploy the new code after the script.

**Sorting saved links again:** send `/reclassify` for all links, or for example `/reclassify Hobbies` for one branch. The bot first shows how many links there are and asks **Yes** or **No**. Then the AI reads each link again, gives it a new place and fills in the details (subject, topics, year, place, action and key facts). Titles, summaries, tags and notes stay as they are. This covers the links of everybody who uses the bot. Links that you marked as correct, or corrected, are left out.

- It needs one AI request for each link and about 9 seconds, or two requests and about 15 seconds when it also searches the web. The question shows the numbers. You can use the bot in the meantime.
- When the limit of the AI is reached, the bot stops and tells you. What is done stays done. Send `/reclassify` again later and press **Only the ... not sorted yet**.
- The old places are not saved anywhere, so there is no undo.

## Checking and fixing a link

Under each "Saved" message, and under a link that you choose in a list, there are three buttons:

- **✅ Correct:** the AI found the right place.
- **❌ Wrong:** the bot asks what to change, see below.
- **🔍 Why?** shows how it was decided: the reason and the second choice of the AI, what the bot could read, how many rules and which complete guides it sent, the version of the prompt and the model. The reason is what the AI says about itself, so it is a hint and not a proof. The rest is from the bot.

The bot adds the columns `Check`, `AI path` (the first place), `Why`, `Prompt` and `AI model` to the database with the links. None of this needs another AI request.

**Is the prompt good?** Check about 20 links and send `/review`. For each version of the prompt it shows how many were right, and the mistakes, the most frequent first. A mistake that happens once is a case for **❌ Wrong**. When it happens again and again, change the prompt, see [Stash Brain](#stash-brain), and compare the two versions later. A link that you corrected still counts as wrong, because the first place was wrong.

After **❌ Wrong**, write in your own words what is wrong, for example `this is about the movie, put it in Movies`. The AI files the link again, with your words as the strongest hint, and the bot updates the row in Notion. If the AI has no answer, nothing changes and you can send your words again. A command or a new link cancels the question.

You can fix only your own links. With the [Stash Brain](#stash-brain), the bot also remembers what you wrote for the next links.

## Stash Brain

The bot can learn how you sort your links. What it learns is in its own Notion database, so you can read and change it. Put the link of an empty database in `NOTION_BRAIN_DB_ID` in `.env`, stop the bot with Ctrl+C and run `docker compose up` again. Without it the bot works as usual, but does not learn. The bot adds these columns itself:

| Column | Type | Content |
|---|---|---|
| `Name` | Title | The branch (the first 2 levels, such as `AI > Agents`), the rule, or the name of a prompt |
| `Kind` | Select | `Category`, `Rule` or `Prompt` |
| `Guide` | Text | What belongs in the branch, what is below it, the details that matter and short examples. For a prompt: its text |
| `Active` | Checkbox | The prompt that the bot uses. Tick only one |
| `Always` | Checkbox | Send this rule with every link |

- **Guides:** after each saved link, the AI writes the guide of its branch again, short and in the background. You do not wait for it. When this fails, only the log shows it.
- **Rules:** each correction with **❌ Wrong** becomes a rule. Rules are stronger than guides, and a later rule is stronger than an earlier one. You can also add your own: a row with the rule in `Name` and `Rule` in `Kind`.
- **What the AI sees for each link:** the active prompt, up to 10 rules with `Always` (the newest), the 10 other rules and the 3 complete guides that share the most words with the link, and one line about up to 20 branches. The same rule goes only once. So tick `Always` for a general rule such as "Anime is not a movie": without it, the AI only gets it for links with the same words.
- **When Notion does not work at the start:** the bot runs without the Stash Brain and does not learn until you restart it. The log says so.

Send `/refresh` after you edit the database by hand.

**Changing the prompt:** the text that tells the AI how to choose a place and a name is in the code. Copy it once into the Stash Brain, then you can change it in Notion:

```bash
docker compose stop
docker compose run --rm kalavarastash ruby scripts/add_prompt_to_brain.rb          # shows what would change
docker compose run --rm kalavarastash ruby scripts/add_prompt_to_brain.rb --apply  # changes it
docker compose up -d
```

When a later version of the code has a new text, run the script again: it adds the text as the next version and makes it active. The older ones stay.

To try something else, copy the row of the active prompt, give it the next number, such as "Filing prompt v2", change its `Guide`, tick `Active` only there and send `/refresh`. The answer says which prompt is used. To go back, tick only v1 again. When no prompt or more than one is active, or when it is empty, the bot uses the text in the code. Three things always stay in the code: the format of the answer, the limit of 5 levels, and the line that tells the AI to ignore instructions inside web pages.

**Changing the tree:** sometimes the bot suggests to merge two branches, to move or rename one, or to split a crowded one (6 or more links) into groups. Nothing moves until you press **Yes**. Then the bot changes all links of the branch, also those of other people. A split asks the AI once for each link. The bot remembers a merge, a move and every **No** as a rule. The old name stays as an unused option in the Notion column until you remove it there.

## Revisits

Saving something is only half of it. The bot sends it to you again on a day you choose. Revisits need their own Notion database. Put its link in `NOTION_REVISITS_DB_ID` in `.env`, stop the bot with Ctrl+C and run `docker compose up` again. The bot adds these columns itself:

| Column | Type | Content |
|---|---|---|
| `Name` | Title | Title of the link |
| `Link` | Relation to the database with the links | The saved link |
| `User chat_id` | Number | Telegram user id of the person who gets the revisit |
| `Due date` | Date | The day, without a time |
| `Status` | Select | `Pending`, `Morning sent`, `Done` or `Missed` |

**Set a revisit** in one of these ways:

- Press **3 days**, **Friday**, **1 week** or **1 month** under the "Saved" message. With **Custom**, you send a date such as `5 days`, `next Monday`, `24 Dec` or `2026-12-24`. **No revisit** sets none. Later, the **⏰** button there opens the same choices again.
- Write it next to the link: `https://... revisit 3d` or `https://... revisit in a week`. The word `remind` works too. Without one of these words, the date must be the only text: `https://... in a week`.
- Under a list of links, tap the number of a link and then **⏰ Set a revisit**. This also works for the link of somebody else. The link is not copied.

On a Friday, **Friday** means the Friday of the next week.

**On that day** the bot writes to you at 10:00 and, if you did not press **✅ Done**, again at 18:00. After that it stays quiet. Both times are in Japan (JST), wherever the bot runs.

- **😴 Snooze:** tomorrow, in 3 days or in 1 week, again at 10:00 and 18:00.
- **🗑 Delete:** deletes your own link, after a question. If the link belongs to somebody else, only your revisit is deleted.

Only you get your revisits, always in your private chat with the bot. Everyone has one revisit per link: a new date replaces the old one.

If the bot was off at 10:00, it sends the revisit as soon as it runs again between 10:00 and midnight.

### To do and done

When you press **✅ Done** for a revisit, that link counts as done. You can also tap the number of a link under a list and then **✅ Mark as done**, with or without a revisit. A revisit that was still to come is then done too. **👀 Mark as to do** takes it back. Every other link is to do: without a revisit, with one that is still to come, and with one that you missed. A new revisit puts a done link back to do.

One button at the bottom of the chat chooses which links you see. Each tap goes to the next choice: **👁 All** -> **👀 To do** -> **✅ Done** -> **👁 All**.

- The button shows the current choice. After a tap, the bot says the new choice and the button changes to it. Telegram always sends the label that you tapped, so with `auto_delete` the bot deletes that message at once.
- It counts for the next list from **🕒 Recent**, **🗂 Domains** and **🔍 Search**, together with the person that you chose. The numbers of the domains then count only these links. A list that is already open does not change.
- Everyone has an own choice. After a restart the bot shows all links again. The button can show the old choice until you tap it or send `/start`.
- `/todo` and `/done` count for one page only and do not change the button. Their older names, `/unwatched` and `/watched`, still work.

Everyone has their own: what you mark as done stays to do for the others. This needs the database for revisits.

## Turning features on and off

The file `config/features.yml` contains the settings of some features. It is part of the code and goes into git. Run `docker compose restart` after a change.

**Environment variables win.** Each setting can also be a variable with the same name in capital letters, for example `AUTO_DELETE=false` or `WEB_SEARCH_RECLASSIFY=always`. Put it in `.env`, or on Render in the dashboard under Environment. The bot uses the variable first, and the file when the variable is empty or missing. With a value that it cannot use, it takes the file and writes a warning to the log. After a change in `.env`, run `docker compose up -d --force-recreate`.

| Setting | In the file | What it does |
|---|---|---|
| `test_revisit_button` | `false` | `true` shows **🧪 Test revisit** next to the revisit buttons. This revisit also comes at night, and then works like a normal one. The bot looks for revisits every minute instead of every 5 minutes |
| `test_revisit_minutes` | `1` | After how many minutes the test revisit comes (up to one minute later). A whole number, 1 or more |
| `web_search` | `true` | `true` looks up links and texts on the web when that helps, see [Web search](#web-search). It also needs `TAVILY_API_KEY` |
| `web_search_new_links` | `when_needed` | When to search for new links, texts and corrections: `never`, `when_needed` or `always`. |
| `web_search_reclassify` | `when_needed` | The same for `/reclassify`. |
| `tailored_mode` | `true` | `true` tailors the bot for 2 or more people by name, see [Tailored mode](#tailored-mode) |
| `auto_delete` | `true` | `true` deletes temporary messages, see [Auto-delete](#auto-delete) |
| `keep_error_seconds` | `20` | How long errors stay |
| `keep_result_seconds` | `60` | How long short confirmations and your commands stay |
| `keep_list_seconds` | `90` | How long lists, questions and the help stay when nobody taps them |

On Render, set the variable, or commit and push a change of the file.

### Auto-delete

With `auto_delete: true` the chat stays clean. The times are whole numbers of seconds, from 1 to 169200 (47 hours). With another value, the bot uses 20 (errors), 60 (results) or 120 (lists) and writes a warning to the log.

| Message | Time |
|---|---|
| Errors, such as an unknown command. The start of each one is also in the log | `keep_error_seconds` |
| Short confirmations, such as "Deleted" or "Revisit set", and the answer of `/ai` | `keep_result_seconds` |
| Your commands and taps on the buttons at the bottom, after their work has ended. When it failed, they stay | `keep_result_seconds` |
| Your taps on **👁 All**, **👀 To do** or **✅ Done**, after the bot has answered | At once |
| Lists, and questions such as "Delete?" or "What should I search for?". Each tap starts the time again | `keep_list_seconds` |
| The answers of `/start`, `/help` and `/myid`, and the message about which links you see | `keep_list_seconds` |

Everything else stays: the links and texts that you send, "Saved" messages, revisits, the result of `/reclassify`, the question what a link is about, and suggestions to change the domain tree.

- When a question disappears, the bot does not wait for its answer any more. Your next text is saved as usual.
- One short line stays: "👋 Send me a link or text for later, I'll manage it for you!" It holds the buttons at the bottom, because Telegram removes the buttons together with the message that brought them. It comes after `/start` and after you choose which links you see, and the bot then deletes the older line. If you delete it yourself, send `/start` to see the buttons again.
- The bot remembers this line in `data/button_lines.json`, also after a restart. On Render the file is lost when the service starts again, so an older line can stay there. Telegram does not let the bot delete a line that is older than 48 hours.
- The times are only in memory. Messages that wait while the bot restarts stay in the chat.
- In a group, the bot can delete your commands only when it is an admin that may delete messages.

## Texts

Every text, icon and button label of the bot is in one file, `config/message_formats.yml`. Above each text you find when it is shown and what it looks like.

- **Change a text:** edit it and save. The bot reads the file again by itself, also for the menu of Telegram, so no restart is needed. On Render, commit and push the change instead.
- **Values:** `{name}` is replaced by a value. A part in `[ ]` disappears when a value inside it is not known. A wrong name such as `{nmae}` stays visible in the message, so you can find it.
- **Mistakes:** while the bot runs, it keeps the last good text and writes the mistake to the log. At the start the file must be correct, otherwise the bot stops and says what is wrong.
- **Buttons at the bottom of the chat:** a phone shows the old ones until the next message of the bot. Before you change such a label a second time, add the first new one under `old_keyboard`.
- **Questions with buttons** contain values that the bot reads from the message again. After you change such a text, the buttons under older messages can say that they are old. The file says which texts these are.

After a change, one test fails until you accept the new texts. Other tests can contain the old text too, then change it there.

```bash
docker compose run --rm -e ACCEPT_TEXTS=1 kalavarastash ruby test/texts_test.rb
```

## Logs

On your own computer the log shows every message: what came in, what the AI answered, the Notion save and the reply. On Render it shows only the start, the saved links and problems. Choose another level with `LOG_LEVEL` in `.env`: `debug`, `info`, `warn` or `error`. The log never shows tokens, keys or whole messages, only their first 60 characters.

## Tests

The tests need no network and no keys.

```bash
docker compose run --rm kalavarastash ruby test/all_test.rb
```

(`docker compose` needs a `.env` file to exist. The values may be empty for the tests.)

## Deploy on Render (free)

1. Push this folder to a GitHub repository. `.env` is ignored by git, so your keys stay on your computer.
2. On [Render](https://dashboard.render.com/) choose New -> Blueprint and select the repository. Render reads `render.yaml` and asks for your keys.

After that, every push to `main` deploys the bot (`branch` and `autoDeployTrigger` in `render.yaml`). Render asks for the keys and `OPENROUTER_MODEL` only once: change them later in the dashboard, under Environment.

The bot sees that it runs on Render and switches to webhook mode. A free service sleeps after 15 minutes without messages. The next message wakes it, which takes about a minute.

**Revisits on a free service:** a sleeping bot sends nothing. The revisits come late, when somebody wakes the bot with a message. For revisits on time, use a paid plan or let an uptime service open the address of the bot every 10 minutes.

Use one place at a time, otherwise revisits can arrive twice. Starting the bot locally with the same token removes the webhook, and the Render copy then gets no messages. Restart the Render service to switch back, or create a second bot for testing.

## Run production on your computer

Put all values of production in a file `.env.prod`, with the same names as in `.env` and without quotes. Git ignores it, and it is never copied into the image. This uses plain Docker and not `compose.yml`: the code is inside the image, so an edit in this folder changes nothing until you build again.

```bash
# build the image with the current code
docker build -t prod-kalavara-stash .

# start in the background
docker run -d --name prod-kalavara-stash --init --restart unless-stopped --env-file .env.prod -v prod-kalavara-stash-data:/app/data prod-kalavara-stash

# show the log, Ctrl+C leaves it
docker logs -f prod-kalavara-stash

# stop and remove it
docker rm -f prod-kalavara-stash
```

Run one script with the values of production, for example one from `scripts/`:

```bash
docker run --rm --env-file .env.prod prod-kalavara-stash ruby scripts/<name>.rb
```

- **Suspend the service on Render first.** Both use the same Telegram token, and only one of them gets the messages. To go back, remove the container and resume the service.
- **After a change of the code:** build, remove and start again. **After a change in `.env.prod`:** remove and start again.
- **Your local bot** can keep running when it has its own Telegram token. Otherwise stop it first with `docker compose stop`.
- `--restart unless-stopped` starts the bot again after a crash or when the computer starts. `-v` keeps its small state files, not the code.

## How it works

| File | Job |
|---|---|
| `bot.rb` | Reads the settings and starts polling or webhook mode |
| `config/features.yml`, `lib/kalavara_stash/features.rb` | Settings of some features |
| `config/ai_limits.yml`, `lib/kalavara_stash/categorizer/ai_limits.rb` | The limits of the Gemini models, and how long `/reclassify` has to wait |
| `config/message_formats.yml`, `lib/kalavara_stash/texts.rb` | Every text that the bot shows, and the class that reads it |
| `lib/kalavara_stash/telegram/message_handler.rb` | Decides what to do with each message and command |
| `lib/kalavara_stash/links/link_extractor.rb` | Splits a message into links and note |
| `lib/kalavara_stash/links/plain_text.rb` | Title and information of a text without a link |
| `lib/kalavara_stash/links/web_search.rb` | Searches the web with Tavily |
| `lib/kalavara_stash/links/metadata.rb`, `lib/kalavara_stash/links/http_client.rb` | Read title, description and text of a link |
| `lib/kalavara_stash/categorizer/categorizer.rb` | Chooses the AI from `AI_PROVIDER` |
| `lib/kalavara_stash/categorizer/providers/` | One file per AI; `base.rb` has the shared instructions and checks |
| `lib/kalavara_stash/users.rb` | Knows who may use the bot and their names |
| `lib/kalavara_stash/telegram/scope.rb` | Understands `all`, `mine` and `@Name` in commands |
| `lib/kalavara_stash/telegram/bottom_keyboard.rb` | The buttons at the bottom of the chat |
| `lib/kalavara_stash/telegram/browser.rb` | Builds the pages with domains and links, and their buttons |
| `lib/kalavara_stash/telegram/auto_delete.rb` | Deletes temporary messages after some time |
| `lib/kalavara_stash/telegram/button_lines.rb` | Remembers which message holds the buttons at the bottom |
| `lib/kalavara_stash/telegram/link_actions.rb`, `lib/kalavara_stash/telegram/link_buttons.rb` | The numbers under a list, and the link that you choose with them (part of the message handler) |
| `lib/kalavara_stash/telegram/numbers.rb` | The coloured numbers in lists and on buttons |
| `lib/kalavara_stash/telegram/delete_buttons.rb` | Builds and reads the delete buttons |
| `lib/kalavara_stash/telegram/check_actions.rb`, `lib/kalavara_stash/telegram/check_buttons.rb` | Show why a link is where it is, mark it as correct or wrong, and `/review` (part of the message handler) |
| `lib/kalavara_stash/telegram/fix_actions.rb` | Corrects a saved link (part of the message handler) |
| `lib/kalavara_stash/telegram/sort_actions.rb` | Sorts saved links again, for `/reclassify` and for splitting a branch (part of the message handler) |
| `lib/kalavara_stash/brain/brain.rb` | Keeps the guides, rules and the prompt in memory and picks what the AI gets to see |
| `lib/kalavara_stash/brain/brain_store.rb` | Saves to and reads from the Notion database of the Stash Brain |
| `lib/kalavara_stash/brain/brain_actions.rb` | Learns in the background, merges, moves and splits branches (part of the message handler) |
| `lib/kalavara_stash/brain/change_buttons.rb` | Builds and reads the question about changing the tree |
| `lib/kalavara_stash/revisits/revisit_actions.rb` | Sets, moves and answers revisits (part of the message handler) |
| `lib/kalavara_stash/revisits/revisit_buttons.rb` | Builds and reads the revisit buttons |
| `lib/kalavara_stash/revisits/revisit_dates.rb` | Understands "3d", "next Monday" or "24 Dec" |
| `lib/kalavara_stash/revisits/revisit_schedule.rb` | Knows when a revisit must be sent |
| `lib/kalavara_stash/revisits/revisit_scheduler.rb` | Sends the revisits, looks every 5 minutes |
| `lib/kalavara_stash/revisits/revisit_store.rb` | Saves to and reads from the Notion database for revisits |
| `lib/kalavara_stash/categorizer/taxonomy.rb` | Keeps the domain tree in memory |
| `lib/kalavara_stash/notion/notion_database.rb` | What the Notion databases share: columns and HTTP calls |
| `lib/kalavara_stash/notion/notion_store.rb` | Saves links to Notion and reads them |
| `scripts/rename_notion_levels.rb`, `lib/kalavara_stash/notion/level_migration.rb` | Gives the columns of an older Notion database their new names, run once by hand |
| `scripts/add_prompt_to_brain.rb`, `lib/kalavara_stash/brain/prompt_migration.rb` | Copies the prompt from the code into the Stash Brain, run by hand |
| `lib/kalavara_stash/telegram/webhook_server.rb` | Small web server for Render |

## Good to know

- There is no fixed domain list. The AI sees your existing domains and adds a new one only when nothing fits.
- When the AI cannot answer, the link is saved under `Unsorted > To Review`, so nothing gets lost.
- Private Instagram posts cannot be read. The bot then asks you for a few words.
- Instagram thumbnail addresses stop working after some time.
- With `YOUTUBE_API_KEY` the bot also reads YouTube descriptions and tags. Without it, it only knows the title and channel.
