require "yaml"

module KalavaraStash
  # The switches in config/features.yml. They are read once, when the bot starts.
  class Features
    class Error < StandardError; end

    FILE = File.expand_path("../../config/features.yml", __dir__).freeze

    DEFAULT_TEST_REVISIT_MINUTES = 1

    # Without the file, every feature is off.
    def self.load(path = FILE)
      settings = File.exist?(path) ? YAML.safe_load_file(path) : nil
      new(settings || {})
    rescue Psych::Exception => e
      raise Error, "Cannot read #{File.basename(path)}: #{e.message}"
    end

    def initialize(settings = {})
      raise Error, "features.yml must contain lines such as \"test_revisit_button: false\"." unless settings.is_a?(Hash)

      @settings = settings
    end

    def test_revisit_button? = @settings["test_revisit_button"] == true

    # The bot speaks by name to the two or more people who use it. Their names come from
    # USER_NAMES, see Users.
    def tailored_mode? = @settings["tailored_mode"] == true

    # Look up on the web what a link or a text is about. It also needs TAVILY_API_KEY.
    def web_search? = @settings["web_search"] == true

    # A missing or wrong value counts as the default.
    def test_revisit_minutes
      minutes = @settings["test_revisit_minutes"]
      minutes.is_a?(Integer) && minutes.positive? ? minutes : DEFAULT_TEST_REVISIT_MINUTES
    end
  end
end
