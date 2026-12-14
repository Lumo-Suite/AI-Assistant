import { localInstant, vacationBrief } from "./vacation.mjs";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { fileURLToPath } from "node:url";

const execute = promisify(execFile);
const script = fileURLToPath(new URL("./mail.js", import.meta.url));

export async function mailAction({ op, id, value }) {
  if (!["list", "body", "original", "read", "flag", "reply"].includes(op))
    throw Error("邮件操作无效");
  if (op !== "list" && !Number.isSafeInteger(id)) throw Error("请选择邮件");
  try {
    const { stdout } = await execute(
      "/usr/bin/osascript",
      ["-l", "JavaScript", script, op, String(id), String(value)],
      { timeout: 45000, maxBuffer: 1024 * 1024 },
    );
    return JSON.parse(stdout);
  } catch (error) {
    if (error.stderr?.includes("-1743"))
      throw Error("请在系统设置的隐私与安全性中允许助理自动化控制邮件");
    if (error.killed) throw Error("邮件读取超时，请打开 Mail 完成同步再重试");
    throw Error("无法操作邮件，请检查 Apple Mail 账户和自动化权限，刷新后重试");
  }
}

// Railway telecodes and airport city codes are different namespaces.
const cities = {
  北京: ["BJP", "BJS"],
  上海: ["SHH", "SHA"],
  广州: ["GZQ", "CAN"],
  深圳: ["SZQ", "SZX"],
  杭州: ["HZH", "HGH"],
  南京: ["NJH", "NKG"],
  成都: ["CDW", "CTU"],
  重庆: ["CQW", "CKG"],
  武汉: ["WHN", "WUH"],
  西安: ["XAY", "SIA"],
  天津: ["TJP", "TSN"],
  长沙: ["CSQ", "CSX"],
  厦门: ["XMS", "XMN"],
  福州: ["FZS", "FOC"],
  昆明: ["KMM", "KMG"],
  郑州: ["ZZF", "CGO"],
  青岛: ["QDK", "TAO"],
  济南: ["JNK", "TNA"],
  大连: ["DLT", "DLC"],
  宁波: ["NGH", "NGB"],
  合肥: ["HFH", "HFE"],
  哈尔滨: ["HBB", "HRB"],
  沈阳: ["SYT", "SHE"],
  南昌: ["NCG", "KHN"],
  贵阳: ["GIW", "KWE"],
  海口: ["VUQ", "HAK"],
  三亚: ["SEQ", "SYX"],
  苏州: ["SZH", ""],
  无锡: ["WXH", "WUX"],
  珠海: ["ZHQ", "ZUH"],
  北京南: ["VNP", ""],
  上海虹桥: ["AOH", ""],
  广州南: ["IZQ", ""],
  深圳北: ["IOQ", ""],
  杭州东: ["HGH", ""],
  南京南: ["NKH", ""],
};
export const cityOptions = Object.keys(cities);
export function route(data) {
  const from = data.from.trim(),
    to = data.to.trim();
  if (!from || !to || from === to || !["rail", "air"].includes(data.mode))
    throw Error("请选择不同的出发地和目的地");
  if (
    !/^\d{4}-\d{2}-\d{2}$/.test(data.day) ||
    !Number.isFinite(Date.parse(data.day)) ||
    new Date(data.day).toISOString().slice(0, 10) !== data.day
  )
    throw Error("请选择有效日期");
  return { from, to, mode: data.mode, day: data.day };
}
export function ticketPage(data) {
  const { mode, day, from, to } = route(data);
  const rail = mode === "rail";
  const code = (name) =>
    Object.hasOwn(cities, name)
      ? cities[name][rail ? 0 : 1]
      : !rail && /^[A-Za-z]{3}$/.test(name)
        ? name.toUpperCase()
        : "";
  const a = code(from),
    b = code(to);
  if (!a || !b)
    return {
      prefilled: false,
      url: rail ? "https://www.12306.cn/" : "https://flights.ctrip.com/",
    };
  if (!rail)
    return {
      prefilled: true,
      url:
        "https://flights.ctrip.com/online/list/oneway-" +
        a.toLowerCase() +
        "-" +
        b.toLowerCase() +
        "?depdate=" +
        day,
    };
  const url = new URL("https://kyfw.12306.cn/otn/leftTicket/init");
  url.search = new URLSearchParams({
    linktypeid: "dc",
    fs: from + "," + a,
    ts: to + "," + b,
    date: day,
    flag: "N,N,Y",
  });
  return { prefilled: true, url: url.href };
}
export function saveTrip(store, data, now = Date.now()) {
  const details = route(data);
  const existing = data.id ? store.get(data.id) : null;
  if (data.id && existing?.kind !== "trip") throw Error("行程已删除");
  const zone = data.zone || Intl.DateTimeFormat().resolvedOptions().timeZone;
  const time = localInstant(details.day, data.clock, zone);
  const lead = Number(data.lead);
  if (
    !Number.isFinite(time) ||
    !/^([01]\d|2[0-3]):[0-5]\d$/.test(data.clock) ||
    time <= now
  )
    throw Error("请选择未来的出发时间");
  if (![0, 30, 60, 120, 180].includes(lead)) throw Error("提醒时间无效");
  if (lead && time - lead * 60000 <= now)
    throw Error("提醒时间已过，请缩短提前量");
  const reference = String(data.reference || "")
    .trim()
    .slice(0, 80);
  const booked = !!data.booked;
  return store.transaction(() => {
    if (
      store
        .list("trip")
        .some(
          (t) =>
            t.id !== data.id &&
            t.time === time &&
            t.mode === details.mode &&
            t.from === details.from &&
            t.to === details.to,
        )
    )
      throw Error("行程已存在");
    if (existing?.reminder) store.discardReminder(existing.reminder);
    const reminder = lead
      ? store.schedule({
          text: [
            booked ? "准备出发" : "核对订票",
            details.from + " → " + details.to,
            data.clock,
            reference,
          ]
            .join(" ")
            .trim(),
          time: time - lead * 60000,
          repeat: "once",
        })
      : null;
    return store.put("trip", {
      ...existing,
      ...details,
      source: data.source?.startsWith("mail/") ? data.source : existing?.source,
      booked,
      reference,
      time,
      zone,
      clock: data.clock,
      lead,
      reminder: reminder?.id,
    });
  });
}

