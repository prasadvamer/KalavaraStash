require "digest"
require_relative "bottom_keyboard"
require_relative "delete_buttons"
require_relative "numbers"
require_relative "scope"
require_relative "../revisits/revisit_buttons"
require_relative "../categorizer/taxonomy"

module KalavaraStash
  # Builds the pages that show categories and links, with the buttons under them.
  #
  # A button carries everything that is needed to build the next page, for example
  # "list:1a2b3c4d:222:1" = all links in a branch of the tree, user 222, second page.
  # Telegram allows only 64 bytes, so we use a short code instead of the long path of the
  # branch. Nothing is kept in memory: old buttons still work after a restart.
  #
  # In all methods, user_id says whose links to show (nil = everyone), and viewer
  # is the id of the user who looks at the page.
  class Browser
    # text and the rows of buttons below it
    View = Struct.new(:text, :rows)

    PAGE_SIZE = 10
    NOTHING_SAVED = "Nothing saved yet. Send me a link!".freeze
    # subs: open a branch, list: all links in it, only: the links that are in no deeper branch
    BUTTON = /\A(?:(cats|new|find)|(subs|list|only):(\h{8})):(\d{1,20}):(\d{1,4})\z/
    SEARCH_HEADING = /\AResults for "(.*)" \(/

    # revisits: true shows the buttons for setting a revisit.
    def initialize(store:, taxonomy:, users:, revisits: false)
      @store = store
      @taxonomy = taxonomy
      @users = users
      @revisits = revisits
    end

    # The page behind a button, or nil when the button is too old.
    # text: the message above the button. The word of a search is only there.
    def open(data, viewer:, text:)
      page_kind, branch_kind, code, user_id, page = data.to_s.match(BUTTON)&.captures
      return unless user_id

      options = { user_id: (user_id.to_i unless user_id == "0"), viewer: viewer, page: page.to_i }
      if branch_kind
        path = @taxonomy.branches.find { |branch| code(branch) == code }
        return unless path
        return branch(path, **options) if branch_kind == "subs"

        return links(path, only: branch_kind == "only", **options)
      end

      case page_kind
      when "cats" then categories(**options)
      when "new" then recent(**options)
      when "find"
        word = text.to_s[SEARCH_HEADING, 1]
        search(word, **options) if word
      end
    end

    # --- Categories ---

    def categories(user_id:, viewer:, page: 0)
      return View.new(NOTHING_SAVED, []) if @taxonomy.empty?

      choices(heading("Categories", user_id, viewer), branch_buttons(tree_of(user_id), [], user_id), "cats", user_id, page)
    end

    # The next level of the tree, or the links when there is no deeper level.
    def branch(path, user_id:, viewer:, page: 0)
      tree = tree_of(user_id)
      # Somebody else can have deeper branches here, then the page says "nothing found".
      return links(path, user_id: user_id, viewer: viewer, page: page) if @taxonomy.children(path).empty?

      buttons = branch_buttons(tree, path, user_id)
      direct = tree.direct(path)
      buttons << button("Only in #{path.last} (#{direct})", "only:#{code(path)}", user_id) if direct.positive?
      view = choices(heading(Taxonomy.text(path), user_id, viewer), buttons, "subs:#{code(path)}", user_id, page)
      view.rows.unshift([button("All in #{path.last} (#{tree.total(path)})", "list:#{code(path)}", user_id)]) if buttons.any?
      view.rows << back(path, user_id)
      view
    end

    # --- Links ---

    def recent(user_id:, viewer:, page: 0)
      results("Latest links", "new", user_id, viewer, page) { |options| @store.latest(**options) }
    end

    def search(word, user_id:, viewer:, page: 0)
      results("Results for \"#{word}\"", "find", user_id, viewer, page) { |options| @store.search(word, **options) }
    end

    # only: leave out the links in deeper branches
    def links(path, user_id:, viewer:, page: 0, only: false)
      title = "#{'Only in ' if only}#{Taxonomy.text(path)}"
      view = results(title, "#{only ? 'only' : 'list'}:#{code(path)}", user_id, viewer, page) do |options|
        @store.in_branch(path, only: only, **options)
      end
      # Back to the page with the button for this list.
      view.rows << (@taxonomy.children(path).any? ? [up(path, user_id), back_to_categories(user_id)] : back(path, user_id))
      view
    end

    private

    # A page of links. The block gets the options for the store.
    def results(title, target, user_id, viewer, page)
      # One more than we show, to know if there is a next page.
      found = yield({ user_id: user_id, offset: page * PAGE_SIZE, limit: PAGE_SIZE + 1 })
      items = found.first(PAGE_SIZE).each.with_index(page * PAGE_SIZE + 1).to_a

      top = heading(title, user_id, viewer)
      top += ", page #{page + 1}" if page.positive?
      text = items.empty? ? "#{top}: nothing found." : [top, *items.map { |item, number| describe(item, number) }].join("\n\n")

      # Delete buttons only for the links of the viewer.
      own = items.select { |item, _number| item.saved_by_id == viewer }
      rows = people(target, user_id) + DeleteButtons.rows_for_list(own.to_h { |item, number| [number, item.id] })
      rows += RevisitButtons.rows_for_list(items, viewer) if @revisits
      View.new(text, rows + pager(target, user_id, page, more: found.size > PAGE_SIZE))
    end

    def describe(item, number)
      "#{Numbers.emoji(number)} #{item.title} — #{@users.name(item.saved_by_id)}\n#{Taxonomy.text(item.path)}\n#{item.url}"
    end

    # A page of buttons to choose from.
    def choices(top, buttons, target, user_id, page)
      return View.new("#{top}: nothing found.", []) if buttons.empty?

      rows = buttons.drop(page * PAGE_SIZE).first(PAGE_SIZE).each_slice(2).to_a
      View.new("#{top}\nTap one to open it.",
               rows + pager(target, user_id, page, more: buttons.size > (page + 1) * PAGE_SIZE))
    end

    def heading(title, user_id, viewer)
      whose = if user_id.nil? then (@users.tailored? ? @users.all_names : "everyone")
              elsif user_id == viewer then "only mine"
              else "only #{@users.name(user_id)}"
              end
      "#{title} (#{whose})"
    end

    # "👥 All", "PersonA", "PersonB": whose links to show. Not needed for a single user.
    # Tailored mode has another word for "👥 All", or no such button for two people.
    def people(target, user_id)
      ids = @users.known_ids
      return [] if ids.size < 2
      return [two_people(target, user_id, ids)] if @users.two?

      all = BottomKeyboard.all_label(@users)
      buttons = [nil, *ids].map do |id|
        label = id ? @users.name(id) : all
        id == user_id ? { text: "✓ #{label}", callback_data: "none" } : button(label, target, id)
      end
      buttons.each_slice(4).to_a
    end

    # "✓ A", "✓ B" is both. Switches, like the buttons at the bottom of the chat.
    def two_people(target, user_id, ids)
      ids.map do |id|
        shown = user_id.nil? || user_id == id
        button("#{'✓ ' if shown}#{@users.name(id)}", target, Scope.switch(user_id, id, users: @users, on: !shown))
      end
    end

    def pager(target, user_id, page, more:)
      buttons = []
      buttons << button("◀ Back", target, user_id, page - 1) if page.positive?
      buttons << button("Next ▶", target, user_id, page + 1) if more
      buttons.empty? ? [] : [buttons]
    end

    def back_to_categories(user_id) = button("⬅ Categories", "cats", user_id)

    def button(text, target, user_id, page = 0)
      { text: text, callback_data: "#{target}:#{user_id || 0}:#{page}" }
    end

    # One button for each branch of the next level.
    def branch_buttons(tree, path, user_id)
      tree.children(path).map { |name, count| button("#{name} (#{count})", "subs:#{code(path + [name])}", user_id) }
    end

    # One level up, and to the start.
    def back(path, user_id)
      [(up(path[0..-2], user_id) if path.size > 1), back_to_categories(user_id)].compact
    end

    def up(path, user_id) = button("⬅ #{path.last}", "subs:#{code(path)}", user_id)

    # The tree in memory counts everyone's links. For one person we count again.
    def tree_of(user_id) = user_id ? Taxonomy.from_items(@store.all(user_id: user_id)) : @taxonomy

    def code(path) = Digest::SHA256.hexdigest(Taxonomy.text(path))[0, 8]
  end
end
