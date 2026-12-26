require_relative "browser"
require_relative "link_buttons"
require_relative "numbers"
require_relative "../revisits/revisit_schedule"
require_relative "../texts"

module KalavaraStash
  # The part of MessageHandler for one link of a list, after a tap on its number. The list
  # stays, the link comes below it, and the buttons of the link replace those of the list.
  # "Back" shows the list alone again.
  module LinkActions
    private

    # page: the data of the button that opens the list again
    def press_list_button(query, action, link_id, page)
      chat_id = query.message.chat.id
      item = @store.find(link_id)
      return reply(chat_id, Texts["delete.already_deleted"], temporary: :error) unless item

      case action
      when :open then show_link(query, item, page)
      when :watched, :unwatched then mark_link(query, item, page, watched: action == :watched)
      when :ask_delete, :delete
        # Everybody in a group can press the button, so we check the owner each time.
        return reply(chat_id, not_yours(item), temporary: :error) unless item.saved_by_id == query.from.id

        action == :delete ? delete_from_list(query, item, page) : ask_to_delete_here(query, item, page)
      end
    end

    # watched: what the viewer just chose. Notion may need a moment until it knows.
    def show_link(query, item, page, watched: nil)
      if @revisits
        revisits = @revisits.for_link(item.id, query.from.id)
        watched = revisits.any? { |revisit| revisit.status == RevisitSchedule::DONE } if watched.nil?
        due = revisits.find { |revisit| RevisitSchedule::OPEN.include?(revisit.status) }&.due unless watched
      end
      state = { done: (Texts["lists.done"] if watched), revisit: due&.strftime(Texts["dates.long"]) }
      show_under_list(query, selected(query, item.title, **state), full_link(item, **state), LinkButtons.actions(item.id, page, own: item.saved_by_id == query.from.id, watched: watched, due: due))
    end

    def mark_link(query, item, page, watched:)
      user_id = query.from.id
      return reply(query.message.chat.id, Texts["revisits.not_set_up"], temporary: :error) unless @revisits

      if watched
        @revisits.mark_done(link_id: item.id, title: short_title(item), chat_id: user_id)
      else
        # A revisit that is still to come stays.
        @revisits.for_link(item.id, user_id).each { |revisit| @revisits.trash(revisit.id) if revisit.status == RevisitSchedule::DONE }
      end
      show_link(query, item, page, watched: watched)
    end

    def ask_to_delete_here(query, item, page)
      question = Texts["delete.ask", title: short_title(item)]
      show_under_list(query, "#{selected(query, item.title)}\n#{question}", question, LinkButtons.confirm_delete(item.id, page))
    end

    def delete_from_list(query, item, page)
      chat_id = query.message.chat.id
      trash_link(query.from.id, item)
      # The last link of a branch: the branch is gone too.
      view = list_page(query, page, without: item.id) || @browser.categories(user_id: chosen_scope(query.from.id), viewer: query.from.id, seen: chosen_seen(query.from.id))
      show_page(chat_id, view, message_id: query.message.message_id)
      reply(chat_id, Texts["delete.done", title: short_title(item)], temporary: :result)
    end

    # without: the id of a link that was just deleted
    def list_page(query, page, without:)
      number = page[/\Ar:page:(\d+):/, 1]
      return @browser.open(page, viewer: query.from.id, text: message_text(query), without: without) unless number

      revisits_page(query.from.id, page: number.to_i, without_link: without)
    end

    # The short text below the list, which already shows the rest.
    def selected(query, title, done: nil, revisit: nil)
      Texts["lists.selected", number: selected_number(query), title: title, done: done, revisit: revisit]
    end

    # For a message without the list.
    def full_link(item, done:, revisit:)
      Texts["lists.link", title: item.title, name: @users.name(item.saved_by_id), category: Taxonomy.text(item.path),
                          done: done, revisit: revisit, address: item.address]
    end

    # The number on the button that was tapped, or the one that is already below the list.
    def selected_number(query)
      keyboard = query.message.reply_markup&.inline_keyboard if query.message.respond_to?(:reply_markup)
      label = keyboard.to_a.flatten.find { |button| button.callback_data == query.data }&.text
      return label if label&.match?(/\A#{Numbers::EMOJI}\z/)

      list_and_selected(query).last.to_s[/\A\S+ (#{Numbers::EMOJI}) /, 1]
    end

    def list_and_selected(query) = message_text(query).to_s.split("\n\n#{Texts["lists.separator"]}\n", 2).values_at(0, 1)

    # Puts the short text below the list, in place of an older one. Without the list, or when
    # it is too long, the full text comes alone. Then the first line of the list stays: the
    # word of a search is only there.
    def show_under_list(query, short, full, rows)
      # The buttons of the deeper branches go away, so the line about them goes too.
      list = list_and_selected(query).first&.delete_suffix("\n\n#{Texts["lists.choose_or_number"]}")
      line = Texts["lists.separator"]
      text = list ? "#{list}\n\n#{line}\n#{short}" : full
      text = "#{list.lines.first.chomp}\n\n#{line}\n#{full}" if text.size > MessageHandler::MESSAGE_LIMIT
      show_page(query.message.chat.id, Browser::View.new(text, rows), message_id: query.message.message_id)
    end

    # Telegram sends very old messages without their text.
    def message_text(query) = (query.message.text if query.message.respond_to?(:text))
  end
end
