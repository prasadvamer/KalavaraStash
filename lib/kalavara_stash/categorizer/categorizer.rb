require_relative "providers/claude"
require_relative "providers/gemini"
require_relative "providers/openai_compatible"

module KalavaraStash
  # Chooses the AI that sorts the links. AI_PROVIDER in .env decides which one.
  #
  # To add a provider: write a class with an #ask method (see providers/base.rb)
  # and add a line here.
  module Categorizer
    # name => [class, setting with the key, setting with the model, default model]
    PROVIDERS = {
      "claude" => [Claude, "ANTHROPIC_API_KEY", "CLAUDE_MODEL", "claude-haiku-5-5"],
      "gemini" => [Gemini, "GEMINI_API_KEY", "GEMINI_MODEL", "gemini-3.8-flash"],
      "groq" => [Groq, "GROQ_API_KEY", "GROQ_MODEL", "openai/gpt-oss-120b"],
      # openrouter/free picks one of the free models that are available right now
      "openrouter" => [OpenRouter, "OPENROUTER_API_KEY", "OPENROUTER_MODEL", "openrouter/free"]
    }.freeze

    # settings: ENV, or a Hash in the tests. Raises ConfigError for wrong settings.
    def self.from_settings(settings)
      read = ->(name) { settings[name].to_s.strip }

      provider = read.call("AI_PROVIDER").downcase
      provider = "claude" if provider.empty?
      klass, key_name, model_name, default_model = PROVIDERS.fetch(provider) do
        raise ConfigError, "AI_PROVIDER=#{provider} is unknown. Use one of: #{PROVIDERS.keys.join(', ')}."
      end

      key = read.call(key_name)
      raise ConfigError, "AI_PROVIDER=#{provider} needs a value for #{key_name}." if key.empty?

      models = model_list(read.call(model_name))
      klass.new(api_key: key, model: models.empty? ? default_model : models)
    end

    # "a, b,,a" -> ["a", "b"]: the first model is asked first, the others are its backups.
    def self.model_list(text) = text.split(",").map(&:strip).reject(&:empty?).uniq
  end
end
