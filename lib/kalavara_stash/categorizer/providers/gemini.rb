require_relative "json_api"

module KalavaraStash
  module Categorizer
    # Google Gemini. The free tier lets Google use the content to improve its products.
    class Gemini < Base
      include JsonApi

      URL = "https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent".freeze

      private

      def ask(prompt)
        status, data = post_json(format(URL, model), { "x-goog-api-key" => @api_key }, request_body(prompt))
        raise api_error(status, error_details(data)) unless status == 200

        read_text(data)
      end

      def request_body(prompt)
        {
          systemInstruction: { parts: [{ text: INSTRUCTIONS }] },
          contents: [{ role: "user", parts: [{ text: prompt }] }],
          generationConfig: {
            maxOutputTokens: MAX_TOKENS,
            thinkingConfig: { thinkingLevel: "LOW" },
            responseMimeType: "application/json",
            responseJsonSchema: SCHEMA
          }
        }
      end

      def read_text(data)
        candidate = data.dig("candidates", 0)
        raise Error, "Gemini declined to classify this link." unless candidate # the prompt was blocked

        reason = candidate["finishReason"]
        raise Error, "Gemini stopped early (#{reason})." unless reason == "STOP"

        parts = candidate.dig("content", "parts") || []
        parts.reject { |part| part["thought"] }.map { |part| part["text"] }.join
      end
    end
  end
end
