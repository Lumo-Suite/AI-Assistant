import test from "node:test";
import { execFileSync } from "node:child_process";
import assert from "node:assert/strict";
import {
  mkdtempSync,
  realpathSync,
  readFileSync,
  writeFileSync,
  rmSync,
  existsSync,
  mkdirSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createServer } from "node:http";
import { request } from "node:https";
import { randomUUID, createHash } from "node:crypto";
import {
  appleVersionArgs,
  buildProject,
  outputs,
} from "../desktop/build-project.mjs";
import { setImmediate as tick } from "node:timers/promises";
import { chromium } from "playwright-core";
import { startRemote } from "../desktop/remote.mjs";
import { createProject } from "../desktop/new-project.mjs";
import { verifyProject, diagnose } from "../desktop/verify.mjs";
import { projectAction, revertEdit } from "../desktop/project.mjs";
import { tableSource, exportTable } from "../desktop/web-table.mjs";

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
test("web table requires both approvals and rejects ambiguous layouts", async (t) => {
  for (const url of [
    "https://127.0.0.1/test",
    "http://example.org",
    "https://example.org:8080",
    "https://user@example.org",
    "https://example.org/?q=test",
    "https://example.local/",
  ]) {
    assert.throws(() => tableSource(url));
  }
  const root = project(t);
  const options = {
    root,
    signal: new AbortController().signal,
    approve: async () => false,
    progress: () => {},
    review: async () => false,
  };
  const job = {
    url: "https://example.org/report",
    index: 1,
    taskId: randomUUID(),
  };
  let visits = 0;
  const read = async () => {
    visits++;
    return "<table><tr><td>Report</td></tr></table>";
  };
  await assert.rejects(exportTable(options, job, read), /拒绝读取/);
  assert.equal(visits, 0);
  options.approve = async () => true;
  await assert.rejects(exportTable(options, job, read), /拒绝/);
  assert.equal(visits, 1);
  await assert.rejects(
    exportTable(
      options,
      job,
      async () => '<table><tr><td colspan="2">x</td></tr></table>',
    ),
    /规则表格/,
  );
  const path = join(root, "table-" + job.taskId + ".csv");
  assert.equal(existsSync(path), false);
  writeFileSync(path, "keep");
  await assert.rejects(exportTable(options, job, read), /已存在/);
  assert.equal(readFileSync(path, "utf8"), "keep");
});

test("phone exports a reviewed table, verifies CSV and undoes only its own file", async (t) => {
  const root = project(t);
  let pair,
    approvals = 0;
  const remote = await startRemote({
    root,
    home: root,
    host: "127.0.0.1",
    profile: {},
    changed: () => {},
    approve: async () => true,
    encode: async (url) => {
      pair = url;
      return "";
    },
    approveTable: async (url, index) => {
      approvals++;
      return url === "https://example.org/report" && index === 2;
    },
    fetchTable: async () =>
      '<table><tr><td>unused</td></tr></table><table><tr><th>商品</th><th>单价</th></tr><tr><td>A,"B"<span hidden>hidden</span></td><td> -3.50</td></tr><tr><td>=1+1</td><td>2</td></tr></table>',
  });
  t.after(() => remote.close());
  const browser = await chromium.launch({ channel: "chrome" });
  t.after(() => browser.close());
  const page = await browser.newPage({
    ignoreHTTPSErrors: true,
    viewport: { width: 320, height: 680 },
  });
  page.setDefaultTimeout(12000);
  await page.goto(pair);
  await page.getByText("网页表格转 CSV").click();
  await page.locator("#source").fill("https://example.org/report");
  await page.locator("#tableIndex").fill("2");
  await page.getByText("申请导出表格").click();
  await page.locator("#diff").waitFor();
  const file = remote.snapshot().review.path;
  assert.equal(existsSync(join(root, file)), false);
  assert.equal(approvals, 1);
  assert.ok(
    await page.evaluate(
      () => document.documentElement.scrollWidth <= innerWidth,
    ),
  );
  await page.getByText("允许本次写入").click();
  await page
    .locator("#verification")
    .filter({ hasText: "CSV 已核验" })
    .waitFor();
  const bytes = readFileSync(join(root, file));
  assert.equal(
    bytes.toString(),
    '\uFEFF"商品","单价"\r\n"A,""B""","-3.50"\r\n"\'=1+1","2"\r\n',
  );
  const state = remote.snapshot();
  assert.equal(
    state.artifacts[0].sha256,
    createHash("sha256").update(bytes).digest("hex"),
  );
  assert.equal(state.recent[0].index, 2);
  assert.deepEqual(state.recent[0].changes, [file]);
  await remote.undo(state.edits[0].id, async () => true);
  assert.equal(existsSync(join(root, file)), false);
});

