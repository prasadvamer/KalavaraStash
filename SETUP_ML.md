# KalavaraStash: Setup guide (മലയാളം)

Telegram-ൽ ഒരു link അയച്ചാൽ അത് എന്തിനെക്കുറിച്ചാണെന്ന് മനസ്സിലാക്കി, category കണ്ടെത്തി, Notion-ൽ save ചെയ്യുന്ന bot ആണ് KalavaraStash.

നിങ്ങളുടെ computer-ൽ Docker മാത്രം മതി. Ruby-യും gems-ഉം Docker container-ന്റെ ഉള്ളിലാണ് പ്രവർത്തിക്കുന്നത്, computer-ൽ install ചെയ്യുന്നില്ല.

## 1. Telegram bot ഉണ്ടാക്കുക

1. Telegram-ൽ [@BotFather](https://t.me/BotFather) തുറന്ന് `/newbot` അയയ്ക്കുക.
2. Bot-ന് `KalavaraStash` എന്ന പേരും ഒരു username-ഉം കൊടുക്കുക. Username `bot` എന്ന് അവസാനിക്കണം.
3. BotFather തരുന്ന token copy ചെയ്യുക. ഇതാണ് `TELEGRAM_BOT_TOKEN`.

ഈ token ആർക്കും കൊടുക്കരുത്. ഇത് കിട്ടുന്നവർക്ക് നിങ്ങളുടെ bot നിയന്ത്രിക്കാൻ കഴിയും.

## 2. Claude API key എടുക്കുക

1. [platform.claude.com](https://platform.claude.com/) തുറന്ന് login ചെയ്യുക.
2. API keys എന്ന ഭാഗത്ത് പുതിയ key ഉണ്ടാക്കി copy ചെയ്യുക. ഇതാണ് `ANTHROPIC_API_KEY`.
3. API ഉപയോഗിക്കാൻ account-ൽ credit വേണം. അത് Billing എന്ന ഭാഗത്ത് ചേർക്കാം.

Claude-ന്റെ chat subscription-ഉം API-യും വേറെയാണ്. API-ക്ക് പ്രത്യേകം പണം അടയ്ക്കണം.

## 3. Notion തയ്യാറാക്കുക

1. [notion.so/profile/integrations](https://www.notion.so/profile/integrations) തുറന്ന് പുതിയ integration ഉണ്ടാക്കുക. Read, insert, update എന്നീ permissions വേണം.
2. അതിന്റെ token copy ചെയ്യുക. ഇതാണ് `NOTION_TOKEN`.
3. Notion-ൽ പുതിയ ഒരു full-page database ഉണ്ടാക്കുക. ആദ്യത്തെ column-ന്റെ പേര് `Name` എന്നു തന്നെ ആയിരിക്കണം. ബാക്കി columns bot തനിയെ ചേർക്കും.
4. Database-ന്റെ മുകളിൽ വലതുവശത്തുള്ള `...` menu തുറന്ന് Connections-ൽ നിങ്ങളുടെ integration ചേർക്കുക. **ഇത് മറന്നാൽ bot-ന് database കാണാൻ കഴിയില്ല.**
5. Database-ന്റെ link copy ചെയ്യുക. ഇതാണ് `NOTION_DATABASE_ID`. മുഴുവൻ link-ഉം അങ്ങനെ തന്നെ കൊടുക്കാം.

## 4. `.env` file പൂരിപ്പിക്കുക

Project folder-ൽ terminal തുറന്ന് ഇത് run ചെയ്യുക:

```bash
cp .env.example .env
```

IDE-യിൽ `.env` തുറന്ന് മുകളിൽ copy ചെയ്ത നാല് values ചേർക്കുക. `=` ചിഹ്നത്തിന്റെ ഇരുവശത്തും space പാടില്ല, quotes-ഉം വേണ്ട. `ALLOWED_USER_IDS` ഇപ്പോൾ ഒഴിച്ചിടാം.

`.env` file git-ലേക്ക് പോകില്ല. അതിലെ keys മറ്റാർക്കും അയയ്ക്കരുത്.

## 5. Bot run ചെയ്യുക

Docker Desktop തുറന്നിട്ടുണ്ടെന്ന് ഉറപ്പാക്കിയ ശേഷം:

```bash
docker compose up --build
```

ആദ്യത്തെ തവണ കുറച്ച് മിനിറ്റ് എടുക്കും. `Long polling started` എന്നു കണ്ടാൽ bot തയ്യാറാണ്.

1. Telegram-ൽ നിങ്ങളുടെ bot തുറന്ന് `/myid` അയയ്ക്കുക.
2. കിട്ടുന്ന number `.env`-ൽ `ALLOWED_USER_IDS`-ന് കൊടുക്കുക.
3. Terminal-ൽ Ctrl+C അമർത്തി bot നിർത്തുക. പിന്നെ വീണ്ടും start ചെയ്യുക:

```bash
docker compose up
```

ഇനി ഒരു link അയച്ചു നോക്കൂ. ഈ list-ൽ ഇല്ലാത്തവർക്ക് bot ഉപയോഗിക്കാൻ കഴിയില്ല.

## 6. Tests run ചെയ്യുക

```bash
docker compose run --rm kalavarastash ruby test/all_test.rb
```

ഇതിന് internet-ഓ യഥാർത്ഥ keys-ഓ വേണ്ട.

## 7. Render-ൽ deploy ചെയ്യുക (free)

Computer off ആയിരിക്കുമ്പോഴും bot പ്രവർത്തിക്കണമെങ്കിൽ:

1. ഈ folder ഒരു GitHub repository-യിലേക്ക് push ചെയ്യുക.
2. [Render dashboard](https://dashboard.render.com/) തുറന്ന് New -> Blueprint തിരഞ്ഞെടുത്ത് ആ repository കൊടുക്കുക.
3. Render ചോദിക്കുമ്പോൾ `.env`-ലെ അതേ values കൊടുക്കുക.

15 മിനിറ്റ് message ഒന്നും വന്നില്ലെങ്കിൽ free service ഉറങ്ങും (sleep). അടുത്ത message വരുമ്പോൾ ഉണരും. അതിന് ഏകദേശം ഒരു മിനിറ്റ് എടുക്കും.

ഒരേ token ഉപയോഗിച്ച് computer-ലും Render-ലും ഒരേസമയം bot run ചെയ്യരുത്. Computer-ൽ start ചെയ്താൽ Render-ലെ bot-ന് messages കിട്ടാതാകും. അത് ശരിയാക്കാൻ Render-ലെ service restart ചെയ്യുക.

## ഉപയോഗിക്കുന്ന വിധം

- Link അയയ്ക്കുക. കൂടെ ഒരു ചെറിയ note-ഉം എഴുതാം.
- Bot-ന് link വായിക്കാൻ കഴിഞ്ഞില്ലെങ്കിൽ `What is this about?` എന്നു ചോദിക്കും. കുറച്ച് വാക്കുകളിൽ മറുപടി കൊടുത്താൽ മതി. Private Instagram posts-ന് ഇത് സാധാരണമാണ്.
- `/categories`: എല്ലാ categories-ഉം എണ്ണവും
- `/list Recipes`: ആ category-യിലെ പുതിയ 10 links
- `/recent`: ഏറ്റവും പുതിയ 10 links
- `/search appam`: ഒരു വാക്ക് തിരയാൻ
- `/refresh`: Notion-ൽ നേരിട്ട് category മാറ്റിയ ശേഷം ഇത് അയയ്ക്കുക

## പ്രശ്നങ്ങൾ വന്നാൽ

| കാണുന്നത് | ചെയ്യേണ്ടത് |
|---|---|
| `Missing settings: ...` | `.env`-ൽ ആ value ചേർക്കുക |
| `Telegram rejected TELEGRAM_BOT_TOKEN` | BotFather തന്ന token ശരിയാണോ എന്നു നോക്കുക |
| `Notion rejected the token` | `NOTION_TOKEN` ശരിയാണോ എന്നു നോക്കുക |
| `Notion cannot find the database` | Connections-ൽ integration ചേർത്തോ എന്നു നോക്കുക (step 3) |
| `Sorry, KalavaraStash is a private bot.` | `/myid` തരുന്ന number `ALLOWED_USER_IDS`-ൽ ചേർത്ത് bot restart ചെയ്യുക |
| Link `Unsorted` ആയി save ആകുന്നു | Claude മറുപടി തന്നില്ല. `ANTHROPIC_API_KEY`-യും credit-ഉം നോക്കുക |
| `Cannot connect to the Docker daemon` | Docker Desktop തുറക്കുക |
