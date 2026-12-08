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

class GitHubTest < Minitest::Test
  def setup
    @calls = []
  end

  # transport that answers from a map of [method, path] => [status, body]
  def transport_for(responses)
    lambda do |method, url, headers, body|
      @calls << { method: method, url: url, headers: headers, body: body }
      path = url.sub("https://api.github.com", "")
      status, data = responses.fetch([method, path], [404, { "message" => "Not Found" }])
      [status, data.is_a?(String) ? data : JSON.generate(data)]
    end
  end

  def test_requires_token_or_provider
    assert_raises(ArgumentError) { Askov::GitHubClient.new }
  end

  def test_get_repo_and_tree
    client = Askov::GitHubClient.new(
      token: "tok",
      transport: transport_for({
        ["GET", "/repos/o/r"] => [200, { "default_branch" => "main" }],
        ["GET", "/repos/o/r/git/trees/main?recursive=1"] => [200, { "tree" => [] }]
      })
    )
    assert_equal "main", client.get_repo("o", "r")["default_branch"]
    assert_equal [], client.get_tree("o", "r", "main", recursive: true)["tree"]
  end

  def test_get_tree_without_recursive
    client = Askov::GitHubClient.new(
      token: "tok",
      transport: transport_for({
        ["GET", "/repos/o/r/git/trees/abc"] => [200, { "tree" => [] }]
      })
    )
    assert_equal [], client.get_tree("o", "r", "abc", recursive: false)["tree"]
  end

  def test_get_issue
    issue = { "number" => 7, "title" => "Hello", "state" => "open" }
    client = Askov::GitHubClient.new(
      token: "tok", transport: transport_for({ ["GET", "/repos/o/r/issues/7"] => [200, issue] })
    )
    assert_equal issue, client.get_issue("o", "r", 7)
    assert_equal "Bearer tok", @calls[0][:headers]["Authorization"]
    assert_equal "askov", @calls[0][:headers]["User-Agent"]
  end

  def test_get_token_provider_called_on_every_request
    tokens = ["first", "second"]
    client = Askov::GitHubClient.new(
      get_token: -> { tokens.shift },
      transport: transport_for({ ["GET", "/repos/o/r/issues/1"] => [200, {}] })
    )
    client.get_issue("o", "r", 1)
    client.get_issue("o", "r", 1)
    assert_equal %w[Bearer\ first Bearer\ second], @calls.map { |c| c[:headers]["Authorization"] }
  end

  def test_create_comment_posts_body
    client = Askov::GitHubClient.new(
      token: "tok", transport: transport_for({ ["POST", "/repos/o/r/issues/3/comments"] => [201, {}] })
    )
    client.create_comment("o", "r", 3, "Hello!")
    assert_equal "POST", @calls[0][:method]
    assert_equal({ "body" => "Hello!" }, JSON.parse(@calls[0][:body]))
  end

  def test_add_labels
    client = Askov::GitHubClient.new(
      token: "tok", transport: transport_for({ ["POST", "/repos/o/r/issues/3/labels"] => [200, []] })
    )
    client.add_labels("o", "r", 3, %w[bug docs])
    assert_equal({ "labels" => %w[bug docs] }, JSON.parse(@calls[0][:body]))
  end

  def test_close_issue
    client = Askov::GitHubClient.new(
      token: "tok", transport: transport_for({ ["PATCH", "/repos/o/r/issues/3"] => [200, {}] })
    )
    client.close_issue("o", "r", 3)
    assert_equal({ "state" => "closed" }, JSON.parse(@calls[0][:body]))
  end

  def test_get_file_decodes_base64
    content = Base64.strict_encode64("language: pt-br\n")
    client = Askov::GitHubClient.new(
      token: "tok",
      transport: transport_for({
        ["GET", "/repos/o/r/contents/askov.yml"] => [200, { "type" => "file", "content" => "#{content[0, 10]}\n#{content[10..]}", "sha" => "abc" }]
      })
    )
    file = client.get_file("o", "r", "askov.yml")
    assert_equal "language: pt-br\n", file[:content]
    assert_equal "abc", file[:sha]
  end

  def test_get_file_returns_nil_on_404
    client = Askov::GitHubClient.new(token: "tok", transport: transport_for({}))
    assert_nil client.get_file("o", "r", "missing.yml")
  end

  def test_get_file_raises_when_not_a_file
    client = Askov::GitHubClient.new(
      token: "tok",
      transport: transport_for({
        ["GET", "/repos/o/r/contents/dir"] => [200, { "type" => "dir", "content" => "", "sha" => "x" }]
      })
    )
    assert_raises(Askov::GitHubError) { client.get_file("o", "r", "dir") }
  end

  def test_create_file_sends_base64_content
    client = Askov::GitHubClient.new(
      token: "tok", transport: transport_for({ ["PUT", "/repos/o/r/contents/a/b.txt"] => [201, {}] })
    )
    client.create_file("o", "r", "a/b.txt", "hello", "Add file")
    body = JSON.parse(@calls[0][:body])
    assert_equal "Add file", body["message"]
    assert_equal Base64.strict_encode64("hello"), body["content"]
  end

  def test_error_raises_with_api_message
    client = Askov::GitHubClient.new(
      token: "tok",
      transport: transport_for({ ["GET", "/repos/o/r/issues/9"] => [403, { "message" => "Forbidden" }] })
    )
    error = assert_raises(Askov::GitHubError) { client.get_issue("o", "r", 9) }
    assert_match(/403/, error.message)
    assert_match(/Forbidden/, error.message)
  end
end
