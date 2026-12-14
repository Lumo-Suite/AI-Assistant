import test from "node:test";
import assert from "node:assert/strict";
import {
  mkdtempSync,
  realpathSync,
  readFileSync,
  writeFileSync,
  rmSync,
  existsSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createServer } from "node:http";
import { chromium } from "playwright-core";
import { startRemote } from "../desktop/remote.mjs";
import { verifyProject } from "../desktop/verify.mjs";
import { projectAction } from "../desktop/project.mjs";

function project(t) {
  const root = realpathSync(mkdtempSync(join(tmpdir(), "assistant-project-")));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  writeFileSync(join(root, "index.js"), "const count = 0");
  writeFileSync(
    join(root, "package.json"),
    JSON.stringify({ name: "fixture", scripts: { test: "node index.js" } }),
  );
  return root;
}
test("concurrent manual edits are preserved while a change is pending", async (t) => {
  const root = project(t);
  const path = join(root, "index.js");
  const task = { op: "write", path: "index.js", text: "AI edit" };
  const context = {
    root,
    signal: new AbortController().signal,
    review: async () => {
      writeFileSync(path, "manual");
      return true;
    },
  };
  await assert.rejects(projectAction(context, task), /原文件已变化/);
  assert.equal(readFileSync(path, "utf8"), "manual");
  await assert.rejects(
    projectAction({ ...context, review: async () => false }, task),
    /拒绝/,
  );
});
test("project verification checks approval, script revision, nonzero results and timeout", async (t) => {
  const root = project(t);
  const context = { root, signal: new AbortController().signal };
  await assert.rejects(
    verifyProject({ ...context, approve: async () => false }),
    /拒绝/,
  );
  const script = (command) =>
    writeFileSync(
      join(root, "package.json"),
      JSON.stringify({ scripts: { test: command } }),
    );
  await assert.rejects(
    verifyProject({
      ...context,
      approve: async () => {
        script('node -e "process.exit(2)"');
        return true;
      },
    }),
    /变化/,
  );
  const failure = await verifyProject({
    ...context,
    approve: async () => true,
  });
  assert.equal(failure.ok, false);
  script('node -e "setTimeout(()=>{},5000)"');
  await assert.rejects(
    verifyProject({ ...context, approve: async () => true, timeout: 150 }),
    /超时/,
  );
});
test(
  "paired mobile viewport submits a DSH coding task and reviews a real change",
  { skip: !existsSync("/Applications/Google Chrome.app"), timeout: 50000 },
  async (t) => {
    const root = project(t);
    const model = createServer(async (req, res) => {
      let incoming = "";
      for await (const chunk of req) incoming += chunk;
      const completed = JSON.parse(incoming).messages.some(
        (m) => m.role === "tool",
      );
      const input = JSON.stringify({
        op: "write",
        path: "index.js",
        text: "const count = 1",
      });
      const delta = completed
        ? { content: "改动已保存" }
        : {
            tool_calls: [
              {
                index: 0,
                id: "edit1",
                type: "function",
                function: {
                  name: "project",
                  arguments: JSON.stringify({ input }),
                },
              },
            ],
          };
      res.writeHead(200, { "content-type": "text/event-stream" });
      res.end(
        "data: " +
          JSON.stringify({
            choices: [
              { delta, finish_reason: completed ? "stop" : "tool_calls" },
            ],
          }) +
          "\n\ndata: [DONE]\n\n",
      );
    });
    await new Promise((resolve) => model.listen(0, "127.0.0.1", resolve));
    t.after(() => model.close());
    let pairing;
    const remote = await startRemote({
      host: "127.0.0.1",
      root,
      home: root,
      profile: {
        model: "demo",
        url: "http://127.0.0.1:" + model.address().port,
      },
      encode: async (url) => {
        pairing = url;
        return "";
      },
      approve: async () => true,
      approveTest: async (description) =>
        description.includes("test · node index.js"),
      changed: () => {},
    });
    t.after(() => remote.close());
    const browser = await chromium.launch({ channel: "chrome" });
    t.after(() => browser.close());
    const page = await browser.newPage({
      ignoreHTTPSErrors: true,
      viewport: { width: 390, height: 844 },
    });
    page.setDefaultTimeout(12000);
    await page.goto(pairing);
    await page.locator("#text").fill("将 count 改为 1");
    await page.getByText("提交任务").click();
    await page.locator("#diff").waitFor();
    const file = join(root, "index.js");
    assert.equal(readFileSync(file, "utf8"), "const count = 0");
    assert.match(await page.locator("#diff").textContent(), /count = 1/);
    assert.ok(
      await page.evaluate(
        () => document.documentElement.scrollWidth <= innerWidth,
      ),
    );
    await page.screenshot({ path: join(tmpdir(), "assistant-phone.png") });
    await page.context().setOffline(true);
    await page.getByText("网络中断，正在重连").waitFor();
    await page.context().setOffline(false);
    await page.getByText("等待审批", { exact: true }).waitFor();
    await page.getByText("允许本次写入").click();
    await page.getByText("已完成", { exact: true }).waitFor();
    assert.equal(readFileSync(file, "utf8"), "const count = 1");
    await page.getByText("已写入 · index.js").waitFor();
    await page.getByText("运行项目测试").click();
    await page
      .locator("#verification")
      .filter({ hasText: "测试通过" })
      .waitFor();
    await page.locator("#text").fill("下一轮草稿");
    await page.reload();
    await page.locator("#text").waitFor();
    assert.equal(await page.locator("#text").inputValue(), "下一轮草稿");
    remote.close();
    await page.waitForFunction(() =>
      document.querySelector("#status").textContent.includes("网络中断"),
    );
  },
);
