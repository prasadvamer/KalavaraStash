# Telegram Bot Best Practices

- General rules for any Telegram bot, private or public, in any programming language.
- **Part A** applies to every bot. **Part B** lists optional features: use one only when the bot needs it, and then follow its rules.
- The names and texts in the examples are only samples.

# Part A: Every bot

## 1. The basics

- Keep every text, icon and button label in one file, `message_formats.yml`.
- Make the same thing look the same in every message.
- Decide who can use the bot with one setting, `ALLOWED_USER_IDS`.
- Ask before you delete or stop something.
- Always answer: a result, a progress message or a clear error.
- Keep tokens and personal data out of git and the log.

## 2. Who can use the bot

- `ALLOWED_USER_IDS` in `.env` decides it, for example `ALLOWED_USER_IDS=111,222`.
  - **Has ids:** only these people can use the bot.
  - **Empty or missing:** the bot is public, and everybody can use it.
- Write the mode to the log at every start: `Access: 2 allowed users` or `Access: public`. An empty value by mistake opens the bot to everybody.
- When the value is set but is not a valid list of ids, stop with a clear message. Never become public because of a typing mistake.
- Check access in one place, before any other work, for messages and for button taps.
- Identify people by their Telegram id, never by name. Names change, and two people can have the same one.

**When the bot is restricted:**

- Either ignore strangers or send one short answer, such as "This is a private bot." Do the same everywhere.
- Offer an easy way to find an id, such as `/myid` or a line in the log.

**When the bot is public:**

- Show each person only their own data.
- Limit how much one person can do in a given time, above all when it costs money, disk space or AI requests.
- Allow admin commands only for the ids in a separate setting, such as `ADMIN_USER_IDS`. When it is empty, nobody is an admin.
- Tell people what you store, and give them a way to delete it.

**In both cases:**

- Decide for each action who may do it. For example, only the owner of an item can delete it.
- Show a button only to people who may use it, and check again when it is tapped.
- Decide if the bot works in groups. If not, handle private chats only.

## 3. One file for all texts

- Put all user-facing text in `message_formats.yml`: messages, buttons, commands, short tap answers and errors.
- The reason: you can change how the whole bot speaks and looks in one file, without searching through the code.
- Write no user-facing text in the code. The code asks for a key, such as `item.saved`.
- Use named values: `{name}`, `{date}`, `{count}`.
- Support optional parts. Here, `[ ... ]` disappears when a value inside it is not known.
- Above each text, write when it is shown and a sample of what the user sees.
- Read the file again when it changes, so that an edit works without a restart.
- When the file has a mistake, keep the last good text and write the mistake to the log. The bot must not stop.
- Leave a wrong value name visible, such as `{nmae}`, so that it is easy to find.
- For several languages, use one file per language with the same keys.

```yaml
# When: an item was saved. The date is only there when the user chose one.
#
# ✅ Saved:
# Dentist appointment
#
# I will remind you on 24 Dec
item:
  saved: |
    ✅ Saved:
    {name}[

    I will remind you on {date}]

  # When: the list is empty.
  empty: "Nothing saved yet. Send me a text."

buttons:
  yes_delete: "🗑 Yes, delete"
  no_delete: "🟢 No, keep it"
```

## 4. Message layout

- Use the same order in every message:
  1. Icon and status, ending with a colon
  2. The name of the item, on its own line
  3. An empty line
  4. The question, instruction or next step
- Never put a file name or another long name inside a sentence.

```
📥 New file:
report.pdf (4.2 MB)

What should I do with it?
```

- In lists, put the number and the name on the same line, and indent the details below it.
- Put one empty line between list items, and none inside an item.
- For indents use a wide space (`U+2003`), because normal spaces at the start of a line can get lost.
- Long names without spaces wrap badly. Add an invisible break (`U+200B`) after `_`, `.` and `-`, but only in the message, never in the real name.

```
📋 Your list

1️⃣ First item
    Due: 24 Dec

2️⃣ Second item

Select one with the numbers below.
```

