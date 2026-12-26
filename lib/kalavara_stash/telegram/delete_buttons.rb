require_relative "fix_button"
require_relative "numbers"
require_relative "../texts"

module KalavaraStash
  # The buttons and links that let a user delete a saved link.
  #
  # Everything the bot needs is inside the Telegram message itself (the id of the
  # Notion page), so old messages keep working after the bot was restarted.
  module DeleteButtons
    ID = /\h{32}/
    PAGE_URL = %r{\Ahttps://www\.notion\.so/(#{ID})\z}

    module_function

    # Under a "Saved" message, when revisits are not set up.
    def for_saved(page_id)
      { inline_keyboard: [[FixButton.button(page_id), button(Texts["saved.delete_button"], "ask", page_id)]] }
    end

    # Rows of "🗑 1️⃣", "🗑 3️⃣". page_ids: { number in the list => page id }
    def rows_for_list(page_ids)
      page_ids.map { |number, page_id| button(Texts["list_buttons.delete", number: Numbers.emoji(number)], "ask", page_id) }.each_slice(5).to_a
    end

    def confirm(page_id)
      { inline_keyboard: [[button(Texts["delete.yes_button"], "yes", page_id), button(Texts["delete.no_button"], "no", page_id)]] }
    end

    # What a pressed button means: ["ask", page id], or nil if it is not ours.
    def parse(data)
      data.to_s.match(/\A(ask|yes|no):(#{ID})\z/)&.captures
    end

    # Makes the first word of the text ("Saved") a link to the Notion page. When somebody
    # replies to the message, Telegram sends this link back to us.
    def saved_link(page_id, text)
      word = text[/\A[^\s:]+/] || text
      # Telegram counts in UTF-16, where many emoji have the length 2.
      [{ type: "text_link", offset: 0, length: word.encode("UTF-16LE").bytesize / 2, url: "https://www.notion.so/#{plain(page_id)}" }]
    end

    # The page id from a "Saved" message, or nil.
    def page_id_from(message)
      link = (message&.entities || []).find { |entity| entity.type == "text_link" && entity.offset.zero? }
      link && link.url[PAGE_URL, 1]
    end

    # Telegram allows 64 bytes of data in a button. Without the dashes an id has 32.
    def button(text, action, page_id)
      { text: text, callback_data: "#{action}:#{plain(page_id)}" }
    end

    def plain(page_id) = page_id.delete("-")
  end
end
