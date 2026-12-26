require_relative "../categorizer/providers/base"
require_relative "../categorizer/taxonomy"
require_relative "../texts"
require_relative "brain_store"

module KalavaraStash
  # What the bot learned: a guide for each main branch, and the rules of the user. The text that
  # tells the AI how to file a link can be here too.
  # It is kept in memory and loaded from Notion at the start and with /refresh.
  #
  # The guides are written in the background, so two threads use this class. The list of
  # rows is never changed, only replaced by a new one.
  class Brain
    # The most that the AI gets for one link, so that this does not grow forever.
    FULL_GUIDES = 3
    SHORT_GUIDES = 20 # one line each
    ALWAYS_RULES = 10
    OTHER_RULES = 10 # the ones that fit the link best
    GUIDE_LEVELS = 2 # "Technology > AI" has a guide, and it also covers everything below
    SUMMARY_LIMIT = 150
    RULE_LIMIT = 500

    # Words that say nothing about the topic.
    COMMON_WORDS = %w[the and for with that this from you your are was were have has had not but all can will its
                      they them their what when where which who how why our out about into more most one two new
                      also just like links now get use used than then there here only some any been very over com www http https].freeze

    # The name of the guide for a link at this path.
    def self.branch(path) = path.first(GUIDE_LEVELS)

    # taxonomy: the AI does not see the guides of branches that are not in the tree any more.
    def initialize(store:, taxonomy:)
      @store = store
      @taxonomy = taxonomy
      @rows = []
      @lock = Mutex.new
    end

    def reload
      @lock.synchronize { @rows = @store.all.reject { |row| row.name.empty? } }
    end

    def guides = @rows.select { |row| row.kind == BrainStore::CATEGORY }

    def rules = @rows.select { |row| row.kind == BrainStore::RULE }

    def prompts = @rows.select { |row| row.kind == BrainStore::PROMPT }

    # The user's own text that tells the AI how to file a link, or nil: then the bot uses its
    # own, see Categorizer::Base::FILING.
    def filing_prompt
      active = prompts.select(&:active)
      active.first.guide if active.size == 1 && !active.first.guide.strip.empty?
    end

    # Which one that is, in words. nil when there is no prompt here at all.
    def prompt_name
      return if prompts.empty?

      active = prompts.select(&:active)
      return Texts["prompt.none_active"] if active.empty?
      return Texts["prompt.several_active"] if active.size > 1

      filing_prompt ? active.first.name : Texts["prompt.empty"]
    end

    # For the log after loading: [[:info or :warn, text], ...]
    def report
      lines = [[:info, "Brain: #{guides.size} guides, #{rules.size} rules"],
               [prompts.any? && filing_prompt.nil? ? :warn : :info, "Brain: prompt: #{prompt_name || 'built-in'}"]]
      always = rules.count(&:always)
      lines << [:warn, "Brain: #{always} rules have \"Always\", only the newest #{ALWAYS_RULES} are used for every link"] if always > ALWAYS_RULES
      lines
    end

    # What the AI gets to see before it files a link.
    # text: everything we know about the link, to find the guides that fit
    def for_ai(text)
      full = relevant(text).map { |row| "#{row.name}:\n#{row.guide}" }
      full.unshift("The complete guides that may fit this link:") if full.any?
      [overview(text), *full].reject(&:empty?).join("\n\n")
    end

    # What #for_ai sends for this text, for the user: how many rules, and the names of the
    # complete guides.
    def used(text) = { rules: rules_for(text).size, guides: relevant(text).map(&:name) }

    # One line for each guide, and the rules.
    def overview(text)
      lines = best(useful_guides, text, SHORT_GUIDES).map { |row| "- #{row.name}: #{first_line(row.guide)}" }
      lines.unshift("What belongs in the branches, learned from earlier links. Names in here can be old, the tree is always right:") if lines.any?
      [lines.join("\n"), rules_text(text)].reject(&:empty?).join("\n\n")
    end

    # The rules with Always, and the ones that share the most words with this link.
    def rules_text(text)
      chosen = rules_for(text)
      return "" if chosen.empty?

      ["The user's own rules. They win over the guides, and a later rule wins over an earlier one:",
       *chosen.map { |row| "- #{[row.name, row.guide].reject(&:empty?).join(' ')}" }].join("\n")
    end

    # The guide as it is in Notion now, because the user can change it there.
    def current_guide(branch)
      @lock.synchronize do
        row = guide_row(branch) or return ""
        fresh = @store.find(row.id)
        @rows -= [row] unless fresh # deleted in Notion
        fresh ? fresh.guide : ""
      end
    end

    def save_guide(branch, guide)
      @lock.synchronize do
        row = guide_row(branch)
        if row
          @store.update_guide(row.id, guide)
          replace(row, guide: guide)
        else
          @rows += [@store.add(kind: BrainStore::CATEGORY, name: Taxonomy.text(branch), guide: guide)]
        end
      end
    end

    def rule?(text) = rules.any? { |row| row.name == one_line(text) }

    def add_rule(text)
      rule = one_line(text)
      @lock.synchronize { @rows += [@store.add(kind: BrainStore::RULE, name: rule)] }
    end

    # A branch was moved, renamed or merged into another one, with everything below it. If
    # there is a guide at the new place, it gets both texts, and the next link there makes
    # one good guide of them.
    def move(from, to)
      @lock.synchronize do
        guides.each do |row|
          path = Taxonomy.path(row.name)
          move_guide(row, self.class.branch(to + path.drop(from.size))) if path.first(from.size) == from
        end
      end
    end

    private

    def one_line(text) = text.gsub(/\s+/, " ").strip[0, RULE_LIMIT]

    # In their order, because a later rule wins. Of two that say the same, the later one counts.
    def rules_for(text)
      rows = rules
      newest = rows.reverse.sort_by.with_index { |row, index| [row.always ? 0 : 1, index] }
                   .uniq { |row| "#{row.name} #{row.guide}".downcase.split }
      always, others = newest.partition(&:always)
      chosen = always.first(ALWAYS_RULES) + best(others.select { |row| score(row, words(text)).positive? }, text, OTHER_RULES)
      rows.select { |row| chosen.any? { |other| other.equal?(row) } }
    end

    # The rows that share the most words with the text, in the order of the list. With the same
    # score, the first one in the list goes first.
    def best(rows, text, max)
      return rows if rows.size <= max

      known = words(text)
      chosen = rows.sort_by.with_index { |row, index| [-score(row, known), index] }.first(max)
      rows.select { |row| chosen.any? { |other| other.equal?(row) } }
    end

    def score(row, known) = (known & words("#{row.name} #{row.guide}")).size

    def move_guide(row, branch)
      target = guide_row(branch)
      return if target.equal?(row)

      if target
        guide = [target.guide, row.guide].reject(&:empty?).join("\n")[0, Categorizer::Base::GUIDE_LIMIT]
        @store.update_guide(target.id, guide)
        replace(target, guide: guide)
        @store.trash(row.id)
        @rows -= [row]
      else
        @store.rename(row.id, Taxonomy.text(branch))
        replace(row, name: Taxonomy.text(branch))
      end
    end

    def guide_row(branch) = guides.find { |row| row.name.casecmp?(Taxonomy.text(branch)) }

    def useful_guides = guides.select { |row| !row.guide.empty? && @taxonomy.branch?(Taxonomy.path(row.name)) }

    def replace(row, **changes)
      @rows = @rows.map { |other| other.equal?(row) ? BrainStore::Row.new(**row.to_h, **changes) : other }
    end

    def first_line(guide) = guide.lines.first.strip[0, SUMMARY_LIMIT]

    # The branches that share the most words with the link. The name counts more.
    def relevant(text)
      known = words(text)
      scores = useful_guides.to_h do |row|
        [row, (known & words(row.guide)).size + (3 * (known & words(row.name)).size)]
      end
      scores.select { |_row, score| score.positive? }.max_by(FULL_GUIDES) { |_row, score| score }.map(&:first)
    end

    # \p{M}: the vowel signs of Malayalam and other languages. Two letters are only a word in
    # capitals, such as "AI".
    def words(text)
      short = text.scan(/(?<![\p{L}\p{N}])\p{Lu}{2}(?![\p{L}\p{N}])/)
      (text.downcase.scan(/[\p{L}\p{M}\p{N}]{3,}/) + short.map(&:downcase)).uniq - COMMON_WORDS
    end
  end
end
