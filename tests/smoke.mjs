import { _electron as electron } from "playwright-core";
import { createServer } from "node:http";
import { execFileSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { strToU8, zipSync } from "fflate";
import { tmpdir } from "node:os";
import { join } from "node:path";
import assert from "node:assert/strict";
import executable from "electron";
import { createHash, randomUUID } from "node:crypto";
import { realpathSync } from "node:fs";
import { openStore } from "../desktop/store.mjs";

const profile = mkdtempSync(join(tmpdir(), "assistant-smoke-"));
const requests = [];
const server = createServer(async (req, res) => {
  let raw = "";
  req.setEncoding("utf8");
  for await (const chunk of req) raw += chunk;
  requests.push(raw);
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
    args: [
      ...(process.argv[2] ? [] : ["."]),
      "--user-data-dir=" + profile,
      ...(process.env.ASSISTANT_MOCK_KEYCHAIN === "1"
        ? ["--use-mock-keychain"]
        : []),
    ],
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
  await page.getByLabel("Language", { exact: true }).selectOption("zh-CN");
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
  await navigate("设置");
  await current.app.evaluate(({ shell }) => {
    const open = shell.openExternal;
    shell.openExternal = async (url) => {
      if (new URL(url).hostname !== "127.0.0.1")
        throw Error("Expected loopback");
      globalThis.mailAdminOrigin = new URL(url).origin;
      shell.openExternal = open;
    };
  });
  await page.getByText("打开本机管理页").click();
  await page.getByText("结束管理").waitFor();
  const mailOrigin = await current.app.evaluate(
    () => globalThis.mailAdminOrigin,
  );
  assert.match(await (await fetch(mailOrigin)).text(), /邮箱管理/);
  await page.getByText("结束管理").click();
  await page.getByText("打开本机管理页").waitFor();
  await assert.rejects(fetch(mailOrigin));
  await navigate("今日");
  if (process.env.ASSISTANT_SMOKE_GITHUB === "1") {
    const root = mkdtempSync(join(profile, "github-"));
    const repo = "Lumo-Suite/AI-Assistant";
    execFileSync("git", ["init", "-q", root]);
    execFileSync("git", [
      "-C",
      root,
      "remote",
      "add",
      "origin",
      "https://github.com/" + repo + ".git",
    ]);
    await current.app.evaluate(({ dialog }, root) => {
      const original = dialog.showOpenDialog;
      dialog.showOpenDialog = async () => {
        dialog.showOpenDialog = original;
        return { canceled: false, filePaths: [root] };
      };
    }, root);
    await navigate("远程工作");
    await page.getByText("选择项目并开启配对").click();
    const panel = page.locator(".github-work");
    await panel.getByText("读取 GitHub").click();
    await panel
      .locator("h3")
      .filter({ hasText: repo })
      .waitFor({ timeout: 125000 });
    await panel.getByText(/^远端分支 · /).click();
    await panel.getByText(/^main · [a-f0-9]{10}$/).waitFor();
    await panel.getByText("查看运行").click();
    await panel.getByText(/^最近运行 · /).waitFor({ timeout: 35000 });
    const title = panel.getByPlaceholder("标题");
    await title.fill("本地草稿");
    await panel.getByText("创建草稿 PR", { exact: true }).first().click();
    assert.equal(await title.inputValue(), "");
    await panel.getByText("创建 Issue", { exact: true }).first().click();
    assert.equal(await title.inputValue(), "本地草稿");
    assert.ok(await panel.evaluate((el) => el.scrollWidth <= el.clientWidth));
    await page.getByText("关闭远程工作").click();
    await panel.waitFor({ state: "detached" });
    console.log("GitHub read-only smoke passed");
  }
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
  const mailSecret = page.locator(".account-form input[type=password]");
  await mailSecret.fill("sample");
  await provider.selectOption("自定义 IMAP");
  assert.equal(await mailSecret.inputValue(), "");
  const host = page.locator(".account-form input[name=host]");
  await host.fill("imap.example.invalid");
  await mailSecret.fill("sample");
  await host.fill("imap.other.invalid");
  assert.equal(await mailSecret.inputValue(), "");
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
  const documentQuery = page.getByPlaceholder("查找文档内容");
  let documentChat;
  let turns = 0;
  async function checkContext(expected) {
    const requestId = randomUUID();
    documentChat = await page.evaluate(
      ([requestId, id]) =>
        window.assistant.call("send", { text: "合同 " + requestId, id }),
      [requestId, documentChat],
    );
    await page
      .locator(".message.assistant")
      .getByText("测试回复成功")
      .nth(turns++)
      .waitFor();
    const related = requests
      .filter((text) => text.includes(requestId))
      .map((text) => JSON.parse(text));
    const request = related.find((r) =>
      r.messages.some(
        (m) => m.role === "system" && m.content?.includes("相关资料"),
      ),
    );
    assert.ok(
      request,
      JSON.stringify(
        related.map((r) =>
          r.messages.map((m) => [m.role, m.content?.length, typeof m.content]),
        ),
      ),
    );
    assert.equal(
      request.messages[0].content.includes("周三交付合同"),
      expected,
    );
    if (!expected)
      assert.ok(
        related.every((r) => !JSON.stringify(r).includes("周三交付合同")),
      );
    await navigate("知识库");
  }
  await page.getByText(/会议 · .*字符 · 私密/).waitFor();
  await page.getByTitle("预览与编辑").click();
  const preview = page.getByRole("dialog");
  await preview.getByText(/周三交付合同/).waitFor();
  await preview.getByLabel("文档名称").fill("交付纪要");
  await preview.getByLabel("分类").fill("工作");
  await preview.getByRole("button", { name: "保存" }).click();
  await page.getByText("交付纪要", { exact: true }).waitFor();
  await documentQuery.fill("合同");
  await page.getByText("没有匹配内容").waitFor();
  await documentQuery.clear();
  await checkContext(false);
  page.once("dialog", (d) => d.accept());
  await page.getByTitle("允许引用").click();
  await page.getByTitle("撤销引用").waitFor();
  await documentQuery.fill("合同");
  await page
    .locator("article")
    .filter({ hasText: "周三交付合同" })
    .first()
    .waitFor();
  await documentQuery.clear();
  await checkContext(true);
  page.once("dialog", (d) => d.accept());
  await page.getByTitle("归档文档").click();
  await page.getByText("暂无文档", { exact: true }).waitFor();
  await checkContext(false);
  await page.getByRole("button", { name: "已归档", exact: true }).click();
  await page.getByTitle("恢复文档").click();
  await page.getByText("暂无归档", { exact: true }).waitFor();
  await page.getByRole("button", { name: "资料", exact: true }).click();
  await page.getByText(/工作 · .*字符 · 私密/).waitFor();
  const file = join(profile, "预算.xlsx");
  writeFileSync(
    file,
    zipSync({
      "xl/workbook.xml": strToU8(
        '<workbook xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="预算" r:id="main"/></sheets></workbook>',
      ),
      "xl/_rels/workbook.xml.rels": strToU8(
        '<Relationships><Relationship Id="main" Target="worksheets/sheet.xml"/></Relationships>',
      ),
      "xl/worksheets/sheet.xml": strToU8(
        '<worksheet><sheetData><row><c t="inlineStr"><is><t>办公费用</t></is></c><c><v>200</v></c></row><row hidden="1"><c><v>hidden-value</v></c></row></sheetData></worksheet>',
      ),
    }),
  );
  await current.app.evaluate(({ dialog }, file) => {
    const original = dialog.showOpenDialog;
    dialog.showOpenDialog = async (_, options) => {
      dialog.showOpenDialog = original;
      globalThis.officeExtensions = options.filters[0].extensions;
      return { canceled: false, filePaths: [file] };
    };
  }, file);
  await page.getByRole("button", { name: "导入文档" }).click();
  await page.getByText("已私密保存 · 预算.xlsx").waitFor();
  const extensions = await current.app.evaluate(
    () => globalThis.officeExtensions,
  );
  for (const ext of ["xlsx", "docx", "pptx", "pdf"])
    assert.ok(extensions.includes(ext));
  await page.getByRole("button", { name: "预算.xlsx", exact: true }).click();
  const text = await preview.locator(".prose-text").textContent();
  assert.equal(text, "【预算】\n办公费用\t200");
  await preview.getByRole("button", { name: "关闭" }).click();
  await page.screenshot({ path: join(tmpdir(), "assistant-library.png") });
  await documentQuery.fill("合同");
  await page.getByText("没有匹配内容").waitFor();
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
  const project = realpathSync(mkdtempSync(join(profile, "restart-")));
  const payload = await current.app.evaluate(
    ({ safeStorage }, raw) => {
      if (!safeStorage.isEncryptionAvailable())
        throw Error("system encryption unavailable");
      return safeStorage.encryptString(raw).toString("base64");
    },
    JSON.stringify({
      root: project,
      version: 1,
      jobs: [
        {
          taskId: randomUUID(),
          type: "start",
          text: "中断恢复测试",
          started: true,
          created: Date.now(),
        },
      ],
    }),
  );
  await current.app.close();
  const db = openStore(join(profile, "assistant"));
  const id =
    "remote-pending-" + createHash("sha256").update(project).digest("hex");
  db.put("remote-pending", { id, payload });
  db.close();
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
  await current.app.evaluate(({ dialog }, root) => {
    const open = dialog.showOpenDialog;
    dialog.showOpenDialog = async () => {
      dialog.showOpenDialog = open;
      return { canceled: false, filePaths: [root] };
    };
    const show = dialog.showMessageBox;
    dialog.showMessageBox = async (...args) => {
      if (args.at(-1)?.message !== "丢弃这条恢复记录？") return show(...args);
      dialog.showMessageBox = show;
      return { response: 1 };
    };
  }, project);
  const restarted = current.page;
  await restarted.locator("nav").getByText("远程工作", { exact: true }).click();
  await restarted.getByText("选择项目并开启配对").click();
  const item = restarted.locator("summary").filter({ hasText: "中断恢复测试" });
  await item.click();
  assert.ok(
    await restarted.getByText("重新执行", { exact: true }).isDisabled(),
  );
  await restarted.getByTitle("丢弃恢复记录").click();
  await item.waitFor({ state: "detached" });
  await restarted.getByText("关闭远程工作").click();
  const check = openStore(join(profile, "assistant"));
  assert.equal(check.get(id), null);
  check.close();
  console.log(
    "Encrypted recovery after restart and discard passed",
    process.env.ASSISTANT_MOCK_KEYCHAIN === "1"
      ? "(mock keychain)"
      : "(system keychain)",
  );
  console.log(
    "Desktop smoke passed including model settings, chat, pages and relaunch",
  );
} finally {
  await current?.app.close().catch(() => {});
  server.close();
  rmSync(profile, { recursive: true, force: true });
}
