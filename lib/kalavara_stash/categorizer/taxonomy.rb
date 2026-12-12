module KalavaraStash
  # The category tree, kept in memory:
  #   { "Recipes" => { "Desserts" => 3, "Soups" => 1 } }   (the numbers are counts)
  #
  # There is no fixed list. It is loaded from Notion and grows when links are saved.
  class Taxonomy
    # Used when the AI could not classify a link. The AI never sees this category.
    UNSORTED = "Unsorted".freeze
    TO_REVIEW = "To Review".freeze
    # Shown for links without a sub-category.
    NONE = "(none)".freeze

    def self.from_items(items) = new(pairs(items))

    def self.pairs(items) = items.map { |item| [item.category, item.subcategory] }

    def initialize(pairs = [])
      reload(pairs)
    end

    # pairs: [["Recipes", "Desserts"], ["Recipes", "Desserts"], ...], one per saved link
    def reload(pairs)
      @tree = {}
      pairs.each { |category, subcategory| add(category, subcategory) }
    end

    def add(category, subcategory)
      return if category.to_s.empty?

      subs = (@tree[category] ||= {})
      subcategory = NONE if subcategory.to_s.empty?
      subs[subcategory] = subs.fetch(subcategory, 0) + 1
    end

    # A deleted link. A (sub-)category without links disappears.
    def remove(category, subcategory)
      subcategory = NONE if subcategory.to_s.empty?
      subs = @tree[category]
      return unless subs&.key?(subcategory)

      subs[subcategory] -= 1
      subs.delete(subcategory) unless subs[subcategory].positive?
      @tree.delete(category) if subs.empty?
    end

    def size = @tree.size

    def empty? = @tree.empty?

    # Sorted copy for showing to the user.
    def to_h
      @tree.sort.to_h { |category, subs| [category, subs.sort.to_h] }
    end

    # What the AI gets to see: { "Recipes" => ["Desserts", "Soups"] }
    def for_ai
      to_h.except(UNSORTED).transform_values { |subs| subs.keys - [NONE] }
    end

    # Finds an existing category, ignoring small spelling differences
    # ("web development", "Web-Development"). Returns nil if there is none.
    def find_category(name)
      @tree.keys.find { |existing| same?(existing, name) }
    end

    def find_subcategory(category, name)
      @tree.fetch(category, {}).keys.find { |existing| same?(existing, name) }
    end

    # Splits "web development ruby" into ["Web Development", "Ruby"].
    # Names can contain spaces, so we try the longest possible category first.
    # Returns [category or nil, the remaining text].
    def split_query(text)
      words = text.split
      words.size.downto(1) do |count|
        category = find_category(words.first(count).join(" "))
        return [category, words.drop(count).join(" ")] if category
      end
      [nil, text]
    end

    private

    def same?(one, two)
      simplify(one) == simplify(two)
    end

    def simplify(name)
      name.downcase.gsub("&", "and").gsub(/[^[:alnum:]]/, "")
    end
  end
end
