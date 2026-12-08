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

require "psych"

module Askov
  module Config
    LOCALES = %w[en pt-br es].freeze
    SCAFFOLD_TYPES = %w[node-api static-site python-api].freeze
    COMMAND_NAMES = %w[help scaffold label close summary triage].freeze

    DEFAULT_CONFIG = {
      "language" => "en",
      "commands" => {
        "help" => true,
        "scaffold" => true,
        "label" => true,
        "close" => true,
        "summary" => true,
        "triage" => true
      },
      "labels" => {},
      "triage" => {},
      "replies" => {},
      "scaffold" => {
        "default" => "node-api",
        "directory" => "askov-generated"
      }
    }.freeze

    def self.default_config
      Marshal.load(Marshal.dump(DEFAULT_CONFIG))
    end

    def self.record?(value)
      value.is_a?(Hash)
    end

    # Parse askov.yml. Uses the full YAML parser from the standard
    # library; returns an empty map for blank or unparseable input.
    def self.parse_yaml(text)
      parsed = Psych.safe_load(text, permitted_classes: [], permitted_symbols: [], aliases: false)
      parsed.is_a?(Hash) ? parsed : {}
    rescue Psych::Exception
      {}
    end

    # Merge a parsed askov.yml over the defaults, ignoring invalid values.
    def self.resolve_config(raw)
      config = default_config
      return config unless record?(raw)

      if raw["language"].is_a?(String) && LOCALES.include?(raw["language"])
        config["language"] = raw["language"]
      end

      if record?(raw["commands"])
        COMMAND_NAMES.each do |key|
          value = raw["commands"][key]
          config["commands"][key] = value if value == true || value == false
        end
      end

      if record?(raw["labels"])
        raw["labels"].each do |key, value|
          config["labels"][key.to_s] = value if value.is_a?(String)
        end
      end

      if record?(raw["triage"])
        raw["triage"].each do |key, value|
          key = key.to_s.downcase
          next unless value.is_a?(String) && !key.strip.empty? && !value.strip.empty?

          config["triage"][key] = value
        end
      end

      if record?(raw["replies"])
        %w[welcome unknown].each do |key|
          value = raw["replies"][key]
          config["replies"][key] = value if value.is_a?(String)
        end
      end

      if record?(raw["scaffold"])
        default = raw["scaffold"]["default"]
        config["scaffold"]["default"] = default if default.is_a?(String) && SCAFFOLD_TYPES.include?(default)
        directory = raw["scaffold"]["directory"]
        if directory.is_a?(String) && !directory.strip.empty?
          config["scaffold"]["directory"] = directory.strip
        end
      end

      config
    end

    # Load the repository configuration: tries `.github/askov.yml` first,
    # then `askov.yml` at the repository root. Falls back to the defaults
    # when neither file exists or cannot be parsed.
    def self.load_repo_config(client, owner, repo)
      [".github/askov.yml", "askov.yml"].each do |path|
        file = client.get_file(owner, repo, path)
        next if file.nil?

        begin
          return resolve_config(parse_yaml(file[:content]))
        rescue StandardError
          return default_config
        end
      end
      default_config
    end
  end
end
