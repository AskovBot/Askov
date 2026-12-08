require "json"
require "openssl"
require "webrick"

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

    class WebhookServer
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
        @server = WEBrick::HTTPServer.new(
          Port: port,
          Logger: WEBrick::Log.new(File::NULL),
          AccessLog: []
        )
        mount_routes
      end

      def mount_routes
        @server.mount_proc "/" do |request, response|
          if request.request_method == "GET" && request.path == "/"
            json_response(response, 200, { "name" => "askov", "status" => "ok" })
          elsif request.request_method == "POST" && request.path == "/webhooks/github"
            handle_webhook(request, response)
          else
            json_response(response, 404, { "error" => "Not found" })
          end
        end
      end

      def handle_webhook(request, response)
        payload = request.body || ""
        secret = @options[:webhook_secret]
        unless secret.nil?
          signature = request["X-Hub-Signature-256"]
          unless Server.verify_signature(secret, payload, signature)
            json_response(response, 401, { "error" => "Invalid signature" })
            return
          end
        end

        event = request["X-GitHub-Event"] || ""
        # Answer fast; the work happens in the background.
        json_response(response, 200, { "ok" => true })
        return if event == "ping"

        Thread.new do
          begin
            payload = JSON.parse(payload)
            if event == "issue_comment"
              Server.handle_issue_comment(@options, payload)
            elsif event == "installation"
              Server.handle_installation(@options, payload)
            end
          rescue StandardError => e
            warn "Failed to handle #{event}: #{e.class}: #{e.message}"
          end
        end
      end

      def json_response(response, status, data)
        body = JSON.generate(data)
        response.status = status
        response["Content-Type"] = "application/json; charset=utf-8"
        response.body = body
      end

      def start
        trap("INT") { shutdown }
        trap("TERM") { shutdown }
        @server.start
      end

      def shutdown
        @server.shutdown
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
