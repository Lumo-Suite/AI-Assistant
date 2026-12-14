import { Temporal } from "@js-temporal/polyfill";
export function localInstant(day, clock, zone) {
  const date = Temporal.PlainDateTime.from(day + "T" + clock);
  return date.toZonedDateTime(zone, { disambiguation: "reject" })
    .epochMilliseconds;
}
export function vacationBrief(plans, now) {
  const notes = [];
  for (const plan of plans) {
    const day = Temporal.Instant.fromEpochMilliseconds(+now)
      .toZonedDateTimeISO(plan.zone)
      .toPlainDate()
      .toString();
    const items = plan.activities
      .filter((a) => a.day === day)
      .sort((a, b) => a.clock.localeCompare(b.clock));
    const lines = items.map((a) => a.clock + " " + a.title);
    if (plan.start === day && plan.hotel) lines.unshift("入住 " + plan.hotel);
    if (plan.end === day && plan.hotel) lines.unshift("退房 " + plan.hotel);
    if (plan.deadline > +now && plan.deadline <= +now + 86400000)
      lines.unshift(
        plan.hotel + " 免费取消截止 " + plan.cancel.replace("T", " "),
      );
    if (lines.length)
      notes.push(plan.city + " · " + day + " · " + plan.zone, ...lines);
  }
  return notes;
}
export function nights(start, end) {
  return Temporal.PlainDate.from(start).until(Temporal.PlainDate.from(end))
    .days;
}
export function hotelPage({ city, start, end, people }) {
  if (
    !city?.trim() ||
    !(nights(start, end) > 0) ||
    !Number.isInteger(people) ||
    people < 1 ||
    people > 30
  )
    throw Error("请填写目的地、入住日期、退房日期和人数");
  const url = new URL("https://www.booking.com/searchresults.zh-cn.html");
  url.search = new URLSearchParams({
    ss: city.trim(),
    checkin: start,
    checkout: end,
    group_adults: String(people),
    no_rooms: "1",
    group_children: "0",
  });
  return url.href;
}
export function vacationCost(plan) {
  return (
    Math.round(
      [plan.hotelCost, ...plan.activities.map((a) => a.cost)].reduce(
        (sum, cost) => sum + Number(cost || 0),
        0,
      ) * 100,
    ) / 100
  );
}
export function saveVacation(store, data, now = Date.now()) {
  const {
    city,
    start,
    end,
    zone,
    people,
    budget,
    currency,
    hotel,
    hotelCost,
    cancel,
    activities,
    checks,
    abroad,
  } = data;
  const original = data.id ? store.get(data.id) : null;
  if (
    data.id &&
    (original?.kind !== "vacation" || original.version !== data.version)
  )
    throw Error("旅行已更新，请重新打开");
  hotelPage(data);
  if (nights(start, end) > 366) throw Error("单次旅行最长一年");
  localInstant(start, "12:00", zone);
  if (!/^[A-Z]{3}$/.test(currency)) throw Error("货币无效");
  if (
    [budget, hotelCost, ...activities.map((x) => x.cost)].some(
      (n) => !Number.isFinite(n) || n < 0,
    )
  )
    throw Error("金额无效");
  for (const activity of activities) {
    if (!activity.title.trim() || activity.day < start || activity.day > end)
      throw Error("请检查每日安排与旅行日期");
    localInstant(activity.day, activity.clock, zone);
  }
  const deadline = cancel
    ? localInstant(cancel.slice(0, 10), cancel.slice(11), zone)
    : null;
  const same =
    cancel &&
    original?.cancel === cancel &&
    original.zone === zone &&
    original.hotel === hotel &&
    original.city === city &&
    (deadline <= now || !!(original.reminder && store.get(original.reminder)));
  if (
    deadline &&
    !same &&
    (!hotel.trim() || deadline <= now || cancel.slice(0, 10) > start)
  )
    throw Error("请核对酒店名称和免费取消期限");
  return store.transaction(() => {
    let reminder = original?.reminder;
    if (!same) {
      if (reminder) store.discardReminder(reminder);
      reminder = undefined;
      if (deadline) {
        const time = deadline - 3600000 > now ? deadline - 3600000 : now;
        reminder = store.schedule({
          text:
            city +
            " · " +
            hotel +
            " 免费取消截止 " +
            cancel.replace("T", " ") +
            " " +
            zone,
          time,
          repeat: "once",
        }).id;
      }
    }
    return store.put("vacation", {
      ...original,
      city: city.trim(),
      start,
      end,
      zone,
      people,
      budget,
      currency,
      hotel,
      hotelCost,
      cancel,
      deadline,
      activities,
      checks,
      abroad,
      reminder,
      version: (original?.version || 0) + 1,
    });
  });
}
