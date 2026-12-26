require_relative "../telegram/check_buttons"
require_relative "../telegram/delete_buttons"
require_relative "../texts"

module KalavaraStash
  # The buttons for setting and answering revisits, and the text of a revisit.
  #
  # The data of a button is "r:action:argument:id", for example "r:save:3d:<link>".
  # Like the delete buttons, they keep working after a restart.
  module RevisitButtons
    # Label in "revisit_buttons" => words for RevisitDates ("custom" and "none" are special)
    CHOICES = { "three_days" => "3d", "friday" => "friday", "one_week" => "1w", "one_month" => "1m",
                "custom" => "custom", "none" => "none" }.freeze
    SNOOZES = { "tomorrow" => "1d", "three_days" => "3d", "one_week" => "1w" }.freeze

    module_function

    # action: "save" under a "Saved" message, "pick" under the question "When?"
    # test_minutes: also show the button for a test revisit after this time (nil: no button)
    def choices(action, link_id, test_minutes: nil)
      all = test_minutes ? CHOICES.merge("test" => "test") : CHOICES
      all.map { |name, words| button(Texts["revisit_buttons.#{name}", minutes: test_minutes], action, words, link_id) }.each_slice(2).to_a
    end

    # Under a new "Saved" message.
    def for_new_link(link_id, test_minutes: nil)
      { inline_keyboard: choices("save", link_id, test_minutes: test_minutes) + [CheckButtons.row(link_id), [delete_link(link_id)]] }
    end

    # Under a "Saved" message after a choice. due: the date, or nil without a revisit.
    def for_saved(link_id, due = nil)
      label = due ? Texts["revisit_buttons.day", date: due.strftime(Texts["dates.short"])] : Texts["revisit_buttons.no_day"]
      { inline_keyboard: [CheckButtons.row(link_id), [button(label, "open", "-", link_id), delete_link(link_id)]] }
    end

    # "✅ 1️⃣" under the unwatched links of older messages, for example "w:<link>:new.u:0:0".
    # Returns [link id, page], or nil if it is not such a button.
    def parse_unwatched(data)
      id, page = data.to_s.match(/\Aw:([\w-]{22}):((?:new|list|only)\b.+)\z/)&.captures
      [id.tr("-_", "+/").unpack1("m").unpack1("H*"), page] if id
    end

    # Under a revisit.
    def for_due(revisit_id)
      { inline_keyboard: [[button(Texts["revisit_buttons.done"], "done", "-", revisit_id), button(Texts["revisit_buttons.snooze"], "snooze", "-", revisit_id),
                           button(Texts["revisit_buttons.delete"], "delete", "-", revisit_id)]] }
    end

    def for_snooze(revisit_id)
      { inline_keyboard: [SNOOZES.map { |name, words| button(Texts["revisit_buttons.#{name}"], "later", words, revisit_id) },
                          [button(Texts["revisit_buttons.back"], "back", "-", revisit_id)]] }
    end

    # The page of one revisit whose link was deleted. page: the page of /revisits
    def for_deleted_link(revisit_id, page)
      [[button(Texts["revisit_buttons.done"], "tick", "-", revisit_id)], [page(Texts["link_buttons.back"], page)]]
    end

    def page(label, number) = { text: label, callback_data: "r:page:#{number}:-" }

    # ["save", "3d", id], or nil if it is not ours.
    def parse(data)
      data.to_s.match(/\Ar:([a-z]+):([a-z0-9-]{1,10}):(\h{32}|-)\z/)&.captures
    end

    def button(text, action, argument, id)
      { text: text, callback_data: "r:#{action}:#{argument}:#{DeleteButtons.plain(id)}" }
    end

    def delete_link(link_id) = DeleteButtons.button(Texts["saved.delete_button"], "ask", link_id)
  end
end
