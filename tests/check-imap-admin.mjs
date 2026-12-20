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
import { outlook, outlookHost } from "../desktop/mail-oauth.mjs";
import { randomUUID } from "node:crypto";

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
          {
            name: "subjectAltName",
            altNames: [
              { type: 2, value: host },
              { type: 2, value: outlookHost },
              { type: 2, value: "imap.gmail.com" },
            ],
          },
        ],
      },
    );
    const commands = [];
    let holdFetch;
    const service = tls.createServer(
      { key: certificate.private, cert: certificate.cert },
      (socket) => {
        socket.on("error", () => socket.destroy());
        const caps =
          socket.servername === outlookHost ||
          socket.servername === "imap.gmail.com"
            ? "IMAP4rev1 AUTH=XOAUTH2 SASL-IR"
            : "IMAP4rev1";
        socket.write("* OK [CAPABILITY " + caps + "] Local mailbox\r\n");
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
          } else if (op === "AUTHENTICATE") {
            const [, , scheme, encoded] = line.split(" ");
            loggedIn =
              scheme === "XOAUTH2" &&
              Buffer.from(encoded, "base64").toString() ===
                "user=" +
                  address +
                  "\x01auth=Bearer " +
                  (socket.servername === "imap.gmail.com"
                    ? expectedGoogle
                    : commands.filter((c) => c === "AUTHENTICATE").length === 1
                      ? "initial"
                      : "renewed") +
                  "\x01\x01";
            if (!loggedIn)
              return socket.write(
                tag + " NO [AUTHENTICATIONFAILED] Rejected\r\n",
              );
          } else if (op === "CAPABILITY")
            payload = "* CAPABILITY " + caps + "\r\n";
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
    const clientId = randomUUID();
    const localFetch = globalThis.fetch;
    const exchanges = [];
    let expectedGoogle = "google-initial";
    let googleMode = false;
    let holdRenewal;
    t.mock.method(globalThis, "fetch", async (url, options) => {
      if (String(url).startsWith("http://")) return localFetch(url, options);
      if (googleMode) {
        assert.equal(String(url), "https://oauth2.googleapis.com/token");
        const request = new URLSearchParams(options.body);
        assert.equal(request.get("client_secret"), "test-google-app");
        assert.equal(
          request.get("client_id"),
          "123-test.apps.googleusercontent.com",
        );
        if (request.get("grant_type") === "refresh_token") {
          assert.equal(request.get("refresh_token"), "google-offline");
          expectedGoogle = "google-renewed";
          return Response.json({
            access_token: expectedGoogle,
            expires_in: 3600,
            token_type: "Bearer",
          });
        }
        assert.ok(request.get("code_verifier"));
        return Response.json({
          access_token: "google-initial",
          refresh_token: "google-offline",
          expires_in: 60,
          token_type: "Bearer",
        });
      }
      assert.equal(
        String(url),
        "https://login.microsoftonline.com/common/oauth2/v2.0/token",
      );
      const request = new URLSearchParams(options.body);
      exchanges.push(request);
      const renewing = request.get("grant_type") === "refresh_token";
      if (renewing && holdRenewal) await holdRenewal();
      return Response.json({
        access_token: renewing ? "renewed" : "initial",
        expires_in: renewing ? 3600 : 60,
        refresh_token: renewing ? "rotated" : "offline",
        token_type: "Bearer",
      });
    });
    const start = async (data = {}) => {
      const result = await send("mailLoginStart", {
        provider: outlook,
        address,
        clientId,
        ...data,
      });
      assert.equal(result.status, 200);
      const params = new URL(result.body.url).searchParams;
      assert.equal(params.get("code_challenge_method"), "S256");
      assert.equal(
        params.get("scope"),
        "offline_access https://outlook.office.com/IMAP.AccessAsUser.All",
      );
      return (
        params.get("redirect_uri") +
        "?code=example&state=" +
        params.get("state")
      );
    };
    const cancelled = await start();
    await send("mailLoginCancel");
    assert.equal((await fetch(cancelled)).status, 400);
    const callback = await start();
    assert.equal((await fetch(callback + "wrong")).status, 400);
    assert.equal(exchanges.length, 0);
    assert.equal((await fetch(callback)).status, 200);
    assert.equal((await fetch(callback)).status, 400);
    const status = (await send("mailLoginStatus")).body;
    assert.equal(status.connected, true);
    assert.doesNotMatch(JSON.stringify(status), /secret|initial|offline/);
    const [ms] = status.accounts;
    assert.equal(ms.host, outlookHost);
    const read = () =>
      inboxAction(db, storage, {
        account: ms.id,
        revision: ms.revision,
        op: "list",
      });
    for (const result of await Promise.all([read(), read()]))
      assert.equal(result[0].subject, "Local test");
    assert.equal(exchanges.length, 2);
    assert.equal(exchanges[0].get("client_id"), clientId);
    assert.ok(exchanges[0].get("code_verifier"));
    assert.equal(exchanges[1].get("refresh_token"), "offline");
    const stored = db.get(ms.id);
    assert.equal(
      JSON.parse(storage.decryptString(Buffer.from(stored.secret, "base64")))
        .refresh,
      "rotated",
    );
    const denied = (await start(ms)).replace(
      "code=example",
      "error=access_denied",
    );
    assert.equal((await fetch(denied)).status, 400);
    assert.equal((await send("mailLoginStatus")).status, 400);
    assert.deepEqual(db.get(ms.id), stored);
    assert.equal((await read())[0].id, 8);
    assert.equal(exchanges.length, 2);
    const snapshot = JSON.parse(
      storage.decryptString(Buffer.from(stored.secret, "base64")),
    );
    const expired = db.put("account", {
      ...stored,
      secret: storage
        .encryptString(JSON.stringify({ ...snapshot, expires: 0 }))
        .toString("base64"),
    });
    holdRenewal = async () => {
      throw Error("offline");
    };
    await assert.rejects(read(), /续期失败/);
    assert.deepEqual(db.get(ms.id), expired);
    const started = Promise.withResolvers();
    const finish = Promise.withResolvers();
    holdRenewal = () => {
      started.resolve();
      return finish.promise;
    };
    const cancelledRead = assert.rejects(read(), /续期失败|断开/);
    await started.promise;
    assert.equal((await send("remove", ms)).status, 200);
    finish.resolve();
    await cancelledRead;
    assert.equal(db.get(ms.id), null);
    await assert.rejects(read(), /请选择/);
    googleMode = true;
    const [passwordAccount] = (
      await send("add", {
        provider: "Gmail",
        address,
        password: "sample-valid",
      })
    ).body.accounts;
    const before = db.get(passwordAccount.id);
    const fieldsGoogle = {
      ...passwordAccount,
      clientId: "123-test.apps.googleusercontent.com",
      clientSecret: "test-google-app",
    };
    const googleStart = async (data) => {
      const result = await send("mailLoginStart", data);
      assert.equal(result.status, 200);
      const url = new URL(result.body.url);
      const params = url.searchParams;
      assert.equal(url.origin, "https://accounts.google.com");
      assert.equal(params.get("scope"), "https://mail.google.com/");
      assert.equal(params.get("access_type"), "offline");
      assert.equal(params.get("redirect_uri"), origin + "/google");
      assert.equal(params.has("client_secret"), false);
      return (
        params.get("redirect_uri") +
        "?code=example&state=" +
        params.get("state")
      );
    };
    const cancelledGoogle = await googleStart(fieldsGoogle);
    assert.equal(
      (
        await fetch(
          cancelledGoogle.replace("code=example", "error=access_denied"),
        )
      ).status,
      400,
    );
    assert.equal((await send("mailLoginStatus")).status, 400);
    assert.deepEqual(db.get(before.id), before);
    const googleCallback = await googleStart(fieldsGoogle);
    assert.equal((await fetch(googleCallback)).status, 200);
    const googleState = (await send("mailLoginStatus")).body;
    assert.equal(googleState.accounts.length, 1);
    assert.doesNotMatch(
      JSON.stringify(googleState),
      /test-google-app|google-offline|google-initial/,
    );
    const [gmail] = googleState.accounts;
    assert.equal(gmail.id, before.id);
    assert.notEqual(gmail.revision, before.revision);
    const [gmailMessage] = await inboxAction(db, storage, {
      account: gmail.id,
      revision: gmail.revision,
      op: "list",
    });
    assert.equal(gmailMessage.subject, "Local test");
    const encrypted = db.get(gmail.id);
    const refreshed = JSON.parse(
      storage.decryptString(Buffer.from(encrypted.secret, "base64")),
    );
    assert.equal(refreshed.refresh, "google-offline");
    assert.equal(refreshed.clientSecret, "test-google-app");
    assert.equal(refreshed.access, "google-renewed");
    assert.equal(
      (await send("update", { ...gmail, password: "sample-valid" })).status,
      400,
    );
    assert.equal(
      (
        await send("mailLoginStart", {
          ...gmail,
          clientId: "456-new.apps.googleusercontent.com",
        })
      ).status,
      400,
    );
    await googleStart(gmail);
    await send("mailLoginCancel");
    assert.deepEqual(db.get(gmail.id), encrypted);
    assert.equal((await send("remove", gmail)).status, 200);
    assert.equal(db.get(gmail.id), null);
  },
);
