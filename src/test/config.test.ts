import { describe, it } from "node:test";
import assert from "node:assert/strict";
import { parseYaml, resolveConfig, DEFAULT_CONFIG } from "../config.js";

describe("parseYaml", () => {
  it("parses nested maps, booleans and strings", () => {
    const parsed = parseYaml(`
language: pt-br
commands:
  help: true
  close: false
scaffold:
  default: static-site
  directory: site
`);
    assert.equal(parsed.language, "pt-br");
    assert.deepEqual(parsed.commands, { help: true, close: false });
    assert.deepEqual(parsed.scaffold, { default: "static-site", directory: "site" });
  });

  it("ignores comments and blank lines", () => {
    const parsed = parseYaml(`
# a comment
language: es # trailing comment
`);
    assert.equal(parsed.language, "es");
  });

  it("parses quoted strings and lists", () => {
    const parsed = parseYaml(`
replies:
  welcome: "Thanks for opening this issue!"
labels:
  welcome: welcome
tags:
  - one
  - two
`);
    assert.deepEqual(parsed.replies, { welcome: "Thanks for opening this issue!" });
    assert.deepEqual(parsed.tags, ["one", "two"]);
  });

  it("returns an empty object for empty input", () => {
    assert.deepEqual(parseYaml(""), {});
    assert.deepEqual(parseYaml("# only a comment\n"), {});
  });
});

describe("resolveConfig", () => {
  it("returns defaults for empty input", () => {
    assert.deepEqual(resolveConfig({}), DEFAULT_CONFIG);
  });

  it("merges valid values over the defaults", () => {
    const config = resolveConfig(
      parseYaml("language: pt-br\nscaffold:\n  default: static-site\n  directory: site\n"),
    );
    assert.equal(config.language, "pt-br");
    assert.equal(config.scaffold.default, "static-site");
    assert.equal(config.scaffold.directory, "site");
    assert.equal(config.commands.help, true);
  });

  it("ignores invalid values and keeps the defaults", () => {
    const config = resolveConfig({ language: "xx", scaffold: { default: "mobile", directory: "" } });
    assert.equal(config.language, "en");
    assert.equal(config.scaffold.default, "node-api");
    assert.equal(config.scaffold.directory, "askov-generated");
  });

  it("accepts disabled commands", () => {
    const config = resolveConfig({ commands: { close: false, label: false } });
    assert.equal(config.commands.close, false);
    assert.equal(config.commands.label, false);
    assert.equal(config.commands.help, true);
  });

  it("parses a triage map and lowercases its keywords", () => {
    const config = resolveConfig(
      parseYaml("triage:\n  Bug: bug\n  ERRO: bug\n  docs: documentation\n"),
    );
    assert.deepEqual(config.triage, { bug: "bug", erro: "bug", docs: "documentation" });
    assert.equal(config.commands.triage, true);
  });

  it("accepts python-api as a scaffold default", () => {
    const config = resolveConfig({ scaffold: { default: "python-api" } });
    assert.equal(config.scaffold.default, "python-api");
  });

  it("ignores an invalid triage map", () => {
    const config = resolveConfig({ triage: "not-a-map" });
    assert.deepEqual(config.triage, {});
  });
});
