import { describe, it } from "node:test";
import assert from "node:assert/strict";
import { parseCommand, handleCommand, type CommandContext, type IssueApi } from "../commands.js";
import { DEFAULT_CONFIG } from "../config.js";
import type { Issue } from "../github.js";

function fakeIssue(overrides: Partial<Issue> = {}): Issue {
  return {
    number: 12,
    title: "Something is broken",
    body: "Steps to reproduce:\n1. Open the app",
    state: "open",
    labels: [{ name: "bug" }],
    user: { login: "someone" },
    comments: 2,
    created_at: "2026-12-01T10:00:00Z",
    html_url: "https://github.com/example/repo/issues/12",
    ...overrides,
  };
}

class FakeApi implements IssueApi {
  labelsAdded: string[] = [];
  closed = false;
  createdFiles: { path: string; content: string }[] = [];
  existingFiles = new Set<string>();
  comments: { user: { login: string }; body: string; created_at: string }[] = [];

  async addLabels(_owner: string, _repo: string, _n: number, labels: string[]): Promise<void> {
    this.labelsAdded.push(...labels);
  }

  async closeIssue(): Promise<void> {
    this.closed = true;
  }

  async createFile(_o: string, _r: string, path: string, content: string): Promise<void> {
    this.createdFiles.push({ path, content });
  }

  async getFile(_o: string, _r: string, path: string): Promise<{ content: string; sha: string } | null> {
    return this.existingFiles.has(path) ? { content: "old", sha: "abc" } : null;
  }

  async listComments(): Promise<{ user: { login: string }; body: string; created_at: string }[]> {
    return this.comments;
  }
}

function context(api: FakeApi, issue: Issue = fakeIssue()): CommandContext {
  return {
    client: api,
    config: JSON.parse(JSON.stringify(DEFAULT_CONFIG)),
    owner: "example",
    repo: "repo",
    issueNumber: 12,
    issue,
    sender: "someone",
  };
}

describe("parseCommand", () => {
  it("returns null when the bot is not mentioned", () => {
    assert.equal(parseCommand("Hello, please help"), null);
  });

  it("parses help", () => {
    assert.deepEqual(parseCommand("@askovbot help")?.name, "help");
  });

  it("parses a command with arguments", () => {
    const parsed = parseCommand("Could you please @askovbot label bug");
    assert.equal(parsed?.name, "label");
    assert.deepEqual(parsed?.args, ["bug"]);
  });

  it("is case-insensitive for the mention and the command", () => {
    const parsed = parseCommand("@AskovBot SUMMARY");
    assert.equal(parsed?.name, "summary");
  });

  it("marks an unknown command", () => {
    const parsed = parseCommand("@askovbot dance");
    assert.equal(parsed?.name, "unknown");
  });

  it("only reads the first line after the mention", () => {
    const parsed = parseCommand("@askovbot close\n@askovbot label bug");
    assert.equal(parsed?.name, "close");
    assert.deepEqual(parsed?.args, []);
  });
});

