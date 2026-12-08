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
require "json"
require "net/http"
require "openssl"

class ServerTest < Minitest::Test
  SECRET = "test-webhook-secret"

  def test_verify_signature_valid
    payload = '{"action":"created"}'
    signature = "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', SECRET, payload)}"
    assert Askov::Server.verify_signature(SECRET, payload, signature)
  end

  def test_verify_signature_wrong_secret
    payload = '{"action":"created"}'
    signature = "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', 'other-secret', payload)}"
    refute Askov::Server.verify_signature(SECRET, payload, signature)
  end

  def test_verify_signature_missing
    refute Askov::Server.verify_signature(SECRET, "{}", nil)
  end

  def test_verify_signature_wrong_format
    refute Askov::Server.verify_signature(SECRET, "{}", "not-a-signature")
  end

  def test_get_root_returns_status_json
    with_server do |port|
      response = Net::HTTP.get_response(URI("http://127.0.0.1:#{port}/"))
      assert_equal "200", response.code
      assert_equal({ "name" => "askov", "status" => "ok" }, JSON.parse(response.body))
    end
  end

  def test_unknown_route_returns_404
    with_server do |port|
      response = Net::HTTP.get_response(URI("http://127.0.0.1:#{port}/nope"))
      assert_equal "404", response.code
      assert_equal({ "error" => "Not found" }, JSON.parse(response.body))
    end
  end

  def test_webhook_rejects_bad_signature
    with_server do |port|
      response = post_webhook(port, { "action" => "created" }, "sha256=deadbeef")
      assert_equal "401", response.code
      assert_equal({ "error" => "Invalid signature" }, JSON.parse(response.body))
    end
  end

  def test_webhook_accepts_ping
    with_server do |port|
      response = post_webhook(port, { "zen" => "hello" }, nil, event: "ping")
      assert_equal "200", response.code
      assert_equal({ "ok" => true }, JSON.parse(response.body))
    end
  end

  def test_webhook_handles_issue_comment_and_replies
    fake = FakeClient.new
    with_server(client_factory: -> { fake }) do |port|
      payload = {
        "action" => "created",
        "comment" => { "body" => "@askovbot label bug", "user" => { "login" => "someone", "type" => "User" } },
        "issue" => { "number" => 5 },
        "repository" => { "owner" => { "login" => "o" }, "name" => "r" }
      }
      response = post_webhook(port, payload, nil, event: "issue_comment")
      assert_equal "200", response.code
      wait_until { fake.labels.length == 1 }
      assert_equal [["o", "r", 5, ["bug"]]], fake.labels
      wait_until { fake.comments.length == 1 }
      assert_match(/Added the label `bug`/, fake.comments[0][3])
    end
  end

  def test_webhook_handles_installation_and_runs_onboarding
    fake = FakeClient.new
    openrouter_calls = []
    openrouter_transport = lambda do |method, url, headers, body|
      openrouter_calls << JSON.parse(body)
      [200, JSON.generate({ "choices" => [{ "message" => { "content" => "A Ruby project." } }] })]
    end
    with_server(client_factory: -> { fake }, openrouter_transport: openrouter_transport) do |port|
      payload = {
        "action" => "created",
        "installation" => { "id" => 99 },
        "repositories" => [{ "full_name" => "o/r" }]
      }
      response = post_webhook(port, payload, nil, event: "installation")
      assert_equal "200", response.code
      wait_until { !Askov::Onboarding::STORE.get("o", "r").nil? }
      entry = Askov::Onboarding::STORE.get("o", "r")
      assert_equal "A Ruby project.", entry[:analysis]
      assert_equal 99, entry[:installation_id]
      assert_equal 1, openrouter_calls.length
      assert_equal "openai/gpt-4o-mini", openrouter_calls[0]["model"]
    end
  end

  def test_webhook_ignores_bot_comments
    fake = FakeClient.new
    with_server(client_factory: -> { fake }) do |port|
      payload = {
        "action" => "created",
        "comment" => { "body" => "@askovbot help", "user" => { "login" => "askovbot", "type" => "Bot" } },
        "issue" => { "number" => 5 },
        "repository" => { "owner" => { "login" => "o" }, "name" => "r" }
      }
      response = post_webhook(port, payload, nil, event: "issue_comment")
      assert_equal "200", response.code
      sleep 0.2
      assert_empty fake.comments
    end
  end

  private

  def setup
    Askov::Onboarding::STORE.clear
  end

  def teardown
    Askov::Onboarding::STORE.clear
  end

  def with_server(client_factory: nil, openrouter_transport: nil)
    server = Askov::Server.create_webhook_server(
      port: 0, token: "test-token", webhook_secret: SECRET, client_factory: client_factory,
      openrouter_api_key: openrouter_transport.nil? ? nil : "sk-test",
      openrouter_transport: openrouter_transport
    )
    thread = Thread.new { server.start }
    # Port 0 binds an ephemeral port; read it back.
    port = nil
    50.times do
      port = server.port
      break if port && port != 0

      sleep 0.05
    end
    raise "server did not start" if port.nil? || port == 0

    yield port
  ensure
    server&.shutdown
    thread&.join(5)
  end

  def post_webhook(port, payload, signature, event: "issue_comment")
    body = JSON.generate(payload)
    signature ||= "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', SECRET, body)}"
    uri = URI("http://127.0.0.1:#{port}/webhooks/github")
    Net::HTTP.start(uri.host, uri.port) do |http|
      request = Net::HTTP::Post.new(uri)
      request["Content-Type"] = "application/json"
      request["X-Hub-Signature-256"] = signature
      request["X-GitHub-Event"] = event
      request.body = body
      http.request(request)
    end
  end

  def wait_until(timeout: 5)
    deadline = Time.now + timeout
    until yield
      raise "timed out waiting" if Time.now > deadline

      sleep 0.05
    end
  end

  class FakeClient
    attr_reader :labels, :comments

    def initialize
      @labels = []
      @comments = []
    end

    def get_file(_owner, _repo, _path)
      nil
    end

    def get_repo(_owner, _repo)
      { "default_branch" => "main" }
    end

    def get_tree(_owner, _repo, _sha, recursive: true)
      { "tree" => [{ "path" => "README.md", "type" => "blob", "size" => 9 }] }
    end

    def get_issue(_owner, _repo, number)
      {
        "number" => number, "title" => "Some issue", "body" => "Body",
        "state" => "open", "labels" => [], "user" => { "login" => "someone" },
        "comments" => 0, "created_at" => "2026-12-01T10:00:00Z", "html_url" => "https://example.invalid/1"
      }
    end

    def add_labels(owner, repo, issue_number, labels)
      @labels << [owner, repo, issue_number, labels]
    end

    def close_issue(_owner, _repo, _issue_number); end

    def list_comments(_owner, _repo, _issue_number)
      []
    end

    def create_file(_owner, _repo, _path, _content, _message); end

    def create_comment(owner, repo, issue_number, body)
      @comments << [owner, repo, issue_number, body]
    end
  end
end
