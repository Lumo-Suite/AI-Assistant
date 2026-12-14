import test from "node:test";
import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { openStore } from "../desktop/store.mjs";

test("upgrading a previous queue preserves tied FIFO order and only picks up due entries", (t) => {
  const home = mkdtempSync(join(tmpdir(), "assistant-queue-"));
  const db = new DatabaseSync(join(home, "assistant.sqlite"));
  db.exec(
    "CREATE TABLE items(id TEXT PRIMARY KEY,kind TEXT,data TEXT,updated INTEGER)",
  );
  const insert = db.prepare("INSERT INTO items VALUES(?,?,?,?)");
  for (const [id, status] of [
    ["c", "执行中"],
    ["z", "等待执行"],
    ["a", "等待执行"],
  ]) {
    insert.run(id, "task", JSON.stringify({ id, kind: "task", status }), 5);
  }
  insert.run(
    "reminder",
    "schedule",
    JSON.stringify({
      id: "reminder",
      kind: "schedule",
      text: "check",
      time: 50,
      enabled: true,
      repeat: "once",
    }),
    6,
  );
  db.close();
  const store = openStore(home);
  t.after(() => {
    store.close();
    rmSync(home, { recursive: true, force: true });
  });
  assert.equal(store.get("c").status, "已暂停");
  assert.equal(store.nextTask().id, "z");
  store.put("task", { ...store.nextTask(), status: "已完成" });
  assert.equal(store.nextTask().id, "a");
  assert.equal(store.due(49).length, 0);
  assert.equal(store.due(50).length, 1);
  assert.equal(store.due(51).length, 0);
});
