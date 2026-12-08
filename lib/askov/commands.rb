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

require_relative "config"
require_relative "scaffold"
require_relative "onboarding"

module Askov
  module Commands
    BOT_MENTION = /@askovbot\b/i
    KNOWN_COMMANDS = %w[help scaffold label close summary triage].freeze

    # Parse the first `@askovbot <command> [args]` found in a comment body.
    # Returns nil when the bot is not mentioned.
    def self.parse_command(body)
      match = BOT_MENTION.match(body)
      return nil if match.nil?

      rest = body[(match.begin(0) + match[0].length)..].strip
      line = rest.split("\n").first&.strip || ""
      parts = line.split(/\s+/).reject(&:empty?)
      name = (parts[0] || "").downcase
      args = parts[1..] || []
      if name.empty?
        { name: "unknown", args: [], raw: line }
      elsif KNOWN_COMMANDS.include?(name)
        { name: name, args: args, raw: line }
      else
        { name: "unknown", args: args, raw: line }
      end
    end

    def self.help_text(config)
      lines = ["Hi! Here is what I can do in this repository:"]
      commands = config["commands"]
      lines << "- `@askovbot help` — show this list" if commands["help"]
      if commands["scaffold"]
        lines << "- `@askovbot scaffold api` — generate a small TypeScript REST API in this repository"
        lines << "- `@askovbot scaffold site` — generate a small static website in this repository"
        lines << "- `@askovbot scaffold python-api` — generate a small Python REST API in this repository"
      end
      lines << "- `@askovbot label <name>` — add a label to this issue or pull request" if commands["label"]
      lines << "- `@askovbot close` — close this issue or pull request" if commands["close"]
      lines << "- `@askovbot summary` — summarize this issue or pull request" if commands["summary"]
      lines << "- `@askovbot triage` — apply labels from the issue text using the `triage` map in askov.yml" if commands["triage"]
      lines << ""
      lines << "Configuration lives in `askov.yml` — see https://askov-website.vercel.app/docs/"
      lines.join("\n")
    end

    def self.enabled?(config, name)
      config["commands"][name]
    end

    def self.disabled_text(name)
      "The `#{name}` command is disabled in this repository's askov.yml."
    end

    def self.pull_request?(issue)
      !issue["pull_request"].nil?
    end

    def self.kind(issue)
      pull_request?(issue) ? "pull request" : "issue"
    end

    def self.run_scaffold(ctx, args)
      requested = (args[0] || "").downcase
      type = case requested
             when "api" then "node-api"
             when "site" then "static-site"
             when "python-api" then "python-api"
             when "" then ctx[:config]["scaffold"]["default"]
             end
      if type.nil? || !Config::SCAFFOLD_TYPES.include?(type)
        return "Unknown scaffold type `#{requested}`. Available types: `api`, `site`, `python-api`."
      end

      directory = ctx[:config]["scaffold"]["directory"].gsub(%r{\A/+|/+\z}, "")
      files = Scaffold.scaffold_files(type, ctx[:repo])
      created = []
      skipped = []
      files.each do |file|
        path = "#{directory}/#{file[:path]}"
        existing = ctx[:client].get_file(ctx[:owner], ctx[:repo], path)
        if existing
          skipped << path
          next
        end
        ctx[:client].create_file(ctx[:owner], ctx[:repo], path, file[:content], "Add #{type} scaffold (#{path})")
        created << path
      end

      lines = ["Scaffold `#{type}` ready."]
      unless created.empty?
        lines << ""
        lines << "Created files:"
        created.each { |path| lines << "- `#{path}`" }
      end
      unless skipped.empty?
        lines << ""
        lines << "Already existed, left untouched:"
        skipped.each { |path| lines << "- `#{path}`" }
      end
      lines.join("\n")
    end

    def self.run_label(ctx, args)
      label = args[0]
      return "Usage: `@askovbot label <name>` — for example `@askovbot label bug`." if label.nil? || label.empty?

      ctx[:client].add_labels(ctx[:owner], ctx[:repo], ctx[:issue_number], [label])
      "Added the label `#{label}` to this #{kind(ctx[:issue])}."
    end

    def self.run_close(ctx)
      ctx[:client].close_issue(ctx[:owner], ctx[:repo], ctx[:issue_number])
      "Closed this #{kind(ctx[:issue])} as requested by @#{ctx[:sender]}."
    end

    def self.run_triage(ctx)
      rules = ctx[:config]["triage"]
      keywords = rules.keys
      if keywords.empty?
        return [
          "No triage rules are configured in this repository.",
          "",
          "Add a `triage` map to `askov.yml` to map keywords to labels, for example:",
          "",
          "```yaml",
          "triage:",
          "  bug: bug",
          "  erro: bug",
          "  docs: documentation",
          "```"
        ].join("\n")
      end

      text = "#{ctx[:issue]['title']}\n#{ctx[:issue]['body'] || ''}".downcase
      existing = ctx[:issue]["labels"].map { |label| label["name"] }.to_set
      matched = []
      already_present = []
      keywords.each do |keyword|
        next unless text.include?(keyword)

        label = rules[keyword]
        if existing.include?(label)
          already_present << label unless already_present.include?(label)
        elsif !matched.any? { |item| item[:label] == label }
          matched << { keyword: keyword, label: label }
        end
      end

      return "No triage keywords matched this issue, so no labels were applied." if matched.empty? && already_present.empty?

      lines = []
      unless matched.empty?
        ctx[:client].add_labels(ctx[:owner], ctx[:repo], ctx[:issue_number], matched.map { |item| item[:label] })
        lines << "Applied labels from the triage rules:"
        lines << ""
        matched.each { |item| lines << "- `#{item[:label]}` (keyword: `#{item[:keyword]}`)" }
      end
      unless already_present.empty?
        lines << "" unless lines.empty?
        lines << "Already on this issue: #{already_present.map { |label| "`#{label}`" }.join(', ')}."
      end
      lines.join("\n")
    end

    def self.run_summary(ctx)
      comments = ctx[:client].list_comments(ctx[:owner], ctx[:repo], ctx[:issue_number])
      issue = ctx[:issue]
      kind = pull_request?(issue) ? "Pull request" : "Issue"
      labels = issue["labels"].map { |label| label["name"] }
      lines = [
        "#{kind} ##{issue['number']}: #{issue['title']}",
        "",
        "- State: #{issue['state']}",
        "- Opened by: @#{issue['user']['login']} on #{issue['created_at'][0, 10]}",
        "- Labels: #{labels.empty? ? 'none' : labels.map { |label| "`#{label}`" }.join(', ')}",
        "- Comments: #{comments.length}"
      ]
      participants = comments.map { |comment| comment["user"]["login"] }.uniq
      lines << "- Participants: #{participants.map { |login| "@#{login}" }.join(', ')}" unless participants.empty?
      body = (issue["body"] || "").strip
      unless body.empty?
        first = body.split("\n").first&.strip || ""
        lines << ""
        lines << (first.length > 200 ? "#{first[0, 200]}..." : first)
      end
      context = Onboarding::STORE.get(ctx[:owner], ctx[:repo])
      unless context.nil?
        excerpt = context[:analysis]
        excerpt = "#{excerpt[0, 500]}..." if excerpt.length > 500
        lines << ""
        lines << "Project context (from the install analysis):"
        lines << excerpt
      end
      lines.join("\n")
    end

    # Execute a parsed command and return the reply text to post.
    def self.handle_command(ctx, parsed)
      if parsed[:name] == "unknown"
        custom = ctx[:config]["replies"]["unknown"]
        return custom || "I did not understand `#{parsed[:raw]}`. Try `@askovbot help`."
      end
      return disabled_text(parsed[:name]) unless enabled?(ctx[:config], parsed[:name])

      case parsed[:name]
      when "help" then help_text(ctx[:config])
      when "scaffold" then run_scaffold(ctx, parsed[:args])
      when "label" then run_label(ctx, parsed[:args])
      when "close" then run_close(ctx)
      when "summary" then run_summary(ctx)
      when "triage" then run_triage(ctx)
      end
    end
  end
end