export function buildBrief(
  { schedule, trip, task, follow = [], vacation = [] },
  now = new Date(),
) {
  const end = new Date(now);
  end.setHours(24, 0, 0, 0);
  const items = schedule
    .filter((e) => !e.auto && !e.done && e.time < +end)
    .sort((a, b) => a.time - b.time);
  const trips = trip.filter((t) => t.time >= +now && t.time < +end);
  const blocked = task.filter((t) =>
    ["失败", "等待授权", "已暂停"].includes(t.status),
  );
  const when = (t) =>
    new Date(t).toLocaleString("zh-CN", {
      month: "numeric",
      day: "numeric",
      hour: "2-digit",
      minute: "2-digit",
    });
  return [
    now.toLocaleDateString("zh-CN") + " 工作简报",
    "待办 " +
      items.length +
      " 项 · 逾期 " +
      items.filter((i) => i.time < +now).length +
      " 项",
    ...items.map((e) => when(e.time) + " " + e.text),
    "今日行程 " + trips.length + " 项",
    ...trips.map(
      (t) =>
        when(t.time) +
        " " +
        t.from +
        " → " +
        t.to +
        " " +
        (t.booked ? "已订票" : "计划中"),
    ),
    ...vacationBrief(vacation, now),
    ...follow.map((item) => {
      const deadline = schedule.find((entry) => entry.id === item.reminder);
      return [item.status, item.subject, deadline && when(deadline.time)]
        .filter(Boolean)
        .join(" · ");
    }),
    "需要处理 " + blocked.length + " 项",
    ...blocked.map((t) => t.status + " · " + t.text),
  ].join("\n");
}
