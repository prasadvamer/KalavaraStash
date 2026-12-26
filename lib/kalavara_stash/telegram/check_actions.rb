require_relative "../categorizer/taxonomy"
require_relative "check_buttons"
require_relative "../notion/notion_store"
require_relative "../texts"

module KalavaraStash
  # The part of MessageHandler that shows how the AI sorted a link, lets the user say if that was
  # right, and counts the answers for each version of the prompt (/review).
  module CheckActions
    MAX_MISTAKES = 10 # for each version of the prompt

    private

    def press_check_button(query, action, page_id)
      chat_id = query.message.chat.id
      case action
      when "ok" then mark_correct(query, page_id)
      when "fix" then ask_for_correction(chat_id, query.from.id, page_id)
      when "why" then show_why(chat_id, page_id)
      end
    end

    def mark_correct(query, page_id)
      chat_id = query.message.chat.id
      item = @store.find(page_id)
      return reply(chat_id, Texts["delete.already_deleted"], temporary: :error) unless item
      return reply(chat_id, Texts["check.not_yours", name: @users.name(item.saved_by_id)], temporary: :error) unless item.saved_by_id == query.from.id
      return reply(chat_id, Texts["check.not_sorted"], temporary: :error) if item.category == Taxonomy::UNSORTED
      # The new place is right, but the first one was not, and that is what we count.
      return reply(chat_id, Texts["check.stays_wrong"], temporary: :result) if item.check == NotionStore::WRONG && item.moved?

      @store.update(page_id, check: NotionStore::CORRECT, **first_place(item))
      show_marked(query)
    end

    def mark_wrong(page_id, item)
      return if item.category == Taxonomy::UNSORTED || item.check == NotionStore::WRONG

      @store.update(page_id, check: NotionStore::WRONG, **first_place(item))
    end

    # Links from before we saved it are still in their first place, as far as we know.
    def first_place(item) = item.ai_path.to_s.empty? ? { ai_path: Taxonomy.text(item.path) } : {}

    def show_marked(query)
      message = query.message
      keyboard = message.reply_markup&.inline_keyboard if message.respond_to?(:reply_markup)
      return reply(message.chat.id, Texts["check.marked_button"], temporary: :result) unless keyboard

      edit_buttons(message.chat.id, message.message_id, CheckButtons.marked(keyboard))
    end

    def show_why(chat_id, page_id)
      item = @store.find(page_id)
      return reply(chat_id, Texts["delete.already_deleted"], temporary: :error) unless item

      checked = { NotionStore::CORRECT => Texts["check.correct_button"], NotionStore::WRONG => Texts["check.wrong_button"] }[item.check]
      why = item.why.to_s.empty? ? Texts["check.no_record"] : item.why
      reply(chat_id, Texts["check.why", title: short_title(item), place: Taxonomy.text(item.path), first: (item.ai_path if item.moved?),
                                        checked: checked, why: why], temporary: :list)
    end

    # --- What we save about each answer of the AI ---

    # For NotionStore. Empty when no AI answered.
    # guides: false when the AI only got the rules
    def decision(info, note, result, path, guides: true)
      return {} unless result[:model]

      used = @brain ? @brain.used(link_words(info, note)) : { rules: 0, guides: [] }
      prompt = @brain&.filing_prompt ? @brain.prompt_name : Texts["check.built_in"]
      why = Texts["check.record", reason: result[:reason], second: result[:second_choice], read: what_we_read(info), search: result[:searched],
                                  note: (Log.preview(note, 100) unless note.empty?), rules: used[:rules],
                                  guides: (used[:guides].join(", ") if guides), prompt: prompt, model: result[:model], confidence: result[:confidence]]
      { check: nil, ai_path: Taxonomy.text(path), why: why, prompt: prompt, ai_model: result[:model] }
    end

    def what_we_read(info)
      found = { Texts["check.read_title"] => info.title, Texts["check.read_description"] => info.description,
                Texts["check.read_author"] => info.author, Texts["check.read_text"] => info.text }
              .reject { |_name, value| value.to_s.empty? }.keys
      found.empty? ? Texts["check.read_nothing"] : found.join(", ")
    end

    # --- /review ---

    # It covers the links of everybody, because all use the same prompt. The message stays, so
    # that the user can copy it.
    def show_review(chat_id)
      items = @store.checked
      return reply(chat_id, Texts["check.none"], temporary: :list) if items.empty?

      versions = items.group_by { |item| item.prompt || Texts["check.no_prompt"] }.map { |prompt, links| review_of(prompt, links) }
      reply(chat_id, Texts["check.review", versions: versions.join("\n\n")])
    end

    def review_of(prompt, links)
      wrong = links.select { |item| item.check == NotionStore::WRONG }
      correct = links.size - wrong.size
      mistakes = wrong.group_by { |item| [item.ai_path, (Taxonomy.text(item.path) if item.moved?)] }
                      .sort_by.with_index { |(_places, items), index| [-items.size, index] }.first(MAX_MISTAKES)
      lines = mistakes.map { |(from, to), items| Texts["check.mistake", from: from, to: to, count: items.size, title: short_title(items.first)] }
      Texts["check.version", prompt: prompt, correct: correct, wrong: wrong.size, percent: (100.0 * correct / links.size).round, mistakes: lines.join("\n")]
    end
  end
end
