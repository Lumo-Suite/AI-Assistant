import test from "node:test";
import assert from "node:assert/strict";
import { parseJourney, conflicts, classifyMail } from "../desktop/travel.mjs";
import { buildBrief } from "../desktop/organizer.mjs";

test("local categories and distinct per-account follow-ups appear in the brief", () => {
  assert.equal(
    classifyMail({
      subject: "Booking itinerary",
      sender: "no-reply@example.com",
    }),
    "出行",
  );
  assert.equal(
    classifyMail({ subject: "12 月电子发票", sender: "财务" }),
    "账单",
  );
  assert.equal(classifyMail({ subject: "快递已签收", sender: "物流" }), "物流");
  const text = buildBrief({
    schedule: [],
    task: [],
    trip: [],
    follow: [
      { subject: "合同", status: "待我回复" },
      { subject: "合同", status: "等待对方" },
    ],
  });
  assert.match(text, /待我回复 · 合同/);
  assert.match(text, /等待对方 · 合同/);
});
test("rail and flight extraction, multiple legs, missing fields and changes", () => {
  const now = new Date(2026, 11, 20);
  const rail = parseJourney(
    "【12306】1月5日 G102次 北京南站→上海虹桥站 08:02开车",
    now,
  );
  assert.deepEqual(rail.fields, {
    from: "北京南",
    to: "上海虹桥",
    reference: "G102",
    day: "2027-01-05",
    clock: "08:02",
    mode: "rail",
  });
  const flight = parseJourney(
    "航班 MU 5310 上海-广州 2027-02-13 起飞 9:05 到达11:35",
    now,
  );
  assert.equal(flight.fields.mode, "air");
  assert.equal(flight.fields.reference, "MU5310");
  assert.equal(flight.fields.clock, "09:05");
  assert.equal(
    parseJourney("G102 北京南至上海虹桥 G103 上海虹桥至北京南", now).multiple,
    true,
  );
  assert.equal(parseJourney("取消航班 CA1234", now).warning, true);
  assert.equal(parseJourney("改签成功 12月25日", now).warning, true);
  assert.equal(
    parseJourney("北京南至上海虹桥 G101 2月30日", now).fields.day,
    "",
  );
  assert.equal(
    parseJourney("上海至广州 2027-01-02 2027-01-03", now).fields.day,
    "",
  );
});
test("departure alerts include overlapping calendar slots and avoid self-conflict", () => {
  const time = Date.parse("2027-02-13T10:00");
  const item = {
    id: "original",
    time,
    day: "2027-02-13",
    clock: "10:00",
    lead: 60,
  };
  const other = { ...item, id: "second", from: "北京", to: "上海" };
  const meetings = [
    { title: "例会", time: time - 1800000, end: time },
    { title: "已结束", time: time - 7200000, end: time - 3600000 },
  ];
  assert.deepEqual(conflicts(item, [other, item], meetings), [
    "北京 → 上海 10:00",
    "例会",
  ]);
});
