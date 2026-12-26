require "digest"
require_relative "bottom_keyboard"
require_relative "delete_buttons"
require_relative "numbers"
require_relative "scope"
require_relative "../revisits/revisit_buttons"
require_relative "../categorizer/taxonomy"
require_relative "../texts"

module KalavaraStash
  # Builds the pages that show categories and links, with the buttons under them.
  #
  # A button carries everything that is needed to build the next page, for example
  # "list:1a2b3c4d:222:1" = all links in a branch of the tree, user 222, second page.
  # Telegram allows only 64 bytes, so we use a short code instead of the long path of the
  # branch. Nothing is kept in memory: old buttons still work after a restart.
  #
  # In all methods, user_id says whose links to show (nil = everyone), and viewer
  # is the id of the user who looks at the page. seen: "w" shows only the links that the
  # viewer marked as done, "u" only the others, nil both.
  class Browser
    # text and the rows of buttons below it
    View = Struct.new(:text, :rows)

    PAGE_SIZE = 10
    # subs: open a branch, list: all links in it, only: the links that are in no deeper branch
    # ".u" or ".w" behind it: see "seen" above
    BUTTON = /\A(?:(cats|new|find)|(subs|list|only):(\h{8}))(?:\.([uw]))?:(\d{1,20}):(\d{1,4})\z/

    # The two groups, and the keys of their names
    SEEN = { "u" => "lists.unwatched", "w" => "lists.watched" }.freeze

    # Telegram has no setting for the size of the text on a button, so category names are
    # cut, and short ones share a row.
    NAME_LENGTH = 14
    SHORT_LABEL = 12

    # revisits: a RevisitStore, or nil to hide the buttons that need it.
    def initialize(store:, taxonomy:, users:, revisits: nil)
      @store = store
      @taxonomy = taxonomy
      @users = users
      @revisits = revisits
    end

    # The page behind a button, or nil when the button is too old.
    # text: the message above the button. The word of a search is only there.
    # done: the id of a link that was just marked as done, for a list of links. Notion may
    # need a moment until it knows.
    def open(data, viewer:, text:, done: nil)
      page_kind, branch_kind, code, seen, user_id, page = data.to_s.match(BUTTON)&.captures
      return unless user_id

      options = { user_id: (user_id.to_i unless user_id == "0"), viewer: viewer, page: page.to_i }
      pages = { **options, seen: (seen if @revisits) } # old buttons stay when revisits are turned off
      if branch_kind
        path = @taxonomy.branches.find { |branch| code(branch) == code }
        return unless path
        return branch(path, **pages) if branch_kind == "subs"

        return links(path, only: branch_kind == "only", done: done, **pages)
      end

      case page_kind
      when "cats" then categories(**pages)
      when "new" then recent(done: done, **pages)
      when "find"
        heading = Texts.pattern("lists.heading", last: :whose, title: "lists.search")
        word = text.to_s.match(heading)&.[](:word)
        search(word, **options) if word
      end
    end

    # --- Categories ---

    def categories(user_id:, viewer:, page: 0, seen: nil)
      return View.new(Texts["lists.nothing_saved"], []) if @taxonomy.empty?

      groups = by_seen(user_id, viewer)
      view = choices(heading(Texts["lists.categories"], user_id, viewer, seen),
                     branch_buttons(tree_of(user_id, groups, seen), [], user_id, seen), target("cats", nil, seen), user_id, page)
      view.rows.unshift([button(Texts["list_buttons.all", count: groups[seen].size], target("new", nil, seen), user_id)]) if seen && groups[seen].any?
      view.rows.unshift(*seen_buttons("cats", nil, user_id, seen, groups))
      view
    end

    # The next level of the tree, or the links when there is no deeper level.
    def branch(path, user_id:, viewer:, page: 0, seen: nil)
      # Somebody else can have deeper branches here, then the page says "nothing found".
      return links(path, user_id: user_id, viewer: viewer, page: page, seen: seen) if @taxonomy.children(path).empty?

      groups = by_seen(user_id, viewer, path)
      tree = tree_of(user_id, groups, seen)
      buttons = branch_buttons(tree, path, user_id, seen)
      direct = tree.direct(path)
      buttons << button(Texts["list_buttons.only_here", count: direct], target("only", path, seen), user_id) if direct.positive?
      view = choices(heading(Taxonomy.text(path), user_id, viewer, seen), buttons, target("subs", path, seen), user_id, page)
      view.rows.unshift([button(Texts["list_buttons.all", count: tree.total(path)], target("list", path, seen), user_id)]) if buttons.any?
      view.rows.unshift(*seen_buttons("subs", path, user_id, seen, groups))
      view.rows << back(path, user_id, seen)
      view
    end

    # --- Links ---

    def recent(user_id:, viewer:, page: 0, seen: nil, done: nil)
      view = results(Texts["lists.latest"], "new", user_id, viewer, page, seen: seen, done: done) { |options| @store.latest(**options) }
      view.rows << [back_to_categories(user_id, seen)] if seen
      view
    end

    def search(word, user_id:, viewer:, page: 0)
      results(Texts["lists.search", word: word], "find", user_id, viewer, page) { |options| @store.search(word, **options) }
    end

    # only: leave out the links in deeper branches
    def links(path, user_id:, viewer:, page: 0, only: false, seen: nil, done: nil)
      title = Taxonomy.text(path)
      title = Texts["lists.only_in", category: title] if only
      view = results(title, only ? "only" : "list", user_id, viewer, page, path: path, seen: seen, done: done) do |options|
        @store.in_branch(path, only: only, **options)
      end
      # Back to the page with the button for this list.
      view.rows << (@taxonomy.children(path).any? ? [up(path, user_id, seen), back_to_categories(user_id, seen)] : back(path, user_id, seen))
      view
    end

    private

    # A page of links. The block gets the options for the store. With seen we choose the
    # links ourselves, because only the revisits know what is done.
    def results(title, kind, user_id, viewer, page, path: nil, seen: nil, done: nil)
      if seen
        groups = by_seen(user_id, viewer, path, only: kind == "only", done: done)
        # The last link of the last page can be gone.
        page = page.clamp(0, [groups[seen].size - 1, 0].max / PAGE_SIZE)
      end
      target = target(kind, path, seen)
      offset = page * PAGE_SIZE
      # One more than we show, to know if there is a next page.
      found = if seen then groups[seen].drop(offset).first(PAGE_SIZE + 1)
              else yield({ user_id: user_id, offset: offset, limit: PAGE_SIZE + 1 })
              end
      items = found.first(PAGE_SIZE).each.with_index(page * PAGE_SIZE + 1).to_a

      top = heading(title, user_id, viewer, seen, page: page)
      text = items.empty? ? Texts["lists.empty", heading: top] : [top, *items.map { |item, number| describe(item, number) }].join("\n\n")

      # Delete buttons only for the links of the viewer.
      own = items.select { |item, _number| item.saved_by_id == viewer }
      rows = people(target, user_id)
      rows += seen_buttons(kind, path, user_id, seen, groups) unless kind == "find"
      rows += RevisitButtons.rows_for_unwatched(items, "#{target}:#{user_id || 0}:#{page}") if seen == "u"
      rows += DeleteButtons.rows_for_list(own.to_h { |item, number| [number, item.id] })
      rows += RevisitButtons.rows_for_list(items, viewer) if @revisits
      View.new(text, rows + pager(target, user_id, page, more: found.size > PAGE_SIZE))
    end

    def describe(item, number)
      Texts["lists.item", number: Numbers.emoji(number), title: item.title, name: @users.name(item.saved_by_id),
                          category: Taxonomy.text(item.path), address: item.address]
    end

    # A page of buttons to choose from.
    def choices(top, buttons, target, user_id, page)
      return View.new(Texts["lists.empty", heading: top], []) if buttons.empty?

      rows = buttons.drop(page * PAGE_SIZE).first(PAGE_SIZE)
      per_row = rows.all? { |button| button[:text].size <= SHORT_LABEL } ? 3 : 2
      rows = rows.each_slice(per_row).to_a
      View.new(Texts["lists.choose", heading: top],
               rows + pager(target, user_id, page, more: buttons.size > (page + 1) * PAGE_SIZE))
    end

    def heading(title, user_id, viewer, seen = nil, page: 0)
      whose = if user_id.nil? then (@users.tailored? ? @users.all_names : Texts["lists.everyone"])
              elsif user_id == viewer then Texts["lists.only_mine"]
              else Texts["lists.only_person", name: @users.name(user_id)]
              end
      Texts["lists.heading", group: (Texts[SEEN[seen]] if seen), title: title, whose: whose, page: (page + 1 if page.positive?)]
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
        id == user_id ? { text: Texts["list_buttons.chosen", label: label], callback_data: "none" } : button(label, target, id)
      end
      buttons.each_slice(4).to_a
    end

    # "✓ A", "✓ B" is both. Switches, like the buttons at the bottom of the chat.
    def two_people(target, user_id, ids)
      ids.map do |id|
        shown = user_id.nil? || user_id == id
        name = @users.name(id)
        button(shown ? Texts["list_buttons.chosen", label: name] : name, target, Scope.switch(user_id, id, users: @users, on: !shown))
      end
    end

    # One row with "👀 Unwatched" and "✅ Watched". The ✓ marks the choice, and tapping it
    # again shows all links. groups: from #by_seen, or nil for buttons without numbers.
    def seen_buttons(kind, path, user_id, seen, groups)
      return [] unless @revisits

      [SEEN.map do |key, name|
        label = Texts["lists.group_button", group: Texts[name], count: groups && groups[key].size]
        label = Texts["list_buttons.chosen", label: label] if key == seen
        button(label, target(kind, path, (key unless key == seen)), user_id)
      end]
    end

    # All links in a branch in two groups: { "u" => [...], "w" => [...] }, or nil without revisits.
    # Watched means that the viewer pressed "Done". A link without a revisit, or with one that
    # is still open or was missed, is unwatched. done: one more link that counts as watched.
    def by_seen(user_id, viewer, path = nil, only: false, done: nil)
      return unless @revisits

      path ||= []
      done = [*@revisits.done_links(viewer), *done].to_h { |id| [DeleteButtons.plain(id), true] }
      links = @store.all(user_id: user_id).select { |item| only ? item.path == path : item.path.first(path.size) == path }
      watched, unwatched = links.partition { |item| done.key?(DeleteButtons.plain(item.id)) }
      { "u" => unwatched, "w" => watched }
    end

    def pager(target, user_id, page, more:)
      buttons = []
      buttons << button(Texts["list_buttons.back"], target, user_id, page - 1) if page.positive?
      buttons << button(Texts["list_buttons.next"], target, user_id, page + 1) if more
      buttons.empty? ? [] : [buttons]
    end

    def back_to_categories(user_id, seen) = button(Texts["list_buttons.to_categories"], target("cats", nil, seen), user_id)

    # The first part of the data of a button, for example "list:1a2b3c4d.u"
    def target(kind, path, seen) = "#{kind}#{":#{code(path)}" if path}#{".#{seen}" if seen}"

    def button(text, target, user_id, page = 0)
      { text: text, callback_data: "#{target}:#{user_id || 0}:#{page}" }
    end

    # One button for each branch of the next level.
    def branch_buttons(tree, path, user_id, seen)
      tree.children(path).map { |name, count| button(Texts["list_buttons.category", name: short(name), count: count], target("subs", path + [name], seen), user_id) }
    end

    # The page behind the button shows the whole name.
    def short(name)
      letters = name.grapheme_clusters # a Malayalam letter can have several characters
      letters.size > NAME_LENGTH ? "#{letters.first(NAME_LENGTH - 1).join.rstrip}…" : name
    end

    # One level up, and to the start.
    def back(path, user_id, seen)
      [(up(path[0..-2], user_id, seen) if path.size > 1), back_to_categories(user_id, seen)].compact
    end

    def up(path, user_id, seen) = button(Texts["list_buttons.up", name: short(path.last)], target("subs", path, seen), user_id)

    # The tree in memory counts everyone's links. For one person or one group we count again.
    def tree_of(user_id, groups, seen)
      return Taxonomy.from_items(groups[seen]) if seen
      return @taxonomy unless user_id

      Taxonomy.from_items(groups ? groups.values.flatten(1) : @store.all(user_id: user_id))
    end

    def code(path) = Digest::SHA256.hexdigest(Taxonomy.text(path))[0, 8]
  end
end
