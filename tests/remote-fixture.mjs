import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { request } from "node:https";
import { openStore } from "../desktop/store.mjs";
import { startRemote } from "../desktop/remote.mjs";
import { remoteRecovery } from "../desktop/remote-recovery.mjs";

export function setup(t) {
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

export async function pairable(t, fixture, calls) {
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
