import test from "node:test";
import assert from "node:assert/strict";
import {
  mkdtempSync,
  rmSync,
  symlinkSync,
  readFileSync,
  realpathSync,
  existsSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createServer } from "node:http";
import { taskTools } from "../desktop/tools.mjs";

test("file scope, overwrite refusal and cancellation", async (t) => {
  const root = realpathSync(mkdtempSync(join(tmpdir(), "assistant-files-")));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  symlinkSync(tmpdir(), join(root, "outside"));
  const controller = new AbortController();
  const tools = taskTools({
    signal: controller.signal,
    selectFolder: async () => root,
    approve: async (scope) => scope !== "覆盖已有文件",
  });
  const write = (path) =>
    tools.invoke("files", { op: "write", path, text: "hello" });
  await assert.rejects(write("../bad.txt"));
  await assert.rejects(write("outside/test.txt"));
  await write("a.md");
  await assert.rejects(write("a.md"));
  assert.equal(readFileSync(join(root, "a.md"), "utf8"), "hello");
  controller.abort();
  await assert.rejects(write("b.md"));
});
test(
  "authorized browser operations in an isolated Chrome profile",
  { skip: !existsSync("/Applications/Google Chrome.app") },
  async (t) => {
    const server = createServer((req, res) => {
      res.setHeader("content-type", "text/html");
      res.end(
        '<input name="name"><button onclick="this.textContent=document.querySelector(\'input\').value">OK</button>',
      );
    });
    await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
    const approvals = [];
    const tools = taskTools({
      signal: new AbortController().signal,
      approve: async (scope) => {
        approvals.push(scope);
        return true;
      },
    });
    t.after(async () => {
      await tools.close();
      server.close();
    });
    const web = (data) => tools.invoke("web", data);
    await web({ op: "open", url: "http://127.0.0.1:" + server.address().port });
    await web({ op: "fill", selector: "input", text: "Assistant test" });
    assert.match(
      (await web({ op: "click", selector: "button" })).text,
      /Assistant test/,
    );
    assert.equal(approvals.length, 3);
  },
);
