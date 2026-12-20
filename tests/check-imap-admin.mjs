import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import tls from "node:tls";
import selfsigned from "selfsigned";
import { openStore } from "../desktop/store.mjs";
import { openMailAdmin } from "../desktop/mail-admin.mjs";
import { inboxAction } from "../desktop/inbox.mjs";

test(
  "web IMAP account connects over TLS and opens in desktop inbox",
  { timeout: 15000 },
  async (t) => {
    const host = "imap.team.example.invalid";
    const address = "qa@example.invalid";
    const dir = mkdtempSync(join(tmpdir(), "imap-admin-"));
    const db = openStore(dir);
    const storage = {
      isEncryptionAvailable: () => true,
      encryptString: (s) => Buffer.from(s),
      decryptString: (b) => b.toString(),
    };
    t.after(() => {
      db.close();
      rmSync(dir, { recursive: true, force: true });
    });
    const certificate = await selfsigned.generate(
      [{ name: "commonName", value: host }],
      {
        keySize: 2048,
        algorithm: "sha256",
        extensions: [
          { name: "subjectAltName", altNames: [{ type: 2, value: host }] },
        ],
      },
    );
    const commands = [];
    let holdFetch;
    const service = tls.createServer(
      { key: certificate.private, cert: certificate.cert },
      (socket) => {
        socket.on("error", () => socket.destroy());
        socket.write("* OK [CAPABILITY IMAP4rev1] Local mailbox\r\n");
        let loggedIn = false;
        createInterface({ input: socket }).on("line", (line) => {
          const [tag, op] = line.split(" ");
          commands.push(op);
          let payload = "";
          if (op === "LOGIN") {
            loggedIn = line.includes(address) && line.includes("sample-valid");
            if (!loggedIn)
              return socket.write(
                tag + " NO [AUTHENTICATIONFAILED] Rejected\r\n",
              );
          } else if (op === "CAPABILITY")
            payload = "* CAPABILITY IMAP4rev1\r\n";
          else if (!loggedIn)
            return socket.write(tag + " NO Login required\r\n");
          else if (op === "LIST") payload = '* LIST () "/" "INBOX"\r\n';
          else if (op === "SELECT" || op === "EXAMINE")
            payload =
              "* 1 EXISTS\r\n* OK [UIDVALIDITY 40] Valid\r\n* OK [UIDNEXT 9] Next\r\n";
          else if (op === "FETCH" && holdFetch) return holdFetch();
          else if (op === "FETCH")
            payload =
              '* 1 FETCH (UID 8 FLAGS () RFC822.SIZE 22 INTERNALDATE "11-Dec-2026 10:00:00 +0800" ENVELOPE (NIL "Local test" NIL NIL NIL NIL NIL NIL NIL NIL))\r\n';
          else return socket.write(tag + " BAD Unsupported\r\n");
          socket.write(payload + tag + " OK Done\r\n");
        });
      },
    );
    await new Promise((resolve) => service.listen(0, "127.0.0.1", resolve));
    t.after(() => service.close());
    // Route this test's IMAP socket to the fixture, preserving TLS server name checks.
    const connect = tls.connect;
    const destinations = [];
    t.mock.method(tls, "connect", (options, cb) => {
      destinations.push([options.host, options.port, options.servername]);
      return connect(
        {
          ...options,
          host: "127.0.0.1",
          port: service.address().port,
          ca: certificate.cert,
        },
        cb,
      );
    });
    const admin = await openMailAdmin({ db, storage, emit() {} });
    t.after(() => admin.close());
    const { origin, hash } = new URL(admin.url);
    let session;
    async function send(op, data) {
      const response = await fetch(origin + "/mail", {
        method: "POST",
        headers: {
          origin,
          "content-type": "application/json",
          ...(session ? { authorization: "Bearer " + session } : {}),
        },
        body: JSON.stringify({ op, ...data }),
      });
      return { status: response.status, body: await response.json() };
    }
    session = (await send("open", { ticket: hash.slice(1) })).body.session;
    const fields = {
      provider: "自定义 IMAP",
      address,
      host,
      password: "sample-valid",
    };
    const bad = await send("add", {
      ...fields,
      host: "different.example.invalid",
    });
    assert.equal(bad.status, 400);
    assert.deepEqual(commands, []);
    assert.deepEqual(db.list("account"), []);
    const added = await send("add", fields);
    assert.equal(
      added.status,
      200,
      JSON.stringify({ body: added.body, commands }),
    );
    const [account] = added.body.accounts;
    assert.equal(account.host, host);
    assert.equal("secret" in account, false);
    const saved = db.get(account.id);
    const failed = await send("update", { ...account, password: "rejected" });
    assert.equal(failed.status, 400);
    assert.deepEqual(db.get(account.id), saved);
    const [mail] = await inboxAction(db, storage, {
      account: account.id,
      op: "list",
    });
    assert.equal(mail.subject, "Local test");
    assert.equal(mail.id, 8);
    assert.equal(mail.validity, "40");
    assert.equal(commands.filter((cmd) => cmd === "LOGIN").length, 3);
    assert.deepEqual(destinations.slice(1), Array(3).fill([host, 993, host]));
    async function whileFetching(action) {
      const { promise, resolve } = Promise.withResolvers();
      holdFetch = resolve;
      const stopped = assert.rejects(
        inboxAction(db, storage, { account: account.id, op: "list" }),
        /断开或授权已更新/,
      );
      await promise;
      const result = await action();
      assert.equal(result.status, 200);
      await stopped;
      holdFetch = null;
      return result.body;
    }
    const updated = await whileFetching(() =>
      send("update", { ...account, password: "sample-valid-new" }),
    );
    const [replacement] = updated.accounts;
    assert.notEqual(replacement.revision, account.revision);
    await assert.rejects(
      inboxAction(db, storage, {
        account: account.id,
        revision: account.revision,
        op: "list",
      }),
      /授权已变化/,
    );
    await whileFetching(() => send("remove", replacement));
    await assert.rejects(
      inboxAction(db, storage, { account: account.id, op: "list" }),
      /请选择/,
    );
  },
);