test("failure guidance cites a matching line and omits speculative advice", () => {
  assert.match(
    diagnose("exit 1\nsrc/index.ts:10 error TS2345: invalid type"),
    /编译未通过.*\n日志依据 · src\/index.ts:10/,
  );
  assert.match(diagnose("Error: ENOSPC"), /空间不足/);
  assert.equal(diagnose("unknown exit code"), "");
});
test("new project preserves existing directories and builds without installing dependencies", async (t) => {
  const parent = project(t);
  await assert.rejects(createProject(parent), /已存在/);
  const root = await createProject(join(parent, "新项目"));
  assert.equal(
    execFileSync(process.execPath, ["start.js"], {
      cwd: root,
      encoding: "utf8",
    }).trim(),
    "你好，世界",
  );
  const opts = {
    root,
    signal: new AbortController().signal,
    approve: async () => true,
  };
  assert.equal((await verifyProject(opts)).ok, true);
  const result = await buildProject({ ...opts, target: "node" });
  assert.equal(result.artifacts[0].path, "dist/index.js");
  assert.equal(existsSync(join(root, ".git")), true);
  await assert.rejects(createProject(root), /已存在/);
});
test("undo checks the latest version before and after confirmation and preserves nonempty folders", async (t) => {
  const root = project(t);
  const edits = [];
  const options = {
    root,
    signal: new AbortController().signal,
    review: async () => true,
    record: (e) => edits.push(e),
    approve: async () => true,
  };
  const file = join(root, "index.js");
  await projectAction(options, {
    op: "write",
    path: "index.js",
    text: "first",
  });
  await assert.rejects(
    revertEdit({ ...options, approve: async () => false }, edits[0]),
    /取消/,
  );
  await assert.rejects(
    revertEdit(
      {
        ...options,
        approve: async () => {
          writeFileSync(file, "manual");
          return true;
        },
      },
      edits[0],
    ),
    /文件已变化/,
  );
  assert.equal(readFileSync(file, "utf8"), "manual");
  await projectAction(options, { op: "mkdir", path: "src" });
  await projectAction(options, {
    op: "write",
    path: "src/new.js",
    text: "created",
  });
  await assert.rejects(revertEdit(options, edits[1]), /非空/);
  await revertEdit(options, edits[2]);
  await revertEdit(options, edits[1]);
  assert.equal(existsSync(join(root, "src")), false);
});
test("desktop rollback requires reverse order per file and exposes no prior contents in metadata", async (t) => {
  const root = project(t);
  const remote = await startRemote({
    host: "127.0.0.1",
    root,
    home: root,
    profile: {},
    changed: () => {},
    encode: async () => "",
    run: async (ctx) =>
      projectAction(
        { ...ctx, review: async () => true },
        { op: "write", path: "index.js", text: ctx.text },
      ),
  });
  t.after(() => remote.close());
  await remote.start("first");
  await remote.start("second");
  const [last, first] = remote.snapshot().edits;
  assert.equal(JSON.stringify(first).includes("const count"), false);
  await assert.rejects(
    remote.undo(first.id, async () => true),
    /最近/,
  );
  let diff;
  await remote.undo(last.id, async (info) => {
    diff = info.diff;
    return true;
  });
  assert.match(diff, /\+first/);
  assert.equal(readFileSync(join(root, "index.js"), "utf8"), "first");
  await remote.undo(first.id, async () => true);
  assert.equal(readFileSync(join(root, "index.js"), "utf8"), "const count = 0");
  assert.equal(remote.snapshot().edits.length, 0);
});
test("Apple incremental builds require both native and Dart binaries and detect Dart-only updates", async (t) => {
  const root = project(t);
  for (const [key, base, runner, framework] of [
    [
      "macos",
      "build/macos/Build/Products/Release/Example.app/Contents/",
      "MacOS/Example",
      "Frameworks/App.framework/Versions/A/App",
    ],
    [
      "ios",
      "build/ios/iphoneos/Runner.app/",
      "Runner",
      "Frameworks/App.framework/App",
    ],
  ]) {
    for (const path of [runner, framework])
      mkdirSync(join(root, base, path, ".."), { recursive: true });
    writeFileSync(join(root, base, runner), "runner");
    assert.equal((await outputs(root, key)).size, 0);
    writeFileSync(join(root, base, framework), "first");
    const before = await outputs(root, key);
    assert.equal(before.size, 2);
    writeFileSync(join(root, base, framework), "changed");
    const after = await outputs(root, key);
    assert.equal(after.get(base + runner), before.get(base + runner));
    assert.notEqual(after.get(base + framework), before.get(base + framework));
    writeFileSync(join(root, base, runner), "");
    assert.equal((await outputs(root, key)).size, 0);
  }
});
test("Apple builds use the release components and a separate numeric build", () => {
  assert.deepEqual(appleVersionArgs('version: "1.0.0-beta.35+35" # release'), [
    "--build-name=1.0.0",
    "--build-number=35",
  ]);
  assert.deepEqual(appleVersionArgs("version: 2.4.3"), ["--build-name=2.4.3"]);
  assert.throws(() => appleVersionArgs("version: 2.4.3+invalid"), /构建号/);
});
function buildFixture(root, command = "node compile.js") {
  writeFileSync(
    join(root, "package.json"),
    JSON.stringify({ scripts: { test: "node index.js", build: command } }),
  );
  writeFileSync(
    join(root, "compile.js"),
    `const fs=require("fs");
    fs.mkdirSync("dist",{recursive:true});
    fs.writeFileSync("dist/index.html","verified artifact");`,
  );
}

