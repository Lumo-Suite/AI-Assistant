import { createHash } from "node:crypto";

export function remoteRecovery(db, secure, root) {
  const id =
    "remote-pending-" + createHash("sha256").update(root).digest("hex");
  const kind = "remote-pending";
  function load() {
    const row = db.get(id);
    if (!row) return [];
    try {
      if (row.kind !== kind || !secure.isEncryptionAvailable()) throw Error();
      const raw = secure.decryptString(Buffer.from(row.payload, "base64"));
      const value = JSON.parse(raw);
      if (
        value.root !== root ||
        value.version !== 1 ||
        !Array.isArray(value.jobs)
      )
        throw Error();
      return value.jobs;
    } catch {
      throw Error("待恢复任务无法解密，已保留原记录。请检查系统钥匙串");
    }
  }
  function save(jobs) {
    if (!jobs.length) {
      if (db.get(id)) db.remove(id);
      return;
    }
    if (jobs.length > 50) throw Error("待恢复任务已满，请先处理旧任务");
    if (!secure.isEncryptionAvailable()) throw Error("系统加密不可用");
    const payload = secure.encryptString(
      JSON.stringify({ version: 1, root, jobs }),
    );
    db.put(kind, { id, payload: payload.toString("base64") });
  }
  return { load, save };
}
