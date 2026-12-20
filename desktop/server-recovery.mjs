import {
  createCipheriv,
  createDecipheriv,
  createHash,
  randomBytes,
} from "node:crypto";
import { mkdirSync, realpathSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { join, sep } from "node:path";
import { DatabaseSync } from "node:sqlite";

export function serverRecovery(
  root,
  encoded,
  directory = join(homedir(), ".local", "state", "ai-assistant", "projects"),
) {
  const key = Buffer.from(encoded, "base64");
  if (key.length !== 32 || key.toString("base64") !== encoded)
    throw Error(
      "ASSISTANT_RECOVERY_KEY 需要 32 字节随机密钥的标准 Base64 编码",
    );
  mkdirSync(directory, { recursive: true, mode: 0o700 });
  const folder = realpathSync(directory);
  const info = statSync(folder);
  if (
    folder === root ||
    folder.startsWith(root + sep) ||
    (process.getuid && (info.uid !== process.getuid() || info.mode & 0o077))
  )
    throw Error("恢复目录必须位于项目外且仅限当前用户访问");
  const name = createHash("sha256").update(root).digest("hex");
  const db = new DatabaseSync(join(folder, name + ".sqlite"));
  try {
    // Hold the writer lock across commits. A process exit releases it.
    db.exec(`PRAGMA locking_mode=EXCLUSIVE;
      PRAGMA synchronous=FULL;
      BEGIN EXCLUSIVE;
      CREATE TABLE IF NOT EXISTS pending(id INTEGER PRIMARY KEY, payload BLOB NOT NULL);
      COMMIT;`);
  } catch {
    db.close();
    throw Error("无法独占恢复记录，请检查同一项目是否已启动服务及磁盘权限");
  }
  const aad = Buffer.from("assistant.project.v1\0" + root);
  return {
    load() {
      const row = db.prepare("SELECT payload FROM pending WHERE id=1").get();
      if (!row) return [];
      try {
        const data = Buffer.from(row.payload);
        const cipher = createDecipheriv(
          "aes-256-gcm",
          key,
          data.subarray(0, 12),
        );
        cipher.setAAD(aad);
        cipher.setAuthTag(data.subarray(12, 28));
        const jobs = JSON.parse(
          Buffer.concat([
            cipher.update(data.subarray(28)),
            cipher.final(),
          ]).toString(),
        );
        if (!Array.isArray(jobs) || jobs.length > 50) throw Error();
        return jobs;
      } catch {
        throw Error("待恢复任务无法解密，已保留原记录。请核对恢复密钥");
      }
    },
    save(jobs) {
      if (jobs.length > 50) throw Error("待恢复任务已满，请先处理旧任务");
      if (!jobs.length) {
        db.exec("DELETE FROM pending WHERE id=1");
        return;
      }
      const iv = randomBytes(12);
      const cipher = createCipheriv("aes-256-gcm", key, iv);
      cipher.setAAD(aad);
      const body = Buffer.concat([
        cipher.update(JSON.stringify(jobs)),
        cipher.final(),
      ]);
      db.prepare("INSERT OR REPLACE INTO pending VALUES (1,?)").run(
        Buffer.concat([iv, cipher.getAuthTag(), body]),
      );
    },
    close() {
      if (!db.isOpen) return;
      try {
        db.close();
      } finally {
        key.fill(0);
      }
    },
  };
}