- A message can have at most 4096 characters. Split long texts, and use pages for long lists.
- With HTML or Markdown formatting, escape everything that comes from users. Plain text is the safest.
- Turn off link previews when they are not useful.

## 5. Words and icons

- Keep sentences short, friendly and free of technical words.
- Use one word for one thing everywhere.
- Use one icon for one meaning everywhere: menu, `/start`, messages and buttons.
- Use red only for stop, cancel and delete, and green for the safe choice.
- Use ❌ only for a real error. "Not done yet" is not an error.
- An error says what went wrong and what to do next.
- An empty list also gets a helpful message, not silence.

## 6. Commands and menu

- Keep only a few commands.
- `/start` says what the bot does in one or two lines, and lists the commands.
- Set the menu with `setMyCommands` when the bot starts, with the same icons and words as in `/start`.
- Do not make a command for something that a button already does.
- When the bot does not understand a message, show what it can do.

## 7. Buttons

- Telegram cuts long button texts. Put full names in the message, and only numbers on the buttons: `1️⃣`, `2️⃣`.
- When a button does something, say it: `1️⃣ 🗑 Delete`.
- Put short buttons in one row. Give a long label its own row.
- Put `⬅️ Back` in the same place on every page.
- After an action, show the updated list again, so that the user does not have to send the command again.
- Edit the message that has the button, instead of sending a new one.
- Answer every tap with `answerCallbackQuery`, also taps that do nothing. Otherwise the button keeps loading.
- A second quick tap must not do the action twice.
- Put the id of the item in the button data, not its position in the list. The list can change.
- The button data can have at most 64 bytes. Use short ids.
- Make old buttons work after a restart when possible. Otherwise say "This button is old" and what to do.
- Button colours need Bot API 9.4 or later: `primary` (blue), `success` (green), `danger` (red).

## 8. Confirm before you delete or stop

- Ask first, and show exactly which item it is about.
- Label the buttons with the action: `🗑 Yes, delete` and `🟢 No, keep it`.
- No answer means no.
- Check the item and the permission again after "Yes", because things can change in the meantime.
- Say if it can be undone, and how.

## 9. Input from users

