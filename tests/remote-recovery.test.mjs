import test from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { setImmediate as tick } from "node:timers/promises";
import { remoteRecovery } from "../desktop/remote-recovery.mjs";
import { setup, pairable } from "./remote-fixture.mjs";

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
