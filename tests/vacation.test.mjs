import test from "node:test";
import assert from "node:assert/strict";
import {
  saveVacation,
  vacationBrief,
  hotelPage,
  localInstant,
  nights,
  vacationCost,
} from "../desktop/vacation.mjs";
import { openStore } from "../desktop/store.mjs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { mkdtempSync, rmSync } from "node:fs";

test("hotel search, destination time, budget, cancellation reminder and rescheduling", (t) => {
  const home = mkdtempSync(join(tmpdir(), "vacation-"));
  const store = openStore(home);
  t.after(() => {
    store.close();
    rmSync(home, { force: true, recursive: true });
  });
  const data = {
    city: "东京",
    zone: "Asia/Tokyo",
    start: "2037-01-03",
    end: "2037-01-06",
    hotel: "测试酒店",
    people: 2,
    checks: [],
    cancel: "2037-01-02T18:00",
    budget: 85000,
    currency: "JPY",
    hotelCost: 60000,
    activities: [
      { title: "美术馆", cost: 3000, day: "2037-01-04", clock: "13:00" },
    ],
  };
  assert.equal(nights(data.start, data.end), 3);
  assert.equal(new URL(hotelPage(data)).searchParams.get("group_adults"), "2");
  const one = saveVacation(store, data);
  assert.equal(vacationCost(one), 63000);
  assert.equal(
    store.get(one.reminder).time,
    Date.parse("2037-01-02T08:00:00Z"),
  );
  assert.match(
    vacationBrief([one], new Date("2037-01-03T15:00:00Z")).join(" "),
    /2037-01-04.*美术馆/,
  );
  store.remove(one.reminder);
  const restored = saveVacation(store, one);
  assert.ok(store.get(restored.reminder));
  const two = saveVacation(store, { ...restored, cancel: "2037-01-01T10:00" });
  assert.equal(store.get(restored.reminder), null);
  assert.equal(store.get(one.reminder), null);
  assert.throws(() => saveVacation(store, one));
  assert.equal(store.list("schedule").length, 1);
  store.remove(two.id);
  assert.equal(store.list("schedule").length, 0);
  const now = Date.parse("2037-01-02T08:30:00Z");
  saveVacation(store, data, now);
  assert.equal(store.due(now).length, 1);
  assert.throws(() => localInstant("2026-03-08", "02:30", "America/New_York"));
});
