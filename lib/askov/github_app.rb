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

require "base64"
require "json"
require "openssl"
require "time"

module Askov
  # GitHub App authentication, with no runtime dependencies.
  #
  # A GitHub App authenticates in two steps:
  # 1. Sign a short-lived JWT (RS256) with the App ID and the private key.
  # 2. Exchange the JWT for an installation access token, which is what
  #    actually calls the GitHub API on behalf of the installation.
  #
  # Installation tokens expire after one hour, so they are cached here and
  # refreshed automatically shortly before they expire.
  module GitHubApp
    TOKEN_REFRESH_MARGIN_SECONDS = 60
    JWT_SKEW_SECONDS = 60
    JWT_LIFETIME_SECONDS = 540

    def self.base64url(data)
      Base64.urlsafe_encode64(data).delete("=")
    end

    # Build a signed JWT for a GitHub App (RS256).
    # `iat` is set 60 seconds in the past to absorb clock skew, and the
    # token expires 9 minutes after `iat` (GitHub allows at most 10).
    def self.create_app_jwt(app_id, private_key_pem, now = Time.now)
      header = { "alg" => "RS256", "typ" => "JWT" }
      iat = now.to_i - JWT_SKEW_SECONDS
      payload = { "iat" => iat, "exp" => iat + JWT_LIFETIME_SECONDS, "iss" => app_id.to_s }
      encoded_header = base64url(JSON.generate(header))
      encoded_payload = base64url(JSON.generate(payload))
      data = "#{encoded_header}.#{encoded_payload}"
      key = OpenSSL::PKey::RSA.new(private_key_pem)
      signature = key.sign(OpenSSL::Digest.new("SHA256"), data)
      "#{data}.#{base64url(signature)}"
    end

    # Resolve the value of ASKOV_PRIVATE_KEY: either the PEM contents
    # themselves (newlines may be escaped as `\n`, as is common in
    # environment variables), or the path of a .pem file to read.
    # The private key is never written anywhere.
    def self.resolve_private_key(value)
      if value.include?("-----BEGIN")
        "#{value.gsub("\\n", "\n").strip}\n"
      else
        File.read(value.strip)
      end
    end

    class Auth
      def initialize(app_id:, private_key:, installation_id:, base_url: "https://api.github.com",
                     transport: nil, now: nil)
        @app_id = app_id.to_s
        @private_key = private_key
        @installation_id = installation_id
        @base_url = base_url
        @transport = transport || Http.method(:request)
        @now = now || -> { Time.now }
        @cached = nil
        @mutex = Mutex.new
      end

      # Return a valid installation access token, exchanging a fresh JWT
      # when there is no cached token or it is about to expire.
      # Concurrent callers share a single in-flight exchange.
      def get_token
        @mutex.synchronize do
          now = @now.call
          if @cached && (@cached[:expires_at] - TOKEN_REFRESH_MARGIN_SECONDS) > now.to_i
            return @cached[:token]
          end

          @cached = exchange(now)
          @cached[:token]
        end
      end

      private

      def exchange(now)
        jwt = GitHubApp.create_app_jwt(@app_id, @private_key, now)
        headers = {
          "Accept" => "application/vnd.github+json",
          "Authorization" => "Bearer #{jwt}",
          "User-Agent" => "askov",
          "X-GitHub-Api-Version" => "2022-11-28"
        }
        status, text = @transport.call(
          "POST", "#{@base_url}/app/installations/#{@installation_id}/access_tokens", headers, nil
        )
        unless status >= 200 && status < 300
          message = "GitHub API error #{status}"
          begin
            data = JSON.parse(text)
            message = data["message"] if data.is_a?(Hash) && data["message"].is_a?(String)
          rescue JSON::ParserError
            # Keep the generic message when the body is not JSON.
          end
          raise GitHubError, "Failed to exchange the GitHub App JWT for an installation token (#{status}): #{message}"
        end
        data = JSON.parse(text)
        unless data.is_a?(Hash) && data["token"].is_a?(String) && data["expires_at"].is_a?(String)
          raise GitHubError, "GitHub returned an installation token response without token or expires_at."
        end

        { token: data["token"], expires_at: Time.parse(data["expires_at"]).to_i }
      end
    end

    # Resolve how the bot authenticates, from the environment.
    # GitHub App mode wins when ASKOV_APP_ID, ASKOV_PRIVATE_KEY and
    # ASKOV_INSTALLATION_ID are all set; otherwise a personal access token
    # (GITHUB_TOKEN) is used. Returns nil when neither is configured.
    # Returns [:app, Auth] or [:pat, token].
    def self.resolve_auth(env, transport: nil)
      app_id = env["ASKOV_APP_ID"]&.strip
      private_key_raw = env["ASKOV_PRIVATE_KEY"]&.strip
      installation_id_raw = env["ASKOV_INSTALLATION_ID"]&.strip
      if app_id && !app_id.empty? && private_key_raw && !private_key_raw.empty?
        if installation_id_raw.nil? || installation_id_raw.empty?
          raise ArgumentError, "ASKOV_APP_ID and ASKOV_PRIVATE_KEY are set but ASKOV_INSTALLATION_ID is missing."
        end

        installation_id = Integer(installation_id_raw, exception: false)
        if installation_id.nil? || installation_id <= 0
          raise ArgumentError, "ASKOV_INSTALLATION_ID must be a positive integer."
        end

        auth = Auth.new(
          app_id: app_id,
          private_key: resolve_private_key(private_key_raw),
          installation_id: installation_id,
          transport: transport
        )
        return [:app, auth]
      end

      token = env["GITHUB_TOKEN"]&.strip
      return [:pat, token] if token && !token.empty?

      nil
    end
  end
end
