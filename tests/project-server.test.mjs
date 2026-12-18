import test from "node:test";
import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import { createHash, randomUUID } from "node:crypto";
import { createServer } from "node:http";
import { request } from "node:https";
import { mkdtemp, writeFile, rm, realpath, readFile } from "node:fs/promises";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { setTimeout as wait } from "node:timers/promises";
import { serverOptions, serveProject } from "../desktop/project-server.mjs";

test("server requires a selected interface, project and secure model endpoint", async () => {
  await assert.rejects(serverOptions(".", "0.0.0.0", {}), /内网/);
  await assert.rejects(serverOptions("", "127.0.0.1", {}), /项目目录/);
  const host = "192.168.10.8";
  const config = (url, dir = ".", model = "demo") =>
    serverOptions(
      dir,
      host,
      { ASSISTANT_MODEL: model, ASSISTANT_BASE_URL: url },
      [host],
    );
  await assert.rejects(config("https://example.test", "/"), /项目目录/);
  await assert.rejects(
    config("https://example.test", ".", "bad\x1b[0m"),
    /ASSISTANT_MODEL/,
  );
  await assert.rejects(config("http://example.test"), /HTTPS/);
  await assert.rejects(config("https://example.test?test=x"), /HTTPS/);
  assert.equal(
    (await config("https://example.test/v1/")).profile.url,
    "https://example.test/v1",
  );
});

test(
  "project terminal rejects then pairs, runs DSH and approved build and revokes on close",
  { timeout: 45000 },
  async (t) => {
    const root = await realpath(await mkdtemp(join(tmpdir(), "server-test-")));
    t.after(() => rm(root, { recursive: true, force: true }));
    await writeFile(
      join(root, "package.json"),
      JSON.stringify({ scripts: { build: "node build.cjs" } }),
    );
    await writeFile(
      join(root, "build.cjs"),
      'const fs=require("node:fs");fs.mkdirSync("dist");fs.writeFileSync("dist/index.html","ok");',
    );
    let requests = 0;
    const model = createServer(async (req, res) => {
      for await (const data of req) void data;
      requests++;
      res.writeHead(200, { "content-type": "text/event-stream" });
      res.end(
        'data: {"choices":[{"delta":{"content":"ready"},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n',
      );
    });
    await new Promise((resolve) => model.listen(0, "127.0.0.1", resolve));
    t.after(() => model.close());
    const terminal = new EventEmitter();
    terminal.close = () => terminal.emit("close");
    let allow = false,
      code;
    terminal.question = async (prompt) =>
      allow ? prompt.match(/\d{6}/)[0] : "";
    const logs = [];
    const server = await serveProject(
      {
        root,
        host: "127.0.0.1",
        profile: {
          model: "example",
          url: "http://127.0.0.1:" + model.address().port,
        },
      },
      terminal,
      (s) => logs.push(s),
      async (link) => {
        code = new URL(link).hash.slice(1).split(".")[0];
        return "test";
      },
    );
    t.after(() => terminal.close());
    const home = logs[0].match(/临时会话目录 (.+)/)[1];
    t.after(() => rm(home, { recursive: true, force: true }));
    let session;
    const post = (path, input = {}) =>
      new Promise((resolve, reject) => {
        const req = request(
          server.origin + "/" + path,
          {
            method: "POST",
            rejectUnauthorized: false,
            agent: false,
            headers: {
              origin: server.origin,
              "content-type": "application/json",
              ...(session ? { authorization: "Bearer " + session } : {}),
            },
          },
          (res) => {
            let text = "";
            res.setEncoding("utf8").on("data", (s) => (text += s));
            res.on("end", () =>
              resolve({ status: res.statusCode, data: JSON.parse(text) }),
            );
          },
        );
        req.on("error", reject);
        req.end(JSON.stringify(input));
      });
    assert.equal((await post("pair", { code })).status, 403);
    allow = true;
    const pair = await post("pair", { code });
    assert.equal(pair.status, 200);
    session = pair.data.session;
    async function job(path, params) {
      const id = randomUUID();
      assert.equal((await post(path, { id, ...params })).status, 200);
      for (let i = 0; i < 200; i++) {
        const state = (await post("status")).data;
        if (state.recent.some((entry) => entry.taskId === id)) return state;
        await wait(50);
      }
      throw Error("task timeout");
    }
    const answer = await job("start", { text: "test" });
    assert.equal(answer.result, "ready");
    assert.equal(requests, 1);
    allow = false;
    const denied = await job("build", { target: "node" });
    assert.equal(denied.status, "构建失败");
    await assert.rejects(readFile(join(root, "dist/index.html")), {
      code: "ENOENT",
    });
    allow = true;
    const done = await job("build", { target: "node" });
    assert.equal(done.status, "构建通过");
    assert.equal(
      done.artifacts[0].sha256,
      createHash("sha256").update("ok").digest("hex"),
    );
    assert.ok(
      logs.every((line) => !line.includes(session) && !line.includes(code)),
    );
    terminal.close();
    await assert.rejects(post("status"), { code: "ECONNREFUSED" });
  },
);
