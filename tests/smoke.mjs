import { _electron as electron } from "playwright-core";
import { createServer } from "node:http";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import assert from "node:assert/strict";
import executable from "electron";

const profile = mkdtempSync(join(tmpdir(), "assistant-smoke-"));
const server = createServer((req, res) => {
  res.writeHead(200, { "Content-Type": "application/json" });
  res.end(
    JSON.stringify({
      choices: [
        {
          message: { role: "assistant", content: "测试回复成功" },
          finish_reason: "stop",
        },
      ],
    }),
  );
});
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
async function launch() {
  const app = await electron.launch({
    executablePath: process.argv[2] || executable,
    args: [...(process.argv[2] ? [] : ["."]), "--user-data-dir=" + profile],
    timeout: 15000,
  });
  app.process().stderr.on("data", (data) => {
    if (/Error|Exception/.test(data.toString()))
      console.error(data.toString().slice(-800));
  });
  const first = await app.firstWindow();
  await first.waitForLoadState();
  const page =
    app.windows().find((p) => p.url().endsWith("#main")) ||
    (await app.waitForEvent("window", {
      predicate: (p) => p.url().endsWith("#main"),
      timeout: 10000,
    }));
  page.setDefaultTimeout(9000);
  page.on("pageerror", (e) => console.error(e.message));
  return { app, page };
}
let current;
try {
  current = await launch();
  const { page } = current;
  const composer = page.locator("textarea").first();
  await page.getByText("快速提醒", { exact: true }).click();
  assert.equal(await page.getByText("创建提醒", { exact: true }).count(), 0);
  const quick = current.app.windows().find((p) => p.url().endsWith("#quick"));
  await current.app.evaluate(({ BrowserWindow }) => {
    const windows = BrowserWindow.getAllWindows();
    windows
      .find((w) => w.webContents.getURL().endsWith("#main"))
      .setSize(850, 640);
    windows.find((w) => w.webContents.getURL().endsWith("#quick")).show();
  });
  const title = "复核项目本周的交付日期和商务合同条款".repeat(4);
  await quick.locator("textarea").fill("半小时后提醒我" + title);
  await quick.getByText("创建提醒", { exact: true }).click();
  await page.getByLabel("完成 " + title).waitFor();
  assert.ok(
    await page
      .locator(".content")
      .evaluate((el) => el.scrollWidth <= el.clientWidth),
  );
  await quick.keyboard.press("Escape");
  await current.app.evaluate(({ BrowserWindow }) =>
    BrowserWindow.getAllWindows()
      .find((w) => w.webContents.getURL().endsWith("#main"))
      .setSize(1200, 804),
  );
  await composer.fill("明天下午三点提醒我回访客户");
  await page.getByText("创建提醒", { exact: true }).click();
  await page.getByLabel("完成 回访客户").waitFor();
  await page
    .locator(".row")
    .filter({ hasText: "回访客户" })
    .getByTitle("编辑提醒")
    .click();
  await page.locator("textarea[name=text]").fill("回访新客户");
  await page.getByRole("button", { name: "保存", exact: true }).click();
  await page.getByLabel("完成 回访新客户").waitFor();
  await page.getByText("添加模型", { exact: true }).click();
  await page
    .locator("input[type=url]")
    .fill("http://127.0.0.1:" + server.address().port + "/v1");
  await page.getByText("测试连接").click();
  await page.getByText("连接成功").waitFor();
  await page.getByText("保存", { exact: true }).click();
  await page.getByText("今日", { exact: true }).first().click();
  await page.locator(".composer textarea").fill("请回复测试");
  await page.locator(".composer textarea").press("Enter");
  await page.locator(".message.assistant").getByText("测试回复成功").waitFor();
  await page.getByTitle("转为待办").click();
  await page.locator("textarea[name=text]").fill("寄送合同");
  await page.getByRole("button", { name: "保存", exact: true }).click();
  await page.locator("nav").getByText("今日").click();
  await page.getByTitle("查看原对话").click();
  await page.locator(".message.assistant").getByText("测试回复成功").waitFor();
  for (const name of [
    "任务",
    "日历",
    "邮件",
    "出行",
    "旅行",
    "远程工作",
    "会议",
    "记忆",
    "知识库",
    "技能",
    "自动化",
    "设置",
    "今日",
  ]) {
    await page.locator("nav").getByText(name, { exact: true }).click();
    await page.locator("header").getByText(name, { exact: true }).waitFor();
    assert.equal(
      await page.evaluate(
        () => document.documentElement.scrollWidth > innerWidth,
      ),
      false,
    );
  }
  const navigate = async (name) =>
    page.locator("nav").getByText(name, { exact: true }).click();
  await navigate("旅行");
  await page.getByPlaceholder("目的地城市").fill("东京");
  assert.equal(
    await page.getByRole("combobox", { name: "当地时区" }).inputValue(),
    "Asia/Tokyo",
  );
  await page.getByLabel("出境游").check();
  await page.getByLabel("护照有效期").check();
  await page.getByText("添加活动", { exact: true }).click();
  await page.getByPlaceholder("景点或活动").fill("美术馆");
  await page.getByText("保存旅行", { exact: true }).click();
  await page.getByText("旅行已保存", { exact: true }).waitFor();
  await page.screenshot({ path: join(tmpdir(), "assistant-vacation.png") });
  await navigate("邮件");
  await page.getByText("添加邮箱", { exact: true }).first().click();
  const provider = page.locator("select[name=provider]");
  assert.equal(await provider.inputValue(), "Gmail");
  await provider.selectOption("Outlook / Microsoft 365");
  assert.equal(
    await page.locator(".account-form input[type=password]").count(),
    0,
  );
  await navigate("会议");
  await page.getByPlaceholder("会议记录或转写内容").fill("周三交付合同");
  await navigate("出行");
  await page.getByText("导入确认信息", { exact: true }).click();
  const raw = page.getByPlaceholder("车票、机票确认信息");
  await raw.fill("航班取消 CA1234 北京-上海");
  await page.getByText("识别行程", { exact: true }).click();
  await page.getByText("可能是退改签通知", { exact: false }).waitFor();
  await raw.fill("2037年1月3日 G101 北京南站至上海虹桥站 08:30开车");
  await page.getByText("识别行程", { exact: true }).click();
  assert.equal(await page.getByPlaceholder("出发地").inputValue(), "北京南");
  assert.equal(
    await page.getByPlaceholder("目的地", { exact: true }).inputValue(),
    "上海虹桥",
  );
  await page.getByText("保存行程", { exact: true }).click();
  await page.getByText("行程已保存", { exact: true }).waitFor();
  await navigate("会议");
  assert.equal(
    await page.getByPlaceholder("会议记录或转写内容").inputValue(),
    "周三交付合同",
  );
  await page.getByText("存入知识库", { exact: true }).click();
  await page.getByText("已存入知识库", { exact: true }).waitFor();
  await navigate("知识库");
  await page.getByPlaceholder("查找文档内容").fill("合同");
  await page
    .locator("article")
    .filter({ hasText: "周三交付合同" })
    .first()
    .waitFor();
  await navigate("今日");
  await page.evaluate(async () => {
    await window.assistant.call("follow", {
      source: "mail/abc/123/5",
      subject: "合同跟进",
      sender: "测试",
      status: "待我回复",
    });
    await window.assistant.call("follow", {
      source: "mail/def/123/5",
      subject: "合同跟进",
      sender: "测试",
      status: "等待对方",
    });
  });
  await page.getByText("邮件跟进 · 2").waitFor();
  await page.getByTitle("完成跟进").first().click();
  await page.getByText("邮件跟进 · 1").waitFor();
  await page.getByTitle("跟进期限").click();
  await page.getByRole("button", { name: "保存", exact: true }).click();
  await page.getByLabel("完成 邮件跟进 · 合同跟进（测试）").waitFor();
  await page.getByText("生成简报", { exact: true }).click();
  await page.locator("details .prose-text").waitFor();
  await page.screenshot({ path: join(tmpdir(), "assistant-preview.png") });
  await current.app.close();
  current = await launch();
  await current.page.getByText("邮件跟进 · 1").waitFor();
  await current.page.getByTitle("完成跟进").click();
  await current.page
    .getByLabel("完成 邮件跟进 · 合同跟进（测试）")
    .waitFor({ state: "detached" });
  await current.page.getByLabel("完成 回访新客户").waitFor();
  await current.page.getByLabel("完成 寄送合同").click();
  // After 23:00 the default +1 hour is tomorrow. Completed future items leave the preview.
  await current.page.waitForFunction(async () => {
    const { schedule } = await window.assistant.call("state", {});
    return schedule.some((item) => item.text === "寄送合同" && item.done);
  });
  await current.page.locator(".history").getByText("请回复测试").click();
  await current.page
    .locator(".message.assistant")
    .getByText("测试回复成功")
    .waitFor();
  console.log(
    "Desktop smoke passed including model settings, chat, pages and relaunch",
  );
} finally {
  await current?.app.close().catch(() => {});
  server.close();
  rmSync(profile, { recursive: true, force: true });
}
