import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { openStore } from "../desktop/store.mjs";
import { DatabaseSync } from "node:sqlite";
import { createHash } from "node:crypto";
import { join } from "node:path";

const storage = {
  isEncryptionAvailable: () => true,
  encryptString: (text) => Buffer.from(text).reverse(),
  decryptString: (bytes) => Buffer.from(bytes).reverse().toString(),
};

test("missed runs coalesce, task recovery and document removal", (t) => {
  const home = mkdtempSync(tmpdir() + "/assistant-");
  let store = openStore(home, storage);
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
  assert.deepEqual(store.search("交付"), []);
  store.changeDocument({ ...doc, action: "allow" });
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

test("private document, grant, revoke, archive and restore preserve the original across restarts", (t) => {
  const home = mkdtempSync(tmpdir() + "/library-");
  let store = openStore(home, storage);
  const sql = new DatabaseSync(join(home, "assistant.sqlite"));
  t.after(() => {
    sql.close();
    store.close();
    rmSync(home, { recursive: true, force: true });
  });
  const count = () => sql.prepare("SELECT count(*) n FROM chunks").get().n;
  const body = "测试私密交付内容 SecretText".repeat(90);
  let doc = store.index("初稿", body);
  assert.equal(count(), 0);
  assert.equal(store.index("副本", body).id, doc.id);
  assert.equal(store.list("doc").length, 1);
  assert.equal(store.preview(doc.id, doc.revision), body);
  const change = (action, fields = {}) =>
    (doc = store.changeDocument({ ...doc, action, ...fields }));
  change("edit", { category: "合同", name: "合同甲" });
  const obsolete = doc;
  change("allow");
  assert.throws(
    () => store.changeDocument({ ...obsolete, action: "deny" }),
    /变化/,
  );
  assert.equal(store.search("SecretText")[0].name, "合同甲");
  store.put("prefs", { id: "prefs", disabled: ["knowledge"] });
  assert.deepEqual(store.search("交付"), []);
  store.put("prefs", { id: "prefs", disabled: [] });
  change("deny");
  assert.equal(count(), 0);
  sql.prepare("INSERT INTO chunks VALUES(?,?,?)").run(doc.id, 1, body);
  assert.deepEqual(store.search("交付"), []);
  assert.deepEqual(store.search("SecretText"), []);
  change("allow");
  change("archive");
  assert.equal(count(), 0);
  store.close();
  store = openStore(home, storage);
  assert.throws(() => change("allow"), /无效/);
  assert.equal(store.preview(doc.id, doc.revision), body);
  assert.equal(store.index("重复", body).archived, true);
  change("restore");
  assert.equal(doc.allowed, false);
  assert.deepEqual(store.search("交付"), []);
  assert.equal(doc.category, "合同");
  store.remove(doc.id);
  assert.equal(sql.prepare("SELECT count(*) n FROM originals").get().n, 0);
});

test("legacy index upgrade fails closed, retains broken fragments and retries when storage is ready", (t) => {
  const home = mkdtempSync(tmpdir() + "/legacy-library-");
  let store = openStore(home);
  const sql = new DatabaseSync(join(home, "assistant.sqlite"));
  t.after(() => {
    sql.close();
    store.close();
    rmSync(home, { recursive: true, force: true });
  });
  const body = "旧版资料".repeat(540);
  const original = {
    name: "旧文档",
    size: body.length,
    hash: createHash("sha256").update(body).digest("hex"),
  };
  const good = store.put("doc", original);
  const bad = store.put("doc", { ...original, hash: "invalid" });
  for (const doc of [good, bad])
    for (let i = 0; i < body.length; i += 850)
      sql
        .prepare("INSERT INTO chunks VALUES(?,?,?)")
        .run(doc.id, i / 850 + 1, body.slice(i, i + 950));
  store.close();
  store = openStore(home, { isEncryptionAvailable: () => false });
  assert.deepEqual(store.search("旧版"), []);
  assert.equal(sql.prepare("SELECT count(*) n FROM chunks").get().n, 6);
  store.close();
  store = openStore(home, storage);
  const moved = store.get(good.id);
  assert.equal(store.preview(good.id, moved.revision), body);
  assert.equal(moved.allowed, false);
  assert.equal(
    sql.prepare("SELECT count(*) n FROM chunks WHERE doc=?").get(bad.id).n,
    3,
  );
  assert.deepEqual(store.search("旧版"), []);
  assert.throws(() => store.preview(bad.id), /迁移/);
});
