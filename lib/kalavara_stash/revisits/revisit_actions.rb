require_relative "../telegram/browser"
require_relative "../telegram/numbers"
require_relative "revisit_buttons"
require_relative "revisit_dates"
require_relative "revisit_schedule"

module KalavaraStash
  # The part of MessageHandler that sets, moves and answers revisits.
  module RevisitActions
    NOT_SET_UP = "Revisits are not set up yet. Add NOTION_REVISITS_DB_ID (see the README).".freeze
    REVISIT_GONE = "This revisit does not exist any more.".freeze
    TOO_LATE = "That time is already over. Send a later date.".freeze
    TEST_REVISIT_OFF = "The test revisit button is turned off (see config/features.yml).".freeze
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
      return reply(chat_id, NOT_SET_UP) unless @revisits

      case action
      when "open", "save", "pick", "ask" then press_link_button(query, action, argument, id)
      when "page" then show_page(chat_id, revisits_page(query.from.id, page: argument.to_i), message_id: query.message.message_id)
      else answer_revisit(query, action, argument, id)
      end
    end

    # "✅ 1️⃣" under the unwatched links. page: the list to show again, now without this link.
    def press_watched_button(query, link_id, page)
      chat_id = query.message.chat.id
      return reply(chat_id, NOT_SET_UP) unless @revisits

      item = @store.find(link_id)
      return reply(chat_id, MessageHandler::ALREADY_DELETED) unless item

      @revisits.mark_done(link_id: item.id, title: short_title(item), chat_id: query.from.id)
      view = @browser.open(page, viewer: query.from.id, text: nil, done: item.id)
      view ? show_page(chat_id, view, message_id: query.message.message_id) : reply(chat_id, MessageHandler::OLD_MENU)
    end

    # Buttons that belong to a link. Everybody can have a revisit for every link, but
    # only the person who saved it can use the buttons under the "Saved" message.
    def press_link_button(query, action, choice, link_id)
      chat_id = query.message.chat.id
      # Old messages keep their buttons, also after the feature was turned off.
      return reply(chat_id, TEST_REVISIT_OFF) if choice == "test" && !@test_revisit_minutes

      item = @store.find(link_id)
      return reply(chat_id, MessageHandler::ALREADY_DELETED) unless item

      not_mine = item.saved_by_id != query.from.id
      return ask_when(chat_id, item) if action == "ask" || (not_mine && %w[open save].include?(action))
      return edit_buttons(chat_id, query.message.message_id, RevisitButtons.for_new_link(link_id, test_minutes: @test_revisit_minutes)) if action == "open"

      choose(chat_id, query.from.id, choice, { item: item, action: action, message_id: query.message.message_id })
    end

    def ask_when(chat_id, item)
      reply(chat_id, "When do you want to revisit \"#{short_title(item)}\"?",
            reply_markup: { inline_keyboard: RevisitButtons.choices("pick", item.id, test_minutes: @test_revisit_minutes) })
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
      reply(chat_id, "🧪 Test revisit: it comes between #{due.strftime('%H:%M')} and #{(due + 60).strftime('%H:%M')} JST.")
    end

    def show_choice(chat_id, place, due)
      return edit_buttons(chat_id, place[:message_id], RevisitButtons.for_saved(place[:item].id, due)) if place[:action] == "save"

      edit(chat_id, place[:message_id], due ? revisit_set(place[:item], due) : "No revisit set for \"#{short_title(place[:item])}\".")
    end

    def revisit_set(item, due) = "⏰ Revisit set for \"#{short_title(item)}\": #{RevisitSchedule.describe(due, now)}"

    def remove_revisit(user_id, link_id)
      @revisits.for_link(link_id, user_id).each { |revisit| @revisits.trash(revisit.id) }
    end

    # --- "Custom" ---

    def ask_for_date(chat_id, user_id, place)
      @searching.delete(chat_id) # the next message answers this question
      @fixing.delete([chat_id, user_id])
      @asked_date[[chat_id, user_id]] = place
      reply(chat_id, "When? Send for example #{RevisitDates::EXAMPLES}.",
            reply_markup: bottom_keyboard(chat_id) || { force_reply: true, input_field_placeholder: "5 days" })
    end

    # Returns false when the message is not an answer but a new link.
    def answer_date(chat_id, message, text, place)
      return false if LinkExtractor.extract(text, message.entities || message.caption_entities).urls.any?

      due = RevisitDates.parse(text, today: today)
      if due.nil? || RevisitSchedule.first_status(due, now).nil?
        @asked_date[[chat_id, message.from.id]] = place # ask again
        reply(chat_id, due ? TOO_LATE : "I don't understand this date. Send for example #{RevisitDates::EXAMPLES}.")
      else
        set_revisit(message.from.id, place[:item].id, short_title(place[:item]), due)
        show_choice(chat_id, place, due)
        reply(chat_id, revisit_set(place[:item], due))
      end
      true
    end

    # --- Answering a revisit ---

    def answer_revisit(query, action, argument, id)
      chat_id = query.message.chat.id
      message_id = query.message.message_id
      revisit = @revisits.find(id)
      return reply(chat_id, REVISIT_GONE) unless revisit && revisit.chat_id == query.from.id

      case action
      when "done"
        @revisits.update_status(id, RevisitSchedule::DONE)
        edit(chat_id, message_id, new_heading(query, "✅ Done:", revisit))
      when "tick"
        @revisits.update_status(id, RevisitSchedule::DONE)
        # Notion may need a moment until the list is up to date, so we leave it out ourselves.
        show_page(chat_id, revisits_page(query.from.id, without: revisit.id), message_id: message_id)
      when "snooze" then edit_buttons(chat_id, message_id, RevisitButtons.for_snooze(id))
      when "back" then edit_buttons(chat_id, message_id, RevisitButtons.for_due(id))
      when "later"
        due = RevisitDates.parse(argument, today: today)
        @revisits.move(id, due: due, status: RevisitSchedule::PENDING)
        edit(chat_id, message_id, new_heading(query, "😴 Snoozed until #{RevisitSchedule.describe(due, now)}:", revisit))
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
      edit(chat_id, query.message.message_id, new_heading(query, "🗑 Revisit deleted:", revisit))
    end

    # The text of the revisit with other first words. Telegram sends very old messages
    # without their text.
    def new_heading(query, heading, revisit)
      text = query.message.text if query.message.respond_to?(:text)
      return "#{heading} #{revisit.title}" unless text&.start_with?(RevisitButtons::HEADING)

      lines = text.lines(chomp: true).reject { |line| line == RevisitButtons::LAST }
      lines.join("\n").sub(RevisitButtons::HEADING) { heading }
    end

    # --- /revisits ---

    def show_revisits(chat_id, user_id)
      return reply(chat_id, NOT_SET_UP) unless @revisits

      show_page(chat_id, revisits_page(user_id))
    end

    # without: the id of a revisit that was just marked as done
    def revisits_page(user_id, page: 0, without: nil)
      all = @revisits.open_for(user_id).reject { |revisit| revisit.id == without }
      return Browser::View.new("You have no links to revisit.", []) if all.empty?

      shown = all.each.with_index(1).drop(page * REVISITS_PER_PAGE).first(REVISITS_PER_PAGE)
      pager = []
      pager << RevisitButtons.page("◀ Back", page - 1) if page.positive?
      pager << RevisitButtons.page("Next ▶", page + 1) if all.size > (page + 1) * REVISITS_PER_PAGE
      text = ["Links to revisit\n✅ = done, ⏰ = move", *shown.map { |revisit, number| describe_revisit(revisit, number) }]
      Browser::View.new(text.join("\n\n"), RevisitButtons.rows_for_revisits(shown) + [pager].reject(&:empty?))
    end

    def describe_revisit(revisit, number)
      item = revisit.link_id && @store.find(revisit.link_id)
      date = revisit.due ? revisit.due.strftime("%a %-d %b %Y") : "no date"
      "#{Numbers.emoji(number)} #{revisit.title}\n⏰ #{date}\n#{item ? item.address : '(this link was deleted)'}"
    end

    # Replaces only the buttons under one of our messages.
    def edit_buttons(chat_id, message_id, markup)
      @api.edit_message_reply_markup(chat_id: chat_id, message_id: message_id, reply_markup: markup)
    rescue Telegram::Bot::Exceptions::ResponseError, Faraday::Error => e
      @logger.error("Could not edit the buttons of a message (#{e.class})")
    end
  end
end
