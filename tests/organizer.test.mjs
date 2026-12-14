import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { openStore } from "../desktop/store.mjs";
import { saveTrip, ticketPage, buildBrief } from "../desktop/organizer.mjs";
import { imapAction, normalizeAccount } from "../desktop/inbox.mjs";

test("ticket providers, edits and cancellations update reminders atomically", (t) => {
  const home = mkdtempSync(join(tmpdir(), "trip-"));
  const db = openStore(home);
  t.after(() => {
    db.close();
    rmSync(home, { recursive: true, force: true });
  });
  const now = +new Date("2026-12-14T08:00");
  const route = {
    from: "北京",
    to: "上海",
    day: "2026-12-14",
    mode: "rail",
    clock: "12:30",
    lead: 60,
  };
  const train = new URL(ticketPage(route).url);
  assert.equal(train.hostname, "kyfw.12306.cn");
  assert.equal(train.searchParams.get("ts"), "上海,SHH");
  assert.match(
    ticketPage({ ...route, mode: "air" }).url,
    /bjs-sha.*2026-12-14/,
  );
  assert.equal(ticketPage({ ...route, to: "未知车站" }).prefilled, false);
  const first = saveTrip(db, route, now);
  assert.equal(db.list("schedule").length, 1);
  assert.throws(() => saveTrip(db, route, now));
  const second = saveTrip(db, { ...first, clock: "14:00", booked: true }, now);
  assert.equal(db.get(first.reminder), null);
  assert.equal(db.get(second.reminder).time, +new Date("2026-12-14T13:00"));
  assert.match(
    buildBrief(
      { schedule: db.list("schedule"), trip: db.list("trip"), task: [] },
      new Date(now),
    ),
    /已订票/,
  );
  db.remove(second.id);
  assert.equal(db.list("schedule").length, 0);
});
test("mail list fetches headers, preserves flags, checks mailbox version and stores MIME reply only in Drafts", async () => {
  const account = normalizeAccount({
    provider: "Gmail",
    address: "Receiver@example.com",
    host: "wrong",
  });
  assert.equal(account.host, "imap.gmail.com");
  assert.equal(account.address, "receiver@example.com");
  const row = {
    uid: 5,
    flags: new Set(),
    internalDate: new Date(),
    envelope: {
      from: [{ address: "sender@example.com" }],
      subject: "Project",
      messageId: "<sample@example.com>",
    },
    size: 50,
  };
  let stored;
  const client = {
    mailbox: { uidValidity: 10n, exists: 100 },
    async *fetch(range, query) {
      assert.equal(range, "51:*");
      assert.ok(!query.source);
      yield row;
    },
    async fetchOne(id, query) {
      assert.equal(id, "5");
      return query.source
        ? {
            source: Buffer.from(
              "Content-Type: text/plain\r\n\r\nReview contract",
            ),
          }
        : row;
    },
    async messageFlagsAdd(id, flags) {
      row.flags.add(flags[0]);
    },
    async list() {
      return [{ specialUse: "\\Drafts", path: "[Gmail]/Drafts" }];
    },
    async append(...args) {
      stored = args;
      return true;
    },
  };
  const invoke = (op, extra = {}) =>
    imapAction(client, { op, id: 5, validity: "10", ...extra }, account);
  assert.equal((await invoke("list"))[0].subject, "Project");
  await assert.rejects(invoke("body", { validity: "9" }));
  assert.match((await invoke("body")).body, /Review contract/);
  assert.equal((await invoke("original")).subject, "Project");
  await assert.rejects(invoke("original", { validity: "8" }));
  assert.equal((await invoke("flag", { value: true })).flagged, true);
  await invoke("draft", { value: "Received" });
  assert.equal(stored[0], "[Gmail]/Drafts");
  assert.match(stored[1].toString(), /To: sender@example.com/);
  assert.match(stored[1].toString(), /In-Reply-To: <sample@example.com>/);
  assert.ok(stored[2].includes("\\Draft"));
});
