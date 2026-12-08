# Askov, a Github Bot
# Copyright (C) 2026 AskovBot
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program. If not, see <https://www.gnu.org/licenses/>.

require "json"

module Askov
  class OpenRouterError < StandardError; end

  # Minimal client for the OpenRouter chat completions API.
  # Only the endpoint the bot needs is used:
  # https://openrouter.ai/api/v1/chat/completions
  module OpenRouter
    ENDPOINT = "https://openrouter.ai/api/v1/chat/completions"
    DEFAULT_MODEL = "openai/gpt-4o-mini"

    class Client
      def initialize(api_key:, model: DEFAULT_MODEL, transport: nil)
        raise ArgumentError, "OPENROUTER_API_KEY is required" if api_key.nil? || api_key.empty?

        @api_key = api_key
        @model = model
        @transport = transport || Http.method(:request)
      end

      # Send chat messages and return the assistant's reply text.
      def complete(messages)
        headers = {
          "Authorization" => "Bearer #{@api_key}",
          "Content-Type" => "application/json"
        }
        body = { "model" => @model, "messages" => messages }
        status, text = @transport.call("POST", ENDPOINT, headers, JSON.generate(body))
        unless status >= 200 && status < 300
          message = "OpenRouter API error #{status}"
          begin
            data = JSON.parse(text)
            message = data["error"]["message"] if data.is_a?(Hash) && data["error"].is_a?(Hash) && data["error"]["message"].is_a?(String)
          rescue JSON::ParserError
            # Keep the generic message when the body is not JSON.
          end
          raise OpenRouterError, message
        end

        data = JSON.parse(text)
        content = data.dig("choices", 0, "message", "content")
        raise OpenRouterError, "OpenRouter returned a completion without content." if content.nil? || content.empty?

        content
      end
    end
  end
end
