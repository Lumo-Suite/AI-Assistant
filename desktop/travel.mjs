/** @type {Array<[string, RegExp]>} */
const categories = [
  [
    "出行",
    /12306|出票|乘车|机票|火车票|高铁|航班|酒店|登机|行程单|flight|itinerary|boarding pass|reservation/i,
  ],
  [
    "账单",
    /账单|付款|退款|收据|发票|报销|对账|invoice|receipt|payment|billing/i,
  ],
  ["会议", /会议|日程邀请|面试邀请|meeting|invitation|calendar event|webinar/i],
  ["物流", /物流|快递|签收|已发货|配送|shipping|delivery|tracking number/i],
  ["通知", /通知|验证码|安全提醒|订阅|newsletter|notification|no-?reply@/i],
];
export const mailCategories = [
  ...categories.map(([category]) => category),
  "其他",
];
export function classifyMail(mail) {
  return (
    categories.find(([, pattern]) =>
      pattern.test(mail.subject + " " + mail.sender),
    )?.[0] || "其他"
  );
}

function dateOf(match, now) {
  const [, year, month, day] = match;
  const date = new Date(
    Number(year) || now.getFullYear(),
    Number(month) - 1,
    Number(day),
  );
  if (
    !year &&
    date < new Date(now.getFullYear(), now.getMonth(), now.getDate())
  )
    date.setFullYear(date.getFullYear() + 1);
  if (date.getMonth() + 1 !== Number(month) || date.getDate() !== Number(day))
    return "";
  return [
    date.getFullYear(),
    month.padStart(2, "0"),
    day.padStart(2, "0"),
  ].join("-");
}
function unique(values) {
  return new Set(values).size === 1 ? values[0] : "";
}
export function parseJourney(raw, now = new Date()) {
  const text = raw.normalize("NFKC").replace(/[ \t]+/g, " ");
  const warning =
    /退票|取消|改签|变更通知|停运|航变|退改成功|cancel(l?ed|lation)|rescheduled/i.test(
      text,
    );
  const dates = [
    ...text.matchAll(
      /(?<!\d)(?:(20\d\d)[年./-])?(\d{1,2})[月./-](\d{1,2})(?:日|号)?(?!\d)/g,
    ),
  ];
  const day = unique(dates.map((m) => dateOf(m, now)));
  const times = [...text.matchAll(/(?<!\d)([01]?\d|2[0-3]):([0-5]\d)(?!\d)/g)];
  const departures = times.filter(
    (t) =>
      /(出发|开车|起飞|发车|departure)[时间: ]*$/i.test(
        text.slice(Math.max(0, t.index - 18), t.index),
      ) || /^\s*(出发|开车|起飞|发车)/.test(text.slice(t.index + t[0].length)),
  );
  const clock = unique(
    (departures.length ? departures : times).map(
      (m) => m[1].padStart(2, "0") + ":" + m[2],
    ),
  );
  const codes = [
    ...text
      .toUpperCase()
      .matchAll(
        /(?<![A-Z0-9])([GCDZKTY]\d{1,5}|(?:[A-Z]{2}|[A-Z]\d|\d[A-Z])\s?\d{3,4})(?![A-Z0-9])/g,
      ),
  ];
  const reference = unique(codes.map((m) => m[1].replace(" ", "")));
  const mode = reference
    ? /^[A-Z]\d+$/.test(reference) && !/[航飞]/.test(text)
      ? "rail"
      : "air"
    : /航班|机场|起飞|flight/i.test(text)
      ? "air"
      : "rail";
  const routes = [
    ...text.matchAll(
      /([\u4e00-\u9fff]{2,15}|[A-Z]{3})\s*(?:→|➝|->|—+|-+|至|到达|开往|飞往|到)\s*([\u4e00-\u9fff]{2,15}|[A-Z]{3})/g,
    ),
  ];
  const pairs = routes.map((m) => [
    m[1].replace(/^.*(?:行程|路线|乘坐|出发地|从|由)/, "").replace(/站$/, ""),
    m[2]
      .replace(
        /(?:站|机场)?(?:出发|起飞|发车|开车|到达|航班|车次|的列车|列车|高铁).*$/,
        "",
      )
      .replace(/站$/, ""),
  ]);
  const from = unique(pairs.map((p) => p[0])),
    to = unique(pairs.map((p) => p[1]));
  const multiple =
    new Set(codes.map((m) => m[1])).size > 1 ||
    new Set(pairs.map((p) => p.join("/"))).size > 1;
  const fields = { from, to, day, clock, mode, reference };
  return {
    fields,
    warning,
    multiple,
    partial: !from || !to || !day || !clock || !reference,
  };
}

export function conflicts(form, trips, events) {
  const departure = form.departure ?? Date.parse(form.day + "T" + form.clock);
  if (!Number.isFinite(departure)) return [];
  const start = departure - Number(form.lead) * 60000;
  const overlaps = trips.filter(
    (t) =>
      t.id !== form.id &&
      t.time >= start &&
      t.time - (t.lead || 0) * 60000 <= departure,
  );
  return [
    ...overlaps.map((t) => t.from + " → " + t.to + " " + t.clock),
    ...events
      .filter((e) => !e.allDay && e.end > start && e.time <= departure)
      .map((e) => e.title),
  ];
}
