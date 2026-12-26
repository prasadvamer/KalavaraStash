require "yaml"

module KalavaraStash
  # Every text that the user sees, from config/message_formats.yml:
  #
  #   Texts["delete.ask", title: "Appam"]  # => Delete "Appam"?
  #
  # {title} is a value. A part in [ ] disappears when a value inside it is nil or empty.
  #
  # The file is read again when it changed. A mistake in it never stops the bot: the last good
  # text stays, and the mistake goes to the log.
  class Texts
    class Error < StandardError; end

    FILE = File.expand_path("../../config/message_formats.yml", __dir__).freeze
    VALUE = /\{([a-z]\w*)\}/
    OPTIONAL = /\[([^\[\]]*\{[a-z]\w*\}[^\[\]]*)\]/

    class << self
      # Reads the file at the start of the bot. Raises an Error when it has a mistake.
      def load(logger: nil) = @default = new(logger: logger)

      def [](key, **values) = default[key, **values]
      def pattern(...) = default.pattern(...)
      def lines(key) = default.lines(key)
      def version = default.version

      private

      def default = @default ||= new
    end

    def initialize(path: FILE, logger: nil)
      @path = path
      @logger = logger
      @lock = Mutex.new # several threads send messages
      @version = 1
      @changed = changed
      @texts = read
      problems = problems(@texts)
      raise Error, "#{file}: #{problems.join(' ')}" if problems.any?
    end

    # The finished text. values: a value that the text does not use is ignored, and a {name}
    # that we do not know stays visible.
    def [](key, **values)
      # First only the text from the file: a value can contain brackets too.
      text = template(key).gsub(OPTIONAL) { |part| missing?(part, values) ? "" : part[1..-2] }
      text.gsub(VALUE) { |name| values.fetch(name[1..-2].to_sym, name).to_s }
    end

    # To read the values from a message that we sent before, for example
    #   Texts.pattern("lists.search").match("Results for \"pasta\"")[:word]
    # last: the name of the last value that we need. What comes after it does not matter.
    # parts: { name => the key of the text that is in this place }
    def pattern(key, last: nil, **parts)
      text = template(key)
      text = text[/\A.*?\{#{last}\}/m] || text if last
      Regexp.new("\\A#{source(text, parts)}")
    end

    # A text with one entry on each line.
    def lines(key) = template(key).lines.map(&:strip).reject(&:empty?)

    # { key => text }, for the tests
    def to_h = @texts.dup

    # Another number after each change of the file.
    def version
      refresh
      @version
    end

    private

    def file = File.basename(@path)

    def template(key)
      refresh
      @texts.fetch(key) do
        @logger&.error("#{file}: the text #{key} is missing.")
        "{#{key}}"
      end
    end

    def missing?(part, values)
      part.scan(VALUE).flatten.map(&:to_sym).any? { |name| values.key?(name) && values[name].to_s.empty? }
    end

    def source(text, parts)
      if (optional = text.match(OPTIONAL))
        return "#{source(optional.pre_match, parts)}(?:#{source(optional[1], parts)})?#{source(optional.post_match, parts)}"
      end

      text.split(/(\{[a-z]\w*\})/).map do |piece|
        name = piece[/\A#{VALUE}\z/, 1]
        if name.nil? then Regexp.escape(piece)
        elsif parts.key?(name.to_sym) then source(template(parts[name.to_sym]), {})
        else "(?<#{name}>.+)"
        end
      end.join
    end

    # --- Reading the file ---

    def refresh
      return if changed == @changed

      @lock.synchronize do
        now = changed
        next if now == @changed # another thread was faster

        @changed = now
        update(read)
      rescue Error => e
        @logger&.error("#{e.message} The bot keeps the last good texts.")
      end
    end

    # A text with a mistake, or one that is gone, stays as it was.
    def update(texts)
      problems(texts, @texts.keys).each { |problem| @logger&.error("#{file}: #{problem} The bot keeps the last good text.") }
      @texts = @texts.merge(texts.select { |_key, text| good?(text) })
      @version += 1
      @logger&.info("#{file} was read again")
    end

    # Tells us that the file is not the same any more. nil: there is no file.
    def changed
      stat = File.stat(@path)
      [stat.mtime, stat.size]
    rescue SystemCallError
      nil
    end

    # { "delete.ask" => "Delete \"{title}\"?" }
    def read
      texts = YAML.safe_load_file(@path)
      raise Error, "#{file} contains no texts." unless texts.is_a?(Hash) && texts.any?

      flatten(texts)
    rescue SystemCallError, Psych::Exception => e
      raise Error, "Cannot read #{file}: #{e.message}."
    end

    def flatten(texts, group = nil)
      texts.each_with_object({}) do |(name, value), all|
        key = [group, name].compact.join(".")
        value.is_a?(Hash) ? all.merge!(flatten(value, key)) : all[key] = value.is_a?(String) ? value.chomp : value
      end
    end

    # Telegram refuses an empty text. Without quotes, YAML reads No as false and 5 as a number.
    def good?(text) = text.is_a?(String) && !text.strip.empty?

    def problems(texts, needed = [])
      wrong = texts.reject { |_key, text| good?(text) }.keys.map { |key| "#{key} must be a text in quotes." }
      wrong + (needed - texts.keys).map { |key| "#{key} is missing." }
    end
  end
end
