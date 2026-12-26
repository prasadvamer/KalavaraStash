require_relative "../categorizer/categorizer"
require_relative "../notion/notion_store"
require_relative "brain"
require_relative "change_buttons"
require_relative "../texts"

module KalavaraStash
  # The part of MessageHandler that learns from saved links, and that changes the
  # category tree when the user agrees.
  module BrainActions
    private

    # --- Learning ---

    # What we learned about links like this one. Empty without a Brain.
    def knowledge_for(info, *texts)
      @brain ? @brain.for_ai(link_words(info, *texts)) : ""
    end

    # The same, but only the rules.
    def rules_for(info, *texts) = @brain ? @brain.rules_text(link_words(info, *texts)) : ""

    def link_words(info, *texts)
      [info.title, info.description, info.site_name, info.author, *info.tags, info.text, *texts].compact.join(" ")
    end

    # Writes the guide of the branch again, after the user has the answer. A problem here
    # only goes to the log, because the link is already saved.
    def learn_in_background(chat_id, path, answer)
      return if @brain.nil? || path.first == Taxonomy::UNSORTED

      link = { path: Taxonomy.text(path), **answer.slice(*MessageHandler::ANSWER_FIELDS) }
      @background.call do
        @learning.synchronize { learn(chat_id, Brain.branch(path), link) }
      rescue StandardError => e
        log_brain_problem(e)
      end
    end

    def learn(chat_id, branch, link)
      start = Log.clock
      answer = @categorizer.rewrite_guide(branch: Taxonomy.text(branch), guide: @brain.current_guide(branch), link: link,
                                          categories: @taxonomy.for_ai, brain: @brain.overview(link.values.flatten.join(" ")))
      # The branch can be gone by now: deleted, moved or merged.
      return unless @taxonomy.branch?(branch)

      @brain.save_guide(branch, answer[:guide])
      @logger.debug("Brain: new guide for #{Taxonomy.text(branch)} in #{Log.since(start)}")
      suggest_change(chat_id, answer)
    end

    # Only our own errors with their text: some others contain the bot token.
    def log_brain_problem(error)
      own = error.is_a?(NotionDatabase::Error) || error.is_a?(Categorizer::Error)
      @logger.error("Brain: #{own ? error.message : "#{error.class} at #{error.backtrace&.first}"}")
    end

    # Returns true when the rule was saved.
    def remember_rule(text)
      return false unless @brain

      @brain.add_rule(text)
      true
    rescue NotionDatabase::Error => e
      log_brain_problem(e)
      false
    end

    # --- Merging, moving and splitting branches ---

    # Nothing moves here: the user decides with the buttons. We ask once (until a restart), so
    # the question stays until somebody answers it.
    def suggest_change(chat_id, answer)
      change = move_from(answer) || split_from(answer)
      return if change.nil? || refused?(change) || !@suggested.add?([change.from, change.to].sort)

      reason = answer[:reason].to_s.gsub(/\s+/, " ").strip[0, 200]
      reply(chat_id, ChangeButtons.question(change, (reason unless reason.empty?)), reply_markup: ChangeButtons.markup)
    end

    # A Change for a useful suggestion, otherwise nil.
    def move_from(answer)
      from, to = answer.values_at(:change_from, :change_to).map { |text| clean_path(Taxonomy.path(text)) }
      ChangeButtons::Change.new(@taxonomy.branch?(to) ? :merge : :move, from, to) if can_move?(from, to)
    end

    # A branch cannot move into itself, and nothing can be deeper than the last level.
    def can_move?(from, to)
      @taxonomy.branch?(from) && !to.empty? && to.first(from.size) != from &&
        ![from.first, to.first].include?(Taxonomy::UNSORTED) &&
        to.size + @taxonomy.depth_below(from) <= Taxonomy::MAX_LEVELS
    end

    def split_from(answer)
      branch = clean_path(Taxonomy.path(answer[:split_branch]))
      groups = Array(answer[:split_into]).map { |name| one_name(name) }.reject { |name| name.empty? || branch.any? { |level| Taxonomy.same?(level, name) } }.uniq
      return if groups.size < 2 || !can_split?(branch) || @taxonomy.direct(branch) < Categorizer::Base::SPLIT_FROM

      ChangeButtons::Change.new(:split, branch, groups)
    end

    def can_split?(branch)
      @taxonomy.branch?(branch) && branch.size < Taxonomy::MAX_LEVELS && branch.first != Taxonomy::UNSORTED
    end

    def press_change_button(query, choice)
      chat_id = query.message.chat.id
      message_id = query.message.message_id
      # Telegram sends very old messages without their text.
      change = ChangeButtons.read(query.message.respond_to?(:text) ? query.message.text : nil)
      return edit(chat_id, message_id, Texts["tree.old_question"], temporary: :error) unless change
      return refuse_change(chat_id, message_id, change) if choice == "no"
      return reply(chat_id, Texts["sort.busy"], temporary: :error) if @sorting
      return edit(chat_id, message_id, Texts["tree.old_question"], temporary: :error) unless still_possible?(change)
      return split_branch(chat_id, message_id, change) if change.kind == :split

      change_branch(change.from, change.to)
      from, to = [change.from, change.to].map { |path| Taxonomy.text(path) }
      edit(chat_id, message_id, Texts[change.kind == :merge ? "tree.merged" : "tree.moved", from: from, to: to], temporary: :result)
    end

    def still_possible?(change)
      return can_split?(change.from) if change.kind == :split

      can_move?(change.from, change.to) && (change.kind == :merge) == @taxonomy.branch?(change.to)
    end

    def refuse_change(chat_id, message_id, change)
      remember_rule(refusal(change))
      edit(chat_id, message_id, Texts["tree.refused", branch: Taxonomy.text(change.from)], temporary: :result)
    end

    # The AI does not get every rule, so we look ourselves if the user said no before.
    def refused?(change)
      changes = [change]
      changes << ChangeButtons::Change.new(:merge, change.to, change.from) if change.kind == :merge
      changes.any? { |other| @brain.rule?(refusal(other)) }
    end

    def refusal(change)
      refused = case change.kind
                when :split then "split it into #{change.to.join(', ')}"
                when :merge then "merge it into \"#{Taxonomy.text(change.to)}\""
                else "move it to \"#{Taxonomy.text(change.to)}\""
                end
      "Keep the branch \"#{Taxonomy.text(change.from)}\" as it is: do not #{refused}."
    end

    # When Notion fails in the middle, the question stays and "Yes" moves the rest.
    def change_branch(from, to)
      @store.move_branch(from, to)
      @taxonomy.rename(from, to)
      @logger.info("Branch #{Taxonomy.text(from)} is now #{Taxonomy.text(to)}")
      return unless @brain

      begin
        @brain.move(from, to)
      rescue NotionDatabase::Error => e
        log_brain_problem(e)
      end
      remember_rule("Use the branch \"#{Taxonomy.text(to)}\", not \"#{Taxonomy.text(from)}\".")
    end
  end
end
