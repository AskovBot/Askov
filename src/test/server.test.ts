import { describe, it } from "node:test";
import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { verifySignature } from "../server.js";

describe("verifySignature", () => {
  it("accepts a correct HMAC-SHA256 signature", () => {
    const secret = "my-secret";
    const payload = Buffer.from('{"action":"created"}', "utf-8");
    const signature = `sha256=${createHmac("sha256", secret).update(payload).digest("hex")}`;
    assert.equal(verifySignature(secret, payload, signature), true);
  });

  it("rejects a wrong signature, a missing signature and a wrong secret", () => {
    const secret = "my-secret";
    const payload = Buffer.from('{"action":"created"}', "utf-8");
    const signature = `sha256=${createHmac("sha256", secret).update(payload).digest("hex")}`;
    assert.equal(verifySignature(secret, payload, "sha256=deadbeef"), false);
    assert.equal(verifySignature(secret, payload, null), false);
    assert.equal(verifySignature("other-secret", payload, signature), false);
  });
});
