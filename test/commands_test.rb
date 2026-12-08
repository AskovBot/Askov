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

class CommandsTest < Minitest::Test
  def setup
    Askov::Onboarding::STORE.clear
    @client = FakeClient.new
    @issue = {
      "number" => 12, "title" => "Fix the crash on login", "body" => "It crashes with an error",
      "state" => "open", "labels" => [], "user" => { "login" => "someone" },
      "comments" => 0, "created_at" => "2026-12-01T10:00:00Z", "html_url" => "https://example.invalid/12"
    }
  end

  def ctx(config_overrides = {}, issue: nil)
    config = Askov::Config.resolve_config(config_overrides)
    {
      client: @client, config: config, owner: "o", repo: "r",
      issue_number: 12, issue: issue || @issue, sender: "someone"
    }
  end

  def teardown
    Askov::Onboarding::STORE.clear
  end

  def test_summary_includes_stored_project_context
    Askov::Onboarding::STORE.set("o", "r", 42, "A TypeScript shop API with a Postgres database.")
    reply = Askov::Commands.handle_command(ctx, { name: "summary", args: [], raw: "summary" })
    assert_includes reply, "Project context (from the install analysis):"
    assert_includes reply, "A TypeScript shop API with a Postgres database."
  end

  def test_summary_without_project_context
    reply = Askov::Commands.handle_command(ctx, { name: "summary", args: [], raw: "summary" })
    refute_includes reply, "Project context"
  end

  def test_summary_truncates_long_project_context
    Askov::Onboarding::STORE.set("o", "r", 42, "x" * 600)
    reply = Askov::Commands.handle_command(ctx, { name: "summary", args: [], raw: "summary" })
    assert_includes reply, "#{"x" * 500}..."
    refute_includes reply, "x" * 501
  end

  def test_parse_command_finds_mention
    parsed = Askov::Commands.parse_command("Hello @askovbot help please")
    assert_equal({ name: "help", args: ["please"], raw: "help please" }, parsed)
  end

  def test_parse_command_is_case_insensitive
    assert_equal "label", Askov::Commands.parse_command("@ASKOVBOT label bug")[:name]
    assert_equal %w[bug], Askov::Commands.parse_command("@AskovBot label bug")[:args]
  end

  def test_parse_command_returns_nil_without_mention
    assert_nil Askov::Commands.parse_command("just a comment")
  end

  def test_parse_command_uses_first_line_only
    parsed = Askov::Commands.parse_command("@askovbot summary\n@askovbot close")
    assert_equal "summary", parsed[:name]
  end

  def test_parse_command_unknown
    parsed = Askov::Commands.parse_command("@askovbot dance")
    assert_equal "unknown", parsed[:name]
    assert_equal "dance", parsed[:raw]
  end

  def test_parse_command_empty_after_mention
    parsed = Askov::Commands.parse_command("@askovbot")
    assert_equal "unknown", parsed[:name]
  end

  def test_help_lists_commands
    reply = Askov::Commands.handle_command(ctx, { name: "help", args: [], raw: "help" })
    assert_includes reply, "@askovbot scaffold api"
    assert_includes reply, "@askovbot label <name>"
    assert_includes reply, "@askovbot triage"
  end

  def test_unknown_command_reply
    reply = Askov::Commands.handle_command(ctx, { name: "unknown", args: [], raw: "dance" })
    assert_match(/did not understand `dance`/, reply)
  end

  def test_custom_unknown_reply
    reply = Askov::Commands.handle_command(
      ctx({ "replies" => { "unknown" => "Nope." } }),
      { name: "unknown", args: [], raw: "dance" }
    )
    assert_equal "Nope.", reply
  end

  def test_disabled_command
    reply = Askov::Commands.handle_command(
      ctx({ "commands" => { "close" => false } }),
      { name: "close", args: [], raw: "close" }
    )
    assert_match(/`close` command is disabled/, reply)
    assert_empty @client.closed
  end

  def test_label_command
    reply = Askov::Commands.handle_command(ctx, { name: "label", args: ["bug"], raw: "label bug" })
    assert_equal "Added the label `bug` to this issue.", reply
    assert_equal [["o", "r", 12, ["bug"]]], @client.labels
  end

  def test_label_command_without_name
    reply = Askov::Commands.handle_command(ctx, { name: "label", args: [], raw: "label" })
    assert_match(/Usage: `@askovbot label <name>`/, reply)
  end

  def test_close_command
    reply = Askov::Commands.handle_command(ctx, { name: "close", args: [], raw: "close" })
    assert_equal "Closed this issue as requested by @someone.", reply
    assert_equal [["o", "r", 12]], @client.closed
  end

  def test_close_pull_request_wording
    pr = @issue.merge("pull_request" => { "url" => "https://example.invalid/pr" })
    reply = Askov::Commands.handle_command(ctx(issue: pr), { name: "close", args: [], raw: "close" })
    assert_equal "Closed this pull request as requested by @someone.", reply
  end

  def test_summary_command
    @client.comments = [
      { "user" => { "login" => "alice" }, "body" => "first", "created_at" => "2026-12-01T11:00:00Z" },
      { "user" => { "login" => "bob" }, "body" => "second", "created_at" => "2026-12-01T12:00:00Z" }
    ]
    issue = @issue.merge("labels" => [{ "name" => "bug" }])
    reply = Askov::Commands.handle_command(ctx(issue: issue), { name: "summary", args: [], raw: "summary" })
    assert_includes reply, "Issue #12: Fix the crash on login"
    assert_includes reply, "- State: open"
    assert_includes reply, "- Opened by: @someone on 2026-12-01"
    assert_includes reply, "- Labels: `bug`"
    assert_includes reply, "- Comments: 2"
    assert_includes reply, "- Participants: @alice, @bob"
    assert_includes reply, "It crashes with an error"
  end

  def test_triage_applies_matching_labels
    config = { "triage" => { "crash" => "bug", "login" => "auth", "docs" => "documentation" } }
    reply = Askov::Commands.handle_command(ctx(config), { name: "triage", args: [], raw: "triage" })
    assert_includes reply, "`bug` (keyword: `crash`)"
    assert_includes reply, "`auth` (keyword: `login`)"
    assert_equal [["o", "r", 12, %w[bug auth]]], @client.labels
  end

  def test_triage_reports_labels_already_present
    config = { "triage" => { "crash" => "bug" } }
    issue = @issue.merge("labels" => [{ "name" => "bug" }])
    reply = Askov::Commands.handle_command(ctx(config, issue: issue), { name: "triage", args: [], raw: "triage" })
    assert_includes reply, "Already on this issue: `bug`."
    assert_empty @client.labels
  end

  def test_triage_no_matches
    config = { "triage" => { "docs" => "documentation" } }
    reply = Askov::Commands.handle_command(ctx(config), { name: "triage", args: [], raw: "triage" })
    assert_match(/No triage keywords matched/, reply)
  end

  def test_triage_without_rules
    reply = Askov::Commands.handle_command(ctx, { name: "triage", args: [], raw: "triage" })
    assert_match(/No triage rules are configured/, reply)
    assert_includes reply, "triage:"
  end

  def test_scaffold_creates_files
    reply = Askov::Commands.handle_command(ctx, { name: "scaffold", args: ["site"], raw: "scaffold site" })
    assert_match(/Scaffold `static-site` ready\./, reply)
    assert_includes reply, "`askov-generated/index.html`"
    assert_includes reply, "`askov-generated/styles.css`"
    assert_includes reply, "`askov-generated/README.md`"
    assert_equal 3, @client.created.length
    assert_includes @client.created[0][:content], "<title>r</title>"
  end

  def test_scaffold_skips_existing_files
    @client.existing = ["askov-generated/index.html"]
    reply = Askov::Commands.handle_command(ctx, { name: "scaffold", args: ["site"], raw: "scaffold site" })
    assert_includes reply, "Already existed, left untouched:"
    assert_includes reply, "`askov-generated/index.html`"
    assert_equal 2, @client.created.length
  end

  def test_scaffold_unknown_type
    reply = Askov::Commands.handle_command(ctx, { name: "scaffold", args: ["rust"], raw: "scaffold rust" })
    assert_match(/Unknown scaffold type `rust`/, reply)
  end

  def test_scaffold_default_from_config
    config = { "scaffold" => { "default" => "python-api" } }
    reply = Askov::Commands.handle_command(ctx(config), { name: "scaffold", args: [], raw: "scaffold" })
    assert_match(/Scaffold `python-api` ready\./, reply)
    assert_equal %w[main.py README.md], @client.created.map { |f| f[:path].split("/").last }
  end

  class FakeClient
    attr_accessor :comments, :existing
    attr_reader :labels, :closed, :created

    def initialize
      @labels = []
      @closed = []
      @created = []
      @comments = []
      @existing = []
    end

    def add_labels(owner, repo, issue_number, labels)
      @labels << [owner, repo, issue_number, labels]
    end

    def close_issue(owner, repo, issue_number)
      @closed << [owner, repo, issue_number]
    end

    def list_comments(_owner, _repo, _issue_number)
      @comments
    end

    def get_file(_owner, _repo, path)
      @existing.include?(path) ? { content: "old", sha: "x" } : nil
    end

    def create_file(_owner, _repo, path, content, message)
      @created << { path: path, content: content, message: message }
    end
  end
end
