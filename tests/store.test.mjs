import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { openStore } from "../desktop/store.mjs";

test("missed runs coalesce, task recovery and document removal", (t) => {
  const home = mkdtempSync(tmpdir() + "/assistant-");
  let store = openStore(home);
  t.after(() => {
    store.close();
    rmSync(home, { recursive: true, force: true });
  });
  const now = Date.now();
  store.schedule({
    text: "日报",
    time: now - 5 * 86400000,
    repeat: "daily",
    auto: true,
  });
  store.schedule({ text: "提醒", time: now, repeat: "once" });
  const tasks = store.due(now);
  assert.equal(tasks.length, 2);
  assert.equal(store.due(now).length, 0);
  store.put("task", { ...tasks[0], status: "执行中" });
  const doc = store.index("合同.md", "交付时间为十二月");
  assert.equal(store.search("交付")[0].name, doc.name);
  store.remove(doc.id);
  assert.equal(store.search("交付").length, 0);
  store.remember("称呼：小王", "偏好", "me");
  assert.ok(store.remember("称呼：王先生", "偏好", "me").pending);
  store.close();
  store = openStore(home);
  assert.equal(store.get(tasks[0].id).status, "已暂停");
  assert.equal(store.due(now).length, 0);
});
