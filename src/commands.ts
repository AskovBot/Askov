import type { GitHubClient, Issue } from "./github.js";
import type { AskovConfig, ScaffoldType } from "./config.js";
import { SCAFFOLD_TYPES } from "./config.js";
import { scaffoldFiles } from "./scaffold.js";

export type CommandName = "help" | "scaffold" | "label" | "close" | "summary" | "triage";

export interface ParsedCommand {
  name: CommandName | "unknown";
  args: string[];
  raw: string;
}

export interface IssueApi {
  addLabels(owner: string, repo: string, issueNumber: number, labels: string[]): Promise<void>;
  closeIssue(owner: string, repo: string, issueNumber: number): Promise<void>;
  createFile(owner: string, repo: string, path: string, content: string, message: string): Promise<void>;
  getFile(owner: string, repo: string, path: string): Promise<{ content: string; sha: string } | null>;
  listComments(owner: string, repo: string, issueNumber: number): Promise<{ user: { login: string }; body: string; created_at: string }[]>;
}

export interface CommandContext {
  client: IssueApi;
  config: AskovConfig;
  owner: string;
  repo: string;
  issueNumber: number;
  issue: Issue;
  sender: string;
}

const BOT_MENTION = /@askovbot\b/i;

/**
 * Parse the first `@askovbot <command> [args]` found in a comment body.
 * Returns null when the bot is not mentioned.
 */
export function parseCommand(body: string): ParsedCommand | null {
  const match = BOT_MENTION.exec(body);
  if (match === null) return null;
  const rest = body.slice(match.index + match[0].length).trim();
  const line = rest.split("\n")[0]?.trim() ?? "";
  const parts = line.split(/\s+/).filter((part) => part !== "");
  const name = (parts[0] ?? "").toLowerCase();
  const args = parts.slice(1);
  const known: CommandName[] = ["help", "scaffold", "label", "close", "summary", "triage"];
  if (name === "") return { name: "unknown", args: [], raw: line };
  if ((known as string[]).includes(name)) {
    return { name: name as CommandName, args, raw: line };
  }
  return { name: "unknown", args, raw: line };
}

function helpText(config: AskovConfig): string {
  const lines = ["Hi! Here is what I can do in this repository:"];
  if (config.commands.help) lines.push("- `@askovbot help` — show this list");
  if (config.commands.scaffold) {
    lines.push("- `@askovbot scaffold api` — generate a small TypeScript REST API in this repository");
    lines.push("- `@askovbot scaffold site` — generate a small static website in this repository");
    lines.push("- `@askovbot scaffold python-api` — generate a small Python REST API in this repository");
  }
  if (config.commands.label) lines.push("- `@askovbot label <name>` — add a label to this issue or pull request");
  if (config.commands.close) lines.push("- `@askovbot close` — close this issue or pull request");
  if (config.commands.summary) lines.push("- `@askovbot summary` — summarize this issue or pull request");
  if (config.commands.triage) lines.push("- `@askovbot triage` — apply labels from the issue text using the `triage` map in askov.yml");
  lines.push("");
  lines.push("Configuration lives in `askov.yml` — see https://github.com/AskovBot/askov-config");
  return lines.join("\n");
}

function isEnabled(config: AskovConfig, name: CommandName): boolean {
  return config.commands[name];
}

function disabledText(name: CommandName): string {
  return `The \`${name}\` command is disabled in this repository's askov.yml.`;
}

async function runScaffold(ctx: CommandContext, args: string[]): Promise<string> {
  const requested = (args[0] ?? "").toLowerCase();
  let type: ScaffoldType | null = null;
  if (requested === "api") type = "node-api";
  else if (requested === "site") type = "static-site";
  else if (requested === "python-api") type = "python-api";
  else if (requested === "") type = ctx.config.scaffold.default;
  if (type === null || !(SCAFFOLD_TYPES as readonly string[]).includes(type)) {
    return `Unknown scaffold type \`${requested}\`. Available types: \`api\`, \`site\`, \`python-api\`.`;
  }
  const directory = ctx.config.scaffold.directory.replace(/^\/+|\/+$/g, "");
  const files = scaffoldFiles(type, ctx.repo);
  const created: string[] = [];
  const skipped: string[] = [];
  for (const file of files) {
    const path = `${directory}/${file.path}`;
    const existing = await ctx.client.getFile(ctx.owner, ctx.repo, path);
    if (existing !== null) {
      skipped.push(path);
      continue;
    }
    await ctx.client.createFile(ctx.owner, ctx.repo, path, file.content, `Add ${type} scaffold (${path})`);
    created.push(path);
  }
  const lines = [`Scaffold \`${type}\` ready.`];
  if (created.length > 0) {
    lines.push("", "Created files:");
    for (const path of created) lines.push(`- \`${path}\``);
  }
  if (skipped.length > 0) {
    lines.push("", "Already existed, left untouched:");
    for (const path of skipped) lines.push(`- \`${path}\``);
  }
  return lines.join("\n");
}

