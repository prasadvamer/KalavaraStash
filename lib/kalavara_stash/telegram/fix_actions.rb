require_relative "../categorizer/categorizer"
require_relative "fix_button"

module KalavaraStash
  # The part of MessageHandler that corrects a saved link: the user presses "✏️ Fix", says in
  # normal words what is wrong, and the AI files the link again.
  module FixActions
    FIX_EXAMPLE = "Send it in your own words, for example: \"This is about the movie, put it in Movies\".".freeze

    private

    def ask_for_correction(chat_id, user_id, page_id)
      item = @store.find(page_id)
      return reply(chat_id, MessageHandler::ALREADY_DELETED) unless item
      return reply(chat_id, "Only #{@users.name(item.saved_by_id)} can fix this link.") unless item.saved_by_id == user_id

      # The next message answers this question, and no other one.
      @searching.delete(chat_id)
      @asked_date.delete([chat_id, user_id])
      @fixing[[chat_id, user_id]] = page_id
      reply(chat_id, "What should I change about \"#{short_title(item)}\"?\n#{FIX_EXAMPLE}",
            reply_markup: bottom_keyboard(chat_id) || { force_reply: true, input_field_placeholder: "A few words" })
    end

    # Returns false when the message is not an answer but a new link.
    def answer_fix(chat_id, message, text, page_id)
      return false if LinkExtractor.extract(text, message.entities || message.caption_entities).urls.any?

      text = text.strip
      if text.empty? # for example a sticker: ask again
        @fixing[[chat_id, message.from.id]] = page_id
        reply(chat_id, FIX_EXAMPLE)
      else
        fix_link(chat_id, message.from.id, page_id, text)
      end
      true
    end

    def fix_link(chat_id, user_id, page_id, correction)
      item = @store.find(page_id)
      return reply(chat_id, MessageHandler::ALREADY_DELETED) unless item

      @api.send_chat_action(chat_id: chat_id, action: "typing")
      result = categorize_again(item, correction)
      path = place_for(result[:path])
      place = Taxonomy.text(path)
      @store.update(page_id, **result.slice(*MessageHandler::ANSWER_FIELDS), path: path)
      @logger.info("Fixed: #{place}, #{Log.preview(result[:title], 50)} (page #{page_id})")
      @taxonomy.move(item.path, path)

      remembered = remember_rule("For links like \"#{short_title(item)[0, 80]}\" (now #{place}): #{correction}")
      # It starts with "Saved", so that a reply with /delete works here too.
      lines = ["Saved: #{place}", result[:summary], "✏️ Fixed.#{' I will remember this.' if remembered}"]
      reply(chat_id, lines.join("\n"), entities: DeleteButtons.saved_link(page_id), reply_markup: fixed_buttons(page_id))
      learn_in_background(chat_id, path, result)
    rescue Categorizer::Error => e
      @logger.error("AI failed while fixing a link: #{e.message}")
      @fixing[[chat_id, user_id]] = page_id # the next message is another try
      reply(chat_id, "#{e.message} Nothing was changed. Send your correction again to retry.")
    end

    def categorize_again(item, correction)
      info = @metadata.fetch(item.url.to_s)
      saved_as = { title: item.title, path: Taxonomy.text(item.path) }
      @categorizer.categorize(info, note: item.note.to_s, categories: @taxonomy.for_ai,
                                    brain: knowledge_for(info, item.title, item.note, correction),
                                    correction: { text: correction, saved_as: saved_as })
    end

    def fixed_buttons(page_id)
      @revisits ? RevisitButtons.for_saved(page_id) : DeleteButtons.for_saved(page_id)
    end
  end
end
