require_relative "../categorizer/categorizer"
require_relative "../categorizer/taxonomy"
require_relative "../links/plain_text"
require_relative "../notion/notion_store"
require_relative "../texts"

module KalavaraStash
  # The part of MessageHandler that sorts saved links again: /reclassify, and splitting a
  # crowded branch into groups. Both ask the AI once for each link, in the background.
  # /reclassify asks twice when it also searches the web.
  module SortActions
    # Free plans allow about 20 requests a minute, so we wait between two links, and
    # longer when the AI says that it was too fast.
    PAUSE = 4 # seconds
    SEARCH_TIME = 6 # seconds, about: the search and the second question
    LONG_PAUSE = 60
    MAX_FAILURES = 3 # in a row, then we stop
    PROGRESS_EVERY = 5

    # The title, summary and tags stay, because the user may have changed them in Notion.
    DETAILS = %i[subject topics year place action key_facts].freeze

    # "all", "new", "no", or nil if it is not ours.
    def self.parse(data) = data.to_s[/\Asort:(all|new|no)\z/, 1]

    private

    # --- /reclassify ---

    # Links that the user marked as correct, or corrected, stay where they are.
    def links_to_sort(path) = @store.all_in(path).reject(&:settled?)

    # args: nothing, or the names of a branch
    def ask_to_sort(chat_id, args)
      return reply(chat_id, Texts["sort.busy"], temporary: :error) if @sorting

      path, rest = args.empty? ? [[], ""] : @taxonomy.split_query(args)
      return reply(chat_id, Texts["sort.no_category", name: args], temporary: :error) if path.nil? || !rest.empty?

      items = links_to_sort(path)
      return reply(chat_id, Texts["sort.no_links"], temporary: :error) if items.empty?

      old = items.count { |item| !item.has_path }
      most = items.size * requests_for_a_link
      requests = most > items.size ? Texts["sort.requests_range", from: items.size, to: most] : items.size
      minutes = (items.size * (PAUSE + 5 + (searches?(:reclassify) ? SEARCH_TIME : 0)) / 60.0).ceil
      branch = path.empty? ? Texts["sort.everything"] : Taxonomy.text(path)
      reply(chat_id, Texts["sort.ask", branch: branch, count: items.size, requests: requests,
                                      searches: (items.size if searches?(:reclassify)), minutes: minutes],
            reply_markup: sort_buttons(items.size, old), temporary: :list)
    end

    # The most that /reclassify needs: a search on the web comes with a second question.
    def requests_for_a_link = searches?(:reclassify) ? 2 : 1

    # old: links that were never sorted into the tree with more than 2 levels
    def sort_buttons(all, old)
      rows = [[sort_button(Texts["sort.all_button", count: all], "all"), sort_button(Texts["sort.no_button"], "no")]]
      rows.unshift([sort_button(Texts["sort.rest_button", count: old], "new")]) if old.positive? && old < all
      { inline_keyboard: rows }
    end

    def sort_button(text, choice) = { text: text, callback_data: "sort:#{choice}" }

    def press_sort_button(query, choice)
      chat_id = query.message.chat.id
      message_id = query.message.message_id
      return edit(chat_id, message_id, Texts["sort.nothing_changed"], temporary: :result) if choice == "no"
      return reply(chat_id, Texts["sort.busy"], temporary: :error) if @sorting

      # Telegram sends very old messages without their text.
      text = query.message.text if query.message.respond_to?(:text)
      name = text.to_s.match(Texts.pattern("sort.ask", last: :branch))&.[](:branch)
      path = name == Texts["sort.everything"] ? [] : Taxonomy.path(name)
      return edit(chat_id, message_id, Texts["tree.old_question"], temporary: :error) if name.nil? || (path.any? && !@taxonomy.branch?(path))

      items = links_to_sort(path)
      items = items.reject(&:has_path) if choice == "new"
      tree = tree_without(items)
      sort_in_background(chat_id, message_id, items, Texts["sort.title_sorting", branch: name], requests: requests_for_a_link) do |item|
        sort_again(item, tree)
      end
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
      result = categorize_with_search(info, kind: :reclassify, note: note, categories: tree.for_ai,
                                            brain: rules_for(info, note), filing: @brain&.filing_prompt)
      path = place_for(tree.resolve(result[:path]))
      # A link that the AI never saw has no good title and summary yet.
      fields = item.category == Taxonomy::UNSORTED ? MessageHandler::ANSWER_FIELDS : DETAILS
      fields -= [:title] if item.text? # it is the beginning of the text
      put(item, path, **result.slice(*fields), **decision(info, note, result, path, guides: false))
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
      sort_in_background(chat_id, message_id, items, Texts["sort.title_splitting", branch: Taxonomy.text(change.from)]) do |item|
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
      result = @categorizer.categorize(info, note: note, categories: @taxonomy.for_ai, filing: @brain&.filing_prompt,
                                             correction: { text: wish, saved_as: { title: item.title, path: place } })
      group = groups.find { |name| result[:path].any? { |other| Taxonomy.same?(name, other) } }
      return :same unless group

      put(item, clean_path([*item.path, group]))
      :moved
    end

    # --- The work in the background ---

    # The block sorts one link and returns :moved or :same.
    # requests: the most AI requests that one link needs
    def sort_in_background(chat_id, message_id, items, title, requests: 1, &work)
      @sorting = true
      show_progress = ->(done) { edit(chat_id, message_id, Texts["sort.progress", title: title, done: done, count: items.size]) }
      show_progress.call(0)
      @background.call do
        counts, problem = sort_each(items, show_progress, work, requests)
        @logger.info("#{title}: #{counts}#{" (#{problem})" if problem}")
        edit(chat_id, message_id, Texts[problem ? "sort.stopped" : "sort.finished", title: title], temporary: :result)
        reply(chat_id, sort_summary(counts, items.size, problem))
      rescue StandardError => e
        @logger.error("Sorting: #{e.class} at #{e.backtrace&.first}") # the message can contain the bot token
        reply(chat_id, Texts["sort.error"])
      ensure
        @sorting = false
      end
    end

    # Returns how many links were :moved, :same, :gone or :failed, and the reason when we
    # stopped early.
    def sort_each(items, show_progress, work, requests)
      counts = Hash.new(0)
      failures = 0
      sent_before = requests_sent
      items.each.with_index(1) do |item, number|
        limit = @ai_limits&.per_day(@categorizer.model)
        return [counts, Texts["sort.day_limit", limit: limit]] if limit && requests_sent - sent_before + requests > limit

        pause = [number > 1 ? PAUSE : 0, @ai_limits&.wait(@categorizer.model, requests: requests).to_f].max
        @pause.call(pause) if pause.positive?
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

    def requests_sent = @ai_limits ? @ai_limits.sent(@categorizer.model) : 0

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
      details = %i[moved same gone failed].select { |result| counts[result].positive? }
                                          .map { |result| Texts["sort.#{result}", count: counts[result]] }.join("\n")
      return Texts["sort.result", count: size, details: details] unless problem

      Texts["sort.result_stopped", done: counts.values.sum, count: size, details: details, problem: problem]
    end
  end
end
