require_relative "json_api"

module KalavaraStash
  module Categorizer
    # Many AI services copied the API format of OpenAI. Groq and OpenRouter both use
    # it, so they share this class and differ only in the address and a few options.
    class OpenAICompatible < Base
      include JsonApi

      private

      def ask(prompt, instructions, schema)
        status, data = send_request(request_body(prompt, instructions, schema))
        # Some models do not know json_schema and answer 400. Then we try once more
        # and describe the format in words instead.
        status, data = send_request(plain_request_body(prompt, instructions, schema)) if status == 400
        raise api_error(status, error_details(data)) unless status == 200

        read_text(data)
      end

      def send_request(body)
        status, data = post_json(url, headers, body)
        # OpenRouter can send status 200 and still have an error in the body.
        error = data["error"] || data.dig("choices", 0, "error")
        status = error["code"].to_i if status == 200 && error.is_a?(Hash)
        [status, error ? { "error" => error } : data]
      end

      def headers = { "Authorization" => "Bearer #{@api_key}" }

      def request_body(prompt, instructions, schema)
        plain_request(instructions, prompt).merge(
          response_format: {
            type: "json_schema",
            json_schema: { name: "answer", strict: true, schema: schema }
          },
          **options
        )
      end

      def plain_request_body(prompt, instructions, schema)
        format_text = "Answer only with one JSON object that follows this JSON schema:\n#{JSON.generate(schema)}"
        plain_request("#{instructions}\n#{format_text}", prompt)
      end

      def plain_request(instructions, prompt)
        {
          model: model,
          max_completion_tokens: max_tokens,
          messages: [{ role: "system", content: instructions }, { role: "user", content: prompt }]
        }
      end

      def read_text(data)
        choice = data.dig("choices", 0) || {}
        raise Error, Texts["ai_errors.cut_off", name: name] if choice["finish_reason"] == "length"
        raise Error, Texts["ai_errors.declined", name: name] if choice["finish_reason"] == "content_filter"

        choice.dig("message", "content")
      end
    end

    # groq.com: fast, with a free plan.
    class Groq < OpenAICompatible
      private

      def url = "https://api.groq.com/openai/v1/chat/completions"

      def status_request = ["https://api.groq.com/openai/v1/models/#{model}", headers]

      # The free plan allows 8,000 tokens a minute, and this number counts as used.
      def max_tokens = 4000

      def options = { reasoning_effort: "high" }
    end

    # openrouter.ai: one key for many models. Free models end with ":free".
    class OpenRouter < OpenAICompatible
      # The answer is about the key: the money spent and the free requests of today.
      def live_status(http)
        data = super["data"]
        data.is_a?(Hash) ? data : {}
      end

      private

      def url = "https://openrouter.ai/api/v1/chat/completions"

      def status_request = ["https://openrouter.ai/api/v1/key", headers]

      def headers = super.merge("X-OpenRouter-Title" => "KalavaraStash")

      def options = { reasoning: { effort: "high" } }

      # openrouter/free chooses a model itself. The answer says which one.
      def read_text(data)
        @logger&.info("#{model} chose the model #{data['model']}") if model.start_with?("openrouter/") && data["model"]
        super
      end
    end
  end
end