test("local build requires a current approval and fresh, verifiable output", async (t) => {
  const root = project(t);
  buildFixture(root);
  const options = {
    root,
    target: "node",
    signal: new AbortController().signal,
    approve: async () => true,
  };
  await assert.rejects(
    buildProject({ ...options, approve: async () => false }),
    /拒绝/,
  );
  assert.equal(existsSync(join(root, "dist")), false);
  await assert.rejects(
    buildProject({
      ...options,
      approve: async () => {
        buildFixture(root, "node index.js");
        return true;
      },
    }),
    /清单已变化/,
  );
  await assert.rejects(buildProject({ ...options, target: "other" }), /不支持/);
  buildFixture(root);
  const result = await buildProject(options);
  assert.equal(result.ok, true);
  assert.deepEqual(result.artifacts, [
    {
      path: "dist/index.html",
      bytes: 17,
      sha256: createHash("sha256").update("verified artifact").digest("hex"),
    },
  ]);
  buildFixture(root, "node index.js");
  await assert.rejects(buildProject(options), /未找到本次更新/);
  buildFixture(root, 'node -e "process.exit(1)"');
  const failure = await buildProject(options);
  assert.equal(failure.ok, false);
  assert.deepEqual(failure.artifacts, []);
});
test(
  "paired project runs a serial queue, cancels by id and never replays requests",
  { timeout: 15000 },
  async (t) => {
    const root = project(t);
    const calls = [];
    let code, session;
    const remote = await startRemote({
      root,
      home: root,
      host: "127.0.0.1",
      profile: {},
      changed: () => {},
      approve: async () => true,
      approveTest: async () => true,
      encode: async (url) => {
        code = new URL(url).hash.slice(1).split(".")[0];
        return "";
      },
      run: async ({ text, review, progress }) => {
        calls.push(text);
        progress("working " + text);
        const approved = await review("index.js", text);
        if (!approved) throw Error("rejected");
        return "done " + text;
      },
    });
    t.after(() => remote.close());
    function post(path, body) {
      return new Promise((resolve, reject) => {
        const req = request(
          remote.origin + "/" + path,
          {
            method: "POST",
            rejectUnauthorized: false,
            agent: false,
            headers: {
              origin: remote.origin,
              "content-type": "application/json",
              ...(session ? { authorization: "Bearer " + session } : {}),
            },
          },
          (res) => {
            let data = "";
            res.setEncoding("utf8").on("data", (s) => (data += s));
            res.on("end", () => resolve([res.statusCode, JSON.parse(data)]));
          },
        );
        req.on("error", reject);
        req.end(JSON.stringify(body));
      });
    }
    const [status, pair] = await post("pair", { code });
    assert.equal(status, 200);
    session = pair.session;
    const make = (text) => ({ id: randomUUID(), text, enqueue: true });
    const a = make("first"),
      b = make("second"),
      c = make("third");
    await post("start", a);
    const approval = remote.snapshot().review;
    assert.equal((await post("start", { ...b, enqueue: false }))[0], 409);
    await post("start", b);
    await post("start", b);
    await post("start", c);
    const verification = make("");
    await post("verify", verification);
    assert.deepEqual(
      remote.snapshot().queue.map((job) => job.taskId),
      [b.id, c.id, verification.id],
    );
    assert.deepEqual(calls, ["first"]);
    await post("cancel", { id: b.id });
    assert.equal(remote.snapshot().review.id, approval.id);
    assert.equal(remote.snapshot().recent[0].status, "已取消");
    await post("review", { id: approval.id, allow: true });
    assert.deepEqual(calls, ["first", "third"]);
    assert.equal(remote.snapshot().recent[0].result, "done first");
    assert.equal(remote.snapshot().taskId, c.id);
    await post("cancel", { id: a.id });
    assert.equal(remote.snapshot().status, "等待审批");
    assert.equal(
      (await post("review", { id: approval.id, allow: true }))[0],
      400,
    );
    await post("cancel", { id: c.id });
    for (let i = 0; i < 100 && remote.snapshot().recent.length < 4; i++)
      await new Promise((r) => setTimeout(r, 40));
    const result = remote.snapshot();
    assert.equal(result.status, "测试通过");
    assert.equal(result.recent[0].taskId, verification.id);
    assert.deepEqual(result.recent[1].steps, ["working third"]);
    assert.equal(result.recent[1].status, "已取消");
    assert.deepEqual(result.steps, []);
    await post("start", a);
    await post("start", b);
    assert.deepEqual(calls, ["first", "third"]);
    await post("start", make("last"));
    for (let i = 0; i < 10; i++) await post("start", make("waiting " + i));
    assert.equal((await post("start", make("overflow")))[0], 409);
    remote.close();
    await tick();
    assert.deepEqual(calls, ["first", "third", "last"]);
    assert.deepEqual(remote.snapshot().queue, []);
  },
);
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
    buildFixture(root);
    const notifications = [];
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
      approveBuild: async (description) =>
        description.includes("build · node compile.js"),
      onComplete: (_name, status) => notifications.push(status),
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
    await page.getByText("申请构建 · Node 项目").click();
    const digest = createHash("sha256")
      .update("verified artifact")
      .digest("hex");
    await page.locator("#verification").filter({ hasText: digest }).waitFor();
    assert.equal(
      readFileSync(join(root, "dist/index.html"), "utf8"),
      "verified artifact",
    );
    assert.deepEqual(notifications, ["已完成", "测试通过", "构建通过"]);
    assert.ok(
      await page.evaluate(
        () => document.documentElement.scrollWidth <= innerWidth,
      ),
    );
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
