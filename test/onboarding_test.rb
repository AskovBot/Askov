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

class OnboardingTest < Minitest::Test
  def setup
    Askov::Onboarding::STORE.clear
    @logs = []
    @logger = ->(line) { @logs << line }
  end

  def teardown
    Askov::Onboarding::STORE.clear
  end

  def test_store_set_and_get
    Askov::Onboarding::STORE.set("o", "r", 42, "An API project.")
    entry = Askov::Onboarding::STORE.get("o", "r")
    assert_equal "An API project.", entry[:analysis]
    assert_equal 42, entry[:installation_id]
    assert_nil Askov::Onboarding::STORE.get("o", "other")
  end

  def test_skip_path_rules
    assert Askov::Onboarding.skip_path?("node_modules/foo/index.js")
    assert Askov::Onboarding.skip_path?("src/.git/config")
    assert Askov::Onboarding.skip_path?("vendor/bundle/gem.rb")
    assert Askov::Onboarding.skip_path?("dist/app.js")
    assert Askov::Onboarding.skip_path?("assets/logo.png")
    assert Askov::Onboarding.skip_path?("archive.zip")
    assert Askov::Onboarding.skip_path?("package-lock.json")
    assert Askov::Onboarding.skip_path?("app.min.js")
    # Secrets are never read, for the user's safety.
    assert Askov::Onboarding.skip_path?(".env")
    assert Askov::Onboarding.skip_path?(".env.local")
    assert Askov::Onboarding.skip_path?("config/.env")
    assert Askov::Onboarding.skip_path?("certs/server.pem")
    assert Askov::Onboarding.skip_path?("private.key")
    assert Askov::Onboarding.skip_path?("certs/server.p12")
    assert Askov::Onboarding.skip_path?("credentials.json")
    assert Askov::Onboarding.skip_path?(".aws/credentials")
    assert Askov::Onboarding.skip_path?(".npmrc")
    assert Askov::Onboarding.skip_path?(".ssh/id_rsa")
    refute Askov::Onboarding.skip_path?("src/index.ts")
    refute Askov::Onboarding.skip_path?(".github/askov.yml")
    refute Askov::Onboarding.skip_path?("README.md")
  end

  def test_read_repository_reads_text_files_and_skips_the_rest
    client = FakeClient.new(
      "src/index.ts" => "console.log('hi');",
      "README.md" => "# My project",
      "node_modules/dep/index.js" => "should not be read",
      "assets/logo.png" => "binary",
      "package-lock.json" => "{}"
    )
    read = Askov::Onboarding.read_repository(client, "o", "r")
    assert_equal %w[README.md src/index.ts], read[:files].map { |f| f[:path] }.sort
    assert_equal 3, read[:skipped]
    assert read[:total_bytes] > 0
    assert_equal %w[README.md src/index.ts], client.read_files.sort
  end

  def test_read_repository_skips_oversized_and_binary_files
    big = "x" * (Askov::Onboarding::MAX_FILE_BYTES + 1)
    binary = "valid\x00binary".dup.force_encoding("UTF-8")
    client = FakeClient.new(
      "big.txt" => big,
      "data.txt" => binary,
      "small.txt" => "ok"
    )
    read = Askov::Onboarding.read_repository(client, "o", "r")
    assert_equal ["small.txt"], read[:files].map { |f| f[:path] }
    assert_equal 2, read[:skipped]
  end

  def test_read_repository_stops_at_total_cap
    files = {}
    30.times { |i| files["file#{i}.txt"] = "y" * 50_000 }
    client = FakeClient.new(files)
    read = Askov::Onboarding.read_repository(client, "o", "r")
    assert read[:total_bytes] <= Askov::Onboarding::MAX_TOTAL_BYTES
    assert read[:files].length < 30
  end

  def test_run_installation_full_flow
    client = FakeClient.new(
      "src/index.ts" => "export const x = 1;",
      "README.md" => "# Shop API"
    )
    calls = []
    transport = lambda do |method, url, headers, body|
      calls << { method: method, url: url, headers: headers, body: JSON.parse(body) }
      [200, JSON.generate({ "choices" => [{ "message" => { "content" => "A TypeScript shop API." } }] })]
    end
    openrouter = Askov::OpenRouter::Client.new(api_key: "sk-test", transport: transport)
    analysis = Askov::Onboarding.run_installation(
      client: client, owner: "o", repo: "r", installation_id: 42,
      openrouter: openrouter, logger: @logger
    )
    assert_equal "A TypeScript shop API.", analysis
    assert_equal 1, calls.length
    assert_equal "https://openrouter.ai/api/v1/chat/completions", calls[0][:url]
    user_content = calls[0][:body]["messages"].find { |m| m["role"] == "user" }["content"]
    assert_includes user_content, "Repository: o/r"
    assert_includes user_content, "=== src/index.ts ==="
    assert_includes user_content, "export const x = 1;"
    assert_includes @logs.join("\n"), "Onboarding read for o/r: 2 files"
    assert_includes @logs.join("\n"), "Onboarding analysis stored for o/r (installation 42)."
    entry = Askov::Onboarding::STORE.get("o", "r")
    assert_equal "A TypeScript shop API.", entry[:analysis]
    assert_equal 42, entry[:installation_id]
  end

  def test_run_installation_skipped_without_api_key
    client = FakeClient.new("README.md" => "# Hi")
    result = Askov::Onboarding.run_installation(
      client: client, owner: "o", repo: "r", installation_id: 42,
      openrouter: nil, logger: @logger
    )
    assert_nil result
    assert_empty client.read_files
    assert_nil Askov::Onboarding::STORE.get("o", "r")
    assert_includes @logs.join("\n"), "Onboarding skipped for o/r: OPENROUTER_API_KEY is not set."
  end

  def test_run_installation_failure_is_logged_not_raised
    client = FakeClient.new("README.md" => "# Hi")
    transport = lambda do |_method, _url, _headers, _body|
      [500, JSON.generate({ "error" => { "message" => "boom" } })]
    end
    openrouter = Askov::OpenRouter::Client.new(api_key: "sk-test", transport: transport)
    result = Askov::Onboarding.run_installation(
      client: client, owner: "o", repo: "r", installation_id: 42,
      openrouter: openrouter, logger: @logger
    )
    assert_nil result
    assert_nil Askov::Onboarding::STORE.get("o", "r")
    assert_includes @logs.join("\n"), "Onboarding failed for o/r"
  end

  class FakeClient
    attr_reader :read_files

    def initialize(files)
      @files = files
      @read_files = []
    end

    def get_repo(_owner, _repo)
      { "default_branch" => "main" }
    end

    def get_tree(_owner, _repo, _sha, recursive: true)
      {
        "tree" => @files.map do |path, content|
          { "path" => path, "type" => "blob", "size" => content.bytesize }
        end
      }
    end

    def get_file(_owner, _repo, path)
      @read_files << path
      content = @files[path]
      content.nil? ? nil : { content: content, sha: "abc" }
    end
  end
end
