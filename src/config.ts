import type { GitHubClient } from "./github.js";

export type Locale = "en" | "pt-br" | "es";
export type ScaffoldType = "node-api" | "static-site" | "python-api";

export interface AskovConfig {
  language: Locale;
  commands: {
    help: boolean;
    scaffold: boolean;
    label: boolean;
    close: boolean;
    summary: boolean;
    triage: boolean;
  };
  labels: Record<string, string>;
  triage: Record<string, string>;
  replies: {
    welcome?: string;
    unknown?: string;
  };
  scaffold: {
    default: ScaffoldType;
    directory: string;
  };
}

export const LOCALES: readonly Locale[] = ["en", "pt-br", "es"];
export const SCAFFOLD_TYPES: readonly ScaffoldType[] = ["node-api", "static-site", "python-api"];

export const DEFAULT_CONFIG: AskovConfig = {
  language: "en",
  commands: {
    help: true,
    scaffold: true,
    label: true,
    close: true,
    summary: true,
    triage: true,
  },
  labels: {},
  triage: {},
  replies: {},
  scaffold: {
    default: "node-api",
    directory: "askov-generated",
  },
};

function stripComment(line: string): string {
  let inSingle = false;
  let inDouble = false;
  for (let i = 0; i < line.length; i++) {
    const ch = line[i];
    if (ch === "'" && !inDouble) inSingle = !inSingle;
    if (ch === '"' && !inSingle) inDouble = !inDouble;
    if (ch === "#" && !inSingle && !inDouble && (i === 0 || line[i - 1] === " ")) {
      return line.slice(0, i);
    }
  }
  return line;
}

function parseScalar(value: string): unknown {
  const v = value.trim();
  if (v === "") return null;
  if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) return v.slice(1, -1);
  if (v.length >= 2 && v.startsWith("'") && v.endsWith("'")) return v.slice(1, -1);
  if (v === "true") return true;
  if (v === "false") return false;
  if (/^-?\d+$/.test(v)) return Number(v);
  if (/^-?\d+\.\d+$/.test(v)) return Number(v);
  return v;
}

interface YamlLine {
  indent: number;
  content: string;
}

/**
 * Parse the small YAML subset used by askov.yml: nested maps by
 * indentation, "- " lists, scalars (string, boolean, number) and
 * single/double quoted strings. Comments start with " #".
 */
export function parseYaml(text: string): Record<string, unknown> {
  const lines: YamlLine[] = [];
  for (const raw of text.split("\n")) {
    const cleaned = stripComment(raw);
    if (cleaned.trim() === "") continue;
    const indent = cleaned.length - cleaned.trimStart().length;
    lines.push({ indent, content: cleaned.trim() });
  }
  if (lines.length === 0) return {};

  let pos = 0;

  function parseBlock(indent: number): unknown {
    if (pos >= lines.length) return {};
    const first = lines[pos];
    if (first.content.startsWith("- ") || first.content === "-") {
      const items: unknown[] = [];
      while (
        pos < lines.length &&
        lines[pos].indent === indent &&
        (lines[pos].content.startsWith("- ") || lines[pos].content === "-")
      ) {
        const item = lines[pos].content.slice(1).trim();
        pos++;
        if (item === "") {
          const next = lines[pos];
          items.push(next && next.indent > indent ? parseBlock(next.indent) : null);
        } else if (item.includes(": ")) {
          lines.splice(pos, 0, { indent: indent + 2, content: item });
          items.push(parseBlock(indent + 2));
        } else {
          items.push(parseScalar(item));
        }
      }
      return items;
    }
    const obj: Record<string, unknown> = {};
    while (
      pos < lines.length &&
      lines[pos].indent === indent &&
      !lines[pos].content.startsWith("- ")
    ) {
      const line = lines[pos];
      const colon = line.content.indexOf(":");
      if (colon === -1) {
        pos++;
        continue;
      }
      const key = line.content.slice(0, colon).trim();
      const rest = line.content.slice(colon + 1).trim();
      pos++;
      if (rest !== "") {
        obj[key] = parseScalar(rest);
      } else {
        const next = lines[pos];
        obj[key] = next && next.indent > indent ? parseBlock(next.indent) : null;
      }
    }
    return obj;
  }

  const result = parseBlock(lines[0].indent);
  if (result && typeof result === "object" && !Array.isArray(result)) {
    return result as Record<string, unknown>;
  }
  return {};
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

/** Merge a parsed askov.yml over the defaults, ignoring invalid values. */
export function resolveConfig(raw: unknown): AskovConfig {
  const config: AskovConfig = JSON.parse(JSON.stringify(DEFAULT_CONFIG)) as AskovConfig;
  if (!isRecord(raw)) return config;

  if (typeof raw.language === "string" && (LOCALES as readonly string[]).includes(raw.language)) {
    config.language = raw.language as Locale;
  }
  if (isRecord(raw.commands)) {
    for (const key of ["help", "scaffold", "label", "close", "summary", "triage"] as const) {
      if (typeof raw.commands[key] === "boolean") {
        config.commands[key] = raw.commands[key];
      }
    }
  }
  if (isRecord(raw.labels)) {
    for (const [key, value] of Object.entries(raw.labels)) {
      if (typeof value === "string") config.labels[key] = value;
    }
  }
  if (isRecord(raw.triage)) {
    for (const [key, value] of Object.entries(raw.triage)) {
      if (typeof value === "string" && key.trim() !== "" && value.trim() !== "") {
        config.triage[key.toLowerCase()] = value;
      }
    }
  }
  if (isRecord(raw.replies)) {
    if (typeof raw.replies.welcome === "string") config.replies.welcome = raw.replies.welcome;
    if (typeof raw.replies.unknown === "string") config.replies.unknown = raw.replies.unknown;
  }
  if (isRecord(raw.scaffold)) {
    if (
      typeof raw.scaffold.default === "string" &&
      (SCAFFOLD_TYPES as readonly string[]).includes(raw.scaffold.default)
    ) {
      config.scaffold.default = raw.scaffold.default as ScaffoldType;
    }
    if (typeof raw.scaffold.directory === "string" && raw.scaffold.directory.trim() !== "") {
      config.scaffold.directory = raw.scaffold.directory.trim();
    }
  }
  return config;
}

/**
 * Load the repository configuration: tries `.github/askov.yml` first,
 * then `askov.yml` at the repository root. Falls back to the defaults
 * when neither file exists or cannot be parsed.
 */
export async function loadRepoConfig(
  client: GitHubClient,
  owner: string,
  repo: string,
): Promise<AskovConfig> {
  for (const path of [".github/askov.yml", "askov.yml"]) {
    const file = await client.getFile(owner, repo, path);
    if (file !== null) {
      try {
        return resolveConfig(parseYaml(file.content));
      } catch {
        return { ...DEFAULT_CONFIG };
      }
    }
  }
  return { ...DEFAULT_CONFIG };
}
