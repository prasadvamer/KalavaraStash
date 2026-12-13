require_relative "../telegram/delete_buttons"
require_relative "../telegram/fix_button"
require_relative "../telegram/numbers"

module KalavaraStash
  # The buttons for setting and answering revisits, and the text of a revisit.
  #
  # The data of a button is "r:action:argument:id", for example "r:save:3d:<link>".
  # Like the delete buttons, they keep working after a restart.
  module RevisitButtons
    # Button => words for RevisitDates ("custom" and "none" are special)
    CHOICES = { "3 days" => "3d", "Friday" => "friday", "1 week" => "1w", "1 month" => "1m",
                "Custom" => "custom", "No revisit" => "none" }.freeze
    SNOOZES = { "Tomorrow" => "1d", "3 days" => "3d", "1 week" => "1w" }.freeze

    # A revisit is HEADING + title, the address, and in the evening LAST.
    HEADING = "⏰ Revisit:".freeze
    LAST = "This was the last message about it. Snooze it to hear from me again.".freeze

    module_function

    # action: "save" under a "Saved" message, "pick" under the question "When?"
    # test_minutes: also show the button for a test revisit after this time (nil: no button)
    def choices(action, link_id, test_minutes: nil)
      all = test_minutes ? CHOICES.merge("🧪 Test revisit (#{test_minutes} min)" => "test") : CHOICES
      all.map { |label, words| button(label, action, words, link_id) }.each_slice(2).to_a
    end

    # Under a new "Saved" message.
    def for_new_link(link_id, test_minutes: nil)
      { inline_keyboard: choices("save", link_id, test_minutes: test_minutes) + [[FixButton.button(link_id), delete_link(link_id)]] }
    end

    # Under a "Saved" message after a choice. due: the date, or nil without a revisit.
    def for_saved(link_id, due = nil)
      label = due ? "⏰ #{due.strftime('%a %-d %b')}" : "⏰ Revisit"
      { inline_keyboard: [[button(label, "open", "-", link_id), FixButton.button(link_id), delete_link(link_id)]] }
    end

    # Rows of "⏰ 1️⃣" (own link) and "📌 2️⃣" (for the link of somebody else).
    # items: [[item, number in the list], ...]
    def rows_for_list(items, viewer)
      items.map { |item, number| button("#{item.saved_by_id == viewer ? '⏰' : '📌'} #{Numbers.emoji(number)}", "ask", "-", item.id) }
           .each_slice(5).to_a
    end

    # Rows of "✅ 1️⃣" under the unwatched links. page: the data of the button that opens
    # the same page again, for example "list:1a2b3c4d.u:222:1".
    # Both must fit into 64 bytes, so the id is written in base64 (22 characters, not 32).
    def rows_for_unwatched(items, page)
      items.map do |item, number|
        id = [[DeleteButtons.plain(item.id)].pack("H*")].pack("m0").tr("+/", "-_").delete("=")
        { text: "✅ #{Numbers.emoji(number)}", callback_data: "w:#{id}:#{page}" }
      end.each_slice(5).to_a
    end

    # [link id, page], or nil if it is not a button from #rows_for_unwatched.
    def parse_unwatched(data)
      id, page = data.to_s.match(/\Aw:([\w-]{22}):((?:new|list|only)\b.+)\z/)&.captures
      [id.tr("-_", "+/").unpack1("m").unpack1("H*"), page] if id
    end

    # Under a revisit.
    def for_due(revisit_id)
      { inline_keyboard: [[button("✅ Done", "done", "-", revisit_id), button("😴 Snooze", "snooze", "-", revisit_id),
                           button("🗑 Delete", "delete", "-", revisit_id)]] }
    end

    def for_snooze(revisit_id)
      { inline_keyboard: [SNOOZES.map { |label, words| button(label, "later", words, revisit_id) },
                          [button("⬅ Back", "back", "-", revisit_id)]] }
    end

    # "✅ 1️⃣" and "⏰ 1️⃣" for each line of /revisits
    def rows_for_revisits(numbered)
      numbered.map do |revisit, number|
        [button("✅ #{Numbers.emoji(number)}", "tick", "-", revisit.id),
         (button("⏰ #{Numbers.emoji(number)}", "ask", "-", revisit.link_id) if revisit.link_id)].compact
      end.each_slice(3).map(&:flatten)
    end

    def page(label, number) = { text: label, callback_data: "r:page:#{number}:-" }

    # ["save", "3d", id], or nil if it is not ours.
    def parse(data)
      data.to_s.match(/\Ar:([a-z]+):([a-z0-9-]{1,10}):(\h{32}|-)\z/)&.captures
    end

    def button(text, action, argument, id)
      { text: text, callback_data: "r:#{action}:#{argument}:#{DeleteButtons.plain(id)}" }
    end

    def delete_link(link_id) = DeleteButtons.button("🗑 Delete", "ask", link_id)
  end
end
