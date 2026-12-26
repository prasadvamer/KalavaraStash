module KalavaraStash
  # The domain tree, kept in memory. A place in the tree is a path of 1 to 5 names:
  #   ["Technology", "AI", "Agents"]
  #
  # There is no fixed list. It is loaded from Notion and grows when links are saved.
  #
  # We only store how many links are directly at each path, the rest follows from that. Two
  # threads use this class, so the Hash is never changed, only replaced by a new one.
  class Taxonomy
    MAX_LEVELS = 5 # Domain, Sub-Domain, Area, Division, Focus
    SEPARATOR = " > ".freeze

    # Used when the AI could not classify a link. The AI never sees this category.
    UNSORTED = "Unsorted".freeze
    TO_REVIEW = "To Review".freeze

    def self.from_items(items) = new(items.map(&:path))

    # ["Technology", "AI"] <-> "Technology > AI"
    def self.text(path) = path.join(SEPARATOR)
    def self.path(text) = text.to_s.split(">").map(&:strip).reject(&:empty?)

    # Ignores small spelling differences ("web development", "Web-Development").
    def self.same?(one, two) = simplify(one) == simplify(two)
    # "C", "C++" and "C#" are different names.
    def self.simplify(name) = name.downcase.gsub("&", "and").gsub("+", "plus").gsub("#", "sharp").gsub(/[^[:alnum:]]/, "")

    # paths: one for each saved link
    def initialize(paths = [])
      @lock = Mutex.new
      reload(paths)
    end

    def reload(paths)
      @lock.synchronize { @counts = paths.reject(&:empty?).tally }
    end

    def add(path) = change { |counts| counts[path] = counts.fetch(path, 0) + 1 unless path.empty? }

    # A deleted link. A branch without links disappears.
    def remove(path)
      change do |counts|
        counts[path] -= 1 if counts.key?(path)
        counts.delete(path) if counts[path]&.zero?
      end
    end

    # One link got another place.
    def move(from, to)
      remove(from)
      add(to)
    end

    # A branch with everything in it got another place, which may exist already.
    def rename(from, to)
      change do |counts|
        inside = counts.select { |path, _count| below?(path, from) }
        inside.each_key { |path| counts.delete(path) }
        inside.each do |path, count|
          target = to + path.drop(from.size)
          counts[target] = counts.fetch(target, 0) + count
        end
      end
    end

    def copy
      counts = @counts
      Taxonomy.new(counts.flat_map { |path, count| [path] * count })
    end

    # The number of main categories.
    def size = children([]).size

    def empty? = @counts.empty?

    # Every place in the tree, also the ones that only have branches below them.
    def branches
      @counts.keys.flat_map { |path| (1..path.size).map { |size| path.first(size) } }.uniq.sort
    end

    def branch?(path) = !path.empty? && @counts.any? { |other, _count| below?(other, path) }

    # The next level with all links below it: { "Agents" => 3, "Courses" => 1 }
    def children(path)
      counts = Hash.new(0)
      @counts.each { |other, count| counts[other[path.size]] += count if below?(other, path) && other.size > path.size }
      counts.sort.to_h
    end

    # All links in a branch.
    def total(path) = @counts.sum { |other, count| below?(other, path) ? count : 0 }

    # Only the links that are in no deeper branch.
    def direct(path) = @counts.fetch(path, 0)

    # How many levels there are below this branch.
    def depth_below(path)
      @counts.keys.select { |other| below?(other, path) }.map { |other| other.size - path.size }.max || 0
    end

    # What the AI gets to see. The number is the count of links directly at this place.
    #   Technology
    #     AI (2)
    #       Agents (5)
    def for_ai
      branches.reject { |path| path.first == UNSORTED }.map do |path|
        count = direct(path)
        "#{'  ' * (path.size - 1)}#{path.last}#{" (#{count})" if count.positive?}"
      end.join("\n")
    end

    # The same path with the spelling that already exists, so "recipes" does not become a
    # second "Recipes".
    def resolve(path)
      path.each_with_object([]) do |name, found|
        found << (children(found).keys.find { |existing| self.class.same?(existing, name) } || name)
      end
    end

    # Finds the branch at the start of "ai agents ruby": [["Technology", "AI", "Agents"], "ruby"]
    # The first levels can be left out, and ">" between the names is allowed. We try the
    # longest text first, and main categories before deeper ones.
    # Returns [path or nil, the remaining text].
    def split_query(text)
      words = text.tr(">", " ").split
      known = branches.sort_by { |path| [path.size, path] }
      words.size.downto(1) do |count|
        query = self.class.simplify(words.first(count).join)
        next if query.empty?

        path = known.find { |names| names.each_index.any? { |start| self.class.simplify(names.drop(start).join) == query } }
        return [path, words.drop(count).join(" ")] if path
      end
      [nil, text]
    end

    private

    def below?(path, branch) = path.first(branch.size) == branch

    def change
      @lock.synchronize do
        counts = @counts.dup
        yield counts
        @counts = counts
      end
    end
  end
end
