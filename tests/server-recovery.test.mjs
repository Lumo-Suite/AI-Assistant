import test from "node:test";
import assert from "node:assert/strict";
import { fork } from "node:child_process";
import { once } from "node:events";
import { createInterface } from "node:readline/promises";
import { PassThrough } from "node:stream";
import { randomBytes } from "node:crypto";
import { mkdtempSync, rmSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { setImmediate as tick } from "node:timers/promises";
import { serveProject } from "../desktop/project-server.mjs";
import { serverRecovery } from "../desktop/server-recovery.mjs";
import { request } from "node:https";

test(
  "isolated project recovery after process loss requires fresh pairing and approval",
  { timeout: 30000 },
  async (t) => {
    const root = mkdtempSync(join(tmpdir(), "server-qa-"));
    const dir = mkdtempSync(join(tmpdir(), "server-queue-"));
    const key = randomBytes(32).toString("base64");
    const child = fork(new URL("./server-crash-fixture.mjs", import.meta.url));
    t.after(() => {
      if (child.exitCode === null && !child.signalCode) child.kill();
      rmSync(root, { recursive: true, force: true });
      rmSync(dir, { recursive: true, force: true });
    });
    const ready = once(child, "message");
    child.send({ root, dir, key });
    const [{ review }] = await ready;
    assert.throws(() => serverRecovery(root, key, dir), /独占/);
    const exited = once(child, "exit");
    child.kill("SIGKILL");
    await exited;
    for (const file of readdirSync(dir)) {
      const stored = readFileSync(join(dir, file)).toString();
      assert.doesNotMatch(stored, /pending approval|queued only|private diff/);
      assert.equal(stored.includes(review), false);
    }
    assert.throws(() => serverRecovery(root, "bad", dir), /32 字节/);
    const wrong = serverRecovery(root, randomBytes(32).toString("base64"), dir);
    assert.throws(() => wrong.load(), /无法解密/);
    wrong.close();
    const separate = serverRecovery(root + "-other", key, dir);
    assert.deepEqual(separate.load(), []);
    separate.close();
    const recovery = serverRecovery(root, key, dir);
    assert.deepEqual(
      recovery.load().map((j) => [j.text, !!j.started]),
      [
        ["pending approval", true],
        ["queued only", false],
      ],
    );
    let allow = true,
      code;
    const logs = [],
      calls = [];
    async function start(recovery) {
      const input = new PassThrough();
      const output = new PassThrough();
      const terminal = createInterface({ input, output, terminal: false });
      t.after(() => terminal.close());
      output.on("data", (chunk) => {
        const token = chunk.toString().match(/\d{6}/)?.[0];
        if (token)
          queueMicrotask(() => input.write((allow ? token : "") + "\n"));
      });
      const server = await serveProject(
        {
          root,
          host: "127.0.0.1",
          profile: { model: "example" },
          recovery,
          run: async ({ text, review }) => {
            calls.push(text);
            await review("file.txt", "new review");
            return "done";
          },
        },
        terminal,
        (s) => logs.push(s),
        async (link) => {
          code = new URL(link).hash.slice(1).split(".")[0];
          return "test";
        },
      );
      return { server, terminal, input };
    }
    const { server, terminal, input } = await start(recovery);
    input.write("resume 1\n");
    await tick();
    assert.match(logs.at(-1), /先重新配对/);
    assert.deepEqual(calls, []);
    const pair = (server) =>
      new Promise((resolve, reject) => {
        const req = request(
          server.origin + "/pair",
          {
            method: "POST",
            rejectUnauthorized: false,
            agent: false,
            headers: {
              origin: server.origin,
              "content-type": "application/json",
            },
          },
          (res) => {
            res.resume();
            res.on("end", () =>
              res.statusCode === 200 ? resolve() : reject(Error("Not paired")),
            );
          },
        );
        req.on("error", reject);
        req.end(JSON.stringify({ code }));
      });
    await pair(server);
    assert.match(logs.at(-1), /原排队任务/);
    assert.deepEqual(calls, []);
    allow = false;
    input.write("resume 1\n");
    await tick();
    assert.deepEqual(calls, []);
    assert.equal(recovery.load().length, 2);
    allow = true;
    input.write("discard 2\n");
    await tick();
    assert.equal(recovery.load().length, 1);
    input.write("resume 1\n");
    await tick();
    assert.deepEqual(calls, ["pending approval"]);
    assert.notEqual(server.snapshot().review.id, review);
    assert.throws(() => server.decide(review, true), /失效/);
    terminal.close();
    await tick();
    const reopened = serverRecovery(root, key, dir);
    assert.equal(reopened.load().length, 1);
    const again = await start(reopened);
    await pair(again.server);
    again.input.write("resume 1\n");
    await tick();
    again.server.decide(again.server.snapshot().review.id, true);
    await tick();
    assert.equal(again.server.snapshot().status, "已完成");
    assert.deepEqual(reopened.load(), []);
    again.terminal.close();
    const clean = serverRecovery(root, key, dir);
    assert.deepEqual(clean.load(), []);
    clean.close();
  },
);
