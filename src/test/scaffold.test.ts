import { describe, it } from "node:test";
import assert from "node:assert/strict";
import { scaffoldFiles } from "../scaffold.js";

describe("scaffoldFiles", () => {
  it("generates a node-api project", () => {
    const files = scaffoldFiles("node-api", "my-api");
    const paths = files.map((file) => file.path);
    assert.deepEqual(paths, ["src/index.ts", "package.json", "tsconfig.json", "README.md"]);
    const index = files.find((file) => file.path === "src/index.ts")?.content ?? "";
    assert.match(index, /my-api listening/);
    assert.match(index, /\/api\/health/);
    const pkg = JSON.parse(
      files.find((file) => file.path === "package.json")?.content ?? "{}",
    ) as { name?: string; type?: string };
    assert.equal(pkg.name, "my-api");
    assert.equal(pkg.type, "module");
    const readme = files.find((file) => file.path === "README.md")?.content ?? "";
    assert.match(readme, /^# my-api/m);
  });

  it("generates a static-site project", () => {
    const files = scaffoldFiles("static-site", "my-site");
    const paths = files.map((file) => file.path);
    assert.deepEqual(paths, ["index.html", "styles.css", "README.md"]);
    const html = files.find((file) => file.path === "index.html")?.content ?? "";
    assert.match(html, /<title>my-site<\/title>/);
    assert.match(html, /styles\.css/);
    const css = files.find((file) => file.path === "styles.css")?.content ?? "";
    assert.match(css, /font-family/);
  });

  it("generates a python-api project", () => {
    const files = scaffoldFiles("python-api", "my-py-api");
    const paths = files.map((file) => file.path);
    assert.deepEqual(paths, ["main.py", "README.md"]);
    const main = files.find((file) => file.path === "main.py")?.content ?? "";
    assert.match(main, /NAME = "my-py-api"/);
    assert.match(main, /listening on http:\/\/localhost/);
    assert.match(main, /\/api\/health/);
    assert.match(main, /http\.server/);
    const readme = files.find((file) => file.path === "README.md")?.content ?? "";
    assert.match(readme, /^# my-py-api/m);
  });

  it("leaves no unrendered placeholders", () => {
    for (const type of ["node-api", "static-site", "python-api"] as const) {
      for (const file of scaffoldFiles(type, "demo")) {
        assert.ok(!file.content.includes("{{NAME}}"), `${type}/${file.path} still has a placeholder`);
        assert.ok(file.content.trim().length > 0, `${type}/${file.path} is empty`);
      }
    }
  });
});
