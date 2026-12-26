require_relative "../telegram/browser"
require_relative "../telegram/link_buttons"
require_relative "../telegram/numbers"
require_relative "revisit_buttons"
require_relative "revisit_dates"
require_relative "revisit_schedule"
require_relative "../texts"

module KalavaraStash
  # The part of MessageHandler that sets, moves and answers revisits.
  module RevisitActions
    REVISITS_PER_PAGE = 10

    private

    def now = @clock.call

    def today = RevisitSchedule.today(now)

    # --- While saving a link ---

    # Returns the note without the revisit words, and the date (or nil).
    def split_note(note)
      return [note, nil] unless @revisits

      due, rest = RevisitDates.extract(note, today: today)
      due && RevisitSchedule.first_status(due, now) ? [rest, due] : [note, nil]
    end

    # The link is already saved, so a problem here must not look like a failed save.
    # Returns the date when it worked.
    def set_revisit_for_new_link(user_id, page_id, title, due)
      return unless due

      set_revisit(user_id, page_id, title, due)
      due
    rescue NotionStore::Error => e
      @logger.error(e.message)
      nil
    end

    def saved_buttons(page_id, due)
      return DeleteButtons.for_saved(page_id) unless @revisits

      due ? RevisitButtons.for_saved(page_id, due) : RevisitButtons.for_new_link(page_id, test_minutes: @test_revisit_minutes)
    end

    def set_revisit(user_id, link_id, title, due)
      @revisits.set(link_id: link_id, title: title, chat_id: user_id, due: due,
                     status: RevisitSchedule.first_status(due, now))
    end

    # --- Buttons ---

    def press_revisit_button(query, action, argument, id)
      chat_id = query.message.chat.id
      return reply(chat_id, Texts["revisits.not_set_up"], temporary: :error) unless @revisits

      case action
      when "open", "save", "pick", "ask" then press_link_button(query, action, argument, id)
      when "page" then show_page(chat_id, revisits_page(query.from.id, page: argument.to_i), message_id: query.message.message_id)
      else answer_revisit(query, action, argument, id)
      end
    end

    # "✅ 1️⃣" under the unwatched links of older messages. page: the list to show again, now without this link.
    def press_watched_button(query, link_id, page)
      chat_id = query.message.chat.id
      return reply(chat_id, Texts["revisits.not_set_up"], temporary: :error) unless @revisits

      item = @store.find(link_id)
      return reply(chat_id, Texts["delete.already_deleted"], temporary: :error) unless item

      @revisits.mark_done(link_id: item.id, title: short_title(item), chat_id: query.from.id)
      view = @browser.open(page, viewer: query.from.id, text: nil, done: item.id)
      view ? show_page(chat_id, view, message_id: query.message.message_id) : reply(chat_id, old_menu, temporary: :error)
    end

    # Buttons that belong to a link. Everybody can have a revisit for every link, but
    # only the person who saved it can use the buttons under the "Saved" message.
    def press_link_button(query, action, choice, link_id)
      chat_id = query.message.chat.id
      # Old messages keep their buttons, also after the feature was turned off.
      return reply(chat_id, Texts["revisits.test_off"], temporary: :error) if choice == "test" && !@test_revisit_minutes

      item = @store.find(link_id)
      return reply(chat_id, Texts["delete.already_deleted"], temporary: :error) unless item

      not_mine = item.saved_by_id != query.from.id
      return ask_when(chat_id, item) if action == "ask" || (not_mine && %w[open save].include?(action))
      return edit_buttons(chat_id, query.message.message_id, RevisitButtons.for_new_link(link_id, test_minutes: @test_revisit_minutes)) if action == "open"

      choose(chat_id, query.from.id, choice, { item: item, action: action, message_id: query.message.message_id })
    end

    def ask_when(chat_id, item)
      reply(chat_id, Texts["revisits.ask", title: short_title(item)],
            reply_markup: { inline_keyboard: RevisitButtons.choices("pick", item.id, test_minutes: @test_revisit_minutes) },
            temporary: :list)
    end

    # place: the link, and the message with the buttons that were pressed
    def choose(chat_id, user_id, choice, place)
      return ask_for_date(chat_id, user_id, place) if choice == "custom"

      @asked_date.delete([chat_id, user_id])
      return set_test_revisit(chat_id, user_id, place) if choice == "test"

      due = RevisitDates.parse(choice, today: today) unless choice == "none"
      due ? set_revisit(user_id, place[:item].id, short_title(place[:item]), due) : remove_revisit(user_id, place[:item].id)
      show_choice(chat_id, place, due)
    end

    # To try a real revisit without waiting for 10:00.
    def set_test_revisit(chat_id, user_id, place)
      due = RevisitSchedule.local(now + (@test_revisit_minutes * 60))
      @revisits.set(link_id: place[:item].id, title: short_title(place[:item]), chat_id: user_id, due: due,
                     status: RevisitSchedule::TEST)
      show_choice(chat_id, place, due.to_date)
      reply(chat_id, Texts["revisits.test_set", from: due.strftime(Texts["dates.clock"]), to: (due + 60).strftime(Texts["dates.clock"])],
            temporary: :result)
    end

    def show_choice(chat_id, place, due)
      return edit_buttons(chat_id, place[:message_id], RevisitButtons.for_saved(place[:item].id, due)) if place[:action] == "save"

      edit(chat_id, place[:message_id], due ? revisit_set(place[:item], due) : Texts["revisits.none", title: short_title(place[:item])],
           temporary: :result)
    end

    def revisit_set(item, due) = Texts["revisits.set", title: short_title(item), when: RevisitSchedule.describe(due, now)]

    def remove_revisit(user_id, link_id)
      @revisits.for_link(link_id, user_id).each { |revisit| @revisits.trash(revisit.id) }
    end

    # --- "Custom" ---

    def ask_for_date(chat_id, user_id, place)
      @searching.delete(chat_id) # the next message answers this question
      @fixing.delete([chat_id, user_id])
      @asked_date[[chat_id, user_id]] = place
      reply(chat_id, Texts["revisits.ask_date", examples: Texts["revisits.examples"]],
            reply_markup: bottom_keyboard(chat_id) || { force_reply: true, input_field_placeholder: Texts["revisits.placeholder"] },
            temporary: :list, on_delete: forget(@asked_date, [chat_id, user_id]))
    end

    # Returns false when the message is not an answer but a new link.
    def answer_date(chat_id, message, text, place)
      return false if LinkExtractor.extract(text, message.entities || message.caption_entities).urls.any?

      due = RevisitDates.parse(text, today: today)
      if due.nil? || RevisitSchedule.first_status(due, now).nil?
        @asked_date[[chat_id, message.from.id]] = place.dup # ask again
        @auto_delete&.restart(chat_id, place[:message_id]) # it shows the date in the end
        reply(chat_id, due ? Texts["revisits.too_late"] : Texts["revisits.unclear_date", examples: Texts["revisits.examples"]],
              temporary: :list, on_delete: forget(@asked_date, [chat_id, message.from.id]))
      else
        set_revisit(message.from.id, place[:item].id, short_title(place[:item]), due)
        show_choice(chat_id, place, due)
        reply(chat_id, revisit_set(place[:item], due), temporary: :result)
      end
      true
    end

    # --- Answering a revisit ---

    def answer_revisit(query, action, argument, id)
      chat_id = query.message.chat.id
      message_id = query.message.message_id
      revisit = @revisits.find(id)
      return reply(chat_id, Texts["revisits.gone"], temporary: :error) unless revisit && revisit.chat_id == query.from.id

      case action
      when "show" then show_revisit_without_link(query, revisit, argument.to_i)
      when "done"
        @revisits.update_status(id, RevisitSchedule::DONE)
        edit(chat_id, message_id, new_heading(query, Texts["revisits.done_heading"], revisit))
      when "tick"
        @revisits.update_status(id, RevisitSchedule::DONE)
        # Notion may need a moment until the list is up to date, so we leave it out ourselves.
        show_page(chat_id, revisits_page(query.from.id, without: revisit.id), message_id: message_id)
      when "snooze" then edit_buttons(chat_id, message_id, RevisitButtons.for_snooze(id))
      when "back" then edit_buttons(chat_id, message_id, RevisitButtons.for_due(id))
      when "later"
        due = RevisitDates.parse(argument, today: today)
        @revisits.move(id, due: due, status: RevisitSchedule::PENDING)
        edit(chat_id, message_id, new_heading(query, Texts["revisits.snoozed_heading", when: RevisitSchedule.describe(due, now)], revisit))
      when "delete" then delete_from_revisit(query, revisit)
      end
    end

    # An own link: the usual question, and "Yes" also removes the revisit.
    # The link of somebody else stays, only the revisit goes.
    def delete_from_revisit(query, revisit)
      chat_id = query.message.chat.id
      item = revisit.link_id && @store.find(revisit.link_id)
      return ask_to_delete(chat_id, query.from.id, item.id) if item && item.saved_by_id == query.from.id

      @revisits.trash(revisit.id)
      edit(chat_id, query.message.message_id, new_heading(query, Texts["revisits.deleted_heading"], revisit))
    end

    # The text of the revisit with other first words. Telegram sends very old messages
    # without their text.
    def new_heading(query, heading, revisit)
      text = query.message.text if query.message.respond_to?(:text)
      old_heading = Texts["revisits.due_heading"]
      return "#{heading} #{revisit.title}" unless text&.start_with?(old_heading)

      heading + text.delete_prefix(old_heading).delete_suffix(Texts["revisits.last"]).rstrip
    end

    # --- /revisits ---

    def show_revisits(chat_id, user_id)
      return reply(chat_id, Texts["revisits.not_set_up"], temporary: :error) unless @revisits

      show_page(chat_id, revisits_page(user_id))
    end

    # without: the id of a revisit that was just marked as done
    # without_link: the id of a link that was just deleted
    def revisits_page(user_id, page: 0, without: nil, without_link: nil)
      all = @revisits.open_for(user_id).reject do |revisit|
        revisit.id == without || (without_link && revisit.link_id && DeleteButtons.plain(revisit.link_id) == DeleteButtons.plain(without_link))
      end
      return Browser::View.new(Texts["revisits.empty"], []) if all.empty?

      page = page.clamp(0, (all.size - 1) / REVISITS_PER_PAGE)
      shown = all.each.with_index(1).drop(page * REVISITS_PER_PAGE).first(REVISITS_PER_PAGE)
      pager = []
      pager << RevisitButtons.page(Texts["list_buttons.back"], page - 1) if page.positive?
      pager << RevisitButtons.page(Texts["list_buttons.next"], page + 1) if all.size > (page + 1) * REVISITS_PER_PAGE
      shown = shown.map { |revisit, number| [revisit, number, revisit.link_id && @store.find(revisit.link_id)] }
      text = [Texts["revisits.list_heading"], *shown.map { |line| describe_revisit(*line) }]
      buttons = shown.map { |revisit, number, item| revisit_number(revisit, number, item, page) }
      Browser::View.new(text.join("\n\n"), LinkButtons.rows(buttons) + [pager].reject(&:empty?))
    end

    # Shows the link, or the revisit when the link was deleted.
    def revisit_number(revisit, number, item, page)
      label = Numbers.emoji(number)
      item ? LinkButtons.button(label, "i", item.id, "r:page:#{page}:-") : RevisitButtons.button(label, "show", page, revisit.id)
    end

    def show_revisit_without_link(query, revisit, page)
      text = selected(query, revisit.title, revisit: revisit.due&.strftime(Texts["dates.long"]))
      show_under_list(query, text, text, RevisitButtons.for_deleted_link(revisit.id, page))
    end

    def describe_revisit(revisit, number, item)
      Texts["revisits.list_item", number: Numbers.emoji(number), title: revisit.title,
                                  date: revisit.due ? revisit.due.strftime(Texts["dates.long"]) : Texts["revisits.no_date"],
                                  address: item ? item.address : Texts["revisits.deleted_address"]]
    end

    # Replaces only the buttons under one of our messages.
    def edit_buttons(chat_id, message_id, markup)
      @api.edit_message_reply_markup(chat_id: chat_id, message_id: message_id, reply_markup: markup)
    rescue Telegram::Bot::Exceptions::ResponseError, Faraday::Error => e
      @logger.error("Could not edit the buttons of a message (#{e.class})")
    end
  end
end
