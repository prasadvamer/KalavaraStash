require "yaml"

module KalavaraStash
  # The settings in config/features.yml. They are read once, when the bot starts.
  #
  # Each one can also be an environment variable with the same name in capital letters, for
  # example WEB_SEARCH for web_search. The first usable value counts: the variable, then the file,
  # then the default here.
  class Features
    class Error < StandardError; end

    FILE = File.expand_path("../../config/features.yml", __dir__).freeze

    # A bot can delete only messages that are younger than 48 hours.
    MAX_KEEP_SECONDS = 47 * 60 * 60
    # How long temporary messages stay in the chat, in seconds, see AutoDelete.
    DEFAULT_KEEP_SECONDS = { error: 20, result: 60, list: 120 }.freeze

    WEB_SEARCH_MODES = %w[never when_needed always].freeze
    DEFAULT_WEB_SEARCH = { new_links: "when_needed", reclassify: "never" }.freeze

    # What a value can be, and how to say that.
    Type = Struct.new(:text, :check)
    SWITCH = Type.new("true or false", ->(value) { [true, false].include?(value) })
    MINUTES = Type.new("a whole number, 1 or more", ->(value) { value.is_a?(Integer) && value.positive? })
    SECONDS = Type.new("a whole number from 1 to #{MAX_KEEP_SECONDS}", ->(value) { value.is_a?(Integer) && value.between?(1, MAX_KEEP_SECONDS) })
    MODE = Type.new("one of: #{WEB_SEARCH_MODES.join(', ')}", ->(value) { WEB_SEARCH_MODES.include?(value) })

    # Every setting: its type and its default
    SETTINGS = {
      "test_revisit_button" => [SWITCH, false],
      "test_revisit_minutes" => [MINUTES, 1],
      "tailored_mode" => [SWITCH, false],
      "web_search" => [SWITCH, false],
      **DEFAULT_WEB_SEARCH.to_h { |kind, mode| ["web_search_#{kind}", [MODE, mode]] },
      "auto_delete" => [SWITCH, false],
      **DEFAULT_KEEP_SECONDS.to_h { |kind, seconds| ["keep_#{kind}_seconds", [SECONDS, seconds]] }
    }.freeze

    # For the log at the start: values that are there, but that we cannot use.
    attr_reader :warnings

    # Without the file and the variables, every feature is off.
    # env: the environment variables
    def self.load(path = FILE, env: {})
      settings = File.exist?(path) ? YAML.safe_load_file(path) : nil
      new(settings || {}, env: env)
    rescue Psych::Exception => e
      raise Error, "Cannot read #{File.basename(path)}: #{e.message}"
    end

    def initialize(settings = {}, env: {})
      raise Error, "features.yml must contain lines such as \"test_revisit_button: false\"." unless settings.is_a?(Hash)

      @warnings = []
      @values = SETTINGS.to_h do |name, (type, default)|
        [name, choose(type, default, { name.upcase => from_env(env[name.upcase]), "#{name} in features.yml" => settings[name] })]
      end
    end

    def test_revisit_button? = @values["test_revisit_button"]

    def test_revisit_minutes = @values["test_revisit_minutes"]

    # The bot speaks by name to the two or more people who use it. Their names come from
    # USER_NAMES, see Users.
    def tailored_mode? = @values["tailored_mode"]

    # Look up on the web what a link or a text is about. It also needs TAVILY_API_KEY.
    def web_search? = @values["web_search"]

    # When to search: { new_links: "when_needed", reclassify: "never" }
    def web_search_modes = DEFAULT_WEB_SEARCH.to_h { |kind, _mode| [kind, @values["web_search_#{kind}"]] }

    # Delete temporary messages after some time.
    def auto_delete? = @values["auto_delete"]

    # { error: 20, result: 60, list: 120 }
    def keep_seconds = DEFAULT_KEEP_SECONDS.to_h { |kind, _seconds| [kind, @values["keep_#{kind}_seconds"]] }

    private

    # found: { where it is => value or nil }, the most important one first
    def choose(type, default, found)
      found = found.compact
      usable = found.select { |_place, value| type.check.call(value) }
      chosen = usable.empty? ? default : usable.values.first
      (found.keys - usable.keys).each { |place| @warnings << "#{place} must be #{type.text}. Using #{chosen}." }
      chosen
    end

    # A variable is always a text: "true" becomes true, and "20" becomes 20. nil when it is empty.
    def from_env(text)
      text = text.to_s.strip.downcase
      return if text.empty?
      return text == "true" if %w[true false].include?(text)

      Integer(text, 10, exception: false) || text
    end
  end
end
