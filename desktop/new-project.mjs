import { mkdir, realpath, writeFile } from "node:fs/promises";
import { basename, dirname, join } from "node:path";
import { execFile } from "node:child_process";
import { promisify } from "node:util";

export async function createProject(folder) {
  const name = basename(folder);
  if (!name || name.startsWith(".") || name.trim() !== name)
    throw Error("请选择新项目目录");
  const root = join(await realpath(dirname(folder)), name);
  try {
    await mkdir(root, { mode: 0o700 });
  } catch (e) {
    if (e.code === "EEXIST") throw Error("目录已存在，请选择新名称");
    throw e;
  }
  const files = {
    "package.json":
      JSON.stringify(
        {
          name: "assistant-project",
          private: true,
          type: "module",
          scripts: {
            start: "node start.js",
            test: "node --test",
            build: "node build.js",
          },
        },
        null,
        2,
      ) + "\n",
    "start.js":
      'import { greeting } from "./index.js";\nconsole.log(greeting(process.argv[2] || "世界"));\n',
    "index.js":
      'export function greeting(name) {\n  return "你好，" + name;\n}\n',
    "index.test.js":
      'import { test } from "node:test";\nimport assert from "node:assert/strict";\nimport { greeting } from "./index.js";\n\ntest("欢迎语", () => assert.equal(greeting("世界"), "你好，世界"));\n',
    "build.js":
      'import { mkdir, copyFile } from "node:fs/promises";\nawait mkdir("dist", { recursive: true });\nawait copyFile("index.js", "dist/index.js");\n',
    ".gitignore": "node_modules/\ndist/\n.env\n",
  };
  for (const [path, content] of Object.entries(files))
    await writeFile(join(root, path), content, { flag: "wx" });
  await promisify(execFile)(process.platform === "win32" ? "git.exe" : "git", [
    "init",
    "--quiet",
    "--initial-branch=main",
    root,
  ]);
  return root;
}