async function runLabel(ctx: CommandContext, args: string[]): Promise<string> {
  const label = args[0];
  if (!label) return "Usage: `@askovbot label <name>` — for example `@askovbot label bug`.";
  await ctx.client.addLabels(ctx.owner, ctx.repo, ctx.issueNumber, [label]);
  return `Added the label \`${label}\` to this ${ctx.issue.pull_request ? "pull request" : "issue"}.`;
}

async function runClose(ctx: CommandContext): Promise<string> {
  await ctx.client.closeIssue(ctx.owner, ctx.repo, ctx.issueNumber);
  return `Closed this ${ctx.issue.pull_request ? "pull request" : "issue"} as requested by @${ctx.sender}.`;
}

async function runTriage(ctx: CommandContext): Promise<string> {
  const rules = ctx.config.triage;
  const keywords = Object.keys(rules);
  if (keywords.length === 0) {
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
      "```",
    ].join("\n");
  }
  const text = `${ctx.issue.title}\n${ctx.issue.body ?? ""}`.toLowerCase();
  const existing = new Set(ctx.issue.labels.map((label) => label.name));
  const matched: { keyword: string; label: string }[] = [];
  const alreadyPresent: string[] = [];
  for (const keyword of keywords) {
    if (text.includes(keyword)) {
      const label = rules[keyword] as string;
      if (existing.has(label)) {
        if (!alreadyPresent.includes(label)) alreadyPresent.push(label);
      } else if (!matched.some((item) => item.label === label)) {
        matched.push({ keyword, label });
      }
    }
  }
  if (matched.length === 0 && alreadyPresent.length === 0) {
    return "No triage keywords matched this issue, so no labels were applied.";
  }
  const lines: string[] = [];
  if (matched.length > 0) {
    await ctx.client.addLabels(
      ctx.owner,
      ctx.repo,
      ctx.issueNumber,
      matched.map((item) => item.label),
    );
    lines.push("Applied labels from the triage rules:", "");
    for (const item of matched) {
      lines.push(`- \`${item.label}\` (keyword: \`${item.keyword}\`)`);
    }
  }
  if (alreadyPresent.length > 0) {
    if (lines.length > 0) lines.push("");
    lines.push(
      `Already on this issue: ${alreadyPresent.map((label) => `\`${label}\``).join(", ")}.`,
    );
  }
  return lines.join("\n");
}

async function runSummary(ctx: CommandContext): Promise<string> {
  const comments = await ctx.client.listComments(ctx.owner, ctx.repo, ctx.issueNumber);
  const kind = ctx.issue.pull_request ? "Pull request" : "Issue";
  const labels = ctx.issue.labels.map((label) => label.name);
  const lines = [
    `${kind} #${ctx.issue.number}: ${ctx.issue.title}`,
    "",
    `- State: ${ctx.issue.state}`,
    `- Opened by: @${ctx.issue.user.login} on ${ctx.issue.created_at.slice(0, 10)}`,
    `- Labels: ${labels.length > 0 ? labels.map((label) => `\`${label}\``).join(", ") : "none"}`,
    `- Comments: ${comments.length}`,
  ];
  const participants = [...new Set(comments.map((comment) => comment.user.login))];
  if (participants.length > 0) {
    lines.push(`- Participants: ${participants.map((login) => `@${login}`).join(", ")}`);
  }
  const body = (ctx.issue.body ?? "").trim();
  if (body !== "") {
    const first = body.split("\n")[0]?.trim() ?? "";
    lines.push("", first.length > 200 ? `${first.slice(0, 200)}...` : first);
  }
  return lines.join("\n");
}

/** Execute a parsed command and return the reply text to post. */
export async function handleCommand(ctx: CommandContext, parsed: ParsedCommand): Promise<string> {
  if (parsed.name === "unknown") {
    const custom = ctx.config.replies.unknown;
    return custom ?? `I did not understand \`${parsed.raw}\`. Try \`@askovbot help\`.`;
  }
  if (!isEnabled(ctx.config, parsed.name)) {
    return disabledText(parsed.name);
  }
  switch (parsed.name) {
    case "help":
      return helpText(ctx.config);
    case "scaffold":
      return runScaffold(ctx, parsed.args);
    case "label":
      return runLabel(ctx, parsed.args);
    case "close":
      return runClose(ctx);
    case "summary":
      return runSummary(ctx);
    case "triage":
      return runTriage(ctx);
  }
}
