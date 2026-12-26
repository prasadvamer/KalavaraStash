# KalavaraStash: Setup guide (മലയാളം)

Telegram-ൽ ഒരു link അല്ലെങ്കിൽ text അയച്ചാൽ അത് എന്തിനെക്കുറിച്ചാണെന്ന് മനസ്സിലാക്കി, category കണ്ടെത്തി, Notion-ൽ save ചെയ്യുന്ന bot ആണ് KalavaraStash.

നിങ്ങളുടെ computer-ൽ Docker മാത്രം മതി. Ruby-യും gems-ഉം Docker container-ന്റെ ഉള്ളിലാണ് പ്രവർത്തിക്കുന്നത്, computer-ൽ install ചെയ്യുന്നില്ല.

## 1. Telegram bot ഉണ്ടാക്കുക

1. Telegram-ൽ [@BotFather](https://t.me/BotFather) തുറന്ന് `/newbot` അയയ്ക്കുക.
2. Bot-ന് `KalavaraStash` എന്ന പേരും ഒരു username-ഉം കൊടുക്കുക. Username `bot` എന്ന് അവസാനിക്കണം.
3. BotFather തരുന്ന token copy ചെയ്യുക. ഇതാണ് `TELEGRAM_BOT_TOKEN`.

ഈ token ആർക്കും കൊടുക്കരുത്. ഇത് കിട്ടുന്നവർക്ക് നിങ്ങളുടെ bot നിയന്ത്രിക്കാൻ കഴിയും.

## 2. AI തിരഞ്ഞെടുത്ത് key എടുക്കുക

Link ഏത് category ആണെന്ന് കണ്ടെത്തുന്നത് ഒരു AI ആണ്. താഴെയുള്ള നാലിൽ **ഒരെണ്ണം മാത്രം** മതി. പിന്നീട് എപ്പോൾ വേണമെങ്കിലും മാറ്റാം.

| `AI_PROVIDER` | ചെലവ് | Limit |
|---|---|---|
| `openrouter` | Free models ഉണ്ട് | മിനിറ്റിൽ 20, ദിവസം 50 requests. ഒരിക്കൽ $10 credit വാങ്ങിയാൽ ദിവസം 1,000 |
| `groq` | Free plan | മിനിറ്റിൽ 30, ദിവസം 1,000 requests |
| `gemini` | Free tier | AI Studio-യിൽ കാണാം. Google നിങ്ങളുടെ content ഉപയോഗിച്ചേക്കാം (താഴെ നോക്കുക) |
| `claude` | Paid (credit വാങ്ങണം) | Account അനുസരിച്ച് |

ഒരു link save ചെയ്യാൻ സാധാരണ ഒരു request മതി. Test ചെയ്യാൻ `openrouter` അല്ലെങ്കിൽ `groq` നല്ലതാണ്.

**OpenRouter key (free):**

1. [openrouter.ai](https://openrouter.ai/) തുറന്ന് sign in ചെയ്യുക.
2. Keys എന്ന page-ൽ പോയി Create key അമർത്തുക.
3. Key copy ചെയ്യുക. ഇതാണ് `OPENROUTER_API_KEY`.

`OPENROUTER_MODEL=openrouter/free` എന്നു കൊടുത്താൽ ആ സമയത്ത് ലഭ്യമായ ഒരു free model OpenRouter തനിയെ തിരഞ്ഞെടുക്കും. ഓരോ തവണയും വേറെ model ആകാം, അതുകൊണ്ട് quality-യിൽ വ്യത്യാസം വരാം.

ഒന്നിൽ കൂടുതൽ models comma ഇട്ട് കൊടുക്കാം: `OPENROUTER_MODEL=first/model:free,second/model:free`. ആദ്യത്തേത് കിട്ടിയില്ലെങ്കിൽ bot അടുത്തത് ഉപയോഗിക്കും. അവസാനം `openrouter/free` കൊടുത്താൽ ലഭ്യമായ ഏതെങ്കിലും free model ഉപയോഗിക്കും. `.env.example`-ൽ ഒരു list ഉണ്ട്.

**Groq key (free):**

1. [console.groq.com](https://console.groq.com/) തുറന്ന് sign in ചെയ്യുക.
2. API Keys എന്ന ഭാഗത്ത് Create API Key അമർത്തുക.
3. Key copy ചെയ്യുക. ഇതാണ് `GROQ_API_KEY`.

**Gemini key (free):**

1. [aistudio.google.com](https://aistudio.google.com/) തുറന്ന് Google account ഉപയോഗിച്ച് sign in ചെയ്യുക.
2. Get API key അമർത്തി പുതിയ key ഉണ്ടാക്കുക.
3. Key copy ചെയ്യുക. ഇതാണ് `GEMINI_API_KEY`.

**Claude key (paid):**

1. [platform.claude.com](https://platform.claude.com/) തുറന്ന് login ചെയ്യുക.
2. API keys എന്ന ഭാഗത്ത് പുതിയ key ഉണ്ടാക്കി copy ചെയ്യുക. ഇതാണ് `ANTHROPIC_API_KEY`.
3. Billing എന്ന ഭാഗത്ത് credit ചേർക്കുക. Claude-ന്റെ chat subscription-ഉം API-യും വേറെയാണ്. API-ക്ക് പ്രത്യേകം പണം അടയ്ക്കണം.

**Privacy:** Link, അതിന്റെ title, caption അല്ലെങ്കിൽ page text, നിങ്ങൾ save ചെയ്യുന്ന text, നിങ്ങളുടെ note, categories-ന്റെ പേരുകൾ എന്നിവയാണ് AI-യിലേക്ക് അയയ്ക്കുന്നത്. Gemini free tier-ൽ ഈ content Google-ന് അവരുടെ products മെച്ചപ്പെടുത്താൻ ഉപയോഗിക്കാം. OpenRouter-ൽ ഇത് model നടത്തുന്ന company-യെ ആശ്രയിച്ചിരിക്കും. Private ആയ കാര്യങ്ങൾ note-ൽ എഴുതാതിരിക്കുക.

## 3. Notion തയ്യാറാക്കുക

1. [notion.so/profile/integrations](https://www.notion.so/profile/integrations) തുറന്ന് പുതിയ integration ഉണ്ടാക്കുക. Read, insert, update എന്നീ permissions വേണം.
2. അതിന്റെ token copy ചെയ്യുക. ഇതാണ് `NOTION_TOKEN`.
3. Notion-ൽ പുതിയ ഒരു full-page database ഉണ്ടാക്കുക. ആദ്യത്തെ column-ന്റെ പേര് `Name` എന്നു തന്നെ ആയിരിക്കണം. ബാക്കി columns bot തനിയെ ചേർക്കും.
4. Database-ന്റെ മുകളിൽ വലതുവശത്തുള്ള `...` menu തുറന്ന് Connections-ൽ നിങ്ങളുടെ integration ചേർക്കുക. **ഇത് മറന്നാൽ bot-ന് database കാണാൻ കഴിയില്ല.**
5. Database-ന്റെ link copy ചെയ്യുക. ഇതാണ് `NOTION_LINKS_DB_ID`. മുഴുവൻ link-ഉം അങ്ങനെ തന്നെ കൊടുക്കാം.
6. **Revisits വേണമെങ്കിൽ:** `Revisits` എന്ന പേരിൽ മറ്റൊരു പുതിയ, ഒഴിഞ്ഞ full-page database കൂടി ഉണ്ടാക്കുക. ആദ്യത്തെ column-ന്റെ പേര് `Name` തന്നെ. ഇതിലും Connections-ൽ integration ചേർത്ത് link copy ചെയ്യുക. ഇതാണ് `NOTION_REVISITS_DB_ID`. ബാക്കി columns bot തനിയെ ചേർക്കും.
7. **Bot പഠിക്കണമെങ്കിൽ:** ഇതുപോലെ `Stash Brain` എന്ന പേരിൽ ഒരു database കൂടി ഉണ്ടാക്കി integration ചേർത്ത് link copy ചെയ്യുക. ഇതാണ് `NOTION_BRAIN_DB_ID`.

## 4. `.env` file പൂരിപ്പിക്കുക

Project folder-ൽ terminal തുറന്ന് ഇത് run ചെയ്യുക:

```bash
cp .env.example .env
```

IDE-യിൽ `.env` തുറന്ന് മുകളിൽ copy ചെയ്ത values ചേർക്കുക. `AI_PROVIDER`-ന് നിങ്ങൾ തിരഞ്ഞെടുത്ത AI-യുടെ പേര് (`openrouter`, `groq`, `gemini`, `claude`) കൊടുക്കുക. ആ AI-യുടെ key മാത്രം മതി, ബാക്കി keys ഒഴിച്ചിടാം. `=` ചിഹ്നത്തിന്റെ ഇരുവശത്തും space പാടില്ല, quotes-ഉം വേണ്ട. `ALLOWED_USER_IDS` ഇപ്പോൾ ഒഴിച്ചിടാം.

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

### ഒരു friend-നെ ചേർക്കാൻ

ഒരേ bot പലർക്കും ഉപയോഗിക്കാം. എല്ലാവരുടെയും links ഒരേ Notion database-ലാണ് save ആകുന്നത്, categories-ഉം എല്ലാവർക്കും ഒന്നുതന്നെ. ആര് save ചെയ്തു എന്നത് `Saved by` എന്ന column-ൽ കാണാം. ചേർക്കുന്ന എല്ലാവർക്കും എല്ലാ links-ഉം കാണാൻ കഴിയും.

1. Friend Telegram-ൽ നിങ്ങളുടെ bot തുറന്ന് `/myid` അയയ്ക്കണം. കിട്ടുന്ന number നിങ്ങൾക്ക് തരണം.
2. ആ number `.env`-ൽ `ALLOWED_USER_IDS`-ൽ comma ഇട്ട് ചേർക്കുക. നിങ്ങളുടെ സ്വന്തം id ആദ്യം തന്നെ വയ്ക്കുക. ഉദാഹരണം: `ALLOWED_USER_IDS=123456,789012`
3. വേണമെങ്കിൽ പേരുകളും കൊടുക്കാം: `USER_NAMES=123456:Person A,789012:Person B`. കൊടുത്തില്ലെങ്കിൽ Telegram-ലെ first name ഉപയോഗിക്കും. രണ്ടുപേർക്ക് ഒരേ പേരാണെങ്കിൽ ഇവിടെ വ്യത്യസ്ത പേരുകൾ കൊടുക്കുക.
4. Ctrl+C അമർത്തി bot നിർത്തി, `docker compose up` വീണ്ടും run ചെയ്യുക.

`Saved by ID` ഇല്ലാത്ത പഴയ links `ALLOWED_USER_IDS`-ലെ ആദ്യത്തെ id-യുടേതായി കണക്കാക്കും.

### AI മാറ്റാൻ

1. `.env`-ൽ `AI_PROVIDER` മാറ്റുക. ഉദാഹരണം: `AI_PROVIDER=groq`
2. ആ AI-യുടെ key-യും `.env`-ൽ ഉണ്ടെന്ന് ഉറപ്പാക്കുക.
3. Ctrl+C അമർത്തി bot നിർത്തി, `docker compose up` വീണ്ടും run ചെയ്യുക. (`docker compose restart` പോരാ, അത് `.env` വീണ്ടും വായിക്കില്ല.)
4. Bot-ന് `/ai` അയച്ചാൽ ഇപ്പോൾ ഏത് AI ആണ് എന്നു കാണാം.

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

അതിനുശേഷം `main`-ലേക്ക് push ചെയ്യുമ്പോഴെല്ലാം Render തനിയെ deploy ചെയ്യും. Keys-ഉം `OPENROUTER_MODEL`-ഉം പിന്നീട് മാറ്റാൻ Render dashboard-ലെ Environment തുറക്കുക.

15 മിനിറ്റ് message ഒന്നും വന്നില്ലെങ്കിൽ free service ഉറങ്ങും (sleep). അടുത്ത message വരുമ്പോൾ ഉണരും. അതിന് ഏകദേശം ഒരു മിനിറ്റ് എടുക്കും.

ഒരേ token ഉപയോഗിച്ച് computer-ലും Render-ലും ഒരേസമയം bot run ചെയ്യരുത്. Computer-ൽ start ചെയ്താൽ Render-ലെ bot-ന് messages കിട്ടാതാകും. അത് ശരിയാക്കാൻ Render-ലെ service restart ചെയ്യുക.

## ഉപയോഗിക്കുന്ന വിധം

- Link അയയ്ക്കുക. കൂടെ ഒരു ചെറിയ note-ഉം എഴുതാം.
- Link ഇല്ലാത്ത text-ഉം അയയ്ക്കാം. അതും link പോലെ തന്നെ save ആകും. മുഴുവൻ text-ഉം Notion-ലെ `Note` എന്ന column-ൽ കാണാം.
- Bot-ന് link വായിക്കാൻ കഴിഞ്ഞില്ലെങ്കിൽ `What is this about?` എന്നു ചോദിക്കും. കുറച്ച് വാക്കുകളിൽ മറുപടി കൊടുത്താൽ മതി. Private Instagram posts-ന് ഇത് സാധാരണമാണ്.

### Buttons

Commands ഓർത്തുവയ്ക്കേണ്ട ആവശ്യമില്ല. ഒരു തവണ `/start` അയച്ചാൽ ഈ buttons chat-ന്റെ താഴെ എപ്പോഴും കാണാം:

```
[ 🕒 Recent ]  [ 🗂 Categories ]  [ 🔍 Search ]
[ ● 👥 All ]   [ ○ 👤 Mine ]      [ ❓ Help ]
```

- **🕒 Recent**: ഏറ്റവും പുതിയ links
- **🗂 Categories**: ഒരു category അമർത്തുക, പിന്നെ sub-category അമർത്തുക. അതിലെ links കാണാം.
- **🔍 Search**: ഏത് വാക്ക് തിരയണം എന്ന് bot ചോദിക്കും. അടുത്ത message ആയി ആ വാക്ക് അയയ്ക്കുക. പകരം ഒരു link അയച്ചാൽ അത് സാധാരണ പോലെ save ആകും.
- **👥 All**, **👤 Mine**: എല്ലാവരുടെയും links വേണോ സ്വന്തം links മാത്രം മതിയോ എന്ന് തിരഞ്ഞെടുക്കാം. ഇപ്പോഴത്തെ choice-ന് മുന്നിൽ ● കാണാം. ആരുടെ links ആണ് കാണിക്കുന്നത് എന്ന് ഓരോ list-ന്റെയും മുകളിൽ ഉണ്ടാകും. Bot restart ആയാൽ വീണ്ടും എല്ലാവരുടെയും links കാണിക്കും. Bot-ന്റെ അടുത്ത message വരെ ● പഴയ സ്ഥാനത്ത് തന്നെ കണ്ടേക്കാം.

Links-ന്റെ list-ന് താഴെയും buttons ഉണ്ട്:

- **👥 All**, പേരുകൾ: ഒരാളുടെ links മാത്രം കാണാൻ. ഒന്നിൽ കൂടുതൽ പേർ bot ഉപയോഗിക്കുമ്പോൾ മാത്രമേ ഇത് കാണൂ.
- **🗑 1️⃣**, **🗑 2️⃣**: സ്വന്തം links delete ചെയ്യാൻ
- **◀ Back**, **Next ▶**: ഒരു page-ൽ 10 links

Telegram-ന്റെ **☰ Menu** button അമർത്തിയാൽ എല്ലാ commands-ഉം കാണാം.

### Commands

Commands അയച്ചാലും buttons അമർത്തുമ്പോൾ കാണുന്ന അതേ pages തന്നെ വരും.

- `/categories`: categories-ന്റെ buttons, എണ്ണം സഹിതം
- `/categories Recipes`: ആ category-യിലെ sub-categories
- `/categories Recipes Desserts`: ആ sub-category-യിലെ links
- `/recent`: ഏറ്റവും പുതിയ 10 links
- `/search appam`: ഒരു വാക്ക് തിരയാൻ
- `/who`: ഈ bot ഉപയോഗിക്കുന്നവരുടെ പേരുകൾ
- `/ai`: AI, web search, Notion എന്നിവ ഇപ്പോൾ പ്രവർത്തിക്കുന്നുണ്ടോ എന്നും എത്ര ഉപയോഗിച്ചു എന്നും
- `/categories AI Agents`: കൂടുതൽ ഉള്ളിലുള്ള category-യും ഇങ്ങനെ നേരിട്ട് തുറക്കാം (4 levels വരെ)
- `/reclassify`: save ചെയ്ത links AI വീണ്ടും തരംതിരിക്കും. തുടങ്ങുന്നതിനു മുമ്പ് bot ചോദിക്കും. ഒരു category മാത്രം മതിയെങ്കിൽ `/reclassify Technology`
- `/refresh`: Notion-ൽ നേരിട്ട് category മാറ്റിയ ശേഷം ഇത് അയയ്ക്കുക

`/categories`, `/recent`, `/search` എന്നിവ സാധാരണ എല്ലാവരുടെയും links കാണിക്കും. **👤 Mine** തിരഞ്ഞെടുത്താൽ സ്വന്തം links മാത്രം കാണിക്കും. താഴെയുള്ള വാക്കുകൾ ആ ഒരു page-ന് മാത്രമേ ബാധകമാകൂ. ഓരോ link-ന്റെയും കൂടെ അത് save ചെയ്തയാളുടെ പേരും കാണാം.

- സ്വന്തം links മാത്രം കാണാൻ `mine` ചേർക്കുക: `/categories mine`, `/categories Food mine`, `/recent mine`
- എല്ലാവരുടെയും links കാണാൻ `all` ചേർക്കുക: `/recent all`
- ഒരാളുടെ links മാത്രം കാണാൻ `@Name` ചേർക്കുക: `/categories Food @Person B`, `/search pasta @Person B`

### Revisits

Link save ചെയ്തതിന് താഴെയുള്ള **3 days**, **Friday**, **1 week**, **1 month** അല്ലെങ്കിൽ **Custom** അമർത്തുക. Link-ന്റെ കൂടെ `revisit 3d` എന്ന് എഴുതിയാലും മതി. List-ൽ സ്വന്തം link-ന് **⏰**, മറ്റൊരാളുടെ link-ന് **📌** അമർത്തുക.

ആ ദിവസം രാവിലെ 10:00-ന് (Japan time) revisit വരും. **✅ Done** അമർത്തിയില്ലെങ്കിൽ 18:00-ന് ഒരിക്കൽ കൂടി വരും. `/revisits` അയച്ചാൽ സ്വന്തം list കാണാം.

Render-ന്റെ free plan-ൽ bot sleep ആയിരിക്കുമ്പോൾ revisit വൈകും.

**Test ചെയ്യാൻ:** `config/features.yml`-ൽ `test_revisit_button: true` ആക്കി `docker compose restart` ചെയ്യുക. അപ്പോൾ **🧪 Test revisit** എന്ന button കാണാം. എത്ര മിനിറ്റ് കഴിഞ്ഞ് revisit വരണം എന്ന് `test_revisit_minutes`-ൽ മാറ്റാം (സാധാരണ 1). കഴിഞ്ഞാൽ `false` ആക്കി വീണ്ടും restart ചെയ്യുക.

### Link delete ചെയ്യാൻ

രണ്ട് വഴികളുണ്ട്. രണ്ടിലും delete ചെയ്യുന്നതിന് മുമ്പ് bot `Yes` അല്ലെങ്കിൽ `No` ചോദിക്കും.

- `Saved` message-ന്റെ താഴെയുള്ള **🗑 Delete** button അമർത്തുക. Links-ന്റെ ഓരോ list-ന്റെയും താഴെ **🗑 1️⃣**, **🗑 2️⃣** എന്നിങ്ങനെ buttons കാണാം. List-ലെ അതേ numbers ആണ് ഇവ.
- `Saved` message-ന് reply ആയി `/delete` അയയ്ക്കുക. ഈ feature വരുന്നതിന് മുമ്പ് save ചെയ്ത links-ന് list-ന്റെ താഴെയുള്ള buttons ഉപയോഗിക്കുക.

ഓരോരുത്തർക്കും സ്വന്തം links മാത്രമേ delete ചെയ്യാൻ കഴിയൂ. Bot-ന്റെ owner-നും അങ്ങനെ തന്നെ.

Delete ചെയ്ത link Notion-ലെ Trash-ലേക്ക് പോകും. 30 ദിവസത്തിനുള്ളിൽ അവിടെ നിന്ന് restore ചെയ്യാം. Restore ചെയ്ത ശേഷം bot-ന് `/refresh` അയയ്ക്കുക.

ഒരു category-യിലെ അവസാനത്തെ link-ഉം delete ചെയ്താൽ bot-ഉം AI-യും ആ category പിന്നെ കാണിക്കില്ല. Notion-ലെ column-ൽ ആ പേര് ഒരു option ആയി ബാക്കി കാണും. വേണ്ടെങ്കിൽ അത് അവിടെ നിന്ന് നേരിട്ട് നീക്കാം.

## പ്രശ്നങ്ങൾ വന്നാൽ

| കാണുന്നത് | ചെയ്യേണ്ടത് |
|---|---|
| `Missing settings: ...` | `.env`-ൽ ആ value ചേർക്കുക |
| `Telegram rejected TELEGRAM_BOT_TOKEN` | BotFather തന്ന token ശരിയാണോ എന്നു നോക്കുക |
| `Notion rejected the token` | `NOTION_TOKEN` ശരിയാണോ എന്നു നോക്കുക |
| `Notion cannot find the database` | Connections-ൽ integration ചേർത്തോ എന്നു നോക്കുക (step 3) |
| `Sorry, KalavaraStash is a private bot.` | `/myid` തരുന്ന number `ALLOWED_USER_IDS`-ൽ ചേർത്ത് bot restart ചെയ്യുക |
| `This menu is old...` | താഴെയുള്ള **🗂 Categories** button വീണ്ടും അമർത്തുക |
| `I don't know @...` | Message-ൽ കാണുന്ന പേരുകളിൽ ഒന്ന് ഉപയോഗിക്കുക. പേര് മാറ്റാൻ `USER_NAMES` നോക്കുക |
| `AI_PROVIDER=... needs a value for ...` | ആ AI-യുടെ key `.env`-ൽ ചേർക്കുക |
| `The free limit (or rate limit) of ... is reached` | Free limit കഴിഞ്ഞു. കുറച്ചു കഴിഞ്ഞ് ശ്രമിക്കുക, അല്ലെങ്കിൽ വേറെ `AI_PROVIDER` ഉപയോഗിക്കുക |
| Link `Unsorted` ആയി save ആകുന്നു | AI മറുപടി തന്നില്ല. Bot അയച്ച message-ൽ കാരണം കാണാം. Key-യും limit-ഉം നോക്കുക |
| `Cannot connect to the Docker daemon` | Docker Desktop തുറക്കുക |
