require_relative "check_buttons"
require_relative "delete_buttons"
require_relative "numbers"
require_relative "../revisits/revisit_buttons"
require_relative "../texts"

module KalavaraStash
  # The number buttons under a list, and the buttons on the page of one link behind them.
  #
  # The data of a button is "action:link:page", for example "i:ASNFZ4mrze8BI0VniavN7w:new:0:0".
  # page is the data of the button that opens the list again. Everything must fit into 64
  # bytes, so the id is written in base64 (22 characters, not 32). Nothing is kept in memory:
  # old buttons still work after a restart.
  module LinkButtons
    PER_ROW = 5
    ACTIONS = { "i" => :open, "m" => :watched, "u" => :unwatched, "d" => :ask_delete, "y" => :delete }.freeze
    LIST = /(?:new|every|find|(?:subs|list|only):\h{8})(?:\.[uw])?:\d{1,20}:\d{1,4}|r:page:\d{1,4}:-/

    module_function

    # Rows of "1️⃣", "2️⃣". items: [[item, number in the list], ...]
    def numbers(items, page)
      rows(items.map { |item, number| button(Numbers.emoji(number), "i", item.id, page) })
    end

    def rows(buttons) = buttons.each_slice(PER_ROW).to_a

    # What this viewer may do with the link.
    # watched: true or false, or nil without revisits. due: the day of the revisit, or nil.
    def actions(link_id, page, own:, watched:, due: nil)
      rows = []
      unless watched.nil?
        seen = watched ? button(Texts["link_buttons.to_do"], "u", link_id, page) : button(Texts["link_buttons.done"], "m", link_id, page)
        rows << [seen]
        rows << [RevisitButtons.button(due ? Texts["link_buttons.move"] : Texts["link_buttons.revisit"], "ask", "-", link_id)]
      end
      rows.push(CheckButtons.row(link_id), [button(Texts["link_buttons.delete"], "d", link_id, page)]) if own
      rows << [back(page)]
    end

    def confirm_delete(link_id, page)
      [[button(Texts["delete.yes_button"], "y", link_id, page), button(Texts["delete.no_button"], "i", link_id, page)]]
    end

    def back(page) = { text: Texts["link_buttons.back"], callback_data: page }

    # [action, link id, page], or nil if it is not ours.
    def parse(data)
      action, id, page = data.to_s.match(/\A([imudy]):([\w-]{22}):(#{LIST})\z/)&.captures
      [ACTIONS.fetch(action), long(id), page] if action
    end

    def button(text, action, link_id, page) = { text: text, callback_data: "#{action}:#{short(link_id)}:#{page}" }

    def short(id) = [[DeleteButtons.plain(id)].pack("H*")].pack("m0").tr("+/", "-_").delete("=")
    def long(id) = id.tr("-_", "+/").unpack1("m").unpack1("H*")
  end
end
