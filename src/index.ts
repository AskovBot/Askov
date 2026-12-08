#!/usr/bin/env node
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { createWebhookServer } from "./server.js";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const pkg = JSON.parse(readFileSync(join(root, "package.json"), "utf-8")) as {
  version: string;
};

function printHelp(): void {
  console.log(`Askov ${pkg.version} — GitHub automation bot
Usage:
  askov serve        Start the webhook server (default)
  askov --help       Show this help
  askov --version    Show the version

Environment variables:
  GITHUB_TOKEN     Personal access token (or app token) with repo access. Required.
  WEBHOOK_SECRET   Secret configured on the GitHub webhook. Optional, but
                   recommended: without it, webhook signatures are not verified.
  PORT             Port the server listens on. Default: 3000.

The server listens on POST /webhooks/github for GitHub webhook events and
answers GET / with a small status document.
`);
}

function main(): void {
  const args = process.argv.slice(2);
  if (args.includes("--help") || args.includes("-h")) {
    printHelp();
    return;
  }
  if (args.includes("--version") || args.includes("-v")) {
    console.log(pkg.version);
    return;
  }
  const command = args[0] ?? "serve";
  if (command !== "serve") {
    console.error(`Unknown command: ${command}`);
    printHelp();
    process.exit(1);
  }

  const token = process.env.GITHUB_TOKEN ?? "";
  if (token === "") {
    console.error("GITHUB_TOKEN is required. See `askov --help`.");
    process.exit(1);
  }
  const webhookSecret = process.env.WEBHOOK_SECRET ?? null;
  if (webhookSecret === null) {
    console.warn("Warning: WEBHOOK_SECRET is not set, webhook signatures will not be verified.");
  }
  const port = Number(process.env.PORT ?? 3000);
  const server = createWebhookServer({ port, token, webhookSecret });
  server.listen(port, () => {
    console.log(`Askov ${pkg.version} listening on http://localhost:${port}/`);
    console.log(`Webhook endpoint: http://localhost:${port}/webhooks/github`);
  });
}

main();
