const numerals = "零一二三四五六七八九";
function number(text) {
  if (!text) return 0;
  if (/^\d+$/.test(text)) return Number(text);
  const normalized = text.replaceAll("两", "二").replaceAll("〇", "零");
  if (normalized.includes("十")) {
    const [tens, ones, ...rest] = normalized.split("十");
    if (rest.length || tens.length > 1 || ones.length > 1) return NaN;
    return (
      (tens ? numerals.indexOf(tens) : 1) * 10 +
      (ones ? numerals.indexOf(ones) : 0)
    );
  }
  return Number([...normalized].map((c) => numerals.indexOf(c)).join(""));
}

// Only accept complete reminder commands. Anything ambiguous stays in the editor.
export function parseReminder(input, now = Date.now()) {
  // Match the localized quick reminder templates only after a task is added.
  const quick = input
    .trim()
    .match(
      /^(?:Remind me tomorrow at 3 PM|明日の午後3時に通知|Recuérdame mañana a las 15)\s+(.+)$/i,
    );
  if (quick) {
    const tomorrow = new Date(now);
    tomorrow.setDate(tomorrow.getDate() + 1);
    tomorrow.setHours(15, 0, 0, 0);
    return { text: quick[1], time: +tomorrow, repeat: "once" };
  }
  const raw = input
    .trim()
    .replace(/^(?:请)?(?:帮我)?(?:设置)?提醒我?[,，:：\s]*/, "");
  const prefix = raw !== input.trim();
  if (/提醒我?[,，:：。\s]*$/.test(raw)) return null;
  const suffix = raw.match(/^(.+?)提醒我?[,，:：\s]*(.+)$/);
  if (!prefix && !suffix) return null;
  const line = suffix ? suffix[1] + " " + suffix[2] : raw;
  const relative = line.match(
    /^([\d零一二两三四五六七八九十]+|半)\s*(分钟|小时)后[,，\s]*(.+)$/,
  );
  if (relative) {
    const amount = relative[1] === "半" ? 0.5 : number(relative[1]);
    if (!amount || amount > 9999) return null;
    return {
      text: relative[3].trim(),
      time: now + amount * (relative[2] === "小时" ? 3600000 : 60000),
      repeat: "once",
    };
  }
  const match = line.match(
    /^(今天|明天|后天|每天|(?:下周|周|每周)[一二三四五六日天])?\s*(凌晨|早上|上午|中午|下午|晚上)?\s*([\d零〇一二两三四五六七八九十]+)(?:[:：](\d{2})|[点时](半|一刻|三刻|[\d零〇一二两三四五六七八九十]+分)?)[,，\s]*(.+)$/,
  );
  if (!match) return null;
  const [, day, period, h, clock, spoken, body] = match;
  const minute =
    spoken === "半"
      ? 30
      : spoken === "一刻"
        ? 15
        : spoken === "三刻"
          ? 45
          : number(clock || spoken?.replace("分", ""));
  let hour = number(h);
  if (
    !Number.isInteger(hour) ||
    hour > 23 ||
    !Number.isInteger(minute) ||
    minute > 59 ||
    !body.trim() ||
    /^\d|^[一二三四五六七八九十零]+分/.test(body.trim())
  )
    return null;
  if (period && hour > 12) return null;
  if (
    period === "下午" ||
    period === "晚上" ||
    (period === "中午" && hour < 11)
  )
    hour = (hour % 12) + 12;
  if (period === "凌晨" && hour === 12) hour = 0;
  const date = new Date(now);
  date.setHours(hour, minute, 0, 0);
  let repeat = "once";
  if (day?.includes("周")) {
    const target = "一二三四五六日".indexOf(day.at(-1).replace("天", "日"));
    const offset = target - ((date.getDay() + 6) % 7);
    date.setDate(date.getDate() + offset + (day.startsWith("下") ? 7 : 0));
    if (+date <= now) date.setDate(date.getDate() + 7);
    if (day.startsWith("每")) repeat = "weekly";
  } else {
    if (day === "每天") repeat = "daily";
    const days =
      day === "明天"
        ? 1
        : day === "后天"
          ? 2
          : day !== "今天" && +date <= now
            ? 1
            : 0;
    date.setDate(date.getDate() + days);
  }
  if (+date <= now) return null;
  return { text: body.trim(), time: +date, repeat };
}
