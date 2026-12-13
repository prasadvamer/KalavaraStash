require_relative "../categorizer/categorizer"
require_relative "../categorizer/taxonomy"
require_relative "../links/plain_text"
require_relative "../notion/notion_store"

module KalavaraStash
  # The part of MessageHandler that sorts saved links again: /reclassify, and splitting a
  # crowded branch into groups. Both ask the AI once for each link, in the background.
  module SortActions
    BUSY = "I am still sorting links. Please wait until that is done.".freeze
    QUESTION = "🔁 Sort saved links again?".freeze
    EVERYTHING = "everything".freeze

    # Free plans allow about 20 requests a minute, so we wait between two links, and
    # longer when the AI says that it was too fast.
    PAUSE = 4 # seconds
    LONG_PAUSE = 60
    MAX_FAILURES = 3 # in a row, then we stop
    PROGRESS_EVERY = 5

    # The title, summary and tags stay, because the user may have changed them in Notion.
    DETAILS = %i[subject topics year place action key_facts].freeze

    # "all", "new", "no", or nil if it is not ours.
    def self.parse(data) = data.to_s[/\Asort:(all|new|no)\z/, 1]

    private

    # --- /reclassify ---

    # args: nothing, or the names of a branch
    def ask_to_sort(chat_id, args)
      return reply(chat_id, BUSY) if @sorting

      path, rest = args.empty? ? [[], ""] : @taxonomy.split_query(args)
      return reply(chat_id, "No category \"#{args}\". Send /categories to see all.") if path.nil? || !rest.empty?

      items = @store.all_in(path)
      return reply(chat_id, "There are no links to sort.") if items.empty?

      old = items.count { |item| !item.has_path }
      minutes = (items.size * (PAUSE + 5) / 60.0).ceil
      reply(chat_id, <<~TEXT.strip, reply_markup: sort_buttons(items.size, old))
        #{QUESTION}
        Branch: #{path.empty? ? EVERYTHING : Taxonomy.text(path)}
        Links: #{items.size}, from everybody who uses this bot

        The AI reads each link again, gives it a place in the tree and fills in the details. Titles, summaries, tags and notes stay. This needs #{items.size} AI requests and about #{minutes} min.
      TEXT
    end

    # old: links that were never sorted into the tree with 4 levels
    def sort_buttons(all, old)
      rows = [[sort_button("Yes, all #{all}", "all"), sort_button("No", "no")]]
      rows.unshift([sort_button("Only the #{old} not sorted yet", "new")]) if old.positive? && old < all
      { inline_keyboard: rows }
    end

    def sort_button(text, choice) = { text: text, callback_data: "sort:#{choice}" }

    def press_sort_button(query, choice)
      chat_id = query.message.chat.id
      message_id = query.message.message_id
      return edit(chat_id, message_id, "OK, nothing was changed.") if choice == "no"
      return reply(chat_id, BUSY) if @sorting

      # Telegram sends very old messages without their text.
      text = query.message.text if query.message.respond_to?(:text)
      name = text.to_s[/\A#{Regexp.escape(QUESTION)}\nBranch: (.+)$/, 1]
      path = name == EVERYTHING ? [] : Taxonomy.path(name)
      return edit(chat_id, message_id, BrainActions::OLD_QUESTION) if name.nil? || (path.any? && !@taxonomy.branch?(path))

      items = @store.all_in(path)
      items = items.reject(&:has_path) if choice == "new"
      tree = tree_without(items)
      sort_in_background(chat_id, message_id, items, "Sorting #{name}") { |item| sort_again(item, tree) }
    end

    # What the AI sees while we sort: the old places of these links are left out, so that it
    # can find better ones. The main categories stay, they are a good start.
    def tree_without(items)
      tree = @taxonomy.copy
      items.each { |item| tree.remove(item.path) }
      (@taxonomy.children([]).keys - tree.children([]).keys).each { |name| tree.add([name]) }
      tree
    end

    def sort_again(item, tree)
      info, note = info_for(item)
      result = @categorizer.categorize(info, note: note, categories: tree.for_ai, brain: @brain ? @brain.rules_text : "")
      path = place_for(tree.resolve(result[:path]))
      # A link that the AI never saw has no good title and summary yet.
      fields = item.category == Taxonomy::UNSORTED ? MessageHandler::ANSWER_FIELDS : DETAILS
      fields -= [:title] if item.text? # it is the beginning of the text
      put(item, path, **result.slice(*fields))
      tree.add(path)
      path == item.path ? :same : :moved
    end

    # What the AI gets to see of a saved link or text: the information, and the user's note.
    # The note of a text is the text itself.
    def saved_info(item)
      info = item.text? ? PlainText.info(item.note, title: item.title) : @metadata.fetch(item.url)
      # A web search may have found more than the link or the text says. It is in the summary.
      info.description ||= item.summary unless info.empty? || item.summary.to_s.empty? || item.category == Taxonomy::UNSORTED
      [info, item.text? ? "" : item.note.to_s]
    end

    # When the page cannot be read any more, we use what we know.
    def info_for(item)
      info, note = saved_info(item)
      if info.empty?
        info.title = item.title
        info.description = item.summary unless item.category == Taxonomy::UNSORTED
      end
      [info, note]
    end

    def put(item, path, **details)
      @store.update(item.id, path: path, **details)
      @taxonomy.move(item.path, path)
    end

    # --- Splitting a branch ---

    # change: see ChangeButtons. Only links directly in the branch move, and only into the
    # groups that the user said yes to.
    def split_branch(chat_id, message_id, change)
      items = @store.all_in(change.from).select { |item| item.path == change.from }
      sort_in_background(chat_id, message_id, items, "Splitting #{Taxonomy.text(change.from)}") do |item|
        put_in_group(item, change)
      end
    end

    def put_in_group(item, change)
      return :same unless item.path == change.from # the user moved it just now

      groups = change.to
      place = Taxonomy.text(change.from)
      wish = "Keep it in \"#{place}\", but one level deeper, in the one of these groups that fits: #{groups.join(', ')}. " \
             "If none fits, leave it directly in \"#{place}\"."
      info, note = info_for(item)
      result = @categorizer.categorize(info, note: note, categories: @taxonomy.for_ai,
                                             correction: { text: wish, saved_as: { title: item.title, path: place } })
      group = groups.find { |name| result[:path].any? { |other| Taxonomy.same?(name, other) } }
      return :same unless group

      put(item, clean_path([*item.path, group]))
      :moved
    end

    # --- The work in the background ---

    # The block sorts one link and returns :moved or :same.
    def sort_in_background(chat_id, message_id, items, title, &work)
      @sorting = true
      show_progress = ->(done) { edit(chat_id, message_id, "🔁 #{title}: #{done} of #{items.size}") }
      show_progress.call(0)
      @background.call do
        counts, problem = sort_each(items, show_progress, work)
        @logger.info("#{title}: #{counts}#{" (#{problem})" if problem}")
        edit(chat_id, message_id, "🔁 #{title}: #{problem ? 'stopped' : 'finished'}")
        reply(chat_id, sort_summary(counts, items.size, problem))
      rescue StandardError => e
        @logger.error("Sorting: #{e.class} at #{e.backtrace&.first}") # the message can contain the bot token
        reply(chat_id, "Something went wrong while sorting. The links that are done stay done. Send /reclassify to continue.")
      ensure
        @sorting = false
      end
    end

    # Returns how many links were :moved, :same, :gone or :failed, and the reason when we
    # stopped early.
    def sort_each(items, show_progress, work)
      counts = Hash.new(0)
      failures = 0
      items.each.with_index(1) do |item, number|
        @pause.call(PAUSE) if number > 1
        begin
          counts[sort_one(item, work)] += 1
          failures = 0
        rescue Categorizer::RateLimited => e
          return [counts, e.message]
        rescue Categorizer::Error, NotionDatabase::Error => e
          @logger.error("Could not sort a link (page #{item.id}): #{e.message}")
          counts[:failed] += 1
          failures += 1
          return [counts, e.message] if failures == MAX_FAILURES
        end
        show_progress.call(number) if (number % PROGRESS_EVERY).zero? && number < items.size
      end
      [counts, nil]
    end

    def sort_one(item, work)
      current = @store.find(item.id) # it can be changed or deleted by now
      return :gone unless current

      begin
        work.call(current)
      rescue Categorizer::RateLimited # maybe only too fast
        @pause.call(LONG_PAUSE)
        work.call(current)
      end
    end

    def sort_summary(counts, size, problem)
      parts = { moved: "moved", same: "already in the right place", gone: "deleted in the meantime", failed: "failed" }
              .filter_map { |result, words| "#{counts[result]} #{words}" if counts[result].positive? }
      done = counts.values.sum
      lines = [problem ? "⏸ I stopped after #{done} of #{size} links." : "✅ Done, #{size} links.", *parts.map { |part| "• #{part}" }]
      lines << problem if problem
      lines << "Send /reclassify later and choose \"not sorted yet\" for the rest." if problem
      lines << "See the new tree with /categories."
      lines.join("\n")
    end
  end
end
