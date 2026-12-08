import { describe, it } from "node:test";
import assert from "node:assert/strict";
import { createVerify, generateKeyPairSync } from "node:crypto";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  GitHubAppAuth,
  createAppJwt,
  resolveAuth,
  resolvePrivateKey,
} from "../github-app.js";
import { GitHubClient } from "../github.js";

function makeKeyPair(): { privateKey: string; publicKey: string } {
  const { privateKey, publicKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
  return {
    privateKey: privateKey.export({ type: "pkcs8", format: "pem" }).toString(),
    publicKey: publicKey.export({ type: "spki", format: "pem" }).toString(),
  };
}

function verifyJwt(jwt: string, publicKey: string): { header: unknown; payload: unknown } {
  const parts = jwt.split(".");
  assert.equal(parts.length, 3);
  const [header, payload, signature] = parts as [string, string, string];
  const ok = createVerify("RSA-SHA256")
    .update(`${header}.${payload}`)
    .verify(publicKey, signature, "base64url");
  assert.equal(ok, true);
  return {
    header: JSON.parse(Buffer.from(header, "base64url").toString("utf-8")) as unknown,
    payload: JSON.parse(Buffer.from(payload, "base64url").toString("utf-8")) as unknown,
  };
}

type MockResponse = { status: number; body: string };

function stubFetch(handler: (url: string, init: { method?: string; headers?: Record<string, string> }) => MockResponse) {
  const calls: { url: string; method: string; headers: Record<string, string> }[] = [];
  const fetchImpl = (async (url: string, init: { method?: string; headers?: Record<string, string> }) => {
    calls.push({ url, method: init.method ?? "GET", headers: init.headers ?? {} });
    const result = handler(url, init);
    return { status: result.status, text: async () => result.body } as unknown as Response;
  }) as typeof fetch;
  return { fetchImpl, calls };
}

describe("createAppJwt", () => {
  it("signs an RS256 JWT with the App ID and a 9-minute window", () => {
    const { privateKey, publicKey } = makeKeyPair();
    const nowMs = 1_800_000_000_000;
    const jwt = createAppJwt("123456", privateKey, nowMs);
    const { header, payload } = verifyJwt(jwt, publicKey);
    assert.deepEqual(header, { alg: "RS256", typ: "JWT" });
    const claims = payload as { iss: string; iat: number; exp: number };
    assert.equal(claims.iss, "123456");
    assert.equal(claims.iat, Math.floor(nowMs / 1000) - 60);
    assert.equal(claims.exp - claims.iat, 540);
  });
});

describe("resolvePrivateKey", () => {
  it("accepts PEM contents, including escaped newlines", () => {
    const { privateKey } = makeKeyPair();
    const escaped = privateKey.replace(/\n/g, "\\n");
    assert.equal(resolvePrivateKey(escaped), privateKey);
    assert.equal(resolvePrivateKey(privateKey), privateKey);
  });

  it("reads a .pem file when given a path", () => {
    const { privateKey } = makeKeyPair();
    const dir = mkdtempSync(join(tmpdir(), "askov-test-"));
    const path = join(dir, "askov.pem");
    writeFileSync(path, privateKey);
    assert.equal(resolvePrivateKey(path), privateKey);
  });
});

describe("GitHubAppAuth", () => {
  it("exchanges the JWT for an installation token and caches it", async () => {
    const { privateKey, publicKey } = makeKeyPair();
    let nowMs = 1_800_000_000_000;
    const { fetchImpl, calls } = stubFetch(() => ({
      status: 201,
      body: JSON.stringify({
        token: "ghs_testtoken",
        expires_at: new Date(1_800_000_000_000 + 60 * 60 * 1000).toISOString(),
      }),
    }));
    const auth = new GitHubAppAuth({
      appId: "123456",
      privateKey,
      installationId: 789,
      fetchImpl,
      now: () => nowMs,
    });
    const first = await auth.getToken();
    assert.equal(first, "ghs_testtoken");
    const second = await auth.getToken();
    assert.equal(second, "ghs_testtoken");
    assert.equal(calls.length, 1);
    assert.equal(calls[0]?.url, "https://api.github.com/app/installations/789/access_tokens");
    assert.equal(calls[0]?.method, "POST");
    const authorization = calls[0]?.headers.Authorization ?? "";
    assert.match(authorization, /^Bearer /);
    verifyJwt(authorization.slice("Bearer ".length), publicKey);
    nowMs += 30 * 60 * 1000;
    const third = await auth.getToken();
    assert.equal(third, "ghs_testtoken");
    assert.equal(calls.length, 1);
  });

  it("renews the token when it is about to expire", async () => {
    const { privateKey } = makeKeyPair();
    let nowMs = 1_800_000_000_000;
    let exchanges = 0;
    const { fetchImpl } = stubFetch(() => {
      exchanges += 1;
      return {
        status: 201,
        body: JSON.stringify({
          token: `ghs_token_${exchanges}`,
          expires_at: new Date(nowMs + 55 * 60 * 1000).toISOString(),
        }),
      };
    });
    const auth = new GitHubAppAuth({
      appId: "123456",
      privateKey,
      installationId: 789,
      fetchImpl,
      now: () => nowMs,
    });
    assert.equal(await auth.getToken(), "ghs_token_1");
    // 55 minutes later the cached token is within the 60s refresh margin.
    nowMs += 55 * 60 * 1000;
    assert.equal(await auth.getToken(), "ghs_token_2");
    assert.equal(exchanges, 2);
  });

  it("shares a single in-flight exchange between concurrent callers", async () => {
    const { privateKey } = makeKeyPair();
    let exchanges = 0;
    const { fetchImpl } = stubFetch(() => {
      exchanges += 1;
      return {
        status: 201,
        body: JSON.stringify({ token: "ghs_shared", expires_at: "2027-01-01T00:00:00Z" }),
      };
    });
    const auth = new GitHubAppAuth({
      appId: "123456",
      privateKey,
      installationId: 789,
      fetchImpl,
    });
    const [a, b] = await Promise.all([auth.getToken(), auth.getToken()]);
    assert.equal(a, "ghs_shared");
    assert.equal(b, "ghs_shared");
    assert.equal(exchanges, 1);
  });

  it("rejects with the API message when the exchange fails", async () => {
    const { privateKey } = makeKeyPair();
    const { fetchImpl } = stubFetch(() => ({
      status: 401,
      body: JSON.stringify({ message: "Bad credentials" }),
    }));
    const auth = new GitHubAppAuth({
      appId: "123456",
      privateKey,
      installationId: 789,
      fetchImpl,
    });
    await assert.rejects(() => auth.getToken(), /401.*Bad credentials/);
  });
});

describe("resolveAuth", () => {
  it("prefers GitHub App mode when its variables are set", () => {
    const { privateKey } = makeKeyPair();
    const mode = resolveAuth({
      ASKOV_APP_ID: "123456",
      ASKOV_PRIVATE_KEY: privateKey,
      ASKOV_INSTALLATION_ID: "789",
      GITHUB_TOKEN: "ghp_pat",
    });
    assert.equal(mode?.kind, "app");
  });

  it("falls back to a personal access token when the App variables are missing", () => {
    const mode = resolveAuth({ GITHUB_TOKEN: "ghp_pat" });
    assert.equal(mode?.kind, "pat");
    if (mode?.kind === "pat") assert.equal(mode.token, "ghp_pat");
  });

  it("returns null when nothing is configured", () => {
    assert.equal(resolveAuth({}), null);
  });

  it("throws when the App ID and key are set but the installation ID is missing", () => {
    const { privateKey } = makeKeyPair();
    assert.throws(
      () => resolveAuth({ ASKOV_APP_ID: "123456", ASKOV_PRIVATE_KEY: privateKey }),
      /ASKOV_INSTALLATION_ID is missing/,
    );
  });
});

describe("GitHubClient with a token provider", () => {
  it("uses the token from getToken on every request", async () => {
    const tokens = ["ghs_first", "ghs_second"];
    let call = 0;
    const { fetchImpl, calls } = stubFetch(() => ({ status: 200, body: "{}" }));
    const client = new GitHubClient({
      getToken: async () => tokens[call++] ?? "ghs_second",
      fetchImpl,
    });
    await client.createComment("example", "repo", 7, "Hello");
    await client.createComment("example", "repo", 7, "Hello again");
    assert.equal(calls[0]?.headers.Authorization, "Bearer ghs_first");
    assert.equal(calls[1]?.headers.Authorization, "Bearer ghs_second");
  });
});
