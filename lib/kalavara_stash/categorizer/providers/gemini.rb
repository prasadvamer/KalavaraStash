require_relative "json_api"

module KalavaraStash
  module Categorizer
    # Google Gemini. The free tier lets Google use the content to improve its products.
    class Gemini < Base
      include JsonApi

      URL = "https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent".freeze

      private

      def status_request
        ["https://generativelanguage.googleapis.com/v1beta/models/#{model}", { "x-goog-api-key" => @api_key }]
      end

      def ask(prompt, instructions, schema)
        request = @limits&.start(model)
        status, data = post_json(format(URL, model), { "x-goog-api-key" => @api_key }, request_body(prompt, instructions, schema))
        request&.tokens = data.dig("usageMetadata", "promptTokenCount").to_i
        raise api_error(status, error_details(data)) unless status == 200

        read_text(data)
      end

      def request_body(prompt, instructions, schema)
        {
          systemInstruction: { parts: [{ text: instructions }] },
          contents: [{ role: "user", parts: [{ text: prompt }] }],
          generationConfig: {
            maxOutputTokens: max_tokens,
            thinkingConfig: { thinkingLevel: "LOW" },
            responseMimeType: "application/json",
            responseJsonSchema: schema
          }
        }
      end

      def read_text(data)
        candidate = data.dig("candidates", 0)
        raise Error, Texts["ai_errors.declined", name: name] unless candidate # the prompt was blocked

        reason = candidate["finishReason"]
        raise Error, Texts["ai_errors.stopped_early", name: name, reason: reason] unless reason == "STOP"

        parts = candidate.dig("content", "parts") || []
        parts.reject { |part| part["thought"] }.map { |part| part["text"] }.join
      end
    end
  end
end
