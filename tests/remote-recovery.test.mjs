import test from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { request } from "node:https";
import { setImmediate as tick } from "node:timers/promises";
import { openStore } from "../desktop/store.mjs";
import { startRemote } from "../desktop/remote.mjs";
import { remoteRecovery } from "../desktop/remote-recovery.mjs";

function setup(t) {
  const root = mkdtempSync(join(tmpdir(), "assistant-recovery-"));
  let db = openStore(root);
  t.after(() => {
    db.close();
    rmSync(root, { recursive: true, force: true });
  });
  // Opaque test handles stand in for the OS keychain.
  const handles = new Map();
  const secure = {
    available: true,
    isEncryptionAvailable() {
      return this.available;
    },
    encryptString(value) {
      const id = randomUUID();
      handles.set(id, value);
      return Buffer.from(id);
    },
    decryptString(payload) {
      return handles.get(payload.toString());
    },
  };
  return {
    root,
    secure,
    db,
    journal: () => remoteRecovery(db, secure, root),
    reopen() {
      db.close();
      db = openStore(root);
    },
  };
}

async function pairable(t, fixture, calls) {
  let code, session;
  const remote = await startRemote({
    root: fixture.root,
    home: fixture.root,
    host: "127.0.0.1",
    profile: {},
    changed: () => {},
    approve: async () => true,
    recovery: fixture.journal(),
    encode: async (url) => {
      code = new URL(url).hash.slice(1).split(".")[0];
      return "";
    },
    run: async ({ text, review }) => {
      calls.push(text);
      if (!(await review("index.js", "private diff"))) throw Error("rejected");
      return "done";
    },
  });
  t.after(() => remote.close());
  function post(path, body = {}) {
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
          let raw = "";
          res.setEncoding("utf8").on("data", (s) => (raw += s));
          res.on("end", () => resolve([res.statusCode, JSON.parse(raw)]));
        },
      );
      req.on("error", reject);
      req.end(JSON.stringify(body));
    });
  }
  return {
    remote,
    post,
    async pair() {
      const [status, data] = await post("pair", { code });
      assert.equal(status, 200);
      session = data.session;
    },
  };
}

test("reopening a project holds queued and interrupted work for fresh desktop approval", async (t) => {
  const f = setup(t),
    calls = [];
  const a = await pairable(t, f, calls);
  await a.pair();
  const job = { id: randomUUID(), text: "sensitive task" };
  const queued = { id: randomUUID(), text: "queued only", enqueue: true };
  const removed = { id: randomUUID(), text: "cancel me", enqueue: true };
  for (const body of [job, queued, removed])
    assert.equal((await a.post("start", body))[0], 200);
  await a.post("cancel", { id: removed.id });
  const old = a.remote.snapshot().review;
  assert.ok(old);
  const saved = f.journal().load();
  assert.deepEqual(
    saved.map((j) => j.taskId),
    [job.id, queued.id],
  );
  assert.equal(saved[0].started, true);
  assert.ok(!saved[1].started);
  assert.doesNotMatch(JSON.stringify(saved), /private diff|session|approval/);
  assert.doesNotMatch(
    JSON.stringify(f.db.list("remote-pending")),
    /sensitive task|queued only/,
  );
  assert.deepEqual(
    remoteRecovery(f.db, f.secure, f.root + "-other").load(),
    [],
  );
  a.remote.close({ preserve: true });
  await tick();
  f.reopen();
  const b = await pairable(t, f, calls);
  assert.deepEqual(b.remote.snapshot().deferred, saved);
  assert.throws(() => b.remote.recover(job.id, false), /配对/);
  await b.pair();
  const [, state] = await b.post("status");
  assert.doesNotMatch(
    JSON.stringify(state),
    /sensitive task|queued only|deferred/,
  );
  await b.post("start", job);
  assert.deepEqual(calls, [job.text]);
  b.remote.recover(job.id, false);
  assert.deepEqual(calls, [job.text, job.text]);
  assert.throws(() => b.remote.recover(queued.id, false), /当前任务/);
  assert.notEqual(old.id, b.remote.snapshot().review.id);
  assert.throws(() => b.remote.decide(old.id, true), /失效/);
  b.remote.recover(queued.id, true);
  b.remote.decide(b.remote.snapshot().review.id, true);
  await tick();
  assert.deepEqual(f.journal().load(), []);
  assert.equal(b.remote.snapshot().recent[0].status, "已完成");
});

test("checkpoint failure rejects a submission, retry runs once and explicit stop cancels recovery", async (t) => {
  const f = setup(t),
    calls = [];
  const a = await pairable(t, f, calls);
  await a.pair();
  const job = { id: randomUUID(), text: "check" };
  f.secure.available = false;
  assert.equal((await a.post("start", job))[0], 409);
  assert.equal(calls.length, 0);
  assert.ok(a.remote.snapshot().recoveryError);
  f.secure.available = true;
  assert.equal((await a.post("start", job))[0], 200);
  assert.equal(calls.length, 1);
  f.secure.available = false;
  assert.throws(() => f.journal().load(), /保留/);
  f.secure.available = true;
  assert.equal(f.journal().load().length, 1);
  a.remote.close();
  await tick();
  assert.deepEqual(f.journal().load(), []);
});