- Check the input first, and ask questions after. Do not let the user choose options for something that cannot work.
- Treat everything from users as unsafe: names, links, files and button data.
- Before you save a file under a name from a user, remove `/`, `\`, control characters and leading dots, and limit the length.
- Set limits for the size of files and texts.
- On the normal Bot API server, a bot can download files up to 20 MB and send files up to 50 MB. For more, run a local Bot API server.
- When you ask a question, let a new command cancel it, so that nobody gets stuck.

## 10. Errors and Telegram limits

- An error in one message must never stop the bot.
- Never lose what the user sent. Keep it, or say clearly that it must be sent again.
- Retry temporary network errors with a pause and a maximum number of tries.
- When Telegram answers with error 429, wait for `retry_after` seconds.
- In one chat, send no more than about one message per second. In a group, no more than 20 per minute.
- A failed edit or status message must never stop the real work.

## 11. Settings

- `.env`: secrets and ids. Commit only `.env.example`, with a comment for each value.
- `message_formats.yml`: all texts.
- `settings.yaml`: times, limits and switches for features. Explain each value and its unit.
- Files with personal data stay out of git. Commit an example file instead.
- When a required value is missing, stop at the start and say what to fill in.
- When an optional value is wrong, use the default and write a warning to the log.
- Keep development and production settings in separate places.

## 12. Security and privacy

- Use a separate bot token for each bot, and for development and production. Two running programs cannot share one token.
- If a token was ever shown in a chat, log or commit, revoke it in @BotFather.
- Never log tokens, keys or whole messages. The text of an error can contain the token, so log only its class and place.
- Use invented names in tests, examples and docs.
- Before each commit, check for tokens, ids and real names.
- Add secrets and data folders to `.gitignore`, and to `.dockerignore` when you use Docker.
- Long polling needs no open port. With a webhook, check the `secret_token` header on every request.

## 13. Running and testing

- Make the bot start again by itself after a crash or a reboot.
- Test without the network and without a real token. Use fakes for Telegram and other services.
- Let the tests read the real `message_formats.yml`, never a copy. When a text changes, a test must fail until it is updated.
- Test the bad cases too: no permission, public and restricted mode, old button, double tap, restart, slow network.
- After a visual change, look at it on a real phone. Tests cannot see the layout.
- Describe each command and setting in the README, and update it together with the code.

# Part B: Optional features

## 14. Auto-delete messages

Use it when the chat should stay clean and old messages have no value.

- Put a switch and the times in `settings.yaml`, so that they can change without code:

```yaml
auto_delete: true
keep_error_seconds: 20
keep_result_seconds: 60
keep_list_seconds: 120 # lists and questions that nobody taps
```

- Decide for each message if it is temporary or permanent.
  - **Temporary:** commands, progress, errors, short confirmations, lists and questions.
  - **Permanent:** saved results, reminders, and messages with buttons or information that the user needs later.
- When in doubt, keep the message.
- Delete the user's message only after its work has ended. Keep it when the bot failed unexpectedly.
- Give the user enough time to read. Errors must also be in the log, because they disappear from the chat.
- Do not repeat private content, such as a link, in a message that stays.
- A bot can delete only messages that are younger than 48 hours. A failed delete must not stop anything.

## 15. Live progress

Use it when something takes more than a few seconds.

- Show a first message at once, then edit that message instead of sending new ones.
- Update about every 3 seconds, and only when the text has changed.
- For long work, show details that move, such as percent, size, speed and time left. Otherwise it looks dead.
- Never show 100% before the work is really done.
- For a very short wait, `sendChatAction` ("typing") is enough.

## 16. Background work and queues

Use it when jobs are slow or several people use the bot.

- Do slow work in the background, so that the bot still answers others.
- One person's large job must not block another person's small job.
- Run jobs in parallel only up to a limit. Keep the order where it matters.
- Show what is running, what is waiting and what it waits for.
- Let people cancel their own jobs, and retry failed ones.
- Save the queue on disk, or tell people that a restart loses it.

## 17. Files and storage

Use it when the bot keeps files.

- Check the free disk space before a download, and count the downloads that are already running.
- Continue a broken download where it stopped, when the server allows that.
- Delete old files automatically after a time from `settings.yaml`, and show how long each one stays.
- Calculate this from times saved on disk, not from timers in memory. Then a restart changes nothing.

## 18. Reminders and scheduled messages

- Save them on disk or in a database, so that a restart loses nothing.
- Save the time zone, and show times in the user's time zone.
- Mark a message as sent, so that it never comes twice.
- Give each reminder buttons for done and later.
- When somebody blocks the bot, stop sending to them.

## 19. Several people sharing the same data

- Show whose item it is: `Anu's list`, not only `list`.
- Let people choose between everybody's items and only their own.
- Decide who can change and delete shared items, and say so when somebody may not.

# Checklists

## New bot

- [ ] Create the bot in @BotFather, with separate tokens for development and production.
- [ ] Decide: restricted with `ALLOWED_USER_IDS`, or public.
- [ ] Create `message_formats.yml`, `settings.yaml` and `.env.example` before the first feature.
- [ ] Write `/start` and set the menu.
- [ ] Choose the features from Part B that the bot needs.
- [ ] Test on a real phone.

## Existing bot

- [ ] Move all texts to `message_formats.yml`, without changing them yet.
- [ ] Then make the layout, icons and words the same everywhere.
- [ ] Check how the bot behaves when `ALLOWED_USER_IDS` is empty **before** you change that rule.
- [ ] Add a question before each delete, cancel or bulk change.
- [ ] Check permissions on every button.
- [ ] Handle error 429 and failed edits.
- [ ] Move times and limits to `settings.yaml`.
- [ ] Update the tests and the README.
