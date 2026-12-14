import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { openStore } from "../desktop/store.mjs";
import { parseReminder } from "../desktop/reminders.mjs";

const time = (day, hour, minute = 0) => +new Date(2026, 11, day, hour, minute);
test("Chinese text reminders, local weekdays, clock times and ambiguous requests", () => {
  const now = time(14, 11);
  for (const [command, target, repeat] of [
    ["明天下午三点提醒我回访客户", time(15, 15), "once"],
    ["下周一上午十点半提醒我回访客户", time(21, 10, 30), "once"],
    ["提醒我每周一 09:00 回访客户", time(21, 9), "weekly"],
    ["每天早上八点提醒我回访客户", time(15, 8), "daily"],
    ["半小时后提醒我回访客户", time(14, 11, 30), "once"],
    ["15分钟后提醒我回访客户", time(14, 11, 15), "once"],
  ])
    assert.deepEqual(parseReminder(command, now), {
      text: "回访客户",
      time: target,
      repeat,
    });
  for (const text of [
    "15:00 回访客户",
    "明天提醒我",
    "明天下午三点提醒我",
    "今天上午八点提醒我开会",
    "25:60提醒我开会",
    "帮我取消提醒",
  ])
    assert.equal(parseReminder(text, now), null);
});
test("old repeating schedule survives completion, sleep, snooze, restart and stale actions", (t) => {
  const home = mkdtempSync(join(tmpdir(), "assistant-old-"));
  let store = openStore(home);
  t.after(() => {
    store.close();
    rmSync(home, { force: true, recursive: true });
  });
  const old = store.put("schedule", {
    enabled: true,
    done: false,
    text: "晨会",
    time: time(14, 8),
    repeat: "daily",
    auto: false,
  });
  store.followUp(old, "toggle", time(14, 7));
  assert.equal(store.get(old.id).time, time(15, 8));
  assert.throws(() => store.followUp(old, "toggle", time(14, 7)));
  const tasks = store.due(time(17, 9));
  assert.equal(tasks.length, 1);
  const latest = store.get(tasks[0].schedule);
  assert.equal(latest.time, time(17, 8));
  assert.equal(store.get(old.id).time, time(18, 8));
  store.followUp({ ...latest, until: time(17, 9, 10) }, "later", time(17, 9));
  store.close();
  store = openStore(home);
  assert.equal(store.due(time(17, 9, 9)).length, 0);
  assert.equal(store.due(time(17, 9, 10)).length, 1);
  assert.equal(store.due(time(17, 9, 11)).length, 0);
  assert.equal(store.get(old.id).time, time(18, 8));
  assert.throws(() =>
    store.schedule({ text: "晨会", repeat: "daily", time: time(18, 8) }),
  );
});
