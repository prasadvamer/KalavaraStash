require "anthropic"
require_relative "base"

module KalavaraStash
  module Categorizer
    # Anthropic's Claude, with the official SDK. Needs paid credits.
    class Claude < Base
      def initialize(api_key:, model:, **client_options)
        super(api_key: api_key, model: model)
        @client = Anthropic::Client.new(api_key: api_key, timeout: 60, **client_options)
      end

      private

      def status_request
        ["https://api.anthropic.com/v1/models/#{model}", { "x-api-key" => @api_key, "anthropic-version" => "2023-06-01" }]
      end

      def ask(prompt, instructions, schema)
        message = @client.messages.create(
          model: model,
          max_tokens: max_tokens,
          system_: instructions,
          messages: [{ role: "user", content: prompt }],
          output_config: {
            effort: "low", # a simple task: keeps it fast and cheap
            format: { type: "json_schema", schema: schema }
          }
        )
        read_text(message)
      rescue Anthropic::Errors::APIStatusError => e
        raise api_error(e.status, e.type)
      rescue Anthropic::Errors::APIConnectionError
        raise Error, Texts["ai_errors.unreachable", name: name, reason: nil]
      end

      # stop_reason says why Claude stopped. Only a complete answer is useful.
      def read_text(message)
        case message.stop_reason
        when :refusal then raise Error, Texts["ai_errors.declined", name: name]
        when :max_tokens then raise Error, Texts["ai_errors.cut_off", name: name]
        end
        message.content.find { |block| block.type == :text }&.text
      end
    end
  end
end
