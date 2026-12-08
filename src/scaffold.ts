import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import type { ScaffoldType } from "./config.js";

export interface GeneratedFile {
  path: string;
  content: string;
}

const templatesDir = join(dirname(fileURLToPath(import.meta.url)), "templates");

function renderTemplate(file: string, name: string): string {
  const template = readFileSync(join(templatesDir, file), "utf-8");
  return template.replaceAll("{{NAME}}", name);
}

/**
 * Generate the files for a scaffold type. `name` is the project name
 * used inside the generated package.json, README and HTML title.
 * No file is written to disk here; the caller decides where they go.
 */
export function scaffoldFiles(type: ScaffoldType, name: string): GeneratedFile[] {
  if (type === "node-api") {
    return [
      { path: "src/index.ts", content: renderTemplate("api-index.ts.tpl", name) },
      { path: "package.json", content: renderTemplate("api-package.json.tpl", name) },
      { path: "tsconfig.json", content: renderTemplate("api-tsconfig.json.tpl", name) },
      { path: "README.md", content: renderTemplate("api-readme.md.tpl", name) },
    ];
  }
  if (type === "python-api") {
    return [
      { path: "main.py", content: renderTemplate("py-api-main.py.tpl", name) },
      { path: "README.md", content: renderTemplate("py-api-readme.md.tpl", name) },
    ];
  }
  return [
    { path: "index.html", content: renderTemplate("site-index.html.tpl", name) },
    { path: "styles.css", content: renderTemplate("site-styles.css.tpl", name) },
    { path: "README.md", content: renderTemplate("site-readme.md.tpl", name) },
  ];
}
