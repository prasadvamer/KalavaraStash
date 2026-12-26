require "digest"
require_relative "delete_buttons"
require_relative "link_buttons"
require_relative "numbers"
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
    # (only is for buttons under older messages: now subs shows these links too)
    # new: the latest links, every: the same, but opened from the categories
    # ".u" or ".w" behind it: see "seen" above
    BUTTON = /\A(?:(cats|new|every|find)|(subs|list|only):(\h{8}))(?:\.([uw]))?:(\d{1,20}):(\d{1,4})\z/

    # The two groups: the keys of their names, and of the text when nothing is in them
    SEEN = { "u" => "keyboard.to_do", "w" => "keyboard.done" }.freeze
    EMPTY = { "u" => "lists.empty_to_do", "w" => "lists.empty_done" }.freeze
    ALL_FOUND = 10_000 # more links than a search can find

    # Telegram has no setting for the size of the text on a button, so category names are
    # cut, and short ones share a row.
    NAME_LENGTH = 14
    SHORT_LABEL = 12

    # revisits: a RevisitStore, or nil when every link counts the same.
    def initialize(store:, taxonomy:, users:, revisits: nil)
      @store = store
      @taxonomy = taxonomy
      @users = users
      @revisits = revisits
    end

    # The page behind a button, or nil when the button is too old.
    # text: the message above the button. The word of a search is only there.
    # done: the id of a link that was just marked as done, for a list of links. Notion may
    # need a moment until it knows. without: the same for a link that was just deleted.
    def open(data, viewer:, text:, done: nil, without: nil)
      page_kind, branch_kind, code, seen, user_id, page = data.to_s.match(BUTTON)&.captures
      return unless user_id

      options = { user_id: (user_id.to_i unless user_id == "0"), viewer: viewer, page: page.to_i }
      pages = { **options, seen: (seen if @revisits) } # old buttons stay when revisits are turned off
      if branch_kind
        path = @taxonomy.branches.find { |branch| code(branch) == code }
        return unless path
        return branch(path, done: done, without: without, **pages) if branch_kind == "subs"

        return links(path, only: branch_kind == "only", done: done, without: without, **pages)
      end

      case page_kind
      when "cats" then categories(**pages)
      when "new", "every" then recent(done: done, without: without, from_categories: page_kind == "every", **pages)
      when "find"
        heading = Texts.pattern("lists.heading", last: :whose, title: "lists.search")
        word = text.to_s.match(heading)&.[](:word)
        search(word, done: done, without: without, **pages) if word
      end
    end

    # --- Categories ---

    def categories(user_id:, viewer:, page: 0, seen: nil)
      return View.new(Texts["lists.nothing_saved"], []) if @taxonomy.empty?

      groups = by_seen(user_id, viewer) if seen
      buttons = branch_buttons(tree_of(user_id, groups, seen), [], user_id, seen)
      view = choices(heading(Texts["lists.categories"], user_id, viewer, seen), buttons, target("cats", nil, seen), user_id, page, seen)
      view.rows.unshift([button(Texts["list_buttons.all", count: groups[seen].size], target("every", nil, seen), user_id)]) if seen && buttons.size > 1
      view
    end

    # The next level of the tree, with the links that are in no deeper branch above it. Only
    # links when there is no deeper level.
    def branch(path, user_id:, viewer:, page: 0, seen: nil, done: nil, without: nil)
      # Somebody else can have deeper branches here, then the page says "nothing found".
      return links(path, user_id: user_id, viewer: viewer, page: page, seen: seen, done: done, without: without) if @taxonomy.children(path).empty?

      groups = by_seen(user_id, viewer, path, done: done, without: without) if seen
      tree = tree_of(user_id, groups, seen)
      buttons = branch_buttons(tree, path, user_id, seen)
      view = if tree.direct(path).positive?
               direct_links(path, buttons, user_id, viewer, page, groups: groups, seen: seen, without: without)
             else
               choices(heading(Taxonomy.text(path), user_id, viewer, seen), buttons, target("subs", path, seen), user_id, page, seen)
             end
      # With only one button and no links, "All" would show the same links.
      all = button(Texts["list_buttons.all", count: tree.total(path)], target("list", path, seen), user_id)
      view.rows.unshift([all]) if buttons.size > 1 || (buttons.any? && tree.direct(path).positive?)
      view.rows << back(path, user_id, seen)
      view
    end

    # --- Links ---

    # from_categories: true for "All" on the page with the categories, to have a way back
    def recent(user_id:, viewer:, page: 0, seen: nil, done: nil, without: nil, from_categories: false)
      view = results(Texts["lists.latest"], from_categories ? "every" : "new", user_id, viewer, page, seen: seen, done: done, without: without) { |options| @store.latest(**options) }
      view.rows << [back_to_categories(user_id, seen)] if from_categories
      view
    end

    def search(word, user_id:, viewer:, page: 0, seen: nil, done: nil, without: nil)
      results(Texts["lists.search", word: word], "find", user_id, viewer, page, seen: seen, done: done, without: without) { |options| @store.search(word, **options) }
    end

    # only: leave out the links in deeper branches
    def links(path, user_id:, viewer:, page: 0, only: false, seen: nil, done: nil, without: nil)
      title = Taxonomy.text(path)
      title = Texts["lists.only_in", category: title] if only
      view = results(title, only ? "only" : "list", user_id, viewer, page, path: path, seen: seen, done: done, without: without) do |options|
        @store.in_branch(path, only: only, **options)
      end
      # Back to the page with the button for this list.
      view.rows << (@taxonomy.children(path).any? ? [up(path, user_id, seen), back_to_categories(user_id, seen)] : back(path, user_id, seen))
      view
    end

    private

    # A page with the links that are in no deeper branch, and the buttons of all deeper branches.
    def direct_links(path, buttons, user_id, viewer, page, groups:, seen:, without:)
      groups &&= groups.transform_values { |items| items.select { |item| item.path == path } }
      view = results(Taxonomy.text(path), "subs", user_id, viewer, page, path: path, seen: seen, without: without, groups: groups) do |options|
        @store.in_branch(path, only: true, **options)
      end
      return view if buttons.empty?

      View.new("#{view.text}\n\n#{Texts["lists.choose_or_number"]}", in_rows(buttons) + view.rows)
    end

    # A page of links. The block gets the options for the store. With seen we choose the
    # links ourselves, because only the revisits know what is done.
    # groups: from by_seen, when we have them already
    def results(title, kind, user_id, viewer, page, path: nil, seen: nil, done: nil, without: nil, groups: nil, &fetch)
      if seen
        # Only Notion knows which links have the word of a search.
        found = fetch.call({ user_id: user_id, offset: 0, limit: ALL_FOUND }) if kind == "find"
        groups ||= by_seen(user_id, viewer, path, only: kind == "only", done: done, without: without, links: found)
        # The last link of the last page can be gone.
        page = page.clamp(0, [groups[seen].size - 1, 0].max / PAGE_SIZE)
      end
      target = target(kind, path, seen)
      offset = page * PAGE_SIZE
      # One more than we show, to know if there is a next page, and one for the deleted link.
      found = if seen then groups[seen].drop(offset).first(PAGE_SIZE + 1)
              else fetch.call({ user_id: user_id, offset: offset, limit: PAGE_SIZE + (without ? 2 : 1) }).reject { |item| same?(item, without) }
              end
      # The deleted link was the only one on this page.
      return results(title, kind, user_id, viewer, page - 1, path: path, without: without, &fetch) if without && found.empty? && page.positive?

      items = found.first(PAGE_SIZE).each.with_index(page * PAGE_SIZE + 1).to_a

      top = heading(title, user_id, viewer, seen, page: page)
      text = items.empty? ? empty(top, seen) : [top, *items.map { |item, number| describe(item, number) }].join("\n\n")

      rows = LinkButtons.numbers(items, "#{target}:#{user_id || 0}:#{page}")
      View.new(text, rows + pager(target, user_id, page, more: found.size > PAGE_SIZE))
    end

    def same?(item, id) = !id.nil? && DeleteButtons.plain(item.id) == DeleteButtons.plain(id)

    def describe(item, number)
      Texts["lists.item", number: Numbers.emoji(number), title: item.title, name: @users.name(item.saved_by_id),
                          category: Taxonomy.text(item.path), address: item.address]
    end

    def empty(top, seen) = Texts[EMPTY.fetch(seen, "lists.empty"), heading: top, all: Texts["keyboard.show_all"]]

    # A page of buttons to choose from.
    def choices(top, buttons, target, user_id, page, seen)
      return View.new(empty(top, seen), []) if buttons.empty?

      rows = buttons.drop(page * PAGE_SIZE).first(PAGE_SIZE)
      View.new(Texts["lists.choose", heading: top],
               in_rows(rows) + pager(target, user_id, page, more: buttons.size > (page + 1) * PAGE_SIZE))
    end

    def in_rows(buttons) = buttons.each_slice(buttons.all? { |button| button[:text].size <= SHORT_LABEL } ? 3 : 2).to_a

    def heading(title, user_id, viewer, seen = nil, page: 0)
      whose = if user_id.nil? then (@users.tailored? ? @users.all_names : Texts["lists.everyone"])
              elsif user_id == viewer then Texts["lists.only_mine"]
              else Texts["lists.only_person", name: @users.name(user_id)]
              end
      Texts["lists.heading", group: (Texts[SEEN[seen]] if seen), title: title, whose: whose, page: (page + 1 if page.positive?)]
    end

    # All links in a branch in two groups: { "u" => [...], "w" => [...] }, or nil without revisits.
    # Watched means that the viewer pressed "Done". A link without a revisit, or with one that
    # is still open or was missed, is unwatched. done: one more link that counts as watched.
    # without: a link that is gone. links: the links to look at, or nil for all of them.
    def by_seen(user_id, viewer, path = nil, only: false, done: nil, without: nil, links: nil)
      return unless @revisits

      path ||= []
      done = [*@revisits.done_links(viewer), *done].to_h { |id| [DeleteButtons.plain(id), true] }
      links = (links || @store.all(user_id: user_id)).select { |item| only ? item.path == path : item.path.first(path.size) == path }.reject { |item| same?(item, without) }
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
