import { createServer, type IncomingMessage, type ServerResponse } from "node:http";
import { createHmac, timingSafeEqual } from "node:crypto";
import { GitHubClient } from "./github.js";
import { loadRepoConfig } from "./config.js";
import { handleCommand, parseCommand } from "./commands.js";

export interface ServerOptions {
  port: number;
  /**
   * Authentication for the GitHub API. Either a static `token`
   * (personal access token) or a `getToken` provider (GitHub App
   * installation token, refreshed automatically). `getToken` wins
   * when both are given.
   */
  token?: string;
  getToken?: () => Promise<string>;
  webhookSecret: string | null;
}

/** Verify a GitHub webhook HMAC-SHA256 signature (X-Hub-Signature-256). */
export function verifySignature(secret: string, payload: Buffer, signature: string | null): boolean {
  if (signature === null) return false;
  const expected = `sha256=${createHmac("sha256", secret).update(payload).digest("hex")}`;
  const expectedBuffer = Buffer.from(expected, "utf-8");
  const signatureBuffer = Buffer.from(signature, "utf-8");
  if (expectedBuffer.length !== signatureBuffer.length) return false;
  return timingSafeEqual(expectedBuffer, signatureBuffer);
}

interface IssueCommentPayload {
  action?: string;
  comment?: { body?: string; user?: { login?: string; type?: string } };
  issue?: { number?: number };
  repository?: { owner?: { login?: string }; name?: string };
}

async function handleIssueComment(options: ServerOptions, payload: IssueCommentPayload): Promise<void> {
  if (payload.action !== "created") return;
  const body = payload.comment?.body ?? "";
  const parsed = parseCommand(body);
  if (parsed === null) return;
  const sender = payload.comment?.user?.login ?? "";
  if (payload.comment?.user?.type === "Bot") return;
  const owner = payload.repository?.owner?.login;
  const repo = payload.repository?.name;
  const issueNumber = payload.issue?.number;
  if (!owner || !repo || issueNumber === undefined) return;

  const client = new GitHubClient({ token: options.token, getToken: options.getToken });
  const config = await loadRepoConfig(client, owner, repo);
  const issue = await client.getIssue(owner, repo, issueNumber);
  const reply = await handleCommand(
    { client, config, owner, repo, issueNumber, issue, sender },
    parsed,
  );
  await client.createComment(owner, repo, issueNumber, reply);
}

function readBody(request: IncomingMessage): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    const chunks: Buffer[] = [];
    request.on("data", (chunk: Buffer) => chunks.push(chunk));
    request.on("end", () => resolve(Buffer.concat(chunks)));
    request.on("error", reject);
  });
}

export function createWebhookServer(options: ServerOptions) {
  return createServer((request: IncomingMessage, response: ServerResponse) => {
    const url = new URL(request.url ?? "/", `http://localhost:${options.port}`);

    if (request.method === "GET" && url.pathname === "/") {
      response.writeHead(200, { "Content-Type": "application/json; charset=utf-8" });
      response.end(JSON.stringify({ name: "askov", status: "ok" }));
      return;
    }

    if (request.method !== "POST" || url.pathname !== "/webhooks/github") {
      response.writeHead(404, { "Content-Type": "application/json; charset=utf-8" });
      response.end(JSON.stringify({ error: "Not found" }));
      return;
    }

    void (async () => {
      const payload = await readBody(request);
      if (options.webhookSecret !== null) {
        const header = request.headers["x-hub-signature-256"];
        const signature = typeof header === "string" ? header : null;
        if (!verifySignature(options.webhookSecret, payload, signature)) {
          response.writeHead(401, { "Content-Type": "application/json; charset=utf-8" });
          response.end(JSON.stringify({ error: "Invalid signature" }));
          return;
        }
      }
      const event = request.headers["x-github-event"] ?? "";
      // Answer fast; the work happens in the background.
      response.writeHead(200, { "Content-Type": "application/json; charset=utf-8" });
      response.end(JSON.stringify({ ok: true }));
      if (event === "ping") return;
      if (event === "issue_comment") {
        try {
          await handleIssueComment(options, JSON.parse(payload.toString("utf-8")) as IssueCommentPayload);
        } catch (error) {
          console.error("Failed to handle issue_comment:", error);
        }
      }
    })().catch((error: unknown) => {
      console.error("Webhook handler failed:", error);
      if (!response.writableEnded) {
        response.writeHead(500, { "Content-Type": "application/json; charset=utf-8" });
        response.end(JSON.stringify({ error: "Internal error" }));
      }
    });
  });
}
