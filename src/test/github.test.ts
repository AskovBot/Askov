import { describe, it } from "node:test";
import assert from "node:assert/strict";
import { GitHubClient } from "../github.js";

function stubFetch(handler: (url: string, init: { method?: string; body?: string }) => { status: number; body: string }) {
  const calls: { url: string; method: string; body?: string }[] = [];
  const fetchImpl = (async (url: string, init: { method?: string; body?: string }) => {
    calls.push({ url, method: init.method ?? "GET", body: init.body });
    const result = handler(url, init);
    return {
      status: result.status,
      text: async () => result.body,
    } as unknown as Response;
  }) as typeof fetch;
  return { fetchImpl, calls };
}

describe("GitHubClient", () => {
  it("getFile decodes base64 content and returns null on 404", async () => {
    const { fetchImpl } = stubFetch((url) => {
      if (url.endsWith("/contents/askov.yml")) {
        return {
          status: 200,
          body: JSON.stringify({
            type: "file",
            sha: "abc123",
            content: Buffer.from("language: es\n", "utf-8").toString("base64"),
          }),
        };
      }
      return { status: 404, body: JSON.stringify({ message: "Not Found" }) };
    });
    const client = new GitHubClient({ token: "test-token", fetchImpl });
    const file = await client.getFile("example", "repo", "askov.yml");
    assert.equal(file?.content, "language: es\n");
    assert.equal(file?.sha, "abc123");
    const missing = await client.getFile("example", "repo", "missing.yml");
    assert.equal(missing, null);
  });

  it("createComment posts to the right endpoint with the token", async () => {
    const { fetchImpl, calls } = stubFetch(() => ({ status: 201, body: "{}" }));
    const client = new GitHubClient({ token: "test-token", fetchImpl });
    await client.createComment("example", "repo", 7, "Hello");
    assert.equal(calls.length, 1);
    assert.equal(calls[0]?.url, "https://api.github.com/repos/example/repo/issues/7/comments");
    assert.equal(calls[0]?.method, "POST");
    assert.match(calls[0]?.body ?? "", /Hello/);
  });

  it("throws with the API message on errors", async () => {
    const { fetchImpl } = stubFetch(() => ({
      status: 403,
      body: JSON.stringify({ message: "Forbidden" }),
    }));
    const client = new GitHubClient({ token: "test-token", fetchImpl });
    await assert.rejects(
      () => client.closeIssue("example", "repo", 7),
      /403.*Forbidden/,
    );
  });
});
