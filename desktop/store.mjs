import { DatabaseSync } from "node:sqlite";
import { randomUUID, createHash } from "node:crypto";
import { join, basename, extname } from "node:path";
import { readFile, stat } from "node:fs/promises";
import { officeText } from "./office.mjs";
import pdf from "pdf-parse/lib/pdf-parse.js";

async function pageText(page) {
  const { items } = await page.getTextContent({
    normalizeWhitespace: false,
    disableCombineTextItems: true,
  });
  let text = "",
    previous;
  for (const item of items) {
    if (!item.str) continue;
    const [, , , height, x, y] = item.transform;
    if (previous) {
      const gap = x - previous.transform[4] - previous.width;
      if (Math.abs(y - previous.transform[5]) > 0.5) text += "\n";
      else if (
        gap > Math.abs(height) * 0.15 &&
        item.dir === "ltr" &&
        previous.dir === "ltr" &&
        !/\s$/.test(text) &&
        !/^\s/.test(item.str)
      )
        text += " ";
    }
    text += item.str;
    previous = item;
  }
  return text;
}

export async function readDocument(path) {
  const type = extname(path).toLowerCase();
  if ((await stat(path)).size > 25 * 1024 * 1024) throw Error("文件超过 25 MB");
  const buffer = await readFile(path);
  if ([".xlsx", ".pptx", ".docx"].includes(type))
    return officeText(buffer, type);
  if (type === ".pdf")
    return (await pdf(buffer, { pagerender: pageText })).text;
  if ([".txt", ".md", ".csv", ".json"].includes(type))
    return buffer.toString("utf8");
  throw Error("请选择 PDF、DOCX、XLSX、PPTX、Markdown、CSV、JSON 或 TXT 文件");
}
export function advance(time, repeat, now) {
  if (repeat === "once") return null;
  const date = new Date(time);
  const days = repeat === "weekly" ? 7 : 1;
  do {
    date.setDate(date.getDate() + days);
  } while (+date <= now);
  return +date;
}
export function openStore(home, storage) {
  const db = new DatabaseSync(join(home, "assistant.sqlite"));
  db.exec(`
 PRAGMA journal_mode=WAL;
 PRAGMA foreign_keys=ON;
 CREATE TABLE IF NOT EXISTS items(id TEXT PRIMARY KEY,kind TEXT,data TEXT,updated INTEGER);
 CREATE INDEX IF NOT EXISTS items_by_kind ON items(kind,updated);
 CREATE INDEX IF NOT EXISTS tasks_by_status ON items(json_extract(data,'$.status'),updated) WHERE kind='task';
 CREATE INDEX IF NOT EXISTS active_schedules ON items(json_extract(data,'$.time')) WHERE kind='schedule' AND json_extract(data,'$.enabled')=1 AND json_extract(data,'$.done') IS NOT 1;
 CREATE VIRTUAL TABLE IF NOT EXISTS chunks USING fts5(doc UNINDEXED,part UNINDEXED,body,tokenize='trigram');
 CREATE TABLE IF NOT EXISTS originals(doc TEXT PRIMARY KEY REFERENCES items(id) ON DELETE CASCADE, encrypted BLOB NOT NULL);
 `);
  const get = (id) =>
    JSON.parse(
      db.prepare("SELECT data FROM items WHERE id=?").get(id)?.data || "null",
    );
  function list(kind) {
    return db
      .prepare(
        "SELECT data FROM items WHERE kind=? ORDER BY updated DESC,rowid DESC",
      )
      .all(kind)
      .map((row) => JSON.parse(row.data));
  }
  function put(kind, data) {
    const item = { id: randomUUID(), ...data, kind };
    if (get(item.id) && get(item.id).kind !== kind) throw Error("记录类型冲突");
    // Replacing a document row would cascade-delete its encrypted body.
    db.prepare(
      kind === "doc"
        ? "INSERT INTO items VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET data=excluded.data,updated=excluded.updated"
        : "INSERT OR REPLACE INTO items VALUES(?,?,?,?)",
    ).run(item.id, kind, JSON.stringify(item), Date.now());
    return item;
  }
  function transaction(fn) {
    db.exec("BEGIN IMMEDIATE");
    try {
      const result = fn();
      db.exec("COMMIT");
      return result;
    } catch (error) {
      db.exec("ROLLBACK");
      throw error;
    }
  }
  function discardReminder(id) {
    if (get(id)?.kind === "schedule")
      db.prepare("DELETE FROM items WHERE id=?").run(id);
  }
  function remove(id) {
    transaction(() => {
      const item = get(id);
      if (["trip", "vacation", "follow"].includes(item?.kind) && item.reminder)
        discardReminder(item.reminder);
      if (item?.kind === "doc")
        db.prepare("DELETE FROM chunks WHERE doc=?").run(id);
      db.prepare("DELETE FROM items WHERE id=?").run(id);
    });
  }
  function remember(text, category, source, pending = false, id) {
    text = text.trim();
    if (!text) throw Error("请输入记忆内容");
    const same = list("memory").find((m) => m.id !== id && m.text === text);
    if (same) return same;
    const key = text.split(/[：:]/)[0];
    const conflict = list("memory").find(
      (m) =>
        m.id !== id &&
        !m.pending &&
        key !== text &&
        m.text.startsWith(key + "："),
    );
    return put("memory", {
      ...(id ? { id } : {}),
      text,
      source,
      pending: pending || !!conflict,
      category,
      conflict: conflict?.id,
    });
  }
  const digest = (text) => createHash("sha256").update(text).digest("hex");
  function seal(doc, text) {
    if (!storage?.isEncryptionAvailable()) throw Error("系统钥匙串不可用");
    if (text.length !== doc.size || digest(text) !== doc.hash)
      throw Error("文档完整性校验失败");
    const bytes = storage.encryptString(text);
    if (storage.decryptString(bytes) !== text) throw Error("文档加密校验失败");
    db.prepare("INSERT INTO originals VALUES(?,?)").run(doc.id, bytes);
  }
  function migrate(doc, text, category = "文档") {
    if (text === undefined) {
      const rows = db
        .prepare("SELECT body FROM chunks WHERE doc=? ORDER BY part")
        .all(doc.id);
      // The old index stored 950-character slices at 850-character intervals.
      text = rows.map(({ body }, i) => (i ? body.slice(100) : body)).join("");
    }
    return transaction(() => {
      seal(doc, text);
      db.prepare("DELETE FROM chunks WHERE doc=?").run(doc.id);
      return put("doc", {
        ...doc,
        allowed: false,
        archived: false,
        category,
        revision: randomUUID(),
      });
    });
  }
  if (storage)
    for (const doc of list("doc").filter((d) => !d.revision)) {
      try {
        migrate(doc);
      } catch {
        /* Leave the original chunks intact and excluded from search. */
      }
    }
  function document(id, revision) {
    const doc = get(id);
    if (doc?.kind !== "doc" || doc.revision !== revision)
      throw Error("文档已变化，请重新打开");
    return doc;
  }
  function preview(id, revision) {
    const doc = document(id, revision);
    if (!doc.revision)
      throw Error("旧文档未通过迁移，请检查钥匙串并重启，或重新导入原件");
    const row = db
      .prepare("SELECT encrypted FROM originals WHERE doc=?")
      .get(id);
    if (!row || !storage?.isEncryptionAvailable())
      throw Error("文档或系统钥匙串不可用");
    const text = storage.decryptString(Buffer.from(row.encrypted));
    if (digest(text) !== doc.hash) throw Error("文档完整性校验失败");
    return text;
  }
  function index(name, content, category = "文档") {
    const text = content.trim();
    if (!text) throw Error("未识别到文字");
    const hash = digest(text);
    const existing = list("doc").find((d) => d.hash === hash);
    if (existing) {
      if (existing.revision) return { ...existing, duplicate: true };
      return migrate(existing, text, category);
    }
    return transaction(() => {
      const doc = put("doc", {
        name,
        size: text.length,
        hash,
        category,
        allowed: false,
        archived: false,
        revision: randomUUID(),
      });
      seal(doc, text);
      return doc;
    });
  }
  function changeDocument({ id, revision, action, name, category }) {
    const doc = document(id, revision);
    if (!doc.revision) throw Error("旧文档尚未完成迁移");
    return transaction(() => {
      if (action === "edit") {
        if (
          !name?.trim() ||
          name.length > 255 ||
          !category?.trim() ||
          category.length > 32
        )
          throw Error("请核对文档名和分类");
        doc.name = name.trim();
        doc.category = category.trim();
      } else if (action === "allow" && !doc.archived) {
        const text = preview(id, revision);
        db.prepare("DELETE FROM chunks WHERE doc=?").run(id);
        const insert = db.prepare("INSERT INTO chunks VALUES(?,?,?)");
        for (let i = 0; i < text.length; i += 850)
          insert.run(id, i / 850 + 1, text.slice(i, i + 950));
        doc.allowed = true;
      } else if (["deny", "archive", "restore"].includes(action)) {
        doc.allowed = false;
        if (action !== "deny") doc.archived = action === "archive";
        db.prepare("DELETE FROM chunks WHERE doc=?").run(id);
      } else throw Error("文档操作无效");
      return put("doc", { ...doc, revision: randomUUID() });
    });
  }
  const searchable =
    "doc IN (SELECT id FROM items WHERE kind='doc' AND json_extract(data,'$.allowed')=1 AND json_extract(data,'$.archived')=0)";
  function search(query) {
    if (get("prefs")?.disabled?.includes("knowledge")) return [];
    const terms = [
      ...new Intl.Segmenter("zh", { granularity: "word" }).segment(query),
    ]
      .filter((x) => x.isWordLike && x.segment.length > 1)
      .map((x) => x.segment)
      .slice(0, 12);
    if (!terms.length) terms.push(query.trim());
    const rows = [];
    for (const term of terms.filter(Boolean)) {
      const result =
        term.length >= 3
          ? db
              .prepare(
                "SELECT doc,part,body FROM chunks WHERE chunks MATCH ? AND " +
                  searchable +
                  " ORDER BY rank LIMIT 5",
              )
              .all('"' + term.replaceAll('"', '""') + '"')
          : db
              .prepare(
                "SELECT doc,part,body FROM chunks WHERE instr(body,?) AND " +
                  searchable +
                  " LIMIT 5",
              )
              .all(term);
      for (const row of result) {
        const hit = rows.find((x) => x.doc === row.doc && x.part === row.part);
        if (hit) hit.score++;
        else rows.push({ ...row, score: 1, name: get(row.doc).name });
      }
    }
    return rows.sort((a, b) => b.score - a.score).slice(0, 5);
  }
  function schedule(data) {
    if (
      !data.text?.trim() ||
      !Number.isFinite(data.time) ||
      !Number.isFinite(+new Date(data.time)) ||
      !["once", "daily", "weekly"].includes(data.repeat)
    )
      throw Error("提醒内容或日期无效");
    const previous = data.id ? get(data.id) : null;
    if (data.id && previous?.kind !== "schedule") throw Error("原计划已删除");
    if (previous && data.originalTime !== previous.time)
      throw Error("计划已更新，请重新打开");
    const text = data.text.trim();
    const duplicate = list("schedule").find(
      (e) =>
        e.id !== data.id &&
        !e.done &&
        (e.source || "") === (previous?.source || data.source || "") &&
        e.text === text &&
        e.time === data.time &&
        e.repeat === data.repeat &&
        e.auto === !!data.auto,
    );
    if (duplicate) throw Error("相同的安排已存在");
    return put("schedule", {
      ...previous,
      text,
      time: data.time,
      repeat: data.repeat,
      auto: !!data.auto,
      source: previous?.source || data.source,
      enabled: true,
      done: false,
    });
  }
  function setDeadline({ id, time, originalTime }, now = Date.now()) {
    return transaction(() => {
      const follow = get(id);
      if (follow?.kind !== "follow") throw Error("邮件跟进已结束");
      const current = follow.reminder ? get(follow.reminder) : null;
      if (current?.time !== originalTime) throw Error("期限已变化，请刷新");
      if (time === null) {
        discardReminder(follow.reminder || "");
        return put("follow", { ...follow, reminder: undefined });
      }
      if (!Number.isFinite(time) || time <= now)
        throw Error("请设置未来的时间");
      const entry = schedule({
        id: current?.id,
        originalTime,
        source: follow.source,
        text: "邮件跟进 · " + follow.subject + "（" + follow.sender + "）",
        time,
        repeat: "once",
      });
      return put("follow", { ...follow, reminder: entry.id });
    });
  }
  // Each fired occurrence can be completed or deferred independently of the series.
  function occurrence(entry, now) {
    const next = advance(entry.time, entry.repeat, now);
    if (next === null || entry.auto) {
      return put("schedule", {
        ...entry,
        time: next ?? entry.time,
        enabled: !!next,
      });
    }
    put("schedule", { ...entry, time: next });
    const fired = new Date(next);
    fired.setDate(fired.getDate() - (entry.repeat === "weekly" ? 7 : 1));
    return put("schedule", {
      text: entry.text,
      source: entry.source,
      series: entry.id,
      auto: false,
      repeat: "once",
      time: +fired,
      enabled: false,
      done: false,
    });
  }
  function followUp(data, action, now = Date.now()) {
    return transaction(() => {
      const entry = get(data.id);
      if (
        !entry ||
        entry.kind !== "schedule" ||
        entry.auto ||
        entry.time !== data.time ||
        entry.done !== data.done
      )
        throw Error("提醒已更新，请重新选择");
      const current =
        entry.repeat === "once" ? entry : occurrence(entry, entry.time);
      if (action === "later") {
        if (!Number.isFinite(data.until) || data.until <= now)
          throw Error("请设置未来的时间");
        return put("schedule", {
          ...current,
          time: data.until,
          done: false,
          enabled: true,
        });
      }
      if (current.source?.startsWith("mail/") && !current.done) {
        const id = "follow:" + current.source;
        if (get(id)?.reminder === current.id)
          db.prepare("DELETE FROM items WHERE id=?").run(id);
      }
      return put("schedule", {
        ...current,
        done: !current.done,
        enabled: current.done && current.time > now,
      });
    });
  }
  const queued = db.prepare(
    "SELECT data FROM items WHERE kind='task' AND json_extract(data,'$.status')='等待执行' ORDER BY updated,rowid LIMIT 1",
  );
  function nextTask() {
    const row = queued.get();
    return row ? JSON.parse(row.data) : null;
  }
  const scheduled = db.prepare(
    "SELECT data FROM items WHERE kind='schedule' AND json_extract(data,'$.enabled')=1 AND json_extract(data,'$.done') IS NOT 1 AND json_extract(data,'$.time')<=? ORDER BY json_extract(data,'$.time'),rowid",
  );
  function due(now) {
    const rows = scheduled.all(now);
    if (!rows.length) return [];
    return transaction(() => {
      const tasks = [];
      for (const row of rows) {
        const entry = JSON.parse(row.data);
        const current = occurrence(entry, now);
        tasks.push(
          put("task", {
            text: entry.text,
            created: now,
            status: entry.auto ? "等待执行" : "已完成",
            type: entry.auto ? "brief" : "reminder",
            schedule: current.id,
            steps: [],
          }),
        );
      }
      return tasks;
    });
  }
  for (const row of db
    .prepare(
      "SELECT data FROM items WHERE kind='task' AND json_extract(data,'$.status') IN ('执行中','等待授权')",
    )
    .all()) {
    const task = JSON.parse(row.data);
    put("task", {
      ...task,
      status: "已暂停",
      error: "上次运行中断，请核对已执行的操作后重试。",
    });
  }
  return {
    get,
    put,
    list,
    remove,
    remember,
    index,
    preview,
    changeDocument,
    search,
    schedule,
    followUp,
    setDeadline,
    nextTask,
    discardReminder,
    due,
    transaction,
    async importFile(path) {
      return index(basename(path), await readDocument(path));
    },
    close: () => db.close(),
  };
}
