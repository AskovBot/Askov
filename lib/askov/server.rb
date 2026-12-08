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
require "openssl"
require "socket"

require_relative "config"
require_relative "commands"
require_relative "github"
require_relative "onboarding"
require_relative "openrouter"

module Askov
  module Server
    # Verify a GitHub webhook HMAC-SHA256 signature (X-Hub-Signature-256).
    def self.verify_signature(secret, payload, signature)
      return false if signature.nil?

      expected = "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', secret, payload)}"
      return false unless expected.bytesize == signature.bytesize

      OpenSSL.fixed_length_secure_compare(expected, signature)
    end

    def self.handle_issue_comment(options, payload)
      return unless payload["action"] == "created"

      body = payload.dig("comment", "body") || ""
      parsed = Commands.parse_command(body)
      return if parsed.nil?

      sender = payload.dig("comment", "user", "login") || ""
      return if payload.dig("comment", "user", "type") == "Bot"

      owner = payload.dig("repository", "owner", "login")
      repo = payload.dig("repository", "name")
      issue_number = payload.dig("issue", "number")
      return if owner.nil? || repo.nil? || issue_number.nil?

      client = build_client(options)
      config = Config.load_repo_config(client, owner, repo)
      issue = client.get_issue(owner, repo, issue_number)
      reply = Commands.handle_command(
        { client: client, config: config, owner: owner, repo: repo,
          issue_number: issue_number, issue: issue, sender: sender },
        parsed
      )
      client.create_comment(owner, repo, issue_number, reply)
    end

    def self.handle_installation(options, payload)
      return unless payload["action"] == "created"

      installation_id = payload.dig("installation", "id")
      repositories = payload["repositories"] || []
      return if installation_id.nil? || repositories.empty?

      client = build_client(options)
      openrouter = build_openrouter(options)
      repositories.each do |repo_info|
        full_name = repo_info["full_name"]
        next if full_name.nil?

        owner, repo = full_name.split("/", 2)
        next if owner.nil? || repo.nil?

        Onboarding.run_installation(
          client: client, owner: owner, repo: repo,
          installation_id: installation_id, openrouter: openrouter
        )
      end
    end

    def self.build_openrouter(options)
      api_key = options[:openrouter_api_key]
      return nil if api_key.nil? || api_key.empty?

      OpenRouter::Client.new(
        api_key: api_key,
        model: options[:openrouter_model] || OpenRouter::DEFAULT_MODEL,
        transport: options[:openrouter_transport]
      )
    end

    def self.build_client(options)
      if options[:client_factory]
        options[:client_factory].call
      elsif options[:get_token]
        GitHubClient.new(get_token: options[:get_token])
      else
        GitHubClient.new(token: options[:token])
      end
    end

    # Minimal HTTP server on the Ruby standard library (TCPServer). WEBrick
    # is a bundled gem since Ruby 3.0 and is not guaranteed to be installed,
    # so the server is built on the socket library instead. No gems required.
    class WebhookServer
      attr_reader :port

      def initialize(port:, token: nil, get_token: nil, webhook_secret: nil, client_factory: nil,
                     openrouter_api_key: nil, openrouter_model: nil, openrouter_transport: nil)
        @port = port
        @options = {
          token: token,
          get_token: get_token,
          webhook_secret: webhook_secret,
          client_factory: client_factory,
          openrouter_api_key: openrouter_api_key,
          openrouter_model: openrouter_model,
          openrouter_transport: openrouter_transport
        }
        @listener = nil
        @running = false
      end

      def start
        trap("INT") { shutdown }
        trap("TERM") { shutdown }
        @listener = TCPServer.new("127.0.0.1", @port)
        @port = @listener.addr[1]
        @running = true
        while @running
          begin
            connection = @listener.accept
          rescue IOError, Errno::EINVAL
            break
          end
          Thread.new(connection) { |conn| handle_connection(conn) }
        end
      ensure
        @listener&.close
        @listener = nil
      end

      def shutdown
        @running = false
        @listener&.close
      rescue IOError
        nil
      end

      private

      def handle_connection(connection)
        request_line = connection.gets
        return if request_line.nil?

        method, path, _version = request_line.split(" ", 3)
        headers = read_headers(connection)
        body = read_body(connection, headers)
        status, data = dispatch(method, path, headers, body)
        write_response(connection, status, data)
      rescue StandardError => e
        warn "Failed to handle HTTP request: #{e.class}: #{e.message}"
      ensure
        connection.close
      end

      def read_headers(connection)
        headers = {}
        while (line = connection.gets)
          line = line.chomp
          break if line.empty?

          name, value = line.split(":", 2)
          headers[name.strip.downcase] = value.strip if name && value
        end
        headers
      end

      def read_body(connection, headers)
        length = (headers["content-length"] || "0").to_i
        return "" if length <= 0

        connection.read(length) || ""
      end

      def dispatch(method, path, headers, body)
        if method == "GET" && path == "/"
          [200, { "name" => "askov", "status" => "ok" }]
        elsif method == "POST" && path == "/webhooks/github"
          handle_webhook(headers, body)
        else
          [404, { "error" => "Not found" }]
        end
      end

      def handle_webhook(headers, body)
        payload = body || ""
        secret = @options[:webhook_secret]
        unless secret.nil?
          signature = headers["x-hub-signature-256"]
          unless Server.verify_signature(secret, payload, signature)
            return [401, { "error" => "Invalid signature" }]
          end
        end

        event = headers["x-github-event"] || ""
        # Answer fast; the work happens in the background.
        return [200, { "ok" => true }] if event == "ping"

        Thread.new do
          begin
            parsed = JSON.parse(payload)
            if event == "issue_comment"
              Server.handle_issue_comment(@options, parsed)
            elsif event == "installation"
              Server.handle_installation(@options, parsed)
            end
          rescue StandardError => e
            warn "Failed to handle #{event}: #{e.class}: #{e.message}"
          end
        end
        [200, { "ok" => true }]
      end

      def write_response(connection, status, data)
        body = JSON.generate(data)
        reason = { 200 => "OK", 401 => "Unauthorized", 404 => "Not Found" }[status] || "OK"
        connection.write(
          "HTTP/1.1 #{status} #{reason}\r\n" \
          "Content-Type: application/json; charset=utf-8\r\n" \
          "Content-Length: #{body.bytesize}\r\n" \
          "Connection: close\r\n\r\n#{body}"
        )
      end
    end

    def self.create_webhook_server(port:, token: nil, get_token: nil, webhook_secret: nil, client_factory: nil,
                                   openrouter_api_key: nil, openrouter_model: nil, openrouter_transport: nil)
      WebhookServer.new(
        port: port, token: token, get_token: get_token,
        webhook_secret: webhook_secret, client_factory: client_factory,
        openrouter_api_key: openrouter_api_key,
        openrouter_model: openrouter_model,
        openrouter_transport: openrouter_transport
      )
    end
  end
end
