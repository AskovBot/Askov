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

class ConfigTest < Minitest::Test
  def test_parse_yaml_basic_map
    parsed = Askov::Config.parse_yaml(<<~YAML)
      language: pt-br
      commands:
        close: false
      triage:
        bug: bug
        erro: bug
    YAML
    assert_equal "pt-br", parsed["language"]
    assert_equal false, parsed["commands"]["close"]
    assert_equal({ "bug" => "bug", "erro" => "bug" }, parsed["triage"])
  end

  def test_parse_yaml_blank_returns_empty
    assert_equal({}, Askov::Config.parse_yaml(""))
    assert_equal({}, Askov::Config.parse_yaml("  \n# only a comment\n"))
  end

  def test_parse_yaml_invalid_returns_empty
    assert_equal({}, Askov::Config.parse_yaml("key: [unclosed"))
  end

  def test_parse_yaml_lists_and_scalars
    parsed = Askov::Config.parse_yaml(<<~YAML)
      count: 3
      ratio: 1.5
      enabled: true
      items:
        - one
        - two
    YAML
    assert_equal 3, parsed["count"]
    assert_equal 1.5, parsed["ratio"]
    assert_equal true, parsed["enabled"]
    assert_equal %w[one two], parsed["items"]
  end

  def test_resolve_config_defaults_when_empty
    config = Askov::Config.resolve_config({})
    assert_equal Askov::Config::DEFAULT_CONFIG, config
  end

  def test_resolve_config_merges_valid_values
    config = Askov::Config.resolve_config(
      "language" => "es",
      "commands" => { "close" => false, "triage" => false },
      "triage" => { "BUG" => "bug", "docs" => "documentation" },
      "scaffold" => { "default" => "python-api", "directory" => "generated" },
      "replies" => { "unknown" => "Hmm?" }
    )
    assert_equal "es", config["language"]
    assert_equal false, config["commands"]["close"]
    assert_equal false, config["commands"]["triage"]
    assert_equal true, config["commands"]["help"]
    assert_equal({ "bug" => "bug", "docs" => "documentation" }, config["triage"])
    assert_equal "python-api", config["scaffold"]["default"]
    assert_equal "generated", config["scaffold"]["directory"]
    assert_equal "Hmm?", config["replies"]["unknown"]
  end

  def test_resolve_config_ignores_invalid_values
    config = Askov::Config.resolve_config(
      "language" => "xx",
      "commands" => { "close" => "yes" },
      "triage" => { "" => "bug", "bug" => "", "ok" => 42 },
      "scaffold" => { "default" => "rust", "directory" => "   " }
    )
    assert_equal "en", config["language"]
    assert_equal true, config["commands"]["close"]
    assert_equal({}, config["triage"])
    assert_equal "node-api", config["scaffold"]["default"]
    assert_equal "askov-generated", config["scaffold"]["directory"]
  end

  def test_resolve_config_returns_a_copy
    config = Askov::Config.resolve_config({})
    config["commands"]["close"] = false
    assert_equal true, Askov::Config::DEFAULT_CONFIG["commands"]["close"]
  end

  def test_load_repo_config_prefers_dot_github_path
    client = FakeClient.new(".github/askov.yml" => "language: pt-br\n")
    config = Askov::Config.load_repo_config(client, "o", "r")
    assert_equal "pt-br", config["language"]
    assert_equal [".github/askov.yml"], client.requested
  end

  def test_load_repo_config_falls_back_to_root
    client = FakeClient.new("askov.yml" => "language: es\n")
    config = Askov::Config.load_repo_config(client, "o", "r")
    assert_equal "es", config["language"]
    assert_equal [".github/askov.yml", "askov.yml"], client.requested
  end

  def test_load_repo_config_defaults_when_missing
    client = FakeClient.new({})
    config = Askov::Config.load_repo_config(client, "o", "r")
    assert_equal Askov::Config::DEFAULT_CONFIG, config
  end

  def test_load_repo_config_defaults_on_bad_yaml
    client = FakeClient.new("askov.yml" => "key: [unclosed")
    config = Askov::Config.load_repo_config(client, "o", "r")
    assert_equal "en", config["language"]
  end

  class FakeClient
    attr_reader :requested

    def initialize(files)
      @files = files
      @requested = []
    end

    def get_file(_owner, _repo, path)
      @requested << path
      content = @files[path]
      content.nil? ? nil : { content: content, sha: "abc" }
    end
  end
end
