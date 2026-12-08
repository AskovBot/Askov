import { createSign } from "node:crypto";
import { readFileSync } from "node:fs";

/**
 * GitHub App authentication, with no runtime dependencies.
 *
 * A GitHub App authenticates in two steps:
 * 1. Sign a short-lived JWT (RS256) with the App ID and the private key.
 * 2. Exchange the JWT for an installation access token, which is what
 *    actually calls the GitHub API on behalf of the installation.
 *
 * Installation tokens expire after one hour, so they are cached here and
 * refreshed automatically shortly before they expire.
 */

export interface GitHubAppAuthOptions {
  appId: string;
  privateKey: string;
  installationId: number;
  baseUrl?: string;
  fetchImpl?: typeof fetch;
  now?: () => number;
}

const TOKEN_REFRESH_MARGIN_MS = 60_000;
const JWT_SKEW_SECONDS = 60;
const JWT_LIFETIME_SECONDS = 540;

/**
 * Build a signed JWT for a GitHub App (RS256).
 * `iat` is set 60 seconds in the past to absorb clock skew, and the token
 * expires 9 minutes after `iat` (GitHub allows at most 10 minutes).
 */
export function createAppJwt(
  appId: string,
  privateKeyPem: string,
  nowMs: number = Date.now(),
): string {
  const header = { alg: "RS256", typ: "JWT" };
  const iat = Math.floor(nowMs / 1000) - JWT_SKEW_SECONDS;
  const payload = { iat, exp: iat + JWT_LIFETIME_SECONDS, iss: appId };
  const encodedHeader = Buffer.from(JSON.stringify(header), "utf-8").toString("base64url");
  const encodedPayload = Buffer.from(JSON.stringify(payload), "utf-8").toString("base64url");
  const data = `${encodedHeader}.${encodedPayload}`;
  const signature = createSign("RSA-SHA256").update(data).sign(privateKeyPem, "base64url");
  return `${data}.${signature}`;
}

/**
 * Resolve the value of ASKOV_PRIVATE_KEY: either the PEM contents
 * themselves (newlines may be escaped as `\n`, as is common in
 * environment variables), or the path of a .pem file to read.
 * The private key is never written anywhere.
 */
export function resolvePrivateKey(value: string): string {
  if (value.includes("-----BEGIN")) {
    // PEM contents: unescape `\n` (common in environment variables) and
    // normalize surrounding whitespace, keeping the trailing newline
    // that PEM files conventionally end with.
    return value.replace(/\\n/g, "\n").trim() + "\n";
  }
  return readFileSync(value.trim(), "utf-8");
}

export class GitHubAppAuth {
  private appId: string;
  private privateKey: string;
  private installationId: number;
  private baseUrl: string;
  private fetchImpl: typeof fetch;
  private now: () => number;
  private cached: { token: string; expiresAtMs: number } | null = null;
  private inflight: Promise<string> | null = null;

  constructor(options: GitHubAppAuthOptions) {
    this.appId = options.appId;
    this.privateKey = options.privateKey;
    this.installationId = options.installationId;
    this.baseUrl = options.baseUrl ?? "https://api.github.com";
    this.fetchImpl = options.fetchImpl ?? fetch;
    this.now = options.now ?? Date.now;
  }

  /**
   * Return a valid installation access token, exchanging a fresh JWT
   * when there is no cached token or it is about to expire.
   * Concurrent callers share a single in-flight exchange.
   */
  async getToken(): Promise<string> {
    const now = this.now();
    if (this.cached !== null && this.cached.expiresAtMs - TOKEN_REFRESH_MARGIN_MS > now) {
      return this.cached.token;
    }
    if (this.inflight === null) {
      this.inflight = this.exchange().finally(() => {
        this.inflight = null;
      });
    }
    return this.inflight;
  }

  private async exchange(): Promise<string> {
    const jwt = createAppJwt(this.appId, this.privateKey, this.now());
    const response = await this.fetchImpl(
      `${this.baseUrl}/app/installations/${this.installationId}/access_tokens`,
      {
        method: "POST",
        headers: {
          Accept: "application/vnd.github+json",
          Authorization: `Bearer ${jwt}`,
          "User-Agent": "askov",
          "X-GitHub-Api-Version": "2022-11-28",
        },
      },
    );
    const text = await response.text();
    if (response.status < 200 || response.status >= 300) {
      let message = `GitHub API error ${response.status}`;
      try {
        const data = JSON.parse(text) as { message?: unknown };
        if (typeof data.message === "string") message = data.message;
      } catch {
        // Keep the generic message when the body is not JSON.
      }
      throw new Error(
        `Failed to exchange the GitHub App JWT for an installation token (${response.status}): ${message}`,
      );
    }
    const data = JSON.parse(text) as { token?: unknown; expires_at?: unknown };
    if (typeof data.token !== "string" || typeof data.expires_at !== "string") {
      throw new Error("GitHub returned an installation token response without token or expires_at.");
    }
    this.cached = { token: data.token, expiresAtMs: Date.parse(data.expires_at) };
    return data.token;
  }
}

export type AuthMode =
  | { kind: "app"; auth: GitHubAppAuth }
  | { kind: "pat"; token: string };

/**
 * Resolve how the bot authenticates, from the environment.
 * GitHub App mode wins when ASKOV_APP_ID, ASKOV_PRIVATE_KEY and
 * ASKOV_INSTALLATION_ID are all set; otherwise a personal access token
 * (GITHUB_TOKEN) is used. Returns null when neither is configured.
 */
export function resolveAuth(env: NodeJS.ProcessEnv, fetchImpl?: typeof fetch): AuthMode | null {
  const appId = env.ASKOV_APP_ID?.trim();
  const privateKeyRaw = env.ASKOV_PRIVATE_KEY?.trim();
  const installationIdRaw = env.ASKOV_INSTALLATION_ID?.trim();
  if (appId !== undefined && appId !== "" && privateKeyRaw !== undefined && privateKeyRaw !== "") {
    if (installationIdRaw === undefined || installationIdRaw === "") {
      throw new Error(
        "ASKOV_APP_ID and ASKOV_PRIVATE_KEY are set but ASKOV_INSTALLATION_ID is missing.",
      );
    }
    const installationId = Number(installationIdRaw);
    if (!Number.isInteger(installationId) || installationId <= 0) {
      throw new Error("ASKOV_INSTALLATION_ID must be a positive integer.");
    }
    return {
      kind: "app",
      auth: new GitHubAppAuth({
        appId,
        privateKey: resolvePrivateKey(privateKeyRaw),
        installationId,
        fetchImpl,
      }),
    };
  }
  const token = env.GITHUB_TOKEN?.trim();
  if (token !== undefined && token !== "") {
    return { kind: "pat", token };
  }
  return null;
}
