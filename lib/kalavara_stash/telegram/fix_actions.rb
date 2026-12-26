require_relative "../categorizer/categorizer"
require_relative "../texts"

module KalavaraStash
  # The part of MessageHandler that corrects a saved link: the user presses "❌ Wrong", says in
  # normal words what is wrong, and the AI files the link again.
  module FixActions
    private

    def ask_for_correction(chat_id, user_id, page_id)
      item = @store.find(page_id)
      return reply(chat_id, Texts["delete.already_deleted"], temporary: :error) unless item
      return reply(chat_id, Texts["fix.not_yours", name: @users.name(item.saved_by_id)], temporary: :error) unless item.saved_by_id == user_id

      mark_wrong(page_id, item)
      # The next message answers this question, and no other one.
      @searching.delete(chat_id)
      @asked_date.delete([chat_id, user_id])
      @fixing[[chat_id, user_id]] = page_id
      reply(chat_id, Texts["fix.ask", title: short_title(item), example: Texts["fix.example"]],
            reply_markup: bottom_keyboard(chat_id) || { force_reply: true, input_field_placeholder: Texts["general.few_words"] },
            temporary: :list, on_delete: forget(@fixing, [chat_id, user_id]))
    end

    # Returns false when the message is not an answer but a new link.
    def answer_fix(chat_id, message, text, page_id)
      return false if LinkExtractor.extract(text, message.entities || message.caption_entities).urls.any?

      text = text.strip
      if text.empty? # for example a sticker: ask again
        @fixing[[chat_id, message.from.id]] = page_id.dup # a new question
        reply(chat_id, Texts["fix.example"], temporary: :list, on_delete: forget(@fixing, [chat_id, message.from.id]))
      else
        fix_link(chat_id, message.from.id, page_id, text)
      end
      true
    end

    def fix_link(chat_id, user_id, page_id, correction)
      item = @store.find(page_id)
      return reply(chat_id, Texts["delete.already_deleted"], temporary: :error) unless item

      @api.send_chat_action(chat_id: chat_id, action: "typing")
      result = categorize_again(item, correction)
      path = place_for(result[:path])
      place = Taxonomy.text(path)
      @store.update(page_id, **result.slice(*MessageHandler::ANSWER_FIELDS), path: path)
      @logger.info("Fixed: #{place}, #{Log.preview(result[:title], 50)} (page #{page_id})")
      @taxonomy.move(item.path, path)

      remembered = remember_rule("For links like \"#{short_title(item)[0, 80]}\" (now #{place}): #{correction}")
      text = Texts["fix.done", place: place, summary: result[:summary], remembered: (Texts["fix.remembered"] if remembered)]
      # With the link to Notion, a reply with /delete works here too.
      reply(chat_id, text, entities: DeleteButtons.saved_link(page_id, text), reply_markup: fixed_buttons(page_id))
      learn_in_background(chat_id, path, result)
    rescue Categorizer::Error => e
      @logger.error("AI failed while fixing a link: #{e.message}")
      @fixing[[chat_id, user_id]] = page_id.dup # the next message is another try
      reply(chat_id, Texts["fix.failed", problem: e.message], temporary: :list, on_delete: forget(@fixing, [chat_id, user_id]))
    end

    def categorize_again(item, correction)
      info, note = saved_info(item)
      saved_as = { title: item.title, path: Taxonomy.text(item.path) }
      categorize_with_search(info, note: note, categories: @taxonomy.for_ai,
                                   brain: knowledge_for(info, item.title, item.note, correction),
                                   filing: @brain&.filing_prompt,
                                   correction: { text: correction, saved_as: saved_as })
    end

    def fixed_buttons(page_id)
      @revisits ? RevisitButtons.for_saved(page_id) : DeleteButtons.for_saved(page_id)
    end
  end
end
