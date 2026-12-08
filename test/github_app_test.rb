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

require_relative "test_helper"
require "base64"
require "json"
require "openssl"
require "tempfile"

class GitHubAppTest < Minitest::Test
  def setup
    @key = OpenSSL::PKey::RSA.generate(2048)
    @pem = @key.to_pem
    @now = Time.at(1_700_000_000)
  end

  def test_create_app_jwt_structure_and_claims
    jwt = Askov::GitHubApp.create_app_jwt("6113637", @pem, @now)
    header_b64, payload_b64, signature_b64 = jwt.split(".")
    assert_equal 3, jwt.split(".").length

    header = JSON.parse(Base64.urlsafe_decode64(header_b64))
    assert_equal "RS256", header["alg"]
    assert_equal "JWT", header["typ"]

    payload = JSON.parse(Base64.urlsafe_decode64(payload_b64))
    assert_equal "6113637", payload["iss"]
    assert_equal @now.to_i - 60, payload["iat"]
    assert_equal @now.to_i - 60 + 540, payload["exp"]
  end

  def test_create_app_jwt_signature_verifies
    jwt = Askov::GitHubApp.create_app_jwt("6113637", @pem, @now)
    data, signature_b64 = jwt.rpartition(".").values_at(0, 2)
    signature = Base64.urlsafe_decode64(signature_b64)
    assert @key.public_key.verify(OpenSSL::Digest.new("SHA256"), signature, data)
  end

  def test_resolve_private_key_with_pem_contents
    escaped = @pem.gsub("\n", "\\n")
    resolved = Askov::GitHubApp.resolve_private_key(escaped)
    assert resolved.start_with?("-----BEGIN RSA PRIVATE KEY-----")
    assert resolved.end_with?("\n")
    assert_equal @pem, resolved
  end

  def test_resolve_private_key_with_file_path
    Tempfile.create(["askov-test", ".pem"]) do |file|
      file.write(@pem)
      file.flush
      assert_equal @pem, Askov::GitHubApp.resolve_private_key(file.path)
    end
  end

  def test_exchange_returns_token_and_caches_it
    calls = []
    transport = lambda do |method, url, headers, _body|
      calls << [method, url, headers["Authorization"]]
      [201, JSON.generate({ "token" => "ghs_test123", "expires_at" => "2030-01-01T00:00:00Z" })]
    end
    auth = Askov::GitHubApp::Auth.new(
      app_id: "6113637", private_key: @pem, installation_id: 42,
      transport: transport, now: -> { @now }
    )
    assert_equal "ghs_test123", auth.get_token
    assert_equal "ghs_test123", auth.get_token
    assert_equal 1, calls.length
    assert_equal "POST", calls[0][0]
    assert_equal "https://api.github.com/app/installations/42/access_tokens", calls[0][1]
    assert calls[0][2].start_with?("Bearer eyJ")
  end

  def test_exchange_refreshes_token_near_expiry
    current = @now
    transport = lambda do |_method, _url, _headers, _body|
      [201, JSON.generate({ "token" => "ghs_token_#{current.to_i}", "expires_at" => (current + 3600).utc.strftime("%Y-%m-%dT%H:%M:%SZ") })]
    end
    auth = Askov::GitHubApp::Auth.new(
      app_id: "6113637", private_key: @pem, installation_id: 42,
      transport: transport, now: -> { current }
    )
    first = auth.get_token
    current = @now + 3541 # 59 seconds before expiry: inside the refresh margin
    second = auth.get_token
    refute_equal first, second
  end

  def test_exchange_raises_on_api_error
    transport = lambda do |_method, _url, _headers, _body|
      [401, JSON.generate({ "message" => "Bad credentials" })]
    end
    auth = Askov::GitHubApp::Auth.new(
      app_id: "6113637", private_key: @pem, installation_id: 42,
      transport: transport, now: -> { @now }
    )
    error = assert_raises(Askov::GitHubError) { auth.get_token }
    assert_match(/401/, error.message)
    assert_match(/Bad credentials/, error.message)
  end

  def test_resolve_auth_app_mode_wins
    env = {
      "ASKOV_APP_ID" => "6113637",
      "ASKOV_PRIVATE_KEY" => @pem,
      "ASKOV_INSTALLATION_ID" => "42",
      "GITHUB_TOKEN" => "ghp_pat"
    }
    kind, value = Askov::GitHubApp.resolve_auth(env)
    assert_equal :app, kind
    assert_instance_of Askov::GitHubApp::Auth, value
  end

  def test_resolve_auth_pat_fallback
    kind, value = Askov::GitHubApp.resolve_auth({ "GITHUB_TOKEN" => "ghp_pat" })
    assert_equal :pat, kind
    assert_equal "ghp_pat", value
  end

  def test_resolve_auth_returns_nil_when_nothing_set
    assert_nil Askov::GitHubApp.resolve_auth({})
  end

  def test_resolve_auth_raises_when_installation_id_missing
    env = { "ASKOV_APP_ID" => "6113637", "ASKOV_PRIVATE_KEY" => @pem }
    assert_raises(ArgumentError) { Askov::GitHubApp.resolve_auth(env) }
  end

  def test_resolve_auth_raises_when_installation_id_invalid
    env = { "ASKOV_APP_ID" => "6113637", "ASKOV_PRIVATE_KEY" => @pem, "ASKOV_INSTALLATION_ID" => "abc" }
    assert_raises(ArgumentError) { Askov::GitHubApp.resolve_auth(env) }
  end
end
