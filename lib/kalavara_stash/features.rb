require "yaml"

module KalavaraStash
  # The switches in config/features.yml. They are read once, when the bot starts.
  class Features
    class Error < StandardError; end

    FILE = File.expand_path("../../config/features.yml", __dir__).freeze

    DEFAULT_TEST_REVISIT_MINUTES = 1

    # How long temporary messages stay in the chat, in seconds, see AutoDelete.
    DEFAULT_KEEP_SECONDS = { error: 20, result: 60, list: 120 }.freeze
    # A bot can delete only messages that are younger than 48 hours.
    MAX_KEEP_SECONDS = 47 * 60 * 60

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

    # Delete temporary messages after some time.
    def auto_delete? = @settings["auto_delete"] == true

    # { error: 20, result: 60, list: 120 }. A missing or wrong value counts as the default.
    def keep_seconds
      DEFAULT_KEEP_SECONDS.to_h { |kind, default| [kind, keep_seconds?(kind) ? @settings["keep_#{kind}_seconds"] : default] }
    end

    # For the log at the start: values that are there, but that we cannot use.
    def warnings
      DEFAULT_KEEP_SECONDS.reject { |kind, _default| @settings["keep_#{kind}_seconds"].nil? || keep_seconds?(kind) }
                          .map do |kind, default|
        "keep_#{kind}_seconds in features.yml must be a whole number from 1 to #{MAX_KEEP_SECONDS}. Using #{default}."
      end
    end

    # A missing or wrong value counts as the default.
    def test_revisit_minutes
      minutes = @settings["test_revisit_minutes"]
      minutes.is_a?(Integer) && minutes.positive? ? minutes : DEFAULT_TEST_REVISIT_MINUTES
    end

    private

    def keep_seconds?(kind)
      seconds = @settings["keep_#{kind}_seconds"]
      seconds.is_a?(Integer) && seconds.between?(1, MAX_KEEP_SECONDS)
    end
  end
end