describe("handleCommand", () => {
  it("help lists the available commands", async () => {
    const api = new FakeApi();
    const reply = await handleCommand(context(api), { name: "help", args: [], raw: "help" });
    assert.match(reply, /@askovbot scaffold api/);
    assert.match(reply, /@askovbot summary/);
  });

  it("label adds the label and confirms", async () => {
    const api = new FakeApi();
    const reply = await handleCommand(context(api), { name: "label", args: ["bug"], raw: "label bug" });
    assert.deepEqual(api.labelsAdded, ["bug"]);
    assert.match(reply, /`bug`/);
  });

  it("label without a name shows usage", async () => {
    const api = new FakeApi();
    const reply = await handleCommand(context(api), { name: "label", args: [], raw: "label" });
    assert.deepEqual(api.labelsAdded, []);
    assert.match(reply, /Usage/);
  });

  it("close closes the issue", async () => {
    const api = new FakeApi();
    const reply = await handleCommand(context(api), { name: "close", args: [], raw: "close" });
    assert.equal(api.closed, true);
    assert.match(reply, /Closed/);
  });

  it("summary includes title, state, labels and comment count", async () => {
    const api = new FakeApi();
    api.comments = [
      { user: { login: "alice" }, body: "I see it too", created_at: "2026-12-02T09:00:00Z" },
      { user: { login: "bob" }, body: "Same here", created_at: "2026-12-02T10:00:00Z" },
    ];
    const reply = await handleCommand(context(api), { name: "summary", args: [], raw: "summary" });
    assert.match(reply, /Something is broken/);
    assert.match(reply, /State: open/);
    assert.match(reply, /`bug`/);
    assert.match(reply, /Comments: 2/);
    assert.match(reply, /@alice/);
  });

  it("scaffold api creates the files under the configured directory", async () => {
    const api = new FakeApi();
    const reply = await handleCommand(context(api), { name: "scaffold", args: ["api"], raw: "scaffold api" });
    const paths = api.createdFiles.map((file) => file.path);
    assert.ok(paths.includes("askov-generated/src/index.ts"));
    assert.ok(paths.includes("askov-generated/package.json"));
    assert.ok(paths.includes("askov-generated/README.md"));
    assert.match(reply, /Created files/);
  });

  it("scaffold python-api creates a Python project", async () => {
    const api = new FakeApi();
    const reply = await handleCommand(context(api), { name: "scaffold", args: ["python-api"], raw: "scaffold python-api" });
    const paths = api.createdFiles.map((file) => file.path);
    assert.ok(paths.includes("askov-generated/main.py"));
    assert.ok(paths.includes("askov-generated/README.md"));
    const main = api.createdFiles.find((file) => file.path === "askov-generated/main.py")?.content ?? "";
    assert.match(main, /\/api\/health/);
    assert.match(reply, /Created files/);
  });

  it("triage applies labels for keywords in the title and body", async () => {
    const api = new FakeApi();
    const ctx = context(api);
    ctx.config.triage = { broken: "defect", steps: "repro" };
    const reply = await handleCommand(ctx, { name: "triage", args: [], raw: "triage" });
    assert.deepEqual(api.labelsAdded, ["defect", "repro"]);
    assert.match(reply, /Applied labels/);
    assert.match(reply, /`defect` \(keyword: `broken`\)/);
  });

  it("triage without configured rules explains how to configure it", async () => {
    const api = new FakeApi();
    const reply = await handleCommand(context(api), { name: "triage", args: [], raw: "triage" });
    assert.deepEqual(api.labelsAdded, []);
    assert.match(reply, /No triage rules are configured/);
    assert.match(reply, /triage:/);
  });

  it("triage with no matching keyword applies nothing", async () => {
    const api = new FakeApi();
    const ctx = context(api);
    ctx.config.triage = { docs: "documentation" };
    const reply = await handleCommand(ctx, { name: "triage", args: [], raw: "triage" });
    assert.deepEqual(api.labelsAdded, []);
    assert.match(reply, /No triage keywords matched/);
  });

  it("triage reports labels that are already on the issue", async () => {
    const api = new FakeApi();
    const ctx = context(api);
    ctx.config.triage = { broken: "bug" };
    const reply = await handleCommand(ctx, { name: "triage", args: [], raw: "triage" });
    assert.deepEqual(api.labelsAdded, []);
    assert.match(reply, /Already on this issue: `bug`/);
  });

  it("triage disabled is refused", async () => {
    const api = new FakeApi();
    const ctx = context(api);
    ctx.config.commands.triage = false;
    ctx.config.triage = { broken: "bug" };
    const reply = await handleCommand(ctx, { name: "triage", args: [], raw: "triage" });
    assert.deepEqual(api.labelsAdded, []);
    assert.match(reply, /disabled/);
  });
  it("scaffold skips files that already exist", async () => {
    const api = new FakeApi();
    api.existingFiles.add("askov-generated/README.md");
    const reply = await handleCommand(context(api), { name: "scaffold", args: ["site"], raw: "scaffold site" });
    const paths = api.createdFiles.map((file) => file.path);
    assert.ok(!paths.includes("askov-generated/README.md"));
    assert.ok(paths.includes("askov-generated/index.html"));
    assert.match(reply, /Already existed/);
  });

  it("scaffold with an unknown type explains the options", async () => {
    const api = new FakeApi();
    const reply = await handleCommand(context(api), { name: "scaffold", args: ["mobile"], raw: "scaffold mobile" });
    assert.equal(api.createdFiles.length, 0);
    assert.match(reply, /Unknown scaffold type/);
  });

  it("a disabled command is refused", async () => {
    const api = new FakeApi();
    const ctx = context(api);
    ctx.config.commands.close = false;
    const reply = await handleCommand(ctx, { name: "close", args: [], raw: "close" });
    assert.equal(api.closed, false);
    assert.match(reply, /disabled/);
  });

  it("an unknown command suggests help", async () => {
    const api = new FakeApi();
    const reply = await handleCommand(context(api), { name: "unknown", args: [], raw: "dance" });
    assert.match(reply, /@askovbot help/);
  });
});
